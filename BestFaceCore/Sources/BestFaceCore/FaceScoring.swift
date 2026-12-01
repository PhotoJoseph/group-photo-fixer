import Foundation

/// Measurements collected on device. Any field can be missing when a detector
/// cannot see that part of the face.
struct FaceMeasurements: Equatable, Sendable {
    /// 0 is a flat or frowning mouth, 1 is a clear smile. From lip landmarks.
    var landmarkSmile: Double?
    /// Core Image's smile detector, when it ran.
    var detectorHasSmile: Bool?
    /// 0 is shut, 1 is wide open. From eye landmarks.
    var landmarkEyeOpenness: Double?
    /// Core Image's blink detector. Nil when that eye was not measured.
    var leftEyeClosed: Bool?
    var rightEyeClosed: Bool?

    init(
        landmarkSmile: Double? = nil,
        detectorHasSmile: Bool? = nil,
        landmarkEyeOpenness: Double? = nil,
        leftEyeClosed: Bool? = nil,
        rightEyeClosed: Bool? = nil
    ) {
        self.landmarkSmile = landmarkSmile
        self.detectorHasSmile = detectorHasSmile
        self.landmarkEyeOpenness = landmarkEyeOpenness
        self.leftEyeClosed = leftEyeClosed
        self.rightEyeClosed = rightEyeClosed
    }
}

struct FaceScore: Equatable, Sendable {
    /// 0...1
    var smile: Double
    /// 0...1
    var eyesOpen: Double
    /// The weaker of smile and eyes. A big smile with shut eyes cannot win.
    var total: Double
}

enum FaceScoring {
    /// Maps mouth-corner rise into a 0...1 smile.
    ///
    /// `cornerY` and `lowestLipY` share a coordinate space where Y grows upward.
    /// A smile lifts the corners above the bottom of the lip. The rise is divided
    /// by the mouth width so face size does not matter.
    /// A ratio of 0.15 (corners barely above the lip) scores 0.
    /// A ratio of 0.42 (a clear smile) scores 1.
    static func smileScore(cornerY: Double, lowestLipY: Double, mouthWidth: Double) -> Double {
        guard mouthWidth > 0.000_1 else { return 0 }
        let ratio = (cornerY - lowestLipY) / mouthWidth
        return clamp((ratio - 0.15) / (0.42 - 0.15), 0, 1)
    }

    /// Maps an eye's height divided by its width into a 0...1 openness.
    /// An aspect of 0.10 is shut. An aspect of 0.34 is wide open.
    static func eyeOpenScore(eyeHeight: Double, eyeWidth: Double) -> Double {
        guard eyeWidth > 0.000_1 else { return 0 }
        let aspect = eyeHeight / eyeWidth
        return clamp((aspect - 0.10) / (0.34 - 0.10), 0, 1)
    }

    static func combinedEyeOpenness(_ left: Double?, _ right: Double?) -> Double? {
        switch (left, right) {
        case let (left?, right?):
            return (left + right) / 2
        case let (left?, nil):
            return left
        case let (nil, right?):
            return right
        default:
            return nil
        }
    }

    static func score(_ measurements: FaceMeasurements) -> FaceScore {
        let smile = clamp(smileComponent(measurements), 0, 1)
        let eyes = clamp(eyesAllowingSmileSquint(eyeComponent(measurements), smile: smile, measurements: measurements), 0, 1)
        return FaceScore(smile: smile, eyesOpen: eyes, total: min(smile, eyes))
    }

    /// A blink that actually shuts the eyes stays a low score. A big smile that
    /// only narrows the eyes (they are still open) loses very little.
    private static func eyesAllowingSmileSquint(_ eyes: Double, smile: Double, measurements: FaceMeasurements) -> Double {
        let bothReportedShut = measurements.leftEyeClosed == true && measurements.rightEyeClosed == true
        // A detector blink on a real squint is ignored once the landmarks show the
        // eyes are still a little open. Both eyes reported shut, and a very low
        // landmark score, stay closed.
        let trulyClosed = eyes < 0.12 || (bothReportedShut && eyes < 0.28)
        guard !trulyClosed, smile >= 0.55, eyes < 0.35 else { return eyes }
        let openness = clamp((eyes - 0.10) / (0.32 - 0.10), 0, 1)
        return max(eyes, 0.78 + 0.14 * openness)
    }

    /// Landmark shape does most of the work. The smile detector breaks a tie
    /// when the two disagree, and it stands in when the lips could not be read.
    private static func smileComponent(_ measurements: FaceMeasurements) -> Double {
        let detectorScore: Double? = measurements.detectorHasSmile.map { $0 ? 1 : 0 }
        switch (measurements.landmarkSmile, detectorScore) {
        case let (landmark?, detector?):
            return 0.65 * clamp(landmark, 0, 1) + 0.35 * detector
        case let (landmark?, nil):
            return clamp(landmark, 0, 1)
        case let (nil, detector?):
            return detector > 0.5 ? 0.82 : 0.20
        case (nil, nil):
            return 0.35
        }
    }

    /// Landmarks give a continuous openness. A blink detector can only pull
    /// that number down, because a reported blink should not look "best".
    private static func eyeComponent(_ measurements: FaceMeasurements) -> Double {
        let openness: Double
        if let landmark = measurements.landmarkEyeOpenness {
            openness = clamp(landmark, 0, 1)
        } else if measurements.leftEyeClosed == false && measurements.rightEyeClosed == false {
            openness = 0.75
        } else {
            openness = 0.50
        }

        let leftClosed = measurements.leftEyeClosed == true
        let rightClosed = measurements.rightEyeClosed == true
        if leftClosed || rightClosed {
            let cap = (leftClosed && rightClosed) ? 0.12 : 0.45
            return min(openness, cap)
        }
        return openness
    }
}
