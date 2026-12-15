import SwiftUI
import AppKit
import LensPromptCore

enum StudioSettingsTab: String, CaseIterable, Identifiable {
    case prompt = "Prompt", recording = "Recording"
    var id: String { rawValue }
}

/// Shared prompt appearance controls reused in both the floating panel's `Aa` popover and Settings.
struct PromptAppearanceControls: View {
    @Bindable var model: AppModel
    var compact = false
    @State private var showIndependentWidths = false

    private var hasIndependentWidths: Bool { model.settings.style.captionWidth != nil || model.settings.style.cameraPreviewWidth != nil }
    private var captionWidth: Binding<Double> {
        Binding(get: { model.panels?.effectiveCaptionWidth ?? model.settings.style.captionWidth ?? Double(model.settings.promptFrame?.width ?? 560) },
                set: { model.setCaptionWidth($0) })
    }
    private var cameraWidth: Binding<Double> {
        Binding(get: { model.panels?.effectiveCameraPreviewWidth ?? model.settings.style.cameraPreviewWidth ?? Double(model.settings.promptFrame?.width ?? 560) },
                set: { model.setCameraPreviewWidth($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack {
                Text("Background").foregroundStyle(StudioTheme.secondary)
                Spacer()
                Picker("Background", selection: $model.settings.showCameraInPrompt) {
                    Text("Solid").tag(false); Text("Camera").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 140)
            }
            sliderRow("Text size", $model.settings.style.fontSize, 14...96, "%.0f pt")
            if model.settings.showCameraInPrompt {
                sliderRow("Dimming", $model.settings.style.cameraOverlayOpacity, 0...0.9, "%.0f%%", scale: 100)
            } else {
                sliderRow("Opacity", $model.settings.style.backgroundOpacity, 0.2...1, "%.0f%%", scale: 100)
            }
            if !compact {
                sliderRow("Line spacing", $model.settings.style.lineSpacing, 0...40, "%.0f pt")
                sliderRow("Line emphasis", $model.settings.style.activeLineEmphasis, 0...1, "%.0f%%", scale: 100)
                sliderRow("Edge margin", $model.settings.style.edgeInset, 0...120, "%.0f pt")
                if model.settings.effectiveActiveEdge == .bottom {
                    Stepper("Upcoming lines below: \(model.settings.style.upcomingLinesBelow)", value: $model.settings.style.upcomingLinesBelow, in: 0...3)
                }
            }
            DisclosureGroup("Independent widths", isExpanded: $showIndependentWidths) {
                VStack(alignment: .leading, spacing: 8) {
                    sliderRow("Text width", captionWidth, 180...1200, "%.0f pt", step: 10).disabled(model.settings.layoutLocked)
                    if model.settings.showCameraInPrompt {
                        sliderRow("Camera width", cameraWidth, 180...1200, "%.0f pt", step: 10).disabled(model.settings.layoutLocked)
                        Text("Camera width also scales panel height to match video aspect.").font(.caption2).foregroundStyle(StudioTheme.secondary)
                    }
                    if hasIndependentWidths {
                        Button("Fit to panel") { model.matchCaptionAndVideoWidths() }
                            .buttonStyle(.borderless).foregroundStyle(StudioTheme.accent).font(.system(size: 11, weight: .medium))
                            .disabled(model.settings.layoutLocked)
                    }
                }.padding(.top, 6)
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(StudioTheme.text).onAppear { showIndependentWidths = hasIndependentWidths }
        }.font(.system(size: 12))
    }

    private func sliderRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ fmt: String, step: Double? = nil, scale: Double = 1) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(StudioTheme.secondary).frame(width: compact ? 82 : 100, alignment: .leading)
            if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
            Text(String(format: fmt, value.wrappedValue * scale)).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(StudioTheme.secondary).frame(width: 44, alignment: .trailing)
        }
    }
}

