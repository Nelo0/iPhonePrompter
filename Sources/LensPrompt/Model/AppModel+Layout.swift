import AppKit
import Foundation
import LensPromptCore

extension AppModel {
    // MARK: Geometry & Presets (centrally enforces layoutLocked)

    func setArrangement(_ arrangement: PhoneArrangement) {
        guard !settings.layoutLocked else { return }
        settings.arrangement = arrangement
        panels?.snapPromptToLens()
    }

    func setLensOffset(_ offset: CGPoint) {
        guard !settings.layoutLocked else { return }
        settings.lensOffset = CGPoint(x: min(1, max(0, offset.x)), y: min(1, max(0, offset.y)))
    }

    func setPhoneCorner(side: ClusterSide, atBottom: Bool) {
        guard !settings.layoutLocked else { return }
        var o = settings.orientation
        if o.side != side { o = o.flippedHorizontally() }
        if o.atBottom != atBottom {
            o = PhoneOrientation(side: o.side, atBottom: atBottom, lensOffset: CGPoint(x: o.lensOffset.x, y: 1 - o.lensOffset.y))
        }
        settings.orientation = o
        if settings.arrangement != .free { panels?.snapPromptToLens() }
    }

    func rotatePhone180() {
        guard !settings.layoutLocked else { return }
        settings.orientation = settings.orientation.rotated180()
        if settings.arrangement != .free { panels?.snapPromptToLens() }
    }

    func flipPhoneSides() {
        guard !settings.layoutLocked else { return }
        settings.orientation = settings.orientation.flippedHorizontally()
        if settings.arrangement != .free { panels?.snapPromptToLens() }
    }

    func setCaptionWidth(_ width: Double) { guard !settings.layoutLocked else { return }; panels?.setCaptionWidth(width) }
    func setCameraPreviewWidth(_ width: Double) { guard !settings.layoutLocked else { return }; panels?.setCameraPreviewWidth(width) }
    func matchCaptionAndVideoWidths() { guard !settings.layoutLocked else { return }; panels?.matchCaptionAndVideoWidths() }
    func resetGuideToEstimate() { guard !settings.layoutLocked else { return }; panels?.resetGuideToEstimate() }
    func movePanels(to screen: NSScreen) { guard !settings.layoutLocked else { return }; panels?.move(to: screen) }

    func savePreset(named name: String) {
        guard let p = panels?.makePreset(name: name) else { return }
        presets.removeAll { $0.name == name }; presets.append(p)
        let list = presets
        ioQueue.async { [store, weak self] in
            do { try store.savePresets(list) } catch {
                DispatchQueue.main.async { self?.banner = Banner(message: "Could not save presets: \(error.localizedDescription)", isError: true) }
            }
        }
    }

    func applyPreset(_ p: LayoutPreset) {
        guard !settings.layoutLocked else { return }
        var next = settings
        next.style = p.style; next.lensOffset = p.lensOffset
        next.clusterSide = p.clusterSide; next.clusterAtBottom = p.clusterAtBottom ?? false
        next.arrangement = p.arrangement; next.guideOpacity = p.guideOpacity
        next.layoutLocked = p.locked; next.phoneFrame = p.phoneFrame; next.promptFrame = p.promptFrame
        settings = next
        panels?.restoreFrames()
    }

    func deletePreset(_ p: LayoutPreset) {
        presets.removeAll { $0.id == p.id }
        let list = presets
        ioQueue.async { [store, weak self] in
            do { try store.savePresets(list) } catch {
                DispatchQueue.main.async { self?.banner = Banner(message: "Could not save presets: \(error.localizedDescription)", isError: true) }
            }
        }
    }

    static func panelsNeedRefresh(from a: AppSettings, to b: AppSettings) -> Bool {
        a.promptVisible != b.promptVisible || a.promptFrame != b.promptFrame
            || a.phoneFrame != b.phoneFrame || a.guideVisible != b.guideVisible
            || a.guideOpacity != b.guideOpacity || a.arrangement != b.arrangement
            || a.lensOffset != b.lensOffset || a.clusterSide != b.clusterSide
            || a.clusterAtBottom != b.clusterAtBottom || a.showCameraInPrompt != b.showCameraInPrompt
            || a.style != b.style || a.previewMirrored != b.previewMirrored
            || a.showFramingGuides != b.showFramingGuides || a.showFramingCoach != b.showFramingCoach
            || a.layoutLocked != b.layoutLocked
    }

    static func framingCoachNeedsSync(from a: AppSettings, to b: AppSettings) -> Bool {
        a.showCameraInPrompt != b.showCameraInPrompt || a.promptVisible != b.promptVisible
            || a.showFramingCoach != b.showFramingCoach || a.previewHidden != b.previewHidden
    }
}
