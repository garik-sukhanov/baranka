import SwiftUI
import WheelKit

struct ContentView: View {
    @EnvironmentObject var wheel: WheelController

    var body: some View {
        VStack(spacing: 0) {
            StatusBar()
            Divider()
            HStack(alignment: .top, spacing: 0) {
                LivePanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                SettingsPanel()
                    .frame(width: 320)
            }
        }
    }
}

// MARK: - Строка состояния

struct StatusBar: View {
    @EnvironmentObject var wheel: WheelController

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let err = wheel.lastError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).lineLimit(2)
            }
            if wheel.connection == .compat && !wheel.autoNative {
                Button("Включить полный режим") { wheel.switchToNative() }
            }
            Button {
                Poligon.open()
            } label: {
                Label("Полигон", systemImage: "car.side.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(Poligon.url == nil)
            .help(Poligon.url == nil ? "Полигон не установлен — github.com/garik-sukhanov/poligon" : "Открыть Полигон")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var color: Color {
        switch wheel.connection {
        case .native: .green
        case .compat, .switching: .yellow
        case .unknown: .orange
        case .disconnected: .gray
        }
    }

    private var title: String {
        switch wheel.connection {
        case .disconnected: "Руль не подключён"
        case .switching: "Переключаю в родной режим…"
        default: wheel.productName
        }
    }

    private var subtitle: String {
        switch wheel.connection {
        case .disconnected: "Подключи Driving Force GT по USB"
        case .compat: "Режим совместимости: ~200°, 10 бит"
        case .switching: "Руль переподключается, это пара секунд"
        case .native: "Родной режим · \(wheel.range)° · 14 бит"
        case .unknown(let pid): String(format: "Неизвестная модель (PID %04x), поддержан только DFGT", pid)
        }
    }
}

// MARK: - Живые данные

struct LivePanel: View {
    @EnvironmentObject var wheel: WheelController

    var body: some View {
        let s = wheel.state
        let angle = s.angle(range: wheel.connection == .native ? wheel.range : 200)
        VStack(spacing: 20) {
            HStack(alignment: .center, spacing: 28) {
                VStack(spacing: 8) {
                    WheelGraphic(angle: angle)
                        .frame(width: 230, height: 230)
                    Text(String(format: "%+.1f°", angle))
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("сырое \(s.steering) из \(s.steeringMax)")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                HStack(spacing: 18) {
                    PedalBar(title: "Тормоз", value: s.brake, color: .red)
                    PedalBar(title: "Газ", value: s.gas, color: .green)
                }
                .frame(height: 230)
            }
            SteeringStrip(value: s.steeringNormalized)
                .frame(height: 14)
                .padding(.horizontal, 30)
            HStack(alignment: .top, spacing: 24) {
                ButtonsGrid(pressed: s.buttons)
                HatView(angle: s.hatAngle)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .opacity(wheel.connection == .disconnected || wheel.connection == .switching ? 0.35 : 1)
    }
}

struct WheelGraphic: View {
    let angle: Double

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().stroke(Color.primary.opacity(0.85), lineWidth: d * 0.08)
                // Три спицы.
                ForEach([90.0, 210.0, 330.0], id: \.self) { a in
                    Capsule()
                        .fill(Color.primary.opacity(0.7))
                        .frame(width: d * 0.42, height: d * 0.07)
                        .offset(x: d * 0.21)
                        .rotationEffect(.degrees(a))
                }
                Circle().fill(Color.primary.opacity(0.85)).frame(width: d * 0.24)
                // Метка верха.
                Capsule().fill(Color.red)
                    .frame(width: d * 0.05, height: d * 0.1)
                    .offset(y: -d * 0.46)
            }
            .frame(width: d, height: d)
            .rotationEffect(.degrees(angle))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct SteeringStrip: View {
    let value: Double // −1…1

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1).offset(x: w / 2)
                Circle().fill(Color.accentColor)
                    .frame(width: geo.size.height, height: geo.size.height)
                    .offset(x: (value + 1) / 2 * (w - geo.size.height))
            }
        }
    }
}

