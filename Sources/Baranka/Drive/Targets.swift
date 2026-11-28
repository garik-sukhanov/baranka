import SceneKit

/// Цели: машинки-боты, которые катаются по карте, и строения (дома, сараи, водокачки, вышки, цистерны).
/// Ракета разносит бота на части; пулемёт выбивает из стен блоки, вышки валит, цистерны подрывает.
/// Боты появляются вокруг игрока по мере того, как он едет (кольцо 90–250 м), дальние исчезают.
/// Всё работает в потоке рендера SceneKit.
final class Targets {
    static let botName = "бот"
    static let structurePrefix = "строение:"

    private let scene: SCNScene
    let root = SCNNode()
    var log: ((String) -> Void)?
    /// Вторичный взрыв (машина, цистерна): место и сила — игра зовёт ракетный взрыв.
    var onSecondary: ((SIMD3<Float>, Float) -> Void)?
    /// Попали в цель (имя: «бот», «дом», …) — для отклика на экране.
    var onHit: ((String) -> Void)?
    /// Цель уничтожена (имя: «бот», «цистерна», …) — для заметного эффекта.
    var onDestroyed: ((String) -> Void)?
    /// Сколько всего уничтожено (для панели) и отдельно по видам.
    private(set) var kills = 0
    private(set) var botKills = 0
    private(set) var structureKills = 0
    /// Сколько ботов держать вокруг игрока.
    var botTarget = 10

    private final class Bot {
        let node: SCNNode
        let wheels: [SCNNode]
        var heading: Float
        var speed: Float
        var yawRate: Float = 0
        var wantYaw: Float = 0
        var nextThink: Double = 0
        var nextLook: Double = 0
        var avoidUntil: Double = 0
        var avoidDir: Float = 1
        var hp = 12
        init(node: SCNNode, wheels: [SCNNode], heading: Float, speed: Float) {
            self.node = node; self.wheels = wheels; self.heading = heading; self.speed = speed
        }
    }
    private var bots: [Bot] = []
    private var debris: [(node: SCNNode, until: Double)] = []
    private var hits: [ObjectIdentifier: Int] = [:]
    private var pending: [(at: SIMD3<Float>, strength: Float, when: Double)] = []
    private var rams: [(SCNNode, SIMD3<Float>)] = []
    private var time: Double = 0
    private var nextSpawn: Double = 0
    private var testBotPlaced = false
    private var rng = SystemRandomNumberGenerator()

    init(scene: SCNScene) {
        self.scene = scene
        root.name = "цели"
    }

    func reset() {
        for b in bots { b.node.removeFromParentNode() }
        bots.removeAll()
        for d in debris { d.node.removeFromParentNode() }
        debris.removeAll()
        hits.removeAll()
        pending.removeAll()
        rams.removeAll()
        root.childNodes.forEach { $0.removeFromParentNode() }
        kills = 0; botKills = 0; structureKills = 0
    }

    // MARK: - Кадр

    func update(dt: Double, player: SIMD3<Float>) {
        time += dt
        // Таран: менять тела внутри обработчика столкновений нельзя — делаем здесь.
        for (node, dir) in rams { if let b = bots.first(where: { $0.node === node }) { destroyBot(b, from: b.node.simdPosition - dir * 2, power: 0.7) } }
        rams.removeAll()
        // Отложенные вторичные взрывы — цепочкой, а не все в одном кадре.
        let due = pending.filter { $0.when <= time }
        pending.removeAll { $0.when <= time }
        for p in due { onSecondary?(p.at, p.strength) }

        // Боты: дальние убрать, недостающих досоздать.
        bots.removeAll { b in
            let far = simd_distance(b.node.simdPosition, player) > 380
            if far { b.node.removeFromParentNode() }
            return far
        }
        if bots.count < botTarget && time >= nextSpawn {
            nextSpawn = time + 0.3
            spawnBot(near: player)
        }
        for b in bots { drive(b, dt: Float(dt)) }
        // Для проверки: BARANKA_BOT_TEST — неподвижный бот в 30 м по курсу; BARANKA_DEBUG_TARGETS — счёт ботов.
        if ProcessInfo.processInfo.environment["BARANKA_BOT_TEST"] != nil, !testBotPlaced, time > 0.5 {
            testBotPlaced = true
            let (node, wheels) = Self.makeBot(style: 1, rng: &rng)
            let x = player.x, z = player.z - 30
            node.simdPosition = SIMD3(x, Terrain.height(x, z), z)
            root.addChildNode(node)
            let b = Bot(node: node, wheels: wheels, heading: .pi / 2, speed: 0)
            b.nextThink = .infinity
            bots.append(b)
            place(b)
        }
        if ProcessInfo.processInfo.environment["BARANKA_HOUSE_TEST"] != nil, !testBotPlaced, time > 0.3 {
            testBotPlaced = true
            var r = SeededRNG(seed: 3)
            switch ProcessInfo.processInfo.environment["BARANKA_HOUSE_TEST"] {
            case "tower": root.addChildNode(Self.radioTower(at: player.x, player.z - 30))
            case "water": root.addChildNode(Self.waterTower(at: player.x, player.z - 30))
            case "tank":
                root.addChildNode(Self.fuelDepot(at: player.x, player.z - 30, rng: &r))
                root.addChildNode(Self.fuelDepot(at: player.x + 7, player.z - 34, rng: &r))
            default:
                root.addChildNode(Self.house(at: player.x + 1, player.z - 30, yaw: 0.2, small: false, rng: &r))
                root.addChildNode(Self.radioTower(at: player.x + 14, player.z - 50))
                root.addChildNode(Self.fuelDepot(at: player.x - 9, player.z - 40, rng: &r))
            }
        }
        if ProcessInfo.processInfo.environment["BARANKA_DEBUG_TARGETS"] != nil, Int(time / 3) != Int((time - dt) / 3) {
            let nearest = bots.map { simd_distance($0.node.simdPosition, player) }.min() ?? 0
            log?(String(format: "ботов %d, ближайший %.0f м, обломков %d", bots.count, nearest, debris.count))
        }

        // Обломки живут 25 с, не больше 450 штук.
        if debris.count > 450 {
            for d in debris.prefix(debris.count - 450) { d.node.removeFromParentNode() }
            debris.removeFirst(debris.count - 450)
        }
        debris.removeAll { d in
            guard d.until <= time else { return false }
            d.node.runAction(.sequence([.fadeOut(duration: 1), .removeFromParentNode()]))
            return true
        }
    }

