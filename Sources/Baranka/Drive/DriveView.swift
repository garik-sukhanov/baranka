import SceneKit
import SwiftUI

/// Открывает полигон в отдельном полноэкранном окне и закрывает его.
@MainActor
final class DriveLauncher: ObservableObject {
    @Published private(set) var isOpen = false
    private var window: NSWindow?
    private var game: DriveGame?
    private var closeObserver: Any?

    /// fullScreen: false — для самопроверки в обычном окне. log — построчный журнал физики.
    func open(wheel: WheelController, fullScreen: Bool = true,
              autopilot: ((TimeInterval) -> (Double, Double, Double))? = nil, log: ((String) -> Void)? = nil) {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let game = DriveGame(wheel: wheel)
        game.autopilot = autopilot
        game.log = log
        game.onExit = { [weak self] in self?.close() }

        let root = DriveRootView(game: game, wheel: wheel)
        let host = NSHostingView(rootView: root)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 780),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Баранка — полигон"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenPrimary]
        w.contentView = host
        w.center()
        w.makeKeyAndOrderFront(nil)
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didClose() }
        }
        window = w
        self.game = game
        isOpen = true
        game.start()
        if autopilot == nil { game.openTitle() }
        if fullScreen { w.toggleFullScreen(nil) }
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    func close() { window?.close() }

    func toggleMenuForTest() { game?.toggleMenu() }

    /// Для проверки: снимок 3D-сцены в PNG.
    func snapshotForTest(to path: String) {
        guard let img = game?.view?.snapshot(), let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }

    private func didClose() {
        game?.stop()
        game = nil
        if let o = closeObserver { NotificationCenter.default.removeObserver(o); closeObserver = nil }
        window = nil
        isOpen = false
    }
}

struct DriveRootView: View {
    let game: DriveGame
    @ObservedObject var wheel: WheelController

    var body: some View {
        ZStack {
            SceneContainer(game: game)
                .ignoresSafeArea()
            HUDView(game: game, wheel: wheel)
            CrashedOverlay(game: game)
            if game.weaponsOn { AimOverlay(game: game) }
            MenuOverlay(game: game)
        }
        .background(Color.black)
    }
}

struct SceneContainer: NSViewRepresentable {
    let game: DriveGame

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        v.scene = game.scene
        v.pointOfView = game.currentCamera
        v.delegate = game
        v.antialiasingMode = .multisampling4X
        v.preferredFramesPerSecond = 60
        v.rendersContinuously = true
        v.isPlaying = true
        v.allowsCameraControl = false
        game.view = v
        return v
    }

    func updateNSView(_ nsView: SCNView, context: Context) {}
}

// MARK: - Стиль «гонки начала 2000-х»

enum Retro {
    static let orange = Color(red: 1.0, green: 0.55, blue: 0.05)
    static let yellow = Color(red: 1.0, green: 0.85, blue: 0.2)
    static let navy = Color(red: 0.03, green: 0.06, blue: 0.16)
    static let blue = Color(red: 0.1, green: 0.35, blue: 0.85)
    static func font(_ size: CGFloat) -> Font { .custom("AvenirNextCondensed-HeavyItalic", size: size) }
    static func light(_ size: CGFloat) -> Font { .custom("AvenirNextCondensed-DemiBoldItalic", size: size) }
}

/// Скошенная плашка — фирменная форма меню.
struct Slant: Shape {
    var skew: CGFloat = 18
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + skew, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - skew, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Панель приборов

struct HUDView: View {
    @ObservedObject var game: DriveGame
    @ObservedObject var wheel: WheelController

