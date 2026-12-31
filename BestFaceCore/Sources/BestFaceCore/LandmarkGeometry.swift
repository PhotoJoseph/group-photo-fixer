import Foundation

/// Turns face-landmark polylines into the numbers `FaceScoring` understands.
/// Points are in the face box: X to the right, Y up, both roughly 0...1.
enum LandmarkGeometry {
    static func smileScore(outerLip: [Point2D]) -> Double? {
        guard outerLip.count >= 4,
              let left = outerLip.min(by: { $0.x < $1.x }),
              let right = outerLip.max(by: { $0.x < $1.x }),
              let lowest = outerLip.min(by: { $0.y < $1.y }) else {
            return nil
        }
        let cornerY = (left.y + right.y) / 2
        return FaceScoring.smileScore(
            cornerY: cornerY,
            lowestLipY: lowest.y,
            mouthWidth: right.x - left.x
        )
    }

    static func eyeOpenScore(eye: [Point2D]) -> Double? {
        guard eye.count >= 3,
              let minX = eye.map(\.x).min(),
              let maxX = eye.map(\.x).max(),
              let minY = eye.map(\.y).min(),
              let maxY = eye.map(\.y).max() else {
            return nil
        }
        return FaceScoring.eyeOpenScore(eyeHeight: maxY - minY, eyeWidth: maxX - minX)
    }

    /// Distance between the eye centers, already divided by face width because
    /// the points are normalized to the face box.
    static func eyeSpacing(leftEye: [Point2D], rightEye: [Point2D]) -> Double? {
        guard let left = center(leftEye), let right = center(rightEye) else { return nil }
        return abs(right.x - left.x)
    }

    static func center(_ points: [Point2D]) -> Point2D? {
        guard !points.isEmpty else { return nil }
        let count = Double(points.count)
        let x = points.reduce(0) { $0 + $1.x } / count
        let y = points.reduce(0) { $0 + $1.y } / count
        return Point2D(x: x, y: y)
    }
}