    // MARK: - Попадания

    /// Взрыв (ракета или вторичный): боты рядом разлетаются, строения рушатся.
    func blast(at c: SIMD3<Float>, strength: Float) {
        for b in bots where simd_distance(b.node.simdPosition + SIMD3(0, 0.8, 0), c) < 6.5 * strength {
            destroyBot(b, from: c, power: strength)
        }
        let structures = scene.rootNode.childNodes { n, _ in
            guard let name = n.name, name.hasPrefix(Self.structurePrefix), n.physicsBody?.type == .static else { return false }
            let (center, r) = n.boundingSphere
            let wc = n.simdConvertPosition(SIMD3(Float(center.x), Float(center.y), Float(center.z)), to: nil)
            return simd_distance(wc, c) < Float(r) * 0.75 + 4 * strength
        }
        if ProcessInfo.processInfo.environment["BARANKA_DEBUG_TARGETS"] != nil {
            let near = scene.rootNode.childNodes { n, _ in (n.name ?? "").hasPrefix(Self.structurePrefix) && simd_distance(n.simdWorldPosition, c) < 40 }
            for n in near { log?(String(format: "  рядом %@ в %.1f м, тело %@", n.name!, simd_distance(n.simdWorldPosition, c), String(describing: n.physicsBody?.type.rawValue))) }
        }
        for s in structures { destroyStructure(s, from: c, power: strength) }
    }

    /// Пуля попала: true — это наша цель.
    func bullet(_ node: SCNNode, at p: SIMD3<Float>, dir: SIMD3<Float>) -> Bool {
        if node.name == Self.botName, let b = bots.first(where: { $0.node === node }) {
            b.hp -= 1
            if b.hp <= 0 { destroyBot(b, from: p - dir * 1.5, power: 0.8) } else { onHit?(Self.botName) }
            return true
        }
        guard let name = node.name, name.hasPrefix(Self.structurePrefix), node.physicsBody?.type == .static else { return false }
        let kind = String(name.dropFirst(Self.structurePrefix.count))
        onHit?(kind)
        let id = ObjectIdentifier(node)
        hits[id, default: 0] += 1
        switch kind {
        case "цистерна":
            if hits[id]! >= 6 { destroyStructure(node, from: p, power: 1) }
        case "водокачка", "вышка":
            if hits[id]! >= 25 { destroyStructure(node, from: p - dir * 4, power: 1) }
        default:
            // Дом и сарай: каждая пуля выбивает ближайший блок; когда выбита треть — рушится всё.
            knockBlock(node, at: p, dir: dir)
        }
        return true
    }

    /// Разбить машину игрока: корпус разлетается обломками, крупный горит.
    func wreck(_ node: SCNNode, from c: SIMD3<Float>, power: Float) {
        guard node.parent != nil else { return }
        let pieces = shatter(node, from: c, power: power, burnt: true, life: 20)
        pieces.first?.addChildNode(Self.makeFire(duration: 8))
    }

    /// Машина игрока врезалась в бота (скорость сближения, направление удара).
    func ram(_ node: SCNNode, closing: Double, dir: SIMD3<Float>) {
        guard node.name == Self.botName, closing > 11 else { return }
        if !rams.contains(where: { $0.0 === node }) { rams.append((node, dir)) }
    }

    // MARK: - Захват цели

    /// Что рядом с прицелом: точка цели, её узел и имя.
    struct AimTarget {
        let point: SIMD3<Float>
        let node: SCNNode
        let kind: String
    }

