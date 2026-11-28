import SceneKit

/// Небо над полигоном: облака, птицы, самолёты, а в высоте — спутники и корабли.
/// Самолёты, спутники и корабли можно сбить: попадания приходят из Armory, взрывы — из игры.
/// Всё работает в потоке рендера SceneKit.
final class Sky {
    private let scene: SCNScene
    let root = SCNNode()
    var log: ((String) -> Void)?
    /// Сбили объект (для счёта и баннера уничтожения).
    var onDestroyed: ((String) -> Void)?
    /// Взрыв на месте сбитого: игра рисует его ракетным взрывом.
    var onExplodeAt: ((SIMD3<Float>, Float) -> Void)?
    private(set) var kills = 0
    private(set) var planeKills = 0
    private(set) var satelliteKills = 0
    private(set) var shipKills = 0

    /// Что можно сбить.
    private struct Thing {
        let node: SCNNode
        let kind: String
        var hp: Int
        var vel: SIMD3<Float>
        var maxDist: Float
    }
    private struct Cloud {
        let node: SCNNode
        let drift: SIMD3<Float>
    }
    private struct Flock {
        let birds: [SCNNode]
        var center: SIMD3<Float>
        let radius: Float
        var phase: Float
    }

    private var things: [Thing] = []
    private var clouds: [Cloud] = []
    private var flocks: [Flock] = []
    private var time: Double = 0
    private var testSpawned = false

    private let cloudCount = 14
    private let flockCount = 2

    init(scene: SCNScene) {
        self.scene = scene
        root.name = "небо"
    }

    func reset() {
        for t in things { t.node.removeFromParentNode() }
        things.removeAll()
        for c in clouds { c.node.removeFromParentNode() }
        clouds.removeAll()
        for f in flocks { for b in f.birds { b.removeFromParentNode() } }
        flocks.removeAll()
        kills = 0; planeKills = 0; satelliteKills = 0; shipKills = 0
    }

    // MARK: - Кадр

    func update(dt: Double, player: SIMD3<Float>) {
        time += dt
        let f = Float(dt)
        updateClouds(f, player: player)
        updateFlocks(f, player: player)
        updateThings(f, player: player)
        if ProcessInfo.processInfo.environment["BARANKA_SKY_TEST"] != nil, !testSpawned, time > 0.5 {
            testSpawned = true
            addPlane(at: player + SIMD3(0, 1.5, -12), heading: -.pi / 2, speed: 0)
            log?(String(format: "ТЕСТ: самолёт в (%.0f, %.0f, %.0f)", player.x, player.y + 1.5, player.z - 12))
            addSpace(kind: "спутник", at: player + SIMD3(0, 110, -70))
        }
        if ProcessInfo.processInfo.environment["BARANKA_DEBUG_TARGETS"] != nil, Int(time / 3) != Int((time - dt) / 3) {
            log?(String(format: "небо: облаков %d, стай %d, целей %d", clouds.count, flocks.count, things.count))
        }
    }

    private func updateClouds(_ f: Float, player: SIMD3<Float>) {
        while clouds.count < cloudCount {
            let node = Self.makeCloud()
            node.simdPosition = randomAround(player, distance: 90...260, y: Float.random(in: 110...240))
            node.scale = SCNVector3(Float.random(in: 0.8...1.8), Float.random(in: 0.6...1.2), Float.random(in: 0.8...1.8))
            root.addChildNode(node)
            clouds.append(Cloud(node: node, drift: SIMD3(Float.random(in: 1...3), 0, Float.random(in: -1...1))))
        }
        for c in clouds {
            c.node.simdPosition += c.drift * f
            if simd_distance(c.node.simdPosition, player) > 380 {
                c.node.simdPosition = randomAround(player, distance: 90...260, y: Float.random(in: 110...240))
            }
        }
    }

    private func updateFlocks(_ f: Float, player: SIMD3<Float>) {
        while flocks.count < flockCount {
            var birds: [SCNNode] = []
            for _ in 0..<5 {
                let b = Self.makeBird()
                root.addChildNode(b)
                birds.append(b)
            }
            flocks.append(Flock(birds: birds,
                                center: randomAround(player, distance: 40...160, y: Float.random(in: 25...70)),
                                radius: Float.random(in: 12...24), phase: Float.random(in: 0...(2 * .pi))))
        }
        for i in flocks.indices {
            var fl = flocks[i]
            if simd_distance(fl.center, player) > 420 {
                fl.center = randomAround(player, distance: 40...160, y: Float.random(in: 25...70))
            }
            fl.phase += f * 0.25
            for (k, b) in fl.birds.enumerated() {
                let a = fl.phase + Float(k) * 0.35
                b.simdPosition = SIMD3(fl.center.x + cos(a) * fl.radius,
                                       fl.center.y + sin(a * 1.7) * 2,
                                       fl.center.z + sin(a) * fl.radius)
            }
            flocks[i] = fl
        }
    }

