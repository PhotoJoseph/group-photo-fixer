import CoreGraphics
import Foundation
import simd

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
    /// Longest side of the working image. Full camera files are much larger
    /// than a phone can blend all at once.
    static let workingMaxPixel = 2400

    static func events(from datas: [Data]) -> AsyncStream<PipelineEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let output = try make(from: datas) { message in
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

    static func make(from datas: [Data], progress: @escaping @Sendable (String) -> Void) throws -> PipelineOutput {
        guard datas.count >= 2 else { throw PipelineError.tooFew }
        guard datas.count <= 10 else { throw PipelineError.tooMany }

        progress("Reading the photos…")
        var images: [CGImage] = []
        for data in datas {
            try Task.checkCancellation()
            if let image = ImageCoding.image(data: data, maxPixel: workingMaxPixel) {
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
        var alignmentFailures = 0
        for (index, image) in images.enumerated() {
            try Task.checkCancellation()
            if index == 0 {
                toReference.append(ImageAlignment.identity)
                continue
            }
            if let warp = ImageAlignment.homography(from: image, to: images[0]) {
                toReference.append(warp)
            } else {
                alignmentFailures += 1
                toReference.append(ImageAlignment.identity)
            }
        }

        var features: [[FaceFeatures]] = []
        for index in images.indices {
            let warp = toReference[index]
            let shotFeatures = faces[index].map { face in
                alignedFeatures(face, in: images[index], warp: warp, reference: images[0])
            }
            features.append(shotFeatures)
        }
        let matched = FaceMatcher.match(shots: features)
        guard !matched.isEmpty else { throw PipelineError.noFaces }

        progress("Scoring smiles and eyes…")
        var scores = Array(
            repeating: Array(repeating: Optional<Double>.none, count: matched.count),
            count: images.count
        )
        for person in matched {
            for (shot, faceIndex) in person.appearance {
                scores[shot][person.id] = faces[shot][faceIndex].score.total
            }
        }
        guard let base = BestBaseSelector.selectBase(scores: scores) else { throw PipelineError.noFaces }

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

        let choices = BestBaseSelector.bestShotPerPerson(scores: usable)
        progress("Blending the best faces…")
        guard let rendered = FaceCompositor.render(
            images: images,
            baseIndex: base,
            swaps: swaps,
            choices: choices
        ) else {
            throw PipelineError.noFaces
        }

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
            let versions = person.appearance.keys.sorted().map { shot -> FaceVersion in
                let face = faces[shot][person.appearance[shot]!]
                let swap = swaps.first { $0.personID == person.id && $0.shotIndex == shot }
                let thumbnail = alignedFaceThumbnail(
                    image: images[shot],
                    window: previewWindow,
                    homography: swap?.homography ?? .identity,
                    mesh: swap?.mesh ?? [],
                    placement: swap?.placement ?? .identity
                )
                let canUse = shot == base || swap?.acceptable == true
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
                baseIndex: base,
                swaps: swaps
            ),
            people: people,
            shots: shots,
            baseShotIndex: base,
            choices: choices,
            automaticChoices: choices,
            resultJPEG: rendered.jpeg,
            note: notes.isEmpty ? nil : notes.joined(separator: " ")
        )
    }

    private static func prepareSwap(
        personID: Int,
        shot: Int,
        donor: ReadFace,
        baseFace: ReadFace
    ) -> PreparedSwap {
        let stable = donor.landmarks.stableCorrespondence(with: baseFace.landmarks)
        let pair = stable.source.count >= 3
            ? stable
            : donor.landmarks.correspondence(with: baseFace.landmarks)
        let fitted = FaceAlignmentMath.align(source: pair.source, destination: pair.destination)
        let homography: Homography2D
        let residual: Double
        if let fitted, pair.source.count >= 3 {
            homography = fitted.homography
            residual = fitted.residual
        } else {
            let boxFit = FaceAlignmentMath.similarityMatching(
                sourceBox: donor.pixelEllipse,
                to: baseFace.pixelEllipse
            )
            homography = boxFit.asHomography
            residual = 0
        }
        // One warp for the whole face. A mesh is kept only when it cannot fold
        // and it barely differs from that warp. An open mouth on a closed one fails this.
        let mesh = FaceAlignmentMath.meshForCompositing(
            source: pair.source,
            destination: pair.destination,
            global: homography,
            faceWidth: baseFace.pixelEllipse.width
        )
        let placement = Homography2D.identity
        let acceptable: Bool
        if pair.source.count >= 3 {
            acceptable = FaceAlignmentMath.isReliable(residual: residual, faceWidth: baseFace.pixelEllipse.width)
        } else {
            let scale = baseFace.pixelEllipse.width / max(donor.pixelEllipse.width, 1)
            acceptable = scale > 0.35 && scale < 3
        }
        let contour = baseFace.landmarks.maskContour()
        return PreparedSwap(
            personID: personID,
            shotIndex: shot,
            homography: homography,
            placement: placement,
            mesh: mesh,
            maskContour: contour.count >= 3 ? contour : [],
            destinationBox: baseFace.pixelEllipse,
            residual: residual,
            acceptable: acceptable
        )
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
