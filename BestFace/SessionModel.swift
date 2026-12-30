import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum AppStep: Equatable {
    case pick
    case review
}

enum AppNotice: Identifiable, Equatable {
    case message(String)
    case saved
    case needPhotoAccess

    var id: String {
        switch self {
        case .message(let text): return "message-\(text)"
        case .saved: return "saved"
        case .needPhotoAccess: return "access"
        }
    }

    var title: String {
        switch self {
        case .message: return "Something went wrong"
        case .saved: return "Saved"
        case .needPhotoAccess: return "Photo access"
        }
    }

    var message: String {
        switch self {
        case .message(let text):
            return text
        case .saved:
            return "A new photo is in your library. The pictures you picked were not changed."
        case .needPhotoAccess:
            return "Best Face needs permission to add a photo. Your original photos are never changed. You can allow access in Settings."
        }
    }
}

struct PhotoDraft: Identifiable, Equatable {
    var id: String
    var thumbnailJPEG: Data
    var imageData: Data
}

/// Everything the screens need to keep. It lives here, not in a screen,
/// so folding or rotating the phone does not throw the work away.
@MainActor
@Observable
final class SessionModel {
    var step: AppStep = .pick
    var pickerSelection: [PhotosPickerItem] = []
    var drafts: [PhotoDraft] = []
    var isWorking = false
    /// True only while a newly picked batch is being made into the first picture.
    var isProcessingNewBatch = false
    var status = ""
    var notice: AppNotice?

    var plan: CompositingPlan?
    var people: [ReviewPerson] = []
    var shots: [ReviewShot] = []
    var baseShotIndex = 0
    var choices: [Int: Int] = [:]
    var automaticChoices: [Int: Int] = [:]
    var resultImage: UIImage?
    var baseImage: UIImage?
    var showingOriginal = false
    var selectedPersonID: Int?
    var note: String?
    /// The score explanation, drawn on the photo so it does not cover Before/After or the shots.
    var showsScoreInfo = false
    var isUpdating = false
    var isSaving = false
    /// Save, Saving, or Saved. Editing the picture returns this to Save.
    var saveControl = SaveControlState()
    /// +1 when the last face step was Next, -1 when it was Previous.
    var selectionStepDirection = 1
    /// Bumped only when a finished picture first opens, so the face marks can stagger in.
    var faceRevealGeneration = 0
    /// True while a face is chosen and the frames, picker, and toolbar are hidden
    /// so the photo can be looked at on its own.
    var photoChromeHidden = false

    /// True after Save has written the current blended picture.
    private(set) var resultWasSaved = false
    var confirmStartOver = false
    #if DEBUG
    /// Set by the screenshot tour so the score note can be captured open.
    var requestScoreInfo = false
    #endif

    private var workToken = 0
    private var buildTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var renderToken = 0
    private var precacheTask: Task<Void, Never>?
    private var precacheToken = 0
    private var resultJPEG: Data?
    private var suppressPickerReload = false
    /// Set while a face change is applied, so a sheet refresh does not clear the selection.
    private var keepFaceSelection = false
    /// Finished previews, keyed by the chosen shot of each face, so going back to a face is instant.
    private var renderCache: [String: Data] = [:]

    /// A blended picture that has not been saved yet.
    var hasUnsavedWork: Bool {
        resultJPEG != nil && !resultWasSaved
    }

    var canStartOver: Bool {
        !drafts.isEmpty || resultJPEG != nil || step == .review
    }

    var displayImage: UIImage? {
        showingOriginal ? baseImage : resultImage
    }

    var selectedPerson: ReviewPerson? {
        guard let selectedPersonID else { return nil }
        return people.first { $0.id == selectedPersonID }
    }

    func displayNumber(for personID: Int) -> Int {
        (people.firstIndex { $0.id == personID } ?? 0) + 1
    }

    func pickerSelectionChanged() {
        guard acceptPickerChange(isEmpty: pickerSelection.isEmpty) else { return }
        loadSelection()
    }

