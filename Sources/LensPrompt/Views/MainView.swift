import SwiftUI
import AVKit
import LensPromptCore

struct MainView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let banner = model.banner {
                BannerView(model: model, banner: banner)
                Divider().overlay(StudioTheme.border)
            }
            RecordingBar(model: model)
            Divider().overlay(StudioTheme.border)
            GeometryReader { geo in
                let railWidth = min(380, max(320, geo.size.width * 0.34))
                HStack(spacing: 0) {
                    ScriptEditorPane(model: model, wide: geo.size.width >= 960)
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                    if !model.settings.previewHidden {
                        Divider().overlay(StudioTheme.border)
                        MarginRailView(model: model).frame(width: railWidth).frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .frame(minWidth: 820, minHeight: 620)
        .font(.system(size: 12)).foregroundStyle(StudioTheme.text).tint(StudioTheme.accent).controlSize(.small)
        .background(StudioTheme.paper).background(StudioWindowChrome()).preferredColorScheme(.dark)
        .sheet(isPresented: $model.showRecordings) { RecordingsBrowser(model: model) }
        .sheet(isPresented: $model.showStudioSettings) { StudioSettingsView(model: model) }
    }
}

struct BannerView: View {
    let model: AppModel, banner: Banner
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(banner.isError ? StudioTheme.recordRed : StudioTheme.accent)
            Text(banner.message).font(.system(size: 12)).foregroundStyle(StudioTheme.text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            ForEach(banner.actions, id: \.self) { a in
                Button(title(a)) { model.perform(a) }.buttonStyle(StudioButtonStyle())
            }
            Button { model.banner = nil } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioTheme.secondary)
            }.buttonStyle(.borderless)
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .background(banner.isError ? StudioTheme.recordRed.opacity(0.10) : StudioTheme.accentSoft.opacity(0.7))
    }

    private func title(_ a: BannerAction) -> String {
        switch a {
        case .openCameraSettings: return "Camera Settings…"
        case .openMicrophoneSettings: return "Microphone Settings…"
        case .reconnect: return "Reconnect"
        case .chooseFolder: return "Choose Folder…"
        case .downloadSpeech: return "Enable Voice"
        case .dismiss: return "OK"
        }
    }
}

struct RecordingBar: View {
    @Bindable var model: AppModel