    /// Ближайшая к линии прицела цель в пределах угла (радианы) и дальности. nil — никого.
    func aimTarget(near origin: SIMD3<Float>, direction: SIMD3<Float>, maxAngle: Float, maxDistance: Float) -> AimTarget? {
        var best: (target: AimTarget, angle: Float)?
        func check(_ p: SIMD3<Float>, _ n: SCNNode, _ kind: String) {
            let rel = p - origin
            let d = simd_length(rel)
            guard d > 2, d < maxDistance else { return }
            let angle = acos(max(-1, min(1, simd_dot(rel / d, direction))))
            guard angle <= maxAngle else { return }
            if best == nil || angle < best!.angle { best = (AimTarget(point: p, node: n, kind: kind), angle) }
        }
        for b in bots { check(b.node.presentation.simdWorldPosition + SIMD3(0, 0.9, 0), b.node, Self.botName) }
        let structures = scene.rootNode.childNodes { n, _ in (n.name ?? "").hasPrefix(Self.structurePrefix) }
        for s in structures {
            let (c, r) = s.boundingSphere
            let center = r > 0.1
                ? s.simdConvertPosition(SIMD3(Float(c.x), Float(c.y), Float(c.z)), to: nil)
                : s.simdWorldPosition + SIMD3(0, 2, 0)
            check(center, s, String((s.name ?? "").dropFirst(Self.structurePrefix.count)))
        }
        return best?.target
    }

    // MARK: - Боты

    private func spawnBot(near player: SIMD3<Float>) {
        let a = Float.random(in: 0...(2 * .pi), using: &rng)
        let d = Float.random(in: 90...250, using: &rng)
        let x = player.x + cos(a) * d, z = player.z + sin(a) * d
        // Место должно быть свободным и квадрат — построенным: луч сверху должен попасть в землю.
        let top = SCNVector3(x, Terrain.height(x, z) + 30, z), bottom = SCNVector3(x, Terrain.height(x, z) - 5, z)
        let hit = scene.physicsWorld.rayTestWithSegment(from: top, to: bottom, options: [
            .collisionBitMask: PhysicsMask.terrain | PhysicsMask.obstacle, .searchMode: SCNPhysicsWorld.TestSearchMode.closest,
        ]).first
        guard let hit, hit.node.physicsBody?.categoryBitMask == PhysicsMask.terrain, Terrain.mudFactor(x, z) < 0.1 else { return }
        let (node, wheels) = Self.makeBot(style: Int.random(in: 0..<3, using: &rng), rng: &rng)
        node.simdPosition = SIMD3(x, Terrain.height(x, z), z)
        root.addChildNode(node)
        let bot = Bot(node: node, wheels: wheels, heading: Float.random(in: 0...(2 * .pi), using: &rng),
                      speed: Float.random(in: 8...14, using: &rng))
        bot.nextThink = time + Double.random(in: 1...3, using: &rng)
        bots.append(bot)
        place(bot)
    }

    /// Бот едет сам: петляет, объезжает препятствия и крутые склоны.
    private func drive(_ b: Bot, dt: Float) {
        let f = SIMD3<Float>(-sin(b.heading), 0, -cos(b.heading))
        let p = b.node.simdPosition
        if time >= b.nextThink {
            b.nextThink = time + Double.random(in: 2...5, using: &rng)
            b.wantYaw = Float.random(in: -0.35...0.35, using: &rng)
        }
        if time >= b.nextLook {
            b.nextLook = time + 0.25
            let from = p + f * 2.4 + SIMD3(0, 0.9, 0)
            let to = from + f * (8 + b.speed * 0.6)
            let blocked = !scene.physicsWorld.rayTestWithSegment(from: SCNVector3(from), to: SCNVector3(to), options: [
                .collisionBitMask: PhysicsMask.obstacle | PhysicsMask.car, .searchMode: SCNPhysicsWorld.TestSearchMode.any,
            ]).isEmpty
            let ahead = p + f * 10
            let steep = abs(Terrain.height(ahead.x, ahead.z) - p.y) > 3.2 || Terrain.mudFactor(ahead.x, ahead.z) > 0.3
            if (blocked || steep) && time > b.avoidUntil {
                b.avoidUntil = time + 1.6
                b.avoidDir = Bool.random(using: &rng) ? 1 : -1
            }
        }
        let avoiding = time < b.avoidUntil
        let want = avoiding ? b.avoidDir * 1.1 : b.wantYaw
        b.yawRate += (want - b.yawRate) * min(1, dt * 3)
        b.heading += b.yawRate * dt
        let v = b.speed * (avoiding ? 0.55 : 1)
        let np = p + SIMD3<Float>(-sin(b.heading), 0, -cos(b.heading)) * v * dt
        b.node.simdPosition = SIMD3(np.x, Terrain.height(np.x, np.z), np.z)
        place(b)
        for w in b.wheels { w.eulerAngles.x -= CGFloat(v * dt / 0.38) }
    }

    /// Поставить бота по рельефу: наклон вперёд-назад и вбок — по высотам под колёсами.
    private func place(_ b: Bot) {
        let p = b.node.simdPosition
        let f = SIMD3<Float>(-sin(b.heading), 0, -cos(b.heading))
        let r = SIMD3<Float>(cos(b.heading), 0, -sin(b.heading))
        func h(_ q: SIMD3<Float>) -> Float { Terrain.height(q.x, q.z) }
        let fwd = simd_normalize(f * 3.2 + SIMD3(0, h(p + f * 1.6) - h(p - f * 1.6), 0))
        let side = simd_normalize(r * 1.8 + SIMD3(0, h(p + r * 0.9) - h(p - r * 0.9), 0))
        let back = -fwd
        let up = simd_normalize(simd_cross(back, side))
        let right = simd_normalize(simd_cross(up, back))
        b.node.simdOrientation = simd_quatf(simd_float3x3(columns: (right, up, simd_cross(right, up))))
    }

