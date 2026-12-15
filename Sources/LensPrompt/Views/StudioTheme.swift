import SwiftUI
import AppKit

enum StudioTheme {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    static let paper = adaptive(
        light: NSColor(srgbRed: 0.988, green: 0.984, blue: 0.973, alpha: 1),
        dark: NSColor(srgbRed: 0.067, green: 0.075, blue: 0.094, alpha: 1)
    )
    static let bar = adaptive(
        light: NSColor(srgbRed: 0.965, green: 0.961, blue: 0.949, alpha: 1),
        dark: NSColor(srgbRed: 0.090, green: 0.098, blue: 0.125, alpha: 1)
    )
    static let margin = adaptive(
        light: NSColor(srgbRed: 0.945, green: 0.945, blue: 0.937, alpha: 1),
        dark: NSColor(srgbRed: 0.078, green: 0.086, blue: 0.110, alpha: 1)
    )
    static let raised = adaptive(
        light: NSColor(srgbRed: 0.914, green: 0.910, blue: 0.894, alpha: 1),
        dark: NSColor(srgbRed: 0.133, green: 0.145, blue: 0.176, alpha: 1)
    )
    static let border = adaptive(
        light: NSColor(srgbRed: 0.871, green: 0.867, blue: 0.851, alpha: 1),
        dark: NSColor(white: 1.0, alpha: 0.095)
    )
    static let text = adaptive(
        light: NSColor(srgbRed: 0.141, green: 0.145, blue: 0.157, alpha: 1),
        dark: NSColor(srgbRed: 0.953, green: 0.957, blue: 0.969, alpha: 1)
    )
    static let secondary = adaptive(
        light: NSColor(srgbRed: 0.141, green: 0.145, blue: 0.157, alpha: 0.60),
        dark: NSColor(white: 1.0, alpha: 0.62)
    )
    static let accent = adaptive(
        light: NSColor(srgbRed: 0.125, green: 0.294, blue: 0.600, alpha: 1),
        dark: NSColor(srgbRed: 0.431, green: 0.631, blue: 1.0, alpha: 1)
    )
    static let accentSoft = adaptive(
        light: NSColor(srgbRed: 0.863, green: 0.910, blue: 1.0, alpha: 1),
        dark: NSColor(srgbRed: 0.431, green: 0.631, blue: 1.0, alpha: 0.18)
    )
    static let recordRed = Color(red: 0.898, green: 0.243, blue: 0.216)
    static let liveGreen = Color(red: 0.204, green: 0.780, blue: 0.482)
    static let successText = adaptive(
        light: NSColor(srgbRed: 0.090, green: 0.480, blue: 0.282, alpha: 1),
        dark: NSColor(srgbRed: 0.275, green: 0.859, blue: 0.600, alpha: 1)
    )
    static let warning = adaptive(
        light: NSColor(srgbRed: 0.720, green: 0.420, blue: 0.040, alpha: 1),
        dark: NSColor(srgbRed: 1.0, green: 0.680, blue: 0.260, alpha: 1)
    )
    static let amber = Color(red: 0.922, green: 0.741, blue: 0.333)
    /// Explicit obsidian glass surface for the floating Eyeline teleprompter & video overlays.
    static let panelSurface = Color(red: 0.067, green: 0.075, blue: 0.098)
}

struct StudioButtonStyle: ButtonStyle {
    var prominent = false, destructive = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let danger = destructive || configuration.role == .destructive
        let isLight = colorScheme == .light
        let bg: Color = {
            if prominent {
                return (danger ? StudioTheme.recordRed : StudioTheme.accent).opacity(configuration.isPressed ? 0.82 : 1)
            }
            if isLight {
                return configuration.isPressed ? StudioTheme.border : hovering ? StudioTheme.raised : Color.white.opacity(0.82)
            }
            return Color.white.opacity(configuration.isPressed ? 0.14 : hovering ? 0.10 : 0.05)
        }()
        return configuration.label
            .font(.system(size: 12, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent ? Color.white : danger ? StudioTheme.recordRed : StudioTheme.text)
            .padding(.horizontal, prominent ? 14 : 11).padding(.vertical, 6)
            .background(bg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(prominent ? Color.clear : StudioTheme.border))
            .opacity(!enabled ? 0.45 : 1)
            .onHover { hovering = $0 }
    }
}

struct StudioWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.appearance = NSAppearance(named: .darkAqua)
            window?.titlebarAppearsTransparent = true; window?.titleVisibility = .hidden
            window?.backgroundColor = NSColor(srgbRed: 0.067, green: 0.075, blue: 0.094, alpha: 1)
            DispatchQueue.main.async { [weak self] in
                guard let root = self?.window?.contentView else { return }
                func style(_ v: NSView) {
                    if let s = v as? NSScrollView { s.scrollerStyle = .overlay; s.autohidesScrollers = true }
                    v.subviews.forEach(style)
                }
                style(root)
            }
        }
    }
}