    var body: some View {
        let readinessProblem = model.captureReadinessProblem()
        let canToggle: Bool = {
            switch model.takes.state {
            case .recording, .countdown: return true
            case .preparing, .stopping: return false
            default: return readinessProblem == nil
            }
        }()
        HStack(spacing: 10) {
            Menu {
                Button("Open Script…") { model.openScript() }.disabled(model.takes.state.isBusy)
                Button("Recordings…") { model.openRecordings() }.disabled(model.takes.state.isBusy)
                Divider()
                Button(model.placementMode ? "Finish Phone Alignment" : "Align Phone…") { model.placementMode.toggle() }
                Button(model.settings.previewHidden ? "Show Studio Rail" : "Hide Studio Rail") { model.settings.previewHidden.toggle() }
                Divider()
                Button("Settings…") { model.showStudioSettings = true }.disabled(model.takes.state.isBusy)
            } label: {
                Label {
                    Text(model.scriptFileName ?? "Untitled script")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(StudioTheme.text)
                        .lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: "sidebar.left").font(.system(size: 13)).foregroundStyle(StudioTheme.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 260, alignment: .leading)
            .tint(StudioTheme.text)
            .help("Script and studio menu")

            Spacer(minLength: 10)

            statusView(readinessProblem: readinessProblem)

            Button { model.settings.countdownEnabled.toggle() } label: {
                Label(model.settings.countdownEnabled ? "3s" : "Off", systemImage: "timer")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            }
            .buttonStyle(StudioButtonStyle())
            .disabled(model.takes.state.isBusy)
            .help("Toggle 3-second countdown before recording")

            if model.promptMode == .manual {
                Button { model.settings.promptVisible.toggle() } label: {
                    Label(model.settings.promptVisible ? "Hide Prompt" : "Show Prompt",
                          systemImage: model.settings.promptVisible ? "rectangle.inset.filled" : "rectangle")
                }
                .buttonStyle(StudioButtonStyle())
                .help("Show or hide floating prompt (⇧⌘T)")
            } else {
                Button {
                    if !model.promptRunning && !model.settings.promptVisible { model.settings.promptVisible = true }
                    model.toggleTracking()
                } label: {
                    Label(model.promptRunning ? "Pause" : "Rehearse",
                          systemImage: model.promptRunning ? "pause.fill" : "play.fill")
                }
                .buttonStyle(StudioButtonStyle())
                .help(model.promptRunning ? "Pause prompt (Space)" : "Rehearse script in floating prompt (Space)")
            }

            Button { model.toggleRecording() } label: {
                HStack(spacing: 7) {
                    recordGlyph
                    Text(recordTitle)
                }
                .frame(minWidth: 68)
            }
            .buttonStyle(StudioButtonStyle(prominent: true, destructive: true))
            .disabled(!canToggle)
            .help(readinessProblem ?? "Start or stop recording (⇧⌘R)")
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .background(StudioTheme.bar)
    }

    @ViewBuilder private var recordGlyph: some View {
        switch model.takes.state {
        case .recording: RoundedRectangle(cornerRadius: 2).fill(Color.white).frame(width: 9, height: 9)
        case .countdown: Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
        default: Circle().fill(Color.white).frame(width: 9, height: 9)
        }
    }

    private var recordTitle: String {
        switch model.takes.state {
        case .recording: return "Stop"
        case .countdown: return "Cancel"
        case .preparing: return "Preparing…"
        case .stopping: return "Saving…"
        default: return "Record"
        }
    }

    @ViewBuilder private func statusView(readinessProblem: String?) -> some View {
        switch model.takes.state {
        case .recording(let start):
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                HStack(spacing: 6) {
                    Circle().fill(StudioTheme.recordRed).frame(width: 7, height: 7)
                    Text("REC \(formatDuration(ctx.date.timeIntervalSince(start)))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(StudioTheme.recordRed)
                }
            }
        case .countdown(let n):
            Text("Starting in \(n)…").font(.system(size: 12, weight: .semibold)).foregroundStyle(StudioTheme.warning)
        case .preparing:
            HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Checking inputs…").foregroundStyle(StudioTheme.secondary) }
                .font(.system(size: 11.5))
        case .stopping:
            HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Saving…").foregroundStyle(StudioTheme.secondary) }
                .font(.system(size: 11.5))
        case .saved(let take):
            Label("Saved · \(formatDuration(take.duration))", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(StudioTheme.successText).lineLimit(1)
        case .failed(let msg, _):
            Label(msg, systemImage: "exclamationmark.octagon.fill")
                .font(.system(size: 11.5)).foregroundStyle(StudioTheme.recordRed).lineLimit(1).help(msg)
        case .idle:
            HStack(spacing: 8) {
                switch model.scriptSaveState {
                case .saved:
                    Text("Saved on Mac").font(.system(size: 12)).foregroundStyle(StudioTheme.secondary)
                case .saving:
                    HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Saving…") }
                        .font(.system(size: 12)).foregroundStyle(StudioTheme.secondary)
                case .failed(let msg):
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioTheme.warning)
                        Text("Couldn’t save").foregroundStyle(StudioTheme.warning).help(msg)
                        Button("Retry") { model.saveScriptAsync() }.buttonStyle(.borderless).foregroundStyle(StudioTheme.accent)
                    }.font(.system(size: 11.5))
                }
                if let problem = readinessProblem {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle")
                        Text(shortReadinessLabel).lineLimit(1)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudioTheme.warning)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .help(problem)
                }
            }
        }
    }

    private var shortReadinessLabel: String {
        if model.captureDisabled { return "Capture off" }
        if model.cameraAuth != .authorized { return "Allow camera" }
        if model.micAuth != .authorized { return "Allow mic" }
        if model.settings.cameraID == nil || model.selectedCameraMissing { return "Choose camera" }
        switch model.cameraHealth {
        case .live: break
        case .starting: return "Starting camera"
        case .stalled: return "Camera stalled"
        case .suspended: return "Camera paused"
        case .inUse: return "Camera in use"
        default: return "Camera offline"
        }
        if model.settings.microphoneID == nil || model.selectedMicrophoneMissing { return "Choose mic" }
        if model.audioMeter.micHealth == .noInput { return "Waiting for mic" }
        return "Not ready"
    }
}

