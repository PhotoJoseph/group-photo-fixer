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

    func testSwapsLeaveOutFacesAlreadyOnTheBase() {
        let swaps = BestBaseSelector.swaps(base: 1, choices: [0: 1, 1: 0, 2: 1])
        XCTAssertEqual(swaps, [1: 0])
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
