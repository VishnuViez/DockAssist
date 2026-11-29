import AppKit
import ApplicationServices
import Foundation

public struct ActionResult: Equatable, Sendable {
    public var ok: Bool
    public var output: String?
    public var error: String?

    public static func success(_ output: String? = nil) -> ActionResult { ActionResult(ok: true, output: output, error: nil) }
    public static func failure(_ error: String) -> ActionResult { ActionResult(ok: false, output: nil, error: error) }
}

/// Runs deck actions. The phone only ever sends an item ID; everything here comes from the Mac's own deck.
public final class ActionRunner: @unchecked Sendable {
    /// Overridable for tests: whether events may be posted (Accessibility).
    var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    var mediaSend: (Int32) -> Void = { MediaKeys.press($0) }
    var adapterSend: ((Int) -> Bool)?

    public init() {}

    /// Runs an action; `value` (from a dial or slider) replaces `{value}` in commands, text and URLs.
    public func run(_ action: DeckAction, value: Double?) async -> ActionResult {
        guard let value else { return await run(action) }
        let v = value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value)
        var a = action
        a.command = a.command?.replacingOccurrences(of: "{value}", with: v)
        a.text = a.text?.replacingOccurrences(of: "{value}", with: v)
        a.url = a.url?.replacingOccurrences(of: "{value}", with: v)
        a.args = a.args?.replacingOccurrences(of: "{value}", with: v)
        if a.type == .midi, a.cc != nil { a.velocity = Int(value.clamped(0, 127)) }
        a.steps = a.steps?.map { s in
            var s = s
            s.command = s.command?.replacingOccurrences(of: "{value}", with: v)
            s.text = s.text?.replacingOccurrences(of: "{value}", with: v)
            return s
        }
        return await run(a)
    }

    public func run(_ action: DeckAction) async -> ActionResult {
        switch action.type {
        case .midi:
            return MIDIOut.shared.send(channel: action.channel ?? 1, note: action.note, cc: action.cc,
                                       value: action.velocity ?? 127)
        case .osc:
            guard let host = action.host, let port = action.port, let addr = action.address else {
                return .failure("Set the OSC host, port and address.")
            }
            return OSC.send(host: host, port: UInt16(clamping: port), address: addr, args: action.args ?? "")
        case .sound:
            guard let f = action.file, !f.isEmpty else { return .failure("No sound file set.") }
            let url = URL(fileURLWithPath: Quoting.expandTilde(f))
            return await MainActor.run {
                guard let s = NSSound(contentsOf: url, byReference: true) else { return .failure("Can't play \(f).") }
                Self.sounds.append(s)
                Self.sounds.removeAll { !$0.isPlaying && $0 !== s }
                s.play()
                return .success()
            }
        case .openApp:
            guard let app = action.app, !app.isEmpty else { return .failure("No app set for this key.") }
            return await openApp(app)
        case .openURL:
            guard let s = action.url, let url = URL(string: s), let scheme = url.scheme?.lowercased(),
                  !scheme.isEmpty else { return .failure("Not a valid URL.") }
            let ok = await MainActor.run { NSWorkspace.shared.open(url) }
            return ok ? .success("Opened \(s)") : .failure("macOS could not open \(s).")
        case .newTerminal:
            return await newTerminal(app: action.app ?? "Terminal", dir: action.dir, command: action.command)
        case .keys:
            guard let s = action.combo, let combo = KeyCombo.parse(s) else {
                return .failure("“\(action.combo ?? "")” is not a key combination this Mac understands.")
            }
            return press(combo)
        case .text:
            return type(action.text ?? "")
        case .shell:
            guard let cmd = action.command, !cmd.isEmpty else { return .failure("No command set for this key.") }
            return await shell(cmd, timeout: action.timeout ?? 30)
        case .wait:
            try? await Task.sleep(nanoseconds: UInt64(max(0, action.waitMs ?? 0)) * 1_000_000)
            return .success()
        case .macro:
            var last = ActionResult.success()
            for step in action.steps ?? [] where step.type != .macro {
                last = await run(step)
                if !last.ok { return last }
            }
            return last
        case .builtin:
            return await builtin(action.name ?? "")
        }
    }

    // MARK: Individual actions

    private func openApp(_ app: String) async -> ActionResult {
        if app.hasPrefix("/") {
            return await process("/usr/bin/open", [app], timeout: 10, label: "Opened \(app)")
        }
        if app.contains("."), !app.contains(" "),
           let url = await MainActor.run(body: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) }) {
            return await process("/usr/bin/open", [url.path], timeout: 10, label: "Opened \(app)")
        }
        return await process("/usr/bin/open", ["-a", app], timeout: 10, label: "Opened \(app)")
    }

    public func newTerminal(app: String, dir: String?, command: String?) async -> ActionResult {
        switch app.lowercased() {
        case "iterm", "iterm2":
            return await osascript(TerminalScripts.iTerm(dir: dir, command: command), label: "Opened a new iTerm window")
        case "ghostty":
            var args = ["-na", "Ghostty", "--args"]
            if let dir, !dir.isEmpty { args.append("--working-directory=\(Quoting.expandTilde(dir))") }
            if let command, !command.isEmpty { args += ["-e", "/bin/zsh", "-lc", command] }
            return await process("/usr/bin/open", args, timeout: 10, label: "Opened a new Ghostty window")
        default:
            return await osascript(TerminalScripts.terminal(dir: dir, command: command),
                                   label: "Opened a new Terminal window")
        }
    }

    private func press(_ combo: KeyCombo) -> ActionResult {
        guard isTrusted() else { return .failure(Self.needsAccessibility) }
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: combo.keyCode, keyDown: down)
            e?.flags = combo.flags
            e?.post(tap: .cghidEventTap)
        }
        return .success()
    }

    private func type(_ text: String) -> ActionResult {
        guard isTrusted() else { return .failure(Self.needsAccessibility) }
        let src = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 20, units.count)])
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                chunk.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                e?.post(tap: .cghidEventTap)
            }
            i += 20
        }
        return .success()
    }

    func shell(_ command: String, timeout: Double) async -> ActionResult {
        await process("/bin/zsh", ["-lc", command], timeout: timeout, label: nil)
    }

    @MainActor static var sounds: [NSSound] = []

    /// Every built-in action, with a title for the Mac's deck editor.
    public static let builtins: [(String, String)] = [
        ("missionControl", "Mission Control"), ("appExpose", "App windows (App Exposé)"), ("showDesktop", "Show desktop"),
        ("launchpad", "Apps (Launchpad)"), ("spaceLeft", "Space left"), ("spaceRight", "Space right"),
        ("lockScreen", "Lock screen"), ("sleepDisplay", "Display off"), ("screenSaver", "Screen saver"),
        ("sleep", "Sleep"), ("restart", "Restart"), ("shutdown", "Shut down"), ("logout", "Log out"),
        ("mute", "Mute output"), ("volumeUp", "Volume up"), ("volumeDown", "Volume down"),
        ("playPause", "Play / pause"), ("next", "Next track"), ("previous", "Previous track"),
        ("brightnessUp", "Brightness up"), ("brightnessDown", "Brightness down"),
        ("keyboardLightUp", "Keyboard light up"), ("keyboardLightDown", "Keyboard light down"),
        ("micToggle", "Microphone on / off"), ("micMute", "Microphone off"), ("micUnmute", "Microphone on"),
        ("emergencyMute", "Mute everything"), ("meetingMute", "Meeting: mute"), ("meetingVideo", "Meeting: camera"),
        ("meetingLeave", "Meeting: leave"), ("meetingHand", "Meeting: raise hand"),
        ("minimize", "Minimize window"), ("fullscreen", "Full screen"), ("closeWindow", "Close window"),
        ("hideApp", "Hide app"), ("quitApp", "Quit app"), ("nextWindow", "Next window"), ("appSwitcher", "Next app"),
        ("spotifyShuffle", "Spotify shuffle"), ("spotifyRepeat", "Spotify repeat"), ("emptyTrash", "Empty Trash"),
    ]

    private func combo(_ s: String) -> ActionResult {
        guard let c = KeyCombo.parse(s) else { return .failure("Bad key combination \(s).") }
        return press(c)
    }

    /// The app in front, for meeting shortcuts.
    private func frontApp() async -> String {
        await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
    }

    /// Meeting apps: picks the shortcut for the meeting app in front (or running).
    private func meeting(_ what: String) async -> ActionResult {
        let front = await frontApp()
        let running = runningProcessNames()
        let zoom = front.contains("zoom") || (!front.contains("teams") && (running.contains("CptHost") || running.contains("zoom.us")))
        let teams = front.contains("teams") || running.contains("MSTeams")
        let combos: [String: (String, String, String)] = [
            "mute": ("cmd+shift+a", "cmd+shift+m", "cmd+d"),
            "video": ("cmd+shift+v", "cmd+shift+o", "cmd+e"),
            "leave": ("cmd+w", "cmd+shift+h", "cmd+w"),
            "hand": ("option+y", "cmd+shift+k", "ctrl+cmd+h"),
        ]
        guard let c = combos[what] else { return .failure("Unknown meeting action.") }
        if zoom { await activate("us.zoom.xos"); return combo(c.0) }
        if teams { await activate(front.contains("teams") ? front : "com.microsoft.teams2"); return combo(c.1) }
        // Google Meet and others in the browser in front.
        return combo(c.2)
    }

    private func activate(_ bundle: String) async {
        await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.activate()
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    /// The Dock's own notifications for gestures without an app (undocumented, with key-combo fallbacks).
    private func dock(_ notification: String) -> Bool {
        typealias F = @convention(c) (CFString, Int32) -> Void
        guard let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let sym = dlsym(h, "CoreDockSendNotification") else { return false }
        unsafeBitCast(sym, to: F.self)(notification as CFString, 0)
        return true
    }

    func builtin(_ name: String) async -> ActionResult {
        switch name {
        case "appExpose":
            return dock("com.apple.expose.front.awake") ? .success() : combo("ctrl+down")
        case "showDesktop":
            return dock("com.apple.showdesktop.awake") ? .success() : combo("f11")
        case "launchpad":
            return await process("/usr/bin/open", ["-a", "Launchpad"], timeout: 10, label: "Apps")
                .ok ? .success() : await process("/usr/bin/open", ["-a", "Apps"], timeout: 10, label: "Apps")
        case "spaceLeft": return combo("ctrl+left")
        case "spaceRight": return combo("ctrl+right")
        case "screenSaver":
            return await process("/usr/bin/open", ["-a", "ScreenSaverEngine"], timeout: 10, label: "Screen saver")
        case "sleep":
            return await process("/usr/bin/pmset", ["sleepnow"], timeout: 10, label: "Sleeping")
        case "restart", "shutdown", "logout":
            let ev = ["restart": "restart", "shutdown": "shut down", "logout": "log out"][name]!
            return await osascript("tell application \"System Events\" to \(ev)", label: "OK")
        case "brightnessUp": guard isTrusted() else { return .failure(Self.needsAccessibility) }; mediaSend(MediaKeys.brightnessUp); return .success()
        case "brightnessDown": guard isTrusted() else { return .failure(Self.needsAccessibility) }; mediaSend(MediaKeys.brightnessDown); return .success()
        case "keyboardLightUp": guard isTrusted() else { return .failure(Self.needsAccessibility) }; mediaSend(MediaKeys.illuminationUp); return .success()
        case "keyboardLightDown": guard isTrusted() else { return .failure(Self.needsAccessibility) }; mediaSend(MediaKeys.illuminationDown); return .success()
        case "micToggle":
            let m = AudioDevices.mic()?.muted ?? false
            return AudioDevices.setMic(muted: !m) ? .success(m ? "Microphone on" : "Microphone off") : .failure("This microphone can't be muted.")
        case "micMute": return AudioDevices.setMic(muted: true) ? .success("Microphone off") : .failure("This microphone can't be muted.")
        case "micUnmute": return AudioDevices.setMic(muted: false) ? .success("Microphone on") : .failure("This microphone can't be muted.")
        case "emergencyMute":
            _ = SystemVolume.set(muted: true)
            _ = AudioDevices.setMic(muted: true)
            return .success("Everything muted")
        case "meetingMute": return await meeting("mute")
        case "meetingVideo": return await meeting("video")
        case "meetingLeave": return await meeting("leave")
        case "meetingHand": return await meeting("hand")
        case "minimize": return combo("cmd+m")
        case "fullscreen": return combo("ctrl+cmd+f")
        case "closeWindow": return combo("cmd+w")
        case "hideApp": return combo("cmd+h")
        case "quitApp": return combo("cmd+q")
        case "nextWindow": return combo("cmd+`")
        case "appSwitcher": return combo("cmd+tab")
        case "spotifyShuffle":
            return await osascript("tell application \"Spotify\" to set shuffling to not shuffling", label: "Shuffle")
        case "spotifyRepeat":
            return await osascript("tell application \"Spotify\" to set repeating to not repeating", label: "Repeat")
        case "emptyTrash":
            return await osascript("tell application \"Finder\" to empty trash", label: "Trash emptied")
        case "missionControl":
            return await process("/usr/bin/open", ["-a", "Mission Control"], timeout: 10, label: "Mission Control")
        case "lockScreen":
            return press(KeyCombo(keyCode: 0x0C, flags: [.maskControl, .maskCommand]))  // ctrl+cmd+Q
        case "sleepDisplay":
            return await process("/usr/bin/pmset", ["displaysleepnow"], timeout: 10, label: "Display off")
        case "mute":
            guard let v = SystemVolume.read() else { return .failure("No output device.") }
            return SystemVolume.set(muted: !v.muted) ? .success(v.muted ? "Unmuted" : "Muted")
                : .failure("This output device has no mute control.")
        case "volumeUp", "volumeDown":
            guard let v = SystemVolume.read() else { return .failure("No output device.") }
            let level = v.level + (name == "volumeUp" ? 0.0625 : -0.0625)
            return SystemVolume.set(level: level) ? .success() : .failure("This output device has no volume control.")
        case "playPause": return media("toggle")
        case "next": return media("next")
        case "previous": return media("prev")
        default: return .failure("Unknown built-in action “\(name)”.")
        }
    }

    /// Media control: media keys when Accessibility is granted, otherwise MediaRemote through the adapter.
    public func media(_ cmd: String) -> ActionResult {
        let key: Int32
        let mr: Int  // MRCommand: 0 play, 1 pause, 2 toggle, 4 next, 5 previous
        switch cmd {
        case "play": key = MediaKeys.play; mr = 0
        case "pause": key = MediaKeys.play; mr = 1
        case "toggle": key = MediaKeys.play; mr = 2
        case "next": key = MediaKeys.next; mr = 4
        case "prev", "previous": key = MediaKeys.previous; mr = 5
        default: return .failure("Unknown media command “\(cmd)”.")
        }
        if isTrusted() { mediaSend(key); return .success() }
        if let adapterSend, adapterSend(mr) { return .success() }
        return .failure(Self.needsAccessibility)
    }

    static let needsAccessibility =
        "DockAssist needs the \(MacPermission.accessibility) permission on the Mac (System Settings › \(MacPermission.accessibilityPath))."

    // MARK: Processes

    private func osascript(_ script: String, label: String) async -> ActionResult {
        let r = await process("/usr/bin/osascript", ["-e", script], timeout: 20, label: label)
        if !r.ok, let e = r.error, e.contains("-1743") || e.localizedCaseInsensitiveContains("not authorized") {
            return .failure("Allow DockAssist to control this app in System Settings › Privacy & Security › Automation.")
        }
        return r
    }

    func process(_ exe: String, _ args: [String], timeout: Double, label: String?) async -> ActionResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                let out = Pipe()
                p.standardOutput = out
                p.standardError = out
                p.standardInput = FileHandle.nullDevice
                var collected = Data()
                let lock = NSLock()
                out.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    lock.withLock { if collected.count < 64_000 { collected.append(d) } }
                }
                do { try p.run() } catch {
                    cont.resume(returning: .failure("Could not start \(exe): \(error.localizedDescription)"))
                    return
                }
                let deadline = DispatchTime.now() + timeout
                let timer = DispatchSource.makeTimerSource(queue: .global())
                timer.schedule(deadline: deadline)
                var timedOut = false
                timer.setEventHandler { if p.isRunning { timedOut = true; p.terminate() } }
                timer.resume()
                p.waitUntilExit()
                timer.cancel()
                out.fileHandleForReading.readabilityHandler = nil
                let rest = out.fileHandleForReading.readDataToEndOfFile()
                let text = lock.withLock { () -> String in
                    collected.append(rest)
                    return String(decoding: collected, as: UTF8.self)
                }
                let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(2000))
                if timedOut {
                    cont.resume(returning: .failure("Stopped after \(Int(timeout)) s.\(trimmed.isEmpty ? "" : "\n" + trimmed)"))
                } else if p.terminationStatus == 0 {
                    cont.resume(returning: .success(label ?? (trimmed.isEmpty ? nil : trimmed)))
                } else {
                    cont.resume(returning: ActionResult(ok: false, output: nil,
                        error: trimmed.isEmpty ? "Exited with status \(p.terminationStatus)." : trimmed))
                }
            }
        }
    }
}

/// What System Settings calls the permission to post keys and control the Mac: macOS 27 renamed Accessibility to
/// "Device Control and Data Access" (still under Privacy & Security).
public enum MacPermission {
    public static let accessibility: String =
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
            ? "Device Control and Data Access" : "Accessibility"
    public static var accessibilityPath: String { "Privacy & Security › \(accessibility)" }
}
