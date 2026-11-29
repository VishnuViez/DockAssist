// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DockAssistCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DockAssistCore", targets: ["DockAssistCore"]),
        .executable(name: "dockassist-agent", targets: ["DockAssistAgentCLI"]),
    ],
    targets: [
        .target(
            name: "DockAssistCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AppKit"),
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreMIDI"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("EventKit"),
                .linkedFramework("ImageIO"),
            ]
        ),
        // Headless agent: runs the same Hub without the menu-bar UI (used for tests and debugging).
        .executableTarget(name: "DockAssistAgentCLI", dependencies: ["DockAssistCore"]),
        .testTarget(name: "DockAssistCoreTests", dependencies: ["DockAssistCore"]),
    ],
    swiftLanguageModes: [.v5]
)
