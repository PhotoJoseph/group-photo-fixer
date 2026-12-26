import CoreGraphics
import CoreImage
import Foundation
import Vision

/// One face found in a single photo, before it is matched to the other shots.
struct ReadFace: Sendable {
    /// Normalized Vision box. Origin is the bottom left and Y grows upward.
    var visionBox: Rect2D
    var score: FaceScore
    var eyeSpacing: Double?
    /// Feather-mask ellipse in this photo's pixels. Same bottom-left space as Core Image.
    var pixelEllipse: Rect2D
    /// Eyes, nose, mouth, jaw, and forehead in this photo's pixels. Y grows upward.
    var landmarks: FaceLandmarkMap
}

enum FaceReading {
    /// Faces smaller than this, relative to the photo width, are too unreliable to swap.
    static let minimumFaceWidth = 0.025

    static func read(image: CGImage) -> [ReadFace] {
        let pixelWidth = Double(image.width)
        let pixelHeight = Double(image.height)
        guard pixelWidth > 1, pixelHeight > 1 else { return [] }

        let observations = landmarkObservations(in: image)
        let detectorFaces = smileAndBlinkFeatures(in: image)

        let faces = observations.compactMap { observation -> ReadFace? in
            let box = observation.boundingBox
            let vision = Rect2D(
                x: Double(box.origin.x),
                y: Double(box.origin.y),
                width: Double(box.width),
                height: Double(box.height)
            )
            guard vision.width >= minimumFaceWidth, vision.height >= minimumFaceWidth else { return nil }

            let pixel = CGRect(
                x: CGFloat(vision.x * pixelWidth),
                y: CGFloat(vision.y * pixelHeight),
                width: CGFloat(vision.width * pixelWidth),
                height: CGFloat(vision.height * pixelHeight)
            )
            let feature = nearestFeature(to: pixel, in: detectorFaces)
            let regions = observation.landmarks
            let smile = LandmarkGeometry.smileScore(outerLip: points(regions?.outerLips))
            let leftOpen = LandmarkGeometry.eyeOpenScore(eye: points(regions?.leftEye))
            let rightOpen = LandmarkGeometry.eyeOpenScore(eye: points(regions?.rightEye))
            let measurements = FaceMeasurements(
                landmarkSmile: smile,
                detectorHasSmile: feature.map { $0.hasSmile },
                landmarkEyeOpenness: FaceScoring.combinedEyeOpenness(leftOpen, rightOpen),
                leftEyeClosed: feature.map { $0.leftEyeClosed },
                rightEyeClosed: feature.map { $0.rightEyeClosed }
            )
            let ellipse = pixel.insetBy(dx: pixel.width * 0.08, dy: pixel.height * 0.05)
            guard ellipse.width > 2, ellipse.height > 2 else { return nil }

            let eyeSpacing = LandmarkGeometry.eyeSpacing(
                leftEye: points(regions?.leftEye),
                rightEye: points(regions?.rightEye)
            )
            return ReadFace(
                visionBox: vision,
                score: FaceScoring.score(measurements),
                eyeSpacing: eyeSpacing,
                pixelEllipse: Rect2D(
                    x: Double(ellipse.minX),
                    y: Double(ellipse.minY),
                    width: Double(ellipse.width),
                    height: Double(ellipse.height)
                ),
                landmarks: landmarkMap(
                    regions: regions,
                    box: vision,
                    pixelWidth: pixelWidth,
                    pixelHeight: pixelHeight
                )
            )
        }

        let found = faces.isEmpty
            ? facesFromDetector(detectorFaces, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
            : faces
        return found
            .sorted { ($0.visionBox.width * $0.visionBox.height) > ($1.visionBox.width * $1.visionBox.height) }
            .prefix(12)
            .map { $0 }
    }

    /// True when a hand sits on that face. A peace sign in front of the face counts.
    /// The points have to land in the inner part of the box, so a hand beside the
    /// shoulder does not.
    static func handsCovering(image: CGImage, faces: [ReadFace]) -> [Bool] {
        guard !faces.isEmpty else { return [] }
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 6
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil else {
            return Array(repeating: false, count: faces.count)
        }
        var points: [Point2D] = []
        for observation in request.results ?? [] {
            guard let recognized = try? observation.recognizedPoints(.all) else { continue }
            for (_, point) in recognized where point.confidence > 0.25 {
                points.append(Point2D(x: Double(point.location.x), y: Double(point.location.y)))
            }
        }
        return faces.map { face in
            let inset = 0.08
            let box = Rect2D(
                x: face.visionBox.x + face.visionBox.width * inset,
                y: face.visionBox.y + face.visionBox.height * inset,
                width: face.visionBox.width * (1 - inset * 2),
                height: face.visionBox.height * (1 - inset * 2)
            )
            let hits = points.reduce(0) { count, point in count + (box.contains(point) ? 1 : 0) }
            return hits >= 2
        }
    }

    private static func landmarkObservations(in image: CGImage) -> [VNFaceObservation] {
        var revisions = [VNDetectFaceLandmarksRequest.currentRevision]
        for older in [VNDetectFaceLandmarksRequestRevision3, VNDetectFaceLandmarksRequestRevision2] where !revisions.contains(older) {
            revisions.append(older)
        }
        for revision in revisions {
            if let faces = performLandmarks(on: image, revision: revision) {
                return faces
            }
        }
        // The landmark model could not start. The caller uses the smile and
        // blink detector instead, so a photo is still produced.
        return []
    }

    private static func performLandmarks(on image: CGImage, revision: Int) -> [VNFaceObservation]? {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = revision
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
            return request.results ?? []
        } catch {
            return nil
        }
    }

