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
    /// Hair along the cheek. Use the round 4 mask and color, which stayed even.
    var round4Blend: Bool
    /// Eyes and mouth interior, in base-photo pixels, Y up. Left empty when unknown.
    var skinHoles: [Rect2D] = []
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
        let mask: [Float]
        if swap.round4Blend {
            // Hair sits on this cheek, so the color has to come from the skin
            // around the face, not from that dark edge. A low-frequency Lab
            // match plus the target's own lighting keeps the smile and loses the seam.
            adoptSurroundingSkin(&warped, solid: solid, base: canvas, faceWidth: faceWidth)
            mask = blur(solid, width: warped.width, height: warped.height, radius: feather)
        } else {
            let erodeRadius = max(2, Int((faceWidth * 0.045).rounded()))
            let eroded = erode(solid, width: warped.width, height: warped.height, radius: erodeRadius)
            let softened = blur(eroded, width: warped.width, height: warped.height, radius: max(2, Int((faceWidth * 0.045).rounded())))
            // Feather stays inside the jaw. It must not bleed out into the hair.
            mask = zip(softened, solid).map { $0 * $1 }
            let holes = swap.skinHoles.map {
                Rect2D(x: $0.x - bounds.x, y: $0.y - bounds.y, width: $0.width, height: $0.height)
            }
            matchColor(&warped, solid: solid, base: canvas, holes: holes)
        }
        blend(warped, mask: mask, onto: &canvas, bounds: local)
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

    /// Shifts the donor face so its skin matches the same person's skin on the base photo.
    /// Exposure, hue, saturation, and contrast come from cheek and forehead pixels.
    /// Eyes, mouth interior, hat, hair, and blown highlights are left out of that measurement.
    private static func matchColor(
        _ warped: inout PixelBuffer,
        solid: [Float],
        base: PixelBuffer,
        holes: [Rect2D]
    ) {
        var donorSkin: [LabColor] = []
        var baseSkin: [LabColor] = []
        for row in 0..<warped.height {
            for column in 0..<warped.width {
                let index = row * warped.width + column
                guard solid[index] > 0.82 else { continue }
                let point = Point2D(x: Double(column) + 0.5, y: Double(row) + 0.5)
                if holes.contains(where: { $0.contains(point) }) { continue }
                let donorColor = warped.color(column: column, yUpRow: row)
                let baseColor = base.color(x: column, yUp: row)
                let donorLab = labColor(donorColor)
                let baseLab = labColor(baseColor)
                guard SkinColorMatch.isSkin(L: donorLab.L, a: donorLab.a, b: donorLab.b, brightestChannel: brightest(donorColor)),
                      SkinColorMatch.isSkin(L: baseLab.L, a: baseLab.a, b: baseLab.b, brightestChannel: brightest(baseColor)) else {
                    continue
                }
                donorSkin.append(donorLab)
                baseSkin.append(baseLab)
            }
        }
        guard donorSkin.count >= 24,
              let donorStats = SkinColorMatch.stats(donorSkin),
              let baseStats = SkinColorMatch.stats(baseSkin) else { return }
        for row in 0..<warped.height {
            for column in 0..<warped.width where solid[row * warped.width + column] > 0.2 {
                let lab = labColor(warped.color(column: column, yUpRow: row))
                let moved = SkinColorMatch.transfer(lab, from: donorStats, to: baseStats)
                warped.set(column: column, yUpRow: row, color: labToRgb(moved.L, moved.a, moved.b))
            }
        }
        evenLighting(&warped, solid: solid, base: base, holes: holes)
    }

    /// A smooth leftover correction when one side of the face is lit differently
    /// from the other. The grid is coarse, so pores and the smile stay put.
    private static func evenLighting(
        _ warped: inout PixelBuffer,
        solid: [Float],
        base: PixelBuffer,
        holes: [Rect2D]
    ) {
        let columns = 6
        let rows = 6
        var sumL = [Double](repeating: 0, count: columns * rows)
        var sumA = sumL
        var sumB = sumL
        var counts = [Int](repeating: 0, count: columns * rows)
        for row in 0..<warped.height {
            for column in 0..<warped.width {
                let index = row * warped.width + column
                guard solid[index] > 0.82 else { continue }
                let point = Point2D(x: Double(column) + 0.5, y: Double(row) + 0.5)
                if holes.contains(where: { $0.contains(point) }) { continue }
                let donorColor = warped.color(column: column, yUpRow: row)
                let baseColor = base.color(x: column, yUp: row)
                let donorLab = labColor(donorColor)
                let baseLab = labColor(baseColor)
                guard SkinColorMatch.isSkin(L: donorLab.L, a: donorLab.a, b: donorLab.b, brightestChannel: brightest(donorColor)),
                      SkinColorMatch.isSkin(L: baseLab.L, a: baseLab.a, b: baseLab.b, brightestChannel: brightest(baseColor)) else {
                    continue
                }
                let cell = cellIndex(column: column, row: row, width: warped.width, height: warped.height, columns: columns, rows: rows)
                sumL[cell] += baseLab.L - donorLab.L
                sumA[cell] += baseLab.a - donorLab.a
                sumB[cell] += baseLab.b - donorLab.b
                counts[cell] += 1
            }
        }
        var residualL = [Double](repeating: 0, count: columns * rows)
        var residualA = residualL
        var residualB = residualL
        var known = [Bool](repeating: false, count: columns * rows)
        for cell in 0..<(columns * rows) where counts[cell] >= 8 {
            residualL[cell] = sumL[cell] / Double(counts[cell])
            residualA[cell] = sumA[cell] / Double(counts[cell])
            residualB[cell] = sumB[cell] / Double(counts[cell])
            known[cell] = true
        }
        guard known.contains(true) else { return }
        fillMissing(&residualL, known: known, columns: columns, rows: rows)
        fillMissing(&residualA, known: known, columns: columns, rows: rows)
        fillMissing(&residualB, known: known, columns: columns, rows: rows)
        residualL = blurGrid(residualL, columns: columns, rows: rows)
        residualA = blurGrid(residualA, columns: columns, rows: rows)
        residualB = blurGrid(residualB, columns: columns, rows: rows)
        for row in 0..<warped.height {
            for column in 0..<warped.width where solid[row * warped.width + column] > 0.2 {
                let fx = (Double(column) + 0.5) / Double(warped.width) * Double(columns) - 0.5
                let fy = (Double(row) + 0.5) / Double(warped.height) * Double(rows) - 0.5
                let dL = clampResidual(sampleGrid(residualL, columns: columns, rows: rows, x: fx, y: fy), limit: 4)
                let da = clampResidual(sampleGrid(residualA, columns: columns, rows: rows, x: fx, y: fy), limit: 3)
                let db = clampResidual(sampleGrid(residualB, columns: columns, rows: rows, x: fx, y: fy), limit: 3)
                if abs(dL) < 0.15 && abs(da) < 0.15 && abs(db) < 0.15 { continue }
                let lab = labColor(warped.color(column: column, yUpRow: row))
                warped.set(
                    column: column,
                    yUpRow: row,
                    color: labToRgb(lab.L + dL * 0.7, lab.a + da * 0.7, lab.b + db * 0.7)
                )
            }
        }
    }

    private static func brightest(_ color: PixelColor) -> Double {
        max(color.red, max(color.green, color.blue))
    }

    private static func labColor(_ color: PixelColor) -> LabColor {
        let lab = rgbToLab(color)
        return LabColor(L: lab.0, a: lab.1, b: lab.2)
    }

    private static func cellIndex(column: Int, row: Int, width: Int, height: Int, columns: Int, rows: Int) -> Int {
        let cellX = min(columns - 1, max(0, column * columns / max(width, 1)))
        let cellY = min(rows - 1, max(0, row * rows / max(height, 1)))
        return cellY * columns + cellX
    }

    private static func fillMissing(_ values: inout [Double], known: [Bool], columns: Int, rows: Int) {
        for cell in values.indices where !known[cell] {
            let x = cell % columns
            let y = cell / columns
            var best = Double.greatestFiniteMagnitude
            var chosen = 0.0
            for other in values.indices where known[other] {
                let dx = Double(other % columns - x)
                let dy = Double(other / columns - y)
                let distance = dx * dx + dy * dy
                if distance < best {
                    best = distance
                    chosen = values[other]
                }
            }
            values[cell] = chosen
        }
    }

    private static func blurGrid(_ values: [Double], columns: Int, rows: Int) -> [Double] {
        var blurred = values
        for y in 0..<rows {
            for x in 0..<columns {
                var sum = 0.0
                var count = 0.0
                for oy in -1...1 {
                    for ox in -1...1 {
                        let nx = x + ox
                        let ny = y + oy
                        guard nx >= 0, ny >= 0, nx < columns, ny < rows else { continue }
                        sum += values[ny * columns + nx]
                        count += 1
                    }
                }
                blurred[y * columns + x] = sum / count
            }
        }
        return blurred
    }

    private static func sampleGrid(_ values: [Double], columns: Int, rows: Int, x: Double, y: Double) -> Double {
        let x0 = min(columns - 1, max(0, Int(floor(x))))
        let y0 = min(rows - 1, max(0, Int(floor(y))))
        let x1 = min(columns - 1, x0 + 1)
        let y1 = min(rows - 1, y0 + 1)
        let tx = min(1, max(0, x - Double(x0)))
        let ty = min(1, max(0, y - Double(y0)))
        let top = values[y0 * columns + x0] * (1 - tx) + values[y0 * columns + x1] * tx
        let bottom = values[y1 * columns + x0] * (1 - tx) + values[y1 * columns + x1] * tx
        return top * (1 - ty) + bottom * ty
    }

    private static func clampResidual(_ value: Double, limit: Double) -> Double {
        min(limit, max(-limit, value))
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
