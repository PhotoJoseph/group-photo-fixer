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

            return ReadFace(
                visionBox: vision,
                score: FaceScoring.score(measurements),
                eyeSpacing: LandmarkGeometry.eyeSpacing(
                    leftEye: points(regions?.leftEye),
                    rightEye: points(regions?.rightEye)
                ),
                pixelEllipse: Rect2D(
                    x: Double(ellipse.minX),
                    y: Double(ellipse.minY),
                    width: Double(ellipse.width),
                    height: Double(ellipse.height)
                )
            )
        }

        return faces
            .sorted { ($0.visionBox.width * $0.visionBox.height) > ($1.visionBox.width * $1.visionBox.height) }
            .prefix(12)
            .map { $0 }
    }

    private static func landmarkObservations(in image: CGImage) -> [VNFaceObservation] {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return request.results ?? []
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
