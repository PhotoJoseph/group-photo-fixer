#if !SWIFT_PACKAGE
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BestFace

/// A camera file whose pixels are stored rotated, with an orientation tag, must
/// come out the same way up as a file that was already stored upright. The
/// blended picture has to stay that way up too.
final class OrientationTests: XCTestCase {
    func testAPhotoStoredUpsideDownCompositesTheSameAsUprightPixels() throws {
        let upright = try XCTUnwrap(quadrants(width: 80, height: 64))
        let storedUpsideDown = try XCTUnwrap(rotated180(upright))
        let tagged = try XCTUnwrap(jpeg(storedUpsideDown, orientation: .down))

        let fromTagged = try XCTUnwrap(ImageCoding.image(fromJPEG: tagged))
        let fromWorkingSize = try XCTUnwrap(ImageCoding.image(data: tagged, maxPixel: 2400))
        XCTAssertEqual(fromTagged.width, upright.width)
        XCTAssertEqual(fromTagged.height, upright.height)

        let samples = [(10, 8), (68, 8), (10, 54), (68, 54)]
        for (x, y) in samples {
            let expected = rgba(upright, x: x, y: y)
            assertClose(rgba(fromTagged, x: x, y: y), expected, label: "loaded \(x),\(y)")
            assertClose(rgba(fromWorkingSize, x: x, y: y), expected, label: "working \(x),\(y)")
        }

        let swap = centerSwap(width: fromTagged.width, height: fromTagged.height)
        let composite = try XCTUnwrap(FaceBlend.paste(base: fromTagged, source: fromTagged, swap: swap))
        XCTAssertEqual(composite.width, upright.width)
        XCTAssertEqual(composite.height, upright.height)
        // Corners sit outside the pasted face. If the base bitmap were turned
        // over, the top-left red would show up at the bottom.
        for (x, y) in samples {
            assertClose(rgba(composite, x: x, y: y), rgba(upright, x: x, y: y), label: "composite \(x),\(y)")
        }

        let saved = try XCTUnwrap(ImageCoding.jpegData(composite, quality: 0.95))
        let reloaded = try XCTUnwrap(ImageCoding.image(fromJPEG: saved))
        for (x, y) in samples {
            assertClose(rgba(reloaded, x: x, y: y), rgba(upright, x: x, y: y), label: "saved \(x),\(y)")
        }
    }

    func testAFaceThumbnailKeepsTheTopOfTheFaceAtTheTop() throws {
        let upright = try XCTUnwrap(quadrants(width: 80, height: 64))
        // The red quadrant is the top half. This window crosses into the lower
        // half, in y-up pixels, so a flipped thumbnail would put the red at the bottom.
        let window = Rect2D(x: 6, y: 20, width: 24, height: 28)
        let data = try XCTUnwrap(FaceBlend.alignedThumbnail(
            source: upright,
            crop: window,
            homography: .identity,
            mesh: [],
            placement: .identity,
            side: 32
        ))
        let thumb = try XCTUnwrap(ImageCoding.image(fromJPEG: data))
        let top = rgba(thumb, x: 4, y: 3)
        let bottom = rgba(thumb, x: 4, y: thumb.height - 3)
        assertClose(top, (220, 20, 20), label: "thumbnail top")
        XCTAssertGreaterThan(top.0, bottom.0 + 40, "the red top of the face should stay above the lower pixels")
    }

    private func centerSwap(width: Int, height: Int) -> PreparedSwap {
        let box = Rect2D(x: Double(width) / 2 - 8, y: Double(height) / 2 - 8, width: 16, height: 16)
        let contour = [
            Point2D(x: box.x, y: box.y),
            Point2D(x: box.maxX, y: box.y),
            Point2D(x: box.maxX, y: box.maxY),
            Point2D(x: box.x, y: box.maxY)
        ]
        return PreparedSwap(
            personID: 0,
            shotIndex: 0,
            homography: .identity,
            placement: .identity,
            mesh: [],
            maskContour: contour,
            destinationBox: box,
            residual: 0,
            acceptable: true,
            round4Blend: false
        )
    }

    /// Top-left red, top-right green, bottom-left blue, bottom-right white.
    /// Y in this helper grows down from the top, which is how a CGImage is stored.
    private func quadrants(width: Int, height: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                let left = x < width / 2
                let top = y < height / 2
                if top && left {
                    pixels[index] = 220
                    pixels[index + 1] = 20
                    pixels[index + 2] = 20
                } else if top {
                    pixels[index] = 20
                    pixels[index + 1] = 180
                    pixels[index + 2] = 40
                } else if left {
                    pixels[index] = 20
                    pixels[index + 1] = 40
                    pixels[index + 2] = 210
                } else {
                    pixels[index] = 245
                    pixels[index + 1] = 245
                    pixels[index + 2] = 245
                }
            }
        }
        return image(pixels: pixels, width: width, height: height)
    }

    private func rotated180(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        let source = rgbaBuffer(image)
        var turned = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let from = (y * width + x) * 4
                let to = ((height - 1 - y) * width + (width - 1 - x)) * 4
                turned[to] = source[from]
                turned[to + 1] = source[from + 1]
                turned[to + 2] = source[from + 2]
                turned[to + 3] = 255
            }
        }
        return self.image(pixels: turned, width: width, height: height)
    }

    private func jpeg(_ image: CGImage, orientation: CGImagePropertyOrientation) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyOrientation: orientation.rawValue
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func image(pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private func rgba(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int) {
        let pixels = rgbaBuffer(image)
        let index = (y * image.width + x) * 4
        return (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
    }

    /// Draws into a buffer whose first row is the top, the same way the app draws.
    private func rgbaBuffer(_ image: CGImage) -> [UInt8] {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    private func assertClose(_ actual: (Int, Int, Int), _ expected: (Int, Int, Int), label: String) {
        XCTAssertLessThan(abs(actual.0 - expected.0), 18, "\(label) red \(actual) vs \(expected)")
        XCTAssertLessThan(abs(actual.1 - expected.1), 18, "\(label) green \(actual) vs \(expected)")
        XCTAssertLessThan(abs(actual.2 - expected.2), 18, "\(label) blue \(actual) vs \(expected)")
    }
}
#endif