    /// Used when Vision cannot run. Boxes are in the same bottom-left pixel space as Core Image.
    private static func facesFromDetector(
        _ features: [CIFaceFeature],
        pixelWidth: Double,
        pixelHeight: Double
    ) -> [ReadFace] {
        features.compactMap { feature in
            let bounds = feature.bounds
            let minX = max(0, Double(bounds.minX))
            let minY = max(0, Double(bounds.minY))
            let maxX = min(pixelWidth, Double(bounds.maxX))
            let maxY = min(pixelHeight, Double(bounds.maxY))
            let width = maxX - minX
            let height = maxY - minY
            guard width > 2, height > 2 else { return nil }
            let vision = Rect2D(
                x: minX / pixelWidth,
                y: minY / pixelHeight,
                width: width / pixelWidth,
                height: height / pixelHeight
            )
            guard vision.width >= minimumFaceWidth, vision.height >= minimumFaceWidth else { return nil }
            let ellipse = CGRect(x: minX, y: minY, width: width, height: height)
                .insetBy(dx: width * 0.08, dy: height * 0.05)
            guard ellipse.width > 2, ellipse.height > 2 else { return nil }
            let spacing: Double?
            if feature.hasLeftEyePosition, feature.hasRightEyePosition {
                let dx = Double(feature.leftEyePosition.x - feature.rightEyePosition.x)
                let dy = Double(feature.leftEyePosition.y - feature.rightEyePosition.y)
                spacing = (dx * dx + dy * dy).squareRoot() / width
            } else {
                spacing = nil
            }
            return ReadFace(
                visionBox: vision,
                score: FaceScoring.score(FaceMeasurements(
                    detectorHasSmile: feature.hasSmile,
                    leftEyeClosed: feature.leftEyeClosed,
                    rightEyeClosed: feature.rightEyeClosed
                )),
                eyeSpacing: spacing,
                pixelEllipse: Rect2D(
                    x: Double(ellipse.minX),
                    y: Double(ellipse.minY),
                    width: Double(ellipse.width),
                    height: Double(ellipse.height)
                ),
                landmarks: .empty
            )
        }
    }

