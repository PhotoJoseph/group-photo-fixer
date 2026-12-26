import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class FaceMatcherTests: XCTestCase {
    func testAlignedFacesMatchLeftToRight() {
        let shots: [[FaceFeatures]] = [
            [face(0.20), face(0.50), face(0.80)],
            [face(0.22), face(0.49), face(0.81)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.map(\.id), [0, 1, 2])
        XCTAssertEqual(people[0].appearance, [0: 0, 1: 0])
        XCTAssertEqual(people[1].appearance, [0: 1, 1: 1])
        XCTAssertEqual(people[2].appearance, [0: 2, 1: 2])
    }

    func testPersonOrderFollowsLeftToRightEvenIfDetectionWasReversed() {
        let shots: [[FaceFeatures]] = [
            [face(0.80), face(0.20)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people[0].appearance[0], 1)
        XCTAssertEqual(people[1].appearance[0], 0)
    }

    func testASmallMissUsesTheFallbackWithoutCrossingPeople() {
        let shots: [[FaceFeatures]] = [
            [face(0.20), face(0.80)],
            [face(0.40), face(0.62)]
        ]
        // 0.20 -> 0.40 is 0.20, past the tight match and inside the fallback.
        // 0.80 -> 0.62 is 0.18. They must not swap.
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.count, 2)
        XCTAssertEqual(people[0].appearance[1], 0)
        XCTAssertEqual(people[1].appearance[1], 1)
    }

    func testADistantFaceStaysADifferentPerson() {
        let shots: [[FaceFeatures]] = [
            [face(0.20), face(0.80)],
            [face(0.50, y: 0.1)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.count, 3)
        XCTAssertNil(people[0].appearance[1])
        XCTAssertNil(people[1].appearance[1])
        XCTAssertEqual(people[2].appearance[1], 0)
    }

    func testFallbackRejectsAVeryDifferentFaceSize() {
        let shots: [[FaceFeatures]] = [
            [face(0.30, width: 0.20)],
            [face(0.50, width: 0.05)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.count, 2)
        XCTAssertNil(people[0].appearance[1])
    }

    func testFallbackRejectsADifferentEyeSpacing() {
        let shots: [[FaceFeatures]] = [
            [face(0.30, eyes: 0.45)],
            [face(0.50, eyes: 0.10)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.count, 2)
    }

    func testATightPositionMatchIgnoresEyeSpacing() {
        // The same person can squint. Position is enough when the shots line up.
        let shots: [[FaceFeatures]] = [
            [face(0.40, eyes: 0.45)],
            [face(0.43, eyes: 0.10)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.count, 1)
        XCTAssertEqual(people[0].appearance[1], 0)
    }

    func testTheShotWithMoreFacesDefinesThePeople() {
        let shots: [[FaceFeatures]] = [
            [face(0.20)],
            [face(0.20), face(0.70)]
        ]
        let people = FaceMatcher.match(shots: shots)
        XCTAssertEqual(people.count, 2)
        XCTAssertEqual(people[0].appearance[1], 0)
        XCTAssertEqual(people[1].appearance[1], 1)
        XCTAssertEqual(people[0].appearance[0], 0)
        XCTAssertNil(people[1].appearance[0])
    }

    func testAPersonNeverReceivesAnotherPersonsFace() {
        let woman = FaceFeatures(
            x: 0.30, y: 0.5, width: 0.12, height: 0.16, eyeSpacing: 0.35,
            embedding: [1, 0], registered: true
        )
        let boy = FaceFeatures(
            x: 0.62, y: 0.5, width: 0.10, height: 0.13, eyeSpacing: 0.35,
            embedding: [0, 1], registered: true
        )
        // They step toward each other. Position alone would give the woman the boy.
        let boyCloserToHer = FaceFeatures(
            x: 0.40, y: 0.5, width: 0.10, height: 0.13, eyeSpacing: 0.35,
            embedding: [0, 1], registered: true
        )
        let womanFarther = FaceFeatures(
            x: 0.48, y: 0.5, width: 0.12, height: 0.16, eyeSpacing: 0.35,
            embedding: [1, 0], registered: true
        )
        let people = FaceMatcher.match(shots: [[woman, boy], [boyCloserToHer, womanFarther]])
        XCTAssertEqual(people.count, 2)
        XCTAssertEqual(people[0].appearance[1], 1)
        XCTAssertEqual(people[1].appearance[1], 0)
        let used = Set(people.compactMap { $0.appearance[1] })
        XCTAssertEqual(used, Set([0, 1]))
    }

    func testAnEmptyBurstMatchesNobody() {
        XCTAssertEqual(FaceMatcher.match(shots: []), [])
        XCTAssertEqual(FaceMatcher.match(shots: [[], []]), [])
    }

    func testAMissingFaceDoesNotStealTheLastPersonsMatch() {
        // Seven people, then six. The person at 0.40 is the one who left.
        // A later person at 0.70 must keep the face that is still theirs,
        // even though 0.40 can loosely reach that leftover face.
        let first = (0..<7).map { face(0.10 + Double($0) * 0.10) }
        let second = [0.10, 0.20, 0.30, 0.50, 0.60, 0.70].map { face($0) }
        let people = FaceMatcher.match(shots: [first, second])
        XCTAssertEqual(people.count, 7)
        XCTAssertNil(people[3].appearance[1])
        XCTAssertEqual(people[6].appearance[1], 5)
        XCTAssertEqual(people[0].appearance[1], 0)
        XCTAssertEqual(people[5].appearance[1], 4)
    }

    private func face(
        _ x: Double,
        y: Double = 0.5,
        width: Double = 0.12,
        eyes: Double? = 0.35
    ) -> FaceFeatures {
        FaceFeatures(x: x, y: y, width: width, height: width * 1.3, eyeSpacing: eyes)
    }
}
