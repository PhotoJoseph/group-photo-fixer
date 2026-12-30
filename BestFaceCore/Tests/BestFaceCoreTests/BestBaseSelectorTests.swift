import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class BestBaseSelectorTests: XCTestCase {
    func testACompleteGroupBeatsAHigherScoreWithSomeoneMissing() {
        let scores: [[Double?]] = [
            [0.2, 0.2],
            [1.0, nil]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(scores: scores), 0)
    }

    func testHigherTotalWinsWhenTheGroupIsCompleteInBoth() {
        let scores: [[Double?]] = [
            [0.2, 0.2],
            [0.9, 0.9]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(scores: scores), 1)
    }

    func testAnEqualTotalKeepsTheEarlierShot() {
        let scores: [[Double?]] = [
            [0.5, 0.5],
            [0.4, 0.6]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(scores: scores), 0)
    }

    func testEmptyAndFacelessShotsHaveNoBase() {
        XCTAssertNil(BestBaseSelector.selectBase(scores: []))
        XCTAssertNil(BestBaseSelector.selectBase(scores: [[], []]))
        XCTAssertNil(BestBaseSelector.selectBase(scores: [[nil, nil], [nil]]))
    }

    func testAFacelessShotIsSkipped() {
        let scores: [[Double?]] = [
            [nil, nil],
            [0.4]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(scores: scores), 1)
    }

    func testMorePeopleStillWinsWhenTheSumsAreClose() {
        let scores: [[Double?]] = [
            [0.4, 0.4, 0.4],
            [0.95, 0.95, nil]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(scores: scores), 0)
    }

    func testBestFaceForEachPerson() {
        let scores: [[Double?]] = [
            [0.4, 0.8],
            [0.5, 0.2],
            [0.9, nil]
        ]
        XCTAssertEqual(BestBaseSelector.bestShotPerPerson(scores: scores), [0: 2, 1: 0])
    }

    func testATieForOnePersonKeepsTheEarlierShot() {
        let scores: [[Double?]] = [
            [0.5],
            [0.5]
        ]
        XCTAssertEqual(BestBaseSelector.bestShotPerPerson(scores: scores), [0: 0])
    }

    func testAPersonMissingEverywhereIsLeftOut() {
        XCTAssertEqual(BestBaseSelector.bestShotPerPerson(scores: [[nil], [nil]]), [:])
        XCTAssertEqual(BestBaseSelector.bestShotPerPerson(scores: []), [:])
    }

    func testAShortRowCountsAsMissingForTheExtraPerson() {
        let scores: [[Double?]] = [
            [0.2, 0.2],
            [0.9]
        ]
        XCTAssertEqual(BestBaseSelector.bestShotPerPerson(scores: scores)[1], 0)
    }

    func testASkippedPasteShowsTheBaseFace() {
        XCTAssertEqual(BestBaseSelector.shownShot(choice: 0, base: 2, pasted: false), 2)
        XCTAssertEqual(BestBaseSelector.shownShot(choice: 0, base: 2, pasted: true), 0)
        XCTAssertEqual(BestBaseSelector.shownShot(choice: nil, base: 2, pasted: false), 2)
        XCTAssertEqual(BestBaseSelector.shownShot(choice: 2, base: 2, pasted: false), 2)
        let matched = BestBaseSelector.choicesMatchingPicture(
            choices: [0: 0, 1: 2, 2: 1],
            base: 2,
            skippedPeople: [0]
        )
        XCTAssertEqual(matched[0], 2)
        XCTAssertEqual(matched[1], 2)
        XCTAssertEqual(matched[2], 1)
    }

    func testSwapsLeaveOutFacesAlreadyOnTheBase() {
        let swaps = BestBaseSelector.swaps(base: 1, choices: [0: 1, 1: 0, 2: 1])
        XCTAssertEqual(swaps, [1: 0])
    }

    func testAHandOrATurnedAwayFaceSticks() {
        XCTAssertEqual(
            FaceDifficulty.stickiness(eyeSpacing: 0.42, eyesFound: true, handCovered: true, alignmentResidual: 1, faceWidth: 100),
            1,
            accuracy: 0.000_1
        )
        XCTAssertEqual(
            FaceDifficulty.stickiness(eyeSpacing: 0.12, eyesFound: true, handCovered: false, alignmentResidual: 2, faceWidth: 100),
            1,
            accuracy: 0.000_1
        )
        XCTAssertLessThan(
            FaceDifficulty.stickiness(eyeSpacing: 0.40, eyesFound: true, handCovered: false, alignmentResidual: 3, faceWidth: 100),
            0.45
        )
    }

    func testAHardFacePrefersTheShotWhereItIsAlreadyClear() {
        // Person 1 is covered in shot 0 and clear in shot 1. The other faces
        // are close, so the clear shot becomes the base.
        let faces: [[BaseFace]] = [
            [BaseFace(score: 0.70, stickiness: 0), BaseFace(score: 0.40, stickiness: 1)],
            [BaseFace(score: 0.62, stickiness: 0), BaseFace(score: 0.72, stickiness: 0.1)]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(faces: faces), 1)
    }

    func testAHardFaceDoesNotWinWhenTheOtherFacesAreMuchWorse() {
        let faces: [[BaseFace]] = [
            [BaseFace(score: 0.90, stickiness: 0), BaseFace(score: 0.90, stickiness: 0), BaseFace(score: 0.30, stickiness: 1)],
            [BaseFace(score: 0.20, stickiness: 0), BaseFace(score: 0.20, stickiness: 0), BaseFace(score: 0.80, stickiness: 0)]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(faces: faces), 0)
    }

    func testAnEasyGroupIgnoresStickiness() {
        let faces: [[BaseFace]] = [
            [BaseFace(score: 0.40, stickiness: 0.2), BaseFace(score: 0.40, stickiness: 0.2)],
            [BaseFace(score: 0.80, stickiness: 0.2), BaseFace(score: 0.80, stickiness: 0.2)]
        ]
        XCTAssertEqual(BestBaseSelector.selectBase(faces: faces), 1)
    }

    func testTheChosenBaseAgreesWithThePerPersonWinners() {
        // Shot 0 has everyone, but person 0 is much better in shot 1.
        // The base stays shot 0, and person 0 is the swap.
        let scores: [[Double?]] = [
            [0.30, 0.80],
            [0.95, nil]
        ]
        let base = BestBaseSelector.selectBase(scores: scores)
        XCTAssertEqual(base, 0)
        let choices = BestBaseSelector.bestShotPerPerson(scores: scores)
        XCTAssertEqual(BestBaseSelector.swaps(base: base ?? -1, choices: choices), [0: 1])
    }
}
