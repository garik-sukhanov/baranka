import SceneKit

/// Мод «Оружие»: ракетница (правый лепесток) и пулемёт (левый лепесток).
/// Ракета летит и взрывается при попадании — разбрасывает ящики и бочки, валит ёлки, толкает машину рядом.
/// Пулемёт бьёт мгновенно (луч) с трассером: ящики отлетают, ёлка падает после нескольких попаданий.
/// Всё работает в потоке рендера SceneKit.
final class Armory {
    /// Куда сейчас смотрит ствол. Задаёт игра каждый кадр (поток рендера).
    struct Aim {
        /// Точка попадания по линии ствола — в ней рисуется перекрестие.
        var point: SIMD3<Float>
        /// Направление ствола.
        var direction: SIMD3<Float>
        /// Цель рядом с линией прицела (точка прицеливания) — для лёгкой подстройки ракеты.
        var lock: SIMD3<Float>?
    }

    private let scene: SCNScene
    private let audio: DriveAudio
    /// Ёлку повалить: узел, направление, сила (скорость), сбила ли машина.
    var onFellTree: ((SCNNode, SIMD3<Float>, Float) -> Void)?
    /// Взрыв: место и сила — игра толкает машину, если та рядом.
    var onBlast: ((SIMD3<Float>, Float) -> Void)?
    /// Взрыв для целей (боты, строения): место и сила.
    var onExplode: ((SIMD3<Float>, Float) -> Void)?
    /// Пуля попала в узел: цели забирают попадание себе (вернули true) — дальше не обрабатываем.
    var onBulletHit: ((SCNNode, SIMD3<Float>, SIMD3<Float>) -> Bool)?
    var log: ((String) -> Void)?
    /// Прицел этого кадра.
    var aim: Aim?

    private struct Rocket {
        let node: SCNNode
        var vel: SIMD3<Float>
        var life: Float
        /// Точка захваченной цели: ракета мягко доворачивается на неё первые доли секунды.
        var lock: SIMD3<Float>?
    }
    private var rockets: [Rocket] = []
    private var rocketCooldown: Double = 0
    private var gunCooldown: Double = 0
    private var gunSide = 0
    private var tube = 0
    private var treeHits: [ObjectIdentifier: Int] = [:]
    private(set) var shotsFired = 0
    private(set) var explosions = 0

    init(scene: SCNScene, audio: DriveAudio) {
        self.scene = scene
        self.audio = audio
    }

    func reset() {
        for r in rockets { r.node.removeFromParentNode() }
        rockets.removeAll()
        treeHits.removeAll()
    }

    func update(dt: Double, car: Vehicle, carVel: SIMD3<Float>, rocketHeld: Bool, gunHeld: Bool) {
        let p = car.chassis.presentation
        let fwd = p.simdWorldFront
        rocketCooldown -= dt
        gunCooldown -= dt

        if rocketHeld && rocketCooldown <= 0 {
            rocketCooldown = 0.55
            launchRocket(from: p, car: car, fwd: fwd, carVel: carVel)
        }
        if gunHeld {
            car.gunBarrels.eulerAngles.z += CGFloat(dt * 40)
            if gunCooldown <= 0 {
                gunCooldown = 1.0 / 12
                fireGun(from: p, car: car, fwd: fwd)
            }
        }
        flyRockets(dt: Float(dt))
    }

    // MARK: - Ракеты

