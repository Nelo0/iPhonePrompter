import XCTest
import LensPromptCore

final class FramingAlignmentTests: XCTestCase {
    private var square: FramingObservation {
        .init(faceX: 0.5, faceY: 0.7, faceWidth: 0.18, yaw: 0, roll: 0,
              leftShoulder: .init(x: 0.75, y: 0.4, confidence: 1),
              rightShoulder: .init(x: 0.25, y: 0.4, confidence: 1),
              neck: .init(x: 0.5, y: 0.42, confidence: 1))
    }

    private func read(_ sample: FramingObservation?) -> FramingCoachState {
        var tracker = FramingAlignmentTracker()
        return tracker.update(sample, at: 0)
    }

    func testGreen() {
        let state = read(square)
        XCTAssertTrue(state.aligned)
        XCTAssertEqual(state.cue.rawValue, "Centered & symmetrical")
        XCTAssertEqual(state.strength, 0)
    }

    func testCenteredButTurned() {
        var s = square
        s.neck?.x = 0.525 // shorter anatomical left half = facing own left
        XCTAssertEqual(read(s).cue.rawValue, "Turn shoulders slightly right")
        XCTAssertEqual(read(s).centerOffset, 0)
        XCTAssertGreaterThan(read(s).bodySymmetryOffset, 0)
        s.neck?.x = 0.475
        XCTAssertEqual(read(s).cue.rawValue, "Turn shoulders slightly left")
        XCTAssertLessThan(read(s).bodySymmetryOffset, 0)
    }

    func testDepthOverridesSyntheticMidpointAndFaceCue() {
        var s = square
        s.yaw = -0.3
        s.torsoYaw = FramingObservation.shoulderYaw(span: 0.4, leftZ: -1.08, rightZ: -1)
        XCTAssertEqual(read(s).cue, .shouldersRight)
        s.torsoYaw = FramingObservation.shoulderYaw(span: 0.4, leftZ: -1, rightZ: -1.08)
        XCTAssertEqual(read(s).cue, .shouldersLeft)
        s.faceX = 0.58
        XCTAssertEqual(read(s).cue, .moveRight)
    }

    func testUnmirroredSlidesForEitherCenter() {
        var s = square
        s.faceX = 0.6
        XCTAssertEqual(read(s).cue.rawValue, "Move slightly right")
        s.faceX = 0.4
        XCTAssertEqual(read(s).cue.rawValue, "Move slightly left")
        for sign in [-1.0, 1.0] {
            s = square
            s.leftShoulder?.x += 0.07 * sign
            s.rightShoulder?.x += 0.07 * sign
            s.neck?.x += 0.07 * sign
            XCTAssertEqual(read(s).cue, sign > 0 ? .moveRight : .moveLeft)
            s.faceX -= 0.06 * sign
            XCTAssertEqual(read(s).cue, sign > 0 ? .moveRight : .moveLeft)
        }
    }

    func testFaceYaw() {
        var s = square
        s.yaw = 0.2
        XCTAssertEqual(read(s).cue.rawValue, "Turn face slightly right")
        XCTAssertGreaterThan(read(s).faceYawOffset, 0)
        s.yaw = -0.2
        XCTAssertEqual(read(s).cue.rawValue, "Turn face slightly left")
        XCTAssertLessThan(read(s).faceYawOffset, 0)
    }

    func testLevelnessUsesImageAspect() {
        var s = square
        s.leftShoulder?.y = 0.46
        XCTAssertEqual(read(s).cue, .levelShoulders)
        XCTAssertGreaterThan(read(s).shoulderTilt, 0)
        s.aspectRatio = 16.0 / 9
        XCTAssertTrue(read(s).aligned)
        s.roll = -0.14
        XCTAssertEqual(read(s).cue, .levelHead)
    }

    func testEMAAndHysteresis() {
        var tracker = FramingAlignmentTracker()
        var s = square
        XCTAssertTrue(tracker.update(s, at: 0).aligned)
        s.faceX = 0.542
        XCTAssertEqual(read(s).cue, .moveRight)
        for i in 1...12 {
            let state = tracker.update(s, at: Double(i) / 8)
            XCTAssertTrue(state.aligned)
            if i == 1 { XCTAssertEqual(state.centerOffset, 0.168, accuracy: 0.001) }
        }
        s.faceX = 0.58
        XCTAssertEqual(tracker.update(s, at: 1.625).cue, .moveRight)
        s.faceX = 0.542
        XCTAssertFalse(tracker.update(s, at: 1.75).aligned)
        XCTAssertTrue(tracker.update(square, at: 1.875).aligned)
    }

    func testFallbackToNoseOrFaceWhenNeckNilAndDepthUnavailable() {
        var s = square
        s.neck = nil
        s.torsoYaw = nil
        // Centered shoulders + face should lock green instead of falsely saying "Bring both shoulders into frame".
        XCTAssertTrue(read(s).aligned)
        // Rotated torso (anatomical left shoulder foreshortened closer to nose) should ask to turn right.
        s.leftShoulder = .init(x: 0.70, y: 0.4, confidence: 0.95)
        s.rightShoulder = .init(x: 0.30, y: 0.4, confidence: 0.95)
        s.faceX = 0.50
        s.nose = .init(x: 0.535, y: 0.68, confidence: 0.95)
        XCTAssertEqual(read(s).cue, .shouldersRight)
        XCTAssertGreaterThan(read(s).bodySymmetryOffset, 0)
    }

    func testUnreliableOrCroppedBodyNeverLocks() {
        var s = square
        s.leftShoulder?.confidence = 0.1
        XCTAssertEqual(read(s).cue, .showShoulders)
        s.leftShoulder = nil
        s.rightShoulder = nil
        s.neck = nil
        XCTAssertEqual(read(s).cue, .showShoulders)
        s.faceX = 0.8
        XCTAssertEqual(read(s).cue, .moveRight)
        XCTAssertEqual(read(s).centerOffset, 1)
        s = square
        s.yaw = nil
        XCTAssertEqual(read(s).cue, .faceCamera)
    }

    func testLossGraceAndFreshReacquisition() {
        var tracker = FramingAlignmentTracker()
        XCTAssertEqual(tracker.update(nil, at: 0).cue.rawValue, "Step into frame")
        XCTAssertTrue(tracker.update(square, at: 1).aligned)
        XCTAssertTrue(tracker.update(nil, at: 1.375).aligned)
        XCTAssertEqual(tracker.update(nil, at: 1.625), .missing)
        var s = square
        s.faceX = 0.455
        XCTAssertEqual(tracker.update(s, at: 1.75).cue, .moveLeft)
    }
}