    var body: some View {
        let h = game.hud
        VStack {
            HStack(alignment: .top) {
                HintList(keyboard: h.usingKeyboard, camera: h.camera, turbo: game.turboOn, wings: game.wingsOn, weapons: game.weaponsOn,
                         version: game.bindingsVersion)
                Spacer()
                KillTally(cars: h.botKills, buildings: h.structureKills, planes: h.planeKills,
                          satellites: h.satelliteKills, ships: h.shipKills)
                if h.lastHit > 0.05 {
                    Text("БАМ!")
                        .font(Retro.font(46))
                        .foregroundStyle(Retro.orange)
                        .shadow(color: .red.opacity(0.8), radius: 8)
                        .opacity(min(1, h.lastHit * 1.5))
                        .padding(.trailing, 24)
                }
            }
            Spacer()
            if let n = h.notice {
                Text(n.uppercased())
                    .font(Retro.font(30))
                    .padding(.horizontal, 30).padding(.vertical, 12)
                    .background(Slant().fill(Color.black.opacity(0.55)))
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 18) {
                // Скорость, передача, значки состояния.
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(Int(h.speedKmh.rounded()))")
                            .font(Retro.font(68).monospacedDigit())
                        Text("КМ/Ч").font(Retro.light(18)).opacity(0.7)
                        Spacer(minLength: 12)
                        ForEach(["R", "D"], id: \.self) { g in
                            Text(g)
                                .font(Retro.font(30))
                                .foregroundStyle(h.gear.rawValue == g ? Retro.yellow : .white.opacity(0.25))
                        }
                    }
                    HStack(spacing: 8) {
                        StatusBadge(icon: "arrow.up.and.down.and.arrow.left.and.right", title: "ВОЗДУХ", on: h.airborne, color: .cyan)
                        StatusBadge(icon: "drop.fill", title: "ГРЯЗЬ", on: h.inMud, color: .brown)
                        if game.turboOn {
                            StatusBadge(icon: "flame.fill", title: h.turbo ? "ТУРБО!" : "ТУРБО", on: h.turboArmed || game.kind.alwaysArmed,
                                        color: h.turbo ? Retro.orange : Retro.yellow)
                        }
                        if game.wingsOn { StatusBadge(icon: "airplane", title: "КРЫЛЬЯ", on: h.wings, color: Retro.yellow) }
                    }
                    HullBar(value: h.integrity)
                }
                .frame(minWidth: 330, alignment: .leading)
                .fixedSize()
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.45)))

                Spacer()
                if h.flying {
                    AttitudeIndicator(roll: h.roll, pitch: h.pitch, altitude: h.altitude, climb: h.climb)
                    Spacer()
                }

                // Руль, педали, отдача.
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("РУЛЬ").font(Retro.light(16)).opacity(0.7)
                        Text(String(format: "%+4.0f°", h.steerDeg)).font(Retro.font(20).monospacedDigit()).frame(width: 64, alignment: .trailing)
                    }
                    meter(title: "ТОРМОЗ", value: h.brake, color: .red)
                    meter(title: "ГАЗ", value: h.gas, color: .green)
                    forceMeter(h.force)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.45)))
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .allowsHitTesting(false)
        .opacity(game.menuOpen ? 0 : 1)
    }

    private func meter(title: String, value: Double, color: Color) -> some View {
        HStack(spacing: 10) {
            Text(title).font(Retro.light(16)).opacity(0.7)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule().fill(color).frame(width: 160 * value)
            }
            .frame(width: 160, height: 8)
        }
    }

    private func forceMeter(_ f: Double) -> some View {
        HStack(spacing: 10) {
            Text(wheel.connection == .native ? "ОТДАЧА" : "ОТДАЧА (НЕТ РУЛЯ)").font(Retro.light(16)).opacity(0.7)
            ZStack {
                Capsule().fill(.white.opacity(0.15))
                Rectangle().fill(.white.opacity(0.5)).frame(width: 1)
                Capsule().fill(Retro.orange)
                    .frame(width: max(2, 80 * abs(f)), height: 8)
                    .offset(x: 40 * f)
            }
            .frame(width: 160, height: 8)
        }
    }
}

/// Счётчики уничтоженного по видам: только значки и числа, компактно в правом верхнем углу.
struct KillTally: View {
    let cars: Int
    let buildings: Int
    let planes: Int
    let satellites: Int
    let ships: Int

    private var items: [(icon: String, n: Int)] {
        [("car.fill", cars), ("house.fill", buildings), ("airplane", planes),
         ("antenna.radiowaves.left.and.right", satellites), ("sparkles", ships)]
    }

    var body: some View {
        let shown = items.filter { $0.n > 0 }
        if !shown.isEmpty {
            HStack(spacing: 12) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 14, weight: .bold))
                        Text("\(item.n)").font(Retro.font(18).monospacedDigit())
                    }
                }
            }
            .foregroundStyle(Retro.yellow)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Capsule().fill(Color.black.opacity(0.45)))
        }
    }
}

/// Датчик целостности корпуса: полоска с процентом, краснеет к нулю.
struct HullBar: View {
    let value: Double

    private var color: Color { value > 0.6 ? .green : value > 0.3 ? Retro.yellow : .red }

    var body: some View {
        HStack(spacing: 8) {
            Text("КОРПУС").font(Retro.light(14)).opacity(0.7)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule().fill(color).frame(width: max(2, 150 * value))
            }
            .frame(width: 150, height: 7)
            Text("\(Int((max(0, value) * 100).rounded()))%")
                .font(Retro.light(14).monospacedDigit())
                .foregroundStyle(color)
        }
    }
}

/// Значок состояния: горит цветом, когда активно, иначе — тусклый.
struct StatusBadge: View {
    let icon: String
    let title: String
    let on: Bool
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold))
            Text(title).font(Retro.font(14)).lineLimit(1).fixedSize()
        }
        .fixedSize()
        .padding(.horizontal, 9).padding(.vertical, 5)
        .foregroundStyle(on ? Color.black : .white.opacity(0.35))
        .background(Capsule().fill(on ? color : Color.white.opacity(0.08)))
        .overlay(Capsule().stroke(on ? color : .white.opacity(0.15), lineWidth: 1))
        .shadow(color: on ? color.opacity(0.7) : .clear, radius: 6)
        .animation(.easeOut(duration: 0.15), value: on)
    }
}

/// Подсказки управления — столбиком, по строке на действие.
struct HintList: View {
    let keyboard: Bool
    let camera: String
    let turbo: Bool
    let wings: Bool
    let weapons: Bool

    let version: Int   // раскладка поменялась — перерисовать

