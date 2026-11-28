import Foundation

/// Последнее состояние руля для игрового потока SceneKit.
/// HID пишет сюда в главном потоке, игра читает из потока рендера.
public final class InputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _state = WheelState()
    private var _connected = false

    public func update(_ s: WheelState) { lock.lock(); _state = s; lock.unlock() }
    public func setConnected(_ c: Bool) { lock.lock(); _connected = c; lock.unlock() }

    public var snapshot: (state: WheelState, connected: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (_state, _connected)
    }
}
