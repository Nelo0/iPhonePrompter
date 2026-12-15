import AVFoundation
import LensPromptCore
import Observation
import QuartzCore
import Vision
import simd

@MainActor @Observable
final class FramingMonitor {
    private(set) var state = FramingCoachState.missing
    var isEnabled = false {
        didSet {
            guard oldValue != isEnabled else { return }
            stopExpiryTimer()
            worker.setEnabled(isEnabled)
            if state != .missing { state = .missing }
        }
    }
    @ObservationIgnored private var expiryDeadline: CFTimeInterval = 0
    @ObservationIgnored private var expiryTimer: Timer?
    private nonisolated let worker = FramingWorker()
    nonisolated init() {}

    nonisolated func process(sampleBuffer: CMSampleBuffer) {
        worker.submit(sampleBuffer) { [weak self] next in
            guard let self, self.isEnabled else { return }
            if self.state != next { self.state = next }
            if next == .missing {
                self.stopExpiryTimer()
            } else {
                // No callbacks at all when the camera disconnects; track expiry via a single timer.
                self.expiryDeadline = CACurrentMediaTime() + 0.75
                self.startExpiryTimerIfNeeded()
            }
        }
    }

    private func startExpiryTimerIfNeeded() {
        guard expiryTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkExpiry() }
        }
        timer.tolerance = 0.1
        expiryTimer = timer
    }

    private func checkExpiry() {
        guard isEnabled else { stopExpiryTimer(); return }
        if CACurrentMediaTime() >= expiryDeadline {
            stopExpiryTimer()
            if state != .missing { state = .missing }
        }
    }

    private func stopExpiryTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }
}

/// The lock protects admission and generation only. Vision requests and tracker state
/// belong to the serial worker queue. Retain at most one read-only camera buffer.
private final class FramingWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "LensPrompt.framing", qos: .utility)
    private let lock = NSLock()
    private var enabled = false
    private var busy = false
    private var generation = 0
    private var nextFrame = 0.0

    // Worker-queue-owned reusable Vision requests & tracker state.
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let bodyRequest = VNDetectHumanBodyPoseRequest()
    private let body3DRequest = VNDetectHumanBodyPose3DRequest()
    private var tracker = FramingAlignmentTracker()
    private var trackingGeneration = -1
    private var depth: (time: Double, x: Double, yaw: Double)?
    private var nextDepth = 0.0

    func setEnabled(_ value: Bool) {
        lock.withLock {
            generation += 1
            enabled = value
            nextFrame = 0
        }
    }

    private func admit() -> (id: Int, now: Double)? {
        guard lock.try() else { return nil }
        guard enabled, !busy else { lock.unlock(); return nil }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextFrame else { lock.unlock(); return nil }
        busy = true
        nextFrame = now + 0.125
        let id = generation
        lock.unlock()
        return (id, now)
    }

    private func current(_ id: Int) -> Bool { lock.withLock { generation == id } }

    func submit(_ sample: CMSampleBuffer, publish: @escaping @MainActor (FramingCoachState) -> Void) {
        guard let (id, now) = admit() else { return }
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else {
            lock.withLock { busy = false }
            return
        }
        queue.async { [self] in
            defer { lock.withLock { busy = false } }
            guard current(id) else { return }
            if trackingGeneration != id {
                tracker = FramingAlignmentTracker()
                depth = nil
                nextDepth = 0
                trackingGeneration = id
            }
            autoreleasepool {
                let observation = observe(buffer, now: now)
                let result = tracker.update(observation, at: now)
                DispatchQueue.main.async { [self] in
                    if current(id) { publish(result) }
                }
                // 3D is slower than 2D and may fail on cropped portraits.
                // Run independently after publishing, without building a queue.
                guard let observation, observation.leftShoulder?.reliable == true,
                      observation.rightShoulder?.reliable == true, now >= nextDepth,
                      current(id) else { return }
                nextDepth = now + 0.45
                if let yaw = shoulderYaw(buffer, face: observation) {
                    depth = (now, observation.faceX, yaw)
                }
            }
        }
    }

    private func observe(_ buffer: CVPixelBuffer, now: Double) -> FramingObservation? {
        // CaptureService supplies upright, unmirrored pixels, independent of PreviewView.
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        do { try handler.perform([faceRequest, bodyRequest]) } catch { return nil }
        guard let face = faceRequest.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })
        else { depth = nil; return nil }
        let box = face.boundingBox
        var sample = FramingObservation(faceX: box.midX, faceY: box.midY, faceWidth: box.width,
                                        yaw: face.yaw?.doubleValue, roll: face.roll?.doubleValue,
                                        aspectRatio: Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer)))
        var best = Double.infinity
        for body in bodyRequest.results ?? [] {
            func joint(_ key: VNHumanBodyPoseObservation.JointName) -> FramingObservation.Joint? {
                guard let p = try? body.recognizedPoint(key) else { return nil }
                return .init(x: p.x, y: p.y, confidence: Double(p.confidence))
            }
            let nose = joint(.nose), neck = joint(.neck)
            let score: Double
            if let nose, nose.reliable {
                score = hypot((nose.x - box.midX) / box.width, (nose.y - box.midY) / box.height)
                guard score < 0.8 else { continue }
            } else if let neck, neck.reliable, neck.y < box.midY, abs(neck.x - box.midX) < box.width {
                score = 1 + hypot(neck.x - box.midX, neck.y - box.midY)
            } else { continue }
            guard score < best else { continue }
            best = score
            sample.nose = nose
            sample.neck = neck
            sample.leftShoulder = joint(.leftShoulder)
            sample.rightShoulder = joint(.rightShoulder)
        }
        if let depth, now - depth.time < 0.95, abs(depth.x - box.midX) < box.width * 0.6 {
            sample.torsoYaw = depth.yaw
        } else if let l = sample.leftShoulder, let r = sample.rightShoulder,
                  let n = sample.neck, abs(n.x - (l.x + r.x) / 2) < 0.000001 {
            // A synthesized midpoint contains no yaw evidence. Don't award
            // green on that basis while waiting for a usable depth estimate.
            sample.neck = nil
        }
        return sample
    }

    private func shoulderYaw(_ buffer: CVPixelBuffer, face: FramingObservation) -> Double? {
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([body3DRequest])
            guard let pose = body3DRequest.results?.first,
                  let left = face.leftShoulder, let right = face.rightShoulder else { return nil }
            let span = left.x - right.x
            for (key, joint) in [(VNHumanBodyPose3DObservation.JointName.leftShoulder, left),
                                 (.rightShoulder, right)] {
                let p = try pose.pointInImage(key)
                guard hypot(p.x - joint.x, (p.y - joint.y) / face.aspectRatio) < span * 0.25 else { return nil }
            }
            // Transform root-relative joints into camera space. Camera looks
            // down -Z, so a farther anatomical left shoulder has smaller Z.
            let l = pose.cameraOriginMatrix * (try pose.recognizedPoint(.leftShoulder).position.columns.3)
            let r = pose.cameraOriginMatrix * (try pose.recognizedPoint(.rightShoulder).position.columns.3)
            guard l.x > r.x else { return nil }
            return FramingObservation.shoulderYaw(span: Double(l.x - r.x), leftZ: Double(l.z), rightZ: Double(r.z))
        } catch { return nil }
    }
}
