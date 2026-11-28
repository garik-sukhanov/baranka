import Foundation
import IOKit.hid

// Logitech Driving Force GT tool.
//   wheel info                 — show which mode the wheel is in
//   wheel native               — switch from compatibility (c294) to native DFGT (c29a)
//   wheel range <deg>          — set rotation range (40…900), native mode only
//   wheel center <0-100>       — autocenter spring strength (0 = off)
//   wheel force <-100…100> <s> — constant force for s seconds (negative = left)
//   wheel stop                 — stop all forces
//   wheel read <s>             — log live axes/buttons for s seconds
// Command protocol follows the Linux hid-lg4ff driver.

let args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "info"
func arg(_ i: Int, _ def: Double) -> Double { args.count > i ? Double(args[i]) ?? def : def }

let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: 0x046d, kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 4] as CFDictionary)
IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
let r = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
guard r == kIOReturnSuccess else { print("Не удалось открыть HID: \(String(format: "0x%08x", r))"); exit(1) }
guard let dev = ((IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []).first else { print("Руль не найден"); exit(1) }

let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? Int) ?? 0
let product = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? "?"
let native = pid == 0xc29a
print("\(product), PID \(String(format: "%04x", pid)) — \(native ? "родной режим DFGT" : pid == 0xc294 ? "режим совместимости" : "неизвестный режим")")

@discardableResult
func send(_ bytes: [UInt8]) -> Bool {
    var b = bytes
    let res = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, &b, b.count)
    if res != kIOReturnSuccess { print("  ошибка отправки \(bytes.map { String(format: "%02x", $0) }.joined(separator: " ")): \(String(format: "0x%08x", res))") }
    return res == kIOReturnSuccess
}

switch cmd {
case "info":
    break
case "native":
    if native { print("Уже в родном режиме"); break }
    send([0xf8, 0x0a, 0, 0, 0, 0, 0])          // don't revert mode on USB reset
    usleep(50_000)
    if send([0xf8, 0x09, 0x03, 0x01, 0, 0, 0]) { // switch to DFGT + detach
        print("Команда отправлена, руль переподключится")
    }
case "range":
    let deg = max(40, min(900, Int(arg(1, 900))))
    if !native { print("Диапазон меняется только в родном режиме"); exit(1) }
    if send([0xf8, 0x81, UInt8(deg & 0xff), UInt8(deg >> 8), 0, 0, 0]) { print("Диапазон: \(deg)°") }
case "center":
    let p = max(0, min(100, arg(1, 30)))
    if p == 0 { send([0xf5, 0, 0, 0, 0, 0, 0]); print("Автоцентр выключен"); break }
    let k: UInt8 = p > 50 ? 0x0f : 0x07       // spring coefficient
    let strength = UInt8(min(255, Int(p * 2.55)))
    send([0xfe, 0x0d, k, k, strength, 0, 0])
    send([0x14, 0, 0, 0, 0, 0, 0])
    print("Автоцентр: \(Int(p))%")
case "force":
    let p = max(-100, min(100, arg(1, 30)))
    let secs = max(0.1, min(5, arg(2, 1)))
    // 0x80 = neutral; lower = pull left, higher = pull right
    let level = UInt8(max(0, min(255, Int(128 + p * 1.27))))
    send([0xf5, 0, 0, 0, 0, 0, 0])              // autocenter off so force is felt
    send([0x11, 0x08, level, 0x80, 0, 0, 0])
    print("Постоянная сила \(Int(p))% на \(secs) с")
    usleep(useconds_t(secs * 1_000_000))
    send([0x13, 0, 0, 0, 0, 0, 0])
    print("Сила снята")
case "stop":
    send([0x13, 0, 0, 0, 0, 0, 0]); send([0xf5, 0, 0, 0, 0, 0, 0]); print("Все силы сняты")
case "read":
    struct Stat { var min = Int.max; var max = Int.min; var last = 0; var changes = -1 }
    var stats: [String: Stat] = [:], order: [String] = []
    func name(_ page: UInt32, _ u: UInt32) -> String {
        switch (page, u) {
        case (1, 0x30): return "X (руль)"
        case (1, 0x31): return "Y"
        case (1, 0x32): return "Z"
        case (1, 0x35): return "Rz"
        case (1, 0x39): return "Hat (крестовина)"
        case (9, _): return "Кнопка \(u)"
        default: return String(format: "page 0x%X usage 0x%X", page, u)
        }
    }
    let cb: IOHIDValueCallback = { ctx, _, _, value in
        let el = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(el), u = IOHIDElementGetUsage(el)
        if u == 0 || u == 0xFFFFFFFF { return }
        let v = IOHIDValueGetIntegerValue(value)
        let box = ctx!.assumingMemoryBound(to: ((String, Int) -> Void).self)
        box.pointee(name(page, u), v)
    }
    var handler: (String, Int) -> Void = { key, v in
        var s = stats[key] ?? { order.append(key); return Stat() }()
        if v != s.last || s.changes < 0 { s.changes += 1 }
        s.min = min(s.min, v); s.max = max(s.max, v); s.last = v
        stats[key] = s
    }
    let secs = arg(1, 30)
    var reports = 0
    let rbuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    let rcb: IOHIDReportCallback = { ctx, _, _, _, _, report, len in
        let p = ctx!.assumingMemoryBound(to: Int.self); p.pointee += 1
        if p.pointee <= 3 || p.pointee % 200 == 0 {
            print("  отчёт #\(p.pointee): " + (0..<len).map { String(format: "%02x", report[$0]) }.joined(separator: " "))
        }
    }
    withUnsafeMutablePointer(to: &handler) { ptr in
        withUnsafeMutablePointer(to: &reports) { rp in
            IOHIDManagerRegisterInputValueCallback(mgr, cb, ptr)
            IOHIDDeviceRegisterInputReportCallback(dev, rbuf, 64, rcb, rp)
            print("Слушаю \(Int(secs)) с…"); fflush(stdout)
            CFRunLoopRunInMode(.defaultMode, secs, false)
        }
    }
    print("\nСырых отчётов от руля: \(reports)")
    print("Элемент | min | max | изменений")
    for k in order { let s = stats[k]!; print("\(k) | \(s.min) | \(s.max) | \(s.changes)") }
case "probe":
    // В какую сторону уходит руль от положительной силы.
    let xs = (IOHIDDeviceCopyMatchingElements(dev, [kIOHIDElementUsagePageKey: 1, kIOHIDElementUsageKey: 0x30] as CFDictionary,
                                              IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement]) ?? []
    guard let x = xs.first else { print("Нет оси X"); exit(1) }
    func readX() -> Int {
        var v = Unmanaged.passUnretained(IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, x, 0, 0))
        _ = IOHIDDeviceGetValue(dev, x, &v)
        return IOHIDValueGetIntegerValue(v.takeUnretainedValue())
    }
    send([0xf5, 0, 0, 0, 0, 0, 0])
    CFRunLoopRunInMode(.defaultMode, 0.2, false)
    let before = readX()
    send(DFGT_force(0.4))
    CFRunLoopRunInMode(.defaultMode, 0.4, false)
    let after = readX()
    send([0x13, 0, 0, 0, 0, 0, 0])
    print("X до: \(before), после: \(after), сдвиг: \(after - before) → сила + тянет \(after > before ? "ВПРАВО" : after < before ? "ВЛЕВО" : "непонятно")")