    private var rows: [(String, String)] {
        var r: [(String, String)]
        if keyboard {
            r = [("↑ ↓ ← →", "газ, тормоз, руль"), ("G / B", "вперёд / назад"), ("C", "камера"), ("R", "на колёса"), ("H", "гудок"),
                 ("Z / X", "кувырок влево / вправо")]
            if turbo { r.append(("ПРОБЕЛ", "турбо вкл / выкл, тяга — газом")) }
            if wings { r.append(("Q", "крылья: раскрыть / сложить")); r.append(("B / G в полёте", "нос вверх / вниз")) }
            if weapons { r.append(("E", "ракета")); r.append(("F", "пулемёт")) }
            r.append(("ESC", "меню"))
        } else {
            let b = Bindings.shared
            r = [(b.text(.gearForward), "вперёд"), (b.text(.gearReverse), "назад"),
                 (b.text(.camera), "камера"), (b.text(.reset), "на колёса"), (b.text(.horn), "гудок")]
            if turbo { r.append((b.text(.turbo), "турбо вкл / выкл, тяга — газом")) }
            if wings { r.append((b.text(.wings), "крылья: раскрыть / сложить")) }
            if weapons { r.append((b.text(.rocket), "ракета")); r.append((b.text(.gun), "пулемёт")) }
            if wings {
                r.append(("В ПАРЕНИИ: ГАЗ / ТОРМОЗ", "тяга / воздушный тормоз"))
                r.append((b.text(.pitchUp) + "  ·  " + b.text(.pitchDown), "нос вверх · нос вниз"))
            }
            r.append((b.text(.menu), "меню"))
        }
        return r
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(spacing: 8) {
                    Text(r.0).font(Retro.font(14)).foregroundStyle(Retro.yellow).lineLimit(1).fixedSize()
                        .frame(minWidth: 150, alignment: .trailing)
                    Text(r.1).font(Retro.light(14)).lineLimit(1).fixedSize()
                }
            }
            Text(camera.uppercased()).font(Retro.light(12)).opacity(0.6).padding(.top, 2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.35)))
    }

}

// MARK: - Прицел

/// Перекрестие по центру экрана, рамка захвата на цели, маркер попадания и баннер уничтожения.
struct AimOverlay: View {
    @ObservedObject var game: DriveGame

    var body: some View {
        let h = game.hud
        GeometryReader { geo in
            ZStack {
                if let p = h.lockAt {
                    CornerBrackets()
                        .stroke(Retro.yellow, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .frame(width: 74, height: 74)
                        .shadow(color: Retro.orange, radius: 7)
                        .position(x: p.x * geo.size.width, y: p.y * geo.size.height)
                }
                if let p = h.aimAt {
                    Crosshair(lock: h.lockOn, hit: h.hitMarker)
                        .position(x: p.x * geo.size.width, y: p.y * geo.size.height)
                }
                if h.killFlash > 0.02, let name = h.killName {
                    KillBanner(name: name, flash: h.killFlash)
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.3)
                }
            }
        }
        .allowsHitTesting(false)
        .opacity(game.menuOpen ? 0 : 1)
    }
}

struct Crosshair: View {
    let lock: Bool
    let hit: Double

    private var color: Color { lock ? Retro.yellow : .white }

    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: 1.5).frame(width: 30, height: 30).opacity(0.9)
            Circle().fill(color).frame(width: 3.5, height: 3.5)
            // Насечки по четырём сторонам.
            Capsule().fill(color).frame(width: 1.5, height: 7).offset(y: -22)
            Capsule().fill(color).frame(width: 1.5, height: 7).offset(y: 22)
            Capsule().fill(color).frame(width: 7, height: 1.5).offset(x: -22)
            Capsule().fill(color).frame(width: 7, height: 1.5).offset(x: 22)
            if lock {
                Circle().stroke(Retro.orange, lineWidth: 1).frame(width: 40, height: 40).opacity(0.55)
            }
            // Маркер попадания: вспыхивает крестиком.
            if hit > 0.02 {
                ZStack {
                    Rectangle().fill(Color.white).frame(width: 26, height: 2).rotationEffect(.degrees(45))
                    Rectangle().fill(Color.white).frame(width: 26, height: 2).rotationEffect(.degrees(-45))
                }
                .scaleEffect(1 + (1 - hit) * 0.5)
                .opacity(min(1, hit * 1.6))
                .shadow(color: Retro.orange, radius: 3)
            }
        }
        .shadow(color: .black.opacity(0.8), radius: 2)
    }
}

/// Рамка захвата: четыре уголка вокруг цели.
struct CornerBrackets: Shape {
    var halfSize: CGFloat = 30
    var arm: CGFloat = 12

    func path(in r: CGRect) -> Path {
        var p = Path()
        let x0 = r.midX - halfSize, x1 = r.midX + halfSize
        let y0 = r.midY - halfSize, y1 = r.midY + halfSize
        for (x, y, dx, dy) in [(x0, y0, 1.0, 1.0), (x1, y0, -1.0, 1.0), (x0, y1, 1.0, -1.0), (x1, y1, -1.0, -1.0)] {
            p.move(to: CGPoint(x: x + arm * dx, y: y))
            p.addLine(to: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x, y: y + arm * dy))
        }
        return p
    }
}