struct PedalBar: View {
    let title: String
    let value: Double
    let color: Color

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.18))
                    RoundedRectangle(cornerRadius: 8).fill(color.gradient)
                        .frame(height: geo.size.height * value)
                }
            }
            .frame(width: 44)
            Text("\(Int((value * 100).rounded()))%").font(.callout.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ButtonsGrid: View {
    let pressed: Set<Int>

    var body: some View {
        // Неизвестные кнопки показываем, только когда их нажали.
        let extra = DFGTButtons.unnamed.filter { pressed.contains($0) }
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
            ForEach(DFGTButtons.groups) { group in
                GridRow {
                    Text(group.title)
                        .font(.caption).foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    HStack(spacing: 6) {
                        ForEach(group.buttons) { ButtonChip(label: $0.label, on: pressed.contains($0.number)) }
                    }
                }
            }
            if !extra.isEmpty {
                GridRow {
                    Text("Другие").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(extra, id: \.self) { ButtonChip(label: "№\($0)", on: true) }
                    }
                }
            }
        }
    }
}

struct ButtonChip: View {
    let label: String
    let on: Bool

    var body: some View {
        Text(label)
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(minWidth: 34, minHeight: 26)
            .background(Capsule().fill(on ? Color.accentColor : Color.secondary.opacity(0.18)))
            .foregroundStyle(on ? .white : .primary)
            .animation(.easeOut(duration: 0.08), value: on)
    }
}

struct HatView: View {
    let angle: Double?

    var body: some View {
        VStack(spacing: 6) {
            Text("Крестовина").font(.caption).foregroundStyle(.secondary)
            ZStack {
                Circle().fill(Color.secondary.opacity(0.18))
                if let angle {
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .offset(y: -26)
                        .rotationEffect(.degrees(angle))
                } else {
                    Circle().fill(Color.secondary.opacity(0.4)).frame(width: 10)
                }
            }
            .frame(width: 90, height: 90)
        }
    }
}

// MARK: - Настройки

struct SettingsPanel: View {
    @EnvironmentObject var wheel: WheelController

    var body: some View {
        let native = wheel.connection == .native
        Form {
            Section("Руль") {
                Toggle("Сразу включать полный режим", isOn: $wheel.autoNative)
                VStack(alignment: .leading) {
                    HStack {
                        Text("Угол поворота")
                        Spacer()
                        Text("\(wheel.range)°").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { Double(wheel.range) },
                                          set: { wheel.range = Int(($0 / 10).rounded()) * 10 }),
                           in: Double(DFGT.minRange)...Double(DFGT.maxRange))
                    HStack {
                        ForEach([270, 540, 900], id: \.self) { d in
                            Button("\(d)°") { wheel.range = d }.controlSize(.small)
                        }
                    }
                }
                .disabled(!native)
            }

            Section("Отдача") {
                LabeledSlider(title: "Центрирование", value: $wheel.autocenter)
                LabeledSlider(title: "Сила отдачи", value: $wheel.forceGain)
                Toggle("Инвертировать отдачу", isOn: $wheel.forceInverted)
                HStack {
                    Button { wheel.testForce(direction: -1) } label: { Image(systemName: "arrow.left") }
                    Button("Покачать") { wheel.testForce(direction: 0) }
                    Button { wheel.testForce(direction: 1) } label: { Image(systemName: "arrow.right") }
                    Spacer()
                    Button("Стоп") { wheel.stopForceTest() }.disabled(!wheel.forceTestRunning)
                }
                Text("Проверка тянет руль сам — держи его легко.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!native)

            Section("Проброс в облако") {
                Text("Следующий шаг. Нужен выбор сервиса: облачный Windows-ПК с нашим агентом или проброс USB.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: 0...1)
        }
    }
}
