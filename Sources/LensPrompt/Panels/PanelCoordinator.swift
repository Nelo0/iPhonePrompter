import AppKit
import SwiftUI
import LensPromptCore

final class GuideWindow: NSWindow { override var canBecomeKey: Bool { false } }
final class PromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private enum Screens {
    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
    static func descriptor(_ screen: NSScreen) -> ScreenDescriptor {
        var id = screen.localizedName
        if let did = displayID(screen), let uuid = CGDisplayCreateUUIDFromDisplayID(did)?.takeRetainedValue() {
            id = CFUUIDCreateString(nil, uuid) as String
        }
        return ScreenDescriptor(id: id, name: screen.localizedName, frame: screen.frame,
                                visibleFrame: screen.visibleFrame, scale: Double(screen.backingScaleFactor))
    }
    static var all: [ScreenDescriptor] { NSScreen.screens.map(descriptor) }
    static func physicalWidthMM(_ screen: NSScreen) -> CGFloat? {
        guard let did = displayID(screen) else { return nil }
        let size = CGDisplayScreenSize(did)
        return size.width > 0 ? size.width : nil
    }
}

/// Owns the floating prompt panel and phone placement guide, their geometry,
/// persistence, display changes and presets.
@MainActor
final class PanelCoordinator: NSObject, NSWindowDelegate {
    unowned let model: AppModel
    let promptPanel: PromptPanel
    let guideWindow: NSWindow
    let guideView = PhoneGuideView()
    weak var promptTextView: PromptTextView?
    private var restoring = false
    private var drawingWindows: [NSWindow] = []
    var isDrawingOutline: Bool { !drawingWindows.isEmpty }
    private var screenObserver: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
        promptPanel = PromptPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 280),
                                  styleMask: [.titled, .resizable, .fullSizeContentView, .utilityWindow],
                                  backing: .buffered, defer: false)
        guideWindow = GuideWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 250),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()

        let p = promptPanel
        p.title = "Teleprompter"; p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true; p.level = .floating; p.hidesOnDeactivate = false; p.becomesKeyOnlyIfNeeded = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.isOpaque = false; p.backgroundColor = .clear
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.minSize = NSSize(width: 220, height: 70)
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach { p.standardWindowButton($0)?.isHidden = true }
        p.contentView = NSHostingView(rootView: PromptPanelContent(model: model, onAttachTextView: { [weak self] view in
            self?.promptTextView = view
        }))
        p.delegate = self; p.setAccessibilityLabel("Teleprompter")

        let g = guideWindow
        g.title = "Phone placement"; g.isOpaque = false; g.backgroundColor = .clear
        g.hasShadow = false; g.level = .floating; g.isReleasedWhenClosed = false
        g.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        guideView.model = model
        guideView.onGeometryCommitted = { [weak self] in self?.guideGeometryCommitted() }
        g.contentView = guideView; g.delegate = self

        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restoreFrames() }
        }
    }

    deinit { if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) } }
    func wakePromptDisplay() { promptTextView?.wakeDisplayLink() }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard (notification.object as? NSWindow) === promptPanel else { return }
        if promptPanel.occlusionState.contains(.visible) { wakePromptDisplay() }
    }
    private var mainScreen: NSScreen { NSScreen.main ?? NSScreen.screens[0] }

    func restoreFrames() {
        restoring = true; defer { restoring = false }
        let screens = Screens.all, mainIndex = screens.firstIndex(of: Screens.descriptor(mainScreen)) ?? 0
        if let saved = model.settings.phoneFrame, let (rect, _) = LayoutGeometry.resolve(saved, screens: screens, fallbackIndex: mainIndex) {
            guideWindow.setFrame(rect, display: true)
        } else {
            let size = LayoutGeometry.initialPhoneSize(screenWidthPoints: mainScreen.frame.width, screenWidthMM: Screens.physicalWidthMM(mainScreen))
            let vf = mainScreen.visibleFrame
            let rect = NSRect(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.32, width: size.width, height: size.height)
            guideWindow.setFrame(LayoutGeometry.clamp(rect, into: vf), display: true)
        }
        if let saved = model.settings.promptFrame, let (rect, _) = LayoutGeometry.resolve(saved, screens: screens, fallbackIndex: mainIndex) {
            promptPanel.setFrame(rect, display: true)
        } else {
            promptPanel.setContentSize(NSSize(width: 560, height: 280))
            snapPromptToLens(force: true)
        }
        refresh()
        let needsSave = model.settings.phoneFrame == nil || model.settings.promptFrame == nil
        restoring = false
        if needsSave { saveGuideFrame(); savePromptFrame() }
    }

    private func guideGeometryCommitted() {
        saveGuideFrame()
        if !model.settings.layoutLocked && model.settings.arrangement != .free { snapPromptToLens() }
    }

    func snapPromptToLens(force: Bool = false) {
        let arrangement = model.settings.arrangement == .free && force ? .phoneBelowText : model.settings.arrangement
        guard arrangement != .free else { return }
        let screen = guideWindow.screen ?? mainScreen
        let r = LayoutGeometry.promptFrame(current: promptPanel.frame, phone: guideWindow.frame, lensOffset: model.settings.lensOffset,
                                           arrangement: arrangement, gap: 4, bounds: screen.visibleFrame)
        promptPanel.setFrame(r, display: true, animate: !force)
        savePromptFrame(); wakePromptDisplay()
    }

    func move(to screen: NSScreen) {
        let vf = screen.visibleFrame
        var g = guideWindow.frame; g.origin = NSPoint(x: vf.midX - g.width / 2, y: vf.minY + vf.height * 0.32)
        guideWindow.setFrame(LayoutGeometry.clamp(g, into: vf), display: true); saveGuideFrame()
        if model.settings.arrangement == .free {
            var p = promptPanel.frame; p.origin = NSPoint(x: vf.midX - p.width / 2, y: g.maxY + 4)
            promptPanel.setFrame(LayoutGeometry.clamp(p, into: vf), display: true); savePromptFrame()
        } else { snapPromptToLens() }
    }

    func resizePrompt(width: CGFloat? = nil, height: CGFloat? = nil) {
        let f = promptPanel.frame
        let size = NSSize(width: max(promptPanel.minSize.width, width ?? f.width), height: max(promptPanel.minSize.height, height ?? f.height))
        let screen = promptPanel.screen ?? mainScreen
        promptPanel.setFrame(LayoutGeometry.resized(f, to: size, keeping: model.settings.effectiveActiveEdge, bounds: screen.visibleFrame), display: true)
        savePromptFrame(); wakePromptDisplay()
    }

    var effectiveCaptionWidth: Double { model.settings.style.captionWidth ?? Double(promptPanel.frame.width.rounded()) }
    var effectiveCameraPreviewWidth: Double { model.settings.style.cameraPreviewWidth ?? Double(promptPanel.frame.width.rounded()) }

    func setCaptionWidth(_ width: Double) {
        let maxW = max(240, Double((promptPanel.screen ?? mainScreen).visibleFrame.width))
        let clamped = min(maxW, max(160, width.rounded())), currentW = Double(promptPanel.frame.width.rounded())
        if model.settings.showCameraInPrompt && model.settings.style.cameraPreviewWidth == nil { model.settings.style.cameraPreviewWidth = currentW }
        model.settings.style.captionWidth = clamped
        let videoW = model.settings.showCameraInPrompt ? (model.settings.style.cameraPreviewWidth ?? currentW) : clamped
        resizePrompt(width: CGFloat(max(clamped, videoW)))
    }

    func setCameraPreviewWidth(_ width: Double) {
        let vf = (promptPanel.screen ?? mainScreen).visibleFrame, aspect = max(0.5, Double(model.videoAspect))
        let clamped = min(max(240, min(Double(vf.width), Double(vf.height) * aspect)), max(160, width.rounded()))
        let currentW = Double(promptPanel.frame.width.rounded())
        if model.settings.style.captionWidth == nil { model.settings.style.captionWidth = currentW }
        model.settings.style.cameraPreviewWidth = clamped
        resizePrompt(width: CGFloat(max(clamped, model.settings.style.captionWidth ?? currentW)), height: CGFloat(max(180, (clamped / aspect).rounded())))
    }

    func matchCaptionAndVideoWidths() {
        model.settings.style.captionWidth = nil; model.settings.style.cameraPreviewWidth = nil; wakePromptDisplay()
    }

    func resizeGuide(width: CGFloat? = nil, height: CGFloat? = nil) {
        let f = guideWindow.frame
        let size = NSSize(width: max(160, width ?? f.width), height: max(70, height ?? f.height))
        guideWindow.setFrame(LayoutGeometry.resized(f, to: size, keeping: .center, bounds: (guideWindow.screen ?? mainScreen).visibleFrame), display: true)
        saveGuideFrame(); guideView.needsDisplay = true
        if model.settings.arrangement != .free { snapPromptToLens() }
    }

    func resetGuideToEstimate() {
        let screen = guideWindow.screen ?? mainScreen
        let size = LayoutGeometry.initialPhoneSize(screenWidthPoints: screen.frame.width, screenWidthMM: Screens.physicalWidthMM(screen))
        resizeGuide(width: size.width, height: size.height)
    }

    func beginDrawingOutline() {
        guard !isDrawingOutline, !model.settings.layoutLocked else { return }
        for screen in NSScreen.screens {
            let w = KeyableOverlayWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.level = .screenSaver; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let v = OutlineDrawingView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.onFinish = { [weak self] rect in self?.finishDrawingOutline(rect) }
            w.contentView = v; w.setFrame(screen.frame, display: true); w.orderFrontRegardless()
            drawingWindows.append(w)
        }
        NSApp.activate()
        if let first = drawingWindows.first(where: { $0.screen == (guideWindow.screen ?? mainScreen) }) ?? drawingWindows.first {
            first.makeKeyAndOrderFront(nil); first.makeFirstResponder(first.contentView)
        }
    }

    func finishDrawingOutline(_ rect: NSRect?) {
        drawingWindows.forEach { $0.orderOut(nil) }; drawingWindows = []
        guard let rect else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(rect) } ?? mainScreen
        guideWindow.setFrame(LayoutGeometry.clamp(rect, into: screen.frame, minSize: NSSize(width: 160, height: 70)), display: true)
        saveGuideFrame(); guideView.needsDisplay = true; model.placementMode = true
        if model.settings.arrangement != .free { snapPromptToLens() }
    }

    private func descriptor(for window: NSWindow) -> ScreenDescriptor { Screens.descriptor(window.screen ?? mainScreen) }
    func savePromptFrame() { guard !restoring else { return }; model.settings.promptFrame = SavedFrame(rect: promptPanel.frame, on: descriptor(for: promptPanel)) }
    func saveGuideFrame() { guard !restoring else { return }; model.settings.phoneFrame = SavedFrame(rect: guideWindow.frame, on: descriptor(for: guideWindow)) }

    func makePreset(name: String) -> LayoutPreset {
        let d = descriptor(for: guideWindow)
        return LayoutPreset(name: name, screenID: d.id, screenName: d.name,
                            phoneFrame: SavedFrame(rect: guideWindow.frame, on: d), lensOffset: model.settings.lensOffset,
                            clusterSide: model.settings.clusterSide, promptFrame: SavedFrame(rect: promptPanel.frame, on: descriptor(for: promptPanel)),
                            arrangement: model.settings.arrangement, style: model.settings.style,
                            guideOpacity: model.settings.guideOpacity, locked: model.settings.layoutLocked,
                            clusterAtBottom: model.settings.clusterAtBottom)
    }

    func refresh() {
        let s = model.settings, placing = model.placementMode
        if s.promptVisible || placing {
            if !promptPanel.isVisible { promptPanel.orderFrontRegardless() }
            wakePromptDisplay()
        } else {
            if promptPanel.isVisible { promptPanel.orderOut(nil) }
            promptTextView?.pauseDisplayLink()
        }
        promptPanel.isMovable = !s.layoutLocked
        if s.layoutLocked { promptPanel.styleMask.remove(.resizable) } else { promptPanel.styleMask.insert(.resizable) }

        if placing || s.guideVisible {
            if !guideWindow.isVisible { guideWindow.orderFrontRegardless() }
            guideWindow.alphaValue = placing ? 1 : CGFloat(max(0.05, s.guideOpacity) * 0.6)
        } else if guideWindow.isVisible { guideWindow.orderOut(nil) }
        guideWindow.ignoresMouseEvents = !placing
        guideView.refresh(); guideWindow.invalidateCursorRects(for: guideView)
        if promptPanel.isVisible { promptPanel.order(.above, relativeTo: guideWindow.windowNumber) }
    }

    func windowDidMove(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if w === promptPanel { savePromptFrame() } else if w === guideWindow, !guideView.isDragging { saveGuideFrame() }
    }

    func windowDidResize(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if w === promptPanel {
            let panelW = Double(promptPanel.frame.width.rounded())
            if let cw = model.settings.style.captionWidth, cw > panelW + 1 { model.settings.style.captionWidth = max(160, panelW) }
            if let vw = model.settings.style.cameraPreviewWidth, vw > panelW + 1 { model.settings.style.cameraPreviewWidth = max(160, panelW) }
            savePromptFrame(); wakePromptDisplay()
        } else if w === guideWindow {
            guideView.needsDisplay = true
            if !guideView.isDragging { saveGuideFrame() }
        }
    }
}
