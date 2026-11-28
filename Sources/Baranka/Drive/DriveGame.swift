import AppKit
import Combine
import SceneKit

/// То, что показывает панель приборов. Обновляется ~15 раз в секунду.
struct DriveHUD: Equatable {
    var speedKmh: Double = 0
    var gear: DriveGame.Gear = .drive
    var steerDeg: Double = 0
    var gas: Double = 0
    var brake: Double = 0
    var force: Double = 0
    var airborne = false
    var lastHit: Double = 0      // сила последнего удара 0…1, гаснет
    var camera = "Сзади"
    var usingKeyboard = false
    var notice: String? = nil  // крупная подсказка по центру
    var inMud = false
    var turbo = false          // турбина дует
    var turboArmed = false     // турбо взведено (✕)
    var wings = false
    /// Авиагоризонт: показывается в полёте с раскрытыми крыльями.
    var flying = false
    var roll: Double = 0       // градусы, + — правое крыло вниз
    var pitch: Double = 0      // градусы, + — нос вверх
    var altitude: Double = 0   // метры над землёй
    var climb: Double = 0      // вертикальная скорость, м/с
    var kills = 0              // сколько уничтожено ботов и строений
    /// Целостность корпуса: 1 — целая, 0 — разбита.
    var integrity: Double = 1
    /// Разбились и ждём кнопку восстановления.
    var wrecked = false
    /// Счётчики уничтоженного по видам.
    var botKills = 0
    var structureKills = 0
    var planeKills = 0
    var satelliteKills = 0
    var shipKills = 0
    /// Прицел: цель рядом с перекрестием захвачена.
    var lockOn = false
    /// Где рисовать перекрестие (0…1 от левого верхнего угла экрана).
    var aimAt: CGPoint? = nil
    /// Куда рисовать рамку захвата (0…1 от левого верхнего угла экрана).
    var lockAt: CGPoint? = nil
    /// Маркер попадания: 1 — только что попали, гаснет.
    var hitMarker: Double = 0
    /// Вспышка «уничтожено»: 1 — только что, гаснет.
    var killFlash: Double = 0
    var killName: String? = nil
}

/// Полигон: сцена, физика джипа, камера и модель отдачи руля.
final class DriveGame: NSObject, ObservableObject, SCNSceneRendererDelegate, SCNPhysicsContactDelegate {
    enum Gear: String { case reverse = "R", neutral = "N", drive = "D" }
    enum CameraMode: Int, CaseIterable { case chase, hood, cockpit }

    @Published private(set) var hud = DriveHUD()

    // MARK: Меню (главный поток)
    enum MenuPage { case main, garage, mods, controls }
    enum MenuCommand { case up, down, left, right, ok, back }
    @Published private(set) var menuOpen = false
    @Published private(set) var menuPage: MenuPage = .main
    @Published var menuIndex = 0
    /// Ещё не поехали — титульный экран; поехали — меню паузы.
    @Published private(set) var started = false
    var mainItems: [String] {
        started ? ["ПРОДОЛЖИТЬ", "ЗАНОВО", "ГАРАЖ", "МОДЫ", "УПРАВЛЕНИЕ", "ВЫЙТИ"] : ["ЕХАТЬ", "ГАРАЖ", "МОДЫ", "УПРАВЛЕНИЕ", "ВЫЙТИ"]
    }
    /// Машина, на которую смотрим в гараже.
    @Published private(set) var garagePick: VehicleKind = .jeep
    let music = MenuMusic()
    /// Музыка в меню: □ на руле, M на клавиатуре или кнопка в меню. Запоминается.
    @Published private(set) var musicOn = UserDefaults.standard.object(forKey: "music") as? Bool ?? true

    func toggleMusic() {
        musicOn.toggle()
        UserDefaults.standard.set(musicOn, forKey: "music")
        music.target = menuOpen && musicOn ? 1 : 0
    }
    private var pausedFlag = false            // под keyLock
    /// Раздел «Управление»: какому действию ждём кнопку (главный поток) и флаг для потока рендера (под keyLock).
    @Published private(set) var capture: ControlAction?
    /// Меняется при каждой правке раскладки — чтобы меню и подсказки перерисовались.
    @Published private(set) var bindingsVersion = 0
    private var captureFlag = false
    private var pendingRestart: VehicleKind?  // под keyLock
    private var prevHat = 8
    private var pausedForceSent = false

    let scene = SCNScene()
    private(set) var car: Vehicle
    private(set) var kind: VehicleKind
    private var propsNode = SCNNode()
    private let world = World()
    private let startPoint: SCNVector3
    let chaseCamera = SCNNode()
    weak var view: SCNView?

    private let wheel: WheelController
    private let input: InputBox
    private let range: Int
    var onExit: (() -> Void)?

    // Состояние, которым пользуется только поток рендера.
    private var gear: Gear = .drive
    private var cameraMode: CameraMode = .chase
    private var prevButtons: Set<Int> = []
    private var prevActions: Set<ControlAction> = []
    /// Турбо взведено (✕): тогда газ раскручивает турбину.
    private var turboArmed = false
    private var lastTime: TimeInterval = 0
    private var prevSteer: Double = 0
    private var prevVy: Float = 0
    private var jolt: Double = 0          // текущий толчок от удара, со знаком
    private var shake: Double = 0         // тряска от удара/кочек, амплитуда
    private var steerVelSmooth: Double = 0
    private var diffSlow: Double = 0
    private var bump: Double = 0
    private var shakePhase: Double = 0
    private var ffOut: Double = 0
    private var treesToFell: [(SCNNode, SIMD3<Float>, Float, Bool)] = []   // ёлка, куда толкнуть, скорость, сбила машина
    private var frameVel = SIMD3<Float>(0, 0, 0)

    // MARK: Моды (турбо, крылья). Флаги пишет меню (главный поток), читает игра — под keyLock.
    @Published private(set) var modTurbo = UserDefaults.standard.bool(forKey: "modTurbo")
    @Published private(set) var modWings = UserDefaults.standard.bool(forKey: "modWings")
    @Published private(set) var modWeapons = UserDefaults.standard.bool(forKey: "modWeapons")
    private var modFlags = (turbo: UserDefaults.standard.bool(forKey: "modTurbo"), wings: UserDefaults.standard.bool(forKey: "modWings"),
                            weapons: UserDefaults.standard.bool(forKey: "modWeapons"))
    private var appliedMods: [Bool]?
    /// Крылья раскрыты (□ на руле, Q на клавиатуре). Сложены — парения нет.
    private var wingsDeployed = false
    private lazy var armory: Armory = {
        let a = Armory(scene: scene, audio: audio)
        a.log = log
        a.onFellTree = { [weak self] tree, dir, speed in self?.treesToFell.append((tree, dir, speed, false)) }
        a.onBlast = { [weak self] c, k in self?.blast(at: c, strength: k) }
        a.onExplode = { [weak self] c, k in
            self?.targets.blast(at: c, strength: k)
            self?.sky.blast(at: c, strength: k)
        }
        a.onBulletHit = { [weak self] n, p, d in
            guard let self else { return false }
            if self.sky.bullet(n, at: p, dir: d) { return true }
            return self.targets.bullet(n, at: p, dir: d)
        }
        return a
    }()
    /// Боты и строения.
    private lazy var targets: Targets = {
        let t = Targets(scene: scene)
        t.log = { [weak self] in self?.log?($0) }
        t.onSecondary = { [weak self] c, k in self?.armory.detonate(at: c, strength: k) }
        t.onHit = { [weak self] kind in self?.registerHit(kind, killed: false) }
        t.onDestroyed = { [weak self] kind in self?.registerHit(kind, killed: true) }
        if let n = ProcessInfo.processInfo.environment["BARANKA_BOTS"], let v = Int(n) { t.botTarget = v }
        return t
    }()
    /// Небо: облака, птицы, самолёты, спутники и корабли. Сбиваемые отдают сюда попадания.
    private lazy var sky: Sky = {
        let s = Sky(scene: scene)
        s.log = { [weak self] in self?.log?($0) }
        s.onExplodeAt = { [weak self] c, k in self?.armory.detonate(at: c, strength: k) }
        s.onDestroyed = { [weak self] kind in self?.registerHit(kind, killed: true) }
        return s
    }()
    private var wingOpen: Double = 0
    private var turboPower: Double = 0

    // Трюк: оборот через крышу. Логика — в applyTrick, здесь только состояние.
    private struct Trick {
        let start: TimeInterval
        let duration: Double
        let dir: Float              // −1 влево, +1 вправо
        let axis: SIMD3<Float>      // ось вращения — нос машины
        let boost: Bool             // подскок и снос (на земле); в полёте только оборот
    }
    private var trick: Trick?
    private var trickCooldown: TimeInterval = 0
    private var trickLogged = -1
    private var trickTested = false
    private var rollArmed = true     // руль вернулся к центру — можно новый кувырок в парении
    private lazy var trickTestAt: TimeInterval = Double(ProcessInfo.processInfo.environment["BARANKA_TRICK_AT"] ?? "") ?? 2

