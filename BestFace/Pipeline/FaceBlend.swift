import CoreGraphics
import Foundation
import simd
import Vision

/// One face, already warped into the base photo's pixels. Y grows upward.
struct PreparedSwap: Sendable, Equatable {
    var personID: Int
    var shotIndex: Int
    /// Maps a donor pixel onto the base photo.
    var homography: Homography2D
    /// Maps a base pixel back into the landmark fit, before a small registration nudge.
    var placement: Homography2D
    var mesh: [MeshTriangle]
    /// Outline of the base face, including the forehead.
    var maskContour: [Point2D]
    var destinationBox: Rect2D
    var residual: Double
    var acceptable: Bool
}

/// Warps a donor face onto the base face and blends it through a soft contour mask.
enum FaceBlend {
    static func paste(base: CGImage, source: CGImage, swap: PreparedSwap) -> CGImage? {
        guard var canvas = PixelBuffer(image: base), let donor = PixelBuffer(image: source) else { return nil }
        let contour = swap.maskContour.count >= 3 ? swap.maskContour : ellipsePoints(swap.destinationBox)
        guard let bounds = pixelBounds(of: contour, insetBy: -swap.destinationBox.width * 0.45, image: canvas) else {
            return canvas.makeImage()
        }
        let faceWidth = max(swap.destinationBox.width, 1)
        let feather = max(2, Int((faceWidth * 0.055).rounded()))
        guard let warped = warp(donor: donor, into: bounds, swap: swap),
              var mask = rasterMask(contour: contour, bounds: bounds, width: warped.width, height: warped.height) else {
            return canvas.makeImage()
        }
        mask = blur(mask, width: warped.width, height: warped.height, radius: feather)
        blend(warped, mask: mask, onto: &canvas, bounds: bounds)
        return canvas.makeImage()
    }

    /// The donor face, warped into the base face's crop, so every candidate shares one framing.
    static func alignedThumbnail(
        source: CGImage,
        crop: Rect2D,
        homography: Homography2D,
        mesh: [MeshTriangle],
        placement: Homography2D,
        side: Int
    ) -> Data? {
        let swap = PreparedSwap(
            personID: 0,
            shotIndex: 0,
            homography: homography,
            placement: placement,
            mesh: mesh,
            maskContour: [],
            destinationBox: crop,
            residual: 0,
            acceptable: true
        )
        guard let donor = PixelBuffer(image: source),
              let warped = warp(donor: donor, into: crop, swap: swap) else {
            return nil
        }
        guard let image = warped.scaledImage(side: side) else { return nil }
        return ImageCoding.jpegData(image, quality: 0.82)
    }

    /// A small Vision registration on the face crops, folded into the landmark warp.
    /// The nudge is ignored when it would throw the face off the person.
    static func refinedPlacement(
        source: CGImage,
        base: CGImage,
        homography: Homography2D,
        mesh: [MeshTriangle],
        destinationBox: Rect2D
    ) -> Homography2D {
        let expanded = destinationBox.insetBy(fraction: -0.2)
        let window = rectInside(expanded, image: base)
        guard let patch = alignedThumbnailImage(
            source: source,
            crop: window,
            homography: homography,
            mesh: mesh,
            placement: .identity
        ),
              let basePatch = cropImage(base, yUp: window),
              patch.width > 16, basePatch.width > 16,
              let correction = ImageAlignment.homography(from: patch, to: basePatch) else {
            return .identity
        }
        let local = Homography2D(simd: correction)
        let width = Double(patch.width)
        let height = Double(patch.height)
        let corners = [
            Point2D(x: 0, y: 0),
            Point2D(x: width, y: 0),
            Point2D(x: width, y: height),
            Point2D(x: 0, y: height)
        ]
        let shift = corners.map { local.apply($0).distance(to: $0) }.max() ?? 0
        guard shift < max(width, height) * 0.18 else { return .identity }
        let toLocal = Homography2D.translation(-window.x, -window.y)
        let fromLocal = Homography2D.translation(window.x, window.y)
        return fromLocal.multiplied(by: local).multiplied(by: toLocal)
    }

    private static func alignedThumbnailImage(
        source: CGImage,
        crop: Rect2D,
        homography: Homography2D,
        mesh: [MeshTriangle],
        placement: Homography2D
    ) -> CGImage? {
        let swap = PreparedSwap(
            personID: 0, shotIndex: 0, homography: homography, placement: placement,
            mesh: mesh, maskContour: [], destinationBox: crop, residual: 0, acceptable: true
        )
        guard let donor = PixelBuffer(image: source) else { return nil }
        return warp(donor: donor, into: crop, swap: swap)?.makeImage()
    }

