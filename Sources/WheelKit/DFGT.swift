import Foundation

/// Команды Logitech Driving Force GT. Протокол взят из Linux-драйвера hid-lg4ff:
/// все команды — выходной отчёт из 7 байт без номера отчёта.
public enum DFGT {
    public static let vendorID = 0x046d
    /// Режим совместимости («Driving Force EX»): 10 бит, ~200°, так руль стартует после включения.
    public static let compatPID = 0xc294
    /// Родной режим DFGT: 14 бит, до 900°, раздельные педали.
    public static let nativePID = 0xc29a

    public static let minRange = 40
    public static let maxRange = 900

    /// Перевод из режима совместимости в родной. После второй команды руль переподключается.
    public static let switchToNative: [[UInt8]] = [
        [0xf8, 0x0a, 0x00, 0x00, 0x00, 0x00, 0x00], // не возвращать режим при сбросе USB
        [0xf8, 0x09, 0x03, 0x01, 0x00, 0x00, 0x00], // включить DFGT и переподключиться
    ]

    /// Угол поворота от упора до упора, в градусах (только в родном режиме).
    public static func range(_ degrees: Int) -> [UInt8] {
        let d = clampRange(degrees)
        return [0xf8, 0x81, UInt8(d & 0xff), UInt8(d >> 8), 0x00, 0x00, 0x00]
    }

    public static func clampRange(_ degrees: Int) -> Int { min(maxRange, max(minRange, degrees)) }

    /// Пружина, возвращающая руль в центр. 0 — выключить, 1 — максимум.
    /// Формула — lg4ff_set_autocenter_default (для рулей, кроме MOMO).
    public static func autocenter(_ strength: Double) -> [[UInt8]] {
        let magnitude = Int((min(1, max(0, strength)) * 0xffff).rounded())
        if magnitude == 0 { return [[0xf5, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]] }
        var a: Int, b: Int
        if magnitude <= 0xaaaa {
            a = 0x0c * magnitude
            b = 0x80 * magnitude
        } else {
            a = 0x0c * 0xaaaa + 0x06 * (magnitude - 0xaaaa)
            b = 0x80 * 0xaaaa + 0xff * (magnitude - 0xaaaa)
        }
        a >>= 1
        return [
            [0xfe, 0x0d, UInt8(a / 0xaaaa), UInt8(a / 0xaaaa), UInt8(min(255, b / 0xaaaa)), 0x00, 0x00],
            [0x14, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], // включить
        ]
    }

    /// Постоянная сила в слоте 1. −1 — тянуть влево изо всех сил, +1 — вправо, 0 — снять силу.
    /// У руля наоборот: байт больше 0x80 тянет влево (проверено вживую 2026-11-28), поэтому знак меняется.
    public static func constantForce(_ level: Double) -> [UInt8] {
        let x = Int((128 - min(1, max(-1, level)) * 127).rounded())
        if x == 128 { return stopForce }
        return [0x11, 0x08, UInt8(x), 0x80, 0x00, 0x00, 0x00]
    }

    public static let stopForce: [UInt8] = [0x13, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
}
