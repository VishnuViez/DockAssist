import AppKit
import DockAssistCore
import SwiftUI

/// What phones may do on this Mac, and battery care.
struct ControlsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Move the pointer (Trackpad widget)", isOn: $model.settings.allowMouse)
                Toggle("Type text and press editing keys (Dictation widget)", isOn: $model.settings.allowTyping)
                Toggle("Sleep, restart and shut down (hold-to-confirm Power buttons)", isOn: $model.settings.allowPower)
                Toggle("End processes (Processes widget)", isOn: $model.settings.allowKill)
                Toggle("Start and stop containers (Docker widget)", isOn: $model.settings.allowDocker)
                Toggle("Start Steam games (Steam library widget)", isOn: $model.settings.allowSteamLaunch)
            } header: { Text("Phones may") } footer: {
                Text("Each is off until you turn it on. Phones only ever send IDs and names; what a key or action does is decided here.")
            }
            Section {
                Toggle("Keep the phone's battery between two levels", isOn: $model.settings.careEnabled)
                Stepper("Turn power on at \(model.settings.careLow) %", value: $model.settings.careLow, in: 10...90, step: 5)
                Stepper("Turn power off at \(model.settings.careHigh) %", value: $model.settings.careHigh, in: 20...100, step: 5)
                KeyPicker(title: "Power on key", selection: $model.settings.careOnKey)
                KeyPicker(title: "Power off key", selection: $model.settings.careOffKey)
            } header: { Text("Battery care") } footer: {
                Text("Phones can't stop charging by themselves, so DockAssist runs one of your keys to switch the power where it comes from — a smart plug through a shell command, or a USB hub port with uhubctl.")
            }
            Section("App console") { AppProfilesEditor() }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings) { model.saveSettings() }
    }
}

struct KeyPicker: View {
    @EnvironmentObject var model: AppModel
    let title: String
    @Binding var selection: String

    var body: some View {
        Picker(title, selection: $selection) {
            Text("None").tag("")
            ForEach(model.deck) { Label($0.label, systemImage: DeckIcons.symbol($0.icon) ?? "square").tag($0.id) }
        }
    }
}

/// Keys shown by the App console widget while an app is in front.
struct AppProfilesEditor: View {
    @EnvironmentObject var model: AppModel
    @State private var newApp = ""

    var body: some View {
        ForEach(model.settings.appProfiles.keys.sorted(), id: \.self) { bundle in
            VStack(alignment: .leading) {
                HStack {
                    Text(appName(bundle)).bold()
                    Text(bundle).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) { model.settings.appProfiles[bundle] = nil } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.deck) { item in
                            let on = model.settings.appProfiles[bundle]?.contains(item.id) == true
                            Button {
                                var l = model.settings.appProfiles[bundle] ?? []
                                if on { l.removeAll { $0 == item.id } } else { l.append(item.id) }
                                model.settings.appProfiles[bundle] = l
                            } label: {
                                Label(item.label, systemImage: DeckIcons.symbol(item.icon) ?? "square")
                            }
                            .buttonStyle(.bordered).tint(on ? .accentColor : .gray)
                        }
                    }
                }
            }
        }
        HStack {
            Picker("Add an app", selection: $newApp) {
                Text("Choose…").tag("")
                Text("Any other app (*)").tag("*")
                ForEach(runningApps, id: \.0) { Text($0.1).tag($0.0) }
            }
            Button("Add") {
                if !newApp.isEmpty, model.settings.appProfiles[newApp] == nil { model.settings.appProfiles[newApp] = [] }
                newApp = ""
            }.disabled(newApp.isEmpty)
        }
    }

    private var runningApps: [(String, String)] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }.sorted { $0.1 < $1.1 }
    }

    private func appName(_ bundle: String) -> String {
        if bundle == "*" { return "Any other app" }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
        return FileManager.default.displayName(atPath: url.path)
    }
}

/// AI quotas, GitHub, llama-swap and Claude Code permission prompts.
struct AIView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Claude plan limits (uses the Claude Code CLI's sign-in)", isOn: $model.settings.claudeQuotas)
                Toggle("Codex limits (from Codex's session logs)", isOn: $model.settings.codexQuotas)
            } header: { Text("AI quotas") } footer: {
                Text("Claude limits are read with the token the claude command stores in your keychain and sent only to api.anthropic.com. CodexBar's CLI adds more providers when it's installed.")
            }
            Section("Sessions") {
                Toggle("Show the last messages of a Claude Code session on the phone", isOn: $model.settings.showConversation)
            }
            Section {
                Toggle("Answer Claude Code permission prompts from the phone", isOn: Binding(
                    get: { model.settings.prompts }, set: { model.setPrompts($0) }))
                Stepper("Wait up to \(model.settings.promptTimeout) s for an answer", value: $model.settings.promptTimeout, in: 15...600, step: 15)
                if let e = model.promptError { Text(e).foregroundStyle(.red).font(.caption) }
            } header: { Text("Permission prompts") } footer: {
                Text("Adds a PermissionRequest hook to ~/.claude/settings.json (a backup is kept next to it). While it waits, the terminal shows the prompt only after the phone answers or the time is up.")
            }
            Section {
                Toggle("GitHub reviews and CI (uses the gh command's sign-in)", isOn: $model.settings.githubEnabled)
                TextField("llama-swap address", text: $model.settings.llamaSwapURL, prompt: Text("http://127.0.0.1:8080"))
            } header: { Text("Code") }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings) { model.saveSettings() }
    }
}

