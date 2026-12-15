import SwiftUI
import AVFoundation
import AppKit

final class PreviewNSView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer
    private var desiredMirrored = false
    private var sessionObserver: NSObjectProtocol?

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true; layer = CALayer(); layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.videoGravity = .resizeAspect
        layer?.addSublayer(previewLayer)
        sessionObserver = NotificationCenter.default.addObserver(forName: AVCaptureSession.didStartRunningNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyMirroring() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let o = sessionObserver { NotificationCenter.default.removeObserver(o) }; previewLayer.session = nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
        applyMirroring()
    }

    func setMirrored(_ mirrored: Bool) { desiredMirrored = mirrored; applyMirroring() }

    func applyMirroring() {
        guard let c = previewLayer.connection, c.isVideoMirroringSupported else { return }
        c.automaticallyAdjustsVideoMirroring = false
        if c.isVideoMirrored != desiredMirrored { c.isVideoMirrored = desiredMirrored }
    }

    func detachSession() {
        if let o = sessionObserver { NotificationCenter.default.removeObserver(o); sessionObserver = nil }
        previewLayer.session = nil
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession, mirrored: Bool
    func makeNSView(context: Context) -> PreviewNSView { let v = PreviewNSView(session: session); v.setMirrored(mirrored); return v }
    func updateNSView(_ v: PreviewNSView, context: Context) {
        if v.previewLayer.session !== session { v.previewLayer.session = session }
        v.setMirrored(mirrored)
    }
    static func dismantleNSView(_ nsView: PreviewNSView, coordinator: ()) { nsView.detachSession() }
}

/// Rule-of-thirds guides drawn over the fitted video rectangle (preview only).
struct FramingGuides: View {
    let aspect: CGFloat
    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height * aspect), h = w / aspect
            let x0 = (geo.size.width - w) / 2, y0 = (geo.size.height - h) / 2
            Path { p in
                for i in 1...2 {
                    let x = x0 + w * CGFloat(i) / 3, y = y0 + h * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: y0)); p.addLine(to: CGPoint(x: x, y: y0 + h))
                    p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: x0 + w, y: y))
                }
            }
            .stroke(.white.opacity(0.65), lineWidth: 1).shadow(color: .black.opacity(0.9), radius: 1)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
