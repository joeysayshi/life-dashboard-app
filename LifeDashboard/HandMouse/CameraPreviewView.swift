// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import SwiftUI
import AVFoundation

/// Hosts an AVCaptureVideoPreviewLayer inside SwiftUI so the user can see
/// their own webcam feed live, with the hand skeleton overlay drawn on top.
struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateNSView(_ nsView: PreviewContainerView, context: Context) {}

    final class PreviewContainerView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = previewLayer
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            previewLayer.frame = bounds
            applyMirroring()
        }

        /// The preview layer gets its own AVCaptureConnection, separate from
        /// the one CameraManager mirrors for the Vision-facing video data
        /// output -- mirroring one does NOT automatically mirror the other.
        /// Left on its default, the preview connection's
        /// automaticallyAdjustsVideoMirroring doesn't reliably mirror Mac
        /// cameras (they report position .unspecified, not .front), which
        /// made the on-screen preview disagree with the skeleton overlay
        /// (drawn from the tracking engine's mirrored coordinates) and made
        /// the whole thing look backwards. Forcing both connections to the
        /// same explicit mirroring keeps what you see and what drives the
        /// cursor consistent.
        ///
        /// The connection isn't guaranteed to exist the instant a session is
        /// assigned, so this re-applies on every layout pass (cheap, and
        /// idempotent once already set) rather than only once in
        /// makeNSView.
        private func applyMirroring() {
            guard let connection = previewLayer.connection, connection.isVideoMirroringSupported else { return }
            if connection.automaticallyAdjustsVideoMirroring || !connection.isVideoMirrored {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }
}