    private func destroyBot(_ b: Bot, from c: SIMD3<Float>, power: Float) {
        guard let i = bots.firstIndex(where: { $0 === b }) else { return }
        bots.remove(at: i)
        kills += 1; botKills += 1
        let center = b.node.presentation.simdWorldPosition + SIMD3(0, 0.8, 0)
        log?(String(format: "БОТ УНИЧТОЖЕН (%.0f, %.0f)", center.x, center.z))
        let pieces = shatter(b.node, from: c, power: power, burnt: true, life: 25)
        // Горит самый крупный обломок (кузов).
        if let hull = pieces.first { hull.addChildNode(Self.makeFire(duration: 9)) }
        pending.append((center, 0.6, time + 0.05))
    }

    // MARK: - Строения

    private func destroyStructure(_ s: SCNNode, from c: SIMD3<Float>, power: Float) {
        guard let name = s.name, s.parent != nil else { return }
        let kind = String(name.dropFirst(Self.structurePrefix.count))
        kills += 1; structureKills += 1
        log?("РАЗРУШЕНО: \(kind)")
        switch kind {
        case "водокачка", "вышка":
            var push = s.presentation.simdWorldPosition - c
            push.y = 0
            topple(s, push: simd_length(push) > 0.01 ? simd_normalize(push) : SIMD3(1, 0, 0))
        case "цистерна":
            let center = s.presentation.simdWorldPosition + SIMD3(0, 2, 0)
            let pieces = shatter(s, from: c, power: power * 1.6, burnt: true, life: 25)
            pieces.first?.addChildNode(Self.makeFire(duration: 14))
            pending.append((center, 1.6, time + 0.12))
        default:
            _ = shatter(s, from: c, power: power, burnt: false, life: 30)
        }
    }

    /// Вышку или водокачку валит целиком: она становится подвижной и падает от взрыва.
    private func topple(_ s: SCNNode, push: SIMD3<Float>) {
        guard let shape = s.physicsBody?.physicsShape else { return }
        let wt = s.presentation.simdWorldTransform
        s.removeFromParentNode()
        s.simdTransform = wt
        s.simdPosition.y += 0.4
        s.name = "обломки"
        root.addChildNode(s)
        let body = SCNPhysicsBody(type: .dynamic, shape: shape)
        body.categoryBitMask = PhysicsMask.obstacle
        body.collisionBitMask = PhysicsMask.terrain | PhysicsMask.obstacle | PhysicsMask.car
        body.mass = 2500
        body.friction = 0.9
        body.angularDamping = 0.1
        s.physicsBody = body
        let top = SIMD3<Float>(0, 10, 0)
        body.applyForce(SCNVector3(push * 2500 * 2.2), at: SCNVector3(top), asImpulse: true)
        debris.append((s, time + 45))
    }

    /// Пуля выбивает ближайший к попаданию блок; когда выбита треть — строение рушится целиком.
    private func knockBlock(_ s: SCNNode, at p: SIMD3<Float>, dir: SIMD3<Float>) {
        var leaves: [SCNNode] = []
        s.enumerateHierarchy { n, _ in if n.geometry != nil { leaves.append(n) } }
        let id = ObjectIdentifier(s)
        let total = (s.value(forKey: "блоков") as? Int) ?? leaves.count
        guard let nearest = leaves.min(by: {
            simd_distance($0.presentation.simdWorldPosition, p) < simd_distance($1.presentation.simdWorldPosition, p)
        }), simd_distance(nearest.presentation.simdWorldPosition, p) < 2.5 else { return }
        if leaves.count - 1 < total * 2 / 3 {
            hits[id] = nil
            destroyStructure(s, from: p - dir * 3, power: 0.5)
            return
        }
        let wt = nearest.presentation.simdWorldTransform
        nearest.removeFromParentNode()
        detach(nearest, transform: wt, burnt: false, life: 25)
        nearest.physicsBody?.applyForce(SCNVector3(dir * Float(nearest.physicsBody?.mass ?? 50) * 4), asImpulse: true)
        s.physicsBody = Self.staticBody(s)
    }

