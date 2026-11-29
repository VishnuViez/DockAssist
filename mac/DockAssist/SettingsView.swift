import DockAssistCore
import SwiftUI

enum SettingsTab: String { case phones, deck, controls, ai, integrations, rules, permissions, general }

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("settingsTab") private var tab = SettingsTab.phones.rawValue

    var body: some View {
        TabView(selection: $tab) {
            PhonesView().tabItem { Label("Phones", systemImage: "iphone.gen3") }.tag(SettingsTab.phones.rawValue)
            DeckEditor().tabItem { Label("Control Deck", systemImage: "square.grid.3x3") }.tag(SettingsTab.deck.rawValue)
            ControlsView().tabItem { Label("Phone controls", systemImage: "hand.tap") }.tag(SettingsTab.controls.rawValue)
            AIView().tabItem { Label("AI & code", systemImage: "sparkles") }.tag(SettingsTab.ai.rawValue)
            IntegrationsView().tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }.tag(SettingsTab.integrations.rawValue)
            RulesView().tabItem { Label("Rules", systemImage: "bolt") }.tag(SettingsTab.rules.rawValue)
            PermissionsView().tabItem { Label("Permissions", systemImage: "lock.shield") }.tag(SettingsTab.permissions.rawValue)
            GeneralView().tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general.rawValue)
        }
        .padding()
    }
}

struct PhonesView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmForget: PairedDevice?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Paired phones").font(.title3.bold())
                if model.devices.isEmpty {
                    Text("No phones yet. Pair one with the QR code.").foregroundStyle(.secondary)
                }
                List(model.devices, id: \.device.id) { d in
                    HStack {
                        Image(systemName: d.device.platform == "ios" ? "iphone" : "smartphone").frame(width: 20)
                        VStack(alignment: .leading) {
                            Text(d.device.name)
                            Text("\(d.device.model) · \(d.device.platform == "ios" ? "iOS" : "Android") \(d.device.os)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(model.connected.contains(d.device.id) ? "Connected" : lastSeen(d))
                            .font(.caption).foregroundStyle(model.connected.contains(d.device.id) ? .green : .secondary)
                        Button("Forget") { confirmForget = d }
                    }
                }
                .frame(minHeight: 180)
            }
            .padding(.trailing)
            .frame(minWidth: 300)

            PairPanel().frame(minWidth: 320)
        }
        .confirmationDialog("Forget \(confirmForget?.device.name ?? "")?", isPresented: .constant(confirmForget != nil),
                            presenting: confirmForget) { d in
            Button("Forget", role: .destructive) { model.forget(d); confirmForget = nil }
            Button("Cancel", role: .cancel) { confirmForget = nil }
        } message: { _ in Text("The phone disconnects and has to pair again.") }
    }

    private func lastSeen(_ d: PairedDevice) -> String {
        guard let t = d.lastSeen else { return "Never connected" }
        return "Seen " + t.formatted(.relative(presentation: .named))
    }
}

struct PairPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Text("Pair a phone").font(.title3.bold())
            if let link = model.pairLink {
                if let img = model.qrImage(for: link.url) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 220, height: 220)
                        .padding(8).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Text("Open DockAssist on the phone and scan this code.").multilineTextAlignment(.center)
                VStack(spacing: 4) {
                    Text("Check code on the phone should read").font(.caption).foregroundStyle(.secondary)
                    Text(model.checkCodeText).font(.title2.monospaced().bold())
                }
                if let exp = model.pairExpires {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text("Expires in \(max(0, Int(exp.timeIntervalSinceNow))) s").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(link.hosts.isEmpty ? "No network address found: connect the Mac to Wi-Fi."
                     : "Addresses: \(link.hosts.joined(separator: ", ")) · port \(link.port)")
                    .font(.caption).foregroundStyle(link.hosts.isEmpty ? .orange : .secondary)
                HStack {
                    Button("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link.url, forType: .string)
                    }
                    Button("New code") { model.newPairing() }
                    Button("Done") { model.cancelPairing() }
                }
            } else {
                Image(systemName: "qrcode").font(.system(size: 64)).foregroundStyle(.secondary)
                Text("A pairing code works once and expires after five minutes.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Show pairing QR code") { model.newPairing() }.buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .padding()
    }
}

struct PermissionsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section(MacPermission.accessibility) {
                HStack {
                    Image(systemName: model.accessibility ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(model.accessibility ? .green : .orange)
                    Text(model.accessibility ? "Granted" : "Not granted")
                    Spacer()
                    if !model.accessibility { Button("Grant…") { model.requestAccessibility() } }
                }
                Text("Needed for key combos, typed text, media keys and Lock screen. Turn on DockAssist in System Settings › \(MacPermission.accessibilityPath).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Automation") {
                Text("The first time a key opens Terminal or iTerm, or Now Playing falls back to Music or Spotify, macOS asks whether DockAssist may control that app. If you denied it, allow it again here:")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Automation settings") { model.openPrivacy("Privacy_Automation") }
            }
        }
        .formStyle(.grouped)
    }
}

struct GeneralView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmReset = false
    @State private var adbFound: String?
    @State private var looking = true

    var body: some View {
        Form {
            Section("This Mac") {
                LabeledContent("Name", value: model.macName)
                LabeledContent("Check code", value: model.checkCodeText)
                LabeledContent("Certificate", value: String(model.fingerprint.prefix(32)) + "…")
                LabeledContent("Status", value: model.status)
            }
            Section("Network") {
                TextField("Port", value: $model.settings.port, format: .number.grouping(.never))
                TextField("Ping host", text: $model.settings.pingHost)
                Stepper("Count down \(model.settings.countdown) s before a rule or webhook switches a page",
                        value: $model.settings.countdown, in: 0...15)
            }
            Section {
                Toggle("Android phones over USB (adb reverse)", isOn: $model.settings.usbAndroid)
                if model.settings.usbAndroid {
                    TextField("adb (empty = find it)", text: $model.settings.adbPath)
                    LabeledContent("Using", value: adbFound ?? (looking ? "Looking…" : "adb not found"))
                }
                Toggle("iPhones over USB (usbmuxd)", isOn: $model.settings.usbIOS)
            } header: { Text("USB") } footer: {
                Text("Android needs adb (Android Studio's SDK, or brew install android-platform-tools) and USB debugging on the phone. DockAssist looks on your shell's PATH, ANDROID_HOME and ~/Library/Android/sdk; enter adb or the SDK folder if it's elsewhere. An iPhone needs to trust this Mac. Wi-Fi keeps working alongside.")
            }
            .task(id: model.settings.adbPath) {
                looking = true
                // The shell's PATH is read in the background at launch; give it a few seconds.
                for _ in 0..<20 where !ToolLocator.shellPathLoaded { try? await Task.sleep(for: .milliseconds(250)) }
                let setting = model.settings.adbPath
                adbFound = await Task.detached { USBService.adbPath(setting) }.value
                looking = false
            }
            Section {
                Toggle("Open DockAssist at login", isOn: Binding(get: { model.launchAtLogin },
                                                                  set: { model.setLaunchAtLogin($0) }))
                Button("Reset identity…", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings) { model.saveSettings() }
        .confirmationDialog("Reset this Mac's identity?", isPresented: $confirmReset) {
            Button("Reset and unpair all phones", role: .destructive) { model.resetIdentity() }
        } message: {
            Text("DockAssist makes a new certificate. Every paired phone is removed and has to pair again.")
        }
    }
}
