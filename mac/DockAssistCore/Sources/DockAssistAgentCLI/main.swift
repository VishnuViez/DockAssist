import DockAssistCore
import Foundation

// Headless DockAssist agent: the same Hub as the menu-bar app, for debugging and emulator testing.
//
//   dockassist-agent [--data DIR] [--adapter DIR] [--pair] [--host IP]
//
// --pair prints a fresh pairing link (valid 5 minutes); --host adds an address to it (e.g. 10.0.2.2 for the
// Android emulator, which reaches the Mac through that alias).

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
func value(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let paths = value("--data").map { AgentPaths(root: URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)) }
    ?? .standard
let adapter = value("--adapter").map { dir -> MediaService.Adapter in
    let d = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath)
    return MediaService.Adapter(script: d.appendingPathComponent("mediaremote-adapter.pl"),
                                framework: d.appendingPathComponent("MediaRemoteAdapter.framework"))
}

do {
    let hub = try Hub(paths: paths, adapter: adapter)
    try hub.start()
    var port: UInt16?
    for _ in 0..<50 where port == nil { Thread.sleep(forTimeInterval: 0.1); port = hub.boundPort }
    print("DockAssist agent listening on port \(port.map(String.init) ?? "?")")
    print("Fingerprint \(hub.fingerprint)  check code \(checkCode(fingerprint: hub.fingerprint))")
    print("Data folder \(paths.root.path)")
    if args.contains("--pair") {
        var link = hub.newPairLink()
        if let h = value("--host") { link.hosts.insert(h, at: 0) }
        print("PAIR \(link.url)")
    }
    hub.onChange = { print("state: \(hub.serverState)") }
    signal(SIGINT) { _ in exit(0) }
    dispatchMain()
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