    /// Turns Vision's face-box points into pixels that line up with Core Image.
    private static func landmarkMap(
        regions: VNFaceLandmarks2D?,
        box: Rect2D,
        pixelWidth: Double,
        pixelHeight: Double
    ) -> FaceLandmarkMap {
        func pixels(_ normalized: [Point2D]) -> [Point2D] {
            normalized.map { point in
                Point2D(
                    x: (box.x + point.x * box.width) * pixelWidth,
                    y: (box.y + point.y * box.height) * pixelHeight
                )
            }
        }
        let leftEyePoints = pixels(points(regions?.leftEye))
        let rightEyePoints = pixels(points(regions?.rightEye))
        let leftEye = LandmarkGeometry.center(leftEyePoints)
        let rightEye = LandmarkGeometry.center(rightEyePoints)
        let nosePoints = pixels(points(regions?.nose))
        let noseCrest = pixels(points(regions?.noseCrest))
        // The bridge stays put when the mouth opens. The tip does not.
        let nose = noseCrest.max(by: { $0.y < $1.y }) ?? nosePoints.max(by: { $0.y < $1.y })
        let lips = pixels(points(regions?.outerLips))
        let mouthLeft = lips.min(by: { $0.x < $1.x })
        let mouthRight = lips.max(by: { $0.x < $1.x })
        let mouthBottom = lips.min(by: { $0.y < $1.y })
        let mouthCenter = LandmarkGeometry.center(lips)
        let jaw = FaceLandmarkMap.resample(pixels(points(regions?.faceContour)), count: 24)
        let leftEyebrow = LandmarkGeometry.center(pixels(points(regions?.leftEyebrow)))
        let rightEyebrow = LandmarkGeometry.center(pixels(points(regions?.rightEyebrow)))
        var foreheadLeft: Point2D?
        var foreheadCenter: Point2D?
        var foreheadRight: Point2D?
        if let leftEye, let rightEye {
            let forehead = FaceLandmarkMap.forehead(leftEye: leftEye, rightEye: rightEye, nose: nose)
            foreheadLeft = forehead.left
            foreheadCenter = forehead.center
            foreheadRight = forehead.right
        }
        return FaceLandmarkMap(
            leftEye: leftEye,
            rightEye: rightEye,
            nose: nose,
            mouthLeft: mouthLeft,
            mouthRight: mouthRight,
            mouthBottom: mouthBottom,
            mouthCenter: mouthCenter,
            jaw: jaw.count >= 5 ? jaw : [],
            foreheadLeft: foreheadLeft,
            foreheadCenter: foreheadCenter,
            foreheadRight: foreheadRight,
            leftEyebrow: leftEyebrow,
            rightEyebrow: rightEyebrow
        )
    }

    private static func smileAndBlinkFeatures(in image: CGImage) -> [CIFaceFeature] {
        let ciImage = CIImage(cgImage: image)
        let detector = CIDetector(
            ofType: CIDetectorTypeFace,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let options: [String: Any] = [
            CIDetectorSmile: true,
            CIDetectorEyeBlink: true
        ]
        return (detector?.features(in: ciImage, options: options) as? [CIFaceFeature]) ?? []
    }

    private static func nearestFeature(to face: CGRect, in features: [CIFaceFeature]) -> CIFaceFeature? {
        let limit = max(face.width, face.height) * 0.75
        var best: (feature: CIFaceFeature, distance: CGFloat)?
        for feature in features {
            let dx = feature.bounds.midX - face.midX
            let dy = feature.bounds.midY - face.midY
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance <= limit else { continue }
            if best == nil || distance < best!.distance {
                best = (feature, distance)
            }
        }
        return best?.feature
    }

    private static func points(_ region: VNFaceLandmarkRegion2D?) -> [Point2D] {
        guard let region, region.pointCount > 0 else { return [] }
        return (0..<region.pointCount).map { index in
            let point = region.normalizedPoints[index]
            return Point2D(x: Double(point.x), y: Double(point.y))
        }
    }
}
