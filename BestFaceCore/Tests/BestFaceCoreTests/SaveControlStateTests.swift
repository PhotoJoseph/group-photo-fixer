import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class SaveControlStateTests: XCTestCase {
    func testSaveStartsReady() {
        let state = SaveControlState()
        XCTAssertEqual(state.phase, .ready)
        XCTAssertEqual(state.label, "Save")
        XCTAssertFalse(state.isSaving)
    }

    func testBeginSaveMovesToSavingAndIgnoresASecondTap() {
        var state = SaveControlState()
        XCTAssertTrue(state.beginSave())
        XCTAssertEqual(state.phase, .saving)
        XCTAssertEqual(state.label, "Saving")
        XCTAssertTrue(state.isSaving)
        XCTAssertFalse(state.beginSave())
        XCTAssertEqual(state.phase, .saving)
    }

    func testSuccessMovesSavingToSaved() {
        var state = SaveControlState()
        state.beginSave()
        state.finishSuccess()
        XCTAssertEqual(state.phase, .saved)
        XCTAssertEqual(state.label, "Saved")
        XCTAssertFalse(state.isSaving)
    }

    func testFailureReturnsToSave() {
        var state = SaveControlState()
        state.beginSave()
        state.finishFailure()
        XCTAssertEqual(state.phase, .ready)
        XCTAssertEqual(state.label, "Save")
    }

    func testEditingAfterSavedReturnsToSave() {
        var state = SaveControlState()
        state.beginSave()
        state.finishSuccess()
        state.photoEdited()
        XCTAssertEqual(state.phase, .ready)
        XCTAssertEqual(state.label, "Save")
    }

    func testEditingWhileSavingDoesNotCancelTheSave() {
        var state = SaveControlState()
        state.beginSave()
        state.photoEdited()
        XCTAssertEqual(state.phase, .saving)
    }

    func testASavedPhotoCanBeSavedAgain() {
        var state = SaveControlState()
        state.beginSave()
        state.finishSuccess()
        XCTAssertTrue(state.beginSave())
        XCTAssertEqual(state.phase, .saving)
    }

    func testSuccessWithoutSavingIsIgnored() {
        var state = SaveControlState()
        state.finishSuccess()
        XCTAssertEqual(state.phase, .ready)
    }

    func testResetClearsSaved() {
        var state = SaveControlState()
        state.beginSave()
        state.finishSuccess()
        state.reset()
        XCTAssertEqual(state.phase, .ready)
    }

    func testAFastSaveStillHoldsSavingBriefly() {
        XCTAssertEqual(SaveControlState.remainingSavingHold(elapsed: 0.10), 0.32, accuracy: 0.0001)
        XCTAssertEqual(SaveControlState.remainingSavingHold(elapsed: 0.42), 0, accuracy: 0.0001)
        XCTAssertEqual(SaveControlState.remainingSavingHold(elapsed: 1.5), 0, accuracy: 0.0001)
    }

    func testSevenFaceRevealFinishesWellUnderHalfASecond() {
        XCTAssertLessThan(FaceRevealTiming.totalDuration(faceCount: 7), 0.45)
        XCTAssertEqual(FaceRevealTiming.delay(for: 0), 0, accuracy: 0.0001)
        XCTAssertGreaterThan(FaceRevealTiming.delay(for: 3), FaceRevealTiming.delay(for: 2))
        XCTAssertEqual(FaceRevealTiming.totalDuration(faceCount: 0), 0, accuracy: 0.0001)
    }
}
