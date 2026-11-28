import Foundation

/// Кнопки Driving Force GT в родном режиме: номер HID-кнопки → подпись на руле.
/// Сопоставлено вживую 2026-11-28: Гарик нажимал кнопки по очереди и называл их.
public struct WheelButton: Identifiable, Hashable {
    public let number: Int
    public let label: String
    public var id: Int { number }
}

public struct WheelButtonGroup: Identifiable {
    public let title: String
    public let buttons: [WheelButton]
    public var id: String { title }
}

public enum DFGTButtons {
    public static let groups: [WheelButtonGroup] = [
        WheelButtonGroup(title: "Лепестки и КПП", buttons: [
            WheelButton(number: 6, label: "◀ Лепесток"),
            WheelButton(number: 5, label: "Лепесток ▶"),
            WheelButton(number: 14, label: "КПП −"),
            WheelButton(number: 13, label: "КПП +"),
        ]),
        WheelButtonGroup(title: "Действия", buttons: [
            WheelButton(number: 4, label: "△"),
            WheelButton(number: 2, label: "□"),
            WheelButton(number: 3, label: "○"),
            WheelButton(number: 1, label: "✕"),
        ]),
        WheelButtonGroup(title: "Плечевые", buttons: [
            WheelButton(number: 8, label: "L2"),
            WheelButton(number: 7, label: "R2"),
            WheelButton(number: 12, label: "L3"),
            WheelButton(number: 11, label: "R3"),
        ]),
        WheelButtonGroup(title: "Крутилка", buttons: [
            WheelButton(number: 18, label: "↺"),
            WheelButton(number: 17, label: "↻"),
            WheelButton(number: 15, label: "Enter"),
        ]),
        WheelButtonGroup(title: "Меню", buttons: [
            WheelButton(number: 16, label: "+"),
            WheelButton(number: 19, label: "−"),
            WheelButton(number: 9, label: "Select"),
            WheelButton(number: 10, label: "Start"),
            WheelButton(number: 21, label: "PS"),
            WheelButton(number: 20, label: "GT"),
        ]),
    ]

    /// Номера, которых нет на схеме. Кнопка 20 — центральная «GT» (гудок): при опросе её не нажимали,
    /// это единственный оставшийся номер у DFGT; подтвердить нажатием.
    public static var unnamed: [Int] {
        let known = Set(groups.flatMap { $0.buttons.map(\.number) })
        return (1...WheelState.buttonCount).filter { !known.contains($0) }
    }

    public static func label(for number: Int) -> String {
        groups.lazy.flatMap(\.buttons).first { $0.number == number }?.label ?? "Кнопка \(number)"
    }
}
