import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class LayoutGuideTests: XCTestCase {
    func testAFoldedPhoneStacksTheScoresUnderThePhoto() {
        let frames = LayoutGuide.frames(width: 393, height: 852, horizontalRegular: false, division: nil)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.height, 852 * 0.62, accuracy: 0.001)
        XCTAssertEqual(frames.panel.y, frames.photo.maxY, accuracy: 0.001)
        XCTAssertEqual(frames.photo.width, 393, accuracy: 0.001)
        XCTAssertFalse(frames.photo.intersects(frames.panel))
    }

    func testAPhoneOnItsSideStaysStacked() {
        let frames = LayoutGuide.frames(width: 852, height: 393, horizontalRegular: false, division: nil)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.height, 393 * 0.72, accuracy: 0.001)
    }

    func testAVerticalWindowKeepsTheControlsUnderThePhoto() {
        // Slightly taller than wide, like an open inner screen held upright.
        let frames = LayoutGuide.frames(width: 700, height: 820, horizontalRegular: false, division: nil)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 700, accuracy: 0.001)
        XCTAssertEqual(frames.photo.height, 820 * 0.62, accuracy: 0.001)
        XCTAssertFalse(frames.photo.intersects(frames.panel))
    }

    func testAnUnfoldedNearSquareWindowPutsScoresBesideThePhoto() {
        let frames = LayoutGuide.frames(width: 780, height: 720, horizontalRegular: true, division: nil)
        XCTAssertTrue(frames.sideBySide)
        XCTAssertEqual(frames.panel.width, 280, accuracy: 0.001)
        XCTAssertEqual(frames.photo.width, 500, accuracy: 0.001)
        XCTAssertEqual(frames.photo.width + frames.panel.width, 780, accuracy: 0.001)
        XCTAssertFalse(frames.photo.intersects(frames.panel))
    }

    func testAVerticalDuoStaysStackedOpenOrClosed() {
        // Cover display, or the inner display held upright. The hinge does not
        // move the controls into a side column while the device is vertical.
        let closed = LayoutGuide.frames(width: 669, height: 951, horizontalRegular: false, division: nil)
        XCTAssertFalse(closed.sideBySide)

        let open = LayoutGuide.frames(
            width: 669,
            height: 951,
            horizontalRegular: false,
            division: nil,
            innerScreenOpen: true
        )
        XCTAssertFalse(open.sideBySide)
        XCTAssertEqual(open.photo.width, 669, accuracy: 0.001)
        XCTAssertEqual(open.photo.maxY, open.panel.y, accuracy: 0.001)
        XCTAssertFalse(open.photo.intersects(open.panel))
    }

    func testAPortraitIPadContentAreaStaysStacked() {
        // 13-inch iPad, portrait, under the navigation bar and the home indicator.
        let frames = LayoutGuide.frames(width: 1032, height: 1216, horizontalRegular: true, division: nil)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 1032, accuracy: 0.001)
    }

    func testAPortraitIPadStacksSoThePhotoStaysWide() {
        let frames = LayoutGuide.frames(width: 820, height: 1180, horizontalRegular: true, division: nil)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 820, accuracy: 0.001)
        XCTAssertEqual(frames.photo.height, 1180 * 0.62, accuracy: 0.001)
    }

    func testAnIPadUsesTheSideColumn() {
        let frames = LayoutGuide.frames(width: 1024, height: 768, horizontalRegular: true, division: nil)
        XCTAssertTrue(frames.sideBySide)
        XCTAssertEqual(frames.panel.width, 1024 * 0.34, accuracy: 0.001)
        XCTAssertLessThanOrEqual(frames.panel.width, 420)
    }

    func testANarrowSplitViewStacks() {
        let frames = LayoutGuide.frames(width: 400, height: 900, horizontalRegular: false, division: nil)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 400, accuracy: 0.001)
    }

    func testSizeClassOnlyMattersNearTheBoundary() {
        let regular = LayoutGuide.frames(width: 610, height: 560, horizontalRegular: true, division: nil)
        let compact = LayoutGuide.frames(width: 610, height: 560, horizontalRegular: false, division: nil)
        XCTAssertTrue(regular.sideBySide)
        XCTAssertFalse(compact.sideBySide)
    }

    func testAShortWindowDoesNotBecomeSideBySideJustBecauseItIsWide() {
        let frames = LayoutGuide.frames(width: 900, height: 430, horizontalRegular: true, division: nil)
        XCTAssertFalse(frames.sideBySide)
    }

    func testAVerticalFoldKeepsBothPanesOffTheHinge() {
        let division = DivisionBox(x: 400, y: 0, width: 48, height: 900)
        let frames = LayoutGuide.frames(width: 860, height: 900, horizontalRegular: true, division: division)
        XCTAssertTrue(frames.sideBySide)
        XCTAssertLessThanOrEqual(frames.photo.maxX, division.x + 0.001)
        XCTAssertGreaterThanOrEqual(frames.panel.x, division.maxX - 0.001)
        XCTAssertFalse(frames.photo.intersects(division.asRect))
        XCTAssertFalse(frames.panel.intersects(division.asRect))
        XCTAssertEqual(frames.photo.width + division.width + frames.panel.width, 860, accuracy: 0.001)
    }

    func testAHorizontalFoldStacksAboveAndBelowTheHinge() {
        let division = DivisionBox(x: 0, y: 360, width: 800, height: 36)
        let frames = LayoutGuide.frames(width: 800, height: 760, horizontalRegular: true, division: division)
        XCTAssertFalse(frames.sideBySide)
        XCTAssertLessThanOrEqual(frames.photo.maxY, division.y + 0.001)
        XCTAssertGreaterThanOrEqual(frames.panel.y, division.maxY - 0.001)
        XCTAssertFalse(frames.photo.intersects(division.asRect))
        XCTAssertFalse(frames.panel.intersects(division.asRect))
    }

    func testALargeFlatWindowIgnoresAZeroWidthInactiveHinge() {
        let inactive = DivisionBox(x: 390, y: 0, width: 0, height: 780)
        let frames = LayoutGuide.frames(width: 780, height: 780, horizontalRegular: true, division: inactive)
        XCTAssertTrue(frames.sideBySide)
        XCTAssertEqual(frames.photo.width + frames.panel.width, 780, accuracy: 0.001)
    }

    func testALandscapePhotoOnTheOpenDuoUsesTheFullWidth() {
        // Joseph's cave selfie is wider than it is tall. The controls go underneath
        // so the picture is not letterboxed beside a side column.
        let frames = LayoutGuide.frames(
            width: 669,
            height: 951,
            horizontalRegular: false,
            division: nil,
            innerScreenOpen: true,
            photoAspect: 1.5
        )
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 669, accuracy: 0.001)
        XCTAssertEqual(frames.photo.maxY, frames.panel.y, accuracy: 0.001)
        XCTAssertFalse(frames.photo.intersects(frames.panel))
        let sidePanel = min(420, max(280, 669 * 0.34))
        let sidePane = Rect2D(x: 0, y: 0, width: 669 - sidePanel, height: 951)
        XCTAssertGreaterThan(
            LayoutGuide.displayedPhotoArea(pane: frames.photo, photoAspect: 1.5),
            LayoutGuide.displayedPhotoArea(pane: sidePane, photoAspect: 1.5)
        )
    }

    func testATallPhotoOnAVerticalDuoStaysUnderThePicture() {
        let frames = LayoutGuide.frames(
            width: 669,
            height: 951,
            horizontalRegular: false,
            division: nil,
            innerScreenOpen: true,
            photoAspect: 0.75
        )
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 669, accuracy: 0.001)
        XCTAssertEqual(frames.photo.maxY, frames.panel.y, accuracy: 0.001)
        XCTAssertFalse(frames.photo.intersects(frames.panel))
    }

    func testATallPhotoOnAWideDeviceUsesASideColumn() {
        let frames = LayoutGuide.frames(
            width: 951,
            height: 669,
            horizontalRegular: false,
            division: nil,
            photoAspect: 0.75
        )
        XCTAssertTrue(frames.sideBySide)
        XCTAssertEqual(frames.photo.height, 669, accuracy: 0.001)
        XCTAssertGreaterThan(frames.photo.width, frames.panel.width)
        XCTAssertEqual(frames.photo.width + frames.panel.width, 951, accuracy: 0.001)
        XCTAssertFalse(frames.photo.intersects(frames.panel))
    }

    func testAWidePhotoOnAWideDeviceKeepsTheFullWidth() {
        let frames = LayoutGuide.frames(
            width: 951,
            height: 669,
            horizontalRegular: false,
            division: nil,
            photoAspect: 1.5
        )
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 951, accuracy: 0.001)
        XCTAssertEqual(frames.photo.maxY, frames.panel.y, accuracy: 0.001)
    }

    func testANarrowPhoneStaysStackedEvenForAPortraitPhoto() {
        let frames = LayoutGuide.frames(
            width: 393,
            height: 700,
            horizontalRegular: false,
            division: nil,
            photoAspect: 0.75
        )
        XCTAssertFalse(frames.sideBySide)
        XCTAssertEqual(frames.photo.width, 393, accuracy: 0.001)
    }

    func testZoomKeepsAFaceInTheBandBetweenTheButtonsAndTheSheet() {
        let face = Rect2D(x: 80, y: 40, width: 50, height: 60)
        let zoom = LayoutGuide.zoomOntoFace(
            face: face,
            containerWidth: 300,
            containerHeight: 500,
            visibleTop: 80,
            visibleBottom: 180
        )
        let centerY = 250.0
        let visibleCenterY = 80.0 + (500.0 - 80.0 - 180.0) / 2.0
        let landedY = centerY + (face.midY - centerY) * zoom.scale + zoom.offsetY
        XCTAssertEqual(landedY, visibleCenterY, accuracy: 0.5)
        XCTAssertGreaterThan(landedY - face.height * zoom.scale / 2, 70.0)
        XCTAssertLessThan(landedY + face.height * zoom.scale / 2, 330.0)
    }

    func testATinyWindowDoesNotCrash() {
        XCTAssertEqual(LayoutGuide.frames(width: 0, height: 0, horizontalRegular: false, division: nil), .empty)
    }

    func testAspectFitLetterboxesAWidePhoto() {
        let fitted = LayoutGuide.aspectFit(imageWidth: 200, imageHeight: 100, containerWidth: 100, containerHeight: 100)
        XCTAssertEqual(fitted, Rect2D(x: 0, y: 25, width: 100, height: 50))
    }

    func testAFaceBoxMapsOntoTheFittedPhoto() {
        let full = LayoutGuide.viewRect(
            normalizedTopLeft: Rect2D(x: 0, y: 0, width: 1, height: 1),
            imageWidth: 200,
            imageHeight: 100,
            containerWidth: 100,
            containerHeight: 100
        )
        XCTAssertEqual(full, Rect2D(x: 0, y: 25, width: 100, height: 50))

        let face = LayoutGuide.viewRect(
            normalizedTopLeft: Rect2D(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            imageWidth: 100,
            imageHeight: 100,
            containerWidth: 100,
            containerHeight: 100
        )
        XCTAssertEqual(face, Rect2D(x: 25, y: 25, width: 50, height: 50))
    }

    func testZoomCentersAFaceAndEnlargesIt() {
        let face = Rect2D(x: 100, y: 80, width: 40, height: 50)
        let zoom = LayoutGuide.zoomOntoFace(face: face, containerWidth: 200, containerHeight: 200)
        XCTAssertEqual(zoom.scale, 200 / 90, accuracy: 0.001)
        XCTAssertEqual(zoom.offsetX, (100 - 120) * zoom.scale, accuracy: 0.001)
        XCTAssertEqual(zoom.offsetY, (100 - 105) * zoom.scale, accuracy: 0.001)
    }

    func testZoomDoesNotShrinkAFaceThatAlreadyFillsTheWindow() {
        let face = Rect2D(x: 0, y: 0, width: 200, height: 200)
        let zoom = LayoutGuide.zoomOntoFace(face: face, containerWidth: 200, containerHeight: 200)
        XCTAssertEqual(zoom, .identity)
    }

    func testPinchZoomMovesFaceBoxesWithThePhoto() {
        let image = Rect2D(x: 20, y: 40, width: 200, height: 300)
        let face = Rect2D(x: 0.25, y: 0.40, width: 0.20, height: 0.18)
        let unzoomed = LayoutGuide.faceOverlayRect(normalizedTopLeft: face, imageFrame: image)
        XCTAssertEqual(unzoomed.x, 70, accuracy: 0.001)
        XCTAssertEqual(unzoomed.y, 160, accuracy: 0.001)
        XCTAssertEqual(unzoomed.width, 40, accuracy: 0.001)
        XCTAssertEqual(unzoomed.height, 54, accuracy: 0.001)

        // Same photo, zoomed 2x and panned. The box has to ride that transform.
        let zoomedImage = Rect2D(x: -30, y: -10, width: 400, height: 600)
        let zoomed = LayoutGuide.faceOverlayRect(normalizedTopLeft: face, imageFrame: zoomedImage)
        XCTAssertEqual(zoomed.x, 70, accuracy: 0.001)
        XCTAssertEqual(zoomed.y, 230, accuracy: 0.001)
        XCTAssertEqual(zoomed.width, 80, accuracy: 0.001)
        XCTAssertEqual(zoomed.height, 108, accuracy: 0.001)
        XCTAssertNotEqual(zoomed.midY, unzoomed.midY, accuracy: 1)
    }

    func testFullScreenHidesFaceMarks() {
        XCTAssertTrue(LayoutGuide.faceMarksVisible(chromeHidden: false))
        XCTAssertFalse(LayoutGuide.faceMarksVisible(chromeHidden: true))
    }

    func testChooserStaysAtTheBottomWhenTheFaceClearsIt() {
        let face = Rect2D(x: 80, y: 180, width: 70, height: 90)
        let edge = LayoutGuide.floatingChooserEdge(
            faceViewport: face,
            viewportHeight: 600,
            bottomClearance: 128
        )
        XCTAssertEqual(edge, .bottom)
    }

    func testChooserMovesToTheTopWhenAClampedBottomFaceWouldSitUnderIt() {
        // Cave Face 3 sits low in a tall photo. The chin lift asks to pan past
        // the end of the picture, clamping leaves the chin in the pill band.
        let face = Rect2D(x: 140, y: 430, width: 80, height: 110)
        let edge = LayoutGuide.floatingChooserEdge(
            faceContent: face,
            zoom: 1.6,
            proposedOffsetY: 520,
            contentHeight: 900,
            viewportHeight: 600,
            bottomClearance: 128
        )
        XCTAssertEqual(edge, .top)

        let clear = LayoutGuide.floatingChooserEdge(
            faceContent: Rect2D(x: 140, y: 160, width: 80, height: 110),
            zoom: 1.6,
            proposedOffsetY: 180,
            contentHeight: 900,
            viewportHeight: 600,
            bottomClearance: 128
        )
        XCTAssertEqual(clear, .bottom)
    }

    func testCaveFaceThreeChinIsTooCloseToTheBottomChooser() {
        // Measured on iPhone 18 Pro. The chin-extended box ends at 516.
        // The bottom pill band starts at 538, so a 16-point margin called it
        // clear while the chin still sat under the glass.
        let face3 = Rect2D(x: 140, y: 365, width: 120, height: 151)
        XCTAssertEqual(
            LayoutGuide.floatingChooserEdge(
                faceViewport: face3,
                viewportHeight: 666,
                bottomClearance: 128
            ),
            .top
        )
        let face1 = Rect2D(x: 40, y: 353, width: 120, height: 151)
        XCTAssertEqual(
            LayoutGuide.floatingChooserEdge(
                faceViewport: face1,
                viewportHeight: 666,
                bottomClearance: 128
            ),
            .bottom
        )
        let face2 = Rect2D(x: 80, y: 333, width: 110, height: 152)
        XCTAssertEqual(
            LayoutGuide.floatingChooserEdge(
                faceViewport: face2,
                viewportHeight: 666,
                bottomClearance: 128
            ),
            .bottom
        )
    }

    func testChooserFaceRectReachesBelowTheVisionBoxToTheChin() {
        let box = Rect2D(x: 10, y: 20, width: 40, height: 50)
        let chin = LayoutGuide.chooserFaceRect(box)
        XCTAssertEqual(chin.x, box.x, accuracy: 0.001)
        XCTAssertEqual(chin.y, box.y, accuracy: 0.001)
        XCTAssertEqual(chin.width, box.width, accuracy: 0.001)
        XCTAssertEqual(chin.maxY, box.maxY + box.height * 0.28, accuracy: 0.001)
    }

    func testALandscapePhotoCanPanSidewaysWhileItStaysPinnedVertically() {
        // Content is wider than the pane and shorter than it. X can move.
        // Y stays pinned in the top inset.
        let x = LayoutGuide.clampedContentOffsetX(
            proposed: 180,
            contentWidth: 780,
            viewportWidth: 402
        )
        XCTAssertEqual(x, 180, accuracy: 0.001)
        let y = LayoutGuide.clampedContentOffsetY(
            proposed: 40,
            contentHeight: 590,
            viewportHeight: 666,
            insetTop: 76
        )
        XCTAssertEqual(y, -76, accuracy: 0.001)
    }

    func testCaveBottomFacesMoveTheChooserWhenTheChinCannotClearThePill() {
        let face1 = Rect2D(
            x: 0.17486867308616638,
            y: 0.31539808213710785,
            width: 0.1770881861448288,
            height: 0.23611758649349213
        )
        let face2 = Rect2D(
            x: 0.37227770686149597,
            y: 0.42527830600738525,
            width: 0.14506076276302338,
            height: 0.1934143602848053
        )
        let face3 = Rect2D(
            x: 0.5889354944229126,
            y: 0.5081232488155365,
            width: 0.14956432580947876,
            height: 0.19941911101341248
        )
        let face4 = Rect2D(
            x: 0.7252979874610901,
            y: 0.5292136818170547,
            width: 0.1718577742576599,
            height: 0.22914370894432068
        )

        // iPhone 18 Pro. The landscape photo is pinned to the bottom of the pane.
        // Faces 1 and 2 stay clear of the bottom pill. Faces 3 and 4 do not.
        XCTAssertEqual(caveChooserEdge(face1, width: 402, height: 874, topClear: 114), .bottom)
        XCTAssertEqual(caveChooserEdge(face2, width: 402, height: 874, topClear: 114), .bottom)
        XCTAssertEqual(caveChooserEdge(face3, width: 402, height: 874, topClear: 114), .top)
        XCTAssertEqual(caveChooserEdge(face4, width: 402, height: 874, topClear: 114), .top)

        // iPhone Duo, folded. The shorter pane leaves Face 3's chin under the
        // pill after the photo is panned as far as it can go.
        XCTAssertEqual(caveChooserEdge(face1, width: 466, height: 678, topClear: 76), .bottom)
        XCTAssertEqual(caveChooserEdge(face2, width: 466, height: 678, topClear: 76), .bottom)
        XCTAssertEqual(caveChooserEdge(face3, width: 466, height: 678, topClear: 76), .top)
        XCTAssertEqual(caveChooserEdge(face4, width: 466, height: 678, topClear: 76), .top)
    }

    private func caveChooserEdge(
        _ hotspot: Rect2D,
        width: Double,
        height: Double,
        topClear: Double
    ) -> LayoutGuide.FloatingChooserEdge {
        let frames = LayoutGuide.frames(
            width: width,
            height: height,
            horizontalRegular: false,
            division: nil,
            photoAspect: 1600.0 / 1200.0
        )
        let paneW = frames.photo.width
        let paneH = frames.photo.height
        let fit = LayoutGuide.aspectFit(
            imageWidth: 1600,
            imageHeight: 1200,
            containerWidth: paneW,
            containerHeight: paneH
        )
        let box = LayoutGuide.faceContentRect(
            normalizedTopLeft: hotspot,
            fitWidth: fit.width,
            fitHeight: fit.height
        )
        let content = LayoutGuide.chooserFaceRect(box)
        let paddedW = box.width * (1 + 2.4)
        let paddedH = box.height * (1 + 2.9)
        var zoom = min(paneW / max(paddedW, 1), paneH / max(paddedH, 1))
        zoom = min(3, max(1, zoom))
        let pill = 128.0
        let faceCenterY = box.midY * zoom
        let clearCenter = topClear + max(0, paneH - topClear - pill) / 2
        var proposed = faceCenterY - clearCenter
        proposed += LayoutGuide.chinClearanceShift(
            faceBottom: content.maxY * zoom,
            contentOffsetY: proposed,
            viewportHeight: paneH,
            bottomClearance: pill
        )
        let contentHeight = fit.height * zoom
        let insetTop = max(0, paneH - contentHeight)
        return LayoutGuide.floatingChooserEdge(
            faceContent: content,
            zoom: zoom,
            proposedOffsetY: proposed,
            contentHeight: contentHeight,
            viewportHeight: paneH,
            bottomClearance: pill,
            insetTop: insetTop,
            insetBottom: 0
        )
    }

    func testChinClearanceLiftsAFaceOutFromUnderTheChooser() {
        let shift = LayoutGuide.chinClearanceShift(
            faceBottom: 520,
            contentOffsetY: 40,
            viewportHeight: 600,
            bottomClearance: 128
        )
        // Chin is at 480 on screen; the clear limit is 600 - 128 - 16 = 456.
        XCTAssertEqual(shift, 24, accuracy: 0.001)
        let alreadyClear = LayoutGuide.chinClearanceShift(
            faceBottom: 400,
            contentOffsetY: 40,
            viewportHeight: 600,
            bottomClearance: 128
        )
        XCTAssertEqual(alreadyClear, 0, accuracy: 0.001)
    }

    func testLandscapePillarboxKeepsFaceBoxesOnThePhotoAfterRotation() {
        // A tall photo on a phone turned sideways. The picture is fitted to the
        // pane height and pillarboxed. Boxes use that fitted frame, not the
        // portrait canvas left over from before the rotation.
        let paneWidth = 532.0
        let paneHeight = 375.0
        let fit = LayoutGuide.aspectFit(
            imageWidth: 1200,
            imageHeight: 1600,
            containerWidth: paneWidth,
            containerHeight: paneHeight
        )
        let inset = (paneWidth - fit.width) / 2
        let frame = LayoutGuide.displayedPhotoFrame(
            fittedWidth: fit.width,
            fittedHeight: fit.height,
            zoom: 1,
            canvasOriginX: 0,
            canvasOriginY: 0,
            contentOffsetX: -inset,
            contentOffsetY: 0
        )
        XCTAssertEqual(frame.x, inset, accuracy: 0.01)
        XCTAssertEqual(frame.width, fit.width, accuracy: 0.01)
        XCTAssertEqual(frame.height, paneHeight, accuracy: 0.01)

        let face = Rect2D(x: 0.394, y: 0.180, width: 0.139, height: 0.078)
        let box = LayoutGuide.faceOverlayRect(normalizedTopLeft: face, imageFrame: frame)
        XCTAssertEqual(box.x, frame.x + face.x * frame.width, accuracy: 0.01)
        XCTAssertEqual(box.y, face.y * frame.height, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(box.x, frame.x - 0.01)
        XCTAssertLessThanOrEqual(box.maxX, frame.maxX + 0.01)

        // The stale portrait frame from the rotation bug is wider than the
        // landscape fit. A box mapped onto it lands off the face.
        let stale = Rect2D(x: inset, y: 0, width: 339.8, height: 604)
        let staleBox = LayoutGuide.faceOverlayRect(normalizedTopLeft: face, imageFrame: stale)
        XCTAssertGreaterThan(staleBox.x, box.x + 20)
        XCTAssertGreaterThan(staleBox.y, box.y + 20)
    }

    func testPortraitPillarboxAfterRotatingBack() {
        let paneWidth = 375.0
        let paneHeight = 604.0
        let fit = LayoutGuide.aspectFit(
            imageWidth: 1200,
            imageHeight: 1600,
            containerWidth: paneWidth,
            containerHeight: paneHeight
        )
        let inset = (paneWidth - fit.width) / 2
        let frame = LayoutGuide.displayedPhotoFrame(
            fittedWidth: fit.width,
            fittedHeight: fit.height,
            zoom: 1,
            canvasOriginX: 0,
            canvasOriginY: 0,
            contentOffsetX: -inset,
            contentOffsetY: 0
        )
        let face = Rect2D(x: 0.82, y: 0.22, width: 0.28, height: 0.16)
        let box = LayoutGuide.clippedFaceOverlay(
            LayoutGuide.faceOverlayRect(normalizedTopLeft: face, imageFrame: frame),
            to: frame
        )
        XCTAssertLessThanOrEqual(box.maxX, frame.maxX + 0.01)
        XCTAssertGreaterThan(box.width, 1)
        XCTAssertEqual(box.maxX, frame.maxX, accuracy: 0.5)
    }

    func testAspectFitOfNothingIsEmpty() {
        XCTAssertEqual(
            LayoutGuide.aspectFit(imageWidth: 0, imageHeight: 10, containerWidth: 10, containerHeight: 10),
            .zero
        )
    }
}
