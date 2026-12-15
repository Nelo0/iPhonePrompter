import AppKit
import SwiftUI
import LensPromptCore

struct PromptTextRepresentable: NSViewRepresentable {
    let model: AppModel
    let onAttach: (PromptTextView) -> Void
    func makeNSView(context: Context) -> PromptTextView {
        let v = PromptTextView(frame: .zero); v.model = model; onAttach(v); return v
    }
    func updateNSView(_ nsView: PromptTextView, context: Context) {
        onAttach(nsView); nsView.needsDisplay = true
    }
}

struct PromptCameraBackdrop: View {
    @Bindable var model: AppModel
    var body: some View {
        GeometryReader { geo in
            let videoW = min(geo.size.width, max(120, CGFloat(model.settings.style.cameraPreviewWidth ?? Double(geo.size.width))))
            ZStack {
                Color.black
                if !model.captureDisabled { CameraPreview(session: model.capture.session, mirrored: model.settings.previewMirrored) }
                if model.settings.showFramingGuides && model.cameraHealth.isLive && !model.takes.state.isRecording {
                    FramingGuides(aspect: model.videoAspect)
                }
            }
            .frame(width: videoW, height: geo.size.height).clipped()
            .frame(width: geo.size.width, height: geo.size.height)
        }.allowsHitTesting(false)
    }
}

struct PromptPanelContent: View {
    @Bindable var model: AppModel
    var onAttachTextView: (PromptTextView) -> Void = { _ in }
    @State private var hovering = false
    @State private var showAppearance = false

    private var chromeAtTop: Bool { model.settings.effectiveActiveEdge == .bottom }
    private var showCamera: Bool { model.settings.showCameraInPrompt && (model.settings.promptVisible || model.placementMode) }

    var body: some View {
        ZStack {
            if showCamera { PromptCameraBackdrop(model: model) }
            PromptTextRepresentable(model: model, onAttach: onAttachTextView)

            if showCamera && model.settings.showFramingCoach && model.cameraHealth.isLive
                && !model.takes.state.isRecording && !model.readingMode && !model.placementMode {
                GeometryReader { geo in
                    let videoW = min(geo.size.width, max(120, CGFloat(model.settings.style.cameraPreviewWidth ?? Double(geo.size.width))))
                    FramingCoachOverlay(monitor: model.framing, pillAlignment: chromeAtTop ? .top : .bottom)
                        .frame(width: videoW, height: geo.size.height)
                        .frame(width: geo.size.width, height: geo.size.height)
                }.allowsHitTesting(false)
            }

            if model.placementMode { PlacementGuidesOverlay(model: model, showCamera: showCamera) }

            VStack(spacing: 0) {
                if !chromeAtTop { Spacer(minLength: 0) }
                if model.placementMode {
                    PlacementControlBar(model: model).padding(6)
                } else {
                    HStack(spacing: 6) {
                        if model.readingMode {
                            if hovering {
                                Button("Show controls") { model.readingMode = false }
                                    .buttonStyle(.bordered).controlSize(.mini).help("Show prompt controls (⇧⌘E or Esc)")
                            }
                        } else if hovering || showAppearance {
                            PromptToolbar(model: model, showAppearance: $showAppearance)
                        }
                        Spacer(minLength: 0)
                        if showCamera && !model.cameraHealth.isLive && !model.takes.state.isRecording && !model.readingMode && hovering {
                            CameraStatusPill(health: model.cameraHealth)
                        }
                        RecordingBadge(model: model)
                    }.padding(6)
                }
                if chromeAtTop { Spacer(minLength: 0) }
            }
            if !model.placementMode {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.clear).ignoresSafeArea()
        .onHover { hovering = $0 }
        .onChange(of: model.readingMode) { _, reading in if reading { showAppearance = false } }
        .preferredColorScheme(.dark)
    }
}

private struct PlacementGuidesOverlay: View {
    let model: AppModel, showCamera: Bool
    var body: some View {
        ZStack {
            GeometryReader { geo in
                let capW = min(geo.size.width, max(120, CGFloat(model.settings.style.captionWidth ?? Double(geo.size.width))))
                let vidW = min(geo.size.width, max(120, CGFloat(model.settings.style.cameraPreviewWidth ?? Double(geo.size.width))))
                ZStack {
                    if showCamera && abs(vidW - geo.size.width) > 2 {
                        Rectangle().strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .foregroundStyle(.green.opacity(0.8)).frame(width: vidW, height: geo.size.height)
                    }
                    if abs(capW - geo.size.width) > 2 {
                        Rectangle().strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .foregroundStyle(.cyan.opacity(0.85)).frame(width: capW, height: geo.size.height)
                    }
                }.frame(width: geo.size.width, height: geo.size.height)
            }.allowsHitTesting(false)
            RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .foregroundStyle(.orange).allowsHitTesting(false)
            if !model.settings.layoutLocked { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
        }
    }
}

/// Compact native placement bar positioned outside the phone rectangle on the prompt's far edge.
struct PlacementControlBar: View {
    @Bindable var model: AppModel
    private var locked: Bool { model.settings.layoutLocked }

