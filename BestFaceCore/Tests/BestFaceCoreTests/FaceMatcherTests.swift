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

    func testAnEmptyBurstMatchesNobody() {
        XCTAssertEqual(FaceMatcher.match(shots: []), [])
        XCTAssertEqual(FaceMatcher.match(shots: [[], []]), [])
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
