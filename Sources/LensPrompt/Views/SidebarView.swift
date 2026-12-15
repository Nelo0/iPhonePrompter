import SwiftUI
import LensPromptCore

/// Warm parchment right margin rail: live camera check, segmented mic meter,
/// prompt controls, and compact take/recordings footer.
struct MarginRailView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CameraRailSection(model: model)
                    MicrophoneRailSection(model: model)
                    Divider().overlay(StudioTheme.border)
                    PromptControlSection(model: model)
                }
                .padding(20)
            }
            Divider().overlay(StudioTheme.border)
            MarginTakesFooter(model: model)
        }
        .background(StudioTheme.margin)
    }
}

private struct CameraRailSection: View {
    @Bindable var model: AppModel

    private var cameraTitle: String {
        if model.selectedCameraMissing { return "\(model.settings.cameraName ?? "Camera") · offline" }
        if let id = model.settings.cameraID, let cam = model.cameras.first(where: { $0.id == id }) { return cam.name }
        return model.settings.cameraName ?? "Select camera"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.cameraHealth.isLive ? StudioTheme.liveGreen : (model.captureDisabled ? StudioTheme.secondary.opacity(0.5) : Color.orange))
                    .frame(width: 8, height: 8)
                Menu {
                    Button { model.selectCamera(nil) } label: {
                        if model.settings.cameraID == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                    }
                    Divider()
                    ForEach(model.cameras) { cam in
                        Button { model.selectCamera(cam.id) } label: {
                            if model.settings.cameraID == cam.id { Label(cam.name, systemImage: "checkmark") } else { Text(cam.name) }
                        }
                    }
                    if model.cameras.isEmpty { Text("No cameras found") }
                } label: {
                    Text(cameraTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(StudioTheme.text)
                        .lineLimit(1).truncationMode(.tail)
                }
                .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true).tint(StudioTheme.text)
                .disabled(model.inputsLocked || model.captureDisabled)
                .help("Choose camera")

                Spacer(minLength: 4)

                RailIconToggle(icon: "grid", active: model.settings.showFramingGuides, help: "Toggle framing grid") {
                    model.settings.showFramingGuides.toggle()
                }
                RailIconToggle(icon: "viewfinder", active: model.settings.showFramingCoach, help: "Toggle framing guide") {
                    model.settings.showFramingCoach.toggle()
                }
                RailIconToggle(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                               active: model.settings.previewMirrored, help: "Mirror preview (recordings unchanged)") {
                    model.settings.previewMirrored.toggle()
                }
                Menu {
                    Button("Refresh devices") { model.refreshDevices() }.disabled(model.inputsLocked || model.captureDisabled)
                    Button("Reconnect camera") { model.reconnect() }.disabled(model.inputsLocked || model.captureDisabled)
                    Divider()
                    Button("Hide studio rail") { model.settings.previewHidden = true }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(StudioTheme.secondary)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(StudioTheme.secondary)
                .help("Camera options")
            }

            PreviewPane(model: model)
                .aspectRatio(model.videoAspect, contentMode: .fit)
                .frame(maxWidth: .infinity)

            if model.cameraHealth.isLive || model.formatNote != nil {
                HStack(spacing: 6) {
                    if model.cameraHealth.isLive {
                        Text(model.videoFormatText.replacingOccurrences(of: " @ ", with: " · "))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(StudioTheme.secondary)
                    }
                    Spacer(minLength: 4)
                    if let note = model.formatNote {
                        Text(note).font(.system(size: 10, weight: .medium)).foregroundStyle(StudioTheme.warning).lineLimit(1)
                    }
                }
            }
        }
    }
}

private struct RailIconToggle: View {
    let icon: String, active: Bool, help: String, action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? StudioTheme.accent : StudioTheme.secondary)
                .frame(width: 24, height: 24)
                .background(active ? StudioTheme.accentSoft : hovering ? StudioTheme.raised : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

private struct MicrophoneRailSection: View {
    @Bindable var model: AppModel

    private var micTitle: String {
        if model.selectedMicrophoneMissing { return "\(model.settings.microphoneName ?? "Mic") · offline" }
        if let id = model.settings.microphoneID, let mic = model.microphones.first(where: { $0.id == id }) { return mic.name }
        return model.settings.microphoneName ?? "Select microphone"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "mic").font(.system(size: 12)).foregroundStyle(StudioTheme.secondary)
                    Menu {
                        Button { model.selectMicrophone(nil) } label: {
                            if model.settings.microphoneID == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                        }
                        Divider()
                        ForEach(model.microphones) { mic in
                            Button { model.selectMicrophone(mic.id) } label: {
                                if model.settings.microphoneID == mic.id { Label(mic.name, systemImage: "checkmark") } else { Text(mic.name) }
                            }
                        }
                        if model.microphones.isEmpty { Text("No microphones found") }
                    } label: {
                        Text(micTitle).font(.system(size: 12.5, weight: .medium)).foregroundStyle(StudioTheme.text)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true).tint(StudioTheme.text)
                    .disabled(model.inputsLocked || model.captureDisabled)
                    .help("Choose microphone")
                }

                Spacer(minLength: 6)
                AudioMeterView(audioMeter: model.audioMeter)
            }
            AudioMeterStatusLine(audioMeter: model.audioMeter, micMissing: model.selectedMicrophoneMissing, captureDisabled: model.captureDisabled)
        }
    }
}

