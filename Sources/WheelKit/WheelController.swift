import AppKit
import Combine
import IOKit.hid

/// Следит за подключением руля, читает его и отправляет команды (режим, диапазон, отдача).
@MainActor
public final class WheelController: ObservableObject {
    public enum Connection: Equatable {
        case disconnected
        case compat            // режим совместимости, ждёт переключения
        case switching         // команда отправлена, руль переподключается
        case native
        case unknown(Int)      // другой руль Logitech, PID
    }

    @Published public private(set) var connection: Connection = .disconnected
    @Published public private(set) var state = WheelState()
    @Published public private(set) var productName = ""
    @Published public private(set) var lastError: String?
    @Published public private(set) var forceTestRunning = false

    // Настройки, сохраняются между запусками.
    @Published public var range: Int { didSet { save(); if connection == .native { applyRange() } } }
    @Published public var autocenter: Double { didSet { save(); if connection == .native { applyAutocenter() } } }
    @Published public var forceGain: Double { didSet { save() } }
    @Published public var autoNative: Bool { didSet { save(); if autoNative, connection == .compat { switchToNative() } } }
    /// Если руль тянет не в ту сторону — поменять знак всех сил.
    @Published public var forceInverted: Bool { didSet { save() } }

    /// Снимок состояния для игры (читается из потока рендера).
    public let input = InputBox()
    /// Последняя сила, отправленная игрой, −1…1 (для индикатора).
    @Published public private(set) var gameForce: Double = 0
    public private(set) var gameActive = false
    private var lastGameSend = Date.distantPast
    private var lastGameLevel: Double = 0

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var pending = WheelState()
    private var publishTimer: Timer?
    private var switchingTimeout: Timer?
    private var forceTask: Task<Void, Never>?
    /// Общие настройки руля: их читает и полигон (отдельное приложение), поэтому домен общий.
    private let defaults = UserDefaults(suiteName: WheelController.sharedDefaultsSuite) ?? .standard
    public static let sharedDefaultsSuite = "me.garik.Baranka.wheel"

