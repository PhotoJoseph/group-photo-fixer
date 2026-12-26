import Foundation

/// A rotation, uniform scale, and slide. Maps a source point onto a destination point.
struct Similarity2D: Equatable, Sendable {
    var scale: Double
    /// Radians, counter-clockwise.
    var rotation: Double
    var translationX: Double
    var translationY: Double

    func apply(_ point: Point2D) -> Point2D {
        let cosine = cos(rotation)
        let sine = sin(rotation)
        return Point2D(
            x: scale * (cosine * point.x - sine * point.y) + translationX,
            y: scale * (sine * point.x + cosine * point.y) + translationY
        )
    }

    var asHomography: Homography2D {
        let cosine = cos(rotation) * scale
        let sine = sin(rotation) * scale
        return Homography2D(m: [
            cosine, -sine, translationX,
            sine, cosine, translationY,
            0, 0, 1
        ])
    }
}

/// Six-number warp: x' = a x + b y + tx, y' = c x + d y + ty. This can skew.
struct Affine2D: Equatable, Sendable {
    var a: Double
    var b: Double
    var tx: Double
    var c: Double
    var d: Double
    var ty: Double

    func apply(_ point: Point2D) -> Point2D {
        Point2D(
            x: a * point.x + b * point.y + tx,
            y: c * point.x + d * point.y + ty
        )
    }

    var asHomography: Homography2D {
        Homography2D(m: [a, b, tx, c, d, ty, 0, 0, 1])
    }
}

/// Perspective warp. Nine numbers, row by row. The last one is usually 1.
struct Homography2D: Equatable, Sendable {
    var m: [Double]

    static let identity = Homography2D(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    func apply(_ point: Point2D) -> Point2D {
        let weight = m[6] * point.x + m[7] * point.y + m[8]
        guard weight.isFinite, abs(weight) > 1e-12 else { return point }
        return Point2D(
            x: (m[0] * point.x + m[1] * point.y + m[2]) / weight,
            y: (m[3] * point.x + m[4] * point.y + m[5]) / weight
        )
    }

    func inverted() -> Homography2D? {
        let a = m
        guard a.count == 9 else { return nil }
        let det = a[0] * (a[4] * a[8] - a[5] * a[7])
            - a[1] * (a[3] * a[8] - a[5] * a[6])
            + a[2] * (a[3] * a[7] - a[4] * a[6])
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        let inv = 1 / det
        return Homography2D(m: [
            (a[4] * a[8] - a[5] * a[7]) * inv,
            (a[2] * a[7] - a[1] * a[8]) * inv,
            (a[1] * a[5] - a[2] * a[4]) * inv,
            (a[5] * a[6] - a[3] * a[8]) * inv,
            (a[0] * a[8] - a[2] * a[6]) * inv,
            (a[2] * a[3] - a[0] * a[5]) * inv,
            (a[3] * a[7] - a[4] * a[6]) * inv,
            (a[1] * a[6] - a[0] * a[7]) * inv,
            (a[0] * a[4] - a[1] * a[3]) * inv
        ])
    }

    /// `self` is applied after `other`: result(p) = self(other(p)).
    func multiplied(by other: Homography2D) -> Homography2D {
        var out = [Double](repeating: 0, count: 9)
        for row in 0..<3 {
            for col in 0..<3 {
                var sum = 0.0
                for k in 0..<3 {
                    sum += m[row * 3 + k] * other.m[k * 3 + col]
                }
                out[row * 3 + col] = sum
            }
        }
        return Homography2D(m: out)
    }
}

/// One triangle of a piecewise face warp. `toSource` maps a point on the base face back to the donor.
struct MeshTriangle: Equatable, Sendable {
    var destination: [Point2D]
    var toSource: Affine2D
}

/// The warp chosen for one face, always stored as a homography so the compositor has one path.
struct FaceWarp: Equatable, Sendable {
    var homography: Homography2D
    /// Average distance, in the same units as the points, after the warp.
    var residual: Double
    /// "similarity", "affine", or "homography".
    var model: String
}

/// Fits a face in one photo onto the same face in another.
///
/// Similarity covers a turned camera. Affine adds skew. A homography covers a
/// head that tips toward the lens. Points that sit far from the rest are dropped
/// before the fit, so one bad landmark does not drag the face off target.
enum FaceAlignmentMath {
    static func similarity(from source: [Point2D], to destination: [Point2D]) -> Similarity2D? {
        guard source.count == destination.count, source.count >= 2 else { return nil }
        let sourceCenter = centroid(source)
        let destinationCenter = centroid(destination)
        var dot = 0.0
        var cross = 0.0
        var sourceEnergy = 0.0
        for index in source.indices {
            let px = source[index].x - sourceCenter.x
            let py = source[index].y - sourceCenter.y
            let qx = destination[index].x - destinationCenter.x
            let qy = destination[index].y - destinationCenter.y
            dot += px * qx + py * qy
            cross += px * qy - py * qx
            sourceEnergy += px * px + py * py
        }
        guard sourceEnergy > 1e-12 else { return nil }
        let rotation = atan2(cross, dot)
        let scale = (dot * dot + cross * cross).squareRoot() / sourceEnergy
        guard scale.isFinite, scale > 1e-8 else { return nil }
        let cosine = cos(rotation)
        let sine = sin(rotation)
        let translationX = destinationCenter.x - scale * (cosine * sourceCenter.x - sine * sourceCenter.y)
        let translationY = destinationCenter.y - scale * (sine * sourceCenter.x + cosine * sourceCenter.y)
        return Similarity2D(
            scale: scale,
            rotation: rotation,
            translationX: translationX,
            translationY: translationY
        )
    }

