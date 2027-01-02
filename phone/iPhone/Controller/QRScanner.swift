import AVFoundation
import RideCore
import SwiftUI
import UIKit
import VisionKit

/// Scans the bike's pairing QR code: VisionKit's `DataScannerViewController` where it's supported, otherwise an
/// `AVCaptureSession` with a QR metadata output. Calls `onCode` with each QR payload it reads.
struct QRScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    /// The camera can scan here (hardware present; permission is asked for separately).
    static var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> UIViewController {
        if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
            let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                    qualityLevel: .fast,
                                                    recognizesMultipleItems: false,
                                                    isHighFrameRateTrackingEnabled: false,
                                                    isPinchToZoomEnabled: false,
                                                    isGuidanceEnabled: false,
                                                    isHighlightingEnabled: true)
            scanner.delegate = context.coordinator
            context.coordinator.scanner = scanner
            return scanner
        }
        let capture = CaptureQRViewController()
        capture.onCode = { context.coordinator.found($0) }
        return capture
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.onCode = onCode
        if let scanner = controller as? DataScannerViewController, !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        (controller as? DataScannerViewController)?.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        weak var scanner: DataScannerViewController?
        private var last: (String, Date)?

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func found(_ payload: String) {
            // The same code stays in view for a while: report it once every couple of seconds at most.
            if let last, last.0 == payload, Date().timeIntervalSince(last.1) < 2 { return }
            last = (payload, Date())
            onCode(payload)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case let .barcode(code) = item, let payload = code.payloadStringValue { found(payload) }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if case let .barcode(code) = item, let payload = code.payloadStringValue { found(payload) }
        }
    }
}

/// The AVFoundation fallback: a full-bleed camera preview reading QR codes.
final class CaptureQRViewController: UIViewController {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: AppBuild.id + ".arcade.qr")
    private let reader = QRMetadataReader()
    private var preview: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        reader.onCode = { [weak self] payload in self?.onCode?(payload) }
        output.setMetadataObjectsDelegate(reader, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // startRunning blocks while the camera spins up: never on the main thread.
        let session = session
        sessionQueue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let session = session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }
}

/// Receives QR metadata (on the main queue) and passes the payload on.
private final class QRMetadataReader: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private var last: (String, Date)?

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for object in metadataObjects {
            guard let code = object as? AVMetadataMachineReadableCodeObject, code.type == .qr, let payload = code.stringValue else { continue }
            if let last, last.0 == payload, Date().timeIntervalSince(last.1) < 2 { continue }
            last = (payload, Date())
            onCode?(payload)
        }
    }
}

/// Camera permission for the scanner, asked only when the pairing screen shows it.
@MainActor
final class CameraAccess: ObservableObject {
    enum State { case unknown, allowed, denied, unavailable }
    @Published private(set) var state: State = .unknown

    func check() async {
        // `-demoCamera`: the simulator has none, but the page with one is the usual one.
        guard QRScannerView.hasCamera else { state = Demo.flag("-demoCamera") ? .allowed : .unavailable; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: state = .allowed
        case .notDetermined: state = await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .denied
        default: state = .denied
        }
    }
}

/// The camera between its corners, above a place to type the same: what it is for, or why it is not there. Nothing without a camera.
struct QRViewfinder: View {
    @ObservedObject var camera: CameraAccess
    /// What is being done with the code it read.
    var busy: String?
    let onCode: (String) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch camera.state {
        case .unavailable: EmptyView()
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Gym.Notice(title: "No Camera Access", detail: "Allow it in Settings to scan the code, or enter it below.")
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { openURL(url) }.buttonStyle(.pill)
                }
            }
        case .unknown, .allowed:
            ZStack {
                Theme.card
                if camera.state == .allowed { QRScannerView(onCode: onCode) }
                ViewfinderCorners(color: Theme.text).padding(26).allowsHitTesting(false)
                if let busy {
                    Color.black.opacity(0.7)
                    VStack(spacing: 10) {
                        ProgressView().tint(Theme.text)
                        Text(busy).font(.headline).foregroundStyle(Theme.text)
                    }
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
        }
    }
}

/// Corner brackets marking the scan area.
private struct ViewfinderCorners: View {
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let rect = CGRect(x: (proxy.size.width - side) / 2, y: (proxy.size.height - side) / 2, width: side, height: side)
            let arm: CGFloat = 26
            Path { path in
                for (corner, dx, dy) in [(CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0), (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
                                         (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0), (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0)] {
                    path.move(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
                    path.addLine(to: corner)
                    path.addLine(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