/// Home Assistant, OBS, Discord, MQTT, webhooks, feeds, photos, cameras and radio.
struct IntegrationsView: View {
    @EnvironmentObject var model: AppModel
    @State private var discordStatus = ""

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $model.settings.haURL, prompt: Text("http://homeassistant.local:8123"))
                SecureField("Long-lived access token", text: $model.settings.haToken)
                TextEditor(text: $model.settings.haEntities).font(.body.monospaced()).frame(height: 70)
            } header: { Text("Home Assistant") } footer: {
                Text("Entities the phone may see and switch, one per line; * matches anything (light.*, switch.desk_lamp). The token stays on this Mac.")
            }
            Section("OBS Studio") {
                Toggle("Connect to obs-websocket", isOn: $model.settings.obsEnabled)
                TextField("Address", text: $model.settings.obsURL)
                SecureField("Password", text: $model.settings.obsPassword)
            }
            Section {
                Toggle("Discord voice controls", isOn: $model.settings.discordEnabled)
                TextField("Application ID", text: $model.settings.discordClientId)
                SecureField("Client secret", text: $model.settings.discordClientSecret)
                HStack {
                    Button("Connect…") { Task { discordStatus = await model.connectDiscord() } }
                        .disabled(model.settings.discordClientId.isEmpty || model.settings.discordClientSecret.isEmpty)
                    Text(discordStatus).font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Discord") } footer: {
                Text("Create an application at discord.com/developers, add http://127.0.0.1 as a redirect and yourself as a tester; Discord asks you to approve DockAssist once.")
            }
            Section {
                Toggle("Connect to an MQTT broker", isOn: $model.settings.mqttEnabled)
                TextField("Broker", text: $model.settings.mqttHost, prompt: Text("homeassistant.local"))
                TextField("Port", value: $model.settings.mqttPort, format: .number.grouping(.never))
                Toggle("TLS", isOn: $model.settings.mqttTLS)
                TextField("User name", text: $model.settings.mqttUser)
                SecureField("Password", text: $model.settings.mqttPassword)
                TextEditor(text: $model.settings.mqttTopics).font(.body.monospaced()).frame(height: 54)
                Toggle("Publish this Mac's state and take keys on dockassist/\(model.macId)/…", isOn: $model.settings.mqttPublish)
            } header: { Text("MQTT") } footer: {
                Text("Messages on the topics listed (one per line, + and # allowed) become pushed values with the topic as key. With publishing on: …/state every 10 s, …/run takes a key ID, …/goto a page.")
            }
            Section {
                TextField("Port", value: $model.settings.webhookPort, format: .number.grouping(.never))
                Toggle("Accept webhooks from other machines (HTTPS on port \(model.settings.webhookPort + 1), with the key)", isOn: $model.settings.webhookLAN)
                HStack {
                    Text("Key").foregroundStyle(.secondary)
                    Text(model.settings.webhookKey).font(.caption.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(model.settings.webhookKey, forType: .string) }
                    Button("New key") { model.settings.webhookKey = randomHex(16) }
                }
                Text("curl -X POST http://127.0.0.1:\(model.settings.webhookPort)/push/temperature -d 21.5")
                    .font(.caption.monospaced()).textSelection(.enabled)
            } header: { Text("Webhooks") } footer: {
                Text("POST /push/<key>, /notify, /goto/<page>, /run/<key id>, /refresh; GET /push. From this Mac no key is needed.")
            }
            Section {
                TextEditor(text: $model.settings.feeds).font(.body.monospaced()).frame(height: 90)
                Toggle("Open articles on the Mac when tapped", isOn: $model.settings.feedsOpenOnMac)
            } header: { Text("News feeds") } footer: { Text("One per line: Category | Name | URL, or Name | URL.") }
            Section("Photo frame") {
                HStack {
                    TextField("Folder", text: $model.settings.photosFolder)
                    Button("Choose…") { if let p = chooseFolder() { model.settings.photosFolder = p } }
                }
            }
            Section {
                TextEditor(text: $model.settings.cameras).font(.body.monospaced()).frame(height: 54)
                TextField("ffmpeg (empty = find it)", text: $model.settings.ffmpegPath)
            } header: { Text("IP cameras") } footer: {
                Text("One per line: Name | rtsp://user:password@192.168.1.20:554/… [| udp] [| fps 1–10]. Needs ffmpeg (brew install ffmpeg); a camera streams only while a phone shows it.")
            }
            Section {
                TextEditor(text: $model.settings.stations).font(.body.monospaced()).frame(height: 54)
            } header: { Text("Radio stations") } footer: { Text("Your own stations, one per line: Name | https://… (shown before the built-in ones).") }
        }
        .formStyle(.grouped)
        .onChange(of: model.settings) { model.saveSettings() }
    }

    private func chooseFolder() -> String? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        return p.runModal() == .OK ? p.url?.path : nil
    }
}

