import AppKit
import ApplicationServices
import CoreImage.CIFilterBuiltins
import DockAssistCore
import ServiceManagement
import SwiftUI

/// Bridges the Hub (its own queue) to SwiftUI (main actor).
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status = "Starting…"
    @Published private(set) var listening = false
    @Published private(set) var devices: [PairedDevice] = []
    @Published private(set) var connected: Set<String> = []
    @Published var deck: [DeckItem] = []
    @Published var settings = AgentSettings()
    @Published private(set) var accessibility = AXIsProcessTrusted()
    @Published private(set) var pairLink: PairLink?
    @Published private(set) var pairExpires: Date?
    @Published private(set) var startError: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var promptError: String?

    private(set) var hub: Hub?
    private var refresh: Timer?

    init() {
        do {
            let fw = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework")
            let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")
            let adapter = (fw != nil && script != nil && FileManager.default.fileExists(atPath: fw!.path))
                ? MediaService.Adapter(script: script!, framework: fw!) : nil
            let hub = try Hub(adapter: adapter)
            hub.onChange = { [weak self] in Task { @MainActor in self?.reload() } }
            self.hub = hub
            deck = hub.deck.value.items
            settings = hub.settings.value
            try hub.start()
        } catch {
            startError = "\(error)"
            status = "Could not start: \(error)"
        }
        refresh = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        reload()
    }

    var fingerprint: String { hub?.fingerprint ?? "" }
    var checkCodeText: String { checkCode(fingerprint: fingerprint) }
    var macName: String { hub?.macInfo.name ?? "Mac" }
    var macId: String { hub?.macInfo.id ?? "" }

    /// Installs or removes the Claude Code PermissionRequest hook.
    func setPrompts(_ on: Bool) {
        settings.prompts = on
        saveSettings()
        do {
            if on { try hub?.services.prompts.installHook() } else { try hub?.services.prompts.removeHook() }
            promptError = nil
        } catch {
            promptError = error.localizedDescription
        }
    }

    func connectDiscord() async -> String {
        saveSettings()
        guard let d = hub?.services.discord else { return "Agent not running" }
        return await d.authorize()
    }

    func reload() {
        guard let hub else { return }
        devices = hub.devices.all
        connected = hub.connectedDeviceIds
        accessibility = AXIsProcessTrusted()
        switch hub.serverState {
        case .ready(let port):
            listening = true
            let n = connected.count
            status = n == 0 ? "Waiting for phones on port \(port)" : "\(n) phone\(n == 1 ? "" : "s") connected"
        case .failed(let e): listening = false; status = "Not listening: \(e)"
        case .starting: status = "Starting…"
        case .stopped: listening = false; status = "Stopped"
        }
        if let exp = pairExpires, exp < Date() { pairLink = nil; pairExpires = nil }
    }

    // MARK: Pairing

    func newPairing() {
        guard let hub else { return }
        pairLink = hub.newPairLink()
        pairExpires = Date().addingTimeInterval(300)
    }

    func cancelPairing() { pairLink = nil; pairExpires = nil }

    func forget(_ d: PairedDevice) { hub?.forget(deviceId: d.device.id); reload() }

    func resetIdentity() {
        do { try hub?.resetIdentity(); pairLink = nil } catch { status = "Reset failed: \(error)" }
        reload()
    }

    func qrImage(for text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    // MARK: Deck and settings

    func saveDeck() { hub?.deck.update { $0.items = deck } }

    func addItem() {
        let id = "key-" + UUID().uuidString.prefix(6).lowercased()
        deck.append(DeckItem(id: id, label: "New key", icon: "star", color: "#3A5A8C",
                             action: DeckAction(type: .openApp, app: "Safari")))
        saveDeck()
    }

    func test(_ item: DeckItem) async -> ActionResult {
        guard let hub else { return .failure("Agent not running") }
        return await hub.runner.run(item.action)
    }

    func saveSettings() {
        let new = settings
        let portChanged = hub?.settings.value.port != new.port
        hub?.settings.update { $0 = new }
        if portChanged, let hub {
            hub.stop()
            do { try hub.start() } catch { status = "Could not listen: \(error)" }
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { status = "Login item: \(error.localizedDescription)" }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        openPrivacy("Privacy_Accessibility")
    }

    func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