    func setMod(turbo: Bool? = nil, wings: Bool? = nil, weapons: Bool? = nil) {
        if let turbo { modTurbo = turbo; UserDefaults.standard.set(turbo, forKey: "modTurbo") }
        if let wings { modWings = wings; UserDefaults.standard.set(wings, forKey: "modWings") }
        if let weapons { modWeapons = weapons; UserDefaults.standard.set(weapons, forKey: "modWeapons") }
        keyLock.lock(); modFlags = (modTurbo, modWings, modWeapons); keyLock.unlock()
    }
    private var lastHUD: TimeInterval = 0
    private var hitMeter: Double = 0
    private var hitMarker: Double = 0          // отклик прицела на попадание
    private var killFlash: Double = 0          // вспышка «уничтожено»
    private var killName: String?
    private var hull: Double = 1               // прочность корпуса
    private var lastDamageTime: TimeInterval = -1  // одно приземление — один урон, а не на каждую точку контакта
    private var pendingCrash = false           // разбиться — между кадрами, не в обработчике столкновений
    private var wrecked = false                // разбились: ждём кнопку восстановления
    private var respawnPoint = SIMD3<Float>(0, 0, 0)
    private var lastForceSent: Double = 0
    private var flippedSince: TimeInterval = 0
    private var stuckSince: TimeInterval = 0
    private var sunkSince: TimeInterval = 0
    private var rideHeight: Float?
    private var lastGas: Double = 0
    private var notice: String?
    private var noticeUntil: TimeInterval = 0
    private var slipAmount: Double = 0
    private var launchBudget: Double = 1.2
    private var mud: Double = 0
    private var road: Double = 0
    private var spinAngle: [Double] = [0, 0, 0, 0]
    let audio = DriveAudio()
    private var lastHitTime: TimeInterval = -1
    private var lastHitMagnitude: Double = 0

    // Клавиатура (если руля нет или для проверки).
    private let keyLock = NSLock()
    private var keys: Set<UInt16> = []
    private var keySteer: Double = 0
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    // Камера мышью (пишет главный поток, читает поток рендера — под keyLock).
    private var orbitYaw: Double = 0
    private var orbitPitch: Double = 0
    private var orbitZoom: Double = 1
    private var lastMouseUse: TimeInterval = 0
    private var mouseHeld = false
    private var dragPoint: NSPoint?
    private var lastKeyUse: TimeInterval = 0

    /// Автопилот для самопроверки: (газ, тормоз, руль −1…1) по времени.
    var autopilot: ((TimeInterval) -> (Double, Double, Double))?
    private var startTime: TimeInterval = 0
    var log: ((String) -> Void)?

    @MainActor init(wheel: WheelController) {
        self.wheel = wheel
        input = wheel.input
        range = wheel.range
        let startX = Float(ProcessInfo.processInfo.environment["BARANKA_START_X"] ?? "") ?? 0
        let startZ = Float(ProcessInfo.processInfo.environment["BARANKA_START_Z"] ?? "") ?? 6
        let startLift = Float(ProcessInfo.processInfo.environment["BARANKA_START_LIFT"] ?? "") ?? 0
        startPoint = SCNVector3(startX, Terrain.height(startX, startZ) + 1.1 + startLift, startZ)
        let saved = ProcessInfo.processInfo.environment["BARANKA_VEHICLE"] ?? UserDefaults.standard.string(forKey: "vehicle") ?? ""
        kind = VehicleKind(rawValue: saved) ?? .jeep
        car = Vehicle(kind: kind, at: startPoint)
        super.init()
        if let m = ProcessInfo.processInfo.environment["BARANKA_MODS"] {
            modFlags = (m.contains("turbo"), m.contains("wings"), m.contains("weapons"))
        }
        // Истребитель появляется в полётном виде: крылья раскрыты, турбина заведена.
        wingsDeployed = kind.alwaysArmed
        turboArmed = kind.alwaysArmed
        // Для проверки: BARANKA_CAMERA=hood|cockpit.
        switch ProcessInfo.processInfo.environment["BARANKA_CAMERA"] {
        case "hood": cameraMode = .hood
        case "cockpit": cameraMode = .cockpit
        default: break
        }
        buildScene()
    }

    // MARK: - Сцена

    private func buildScene() {
        let skyColor = NSColor(calibratedRed: 0.62, green: 0.78, blue: 0.93, alpha: 1)
        scene.background.contents = skyColor
        scene.fogColor = skyColor
        // Туман прячет край построенного мира (5×5 квадратов по 160 м вокруг машины).
        scene.fogStartDistance = 110
        scene.fogEndDistance = 290
        scene.lightingEnvironment.contents = skyColor
        scene.lightingEnvironment.intensity = 0.8

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.intensity = 1300
        sun.light!.color = NSColor(calibratedRed: 1, green: 0.96, blue: 0.88, alpha: 1)
        sun.light!.castsShadow = true
        sun.light!.shadowMode = .deferred
        sun.light!.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.light!.orthographicScale = 45
        sun.light!.shadowRadius = 2
        sun.light!.shadowColor = NSColor(white: 0, alpha: 0.45)
        sun.light!.automaticallyAdjustsShadowProjection = true
        sun.light!.maximumShadowDistance = 90
        sun.eulerAngles = SCNVector3(-0.95, 0.6, 0)
        scene.rootNode.addChildNode(sun)

        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light!.type = .ambient
        amb.light!.intensity = 350
        scene.rootNode.addChildNode(amb)

        world.loadNow(around: Float(startPoint.x), Float(startPoint.z))
        scene.rootNode.addChildNode(world.root)
        propsNode = Props.makeNode()
        scene.rootNode.addChildNode(propsNode)
        // Для проверки: ёлка в 40 м по курсу от старта.
        if ProcessInfo.processInfo.environment["BARANKA_TREE_TEST"] != nil {
            propsNode.addChildNode(Props.tree(at: Float(startPoint.x), Float(startPoint.z) - 40, scale: 1.2))
        }
        scene.rootNode.addChildNode(car.chassis)
        scene.rootNode.addChildNode(targets.root)
        scene.rootNode.addChildNode(sky.root)

        scene.physicsWorld.timeStep = 1.0 / 120
        scene.physicsWorld.gravity = SCNVector3(0, -9.81, 0)
        scene.physicsWorld.contactDelegate = self
        scene.physicsWorld.addBehavior(car.vehicle)

        chaseCamera.camera = Vehicle.makeCamera(fov: 62)
        chaseCamera.position = SCNVector3(0, 4, 16)
        scene.rootNode.addChildNode(chaseCamera)
    }

    var currentCamera: SCNNode {
        switch cameraMode {
        case .chase: chaseCamera
        case .hood: car.hoodCamera
        case .cockpit: car.cockpitCamera
        }
    }

    // MARK: - Жизненный цикл