    static func affine(from source: [Point2D], to destination: [Point2D]) -> Affine2D? {
        guard source.count == destination.count, source.count >= 3 else { return nil }
        var xx = 0.0, xy = 0.0, xSum = 0.0, yy = 0.0, ySum = 0.0, count = 0.0
        var xQx = 0.0, yQx = 0.0, qX = 0.0
        var xQy = 0.0, yQy = 0.0, qY = 0.0
        for index in source.indices {
            let x = source[index].x
            let y = source[index].y
            let dx = destination[index].x
            let dy = destination[index].y
            xx += x * x
            xy += x * y
            xSum += x
            yy += y * y
            ySum += y
            count += 1
            xQx += x * dx
            yQx += y * dx
            qX += dx
            xQy += x * dy
            yQy += y * dy
            qY += dy
        }
        let normal = [
            [xx, xy, xSum],
            [xy, yy, ySum],
            [xSum, ySum, count]
        ]
        guard let xRow = LinearEquations.solve(normal, [xQx, yQx, qX]),
              let yRow = LinearEquations.solve(normal, [xQy, yQy, qY]) else {
            return nil
        }
        return Affine2D(a: xRow[0], b: xRow[1], tx: xRow[2], c: yRow[0], d: yRow[1], ty: yRow[2])
    }

    static func homography(from source: [Point2D], to destination: [Point2D]) -> Homography2D? {
        guard source.count == destination.count, source.count >= 4 else { return nil }
        let sourceNorm = Normalizer(points: source)
        let destinationNorm = Normalizer(points: destination)
        let normalizedSource = source.map(sourceNorm.apply)
        let normalizedDestination = destination.map(destinationNorm.apply)

        var normal = Array(repeating: Array(repeating: 0.0, count: 8), count: 8)
        var rightHand = Array(repeating: 0.0, count: 8)
        for index in normalizedSource.indices {
            let x = normalizedSource[index].x
            let y = normalizedSource[index].y
            let dx = normalizedDestination[index].x
            let dy = normalizedDestination[index].y
            let rows = [
                ([x, y, 1, 0, 0, 0, -x * dx, -y * dx], dx),
                ([0, 0, 0, x, y, 1, -x * dy, -y * dy], dy)
            ]
            for (row, target) in rows {
                for col in 0..<8 {
                    rightHand[col] += row[col] * target
                    for other in 0..<8 {
                        normal[col][other] += row[col] * row[other]
                    }
                }
            }
        }
        guard let solved = LinearEquations.solve(normal, rightHand), solved.count == 8 else { return nil }
        let normalized = Homography2D(m: [
            solved[0], solved[1], solved[2],
            solved[3], solved[4], solved[5],
            solved[6], solved[7], 1
        ])
        guard let destinationUndo = destinationNorm.matrix.inverted() else { return nil }
        return destinationUndo.multiplied(by: normalized).multiplied(by: sourceNorm.matrix)
    }

