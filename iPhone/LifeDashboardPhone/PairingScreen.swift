import SwiftUI
import AVFoundation
import UIKit

/// The first screen: nothing works until this iPhone is paired with a Mac.
struct PairingScreen: View {
    @EnvironmentObject var client: LinkClient

    @State private var showScanner = false
    @State private var isPairing = false
    @State private var problem: String?
    @State private var cameraBlocked = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Life Dashboard")
                        .font(.display(38))
                    Text("Your day, your assistant and your computer, from your phone.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 36)

                Card(title: "Pair with your Mac or PC") {
                    step(1, "On your Mac or Windows PC, open Life Dashboard.")
                    step(2, "Choose Pair an iPhone. On a Mac it's on the Home screen; on a PC it's under iPhone and web.")
                    step(3, "Scan the code it shows with this phone. Both need to be on the same Wi-Fi.")
                }

                VStack(spacing: 12) {
                    Button {
                        startScanning()
                    } label: {
                        Label("Scan the code", systemImage: "qrcode.viewfinder")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isPairing)

                    Button {
                        pasteCode()
                    } label: {
                        Text("Paste a code instead")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isPairing)
                }

                if isPairing {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Connecting to your computer")
                            .foregroundStyle(.secondary)
                    }
                }
                if cameraBlocked {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The camera is switched off for Life Dashboard, so the code can't be scanned.")
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                }
                if let problem {
                    Label {
                        Text(problem)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.warn)
                    }
                    .font(.subheadline)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .pageWash()
        .sheet(isPresented: $showScanner) {
            ScannerSheet { code in
                showScanner = false
                pair(code)
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.stat(13))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Palette.track))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func startScanning() {
        problem = nil
        cameraBlocked = false
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            problem = "This device has no camera. On your computer, choose Copy the code instead, then tap Paste a code here."
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showScanner = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        showScanner = true
                    } else {
                        cameraBlocked = true
                    }
                }
            }
        default:
            cameraBlocked = true
        }
    }

    private func pasteCode() {
        problem = nil
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            problem = "There's nothing on the clipboard. In the pairing window on your computer, choose Copy the code instead, then try again."
            return
        }
        pair(text)
    }

    private func pair(_ code: String) {
        guard !isPairing else { return }
        isPairing = true
        problem = nil
        Task {
            do {
                try await client.pair(with: code)
                Haptics.success()
            } catch {
                problem = error.localizedDescription
            }
            isPairing = false
        }
    }
}

private struct ScannerSheet: View {
    var onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .bottom) {
            QRScanner(onCode: onCode)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Text("Point the camera at the code on your computer")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.25))
                .foregroundStyle(.white)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.55))
        }
        .background(Color.black)
    }
}

/// A live camera view that reports the first Life Dashboard pairing code it sees.
struct QRScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {
        controller.onCode = onCode
    }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.joey.lifedashboard.scanner")
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false
    private var configured = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        configured = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard configured else { return }
        let session = self.session
        sessionQueue.async {
            if !session.isRunning { session.startRunning() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        sessionQueue.async {
            if session.isRunning { session.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !delivered,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let text = object.stringValue, text.hasPrefix(PairingOffer.prefix) else { return }
        delivered = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onCode?(text)
    }
}
