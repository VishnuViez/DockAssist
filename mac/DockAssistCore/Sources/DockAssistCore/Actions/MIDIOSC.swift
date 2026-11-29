import CoreMIDI
import Foundation
import Network

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}

/// A virtual MIDI source named "DockAssist" that DAWs and lighting apps can listen to; also sends to every
/// destination so hardware works without routing.
public final class MIDIOut: @unchecked Sendable {
    public static let shared = MIDIOut()
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    private var port = MIDIPortRef()
    private var ready = false

    private func setup() -> Bool {
        if ready { return true }
        guard MIDIClientCreate("DockAssist" as CFString, nil, nil, &client) == noErr,
              MIDISourceCreate(client, "DockAssist" as CFString, &source) == noErr,
              MIDIOutputPortCreate(client, "DockAssist out" as CFString, &port) == noErr else { return false }
        ready = true
        return true
    }

    public func send(channel: Int, note: Int?, cc: Int?, value: Int) -> ActionResult {
        guard setup() else { return .failure("MIDI isn't available on this Mac.") }
        let ch = UInt8((channel - 1).clamped(0, 15))
        let v = UInt8(value.clamped(0, 127))
        var messages: [[UInt8]] = []
        if let cc { messages.append([0xB0 | ch, UInt8(cc.clamped(0, 127)), v]) }
        else if let note {
            let n = UInt8(note.clamped(0, 127))
            messages.append([0x90 | ch, n, max(1, v)])
            messages.append([0x80 | ch, n, 0])
        } else { return .failure("Set a note or a control number.") }
        for m in messages {
            var list = MIDIPacketList()
            let pkt = MIDIPacketListInit(&list)
            _ = MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, pkt, 0, m.count, m)
            MIDIReceived(source, &list)
            for i in 0..<MIDIGetNumberOfDestinations() { MIDISend(port, MIDIGetDestination(i), &list) }
        }
        return .success()
    }
}

/// Open Sound Control over UDP: `/address` with int, float or string arguments.
public enum OSC {
    static func pad(_ d: Data) -> Data {
        var d = d
        d.append(0)
        while d.count % 4 != 0 { d.append(0) }
        return d
    }

    public static func message(address: String, args: String) -> Data {
        var types = ","
        var payload = Data()
        for a in args.split(separator: " ").map(String.init) where !a.isEmpty {
            if let i = Int32(a) {
                types += "i"
                withUnsafeBytes(of: i.bigEndian) { payload.append(contentsOf: $0) }
            } else if let f = Float(a) {
                types += "f"
                withUnsafeBytes(of: f.bitPattern.bigEndian) { payload.append(contentsOf: $0) }
            } else {
                types += "s"
                payload.append(pad(Data(a.utf8)))
            }
        }
        return pad(Data(address.utf8)) + pad(Data(types.utf8)) + payload
    }

    public static func send(host: String, port: UInt16, address: String, args: String) -> ActionResult {
        guard address.hasPrefix("/"), let p = NWEndpoint.Port(rawValue: port) else { return .failure("Bad OSC address.") }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .udp)
        c.start(queue: .global())
        c.send(content: message(address: address, args: args), completion: .contentProcessed { _ in c.cancel() })
        return .success()
    }
}