    /// Drops landmarks that disagree with a similarity fit, then picks the simplest
    /// warp that explains the rest. A homography is used only when it is clearly better.
    static func align(source: [Point2D], destination: [Point2D]) -> FaceWarp? {
        let trimmed = withoutOutliers(source: source, destination: destination)
        guard trimmed.source.count >= 2,
              let similarityFit = similarity(from: trimmed.source, to: trimmed.destination) else {
            return nil
        }
        var best = FaceWarp(
            homography: similarityFit.asHomography,
            residual: meanResidual(similarityFit.apply, source: trimmed.source, destination: trimmed.destination),
            model: "similarity"
        )
        if let affineFit = affine(from: trimmed.source, to: trimmed.destination) {
            let residual = meanResidual(affineFit.apply, source: trimmed.source, destination: trimmed.destination)
            if residual <= best.residual * 1.02 {
                best = FaceWarp(homography: affineFit.asHomography, residual: residual, model: "affine")
            }
        }
        if let perspective = homography(from: trimmed.source, to: trimmed.destination),
           perspectiveIsCalm(perspective, around: trimmed.destination) {
            let residual = meanResidual(perspective.apply, source: trimmed.source, destination: trimmed.destination)
            if residual < best.residual * 0.9 {
                best = FaceWarp(homography: perspective, residual: residual, model: "homography")
            }
        }
        return best
    }

    /// Piecewise warp. A triangle whose source and destination wind in opposite
    /// directions is left out: that is a flipped mouth or eye, and painting it
    /// tears the face.
    static func mesh(source: [Point2D], destination: [Point2D]) -> [MeshTriangle] {
        guard source.count == destination.count, source.count >= 3 else { return [] }
        let sourceCenter = centroid(source)
        let destinationCenter = centroid(destination)
        let order = destination.indices.sorted { left, right in
            angle(destination[left], around: destinationCenter) < angle(destination[right], around: destinationCenter)
        }
        var triangles: [MeshTriangle] = []
        for index in order.indices {
            let first = order[index]
            let second = order[(index + 1) % order.count]
            let destinationTriangle = [destinationCenter, destination[first], destination[second]]
            let sourceTriangle = [sourceCenter, source[first], source[second]]
            let destArea = signedArea(destinationTriangle)
            let sourceArea = signedArea(sourceTriangle)
            guard destArea * sourceArea > 1e-8,
                  let toSource = affine(from: destinationTriangle, to: sourceTriangle) else {
                continue
            }
            triangles.append(MeshTriangle(destination: destinationTriangle, toSource: toSource))
        }
        return triangles
    }

    /// Every fan triangle, or nothing. One rejected triangle means the mesh has
    /// a hole, so the caller should use the single global warp instead.
    static func foldFreeMesh(source: [Point2D], destination: [Point2D]) -> [MeshTriangle] {
        let built = mesh(source: source, destination: destination)
        guard built.count == source.count, source.count >= 3 else { return [] }
        return built
    }

    /// True when neighboring samples of the mesh jump farther than a smooth warp would.
    static func meshIsTorn(_ mesh: [MeshTriangle], fallback: Homography2D, region: Rect2D) -> Bool {
        guard !mesh.isEmpty, region.width > 1, region.height > 1 else { return false }
        let steps = 6
        var samples = Array(repeating: Array(repeating: Point2D(x: 0, y: 0), count: steps + 1), count: steps + 1)
        for row in 0...steps {
            for column in 0...steps {
                let point = Point2D(
                    x: region.x + region.width * Double(column) / Double(steps),
                    y: region.y + region.height * Double(row) / Double(steps)
                )
                samples[row][column] = sourcePoint(at: point, mesh: mesh, fallback: fallback)
            }
        }
        let limit = max(region.width, region.height) / Double(steps) * 3.5
        for row in 0...steps {
            for column in 0...steps {
                if column < steps, samples[row][column].distance(to: samples[row][column + 1]) > limit {
                    return true
                }
                if row < steps, samples[row][column].distance(to: samples[row + 1][column]) > limit {
                    return true
                }
            }
        }
        return false
    }

    /// A local mesh only when it cannot fold and it stays close to the global warp.
    /// Anything else is dropped so the face is one similarity, affine, or homography.
    static func meshForCompositing(
        source: [Point2D],
        destination: [Point2D],
        global: Homography2D,
        faceWidth: Double
    ) -> [MeshTriangle] {
        let built = foldFreeMesh(source: source, destination: destination)
        guard !built.isEmpty, let inverse = global.inverted() else { return [] }
        let limit = max(3, faceWidth * 0.05)
        for triangle in built {
            for point in triangle.destination {
                let local = triangle.toSource.apply(point)
                let smooth = inverse.apply(point)
                if local.distance(to: smooth) > limit { return [] }
            }
        }
        let region = boundsOf(destination)
        if meshIsTorn(built, fallback: global, region: region) { return [] }
        return built
    }

    private static func boundsOf(_ points: [Point2D]) -> Rect2D {
        guard let lowX = points.map(\.x).min(), let highX = points.map(\.x).max(),
              let lowY = points.map(\.y).min(), let highY = points.map(\.y).max() else {
            return .zero
        }
        return Rect2D(x: lowX, y: lowY, width: max(1, highX - lowX), height: max(1, highY - lowY))
    }

