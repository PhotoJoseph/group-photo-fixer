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

        var toBase: [simd_float3x3] = []
        for warp in toReference {
            if let combined = ImageAlignment.shotToBase(shot: warp, base: toReference[base]) {
                toBase.append(combined)
            } else {
                alignmentFailures += 1
                toBase.append(ImageAlignment.identity)
            }
        }

        var anchors: [Int: BaseFaceAnchor] = [:]
        var regions: [SwapRegion] = []
        var usable = scores
        let baseSize = CGSize(width: CGFloat(images[base].width), height: CGFloat(images[base].height))

        for person in matched {
            guard let baseFaceIndex = person.appearance[base] else {
                for shot in usable.indices where person.id < usable[shot].count {
                    usable[shot][person.id] = nil
                }
                continue
            }
            let baseEllipse = faces[base][baseFaceIndex].pixelEllipse
            let anchor = BaseFaceAnchor(center: baseEllipse.center, width: baseEllipse.width)
            anchors[person.id] = anchor

            for (shot, faceIndex) in person.appearance where shot != base {
                let ellipse = ImageAlignment.transformedEllipse(faces[shot][faceIndex].pixelEllipse, by: toBase[shot])
                if FaceCompositor.regionIsUsable(ellipse, near: anchor, imageSize: baseSize) {
                    regions.append(SwapRegion(personID: person.id, shotIndex: shot, ellipse: ellipse))
                } else {
                    usable[shot][person.id] = nil
                }
            }
        }

        let choices = BestBaseSelector.bestShotPerPerson(scores: usable)
        let homographies = toBase.map { Homography(matrix: $0) }
        progress("Blending the best faces…")
        guard let rendered = FaceCompositor.render(
            images: images,
            baseIndex: base,
            homographies: homographies,
            regions: regions,
            anchors: anchors,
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
            let hotspot = topLeftNormalized(faces[base][person.appearance[base]!].visionBox)
            let versions = person.appearance.keys.sorted().map { shot -> FaceVersion in
                let face = faces[shot][person.appearance[shot]!]
                let crop = paddedFaceCrop(topLeftNormalized(face.visionBox))
                let thumbnail = ImageCoding.cropThumbnail(images[shot], normalizedTopLeft: crop, maxPixel: 200) ?? Data()
                let canUse = shot == base || regions.contains { $0.personID == person.id && $0.shotIndex == shot }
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
        if rendered.skippedSwaps > 0 {
            notes.append("A face that didn't land in the right place was left unchanged.")
        }

        return PipelineOutput(
            plan: CompositingPlan(
                shotJPEGs: shotJPEGs,
                baseIndex: base,
                homographiesToBase: homographies,
                regions: regions,
                baseFaces: anchors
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
