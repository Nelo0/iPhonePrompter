import AppKit
import LensPromptCore

/// App-scoped prompt shortcuts that respect focused controls, sheets, and player windows.
@MainActor
final class KeyboardMonitor {
    private var monitor: Any?
    private unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    private var interactiveControlHasFocus: Bool {
        guard let window = NSApp.keyWindow, window.sheetParent == nil, !PlayerWindows.contains(window) else { return true }
        guard let responder = window.firstResponder else { return false }
        if let tv = responder as? NSTextView { return tv.isEditable || tv.isFieldEditor }
        return responder is NSTextField || responder is NSControl
    }

    private func handle(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        if model.panels?.isDrawingOutline == true {
            if event.keyCode == 53 { model.panels?.finishDrawingOutline(nil); return true }
            return false
        }
        if model.showRecordings || model.showStudioSettings { return false }

        // Esc: cancel preparation/countdown -> finish placement -> reveal controls (never stops recording).
        if event.keyCode == 53 && mods.isEmpty && NSApp.modalWindow == nil {
            if case .preparing = model.takes.state { model.cancelCountdown(); return true }
            if case .countdown = model.takes.state { model.cancelCountdown(); return true }
            if model.placementMode { model.placementMode = false; return true }
            if model.readingMode { model.readingMode = false; return true }
            return false
        }

        guard !interactiveControlHasFocus else { return false }
        if model.promptMode == .fixedSpeed && (mods.isEmpty || mods == .shift) {
            let ch = event.characters ?? event.charactersIgnoringModifiers
            if ch == "+" || (mods.isEmpty && ch == "=") { model.adjustSpeed(10); return true }
            if ch == "-" || ch == "_" { model.adjustSpeed(-10); return true }
        }
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 49: guard model.promptMode != .manual else { return false }; model.toggleTracking(); return true
        case 126: model.previousLine(); return true
        case 125: model.nextLine(); return true
        case 123: model.stepWord(-1); return true
        case 124: model.stepWord(1); return true
        default: return false
        }
    }
}