/// Observes ONLY `AudioMeterState` so 10 Hz level ticks never re-render the rest of the studio.
struct AudioMeterView: View {
    let audioMeter: AudioMeterState
    private let segments = 22

    var body: some View {
        let m = audioMeter.meter
        let rmsBars = Int((LevelMeterModel.fraction(m.rmsDB) * Double(segments)).rounded(.down))
        let peakBar = m.heldPeakDB > AudioLevels.floorDB + 1
            ? min(segments - 1, Int((LevelMeterModel.fraction(m.heldPeakDB) * Double(segments)).rounded(.down)))
            : -1
        HStack(spacing: 2.5) {
            ForEach(0..<segments, id: \.self) { i in
                let lit = i < rmsBars || i == peakBar || (m.clipping && i >= segments - 3)
                let color: Color = {
                    guard lit else { return StudioTheme.text.opacity(0.14) }
                    if i >= 19 { return StudioTheme.recordRed }
                    if i >= 15 { return StudioTheme.amber }
                    return StudioTheme.liveGreen
                }()
                RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3.5, height: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue(m.clipping ? "Clipping" : "\(Int(m.rmsDB)) decibels")
    }
}

/// Isolated secondary status line observing ONLY `AudioMeterState`.
private struct AudioMeterStatusLine: View {
    let audioMeter: AudioMeterState
    let micMissing: Bool
    let captureDisabled: Bool

    var body: some View {
        let m = audioMeter.meter
        if m.clipping {
            Text("Input clipping — lower microphone gain").font(.system(size: 10, weight: .medium)).foregroundStyle(StudioTheme.recordRed)
        } else if micMissing {
            Text("Microphone disconnected").font(.system(size: 10, weight: .medium)).foregroundStyle(StudioTheme.warning)
        } else if !captureDisabled && audioMeter.micHealth == .noInput {
            Text("Waiting for microphone audio").font(.system(size: 10)).foregroundStyle(StudioTheme.secondary)
        } else if audioMeter.micFormatText != "—" {
            HStack {
                Text(audioMeter.micFormatText)
                Spacer()
                Text(String(format: "%.0f dB", m.heldPeakDB))
            }.font(.system(size: 10, design: .monospaced)).foregroundStyle(StudioTheme.secondary)
        }
    }
}

private struct PromptControlSection: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("Prompt").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 6)
                Picker("Prompt mode", selection: Binding(get: { model.promptMode }, set: { model.setPromptMode($0) })) {
                    Text("Voice").tag(PromptMode.speech)
                    Text("Fixed").tag(PromptMode.fixedSpeed)
                    Text("Manual").tag(PromptMode.manual)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 196)
            }

            switch model.promptMode {
            case .fixedSpeed:
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { model.scrollPointsPerSecond }, set: { model.setScrollSpeed($0) }), in: 5...150, step: 1)
                    Text("\(Int(model.scrollPointsPerSecond)) pt/s").font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(StudioTheme.secondary).frame(width: 48, alignment: .trailing)
                }
            case .speech:
                if model.speech.availability == .needsDownload {
                    HStack(spacing: 8) {
                        Text("English voice model required").font(.system(size: 11)).foregroundStyle(StudioTheme.warning)
                        Spacer(minLength: 4)
                        Button("Enable Voice") { model.downloadSpeechModel() }.buttonStyle(StudioButtonStyle())
                    }
                } else if case .downloading(let progress) = model.speech.availability {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Downloading voice model…").font(.system(size: 11)).foregroundStyle(StudioTheme.secondary)
                        ProgressView(value: progress)
                    }
                } else if case .unavailable(let reason) = model.speech.availability {
                    Text(reason).font(.system(size: 11)).foregroundStyle(StudioTheme.warning).lineLimit(3)
                } else if model.promptRunning {
                    SpeechTrackingLine(speech: model.speech)
                }
            case .manual:
                HStack(spacing: 6) {
                    Button { model.previousLine() } label: { Label("Prev", systemImage: "chevron.up").frame(maxWidth: .infinity) }
                    Button { model.nextLine() } label: { Label("Next", systemImage: "chevron.down").frame(maxWidth: .infinity) }
                }.buttonStyle(StudioButtonStyle())
            }

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button { model.settings.promptVisible.toggle() } label: {
                        Label(model.settings.promptVisible ? "Hide Prompt" : "Show Prompt",
                              systemImage: model.settings.promptVisible ? "rectangle.inset.filled" : "rectangle")
                            .lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .help("Show or hide floating prompt (⇧⌘T)")

                    Button { model.placementMode.toggle() } label: {
                        Label(model.placementMode ? "Done aligning" : "Align phone…", systemImage: "iphone.gen3.landscape")
                            .foregroundStyle(model.placementMode ? StudioTheme.warning : StudioTheme.text)
                            .lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(model.placementMode ? StudioTheme.warning.opacity(0.65) : .clear))
                    .help("Align phone outline and lens target (⇧⌘P)")
                }
                HStack(spacing: 6) {
                    Button { model.resetToStart() } label: {
                        Label("Restart", systemImage: "arrow.counterclockwise").lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .help("Back to script start (⌘Home)")

                    Button { model.showStudioSettings = true } label: {
                        Label("Settings…", systemImage: "slider.horizontal.3").lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .disabled(model.takes.state.isBusy)
                    .help("Prompt and recording settings (⌘,)")
                }
            }.buttonStyle(StudioButtonStyle())
        }
    }
}

