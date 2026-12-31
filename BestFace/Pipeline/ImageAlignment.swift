import CoreGraphics
import CoreImage
import Foundation
import simd
import Vision

/// Lines one photo up with another.
///
/// Vision's homography maps pixels of the photo the request was run on into the
/// target photo. Both spaces use pixels with the origin at the bottom left,
/// which is the same space Core Image uses.
enum ImageAlignment {
    static let identity = simd_float3x3(
        SIMD3<Float>(1, 0, 0),
        SIMD3<Float>(0, 1, 0),
        SIMD3<Float>(0, 0, 1)
    )

    /// Warp that takes points in `source` and lands them on `target`.
    static func homography(from source: CGImage, to target: CGImage) -> simd_float3x3? {
        let request = VNHomographicImageRegistrationRequest(targetedCGImage: target)
        let handler = VNImageRequestHandler(cgImage: source, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        return (request.results?.first as? VNImageHomographicAlignmentObservation)?.warpTransform
    }

    static func inverted(_ matrix: simd_float3x3) -> simd_float3x3? {
        let determinant = simd_determinant(matrix)
        guard determinant.isFinite, abs(determinant) > 0.000_01 else { return nil }
        return simd_inverse(matrix)
    }

    /// `shot` and `base` both map into the same reference photo (shot 0).
    /// The result maps the shot straight onto the base.
    static func shotToBase(shot: simd_float3x3, base: simd_float3x3) -> simd_float3x3? {
        guard let referenceToBase = inverted(base) else { return nil }
        return referenceToBase * shot
    }

    static func apply(_ matrix: simd_float3x3, to point: Point2D) -> Point2D {
        let vector = matrix * SIMD3<Float>(Float(point.x), Float(point.y), 1)
        let scale = abs(vector.z) < 0.000_01 ? Float(1) : vector.z
        return Point2D(x: Double(vector.x / scale), y: Double(vector.y / scale))
    }

    /// An ellipse does not stay an ellipse under a homography. For a burst the
    /// warp is almost a nudge, so the center and the axis lengths are enough.
    static func transformedEllipse(_ rect: Rect2D, by matrix: simd_float3x3) -> Rect2D {
        let center = apply(matrix, to: rect.center)
        let right = apply(matrix, to: Point2D(x: rect.maxX, y: rect.midY))
        let up = apply(matrix, to: Point2D(x: rect.midX, y: rect.maxY))
        let halfWidth = center.distance(to: right)
        let halfHeight = center.distance(to: up)
        return Rect2D(
            x: center.x - halfWidth,
            y: center.y - halfHeight,
            width: halfWidth * 2,
            height: halfHeight * 2
        )
    }

    static func warp(_ image: CIImage, by matrix: simd_float3x3) -> CIImage {
        let extent = image.extent
        func project(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let vector = matrix * SIMD3<Float>(Float(x), Float(y), 1)
            let scale = abs(vector.z) < 0.000_01 ? Float(1) : vector.z
            return CGPoint(x: CGFloat(vector.x / scale), y: CGFloat(vector.y / scale))
        }
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: project(extent.minX, extent.maxY)),
            "inputTopRight": CIVector(cgPoint: project(extent.maxX, extent.maxY)),
            "inputBottomLeft": CIVector(cgPoint: project(extent.minX, extent.minY)),
            "inputBottomRight": CIVector(cgPoint: project(extent.maxX, extent.minY))
        ])
    }
}

/// Nine numbers, column by column, so a homography can cross threads.
struct Homography: Sendable, Equatable {
    var columns: [Double]

    static let identity = Homography(matrix: ImageAlignment.identity)

    init(matrix: simd_float3x3) {
        let first = matrix.columns.0
        let second = matrix.columns.1
        let third = matrix.columns.2
        columns = [
            Double(first.x), Double(first.y), Double(first.z),
            Double(second.x), Double(second.y), Double(second.z),
            Double(third.x), Double(third.y), Double(third.z)
        ]
    }

    var matrix: simd_float3x3 {
        simd_float3x3(columns: (
            SIMD3(Float(columns[0]), Float(columns[1]), Float(columns[2])),
            SIMD3(Float(columns[3]), Float(columns[4]), Float(columns[5])),
            SIMD3(Float(columns[6]), Float(columns[7]), Float(columns[8]))
        ))
    }
}
