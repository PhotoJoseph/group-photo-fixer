import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns photo-library bytes into upright images, and images back into JPEG data.
enum ImageCoding {
    /// Downscales and applies the camera's rotation so later steps can assume
    /// the pixels are already upright.
    static func image(data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func image(fromJPEG data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func jpegData(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func thumbnailJPEG(_ image: CGImage, maxPixel: Int, quality: Double) -> Data? {
        let longest = max(image.width, image.height)
        guard longest > 0 else { return nil }
        let scale = min(1, Double(maxPixel) / Double(longest))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let scaled = draw(image, width: width, height: height) else { return nil }
        return jpegData(scaled, quality: quality)
    }

    /// `rect` is normalized to the image with the origin at the top left.
    static func cropThumbnail(_ image: CGImage, normalizedTopLeft rect: Rect2D, maxPixel: Int) -> Data? {
        let pixel = CGRect(
            x: CGFloat(rect.x * Double(image.width)),
            y: CGFloat(rect.y * Double(image.height)),
            width: CGFloat(rect.width * Double(image.width)),
            height: CGFloat(rect.height * Double(image.height))
        ).integral
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
        let crop = pixel.intersection(bounds)
        guard crop.width >= 2, crop.height >= 2, let cropped = image.cropping(to: crop) else {
            return nil
        }
        return thumbnailJPEG(cropped, maxPixel: maxPixel, quality: 0.82)
    }

    private static func draw(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        // Core Graphics puts the origin at the bottom. Flip so the photo stays upright.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }
}