/// «УНИЧТОЖЕНО» с названием цели — гаснет за секунду.
struct KillBanner: View {
    let name: String
    let flash: Double

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "burst.fill")
                    .font(.system(size: 28, weight: .black))
                    .foregroundStyle(Retro.orange)
                Text("УНИЧТОЖЕНО")
                    .font(Retro.font(42))
                    .foregroundStyle(LinearGradient(colors: [.white, Retro.yellow], startPoint: .top, endPoint: .bottom))
            }
            Text(name.uppercased())
                .font(Retro.font(20))
                .foregroundStyle(Retro.orange)
        }
        .padding(.horizontal, 30).padding(.vertical, 8)
        .background(Slant(skew: 16).fill(Color.black.opacity(0.5)))
        .overlay(Slant(skew: 16).stroke(Retro.orange.opacity(0.7), lineWidth: 1.5))
        .shadow(color: Retro.orange.opacity(0.8), radius: 14)
        .scaleEffect(1 + (1 - flash) * 0.06)
        .opacity(min(1, flash * 1.8))
    }
}

/// «Вы разбились» — висит, пока не нажмут кнопку восстановления.
struct CrashedOverlay: View {
    @ObservedObject var game: DriveGame

    var body: some View {
        if game.hud.wrecked {
            VStack(spacing: 6) {
                Text("ВЫ РАЗБИЛИСЬ")
                    .font(Retro.font(62))
                    .foregroundStyle(LinearGradient(colors: [.white, .red], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .red.opacity(0.8), radius: 16)
                Text("НАЖМИТЕ ЛЮБУЮ КНОПКУ, ЧТОБЫ ВОССТАНОВИТЬСЯ")
                    .font(Retro.font(22))
                    .foregroundStyle(Retro.yellow)
            }
            .padding(.horizontal, 44).padding(.vertical, 16)
            .background(Slant(skew: 18).fill(Color.black.opacity(0.55)))
            .overlay(Slant(skew: 18).stroke(Color.red.opacity(0.7), lineWidth: 2))
            .allowsHitTesting(false)
            .opacity(game.menuOpen ? 0 : 1)
        }
    }
}

// MARK: - Меню

struct MenuOverlay: View {
    @ObservedObject var game: DriveGame

    var body: some View {
        if game.menuOpen {
            ZStack(alignment: .topLeading) {
                MenuBackground()
                VStack(spacing: 0) {
                    switch game.menuPage {
                    case .main: MainMenuPage(game: game)
                    case .garage: GaragePage(game: game)
                    case .mods: ModsPage(game: game)
                    case .controls: ControlsPage(game: game)
                    }
                    Spacer(minLength: 0)
                    ControlsBar(page: game.menuPage, started: game.started, musicOn: game.musicOn) { game.toggleMusic() }
                }
                .padding(.top, 40)
                if game.menuPage != .main {
                    Button { game.menu(.back) } label: {
                        Text("‹ НАЗАД").font(Retro.font(24))
                            .padding(.horizontal, 22).padding(.vertical, 6)
                            .background(Slant(skew: 10).fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 34).padding(.leading, 30)
                }
            }
            .foregroundStyle(.white)
            .transition(.opacity)
        }
    }
}

struct MenuBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Retro.navy.opacity(0.92), .black.opacity(0.88)], startPoint: .top, endPoint: .bottom)
            // Косые полосы.
            GeometryReader { geo in
                ForEach(0..<14, id: \.self) { i in
                    Rectangle()
                        .fill(Retro.blue.opacity(i % 3 == 0 ? 0.12 : 0.05))
                        .frame(width: 26, height: geo.size.height * 2)
                        .rotationEffect(.degrees(28))
                        .offset(x: CGFloat(i) * 120 - 200, y: -geo.size.height / 2)
                }
            }
            // Оранжевая подсветка снизу.
            VStack {
                Spacer()
                LinearGradient(colors: [.clear, Retro.orange.opacity(0.25)], startPoint: .top, endPoint: .bottom).frame(height: 180)
            }
        }
        .ignoresSafeArea()
    }
}

struct TitleBlock: View {
    let subtitle: String
    var body: some View {
        VStack(spacing: -6) {
            Text("БАРАНКА")
                .font(Retro.font(92))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.75), Retro.yellow], startPoint: .top, endPoint: .bottom))
                .shadow(color: Retro.orange.opacity(0.8), radius: 14)
            Text(subtitle)
                .font(Retro.font(26))
                .tracking(8)
                .foregroundStyle(Retro.orange)
        }
    }
}

struct MainMenuPage: View {
    @ObservedObject var game: DriveGame
    @State private var blink = false

