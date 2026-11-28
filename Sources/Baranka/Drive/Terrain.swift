import SceneKit

/// Холмистый полигон: квадрат size×size метров с центром в начале координат.
/// Высота — сумма синусов (без шума, чтобы холмы были плавными и ездибельными),
/// вокруг старта ровная площадка, по кругу R = 110 м идёт грунтовка.
enum Terrain {
    static let step: Float = 2.5
    static let trackRadius: Float = 170
    /// Стартовая зона (±homeHalf): парк, кольцо, грязь — расставлены вручную. Дальше мир строится на лету кусками.
    static let homeHalf: Float = 400
    static let playHalf: Float = homeHalf - 10

    static func height(_ x: Float, _ z: Float) -> Float {
        var h: Float = 0
        h += 7.0 * sin(x * 0.018 + 0.6) * cos(z * 0.015 - 0.3)
        h += 3.2 * sin(x * 0.041 + 1.7) * sin(z * 0.037 + 0.4)
        h += 1.1 * sin(x * 0.11 + 2.3) * cos(z * 0.093 + 1.1)
        h += 0.35 * sin(x * 0.29) * cos(z * 0.31 + 0.7) // мелкие кочки
        // Ровная площадка у старта.
        let d = sqrt(x * x + z * z)
        let flat = smoothstep(18, 38, d)
        h = h * flat + baseHeight * (1 - flat)
        // Грунтовка сглаживает холмы под собой.
        let t = trackFactor(x, z)
        if t > 0 {
            let smooth = 7.0 * sin(x * 0.018 + 0.6) * cos(z * 0.015 - 0.3) * flat + baseHeight * (1 - flat)
            h = h * (1 - t * 0.8) + smooth * t * 0.8
        }
        // Парк прыжков — ровная площадка.
        let park = parkFactor(x, z)
        if park > 0 { h = h * (1 - park) + baseHeight * park }
        // Грязевые ямы — пологая чаша на полметра ниже окрестностей.
        let m = mudFactor(x, z)
        if m > 0 {
            let low = 7.0 * sin(x * 0.018 + 0.6) * cos(z * 0.015 - 0.3) * flat + baseHeight * (1 - flat)
            h = h * (1 - m) + (low - 0.6) * m
        }
        // Вдали от старта холмы становятся крупнее — разнообразнее для полётов.
        let far = smoothstep(450, 900, max(abs(x), abs(z)))
        if far > 0 { h += far * 14 * sin(x * 0.007 + 1.3) * cos(z * 0.0062 + 0.4) }
        return h
    }

    static let baseHeight: Float = 0

    /// Грязевые ямы: центр (x, z) и радиус. Одна рядом со стартом (слева-сзади), одна у дороги, одна в поле.
    static let mudPits: [(Float, Float, Float)] = [(-62, 20, 22), (150, -95, 20), (-140, -170, 26)]

