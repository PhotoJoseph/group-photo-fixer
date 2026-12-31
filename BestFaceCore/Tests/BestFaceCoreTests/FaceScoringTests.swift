import XCTest
#if SWIFT_PACKAGE
@testable import BestFaceCore
#else
@testable import BestFace
#endif

final class FaceScoringTests: XCTestCase {
    func testSmileRatioRisesFromNeutralToAClearSmile() {
        XCTAssertEqual(FaceScoring.smileScore(cornerY: 0.30, lowestLipY: 0.15, mouthWidth: 1), 0, accuracy: 0.000_1)
        XCTAssertEqual(FaceScoring.smileScore(cornerY: 0.435, lowestLipY: 0.15, mouthWidth: 1), 0.5, accuracy: 0.000_1)
        XCTAssertEqual(FaceScoring.smileScore(cornerY: 0.57, lowestLipY: 0.15, mouthWidth: 1), 1, accuracy: 0.000_1)
    }

    func testSmileScoreClampsAndRejectsAFlatMouth() {
        XCTAssertEqual(FaceScoring.smileScore(cornerY: 1, lowestLipY: 0, mouthWidth: 0), 0)
        XCTAssertEqual(FaceScoring.smileScore(cornerY: 0.1, lowestLipY: 0.4, mouthWidth: 1), 0)
        XCTAssertEqual(FaceScoring.smileScore(cornerY: 2, lowestLipY: 0, mouthWidth: 1), 1)
    }

    func testEyeOpennessUsesTheHeightToWidthRatio() {
        XCTAssertEqual(FaceScoring.eyeOpenScore(eyeHeight: 0.10, eyeWidth: 1), 0, accuracy: 0.000_1)
        XCTAssertEqual(FaceScoring.eyeOpenScore(eyeHeight: 0.22, eyeWidth: 1), 0.5, accuracy: 0.000_1)
        XCTAssertEqual(FaceScoring.eyeOpenScore(eyeHeight: 0.34, eyeWidth: 1), 1, accuracy: 0.000_1)
        XCTAssertEqual(FaceScoring.eyeOpenScore(eyeHeight: 0.2, eyeWidth: 0), 0)
    }

