import Foundation

/// Последнее состояние руля для игрового потока SceneKit.
/// HID пишет сюда в главном потоке, игра читает из потока рендера.
final class InputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _state = WheelState()
    private var _connected = false

    func update(_ s: WheelState) { lock.lock(); _state = s; lock.unlock() }
    func setConnected(_ c: Bool) { lock.lock(); _connected = c; lock.unlock() }

    var snapshot: (state: WheelState, connected: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (_state, _connected)
    }
}