    /// Where a base-photo pixel should sample the donor. The mesh wins inside the face.
    static func sourcePoint(at destination: Point2D, mesh triangles: [MeshTriangle], fallback: Homography2D) -> Point2D {
        for triangle in triangles where contains(destination, triangle: triangle.destination) {
            return triangle.toSource.apply(destination)
        }
        return fallback.inverted()?.apply(destination) ?? destination
    }

    static func meanResidual(
        _ transform: (Point2D) -> Point2D,
        source: [Point2D],
        destination: [Point2D]
    ) -> Double {
        guard source.count == destination.count, !source.isEmpty else { return .infinity }
        let total = zip(source, destination).reduce(0.0) { sum, pair in
            sum + transform(pair.0).distance(to: pair.1)
        }
        return total / Double(source.count)
    }

    /// True when the warp mirrors the face. A mirror turns a mouth into a tear.
    static func isReflection(_ homography: Homography2D) -> Bool {
        let det = homography.m[0] * homography.m[4] - homography.m[1] * homography.m[3]
        return det <= 0
    }

    /// True when a point above the eyes stays above them after the warp.
    static func keepsUpright(_ homography: Homography2D, leftEye: Point2D, rightEye: Point2D) -> Bool {
        let span = max(leftEye.distance(to: rightEye), 1)
        let mid = Point2D(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
        let acrossX = (rightEye.x - leftEye.x) / span
        let acrossY = (rightEye.y - leftEye.y) / span
        let above = Point2D(x: mid.x - acrossY * span * 0.5, y: mid.y + acrossX * span * 0.5)
        let mappedEye = homography.apply(mid)
        let mappedAbove = homography.apply(above)
        return mappedAbove.y > mappedEye.y
    }

    /// True when the eyes, nose, and mouth corners land on the target face.
    static func landsOnFeatures(
        source: [Point2D],
        destination: [Point2D],
        homography: Homography2D,
        faceWidth: Double
    ) -> Bool {
        guard source.count == destination.count, source.count >= 3, faceWidth > 1 else { return false }
        guard !isReflection(homography) else { return false }
        let limit = faceWidth * 0.12
        for (from, to) in zip(source, destination) {
            if homography.apply(from).distance(to: to) > limit { return false }
        }
        return true
    }

    /// A pasted face whose eyes are this far from the base eye spacing is the wrong size.
    static let maximumEyeScaleError = 0.08

    /// How far the warped eye spacing misses the base spacing, as a fraction. Nil without both eyes.
    static func eyeScaleError(
        homography: Homography2D,
        donorLeft: Point2D?,
        donorRight: Point2D?,
        baseLeft: Point2D?,
        baseRight: Point2D?
    ) -> Double? {
        guard let donorLeft, let donorRight, let baseLeft, let baseRight else { return nil }
        let baseGap = baseLeft.distance(to: baseRight)
        let warpedGap = homography.apply(donorLeft).distance(to: homography.apply(donorRight))
        guard baseGap > 1, warpedGap > 1 else { return nil }
        return abs(warpedGap / baseGap - 1)
    }

    /// One scale, one rotation, and a slide that puts the donor eyes on the base eyes.
    static func lockingEyes(
        donorLeft: Point2D?,
        donorRight: Point2D?,
        baseLeft: Point2D?,
        baseRight: Point2D?
    ) -> Homography2D? {
        guard let donorLeft, let donorRight, let baseLeft, let baseRight else { return nil }
        let donorGap = donorLeft.distance(to: donorRight)
        let baseGap = baseLeft.distance(to: baseRight)
        guard donorGap > 1, baseGap > 1 else { return nil }
        let scale = baseGap / donorGap
        let rotation = atan2(baseRight.y - baseLeft.y, baseRight.x - baseLeft.x)
            - atan2(donorRight.y - donorLeft.y, donorRight.x - donorLeft.x)
        let spin = Similarity2D(scale: scale, rotation: rotation, translationX: 0, translationY: 0)
        let mapped = spin.apply(donorLeft)
        return Similarity2D(
            scale: scale,
            rotation: rotation,
            translationX: baseLeft.x - mapped.x,
            translationY: baseLeft.y - mapped.y
        ).asHomography
    }

    /// A swap whose landmarks still miss by more than this should be flagged, not pasted.
    static func isReliable(residual: Double, faceWidth: Double) -> Bool {
        guard residual.isFinite, faceWidth > 1 else { return false }
        return residual <= max(4.0, faceWidth * 0.08)
    }

    /// Moves one face box onto another when landmarks are missing. No rotation.
    static func similarityMatching(sourceBox: Rect2D, to destinationBox: Rect2D) -> Similarity2D {
        let scale = destinationBox.width / max(sourceBox.width, 1)
        return Similarity2D(
            scale: scale,
            rotation: 0,
            translationX: destinationBox.midX - scale * sourceBox.midX,
            translationY: destinationBox.midY - scale * sourceBox.midY
        )
    }

    private static func withoutOutliers(
        source: [Point2D],
        destination: [Point2D]
    ) -> (source: [Point2D], destination: [Point2D]) {
        guard source.count == destination.count, source.count >= 4,
              let rough = similarity(from: source, to: destination) else {
            return (source, destination)
        }
        let residuals = zip(source, destination).map { rough.apply($0).distance(to: $1) }
        let median = residuals.sorted()[residuals.count / 2]
        let limit = max(median * 3, 1e-3)
        var keptSource: [Point2D] = []
        var keptDestination: [Point2D] = []
        for index in source.indices where residuals[index] <= limit {
            keptSource.append(source[index])
            keptDestination.append(destination[index])
        }
        guard keptSource.count >= 2 else { return (source, destination) }
        return (keptSource, keptDestination)
    }

    private static func perspectiveIsCalm(_ homography: Homography2D, around points: [Point2D]) -> Bool {
        let center = centroid(points)
        let square = [
            Point2D(x: center.x - 10, y: center.y - 10),
            Point2D(x: center.x + 10, y: center.y - 10),
            Point2D(x: center.x + 10, y: center.y + 10),
            Point2D(x: center.x - 10, y: center.y + 10)
        ]
        let mapped = square.map(homography.apply)
        guard mapped.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        let area = abs(signedArea([mapped[0], mapped[1], mapped[2]])) + abs(signedArea([mapped[0], mapped[2], mapped[3]]))
        guard area > 20 else { return false }
        let width = mapped[1].distance(to: mapped[0])
        let height = mapped[3].distance(to: mapped[0])
        guard width > 1, height > 1 else { return false }
        return max(width, height) / min(width, height) < 8
    }

    private static func centroid(_ points: [Point2D]) -> Point2D {
        let count = Double(points.count)
        let x = points.reduce(0.0) { $0 + $1.x } / count
        let y = points.reduce(0.0) { $0 + $1.y } / count
        return Point2D(x: x, y: y)
    }

    private static func angle(_ point: Point2D, around center: Point2D) -> Double {
        atan2(point.y - center.y, point.x - center.x)
    }

    private static func signedArea(_ triangle: [Point2D]) -> Double {
        guard triangle.count >= 3 else { return 0 }
        return (triangle[1].x - triangle[0].x) * (triangle[2].y - triangle[0].y)
            - (triangle[2].x - triangle[0].x) * (triangle[1].y - triangle[0].y)
    }

    private static func contains(_ point: Point2D, triangle: [Point2D]) -> Bool {
        guard triangle.count == 3 else { return false }
        let area = signedArea(triangle)
        guard abs(area) > 1e-12 else { return false }
        let a = ((triangle[1].y - triangle[2].y) * (point.x - triangle[2].x)
            + (triangle[2].x - triangle[1].x) * (point.y - triangle[2].y)) / area
        let b = ((triangle[2].y - triangle[0].y) * (point.x - triangle[2].x)
            + (triangle[0].x - triangle[2].x) * (point.y - triangle[2].y)) / area
        let c = 1 - a - b
        return a >= -1e-6 && b >= -1e-6 && c >= -1e-6
    }
}

private struct Normalizer {
    var matrix: Homography2D

