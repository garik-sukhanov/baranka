import AppKit
import Combine
import IOKit.hid

/// Следит за подключением руля, читает его и отправляет команды (режим, диапазон, отдача).
@MainActor
final class WheelController: ObservableObject {
    enum Connection: Equatable {
        case disconnected
        case compat            // режим совместимости, ждёт переключения
        case switching         // команда отправлена, руль переподключается
        case native
        case unknown(Int)      // другой руль Logitech, PID
    }

    @Published private(set) var connection: Connection = .disconnected
    @Published private(set) var state = WheelState()
    @Published private(set) var productName = ""
    @Published private(set) var lastError: String?
    @Published private(set) var forceTestRunning = false

    // Настройки, сохраняются между запусками.
    @Published var range: Int { didSet { save(); if connection == .native { applyRange() } } }
    @Published var autocenter: Double { didSet { save(); if connection == .native { applyAutocenter() } } }
    @Published var forceGain: Double { didSet { save() } }
    @Published var autoNative: Bool { didSet { save(); if autoNative, connection == .compat { switchToNative() } } }

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var pending = WheelState()
    private var publishTimer: Timer?
    private var switchingTimeout: Timer?
    private var forceTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    init() {
        defaults.register(defaults: ["range": 900, "autocenter": 0.3, "forceGain": 0.8, "autoNative": true])
        range = DFGT.clampRange(defaults.integer(forKey: "range"))
        autocenter = defaults.double(forKey: "autocenter")
        forceGain = defaults.double(forKey: "forceGain")
        autoNative = defaults.bool(forKey: "autoNative")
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
                _ = me.pending.apply(page: page, usage: usage, value: v, logicalMax: max)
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
        lastError = nil
        switch pid {
        case DFGT.nativePID:
            connection = .native
            applyRange()
            applyAutocenter()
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
        stopForceTest()
        if connection != .switching { connection = .disconnected }
    }

    @discardableResult
    private func send(_ bytes: [UInt8]) -> Bool {
        guard let device else { return false }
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

    func switchToNative() {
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

    private func applyAutocenter() { DFGT.autocenter(autocenter).forEach { send($0) } }

    /// Проверка отдачи: тянуть в сторону, затем снять силу. direction: −1 влево, +1 вправо, 0 — влево-вправо.
    func testForce(direction: Double) {
        guard connection == .native else { return }
        forceTask?.cancel()
        forceTestRunning = true
        let steps: [(Double, UInt64)] = direction == 0
            ? [(-1, 500), (1, 500), (-1, 500), (1, 500)]
            : [(direction, UInt64(800))]
        forceTask = Task { [weak self] in
            for (dir, ms) in steps {
                guard let self, !Task.isCancelled else { break }
                self.send(DFGT.constantForce(dir * 0.6 * self.forceGain))
                try? await Task.sleep(nanoseconds: ms * 1_000_000)
            }
            self?.stopForceTest()
        }
    }

    func stopForceTest() {
        forceTask?.cancel()
        forceTask = nil
        send(DFGT.stopForce)
        forceTestRunning = false
    }
}