    /// Разнести узел на обломки: каждая деталь — отдельное подвижное тело, разлетается от точки взрыва.
    /// Возвращает обломки, крупные — первыми.
    @discardableResult
    private func shatter(_ n: SCNNode, from c: SIMD3<Float>, power: Float, burnt: Bool, life: Double) -> [SCNNode] {
        var leaves: [(SCNNode, simd_float4x4)] = []
        n.enumerateHierarchy { x, _ in if x.geometry != nil { leaves.append((x, x.presentation.simdWorldTransform)) } }
        n.removeFromParentNode()
        var out: [(SCNNode, Float)] = []
        for (leaf, wt) in leaves {
            leaf.removeFromParentNode()
            detach(leaf, transform: wt, burnt: burnt, life: life + Double.random(in: 0...5, using: &rng))
            guard let body = leaf.physicsBody else { continue }
            let pos = leaf.simdPosition
            var away = pos - c
            let d = simd_length(away)
            away = d > 0.01 ? away / d : SIMD3(0, 1, 0)
            let k = max(0.15, 1 - d / (11 * power))
            let jitter = SIMD3<Float>(Float.random(in: -0.4...0.4, using: &rng), Float.random(in: 0.3...1, using: &rng),
                                      Float.random(in: -0.4...0.4, using: &rng))
            let m = Float(body.mass)
            body.applyForce(SCNVector3(simd_normalize(away + jitter) * m * 15 * k * min(1.6, power)), asImpulse: true)
            body.applyTorque(SCNVector4(Float.random(in: -1...1, using: &rng), 1, Float.random(in: -1...1, using: &rng),
                                        m * 1.5 * k), asImpulse: true)
            out.append((leaf, m))
        }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func detach(_ leaf: SCNNode, transform wt: simd_float4x4, burnt: Bool, life: Double) {
        leaf.simdTransform = wt
        if burnt, let g = leaf.geometry {
            let copy = g.copy() as! SCNGeometry
            copy.materials = [Self.burnt]
            leaf.geometry = copy
        }
        root.addChildNode(leaf)
        let (mn, mx) = leaf.geometry!.boundingBox
        let volume = Float((mx.x - mn.x) * (mx.y - mn.y) * (mx.z - mn.z))
        let body = SCNPhysicsBody(type: .dynamic, shape: Self.compoundShape(leaf))
        body.categoryBitMask = PhysicsMask.obstacle
        body.collisionBitMask = PhysicsMask.terrain | PhysicsMask.obstacle | PhysicsMask.car
        body.mass = CGFloat(max(15, min(400, volume * 250)))
        body.friction = 0.8
        body.restitution = 0.1
        body.angularDamping = 0.2
        leaf.physicsBody = body
        debris.append((leaf, time + life))
    }

    // MARK: - Модели

    private static let burnt = Vehicle.mat(0.13, 0.12, 0.11, rough: 0.95, metal: 0.2)

    /// Тело из прямоугольников по каждой детали — точнее, чем одна коробка на всё.
    static func compoundShape(_ root: SCNNode) -> SCNPhysicsShape {
        var shapes: [SCNPhysicsShape] = []
        var transforms: [NSValue] = []
        root.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            let (mn, mx) = g.boundingBox
            let box = SCNBox(width: max(0.05, mx.x - mn.x), height: max(0.05, mx.y - mn.y), length: max(0.05, mx.z - mn.z), chamferRadius: 0)
            let local = SCNMatrix4MakeTranslation((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, (mn.z + mx.z) / 2)
            let m = n === root ? local : root.convertTransform(local, from: n)
            shapes.append(SCNPhysicsShape(geometry: box, options: nil))
            transforms.append(NSValue(scnMatrix4: m))
        }
        return SCNPhysicsShape(shapes: shapes, transforms: transforms)
    }

    static func staticBody(_ n: SCNNode) -> SCNPhysicsBody {
        let body = SCNPhysicsBody(type: .static, shape: compoundShape(n))
        body.categoryBitMask = PhysicsMask.obstacle
        return body
    }

    private static func block(_ parent: SCNNode, _ w: Float, _ h: Float, _ l: Float, _ x: Float, _ y: Float, _ z: Float,
                              _ m: SCNMaterial, rx: Float = 0, rz: Float = 0) -> SCNNode {
        let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: 0.02)
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdPosition = SIMD3(x, y, z)
        n.eulerAngles = SCNVector3(CGFloat(rx), 0, CGFloat(rz))
        parent.addChildNode(n)
        return n
    }