    init(points: [Point2D]) {
        let count = Double(points.count)
        let centerX = points.reduce(0.0) { $0 + $1.x } / count
        let centerY = points.reduce(0.0) { $0 + $1.y } / count
        let meanDistance = points.reduce(0.0) { sum, point in
            let dx = point.x - centerX
            let dy = point.y - centerY
            return sum + (dx * dx + dy * dy).squareRoot()
        } / count
        let scale = meanDistance > 1e-9 ? 2.0.squareRoot() / meanDistance : 1
        matrix = Homography2D(m: [
            scale, 0, -scale * centerX,
            0, scale, -scale * centerY,
            0, 0, 1
        ])
    }

    func apply(_ point: Point2D) -> Point2D {
        matrix.apply(point)
    }
}

/// The same facial points in one photo, in pixels. Missing parts stay nil so two
/// photos are compared only on the points both of them actually have.
struct FaceLandmarkMap: Equatable, Sendable {
    var leftEye: Point2D?
    var rightEye: Point2D?
    var nose: Point2D?
    var mouthLeft: Point2D?
    var mouthRight: Point2D?
    var mouthBottom: Point2D?
    var mouthCenter: Point2D?
    /// Jaw from one temple, under the chin, to the other temple. Empty when unknown.
    var jaw: [Point2D]
    var foreheadLeft: Point2D?
    var foreheadCenter: Point2D?
    var foreheadRight: Point2D?
    /// Eyebrow centers. They stay put when the mouth opens.
    var leftEyebrow: Point2D? = nil
    var rightEyebrow: Point2D? = nil