    func start() {
        if autopilot == nil { DispatchQueue.main.async { [wheel] in wheel.beginGame() } }
        if ProcessInfo.processInfo.environment["BARANKA_MUTE"] == nil { audio.start() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            guard let self else { return e }
            if self.menuOpen {
                if e.type == .keyDown {
                    switch e.keyCode {
                    case 126, 13: self.menu(.up)
                    case 125, 1: self.menu(.down)
                    case 123, 0: self.menu(.left)
                    case 124, 2: self.menu(.right)
                    case 36, 49, 76: self.menu(.ok)
                    case 53: self.menu(.back)
                    case 46: self.toggleMusic() // M
                    default: break
                    }
                }
                return nil
            }
            if e.type == .keyDown, e.keyCode == 53 { self.toggleMenu(); return nil } // Esc — меню
            self.keyLock.lock()
            if e.type == .keyDown { self.keys.insert(e.keyCode) } else { self.keys.remove(e.keyCode) }
            self.keyLock.unlock()
            return nil
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
            .leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp,
        ]) { [weak self] e in
            guard let self else { return e }
            self.keyLock.lock()
            switch e.type {
            case .leftMouseDown, .rightMouseDown:
                self.mouseHeld = true
                self.dragPoint = e.locationInWindow
            case .leftMouseUp, .rightMouseUp:
                self.mouseHeld = false
                self.dragPoint = nil
            case .scrollWheel:
                let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.01 : e.scrollingDeltaY * 0.08
                self.orbitZoom = min(3, max(0.45, self.orbitZoom * (1 - d)))
            default:
                // Смещение считаем по координатам курсора: у части событий deltaX/deltaY пустые.
                let loc = e.locationInWindow
                let last = self.dragPoint ?? loc
                self.dragPoint = loc
                self.mouseHeld = true
                self.orbitYaw -= Double(loc.x - last.x) * 0.007
                self.orbitPitch = min(1.0, max(-0.35, self.orbitPitch - Double(loc.y - last.y) * 0.005))
            }
            self.lastMouseUse = ProcessInfo.processInfo.systemUptime
            self.keyLock.unlock()
            return e
        }
    }

    func stop() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
        view?.delegate = nil
        view?.isPlaying = false
        audio.stop()
        music.stop()
        DispatchQueue.main.async { [wheel] in wheel.endGame() }
    }

    // MARK: - Кадр (поток рендера)

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if lastTime == 0 { lastTime = time; startTime = time; return }
        let dt = min(0.05, max(0.001, time - lastTime))
        lastTime = time

        let (state, connected) = input.snapshot
        var steer = 0.0, gas = 0.0, brake = 0.0

        // Клавиатура: стрелки/WASD.
        keyLock.lock(); let k = keys; keyLock.unlock()
        let left = k.contains(123) || k.contains(0), right = k.contains(124) || k.contains(2)
        let up = k.contains(126) || k.contains(13), down = k.contains(125) || k.contains(1)
        let target: Double = left ? -1 : right ? 1 : 0
        keySteer += (target - keySteer) * min(1, dt * (target == 0 ? 6 : 3))
        let keyboardActive = left || right || up || down
        if keyboardActive { lastKeyUse = time }
        let useKeyboard = !connected || time - lastKeyUse < 1.5

        if let ap = autopilot {
            (gas, brake, steer) = ap(time - startTime)
        } else if useKeyboard {
            steer = keySteer; gas = up ? 1 : 0; brake = down ? 1 : 0
        }
        if connected && autopilot == nil && !useKeyboard {
            steer = state.steeringNormalized
            gas = state.gas
            brake = state.brake
        }

        // Кнопки руля → действия по раскладке (её меняют в меню «Управление»); клавиатура — действия напрямую.
        let wheelButtons = connected ? state.buttons : []
        let newly = wheelButtons.subtracting(prevButtons)
        prevButtons = wheelButtons
        keyLock.lock(); let armed = modFlags.weapons || kind.alwaysArmed; let capturing = captureFlag; keyLock.unlock()
        // В парении рычаг КПП — руль высоты; с оружием лепестки — курки (см. Bindings.actions).
        let gliding = wingOpen > 0.7 // режим полёта — по раскрытым крыльям
        var acts = Bindings.shared.actions(for: wheelButtons, armed: armed, gliding: gliding)
        var keyActs = Set<ControlAction>()
        if k.contains(15) { keyActs.insert(.reset) }                                  // R
        if k.contains(8) { keyActs.insert(.camera) }                                  // C
        if k.contains(11) { keyActs.formUnion(gliding ? [.pitchUp] : [.gearReverse]) } // B
        if k.contains(5) { keyActs.formUnion(gliding ? [.pitchDown] : [.gearForward]) } // G
        if k.contains(4) { keyActs.insert(.horn) }                                    // H
        if k.contains(49) { keyActs.insert(.turbo) }                                  // пробел
        if k.contains(12) { keyActs.insert(.wings) }                                  // Q
        if k.contains(6) { keyActs.insert(.trickLeft) }                               // Z
        if k.contains(7) { keyActs.insert(.trickRight) }                              // X
        if armed && k.contains(14) { keyActs.insert(.rocket) }                        // E
        if armed && k.contains(3) { keyActs.insert(.gun) }                            // F
        if let raw = ProcessInfo.processInfo.environment["BARANKA_REVERSE_AT"], let at = Double(raw), time - startTime > at {
            keyActs.insert(.gearReverse) // проверка: рычаг на себя на ходу
        }
        if let raw = ProcessInfo.processInfo.environment["BARANKA_RESET_AT"], let at = Double(raw), time - startTime > at {
            keyActs.insert(.reset) // проверка: восстановление после аварии
        }
        if let f = ProcessInfo.processInfo.environment["BARANKA_FIRE"], time - startTime > 2, armed {
            if f.contains("rocket") { keyActs.insert(.rocket) }
            if f.contains("gun") { keyActs.insert(.gun) }
        }
        acts.formUnion(keyActs)
        // Пока ждём кнопку для раскладки — игра кнопок не видит.
        if capturing { acts.removeAll() }
        let tapped = acts.subtracting(prevActions)
        prevActions = acts

        // Передачи. Задняя — только на земле и на малой скорости: на полном ходу или при подъёме,
        // потянув рычаг на себя, иначе случайно включался задний ход.
        let canShift = !airborne && wingOpen < 0.05
        if tapped.contains(.gearReverse) {
            if canShift && abs(speed) <= 2.5 {
                gear = .reverse
                log?(String(format: "ПЕРЕДАЧА R при %.1f км/ч", abs(speed) * 3.6))
            } else if canShift {
                showNotice("Задний ход — только на малой скорости", for: 1.6)
                log?(String(format: "ЗАДНИЙ ХОД ОТКАЗ: %.0f км/ч", abs(speed) * 3.6))
            }
        }
        if tapped.contains(.gearForward), canShift { gear = .drive }
        let pitchCmd: Double = (acts.contains(.pitchUp) ? 1 : 0) - (acts.contains(.pitchDown) ? 1 : 0)
        if tapped.contains(.wings) { wingsDeployed.toggle() }
        if tapped.contains(.turbo) {
            keyLock.lock(); let hasTurbo = modFlags.turbo; keyLock.unlock()
            if hasTurbo {
                turboArmed.toggle()
                showNotice(turboArmed ? "Турбо взведено — жми газ" : "Турбо выключено", for: 1.2)
            }
        }
        if tapped.contains(.reset) { resetCar() }
        if tapped.contains(.camera) { cycleCamera() }
        if tapped.contains(.menu) { DispatchQueue.main.async { self.toggleMenu() } }

        // Пауза и перезапуск.
        keyLock.lock()
        let paused = pausedFlag
        let restartKind = pendingRestart
        pendingRestart = nil
        keyLock.unlock()
        if let restartKind { performRestart(restartKind) }
        let here = car.chassis.presentation.simdWorldPosition
        world.update(around: here.x, here.z)
        fellTrees()
        if pendingCrash { pendingCrash = false; crash(at: time) }
        if !paused { targets.update(dt: dt, player: here) }
        if !paused { sky.update(dt: dt, player: here) }
        let hatNow = connected ? state.hat : 8
        defer { prevHat = hatNow }
        if paused {
            // «Управление»: первая нажатая кнопка руля достаётся выбранному действию (или снимается с него).
            if capturing {
                if let b = newly.min() { DispatchQueue.main.async { self.finishCapture(button: b) } }
                audio.horn = false
                return
            }
            var cmd: MenuCommand?
            if hatNow != prevHat {
                switch hatNow {
                case 0: cmd = .up
                case 2: cmd = .right
                case 4: cmd = .down
                case 6: cmd = .left
                default: break
                }
            }
            if !newly.isDisjoint(with: [1, 15]) { cmd = .ok }      // ✕ или Enter
            if newly.contains(3) { cmd = .back }                   // ○
            if newly.contains(2) { DispatchQueue.main.async { self.toggleMusic() } } // □ — музыка
            if let cmd { DispatchQueue.main.async { self.menu(cmd) } }
            if !pausedForceSent {
                pausedForceSent = true
                DispatchQueue.main.async { [wheel] in wheel.setGameForce(0) }
            }
            audio.horn = false
            return
        }
        pausedForceSent = false
        // Разбились: физика машины спит, ждём любую кнопку для восстановления.
        if wrecked {
            if !tapped.isEmpty, !tapped.contains(.menu) { respawn(at: time) }
            updateCamera(dt: dt)
            audio.horn = false
            audio.jet = 0
            let vp0 = renderer.currentViewport
            let aspect0 = vp0.height > 1 ? Float(vp0.width / vp0.height) : 1.6
            publishHUD(time: time, dt: dt, steer: 0, gas: 0, brake: 0, force: 0,
                       useKeyboard: false, aim: nil, aspect: aspect0)
            return
        }
        audio.horn = acts.contains(.horn)
        if tapped.contains(.trickLeft) { startTrick(dir: -1, at: time) }
        if tapped.contains(.trickRight) { startTrick(dir: 1, at: time) }
        if let raw = ProcessInfo.processInfo.environment["BARANKA_TRICK"], !trickTested, time - startTime > trickTestAt {
            trickTested = true
            if raw.contains("left") { startTrick(dir: -1, at: time) }
            if raw.contains("right") { startTrick(dir: 1, at: time) }
        }
        if let raw = ProcessInfo.processInfo.environment["BARANKA_REVERSE_AT"], let at = Double(raw), time - startTime > at {
            keyActs.insert(.gearReverse) // проверка: рычаг на себя на ходу
        }

        lastGas = gas
        // Руль в кабине поворачивается на те же градусы, что и настоящий (при 900° — до 450° в каждую сторону).
        car.steeringSpin.eulerAngles.y = CGFloat(-steer * Double(range) / 2 * .pi / 180)
        drive(steer: steer, gas: gas, brake: brake, dt: dt)
        if ProcessInfo.processInfo.environment["BARANKA_X"] != nil, time - startTime > 2 { turboArmed = true }
        if ProcessInfo.processInfo.environment["BARANKA_WINGS"] != nil, time - startTime > 2 { wingsDeployed = true }
        applyMods(steer: steer, gas: gas, brake: brake, pitchCmd: pitchCmd, dt: dt)
        glideTrick(steer: steer, time: time)
        applyTrick(time: time)
        let vp = renderer.currentViewport
        let aspect = vp.height > 1 ? Float(vp.width / vp.height) : 1.6
        var aim: Armory.Aim?
        if armed {
            let a = computeAim()
            aim = a
            armory.aim = a
            armory.update(dt: dt, car: car, carVel: frameVel, rocketHeld: acts.contains(.rocket), gunHeld: acts.contains(.gun))
        }
        updateWheelVisuals(gas: gas, dt: dt)
        keepOnMap(time: time)
        updateCamera(dt: dt)
        updateAudio(gas: gas)
        let force = forceFeedback(steer: steer, dt: dt)

        if autopilot == nil, abs(force - lastForceSent) > 0.004 || time - lastHUD > 0.2 {
            lastForceSent = force
            DispatchQueue.main.async { [wheel] in wheel.setGameForce(force) }
        }

        publishHUD(time: time, dt: dt, steer: steer, gas: gas, brake: brake, force: force,
                   useKeyboard: useKeyboard, aim: aim, aspect: aspect)
    }

    /// Панель приборов и журнал самопроверки: обновляется ~15 раз в секунду.
    private func publishHUD(time: TimeInterval, dt: Double, steer: Double, gas: Double, brake: Double,
                            force: Double, useKeyboard: Bool, aim: Armory.Aim?, aspect: Float) {
        hitMeter = max(0, hitMeter - dt * 1.5)
        hitMarker = max(0, hitMarker - dt * 4)
        killFlash = max(0, killFlash - dt * 0.9)
        guard time - lastHUD > 1.0 / 15 else { return }
        lastHUD = time
        let pp = car.chassis.presentation
        var h = DriveHUD(speedKmh: abs(speed) * 3.6, gear: gear, steerDeg: steer * Double(range) / 2,
                         gas: gas, brake: brake, force: force, airborne: airborne, lastHit: hitMeter,
                         camera: ["Сзади", "С капота", "Из кабины"][cameraMode.rawValue] + " · " + kind.title,
                         usingKeyboard: useKeyboard && autopilot == nil,
                         notice: time < noticeUntil ? notice : nil, inMud: mud > 0.4,
                         turbo: turboPower > 0.3, turboArmed: turboArmed, wings: wingOpen > 0.5,
                         flying: wingOpen > 0.5,
                         roll: rollRadians(pp) * 180 / .pi,
                         pitch: Double(asin(max(-1, min(1, pp.simdWorldFront.y)))) * 180 / .pi,
                         altitude: Double(max(0, pp.simdWorldPosition.y - Terrain.height(pp.simdWorldPosition.x, pp.simdWorldPosition.z) - (rideHeight ?? 0.8))),
                         climb: Double(frameVel.y), kills: targets.kills + sky.kills)
        h.aimAt = aim.flatMap { screenPoint($0.point, aspect: aspect) }
        h.lockOn = aim?.lock != nil
        h.lockAt = aim?.lock.flatMap { screenPoint($0, aspect: aspect) }
        if ProcessInfo.processInfo.environment["BARANKA_DEBUG_WEAPONS"] != nil,
           let a = h.aimAt, Int(time * 2) != Int((time - dt) * 2) {
            log?(String(format: "ПРИЦЕЛ на экране: x %.2f, y %.2f, захват %@", a.x, a.y, h.lockOn ? "есть" : "нет"))
        }
        h.hitMarker = hitMarker
        h.killFlash = killFlash
        h.killName = killName
        h.integrity = hull
        h.wrecked = wrecked
        h.botKills = targets.botKills
        h.structureKills = targets.structureKills
        h.planeKills = sky.planeKills
        h.satelliteKills = sky.satelliteKills
        h.shipKills = sky.shipKills
        DispatchQueue.main.async { if self.hud != h { self.hud = h } }
        if let log {
            let p = car.chassis.presentation.position
            log(String(format: "t=%5.2f  v=%6.1f км/ч  pos=(%6.1f, %5.1f, %6.1f)  курс=%6.1f°  руль=%+.2f  сила=%+.2f  букс=%.2f  крен=%+4.0f°%@",
                       time - startTime, speed * 3.6, p.x, p.y, p.z, heading * 180 / .pi, steer, force, slipAmount,
                       Double(asin(max(-1, min(1, car.chassis.presentation.simdWorldRight.y)))) * 180 / .pi,
                       airborne ? "  В ВОЗДУХЕ" : ""))
        }
    }

    /// Повалить ёлки, в которые врезались (между кадрами: менять тела внутри обработчика столкновений нельзя).
    private func fellTrees() {
        guard !treesToFell.isEmpty else { return }
        let list = treesToFell
        treesToFell.removeAll()
        for (tree, dir, speed, byCar) in list where tree.physicsBody?.type == .static {
            let s = Float(tree.scale.y == 0 ? 1 : 1)
            let crown = tree.childNodes.last?.position.y ?? 4.2
            let scale = Float(crown) / 4.2 * s
            let body = Props.treeBody(scale: scale, dynamic: true)
            tree.physicsBody = body
            // Толчок по верхушке — дерево заваливается вперёд по ходу машины.
            let push = dir * speed * Float(body.mass) * 0.35
            body.applyForce(SCNVector3(push.x, 0, push.z), at: SCNVector3(0, CGFloat(3.5 * scale), 0), asImpulse: true)
            guard byCar else { continue }
            // Машина сносит ёлку и едет дальше, потеряв часть скорости.
            let keep = dir * speed * 0.6
            let cv = car.chassis.physicsBody?.velocity ?? SCNVector3Zero
            car.chassis.physicsBody?.velocity = SCNVector3(CGFloat(keep.x), cv.y, CGFloat(keep.z))
            log?(String(format: "ЁЛКА ПОВАЛЕНА на %.0f км/ч", speed * 3.6))
        }
    }

    // MARK: - Прицел и попадания

    /// Крен вокруг носа в радианах: 0 — ровно, + — правое крыло вниз.
    private func rollRadians(_ p: SCNNode) -> Double {
        let fwd = p.simdWorldFront
        let ref = abs(fwd.y) > 0.95 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0)
        let right0 = simd_normalize(simd_cross(fwd, ref))
        let up0 = simd_cross(right0, fwd)
        return Double(atan2(simd_dot(p.simdWorldUp, right0), simd_dot(p.simdWorldUp, up0)))
    }

    /// Куда смотрит ствол: линия от пулемёта вдоль машины, чуть вниз, и цель рядом с ней.
    /// Прицеливаться по центру камеры нельзя: камера смотрит на машину сверху и увела бы ствол в землю.
    private func computeAim() -> Armory.Aim {
        let p = car.chassis.presentation
        let m = car.gunMuzzle
        let muzzle = p.simdConvertPosition(SIMD3<Float>(Float(m.x), Float(m.y), Float(m.z)), to: nil)
        // −0.012 рад (≈0.7°): ствол на крыше, без этого пули идут выше цели вдали.
        let dir = simd_normalize(p.simdWorldFront + p.simdWorldUp * -0.012)
        let far = muzzle + dir * 320
        let hit = scene.physicsWorld.rayTestWithSegment(from: SCNVector3(muzzle), to: SCNVector3(far), options: [
            .collisionBitMask: PhysicsMask.terrain | PhysicsMask.obstacle,
            .searchMode: SCNPhysicsWorld.TestSearchMode.closest,
        ]).first
        let hitPoint = hit.map { SIMD3<Float>(Float($0.worldCoordinates.x), Float($0.worldCoordinates.y), Float($0.worldCoordinates.z)) } ?? far
        let dist = simd_distance(muzzle, hitPoint)
        // В упор (упёрлись носом в склон) — прицел не рисуем за спиной.
        let point = dist < 6 ? muzzle + dir * 6 : hitPoint
        let tLock = targets.aimTarget(near: muzzle, direction: dir, maxAngle: 0.11, maxDistance: 300)?.point
        let sLock = sky.aimTarget(near: muzzle, direction: dir, maxAngle: 0.11, maxDistance: 400)
        // Захватываем то, что ближе к линии прицела.
        var lock: SIMD3<Float>?
        var bestAngle = Float.greatestFiniteMagnitude
        for p in [tLock, sLock].compactMap({ $0 }) {
            let rel = p - muzzle
            let d = simd_length(rel)
            guard d > 2 else { continue }
            let angle = acos(max(-1, min(1, simd_dot(rel / d, dir))))
            if angle < bestAngle { bestAngle = angle; lock = p }
        }
        return Armory.Aim(point: point, direction: dir, lock: lock)
    }

    /// Точка мира на экране (0…1 от левого верхнего угла) или nil, если она за камерой или за кадром.
    private func screenPoint(_ world: SIMD3<Float>, aspect: Float) -> CGPoint? {
        let cam = currentCamera.presentation
        let rel = world - cam.simdWorldPosition
        let depth = simd_dot(rel, cam.simdWorldFront)
        guard depth > 0.5 else { return nil }
        let fov = Float(currentCamera.camera?.fieldOfView ?? 60) * .pi / 180
        let tanV = tan(fov / 2)
        let u = 0.5 + 0.5 * simd_dot(rel, cam.simdWorldRight) / (depth * tanV * aspect)
        let v = 0.5 - 0.5 * simd_dot(rel, cam.simdWorldUp) / (depth * tanV)
        guard u > -0.15, u < 1.15, v > -0.15, v < 1.15 else { return nil }
        return CGPoint(x: Double(min(1, max(0, u))), y: Double(min(1, max(0, v))))
    }

    /// Попали в цель: маленький маркер; уничтожили — большая вспышка с названием.
    private func registerHit(_ kind: String, killed: Bool) {
        hitMarker = 1
        if killed {
            killFlash = 1
            killName = kind
        }
    }

    // MARK: - Моды

    /// Турбо: ✕ взводит, дальше педаль газа раскручивает турбину (тяга вперёд, сила — по педали).
    /// Крылья: □ раскрывает и складывает, в воздухе машина планирует. Оба мода — летающая машина.
    private func applyMods(steer: Double, gas: Double, brake: Double, pitchCmd: Double, dt: Double) {
        keyLock.lock(); var want = modFlags; keyLock.unlock()
        // Истребитель всегда с крыльями, турбиной и оружием.
        if kind.alwaysArmed { want = (turbo: true, wings: true, weapons: true) }
        if appliedMods != [want.turbo, want.wings, want.weapons] {
            car.setMods(turbo: want.turbo, wings: want.wings, weapons: want.weapons)
            appliedMods = [want.turbo, want.wings, want.weapons]
            if !want.wings { wingOpen = 0; wingsDeployed = false; car.setWings(0) }
            if !want.turbo { turboPower = 0; turboArmed = false; car.setJet(0) }
        }
        guard let body = car.chassis.physicsBody else { return }
        let p = car.chassis.presentation
        let fwd = p.simdWorldFront, up = p.simdWorldUp, right = p.simdWorldRight
        var v = frameVel
        var changed = false

        // Турбина.
        // На заднем ходу по земле турбина молчит — дует только вперёд.
        let turboReady = turboArmed
        let jetGas = want.turbo && turboReady && (gear == .drive || airborne) ? gas : 0
        turboPower += (jetGas - turboPower) * min(1, dt * 8)
        car.setJet(turboPower)
        if turboPower > 0.05 {
            let along = Double(simd_dot(v, fwd))
            let accel = 13 * turboPower * max(0, 1 - along / 95) // до ~340 км/ч
            v += fwd * Float(accel * dt)
            changed = true
        }

        // Крылья.
        let wantOpen = want.wings && wingsDeployed
        wingOpen += ((wantOpen ? 1 : 0) - wingOpen) * min(1, dt * 4)
        car.setWings(wingOpen)
        // Режим полёта — сразу после раскрытия крыльев: крен и тангаж слушаются, приборка на экране.
        if want.wings && wingOpen > 0.7 && trick == nil {
            if airborne {
                let vf = max(0, Double(simd_dot(v, fwd)))
                // Подъёмная сила: на ~80 км/ч держит вес; тормоз задирает нос и добавляет подъёма.
                // Сами крылья держат чуть меньше веса — плавное снижение; тормоз (нос вверх) — набор высоты.
                // Газ — тяга вперёд, тормоз — воздушный тормоз.
                v += fwd * Float(gas * 9 * dt)
                if brake > 0.05 { v -= fwd * Float(brake * 7 * dt) * (simd_dot(v, fwd) > 0 ? 1 : 0) }
                // Подъём зависит от руля высоты (рычаг КПП): нос вверх — больше, нос вниз — меньше.
                let liftK = max(0.3, 0.95 + 0.8 * max(0, pitchCmd) - 0.5 * max(0, -pitchCmd))
                let lift = min(9.81 * liftK, 9.81 * pow(vf / 16.7, 2) * liftK)
                v += up * Float(lift * dt)
                // Самолётное сопротивление: немного гасит скорость, без турбины — планирование.
                v -= fwd * Float(0.015 * vf * vf / 30 * dt)
                // Скорость понемногу поворачивает туда, куда смотрит нос.
                let speedNow = simd_length(v)
                if speedNow > 1 {
                    let aligned = simd_normalize(v) * (1 - Float(min(1, dt * 1.5))) + fwd * Float(min(1, dt * 1.5))
                    v = simd_normalize(aligned) * speedNow
                }
            }
            // Крен один к одному с рулём: угол руля (полдиапазона) — это угол крена машины.
            // Полный оборот руля — полный оборот крена. Отпустил руль — машина встала ровно.
            let wheelAngle = steer * Double(range) / 2 * .pi / 180
            let actual = rollRadians(p)
            let unwrapped = actual + 2 * .pi * ((wheelAngle - actual) / (2 * .pi)).rounded()
            let wRoll = (wheelAngle - unwrapped) * 6
            // Рычаг на себя — нос вверх, от себя — вниз; отпущен — ровно (с тягой) или чуть вниз (планирование).
            let pitch = Double(asin(max(-1, min(1, fwd.y))))
            let powered = turboPower > 0.3 || gas > 0.3
            let targetPitch = pitchCmd > 0 ? 0.38 : pitchCmd < 0 ? -0.42 : (powered ? 0.0 : -0.1)
            let wPitch = (targetPitch - pitch) * 2.5
            let wYaw = -steer * 0.9
            let wv = fwd * Float(wRoll) + right * Float(wPitch) + SIMD3<Float>(0, 1, 0) * Float(wYaw)
            let len = simd_length(wv)
            body.angularVelocity = len > 0.0001
                ? SCNVector4(CGFloat(wv.x / len), CGFloat(wv.y / len), CGFloat(wv.z / len), CGFloat(len))
                : SCNVector4Zero
            changed = true
        }
        if changed { body.velocity = SCNVector3(CGFloat(v.x), CGFloat(v.y), CGFloat(v.z)) }
        // Шасси убираются в полёте и выпускаются на земле.
        car.setGear(down: !(wingOpen > 0.6 && airborne))
        audio.jet = turboPower
    }

    /// Взрыв рядом с машиной: толкает её и дёргает руль.
    private func blast(at c: SIMD3<Float>, strength: Float) {
        let pos = car.chassis.presentation.simdWorldPosition
        let d = simd_distance(pos, c)
        guard d < 12, let body = car.chassis.physicsBody else { return }
        let k = (1 - d / 12) * strength
        var away = pos - c
        away = simd_length(away) > 0.01 ? simd_normalize(away + SIMD3(0, 0.7, 0)) : SIMD3(0, 1, 0)
        let v = frameVel + away * 9 * k
        body.velocity = SCNVector3(v)
        let local = car.chassis.presentation.simdConvertPosition(c, from: nil)
        jolt = Double(max(-1, min(1, -local.x / 2))) * Double(0.4 + 0.5 * k)
        hitMeter = max(hitMeter, Double(0.4 + 0.6 * k))
        hull = max(0, hull - Double(k) * 0.5)
        if hull <= 0 { pendingCrash = true }
    }

    // MARK: - Трюки

    /// В парении: полруля — уже полный крен, чуть сильнее — кувырок, как кнопкой.
    /// Возврат руля к центру взводит следующий кувырок.
    private func glideTrick(steer: Double, time: TimeInterval) {
        guard wingsDeployed, wingOpen > 0.7, airborne else { rollArmed = true; return }
        let a = abs(steer)
        if a > 0.62, rollArmed, trick == nil {
            rollArmed = false
            startTrick(dir: steer > 0 ? 1 : -1, at: time)
        } else if a < 0.45 {
            rollArmed = true
        }
    }

    /// Кувырок через крышу: полный оборот вокруг носа машины, с подскоком и сносом в сторону.
    private func startTrick(dir: Float, at time: TimeInterval) {
        guard trick == nil, time > trickCooldown else { return }
        let p = car.chassis.presentation
        // На боку и вверх колёсами трюк не начинаем — там уже нечего крутить.
        guard p.simdWorldUp.y > 0.45, let body = car.chassis.physicsBody else { return }
        let flying = airborne
        trick = Trick(start: time, duration: 0.85, dir: dir, axis: simd_normalize(p.simdWorldFront), boost: !flying)
        trickCooldown = time + 1.4
        trickLogged = -1
        body.angularDamping = 0 // иначе физика гасит оборот и машина встаёт на бок
        if !flying {
            // Толчок: вверх и небольшой снос в сторону поворота (≈1.3 м за оборот).
            let right = p.simdWorldRight
            let v = body.velocity
            body.velocity = SCNVector3(CGFloat(Float(v.x) + right.x * dir * 1.5), 6.5, CGFloat(Float(v.z) + right.z * dir * 1.5))
        }
        showNotice(dir < 0 ? "КУВЫРОК ВЛЕВО" : "КУВЫРОК ВПРАВО", for: 1.2)
    }

    /// Ведёт кувырок: задаёт угловую скорость вокруг носа и подскок. Оборот — ровно 360°.
    private func applyTrick(time: TimeInterval) {
        guard let t = trick, let body = car.chassis.physicsBody else { return }
        let u = min(1, max(0, (time - t.start) / t.duration))
        // Профиль 6u(1−u): плавный разгон и торможение, интеграл за оборот — ровно 2π.
        let rate = 6 * u * (1 - u)
        let omega = t.dir * 2 * Float.pi / Float(t.duration) * Float(rate)
        var v = body.velocity
        if t.boost, u < 1 { v.y = max(v.y, CGFloat(7.0 - 7.0 * u)) }
        body.velocity = v
        body.angularVelocity = SCNVector4(CGFloat(t.axis.x), CGFloat(t.axis.y), CGFloat(t.axis.z), CGFloat(omega))
        // Колёса на время трюка не цепляют землю: иначе вращающийся корпус получает от них
        // огромный боковой импульс и машину уносит в сторону и вверх.
        for w in car.wheels { w.frictionSlip = 0 }
        if let log {
            let step = Int(u * 10)
            if step != trickLogged {
                trickLogged = step
                log(String(format: "ТРЮК %@: %.0f°", t.dir < 0 ? "влево" : "вправо", 360 * u * u * (3 - 2 * u)))
            }
        }
        if u >= 1 {
            body.angularVelocity = SCNVector4Zero
            body.angularDamping = 0.25
            for w in car.wheels { w.frictionSlip = car.spec.grip }
            trick = nil
        }
    }

    // MARK: - Меню

    var vehicleTitle: String { kind.title }

    /// Моды с учётом истребителя: у него крылья, турбина и оружие включены всегда.
    var turboOn: Bool { modTurbo || kind.alwaysArmed }
    var wingsOn: Bool { modWings || kind.alwaysArmed }
    var weaponsOn: Bool { modWeapons || kind.alwaysArmed }

    func toggleMenu() {
        if menuOpen { if started { closeMenu() } } else { openMenu() }
    }

    /// Титульный экран при входе на полигон.
    func openTitle() {
        started = false
        openMenu()
    }

    private func openMenu() {
        menuPage = .main
        menuIndex = 0
        menuOpen = true
        setPaused(true)
    }

    private func closeMenu() {
        cancelCapture()
        menuOpen = false
        started = true
        setPaused(false)
    }

    private func setPaused(_ p: Bool) {
        keyLock.lock(); pausedFlag = p; keyLock.unlock()
        scene.isPaused = p
        audio.muted = p
        if ProcessInfo.processInfo.environment["BARANKA_MUTE"] == nil { music.start() }
        music.target = p && musicOn ? 1 : 0
        if p { MainActor.assumeIsolated { wheel.setGameForce(0) } }
    }

    private var itemCount: Int {
        switch menuPage {
        case .main: mainItems.count
        case .garage: VehicleKind.allCases.count
        case .mods: 4
        case .controls: ControlAction.allCases.count + 2
        }
    }

    func menu(_ cmd: MenuCommand) {
        guard menuOpen else { return }
        if capture != nil { cancelCapture(); return }
        let count = itemCount
        switch (menuPage, cmd) {
        case (.garage, .left), (.garage, .up):
            menuIndex = (menuIndex - 1 + count) % count
            garagePick = VehicleKind.allCases[menuIndex]
        case (.garage, .right), (.garage, .down):
            menuIndex = (menuIndex + 1) % count
            garagePick = VehicleKind.allCases[menuIndex]
        case (_, .up), (_, .left): menuIndex = (menuIndex - 1 + count) % count
        case (_, .down), (_, .right): menuIndex = (menuIndex + 1) % count
        case (_, .ok): activate(menuIndex)
        case (_, .back):
            if menuPage != .main { backToMain() } else if started { closeMenu() }
        }
    }

    private func backToMain() {
        let from = menuPage
        menuPage = .main
        let title = switch from { case .garage: "ГАРАЖ"; case .controls: "УПРАВЛЕНИЕ"; default: "МОДЫ" }
        menuIndex = mainItems.firstIndex(of: title) ?? 0
    }

    func activate(_ index: Int) {
        switch menuPage {
        case .main:
            let item = mainItems[min(index, mainItems.count - 1)]
            switch item {
            case "ЕХАТЬ", "ПРОДОЛЖИТЬ": closeMenu()
            case "ЗАНОВО": restart(kind)
            case "ГАРАЖ":
                menuPage = .garage
                garagePick = kind
                menuIndex = VehicleKind.allCases.firstIndex(of: kind) ?? 0
            case "МОДЫ":
                menuPage = .mods
                menuIndex = 0
            case "УПРАВЛЕНИЕ":
                menuPage = .controls
                menuIndex = 0
            default:
                menuOpen = false
                setPaused(false)
                music.target = 0
                onExit?()
            }
        case .garage:
            let k = VehicleKind.allCases[index]
            garagePick = k
            UserDefaults.standard.set(k.rawValue, forKey: "vehicle")
            restart(k)
        case .mods:
            switch index {
            case 0: setMod(turbo: !modTurbo)
            case 1: setMod(wings: !modWings)
            case 2: setMod(weapons: !modWeapons)
            default: backToMain()
            }
        case .controls:
            let all = ControlAction.allCases
            if index < all.count { startCapture(all[index]) }
            else if index == all.count { Bindings.shared.resetToDefaults(); bindingsVersion += 1 }
            else { backToMain() }
        }
    }

    // MARK: - Раскладка

    /// Ждать кнопку руля для действия: нажатая кнопка добавится, а если уже была — снимется.
    func startCapture(_ a: ControlAction) {
        capture = a
        keyLock.lock(); captureFlag = true; keyLock.unlock()
    }

    func cancelCapture() {
        capture = nil
        keyLock.lock(); captureFlag = false; keyLock.unlock()
    }

    private func finishCapture(button: Int) {
        if let a = capture { Bindings.shared.toggle(a, button: button); bindingsVersion += 1 }
        cancelCapture()
    }

    /// Снять кнопку с действия (клик по плашке).
    func unbind(_ a: ControlAction, button: Int) {
        Bindings.shared.toggle(a, button: button)
        bindingsVersion += 1
    }

    /// Начать заново на выбранной машине: всё расставляется по местам, машина — на старт.
    func restart(_ k: VehicleKind) {
        keyLock.lock(); pendingRestart = k; keyLock.unlock()
        closeMenu()
    }

    /// Выполняется в потоке рендера, между кадрами.
    private func performRestart(_ k: VehicleKind) {
        scene.physicsWorld.removeBehavior(car.vehicle)
        car.chassis.removeFromParentNode()
        propsNode.removeFromParentNode()
        propsNode = Props.makeNode()
        scene.rootNode.addChildNode(propsNode)
        world.reset(around: Float(startPoint.x), Float(startPoint.z))
        kind = k
        car = Vehicle(kind: k, at: startPoint)
        scene.rootNode.addChildNode(car.chassis)
        scene.physicsWorld.addBehavior(car.vehicle)
        gear = .drive
        slipAmount = 0; jolt = 0; shake = 0; hitMeter = 0
        rideHeight = nil; flippedSince = 0; stuckSince = 0; sunkSince = 0
        appliedMods = nil; wingOpen = 0; turboPower = 0
        wingsDeployed = k.alwaysArmed; turboArmed = k.alwaysArmed
        trick = nil; trickCooldown = 0
        hitMarker = 0; killFlash = 0; killName = nil
        hull = 1; pendingCrash = false
        armory.reset()
        targets.reset()
        sky.reset()
        launchBudget = 1.2; spinAngle = [0, 0, 0, 0]; prevSteer = 0; prevVy = 0
        chaseCamera.position = SCNVector3(startPoint.x, startPoint.y + 4, startPoint.z + 12)
        let cam = currentCamera
        DispatchQueue.main.async { self.view?.pointOfView = cam }
        showNotice("Поехали: \(k.title)", for: 2)
    }

    /// Разбиться: взрыв и обломки. Новая машина появится по кнопке — см. respawn.
    private func crash(at time: TimeInterval) {
        guard !wrecked else { return }
        let pos = car.chassis.presentation.simdWorldPosition
        respawnPoint = pos
        wrecked = true
        speed = 0
        armory.detonate(at: pos, strength: 1.3)
        targets.wreck(car.chassis, from: pos, power: 1.1)
        scene.physicsWorld.removeBehavior(car.vehicle)
        log?(String(format: "МАШИНА РАЗБИТА в (%.0f, %.0f, %.0f) — ждём кнопку", pos.x, pos.y, pos.z))
    }

    /// Восстановление по кнопке: новая машина того же типа на месте аварии.
    private func respawn(at time: TimeInterval) {
        guard wrecked else { return }
        wrecked = false
        replaceCar(at: respawnPoint, time: time)
        showNotice("ПОЕХАЛИ", for: 1.2)
        log?("ВОССТАНОВЛЕНА")
    }

    /// Новая машина на месте старой: корпус, физика, настройки — с нуля.
    private func replaceCar(at pos: SIMD3<Float>, time: TimeInterval) {
        scene.physicsWorld.removeBehavior(car.vehicle)
        car.chassis.removeFromParentNode()
        let y = max(pos.y, Terrain.height(pos.x, pos.z)) + 1.2
        car = Vehicle(kind: kind, at: SCNVector3(pos.x, y, pos.z))
        scene.rootNode.addChildNode(car.chassis)
        scene.physicsWorld.addBehavior(car.vehicle)
        hull = 1; pendingCrash = false; lastDamageTime = time
        gear = .drive
        slipAmount = 0; jolt = 0; shake = 0; hitMeter = 0
        rideHeight = nil; flippedSince = 0; stuckSince = 0; sunkSince = 0
        appliedMods = nil; wingOpen = 0; turboPower = 0
        wingsDeployed = kind.alwaysArmed; turboArmed = kind.alwaysArmed
        trick = nil; trickCooldown = time + 0.5
        launchBudget = 1.2; spinAngle = [0, 0, 0, 0]; prevSteer = 0; prevVy = 0
    }

    // MARK: - Машина

    private(set) var speed: Double = 0   // м/с, вперёд — плюс
    private(set) var airborne = false
    private var heading: Double = 0

    private func drive(steer: Double, gas: Double, brake: Double, dt: Double) {
        let p = car.chassis.presentation
        let fwd = p.simdWorldFront // −Z локально
        let vel = car.chassis.physicsBody?.velocity ?? SCNVector3Zero
        let v = SIMD3<Float>(Float(vel.x), Float(vel.y), Float(vel.z))
        frameVel = v
        speed = Double(simd_dot(v, fwd))
        heading = Double(atan2(-fwd.x, -fwd.z))

        // Передние колёса до ±40°; на большой скорости выворот немного меньше, чтобы не опрокидываться.
        let steerLimit = car.spec.maxSteer * (1 - min(0.3, max(0, abs(speed) - 15) / 80))
        let angle = CGFloat(-steer * steerLimit)
        for i in car.frontWheels { car.vehicle.setSteeringAngle(angle, forWheelAt: i) }

        // Двигатель: полный привод. Вперёд скорость не ограничена — тяга постоянная, держит только сопротивление
        // воздуха (оно само растёт с квадратом скорости). Назад — до 30 км/ч.
        let massScale = Double(car.spec.mass) / 900
        let dir: Double = gear == .drive ? 1 : gear == .reverse ? -1 : 0
        let falloff = gear == .reverse ? max(0, 1 - abs(speed) / 8.5) : 1
        // Покрытие под машиной: в грязи меньше тяги и сцепления, больше сопротивления качению.
        let surf = Terrain.surface(Float(p.position.x), Float(p.position.z))
        mud = Double(surf.mud); road = Double(surf.road)
        var engine = gas * car.spec.engineForce * falloff * dir * (1 - car.spec.mudPenalty * mud)
        if let body = car.chassis.physicsBody {
            let drag = car.spec.dragCoef * Double(simd_length(v)) // Н на (м/с) → сила ~ v²
            if drag > 0.01 {
                let d = -simd_normalize(v) * Float(drag * Double(simd_length(v)))
                body.applyForce(SCNVector3(d.x, 0, d.z), asImpulse: false)
            }
        }

        // Стабилизатор поперечной устойчивости: гасит крен, пока машина на колёсах и не легла на бок.
        // Без него raycast-машина Bullet слишком легко опрокидывается; с ним — скорее сорвётся в занос.
        if !airborne, let body = car.chassis.physicsBody {
            let f = fwd
            let rightY = p.simdWorldRight.y
            let roll = Double(asin(max(-1, min(1, rightY))))
            if abs(roll) < 1.1 {
                let av = body.angularVelocity
                let omega = SIMD3<Float>(Float(av.x), Float(av.y), Float(av.z)) * Float(av.w)
                let rollRate = Double(simd_dot(omega, f))
                let torque = (7000 * roll - 1800 * rollRate) * massScale
                body.applyTorque(SCNVector4(CGFloat(f.x), CGFloat(f.y), CGFloat(f.z), CGFloat(torque)), asImpulse: false)
            }
        }

        // Пробуксовка при трогании: на газу с места колёса теряют сцепление и роют землю.
        // Буксует только первые ~1.2 с после трогания — иначе на подъёме машина «застревает» в пробуксовке.
        if abs(speed) < 0.8 && gas < 0.2 { launchBudget = 1.2 }
        if gas > 0.3 { launchBudget = max(0, launchBudget - dt) }
        let surfaceSlip = 0.45 + 0.55 * max(road, mud) // на траве буксует меньше, на грунте и в грязи — сильнее
        let launch = gas * (launchBudget / 1.2) * max(0, 1 - abs(speed) / 7) * (dir == 0 ? 0 : 1) * surfaceSlip
        let lateral = Double(abs(simd_dot(v, p.simdWorldRight)))
        let drift = min(1, max(0, (lateral - 2) / 6))
        let mudChurn = mud * gas * 0.7 // в грязи колёса всегда немного проворачиваются
        let target = airborne ? 0 : max(launch * (gas > 0.6 ? 1 : gas / 0.6), drift, mudChurn)
        slipAmount += (target - slipAmount) * min(1, dt * 6)
        let grip = car.spec.grip * CGFloat((1 - 0.35 * launch * gas) * (1 - 0.5 * mud * (0.6 + car.spec.mudPenalty)))
        for w in car.wheels { w.frictionSlip = grip }
        // Задний ход с газом при движении вперёд — сначала тормозим.
        var brakeForce = brake * 45 * massScale
        if dir != 0 && speed * dir < -0.5 && gas > 0.1 { brakeForce += gas * 30; engine = 0 }
        if gas < 0.05 && brake < 0.05 { brakeForce = 1.5 } // накат
        brakeForce += 5 * mud * massScale * (0.5 + car.spec.mudPenalty)
        let fronts = Set(car.frontWheels)
        for i in 0..<car.wheels.count {
            car.vehicle.applyEngineForce(CGFloat(-engine), forWheelAt: i)
            // Баланс тормозов 65/35 на перёд — иначе при резком торможении машину разворачивает.
            car.vehicle.applyBrakingForce(CGFloat(brakeForce * (fronts.contains(i) ? 1.3 : 0.7)), forWheelAt: i)
        }

        // В воздухе — если под корпусом нет земли.
        let from = p.position
        let to = SCNVector3(from.x, from.y - 1.6, from.z)
        let hits = scene.physicsWorld.rayTestWithSegment(from: from, to: to, options: [
            .collisionBitMask: PhysicsMask.terrain | PhysicsMask.obstacle, .searchMode: SCNPhysicsWorld.TestSearchMode.closest,
        ])
        airborne = hits.isEmpty
    }

    private func shiftUp() { gear = gear == .reverse ? .neutral : .drive }
    private func shiftDown() { gear = gear == .drive ? .neutral : .reverse }

    private func cycleCamera() {
        cameraMode = CameraMode(rawValue: (cameraMode.rawValue + 1) % CameraMode.allCases.count)!
        let cam = currentCamera
        DispatchQueue.main.async { self.view?.pointOfView = cam }
    }

    /// Поставить машину на колёса там, где она есть, носом туда же.
    private func resetCar() {
        let p = car.chassis.presentation.position
        let yaw = Float(heading)
        let x = Float(p.x), z = Float(p.z)
        car.chassis.position = SCNVector3(x, Terrain.height(x, z) + 1.3, z)
        car.chassis.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        car.chassis.physicsBody?.velocity = SCNVector3Zero
        car.chassis.physicsBody?.angularVelocity = SCNVector4Zero
        car.chassis.physicsBody?.resetTransform()
        flippedSince = 0
    }

    private func showNotice(_ text: String, for seconds: TimeInterval = 2.5) {
        notice = text
        noticeUntil = lastTime + seconds
    }

    /// Перевернулся — через 2.5 с сам встаёт на колёса; выпал за карту — возвращается внутрь.
    private func keepOnMap(time: TimeInterval) {
        let p = car.chassis.presentation
        let pos = p.simdWorldPosition
        if pos.y < Terrain.height(pos.x, pos.z) - 30 {
            resetCar()
            showNotice("Вернул на карту")
            return
        }
        // Застряли (сели днищем, упёрлись): газ есть, а едем на месте — подсказать.
        if lastGas > 0.5 && gear != .neutral && abs(speed) < 0.6 {
            if stuckSince == 0 { stuckSince = time }
            if time - stuckSince > 3 && time >= noticeUntil { showNotice("Застряли — Select, чтобы вытащить", for: 3) }
        } else { stuckSince = 0 }
        // Настоящая поверхность — лучом по физической земле (формула рельефа и сетка расходятся на холмах и в грязи).
        let hits = scene.physicsWorld.rayTestWithSegment(
            from: SCNVector3(pos.x, pos.y + 80, pos.z), to: SCNVector3(pos.x, pos.y - 80, pos.z),
            options: [.collisionBitMask: PhysicsMask.terrain, .searchMode: SCNPhysicsWorld.TestSearchMode.closest])
        guard let groundY = hits.first.map({ Float($0.worldCoordinates.y) }) else { return }
        // Нормальную высоту корпуса над землёй меряем, когда машина спокойно стоит на колёсах.
        if rideHeight == nil, !airborne, p.simdWorldUp.y > 0.95, abs(speed) < 0.5, time - startTime > 1.0 {
            rideHeight = pos.y - groundY
        }
        let ride = rideHeight ?? 0.7
        // Под землёй: центр корпуса ниже настоящей поверхности.
        let underground = pos.y < groundY - 0.1
        // На брюхе: корпус лежит на земле, газ жмём, а машина стоит (после жёсткой посадки).
        let sunk = pos.y - groundY < ride * 0.5 && p.simdWorldUp.y > 0.7 && abs(speed) < 1 && lastGas > 0.3
        if sunk { if sunkSince == 0 { sunkSince = time } } else { sunkSince = 0 }
        if underground || (sunk && time - sunkSince > 0.8) {
            sunkSince = 0
            let vel = car.chassis.physicsBody?.velocity ?? SCNVector3Zero
            let q = p.simdOrientation
            car.chassis.simdPosition = SIMD3(pos.x, groundY + ride + 0.15, pos.z)
            car.chassis.simdOrientation = q
            car.chassis.physicsBody?.resetTransform()
            car.chassis.physicsBody?.velocity = SCNVector3(vel.x, max(0, vel.y), vel.z)
            log?(underground ? "ПОД ЗЕМЛЁЙ — поднял" : "НА БРЮХЕ — поднял")
            return
        }
        let upY = p.simdWorldUp.y
        if upY < 0.35 && abs(speed) < 3 {
            if flippedSince == 0 { flippedSince = time; showNotice("Перевернулись — ставлю на колёса…", for: 2.6) }
            if time - flippedSince > 2.5 { resetCar() }
        } else {
            flippedSince = 0
        }
    }

    /// Мосты ходят вверх-вниз за колёсами, колёса докручиваются при буксовке, из-под них летит земля.
    private func updateWheelVisuals(gas: Double, dt: Double) {
        let ys = car.wheels.map { Float($0.node.presentation.position.y) }
        if car.axles.count == 2 {
            car.axles[0].position.y = CGFloat((ys[0] + ys[1]) / 2)
            car.axles[1].position.y = CGFloat((ys[2] + ys[3]) / 2)
            for i in 0..<car.springs.count { car.layoutSpring(i, bottomY: CGFloat(ys[i]) + 0.07) }
        }
        let onTrack = Terrain.trackFactor(Float(car.chassis.presentation.position.x), Float(car.chassis.presentation.position.z))
        let sink = CGFloat(-0.14 * mud) // в грязи колёса утопают
        let kind: Terrain.Surface = mud > 0.4 ? .mud : road > 0.4 ? .road : .grass
        let color: NSColor
        let rate: Double
        switch kind {
        case .grass:
            color = NSColor(calibratedRed: 0.27, green: 0.33, blue: 0.16, alpha: 1)   // трава с землёй, немного
            rate = slipAmount * 70
        case .road:
            color = NSColor(calibratedRed: 0.42, green: 0.33, blue: 0.22, alpha: 1)
            rate = slipAmount * 320
        case .mud:
            color = NSColor(calibratedRed: 0.16, green: 0.11, blue: 0.06, alpha: 1)
            rate = slipAmount * 520 + min(1, abs(speed) / 4) * 140
        }
        for i in 0..<car.wheels.count {
            car.spinNodes[i].position.y = sink
            car.dirtSystems[i].particleColor = color
            car.dirtSystems[i].particleSize = kind == .mud ? 0.1 : 0.07
            // Лишняя прокрутка — до ~3 оборотов в секунду сверх реальной скорости.
            spinAngle[i] += slipAmount * gas * 19 * dt * (gear == .reverse ? 1 : -1)
            car.spinNodes[i].eulerAngles.x = CGFloat(spinAngle[i].truncatingRemainder(dividingBy: 2 * .pi))
            let dust = airborne ? 0 : Double(onTrack) * min(1, abs(speed) / 15) * 25
            car.dirtSystems[i].birthRate = airborne ? 0 : CGFloat(rate * (i >= 2 ? 1 : 0.6) + dust)
            car.dirtSystems[i].emittingDirection = SCNVector3(0, 0.7, gear == .reverse ? -1 : 1)
        }
    }

    private func updateAudio(gas: Double) {
        // Условная коробка-автомат: обороты растут внутри передачи и падают при переключении.
        let kmh = abs(speed) * 3.6
        let gears: [Double] = [0, 18, 36, 58, 85, 120, 170, 1000]
        var g = 0
        while g < gears.count - 2 && kmh > gears[g + 1] { g += 1 }
        let within = (kmh - gears[g]) / (gears[g + 1] - gears[g])
        var rpm = 900 + gas * 900 + within * 3800
        rpm += slipAmount * gas * 2200 // буксовка — мотор взвывает
        if gear == .neutral { rpm = 900 + gas * 4800 }
        audio.rpm = min(6500, rpm)
        audio.throttle = gas
        audio.rolling = airborne ? 0 : min(1, abs(speed) / 25)
        audio.slip = max(slipAmount, mud * min(1, abs(speed) / 5) * 0.6)
    }

    // MARK: - Камера

    private var lastFlat = SIMD3<Float>(0, 0, -1)

    private func updateCamera(dt: Double) {
        // Мышь: отпустил — через 2 с камера плавно возвращается за спину (масштаб остаётся).
        keyLock.lock()
        let idle = !mouseHeld && ProcessInfo.processInfo.systemUptime - lastMouseUse > 2
        if idle {
            let k = min(1, dt * 1.8)
            orbitYaw -= orbitYaw * k
            orbitPitch -= orbitPitch * k
        }
        let yaw = Float(orbitYaw), pitch = Float(orbitPitch), zoom = Float(orbitZoom)
        let dragging = !idle
        keyLock.unlock()

        let p = car.chassis.presentation
        guard cameraMode == .chase else {
            // Из кабины/с капота — оглядываемся, не двигая камеру.
            let basePitch: Float = cameraMode == .cockpit ? -0.14 : 0
            currentCamera.eulerAngles = SCNVector3(CGFloat(basePitch - pitch * 0.8), CGFloat(yaw), 0)
            return
        }
        let fwd = p.simdWorldFront
        // Направление «назад» берём по курсу; если машина стоит на носу/на боку — держим прежнее.
        var flat = SIMD3<Float>(fwd.x, 0, fwd.z)
        if simd_length(flat) < 0.3 { flat = lastFlat } else { flat = simd_normalize(flat); lastFlat = flat }
        // Поворот вокруг машины по горизонтали и вертикали.
        let rot = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        let dir = rot.act(flat)
        let baseDist: Float = car.spec.chaseDistance * zoom
        let elev: Float = car.spec.chaseHeight + pitch
        let center = p.simdWorldPosition + SIMD3(0, 1.0, 0)
        let target = center - dir * baseDist * cos(elev) + SIMD3(0, baseDist * sin(elev), 0)
        let cam = chaseCamera.simdPosition
        let k = Float(min(1, dt * (dragging ? 12 : 4)))
        var next = cam + (target - cam) * k
        // Не проваливаться в холм.
        let ground = Terrain.height(next.x, next.z) + 0.8
        if next.y < ground { next.y = ground }
        chaseCamera.simdPosition = next
        // Явно задаём «верх» мира — иначе камера наследует свой крен и после переворота остаётся на боку.
        chaseCamera.simdLook(at: center + dir * 2, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
    }

    // MARK: - Отдача

    /// Модель силы на руле. Положительное значение тянет руль вправо.
    /// Всё медленное и направленное — руль должен успевать: никакой смены знака каждый кадр.
    private func forceFeedback(steer: Double, dt: Double) -> Double {
        let v = abs(speed)
        // Возвращающий момент: стоя — слабая пружина, на скорости — сильнее; в воздухе руль «пустой».
        var aligning = -steer * (0.18 + 0.5 * min(1, v / 14))
        if airborne { aligning *= 0.15 }
        // Демпфер по сглаженной скорости вращения руля — гасит раскачку, не шумит.
        let steerVel = (steer - prevSteer) / dt
        prevSteer = steer
        steerVelSmooth += (steerVel - steerVelSmooth) * min(1, dt / 0.06)
        let damping = -max(-0.2, min(0.2, steerVelSmooth * 0.035 * min(1, 0.3 + v / 10)))

        // Кочки: левое переднее колесо поднялось сильнее правого — руль ведёт влево (и наоборот).
        // Берём только быстрые изменения разницы подвески, держится доли секунды.
        let (bi, bj) = car.kind == .jet ? (1, 2) : (0, 1)
        let yl = Double(car.wheels[bi].node.presentation.position.y), yr = Double(car.wheels[bj].node.presentation.position.y)
        let diff = yl - yr
        diffSlow += (diff - diffSlow) * min(1, dt / 0.35)
        let bumpTarget = airborne ? 0 : max(-0.45, min(0.45, -(diff - diffSlow) * 4.5 * min(1, v / 5)))
        bump += (bumpTarget - bump) * min(1, dt / 0.06)

        // Удар: один рывок в сторону удара + затухающее покачивание ~7 Гц, за которым руль успевает.
        jolt *= exp(-dt / 0.22)
        shake *= exp(-dt / 0.25)
        shakePhase += dt * 2 * .pi * 7
        let wobble = shake * sin(shakePhase)

        let target = max(-1, min(1, aligning + damping + bump + jolt + wobble))
        // Итог — через сглаживание (~40 мс): без резких перескоков.
        ffOut += (target - ffOut) * min(1, dt / 0.04)
        return ffOut
    }

    func physicsWorld(_ world: SCNPhysicsWorld, didBegin contact: SCNPhysicsContact) {
        let isA = contact.nodeA === car.chassis, isB = contact.nodeB === car.chassis
        guard isA || isB else { return }
        let other = isA ? contact.nodeB : contact.nodeA
        // Импульс в didBegin SceneKit отдаёт нулём, поэтому силу считаем по скорости сближения вдоль нормали.
        let n = contact.contactNormal
        let normal = SIMD3<Double>(Double(n.x), Double(n.y), Double(n.z))
        func vel(_ node: SCNNode) -> SIMD3<Double> {
            let v = node.physicsBody?.velocity ?? SCNVector3Zero
            return SIMD3(Double(v.x), Double(v.y), Double(v.z))
        }
        let closing = abs(simd_dot(vel(car.chassis) - vel(other), normal))
        let body = other.physicsBody
        let terrain = body?.categoryBitMask == PhysicsMask.terrain
        let threshold = terrain ? 3.5 : 1.2
        // Прочность: считаем по скорости ДО удара — в обработчике столкновений SceneKit её уже погасил.
        let down = max(0, -Double(frameVel.y))
        let flat = Double(simd_length(SIMD3<Float>(frameVel.x, 0, frameVel.z)))
        let dmg: Double = terrain
            ? max(0, down - 8) * 0.055 + max(0, down - 16) * 0.045
            : (other.name == "дерево" ? 0 : max(0, flat - 22) * 0.03)
        if dmg > 0.001, lastTime - lastDamageTime > 0.25 {
            lastDamageTime = lastTime
            hull = max(0, hull - dmg)
            if ProcessInfo.processInfo.environment["BARANKA_CONTACTS"] != nil {
                log?(String(format: "УРОН %.2f, корпус %.2f (вниз %.1f, по земле %.1f м/с)", dmg, hull, down, flat))
            }
            if hull <= 0 { pendingCrash = true }
        }
        if ProcessInfo.processInfo.environment["BARANKA_CONTACTS"] != nil {
            log?(String(format: "контакт с %@: сближение %.1f м/с", other.name ?? "?", closing))
        }
        // Бот: таран на скорости разносит его.
        if other.name == Targets.botName {
            let flat = SIMD3<Float>(frameVel.x, 0, frameVel.z)
            targets.ram(other, closing: Double(simd_length(flat)), dir: simd_length(flat) > 0.1 ? simd_normalize(flat) : SIMD3(0, 0, -1))
        }
        // Ёлки: сильный удар валит дерево — оно становится подвижным и падает в сторону движения машины.
        if other.name == "дерево", body?.type == .static {
            // Скорость до удара (за кадр до столкновения) — физика к этому моменту её уже погасила.
            let flat = SIMD3<Float>(frameVel.x, 0, frameVel.z)
            let sp = simd_length(flat)
            if sp > 4, !treesToFell.contains(where: { $0.0 === other }) {
                treesToFell.append((other, simd_normalize(flat), min(sp, 25), true))
            }
        }
        guard closing > threshold else { return }
        // Лёгкий ящик толкает слабее, чем камень; сбиваемая ёлка — средне.
        let heft = other.name == "дерево" ? 0.6 : body?.type == .dynamic ? min(1, 0.25 + Double(body?.mass ?? 0) / 120) : 1
        let strength = min(1, (closing - threshold) / 9) * heft
        guard strength > 0.04 else { return }
        // Одно столкновение приходит пачкой событий (по точке контакта) — берём сильнейшее за 0.15 с.
        let magnitude = 0.15 + 0.7 * strength
        let now = lastTime
        if now - lastHitTime < 0.15 && magnitude <= lastHitMagnitude { return }
        lastHitTime = now
        lastHitMagnitude = magnitude
        // Сторона удара плавно: угол машины дёргает руль в свою сторону, лобовой — в основном трясёт.
        let local = car.chassis.presentation.convertPosition(contact.contactPoint, from: nil)
        let side = max(-1, min(1, Double(local.x) / 0.9))
        jolt = side * magnitude
        shake = max(shake, magnitude * 0.3)
        shakePhase = 0
        hitMeter = max(hitMeter, 0.2 + 0.8 * strength)
        audio.impact(0.3 + 0.7 * strength)
        log?(String(format: "УДАР: %@, сближение %.1f м/с, сила %.2f, сторона %+.1f", other.name ?? "препятствие", closing, strength, side))
    }
}
