import Foundation

/// Upright, unmirrored Vision image. (0,0) is bottom left, (1,1) top right.
/// Anatomical left is image right. Positive yaw points toward image right
/// (the person's left). Roll is counterclockwise. All angles are radians.
public struct FramingObservation: Sendable {
    public struct Joint: Sendable {
        public var x, y, confidence: Double
        public init(x: Double, y: Double, confidence: Double) {
            self.x = x
            self.y = y
            self.confidence = confidence
        }
        public var reliable: Bool {
            confidence >= 0.25 && (0...1).contains(x) && (0...1).contains(y)
        }
    }

    /// Camera-space shoulder separation and depths in meters, looking down -Z.
    public static func shoulderYaw(span: Double, leftZ: Double, rightZ: Double) -> Double {
        atan2(rightZ - leftZ, span)
    }

    public var faceX, faceY, faceWidth: Double
    public var yaw, roll, torsoYaw: Double?
    public var leftShoulder, rightShoulder, neck, nose: Joint?
    public var aspectRatio: Double

    public init(faceX: Double, faceY: Double, faceWidth: Double, yaw: Double?, roll: Double?,
                leftShoulder: Joint? = nil, rightShoulder: Joint? = nil, neck: Joint? = nil,
                nose: Joint? = nil, aspectRatio: Double = 1, torsoYaw: Double? = nil) {
        self.faceX = faceX
        self.faceY = faceY
        self.faceWidth = faceWidth
        self.yaw = yaw
        self.roll = roll
        self.leftShoulder = leftShoulder
        self.rightShoulder = rightShoulder
        self.neck = neck
        self.nose = nose
        self.aspectRatio = aspectRatio
        self.torsoYaw = torsoYaw
    }
}

public struct FramingCoachState: Equatable, Sendable {
    public enum Cue: String, Sendable {
        case missing = "Step into frame"
        case moveLeft = "Move slightly left"
        case moveRight = "Move slightly right"
        case showShoulders = "Bring both shoulders into frame"
        case shouldersLeft = "Turn shoulders slightly left"
        case shouldersRight = "Turn shoulders slightly right"
        case faceLeft = "Turn face slightly left"
        case faceRight = "Turn face slightly right"
        case levelShoulders = "Level your shoulders"
        case levelHead = "Level your head"
        case faceCamera = "Face the camera"
        case aligned = "Centered & symmetrical"
    }
    public let cue: Cue
    public var aligned: Bool { cue == .aligned }
    public var guidance: String {
        switch cue {
        case .showShoulders: return "Show both shoulders"
        case .aligned: return "Centered"
        default: return cue.rawValue
        }
    }
    /// Signed errors in [-1,1]. Positive horizontal values need a physical
    /// correction to the right. Positive tilt means anatomical left is high.
    /// Strength reaches 1 at three times the green entry tolerance.
    public let centerOffset, bodySymmetryOffset, faceYawOffset, shoulderTilt, strength: Double
    public static let missing = Self(cue: .missing, centerOffset: 0, bodySymmetryOffset: 0,
                                     faceYawOffset: 0, shoulderTilt: 0, strength: 0)
}

public struct FramingAlignmentTracker: Sendable {
    private var lastSeen: TimeInterval?
    private var state = FramingCoachState.missing
    private var face: Double?
    private var shoulders, symmetry, tilt, yaw, roll: Double?
    public init() {}

    private static func smooth(_ old: Double?, _ new: Double?) -> Double? {
        guard let new, new.isFinite else { return nil }
        guard let old else { return new }
        return old + 0.42 * (new - old)
    }

    /// Supply monotonic seconds, including nil samples on detection failures.
    public mutating func update(_ sample: FramingObservation?, at time: TimeInterval) -> FramingCoachState {
        if let lastSeen, time - lastSeen > 0.5 || time < lastSeen { self = Self() }
        guard let s = sample, s.faceWidth > 0, (0...1).contains(s.faceX),
              (0...1).contains(s.faceY) else { return state }
        lastSeen = time
        face = Self.smooth(face, s.faceX - 0.5)
        yaw = Self.smooth(yaw, s.yaw)
        roll = Self.smooth(roll, s.roll)

        var midpoint, angle, imbalance: Double?
        if let l = s.leftShoulder, let r = s.rightShoulder, l.reliable, r.reliable,
           l.x - r.x > 0.08, s.aspectRatio > 0 {
            let span = l.x - r.x
            midpoint = (l.x + r.x) / 2 - 0.5
            angle = atan2(l.y - r.y, span * s.aspectRatio)
            // Turning to one's left takes the left shoulder farther away,
            // shortening its projected half-span. Correct by turning right.
            // Vision can synthesize neck exactly at midpoint. Prefer real
            // depth when available. Convert both to entry-tolerance units.
            if let depth = s.torsoYaw {
                imbalance = depth / 0.14
            } else if let n = s.neck, n.reliable, n.x > r.x, n.x < l.x {
                imbalance = (abs(r.x - n.x) - abs(n.x - l.x)) / span / 0.065
            } else {
                // Close-up desk shots often omit hips so 3D pose is unavailable, and Vision's 2D neck
                // is synthesized at the shoulder midpoint. Use real nose/face center vs shoulder span.
                let anchorX = (s.nose?.reliable == true) ? s.nose!.x : s.faceX
                if anchorX > r.x && anchorX < l.x {
                    imbalance = ((anchorX - r.x) - (l.x - anchorX)) / span / 0.09
                }
            }
        }
        shoulders = Self.smooth(shoulders, midpoint)
        symmetry = Self.smooth(symmetry, imbalance)
        tilt = Self.smooth(tilt, angle)

        // Never cancel opposite errors by averaging the two centers.
        let f = face ?? 0, b = shoulders ?? 0
        let center = (abs(f) >= abs(b) ? f : b) / 0.035
        let body = symmetry ?? 0, turn = (yaw ?? 0) / 0.105
        let slope = (tilt ?? 0) / 0.075, head = (roll ?? 0) / 0.085
        let limit = state.aligned ? 1.4 : 1.0
        let cue: FramingCoachState.Cue
        // Image +x is the person's left, so positive errors require moving
        // or turning to THEIR right. Preview mirroring never changes this.
        if abs(center) > limit { cue = center > 0 ? .moveRight : .moveLeft }
        else if symmetry == nil || tilt == nil { cue = .showShoulders }
        else if abs(body) > limit { cue = body > 0 ? .shouldersRight : .shouldersLeft }
        else if abs(turn) > limit { cue = turn > 0 ? .faceRight : .faceLeft }
        else if abs(slope) > limit { cue = .levelShoulders }
        else if abs(head) > limit { cue = .levelHead }
        else if yaw == nil || roll == nil { cue = .faceCamera }
        else { cue = .aligned }

        func unit(_ value: Double) -> Double { max(-1, min(1, value / 3)) }
        state = FramingCoachState(cue: cue, centerOffset: unit(center), bodySymmetryOffset: unit(body),
                                  faceYawOffset: unit(turn), shoulderTilt: unit(slope),
                                  strength: unit(max(abs(center), abs(body), abs(turn), abs(slope), abs(head))))
        return state
    }
}