    private func updateThings(_ f: Float, player: SIMD3<Float>) {
        // Самолёты — всегда в небе; спутники и корабли — только если игрок забрался высоко.
        if things.filter({ $0.kind == "самолёт" }).count < 2, things.count < 8 {
            let y = max(90, player.y + Float.random(in: 50...120))
            addPlane(at: randomAround(player, distance: 160...260, y: y), heading: Float.random(in: 0...(2 * .pi)))
        }
        if player.y > 220, things.filter({ $0.kind != "самолёт" }).count < 3 {
            let kind = Bool.random() ? "спутник" : "корабль"
            addSpace(kind: kind, at: randomAround(player, distance: 80...200, y: player.y + Float.random(in: -30...70)))
        }
        // Движение и уборка далёких.
        for i in things.indices {
            things[i].node.simdPosition += things[i].vel * f
            if things[i].kind == "самолёт" {
                let p = things[i].node.simdPosition
                things[i].node.simdLook(at: p + things[i].vel, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
            } else {
                things[i].node.eulerAngles.y += CGFloat(f * 0.08)
            }
        }
        things.removeAll { t in
            let far = simd_distance(t.node.simdPosition, player) > t.maxDist
            if far { t.node.removeFromParentNode() }
            return far
        }
    }

    // MARK: - Попадания

    /// Пуля попала: true — это наша цель.
    func bullet(_ node: SCNNode, at p: SIMD3<Float>, dir: SIMD3<Float>) -> Bool {
        guard let i = things.firstIndex(where: { $0.node === node }) else { return false }
        things[i].hp -= 1
        if things[i].hp <= 0 {
            destroy(things[i], at: node.simdWorldPosition)
        } else {
            log?(String(format: "попадание в %@, осталось %d", things[i].kind, things[i].hp))
        }
        return true
    }

    /// Взрыв рядом: сбивает всё в радиусе.
    func blast(at c: SIMD3<Float>, strength: Float) {
        for t in things where simd_distance(t.node.simdWorldPosition, c) < 14 * strength {
            destroy(t, at: t.node.simdWorldPosition)
        }
    }

    private func destroy(_ t: Thing, at p: SIMD3<Float>) {
        guard t.node.parent != nil else { return }
        things.removeAll { $0.node === t.node }
        t.node.removeFromParentNode()
        kills += 1
        switch t.kind {
        case "самолёт": planeKills += 1
        case "корабль": shipKills += 1
        default: satelliteKills += 1
        }
        log?("СБИТ: \(t.kind)")
        onExplodeAt?(p, 1)
        onDestroyed?(t.kind)
    }

    /// Ближайшая к линии прицела цель в пределах угла и дальности — для захвата ракетой.
    func aimTarget(near origin: SIMD3<Float>, direction: SIMD3<Float>, maxAngle: Float, maxDistance: Float) -> SIMD3<Float>? {
        var best: (point: SIMD3<Float>, angle: Float)?
        for t in things {
            let p = t.node.simdWorldPosition
            let rel = p - origin
            let d = simd_length(rel)
            guard d > 5, d < maxDistance else { continue }
            let angle = acos(max(-1, min(1, simd_dot(rel / d, direction))))
            guard angle <= maxAngle else { continue }
            if best == nil || angle < best!.angle { best = (p, angle) }
        }
        return best?.point
    }

    // MARK: - Появление

    private func randomAround(_ p: SIMD3<Float>, distance: ClosedRange<Float>, y: Float) -> SIMD3<Float> {
        let a = Float.random(in: 0...(2 * .pi))
        let d = Float.random(in: distance)
        return SIMD3(p.x + cos(a) * d, y, p.z + sin(a) * d)
    }

    private func addPlane(at pos: SIMD3<Float>, heading: Float, speed: Float = 34) {
        let (node, shape) = Self.makePlane()
        let vel = SIMD3<Float>(cos(heading) * speed, 0, sin(heading) * speed)
        node.name = "самолёт"
        node.simdPosition = pos
        node.simdLook(at: pos + vel, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        attach(node, shape: shape)
        root.addChildNode(node)
        things.append(Thing(node: node, kind: "самолёт", hp: 3, vel: vel, maxDist: 900))
    }

    private func addSpace(kind: String, at pos: SIMD3<Float>) {
        let (node, shape) = kind == "корабль" ? Self.makeShip() : Self.makeSatellite()
        let vel = SIMD3<Float>(Float.random(in: -4...4), 0, Float.random(in: -4...4))
        node.name = kind
        node.simdPosition = pos
        attach(node, shape: shape)
        root.addChildNode(node)
        things.append(Thing(node: node, kind: kind, hp: kind == "корабль" ? 4 : 2, vel: vel, maxDist: 700))
    }

    /// Дальние объекты не должны проскакивать мимо пуль и ракет.
    private func attach(_ node: SCNNode, shape: SCNGeometry) {
        let body = SCNPhysicsBody(type: .kinematic, shape: SCNPhysicsShape(geometry: shape, options: nil))
        body.categoryBitMask = PhysicsMask.obstacle
        node.physicsBody = body
    }

    // MARK: - Модели

    private static let cloudMaterial: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor(white: 0.98, alpha: 0.88)
        m.emission.contents = NSColor(white: 0.5, alpha: 1)
        m.transparency = 0.9
        m.isDoubleSided = true
        return m
    }()

    private static func makeCloud() -> SCNNode {
        let n = SCNNode()
        for i in 0..<Int.random(in: 3...5) {
            let s = SCNSphere(radius: CGFloat.random(in: 5...11))
            s.segmentCount = 10
            s.materials = [cloudMaterial]
            let p = SCNNode(geometry: s)
            p.position = SCNVector3(CGFloat(i) * 7 - 8, CGFloat.random(in: -2...2), CGFloat.random(in: -4...4))
            n.addChildNode(p)
        }
        return n
    }

    private static func makeBird() -> SCNNode {
        let n = SCNNode()
        let dark = Vehicle.mat(0.12, 0.12, 0.14, rough: 0.8)
        for side in [CGFloat(-1), 1] {
            let w = SCNBox(width: 0.95, height: 0.04, length: 0.22, chamferRadius: 0.02)
            w.materials = [dark]
            let wn = SCNNode(geometry: w)
            wn.position.x = side * 0.47
            wn.eulerAngles.z = side * 0.22
            n.addChildNode(wn)
        }
        let body = SCNSphere(radius: 0.12)
        body.materials = [dark]
        n.addChildNode(SCNNode(geometry: body))
        return n
    }

    private static func makePlane() -> (SCNNode, SCNGeometry) {
        let n = SCNNode()
        let white = Vehicle.mat(0.93, 0.94, 0.95, rough: 0.5, metal: 0.3)
        let blue = Vehicle.mat(0.15, 0.35, 0.75, rough: 0.5, metal: 0.3)

        let fus = SCNCylinder(radius: 0.9, height: 13)
        fus.materials = [white]
        let fn = SCNNode(geometry: fus)
        fn.eulerAngles.x = .pi / 2
        n.addChildNode(fn)
        let nose = SCNCone(topRadius: 0.02, bottomRadius: 0.9, height: 2.4)
        nose.materials = [white]
        let nn = SCNNode(geometry: nose)
        nn.eulerAngles.x = -.pi / 2
        nn.position.z = -7.6
        n.addChildNode(nn)
        let wing = SCNBox(width: 16, height: 0.2, length: 2.6, chamferRadius: 0.06)
        wing.materials = [white]
        let wn = SCNNode(geometry: wing)
        wn.position.z = 1.2
        n.addChildNode(wn)
        let fin = SCNBox(width: 0.2, height: 3.2, length: 2.4, chamferRadius: 0.06)
        fin.materials = [blue]
        let finN = SCNNode(geometry: fin)
        finN.position = SCNVector3(0, 1.6, 5.4)
        n.addChildNode(finN)
        let stab = SCNBox(width: 6, height: 0.15, length: 1.6, chamferRadius: 0.05)
        stab.materials = [white]
        let stabN = SCNNode(geometry: stab)
        stabN.position = SCNVector3(0, 0.2, 5.6)
        n.addChildNode(stabN)
        return (n, SCNBox(width: 16, height: 3.5, length: 16, chamferRadius: 0))
    }

    private static func makeSatellite() -> (SCNNode, SCNGeometry) {
        let n = SCNNode()
        let metal = Vehicle.mat(0.75, 0.76, 0.8, rough: 0.35, metal: 0.85)
        let gold = Vehicle.mat(0.85, 0.65, 0.2, rough: 0.3, metal: 0.9)
        let body = SCNBox(width: 3, height: 3, length: 3, chamferRadius: 0.2)
        body.materials = [metal]
        n.addChildNode(SCNNode(geometry: body))
        for side in [CGFloat(-1), 1] {
            let panel = SCNBox(width: 7, height: 0.12, length: 3, chamferRadius: 0.02)
            panel.materials = [gold]
            let pn = SCNNode(geometry: panel)
            pn.position.x = side * 5.2
            n.addChildNode(pn)
        }
        return (n, SCNBox(width: 17, height: 3, length: 3, chamferRadius: 0))
    }

    private static func makeShip() -> (SCNNode, SCNGeometry) {
        let n = SCNNode()
        let metal = Vehicle.mat(0.55, 0.58, 0.66, rough: 0.3, metal: 0.8)
        let glow = Vehicle.mat(0.4, 0.9, 1, rough: 0.2)
        glow.emission.contents = NSColor(calibratedRed: 0.3, green: 0.8, blue: 1, alpha: 1)
        let hull = SCNSphere(radius: 5)
        hull.materials = [metal]
        let hn = SCNNode(geometry: hull)
        hn.scale = SCNVector3(1, 0.42, 1)
        n.addChildNode(hn)
        let ring = SCNTorus(ringRadius: 5.6, pipeRadius: 0.35)
        ring.materials = [metal]
        let rn = SCNNode(geometry: ring)
        rn.eulerAngles.x = .pi / 2
        n.addChildNode(rn)
        let dome = SCNSphere(radius: 2)
        dome.materials = [glow]
        let dn = SCNNode(geometry: dome)
        dn.position.y = 1.6
        dn.scale = SCNVector3(1, 0.6, 1)
        n.addChildNode(dn)
        return (n, SCNBox(width: 12, height: 4, length: 12, chamferRadius: 0))
    }
}