case "log":
    // Печатает каждое нажатие по порядку: кнопки, крестовину и педали (при выжиме больше чем наполовину).
    var count = 0
    var pedalDown: [UInt32: Bool] = [:]
    var handler: (UInt32, UInt32, Int) -> Void = { page, u, v in
        let t = String(format: "%.1f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))
        switch (page, u) {
        case (9, _) where v == 1:
            count += 1; print("#\(count) [\(t)] кнопка \(u)")
        case (1, 0x39) where v < 8:
            count += 1; print("#\(count) [\(t)] крестовина \(["вверх","вверх-вправо","вправо","вниз-вправо","вниз","вниз-влево","влево","вверх-влево"][v])")
        case (1, 0x31), (1, 0x32):
            let down = v < 100
            if down != (pedalDown[u] ?? false) {
                pedalDown[u] = down
                if down { count += 1; print("#\(count) [\(t)] педаль \(u == 0x31 ? "Y" : "Z")") }
            }
        default: break
        }
        fflush(stdout)
    }
    let cb: IOHIDValueCallback = { ctx, _, _, value in
        let el = IOHIDValueGetElement(value)
        ctx!.assumingMemoryBound(to: ((UInt32, UInt32, Int) -> Void).self)
            .pointee(IOHIDElementGetUsagePage(el), IOHIDElementGetUsage(el), IOHIDValueGetIntegerValue(value))
    }
    let secs = arg(1, 300)
    withUnsafeMutablePointer(to: &handler) { ptr in
        IOHIDManagerRegisterInputValueCallback(mgr, cb, ptr)
        print("Пишу нажатия \(Int(secs)) с…"); fflush(stdout)
        CFRunLoopRunInMode(.defaultMode, secs, false)
    }
    print("Готово, нажатий: \(count)")
default:
    print("Неизвестная команда \(cmd)")
}

func DFGT_force(_ level: Double) -> [UInt8] {
    [0x11, 0x08, UInt8(max(0, min(255, Int(128 + level * 127)))), 0x80, 0, 0, 0]
}