    private static func warp(donor: PixelBuffer, into bounds: Rect2D, swap: PreparedSwap) -> PixelBuffer? {
        let width = max(1, Int(bounds.width.rounded()))
        let height = max(1, Int(bounds.height.rounded()))
        guard width < 4000, height < 4000 else { return nil }
        var buffer = PixelBuffer(width: width, height: height)
        let placementInverse = swap.placement.inverted()
        for row in 0..<height {
            for column in 0..<width {
                let basePoint = Point2D(x: bounds.x + Double(column) + 0.5, y: bounds.y + Double(row) + 0.5)
                let landmarkPoint = placementInverse?.apply(basePoint) ?? basePoint
                let sourcePoint = FaceAlignmentMath.sourcePoint(
                    at: landmarkPoint,
                    mesh: swap.mesh,
                    fallback: swap.homography
                )
                buffer.set(column: column, yUpRow: row, color: donor.sample(x: sourcePoint.x, yUp: sourcePoint.y))
            }
        }
        return buffer
    }

    private static func rasterMask(contour: [Point2D], bounds: Rect2D, width: Int, height: Int) -> [Float]? {
        guard width > 0, height > 0 else { return nil }
        var mask = [Float](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width {
                let point = Point2D(x: bounds.x + Double(column) + 0.5, y: bounds.y + Double(row) + 0.5)
                if contains(point, polygon: contour) {
                    mask[row * width + column] = 1
                }
            }
        }
        return mask
    }

    private static func blur(_ mask: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        guard radius > 0 else { return mask }
        var current = mask
        for _ in 0..<3 {
            current = boxBlur(current, width: width, height: height, radius: radius, horizontal: true)
            current = boxBlur(current, width: width, height: height, radius: radius, horizontal: false)
        }
        return current
    }

    private static func boxBlur(_ mask: [Float], width: Int, height: Int, radius: Int, horizontal: Bool) -> [Float] {
        var output = [Float](repeating: 0, count: mask.count)
        let span = Double(radius * 2 + 1)
        if horizontal {
            for row in 0..<height {
                for column in 0..<width {
                    var sum = 0.0
                    for offset in -radius...radius {
                        let sample = min(width - 1, max(0, column + offset))
                        sum += Double(mask[row * width + sample])
                    }
                    output[row * width + column] = Float(sum / span)
                }
            }
        } else {
            for row in 0..<height {
                for column in 0..<width {
                    var sum = 0.0
                    for offset in -radius...radius {
                        let sample = min(height - 1, max(0, row + offset))
                        sum += Double(mask[sample * width + column])
                    }
                    output[row * width + column] = Float(sum / span)
                }
            }
        }
        return output
    }

    private static func blend(_ warped: PixelBuffer, mask: [Float], onto canvas: inout PixelBuffer, bounds: Rect2D) {
        let originX = Int(bounds.x.rounded())
        let originY = Int(bounds.y.rounded())
        for row in 0..<warped.height {
            for column in 0..<warped.width {
                let amount = Double(mask[row * warped.width + column])
                guard amount > 0.004 else { continue }
                let color = warped.color(column: column, yUpRow: row)
                let base = canvas.color(x: originX + column, yUp: originY + row)
                let mixed = PixelColor(
                    red: base.red + (color.red - base.red) * amount,
                    green: base.green + (color.green - base.green) * amount,
                    blue: base.blue + (color.blue - base.blue) * amount
                )
                canvas.set(x: originX + column, yUp: originY + row, color: mixed)
            }
        }
    }

    private static func contains(_ point: Point2D, polygon: [Point2D]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon.count - 1
        for index in polygon.indices {
            let current = polygon[index]
            let earlier = polygon[previous]
            let crosses = (current.y > point.y) != (earlier.y > point.y)
            if crosses {
                let xCross = (earlier.x - current.x) * (point.y - current.y) / (earlier.y - current.y) + current.x
                if point.x < xCross { inside.toggle() }
            }
            previous = index
        }
        return inside
    }

    private static func ellipsePoints(_ rect: Rect2D) -> [Point2D] {
        (0..<24).map { index in
            let angle = Double(index) / 24 * 2 * Double.pi
            return Point2D(
                x: rect.midX + cos(angle) * rect.width / 2,
                y: rect.midY + sin(angle) * rect.height / 2
            )
        }
    }

