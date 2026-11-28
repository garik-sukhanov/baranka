import SceneKit

/// Бесконечный мир: квадраты 160×160 м строятся в фоне вокруг машины и убираются, когда машина далеко.
/// Стартовая зона (5×5 квадратов вокруг начала координат) загружена всегда — там парк, кольцо и грязь.
/// Расстановка в каждом квадрате зависит только от его номера: вернулся — всё на тех же местах.
final class World {
    static let chunkSize: Float = 160
    static let cells = 64            // 160 / 2.5
    /// Сколько квадратов вокруг машины держать (2 → 5×5).
    let radius = 2

    struct Key: Hashable { let i: Int; let j: Int }

    let root = SCNNode()
    private var loaded: [Key: SCNNode] = [:]
    private var building: Set<Key> = []
    private var ready: [(Key, SCNNode)] = []
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "baranka.world", qos: .userInitiated, attributes: .concurrent)
    private var generation = 0

    init() { root.name = "мир" }

    static func key(_ x: Float, _ z: Float) -> Key {
        Key(i: Int(floor((x + chunkSize / 2) / chunkSize)), j: Int(floor((z + chunkSize / 2) / chunkSize)))
    }

    static func isHome(_ k: Key) -> Bool { abs(k.i) <= 2 && abs(k.j) <= 2 }

    /// Квадрат целиком: земля + (вне стартовой зоны) случайные препятствия.
    static func build(_ k: Key) -> SCNNode {
        let node = SCNNode()
        node.name = "квадрат \(k.i),\(k.j)"
        let x0 = Float(k.i) * chunkSize - chunkSize / 2, z0 = Float(k.j) * chunkSize - chunkSize / 2
        node.addChildNode(Terrain.makeChunk(x0: x0, z0: z0, cells: cells))
        if !isHome(k) { node.addChildNode(Props.chunkProps(x0: x0, z0: z0, size: chunkSize, seed: k)) }
        return node
    }

    private func wanted(around x: Float, _ z: Float, extra: Int = 0) -> Set<Key> {
        let c = Self.key(x, z)
        var s = Set<Key>()
        for di in -(radius + extra)...(radius + extra) {
            for dj in -(radius + extra)...(radius + extra) { s.insert(Key(i: c.i + di, j: c.j + dj)) }
        }
        for i in -2...2 { for j in -2...2 { s.insert(Key(i: i, j: j)) } } // стартовая зона — всегда
        return s
    }

    /// Построить всё нужное сразу (при старте).
    func loadNow(around x: Float, _ z: Float) {
        for k in wanted(around: x, z) where loaded[k] == nil {
            let n = Self.build(k)
            root.addChildNode(n)
            loaded[k] = n
        }
    }

    /// Каждый кадр (поток рендера): заказать недостающие квадраты, добавить готовые, убрать дальние.
    func update(around x: Float, _ z: Float) {
        let need = wanted(around: x, z)
        for k in need where loaded[k] == nil && !building.contains(k) {
            building.insert(k)
            let gen = generation
            queue.async { [weak self] in
                let n = World.build(k)
                guard let self else { return }
                self.lock.lock()
                if gen == self.generation { self.ready.append((k, n)) }
                self.lock.unlock()
            }
        }
        lock.lock()
        let batch = ready.prefix(2)
        ready.removeFirst(batch.count)
        lock.unlock()
        let keep = wanted(around: x, z, extra: 1)
        for (k, n) in batch {
            building.remove(k)
            guard keep.contains(k), loaded[k] == nil else { continue }
            root.addChildNode(n)
            loaded[k] = n
        }
        for (k, n) in loaded where !keep.contains(k) {
            n.removeFromParentNode()
            loaded[k] = nil
        }
    }

    /// Всё убрать и построить заново (начать заново: сбитые ёлки и ящики возвращаются).
    func reset(around x: Float, _ z: Float) {
        lock.lock(); generation += 1; ready.removeAll(); lock.unlock()
        building.removeAll()
        for (_, n) in loaded { n.removeFromParentNode() }
        loaded.removeAll()
        loadNow(around: x, z)
    }
}