    static let empty = FaceLandmarkMap(
        leftEye: nil, rightEye: nil, nose: nil,
        mouthLeft: nil, mouthRight: nil, mouthBottom: nil, mouthCenter: nil,
        jaw: [], foreheadLeft: nil, foreheadCenter: nil, foreheadRight: nil
    )

    /// Points in the same order, kept only where both faces have that point.
    func correspondence(with destination: FaceLandmarkMap) -> (source: [Point2D], destination: [Point2D]) {
        var sourcePoints: [Point2D] = []
        var destinationPoints: [Point2D] = []
        func add(_ source: Point2D?, _ target: Point2D?) {
            guard let source, let target else { return }
            sourcePoints.append(source)
            destinationPoints.append(target)
        }
        add(leftEye, destination.leftEye)
        add(rightEye, destination.rightEye)
        add(nose, destination.nose)
        add(mouthLeft, destination.mouthLeft)
        add(mouthRight, destination.mouthRight)
        add(mouthBottom, destination.mouthBottom)
        add(mouthCenter, destination.mouthCenter)
        let jawCount = min(jaw.count, destination.jaw.count)
        if jawCount >= 5 {
            for index in 0..<jawCount {
                sourcePoints.append(jaw[index])
                destinationPoints.append(destination.jaw[index])
            }
        }
        add(foreheadLeft, destination.foreheadLeft)
        add(foreheadCenter, destination.foreheadCenter)
        add(foreheadRight, destination.foreheadRight)
        return (sourcePoints, destinationPoints)
    }

    /// Eyes, eyebrows, and the nose bridge. The jaw and mouth move when someone
    /// laughs, so they are not allowed to pull an open-mouth chin up onto a
    /// closed-mouth face. Forehead points fill in when the eyebrows were missed.
    func anchorCorrespondence(with destination: FaceLandmarkMap) -> (source: [Point2D], destination: [Point2D]) {
        var sourcePoints: [Point2D] = []
        var destinationPoints: [Point2D] = []
        func add(_ source: Point2D?, _ target: Point2D?) {
            guard let source, let target else { return }
            sourcePoints.append(source)
            destinationPoints.append(target)
        }
        add(leftEye, destination.leftEye)
        add(rightEye, destination.rightEye)
        add(leftEyebrow, destination.leftEyebrow)
        add(rightEyebrow, destination.rightEyebrow)
        add(nose, destination.nose)
        if leftEyebrow == nil || destination.leftEyebrow == nil
            || rightEyebrow == nil || destination.rightEyebrow == nil {
            add(foreheadLeft, destination.foreheadLeft)
            add(foreheadCenter, destination.foreheadCenter)
            add(foreheadRight, destination.foreheadRight)
        }
        return (sourcePoints, destinationPoints)
    }

