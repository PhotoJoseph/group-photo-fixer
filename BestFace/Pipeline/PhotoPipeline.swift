import CoreGraphics
import Foundation
import simd
import Vision

enum PipelineEvent: Sendable {
    case status(String)
    case finished(PipelineOutput)
    case failed(String)
}

struct PipelineOutput: Sendable {
    var plan: CompositingPlan
    var people: [ReviewPerson]
    var shots: [ReviewShot]
    var baseShotIndex: Int
    var choices: [Int: Int]
    var automaticChoices: [Int: Int]
    var resultJPEG: Data
    var note: String?
}

struct ReviewShot: Sendable, Identifiable, Equatable {
    var index: Int
    var thumbnailJPEG: Data
    var id: Int { index }
}

struct ReviewPerson: Sendable, Identifiable, Equatable {
    var id: Int
    /// Face box on the base photo. Origin is the top left, values are 0...1.
    var hotspot: Rect2D
    var versions: [FaceVersion]
}

struct FaceVersion: Sendable, Identifiable, Equatable {
    var shotIndex: Int
    var score: FaceScore
    var thumbnailJPEG: Data
    /// False when this face could not be lined up on the base photo.
    var canUse: Bool
    var id: Int { shotIndex }
}

enum PipelineError: LocalizedError {
    case tooFew
    case tooMany
    case noFaces

    var errorDescription: String? {
        switch self {
        case .tooFew:
            return "Choose at least two photos of the same group."
        case .tooMany:
            return "Choose ten photos or fewer."
        case .noFaces:
            return "No faces were found. Try photos where the faces are larger and looking at the camera."
        }
    }
}

/// Finds faces, lines the shots up, and builds one photo.
enum PhotoPipeline {
    /// Longest side while choosing faces. Sharp enough for the phone screen,
    /// and small enough that a swap can finish immediately.
    static let previewMaxPixel = 1600
    /// Save uses the original pixels, down to this only if a file is enormous.
    static let saveMaxPixel = 16000
    static let workingMaxPixel = previewMaxPixel

