import CoreMedia
import Foundation
import LensPromptCore
import Observation

/// Isolated high-frequency audio meter state so 10 Hz level ticks only invalidate
/// microphone meter views, never the entire studio or teleprompter tree.
@MainActor
@Observable
final class AudioMeterState {
    private(set) var meter = LevelMeterModel()
    private(set) var micHealth: LevelMeterModel.Health = .noInput
    private(set) var micFormatText = "—"

    @ObservationIgnored private var liveMeter = LevelMeterModel()
    @ObservationIgnored private var publishedRms: Float = AudioLevels.floorDB
    @ObservationIgnored private var publishedPeak: Float = AudioLevels.floorDB
    @ObservationIgnored private var publishedHeldPeak: Float = AudioLevels.floorDB
    @ObservationIgnored private var publishedClipping = false

    func update(
        lastAudio: CFTimeInterval,
        rms: Float,
        peak: Float,
        format: CMAudioFormatDescription?,
        micMissing: Bool,
        now: CFTimeInterval
    ) {
        if lastAudio > 0 && now - lastAudio < 0.5 {
            liveMeter.update(rms: rms, peak: peak, at: lastAudio)
        }
        liveMeter.decay(at: now)

        if abs(liveMeter.rmsDB - publishedRms) >= 0.5
            || abs(liveMeter.peakDB - publishedPeak) >= 0.5
            || abs(liveMeter.heldPeakDB - publishedHeldPeak) >= 0.5
            || liveMeter.clipping != publishedClipping
        {
            meter = liveMeter
            publishedRms = liveMeter.rmsDB
            publishedPeak = liveMeter.peakDB
            publishedHeldPeak = liveMeter.heldPeakDB
            publishedClipping = liveMeter.clipping
        }

        let health: LevelMeterModel.Health = micMissing ? .noInput : liveMeter.health(at: now)
        if micHealth != health { micHealth = health }

        if let f = format, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
            let text = "\(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame == 1 ? "mono" : "\(asbd.mChannelsPerFrame) ch")"
            if micFormatText != text { micFormatText = text }
        }
    }

    func reset() {
        liveMeter = LevelMeterModel()
        if meter != liveMeter { meter = liveMeter }
        publishedRms = AudioLevels.floorDB
        publishedPeak = AudioLevels.floorDB
        publishedHeldPeak = AudioLevels.floorDB
        publishedClipping = false
        if micHealth != .noInput { micHealth = .noInput }
        if micFormatText != "—" { micFormatText = "—" }
    }
}