    /// A closed skin outline: the cheeks and chin, shut across the brow.
    /// The sides are pulled in so hair beside the face stays outside.
    func skinOutline() -> [Point2D] {
        guard jaw.count >= 5, let leftEye, let rightEye else { return jaw }
        let span = max(leftEye.distance(to: rightEye), 1)
        // Drop only the last point at each temple. The rest of the jaw is skin.
        let cheek = jaw.count > 6 ? Array(jaw.dropFirst(1).dropLast(1)) : jaw
        guard cheek.count >= 3 else { return jaw }
        let mid = Point2D(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
        var upX = 0.0
        var upY = 1.0
        if let nose {
            upX = mid.x - nose.x
            upY = mid.y - nose.y
            let length = max((upX * upX + upY * upY).squareRoot(), 1)
            upX /= length
            upY /= length
        }
        let acrossX = (rightEye.x - leftEye.x) / span
        let acrossY = (rightEye.y - leftEye.y) / span
        let lift = span * 0.28
        let half = span * 0.62
        let browCenter = Point2D(x: mid.x + upX * lift, y: mid.y + upY * lift)
        let browLeft = Point2D(x: browCenter.x - acrossX * half, y: browCenter.y - acrossY * half)
        let browRight = Point2D(x: browCenter.x + acrossX * half, y: browCenter.y + acrossY * half)
        var outline = cheek
        if let last = cheek.last, last.distance(to: browRight) <= last.distance(to: browLeft) {
            outline.append(browRight)
            outline.append(browCenter)
            outline.append(browLeft)
        } else {
            outline.append(browLeft)
            outline.append(browCenter)
            outline.append(browRight)
        }
        return outline
    }

    /// Base skin outline, opened to the aligned donor's whole lower face when
    /// that jaw or chin sits outside the closed-mouth base. The sides of the
    /// jaw stay in the loop, so the paste is the lower half of the face rather
    /// than the mouth alone. The extra reach is capped so a collar stays out.
    func skinOutline(coveringLowerJaw alignedDonorJaw: [Point2D]) -> [Point2D] {
        let base = skinOutline()
        guard jaw.count >= 5, alignedDonorJaw.count >= 5, let leftEye, let rightEye else { return base }
        let span = max(leftEye.distance(to: rightEye), 1)
        let mid = Point2D(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
        let noseY = nose?.y ?? (mid.y - span * 0.45)
        let baseChinY = jaw.map(\.y).min() ?? 0
        let maxDrop = span * 0.42
        let floorY = baseChinY - maxDrop
        let cheek = jaw.count > 6 ? Array(jaw.dropFirst(1).dropLast(1)) : jaw
        let donorCheek = alignedDonorJaw.count > 6
            ? Array(alignedDonorJaw.dropFirst(1).dropLast(1))
            : alignedDonorJaw
        guard cheek.count >= 3, donorCheek.count >= 3 else { return base }

        var opened = false
        var lower: [Point2D] = []
        for (index, basePoint) in cheek.enumerated() {
            let donorPoint = matchedJawPoint(basePoint, index: index, donor: donorCheek)
            let onLowerFace = basePoint.y <= noseY + span * 0.08 || donorPoint.y <= noseY + span * 0.08
            var chosen = basePoint
            if onLowerFace {
                let donorOutside = donorPoint.distance(to: mid) > basePoint.distance(to: mid) + 0.4
                    || donorPoint.y < basePoint.y - 0.4
                if donorOutside {
                    chosen = donorPoint
                    opened = true
                }
            }
            if chosen.y < floorY {
                chosen.y = floorY
                opened = true
            }
            lower.append(chosen)
        }
        guard opened else { return base }

        // Push the lower jaw out just enough that the soft edge can sit on the
        // chin. Without this, the inward feather leaves the closed-mouth jaw
        // showing around a pasted mouth.
        let pad = span * 0.10
        lower = lower.map { point in
            guard point.y <= noseY + span * 0.05 else { return point }
            let dx = point.x - mid.x
            let dy = point.y - mid.y
            let length = max((dx * dx + dy * dy).squareRoot(), 1)
            var pushed = Point2D(x: point.x + dx / length * pad, y: point.y + dy / length * pad)
            if pushed.y < floorY { pushed.y = floorY }
            let maxSide = span * 1.22
            if pushed.x < mid.x - maxSide { pushed.x = mid.x - maxSide }
            if pushed.x > mid.x + maxSide { pushed.x = mid.x + maxSide }
            return pushed
        }

        // Close across the brow the same way the base outline does, so the
        // loop stays a single face instead of a chin strip.
        let brow = Array(base.suffix(3))
        guard brow.count == 3, let last = lower.last else { return base }
        let browRight = brow[0].x >= brow[2].x ? brow[0] : brow[2]
        let browLeft = brow[0].x >= brow[2].x ? brow[2] : brow[0]
        let browCenter = brow[1]
        if last.distance(to: browRight) <= last.distance(to: browLeft) {
            return lower + [browRight, browCenter, browLeft]
        }
        return lower + [browLeft, browCenter, browRight]
    }

    /// Pair a base jaw sample with the donor jaw. Matching counts keep the
    /// contour order. Otherwise the nearest donor point is used.
    private func matchedJawPoint(_ basePoint: Point2D, index: Int, donor: [Point2D]) -> Point2D {
        if donor.indices.contains(index) {
            return donor[index]
        }
        return donor.min(by: { $0.distance(to: basePoint) < $1.distance(to: basePoint) }) ?? basePoint
    }

    /// Eyes, nose, jaw, and forehead. The mouth is left out so an open smile
    /// does not drag the rest of the face, and is not warped on its own.
    func stableCorrespondence(with destination: FaceLandmarkMap) -> (source: [Point2D], destination: [Point2D]) {
        var sourcePoints: [Point2D] = []
        var destinationPoints: [Point2D] = []
        func add(_ source: Point2D?, _ target: Point2D?) {
            guard let source, let target else { return }
            sourcePoints.append(source)
            destinationPoints.append(target)
        }
        add(leftEye, destination.leftEye)
        add(rightEye, destination.rightEye)
        add(nose, destination.nose)
        let jawCount = min(jaw.count, destination.jaw.count)
        if jawCount >= 5 {
            for index in 0..<jawCount {
                sourcePoints.append(jaw[index])
                destinationPoints.append(destination.jaw[index])
            }
        }
        add(foreheadLeft, destination.foreheadLeft)
        add(foreheadCenter, destination.foreheadCenter)
        add(foreheadRight, destination.foreheadRight)
        return (sourcePoints, destinationPoints)
    }

    /// Jaw plus a forehead so the mask covers the whole face, not only the chin.
    func maskContour() -> [Point2D] {
        guard jaw.count >= 3, let foreheadLeft, let foreheadCenter, let foreheadRight else { return jaw }
        var contour = jaw
        if jaw[jaw.count - 1].distance(to: foreheadRight) <= jaw[jaw.count - 1].distance(to: foreheadLeft) {
            contour.append(foreheadRight)
            contour.append(foreheadCenter)
            contour.append(foreheadLeft)
        } else {
            contour.append(foreheadLeft)
            contour.append(foreheadCenter)
            contour.append(foreheadRight)
        }
        return contour
    }

    static func forehead(leftEye: Point2D, rightEye: Point2D, nose: Point2D?) -> (left: Point2D, center: Point2D, right: Point2D) {
        let mid = Point2D(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
        let span = max(leftEye.distance(to: rightEye), 1)
        let nosePoint = nose ?? Point2D(x: mid.x, y: mid.y - span)
        var upX = mid.x - nosePoint.x
        var upY = mid.y - nosePoint.y
        let upLength = max((upX * upX + upY * upY).squareRoot(), 1)
        upX /= upLength
        upY /= upLength
        let center = Point2D(x: mid.x + upX * span * 0.95, y: mid.y + upY * span * 0.95)
        let acrossX = (rightEye.x - leftEye.x) / span
        let acrossY = (rightEye.y - leftEye.y) / span
        return (
            Point2D(x: center.x - acrossX * span * 0.55, y: center.y - acrossY * span * 0.55),
            center,
            Point2D(x: center.x + acrossX * span * 0.55, y: center.y + acrossY * span * 0.55)
        )
    }

    static func resample(_ points: [Point2D], count: Int) -> [Point2D] {
        guard points.count >= 2, count >= 2 else { return points }
        var lengths = [0.0]
        for index in 1..<points.count {
            lengths.append(lengths[index - 1] + points[index].distance(to: points[index - 1]))
        }
        let total = lengths[lengths.count - 1]
        guard total > 1e-6 else { return Array(repeating: points[0], count: count) }
        var samples: [Point2D] = []
        for step in 0..<count {
            let target = total * Double(step) / Double(count - 1)
            var index = 1
            while index < lengths.count - 1 && lengths[index] < target {
                index += 1
            }
            let span = lengths[index] - lengths[index - 1]
            let t = span > 1e-9 ? (target - lengths[index - 1]) / span : 0
            let start = points[index - 1]
            let end = points[index]
            samples.append(Point2D(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
        }
        return samples
    }
}

enum LinearEquations {
    static func solve(_ matrix: [[Double]], _ rightHand: [Double]) -> [Double]? {
        let count = rightHand.count
        guard matrix.count == count, matrix.allSatisfy({ $0.count == count }) else { return nil }
        var a = matrix
        var b = rightHand
        for column in 0..<count {
            var pivot = column
            var best = abs(a[column][column])
            for row in (column + 1)..<count where abs(a[row][column]) > best {
                best = abs(a[row][column])
                pivot = row
            }
            guard best > 1e-12 else { return nil }
            if pivot != column {
                a.swapAt(pivot, column)
                b.swapAt(pivot, column)
            }
            let divisor = a[column][column]
            for index in column..<count {
                a[column][index] /= divisor
            }
            b[column] /= divisor
            for row in 0..<count where row != column {
                let factor = a[row][column]
                if factor == 0 { continue }
                for index in column..<count {
                    a[row][index] -= factor * a[column][index]
                }
                b[row] -= factor * b[column]
            }
        }
        return b
    }
}
