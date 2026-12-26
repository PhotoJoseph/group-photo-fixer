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

    func testChinClearanceLiftsAFaceOutFromUnderTheChooser() {
        let shift = LayoutGuide.chinClearanceShift(
            faceBottom: 520,
            contentOffsetY: 40,
            viewportHeight: 600,
            bottomClearance: 128
        )
        // Chin is at 480 on screen; the clear limit is 600 - 128 - 10 = 462.
        XCTAssertEqual(shift, 18, accuracy: 0.001)
        let alreadyClear = LayoutGuide.chinClearanceShift(
            faceBottom: 400,
            contentOffsetY: 40,
            viewportHeight: 600,
            bottomClearance: 128
        )
        XCTAssertEqual(alreadyClear, 0, accuracy: 0.001)
    }

    func testAspectFitOfNothingIsEmpty() {
        XCTAssertEqual(
            LayoutGuide.aspectFit(imageWidth: 0, imageHeight: 10, containerWidth: 10, containerHeight: 10),
            .zero
        )
    }
}