    static func makeBot<R: RandomNumberGenerator>(style: Int, rng: inout R) -> (SCNNode, [SCNNode]) {
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.85, 0.2, 0.15), (0.15, 0.4, 0.8), (0.95, 0.75, 0.15), (0.2, 0.6, 0.3),
                                                      (0.9, 0.9, 0.88), (0.5, 0.2, 0.6), (0.95, 0.45, 0.1)]
        let c = colors[Int.random(in: 0..<colors.count, using: &rng)]
        let paint = Vehicle.mat(c.0, c.1, c.2, rough: 0.35, metal: 0.3)
        let glass = Vehicle.mat(0.1, 0.14, 0.18, rough: 0.1, metal: 0.5)
        let dark = Vehicle.mat(0.08, 0.08, 0.08, rough: 0.9)
        let n = SCNNode()
        n.name = botName
        switch style {
        case 0: // седан
            _ = block(n, 1.8, 0.6, 4.1, 0, 0.7, 0, paint)
            _ = block(n, 1.6, 0.55, 2.0, 0, 1.27, 0.15, glass)
            _ = block(n, 1.62, 0.12, 1.9, 0, 1.58, 0.15, paint)
        case 1: // пикап
            _ = block(n, 1.9, 0.7, 4.4, 0, 0.75, 0, paint)
            _ = block(n, 1.75, 0.7, 1.6, 0, 1.45, -0.55, glass)
            _ = block(n, 1.77, 0.12, 1.5, 0, 1.86, -0.55, paint)
            _ = block(n, 0.1, 0.45, 2.0, -0.9, 1.3, 1.15, paint)
            _ = block(n, 0.1, 0.45, 2.0, 0.9, 1.3, 1.15, paint)
            _ = block(n, 1.8, 0.45, 0.1, 0, 1.3, 2.15, paint)
        default: // фургон
            _ = block(n, 1.95, 1.5, 4.6, 0, 1.25, 0.15, paint)
            _ = block(n, 1.8, 0.6, 0.1, 0, 1.55, -2.16, glass)
            _ = block(n, 1.9, 0.45, 0.6, 0, 0.6, -2.3, paint)
        }
        _ = block(n, 1.7, 0.18, 0.12, 0, 0.62, -2.08, dark)          // бампер
        let lamp = Vehicle.mat(1, 0.95, 0.7)
        lamp.emission.contents = NSColor(calibratedRed: 1, green: 0.95, blue: 0.7, alpha: 1)
        _ = block(n, 0.3, 0.14, 0.06, -0.6, 0.85, -2.08, lamp)
        _ = block(n, 0.3, 0.14, 0.06, 0.6, 0.85, -2.08, lamp)
        var wheels: [SCNNode] = []
        let tire = Vehicle.mat(0.07, 0.07, 0.07, rough: 0.95)
        for (x, z) in [(-0.88, -1.35), (0.88, -1.35), (-0.88, 1.35), (0.88, 1.35)] as [(Float, Float)] {
            let hub = SCNNode()
            hub.simdPosition = SIMD3(x, 0.38, z)
            let cyl = SCNCylinder(radius: 0.38, height: 0.3)
            cyl.materials = [tire]
            let w = SCNNode(geometry: cyl)
            w.eulerAngles.z = .pi / 2
            hub.addChildNode(w)
            n.addChildNode(hub)
            wheels.append(hub)
        }
        // Тело — одна коробка, кинематическое: машина его толкает, а оно её — нет... зато таран разбивает бота.
        let shape = SCNPhysicsShape(shapes: [SCNPhysicsShape(geometry: SCNBox(width: 1.9, height: 1.4, length: 4.4, chamferRadius: 0), options: nil)],
                                    transforms: [NSValue(scnMatrix4: SCNMatrix4MakeTranslation(0, 0.95, 0))])
        let body = SCNPhysicsBody(type: .kinematic, shape: shape)
        body.categoryBitMask = PhysicsMask.obstacle
        body.collisionBitMask = PhysicsMask.car | PhysicsMask.obstacle
        n.physicsBody = body
        return (n, wheels)
    }

    // MARK: Строения (строятся в фоне вместе с квадратом мира)

    /// Основание по самому низкому углу — чтобы строение не висело над склоном.
    private static func base(_ x: Float, _ z: Float, half: Float) -> Float {
        [(-1, -1), (1, -1), (-1, 1), (1, 1), (0, 0)].map { Terrain.height(x + Float($0.0) * half, z + Float($0.1) * half) }.min()! - 0.25
    }

    private static func finish(_ n: SCNNode, kind: String) -> SCNNode {
        n.name = structurePrefix + kind
        var count = 0
        n.enumerateHierarchy { x, _ in if x.geometry != nil { count += 1 } }
        n.setValue(count, forKey: "блоков")
        n.physicsBody = staticBody(n)
        return n
    }

    /// Дом из блоков: стены рядами, двускатная крыша, труба. small — сарай из досок.
    static func house<R: RandomNumberGenerator>(at x: Float, _ z: Float, yaw: Float, small: Bool, rng: inout R) -> SCNNode {
        let n = SCNNode()
        let W: Float = small ? 4 : 6, L: Float = small ? 5 : 8, H: Float = small ? 2.6 : 3
        let walls: [(CGFloat, CGFloat, CGFloat)] = small
            ? [(0.45, 0.3, 0.18), (0.38, 0.27, 0.17)]
            : [(0.92, 0.86, 0.72), (0.85, 0.72, 0.55), (0.7, 0.8, 0.85), (0.95, 0.92, 0.85)]
        let wc = walls[Int.random(in: 0..<walls.count, using: &rng)]
        let wall = Vehicle.mat(wc.0, wc.1, wc.2, rough: 0.9, metal: 0)
        let wall2 = Vehicle.mat(wc.0 * 0.9, wc.1 * 0.9, wc.2 * 0.9, rough: 0.9, metal: 0)
        let roofs: [(CGFloat, CGFloat, CGFloat)] = [(0.65, 0.18, 0.12), (0.35, 0.22, 0.15), (0.2, 0.35, 0.25), (0.3, 0.3, 0.35)]
        let rc = roofs[Int.random(in: 0..<roofs.count, using: &rng)]
        let roof = Vehicle.mat(rc.0, rc.1, rc.2, rough: 0.8, metal: 0.05)
        let glass = Vehicle.mat(0.25, 0.4, 0.55, rough: 0.1, metal: 0.4)
        let t: Float = 0.3, rows = 2, rh = H / Float(rows)
        // Длинные стены (вдоль Z).
        let nz = Int(L / 2)
        for side in [-1, 1] as [Float] {
            for r in 0..<rows {
                for i in 0..<nz {
                    let zc = -L / 2 + (Float(i) + 0.5) * (L / Float(nz))
                    let win = r == 1 && i % 2 == 1 && !small
                    _ = block(n, t, rh, L / Float(nz) - 0.02, side * (W / 2 - t / 2), rh * (Float(r) + 0.5), zc,
                              win ? glass : ((i + r) % 2 == 0 ? wall : wall2))
                }
            }
        }
        // Торцы (вдоль X), спереди — дверной проём.
        let nx = Int(W / 2)
        for side in [-1, 1] as [Float] {
            for r in 0..<rows {
                for i in 0..<nx {
                    if side < 0 && r == 0 && i == nx / 2 { continue }
                    let xc = -W / 2 + t + (Float(i) + 0.5) * ((W - 2 * t) / Float(nx))
                    _ = block(n, (W - 2 * t) / Float(nx) - 0.02, rh, t, xc, rh * (Float(r) + 0.5), side * (L / 2 - t / 2),
                              (i + r) % 2 == 0 ? wall2 : wall)
                }
            }
            // Фронтон — ступеньками.
            _ = block(n, W * 0.66, 0.7, t, 0, H + 0.35, side * (L / 2 - t / 2), wall)
            _ = block(n, W * 0.3, 0.6, t, 0, H + 1.0, side * (L / 2 - t / 2), wall)
        }
        // Крыша: два ската, каждый из двух плит.
        let rise: Float = small ? 1.1 : 1.6
        let halfW = W / 2 + 0.4
        let slope = atan2(rise, halfW)
        let slab = sqrt(halfW * halfW + rise * rise)
        for side in [-1, 1] as [Float] {
            for part in [-1, 1] as [Float] {
                _ = block(n, slab, 0.18, L / 2 + 0.3, side * halfW / 2, H + rise / 2 + 0.1, part * (L / 4 + 0.15), roof, rz: -side * slope)
            }
        }
        if !small { _ = block(n, 0.6, 1.4, 0.6, W / 4, H + rise, -L / 4, Vehicle.mat(0.55, 0.3, 0.25, rough: 0.9)) }
        n.simdPosition = SIMD3(x, base(x, z, half: max(W, L) / 2), z)
        n.eulerAngles.y = CGFloat(yaw)
        return finish(n, kind: small ? "сарай" : "дом")
    }

    /// Водокачка: бак на четырёх ногах.
    static func waterTower(at x: Float, _ z: Float) -> SCNNode {
        let n = SCNNode()
        let steel = Vehicle.mat(0.45, 0.47, 0.5, rough: 0.6, metal: 0.6)
        for (lx, lz) in [(-1.5, -1.5), (1.5, -1.5), (-1.5, 1.5), (1.5, 1.5)] as [(Float, Float)] {
            _ = block(n, 0.3, 9, 0.3, lx, 4.5, lz, steel)
        }
        for y in [3, 6] as [Float] {
            _ = block(n, 3.3, 0.15, 0.15, 0, y, -1.5, steel)
            _ = block(n, 3.3, 0.15, 0.15, 0, y, 1.5, steel)
            _ = block(n, 0.15, 0.15, 3.3, -1.5, y, 0, steel)
            _ = block(n, 0.15, 0.15, 3.3, 1.5, y, 0, steel)
        }
        _ = block(n, 4.2, 0.25, 4.2, 0, 9.1, 0, steel)
        let tank = SCNCylinder(radius: 2, height: 3)
        tank.materials = [Vehicle.mat(0.75, 0.25, 0.2, rough: 0.5, metal: 0.4)]
        let tn = SCNNode(geometry: tank)
        tn.position.y = 10.75
        n.addChildNode(tn)
        let cone = SCNCone(topRadius: 0, bottomRadius: 2.2, height: 1.2)
        cone.materials = [steel]
        let cn = SCNNode(geometry: cone)
        cn.position.y = 12.85
        n.addChildNode(cn)
        n.simdPosition = SIMD3(x, base(x, z, half: 1.6), z)
        return finish(n, kind: "водокачка")
    }

    /// Радиовышка: красно-белые секции, к верху тоньше, огонёк на макушке.
    static func radioTower(at x: Float, _ z: Float) -> SCNNode {
        let n = SCNNode()
        let red = Vehicle.mat(0.85, 0.15, 0.12, rough: 0.5, metal: 0.4)
        let white = Vehicle.mat(0.92, 0.92, 0.9, rough: 0.5, metal: 0.4)
        var y: Float = 0
        for i in 0..<7 {
            let s = 1.5 - Float(i) * 0.14
            // Четыре стойки и перемычка — сквозная решётка.
            for (lx, lz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] {
                _ = block(n, 0.16, 3, 0.16, lx * s / 2, y + 1.5, lz * s / 2, i % 2 == 0 ? red : white)
            }
            _ = block(n, s + 0.1, 0.14, s + 0.1, 0, y + 2.95, 0, i % 2 == 0 ? white : red)
            y += 3
        }
        _ = block(n, 0.12, 4, 0.12, 0, y + 2, 0, white)
        let lamp = Vehicle.mat(1, 0.1, 0.05)
        lamp.emission.contents = NSColor.red
        let ln = SCNNode(geometry: SCNSphere(radius: 0.25))
        ln.geometry!.materials = [lamp]
        ln.position.y = CGFloat(y + 4.1)
        n.addChildNode(ln)
        n.simdPosition = SIMD3(x, base(x, z, half: 0.8), z)
        let tower = finish(n, kind: "вышка")
        // Решётка сквозная, а тело — сплошное: пули и ракеты не пролетают между стойками.
        let h = CGFloat(y)
        let body = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(
            shapes: [SCNPhysicsShape(geometry: SCNBox(width: 1.4, height: h, length: 1.4, chamferRadius: 0), options: nil)],
            transforms: [NSValue(scnMatrix4: SCNMatrix4MakeTranslation(0, h / 2, 0))]))
        body.categoryBitMask = PhysicsMask.obstacle
        tower.physicsBody = body
        return tower
    }

    /// Цистерна с топливом и бочки рядом — взрывается и поджигает всё вокруг.
    static func fuelDepot<R: RandomNumberGenerator>(at x: Float, _ z: Float, rng: inout R) -> SCNNode {
        let n = SCNNode()
        let red = Vehicle.mat(0.8, 0.12, 0.1, rough: 0.4, metal: 0.5)
        let white = Vehicle.mat(0.93, 0.93, 0.9, rough: 0.4, metal: 0.5)
        for (i, m) in [red, white, red].enumerated() {
            let c = SCNCylinder(radius: 1.8, height: 1.4)
            c.materials = [m]
            let cn = SCNNode(geometry: c)
            cn.position.y = CGFloat(0.7 + Float(i) * 1.4)
            n.addChildNode(cn)
        }
        let dome = SCNCone(topRadius: 0.4, bottomRadius: 1.8, height: 0.6)
        dome.materials = [white]
        let dn = SCNNode(geometry: dome)
        dn.position.y = 4.5
        n.addChildNode(dn)
        let barrel = Vehicle.mat(0.75, 0.3, 0.08, rough: 0.5, metal: 0.4)
        for _ in 0..<Int.random(in: 3...6, using: &rng) {
            let a = Float.random(in: 0...(2 * .pi), using: &rng), d = Float.random(in: 2.6...3.6, using: &rng)
            let c = SCNCylinder(radius: 0.32, height: 0.9)
            c.materials = [barrel]
            let bn = SCNNode(geometry: c)
            bn.simdPosition = SIMD3(cos(a) * d, 0.45, sin(a) * d)
            n.addChildNode(bn)
        }
        n.simdPosition = SIMD3(x, base(x, z, half: 2), z)
        return finish(n, kind: "цистерна")
    }

    /// Хутор: дом, сарай, иногда цистерна и водокачка — вокруг точки.
    static func farm<R: RandomNumberGenerator>(at x: Float, _ z: Float, rng: inout R) -> SCNNode {
        let n = SCNNode()
        n.name = "хутор"
        let yaw = Float.random(in: 0...(2 * .pi), using: &rng)
        n.addChildNode(house(at: x, z, yaw: yaw, small: false, rng: &rng))
        let a = yaw + Float.random(in: 1...2, using: &rng)
        n.addChildNode(house(at: x + cos(a) * 11, z + sin(a) * 11, yaw: yaw + .pi / 2, small: true, rng: &rng))
        if Bool.random(using: &rng) {
            let b = a + 2.2
            n.addChildNode(fuelDepot(at: x + cos(b) * 13, z + sin(b) * 13, rng: &rng))
        }
        if Float.random(in: 0...1, using: &rng) < 0.4 {
            let b = a - 2.2
            n.addChildNode(waterTower(at: x + cos(b) * 14, z + sin(b) * 14))
        }
        return n
    }

    static func makeFire(duration: Double) -> SCNNode {
        let fire = SCNParticleSystem()
        fire.particleImage = Armory.softDot
        fire.birthRate = 120
        fire.particleLifeSpan = 0.7
        fire.particleSize = 0.7
        fire.particleSizeVariation = 0.3
        fire.particleColor = NSColor(calibratedRed: 1, green: 0.5, blue: 0.1, alpha: 1)
        fire.blendMode = .additive
        fire.emittingDirection = SCNVector3(0, 1, 0)
        fire.spreadingAngle = 20
        fire.particleVelocity = 2.5
        fire.isAffectedByGravity = false
        fire.isLocal = false
        let smoke = SCNParticleSystem()
        smoke.particleImage = Armory.softDot
        smoke.birthRate = 30
        smoke.particleLifeSpan = 4
        smoke.particleSize = 1.4
        smoke.particleSizeVariation = 0.6
        smoke.particleColor = NSColor(white: 0.15, alpha: 0.5)
        smoke.blendMode = .alpha
        smoke.emittingDirection = SCNVector3(0, 1, 0)
        smoke.spreadingAngle = 15
        smoke.particleVelocity = 3
        smoke.isAffectedByGravity = false
        let n = SCNNode()
        n.addParticleSystem(fire)
        n.addParticleSystem(smoke)
        n.runAction(.sequence([.wait(duration: duration), .customAction(duration: 0) { node, _ in
            node.particleSystems?.forEach { $0.birthRate = 0 }
        }, .wait(duration: 4), .removeFromParentNode()]))
        return n
    }
}
