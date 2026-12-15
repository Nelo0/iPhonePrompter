import AppKit
import AVFoundation
import CoreMedia
import Foundation
import LensPromptCore
import Observation

enum BannerAction: Equatable {
    case openCameraSettings, openMicrophoneSettings, reconnect, chooseFolder, downloadSpeech, dismiss
}

struct Banner: Equatable, Identifiable {
    var id = UUID()
    var message: String
    var isError: Bool
    var actions: [BannerAction] = []
}

@MainActor
@Observable
final class AppModel {
    let store = LocalStore()
    @ObservationIgnored let ioQueue = DispatchQueue(label: "LensPrompt.io", qos: .utility)
    @ObservationIgnored let capture = CaptureService()
    @ObservationIgnored let engine: CaptureRecordingEngine
    let takes: TakeController
    let audioMeter = AudioMeterState()
    let speech = SpeechState()
    let recordings: RecordingsStore
    let captureDisabled: Bool
    var framing: FramingMonitor { capture.framing }

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            scheduleSettingsSave()
            if Self.panelsNeedRefresh(from: oldValue, to: settings) { panels?.refresh() }
            if Self.framingCoachNeedsSync(from: oldValue, to: settings) { syncFramingCoach() }
        }
    }
    var presets: [LayoutPreset] = []

    // Devices & capture status
    var cameras: [DeviceInfo] = []
    var microphones: [DeviceInfo] = []
    var cameraAuth: AVAuthorizationStatus = .notDetermined
    var micAuth: AVAuthorizationStatus = .notDetermined
    var videoFormatText = "—"
    var formatNote: String?
    var cameraHealth: CameraHealth = .noneSelected
    private(set) var videoDimensions: CMVideoDimensions?
    var videoAspect: CGFloat {
        guard let d = videoDimensions ?? capture.videoDimensions, d.height > 0 else { return 16.0 / 9.0 }
        return CGFloat(d.width) / CGFloat(d.height)
    }

    var banner: Banner?
    var showRecordings = false
    var showStudioSettings = false
    var studioSettingsTab: StudioSettingsTab = .prompt

    // Script & prompt
    var scriptText: String = "" { didSet { if scriptText != oldValue && !suppressScriptEdit { scriptEdited() } } }
    @ObservationIgnored var document = ScriptDocument(text: "")
    var documentVersion = 0
    let promptProgress = PromptProgressState()
    var scriptFileName: String?
    var scriptSaveState: ScriptSaveState = .saved
    @ObservationIgnored var prompt = PromptController()
    @ObservationIgnored var aligner = ScriptAligner(document: ScriptDocument(text: ""))
    var promptRunning = false
    var promptMode: PromptMode = .speech
    var scrollPointsPerSecond: Double = 30

    // Modes
    var placementMode = false { didSet { if placementMode != oldValue { panels?.refresh(); syncFramingCoach() } } }
    var readingMode = false { didSet { if readingMode != oldValue { panels?.refresh(); syncFramingCoach() } } }

    @ObservationIgnored var panels: PanelCoordinator?
    @ObservationIgnored var healthTimer: Timer?
    @ObservationIgnored var saveWork: DispatchWorkItem?
    @ObservationIgnored var scriptWork: DispatchWorkItem?
    @ObservationIgnored var scriptSaveGeneration = 0
    @ObservationIgnored var suppressScriptEdit = false
    @ObservationIgnored var stalledSince: CFTimeInterval?
    @ObservationIgnored var lastConfiguredCamera: String?? = .none
    @ObservationIgnored var lastConfiguredMic: String?? = .none

    init(captureDisabled: Bool) {
        self.captureDisabled = captureDisabled
        let engine = CaptureRecordingEngine(capture: capture)
        self.engine = engine
        let loaded = store.loadSettings()
        let loadedTakes = store.loadTakes()
        self.settings = loaded
        self.takes = TakeController(engine: engine, takes: loadedTakes)
        self.recordings = RecordingsStore(store: store, ioQueue: ioQueue, initialTakes: loadedTakes)
        self.presets = store.loadPresets()
        self.promptMode = loaded.promptMode
        self.scrollPointsPerSecond = loaded.scrollPointsPerSecond
        prompt.mode = loaded.promptMode
        prompt.pointsPerSecond = loaded.scrollPointsPerSecond
        suppressScriptEdit = true
        scriptText = store.loadScript() ?? Self.sampleScript
        suppressScriptEdit = false
        applyScript(position: loaded.scriptPosition)

        takes.countdownEnabled = loaded.countdownEnabled
        takes.onTakeFinished = { [weak self] record in
            guard let self else { return }
            self.recordings.recordCompletedTake(record, allTakes: self.takes.takes)
        }
        takes.onStateChange = { [weak self] state in self?.handleTakeState(state) }
        engine.onWriterFailure = { [weak self] msg in self?.takes.engineFailed(msg) }
        engine.readinessCheck = { [weak self] in self?.captureReadinessProblem() }
        capture.onEvent = { [weak self] e in self?.handle(e) }
        syncFramingCoach()
    }

    static let sampleScript = """
    Welcome to iPhonePrompt. Paste or open your script here.

    The active line sits right next to your iPhone's camera, so your eyes stay close to the lens while you read. \
    Choose "Follow my voice" and the text moves as you speak. Pause whenever you like; the prompt waits for you.
    """

    // MARK: Lifecycle

    func start() {
        refreshPermissions()
        if captureDisabled {
            cameraHealth = .disabled
            banner = Banner(message: "Capture is disabled for this launch (--no-capture). Camera, microphone and recording are off.", isError: false)
        } else {
            requestPermissionsIfNeeded()
            let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.healthTick() }
            }
            timer.tolerance = 0.02
            healthTimer = timer
        }
        refreshDevices()
        Task { await speech.refreshAvailability() }
    }

    func prepareForTermination() async {
        healthTimer?.invalidate(); healthTimer = nil
        flushPendingScriptEdits()
        settings.scriptPosition = prompt.position
        await takes.finishForTermination()
        saveNow()
        await speech.stop(capture: capture)
        capture.framing.isEnabled = false
        capture.stopRunning()
    }

    func syncFramingCoach() {
        let promptShowingCamera = settings.showCameraInPrompt && settings.promptVisible && !readingMode && !placementMode
        let studioShowingCamera = !settings.previewHidden
        capture.framing.isEnabled = !captureDisabled && !takes.state.isRecording
            && settings.showFramingCoach && (promptShowingCamera || studioShowingCamera)
    }

    func syncVideoDimensions(_ dims: CMVideoDimensions?) {
        if videoDimensions?.width != dims?.width || videoDimensions?.height != dims?.height { videoDimensions = dims }
    }

    func perform(_ action: BannerAction) {
        switch action {
        case .openCameraSettings:
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(u) }
        case .openMicrophoneSettings:
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        case .reconnect: reconnect()
        case .chooseFolder: chooseOutputFolder()
        case .downloadSpeech: downloadSpeechModel()
        case .dismiss: banner = nil
        }
        if action != .reconnect && action != .downloadSpeech { banner = nil }
    }

    // MARK: Recording & Library

    var outputFolder: URL {
        settings.outputFolderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? LocalStore.defaultOutputFolder
    }

    /// Take shown in the studio footer; hides older takes after a failed take that produced no file.
    var displayedTake: TakeRecord? {
        switch takes.state {
        case .saved(let take): return take
        case .failed(_, let partial): return partial
        default: return recordings.takes.first
        }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Use Folder"; panel.message = "Choose where iPhonePrompt saves recordings."
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputFolderPath = url.path
            if let problem = OutputValidator.validate(folder: url, create: false) {
                banner = Banner(message: problem.message, isError: true, actions: [.chooseFolder])
            }
        }
    }

    var canToggleRecording: Bool {
        switch takes.state {
        case .recording, .countdown: return true
        case .preparing, .stopping: return false
        case .idle, .saved, .failed: return isReadyToRecord
        }
    }

    func toggleRecording() {
        guard canToggleRecording else { return }
        PlayerWindows.pauseAll()
        flushPendingScriptEdits()
        takes.countdownEnabled = settings.countdownEnabled
        let folder = outputFolder
        takes.toggle(outputURL: { TakeNamer.uniqueURL(in: folder, date: Date()) }, audioOffsetMs: settings.audioOffsetMs)
    }

    func cancelCountdown() { takes.cancelCountdown() }

    func recordAgainFromStart() {
        guard !takes.state.isBusy, isReadyToRecord else { return }
        pauseTracking()
        resetToStart()
        toggleRecording()
    }

    private func handleTakeState(_ state: RecordingState) {
        switch state {
        case .preparing:
            PlayerWindows.pauseAll()
            if promptRunning { pauseTracking() }
        case .countdown, .stopping, .failed: if promptRunning { pauseTracking() }
        case .recording: if !promptRunning { startTracking() }
        case .saved, .idle: break
        }
        syncFramingCoach()
    }

    func openRecordings() {
        guard !takes.state.isBusy else { return }
        PlayerWindows.pauseAll()
        showRecordings = true
        refreshRecordings()
    }

    func refreshRecordings() {
        recordings.refresh(folder: outputFolder, activeURL: { [weak self] in self?.engine.activeRecordingURL }) { [weak self] merged in
            self?.takes.replaceTakes(merged)
        }
    }

    @discardableResult
    func renameRecording(_ take: TakeRecord, to name: String) -> Bool {
        let ok = recordings.rename(take, to: name, inputsLocked: inputsLocked) { [weak self] list in self?.takes.replaceTakes(list) }
        if ok, case .saved(let saved) = takes.state, saved.id == take.id { takes.acknowledge() }
        return ok
    }

    @discardableResult
    func trashRecording(_ take: TakeRecord) -> Bool {
        let ok = recordings.trash(take, inputsLocked: inputsLocked) { [weak self] list in self?.takes.replaceTakes(list) }
        if ok, case .saved(let saved) = takes.state, saved.id == take.id { takes.acknowledge() }
        return ok
    }

    func removeTakeFromList(_ take: TakeRecord) {
        recordings.removeMissing(take) { [weak self] list in self?.takes.replaceTakes(list) }
    }

    // MARK: Persistence

    private func scheduleSettingsSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveSettingsAsync() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveSettingsAsync() {
        let snapshot = settings
        ioQueue.async { [store, weak self] in
            do { try store.saveSettings(snapshot) } catch {
                DispatchQueue.main.async { self?.banner = Banner(message: "Could not save settings: \(error.localizedDescription)", isError: true) }
            }
        }
    }

    func saveScriptAsync() {
        scriptSaveGeneration += 1
        let gen = scriptSaveGeneration, text = scriptText
        scriptSaveState = .saving
        ioQueue.async { [store, weak self] in
            do {
                try store.saveScript(text)
                DispatchQueue.main.async {
                    guard let self, self.scriptSaveGeneration == gen else { return }
                    self.scriptSaveState = .saved
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.scriptSaveGeneration == gen else { return }
                    self.scriptSaveState = .failed(error.localizedDescription)
                    self.banner = Banner(message: "Could not autosave the script: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    func saveNow() {
        saveWork?.cancel(); saveWork = nil; scriptWork?.cancel(); scriptWork = nil
        scriptSaveGeneration += 1
        let snapshot = settings, text = scriptText
        let err: Error? = ioQueue.sync {
            do { try store.saveSettings(snapshot); try store.saveScript(text); return nil } catch { return error }
        }
        if let err {
            scriptSaveState = .failed(err.localizedDescription)
            banner = Banner(message: "Could not save settings: \(err.localizedDescription)", isError: true)
        } else {
            scriptSaveState = .saved
        }
    }
}