    var body: some View {
        HStack(alignment: .center, spacing: 40) {
            VStack(alignment: .leading, spacing: 26) {
                TitleBlock(subtitle: game.started ? "ПАУЗА" : "ПОЛИГОН")
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(game.mainItems.enumerated()), id: \.offset) { i, title in
                        RetroButton(title: title, selected: game.menuIndex == i) { game.activate(i) }
                            .onHover { if $0 { game.menuIndex = i } }
                    }
                }
                if !game.started {
                    Text("НАЖМИ ✕ ИЛИ ENTER")
                        .font(Retro.font(18)).foregroundStyle(Retro.yellow)
                        .opacity(blink ? 1 : 0.25)
                        .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever()) { blink = true } }
                }
            }
            .frame(width: 440, alignment: .leading)
            VehiclePreview(kind: game.kind, turbo: game.turboOn, wings: game.wingsOn, weapons: game.weaponsOn)
                .frame(width: 560, height: 420)
        }
        .padding(.horizontal, 60)
    }
}

struct RetroButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(Retro.font(34))
                Spacer()
                if selected { Image(systemName: "chevron.right.2").font(.system(size: 22, weight: .heavy)) }
            }
            .padding(.horizontal, 28).padding(.vertical, 8)
            .frame(width: selected ? 400 : 360, alignment: .leading)
            .foregroundStyle(selected ? Color.black : .white)
            .background(Slant().fill(selected
                ? AnyShapeStyle(LinearGradient(colors: [Retro.yellow, Retro.orange], startPoint: .top, endPoint: .bottom))
                : AnyShapeStyle(Color.white.opacity(0.08))))
            .overlay(Slant().stroke(selected ? Retro.yellow : .white.opacity(0.2), lineWidth: 1.5))
            .shadow(color: selected ? Retro.orange.opacity(0.9) : .clear, radius: 12)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: selected)
        }
        .buttonStyle(.plain)
    }
}

/// Сегментная полоска характеристики (как в гаражах 2000-х).
struct StatBar: View {
    let title: String
    let value: Int   // 0…10
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(Retro.font(18)).frame(width: 170, alignment: .leading)
            HStack(spacing: 3) {
                ForEach(0..<10, id: \.self) { i in
                    Slant(skew: 5)
                        .fill(i < value ? AnyShapeStyle(LinearGradient(colors: [Retro.yellow, Retro.orange], startPoint: .top, endPoint: .bottom))
                                        : AnyShapeStyle(Color.white.opacity(0.1)))
                        .frame(width: 20, height: 16)
                }
            }
        }
    }
}

extension VehicleKind {
    /// Характеристики для гаража (из 10).
    var stats: [(String, Int)] {
        switch self {
        case .jeep: [("СКОРОСТЬ", 6), ("РАЗГОН", 6), ("ПРОХОДИМОСТЬ", 10), ("УСТОЙЧИВОСТЬ", 8)]
        case .truck: [("СКОРОСТЬ", 4), ("РАЗГОН", 5), ("ПРОХОДИМОСТЬ", 8), ("УСТОЙЧИВОСТЬ", 6)]
        case .car: [("СКОРОСТЬ", 10), ("РАЗГОН", 8), ("ПРОХОДИМОСТЬ", 3), ("УСТОЙЧИВОСТЬ", 7)]
        case .jet: [("СКОРОСТЬ", 10), ("РАЗГОН", 9), ("ПРОХОДИМОСТЬ", 2), ("УСТОЙЧИВОСТЬ", 6)]
        }
    }
}

struct GaragePage: View {
    @ObservedObject var game: DriveGame

    var body: some View {
        let k = game.garagePick
        VStack(spacing: 18) {
            Text("ГАРАЖ").font(Retro.font(56)).foregroundStyle(Retro.orange).shadow(color: Retro.orange.opacity(0.6), radius: 10)
            HStack(alignment: .center, spacing: 30) {
                Button { game.menu(.left) } label: { Image(systemName: "chevron.left").font(.system(size: 44, weight: .black)) }
                    .buttonStyle(.plain)
                VehiclePreview(kind: k, turbo: game.modTurbo || k.alwaysArmed, wings: game.modWings || k.alwaysArmed,
                               weapons: game.modWeapons || k.alwaysArmed)
                    .frame(width: 620, height: 400)
                    .onTapGesture { game.activate(game.menuIndex) }
                Button { game.menu(.right) } label: { Image(systemName: "chevron.right").font(.system(size: 44, weight: .black)) }
                    .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 50) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(k.title.uppercased()).font(Retro.font(48))
                    Text(k.subtitle).font(Retro.light(18)).opacity(0.8).frame(width: 340, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(VehicleKind.allCases) { v in
                            Slant(skew: 4).fill(v == k ? Retro.orange : Color.white.opacity(0.2)).frame(width: 30, height: 8)
                        }
                    }
                    .padding(.top, 6)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(k.stats, id: \.0) { StatBar(title: $0.0, value: $0.1) }
                }
            }
        }
    }
}

struct ModsPage: View {
    @ObservedObject var game: DriveGame