struct PreviewPane: View {
    @Bindable var model: AppModel
    var body: some View {
        ZStack {
            Color(red: 0.075, green: 0.082, blue: 0.102)
            if !model.captureDisabled { CameraPreview(session: model.capture.session, mirrored: model.settings.previewMirrored) }
            if model.settings.showFramingGuides && model.cameraHealth.isLive && !model.takes.state.isRecording {
                FramingGuides(aspect: model.videoAspect)
            }
            if model.settings.showFramingCoach && model.cameraHealth.isLive && !model.takes.state.isRecording {
                FramingCoachOverlay(monitor: model.framing, pillAlignment: .top)
            }
            if !model.cameraHealth.isLive {
                Color.black.opacity(0.42)
                VStack(spacing: 6) {
                    Image(systemName: "video.slash").font(.system(size: 20, weight: .regular)).foregroundStyle(.white.opacity(0.85))
                    Text(model.cameraHealth.label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    Text(guidance).font(.system(size: 11)).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.68)).frame(maxWidth: 260)
                    if !model.captureDisabled {
                        Button("Reconnect") { model.reconnect() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.22)))
                            .disabled(model.inputsLocked)
                            .padding(.top, 2)
                    }
                }.padding(14)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(StudioTheme.border))
        .accessibilityElement(children: .contain)
    }

    private var guidance: String {
        switch model.cameraHealth {
        case .missing, .noneSelected: return "Bring your iPhone close in landscape (or connect USB), then pick it above."
        case .stalled, .suspended: return "The iPhone may have moved, locked, or taken a call. Return it to the stand and reconnect."
        case .inUse: return "Quit the other app using the camera, then choose Reconnect."
        case .denied: return "Open System Settings › Privacy & Security › Camera and allow iPhonePrompt."
        case .disabled: return "Relaunch without --no-capture to use the camera."
        default: return ""
        }
    }
}

struct ScriptEditorPane: View {
    @Bindable var model: AppModel
    var wide = true
    @AppStorage("manuscriptUseSerif") private var useSerif = true
    @AppStorage("manuscriptFontSize") private var editorFontSize: Double = 19

    private var locked: Bool { model.takes.state.isBusy }

