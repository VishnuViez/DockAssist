import DockAssistCore
import SwiftUI

struct DeckEditor: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: String?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading) {
                List(selection: $selection) {
                    ForEach(model.deck) { item in
                        HStack {
                            DeckKeyIcon(item: item, size: 22)
                            Text(item.label)
                            Spacer()
                            Text(item.action.type.title).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(item.id)
                    }
                    .onMove { from, to in model.deck.move(fromOffsets: from, toOffset: to); model.saveDeck() }
                }
                HStack {
                    Button { model.addItem(); selection = model.deck.last?.id } label: { Image(systemName: "plus") }
                    Button {
                        model.deck.removeAll { $0.id == selection }
                        model.saveDeck()
                        selection = nil
                    } label: { Image(systemName: "minus") }.disabled(selection == nil)
                    Spacer()
                    Text("Drag to reorder").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 240)

            if let idx = model.deck.firstIndex(where: { $0.id == selection }) {
                ItemEditor(item: $model.deck[idx]).id(model.deck[idx].id)
            } else {
                VStack {
                    Text("Select a key to edit it.").foregroundStyle(.secondary)
                    Text("Phones only send a key's ID; what it does is defined here and never leaves the Mac.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct ItemEditor: View {
    @EnvironmentObject var model: AppModel
    @Binding var item: DeckItem
    @State private var result: ActionResult?
    @State private var running = false
    @State private var pickingIcon = false

    var body: some View {
        Form {
            Section("Key") {
                TextField("Label", text: $item.label)
                LabeledContent("Icon") {
                    Button { pickingIcon = true } label: { DeckKeyIcon(item: item, size: 28) }
                        .buttonStyle(.plain)
                        .popover(isPresented: $pickingIcon, arrowEdge: .bottom) {
                            IconGrid(selection: Binding(get: { item.icon }, set: { item.icon = $0; item.emoji = nil }))
                        }
                }
                ColorPicker("Colour", selection: Binding(
                    get: { Color(hex: item.color ?? "#3A5A8C") },
                    set: { item.color = $0.hexString }), supportsOpacity: false)
            }
            Section("Action") {
                ActionFields(action: $item.action)
            }
            Section {
                HStack {
                    Button(running ? "Running…" : "Test on this Mac") {
                        running = true
                        Task { result = await model.test(item); running = false }
                    }.disabled(running)
                    if let r = result {
                        Text(r.ok ? (r.output ?? "Done") : (r.error ?? "Failed"))
                            .font(.caption).foregroundStyle(r.ok ? Color.green : Color.red).lineLimit(3)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: item) { model.saveDeck() }
    }
}

struct ActionFields: View {
    @Binding var action: DeckAction

    private func text(_ title: String, _ kp: WritableKeyPath<DeckAction, String?>, prompt: String = "") -> some View {
        TextField(title, text: Binding(get: { action[keyPath: kp] ?? "" },
                                       set: { action[keyPath: kp] = $0.isEmpty ? nil : $0 }), prompt: Text(prompt))
    }

    var body: some View {
        Picker("Does", selection: $action.type) {
            ForEach(DeckAction.Kind.allCases.filter { $0 != .wait }, id: \.self) { Text($0.title).tag($0) }
        }
        switch action.type {
        case .openApp: text("App", \.app, prompt: "Safari, com.apple.Notes or /Applications/…")
        case .openURL: text("URL", \.url, prompt: "https://…")
        case .newTerminal:
            Picker("Terminal", selection: Binding(get: { action.app ?? "Terminal" }, set: { action.app = $0 })) {
                Text("Terminal").tag("Terminal"); Text("iTerm2").tag("iTerm"); Text("Ghostty").tag("Ghostty")
            }
            text("Folder", \.dir, prompt: "~/Projects")
            text("Then run", \.command, prompt: "claude")
        case .keys: text("Keys", \.combo, prompt: "cmd+shift+4")
        case .text: text("Text", \.text)
        case .shell:
            text("Command (zsh)", \.command, prompt: "open -a Calendar")
            TextField("Stop after (s)", value: Binding(get: { action.timeout ?? 30 }, set: { action.timeout = $0 }),
                      format: .number)
        case .builtin:
            Picker("Built-in", selection: Binding(get: { action.name ?? "missionControl" }, set: { action.name = $0 })) {
                ForEach(Self.builtins, id: \.0) { Text($0.1).tag($0.0) }
            }
        case .macro:
            MacroSteps(steps: Binding(get: { action.steps ?? [] }, set: { action.steps = $0 }))
        case .wait:
            EmptyView()
        case .midi:
            int("Channel (1–16)", \.channel, 1)
            int("Note (0–127, or leave empty)", \.note, nil)
            int("Control change (0–127)", \.cc, nil)
            int("Velocity / value", \.velocity, 127)
            Text("Sent from the virtual MIDI source “DockAssist” and to every MIDI destination. A dial sends its number as the value.")
                .font(.caption).foregroundStyle(.secondary)
        case .osc:
            text("Host", \.host, prompt: "127.0.0.1")
            int("Port", \.port, 8000)
            text("Address", \.address, prompt: "/scene/1")
            text("Arguments", \.args, prompt: "1 0.5 text  ({value} = a dial's number)")
        case .sound:
            text("Sound file", \.file, prompt: "~/Music/airhorn.mp3")
        }
        if [.shell, .text, .openURL, .osc].contains(action.type) {
            Text("{value} is replaced by the number from a Dial widget.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func int(_ title: String, _ kp: WritableKeyPath<DeckAction, Int?>, _ placeholder: Int?) -> some View {
        TextField(title, text: Binding(get: { action[keyPath: kp].map(String.init) ?? "" },
                                       set: { action[keyPath: kp] = Int($0) }),
                  prompt: Text(placeholder.map(String.init) ?? ""))
    }

    static let builtins = ActionRunner.builtins
}

struct MacroSteps: View {
    @Binding var steps: [DeckAction]

    var body: some View {
        ForEach(steps.indices, id: \.self) { i in
            HStack(alignment: .top) {
                Text("\(i + 1).").foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    if steps[i].type == .wait {
                        TextField("Wait (ms)", value: Binding(get: { steps[i].waitMs ?? 500 }, set: { steps[i].waitMs = $0 }),
                                  format: .number)
                    } else {
                        ActionFields(action: $steps[i])
                    }
                }
                Button(role: .destructive) { steps.remove(at: i) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
        }
        HStack {
            Button("Add step") { steps.append(DeckAction(type: .keys, combo: "cmd+space")) }
            Button("Add wait") { steps.append(DeckAction(type: .wait, waitMs: 500)) }
        }
    }
}

extension DeckAction.Kind {
    var title: String {
        switch self {
        case .openApp: "Open app"
        case .openURL: "Open URL or file"
        case .newTerminal: "New terminal window"
        case .keys: "Press keys"
        case .text: "Type text"
        case .shell: "Run a command"
        case .macro: "Macro"
        case .wait: "Wait"
        case .builtin: "Built-in"
        case .midi: "Send MIDI"
        case .osc: "Send OSC"
        case .sound: "Play a sound"
        }
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt64(s, radix: 16) ?? 0x3A5A8C
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255),
                      Int(c.blueComponent * 255))
    }
}

/// A key's icon on its colour, as the phone shows it.
struct DeckKeyIcon: View {
    let item: DeckItem
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26).fill(Color(hex: item.color ?? "#3A5A8C"))
            if let symbol = DeckIcons.symbol(item.icon) {
                Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            } else if let e = item.emoji, !e.isEmpty {
                Text(e).font(.system(size: size * 0.5))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Every icon a key can use.
struct IconGrid: View {
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 9), spacing: 6) {
                ForEach(DeckIcons.all, id: \.name) { icon in
                    Button { selection = icon.name; dismiss() } label: {
                        Image(systemName: icon.symbol).font(.system(size: 15))
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 7)
                                .fill(selection == icon.name ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(icon.name.replacingOccurrences(of: "_", with: " "))
                }
            }
            .padding(12)
        }
        .frame(width: 9 * 40 + 18, height: 300)
    }
}