    public init() {
        // Раньше настройки лежали в домене самой Баранки — перенести один раз.
        let old = UserDefaults(suiteName: "me.garik.Baranka") ?? .standard
        for key in ["range", "autocenter", "forceGain", "autoNative", "forceInverted"]
        where defaults.object(forKey: key) == nil {
            if let v = old.object(forKey: key) { defaults.set(v, forKey: key) }
        }
        defaults.register(defaults: ["range": 900, "autocenter": 0.3, "forceGain": 0.8, "autoNative": true, "forceInverted": false])
        range = DFGT.clampRange(defaults.integer(forKey: "range"))
        autocenter = defaults.double(forKey: "autocenter")
        forceGain = defaults.double(forKey: "forceGain")
        autoNative = defaults.bool(forKey: "autoNative")
        forceInverted = defaults.bool(forKey: "forceInverted")
        startHID()
        // Значения приходят ~125 раз в секунду; в интерфейс отдаём не чаще 60.
        publishTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pending != self.state else { return }
                self.state = self.pending
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.send(DFGT.stopForce) }
        }
    }

    private func save() {
        defaults.set(range, forKey: "range")
        defaults.set(autocenter, forKey: "autocenter")
        defaults.set(forceGain, forKey: "forceGain")
        defaults.set(autoNative, forKey: "autoNative")
        defaults.set(forceInverted, forKey: "forceInverted")
    }

    // MARK: - HID

    private func startHID() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [
            kIOHIDVendorIDKey: DFGT.vendorID,
            kIOHIDPrimaryUsagePageKey: 0x01,
            kIOHIDPrimaryUsageKey: 0x04, // джойстик
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, dev in
            let me = Unmanaged<WheelController>.fromOpaque(ctx!).takeUnretainedValue()
            MainActor.assumeIsolated { me.attached(dev) }
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { ctx, _, _, dev in
            let me = Unmanaged<WheelController>.fromOpaque(ctx!).takeUnretainedValue()
            MainActor.assumeIsolated { me.detached(dev) }
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            let me = Unmanaged<WheelController>.fromOpaque(ctx!).takeUnretainedValue()
            let el = IOHIDValueGetElement(value)
            let page = IOHIDElementGetUsagePage(el), usage = IOHIDElementGetUsage(el)
            let v = IOHIDValueGetIntegerValue(value)
            let max = IOHIDElementGetLogicalMax(el)
            MainActor.assumeIsolated {
                if me.pending.apply(page: page, usage: usage, value: v, logicalMax: max) {
                    me.input.update(me.pending)
                }
            }
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let r = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        if r != kIOReturnSuccess { lastError = "Не удалось открыть HID (\(hex(r)))" }
        manager = m
    }

    private func attached(_ dev: IOHIDDevice) {
        device = dev
        switchingTimeout?.invalidate()
        let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? Int) ?? 0
        productName = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? "Руль Logitech"
        pending = WheelState()
        input.update(pending)
        lastError = nil
        switch pid {
        case DFGT.nativePID:
            connection = .native
            input.setConnected(true)
            applyRange()
            if gameActive { DFGT.autocenter(0).forEach { send($0) } } else { applyAutocenter() }
        case DFGT.compatPID:
            connection = .compat
            pending.steeringMax = 1023
            if autoNative { switchToNative() }
        default:
            connection = .unknown(pid)
        }
    }

    private func detached(_ dev: IOHIDDevice) {
        guard dev == device else { return }
        device = nil
        input.setConnected(false)
        stopForceTest()
        if connection != .switching { connection = .disconnected }
    }

    @discardableResult
    private func send(_ bytes: [UInt8]) -> Bool {
        guard let device else { return false }
        // Для проверок второй копией приложения: только читать руль, ничего ему не отправлять.
        if ProcessInfo.processInfo.environment["BARANKA_NOFFB"] != nil { return true }
        var b = bytes
        let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, &b, b.count)
        if r != kIOReturnSuccess {
            lastError = "Руль не принял команду \(bytes.prefix(2).map { String(format: "%02x", $0) }.joined(separator: " ")) (\(hex(r)))"
            return false
        }
        return true
    }

    private func hex(_ r: IOReturn) -> String { String(format: "0x%08x", r) }

    // MARK: - Команды

    public func switchToNative() {
        guard connection == .compat else { return }
        for cmd in DFGT.switchToNative {
            guard send(cmd) else { return }
            usleep(50_000)
        }
        connection = .switching
        // Если руль не вернулся за 6 секунд — считаем, что не вышло.
        switchingTimeout = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.connection == .switching else { return }
                self.connection = self.device == nil ? .disconnected : .compat
                self.lastError = "Руль не переключился в родной режим"
            }
        }
    }

    private func applyRange() { send(DFGT.range(range)) }

    private func applyAutocenter() { if gameActive { return }; DFGT.autocenter(autocenter).forEach { send($0) } }

    /// Проверка отдачи: тянуть в сторону, затем снять силу. direction: −1 влево, +1 вправо, 0 — влево-вправо.
    public func testForce(direction: Double) {
        guard connection == .native else { return }
        forceTask?.cancel()
        forceTestRunning = true
        let steps: [(Double, UInt64)] = direction == 0
            ? [(-1, 500), (1, 500), (-1, 500), (1, 500)]
            : [(direction, UInt64(800))]
        forceTask = Task { [weak self] in
            for (dir, ms) in steps {
                guard let self, !Task.isCancelled else { break }
                self.send(DFGT.constantForce(dir * 0.6 * self.forceGain * (self.forceInverted ? -1 : 1)))
                try? await Task.sleep(nanoseconds: ms * 1_000_000)
            }
            self?.stopForceTest()
        }
    }

    // MARK: - Отдача из игры

    /// Игра берёт отдачу на себя: аппаратное центрирование выключается, силу задаёт игра.
    public func beginGame() {
        gameActive = true
        stopForceTest()
        if connection == .native { DFGT.autocenter(0).forEach { send($0) } }
    }

    /// Сила от игры: −1 тянет влево, +1 вправо. Вызывать каждый кадр — лишнее отсеивается.
    public func setGameForce(_ level: Double) {
        guard gameActive else { return }
        var v = min(1, max(-1, level * forceGain))
        if forceInverted { v = -v }
        gameForce = v
        guard connection == .native else { return }
        let now = Date()
        if abs(v - lastGameLevel) < 1.0 / 127 && now.timeIntervalSince(lastGameSend) < 0.25 { return }
        lastGameLevel = v
        lastGameSend = now
        send(abs(v) < 1.0 / 127 ? DFGT.stopForce : DFGT.constantForce(v))
    }

    public func endGame() {
        guard gameActive else { return }
        gameActive = false
        gameForce = 0
        lastGameLevel = 0
        send(DFGT.stopForce)
        if connection == .native { applyAutocenter() }
    }

    public func stopForceTest() {
        forceTask?.cancel()
        forceTask = nil
        send(DFGT.stopForce)
        forceTestRunning = false
    }
}
