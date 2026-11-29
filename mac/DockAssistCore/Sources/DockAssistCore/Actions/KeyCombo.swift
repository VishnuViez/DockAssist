import CoreGraphics
import Foundation

/// A parsed key combination such as `cmd+shift+4` or `ctrl+opt+left`.
public struct KeyCombo: Equatable, Sendable {
    public var keyCode: CGKeyCode
    public var flags: CGEventFlags

    public static func parse(_ s: String) -> KeyCombo? {
        let parts = s.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, !keyName.isEmpty else { return nil }
        var flags = CGEventFlags()
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "opt", "option", "alt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: return nil
            }
        }
        guard let code = keyCodes[keyName] else { return nil }
        return KeyCombo(keyCode: code, flags: flags)
    }

    /// US-layout virtual key codes (kVK_* from Carbon's Events.h).
    static let keyCodes: [String: CGKeyCode] = {
        var m: [String: CGKeyCode] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08,
            "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "1": 0x12,
            "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18, "9": 0x19, "7": 0x1A, "-": 0x1B,
            "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25,
            "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29, "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E,
            ".": 0x2F, "`": 0x32,
            "return": 0x24, "enter": 0x24, "tab": 0x30, "space": 0x31, "delete": 0x33, "backspace": 0x33,
            "escape": 0x35, "esc": 0x35, "forwarddelete": 0x75, "home": 0x73, "end": 0x77, "pageup": 0x74,
            "pagedown": 0x79, "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        ]
        let fkeys: [CGKeyCode] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F,
                                  0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
        for (i, code) in fkeys.enumerated() { m["f\(i + 1)"] = code }
        return m
    }()
}

enum Quoting {
    /// Single-quotes a string for zsh.
    static func shell(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Escapes a string for an AppleScript string literal.
    static func appleScript(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func expandTilde(_ path: String) -> String { (path as NSString).expandingTildeInPath }
}

public enum TerminalScripts {
    /// The shell line typed into a new terminal window: `cd <dir>` and/or the command.
    public static func shellLine(dir: String?, command: String?) -> String {
        var parts: [String] = []
        if let dir, !dir.isEmpty { parts.append("cd \(Quoting.shell(Quoting.expandTilde(dir)))") }
        if let command, !command.isEmpty { parts.append(command) }
        return parts.joined(separator: " && ")
    }

    public static func terminal(dir: String?, command: String?) -> String {
        """
        tell application "Terminal"
          activate
          do script \(Quoting.appleScript(shellLine(dir: dir, command: command)))
        end tell
        """
    }

    public static func iTerm(dir: String?, command: String?) -> String {
        let line = shellLine(dir: dir, command: command)
        return """
        tell application "iTerm"
          activate
          set w to (create window with default profile)
          \(line.isEmpty ? "" : "tell current session of w to write text \(Quoting.appleScript(line))")
        end tell
        """
    }
}