    var body: some View {
        HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    positionPicker
                    lensMenu
                    moreMenu
                    lockButton
                }
                HStack(spacing: 6) {
                    lensMenu
                    moreMenu
                    lockButton
                }
                moreMenu
            }
            Spacer(minLength: 4)
            Button("Done") { model.placementMode = false }
                .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small).fixedSize()
                .help("Finish phone alignment (Esc)").accessibilityIdentifier("prompt-done-resizing")
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(StudioTheme.panelSurface.opacity(0.95), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.5)))
    }

    private var positionPicker: some View {
        Picker("Text position", selection: Binding(get: { model.settings.arrangement }, set: { model.setArrangement($0) })) {
            Text("Above").tag(PhoneArrangement.phoneBelowText)
            Text("Below").tag(PhoneArrangement.phoneAboveText)
            Text("Free").tag(PhoneArrangement.free)
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 168).disabled(locked)
    }

    private var lensMenu: some View {
        Menu {
            Text("Camera corner (Continuity Camera chooses the lens)")
            Divider()
            cornerButton("Top left", .left, false); cornerButton("Top right", .right, false)
            cornerButton("Bottom left", .left, true); cornerButton("Bottom right", .right, true)
            Divider()
            Button("Rotate 180°") { model.rotatePhone180() }
            Button("Flip sides") { model.flipPhoneSides() }
        } label: { Label("Lens", systemImage: "camera.aperture") }
            .menuStyle(.borderlessButton).fixedSize().disabled(locked)
    }

    private var moreMenu: some View {
        Menu {
            Button("Draw outline…") { model.panels?.beginDrawingOutline() }.disabled(locked)
            Button("Reset phone size") { model.resetGuideToEstimate() }.disabled(locked)
            Divider()
            Toggle("Keep outline visible", isOn: $model.settings.guideVisible)
            Toggle("Lock layout", isOn: $model.settings.layoutLocked)
        } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
    }

    private var lockButton: some View {
        Button { model.settings.layoutLocked.toggle() } label: {
            Image(systemName: locked ? "lock.fill" : "lock.open").foregroundStyle(locked ? .orange : StudioTheme.secondary)
        }.buttonStyle(.borderless).help(locked ? "Unlock layout" : "Lock layout")
    }

    private func cornerButton(_ title: String, _ side: ClusterSide, _ atBottom: Bool) -> some View {
        Button { model.setPhoneCorner(side: side, atBottom: atBottom) } label: {
            if model.settings.clusterSide == side && model.settings.clusterAtBottom == atBottom { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}

struct PromptToolbar: View {
    @Bindable var model: AppModel
    @Binding var showAppearance: Bool
    @Environment(\.openWindow) private var openWindow

    private var statusColor: Color {
        guard model.promptRunning else { return .gray }
        if model.promptMode != .speech { return .blue }
        switch model.speech.trackingStatus {
        case .following: return StudioTheme.liveGreen; case .listening: return .teal
        case .uncertain: return StudioTheme.amber; case .lost: return StudioTheme.recordRed; case .idle: return .gray
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if model.settings.layoutLocked {
                Image(systemName: "lock.fill").foregroundStyle(StudioTheme.secondary.opacity(0.7))
                    .help("Layout locked (unlock in Align phone)")
            } else {
                Image(systemName: "line.3.horizontal").foregroundStyle(StudioTheme.secondary)
                    .contentShape(Rectangle()).gesture(WindowDragGesture()).help("Drag to move prompt")
            }
            if model.promptMode == .manual {
                Button { model.previousLine() } label: { Image(systemName: "chevron.up") }.help("Previous line (↑)")
                Button { model.nextLine() } label: { Image(systemName: "chevron.down") }.help("Next line (↓)")
            } else {
                Button { model.toggleTracking() } label: { Image(systemName: model.promptRunning ? "pause.fill" : "play.fill") }
                    .help(model.promptRunning ? "Pause prompt (Space)" : "Start prompt (Space)")
            }
            Button { model.resetToStart() } label: { Image(systemName: "backward.end") }.help("Back to script start")
            Button { showAppearance.toggle() } label: {
                Text("Aa").font(.system(size: 11, weight: .semibold)).foregroundStyle(showAppearance ? StudioTheme.accent : StudioTheme.text)
            }
            .help("Prompt appearance")
            .popover(isPresented: $showAppearance, arrowEdge: model.settings.effectiveActiveEdge == .bottom ? .bottom : .top) {
                PromptAppearanceControls(model: model, compact: true).padding(12).frame(width: 260).preferredColorScheme(.dark)
            }
            if model.promptMode == .fixedSpeed {
                Text("\(Int(model.scrollPointsPerSecond)) pt/s").font(.system(size: 10, design: .monospaced)).foregroundStyle(StudioTheme.secondary)
            }
            Menu {
                ForEach(PromptMode.allCases, id: \.self) { mode in
                    Button { model.setPromptMode(mode) } label: {
                        if mode == model.promptMode { Label(mode.label, systemImage: "checkmark") } else { Text(mode.label) }
                    }
                }
                if model.promptMode == .fixedSpeed {
                    Divider()
                    Button("Scroll slower (−)") { model.adjustSpeed(-10) }
                    Button("Scroll faster (+)") { model.adjustSpeed(10) }
                }
                Divider()
                Button("Align phone…") { model.placementMode = true }
                Button("Hide prompt controls") { model.readingMode = true }
                Button("Hide prompt") { model.settings.promptVisible = false }
                Divider()
                Button("Return to Studio") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 20)
            Circle().fill(statusColor).frame(width: 6, height: 6)
        }
        .font(.system(size: 12)).buttonStyle(.borderless).foregroundStyle(StudioTheme.text)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(StudioTheme.panelSurface.opacity(0.95), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.15)))
    }
}

struct CameraStatusPill: View {
    let health: CameraHealth
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Color.orange).frame(width: 6, height: 6)
            Text(health.label).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(.black.opacity(0.6), in: Capsule()).allowsHitTesting(false)
    }
}

struct RecordingBadge: View {
    @Bindable var model: AppModel
    var body: some View {
        switch model.takes.state {
        case .recording(let start):
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                HStack(spacing: 5) {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text("REC \(formatDuration(ctx.date.timeIntervalSince(start)))").font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(.red.opacity(0.75), in: Capsule())
            }.accessibilityLabel("Recording")
        case .stopping:
            HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Saving…").font(.system(size: 11, weight: .medium)) }
                .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.7), in: Capsule())
        case .countdown(let n):
            Text("\(n)").font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 4).background(.orange.opacity(0.85), in: Capsule())
        default: EmptyView()
        }
    }
}

func formatDuration(_ s: Double) -> String {
    let t = max(0, Int(s))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
