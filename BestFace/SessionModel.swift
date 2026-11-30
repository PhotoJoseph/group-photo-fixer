import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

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
    var isUpdating = false
    var isSaving = false
    /// Bumps when the blended picture changes, so the preview can crossfade.
    var renderGeneration = 0

    /// True after Save has written the current blended picture.
    private(set) var resultWasSaved = false
    var confirmStartOver = false

    private var workToken = 0
    private var buildTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var renderToken = 0
    private var resultJPEG: Data?
    private var suppressPickerReload = false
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
        if suppressPickerReload {
            suppressPickerReload = false
            return
        }
        loadSelection()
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
        buildTask?.cancel()
        workToken += 1
        let token = workToken
        isWorking = true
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
                case .failed(let message):
                    notice = .message(message)
                }
            }
            if token == workToken {
                isWorking = false
            }
        }
    }

    func choose(personID: Int, shotIndex: Int) {
        guard choices[personID] != shotIndex else {
            selectedPersonID = personID
            return
        }
        guard let version = people.first(where: { $0.id == personID })?.versions.first(where: { $0.shotIndex == shotIndex }),
              version.canUse else {
            return
        }
        choices[personID] = shotIndex
        selectedPersonID = personID
        rerender()
    }

    func useBestFaces() {
        choices = automaticChoices
        rerender()
    }

    func backToPicker() {
        renderTask?.cancel()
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
        buildTask?.cancel()
        renderTask?.cancel()
        workToken += 1
        renderToken += 1
        if !pickerSelection.isEmpty {
            suppressPickerReload = true
            pickerSelection = []
        }
        drafts = []
        isWorking = false
        status = ""
        step = .pick
        clearReview()
        confirmStartOver = false
    }

    func save() async {
        guard !isSaving, resultImage != nil || resultJPEG != nil else { return }
        isSaving = true
        defer { isSaving = false }
        let status = await requestAddAccess()
        guard status == .authorized || status == .limited else {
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
            notice = .message("The photo couldn't be saved.")
            return
        }
        resultJPEG = jpeg
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpeg, options: nil)
            }
            notice = .saved
            resultWasSaved = true
        } catch {
            notice = .message("The photo couldn't be saved. \(error.localizedDescription)")
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func loadSelection() {
        buildTask?.cancel()
        workToken += 1
        let token = workToken
        let items = pickerSelection
        guard !items.isEmpty else {
            drafts = []
            isWorking = false
            return
        }
        isWorking = true
        status = "Opening the photos…"
        buildTask = Task {
            var loaded: [PhotoDraft] = []
            var failed = 0
            for (index, item) in items.enumerated() {
                if Task.isCancelled || token != workToken { return }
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
        isUpdating = false
        resultWasSaved = false
        renderGeneration += 1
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
        showingOriginal = false
        isUpdating = false
        resultWasSaved = false
        renderCache.removeAll()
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
            renderGeneration += 1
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
                renderGeneration += 1
                if rendered.skippedSwaps > 0 {
                    note = "A face that didn't land in the right place was left unchanged."
                }
            } else {
                notice = .message("That face couldn't be swapped in. The picture was left as it was.")
            }
        }
    }

    /// Builds every face's other shots in the background, so the first tap is already done.
    private func precacheCandidates() {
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
        Task.detached(priority: .utility) {
            var made: [String: Data] = [:]
            for (key, choices) in jobs {
                if let rendered = FaceCompositor.render(plan: plan, choices: choices) {
                    made[key] = rendered.jpeg
                }
            }
            await MainActor.run {
                for (key, data) in made where self.renderCache[key] == nil {
                    self.renderCache[key] = data
                }
            }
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
}