    /// 1 — грязь, 0 — нет.
    static func mudFactor(_ x: Float, _ z: Float) -> Float {
        var m: Float = 0
        for (cx, cz, r) in mudPits {
            let d = sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz))
            // Край ямы неровный — «клякса», а не круг.
            let wobble = 1 + 0.12 * sin(atan2(z - cz, x - cx) * 5 + cx)
            m = max(m, 1 - smoothstep(r * 0.65 * wobble, r * wobble, d))
        }
        return m
    }

    /// Парк прыжков справа от старта: центр и полуразмеры ровной площадки.
    static let park = (x: Float(60), z: Float(-45), halfX: Float(20), halfZ: Float(75))

    /// 1 — внутри ровной площадки парка, плавно до 0 на краях (12 м).
    static func parkFactor(_ x: Float, _ z: Float) -> Float {
        let fx = 1 - smoothstep(park.halfX, park.halfX + 12, abs(x - park.x))
        let fz = 1 - smoothstep(park.halfZ, park.halfZ + 12, abs(z - park.z))
        return fx * fz
    }

    enum Surface { case grass, road, mud }

    /// Покрытие под точкой и доли грязи/дороги.
    static func surface(_ x: Float, _ z: Float) -> (kind: Surface, mud: Float, road: Float) {
        let m = mudFactor(x, z), r = trackFactor(x, z)
        let kind: Surface = m > 0.4 ? .mud : r > 0.4 ? .road : .grass
        return (kind, m, r)
    }

    /// 1 — середина грунтовки, 0 — трава.
    static func trackFactor(_ x: Float, _ z: Float) -> Float {
        let a = atan2(z, x)
        let r = trackRadius + 30 * sin(a * 3 + 0.5) // дорога петляет
        let d = abs(sqrt(x * x + z * z) - r)
        return 1 - smoothstep(3.5, 6.5, d)
    }

    static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// Квадрат мира с левым-верхним углом (x0, z0): сетка `cells`×`cells` с шагом `step`, с физикой.
    static func makeChunk(x0: Float, z0: Float, cells: Int) -> SCNNode {
        let n = cells + 1
        // Только Float: SCNVector3 на Mac — это Double, и физика такой рельеф читает неверно (ящики проваливаются).
        var positions = [Float](), normals = [Float](), colors = [SIMD4<Float>]()
        positions.reserveCapacity(n * n * 3); normals.reserveCapacity(n * n * 3); colors.reserveCapacity(n * n)
        for j in 0..<n {
            for i in 0..<n {
                let x = x0 + Float(i) * step, z = z0 + Float(j) * step
                let y = height(x, z)
                positions += [x, y, z]
                let e: Float = 0.5
                let nx = height(x - e, z) - height(x + e, z)
                let nz = height(x, z - e) - height(x, z + e)
                let nv = simd_normalize(SIMD3<Float>(nx, 2 * e, nz))
                normals += [nv.x, nv.y, nv.z]
                colors.append(color(x: x, z: z, y: y, slope: 1 - nv.y))
            }
        }
        var indices = [UInt32]()
        indices.reserveCapacity((n - 1) * (n - 1) * 6)
        for j in 0..<(n - 1) {
            for i in 0..<(n - 1) {
                let a = UInt32(j * n + i), b = a + 1, c = a + UInt32(n), d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: colors.count,
                                            usesFloatComponents: true, componentsPerVector: 4,
                                            bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        func floats(_ a: [Float], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: a.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic,
                              vectorCount: a.count / 3, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        }
        let geo = SCNGeometry(sources: [floats(positions, .vertex), floats(normals, .normal), colorSource],
                              elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geo.materials = [groundMaterial]
        let node = SCNNode(geometry: geo)
        node.name = "земля"
        let body = SCNPhysicsBody(type: .static,
                                  shape: SCNPhysicsShape(geometry: geo, options: [.type: SCNPhysicsShape.ShapeType.concavePolyhedron]))
        body.friction = 0.9
        body.categoryBitMask = PhysicsMask.terrain
        node.physicsBody = body
        return node
    }

    static let groundMaterial: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor.white
        m.roughness.contents = 0.95
        m.metalness.contents = 0.0
        return m
    }()

    static func color(x: Float, z: Float, y: Float, slope: Float) -> SIMD4<Float> {
        // Трава светлее на вершинах, темнее в низинах; склоны — земля; дорога — грунт.
        let k = min(1, max(0, (y + 8) / 18))
        let ripple = 0.04 * sin(x * 0.7) * cos(z * 0.6)
        var c = SIMD3<Float>(0.22 + 0.10 * k + ripple, 0.42 + 0.12 * k + ripple, 0.16 + 0.04 * k)
        let dirt = SIMD3<Float>(0.45, 0.36, 0.25)
        c = mix(c, dirt, t: min(1, max(0, (slope - 0.12) * 4)))
        let road = SIMD3<Float>(0.42, 0.33, 0.22) + ripple
        c = mix(c, road, t: trackFactor(x, z))
        // Грязь: тёмная, мокрая, с разводами.
        let mud = mudFactor(x, z)
        if mud > 0 {
            let streak = 0.03 * sin(x * 1.3 + z * 0.7) + 0.02 * cos(z * 2.1)
            c = mix(c, SIMD3<Float>(0.20 + streak, 0.14 + streak, 0.08), t: min(1, mud * 1.3))
        }
        // Высоко на дальних холмах — каменистые макушки.
        c = mix(c, SIMD3<Float>(0.45, 0.44, 0.42), t: smoothstep(12, 20, y))
        // Стартовая площадка.
        let d = sqrt(x * x + z * z)
        c = mix(c, SIMD3<Float>(0.30, 0.30, 0.29), t: 1 - smoothstep(14, 16, d))
        return SIMD4<Float>(c.x, c.y, c.z, 1)
    }

    private static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, t: Float) -> SIMD3<Float> { a + (b - a) * t }
}

/// Категории столкновений. Биты 1 и 2 у SceneKit заняты («по умолчанию» и «неподвижные»):
/// неподвижные тела не сталкиваются с категорией 2, поэтому свои категории — выше.
enum PhysicsMask {
    static let car = 1 << 3
    static let obstacle = 1 << 4
    static let terrain = 1 << 5
}
