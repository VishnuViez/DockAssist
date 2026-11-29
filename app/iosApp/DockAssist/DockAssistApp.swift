import Network
import Shared
import SwiftUI
import UIKit

@main
struct DockAssistApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ComposeView()
                .ignoresSafeArea()
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
                .onOpenURL { AppDelegate.host.openLink(url: $0.absoluteString) }
        }
        .onChange(of: phase) { p in
            if p == .active { UsbRelay.shared.start(); AppDelegate.host.retry() }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    static let host: IosAppHost = {
        let d = UIDevice.current
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let services = PlatformServices(
            platform: "ios",
            deviceName: d.name,
            model: DeviceModel.name,
            osVersion: d.systemVersion,
            appVersion: version,
            store: KeychainStore(),
            discovery: BonjourDiscovery(),
            scanner: CameraScanner(),
            screen: IdleTimerControl(),
            prefs: DefaultsPrefs(),
            device: IosDevice()
        )
        return IosAppHost(services: services)
    }()

    private let monitor = NWPathMonitor()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Reconnect as soon as Wi-Fi comes back instead of waiting out the backoff.
        monitor.pathUpdateHandler = { path in
            if path.status == .satisfied { DispatchQueue.main.async { AppDelegate.host.retry() } }
        }
        monitor.start(queue: .global(qos: .utility))
        UsbRelay.shared.start()
        return true
    }
}

struct ComposeView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { AppDelegate.host.makeViewController() }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}

enum DeviceModel {
    /// "iPhone15,4"-style identifier; good enough for the Mac's list of phones.
    static var name: String {
        var info = utsname()
        uname(&info)
        let id = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return "\(UIDevice.current.model) (\(id))"
    }
}
