import Foundation

/// Что сейчас происходит с рулём: поворот, педали, кнопки.
/// Заполняется из HID-элементов (страница/usage), без разбора битов отчёта вручную.
public struct WheelState: Equatable {
    public var steering = 8192
    /// Наибольшее значение оси руля: 16383 в родном режиме, 1023 в режиме совместимости.
    public var steeringMax = 16383
    /// Педали в сыром виде: 255 — отпущена, 0 — в пол.
    public var gasRaw = 255
    public var brakeRaw = 255
    /// Крестовина: 0…7 — направления по часовой с «вверх», 8 и больше — отпущена.
    public var hat = 8
    public var buttons: Set<Int> = []

    public static let buttonCount = 21

    public init() {}

    /// Применить одно значение HID-элемента. Возвращает true, если что-то поменялось.
    @discardableResult
    public mutating func apply(page: UInt32, usage: UInt32, value: Int, logicalMax: Int? = nil) -> Bool {
        let before = self
        switch (page, usage) {
        case (0x01, 0x30):
            steering = value
            if let m = logicalMax, m > 0 { steeringMax = m }
        case (0x01, 0x31): gasRaw = value
        case (0x01, 0x32): brakeRaw = value
        case (0x01, 0x39): hat = value
        case (0x09, let n) where n >= 1 && n <= UInt32(Self.buttonCount):
            if value != 0 { buttons.insert(Int(n)) } else { buttons.remove(Int(n)) }
        default: break
        }
        return self != before
    }

    /// Положение руля от −1 (упор влево) до +1 (упор вправо).
    public var steeringNormalized: Double {
        guard steeringMax > 0 else { return 0 }
        return (Double(steering) / Double(steeringMax)) * 2 - 1
    }

    /// Угол руля в градусах при заданном диапазоне поворота.
    public func angle(range: Int) -> Double { steeringNormalized * Double(range) / 2 }

    /// Педали от 0 (отпущена) до 1 (в пол).
    public var gas: Double { Double(255 - min(255, max(0, gasRaw))) / 255 }
    public var brake: Double { Double(255 - min(255, max(0, brakeRaw))) / 255 }

    /// Направление крестовины в градусах (0 — вверх) или nil, если отпущена.
    public var hatAngle: Double? { (0...7).contains(hat) ? Double(hat) * 45 : nil }
}