    func testLandmarkSmileAgreesWithDetector() {
        let score = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 1,
            detectorHasSmile: true,
            landmarkEyeOpenness: 1,
            leftEyeClosed: false,
            rightEyeClosed: false
        ))
        XCTAssertEqual(score.smile, 1, accuracy: 0.000_1)
        XCTAssertEqual(score.eyesOpen, 1, accuracy: 0.000_1)
        XCTAssertEqual(score.total, 1, accuracy: 0.000_1)
    }

    func testDetectorDisagreementPullsALandmarkSmileDownButDoesNotEraseIt() {
        let score = FaceScoring.score(FaceMeasurements(landmarkSmile: 1, detectorHasSmile: false, landmarkEyeOpenness: 1))
        XCTAssertEqual(score.smile, 0.65, accuracy: 0.000_1)
    }

    func testDetectorSmileStandsInWhenLipsWereNotRead() {
        let smiling = FaceScoring.score(FaceMeasurements(detectorHasSmile: true, landmarkEyeOpenness: 1))
        let notSmiling = FaceScoring.score(FaceMeasurements(detectorHasSmile: false, landmarkEyeOpenness: 1))
        XCTAssertEqual(smiling.smile, 0.82, accuracy: 0.000_1)
        XCTAssertEqual(notSmiling.smile, 0.20, accuracy: 0.000_1)
    }

    func testMissingMeasurementsUseAMildPrior() {
        let score = FaceScoring.score(FaceMeasurements())
        XCTAssertEqual(score.smile, 0.35, accuracy: 0.000_1)
        XCTAssertEqual(score.eyesOpen, 0.50, accuracy: 0.000_1)
        XCTAssertEqual(score.total, 0.35, accuracy: 0.000_1)
    }

    func testBothEyesReportedOpenWithoutLandmarks() {
        let score = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 1,
            leftEyeClosed: false,
            rightEyeClosed: false
        ))
        XCTAssertEqual(score.eyesOpen, 0.75, accuracy: 0.000_1)
    }

    func testABlinkCapsOpenLandmarks() {
        let both = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 1,
            landmarkEyeOpenness: 1,
            leftEyeClosed: true,
            rightEyeClosed: true
        ))
        let one = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 1,
            landmarkEyeOpenness: 1,
            leftEyeClosed: true,
            rightEyeClosed: false
        ))
        XCTAssertEqual(both.eyesOpen, 0.12, accuracy: 0.000_1)
        XCTAssertEqual(one.eyesOpen, 0.45, accuracy: 0.000_1)
        XCTAssertEqual(both.total, 0.12, accuracy: 0.000_1)
    }

    func testAClosedEyeDoesNotRaiseAnAlreadyShutLandmark() {
        let score = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 0.3,
            landmarkEyeOpenness: 0.2,
            leftEyeClosed: nil,
            rightEyeClosed: true
        ))
        XCTAssertEqual(score.eyesOpen, 0.2, accuracy: 0.000_1)
    }

    func testClosedEyesLoseToAnOpenEyedSmile() {
        let blinking = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 0.95,
            detectorHasSmile: true,
            landmarkEyeOpenness: 0.9,
            leftEyeClosed: true,
            rightEyeClosed: true
        ))
        let usable = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 0.55,
            detectorHasSmile: true,
            landmarkEyeOpenness: 0.8,
            leftEyeClosed: false,
            rightEyeClosed: false
        ))
        XCTAssertLessThan(blinking.eyesOpen, 0.2)
        XCTAssertGreaterThan(usable.eyesOpen, 0.7)
        XCTAssertLessThan(blinking.total, usable.total)
    }

    func testASmileSquintIsNotScoredAsShutEyes() {
        // Sunset Face 2: a bald man with a big smile, eyes narrowed but open.
        // The raw landmark openness lands near 0.16, which used to show as Eyes 16.
        let squint = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 0.92,
            detectorHasSmile: true,
            landmarkEyeOpenness: 0.16,
            leftEyeClosed: false,
            rightEyeClosed: false
        ))
        XCTAssertGreaterThan(squint.eyesOpen, 0.75)
        XCTAssertGreaterThan(squint.total, 0.75)

        let shut = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 0.92,
            detectorHasSmile: true,
            landmarkEyeOpenness: 0.04,
            leftEyeClosed: true,
            rightEyeClosed: true
        ))
        XCTAssertLessThan(shut.eyesOpen, 0.15)
        XCTAssertLessThan(shut.total, squint.total)

        let narrowWithoutASmile = FaceScoring.score(FaceMeasurements(
            landmarkSmile: 0.2,
            detectorHasSmile: false,
            landmarkEyeOpenness: 0.16,
            leftEyeClosed: false,
            rightEyeClosed: false
        ))
        XCTAssertEqual(narrowWithoutASmile.eyesOpen, 0.16, accuracy: 0.000_1)
    }

    func testTotalIsWhicheverSignalIsWeaker() {
        let score = FaceScoring.score(FaceMeasurements(landmarkSmile: 0.9, landmarkEyeOpenness: 0.4))
        XCTAssertEqual(score.total, min(score.smile, score.eyesOpen), accuracy: 0.000_1)
        XCTAssertEqual(score.total, 0.4, accuracy: 0.000_1)
    }

    func testOutOfRangeLandmarksAreClamped() {
        let high = FaceScoring.score(FaceMeasurements(landmarkSmile: 3, detectorHasSmile: false, landmarkEyeOpenness: 4))
        let low = FaceScoring.score(FaceMeasurements(landmarkSmile: -1, detectorHasSmile: true, landmarkEyeOpenness: -2))
        XCTAssertEqual(high.smile, 0.65, accuracy: 0.000_1)
        XCTAssertEqual(high.eyesOpen, 1, accuracy: 0.000_1)
        XCTAssertEqual(low.smile, 0.35, accuracy: 0.000_1)
        XCTAssertEqual(low.eyesOpen, 0, accuracy: 0.000_1)
        XCTAssertEqual(low.total, 0, accuracy: 0.000_1)
    }

    func testLipShapeFeedsTheSmileScore() {
        let smile = LandmarkGeometry.smileScore(outerLip: [
            Point2D(x: 0, y: 0.7),
            Point2D(x: 0.5, y: 0.2),
            Point2D(x: 1, y: 0.7),
            Point2D(x: 0.5, y: 0.35)
        ])
        let neutral = LandmarkGeometry.smileScore(outerLip: [
            Point2D(x: 0, y: 0.3),
            Point2D(x: 0.5, y: 0.15),
            Point2D(x: 1, y: 0.3),
            Point2D(x: 0.25, y: 0.2)
        ])
        XCTAssertEqual(smile ?? -1, 1, accuracy: 0.000_1)
        XCTAssertEqual(neutral ?? -1, 0, accuracy: 0.000_1)
        XCTAssertNil(LandmarkGeometry.smileScore(outerLip: [Point2D(x: 0, y: 0), Point2D(x: 1, y: 0)]))
    }

    func testEyeShapeFeedsOpennessAndSpacing() {
        let open = LandmarkGeometry.eyeOpenScore(eye: [
            Point2D(x: 0, y: 0.5),
            Point2D(x: 0.5, y: 0.84),
            Point2D(x: 1, y: 0.5),
            Point2D(x: 0.5, y: 0.5)
        ])
        let shut = LandmarkGeometry.eyeOpenScore(eye: [
            Point2D(x: 0, y: 0.5),
            Point2D(x: 1, y: 0.5),
            Point2D(x: 0.5, y: 0.55)
        ])
        XCTAssertEqual(open ?? -1, 1, accuracy: 0.000_1)
        XCTAssertEqual(shut ?? -1, 0, accuracy: 0.000_1)

        let spacing = LandmarkGeometry.eyeSpacing(
            leftEye: [Point2D(x: 0.2, y: 0.5), Point2D(x: 0.4, y: 0.5)],
            rightEye: [Point2D(x: 0.6, y: 0.5), Point2D(x: 0.8, y: 0.5)]
        )
        XCTAssertEqual(spacing ?? -1, 0.4, accuracy: 0.000_1)
        XCTAssertNil(LandmarkGeometry.eyeOpenScore(eye: []))
    }

    func testCombinedEyeOpennessAveragesWhatItHas() {
        XCTAssertEqual(FaceScoring.combinedEyeOpenness(0.2, 0.8) ?? -1, 0.5, accuracy: 0.000_1)
        XCTAssertEqual(FaceScoring.combinedEyeOpenness(0.4, nil) ?? -1, 0.4, accuracy: 0.000_1)
        XCTAssertNil(FaceScoring.combinedEyeOpenness(nil, nil))
    }
}