    var body: some View {
        let _ = model.documentVersion
        let hPad: CGFloat = wide ? 46 : 24

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("SCRIPT")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(StudioTheme.secondary)
                    if locked {
                        Label("Locked while recording", systemImage: "lock.fill")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(StudioTheme.warning)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 8)
                    Text(formatWordCountAndDuration(words: model.document.wordCount))
                        .font(.system(size: 12)).foregroundStyle(StudioTheme.secondary)
                    if model.settings.previewHidden {
                        Button("Show studio rail") { model.settings.previewHidden = false }
                            .buttonStyle(StudioButtonStyle())
                    }
                    Button { model.openScript() } label: {
                        Text("Open…").font(.system(size: 11.5, weight: .medium)).foregroundStyle(StudioTheme.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(locked)
                    .help("Open script file (⌘O)")
                }
                .padding(.top, 26).padding(.bottom, 16)

                TextEditor(text: $model.scriptText)
                    .font(.system(size: editorFontSize, design: useSerif ? .serif : .default))
                    .lineSpacing(8)
                    .foregroundStyle(StudioTheme.text)
                    .scrollContentBackground(.hidden)
                    .disabled(locked).opacity(locked ? 0.72 : 1)
                    .padding(.horizontal, -5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Script editor")

                HStack(spacing: 12) {
                    Menu {
                        Button { useSerif = true } label: {
                            if useSerif { Label("Serif (New York)", systemImage: "checkmark") } else { Text("Serif (New York)") }
                        }
                        Button { useSerif = false } label: {
                            if !useSerif { Label("Sans (SF Pro)", systemImage: "checkmark") } else { Text("Sans (SF Pro)") }
                        }
                        Divider()
                        ForEach([16.0, 19.0, 22.0], id: \.self) { size in
                            Button { editorFontSize = size } label: {
                                let title = "\(Int(size)) pt"
                                if Int(editorFontSize) == Int(size) { Label(title, systemImage: "checkmark") } else { Text(title) }
                            }
                        }
                    } label: {
                        Text("Aa   \(useSerif ? "Serif" : "Sans") · \(Int(editorFontSize)) pt")
                            .font(.system(size: 12)).foregroundStyle(StudioTheme.secondary)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(StudioTheme.secondary)
                    .help("Draft typography (does not change floating teleprompter size)")

                    Spacer(minLength: 8)
                    ScriptCueControls(model: model, progress: model.promptProgress, locked: locked)
                }
                .padding(.top, 10).padding(.bottom, 16)
            }
            .padding(.horizontal, hPad)
            .frame(maxWidth: 720 + hPad * 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(StudioTheme.paper)
    }
}

/// Observes ONLY `PromptProgressState` so scrolling never invalidates `TextEditor`.
private struct ScriptCueControls: View {
    let model: AppModel
    let progress: PromptProgressState
    let locked: Bool

    private func activeScriptTextView() -> NSTextView? {
        guard !locked, let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
              tv.isEditable, !tv.isFieldEditor else { return nil }
        return tv
    }

    var body: some View {
        HStack(spacing: 12) {
            if !progress.isAtStart {
                Button { model.resetToStart() } label: {
                    Label("Back to start", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11.5)).foregroundStyle(StudioTheme.secondary)
                }
                .buttonStyle(.borderless)
                .help("Reset floating teleprompter to script start")
            }

            if !progress.paragraphs.isEmpty {
                Menu {
                    Button("Cue at cursor") {
                        if let tv = activeScriptTextView() { model.jumpToCharacterOffset(tv.selectedRange().location) }
                    }.disabled(activeScriptTextView() == nil)
                    Divider()
                    ForEach(progress.paragraphs) { para in
                        Button {
                            model.jumpToCharacterOffset(para.utf16Start)
                        } label: {
                            let label = "\(para.id). \(para.preview)"
                            if para.id == progress.activeParagraph { Label(label, systemImage: "checkmark") } else { Text(label) }
                        }
                    }
                } label: {
                    Text("Paragraph \(progress.activeParagraph) of \(progress.paragraphs.count)")
                        .font(.system(size: 12)).foregroundStyle(StudioTheme.secondary)
                }
                .menuStyle(.borderlessButton).fixedSize().tint(StudioTheme.secondary)
                .help("Jump the floating teleprompter to a paragraph or cursor")
            }
        }
    }
}

func formatWordCountAndDuration(words: Int) -> String {
    guard words > 0 else { return "0 words" }
    let seconds = Int((Double(words) / 140.0 * 60.0).rounded())
    let duration: String
    if seconds < 5 { duration = "< 5 sec" }
    else if seconds < 60 { duration = "\(seconds) sec" }
    else if seconds % 60 == 0 { duration = "\(seconds / 60) min" }
    else { duration = "\(seconds / 60) min \(seconds % 60) sec" }
    return "\(words) \(words == 1 ? "word" : "words") · \(duration)"
}

func statusText(_ t: TakeRecord) -> String {
    switch t.status { case .complete: return "complete"; case .interrupted: return "interrupted"; case .incomplete: return "may be incomplete" }
}

@MainActor
enum PlayerWindows {
    private struct Entry { let window: NSWindow; let player: AVPlayer; let observer: NSObjectProtocol }
    private static var entries: [Entry] = []

    static func open(_ url: URL) {
        pauseAll()
        let player = AVPlayer(url: url), view = AVPlayerView()
        view.player = player; view.controlsStyle = .floating
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = url.lastPathComponent; w.contentView = view; w.isReleasedWhenClosed = false; w.center(); w.makeKeyAndOrderFront(nil)
        let token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated {
                player.pause(); player.replaceCurrentItem(with: nil)
                if let idx = entries.firstIndex(where: { $0.window === w }) {
                    NotificationCenter.default.removeObserver(entries[idx].observer)
                    entries.remove(at: idx)
                }
            }
        }
        entries.append(Entry(window: w, player: player, observer: token))
        player.play()
    }

    static func pauseAll() { entries.forEach { $0.player.pause() } }
    static func contains(_ window: NSWindow) -> Bool { entries.contains { $0.window === window } }
}
