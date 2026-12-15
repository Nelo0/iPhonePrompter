import AppKit
import LensPromptCore

/// Minimal calibration overlay: phone outline, outward corner handles, camera-cluster hint,
/// and crosshair lens target with edge alignment ticks. Zero controls drawn inside the phone.
final class PhoneGuideView: NSView {
    weak var model: AppModel?
    var onGeometryCommitted: (() -> Void)?

    private enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }
    private enum Drag { case none, move(NSPoint, NSPoint), resize(Corner, NSRect, NSPoint), lens }

    private var drag: Drag = .none
    private var draggingLensOffset: CGPoint?
    private let handleSize: CGFloat = 22
    private let edgeMargin: CGFloat = 6

    var isDragging: Bool { if case .none = drag { return false }; return true }
    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func refresh() {
        if !(model?.placementMode ?? false) { drag = .none; draggingLensOffset = nil }
        needsDisplay = true
    }

    private var interactive: Bool { (model?.placementMode ?? false) && !(model?.settings.layoutLocked ?? true) }
    private var outlineRect: NSRect { bounds.insetBy(dx: edgeMargin, dy: edgeMargin) }
    private func currentLensOffset() -> CGPoint { draggingLensOffset ?? model?.settings.lensOffset ?? CGPoint(x: 0.87, y: 0.24) }
    private func lensPoint() -> NSPoint {
        let r = outlineRect, o = currentLensOffset()
        return NSPoint(x: r.minX + r.width * o.x, y: r.maxY - r.height * o.y)
    }

    private func cornerRect(_ c: Corner) -> NSRect {
        let s = handleSize
        switch c {
        case .topLeft: return NSRect(x: bounds.minX, y: bounds.maxY - s, width: s, height: s)
        case .topRight: return NSRect(x: bounds.maxX - s, y: bounds.maxY - s, width: s, height: s)
        case .bottomLeft: return NSRect(x: bounds.minX, y: bounds.minY, width: s, height: s)
        case .bottomRight: return NSRect(x: bounds.maxX - s, y: bounds.minY, width: s, height: s)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let m = model else { return }
        let placing = m.placementMode, r = outlineRect
        let body = NSBezierPath(roundedRect: r, xRadius: min(r.width, r.height) * 0.14, yRadius: min(r.width, r.height) * 0.14)
        NSColor.black.withAlphaComponent(placing ? 0.28 : 0.12).setFill(); body.fill()
        (placing ? NSColor.systemOrange : NSColor.white.withAlphaComponent(0.75)).setStroke()
        body.lineWidth = placing ? 2.5 : 1.75; body.stroke()

        // Camera cluster corner hint.
        let cs = r.height * 0.42, inset = r.height * 0.06
        let cx = m.settings.clusterSide == .left ? r.minX + inset : r.maxX - inset - cs
        let cy = m.settings.clusterAtBottom ? r.minY + inset : r.maxY - inset - cs
        let cluster = NSRect(x: cx, y: cy, width: cs, height: cs)
        let cpath = NSBezierPath(roundedRect: cluster, xRadius: cs * 0.22, yRadius: cs * 0.22)
        NSColor.white.withAlphaComponent(0.08).setFill(); cpath.fill()
        NSColor.white.withAlphaComponent(0.45).setStroke(); cpath.lineWidth = 1.25; cpath.stroke()
        let lensR = cs * 0.17
        for (fx, fy) in [(0.3, 0.7), (0.3, 0.3), (0.72, 0.5)] {
            let x = m.settings.clusterSide == .left ? fx : 1 - fx
            let y = m.settings.clusterAtBottom ? 1 - fy : fy
            let c = NSPoint(x: cluster.minX + cluster.width * x, y: cluster.minY + cluster.height * y)
            let circle = NSBezierPath(ovalIn: NSRect(x: c.x - lensR, y: c.y - lensR, width: lensR * 2, height: lensR * 2))
            NSColor.white.withAlphaComponent(0.35).setStroke(); circle.lineWidth = 1; circle.stroke()
        }

        // Crosshair lens target + edge alignment ticks visible outside the physical phone.
        let lp = lensPoint(), tr: CGFloat = 12
        let ticks = NSBezierPath()
        ticks.move(to: NSPoint(x: bounds.minX, y: lp.y)); ticks.line(to: NSPoint(x: bounds.maxX, y: lp.y))
        ticks.move(to: NSPoint(x: lp.x, y: bounds.minY)); ticks.line(to: NSPoint(x: lp.x, y: bounds.maxY))
        NSColor.systemGreen.withAlphaComponent(placing ? 0.45 : 0.22).setStroke()
        ticks.setLineDash([4, 4], count: 2, phase: 0); ticks.lineWidth = 1; ticks.stroke()

        let target = NSBezierPath(ovalIn: NSRect(x: lp.x - tr, y: lp.y - tr, width: tr * 2, height: tr * 2))
        NSColor.systemGreen.setStroke(); target.lineWidth = 2.25; target.stroke()
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: lp.x - tr - 6, y: lp.y)); cross.line(to: NSPoint(x: lp.x + tr + 6, y: lp.y))
        cross.move(to: NSPoint(x: lp.x, y: lp.y - tr - 6)); cross.line(to: NSPoint(x: lp.x, y: lp.y + tr + 6))
        cross.lineWidth = 1.5; cross.stroke()

        let edgeTick = NSBezierPath()
        edgeTick.move(to: NSPoint(x: lp.x, y: bounds.maxY)); edgeTick.line(to: NSPoint(x: lp.x, y: bounds.maxY - edgeMargin))
        edgeTick.move(to: NSPoint(x: lp.x, y: bounds.minY)); edgeTick.line(to: NSPoint(x: lp.x, y: bounds.minY + edgeMargin))
        edgeTick.move(to: NSPoint(x: bounds.minX, y: lp.y)); edgeTick.line(to: NSPoint(x: bounds.minX + edgeMargin, y: lp.y))
        edgeTick.move(to: NSPoint(x: bounds.maxX, y: lp.y)); edgeTick.line(to: NSPoint(x: bounds.maxX - edgeMargin, y: lp.y))
        edgeTick.lineWidth = 2.5; edgeTick.stroke()

        guard placing, !m.settings.layoutLocked else { return }
        let arm: CGFloat = 14, pad: CGFloat = 1.5
        let brackets = NSBezierPath()
        for (px, py, dx, dy) in [
            (bounds.minX + pad, bounds.maxY - pad, arm, -arm),
            (bounds.maxX - pad, bounds.maxY - pad, -arm, -arm),
            (bounds.minX + pad, bounds.minY + pad, arm, arm),
            (bounds.maxX - pad, bounds.minY + pad, -arm, arm),
        ] {
            brackets.move(to: NSPoint(x: px, y: py + dy))
            brackets.line(to: NSPoint(x: px, y: py))
            brackets.line(to: NSPoint(x: px + dx, y: py))
        }
        NSColor.systemOrange.setStroke()
        brackets.lineWidth = 3; brackets.lineCapStyle = .round; brackets.lineJoinStyle = .round; brackets.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard interactive, let window else { return }
        let p = convert(event.locationInWindow, from: nil), lp = lensPoint()
        if hypot(p.x - lp.x, p.y - lp.y) < 20 { draggingLensOffset = currentLensOffset(); drag = .lens; return }
        for c in Corner.allCases where cornerRect(c).insetBy(dx: -6, dy: -6).contains(p) {
            drag = .resize(c, window.frame, NSEvent.mouseLocation); return
        }
        drag = .move(window.frame.origin, NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        guard interactive, let window else { return }
        let mouse = NSEvent.mouseLocation
        switch drag {
        case .move(let origin, let start):
            window.setFrameOrigin(NSPoint(x: origin.x + mouse.x - start.x, y: origin.y + mouse.y - start.y))
        case .resize(let corner, let f, let start):
            let dx = mouse.x - start.x, dy = mouse.y - start.y
            var minX = f.minX, maxX = f.maxX, minY = f.minY, maxY = f.maxY
            switch corner {
            case .topLeft: minX += dx; maxY += dy
            case .topRight: maxX += dx; maxY += dy
            case .bottomLeft: minX += dx; minY += dy
            case .bottomRight: maxX += dx; minY += dy
            }
            if maxX - minX < 160 { if corner == .topLeft || corner == .bottomLeft { minX = maxX - 160 } else { maxX = minX + 160 } }
            if maxY - minY < 70 { if corner == .bottomLeft || corner == .bottomRight { minY = maxY - 70 } else { maxY = minY + 70 } }
            window.setFrame(NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), display: true)
        case .lens:
            let p = convert(event.locationInWindow, from: nil), r = outlineRect
            draggingLensOffset = CGPoint(x: min(1, max(0, (p.x - r.minX) / max(1, r.width))),
                                         y: min(1, max(0, (r.maxY - p.y) / max(1, r.height))))
            needsDisplay = true
        case .none: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if case .none = drag { return }
        if case .lens = drag, let offset = draggingLensOffset { draggingLensOffset = nil; model?.setLensOffset(offset) }
        drag = .none
        onGeometryCommitted?()
    }

    override func resetCursorRects() {
        guard interactive else { return }
        addCursorRect(bounds, cursor: .openHand)
        for c in Corner.allCases { addCursorRect(cornerRect(c), cursor: .crosshair) }
        let lp = lensPoint()
        addCursorRect(NSRect(x: lp.x - 16, y: lp.y - 16, width: 32, height: 32), cursor: .crosshair)
    }
}