    private func launchRocket(from p: SCNNode, car: Vehicle, fwd: SIMD3<Float>, carVel: SIMD3<Float>) {
        let offsets: [(CGFloat, CGFloat)] = [(-0.1, -0.08), (0.1, -0.08), (-0.1, 0.08), (0.1, 0.08)]
        let o = offsets[tube % offsets.count]
        let muzzles = car.rocketMuzzles
        let m = muzzles[tube % muzzles.count]
        tube += 1
        let start = p.simdConvertPosition(SIMD3(Float(m.x + o.0), Float(m.y + o.1), Float(m.z)), to: nil)
        // Ракета идёт по линии ствола — туда же, куда смотрит перекрестие.
        var dir = aim?.direction ?? fwd
        // Захват: если цель рядом с прицелом — небольшой доворот на неё (не самонаведение).
        var lock = aim?.lock
        if let target = lock {
            let to = simd_normalize(target - start)
            if simd_dot(dir, to) > 0.6 {
                dir = simd_normalize(dir * 0.85 + to * 0.15)
            } else {
                lock = nil // цель далеко от направления — не трогаем
            }
        }
        let node = Self.makeRocket()
        node.simdPosition = start
        node.simdLook(at: start + dir, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(node)
        rockets.append(Rocket(node: node, vel: carVel + dir * 58 + SIMD3(0, 0.6, 0), life: 0, lock: lock))
        audio.rocket()
        shotsFired += 1
    }

    private func flyRockets(dt: Float) {
        var alive: [Rocket] = []
        for var r in rockets {
            r.life += dt
            r.vel.y -= 2.5 * dt // ракета чуть проседает
            let a = r.node.simdPosition
            // Мягкая подстройка на захваченную цель: первые ~0.9 с и не больше ~15° за весь полёт.
            if let lock = r.lock, r.life < 0.9 {
                let to = lock - a
                let d = simd_length(to)
                if d > 1 {
                    let cur = simd_normalize(r.vel)
                    let want = to / d
                    let angle = acos(max(-1, min(1, simd_dot(cur, want))))
                    let step = min(angle, dt * 0.3)
                    let axis = simd_cross(cur, want)
                    if step > 1e-4, simd_length(axis) > 1e-4 {
                        r.vel = simd_quatf(angle: step, axis: simd_normalize(axis)).act(cur) * simd_length(r.vel)
                    }
                }
            }
            let b = a + r.vel * dt
            let hits = scene.physicsWorld.rayTestWithSegment(from: SCNVector3(a), to: SCNVector3(b), options: [
                .collisionBitMask: PhysicsMask.terrain | PhysicsMask.obstacle,
                .searchMode: SCNPhysicsWorld.TestSearchMode.closest,
            ])
            if let h = hits.first {
                detonate(at: SIMD3(Float(h.worldCoordinates.x), Float(h.worldCoordinates.y), Float(h.worldCoordinates.z)) - simd_normalize(r.vel) * 0.3)
                r.node.removeFromParentNode()
                continue
            }
            if r.life > 6 {
                detonate(at: b)
                r.node.removeFromParentNode()
                continue
            }
            r.node.simdPosition = b
            r.node.simdLook(at: b + r.vel, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
            alive.append(r)
        }
        rockets = alive
    }

    /// Взрыв: ракета, взорванная машина или цистерна (strength > 1 — сильнее и шире).
    func detonate(at c: SIMD3<Float>, strength: Float = 1) {
        explosions += 1
        let fx = Self.makeExplosion()
        fx.simdPosition = c
        fx.scale = SCNVector3(CGFloat(strength), CGFloat(strength), CGFloat(strength))
        scene.rootNode.addChildNode(fx)
        fx.runAction(.sequence([.wait(duration: 3), .removeFromParentNode()]))
        audio.boom(Double(min(1, strength)))
        log?(String(format: "ВЗРЫВ (%.0f, %.0f, %.0f) сила %.1f", c.x, c.y, c.z, strength))
        onExplode?(c, strength)

        // Взрывная волна: подвижное разлетается, ёлки рядом падают.
        let radius: Float = 9 * strength
        let nodes = scene.rootNode.childNodes { n, _ in
            guard let b = n.physicsBody, b.categoryBitMask == PhysicsMask.obstacle else { return false }
            return simd_distance(n.presentation.simdWorldPosition, c) < radius + 3
        }
        for n in nodes {
            guard let b = n.physicsBody else { continue }
            let pos = n.presentation.simdWorldPosition
            var away = pos - c
            let d = simd_length(away)
            away = d > 0.01 ? away / d : SIMD3(0, 1, 0)
            if b.type == .dynamic {
                let k = max(0, 1 - d / radius)
                let impulse = simd_normalize(away + SIMD3(0, 0.8, 0)) * Float(b.mass) * 16 * k
                b.applyForce(SCNVector3(impulse), asImpulse: true)
                b.applyTorque(SCNVector4(1, 0.3, 0.2, CGFloat(Float(b.mass) * 2 * k)), asImpulse: true)
            } else if n.name == "дерево", d < 7 * strength {
                onFellTree?(n, simd_normalize(SIMD3(away.x, 0, away.z) + SIMD3(0.001, 0, 0)), 14)
            }
        }
        onBlast?(c, strength)
    }

    // MARK: - Пулемёт

    private func fireGun(from p: SCNNode, car: Vehicle, fwd: SIMD3<Float>) {
        shotsFired += 1
        let muzzles = car.gunMuzzles
        let m = muzzles[gunSide % muzzles.count]
        gunSide += 1
        let start = p.simdConvertPosition(SIMD3(Float(m.x), Float(m.y), Float(m.z)), to: nil)
        // Бьём в точку под перекрестием. Ствол на крыше, а не в глазах камеры —
        // без этого трассер уходил выше прицела (и вообще выше горизонта).
        var dir: SIMD3<Float>
        if let aim {
            let to = aim.point - start
            dir = simd_length(to) > 0.5 ? simd_normalize(to) : simd_normalize(aim.direction)
        } else {
            dir = simd_normalize(fwd)
        }
        // Лёгкий равномерный разброс, без перекоса вверх.
        let spread = SIMD3<Float>(Float.random(in: -0.01...0.01), Float.random(in: -0.01...0.01), Float.random(in: -0.01...0.01))
        dir = simd_normalize(dir + spread)
        if ProcessInfo.processInfo.environment["BARANKA_DEBUG_WEAPONS"] != nil, shotsFired % 6 == 0 {
            log?(String(format: "ПУЛЕМЁТ: вверх %+.2f, дальность %.0f м", dir.y, simd_distance(start, start + dir * 260)))
        }
        let end = start + dir * 260
        let hits = scene.physicsWorld.rayTestWithSegment(from: SCNVector3(start), to: SCNVector3(end), options: [
            .collisionBitMask: PhysicsMask.terrain | PhysicsMask.obstacle,
            .searchMode: SCNPhysicsWorld.TestSearchMode.closest,
        ])
        audio.gun()
        let hitPoint: SIMD3<Float>
        if let h = hits.first {
            hitPoint = SIMD3(Float(h.worldCoordinates.x), Float(h.worldCoordinates.y), Float(h.worldCoordinates.z))
            if ProcessInfo.processInfo.environment["BARANKA_DEBUG_WEAPONS"] != nil {
                log?(String(format: "ПОПАДАНИЕ: %@ в %.0f м", h.node.name ?? "?", simd_distance(start, hitPoint)))
            }
            let n = h.node
            if onBulletHit?(n, hitPoint, dir) == true {
                // попадание забрали цели
            } else if let b = n.physicsBody, b.type == .dynamic {
                b.applyForce(SCNVector3(dir * Float(b.mass) * 1.6), at: h.localCoordinates, asImpulse: true)
            } else if n.name == "дерево" {
                let id = ObjectIdentifier(n)
                treeHits[id, default: 0] += 1
                if treeHits[id]! >= 6 {
                    treeHits[id] = nil
                    onFellTree?(n, simd_normalize(SIMD3(dir.x, 0, dir.z) + SIMD3(0.001, 0, 0)), 6)
                }
            }
            let sp = Self.makeSparks(dirt: n.physicsBody?.categoryBitMask == PhysicsMask.terrain)
            sp.simdPosition = hitPoint
            scene.rootNode.addChildNode(sp)
            sp.runAction(.sequence([.wait(duration: 0.8), .removeFromParentNode()]))
        } else {
            hitPoint = end
        }
        // Трассер: светящаяся чёрточка летит от ствола к точке попадания.
        let tracer = Self.makeTracer()
        tracer.simdPosition = start
        tracer.simdLook(at: hitPoint, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(tracer)
        let dist = simd_distance(start, hitPoint)
        tracer.runAction(.sequence([.move(to: SCNVector3(hitPoint), duration: Double(dist / 450)), .removeFromParentNode()]))
        // Вспышка у ствола.
        let flash = Self.makeMuzzleFlash()
        flash.simdPosition = start
        scene.rootNode.addChildNode(flash)
        flash.runAction(.sequence([.wait(duration: 0.05), .removeFromParentNode()]))
    }

    // MARK: - Модели и эффекты

    /// Мягкое круглое пятно для частиц — иначе дым и огонь рисуются квадратами.
    static let softDot: NSImage = {
        let size = 64
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(red: 1, green: 1, blue: 1, alpha: 1), CGColor(red: 1, green: 1, blue: 1, alpha: 0.55),
                      CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray
        let g = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 0.45, 1])!
        let c = CGPoint(x: size / 2, y: size / 2)
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: CGFloat(size / 2), options: [])
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: size, height: size))
    }()

    private static func glow(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        m.emission.contents = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        return m
    }

    private static func makeRocket() -> SCNNode {
        let n = SCNNode()
        let body = SCNCylinder(radius: 0.065, height: 0.55)
        body.materials = [Vehicle.mat(0.9, 0.9, 0.88, rough: 0.4, metal: 0.3)]
        let bn = SCNNode(geometry: body)
        bn.eulerAngles.x = .pi / 2
        n.addChildNode(bn)
        let tip = SCNCone(topRadius: 0, bottomRadius: 0.065, height: 0.16)
        tip.materials = [Vehicle.mat(0.85, 0.15, 0.1)]
        let tn = SCNNode(geometry: tip)
        tn.eulerAngles.x = -.pi / 2
        tn.position.z = -0.35
        n.addChildNode(tn)
        // Пламя и дымный след.
        let flame = SCNParticleSystem()
        flame.particleImage = softDot
        flame.birthRate = 300
        flame.particleLifeSpan = 0.12
        flame.particleSize = 0.18
        flame.particleColor = NSColor(calibratedRed: 1, green: 0.6, blue: 0.2, alpha: 1)
        flame.blendMode = .additive
        flame.emittingDirection = SCNVector3(0, 0, 1)
        flame.spreadingAngle = 10
        flame.particleVelocity = 6
        flame.isAffectedByGravity = false
        let smoke = SCNParticleSystem()
        smoke.particleImage = softDot
        smoke.birthRate = 90
        smoke.particleLifeSpan = 1.4
        smoke.particleSize = 0.35
        smoke.particleSizeVariation = 0.2
        smoke.particleColor = NSColor(white: 0.85, alpha: 0.5)
        smoke.blendMode = .alpha
        smoke.particleVelocity = 0.5
        smoke.spreadingAngle = 40
        smoke.isAffectedByGravity = false
        let e = SCNNode()
        e.position.z = 0.32
        e.addParticleSystem(flame)
        e.addParticleSystem(smoke)
        n.addChildNode(e)
        let light = SCNLight()
        light.type = .omni
        light.color = NSColor(calibratedRed: 1, green: 0.6, blue: 0.25, alpha: 1)
        light.intensity = 700
        light.attenuationEndDistance = 10
        e.light = light
        return n
    }

    static func makeExplosion() -> SCNNode {
        let n = SCNNode()
        let fire = SCNParticleSystem()
        fire.particleImage = softDot
        fire.birthRate = 2500
        fire.emissionDuration = 0.12
        fire.loops = false
        fire.particleLifeSpan = 0.7
        fire.particleLifeSpanVariation = 0.3
        fire.particleSize = 0.9
        fire.particleSizeVariation = 0.5
        fire.particleColor = NSColor(calibratedRed: 1, green: 0.55, blue: 0.12, alpha: 1)
        fire.particleColorVariation = SCNVector4(0.05, 0.25, 0.1, 0)
        fire.blendMode = .additive
        fire.particleVelocity = 9
        fire.particleVelocityVariation = 5
        fire.spreadingAngle = 180
        fire.isAffectedByGravity = false
        let smoke = SCNParticleSystem()
        smoke.particleImage = softDot
        smoke.birthRate = 400
        smoke.emissionDuration = 0.3
        smoke.loops = false
        smoke.particleLifeSpan = 2.4
        smoke.particleSize = 1.5
        smoke.particleSizeVariation = 0.7
        smoke.particleColor = NSColor(white: 0.25, alpha: 0.6)
        smoke.blendMode = .alpha
        smoke.particleVelocity = 4
        smoke.spreadingAngle = 120
        smoke.emittingDirection = SCNVector3(0, 1, 0)
        smoke.isAffectedByGravity = false
        let debris = SCNParticleSystem()
        debris.birthRate = 600
        debris.emissionDuration = 0.08
        debris.loops = false
        debris.particleLifeSpan = 1.6
        debris.particleSize = 0.12
        debris.particleColor = NSColor(calibratedRed: 0.3, green: 0.24, blue: 0.16, alpha: 1)
        debris.particleVelocity = 12
        debris.particleVelocityVariation = 6
        debris.spreadingAngle = 70
        debris.emittingDirection = SCNVector3(0, 1, 0)
        debris.acceleration = SCNVector3(0, -9.8, 0)
        debris.isLightingEnabled = true
        n.addParticleSystem(fire)
        n.addParticleSystem(smoke)
        n.addParticleSystem(debris)
        let light = SCNLight()
        light.type = .omni
        light.color = NSColor(calibratedRed: 1, green: 0.6, blue: 0.25, alpha: 1)
        light.intensity = 6000
        light.attenuationEndDistance = 30
        let ln = SCNNode()
        ln.light = light
        ln.position.y = 1
        n.addChildNode(ln)
        ln.runAction(.customAction(duration: 0.5) { node, t in node.light?.intensity = 6000 * (1 - t / 0.5) })
        return n
    }

    private static func makeSparks(dirt: Bool) -> SCNNode {
        let ps = SCNParticleSystem()
        ps.birthRate = 900
        ps.emissionDuration = 0.03
        ps.loops = false
        ps.particleLifeSpan = dirt ? 0.5 : 0.25
        ps.particleSize = dirt ? 0.1 : 0.05
        ps.particleColor = dirt ? NSColor(calibratedRed: 0.4, green: 0.32, blue: 0.2, alpha: 1)
                                : NSColor(calibratedRed: 1, green: 0.8, blue: 0.4, alpha: 1)
        ps.blendMode = dirt ? .alpha : .additive
        ps.particleVelocity = dirt ? 3 : 6
        ps.spreadingAngle = 80
        ps.emittingDirection = SCNVector3(0, 1, 0)
        ps.acceleration = SCNVector3(0, -9.8, 0)
        let n = SCNNode()
        n.addParticleSystem(ps)
        return n
    }

    private static func makeTracer() -> SCNNode {
        let g = SCNBox(width: 0.04, height: 0.04, length: 2.2, chamferRadius: 0.02)
        g.materials = [glow(1, 0.85, 0.3)]
        let inner = SCNNode(geometry: g)
        inner.position.z = -1.1
        let n = SCNNode()
        n.addChildNode(inner)
        return n
    }

    private static func makeMuzzleFlash() -> SCNNode {
        let g = SCNSphere(radius: 0.14)
        g.materials = [glow(1, 0.75, 0.3)]
        let n = SCNNode(geometry: g)
        n.scale = SCNVector3(1, 1, 1.8)
        return n
    }
}
