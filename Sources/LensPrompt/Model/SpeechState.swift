import AVFoundation
import CoreMedia
import Foundation
import LensPromptCore
import Observation

/// Isolated speech-recognition state & lifecycle so hypothesis updates only invalidate
/// speech status views, keeping studio/preview views untouched.
@MainActor
@Observable
final class SpeechState {
    var availability: SpeechAvailability = .unknown
    private(set) var running = false
    var trackingStatus: TrackingStatus = .idle
    var lastHeardText = ""
    var latency: Double?

    @ObservationIgnored private var recognizer: SpeechRecognizer?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?

    func refreshAvailability() async {
        if availability != .checking { availability = .checking }
        let next = await SpeechRecognizer.availability()
        if availability != next { availability = next }
    }

    func downloadModel(onComplete: @escaping @MainActor () -> Void) {
        availability = .downloading(0)
        Task {
            do {
                try await SpeechRecognizer.installAssets { p in
                    Task { @MainActor [weak self] in
                        self?.availability = .downloading(p)
                    }
                }
                await refreshAvailability()
                onComplete()
            } catch {
                availability = .unavailable("Speech model download failed: \(error.localizedDescription)")
            }
        }
    }

    func start(
        capture: CaptureService,
        onEvent: @escaping @MainActor (SpeechEvent) -> Void,
        onStartFailure: @escaping @MainActor (String) -> Void
    ) async {
        guard !running else { return }
        guard let fmt = capture.stats.snapshot.audioFormat else {
            onStartFailure("Speech following needs audio from the selected microphone, but none is arriving. Check the microphone.")
            return
        }
        let natural = AVAudioFormat(cmAudioFormatDescription: fmt)
        let rec = SpeechRecognizer()
        running = true
        do {
            try await rec.start(naturalFormat: natural)
        } catch {
            running = false
            onStartFailure("Speech following could not start: \(error.localizedDescription). Manual and fixed-speed modes still work.")
            return
        }
        recognizer = rec
        capture.setSpeechTap { [weak rec] buffer in rec?.append(buffer) }
        eventsTask = Task {
            for await event in rec.events {
                onEvent(event)
            }
        }
    }

    func stop(capture: CaptureService) async {
        capture.setSpeechTap(nil)
        eventsTask?.cancel()
        eventsTask = nil
        let rec = recognizer
        recognizer = nil
        if running { running = false }
        await rec?.stop()
    }

    func updateLatency(_ next: Double?) {
        guard let next else { return }
        if let cur = latency, abs(cur - next) < 0.02 { return }
        latency = next
    }
}
