import CoreGraphics
import CoreImage
import Foundation

struct SwapRegion: Sendable, Equatable {
    var personID: Int
    var shotIndex: Int
    /// Pixels in the base photo. Origin is the bottom left and Y grows upward.
    var ellipse: Rect2D
}

struct BaseFaceAnchor: Sendable, Equatable {
    var center: Point2D
    var width: Double
}

struct CompositingPlan: Sendable {
    var shotJPEGs: [Data]
    var baseIndex: Int
    var homographiesToBase: [Homography]
    var regions: [SwapRegion]
    var baseFaces: [Int: BaseFaceAnchor]
}

struct RenderedPhoto: Sendable {
    var jpeg: Data
    var skippedSwaps: Int
}

/// Pastes a better face onto the base photo through a soft oval mask.
enum FaceCompositor {
    static func render(plan: CompositingPlan, choices: [Int: Int]) -> RenderedPhoto? {
        let images = plan.shotJPEGs.compactMap { ImageCoding.image(fromJPEG: $0) }
        guard images.count == plan.shotJPEGs.count else { return nil }
        return render(
            images: images,
            baseIndex: plan.baseIndex,
            homographies: plan.homographiesToBase,
            regions: plan.regions,
            anchors: plan.baseFaces,
            choices: choices
        )
    }

    static func render(
        images: [CGImage],
        baseIndex: Int,
        homographies: [Homography],
        regions: [SwapRegion],
        anchors: [Int: BaseFaceAnchor],
        choices: [Int: Int]
    ) -> RenderedPhoto? {
        guard images.indices.contains(baseIndex), homographies.count == images.count else { return nil }
        let base = images[baseIndex]
        var current = CIImage(cgImage: base)
        let extent = current.extent
        let context = CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false
        ])
        var skipped = 0

        let swaps = BestBaseSelector.swaps(base: baseIndex, choices: choices)
        for (personID, shotIndex) in swaps.sorted(by: { $0.key < $1.key }) {
            guard images.indices.contains(shotIndex),
                  let region = regions.first(where: { $0.personID == personID && $0.shotIndex == shotIndex }),
                  let anchor = anchors[personID],
                  regionIsUsable(region.ellipse, near: anchor, imageSize: extent.size) else {
                skipped += 1
                continue
            }

            let donor = CIImage(cgImage: images[shotIndex])
            let warped = ImageAlignment.warp(donor, by: homographies[shotIndex].matrix)
            let canvas = CIImage(color: CIColor.black).cropped(to: extent)
            let placed = warped.composited(over: canvas).cropped(to: extent)
            guard let mask = featherMask(ellipse: region.ellipse, size: extent.size) else {
                skipped += 1
                continue
            }
            current = placed.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: current,
                kCIInputMaskImageKey: mask
            ]).cropped(to: extent)
        }

        guard let output = context.createCGImage(current, from: extent),
              let jpeg = ImageCoding.jpegData(output, quality: 0.92) else {
            return nil
        }
        return RenderedPhoto(jpeg: jpeg, skippedSwaps: skipped)
    }

    /// A swapped face has to land on the person it belongs to, not somewhere else in the frame.
    static func regionIsUsable(_ ellipse: Rect2D, near anchor: BaseFaceAnchor, imageSize: CGSize) -> Bool {
        let imageWidth = Double(imageSize.width)
        let imageHeight = Double(imageSize.height)
        guard ellipse.width.isFinite, ellipse.height.isFinite, ellipse.width > 8, ellipse.height > 8 else {
            return false
        }
        guard ellipse.width < imageWidth * 0.9, ellipse.height < imageHeight * 0.9 else {
            return false
        }
        let center = ellipse.center
        guard center.x >= 0, center.y >= 0, center.x <= imageWidth, center.y <= imageHeight else {
            return false
        }
        let limit = max(anchor.width, ellipse.width) * 0.8
        return center.distance(to: anchor.center) <= limit
    }

    private static func featherMask(ellipse: Rect2D, size: CGSize) -> CIImage? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 1, height > 1 else { return nil }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(
            x: CGFloat(ellipse.x),
            y: CGFloat(ellipse.y),
            width: CGFloat(ellipse.width),
            height: CGFloat(ellipse.height)
        ))
        guard let painted = context.makeImage() else { return nil }

        let extent = CGRect(origin: .zero, size: size)
        let sigma = max(10.0, ellipse.width * 0.09)
        return CIImage(cgImage: painted)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: sigma)
            .cropped(to: extent)
    }
}
