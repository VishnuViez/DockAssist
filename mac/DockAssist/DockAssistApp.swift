import DockAssistCore
import SwiftUI

@main
struct DockAssistApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            Image(systemName: model.connected.isEmpty ? "rectangle.on.rectangle" : "rectangle.on.rectangle.fill")
        }
        .menuBarExtraStyle(.window)

        Window("DockAssist", id: "settings") {
            SettingsView().environmentObject(model).frame(minWidth: 720, minHeight: 520)
        }
        .windowResizability(.contentSize)
    }
}

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(model.listening ? Color.green : Color.orange).frame(width: 8, height: 8)
                Text("DockAssist").font(.headline)
                Spacer()
                Text(checkCode(fingerprint: model.fingerprint)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary)
            if !model.devices.isEmpty {
                Divider()
                ForEach(model.devices, id: \.device.id) { d in
                    HStack {
                        Image(systemName: d.device.platform == "ios" ? "iphone" : "smartphone")
                        Text(d.device.name)
                        Spacer()
                        Text(model.connected.contains(d.device.id) ? "Connected" : "Offline")
                            .font(.caption).foregroundStyle(model.connected.contains(d.device.id) ? .green : .secondary)
                    }
                }
            }
            if !model.accessibility {
                Divider()
                Label("Keys and media buttons need \(MacPermission.accessibility)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
            Button("Pair a phone…") { model.newPairing(); open(tab: .phones) }
            Button("Control Deck keys…") { open(tab: .deck) }
            Button("Settings…") { open(tab: .general) }
            Divider()
            Button("Quit DockAssist") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .padding(14)
        .frame(width: 300)
    }

    private func open(tab: SettingsTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab")
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }
}