struct StudioSettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var presetName = ""
    @State private var showAdvanced = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.vertical, 16)

            Picker("Settings", selection: $model.studioSettingsTab) {
                ForEach(StudioSettingsTab.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20).padding(.bottom, 14)

            Divider().overlay(StudioTheme.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.studioSettingsTab == .prompt { promptTab } else { recordingTab }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 520, height: 540).background(StudioTheme.paper).foregroundStyle(StudioTheme.text)
        .tint(StudioTheme.accent).controlSize(.small).buttonStyle(StudioButtonStyle()).preferredColorScheme(.dark)
    }

    @ViewBuilder private var promptTab: some View {
        card("Appearance") { PromptAppearanceControls(model: model, compact: false) }
        card("Reading line & placement") {
            if model.settings.arrangement == .free {
                HStack {
                    Text("Active line edge").foregroundStyle(StudioTheme.secondary)
                    Spacer()
                    Picker("Active line edge", selection: $model.settings.style.activeEdge) {
                        Text("Top").tag(ActiveLineEdge.top); Text("Center").tag(ActiveLineEdge.center); Text("Bottom").tag(ActiveLineEdge.bottom)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                }
            } else {
                HStack {
                    Text("Anchored at the \(model.settings.effectiveActiveEdge.rawValue) edge next to the iPhone lens.")
                        .font(.caption).foregroundStyle(StudioTheme.secondary)
                    Spacer()
                    Button("Align phone…") { dismiss(); model.placementMode = true }
                }
            }
            HStack {
                Menu("Move to display") {
                    ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { _, s in Button(s.localizedName) { model.movePanels(to: s) } }
                }.disabled(model.settings.layoutLocked)
                Spacer()
                Toggle("Lock layout", isOn: $model.settings.layoutLocked)
            }
        }
        card("Voice following") {
            VoiceSettingsDetails(model: model, speech: model.speech)
            Text("Voice recognition runs locally on this Mac. Scripts and audio stay private.").font(.caption2).foregroundStyle(StudioTheme.secondary)
        }
        card("Saved layout presets") {
            HStack {
                TextField("Preset name", text: $presetName).textFieldStyle(.roundedBorder)
                Button("Save") {
                    let n = presetName.trimmingCharacters(in: .whitespaces)
                    model.savePreset(named: n.isEmpty ? "Layout \(model.presets.count + 1)" : n); presetName = ""
                }
            }
            ForEach(model.presets) { p in
                HStack {
                    Button(p.name) { model.applyPreset(p) }.buttonStyle(.link).disabled(model.settings.layoutLocked)
                    Text(p.screenName).font(.caption2).foregroundStyle(StudioTheme.secondary).lineLimit(1)
                    Spacer()
                    Button { model.deletePreset(p) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
        }
    }

    @ViewBuilder private var recordingTab: some View {
        card("Output folder") {
            Text(model.outputFolder.path).font(.caption.monospaced()).foregroundStyle(StudioTheme.secondary)
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button("Choose Folder…") { model.chooseOutputFolder() }.disabled(model.takes.state.isBusy)
                Button("Show in Finder") { NSWorkspace.shared.open(model.outputFolder) }
            }
        }
        card("Countdown") {
            Toggle("3-second countdown before recording", isOn: $model.settings.countdownEnabled).disabled(model.takes.state.isBusy)
        }
        card("Advanced") {
            DisclosureGroup("Audio sync offset", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Slider(value: Binding(get: { Double(model.settings.audioOffsetMs) },
                                              set: { model.settings.audioOffsetMs = Int(($0 / 10).rounded() * 10) }), in: -1000...1000)
                            .disabled(model.takes.state.isBusy)
                        Stepper("", value: $model.settings.audioOffsetMs, in: -1000...1000, step: 10).labelsHidden().disabled(model.takes.state.isBusy)
                    }
                    HStack {
                        Text("\(model.settings.audioOffsetMs > 0 ? "+" : "")\(model.settings.audioOffsetMs) ms").font(.caption.monospacedDigit())
                        Spacer()
                        Button("Reset to 0") { model.settings.audioOffsetMs = 0 }.disabled(model.takes.state.isBusy || model.settings.audioOffsetMs == 0)
                    }
                    Text("Positive values delay audio relative to video. Use a clap test: if the clap sound comes before your hands meet, increase this value.")
                        .font(.caption2).foregroundStyle(StudioTheme.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 6)
            }.onAppear { showAdvanced = model.settings.audioOffsetMs != 0 }
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold))
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.margin, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.border))
    }
}

private struct VoiceSettingsDetails: View {
    let model: AppModel
    let speech: SpeechState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(speech.availability.label).font(.caption)
                .foregroundStyle(speech.availability == .ready ? StudioTheme.secondary : StudioTheme.warning)
            if speech.availability == .needsDownload { Button("Enable English voice model") { model.downloadSpeechModel() } }
            if case .downloading(let p) = speech.availability { ProgressView(value: p) }
            if let lag = speech.latency, speech.running {
                Text(String(format: "Recognition lag ≈ %.2f s", lag)).font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.secondary)
            }
            if speech.running && model.promptRunning {
                Text(speech.lastHeardText.isEmpty ? "Listening for speech…" : "Heard: \(speech.lastHeardText)")
                    .font(.caption).foregroundStyle(StudioTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
