import AVFoundation
import Network
import Security
import Shared
import UIKit

/// Keychain items, this device only, readable after first unlock (the panel runs while charging overnight).
final class KeychainStore: SecureStore {
    private let service = "com.vishnu.dockassist"

    func get(key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    func set(key: String, value: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Finds `_dockassist._tcp` with NWBrowser and resolves each match to an IPv4 `host:port`.
final class BonjourDiscovery: Discovery {
    func find(macId: String, timeoutMs: Int64, callback: @escaping ([String]) -> Void) {
        let queue = DispatchQueue(label: "dockassist.bonjour")
        var done = false
        var found: [String] = []
        var resolving: [NWConnection] = []
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_dockassist._tcp", domain: nil), using: .tcp)

        func finish() {
            guard !done else { return }
            done = true
            browser.cancel()
            resolving.forEach { $0.cancel() }
            let result = found
            DispatchQueue.main.async { callback(result) }
        }

        browser.browseResultsChangedHandler = { results, _ in
            for r in results {
                if case .bonjour(let txt) = r.metadata, let id = txt["id"], id != macId { continue }
                // Resolve by opening (and at once dropping) a plain TCP connection to the service.
                let params = NWParameters.tcp
                if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
                let c = NWConnection(to: r.endpoint, using: params)
                resolving.append(c)
                c.stateUpdateHandler = { st in
                    if case .ready = st, case .hostPort(let host, let port) = c.currentPath?.remoteEndpoint {
                        var h = "\(host)"
                        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
                        if !h.contains(":") { found.append("\(h):\(port.rawValue)") }
                        c.cancel()
                        if case .bonjour(let txt) = r.metadata, txt["id"] == macId { finish() }
                    } else if case .failed = st { c.cancel() }
                }
                c.start(queue: queue)
            }
        }
        browser.stateUpdateHandler = { st in if case .failed = st { finish() } }
        browser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(timeoutMs))) { finish() }
    }
}

final class IdleTimerControl: ScreenControl {
    func keepAwake(on: Bool) {
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = on }
    }
}

/// Presents a full-screen camera that reports the first `dockassist://` QR code.
final class CameraScanner: QrScanner {
    var available: Bool { AVCaptureDevice.default(for: .video) != nil }

    func scan(callback: @escaping (String?) -> Void) {
        DispatchQueue.main.async {
            guard let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { callback(nil); return }
            var top = root
            while let p = top.presentedViewController { top = p }
            let vc = ScannerViewController(callback: callback)
            vc.modalPresentationStyle = .fullScreen
            top.present(vc, animated: true)
        }
    }
}