    var body: some View {
        VStack(spacing: 14) {
            Text("МОДЫ").font(Retro.font(50)).foregroundStyle(Retro.orange).shadow(color: Retro.orange.opacity(0.6), radius: 10)
            HStack(spacing: 22) {
                ModCard(icon: "flame.fill", title: "ТУРБО", text: "Реактивная турбина сзади. ✕ — взвести, дальше тягу даёт педаль газа.",
                        on: game.modTurbo, selected: game.menuIndex == 0) { game.activate(0) }
                    .onHover { if $0 { game.menuIndex = 0 } }
                ModCard(icon: "airplane", title: "КРЫЛЬЯ", text: "□ — раскрыть / сложить. В полёте газ — тяга, тормоз — торможение, КПП на себя / от себя — нос вверх / вниз.",
                        on: game.modWings, selected: game.menuIndex == 1) { game.activate(1) }
                    .onHover { if $0 { game.menuIndex = 1 } }
                ModCard(icon: "scope", title: "ОРУЖИЕ", text: "Ракеты — лепесток ▶ и R3, пулемёт — лепесток ◀ и L3. Передачи — только рычагом.",
                        on: game.modWeapons, selected: game.menuIndex == 2) { game.activate(2) }
                    .onHover { if $0 { game.menuIndex = 2 } }
            }
            if game.modTurbo && game.modWings {
                Text("ТУРБО + КРЫЛЬЯ = ЛЕТАЮЩАЯ МАШИНА").font(Retro.font(24)).foregroundStyle(Retro.yellow)
                    .shadow(color: Retro.orange, radius: 8)
            }
            VehiclePreview(kind: game.kind, turbo: game.turboOn, wings: game.wingsOn, weapons: game.weaponsOn)
                .frame(width: 520, height: 190)
            RetroButton(title: "ГОТОВО", selected: game.menuIndex == 3) { game.activate(3) }
                .onHover { if $0 { game.menuIndex = 3 } }
        }
    }
}

// MARK: - Управление

/// Раскладка: у каждого действия — свои кнопки руля. ✕ / клик по строке — ждать кнопку
/// (новая добавится, уже назначенная снимется); клик по плашке кнопки — снять её.
struct ControlsPage: View {
    @ObservedObject var game: DriveGame

    var body: some View {
        let all = ControlAction.allCases
        let half = (all.count + 1) / 2
        let _ = game.bindingsVersion
        VStack(spacing: 14) {
            Text("УПРАВЛЕНИЕ").font(Retro.font(50)).foregroundStyle(Retro.orange).shadow(color: Retro.orange.opacity(0.6), radius: 10)
            Text(game.capture.map { "НАЖМИ КНОПКУ НА РУЛЕ ДЛЯ «\($0.title.uppercased())» · УЖЕ НАЗНАЧЕННАЯ СНИМЕТСЯ · ○ / ESC — ОТМЕНА" }
                 ?? "У ДЕЙСТВИЯ МОЖЕТ БЫТЬ СКОЛЬКО УГОДНО КНОПОК. ✕ — ДОБАВИТЬ, КЛИК ПО КНОПКЕ — УБРАТЬ")
                .font(Retro.light(17))
                .foregroundStyle(game.capture == nil ? .white.opacity(0.75) : Retro.yellow)
            HStack(alignment: .top, spacing: 26) {
                column(Array(all[0..<half]), offset: 0)
                column(Array(all[half...]), offset: half)
            }
            Text("Кнопка и на оружии, и на передаче: с включённым оружием она — курок. В полёте рычаг КПП — руль высоты.")
                .font(Retro.light(15)).opacity(0.6)
            HStack(spacing: 20) {
                RetroButton(title: "СБРОСИТЬ", selected: game.menuIndex == all.count) { game.activate(all.count) }
                    .onHover { if $0 { game.menuIndex = all.count } }
                RetroButton(title: "ГОТОВО", selected: game.menuIndex == all.count + 1) { game.activate(all.count + 1) }
                    .onHover { if $0 { game.menuIndex = all.count + 1 } }
            }
        }
    }

    private func column(_ items: [ControlAction], offset: Int) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element) { i, a in
                BindingRow(action: a, buttons: Bindings.shared.buttons(a).sorted(),
                           selected: game.menuIndex == offset + i, waiting: game.capture == a,
                           onTap: { game.menuIndex = offset + i; game.activate(offset + i) },
                           onRemove: { game.unbind(a, button: $0) })
                    .onHover { if $0 && game.capture == nil { game.menuIndex = offset + i } }
            }
        }
    }
}

