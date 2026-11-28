import SceneKit

/// Препятствия: деревья и камни (неподвижные), ящики и бочки (их можно сбить), трамплины.
enum Props {
    static func makeNode() -> SCNNode {
        let root = SCNNode()
        root.name = "props"
        var rng = SeededRNG(seed: 42)
        let half = Terrain.playHalf - 10
        // Деревня слева-впереди от старта: дома, сарай, цистерны, водокачка, вышка — мишени.
        let village = SIMD2<Float>(-100, -60)

        func free(_ x: Float, _ z: Float) -> Bool {
            sqrt(x * x + z * z) > 30 && Terrain.trackFactor(x, z) < 0.05 && Terrain.mudFactor(x, z) < 0.01
                && Terrain.parkFactor(x, z) < 0.01 && simd_distance(SIMD2(x, z), village) > 34
        }

        // Деревья.
        var placed = 0
        while placed < 420 {
            let x = Float.random(in: -half...half, using: &rng), z = Float.random(in: -half...half, using: &rng)
            guard free(x, z) else { continue }
            root.addChildNode(tree(at: x, z, scale: Float.random(in: 0.8...1.4, using: &rng)))
            placed += 1
        }
        // Камни.
        placed = 0
        while placed < 130 {
            let x = Float.random(in: -half...half, using: &rng), z = Float.random(in: -half...half, using: &rng)
            guard free(x, z) else { continue }
            root.addChildNode(rock(at: x, z, size: Float.random(in: 0.6...1.8, using: &rng)))
            placed += 1
        }
        do {
            var vr = SeededRNG(seed: 7)
            let v = village
            root.addChildNode(Targets.house(at: v.x, v.y, yaw: 0, small: false, rng: &vr))
            root.addChildNode(Targets.house(at: v.x + 14, v.y + 2, yaw: 0.3, small: false, rng: &vr))
            root.addChildNode(Targets.house(at: v.x - 13, v.y - 4, yaw: -0.2, small: true, rng: &vr))
            root.addChildNode(Targets.fuelDepot(at: v.x + 4, v.y - 16, rng: &vr))
            root.addChildNode(Targets.fuelDepot(at: v.x - 6, v.y - 18, rng: &vr))
            root.addChildNode(Targets.waterTower(at: v.x + 18, v.y - 16))
            root.addChildNode(Targets.radioTower(at: v.x - 22, v.y + 14))
        }
        // Стенка из ящиков прямо по курсу от старта — в неё можно врезаться сразу.
        for row in 0..<3 {
            for col in 0..<6 {
                let x = Float(col) * 1.05 - 2.6 + (row % 2 == 0 ? 0 : 0.5)
                root.addChildNode(crate(at: x, -42, lift: Float(row) * 1.0, size: 1.0))
            }
        }
        // Ряд бочек слева от старта — слалом.
        for i in 0..<8 {
            root.addChildNode(barrel(at: -14, -20 - Float(i) * 9))
        }
        // Ящики и бочки вдоль дороги.
        for i in 0..<60 {
            let a = Float(i) / 60 * 2 * .pi + 0.13
            let r = Terrain.trackRadius + 30 * sin(a * 3 + 0.5) + (i % 2 == 0 ? 2.2 : -2.2)
            let x = cos(a) * r, z = sin(a) * r
            root.addChildNode(i % 3 == 0 ? barrel(at: x, z) : crate(at: x, z, lift: 0, size: Float.random(in: 0.8...1.3, using: &rng)))
        }
        // Плавные трамплины на дороге, за двумя из них — маленькие пирамидки.
        for (n, a) in [Float(0.9), 2.6, 4.4, 5.6].enumerated() {
            let r = Terrain.trackRadius + 30 * sin(a * 3 + 0.5)
            let x = cos(a) * r, z = sin(a) * r
            root.addChildNode(smoothRamp(at: x, z, yaw: -a, width: 6, length: 10, height: 1.6))
            if n % 2 == 0 {
                // Пирамида в 22 м за трамплином по ходу (касательная к дороге).
                let dx = -sin(a), dz = cos(a)
                root.addChildNode(pyramid(at: x - dx * 24, z - dz * 24, base: 3))
            }
        }

        // Парк прыжков (ровная площадка справа от старта): две дорожки трамплин → пирамида.
        let px = Terrain.park.x
        // Дорожка 1: большой трамплин, за ним большая пирамида из 55 ящиков.
        root.addChildNode(smoothRamp(at: px - 8, 0, yaw: 0, width: 7, length: 12, height: 2.6))
        root.addChildNode(pyramid(at: px - 8, -29, base: 5))
        root.addChildNode(pyramid(at: px - 8, -68, base: 4))
        // Дорожка 2: трамплин поменьше, стенка, ещё трамплин и пирамида.
        root.addChildNode(smoothRamp(at: px + 9, 5, yaw: 0, width: 6, length: 10, height: 1.8))
        for row in 0..<3 {
            for col in 0..<6 {
                root.addChildNode(crate(at: px + 9 + Float(col) * 1.02 - 2.55 + (row % 2 == 0 ? 0 : 0.5), -24, lift: Float(row) * 1.0, size: 1.0))
            }
        }
        root.addChildNode(smoothRamp(at: px + 9, -55, yaw: 0, width: 6, length: 11, height: 2.2))
        root.addChildNode(pyramid(at: px + 9, -80, base: 5))
        // Встречный трамплин — прыгать обратно к старту.
        root.addChildNode(smoothRamp(at: px, -112, yaw: .pi, width: 7, length: 12, height: 2.4))

        // Кучи коробок по полю.
        var placedHeaps = 0
        while placedHeaps < 14 {
            let x = Float.random(in: -half...half, using: &rng), z = Float.random(in: -half...half, using: &rng)
            guard free(x, z) else { continue }
            root.addChildNode(heap(at: x, z, rng: &rng))
            placedHeaps += 1
        }
        // Плавный трамплин у старта справа.
        root.addChildNode(smoothRamp(at: 16, -30, yaw: 0, width: 6, length: 10, height: 1.6))
        return root
    }