final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let callback: (String?) -> Void
    private let session = AVCaptureSession()
    private var delivered = false

    init(callback: @escaping (String?) -> Void) {
        self.callback = callback
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let close = UIButton(type: .system)
        close.setTitle("Cancel", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 18, weight: .semibold)
        close.tintColor = .white
        close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        let hint = UILabel()
        hint.text = "Point at the QR code on the Mac"
        hint.textColor = .white
        hint.translatesAutoresizingMaskIntoConstraints = false

        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async { ok ? self.startCamera() : self.deny() }
        }
        view.addSubview(close)
        view.addSubview(hint)
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            close.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            hint.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -32),
            hint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }

    private func startCamera() {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { deny(); return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { deny(); return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.layer.sublayers?.compactMap { $0 as? AVCaptureVideoPreviewLayer }.forEach { $0.frame = view.bounds }
    }

    private func deny() {
        let a = UIAlertController(title: "Camera unavailable",
                                  message: "Allow camera access in Settings, or paste the link from the Mac instead.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in self.finish(nil) })
        present(a, animated: true)
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
              text.hasPrefix("dockassist://") else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        finish(text)
    }

    @objc private func cancel() { finish(nil) }

    private func finish(_ text: String?) {
        guard !delivered else { return }
        delivered = true
        session.stopRunning()
        dismiss(animated: true) { self.callback(text) }
    }
}

final class DefaultsPrefs: Prefs {
    private let d = UserDefaults.standard
    func get(key: String) -> String? { d.string(forKey: "w." + key) }
    func set(key: String, value: String?) {
        if let value { d.set(value, forKey: "w." + key) } else { d.removeObject(forKey: "w." + key) }
    }
}

final class IosDevice: Device {
    var timeZone: String { TimeZone.current.identifier }
    var language: String { Locale.preferredLanguages.first ?? "en" }

    func battery() -> PhoneBattery? {
        let d = UIDevice.current
        d.isBatteryMonitoringEnabled = true
        guard d.batteryLevel >= 0 else { return nil }
        let charging = d.batteryState == .charging || d.batteryState == .full
        return PhoneBattery(pct: Int32((d.batteryLevel * 100).rounded()), charging: charging, tempC: nil)
    }

    func haptic(kind: String) {
        DispatchQueue.main.async {
            switch kind {
            case "tick": UISelectionFeedbackGenerator().selectionChanged()
            case "double", "firm": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
            case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
            default: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        }
    }

    func wake(mac: String) {
        let bytes = mac.split(whereSeparator: { $0 == ":" || $0 == "-" }).compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return }
        var packet = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { packet.append(contentsOf: bytes) }
        let params = NWParameters.udp
        params.allowLocalEndpointReuse = true
        let c = NWConnection(host: "255.255.255.255", port: 9, using: params)
        c.start(queue: .global())
        c.send(content: packet, completion: .contentProcessed { _ in c.cancel() })
    }

    func openUrl(url: String) {
        guard let u = URL(string: url) else { return }
        DispatchQueue.main.async { UIApplication.shared.open(u) }
    }

    func usbHosts(port: Int32) -> [String] { UsbRelay.shared.hasTunnel ? ["127.0.0.1:\(UsbRelay.clientPort)"] : [] }
}

/// USB to the Mac without Wi-Fi: the Mac opens tunnels to 127.0.0.1:8771 on this iPhone through usbmuxd, and the
/// app's own connection to 127.0.0.1:8772 is relayed into one of them. TLS (and the pin) still run end to end.
final class UsbRelay {
    static let shared = UsbRelay()
    static let tunnelPort: UInt16 = 8771
    static let clientPort: UInt16 = 8772
    private let queue = DispatchQueue(label: "dockassist.usb")
    private var tunnels: [NWConnection] = []
    private var listeners: [NWListener] = []

    var hasTunnel: Bool { queue.sync { !tunnels.isEmpty } }

    func start() {
        queue.async { [self] in
            guard listeners.isEmpty else { return }
            if let l = listen(Self.tunnelPort, { [weak self] c in self?.tunnels.append(c); c.start(queue: self!.queue) }) { listeners.append(l) }
            if let l = listen(Self.clientPort, { [weak self] c in self?.relay(c) }) { listeners.append(l) }
        }
    }

    func stop() {
        queue.async { [self] in
            listeners.forEach { $0.cancel() }; listeners.removeAll()
            tunnels.forEach { $0.cancel() }; tunnels.removeAll()
        }
    }

    private func listen(_ port: UInt16, _ accept: @escaping (NWConnection) -> Void) -> NWListener? {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        p.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: p) else { return nil }
        l.newConnectionHandler = accept
        l.start(queue: queue)
        return l
    }

    private func relay(_ client: NWConnection) {
        tunnels.removeAll { $0.state != .ready && $0.state != .preparing && $0.state != .setup }
        guard !tunnels.isEmpty else { client.cancel(); return }
        let tunnel = tunnels.removeFirst()
        client.start(queue: queue)
        pump(client, tunnel)
        pump(tunnel, client)
    }

    private func pump(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            if let data, !data.isEmpty { to.send(content: data, completion: .contentProcessed { _ in }) }
            if done || err != nil { from.cancel(); to.cancel(); return }
            self?.pump(from, to)
        }
    }
}
