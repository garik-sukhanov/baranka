import SwiftUI

@main
struct BarankaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var wheel = WheelController()
    @StateObject private var drive = DriveLauncher()

    var body: some Scene {
        Window("Баранка", id: "main") {
            ContentView()
                .environmentObject(wheel)
                .environmentObject(drive)
                .onAppear { SelfTest.runIfRequested(wheel: wheel, drive: drive) }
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

/// Запуск с ключом: --drive (полигон в окне) или --drive-selftest (автопилот + журнал в stdout, выход через 16 с).
@MainActor
enum SelfTest {
    static func runIfRequested(wheel: WheelController, drive: DriveLauncher) {
        let args = CommandLine.arguments
        if args.contains("--drive") {
            drive.open(wheel: wheel, fullScreen: false)
            if ProcessInfo.processInfo.environment["BARANKA_MENU"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { drive.toggleMenuForTest() }
            }
        } else if args.contains("--drive-selftest") {
            let straight = ProcessInfo.processInfo.environment["BARANKA_STRAIGHT"] != nil
            let turn = ProcessInfo.processInfo.environment["BARANKA_TURN"] != nil
            let jump = ProcessInfo.processInfo.environment["BARANKA_JUMP"] != nil
            let fly = ProcessInfo.processInfo.environment["BARANKA_FLY"] != nil
            let far = ProcessInfo.processInfo.environment["BARANKA_FAR"] != nil
            let idle = ProcessInfo.processInfo.environment["BARANKA_IDLE"] != nil
            drive.open(wheel: wheel, fullScreen: false, autopilot: { t in
                if straight { return t < 1.5 ? (0, 0, 0) : (1, 0, 0) } // газ в пол до края карты
                if jump { return t < 1.0 ? (0, 0, 0) : t < 9 ? (1, 0, 0) : (0, 0.5, 0) } // разгон на трамплин и приземление
                if idle { return (0, 0, 0) }
                if far { return t < 1.0 ? (0, 0, 0) : t < 7 ? (1, 0, 0) : (1, 0.12, 0) } // долгий полёт по прямой
                if fly { return t < 1.0 ? (0, 0, 0) : t < 7 ? (1, 0, 0) : t < 10 ? (1, 0.8, 0) : (1, 0, t < 14 ? 0.6 : 0) } // взлёт, набор, вираж
                if turn { return t < 1.5 ? (0, 0, 0) : t < 6 ? (1, 0, 0) : (1, 0, t < 11 ? 1 : -1) } // руль в упор на скорости
                switch t {
                case ..<1.5: return (0, 0, 0)          // машина садится на подвеску
                case ..<8: return (0.8, 0, 0)          // прямо — в стенку из ящиков
                case ..<10: return (0, 1, 0)           // тормоз
                case ..<13: return (0.7, 0, 0.6)       // газ и руль вправо
                default: return (0.7, 0, -0.6)         // руль влево
                }
            }, log: { print($0); fflush(stdout) })
            // BARANKA_SNAP=путь@секунды[,путь@секунды…] — снимки сцены.
            for item in (ProcessInfo.processInfo.environment["BARANKA_SNAP"] ?? "").split(separator: ",") {
                let parts = item.split(separator: "@")
                guard parts.count == 2, let t = Double(parts[1]) else { continue }
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { drive.snapshotForTest(to: String(parts[0])) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (straight || far ? 32 : 16)) { exit(0) }
        }
    }
}
