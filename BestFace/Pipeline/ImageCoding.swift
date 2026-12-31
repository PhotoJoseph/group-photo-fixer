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

    /// Same upright pixels as `image(data:maxPixel:)`. Saved results are already
    /// upright, and a camera file that still carries a rotation tag is turned
    /// the same way here, so Vision, the blend, and the preview never disagree.
    static func image(fromJPEG data: Data) -> CGImage? {
        image(data: data, maxPixel: 16_384)
    }

    static func jpegData(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        // Pixels are already upright. Say so, so a viewer does not rotate them again.
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyOrientation: CGImagePropertyOrientation.up.rawValue
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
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
        guard crop.width >= 2, crop.height >= 2 else { return nil }
        // Draw the upright photo shifted so this crop fills the bitmap.
        // CGImage.cropping shares the parent buffer, and on iOS the later
        // draw can sample the wrong region, which turns a face chip into background.
        let width = Int(crop.width)
        let height = Int(crop.height)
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
        // Context y grows upward. The crop's top edge is `crop.minY` from the top
        // of the photo, so the photo is shifted until that edge sits at the top.
        let yShift = -(CGFloat(image.height) - crop.maxY)
        context.draw(
            image,
            in: CGRect(
                x: -crop.minX,
                y: yShift,
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
        )
        guard let cropped = context.makeImage() else { return nil }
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
        // The photo's first row is the top. Drawing it in the bitmap's default
        // coordinates keeps that orientation. An extra flip turns the picture over.
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }
}