    private static func material(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, rough: CGFloat = 0.8) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        m.roughness.contents = rough
        return m
    }

    static func tree(at x: Float, _ z: Float, scale s: Float) -> SCNNode {
        let node = SCNNode()
        let y = Terrain.height(x, z)
        node.position = SCNVector3(x, y, z)
        let trunk = SCNCylinder(radius: CGFloat(0.22 * s), height: CGFloat(2.4 * s))
        trunk.materials = [material(0.36, 0.25, 0.16)]
        let t = SCNNode(geometry: trunk)
        t.position.y = CGFloat(1.2 * s)
        node.addChildNode(t)
        let crown = SCNCone(topRadius: 0, bottomRadius: CGFloat(1.6 * s), height: CGFloat(4.2 * s))
        crown.materials = [material(0.12, 0.33, 0.15)]
        let c = SCNNode(geometry: crown)
        c.position.y = CGFloat(4.2 * s)
        node.addChildNode(c)
        // Столкновение — ствол. Тело на самом дереве: при сильном ударе игра делает его подвижным, и ёлка падает.
        node.name = "дерево"
        node.physicsBody = treeBody(scale: s, dynamic: false)
        return node
    }

    /// Случайные препятствия для квадрата мира: ёлки, камни, иногда куча коробок или трамплин с пирамидой.
    static func chunkProps(x0: Float, z0: Float, size: Float, seed k: World.Key) -> SCNNode {
        let root = SCNNode()
        root.name = "препятствия"
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(k.i &* 73856093 ^ k.j &* 19349663)) &+ 7)
        func rand() -> (Float, Float) {
            (x0 + Float.random(in: 4...(size - 4), using: &rng), z0 + Float.random(in: 4...(size - 4), using: &rng))
        }
        // Где-то лес, где-то поле.
        let density = Float.random(in: 0.2...1.4, using: &rng)
        for _ in 0..<Int(22 * density) {
            let (x, z) = rand()
            root.addChildNode(tree(at: x, z, scale: Float.random(in: 0.8...1.5, using: &rng)))
        }
        for _ in 0..<Int.random(in: 2...7, using: &rng) {
            let (x, z) = rand()
            root.addChildNode(rock(at: x, z, size: Float.random(in: 0.6...2.2, using: &rng)))
        }
        if Float.random(in: 0...1, using: &rng) < 0.4 {
            let (x, z) = rand()
            root.addChildNode(heap(at: x, z, rng: &rng))
        }
        // Строения: хутор, водокачка или радиовышка — их можно расстрелять и взорвать.
        let roll = Float.random(in: 0...1, using: &rng)
        if roll < 0.45 {
            let (x, z) = rand()
            root.addChildNode(Targets.farm(at: x, z, rng: &rng))
        } else if roll < 0.65 {
            let (x, z) = rand()
            root.addChildNode(Targets.radioTower(at: x, z))
        } else if roll < 0.8 {
            let (x, z) = rand()
            root.addChildNode(Targets.waterTower(at: x, z))
        }
        // Трамплин с пирамидой по направлению прыжка.
        if Float.random(in: 0...1, using: &rng) < 0.3 {
            let x = x0 + size / 2 + Float.random(in: -30...30, using: &rng)
            let z = z0 + size / 2 + Float.random(in: -30...30, using: &rng)
            let yaw = Float.random(in: 0...(2 * .pi), using: &rng)
            root.addChildNode(smoothRamp(at: x, z, yaw: yaw, width: 7, length: 12, height: Float.random(in: 1.8...3.0, using: &rng)))
            let dx = -sin(yaw), dz = -cos(yaw)
            root.addChildNode(pyramid(at: x + dx * 26, z + dz * 26, base: Int.random(in: 3...5, using: &rng)))
        }
        return root
    }

    static func treeBody(scale s: Float, dynamic: Bool) -> SCNPhysicsBody {
        let shape = SCNPhysicsShape(shapes: [SCNPhysicsShape(geometry: SCNCylinder(radius: CGFloat(0.3 * s), height: CGFloat(5 * s)), options: nil)],
                                    transforms: [NSValue(scnMatrix4: SCNMatrix4MakeTranslation(0, CGFloat(2.5 * s), 0))])
        let body = SCNPhysicsBody(type: dynamic ? .dynamic : .static, shape: shape)
        body.categoryBitMask = PhysicsMask.obstacle
        if dynamic {
            body.mass = CGFloat(140 * s * s)
            body.centerOfMassOffset = SCNVector3(0, CGFloat(1.8 * s), 0)
            body.friction = 0.8
            body.angularDamping = 0.3
        }
        return body
    }

    static func rock(at x: Float, _ z: Float, size: Float) -> SCNNode {
        let g = SCNSphere(radius: CGFloat(size))
        g.segmentCount = 8
        g.materials = [material(0.48, 0.47, 0.45, rough: 0.95)]
        let node = SCNNode(geometry: g)
        node.name = "камень"
        node.scale = SCNVector3(1.3, 0.6, 1.0)
        node.position = SCNVector3(x, Terrain.height(x, z) + size * 0.15, z)
        node.eulerAngles.y = CGFloat(x * 0.37)
        let body = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(node: node, options: nil))
        body.categoryBitMask = PhysicsMask.obstacle
        node.physicsBody = body
        return node
    }

    static func crate(at x: Float, _ z: Float, lift: Float, size: Float) -> SCNNode {
        let g = SCNBox(width: CGFloat(size), height: CGFloat(size), length: CGFloat(size), chamferRadius: 0.03)
        g.materials = [material(0.72, 0.52, 0.28)]
        let node = SCNNode(geometry: g)
        node.name = "ящик"
        node.position = SCNVector3(x, Terrain.height(x, z) + size / 2 + lift + 0.02, z)
        let body = SCNPhysicsBody(type: .dynamic, shape: nil)
        body.mass = CGFloat(35 * size * size * size)
        body.friction = 0.7
        body.categoryBitMask = PhysicsMask.obstacle
        node.physicsBody = body
        return node
    }

    static func barrel(at x: Float, _ z: Float) -> SCNNode {
        let g = SCNCylinder(radius: 0.32, height: 0.95)
        g.materials = [material(0.78, 0.18, 0.12, rough: 0.5)]
        let node = SCNNode(geometry: g)
        node.name = "бочка"
        node.position = SCNVector3(x, Terrain.height(x, z) + 0.5, z)
        let body = SCNPhysicsBody(type: .dynamic, shape: nil)
        body.mass = 25
        body.categoryBitMask = PhysicsMask.obstacle
        node.physicsBody = body
        return node
    }

    /// Наклонная плита вдоль направления yaw (0 — вдоль оси Z); заезд с +Z-конца, он у земли.
    static func ramp(at x: Float, _ z: Float, yaw: Float) -> SCNNode {
        let holder = SCNNode()
        holder.position = SCNVector3(x, Terrain.height(x, z), z)
        holder.eulerAngles.y = CGFloat(yaw)
        let g = SCNBox(width: 4, height: 0.4, length: 7, chamferRadius: 0.05)
        g.materials = [material(0.55, 0.50, 0.42)]
        let node = SCNNode(geometry: g)
        node.name = "трамплин"
        node.position = SCNVector3(0, 0.75, 0)
        node.eulerAngles.x = 0.26
        let body = SCNPhysicsBody(type: .static, shape: nil)
        body.categoryBitMask = PhysicsMask.obstacle
        node.physicsBody = body
        holder.addChildNode(node)
        return holder
    }

    /// Плавный трамплин: заезд снизу почти без ступеньки, к краю круче (профиль y = H·t^1.8).
    /// Едем по −Z (въезд с +Z), yaw поворачивает направление.
    static func smoothRamp(at x: Float, _ z: Float, yaw: Float, width w: Float, length l: Float, height hgt: Float) -> SCNNode {
        let n = 22
        func prof(_ t: Float) -> Float { -0.25 + (hgt + 0.25) * pow(t, 1.8) } // начинается чуть под землёй
        var verts: [Float] = [], norms: [Float] = []
        func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            let nn = simd_normalize(simd_cross(b - a, c - a))
            for v in [a, b, c] { verts += [v.x, v.y, v.z]; norms += [nn.x, nn.y, nn.z] }
        }
        let hw = w / 2
        for i in 0..<n {
            let t0 = Float(i) / Float(n), t1 = Float(i + 1) / Float(n)
            let z0 = l / 2 - t0 * l, z1 = l / 2 - t1 * l
            let y0 = prof(t0), y1 = prof(t1)
            // Верх.
            let a = SIMD3(-hw, y0, z0), b = SIMD3(hw, y0, z0), c = SIMD3(-hw, y1, z1), d = SIMD3(hw, y1, z1)
            tri(a, b, c); tri(b, d, c)
            // Боковины до низа.
            let bot: Float = -0.3
            tri(SIMD3(-hw, bot, z0), a, SIMD3(-hw, bot, z1)); tri(a, c, SIMD3(-hw, bot, z1))
            tri(b, SIMD3(hw, bot, z0), SIMD3(hw, bot, z1)); tri(d, b, SIMD3(hw, bot, z1))
        }
        // Задняя стенка (обрыв за краем).
        let ze = -l / 2, ye = prof(1)
        tri(SIMD3(-hw, -0.3, ze), SIMD3(-hw, ye, ze), SIMD3(hw, ye, ze))
        tri(SIMD3(-hw, -0.3, ze), SIMD3(hw, ye, ze), SIMD3(hw, -0.3, ze))
        func src(_ a: [Float], _ sem: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: a.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: sem, vectorCount: a.count / 3,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        }
        let count = verts.count / 3
        let el = SCNGeometryElement(indices: (0..<UInt32(count)).map { $0 }, primitiveType: .triangles)
        let geo = SCNGeometry(sources: [src(verts, .vertex), src(norms, .normal)], elements: [el])
        geo.materials = [material(0.62, 0.47, 0.3)]
        let node = SCNNode(geometry: geo)
        node.name = "трамплин"
        node.position = SCNVector3(x, Terrain.height(x, z), z)
        node.eulerAngles.y = CGFloat(yaw)
        let body = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(geometry: geo, options: [.type: SCNPhysicsShape.ShapeType.concavePolyhedron]))
        body.categoryBitMask = PhysicsMask.obstacle
        body.friction = 0.9
        node.physicsBody = body
        // Полосы-доски поверх, чтобы было видно изгиб.
        for i in stride(from: 2, to: n, by: 3) {
            let t = Float(i) / Float(n)
            let plank = SCNBox(width: CGFloat(w) + 0.02, height: 0.03, length: 0.12, chamferRadius: 0)
            plank.materials = [material(0.4, 0.28, 0.17)]
            let pn = SCNNode(geometry: plank)
            pn.position = SCNVector3(0, CGFloat(prof(t)) + 0.012, CGFloat(l / 2 - t * l))
            let slope = (hgt + 0.25) * 1.8 * pow(max(t, 0.001), 0.8) / l
            pn.eulerAngles.x = CGFloat(atan(slope))
            node.addChildNode(pn)
        }
        return node
    }

    /// Пирамида из ящиков: base×base внизу, к верху по одному меньше.
    static func pyramid(at x: Float, _ z: Float, base: Int) -> SCNNode {
        let node = SCNNode()
        node.name = "пирамида"
        let size: Float = 1.0, gap: Float = 1.01
        let ground = Terrain.height(x, z)
        for layer in 0..<base {
            let k = base - layer
            let offset = -Float(k - 1) * gap / 2
            for i in 0..<k {
                for j in 0..<k {
                    let c = crate(at: 0, 0, lift: 0, size: size)
                    c.position = SCNVector3(x + offset + Float(i) * gap, ground + size / 2 + Float(layer) * size + 0.005, z + offset + Float(j) * gap)
                    node.addChildNode(c)
                }
            }
        }
        return node
    }

    /// Случайная куча: несколько ящиков внизу, пара сверху, иногда бочка.
    static func heap(at x: Float, _ z: Float, rng: inout SeededRNG) -> SCNNode {
        let node = SCNNode()
        node.name = "куча"
        let ground = Terrain.height(x, z)
        let w = Int.random(in: 2...3, using: &rng)
        for i in 0..<w {
            for j in 0..<2 {
                let c = crate(at: 0, 0, lift: 0, size: 1)
                c.position = SCNVector3(x + Float(i) * 1.02, ground + 0.505, z + Float(j) * 1.02)
                node.addChildNode(c)
            }
        }
        for i in 0..<(w - 1) {
            let c = crate(at: 0, 0, lift: 0, size: 1)
            c.position = SCNVector3(x + 0.51 + Float(i) * 1.02, ground + 1.51, z + 0.51)
            node.addChildNode(c)
        }
        if Bool.random(using: &rng) { node.addChildNode(barrel(at: x - 1.3, z)) }
        return node
    }
}

/// Детерминированный генератор, чтобы полигон каждый раз был одинаковым.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