struct BindingRow: View {
    let action: ControlAction
    let buttons: [Int]
    let selected: Bool
    let waiting: Bool
    let onTap: () -> Void
    let onRemove: (Int) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(action.title.uppercased()).font(Retro.font(19)).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            ForEach(buttons, id: \.self) { b in
                Button { onRemove(b) } label: {
                    HStack(spacing: 4) {
                        Text(Bindings.label(b).uppercased()).font(Retro.font(15)).lineLimit(1).fixedSize()
                        Image(systemName: "xmark").font(.system(size: 9, weight: .black)).opacity(0.6)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .foregroundStyle(.black)
                    .background(Slant(skew: 6).fill(Retro.yellow))
                }
                .buttonStyle(.plain)
            }
            if buttons.isEmpty && !waiting { Text("НЕТ").font(Retro.font(15)).opacity(0.4) }
            if waiting {
                Text("ЖМИ…").font(Retro.font(15)).foregroundStyle(Retro.orange)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Slant(skew: 6).stroke(Retro.orange, lineWidth: 1.5))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(width: 520)
        .background(Slant(skew: 12).fill(Color.white.opacity(selected ? 0.16 : 0.06)))
        .overlay(Slant(skew: 12).stroke(waiting ? Retro.orange : selected ? Retro.yellow : .white.opacity(0.15),
                                        lineWidth: waiting || selected ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

// MARK: - Авиагоризонт

/// Как на самолёте: небо и земля поворачиваются с креном и смещаются с тангажом, силуэт самолётика неподвижен.
/// По бокам — высота над землёй и вертикальная скорость.
struct AttitudeIndicator: View {
    let roll: Double
    let pitch: Double
    let altitude: Double
    let climb: Double
    private let size: CGFloat = 190
    private var pxPerDeg: CGFloat { size / 60 }   // ±30° по вертикали

    var body: some View {
        HStack(spacing: 14) {
            side(title: "ВЫС", value: String(format: "%.0f", altitude), unit: "М")
            ZStack {
                horizon
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                rollScale
                aircraft
                Circle().stroke(Color.white.opacity(0.7), lineWidth: 3).frame(width: size, height: size)
            }
            .frame(width: size + 24, height: size + 24)
            side(title: "В/С", value: String(format: "%+.1f", climb), unit: "М/С",
                 color: climb > 0.5 ? .green : climb < -3 ? .red : .white)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.45)))
    }

    private var horizon: some View {
        let sky = Color(red: 0.2, green: 0.5, blue: 0.9), ground = Color(red: 0.55, green: 0.33, blue: 0.15)
        return ZStack {
            VStack(spacing: 0) { sky; ground }
                .frame(width: size * 3, height: size * 6)
            Rectangle().fill(.white).frame(width: size * 3, height: 2)
            // Лесенка тангажа: каждые 10°, короткие риски — через 5°.
            ForEach([-30, -25, -20, -15, -10, -5, 5, 10, 15, 20, 25, 30], id: \.self) { d in
                let long = d % 10 == 0
                HStack(spacing: 6) {
                    if long { Text("\(abs(d))").font(.system(size: 10, weight: .bold)) }
                    Rectangle().frame(width: long ? 60 : 30, height: 1.5)
                    if long { Text("\(abs(d))").font(.system(size: 10, weight: .bold)) }
                }
                .foregroundStyle(.white)
                .offset(y: -CGFloat(d) * pxPerDeg)
            }
        }
        .offset(y: CGFloat(max(-80, min(80, pitch))) * pxPerDeg)
        .rotationEffect(.degrees(-roll))
    }

    /// Шкала крена сверху и стрелка, которая поворачивается вместе с горизонтом.
    private var rollScale: some View {
        ZStack {
            ForEach([-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60], id: \.self) { d in
                Rectangle().fill(.white)
                    .frame(width: d % 30 == 0 ? 3 : 2, height: d % 30 == 0 ? 14 : 8)
                    .offset(y: -size / 2 - (d % 30 == 0 ? 7 : 4))
                    .rotationEffect(.degrees(Double(d)))
            }
            Triangle().fill(Retro.yellow).frame(width: 14, height: 12)
                .offset(y: -size / 2 + 10)
                .rotationEffect(.degrees(-roll))
        }
    }

    private var aircraft: some View {
        ZStack {
            HStack(spacing: 22) {
                Rectangle().frame(width: 46, height: 4)
                Rectangle().frame(width: 46, height: 4)
            }
            Circle().frame(width: 8, height: 8)
        }
        .foregroundStyle(Retro.yellow)
        .shadow(color: .black, radius: 2)
    }

    private func side(title: String, value: String, unit: String, color: Color = .white) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Retro.light(14)).opacity(0.7)
            Text(value).font(Retro.font(30).monospacedDigit()).foregroundStyle(color)
            Text(unit).font(Retro.light(12)).opacity(0.6)
        }
        .frame(width: 70)
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct ModCard: View {
    let icon: String
    let title: String
    let text: String
    let on: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 52, weight: .bold))
                    .foregroundStyle(on ? Retro.yellow : .white.opacity(0.4))
                    .shadow(color: on ? Retro.orange : .clear, radius: 12)
                Text(title).font(Retro.font(34))
                Text(text).font(Retro.light(16)).multilineTextAlignment(.center).opacity(0.8).frame(height: 60)
                Text(on ? "ВКЛ" : "ВЫКЛ")
                    .font(Retro.font(24))
                    .foregroundStyle(on ? Color.black : .white.opacity(0.6))
                    .padding(.horizontal, 26).padding(.vertical, 4)
                    .background(Slant(skew: 10).fill(on ? Retro.yellow : Color.white.opacity(0.1)))
            }
            .padding(16)
            .frame(width: 270)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(selected ? 0.14 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(selected ? Retro.orange : .white.opacity(0.15), lineWidth: selected ? 3 : 1))
            .shadow(color: selected ? Retro.orange.opacity(0.6) : .clear, radius: 14)
        }
        .buttonStyle(.plain)
    }
}

