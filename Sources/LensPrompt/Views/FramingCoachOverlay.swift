import SwiftUI
import LensPromptCore

/// Single actionable framing coaching pill using `FramingCoachState.guidance`.
/// Green + checkmark only when `state.aligned == true`; neutral when undetected.
struct FramingCoachOverlay: View {
    let monitor: FramingMonitor
    var pillAlignment: Alignment = .top

    private var state: FramingCoachState { monitor.state }
    private var hasFace: Bool { state.cue != .missing }
    private var accentColor: Color { state.aligned ? StudioTheme.liveGreen : (hasFace ? .orange : Color.white.opacity(0.62)) }

    private var iconName: String {
        switch state.cue {
        case .aligned: return "checkmark.circle.fill"
        case .missing: return "person.crop.circle"
        case .moveLeft, .shouldersLeft, .faceLeft: return "arrow.left.circle.fill"
        case .moveRight, .shouldersRight, .faceRight: return "arrow.right.circle.fill"
        case .showShoulders: return "person.2.crop.square.stack"
        case .levelShoulders, .levelHead: return "level"
        case .faceCamera: return "eye"
        }
    }

    var body: some View {
        if monitor.isEnabled {
            ZStack(alignment: pillAlignment) {
                RoundedRectangle(cornerRadius: 10).strokeBorder(StudioTheme.liveGreen.opacity(state.aligned ? 0.7 : 0), lineWidth: 1.5).padding(3)
                HStack(spacing: 6) {
                    Image(systemName: iconName).font(.system(size: 12, weight: .semibold)).foregroundStyle(accentColor)
                    Text(state.guidance).font(.system(size: 11, weight: .medium)).foregroundStyle(hasFace ? Color.white : Color.white.opacity(0.7))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(StudioTheme.panelSurface.opacity(0.88), in: Capsule())
                .overlay(Capsule().strokeBorder(accentColor.opacity(hasFace ? 0.65 : 0.35), lineWidth: 1))
                .padding(10)
                .accessibilityElement(children: .combine).accessibilityLabel(state.guidance)
            }
            .animation(.easeOut(duration: 0.16), value: state.cue)
            .allowsHitTesting(false)
        }
    }
}
