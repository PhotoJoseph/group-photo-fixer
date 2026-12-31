import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class SkinColorMatchTests: XCTestCase {
    func testSkinSampleKeepsCheeksAndDropsHatLightAndHighlight() {
        XCTAssertTrue(SkinColorMatch.isSkin(L: 46, a: 18, b: 22, brightestChannel: 0.62))
        XCTAssertFalse(SkinColorMatch.isSkin(L: 12, a: 2, b: 1, brightestChannel: 0.08), "black beanie")
        XCTAssertFalse(SkinColorMatch.isSkin(L: 40, a: -6, b: -18, brightestChannel: 0.55), "blue street light")
        XCTAssertFalse(SkinColorMatch.isSkin(L: 96, a: 4, b: 8, brightestChannel: 0.99), "blown highlight")
        XCTAssertFalse(SkinColorMatch.isSkin(L: 48, a: 42, b: 18, brightestChannel: 0.70), "lips")
    }

    func testTransferMovesDonorSkinTowardTheBaseSkin() {
        let donor = stats(L: 50, a: 16, b: 26, spread: 6)
        let base = stats(L: 44, a: 20, b: 19, spread: 6)
        let moved = SkinColorMatch.transfer(LabColor(L: 50, a: 16, b: 26), from: donor, to: base)
        XCTAssertEqual(moved.L, 44, accuracy: 0.01)
        XCTAssertEqual(moved.a, 20, accuracy: 0.01)
        XCTAssertEqual(moved.b, 19, accuracy: 0.01)
        XCTAssertLessThan(SkinColorMatch.deltaE(moved, base.mean), 0.05)
    }

    func testTransferClampsAWildExposureAndHueGap() {
        let donor = stats(L: 30, a: 8, b: 8, spread: 4)
        let base = stats(L: 70, a: 28, b: 30, spread: 4)
        let moved = SkinColorMatch.transfer(donor.mean, from: donor, to: base)
        XCTAssertEqual(moved.L, 42, accuracy: 0.01)
        XCTAssertEqual(moved.a, 18, accuracy: 0.01)
        XCTAssertEqual(moved.b, 18, accuracy: 0.01)
    }

    func testTinySpreadDoesNotExplodeContrast() {
        let donor = stats(L: 45, a: 18, b: 20, spread: 1.2)
        let base = stats(L: 45, a: 18, b: 20, spread: 8)
        let moved = SkinColorMatch.transfer(LabColor(L: 50, a: 18, b: 20), from: donor, to: base)
        // Spread under 1.5 leaves contrast alone, so a noisy patch cannot rescale the face.
        XCTAssertEqual(moved.L, 50, accuracy: 0.01)
    }

    func testContrastScaleStaysInsideTheClamp() {
        let donor = stats(L: 45, a: 18, b: 20, spread: 4)
        let base = stats(L: 45, a: 18, b: 20, spread: 12)
        let moved = SkinColorMatch.transfer(LabColor(L: 49, a: 18, b: 20), from: donor, to: base)
        // Raw scale would be 3. The clamp keeps it at 1.18, so +4 becomes +4.72.
        XCTAssertEqual(moved.L, 49.72, accuracy: 0.01)
    }

    func testAlreadyMatchedSkinBarelyMoves() {
        let skin = stats(L: 47, a: 19, b: 21, spread: 5)
        let sample = LabColor(L: 49, a: 20, b: 22)
        let moved = SkinColorMatch.transfer(sample, from: skin, to: skin)
        XCTAssertEqual(moved.L, sample.L, accuracy: 0.01)
        XCTAssertEqual(moved.a, sample.a, accuracy: 0.01)
        XCTAssertEqual(moved.b, sample.b, accuracy: 0.01)
    }

    private func stats(L: Double, a: Double, b: Double, spread: Double) -> LabStats {
        LabStats(mean: LabColor(L: L, a: a, b: b), spread: LabColor(L: spread, a: spread, b: spread), count: 80)
    }
}