    static func events(from datas: [Data], forcedBase: Int? = nil) -> AsyncStream<PipelineEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let output = try make(from: datas, forcedBase: forcedBase) { message in
                        continuation.yield(.status(message))
                    }
                    continuation.yield(.finished(output))
                } catch is CancellationError {
                    // The person left the screen. Nothing to report.
                } catch {
                    let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    continuation.yield(.failed(text))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    static func make(
        from datas: [Data],
        forcedBase: Int? = nil,
        progress: @escaping @Sendable (String) -> Void
    ) throws -> PipelineOutput {
        let started = CFAbsoluteTimeGetCurrent()
        defer { print(String(format: "BestFace make %.3fs", CFAbsoluteTimeGetCurrent() - started)) }
        guard datas.count >= 2 else { throw PipelineError.tooFew }
        guard datas.count <= 10 else { throw PipelineError.tooMany }

        progress("Reading the photos…")
        var images: [CGImage] = []
        for data in datas {
            try Task.checkCancellation()
            if let image = ImageCoding.image(data: data, maxPixel: previewMaxPixel) {
                images.append(image)
            }
        }
        guard images.count >= 2 else { throw PipelineError.tooFew }

        progress("Finding faces…")
        let faces = try images.map { image -> [ReadFace] in
            try Task.checkCancellation()
            return FaceReading.read(image: image)
        }
        let photosWithFaces = faces.filter { !$0.isEmpty }.count
        guard photosWithFaces > 0 else { throw PipelineError.noFaces }

        progress("Lining up the shots…")
        var toReference: [simd_float3x3] = []
        var registered = [Bool](repeating: true, count: images.count)
        var alignmentFailures = 0
        for (index, image) in images.enumerated() {
            try Task.checkCancellation()
            if index == 0 {
                toReference.append(ImageAlignment.identity)
                continue
            }
            // Whole-shot registration. Faces are compared only after this warp.
            if let warp = ImageAlignment.homography(from: image, to: images[0]) {
                toReference.append(warp)
            } else {
                alignmentFailures += 1
                registered[index] = false
                toReference.append(ImageAlignment.identity)
            }
        }

        var features: [[FaceFeatures]] = []
        for index in images.indices {
            let warp = toReference[index]
            let shotFeatures = faces[index].map { face -> FaceFeatures in
                var feature = alignedFeatures(face, in: images[index], warp: warp, reference: images[0])
                feature.embedding = appearancePrint(image: images[index], face: face)
                feature.registered = registered[index]
                return feature
            }
            features.append(shotFeatures)
        }
        let matched = FaceMatcher.match(shots: features)
        guard !matched.isEmpty else { throw PipelineError.noFaces }

        progress("Scoring smiles and eyes…")
        let covered = zip(images, faces).map { pair in
            FaceReading.handsCovering(image: pair.0, faces: pair.1)
        }
        var placements = Array(
            repeating: Array(repeating: BaseFace(score: nil), count: matched.count),
            count: images.count
        )
        for person in matched {
            for (shot, faceIndex) in person.appearance {
                let face = faces[shot][faceIndex]
                let others = person.appearance.compactMap { otherShot, otherIndex -> ReadFace? in
                    guard otherShot != shot else { return nil }
                    return faces[otherShot][otherIndex]
                }
                let hand = covered.indices.contains(shot)
                    && covered[shot].indices.contains(faceIndex)
                    && covered[shot][faceIndex]
                placements[shot][person.id] = BaseFace(
                    score: face.score.total,
                    stickiness: FaceDifficulty.stickiness(
                        eyeSpacing: face.eyeSpacing,
                        eyesFound: face.landmarks.leftEye != nil && face.landmarks.rightEye != nil,
                        handCovered: hand,
                        alignmentResidual: alignmentResidual(of: face, against: others),
                        faceWidth: face.pixelEllipse.width
                    )
                )
            }
        }
        let scores = placements.map { row in row.map(\.score) }
        let automatic = BestBaseSelector.selectBase(faces: placements)
        let base: Int
        if let forcedBase, images.indices.contains(forcedBase), !faces[forcedBase].isEmpty {
            base = forcedBase
        } else if let automatic {
            base = automatic
        } else {
            throw PipelineError.noFaces
        }

        var swaps: [PreparedSwap] = []
        var usable = scores
        var poorMatches = 0

        for person in matched {
            guard let baseFaceIndex = person.appearance[base] else {
                for shot in usable.indices where person.id < usable[shot].count {
                    usable[shot][person.id] = nil
                }
                continue
            }
            let baseFace = faces[base][baseFaceIndex]
            for (shot, faceIndex) in person.appearance where shot != base {
                let donorFace = faces[shot][faceIndex]
                let prepared = prepareSwap(
                    personID: person.id,
                    shot: shot,
                    donor: donorFace,
                    baseFace: baseFace
                )
                if prepared.acceptable {
                    swaps.append(prepared)
                } else {
                    poorMatches += 1
                    usable[shot][person.id] = nil
                    swaps.append(prepared)
                }
            }
        }

        let automaticChoices = BestBaseSelector.bestShotPerPerson(scores: usable)
        progress("Blending the best faces…")
        guard let rendered = FaceCompositor.render(
            images: images,
            baseIndex: base,
            swaps: swaps,
            choices: automaticChoices
        ) else {
            throw PipelineError.noFaces
        }
        // A paste that did not land leaves the base face on the picture.
        // The recorded choice has to follow that picture.
        let choices = BestBaseSelector.choicesMatchingPicture(
            choices: automaticChoices,
            base: base,
            skippedPeople: Set(rendered.skippedPeople)
        )

        let visible = matched
            .filter { $0.appearance[base] != nil }
            .sorted { lhs, rhs in
                let left = faces[base][lhs.appearance[base]!].visionBox.x
                let right = faces[base][rhs.appearance[base]!].visionBox.x
                return left < right
            }

        let people = visible.map { person -> ReviewPerson in
            let baseFace = faces[base][person.appearance[base]!]
            let hotspot = topLeftNormalized(baseFace.visionBox)
            let previewWindow = paddedFaceBox(baseFace.pixelEllipse, image: images[base])
            // The base face is always a choice, even when every other shot is a poor match.
            var shotsForPerson = Set(person.appearance.keys)
            shotsForPerson.insert(base)
            let versions = shotsForPerson.sorted().compactMap { shot -> FaceVersion? in
                guard let faceIndex = person.appearance[shot] else { return nil }
                let face = faces[shot][faceIndex]
                let swap = swaps.first { $0.personID == person.id && $0.shotIndex == shot }
                let canUse = shot == base || swap?.acceptable == true
                let thumbnail = faceThumbnailJPEG(
                    image: images[shot],
                    face: face,
                    window: previewWindow,
                    homography: canUse ? (swap?.homography ?? .identity) : .identity,
                    mesh: canUse ? (swap?.mesh ?? []) : [],
                    placement: swap?.placement ?? .identity,
                    warp: shot != base && canUse
                )
                return FaceVersion(
                    shotIndex: shot,
                    score: face.score,
                    thumbnailJPEG: thumbnail,
                    canUse: canUse
                )
            }
            return ReviewPerson(id: person.id, hotspot: hotspot, versions: versions)
        }

        let shotJPEGs = images.compactMap { ImageCoding.jpegData($0, quality: 0.92) }
        guard shotJPEGs.count == images.count else { throw PipelineError.noFaces }
        let shots = images.enumerated().map { index, image in
            ReviewShot(
                index: index,
                thumbnailJPEG: ImageCoding.thumbnailJPEG(image, maxPixel: 280, quality: 0.75) ?? Data()
            )
        }

        var notes: [String] = []
        if photosWithFaces == 1 {
            notes.append("Faces showed up in only one photo, so nothing was swapped.")
        }
        if alignmentFailures > 0 {
            notes.append("Some shots could not be lined up, so those faces stayed as they are.")
        }
        if poorMatches > 0 || rendered.skippedSwaps > 0 {
            notes.append("A face that could not be lined up on the group was left as it is in the base photo.")
        }

        return PipelineOutput(
            plan: CompositingPlan(
                shotJPEGs: shotJPEGs,
                sourceDatas: datas,
                baseIndex: base,
                swaps: swaps
            ),
            people: people,
            shots: shots,
            baseShotIndex: base,
            choices: choices,
            automaticChoices: automaticChoices,
            resultJPEG: rendered.jpeg,
            note: notes.isEmpty ? nil : notes.joined(separator: " ")
        )
    }

    /// The picture written to the photo library. Preview swaps are scaled up
    /// onto the original files. The long side is not capped at the preview size.
    static func fullResolutionJPEG(plan: CompositingPlan, choices: [Int: Int]) -> Data? {
        let started = CFAbsoluteTimeGetCurrent()
        let fulls = plan.sourceDatas.compactMap { ImageCoding.image(data: $0, maxPixel: saveMaxPixel) }
        let previews = plan.shotJPEGs.compactMap { ImageCoding.image(fromJPEG: $0) }
        guard fulls.count == plan.sourceDatas.count, previews.count == fulls.count,
              previews.indices.contains(plan.baseIndex) else {
            return nil
        }
        let scaled = plan.swaps.map { swap in
            scale(swap, basePreview: previews[plan.baseIndex], baseFull: fulls[plan.baseIndex], donorPreview: previews[swap.shotIndex], donorFull: fulls[swap.shotIndex])
        }
        guard let rendered = FaceCompositor.render(
            images: fulls,
            baseIndex: plan.baseIndex,
            swaps: scaled,
            choices: choices
        ) else { return nil }
        print(String(format: "BestFace save %.3fs", CFAbsoluteTimeGetCurrent() - started))
        return rendered.jpeg
    }

    private static func scale(
        _ swap: PreparedSwap,
        basePreview: CGImage,
        baseFull: CGImage,
        donorPreview: CGImage,
        donorFull: CGImage
    ) -> PreparedSwap {
        let baseX = Double(baseFull.width) / Double(max(basePreview.width, 1))
        let baseY = Double(baseFull.height) / Double(max(basePreview.height, 1))
        let donorX = Double(donorFull.width) / Double(max(donorPreview.width, 1))
        let donorY = Double(donorFull.height) / Double(max(donorPreview.height, 1))
        let scaleBase = Homography2D(m: [baseX, 0, 0, 0, baseY, 0, 0, 0, 1])
        let undoDonor = Homography2D(m: [1 / donorX, 0, 0, 0, 1 / donorY, 0, 0, 0, 1])
        var scaled = swap
        scaled.homography = scaleBase.multiplied(by: swap.homography.multiplied(by: undoDonor))
        scaled.placement = .identity
        // Full size uses the same single warp. A mesh fitted on the preview is not scaled.
        scaled.mesh = []
        scaled.maskContour = swap.maskContour.map { Point2D(x: $0.x * baseX, y: $0.y * baseY) }
        scaled.destinationBox = Rect2D(
            x: swap.destinationBox.x * baseX,
            y: swap.destinationBox.y * baseY,
            width: swap.destinationBox.width * baseX,
            height: swap.destinationBox.height * baseY
        )
        scaled.skinHoles = swap.skinHoles.map {
            Rect2D(x: $0.x * baseX, y: $0.y * baseY, width: $0.width * baseX, height: $0.height * baseY)
        }
        return scaled
    }

    /// How far this face's eyes and nose miss the same person in the other shots.
    /// Nil when there is nothing to compare.
    private static func alignmentResidual(of face: ReadFace, against others: [ReadFace]) -> Double? {
        var best: Double?
        for other in others {
            let pair = face.landmarks.anchorCorrespondence(with: other.landmarks)
            guard pair.source.count >= 2,
                  let similarity = FaceAlignmentMath.similarity(from: pair.source, to: pair.destination) else {
                continue
            }
            let residual = FaceAlignmentMath.meanResidual(
                similarity.apply,
                source: pair.source,
                destination: pair.destination
            )
            if best == nil || residual < best! {
                best = residual
            }
        }
        return best
    }

    private static func prepareSwap(
        personID: Int,
        shot: Int,
        donor: ReadFace,
        baseFace: ReadFace
    ) -> PreparedSwap {
        // Eyes, eyebrows, and the nose only. The jaw and mouth move when the
        // mouth opens, and a fit that includes them pulls a dropped chin up
        // onto a closed-mouth base.
        let pair = donor.landmarks.anchorCorrespondence(with: baseFace.landmarks)
        var homography: Homography2D
        let residual: Double
        if let similarity = FaceAlignmentMath.similarity(from: pair.source, to: pair.destination), pair.source.count >= 2 {
            homography = similarity.asHomography
            residual = FaceAlignmentMath.meanResidual(similarity.apply, source: pair.source, destination: pair.destination)
        } else {
            let boxFit = FaceAlignmentMath.similarityMatching(
                sourceBox: donor.pixelEllipse,
                to: baseFace.pixelEllipse
            )
            homography = boxFit.asHomography
            residual = 0
        }
        var lockedToEyes = false
        if let error = FaceAlignmentMath.eyeScaleError(
            homography: homography,
            donorLeft: donor.landmarks.leftEye,
            donorRight: donor.landmarks.rightEye,
            baseLeft: baseFace.landmarks.leftEye,
            baseRight: baseFace.landmarks.rightEye
        ), error > FaceAlignmentMath.maximumEyeScaleError,
           let locked = FaceAlignmentMath.lockingEyes(
            donorLeft: donor.landmarks.leftEye,
            donorRight: donor.landmarks.rightEye,
            baseLeft: baseFace.landmarks.leftEye,
            baseRight: baseFace.landmarks.rightEye
           ) {
            homography = locked
            lockedToEyes = true
        }
        let scaleOK: Bool
        if let error = FaceAlignmentMath.eyeScaleError(
            homography: homography,
            donorLeft: donor.landmarks.leftEye,
            donorRight: donor.landmarks.rightEye,
            baseLeft: baseFace.landmarks.leftEye,
            baseRight: baseFace.landmarks.rightEye
        ) {
            scaleOK = error <= FaceAlignmentMath.maximumEyeScaleError
        } else {
            scaleOK = false
        }
        // One warp for the whole face. A mesh is kept only when it cannot fold
        // and it barely differs from that warp. An eye-locked fit stays a single
        // similarity so the mesh cannot scale the face back up.
        let mesh = lockedToEyes ? [] : FaceAlignmentMath.meshForCompositing(
            source: pair.source,
            destination: pair.destination,
            global: homography,
            faceWidth: baseFace.pixelEllipse.width
        )
        let placement = Homography2D.identity
        let hasEyes = donor.landmarks.leftEye != nil && donor.landmarks.rightEye != nil
            && baseFace.landmarks.leftEye != nil && baseFace.landmarks.rightEye != nil
        let upright: Bool
        if let left = donor.landmarks.leftEye, let right = donor.landmarks.rightEye {
            upright = FaceAlignmentMath.keepsUpright(homography, leftEye: left, rightEye: right)
        } else {
            upright = false
        }
        // A face turned away has a much narrower gap between the eyes.
        let lookingAtCamera: Bool
        if let donorSpacing = donor.eyeSpacing, let baseSpacing = baseFace.eyeSpacing, baseSpacing > 0.04 {
            lookingAtCamera = donorSpacing > baseSpacing * 0.62
        } else {
            lookingAtCamera = hasEyes
        }
        // Upper-face anchors only. Jaw points move when someone smiles, so they
        // must not mark an otherwise lined-up face as a poor match.
        let anchors = donor.landmarks.anchorCorrespondence(with: baseFace.landmarks)
        let acceptable = hasEyes
            && lookingAtCamera
            && upright
            && scaleOK
            && FaceAlignmentMath.landsOnFeatures(
                source: anchors.source,
                destination: anchors.destination,
                homography: homography,
                faceWidth: baseFace.pixelEllipse.width
            )
        let alignedDonorJaw = donor.landmarks.jaw.map { homography.apply($0) }
        let contour = baseFace.landmarks.skinOutline(coveringLowerJaw: alignedDonorJaw)
        return PreparedSwap(
            personID: personID,
            shotIndex: shot,
            homography: homography,
            placement: placement,
            mesh: mesh,
            maskContour: contour.count >= 3 ? contour : [],
            destinationBox: baseFace.pixelEllipse,
            residual: residual,
            acceptable: acceptable,
            round4Blend: false,
            skinHoles: skinHoles(for: baseFace)
        )
    }

    /// Eyes and the mouth interior. Skin color is measured beside them, not on them.
    private static func skinHoles(for face: ReadFace) -> [Rect2D] {
        let faceWidth = max(face.pixelEllipse.width, 8)
        var holes: [Rect2D] = []
        let eyeRadius = faceWidth * 0.18
        for eye in [face.landmarks.leftEye, face.landmarks.rightEye] {
            guard let eye else { continue }
            holes.append(Rect2D(
                x: eye.x - eyeRadius,
                y: eye.y - eyeRadius,
                width: eyeRadius * 2,
                height: eyeRadius * 2
            ))
        }
        if let left = face.landmarks.mouthLeft, let right = face.landmarks.mouthRight {
            let mouthWidth = max(8, right.x - left.x)
            let center = face.landmarks.mouthCenter ?? Point2D(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
            let holeWidth = mouthWidth * 0.62
            let holeHeight = mouthWidth * 0.34
            holes.append(Rect2D(
                x: center.x - holeWidth / 2,
                y: center.y - holeHeight / 2,
                width: holeWidth,
                height: holeHeight
            ))
        }
        return holes
    }

    private static func paddedFaceBox(_ box: Rect2D, image: CGImage) -> Rect2D {
        let padX = box.width * 0.35
        let padY = box.height * 0.45
        let minX = max(0, box.x - padX)
        let minY = max(0, box.y - padY)
        let maxX = min(Double(image.width), box.maxX + padX)
        let maxY = min(Double(image.height), box.maxY + padY)
        return Rect2D(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// The base shot is cropped upright from its own pixels. A usable alternate
    /// is warped into that same frame. Anything we will not paste is cropped
    /// from the shot itself, so a bad warp cannot turn the thumbnail over.
    private static func faceThumbnailJPEG(
        image: CGImage,
        face: ReadFace,
        window: Rect2D,
        homography: Homography2D,
        mesh: [MeshTriangle],
        placement: Homography2D,
        warp: Bool
    ) -> Data {
        if warp {
            return alignedFaceThumbnail(
                image: image,
                window: window,
                homography: homography,
                mesh: mesh,
                placement: placement
            )
        }
        let box = paddedFaceCrop(topLeftNormalized(face.visionBox))
        return ImageCoding.cropThumbnail(image, normalizedTopLeft: box, maxPixel: 220) ?? Data()
    }

    private static func alignedFaceThumbnail(
        image: CGImage,
        window: Rect2D,
        homography: Homography2D,
        mesh: [MeshTriangle],
        placement: Homography2D
    ) -> Data {
        FaceBlend.alignedThumbnail(
            source: image,
            crop: window,
            homography: homography,
            mesh: mesh,
            placement: placement,
            side: 200
        ) ?? Data()
    }

    /// A short appearance vector for one face, so two nearby people are not swapped.
    private static func appearancePrint(image: CGImage, face: ReadFace) -> [Double] {
        let box = paddedFaceCrop(topLeftNormalized(face.visionBox))
        let pixel = CGRect(
            x: box.x * Double(image.width),
            y: box.y * Double(image.height),
            width: box.width * Double(image.width),
            height: box.height * Double(image.height)
        ).integral
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let crop = pixel.intersection(bounds)
        guard crop.width > 8, crop.height > 8, let faceImage = image.cropping(to: crop) else { return [] }
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: faceImage, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first as? VNFeaturePrintObservation,
              observation.elementCount > 0 else {
            return []
        }
        let values: [Double]
        if observation.elementType == .float {
            values = observation.data.withUnsafeBytes { raw in
                let floats = raw.bindMemory(to: Float.self)
                return floats.prefix(observation.elementCount).map(Double.init)
            }
        } else if observation.elementType == .double {
            values = observation.data.withUnsafeBytes { raw in
                let doubles = raw.bindMemory(to: Double.self)
                return Array(doubles.prefix(observation.elementCount))
            }
        } else {
            return []
        }
        let length = values.reduce(0.0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0.000_01 else { return [] }
        return values.map { $0 / length }
    }

    private static func alignedFeatures(
        _ face: ReadFace,
        in image: CGImage,
        warp: simd_float3x3,
        reference: CGImage
    ) -> FaceFeatures {
        let width = Double(image.width)
        let height = Double(image.height)
        let center = Point2D(x: face.visionBox.midX * width, y: face.visionBox.midY * height)
        let mapped = ImageAlignment.apply(warp, to: center)
        let left = ImageAlignment.apply(warp, to: Point2D(x: face.visionBox.x * width, y: center.y))
        let right = ImageAlignment.apply(warp, to: Point2D(x: face.visionBox.maxX * width, y: center.y))
        return FaceFeatures(
            x: mapped.x / Double(reference.width),
            y: mapped.y / Double(reference.height),
            width: left.distance(to: right) / Double(reference.width),
            height: face.visionBox.height * height / Double(reference.height),
            eyeSpacing: face.eyeSpacing
        )
    }
}

/// Vision boxes grow upward from the bottom left. SwiftUI grows downward from the top left.
func topLeftNormalized(_ visionBox: Rect2D) -> Rect2D {
    Rect2D(
        x: visionBox.x,
        y: 1 - (visionBox.y + visionBox.height),
        width: visionBox.width,
        height: visionBox.height
    )
}

func paddedFaceCrop(_ rect: Rect2D) -> Rect2D {
    let padX = rect.width * 0.35
    let padY = rect.height * 0.45
    let minX = max(0, rect.x - padX)
    let minY = max(0, rect.y - padY)
    let maxX = min(1, rect.maxX + padX)
    let maxY = min(1, rect.maxY + padY)
    return Rect2D(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
}

func scorePercent(_ value: Double) -> String {
    "\(Int((value * 100).rounded()))"
}