/// Full-screen overlay for drawing the phone outline. Esc cancels.
final class OutlineDrawingView: NSView {
    var onFinish: ((NSRect?) -> Void)?
    private var start: NSPoint?, current: NSPoint?, tooSmallHint = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill(); bounds.fill()
        let text = tooSmallHint ? "Drag a larger box around your iPhone · Esc to cancel"
                                : "Drag a box around where the iPhone covers the screen · Esc to cancel"
        let msg = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: NSColor.white])
        msg.draw(at: NSPoint(x: bounds.midX - msg.size().width / 2, y: bounds.maxY - 80))
        if let a = start, let b = current {
            let r = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            NSColor.systemOrange.withAlphaComponent(0.2).setFill(); r.fill()
            let p = NSBezierPath(roundedRect: r, xRadius: min(r.width, r.height) * 0.14, yRadius: min(r.width, r.height) * 0.14)
            NSColor.systemOrange.setStroke(); p.lineWidth = 3; p.stroke()
            NSAttributedString(string: "\(Int(r.width)) × \(Int(r.height)) pt",
                               attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white])
                .draw(at: NSPoint(x: r.minX + 6, y: r.maxY + 6))
        }
    }

    override func mouseDown(with event: NSEvent) { tooSmallHint = false; start = convert(event.locationInWindow, from: nil); current = start; needsDisplay = true }
    override func mouseDragged(with event: NSEvent) { current = convert(event.locationInWindow, from: nil); needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        guard let a = start, let window else { return }
        let b = convert(event.locationInWindow, from: nil); start = nil; current = nil
        guard let local = LayoutGeometry.rectFromDrag(a, b) else { tooSmallHint = true; needsDisplay = true; return }
        onFinish?(window.convertToScreen(convert(local, to: nil)))
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) } }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
}

final class KeyableOverlayWindow: NSWindow { override var canBecomeKey: Bool { true } }