struct ControlsBar: View {
    let page: DriveGame.MenuPage
    let started: Bool
    let musicOn: Bool
    let toggleMusic: () -> Void
    var body: some View {
        let items: [(String, String)] = switch page {
        case .main: [("↑↓", "ВЫБОР"), ("✕", "ДА")] + (started ? [("○", "НАЗАД")] : [])
        case .garage: [("◀ ▶", "МАШИНА"), ("✕", "ВЫБРАТЬ И ЕХАТЬ"), ("○", "НАЗАД")]
        case .mods: [("◀ ▶", "ВЫБОР"), ("✕", "ВКЛ / ВЫКЛ"), ("○", "НАЗАД")]
        case .controls: [("↑↓", "ВЫБОР"), ("✕", "НАЗНАЧИТЬ КНОПКУ"), ("○", "НАЗАД")]
        }
        HStack(spacing: 34) {
            ForEach(items, id: \.1) { k, v in
                HStack(spacing: 8) {
                    Text(k).font(Retro.font(20)).foregroundStyle(Retro.yellow)
                    Text(v).font(Retro.font(18))
                }
            }
            // Музыка: □ на руле, M на клавиатуре или клик.
            Button(action: toggleMusic) {
                HStack(spacing: 8) {
                    Text("□ / M").font(Retro.font(20)).foregroundStyle(Retro.yellow)
                    Image(systemName: musicOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text(musicOn ? "МУЗЫКА ВКЛ" : "МУЗЫКА ВЫКЛ").font(Retro.font(18))
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(Slant(skew: 8).fill(musicOn ? Color.white.opacity(0.1) : Retro.orange.opacity(0.35)))
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.6))
    }
}

/// Витрина: машина медленно вращается на светящемся подиуме.
struct VehiclePreview: NSViewRepresentable {
    let kind: VehicleKind
    let turbo: Bool
    let wings: Bool
    var weapons = false

    final class Coordinator {
        var key = ""
        var holder = SCNNode()
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.rendersContinuously = true
        v.isPlaying = true
        let scene = SCNScene()
        scene.physicsWorld.speed = 0
        scene.background.contents = NSColor.clear
        // Подиум.
        let disc = SCNCylinder(radius: 3.6, height: 0.12)
        let dm = SCNMaterial()
        dm.diffuse.contents = NSColor(calibratedRed: 0.08, green: 0.1, blue: 0.18, alpha: 1)
        dm.emission.contents = NSColor(calibratedRed: 0.05, green: 0.12, blue: 0.3, alpha: 1)
        disc.materials = [dm]
        let dn = SCNNode(geometry: disc)
        dn.position.y = -0.95
        scene.rootNode.addChildNode(dn)
        let ring = SCNTorus(ringRadius: 3.6, pipeRadius: 0.05)
        let rm = SCNMaterial()
        rm.emission.contents = NSColor(calibratedRed: 1, green: 0.55, blue: 0.05, alpha: 1)
        rm.diffuse.contents = NSColor.black
        ring.materials = [rm]
        let rn = SCNNode(geometry: ring)
        rn.position.y = -0.89
        scene.rootNode.addChildNode(rn)
        // Свет: ключевой, контровой оранжевый, общий.
        let key = SCNNode(); key.light = SCNLight(); key.light!.type = .directional; key.light!.intensity = 1600
        key.eulerAngles = SCNVector3(-0.8, 0.6, 0)
        scene.rootNode.addChildNode(key)
        let rim = SCNNode(); rim.light = SCNLight(); rim.light!.type = .directional; rim.light!.intensity = 900
        rim.light!.color = NSColor(calibratedRed: 1, green: 0.6, blue: 0.2, alpha: 1)
        rim.eulerAngles = SCNVector3(-0.3, .pi + 0.4, 0)
        scene.rootNode.addChildNode(rim)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 450
        scene.rootNode.addChildNode(amb)
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.fieldOfView = 34
        cam.position = SCNVector3(0, 2.6, 11.5)
        cam.look(at: SCNVector3(0, 0.1, 0))
        scene.rootNode.addChildNode(cam)
        let holder = context.coordinator.holder
        scene.rootNode.addChildNode(holder)
        holder.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 12)))
        v.scene = scene
        v.pointOfView = cam
        update(context.coordinator)
        return v
    }

    func updateNSView(_ nsView: SCNView, context: Context) { update(context.coordinator) }

    private func update(_ c: Coordinator) {
        let key = "\(kind.rawValue)-\(turbo)-\(wings)-\(weapons)"
        guard key != c.key else { return }
        c.key = key
        c.holder.childNodes.forEach { $0.removeFromParentNode() }
        let car = Vehicle(kind: kind, at: SCNVector3(0, 0, 0))
        car.poseForPreview()
        car.setMods(turbo: turbo, wings: wings, weapons: weapons)
        car.setWings(wings ? 1 : 0)
        let s: CGFloat = kind == .truck ? 0.85 : kind == .jet ? 0.78 : 1
        car.chassis.scale = SCNVector3(s, s, s)
        car.chassis.position.y = kind == .car ? -0.35 : kind == .jet ? -0.2 : -0.15
        c.holder.addChildNode(car.chassis)
    }
}