    /// A programmatic clear is the only change that should be ignored.
    /// Any non-empty selection loads, even when the clear never notified us.
    private func acceptPickerChange(isEmpty: Bool) -> Bool {
        if suppressPickerReload && isEmpty {
            suppressPickerReload = false
            return false
        }
        suppressPickerReload = false
        return true
    }

    func removeDraft(_ id: String) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        drafts.remove(at: index)
        guard pickerSelection.indices.contains(index) else { return }
        suppressPickerReload = true
        pickerSelection.remove(at: index)
    }

    func makePhoto() {
        let datas = drafts.map(\.imageData)
        guard datas.count >= 2 else {
            notice = .message("Choose at least two photos of the same group.")
            return
        }
        guard datas.count <= 10 else {
            notice = .message("Choose ten photos or fewer.")
            return
        }
        cancelBackgroundWork()
        let token = workToken
        isWorking = true
        isProcessingNewBatch = true
        status = "Reading the photos…"
        buildTask = Task {
            for await event in PhotoPipeline.events(from: datas) {
                if Task.isCancelled || token != workToken { break }
                switch event {
                case .status(let text):
                    status = text
                case .finished(let output):
                    apply(output)
                    step = .review
                    #if DEBUG
                    exportDebugCrops()
                    scheduleScreenshotTour()
                    #endif
                case .failed(let message):
                    notice = .message(message)
                }
            }
            if token == workToken {
                isWorking = false
                isProcessingNewBatch = false
            }
        }
    }

    func choose(personID: Int, shotIndex: Int) {
        guard choices[personID] != shotIndex else {
            selectPerson(personID)
            return
        }
        guard let version = people.first(where: { $0.id == personID })?.versions.first(where: { $0.shotIndex == shotIndex }),
              version.canUse else {
            return
        }
        choices[personID] = shotIndex
        selectPerson(personID)
        rerender()
    }

    /// Opens this face's picker and zooms to it. Switching faces does not zoom out first.
    func selectPerson(_ personID: Int) {
        keepFaceSelection = true
        selectedPersonID = personID
        photoChromeHidden = false
        Task { @MainActor in
            keepFaceSelection = false
        }
    }

    /// Steps to the previous or next face and stays zoomed in.
    func stepSelection(by delta: Int) {
        let ids = people.map(\.id)
        guard !ids.isEmpty else { return }
        let start = selectedPersonID.flatMap { id in ids.firstIndex(of: id) } ?? (delta >= 0 ? -1 : 0)
        let next = ((start + delta) % ids.count + ids.count) % ids.count
        selectionStepDirection = delta >= 0 ? 1 : -1
        selectPerson(ids[next])
    }

    /// A short tap on the photo that is not on a face.
    /// The first one leaves the face and shows the selector. The next one hides
    /// every control, and the one after that brings them back.
    func tapAwayFromFaces() {
        if selectedPersonID != nil {
            selectedPersonID = nil
            return
        }
        photoChromeHidden.toggle()
    }

    /// True when a sheet is closing because the person swiped it away, not because
    /// another face was just chosen.
    func sheetDismissShouldClearSelection() -> Bool {
        !keepFaceSelection
    }

    func useBestFaces() {
        choices = automaticChoices
        rerender()
    }

    /// Uses this shot as the picture the other faces are pasted onto, and builds the swaps again.
    func useShotAsBase(_ index: Int) {
        guard shots.contains(where: { $0.index == index }) else { return }
        guard index != baseShotIndex else { return }
        baseShotIndex = index
        let datas = drafts.map(\.imageData)
        guard datas.count >= 2 else { return }
        cancelBackgroundWork()
        let token = workToken
        isUpdating = true
        status = "Using this photo as the base…"
        buildTask = Task {
            for await event in PhotoPipeline.events(from: datas, forcedBase: index) {
                if Task.isCancelled || token != workToken { break }
                switch event {
                case .status(let text):
                    status = text
                case .finished(let output):
                    apply(output)
                    step = .review
                case .failed(let message):
                    notice = .message(message)
                }
            }
            if token == workToken {
                isUpdating = false
                status = ""
            }
        }
    }

    func backToPicker() {
        cancelBackgroundWork()
        isWorking = false
        isProcessingNewBatch = false
        status = ""
        step = .pick
        clearReview()
    }

    /// Clears the selection and any blended picture, and returns to an empty Pick screen.
    /// Asks first only when the blended picture has not been saved.
    #if DEBUG
    /// Debug builds only. If Documents/samples holds two or more photos, open
    /// them and make the picture. A normal launch with an empty folder does nothing.
    func openSamplesFromDocuments() {
        guard drafts.isEmpty, step == .pick, !isWorking else { return }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("samples")
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let images = urls.filter {
            ["heic", "jpeg", "jpg", "png"].contains($0.pathExtension.lowercased())
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard images.count >= 2 else { return }
        drafts = images.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let thumb = ImageCoding.image(data: data, maxPixel: 400),
                  let thumbJPEG = ImageCoding.thumbnailJPEG(thumb, maxPixel: 400, quality: 0.8) else {
                return nil
            }
            return PhotoDraft(id: url.lastPathComponent, thumbnailJPEG: thumbJPEG, imageData: data)
        }
        guard drafts.count >= 2 else { return }
        makePhoto()
    }
    #endif

    func requestStartOver() {
        guard canStartOver else { return }
        if hasUnsavedWork {
            confirmStartOver = true
        } else {
            startOver()
        }
    }

    func startOver() {
        cancelBackgroundWork()
        if !pickerSelection.isEmpty {
            suppressPickerReload = true
            pickerSelection = []
        }
        drafts = []
        isWorking = false
        isProcessingNewBatch = false
        status = ""
        step = .pick
        clearReview()
        confirmStartOver = false
    }

    func save() async {
        guard !isSaving, resultImage != nil || resultJPEG != nil else { return }
        guard saveControl.beginSave() else { return }
        isSaving = true
        defer { isSaving = false }
        let started = Date()
        let status = await requestAddAccess()
        guard status == .authorized || status == .limited else {
            saveControl.finishFailure()
            notice = .needPhotoAccess
            return
        }
        let plan = plan
        let choices = choices
        let preview = resultJPEG
        let jpeg: Data? = await Task.detached(priority: .userInitiated) {
            if let plan, let full = PhotoPipeline.fullResolutionJPEG(plan: plan, choices: choices) {
                return full
            }
            return preview
        }.value
        guard let jpeg else {
            saveControl.finishFailure()
            notice = .message("The photo couldn't be saved.")
            return
        }
        resultJPEG = jpeg
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpeg, options: nil)
            }
            // The photo is already in the library. Hold Saving only so a fast
            // write still reads as Saving before the checkmark.
            let hold = SaveControlState.remainingSavingHold(elapsed: Date().timeIntervalSince(started))
            if hold > 0 {
                try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
            }
            saveControl.finishSuccess()
            resultWasSaved = true
        } catch {
            saveControl.finishFailure()
            notice = .message("The photo couldn't be saved. \(error.localizedDescription)")
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func loadSelection() {
        cancelBackgroundWork()
        let token = workToken
        let items = pickerSelection
        guard !items.isEmpty else {
            drafts = []
            isWorking = false
            status = ""
            return
        }
        isWorking = true
        status = "Opening the photos…"
        buildTask = Task {
            var loaded: [PhotoDraft] = []
            var failed = 0
            for (index, item) in items.enumerated() {
                if Task.isCancelled || token != workToken {
                    if token == workToken {
                        isWorking = false
                        status = ""
                    }
                    return
                }
                status = "Opening photo \(index + 1) of \(items.count)…"
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    failed += 1
                    continue
                }
                let thumbJPEG: Data? = await Task.detached(priority: .userInitiated) {
                    guard let thumb = ImageCoding.image(data: data, maxPixel: 400) else { return nil }
                    return ImageCoding.thumbnailJPEG(thumb, maxPixel: 400, quality: 0.8)
                }.value
                guard let thumbJPEG else {
                    failed += 1
                    continue
                }
                loaded.append(PhotoDraft(
                    id: item.itemIdentifier ?? UUID().uuidString,
                    thumbnailJPEG: thumbJPEG,
                    imageData: data
                ))
            }
            guard token == workToken else { return }
            drafts = loaded
            isWorking = false
            status = ""
            if failed > 0 && loaded.isEmpty {
                notice = .message("Those photos couldn't be opened. Try different ones.")
            } else if failed > 0 {
                notice = .message("One photo couldn't be opened. The others are ready.")
            }
        }
    }

    private func apply(_ output: PipelineOutput) {
        plan = output.plan
        people = output.people
        shots = output.shots
        baseShotIndex = output.baseShotIndex
        choices = output.choices
        automaticChoices = output.automaticChoices
        resultJPEG = output.resultJPEG
        resultImage = UIImage(data: output.resultJPEG)
        if output.plan.shotJPEGs.indices.contains(output.baseShotIndex) {
            baseImage = UIImage(data: output.plan.shotJPEGs[output.baseShotIndex])
        }
        note = output.note
        showingOriginal = false
        selectedPersonID = nil
        photoChromeHidden = false
        isUpdating = false
        resultWasSaved = false
        saveControl.photoEdited()
        saveControl.reset()
        faceRevealGeneration += 1
        renderCache.removeAll()
        renderCache[choiceKey()] = output.resultJPEG
        precacheCandidates()
    }

    private func clearReview() {
        plan = nil
        people = []
        shots = []
        choices = [:]
        automaticChoices = [:]
        resultJPEG = nil
        resultImage = nil
        baseImage = nil
        note = nil
        selectedPersonID = nil
        photoChromeHidden = false
        showingOriginal = false
        isUpdating = false
        resultWasSaved = false
        saveControl.reset()
        renderCache.removeAll()
    }

    /// Stops photo loading, blending, and the background face cache.
    /// A later cache result from the old batch is dropped.
    private func cancelBackgroundWork() {
        buildTask?.cancel()
        renderTask?.cancel()
        precacheTask?.cancel()
        workToken += 1
        renderToken += 1
        precacheToken += 1
    }

    private func choiceKey() -> String {
        choices.keys.sorted().map { "\($0)=\(choices[$0] ?? -1)" }.joined(separator: ",")
    }

    private func rerender() {
        guard let plan else { return }
        renderTask?.cancel()
        renderToken += 1
        let token = renderToken
        let choicesCopy = choices
        let key = choiceKey()
        if let cached = renderCache[key] {
            resultJPEG = cached
            resultImage = UIImage(data: cached)
            resultWasSaved = false
            saveControl.photoEdited()
            return
        }
        renderTask = Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                FaceCompositor.render(plan: plan, choices: choicesCopy)
            }.value
            guard token == renderToken else { return }
            if let rendered {
                resultJPEG = rendered.jpeg
                resultImage = UIImage(data: rendered.jpeg)
                renderCache[key] = rendered.jpeg
                resultWasSaved = false
                saveControl.photoEdited()
                if rendered.skippedSwaps > 0 {
                    choices = BestBaseSelector.choicesMatchingPicture(
                        choices: choices,
                        base: baseShotIndex,
                        skippedPeople: Set(rendered.skippedPeople)
                    )
                    note = "A face that didn't land in the right place was left unchanged."
                }
            } else {
                notice = .message("That face couldn't be swapped in. The picture was left as it was.")
            }
        }
    }

    /// Builds every face's other shots in the background, so the first tap is already done.
    private func precacheCandidates() {
        precacheTask?.cancel()
        precacheToken += 1
        let token = precacheToken
        guard let plan else { return }
        var jobs: [(String, [Int: Int])] = []
        for person in people {
            for version in person.versions where version.canUse {
                var next = automaticChoices
                next[person.id] = version.shotIndex
                let key = next.keys.sorted().map { "\($0)=\(next[$0] ?? -1)" }.joined(separator: ",")
                if renderCache[key] == nil {
                    jobs.append((key, next))
                }
            }
        }
        guard !jobs.isEmpty else { return }
        precacheTask = Task {
            var made: [String: Data] = [:]
            for (key, choices) in jobs {
                if Task.isCancelled || token != precacheToken { return }
                let rendered = await Task.detached(priority: .utility) {
                    FaceCompositor.render(plan: plan, choices: choices)
                }.value
                if let rendered {
                    made[key] = rendered.jpeg
                }
            }
            storePrecache(made, token: token)
        }
    }

    private func storePrecache(_ made: [String: Data], token: Int) {
        guard token == precacheToken else { return }
        for (key, data) in made where renderCache[key] == nil {
            renderCache[key] = data
        }
    }

    private func requestAddAccess() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current == .authorized || current == .limited || current == .denied || current == .restricted {
            return current
        }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
    }

    #if DEBUG
    /// Walks the review screen and writes PNGs into Documents/screenshots.
    private func scheduleScreenshotTour() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard FileManager.default.fileExists(atPath: docs.appendingPathComponent("screenshot-tour").path) else { return }
        let folder = docs.appendingPathComponent("screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task { @MainActor in
            let landscape = FileManager.default.fileExists(atPath: docs.appendingPathComponent("landscape").path)
            if landscape {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                if let scene = scenes.first {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await captureWindow("01-review", to: folder)
            showsScoreInfo = true
            try? await Task.sleep(nanoseconds: 700_000_000)
            await captureWindow("02-score-info", to: folder)
            showsScoreInfo = false
            try? await Task.sleep(nanoseconds: 400_000_000)
            for person in people {
                selectPerson(person.id)
                try? await Task.sleep(nanoseconds: 900_000_000)
                await captureWindow("03-face-\(displayNumber(for: person.id))-tap", to: folder)
            }
            if let first = people.first {
                selectPerson(first.id)
                try? await Task.sleep(nanoseconds: 700_000_000)
                stepSelection(by: -1)
                try? await Task.sleep(nanoseconds: 900_000_000)
                await captureWindow("04-wrap-to-face-\(displayNumber(for: selectedPersonID ?? -1))", to: folder)
            }
            if shots.count > 1 {
                selectedPersonID = nil
                try? await Task.sleep(nanoseconds: 400_000_000)
                useShotAsBase(shots[1].index)
                for _ in 0..<90 {
                    if !isUpdating { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                try? await Task.sleep(nanoseconds: 600_000_000)
                await captureWindow("05-shot-2-selected", to: folder)
            }
            try? Data("done".utf8).write(to: folder.appendingPathComponent("done.txt"))
        }
    }

    private func captureWindow(_ name: String, to folder: URL) async {
        // Holds this frame so a simulator screenshot can grab the real glass.
        try? name.write(to: folder.appendingPathComponent("stage.txt"), atomically: true, encoding: .utf8)
        try? await Task.sleep(nanoseconds: 700_000_000)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let data = image.pngData() {
            try? data.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }

    /// Documents/export-crops holds a batch name. Documents/samples holds the photos.
    /// Writes face crops into Documents/r6 so a simulator run can be copied out.
    private func exportDebugCrops() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let marker = docs.appendingPathComponent("export-crops")
        guard let nameData = try? String(contentsOf: marker, encoding: .utf8) else { return }
        let name = nameData.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let plan, let resultJPEG else { return }
        let folder = docs.appendingPathComponent("r6", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let auto = ImageCoding.image(fromJPEG: resultJPEG) {
            writePNG(auto, to: folder.appendingPathComponent("\(name)-auto.png"))
        }
        guard let baseImage = plan.shotJPEGs.indices.contains(baseShotIndex)
            ? ImageCoding.image(fromJPEG: plan.shotJPEGs[baseShotIndex]) : nil else { return }
        for (index, person) in people.enumerated() {
            let number = index + 1
            if let before = cropFace(baseImage, hotspot: person.hotspot) {
                writePNG(before, to: folder.appendingPathComponent("\(name)-face\(number)-base-before.png"))
            }
            for version in person.versions where version.canUse && version.shotIndex != baseShotIndex {
                var next = automaticChoices
                next[person.id] = version.shotIndex
                guard let rendered = FaceCompositor.render(plan: plan, choices: next),
                      let image = ImageCoding.image(fromJPEG: rendered.jpeg),
                      let after = cropFace(image, hotspot: person.hotspot) else { continue }
                writePNG(after, to: folder.appendingPathComponent("\(name)-face\(number)-shot\(version.shotIndex)-after.png"))
            }
        }
        let summary = people.enumerated().map { index, person in
            let bits = person.versions.map { version in
                "s\(version.shotIndex) eyes \(Int((version.score.eyesOpen * 100).rounded())) \(version.canUse ? "ok" : "POOR")"
            }.joined(separator: ", ")
            return "face \(index + 1) \(bits)"
        }.joined(separator: "\n")
        try? "base \(baseShotIndex)\nchoices \(choices)\n\(summary)\n".write(
            to: folder.appendingPathComponent("\(name)-summary.txt"),
            atomically: true,
            encoding: .utf8
        )
        try? Data("done".utf8).write(to: folder.appendingPathComponent("\(name)-done.txt"))
    }

    private func cropFace(_ image: CGImage, hotspot: Rect2D) -> CGImage? {
        let pad = 0.55
        let rect = CGRect(
            x: (hotspot.x - hotspot.width * pad) * Double(image.width),
            y: (hotspot.y - hotspot.height * pad) * Double(image.height),
            width: hotspot.width * (1 + pad * 2) * Double(image.width),
            height: hotspot.height * (1 + pad * 2) * Double(image.height)
        ).integral
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let inside = rect.intersection(bounds)
        guard inside.width > 2, inside.height > 2 else { return nil }
        return image.cropping(to: inside)
    }

    private func writePNG(_ image: CGImage, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        _ = CGImageDestinationFinalize(destination)
    }
    #endif

    /// The picker was cleared in code. The next empty change is that clear.
    func testingArmProgrammaticClear() {
        suppressPickerReload = true
    }

    /// Same decision the photo picker uses. A non-empty selection always loads.
    func testingAcceptPickerChange(isEmpty: Bool) -> Bool {
        acceptPickerChange(isEmpty: isEmpty)
    }

    /// Replaces the picked photos the way a finished load does, and cancels
    /// anything still running from the previous batch.
    func testingLoadBatch(_ items: [(id: String, data: Data)]) {
        cancelBackgroundWork()
        let token = workToken
        isWorking = true
        var loaded: [PhotoDraft] = []
        for item in items {
            guard let thumb = ImageCoding.image(data: item.data, maxPixel: 64),
                  let thumbJPEG = ImageCoding.thumbnailJPEG(thumb, maxPixel: 64, quality: 0.5) else {
                continue
            }
            loaded.append(PhotoDraft(id: item.id, thumbnailJPEG: thumbJPEG, imageData: item.data))
        }
        guard token == workToken else { return }
        drafts = loaded
        isWorking = false
        status = ""
        step = .pick
    }

    var testingPrecacheToken: Int { precacheToken }
    var testingCachedPreviewCount: Int { renderCache.count }

    /// Delivers a background cache write. A token from before Start over is ignored.
    func testingDeliverPrecache(_ made: [String: Data], token: Int) {
        storePrecache(made, token: token)
    }
}
