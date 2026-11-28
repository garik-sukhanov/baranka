import SwiftUI
import WheelKit

@main
struct BarankaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var wheel = WheelController()

    var body: some Scene {
        Window("Баранка", id: "main") {
            ContentView()
                .environmentObject(wheel)
                .frame(minWidth: 860, minHeight: 660)
        }
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Полигон — отдельное приложение (github.com/garik-sukhanov/poligon). Баранка только запускает его, если он установлен.
enum Poligon {
    static let bundleID = "me.garik.Poligon"
    static var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    static func open() {
        guard let url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
