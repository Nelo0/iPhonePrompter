import AppKit
import LensPromptCore

/// TextKit teleprompter view anchored to `effectiveActiveEdge` with on-demand `CADisplayLink`.
final class PromptTextView: NSView {
    weak var model: AppModel?

    private struct LayoutKey: Equatable {
        let scriptVersion: Int, fontSize, lineSpacing, horizontalPadding: Double
        let captionWidth, boundsWidth: CGFloat
        let overVideo: Bool, effectiveActiveEdge: ActiveLineEdge, promptMode: PromptMode
    }

    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer()
    private var builtKey: LayoutKey?
    private var tokenMidY: [CGFloat] = [], tokenLine: [Int] = []
    private var lineRects: [CGRect] = [], lineCharRanges: [NSRange] = []
    private var coloredLine = -1, coloredEmphasis: Double = -1
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var currentOriginY: CGFloat = 0, scrollAccumulator: CGFloat = 0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.lineFragmentPadding = 0
        layout.allowsNonContiguousLayout = false
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("Teleprompter script")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate(); displayLink = nil
        if window != nil {
            let link = displayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
            wakeDisplayLink()
        }
    }

    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); wakeDisplayLink() }
    func wakeDisplayLink() { lastTimestamp = 0; if window?.isVisible == true { displayLink?.isPaused = false }; needsDisplay = true }
    func pauseDisplayLink() { lastTimestamp = 0; displayLink?.isPaused = true }

    private var isOverVideo: Bool { model?.settings.showCameraInPrompt ?? false }
    private func centeredRect(width: Double?) -> NSRect {
        let w = width.map { min(bounds.width, max(120, CGFloat($0))) } ?? bounds.width
        return NSRect(x: ((bounds.width - w) / 2).rounded(), y: 0, width: w, height: bounds.height)
    }
    private var captionRect: NSRect { centeredRect(width: model?.settings.style.captionWidth) }
    private var videoRect: NSRect { centeredRect(width: model?.settings.style.cameraPreviewWidth) }

    @discardableResult
    private func ensureLayoutIfNeeded() -> Bool {
        guard let model else { return false }
        let s = model.settings.style
        let key = LayoutKey(
            scriptVersion: model.documentVersion, fontSize: s.fontSize, lineSpacing: s.lineSpacing,
            horizontalPadding: s.horizontalPadding, captionWidth: captionRect.width.rounded(),
            boundsWidth: bounds.width.rounded(), overVideo: isOverVideo,
            effectiveActiveEdge: model.settings.effectiveActiveEdge, promptMode: model.promptMode
        )
        guard key != builtKey else { return false }
        rebuild(for: model, key: key)
        return true
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let model, window?.isVisible == true else { pauseDisplayLink(); return }
        let ts = link.timestamp
        let dt = lastTimestamp == 0 ? 1.0 / 60 : min(0.1, ts - lastTimestamp)
        lastTimestamp = ts
        let rebuilt = ensureLayoutIfNeeded()
        let moved = model.tickPrompt(dt: dt)
        if moved || rebuilt { updateActiveLineColors(); needsDisplay = true }
        let needsContinuousTick = model.promptRunning && model.promptMode == .fixedSpeed
        if !needsContinuousTick && abs(model.prompt.target - model.prompt.display) < 0.005 { pauseDisplayLink() }
    }

    private func textShadow() -> NSShadow {
        let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.85); s.shadowOffset = .zero; s.shadowBlurRadius = 4.5; return s
    }

    private func rebuild(for model: AppModel, key: LayoutKey) {
        let style = model.settings.style
        let para = NSMutableParagraphStyle()
        para.lineSpacing = CGFloat(style.lineSpacing)
        para.paragraphSpacing = CGFloat(style.lineSpacing) * 2
        var attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: CGFloat(style.fontSize), weight: .medium),
            .foregroundColor: NSColor.white, .paragraphStyle: para,
        ]
        if key.overVideo { attrs[.shadow] = textShadow() }
        storage.setAttributedString(NSAttributedString(string: model.document.text, attributes: attrs))
        container.size = NSSize(width: max(50, captionRect.width - CGFloat(style.horizontalPadding) * 2), height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)

        lineRects = []; lineCharRanges = []
        var glyph = 0
        while glyph < layout.numberOfGlyphs {
            var range = NSRange()
            lineRects.append(layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &range))
            lineCharRanges.append(layout.characterRange(forGlyphRange: range, actualGlyphRange: nil))
            glyph = NSMaxRange(range)
        }

        tokenMidY = []; tokenLine = []
        tokenMidY.reserveCapacity(model.document.tokens.count)
        var line = 0
        for t in model.document.tokens {
            while line + 1 < lineCharRanges.count && t.range.location >= NSMaxRange(lineCharRanges[line]) { line += 1 }
            tokenLine.append(line)
            tokenMidY.append(lineRects.isEmpty ? 0 : lineRects[line].midY)
        }
        var starts: [Int] = [], lastLine = -1
        for (i, l) in tokenLine.enumerated() where l != lastLine { starts.append(i); lastLine = l }
        model.prompt.lineStarts = starts
        let endY = (tokenMidY.last ?? 0) + (lineRects.last?.height ?? 30)
        model.prompt.installLayout(tokenY: tokenMidY.map(Double.init), endY: Double(endY))
        builtKey = key; coloredLine = -1; coloredEmphasis = -1
    }

    private func y(for position: Double) -> CGFloat {
        guard !tokenMidY.isEmpty else { return 0 }
        let k = Int(position.rounded(.down)), frac = CGFloat(position - Double(k)), last = tokenMidY.count - 1
        if k >= last { return tokenMidY[last] + (lineRects.last?.height ?? 30) * CGFloat(min(1, max(0, position - Double(last)))) }
        let y0 = tokenMidY[max(0, k)]
        return y0 + (tokenMidY[k + 1] - y0) * frac
    }

    private var anchorY: CGFloat {
        guard let model else { return bounds.midY }
        let style = model.settings.style, inset = max(0, CGFloat(style.edgeInset))
        let lineH = lineRects.first.map { $0.height + CGFloat(style.lineSpacing) } ?? CGFloat(style.fontSize * 1.3)
        guard bounds.height > lineH + 8 else { return bounds.midY }
        let minY = lineH / 2 + 4, maxY = bounds.height - lineH / 2 - 4
        switch model.settings.effectiveActiveEdge {
        case .top: return min(maxY, max(minY, inset + lineH / 2))
        case .bottom: return min(maxY, max(minY, bounds.height - inset - lineH * (0.5 + CGFloat(style.upcomingLinesBelow))))
        case .center: return bounds.midY
        }
    }

    private func activeLine() -> Int {
        guard let model, !tokenLine.isEmpty else { return -1 }
        return tokenLine[min(tokenLine.count - 1, max(0, model.prompt.position))]
    }

    private func updateActiveLineColors() {
        guard let model else { return }
        let line = activeLine(), emphasis = model.settings.style.activeLineEmphasis
        guard (line != coloredLine || abs(emphasis - coloredEmphasis) > 0.001),
              line >= 0, line < lineCharRanges.count else { return }
        coloredLine = line; coloredEmphasis = emphasis
        let e = CGFloat(emphasis)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        let start = lineCharRanges[line].location, end = NSMaxRange(lineCharRanges[line])
        if start > 0 {
            layout.addTemporaryAttribute(.foregroundColor, value: NSColor.white.withAlphaComponent(1 - 0.65 * e),
                                         forCharacterRange: NSRange(location: 0, length: start))
        }
        if end < storage.length {
            layout.addTemporaryAttribute(.foregroundColor, value: NSColor.white.withAlphaComponent(1 - 0.3 * e),
                                         forCharacterRange: NSRange(location: end, length: storage.length - end))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let model else { return }
        let style = model.settings.style, overVideo = isOverVideo, capRect = captionRect, vidRect = videoRect
        let obsidian = NSColor(srgbRed: 0.067, green: 0.075, blue: 0.098, alpha: 1)
        if overVideo {
            if capRect.minX < vidRect.minX - 0.5 {
                obsidian.withAlphaComponent(CGFloat(max(style.cameraOverlayOpacity, style.backgroundOpacity))).setFill()
                NSRect(x: capRect.minX, y: 0, width: vidRect.minX - capRect.minX, height: bounds.height).fill()
                NSRect(x: vidRect.maxX, y: 0, width: capRect.maxX - vidRect.maxX, height: bounds.height).fill()
            }
            if style.cameraOverlayOpacity > 0 {
                let scrim = capRect.intersection(vidRect)
                if !scrim.isNull && !scrim.isEmpty { obsidian.withAlphaComponent(CGFloat(style.cameraOverlayOpacity)).setFill(); scrim.fill() }
            }
        } else if style.backgroundOpacity > 0 {
            obsidian.withAlphaComponent(CGFloat(style.backgroundOpacity)).setFill(); capRect.fill()
        }

        ensureLayoutIfNeeded()
        updateActiveLineColors()
        let pad = CGFloat(style.horizontalPadding)
        let scrollY = model.prompt.renderedY.map { CGFloat($0) } ?? y(for: model.prompt.display)
        let originY = anchorY - scrollY
        currentOriginY = originY

        let line = activeLine()
        if line >= 0 && line < lineRects.count && style.activeLineEmphasis > 0 {
            let r = lineRects[line], e = CGFloat(style.activeLineEmphasis)
            let band = NSRect(x: capRect.minX, y: originY + r.minY - 2, width: capRect.width, height: r.height + 4)
            NSColor(white: overVideo ? 0 : 1, alpha: (overVideo ? 0.22 + 0.22 * e : 0.06 + 0.06 * e)).setFill(); band.fill()
            if overVideo {
                NSColor.white.withAlphaComponent(0.10 + 0.08 * e).setFill()
                NSRect(x: capRect.minX, y: band.minY, width: capRect.width, height: 1).fill()
                NSRect(x: capRect.minX, y: band.maxY - 1, width: capRect.width, height: 1).fill()
            }
        }

        var glyphs = layout.glyphRange(forBoundingRect: NSRect(x: 0, y: -originY, width: container.size.width, height: bounds.height), in: container)
        if model.promptMode == .speech, model.settings.effectiveActiveEdge == .top, line >= 0, line < lineCharRanges.count {
            let start = lineCharRanges[line].location
            let upcoming = layout.glyphRange(forCharacterRange: NSRange(location: start, length: storage.length - start), actualCharacterRange: nil)
            glyphs = NSIntersectionRange(glyphs, upcoming)
        }
        layout.drawGlyphs(forGlyphRange: glyphs, at: NSPoint(x: capRect.minX + pad, y: originY))

        if model.document.isEmpty {
            var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.white.withAlphaComponent(overVideo ? 0.8 : 0.6)]
            if overVideo { attrs[.shadow] = textShadow() }
            NSAttributedString(string: "Paste or open a script in the main window.", attributes: attrs).draw(at: NSPoint(x: capRect.minX + pad, y: bounds.midY - 10))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let model, !model.placementMode else { super.mouseDown(with: event); return }
        let p = convert(event.locationInWindow, from: nil), capRect = captionRect
        guard capRect.contains(p), storage.length > 0 else { return }
        let inContainer = NSPoint(x: p.x - (capRect.minX + CGFloat(model.settings.style.horizontalPadding)), y: p.y - currentOriginY)
        guard inContainer.x >= 0, inContainer.x <= container.size.width else { return }
        model.resume(fromCharacter: layout.characterIndex(for: inContainer, in: container, fractionOfDistanceBetweenInsertionPoints: nil))
        wakeDisplayLink()
    }

    override func scrollWheel(with event: NSEvent) {
        guard let model else { return }
        scrollAccumulator += event.scrollingDeltaY
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 40 : 1
        while scrollAccumulator <= -step { model.nextLine(); scrollAccumulator += step }
        while scrollAccumulator >= step { model.previousLine(); scrollAccumulator -= step }
        if event.phase == .ended || event.momentumPhase == .ended { scrollAccumulator = 0 }
        wakeDisplayLink()
    }

    override func resetCursorRects() { addCursorRect(captionRect, cursor: .pointingHand) }
}
