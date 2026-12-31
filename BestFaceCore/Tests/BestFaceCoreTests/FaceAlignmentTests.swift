import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class FaceAlignmentTests: XCTestCase {
    func testSimilarityRecoversRotationScaleAndTranslation() {
        let original = Similarity2D(
            scale: 1.5,
            rotation: .pi / 6,
            translationX: 40,
            translationY: -15
        )
        let source = facePoints()
        let destination = source.map(original.apply)
        let fit = FaceAlignmentMath.similarity(from: source, to: destination)
        XCTAssertNotNil(fit)
        XCTAssertEqual(fit?.scale ?? 0, 1.5, accuracy: 1e-6)
        XCTAssertEqual(fit?.rotation ?? 0, .pi / 6, accuracy: 1e-6)
        XCTAssertEqual(fit?.translationX ?? 0, 40, accuracy: 1e-5)
        XCTAssertEqual(fit?.translationY ?? 0, -15, accuracy: 1e-5)
        assertPointsMatch(fit?.apply, source: source, destination: destination)
    }

    func testAffineRecoversSkew() {
        let original = Affine2D(a: 1.2, b: 0.35, tx: 12, c: -0.15, d: 0.9, ty: -4)
        let source = facePoints()
        let destination = source.map(original.apply)
        let fit = FaceAlignmentMath.affine(from: source, to: destination)
        XCTAssertEqual(fit?.a ?? 0, 1.2, accuracy: 1e-6)
        XCTAssertEqual(fit?.b ?? 0, 0.35, accuracy: 1e-6)
        XCTAssertEqual(fit?.tx ?? 0, 12, accuracy: 1e-5)
        XCTAssertEqual(fit?.c ?? 0, -0.15, accuracy: 1e-6)
        XCTAssertEqual(fit?.d ?? 0, 0.9, accuracy: 1e-6)
        XCTAssertEqual(fit?.ty ?? 0, -4, accuracy: 1e-5)
    }

    func testHomographyRecoversPerspective() {
        let original = Homography2D(m: [
            1.15, 0.04, 30,
            -0.02, 0.92, -12,
            0.0004, -0.0002, 1
        ])
        let source = [
            Point2D(x: 80, y: 60),
            Point2D(x: 180, y: 70),
            Point2D(x: 70, y: 170),
            Point2D(x: 190, y: 180),
            Point2D(x: 130, y: 110),
            Point2D(x: 150, y: 150)
        ]
        let destination = source.map(original.apply)
        let fit = FaceAlignmentMath.homography(from: source, to: destination)
        XCTAssertNotNil(fit)
        for index in source.indices {
            let mapped = fit?.apply(source[index]) ?? .init(x: -999, y: -999)
            XCTAssertEqual(mapped.x, destination[index].x, accuracy: 0.05)
            XCTAssertEqual(mapped.y, destination[index].y, accuracy: 0.05)
        }
    }

    func testAlignChoosesAffineForSkewAndDropsAnOutlier() {
        let skewed = Affine2D(a: 1.1, b: 0.4, tx: 8, c: 0.05, d: 0.85, ty: 3)
        var source = facePoints()
        var destination = source.map(skewed.apply)
        source.append(Point2D(x: 4, y: 4))
        destination.append(Point2D(x: 800, y: -600))
        let warp = FaceAlignmentMath.align(source: source, destination: destination)
        XCTAssertNotNil(warp)
        XCTAssertLessThan(warp?.residual ?? 99, 0.05)
        for index in 0..<facePoints().count {
            let mapped = warp?.homography.apply(source[index]) ?? .init(x: -999, y: -999)
            let expected = skewed.apply(facePoints()[index])
            XCTAssertEqual(mapped.x, expected.x, accuracy: 0.2)
            XCTAssertEqual(mapped.y, expected.y, accuracy: 0.2)
        }
    }

    func testAlignRecoversAKnownRotationEvenWithAnOutlier() {
        let original = Similarity2D(scale: 0.8, rotation: -0.4, translationX: -20, translationY: 35)
        var source = facePoints()
        var destination = source.map(original.apply)
        source.append(Point2D(x: 1, y: 1))
        destination.append(Point2D(x: -500, y: 700))
        let warp = FaceAlignmentMath.align(source: source, destination: destination)
        for index in 0..<facePoints().count {
            let mapped = warp?.homography.apply(facePoints()[index]) ?? .init(x: 0, y: 0)
            XCTAssertEqual(mapped.distance(to: original.apply(facePoints()[index])), 0, accuracy: 0.15)
        }
        XCTAssertLessThan(warp?.residual ?? 99, 0.05)
    }

    func testMeshFollowsAnAffineInsideTheFace() {
        let original = Affine2D(a: 1.3, b: -0.2, tx: 5, c: 0.1, d: 0.7, ty: -2)
        let source = facePoints()
        let destination = source.map(original.apply)
        guard let inverse = FaceAlignmentMath.affine(from: destination, to: source) else {
            return XCTFail("Expected an inverse affine")
        }
        let triangles = FaceAlignmentMath.mesh(source: source, destination: destination)
        XCTAssertFalse(triangles.isEmpty)
        let inside = Point2D(x: 3, y: 2)
        let sampled = FaceAlignmentMath.sourcePoint(
            at: original.apply(inside),
            mesh: triangles,
            fallback: original.asHomography
        )
        XCTAssertEqual(sampled.x, inverse.apply(original.apply(inside)).x, accuracy: 0.05)
        XCTAssertEqual(sampled.y, inverse.apply(original.apply(inside)).y, accuracy: 0.05)
        XCTAssertEqual(sampled.distance(to: inside), 0, accuracy: 0.05)
    }

    func testAnOpenMouthThatFoldsIsNotUsedAsAMesh() {
        let destination = [
            Point2D(x: 0, y: 0),
            Point2D(x: 30, y: 0),
            Point2D(x: 30, y: 30),
            Point2D(x: 0, y: 30)
        ]
        // Two corners trade places, the way an open mouth's landmarks cross a closed one.
        let source = [
            Point2D(x: 0, y: 0),
            Point2D(x: 0, y: 30),
            Point2D(x: 30, y: 30),
            Point2D(x: 30, y: 0)
        ]
        XCTAssertTrue(FaceAlignmentMath.foldFreeMesh(source: source, destination: destination).isEmpty)
        let global = FaceAlignmentMath.align(source: source, destination: destination)
        let used = FaceAlignmentMath.meshForCompositing(
            source: source,
            destination: destination,
            global: global?.homography ?? .identity,
            faceWidth: 30
        )
        XCTAssertTrue(used.isEmpty)
        XCTAssertFalse(FaceAlignmentMath.meshIsTorn([], fallback: global?.homography ?? .identity, region: Rect2D(x: 0, y: 0, width: 30, height: 30)))
    }

    func testASmoothWarpIsNotReportedAsTorn() {
        let original = Similarity2D(scale: 1.2, rotation: 0.2, translationX: 4, translationY: -3)
        let source = facePoints()
        let destination = source.map(original.apply)
        let region = Rect2D(x: 0, y: 0, width: 14, height: 12)
        XCTAssertFalse(FaceAlignmentMath.meshIsTorn([], fallback: original.asHomography, region: region))
        let mesh = FaceAlignmentMath.meshForCompositing(
            source: source,
            destination: destination,
            global: original.asHomography,
            faceWidth: 14
        )
        XCTAssertFalse(FaceAlignmentMath.meshIsTorn(mesh, fallback: original.asHomography, region: region))
    }

    func testAReflectionDoesNotCountAsLandingOnTheFace() {
        let source = facePoints()
        let mirrored = Homography2D(m: [-1, 0, 10, 0, 1, 0, 0, 0, 1])
        XCTAssertTrue(FaceAlignmentMath.isReflection(mirrored))
        XCTAssertFalse(FaceAlignmentMath.landsOnFeatures(
            source: source,
            destination: source.map(mirrored.apply),
            homography: mirrored,
            faceWidth: 14
        ))
    }

    func testEyesStayAboveTheMouthAfterASmallRotation() {
        let turn = Similarity2D(scale: 1, rotation: 0.2, translationX: 3, translationY: 1)
        let left = Point2D(x: 0, y: 0)
        let right = Point2D(x: 10, y: 1)
        XCTAssertTrue(FaceAlignmentMath.keepsUpright(turn.asHomography, leftEye: left, rightEye: right))
        let flip = Homography2D(m: [1, 0, 0, 0, -1, 0, 0, 0, 1])
        XCTAssertFalse(FaceAlignmentMath.keepsUpright(flip, leftEye: left, rightEye: right))
    }

    func testALargeResidualIsNotReliable() {
        XCTAssertTrue(FaceAlignmentMath.isReliable(residual: 2, faceWidth: 100))
        XCTAssertFalse(FaceAlignmentMath.isReliable(residual: 20, faceWidth: 100))
        XCTAssertFalse(FaceAlignmentMath.isReliable(residual: .infinity, faceWidth: 100))
    }

    func testAnOversizedWarpIsReplacedByOneThatLocksTheEyes() {
        let donorLeft = Point2D(x: 0, y: 0)
        let donorRight = Point2D(x: 40, y: 0)
        let baseLeft = Point2D(x: 100, y: 50)
        let baseRight = Point2D(x: 140, y: 50)
        let tooBig = Similarity2D(scale: 2, rotation: 0, translationX: 100, translationY: 50).asHomography
        let error = FaceAlignmentMath.eyeScaleError(
            homography: tooBig,
            donorLeft: donorLeft,
            donorRight: donorRight,
            baseLeft: baseLeft,
            baseRight: baseRight
        )
        XCTAssertGreaterThan(error ?? 0, FaceAlignmentMath.maximumEyeScaleError)
        let locked = FaceAlignmentMath.lockingEyes(
            donorLeft: donorLeft,
            donorRight: donorRight,
            baseLeft: baseLeft,
            baseRight: baseRight
        )
        let fixed = FaceAlignmentMath.eyeScaleError(
            homography: locked ?? .identity,
            donorLeft: donorLeft,
            donorRight: donorRight,
            baseLeft: baseLeft,
            baseRight: baseRight
        )
        XCTAssertLessThan(fixed ?? 1, 0.001)
        let left = locked?.apply(donorLeft)
        XCTAssertEqual(left?.x ?? 0, baseLeft.x, accuracy: 0.01)
        XCTAssertEqual(left?.y ?? 0, baseLeft.y, accuracy: 0.01)
    }

    func testOpenMouthDonorChinExpandsTheClosedMouthMask() {
        // Y grows upward. The base chin sits higher than the open-mouth donor chin.
        let base = landmarkFace(chinY: 40, mouthOpen: false)
        let donorJaw = landmarkFace(chinY: 28, mouthOpen: true).jaw
        let closed = base.skinOutline()
        let opened = base.skinOutline(coveringLowerJaw: donorJaw)
        let closedChin = closed.map(\.y).min() ?? 0
        let openedChin = opened.map(\.y).min() ?? 0
        XCTAssertEqual(closedChin, 40, accuracy: 0.6)
        XCTAssertLessThan(openedChin, closedChin - 8)
        // The mask reaches the dropped chin, and may sit a little past it so
        // the feather can cover the jaw instead of stopping at the mouth.
        XCTAssertLessThanOrEqual(openedChin, 28 + 0.6)
        XCTAssertGreaterThan(openedChin, 28 - base.leftEye!.distance(to: base.rightEye!) * 0.12)
        // A dropped chin must not drag the mask down into a collar.
        let far = landmarkFace(chinY: -40, mouthOpen: true).jaw
        let capped = base.skinOutline(coveringLowerJaw: far)
        let span = base.leftEye!.distance(to: base.rightEye!)
        XCTAssertGreaterThan(capped.map(\.y).min() ?? -100, 40 - span * 0.42 - 0.6)
    }

    func testOpenMouthMaskCoversTheDonorJawSidesNotJustTheChin() {
        let base = landmarkFace(chinY: 40, mouthOpen: false)
        // A wider, lower donor jaw. The old chin-only envelope dropped the sides.
        let donorJaw = landmarkFace(chinY: 22, mouthOpen: true).jaw.map { point in
            Point2D(x: 60 + (point.x - 60) * 1.12, y: point.y)
        }
        let opened = base.skinOutline(coveringLowerJaw: donorJaw)
        let closed = base.skinOutline()
        let openedWidth = (opened.map(\.x).max() ?? 0) - (opened.map(\.x).min() ?? 0)
        let closedWidth = (closed.map(\.x).max() ?? 0) - (closed.map(\.x).min() ?? 0)
        XCTAssertGreaterThan(openedWidth, closedWidth + 2)
        // The loop still closes across the brow, so it is a face and not a chin strip.
        XCTAssertGreaterThan(opened.map(\.y).max() ?? 0, 100)
        XCTAssertGreaterThanOrEqual(opened.count, closed.count - 1)
    }

    func testUpperFaceAnchorsIgnoreTheMouthAndKeepAnOpenChinDown() {
        var closed = landmarkFace(chinY: 40, mouthOpen: false)
        var opened = landmarkFace(chinY: 18, mouthOpen: true)
        closed.leftEyebrow = Point2D(x: 40, y: 110)
        closed.rightEyebrow = Point2D(x: 80, y: 110)
        opened.leftEyebrow = Point2D(x: 40, y: 110)
        opened.rightEyebrow = Point2D(x: 80, y: 110)
        let anchors = opened.anchorCorrespondence(with: closed)
        XCTAssertGreaterThanOrEqual(anchors.source.count, 5)
        XCTAssertFalse(anchors.source.contains(opened.mouthBottom!))
        XCTAssertFalse(anchors.source.contains(opened.mouthCenter!))
        let fit = FaceAlignmentMath.similarity(from: anchors.source, to: anchors.destination)
        let alignedChin = fit?.apply(Point2D(x: 60, y: 18))
        XCTAssertEqual(alignedChin?.y ?? 0, 18, accuracy: 0.4)

        let mouthFit = FaceAlignmentMath.similarity(
            from: opened.correspondence(with: closed).source,
            to: opened.correspondence(with: closed).destination
        )
        let pulledChin = mouthFit?.apply(Point2D(x: 60, y: 18))
        XCTAssertGreaterThan(pulledChin?.y ?? 0, (alignedChin?.y ?? 0) + 4)
    }

    func testAClosedDonorChinLeavesTheBaseMaskUnchanged() {
        let base = landmarkFace(chinY: 40, mouthOpen: false)
        let same = base.skinOutline(coveringLowerJaw: base.jaw)
        XCTAssertEqual(same, base.skinOutline())
    }

    func testFaceBoxesMoveWithThePhotoAfterZoomAndAfterRotation() {
        let faces = [
            Rect2D(x: 0.10, y: 0.20, width: 0.18, height: 0.22),
            Rect2D(x: 0.40, y: 0.22, width: 0.16, height: 0.20),
            Rect2D(x: 0.62, y: 0.18, width: 0.17, height: 0.24),
            Rect2D(x: 0.78, y: 0.30, width: 0.14, height: 0.18)
        ]
        let portraitFit = (width: 200.0, height: 320.0)
        let landscapeFit = (width: 420.0, height: 240.0)
        let portrait = faces.map {
            LayoutGuide.faceContentRect(normalizedTopLeft: $0, fitWidth: portraitFit.width, fitHeight: portraitFit.height)
        }
        let landscape = faces.map {
            LayoutGuide.faceContentRect(normalizedTopLeft: $0, fitWidth: landscapeFit.width, fitHeight: landscapeFit.height)
        }
        for index in faces.indices {
            XCTAssertEqual(portrait[index].midX / portraitFit.width, faces[index].midX, accuracy: 0.000_1)
            XCTAssertEqual(landscape[index].midX / landscapeFit.width, faces[index].midX, accuracy: 0.000_1)
            XCTAssertNotEqual(portrait[index].midX, landscape[index].midX, accuracy: 1)
        }
        let zoom = 2.4
        let offsetX = 80.0
        let offsetY = 40.0
        let unzoomed = LayoutGuide.viewCenter(of: portrait[3], zoom: 1, offsetX: 0, offsetY: 0)
        let zoomed = LayoutGuide.viewCenter(of: portrait[3], zoom: zoom, offsetX: offsetX, offsetY: offsetY)
        XCTAssertNotEqual(zoomed.x, unzoomed.x, accuracy: 1)
        for box in portrait {
            let placed = LayoutGuide.viewCenter(of: box, zoom: zoom, offsetX: offsetX, offsetY: offsetY)
            XCTAssertEqual(placed.x, box.midX * zoom - offsetX, accuracy: 0.001)
            XCTAssertEqual(placed.y, box.midY * zoom - offsetY, accuracy: 0.001)
        }
    }

    func testBoxSimilarityParksTheSourceFaceOnTheBaseFace() {
        let source = Rect2D(x: 10, y: 20, width: 40, height: 50)
        let destination = Rect2D(x: 200, y: 80, width: 80, height: 90)
        let fit = FaceAlignmentMath.similarityMatching(sourceBox: source, to: destination)
        let mapped = fit.apply(source.center)
        XCTAssertEqual(mapped.x, destination.midX, accuracy: 1e-6)
        XCTAssertEqual(mapped.y, destination.midY, accuracy: 1e-6)
        XCTAssertEqual(fit.scale, 2, accuracy: 1e-6)
    }

    private func landmarkFace(chinY: Double, mouthOpen: Bool) -> FaceLandmarkMap {
        let jaw = (0..<9).map { index -> Point2D in
            let t = Double(index) / 8
            let x = 20 + t * 80
            let y = chinY + abs(t - 0.5) * 36
            return Point2D(x: x, y: y)
        }
        return FaceLandmarkMap(
            leftEye: Point2D(x: 40, y: 100),
            rightEye: Point2D(x: 80, y: 100),
            nose: Point2D(x: 60, y: 82),
            mouthLeft: Point2D(x: 48, y: 62),
            mouthRight: Point2D(x: 72, y: 62),
            mouthBottom: Point2D(x: 60, y: mouthOpen ? 48 : 56),
            mouthCenter: Point2D(x: 60, y: mouthOpen ? 54 : 58),
            jaw: jaw,
            foreheadLeft: Point2D(x: 36, y: 118),
            foreheadCenter: Point2D(x: 60, y: 124),
            foreheadRight: Point2D(x: 84, y: 118)
        )
    }

    private func facePoints() -> [Point2D] {
        [
            Point2D(x: 0, y: 0),
            Point2D(x: 12, y: 1),
            Point2D(x: 1, y: 10),
            Point2D(x: 11, y: 9),
            Point2D(x: 6, y: 5),
            Point2D(x: 4, y: 7)
        ]
    }

    private func assertPointsMatch(
        _ transform: ((Point2D) -> Point2D)?,
        source: [Point2D],
        destination: [Point2D]
    ) {
        guard let transform else {
            return XCTFail("Missing transform")
        }
        for index in source.indices {
            let mapped = transform(source[index])
            XCTAssertEqual(mapped.x, destination[index].x, accuracy: 1e-5)
            XCTAssertEqual(mapped.y, destination[index].y, accuracy: 1e-5)
        }
    }
}
