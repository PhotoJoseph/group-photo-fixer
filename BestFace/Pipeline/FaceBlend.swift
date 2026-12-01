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
    /// Inner face, brows to chin. Hair, ears, jaw edge, and neck stay out.
    var maskContour: [Point2D]
    /// Eyes and mouth only. Used when the full inner-face seam does not hold.
    var eyesMouthContour: [Point2D] = []
    var destinationBox: Rect2D
    var residual: Double
    var acceptable: Bool
    /// Hair along the cheek. Use the round 4 mask and color, which stayed even.
    var round4Blend: Bool
}

/// Warps a donor face onto the base face and blends it through a soft contour mask.
enum FaceBlend {
    static func paste(base: CGImage, source: CGImage, swap: PreparedSwap) -> CGImage? {
        let rawContour = swap.maskContour.count >= 3 ? swap.maskContour : ellipsePoints(swap.destinationBox)
        // A hull cannot pinch a hole through the cheek. The points themselves stay inside the jaw.
        let contour = convexHull(rawContour)
        let faceWidth = max(swap.destinationBox.width, 1)
        let feather = max(2, Int((faceWidth * 0.055).rounded()))
        let pad = max(Double(feather) + 2, faceWidth * 0.2)
        guard var bounds = pixelBounds(of: contour, insetBy: -pad, width: base.width, height: base.height) else {
            return base
        }
        bounds = Rect2D(
            x: floor(bounds.x),
            y: floor(bounds.y),
            width: ceil(bounds.maxX) - floor(bounds.x),
            height: ceil(bounds.maxY) - floor(bounds.y)
        )
        guard bounds.width >= 2, bounds.height >= 2,
              let donorSpace = sourceBounds(covering: bounds, swap: swap, width: source.width, height: source.height),
              let basePatch = cropImage(base, yUp: bounds),
              let donorPatch = cropImage(source, yUp: donorSpace),
              var canvas = PixelBuffer(image: basePatch),
              let donor = PixelBuffer(image: donorPatch) else {
            return base
        }
        let local = Rect2D(x: 0, y: 0, width: bounds.width, height: bounds.height)
        let localContour = contour.map { Point2D(x: $0.x - bounds.x, y: $0.y - bounds.y) }
        guard var warped = warp(
            donor: donor,
            into: local,
            swap: swap,
            spaceOrigin: Point2D(x: bounds.x, y: bounds.y),
            donorOrigin: Point2D(x: donorSpace.x, y: donorSpace.y)
        ), let solid = rasterMask(contour: localContour, bounds: local, width: warped.width, height: warped.height) else {
            return base
        }
        let erodeRadius = max(1, Int((faceWidth * 0.02).rounded()))
        let inner = erode(solid, width: warped.width, height: warped.height, radius: erodeRadius)
        // The shared background around this face, then this person's own skin.
        matchBackground(&warped, solid: inner, base: canvas, bounds: local)
        matchFace(&warped, solid: inner, base: canvas, bounds: local)
        let seam = seamDelta(warped: warped, base: canvas, mask: inner, bounds: local)
        let landmarksMiss = swap.residual > faceWidth * 0.12
        let useEyesAndMouth = (seam > 11 || landmarksMiss) && swap.eyesMouthContour.count >= 3
        let chosenContour = useEyesAndMouth
            ? swap.eyesMouthContour.map { Point2D(x: $0.x - bounds.x, y: $0.y - bounds.y) }
            : localContour
        guard let chosenSolid = rasterMask(contour: chosenContour, bounds: local, width: warped.width, height: warped.height) else {
            return base
        }
        let chosen = erode(chosenSolid, width: warped.width, height: warped.height, radius: max(1, erodeRadius / 2))
        // Same mask shape for the preview and the full-size save. The pyramid
        // blends the seam instead of a feather that spills into the hair.
        laplacianBlend(warped, mask: chosen, onto: &canvas, bounds: local)
        guard let patch = canvas.makeImage() else { return base }
        return draw(patch: patch, onto: base, yUp: bounds) ?? base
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
            acceptable: true,
            round4Blend: false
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
            mesh: mesh, maskContour: [], destinationBox: crop, residual: 0, acceptable: true,
            round4Blend: false
        )
        guard let donor = PixelBuffer(image: source) else { return nil }
        return warp(donor: donor, into: crop, swap: swap)?.makeImage()
    }

    private static func warp(
        donor: PixelBuffer,
        into bounds: Rect2D,
        swap: PreparedSwap,
        spaceOrigin: Point2D? = nil,
        donorOrigin: Point2D = Point2D(x: 0, y: 0)
    ) -> PixelBuffer? {
        let width = max(1, Int(bounds.width.rounded()))
        let height = max(1, Int(bounds.height.rounded()))
        guard width < 8000, height < 8000 else { return nil }
        var buffer = PixelBuffer(width: width, height: height)
        let placementInverse = swap.placement.inverted()
        let mesh = FaceAlignmentMath.meshIsTorn(swap.mesh, fallback: swap.homography, region: swap.destinationBox)
            ? []
            : swap.mesh
        let origin = spaceOrigin ?? Point2D(x: bounds.x, y: bounds.y)
        for row in 0..<height {
            for column in 0..<width {
                let basePoint = Point2D(x: origin.x + Double(column) + 0.5, y: origin.y + Double(row) + 0.5)
                let landmarkPoint = placementInverse?.apply(basePoint) ?? basePoint
                let sourcePoint = FaceAlignmentMath.sourcePoint(
                    at: landmarkPoint,
                    mesh: mesh,
                    fallback: swap.homography
                )
                buffer.set(
                    column: column,
                    yUpRow: row,
                    color: donor.sample(x: sourcePoint.x - donorOrigin.x, yUp: sourcePoint.y - donorOrigin.y)
                )
            }
        }
        return buffer
    }

    /// Where the donor pixels for this base patch live, plus a small margin.
    private static func sourceBounds(covering bounds: Rect2D, swap: PreparedSwap, width: Int, height: Int) -> Rect2D? {
        guard let placement = swap.placement.inverted(), let toDonor = swap.homography.inverted() else {
            return Rect2D(x: 0, y: 0, width: Double(width), height: Double(height))
        }
        let corners = [
            Point2D(x: bounds.x, y: bounds.y),
            Point2D(x: bounds.maxX, y: bounds.y),
            Point2D(x: bounds.maxX, y: bounds.maxY),
            Point2D(x: bounds.x, y: bounds.maxY)
        ].map { toDonor.apply(placement.apply($0)) }
        guard let lowX = corners.map(\.x).min(), let highX = corners.map(\.x).max(),
              let lowY = corners.map(\.y).min(), let highY = corners.map(\.y).max() else {
            return nil
        }
        return pixelBounds(
            of: [
                Point2D(x: lowX, y: lowY),
                Point2D(x: highX, y: highY)
            ],
            insetBy: -8,
            width: width,
            height: height
        )
    }

    private static func draw(patch: CGImage, onto base: CGImage, yUp bounds: Rect2D) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: base.width,
            height: base.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let full = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        context.draw(base, in: full)
        // Same coordinates as drawing the whole photo: y grows up from the bottom,
        // and a patch drawn there lands on the face instead of above it.
        let dest = CGRect(
            x: bounds.x,
            y: bounds.y,
            width: bounds.width,
            height: bounds.height
        )
        context.interpolationQuality = .high
        context.draw(patch, in: dest)
        return context.makeImage()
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

    /// Shrinks the solid face so the soft edge sits on skin, not in the hair.
    private static func erode(_ mask: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        guard radius > 0 else { return mask }
        var output = [Float](repeating: 0, count: mask.count)
        for row in 0..<height {
            for column in 0..<width {
                var lowest: Float = 1
                var empty = false
                for y in (row - radius)...(row + radius) where !empty {
                    for x in (column - radius)...(column + radius) {
                        if y < 0 || x < 0 || y >= height || x >= width || mask[y * width + x] < 0.5 {
                            empty = true
                            lowest = 0
                            break
                        }
                        lowest = min(lowest, mask[y * width + x])
                    }
                }
                output[row * width + column] = empty ? 0 : lowest
            }
        }
        return output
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

    /// True when the face outline is much darker than the middle of the cheek.
    /// That is hair lying on the skin. The mouth is not part of this outline.
    /// There is no face-skin segmentation in Vision, so the pixels decide.
    static func baseEdgeHasHair(image: CGImage, contour: [Point2D], box: Rect2D) -> Bool {
        guard contour.count >= 5, let buffer = PixelBuffer(image: image) else { return false }
        var cheekSamples: [Double] = []
        let centerX = Int(box.midX.rounded())
        let centerY = Int(box.midY.rounded())
        for dy in stride(from: -8, through: 8, by: 2) {
            for dx in stride(from: -8, through: 8, by: 2) {
                cheekSamples.append(rgbToLab(buffer.color(x: centerX + dx, yUp: centerY + dy)).0)
            }
        }
        guard let cheek = median(cheekSamples) else { return false }
        var edge: [Double] = []
        for point in contour {
            let x = Int((point.x * 0.88 + box.midX * 0.12).rounded())
            let y = Int((point.y * 0.88 + box.midY * 0.12).rounded())
            edge.append(rgbToLab(buffer.color(x: x, yUp: y)).0)
        }
        guard edge.count >= 5 else { return false }
        let dark = edge.filter { $0 < cheek - 18 }.count
        let fraction = Double(dark) / Double(max(edge.count, 1))
        #if DEBUG
        print(String(format: "BestFace hairEdge %.2f cheek %.1f", fraction, cheek))
        #endif
        return fraction >= 0.22
    }

    /// Hair along the sample ring is much darker than the cheek. Leave it out of the color match.
    private static func withoutDarkHair(_ samples: [(Double, Double, Double)]) -> [(Double, Double, Double)] {
        guard let light = median(samples.map(\.0)) else { return samples }
        let kept = samples.filter { $0.0 >= light - 12 }
        return kept.count >= 24 ? kept : samples
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Pulls a hair-edged face onto the skin color and light of the photo it is
    /// pasted into. The boys' blend does not come through here.
    private static func adoptSurroundingSkin(
        _ warped: inout PixelBuffer,
        solid: [Float],
        base: PixelBuffer,
        faceWidth: Double
    ) {
        let width = warped.width
        let height = warped.height
        let ringRadius = max(3, Int((faceWidth * 0.09).rounded()))
        let outside = blur(solid, width: width, height: height, radius: ringRadius)
        let inside = erode(solid, width: width, height: height, radius: max(2, Int((faceWidth * 0.05).rounded())))
        var targetLabs: [(Double, Double, Double)] = []
        var donorLabs: [(Double, Double, Double)] = []
        let step = max(1, min(width, height) / 48)
        for row in stride(from: 0, to: height, by: step) {
            for column in stride(from: 0, to: width, by: step) {
                let index = row * width + column
                if outside[index] > 0.18 && solid[index] < 0.4 {
                    targetLabs.append(rgbToLab(base.color(column: column, yUpRow: row)))
                }
                if inside[index] > 0.5 {
                    donorLabs.append(rgbToLab(warped.color(column: column, yUpRow: row)))
                }
            }
        }
        let targetSkin = skinOnly(targetLabs)
        let donorSkin = skinOnly(donorLabs)
        if let from = labStats(donorSkin), let to = labStats(targetSkin), donorSkin.count >= 16, targetSkin.count >= 16 {
            let lowRadius = max(4, Int((faceWidth * 0.11).rounded()))
            let low = blurColors(warped, radius: lowRadius)
            for row in 0..<height {
                for column in 0..<width where solid[row * width + column] > 0.15 {
                    let detail = warped.color(column: column, yUpRow: row)
                    let smooth = low.color(column: column, yUpRow: row)
                    let lab = rgbToLab(smooth)
                    let moved = labToRgb(
                        transfer(lab.0, from: from.0, spread: from.1, to: to.0, spread: to.1),
                        transfer(lab.1, from: from.2, spread: from.3, to: to.2, spread: to.3),
                        transfer(lab.2, from: from.4, spread: from.5, to: to.4, spread: to.5)
                    )
                    warped.set(
                        column: column,
                        yUpRow: row,
                        color: PixelColor(
                            red: min(1, max(0, moved.red + detail.red - smooth.red)),
                            green: min(1, max(0, moved.green + detail.green - smooth.green)),
                            blue: min(1, max(0, moved.blue + detail.blue - smooth.blue))
                        )
                    )
                }
            }
        }
        poissonLighting(&warped, base: base, solid: solid)
    }

    /// Drops the dark tail. Hair in the ring must not set the skin color.
    private static func skinOnly(_ samples: [(Double, Double, Double)]) -> [(Double, Double, Double)] {
        guard samples.count >= 8, let light = median(samples.map(\.0)) else { return samples }
        let kept = samples.filter { $0.0 >= light - 12 && $0.0 <= light + 25 }
        return kept.count >= 16 ? kept : samples
    }

    private static func blurColors(_ buffer: PixelBuffer, radius: Int) -> PixelBuffer {
        guard radius > 0 else { return buffer }
        var red = [Double](repeating: 0, count: buffer.width * buffer.height)
        var green = red
        var blue = red
        for row in 0..<buffer.height {
            for column in 0..<buffer.width {
                let color = buffer.color(column: column, yUpRow: row)
                let index = row * buffer.width + column
                red[index] = color.red
                green[index] = color.green
                blue[index] = color.blue
            }
        }
        red = boxBlurChannel(red, width: buffer.width, height: buffer.height, radius: radius)
        green = boxBlurChannel(green, width: buffer.width, height: buffer.height, radius: radius)
        blue = boxBlurChannel(blue, width: buffer.width, height: buffer.height, radius: radius)
        var output = PixelBuffer(width: buffer.width, height: buffer.height)
        for index in red.indices {
            output.set(
                column: index % buffer.width,
                yUpRow: index / buffer.width,
                color: PixelColor(red: red[index], green: green[index], blue: blue[index])
            )
        }
        return output
    }

    private static func boxBlurChannel(_ values: [Double], width: Int, height: Int, radius: Int) -> [Double] {
        var horizontal = [Double](repeating: 0, count: values.count)
        let span = Double(radius * 2 + 1)
        for row in 0..<height {
            for column in 0..<width {
                var sum = 0.0
                for offset in -radius...radius {
                    sum += values[row * width + min(width - 1, max(0, column + offset))]
                }
                horizontal[row * width + column] = sum / span
            }
        }
        var vertical = horizontal
        for row in 0..<height {
            for column in 0..<width {
                var sum = 0.0
                for offset in -radius...radius {
                    sum += horizontal[min(height - 1, max(0, row + offset)) * width + column]
                }
                vertical[row * width + column] = sum / span
            }
        }
        return vertical
    }

    /// The donor keeps its detail. Its broad light becomes the light of the
    /// photo around the face, which is what removes a pasted-on seam.
    private static func poissonLighting(_ donor: inout PixelBuffer, base: PixelBuffer, solid: [Float]) {
        let longest = max(donor.width, donor.height)
        let scale = min(1, 140.0 / Double(max(longest, 1)))
        let width = max(8, Int((Double(donor.width) * scale).rounded()))
        let height = max(8, Int((Double(donor.height) * scale).rounded()))
        func down(_ buffer: PixelBuffer) -> [PixelColor] {
            var pixels = [PixelColor](repeating: PixelColor(red: 0, green: 0, blue: 0), count: width * height)
            for row in 0..<height {
                let sourceRow = min(donor.height - 1, Int(Double(row) / scale))
                for column in 0..<width {
                    let sourceColumn = min(donor.width - 1, Int(Double(column) / scale))
                    pixels[row * width + column] = buffer.color(column: sourceColumn, yUpRow: sourceRow)
                }
            }
            return pixels
        }
        func downMask() -> [Float] {
            var values = [Float](repeating: 0, count: width * height)
            for row in 0..<height {
                let sourceRow = min(donor.height - 1, Int(Double(row) / scale))
                for column in 0..<width {
                    let sourceColumn = min(donor.width - 1, Int(Double(column) / scale))
                    values[row * width + column] = solid[sourceRow * donor.width + sourceColumn]
                }
            }
            return values
        }
        let lowDonor = down(donor)
        let lowBase = down(base)
        let lowMask = downMask()
        var red = [Double](repeating: 0, count: width * height)
        var green = red
        var blue = red
        var pinned = [Bool](repeating: true, count: width * height)
        for index in lowDonor.indices {
            red[index] = lowBase[index].red - lowDonor[index].red
            green[index] = lowBase[index].green - lowDonor[index].green
            blue[index] = lowBase[index].blue - lowDonor[index].blue
            pinned[index] = lowMask[index] < 0.72
        }
        for _ in 0..<36 {
            var nextRed = red
            var nextGreen = green
            var nextBlue = blue
            for row in 1..<(height - 1) {
                for column in 1..<(width - 1) {
                    let index = row * width + column
                    guard !pinned[index] else { continue }
                    let neighbors = [
                        index - 1, index + 1, index - width, index + width
                    ]
                    nextRed[index] = (red[neighbors[0]] + red[neighbors[1]] + red[neighbors[2]] + red[neighbors[3]]) / 4
                    nextGreen[index] = (green[neighbors[0]] + green[neighbors[1]] + green[neighbors[2]] + green[neighbors[3]]) / 4
                    nextBlue[index] = (blue[neighbors[0]] + blue[neighbors[1]] + blue[neighbors[2]] + blue[neighbors[3]]) / 4
                }
            }
            red = nextRed
            green = nextGreen
            blue = nextBlue
        }
        for row in 0..<donor.height {
            let lowRow = min(height - 1, Int(Double(row) * scale))
            for column in 0..<donor.width where solid[row * donor.width + column] > 0.04 {
                let lowColumn = min(width - 1, Int(Double(column) * scale))
                let index = lowRow * width + lowColumn
                let color = donor.color(column: column, yUpRow: row)
                donor.set(
                    column: column,
                    yUpRow: row,
                    color: PixelColor(
                        red: min(1, max(0, color.red + red[index])),
                        green: min(1, max(0, color.green + green[index])),
                        blue: min(1, max(0, color.blue + blue[index]))
                    )
                )
            }
        }
    }

    /// One shift for the whole window, learned from the pixels outside the face.
    private static func matchBackground(
        _ warped: inout PixelBuffer,
        solid: [Float],
        base: PixelBuffer,
        bounds: Rect2D
    ) {
        let originX = Int(bounds.x.rounded())
        let originY = Int(bounds.y.rounded())
        var donorLabs: [(Double, Double, Double)] = []
        var baseLabs: [(Double, Double, Double)] = []
        for row in 0..<warped.height {
            for column in 0..<warped.width where solid[row * warped.width + column] < 0.08 {
                donorLabs.append(rgbToLab(warped.color(column: column, yUpRow: row)))
                baseLabs.append(rgbToLab(base.color(x: originX + column, yUp: originY + row)))
            }
        }
        guard donorLabs.count >= 24,
              let donorStats = labStats(donorLabs),
              let baseStats = labStats(baseLabs) else { return }
        let shift = (
            baseStats.0 - donorStats.0,
            baseStats.2 - donorStats.2,
            baseStats.4 - donorStats.4
        )
        for row in 0..<warped.height {
            for column in 0..<warped.width {
                let lab = rgbToLab(warped.color(column: column, yUpRow: row))
                warped.set(
                    column: column,
                    yUpRow: row,
                    color: labToRgb(lab.0 + shift.0, lab.1 + shift.1, lab.2 + shift.2)
                )
            }
        }
    }

    /// This person's skin in the donor, matched to the same face in the base photo.
    private static func matchFace(
        _ warped: inout PixelBuffer,
        solid: [Float],
        base: PixelBuffer,
        bounds: Rect2D
    ) {
        let originX = Int(bounds.x.rounded())
        let originY = Int(bounds.y.rounded())
        var donorLabs: [(Double, Double, Double)] = []
        var baseLabs: [(Double, Double, Double)] = []
        for row in 0..<warped.height {
            for column in 0..<warped.width where solid[row * warped.width + column] > 0.6 {
                donorLabs.append(rgbToLab(warped.color(column: column, yUpRow: row)))
                baseLabs.append(rgbToLab(base.color(x: originX + column, yUp: originY + row)))
            }
        }
        let donorSkin = withoutDarkHair(donorLabs)
        let baseSkin = withoutDarkHair(baseLabs)
        guard donorSkin.count >= 24, let donorStats = labStats(donorSkin), let baseStats = labStats(baseSkin) else { return }
        for row in 0..<warped.height {
            for column in 0..<warped.width where solid[row * warped.width + column] > 0.35 {
                let lab = rgbToLab(warped.color(column: column, yUpRow: row))
                let moved = (
                    transfer(lab.0, from: donorStats.0, spread: donorStats.1, to: baseStats.0, spread: baseStats.1),
                    transfer(lab.1, from: donorStats.2, spread: donorStats.3, to: baseStats.2, spread: baseStats.3),
                    transfer(lab.2, from: donorStats.4, spread: donorStats.5, to: baseStats.4, spread: baseStats.5)
                )
                warped.set(column: column, yUpRow: row, color: labToRgb(moved.0, moved.1, moved.2))
            }
        }
    }

    /// How far the donor and the base disagree along the edge of the mask.
    private static func seamDelta(warped: PixelBuffer, base: PixelBuffer, mask: [Float], bounds: Rect2D) -> Double {
        let originX = Int(bounds.x.rounded())
        let originY = Int(bounds.y.rounded())
        var total = 0.0
        var count = 0
        for row in 0..<warped.height {
            for column in 0..<warped.width {
                let weight = mask[row * warped.width + column]
                guard weight > 0.15, weight < 0.55 else { continue }
                let donor = rgbToLab(warped.color(column: column, yUpRow: row)).0
                let underneath = rgbToLab(base.color(x: originX + column, yUp: originY + row)).0
                total += abs(donor - underneath)
                count += 1
            }
        }
        guard count > 12 else { return 0 }
        return total / Double(count)
    }

    /// Shifts the donor face so its light and color match the skin around the base face.
    private static func matchColor(
        _ warped: inout PixelBuffer,
        solid: [Float],
        ring: [Float],
        base: PixelBuffer,
        bounds: Rect2D
    ) {
        let originX = Int(bounds.x.rounded())
        let originY = Int(bounds.y.rounded())
        var donorLabs: [(Double, Double, Double)] = []
        var baseLabs: [(Double, Double, Double)] = []
        for row in 0..<warped.height {
            for column in 0..<warped.width {
                let index = row * warped.width + column
                let inside = solid[index] > 0.5
                let near = ring[index] > 0.2
                guard near && !inside else { continue }
                donorLabs.append(rgbToLab(warped.color(column: column, yUpRow: row)))
                baseLabs.append(rgbToLab(base.color(x: originX + column, yUp: originY + row)))
            }
        }
        let donorSkin = withoutDarkHair(donorLabs)
        let baseSkin = withoutDarkHair(baseLabs)
        guard donorSkin.count >= 24, let donorStats = labStats(donorSkin), let baseStats = labStats(baseSkin) else { return }
        for row in 0..<warped.height {
            for column in 0..<warped.width where solid[row * warped.width + column] > 0.2 {
                let lab = rgbToLab(warped.color(column: column, yUpRow: row))
                let moved = (
                    transfer(lab.0, from: donorStats.0, spread: donorStats.1, to: baseStats.0, spread: baseStats.1),
                    transfer(lab.1, from: donorStats.2, spread: donorStats.3, to: baseStats.2, spread: baseStats.3),
                    transfer(lab.2, from: donorStats.4, spread: donorStats.5, to: baseStats.4, spread: baseStats.5)
                )
                warped.set(column: column, yUpRow: row, color: labToRgb(moved.0, moved.1, moved.2))
            }
        }
    }

    private static func transfer(_ value: Double, from mean: Double, spread sourceSpread: Double, to destinationMean: Double, spread destinationSpread: Double) -> Double {
        let scale = sourceSpread > 1 ? destinationSpread / sourceSpread : 1
        return (value - mean) * scale + destinationMean
    }

    /// mean L, std L, mean a, std a, mean b, std b
    private static func labStats(_ samples: [(Double, Double, Double)]) -> (Double, Double, Double, Double, Double, Double)? {
        guard !samples.isEmpty else { return nil }
        let count = Double(samples.count)
        let meanL = samples.reduce(0.0) { $0 + $1.0 } / count
        let meanA = samples.reduce(0.0) { $0 + $1.1 } / count
        let meanB = samples.reduce(0.0) { $0 + $1.2 } / count
        func deviation(_ pick: ((Double, Double, Double)) -> Double, mean: Double) -> Double {
            let variance = samples.reduce(0.0) { sum, sample in
                let delta = pick(sample) - mean
                return sum + delta * delta
            } / count
            return max(1, variance.squareRoot())
        }
        return (
            meanL, deviation({ $0.0 }, mean: meanL),
            meanA, deviation({ $0.1 }, mean: meanA),
            meanB, deviation({ $0.2 }, mean: meanB)
        )
    }

    private static func rgbToLab(_ color: PixelColor) -> (Double, Double, Double) {
        let red = linearize(color.red)
        let green = linearize(color.green)
        let blue = linearize(color.blue)
        let x = (0.4124564 * red + 0.3575761 * green + 0.1804375 * blue) / 0.95047
        let y = 0.2126729 * red + 0.7151522 * green + 0.0721750 * blue
        let z = (0.0193339 * red + 0.1191920 * green + 0.9503041 * blue) / 1.08883
        let fx = labPivot(x)
        let fy = labPivot(y)
        let fz = labPivot(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    private static func labToRgb(_ l: Double, _ a: Double, _ b: Double) -> PixelColor {
        let fy = (l + 16) / 116
        let fx = fy + a / 500
        let fz = fy - b / 200
        let x = labPivotInverse(fx) * 0.95047
        let y = labPivotInverse(fy)
        let z = labPivotInverse(fz) * 1.08883
        let red = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z
        let green = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z
        let blue = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        return PixelColor(
            red: min(1, max(0, encode(red))),
            green: min(1, max(0, encode(green))),
            blue: min(1, max(0, encode(blue)))
        )
    }

    private static func linearize(_ channel: Double) -> Double {
        let value = min(1, max(0, channel))
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encode(_ channel: Double) -> Double {
        let value = max(0, channel)
        return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    private static func labPivot(_ channel: Double) -> Double {
        channel > 0.008856 ? pow(channel, 1 / 3) : 7.787 * channel + 16 / 116
    }

    private static func labPivotInverse(_ channel: Double) -> Double {
        let cubed = channel * channel * channel
        return cubed > 0.008856 ? cubed : (channel - 16 / 116) / 7.787
    }

    /// Blends the face in coarse and fine layers so the seam does not show a hard edge.
    private static func laplacianBlend(
        _ warped: PixelBuffer,
        mask: [Float],
        onto canvas: inout PixelBuffer,
        bounds: Rect2D
    ) {
        let width = warped.width
        let height = warped.height
        let originX = Int(bounds.x.rounded())
        let originY = Int(bounds.y.rounded())
        var baseRed = [Double](repeating: 0, count: width * height)
        var baseGreen = baseRed
        var baseBlue = baseRed
        var donorRed = baseRed
        var donorGreen = baseRed
        var donorBlue = baseRed
        var maskPlane = [Double](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width {
                let index = row * width + column
                let donor = warped.color(column: column, yUpRow: row)
                let underneath = canvas.color(x: originX + column, yUp: originY + row)
                donorRed[index] = donor.red
                donorGreen[index] = donor.green
                donorBlue[index] = donor.blue
                baseRed[index] = underneath.red
                baseGreen[index] = underneath.green
                baseBlue[index] = underneath.blue
                maskPlane[index] = Double(mask[index])
            }
        }
        let red = reconstruct(base: baseRed, donor: donorRed, mask: maskPlane, width: width, height: height)
        let green = reconstruct(base: baseGreen, donor: donorGreen, mask: maskPlane, width: width, height: height)
        let blue = reconstruct(base: baseBlue, donor: donorBlue, mask: maskPlane, width: width, height: height)
        for row in 0..<height {
            for column in 0..<width {
                let index = row * width + column
                canvas.set(
                    x: originX + column,
                    yUp: originY + row,
                    color: PixelColor(red: red[index], green: green[index], blue: blue[index])
                )
            }
        }
    }

    private static func reconstruct(base: [Double], donor: [Double], mask: [Double], width: Int, height: Int) -> [Double] {
        var baseLevels = [base]
        var donorLevels = [donor]
        var maskLevels = [mask]
        var sizes = [(width, height)]
        var levelWidth = width
        var levelHeight = height
        while min(levelWidth, levelHeight) > 24 && baseLevels.count < 4 {
            let nextBase = downscale(baseLevels[baseLevels.count - 1], width: levelWidth, height: levelHeight)
            let nextDonor = downscale(donorLevels[donorLevels.count - 1], width: levelWidth, height: levelHeight)
            let nextMask = downscale(maskLevels[maskLevels.count - 1], width: levelWidth, height: levelHeight)
            levelWidth = nextBase.width
            levelHeight = nextBase.height
            baseLevels.append(nextBase.values)
            donorLevels.append(nextDonor.values)
            maskLevels.append(nextMask.values)
            sizes.append((levelWidth, levelHeight))
        }
        var accum = blendedLevel(
            base: baseLevels[baseLevels.count - 1],
            donor: donorLevels[donorLevels.count - 1],
            mask: maskLevels[maskLevels.count - 1]
        )
        var accumWidth = sizes[sizes.count - 1].0
        var accumHeight = sizes[sizes.count - 1].1
        var level = baseLevels.count - 2
        while level >= 0 {
            let target = sizes[level]
            let up = upscale(accum, width: accumWidth, height: accumHeight, toWidth: target.0, toHeight: target.1)
            let baseUp = upscale(baseLevels[level + 1], width: sizes[level + 1].0, height: sizes[level + 1].1, toWidth: target.0, toHeight: target.1)
            let donorUp = upscale(donorLevels[level + 1], width: sizes[level + 1].0, height: sizes[level + 1].1, toWidth: target.0, toHeight: target.1)
            let baseLap = difference(baseLevels[level], minus: baseUp)
            let donorLap = difference(donorLevels[level], minus: donorUp)
            let mixed = blendedLevel(base: baseLap, donor: donorLap, mask: maskLevels[level])
            var next = [Double](repeating: 0, count: up.count)
            for index in up.indices {
                next[index] = min(1, max(0, up[index] + mixed[index]))
            }
            accum = next
            accumWidth = target.0
            accumHeight = target.1
            level -= 1
        }
        return accum
    }

    private static func blendedLevel(base: [Double], donor: [Double], mask: [Double]) -> [Double] {
        var output = [Double](repeating: 0, count: base.count)
        for index in base.indices {
            let weight = min(1, max(0, mask[index]))
            output[index] = base[index] + (donor[index] - base[index]) * weight
        }
        return output
    }

    private static func difference(_ values: [Double], minus other: [Double]) -> [Double] {
        zip(values, other).map { $0 - $1 }
    }

    private static func downscale(_ values: [Double], width: Int, height: Int) -> (values: [Double], width: Int, height: Int) {
        let blurred = smooth(values, width: width, height: height)
        let newWidth = max(1, width / 2)
        let newHeight = max(1, height / 2)
        var output = [Double](repeating: 0, count: newWidth * newHeight)
        for row in 0..<newHeight {
            for column in 0..<newWidth {
                output[row * newWidth + column] = blurred[min(row * 2, height - 1) * width + min(column * 2, width - 1)]
            }
        }
        return (output, newWidth, newHeight)
    }

    private static func upscale(_ values: [Double], width: Int, height: Int, toWidth: Int, toHeight: Int) -> [Double] {
        var output = [Double](repeating: 0, count: toWidth * toHeight)
        for row in 0..<toHeight {
            let y = Double(row) * Double(max(height - 1, 0)) / Double(max(toHeight - 1, 1))
            let y0 = Int(y)
            let y1 = min(height - 1, y0 + 1)
            let yFrac = y - Double(y0)
            for column in 0..<toWidth {
                let x = Double(column) * Double(max(width - 1, 0)) / Double(max(toWidth - 1, 1))
                let x0 = Int(x)
                let x1 = min(width - 1, x0 + 1)
                let xFrac = x - Double(x0)
                let bottom = values[y0 * width + x0] + (values[y0 * width + x1] - values[y0 * width + x0]) * xFrac
                let top = values[y1 * width + x0] + (values[y1 * width + x1] - values[y1 * width + x0]) * xFrac
                output[row * toWidth + column] = bottom + (top - bottom) * yFrac
            }
        }
        return smooth(output, width: toWidth, height: toHeight)
    }

    private static func smooth(_ values: [Double], width: Int, height: Int) -> [Double] {
        let kernel = [0.0625, 0.25, 0.375, 0.25, 0.0625]
        var horizontal = [Double](repeating: 0, count: values.count)
        for row in 0..<height {
            for column in 0..<width {
                var sum = 0.0
                for offset in -2...2 {
                    let sample = min(width - 1, max(0, column + offset))
                    sum += values[row * width + sample] * kernel[offset + 2]
                }
                horizontal[row * width + column] = sum
            }
        }
        var vertical = horizontal
        for row in 0..<height {
            for column in 0..<width {
                var sum = 0.0
                for offset in -2...2 {
                    let sample = min(height - 1, max(0, row + offset))
                    sum += horizontal[sample * width + column] * kernel[offset + 2]
                }
                vertical[row * width + column] = sum
            }
        }
        return vertical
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

    /// One solid outline. A hull cannot pinch shut across the mouth, so base
    /// pixels cannot show through the lips or the nose.
    private static func convexHull(_ points: [Point2D]) -> [Point2D] {
        let unique = points.reduce(into: [Point2D]()) { result, point in
            if !result.contains(where: { $0.distance(to: point) < 0.5 }) {
                result.append(point)
            }
        }
        guard unique.count >= 3 else { return unique }
        let sorted = unique.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func cross(_ o: Point2D, _ a: Point2D, _ b: Point2D) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [Point2D] = []
        for point in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 {
                lower.removeLast()
            }
            lower.append(point)
        }
        var upper: [Point2D] = []
        for point in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 {
                upper.removeLast()
            }
            upper.append(point)
        }
        lower.removeLast()
        upper.removeLast()
        let hull = lower + upper
        return hull.count >= 3 ? hull : unique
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

    private static func pixelBounds(of points: [Point2D], insetBy inset: Double, width: Int, height: Int) -> Rect2D? {
        guard let lowX = points.map(\.x).min(), let highX = points.map(\.x).max(),
              let lowY = points.map(\.y).min(), let highY = points.map(\.y).max() else { return nil }
        let rect = Rect2D(x: lowX + inset, y: lowY + inset, width: (highX - lowX) - inset * 2, height: (highY - lowY) - inset * 2)
        let clampedX = min(max(0, rect.x), Double(max(width - 1, 0)))
        let clampedY = min(max(0, rect.y), Double(max(height - 1, 0)))
        let clampedMaxX = min(max(clampedX + 1, rect.maxX), Double(width))
        let clampedMaxY = min(max(clampedY + 1, rect.maxY), Double(height))
        guard clampedMaxX - clampedX >= 2, clampedMaxY - clampedY >= 2 else { return nil }
        return Rect2D(x: clampedX, y: clampedY, width: clampedMaxX - clampedX, height: clampedMaxY - clampedY)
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
            // Row 0 of the buffer is the top of the photo, matching ImageCoding.
            // The bitmap context already draws a CGImage that way. Flipping the
            // context turns the base photo over while the face writes, which use
            // upright coordinates, stay right side up.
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
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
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