/// Isolated voice-tracking indicator observing ONLY `SpeechState`.
private struct SpeechTrackingLine: View {
    let speech: SpeechState

    private var dotColor: Color {
        switch speech.trackingStatus {
        case .following: return StudioTheme.liveGreen
        case .listening: return .teal
        case .uncertain: return StudioTheme.amber
        case .lost: return StudioTheme.recordRed
        case .idle: return StudioTheme.secondary
        }
    }

    private var label: String {
        switch speech.trackingStatus {
        case .following: return "Following your voice"
        case .listening: return "Listening…"
        case .uncertain: return "Matching script…"
        case .lost: return "Off script — click a phrase to resume"
        case .idle: return "Ready"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(label).font(.system(size: 11)).foregroundStyle(StudioTheme.secondary).lineLimit(1)
            Spacer()
        }
    }
}

private struct MarginTakesFooter: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let take = model.displayedTake {
                HStack(spacing: 6) {
                    Image(systemName: take.status == .complete ? "film" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(take.status == .complete ? StudioTheme.secondary : Color.orange)
                    Text(take.fileName).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text("\(formatDuration(take.duration)) · \(statusText(take))")
                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(StudioTheme.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Button { PlayerWindows.open(take.fileURL) } label: { Label("Play", systemImage: "play.fill").lineLimit(1) }
                        .disabled(model.takes.state.isBusy || !model.recordings.exists(take))
                    Button { NSWorkspace.shared.activateFileViewerSelecting([take.fileURL]) } label: { Image(systemName: "folder") }
                        .help("Reveal in Finder").disabled(!model.recordings.exists(take))
                    Button { model.recordAgainFromStart() } label: { Label("Retake", systemImage: "arrow.counterclockwise").lineLimit(1) }
                        .disabled(model.takes.state.isBusy || !model.isReadyToRecord)
                        .help("Record again from start")
                    Spacer(minLength: 4)
                    Button("Recordings…") { model.openRecordings() }
                        .fixedSize().disabled(model.takes.state.isBusy).help("Browse recordings (⇧⌘L)")
                }.buttonStyle(StudioButtonStyle())
            } else {
                HStack(spacing: 8) {
                    Button { model.chooseOutputFolder() } label: {
                        Label("Save to \(model.outputFolder.lastPathComponent)", systemImage: "folder").lineLimit(1).truncationMode(.middle)
                    }
                    .disabled(model.takes.state.isBusy).help(model.outputFolder.path)
                    Spacer(minLength: 4)
                    Button("Recordings…") { model.openRecordings() }
                        .fixedSize().disabled(model.takes.state.isBusy).help("Browse recordings (⇧⌘L)")
                }.buttonStyle(StudioButtonStyle())
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(StudioTheme.margin)
    }
}