/// When → then rules.
struct RulesView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: String?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading) {
                List(selection: $selection) {
                    ForEach(model.settings.rules) { r in
                        HStack {
                            Image(systemName: r.enabled ? "bolt.fill" : "bolt.slash").foregroundStyle(r.enabled ? .yellow : .secondary)
                            Text(r.name)
                        }.tag(r.id)
                    }
                    .onMove { model.settings.rules.move(fromOffsets: $0, toOffset: $1) }
                }
                HStack {
                    Menu("Add") {
                        Button("Empty rule") { add(Rule()) }
                        Divider()
                        ForEach(Rule.examples, id: \.name) { ex in Button(ex.name) { add(ex) } }
                    }
                    Button(role: .destructive) {
                        model.settings.rules.removeAll { $0.id == selection }
                        selection = nil
                    } label: { Image(systemName: "minus") }.disabled(selection == nil)
                }
            }
            .frame(minWidth: 220)

            if let i = model.settings.rules.firstIndex(where: { $0.id == selection }) {
                RuleEditor(rule: $model.settings.rules[i]).frame(minWidth: 380)
            } else {
                Text("Rules let the panel react to what happens on the Mac: show a page when Claude needs you, a notification when CI fails, the night screen when you're away.")
                    .foregroundStyle(.secondary).padding().frame(minWidth: 380)
            }
        }
        .onChange(of: model.settings) { model.saveSettings() }
    }

    private func add(_ r: Rule) {
        var r = r
        r.id = randomHex(4)
        model.settings.rules.append(r)
        selection = r.id
    }
}

struct RuleEditor: View {
    @EnvironmentObject var model: AppModel
    @Binding var rule: Rule

    var body: some View {
        Form {
            TextField("Name", text: $rule.name)
            Toggle("On", isOn: $rule.enabled)
            Section("When") {
                Picker("Condition", selection: $rule.when) { ForEach(Rule.conditions, id: \.0) { Text($0.1).tag($0.0) } }
                TextField("Value or filter", text: $rule.arg, prompt: Text(hint))
                Stepper("Lasts at least \(rule.lasts) s", value: $rule.lasts, in: 0...3600, step: 5)
                TextField("Days (1 = Monday … 7; empty = every day)", text: $rule.days)
                TextField("Hours (09:00-18:00; empty = all day)", text: $rule.hours)
            }
            Section("Then") {
                Picker("Action", selection: $rule.then) { ForEach(Rule.actions, id: \.0) { Text($0.1).tag($0.0) } }
                if rule.then == "runKey" { KeyPicker(title: "Key", selection: $rule.target) }
                else if rule.then != "night" {
                    TextField(rule.then == "page" ? "Page id or name" : rule.then == "push" ? "key=value" : "Text ({detail} = what happened)",
                              text: $rule.target)
                }
                Toggle("Only while it lasts (go back afterwards)", isOn: $rule.whileActive)
                Stepper("Rest \(rule.rest) s before acting again", value: $rule.rest, in: 0...86400, step: 30)
                Stepper("Priority \(rule.priority)", value: $rule.priority, in: -5...5)
            }
            Button("Test now") { model.hub?.services.rules.test(rule) }
        }
        .formStyle(.grouped)
    }

    private var hint: String {
        switch rule.when {
        case "sessionWaiting", "sessionBusy": return "project filter (regex), optional"
        case "mediaPlaying": return "Spotify|Music (optional)"
        case "appRunning", "appFront": return "zoom|Teams|obs"
        case "calendarEvent": return "title filter, optional"
        case "cpuAbove", "quotaAbove": return "90"
        case "tempAbove": return "85"
        case "phoneTemp": return "40"
        case "away": return "minutes, e.g. 10"
        case "timeBetween": return "22:00-07:00"
        case "pushValue": return "doorbell == ring, temperature > 30"
        case "pushStale": return "sensor 300"
        case "batteryLow": return "15"
        case "netSlow": return "ping above (ms), default 300"
        default: return ""
        }
    }
}