    private static func pixelBounds(of points: [Point2D], insetBy inset: Double, image: PixelBuffer) -> Rect2D? {
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        let rect = Rect2D(x: minX + inset, y: minY + inset, width: (maxX - minX) - inset * 2, height: (maxY - minY) - inset * 2)
        let minX = min(max(0, rect.x), Double(max(image.width - 1, 0)))
        let minY = min(max(0, rect.y), Double(max(image.height - 1, 0)))
        let maxX = min(max(minX + 1, rect.maxX), Double(image.width))
        let maxY = min(max(minY + 1, rect.maxY), Double(image.height))
        return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func rectInside(_ rect: Rect2D, image: CGImage) -> Rect2D {
        let minX = min(max(0, rect.x), Double(max(image.width - 1, 0)))
        let minY = min(max(0, rect.y), Double(max(image.height - 1, 0)))
        let maxX = min(max(minX + 1, rect.maxX), Double(image.width))
        let maxY = min(max(minY + 1, rect.maxY), Double(image.height))
        return Rect2D(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func cropImage(_ image: CGImage, yUp rect: Rect2D) -> CGImage? {
        let height = Double(image.height)
        let crop = CGRect(
            x: rect.x,
            y: height - rect.maxY,
            width: rect.width,
            height: rect.height
        ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard crop.width >= 2, crop.height >= 2 else { return nil }
        return image.cropping(to: crop)
    }
}

private struct PixelColor {
    var red: Double
    var green: Double
    var blue: Double
}

private struct PixelBuffer {
    var pixels: [UInt8]
    var width: Int
    var height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    init?(image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 1, height > 1 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // Row 0 of the buffer is the top of the photo. Vision pixels grow upward.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        self.pixels = pixels
        self.width = width
        self.height = height
    }

    func color(column: Int, yUpRow: Int) -> PixelColor {
        guard column >= 0, yUpRow >= 0, column < width, yUpRow < height else {
            return PixelColor(red: 0, green: 0, blue: 0)
        }
        let rowFromTop = height - 1 - yUpRow
        let index = (rowFromTop * width + column) * 4
        return PixelColor(
            red: Double(pixels[index]) / 255,
            green: Double(pixels[index + 1]) / 255,
            blue: Double(pixels[index + 2]) / 255
        )
    }

    func color(x: Int, yUp: Int) -> PixelColor {
        color(column: x, yUpRow: yUp)
    }

    mutating func set(column: Int, yUpRow: Int, color: PixelColor) {
        guard column >= 0, yUpRow >= 0, column < width, yUpRow < height else { return }
        let rowFromTop = height - 1 - yUpRow
        let index = (rowFromTop * width + column) * 4
        pixels[index] = UInt8(min(255, max(0, color.red * 255)).rounded())
        pixels[index + 1] = UInt8(min(255, max(0, color.green * 255)).rounded())
        pixels[index + 2] = UInt8(min(255, max(0, color.blue * 255)).rounded())
        pixels[index + 3] = 255
    }

    mutating func set(x: Int, yUp: Int, color: PixelColor) {
        set(column: x, yUpRow: yUp, color: color)
    }

    func sample(x: Double, yUp: Double) -> PixelColor {
        guard x >= 0, yUp >= 0, x < Double(width - 1), yUp < Double(height - 1) else {
            return PixelColor(red: 0, green: 0, blue: 0)
        }
        let x0 = Int(x)
        let y0 = Int(yUp)
        let xFrac = x - Double(x0)
        let yFrac = yUp - Double(y0)
        let a = color(column: x0, yUpRow: y0)
        let b = color(column: min(x0 + 1, width - 1), yUpRow: y0)
        let c = color(column: x0, yUpRow: min(y0 + 1, height - 1))
        let d = color(column: min(x0 + 1, width - 1), yUpRow: min(y0 + 1, height - 1))
        func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
            let bottom = a + (b - a) * xFrac
            let top = c + (d - c) * xFrac
            return bottom + (top - bottom) * yFrac
        }
        return PixelColor(
            red: mix(a.red, b.red, c.red, d.red),
            green: mix(a.green, b.green, c.green, d.green),
            blue: mix(a.blue, b.blue, c.blue, d.blue)
        )
    }

    func makeImage() -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    func scaledImage(side: Int) -> CGImage? {
        guard let image = makeImage() else { return nil }
        let scale = min(1, Double(side) / Double(max(width, height)))
        let outWidth = max(1, Int((Double(width) * scale).rounded()))
        let outHeight = max(1, Int((Double(height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        let drew = pixels.withUnsafeMutableBytes { raw -> CGImage? in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: outWidth,
                height: outHeight,
                bitsPerComponent: 8,
                bytesPerRow: outWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.interpolationQuality = .medium
            context.translateBy(x: 0, y: CGFloat(outHeight))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
            return context.makeImage()
        }
        return drew
    }

}

private extension Rect2D {
    func insetBy(fraction: Double) -> Rect2D {
        let dx = width * fraction
        let dy = height * fraction
        return Rect2D(x: x + dx, y: y + dy, width: width - dx * 2, height: height - dy * 2)
    }
}

private extension Homography2D {
    init(simd matrix: simd_float3x3) {
        let c0 = matrix.columns.0
        let c1 = matrix.columns.1
        let c2 = matrix.columns.2
        // simd stores columns. This type stores rows.
        self.init(m: [
            Double(c0.x), Double(c1.x), Double(c2.x),
            Double(c0.y), Double(c1.y), Double(c2.y),
            Double(c0.z), Double(c1.z), Double(c2.z)
        ])
    }

    static func translation(_ x: Double, _ y: Double) -> Homography2D {
        Homography2D(m: [1, 0, x, 0, 1, y, 0, 0, 1])
    }
}
