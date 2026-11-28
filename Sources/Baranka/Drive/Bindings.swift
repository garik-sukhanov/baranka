import Foundation

/// Что можно делать кнопками руля в игре.
enum ControlAction: String, CaseIterable, Codable, Identifiable {
    case gearForward, gearReverse, camera, reset, horn, menu, turbo, wings, rocket, gun, pitchUp, pitchDown
    case trickLeft, trickRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gearForward: "Передача вперёд"
        case .gearReverse: "Задний ход"
        case .camera: "Камера"
        case .reset: "Поставить на колёса"
        case .horn: "Гудок"
        case .menu: "Меню"
        case .turbo: "Турбо вкл/выкл"
        case .wings: "Крылья раскрыть/сложить"
        case .rocket: "Ракета"
        case .gun: "Пулемёт"
        case .pitchUp: "В полёте: нос вверх"
        case .pitchDown: "В полёте: нос вниз"
        case .trickLeft: "Кувырок влево"
        case .trickRight: "Кувырок вправо"
        }
    }

    /// Только по нажатию (а не пока держишь).
    var isTap: Bool { ![.horn, .rocket, .gun, .pitchUp, .pitchDown].contains(self) }

    static let defaults: [ControlAction: Set<Int>] = [
        .gearForward: [14, 5],   // КПП от себя, правый лепесток (без оружия)
        .gearReverse: [13, 6],   // КПП на себя, левый лепесток (без оружия)
        .camera: [4],            // △
        .reset: [9],             // Select
        .horn: [20],             // GT
        .menu: [10, 21],         // Start, PS
        .turbo: [1],             // ✕
        .wings: [2],             // □
        .rocket: [5, 11],        // правый лепесток, R3
        .gun: [6, 12],           // левый лепесток, L3
        .pitchUp: [13],          // КПП на себя
        .pitchDown: [14],        // КПП от себя
        .trickLeft: [8],         // L2
        .trickRight: [7],        // R2
    ]
}

/// Раскладка кнопок: у каждого действия — сколько угодно кнопок. Хранится между запусками.
/// Читает поток рендера, меняет меню — поэтому под замком.
final class Bindings: @unchecked Sendable {
    static let shared = Bindings()
    private let lock = NSLock()
    private var map: [ControlAction: Set<Int>]
    private let key = "bindings"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([String: [Int]].self, from: data) {
            var m = ControlAction.defaults
            for (k, v) in saved { if let a = ControlAction(rawValue: k) { m[a] = Set(v) } }
            map = m
        } else {
            map = ControlAction.defaults
        }
    }

    func buttons(_ a: ControlAction) -> Set<Int> {
        lock.lock(); defer { lock.unlock() }
        return map[a] ?? []
    }

    var all: [ControlAction: Set<Int>] {
        lock.lock(); defer { lock.unlock() }
        return map
    }

    /// Добавить кнопку действию, а если она уже есть — убрать.
    func toggle(_ a: ControlAction, button: Int) {
        lock.lock()
        var s = map[a] ?? []
        if s.contains(button) { s.remove(button) } else { s.insert(button) }
        map[a] = s
        lock.unlock()
        save()
    }

    func resetToDefaults() {
        lock.lock(); map = ControlAction.defaults; lock.unlock()
        save()
    }

    private func save() {
        let dict = Dictionary(uniqueKeysWithValues: all.map { ($0.key.rawValue, Array($0.value).sorted()) })
        if let data = try? JSONEncoder().encode(dict) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Какие действия сейчас нажаты, с учётом обстановки:
    /// в полёте рычаг КПП — руль высоты (передачи не трогаем), с оружием лепестки — курки.
    func actions(for buttons: Set<Int>, armed: Bool, gliding: Bool) -> Set<ControlAction> {
        let m = all
        var out = Set<ControlAction>()
        let weaponButtons = (m[.rocket] ?? []).union(m[.gun] ?? [])
        for (a, bs) in m where !bs.isDisjoint(with: buttons) {
            switch a {
            case .rocket, .gun: if armed { out.insert(a) }
            case .gearForward, .gearReverse:
                if gliding { continue }
                // С оружием кнопка, назначенная и на оружие, работает только как курок.
                let usable = buttons.intersection(bs).filter { !(armed && weaponButtons.contains($0)) }
                if !usable.isEmpty { out.insert(a) }
            case .pitchUp, .pitchDown: if gliding { out.insert(a) }
            default: out.insert(a)
            }
        }
        return out
    }

    static func label(_ button: Int) -> String { DFGTButtons.label(for: button) }

    /// Кнопки действия одной строкой: «КПП − / ЛЕПЕСТОК ▶», пусто — «—».
    func text(_ a: ControlAction) -> String {
        let s = buttons(a).sorted().map { Self.label($0).uppercased() }
        return s.isEmpty ? "—" : s.joined(separator: " / ")
    }
}
