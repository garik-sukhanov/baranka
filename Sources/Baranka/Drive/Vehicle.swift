import SceneKit

/// Какие машины есть на полигоне.
enum VehicleKind: String, CaseIterable, Identifiable {
    case jeep, truck, car, jet
    var id: String { rawValue }
    var title: String {
        switch self {
        case .jeep: "Джип"
        case .truck: "Грузовичок"
        case .car: "Легковушка"
        case .jet: "Истребитель"
        }
    }
    var subtitle: String {
        switch self {
        case .jeep: "Полный привод, высокая подвеска, открытый верх"
        case .truck: "Тяжёлый и мощный, с кузовом, неповоротливый"
        case .car: "Низкая и быстрая, цепкая на дороге, вязнет в грязи"
        case .jet: "Крылья и оружие всегда с собой: разгон, отрыв и крен одним движением руля"
        }
    }
    var icon: String {
        switch self {
        case .jeep: "suv.side.fill"
        case .truck: "box.truck.fill"
        case .car: "car.fill"
        case .jet: "airplane"
        }
    }
    /// Крылья, турбина и оружие включены всегда, без модов.
    var alwaysArmed: Bool { self == .jet }
}

/// Размеры и характер машины.
struct VehicleSpec {
    var mass: CGFloat
    var engineForce: Double      // на одно колесо, полный привод
    var dragCoef: Double
    var track: CGFloat           // половина колеи (центр колеса от оси машины)
    var frontZ: CGFloat
    var rearZ: CGFloat
    var wheelRadius: CGFloat     // физический
    var tireWidth: CGFloat
    var mountY: CGFloat          // крепление подвески (координаты кузова)
    var restLength: CGFloat
    var stiffness: CGFloat
    var travelCm: CGFloat
    var grip: CGFloat
    var comY: CGFloat            // центр масс ниже середины кузова
    var maxSteer: Double         // рад, у передних колёс
    var showSuspension: Bool     // видимые мосты и пружины
    var springX: CGFloat
    var springTop: CGFloat
    var seat: SCNVector3         // таз водителя
    var steeringWheel: SCNVector3
    var hoodCam: SCNVector3
    var chaseDistance: Float
    var chaseHeight: Float
    var mudPenalty: Double       // насколько вязнет в грязи (0…1)
    var jetMount: SCNVector3     // турбина сзади
    var wingMount: SCNVector3    // шарнир правого крыла (левое — зеркально)
    var weaponMount: SCNVector3  // середина между ракетницей (справа) и пулемётом (слева) на крыше/дуге

    /// Нарисованное колесо чуть меньше физического — на склонах обод не «утопает».
    var visualRadius: CGFloat { wheelRadius - 0.02 }

    static func of(_ kind: VehicleKind) -> VehicleSpec {
        switch kind {
        case .jeep:
            return VehicleSpec(mass: 900, engineForce: 1700, dragCoef: 0.55, track: 1.04, frontZ: -1.3, rearZ: 1.3,
                               wheelRadius: 0.45, tireWidth: 0.46, mountY: 0.0, restLength: 0.3, stiffness: 34, travelCm: 26,
                               grip: 1.15, comY: -0.6, maxSteer: 0.7, showSuspension: true, springX: 0.71, springTop: 0.12,
                               seat: SCNVector3(-0.33, 0.47, 0.27), steeringWheel: SCNVector3(-0.33, 0.66, -0.2),
                               hoodCam: SCNVector3(0, 0.95, -1.4), chaseDistance: 9.1, chaseHeight: 0.37, mudPenalty: 0.3,
                               jetMount: SCNVector3(0, 0.95, 2.1), wingMount: SCNVector3(0.66, 0.32, -0.6),
                               weaponMount: SCNVector3(0, 1.42, 0.8))
        case .truck:
            return VehicleSpec(mass: 2200, engineForce: 3900, dragCoef: 0.85, track: 1.12, frontZ: -1.55, rearZ: 1.75,
                               wheelRadius: 0.52, tireWidth: 0.5, mountY: 0.05, restLength: 0.32, stiffness: 36, travelCm: 26,
                               grip: 1.1, comY: -0.55, maxSteer: 0.6, showSuspension: true, springX: 0.78, springTop: 0.22,
                               seat: SCNVector3(-0.36, 0.42, -1.05), steeringWheel: SCNVector3(-0.36, 0.66, -1.5),
                               hoodCam: SCNVector3(0, 1.55, -1.8), chaseDistance: 11.5, chaseHeight: 0.4, mudPenalty: 0.2,
                               jetMount: SCNVector3(0, 1.35, 2.4), wingMount: SCNVector3(1.1, 0.95, 0.0),
                               weaponMount: SCNVector3(0, 1.5, -1.05))
        case .car:
            return VehicleSpec(mass: 1100, engineForce: 2300, dragCoef: 0.38, track: 0.8, frontZ: -1.35, rearZ: 1.35,
                               wheelRadius: 0.36, tireWidth: 0.3, mountY: 0.0, restLength: 0.22, stiffness: 42, travelCm: 18,
                               grip: 1.35, comY: -0.35, maxSteer: 0.62, showSuspension: false, springX: 0.6, springTop: 0.0,
                               seat: SCNVector3(-0.36, 0.0, 0.15), steeringWheel: SCNVector3(-0.36, 0.28, -0.32),
                               hoodCam: SCNVector3(0, 0.75, -1.2), chaseDistance: 8.3, chaseHeight: 0.33, mudPenalty: 0.6,
                               jetMount: SCNVector3(0, 0.45, 2.25), wingMount: SCNVector3(0.86, 0.22, -0.3),
                               weaponMount: SCNVector3(0, 0.98, 0.25))
        case .jet:
            return VehicleSpec(mass: 1500, engineForce: 3400, dragCoef: 0.12, track: 0.95, frontZ: -2.0, rearZ: 1.9,
                               wheelRadius: 0.38, tireWidth: 0.3, mountY: 0.0, restLength: 0.24, stiffness: 44, travelCm: 16,
                               grip: 1.3, comY: -0.35, maxSteer: 0.5, showSuspension: false, springX: 0.7, springTop: 0.0,
                               seat: SCNVector3(-0.3, 0.3, -0.4), steeringWheel: SCNVector3(-0.3, 0.5, -0.7),
                               hoodCam: SCNVector3(0, 1.0, -2.3), chaseDistance: 13.5, chaseHeight: 0.4, mudPenalty: 0.8,
                               jetMount: SCNVector3(0, 0.5, 2.9), wingMount: SCNVector3(0.9, 0.2, 0.4),
                               weaponMount: SCNVector3(0, 0.74, -0.9))
        }
    }
}

/// Машина: корпус с физикой, четыре колеса на подвеске (SCNPhysicsVehicle = raycast-машина Bullet),
/// водитель с рулём, камеры. Вперёд — по −Z, вправо — по +X.
final class Vehicle {
    let kind: VehicleKind
    let spec: VehicleSpec
    let chassis: SCNNode
    let vehicle: SCNPhysicsVehicle
    /// 0, 1 — передние (левое, правое), 2, 3 — задние.
    let wheels: [SCNPhysicsVehicleWheel]
    let cockpitCamera: SCNNode
    let hoodCamera: SCNNode
    /// Видимые мосты (перед, зад); пусто у легковушки.
    let axles: [SCNNode]
    /// Узлы внутри колёс для лишней прокрутки при буксовке.
    let spinNodes: [SCNNode]
    /// Выброс земли из-под каждого колеса.
    let dirtSystems: [SCNParticleSystem]
    /// Пружины в порядке колёс; пусто у легковушки.
    let springs: [Spring]
    /// Обод руля — крутится вслед за настоящим рулём.
    let steeringSpin: SCNNode
    /// Моды: турбина и крылья (видны, только когда мод включён).
    let jet: SCNNode
    let jetFlame: SCNParticleSystem
    let jetLight: SCNLight
    let wingHinges: [SCNNode]   // правое, левое
    let weapons: SCNNode
    var gunBarrels: SCNNode = SCNNode()   // крутится, когда пулемёт стреляет
    /// Откуда вылетают ракеты (координаты кузова): у истребителя — из-под обоих крыльев.
    var rocketMuzzles: [SCNVector3] {
        kind == .jet
            ? [SCNVector3(-1.9, -0.16, -0.2), SCNVector3(1.9, -0.16, -0.2)]
            : [SCNVector3(spec.weaponMount.x + 0.38, spec.weaponMount.y + 0.05, spec.weaponMount.z - 0.75)]
    }
    /// Откуда вылетают пули: у истребителя — из пушек под обоими крыльями.
    var gunMuzzles: [SCNVector3] {
        kind == .jet
            ? [SCNVector3(-1.15, 0.03, -1.02), SCNVector3(1.15, 0.03, -1.02)]
            : [SCNVector3(spec.weaponMount.x - 0.38, spec.weaponMount.y + 0.02, spec.weaponMount.z - 1.0)]
    }
    var rocketMuzzle: SCNVector3 { rocketMuzzles[0] }
    var gunMuzzle: SCNVector3 { gunMuzzles[0] }

    /// Голова и туловище водителя: их не видно из кабины (камера у него в голове).
    static let driverBodyMask = 1 << 1
    /// Стёкла: из кабины и с капота их не рисуем — иначе изнутри всё мутное.
    static let glassMask = 1 << 2
    /// Колёса: из кабины их не рисуем — переднее колесо закрывает весь обзор.
    static let gearMask = 1 << 3

    struct Spring {
        let rings: [SCNNode]
        let shock: SCNNode
    }

    // Материалы.
    static func mat(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, rough: CGFloat = 0.6, metal: CGFloat = 0.1, alpha: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        m.roughness.contents = rough
        m.metalness.contents = metal
        if alpha < 1 {
            m.transparency = alpha
            m.transparencyMode = .dualLayer
            m.writesToDepthBuffer = false
        }
        return m
    }
    static let dark = mat(0.08, 0.08, 0.09, rough: 0.8)
    static let steel = mat(0.6, 0.6, 0.62, rough: 0.35, metal: 0.9)
    static let glass = mat(0.7, 0.82, 0.9, rough: 0.02, metal: 0.1, alpha: 0.14)

    init(kind: VehicleKind, at position: SCNVector3) {
        self.kind = kind
        let spec = VehicleSpec.of(kind)
        self.spec = spec
        let root = SCNNode()
        root.name = "машина"
        root.position = position

        // Кузов и физическая форма — у каждой машины свои.
        let shapeParts: [(SCNGeometry, SCNVector3)]
        switch kind {
        case .jeep: shapeParts = Self.buildJeep(root, spec)
        case .truck: shapeParts = Self.buildTruck(root, spec)
        case .car: shapeParts = Self.buildCar(root, spec)
        case .jet: shapeParts = Self.buildJet(root, spec)
        }
        var parts = shapeParts
        if spec.showSuspension {
            let axleY = spec.mountY - spec.restLength
            parts.append((SCNBox(width: spec.track * 1.55, height: 0.22, length: 0.3, chamferRadius: 0), SCNVector3(0, axleY, spec.frontZ)))
            parts.append((SCNBox(width: spec.track * 1.55, height: 0.22, length: 0.3, chamferRadius: 0), SCNVector3(0, axleY, spec.rearZ)))
            parts.append((SCNBox(width: 0.6, height: 0.2, length: spec.rearZ - spec.frontZ - 0.3, chamferRadius: 0),
                          SCNVector3(0, axleY + 0.05, (spec.frontZ + spec.rearZ) / 2)))
        }
        let shape = SCNPhysicsShape(shapes: parts.map { SCNPhysicsShape(geometry: $0.0, options: nil) },
                                    transforms: parts.map { NSValue(scnMatrix4: SCNMatrix4MakeTranslation($0.1.x, $0.1.y, $0.1.z)) })
        let body = SCNPhysicsBody(type: .dynamic, shape: shape)
        body.mass = spec.mass
        body.friction = 0.5
        body.restitution = 0.1
        body.angularDamping = 0.25
        body.centerOfMassOffset = SCNVector3(0, spec.comY, 0)
        body.categoryBitMask = PhysicsMask.car
        body.collisionBitMask = PhysicsMask.obstacle | PhysicsMask.terrain
        body.contactTestBitMask = PhysicsMask.obstacle | PhysicsMask.terrain
        body.allowsResting = false
        // Непрерывная проверка столкновений: при приземлении на скорости корпус иначе проскакивает сквозь землю.
        body.continuousCollisionDetectionThreshold = 0.2
        root.physicsBody = body

        // Мосты и пружины.
        var axleNodes: [SCNNode] = []
        var springList: [Spring] = []
        if spec.showSuspension {
            for z in [spec.frontZ, spec.rearZ] {
                let axle = SCNNode()
                let beam = SCNCylinder(radius: 0.07, height: spec.track * 1.75)
                beam.materials = [Self.dark]
                let bn = SCNNode(geometry: beam)
                bn.eulerAngles.z = .pi / 2
                axle.addChildNode(bn)
                let diff = SCNSphere(radius: 0.17)
                diff.materials = [Self.dark]
                axle.addChildNode(SCNNode(geometry: diff))
                axle.position = SCNVector3(0, spec.mountY - spec.restLength, z)
                root.addChildNode(axle)
                axleNodes.append(axle)
            }
            let shaft = SCNCylinder(radius: 0.05, height: spec.rearZ - spec.frontZ)
            shaft.materials = [Self.steel]
            let sh = SCNNode(geometry: shaft)
            sh.eulerAngles.x = .pi / 2
            sh.position = SCNVector3(0, spec.mountY - spec.restLength + 0.08, (spec.frontZ + spec.rearZ) / 2)
            root.addChildNode(sh)

            let springM = Self.mat(0.85, 0.55, 0.1, rough: 0.35, metal: 0.7)
            for (x, z) in [(-spec.springX, spec.frontZ), (spec.springX, spec.frontZ), (-spec.springX, spec.rearZ), (spec.springX, spec.rearZ)] {
                let bracket = SCNBox(width: 0.2, height: 0.06, length: 0.2, chamferRadius: 0.02)
                bracket.materials = [Self.dark]
                let bn = SCNNode(geometry: bracket)
                bn.position = SCNVector3(x * 0.96, spec.springTop + 0.03, z)
                root.addChildNode(bn)
                var rings: [SCNNode] = []
                for k in 0..<8 {
                    let t = SCNTorus(ringRadius: 0.075, pipeRadius: 0.014)
                    t.materials = [springM]
                    let n = SCNNode(geometry: t)
                    n.eulerAngles.x = k % 2 == 0 ? 0.16 : -0.16 // наклон витков — похоже на спираль
                    n.position = SCNVector3(x, spec.springTop, z)
                    root.addChildNode(n)
                    rings.append(n)
                }
                let shock = SCNCylinder(radius: 0.03, height: 1)
                shock.materials = [Self.steel]
                let sn = SCNNode(geometry: shock)
                sn.position = SCNVector3(x, spec.springTop, z)
                root.addChildNode(sn)
                springList.append(Spring(rings: rings, shock: sn))
            }
        }
        axles = axleNodes
        springs = springList

        // Колёса: держатель (его двигает физика) → «прокрутка» (крутит игра при буксовке) → покрышка с грунтозацепами.
        var ws: [SCNPhysicsVehicleWheel] = []
        var spins: [SCNNode] = []
        var dirt: [SCNParticleSystem] = []
        // У истребителя шасси трёхопорное: одно колесо спереди, два сзади.
        let positions: [SCNVector3] = kind == .jet
            ? [SCNVector3(0, spec.mountY, spec.frontZ),
               SCNVector3(-spec.track, spec.mountY, spec.rearZ), SCNVector3(spec.track, spec.mountY, spec.rearZ)]
            : [SCNVector3(-spec.track, spec.mountY, spec.frontZ), SCNVector3(spec.track, spec.mountY, spec.frontZ),
               SCNVector3(-spec.track, spec.mountY, spec.rearZ), SCNVector3(spec.track, spec.mountY, spec.rearZ)]
        let rimColor = kind == .car ? Self.mat(0.75, 0.75, 0.78, rough: 0.25, metal: 0.9) : Self.steel
        for p in positions {
            let holder = SCNNode()
            let spin = SCNNode()
            holder.addChildNode(spin)
            Self.buildTire(into: spin, radius: spec.visualRadius, width: spec.tireWidth, lugs: kind != .car, rim: rimColor)
            holder.position = p
            root.addChildNode(holder)
            spins.append(spin)

            let ps = SCNParticleSystem()
            ps.birthRate = 0
            ps.particleLifeSpan = 0.9
            ps.particleLifeSpanVariation = 0.3
            ps.particleSize = 0.07
            ps.particleSizeVariation = 0.04
            ps.particleColor = NSColor(calibratedRed: 0.36, green: 0.27, blue: 0.17, alpha: 1)
            ps.particleColorVariation = SCNVector4(0.02, 0.05, 0.08, 0)
            ps.particleVelocity = 5
            ps.particleVelocityVariation = 2.5
            ps.emittingDirection = SCNVector3(0, 0.7, 1)
            ps.spreadingAngle = 28
            ps.acceleration = SCNVector3(0, -9.8, 0)
            ps.emitterShape = SCNSphere(radius: 0.12)
            ps.birthLocation = .volume
            ps.blendMode = .alpha
            ps.isLightingEnabled = true
            let em = SCNNode()
            em.position = SCNVector3(0, -spec.visualRadius + 0.08, 0.3)
            em.addParticleSystem(ps)
            holder.addChildNode(em)
            dirt.append(ps)

            holder.enumerateHierarchy { n, _ in n.categoryBitMask = Self.gearMask }
            let w = SCNPhysicsVehicleWheel(node: holder)
            // SceneKit отсчитывает крепление колёс от центра масс, а не от середины кузова: без поправки
            // опущенный центр масс поднимает машину на ту же величину.
            w.connectionPosition = SCNVector3(p.x, p.y - spec.comY, p.z)
            w.axle = SCNVector3(-1, 0, 0)
            w.steeringAxis = SCNVector3(0, -1, 0)
            w.radius = spec.wheelRadius
            w.suspensionRestLength = spec.restLength
            w.maximumSuspensionTravel = spec.travelCm
            w.suspensionStiffness = spec.stiffness
            w.suspensionCompression = 4.4
            w.suspensionDamping = 2.6
            w.maximumSuspensionForce = spec.mass * 70 // держит жёсткую посадку, не пробивает до брюха
            w.frictionSlip = spec.grip
            ws.append(w)
        }
        spinNodes = spins
        dirtSystems = dirt
        wheels = ws
        chassis = root
        vehicle = SCNPhysicsVehicle(chassisBody: body, wheels: ws)

        // Водитель и руль.
        // У истребителя пилота не рисуем: кокпит закрыт, а фигурка торчала бы над фонарём.
        if kind == .jet {
            steeringSpin = SCNNode()
        } else {
            steeringSpin = Self.buildDriver(root, seat: spec.seat, wheel: spec.steeringWheel,
                                            shirt: kind == .truck ? Self.mat(0.2, 0.35, 0.65) : kind == .car ? Self.mat(0.85, 0.85, 0.82) : Self.mat(0.75, 0.22, 0.18))
        }

        // Турбина: корпус, кольцо, сопло; пламя и свет — когда работает.
        jet = SCNNode()
        jet.position = spec.jetMount
        let housing = SCNCylinder(radius: 0.24, height: 0.8)
        housing.materials = [Self.steel]
        let hn = SCNNode(geometry: housing)
        hn.eulerAngles.x = .pi / 2
        jet.addChildNode(hn)
        let ringG = SCNTorus(ringRadius: 0.24, pipeRadius: 0.04)
        ringG.materials = [Self.mat(0.9, 0.35, 0.1, rough: 0.3, metal: 0.6)]
        let rgn = SCNNode(geometry: ringG)
        rgn.eulerAngles.x = .pi / 2
        rgn.position.z = -0.35
        jet.addChildNode(rgn)
        let nozzle = SCNCone(topRadius: 0.13, bottomRadius: 0.22, height: 0.3)
        nozzle.materials = [Self.dark]
        let nn = SCNNode(geometry: nozzle)
        nn.eulerAngles.x = .pi / 2
        nn.position.z = 0.52
        jet.addChildNode(nn)
        let flame = SCNParticleSystem()
        flame.particleImage = Armory.softDot
        flame.birthRate = 0
        flame.particleLifeSpan = 0.25
        flame.particleSize = 0.22
        flame.particleSizeVariation = 0.1
        flame.particleColor = NSColor(calibratedRed: 1, green: 0.55, blue: 0.15, alpha: 1)
        flame.particleColorVariation = SCNVector4(0.05, 0.2, 0.1, 0)
        flame.particleVelocity = 14
        flame.particleVelocityVariation = 4
        flame.emittingDirection = SCNVector3(0, 0, 1)
        flame.spreadingAngle = 7
        flame.blendMode = .additive
        flame.isAffectedByGravity = false
        flame.isLocal = false
        let fe = SCNNode()
        fe.position.z = 0.68
        fe.addParticleSystem(flame)
        jet.addChildNode(fe)
        jetFlame = flame
        jetLight = SCNLight()
        jetLight.type = .omni
        jetLight.color = NSColor(calibratedRed: 1, green: 0.55, blue: 0.2, alpha: 1)
        jetLight.intensity = 0
        jetLight.attenuationEndDistance = 8
        let ln = SCNNode()
        ln.light = jetLight
        ln.position.z = 1.2
        jet.addChildNode(ln)
        jet.isHidden = true
        root.addChildNode(jet)

        // Крылья на шарнирах: сложены вдоль борта назад, раскрыты — в стороны.
        var hinges: [SCNNode] = []
        let wingM = Self.mat(0.95, 0.78, 0.1, rough: 0.35, metal: 0.3)
        let stripeM = Self.mat(0.85, 0.15, 0.1, rough: 0.4)
        let jetWingM = Self.mat(0.45, 0.48, 0.54, rough: 0.4, metal: 0.6)
        for side in [CGFloat(1), -1] {
            let hinge = SCNNode()
            hinge.position = SCNVector3(spec.wingMount.x * side, spec.wingMount.y, spec.wingMount.z)
            if kind == .jet {
                // Крыло истребителя: стреловидное, отведено немного назад, с красной законцовкой.
                let span: CGFloat = 3.4
                let wing = SCNBox(width: span, height: 0.08, length: 1.9, chamferRadius: 0.02)
                wing.materials = [jetWingM]
                let wn = SCNNode(geometry: wing)
                wn.position = SCNVector3(side * span / 2, 0, 0.45)
                wn.eulerAngles.y = -side * 0.22
                let stripe = SCNBox(width: span * 0.9, height: 0.085, length: 0.2, chamferRadius: 0.02)
                stripe.materials = [stripeM]
                let sn = SCNNode(geometry: stripe)
                sn.position = SCNVector3(0, 0.004, -0.55)
                wn.addChildNode(sn)
                let tip = SCNBox(width: 0.1, height: 0.42, length: 1.0, chamferRadius: 0.02)
                tip.materials = [stripeM]
                let tn = SCNNode(geometry: tip)
                tn.position = SCNVector3(side * (span / 2 - 0.02), 0.13, 0.3)
                wn.addChildNode(tn)
                hinge.addChildNode(wn)
            } else {
                let span: CGFloat = kind == .truck ? 3.4 : 3.0
                let wing = SCNBox(width: span, height: 0.07, length: 1.3, chamferRadius: 0.03)
                wing.materials = [wingM]
                let wn = SCNNode(geometry: wing)
                wn.position = SCNVector3(side * span / 2, 0, 0.55)
                hinge.addChildNode(wn)
                let stripe = SCNBox(width: span * 0.9, height: 0.075, length: 0.18, chamferRadius: 0.02)
                stripe.materials = [stripeM]
                let sn = SCNNode(geometry: stripe)
                sn.position = SCNVector3(side * span / 2, 0.002, 0.15)
                hinge.addChildNode(sn)
                let tip = SCNBox(width: 0.06, height: 0.35, length: 0.7, chamferRadius: 0.02)
                tip.materials = [stripeM]
                let tn = SCNNode(geometry: tip)
                tn.position = SCNVector3(side * span, 0.15, 0.75)
                hinge.addChildNode(tn)
            }
            hinge.isHidden = true
            root.addChildNode(hinge)
            hinges.append(hinge)
        }
        wingHinges = hinges

        // Оружие: ракетница (справа, 2×2 трубы) и шестиствольный пулемёт (слева) на общей станине.
        weapons = SCNNode()
        weapons.position = spec.weaponMount
        let gunMetal = Self.mat(0.25, 0.27, 0.25, rough: 0.5, metal: 0.6)
        let mountG = SCNBox(width: 1.0, height: 0.08, length: 0.5, chamferRadius: 0.02)
        mountG.materials = [Self.dark]
        weapons.addChildNode(SCNNode(geometry: mountG))
        let pod = SCNBox(width: 0.42, height: 0.36, length: 0.9, chamferRadius: 0.04)
        pod.materials = [Self.mat(0.3, 0.36, 0.2, rough: 0.6, metal: 0.3)]
        let podN = SCNNode(geometry: pod)
        podN.position = SCNVector3(0.38, 0.22, -0.2)
        weapons.addChildNode(podN)
        for (dx, dy) in [(-0.1, -0.08), (0.1, -0.08), (-0.1, 0.08), (0.1, 0.08)] as [(CGFloat, CGFloat)] {
            let tube = SCNCylinder(radius: 0.065, height: 0.06)
            tube.materials = [Self.dark]
            let tn = SCNNode(geometry: tube)
            tn.eulerAngles.x = .pi / 2
            tn.position = SCNVector3(0.38 + dx, 0.22 + dy, -0.66)
            weapons.addChildNode(tn)
            let tip = SCNCone(topRadius: 0, bottomRadius: 0.05, height: 0.1)
            tip.materials = [Self.mat(0.85, 0.15, 0.1)]
            let tp = SCNNode(geometry: tip)
            tp.eulerAngles.x = -.pi / 2
            tp.position = SCNVector3(0.38 + dx, 0.22 + dy, -0.68)
            weapons.addChildNode(tp)
        }
        let gunBody = SCNBox(width: 0.24, height: 0.24, length: 0.45, chamferRadius: 0.03)
        gunBody.materials = [gunMetal]
        let gb = SCNNode(geometry: gunBody)
        gb.position = SCNVector3(-0.38, 0.17, 0.0)
        weapons.addChildNode(gb)
        let barrels = SCNNode()
        barrels.position = SCNVector3(-0.38, 0.17, -0.55)
        for k in 0..<6 {
            let a = CGFloat(k) / 6 * 2 * .pi
            let b = SCNCylinder(radius: 0.022, height: 0.75)
            b.materials = [Self.dark]
            let bn = SCNNode(geometry: b)
            bn.eulerAngles.x = .pi / 2
            bn.position = SCNVector3(cos(a) * 0.06, sin(a) * 0.06, 0)
            barrels.addChildNode(bn)
        }
        weapons.addChildNode(barrels)
        gunBarrels = barrels
        if kind == .jet {
            // Истребителю — блоки ракет и пушки под обоими крыльями, симметрично.
            weapons.childNodes.forEach { $0.removeFromParentNode() }
            weapons.position = SCNVector3Zero
            gunBarrels = SCNNode()
            for side in [CGFloat(-1), 1] {
                let pylon = SCNBox(width: 0.07, height: 0.14, length: 0.7, chamferRadius: 0.02)
                pylon.materials = [Self.dark]
                let pn = SCNNode(geometry: pylon)
                pn.position = SCNVector3(side * 1.9, -0.02, 0.4)
                weapons.addChildNode(pn)
                let pod = SCNBox(width: 0.3, height: 0.28, length: 1.0, chamferRadius: 0.05)
                pod.materials = [Self.mat(0.3, 0.36, 0.2, rough: 0.6, metal: 0.3)]
                let pdn = SCNNode(geometry: pod)
                pdn.position = SCNVector3(side * 1.9, -0.18, 0.35)
                weapons.addChildNode(pdn)
                for (dx, dy) in [(-0.07, -0.06), (0.07, -0.06), (-0.07, 0.06), (0.07, 0.06)] as [(CGFloat, CGFloat)] {
                    let tube = SCNCylinder(radius: 0.05, height: 0.06)
                    tube.materials = [Self.dark]
                    let tn = SCNNode(geometry: tube)
                    tn.eulerAngles.x = .pi / 2
                    tn.position = SCNVector3(side * 1.9 + dx, -0.18 + dy, -0.17)
                    weapons.addChildNode(tn)
                }
                let barrel = SCNCylinder(radius: 0.045, height: 1.1)
                barrel.materials = [gunMetal]
                let bn = SCNNode(geometry: barrel)
                bn.eulerAngles.x = .pi / 2
                bn.position = SCNVector3(side * 1.15, 0.03, -0.45)
                weapons.addChildNode(bn)
            }
        }
        weapons.isHidden = true
        root.addChildNode(weapons)

        // Камеры. Из кабины — в голове водителя (туловище и голова этой камере не видны, руки и руль — видны).
        cockpitCamera = SCNNode()
        cockpitCamera.camera = Self.makeCamera(fov: 78)
        cockpitCamera.camera!.categoryBitMask = ~(Self.driverBodyMask | Self.glassMask | Self.gearMask)
        cockpitCamera.camera!.zNear = 0.03
        // Глаза водителя чуть сзади и выше — в кадре видно руки и руль.
        cockpitCamera.position = SCNVector3(spec.seat.x, spec.seat.y + 0.74, spec.seat.z + 0.16)
        cockpitCamera.eulerAngles.x = -0.14
        if kind == .jet {
            // Кабина истребителя: глаза в фонаре, впереди — приборная панель с экранами и рамка ИЛС.
            cockpitCamera.position = SCNVector3(0, 0.9, -0.2)
            cockpitCamera.eulerAngles.x = -0.16
            let dash = SCNBox(width: 0.52, height: 0.12, length: 0.35, chamferRadius: 0.03)
            dash.materials = [Self.mat(0.09, 0.1, 0.11, rough: 0.9)]
            let dn = SCNNode(geometry: dash)
            dn.position = SCNVector3(0, 0.74, -0.95)
            dn.eulerAngles.x = -0.55
            root.addChildNode(dn)
            for x in [CGFloat(-0.16), 0.16] {
                let screen = SCNBox(width: 0.16, height: 0.07, length: 0.02, chamferRadius: 0.01)
                let m = Self.mat(0.15, 0.9, 0.7, rough: 0.2)
                m.emission.contents = NSColor(calibratedRed: 0.2, green: 0.9, blue: 0.6, alpha: 1)
                screen.materials = [m]
                let sn = SCNNode(geometry: screen)
                sn.position = SCNVector3(x, 0.8, -0.86)
                sn.eulerAngles.x = -0.2
                root.addChildNode(sn)
            }
            // Рамка фонаря по бокам — ощущение кокпита.
            for side in [CGFloat(-1), 1] {
                let rail = SCNBox(width: 0.03, height: 0.03, length: 1.2, chamferRadius: 0.01)
                rail.materials = [Self.mat(0.2, 0.22, 0.25, rough: 0.6, metal: 0.4)]
                let rn = SCNNode(geometry: rail)
                rn.position = SCNVector3(side * 0.24, 0.8, -0.85)
                root.addChildNode(rn)
            }
        }
        root.addChildNode(cockpitCamera)

        hoodCamera = SCNNode()
        hoodCamera.camera = Self.makeCamera(fov: 68)
        hoodCamera.camera!.categoryBitMask = ~(Self.driverBodyMask | Self.glassMask | Self.gearMask)
        hoodCamera.position = spec.hoodCam
        root.addChildNode(hoodCamera)
        setWings(0)
    }

    static func makeCamera(fov: CGFloat) -> SCNCamera {
        let c = SCNCamera()
        c.fieldOfView = fov
        c.zNear = 0.05
        c.zFar = 900
        c.wantsHDR = true
        c.wantsExposureAdaptation = false
        c.bloomIntensity = 0.15
        c.vignettingIntensity = 0.3
        return c
    }

    /// Поставить колёса, мосты и пружины как в покое — для витрины в гараже (там нет физики).
    func poseForPreview() {
        chassis.physicsBody = nil
        let wy = spec.mountY - spec.restLength + 0.04
        for w in wheels { w.node.position.y = wy }
        for a in axles { a.position.y = wy }
        for i in 0..<springs.count { layoutSpring(i, bottomY: wy + 0.07) }
    }

    /// Показать/спрятать турбину и крылья по включённым модам.
    func setMods(turbo: Bool, wings: Bool, weapons armed: Bool = false) {
        jet.isHidden = !turbo
        for h in wingHinges { h.isHidden = !wings }
        weapons.isHidden = !armed
    }

    /// Крылья: 0 — сложены вдоль борта назад, 1 — раскрыты в стороны.
    func setWings(_ open: Double) {
        let maxFold: CGFloat = kind == .jet ? 1.15 : 1.45
        let fold = CGFloat(1 - open) * maxFold
        wingHinges[0].eulerAngles = SCNVector3(0, -fold, CGFloat(open) * 0.05)
        wingHinges[1].eulerAngles = SCNVector3(0, fold, -CGFloat(open) * 0.05)
    }

    /// Передние колёса (у истребителя одно).
    var frontWheels: [Int] { kind == .jet ? [0] : [0, 1] }

    /// Шасси: вверх — колёса прячутся при взлёте.
    func setGear(down: Bool) {
        for w in wheels { w.node.isHidden = !down }
    }

    /// Пламя турбины: 0…1.
    func setJet(_ power: Double) {
        jetFlame.birthRate = CGFloat(power * 450)
        jetLight.intensity = CGFloat(power * 900)
    }

    /// Растянуть пружину от кронштейна до моста (bottomY — верх балки моста в координатах кузова).
    func layoutSpring(_ i: Int, bottomY: CGFloat) {
        guard i < springs.count else { return }
        let sp = springs[i]
        let top = spec.springTop
        let len = max(0.05, top - bottomY)
        let n = CGFloat(sp.rings.count)
        for (k, r) in sp.rings.enumerated() {
            r.position.y = top - len * (CGFloat(k) + 0.5) / n
            r.scale = SCNVector3(1, max(0.4, min(1.6, len / (n * 0.045))), 1)
        }
        sp.shock.position.y = top - len / 2
        sp.shock.scale = SCNVector3(1, len, 1)
    }

    // MARK: - Детали

    private static func box(_ root: SCNNode, _ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial, _ p: SCNVector3,
                            chamfer: CGFloat = 0.04, mask: Int? = nil) {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.position = p
        if let mask { n.categoryBitMask = mask }
        if m === glass { n.categoryBitMask = glassMask }
        root.addChildNode(n)
    }

    @discardableResult
    private static func bar(_ root: SCNNode, from a: SCNVector3, to b: SCNVector3, r: CGFloat = 0.04, m: SCNMaterial = dark,
                            capsule: Bool = false) -> SCNNode {
        let d = SCNVector3(b.x - a.x, b.y - a.y, b.z - a.z)
        let len = sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
        let g: SCNGeometry = capsule ? SCNCapsule(capRadius: r, height: len + 2 * r) : SCNCylinder(radius: r, height: len)
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.position = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
        n.look(at: b, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 1, 0))
        root.addChildNode(n)
        return n
    }

    /// Покрышка: толстая, с «ёлочкой» грунтозацепов (или гладкая у легковушки), диск с болтами.
    private static func buildTire(into spin: SCNNode, radius: CGFloat, width: CGFloat, lugs: Bool, rim: SCNMaterial) {
        let tread = mat(0.11, 0.11, 0.12, rough: 0.95)
        let body = SCNCylinder(radius: radius - (lugs ? 0.045 : 0.0), height: width)
        body.materials = [dark]
        let tn = SCNNode(geometry: body)
        tn.eulerAngles.z = .pi / 2
        spin.addChildNode(tn)
        // Боковины чуть скруглены — покрышка выглядит «жирной».
        for side in [CGFloat(-1), 1] {
            let wall = SCNTorus(ringRadius: radius - 0.1, pipeRadius: 0.075)
            wall.materials = [dark]
            let wn = SCNNode(geometry: wall)
            wn.eulerAngles.z = .pi / 2
            wn.position.x = side * (width / 2 - 0.05)
            spin.addChildNode(wn)
        }
        if lugs {
            let count = 20
            for k in 0..<count {
                let a = CGFloat(k) / CGFloat(count) * 2 * .pi
                for half in [CGFloat(-1), 1] {
                    let lug = SCNBox(width: width * 0.46, height: 0.08, length: 0.11, chamferRadius: 0.02)
                    lug.materials = [tread]
                    let ln = SCNNode(geometry: lug)
                    let r = radius - 0.035
                    ln.position = SCNVector3(half * width * 0.24, sin(a) * r, cos(a) * r)
                    ln.eulerAngles = SCNVector3(-a, half * 0.35, 0)
                    spin.addChildNode(ln)
                }
            }
        }
        let rimG = SCNCylinder(radius: radius * 0.5, height: width + 0.02)
        rimG.materials = [rim]
        let rn = SCNNode(geometry: rimG)
        rn.eulerAngles.z = .pi / 2
        spin.addChildNode(rn)
        for k in 0..<5 {
            let a = CGFloat(k) / 5 * 2 * .pi
            let bolt = SCNCylinder(radius: 0.025, height: width + 0.04)
            bolt.materials = [dark]
            let b = SCNNode(geometry: bolt)
            b.eulerAngles.z = .pi / 2
            b.position = SCNVector3(0, sin(a) * radius * 0.3, cos(a) * radius * 0.3)
            spin.addChildNode(b)
        }
    }

    /// Человечек за рулём. Возвращает узел, который надо крутить вместе с рулём.
    private static func buildDriver(_ root: SCNNode, seat: SCNVector3, wheel: SCNVector3, shirt: SCNMaterial) -> SCNNode {
        let skin = mat(0.93, 0.74, 0.6, rough: 0.7)
        let pants = mat(0.22, 0.25, 0.32, rough: 0.9)
        let helmetM = mat(0.95, 0.8, 0.15, rough: 0.3, metal: 0.2)
        let hidden = driverBodyMask

        // Таз и туловище.
        box(root, 0.34, 0.14, 0.3, pants, SCNVector3(seat.x, seat.y, seat.z), chamfer: 0.06, mask: hidden)
        let torso = SCNCapsule(capRadius: 0.15, height: 0.58)
        torso.materials = [shirt]
        let tn = SCNNode(geometry: torso)
        tn.position = SCNVector3(seat.x, seat.y + 0.3, seat.z + 0.05)
        tn.eulerAngles.x = 0.12
        tn.categoryBitMask = hidden
        root.addChildNode(tn)
        // Голова, шлем, глаза.
        let headC = SCNVector3(seat.x, seat.y + 0.68, seat.z + 0.03)
        let head = SCNSphere(radius: 0.11)
        head.materials = [skin]
        let hn = SCNNode(geometry: head)
        hn.position = headC
        hn.categoryBitMask = hidden
        root.addChildNode(hn)
        let helmet = SCNSphere(radius: 0.13)
        helmet.materials = [helmetM]
        let hm = SCNNode(geometry: helmet)
        hm.position = SCNVector3(headC.x, headC.y + 0.04, headC.z + 0.01)
        hm.scale = SCNVector3(1, 0.78, 1.05)
        hm.categoryBitMask = hidden
        root.addChildNode(hm)
        for ex in [CGFloat(-0.04), 0.04] {
            let eye = SCNSphere(radius: 0.017)
            eye.materials = [dark]
            let en = SCNNode(geometry: eye)
            en.position = SCNVector3(headC.x + ex, headC.y + 0.01, headC.z - 0.1)
            en.categoryBitMask = hidden
            root.addChildNode(en)
        }
        // Ноги.
        for side in [CGFloat(-1), 1] {
            let hip = SCNVector3(seat.x + side * 0.09, seat.y, seat.z)
            let knee = SCNVector3(seat.x + side * 0.1, seat.y + 0.06, seat.z - 0.42)
            let foot = SCNVector3(seat.x + side * 0.1, seat.y - 0.3, seat.z - 0.58)
            bar(root, from: hip, to: knee, r: 0.07, m: pants, capsule: true)
            bar(root, from: knee, to: foot, r: 0.06, m: pants, capsule: true)
        }

        // Руль: стойка, наклонённый держатель, обод со спицами (крутится).
        bar(root, from: SCNVector3(wheel.x, wheel.y - 0.05, wheel.z - 0.05), to: SCNVector3(wheel.x, wheel.y - 0.35, wheel.z - 0.4), r: 0.03)
        let holder = SCNNode()
        holder.position = wheel
        holder.eulerAngles.x = -1.15
        root.addChildNode(holder)
        let spin = SCNNode()
        holder.addChildNode(spin)
        let ring = SCNTorus(ringRadius: 0.19, pipeRadius: 0.025)
        ring.materials = [dark]
        spin.addChildNode(SCNNode(geometry: ring))
        for a in [CGFloat(0), 2 * .pi / 3, 4 * .pi / 3] {
            let spoke = SCNBox(width: 0.17, height: 0.02, length: 0.035, chamferRadius: 0.005)
            spoke.materials = [dark]
            let sn = SCNNode(geometry: spoke)
            sn.position = SCNVector3(cos(a) * 0.09, 0, sin(a) * 0.09)
            sn.eulerAngles.y = -a
            spin.addChildNode(sn)
        }
        // Метка верха руля — видно, на сколько он повёрнут.
        let mark = SCNBox(width: 0.04, height: 0.03, length: 0.05, chamferRadius: 0.01)
        mark.materials = [mat(0.9, 0.2, 0.15)]
        let mk = SCNNode(geometry: mark)
        mk.position = SCNVector3(0, 0.005, -0.19)
        spin.addChildNode(mk)

        // Руки держат руль «на девять и три».
        for side in [CGFloat(-1), 1] {
            let shoulder = SCNVector3(seat.x + side * 0.2, seat.y + 0.5, seat.z + 0.06)
            let local = SCNVector3(side * 0.19, 0, 0)
            let hand = holder.convertPosition(local, to: root)
            let elbow = SCNVector3(seat.x + side * 0.27, (shoulder.y + hand.y) / 2 - 0.1, (shoulder.z + hand.z) / 2 + 0.02)
            bar(root, from: shoulder, to: elbow, r: 0.055, m: shirt, capsule: true)
            bar(root, from: elbow, to: hand, r: 0.045, m: skin, capsule: true)
            let palm = SCNSphere(radius: 0.045)
            palm.materials = [skin]
            let pn = SCNNode(geometry: palm)
            pn.position = hand
            root.addChildNode(pn)
        }
        return spin
    }

    // MARK: - Кузова

    /// Джип: узкий кузов (сбоку видно подвеску), дуга, запаска, крылья над колёсами.
    private static func buildJeep(_ root: SCNNode, _ s: VehicleSpec) -> [(SCNGeometry, SCNVector3)] {
        let olive = mat(0.33, 0.38, 0.20, rough: 0.55, metal: 0.25)
        let seatM = mat(0.25, 0.16, 0.10, rough: 0.9)
        box(root, 1.3, 0.55, 3.9, olive, SCNVector3(0, 0, 0))
        box(root, 1.3, 0.18, 1.5, olive, SCNVector3(0, 0.33, -1.15))
        box(root, 2.0, 0.06, 0.9, olive, SCNVector3(0, 0.27, 0.25))                // подножки между крыльями
        box(root, 2.0, 0.12, 0.5, dark, SCNVector3(0, -0.12, -2.0))                // бамперы
        box(root, 2.0, 0.12, 0.3, dark, SCNVector3(0, -0.12, 1.98))
        for x in [-s.track, s.track] {
            for z in [s.frontZ, s.rearZ] {
                box(root, s.tireWidth + 0.08, 0.08, 1.2, dark, SCNVector3(x, 0.3, z + (z < 0 ? 0.05 : 0)))
            }
        }
        box(root, 1.3, 0.45, 0.06, glass, SCNVector3(0, 0.62, -0.42))
        box(root, 0.48, 0.12, 0.5, seatM, SCNVector3(-0.33, 0.35, 0.27))
        box(root, 0.48, 0.6, 0.12, seatM, SCNVector3(-0.33, 0.62, 0.55))
        box(root, 0.48, 0.12, 0.5, seatM, SCNVector3(0.33, 0.35, 0.27))
        box(root, 0.48, 0.6, 0.12, seatM, SCNVector3(0.33, 0.62, 0.55))
        for x in [CGFloat(-0.64), 0.64] {
            bar(root, from: SCNVector3(x, 0.27, 0.8), to: SCNVector3(x, 1.3, 0.8))
            bar(root, from: SCNVector3(x, 1.3, 0.8), to: SCNVector3(x, 0.85, -0.42))
        }
        bar(root, from: SCNVector3(-0.64, 1.3, 0.8), to: SCNVector3(0.64, 1.3, 0.8))
        let spare = SCNCylinder(radius: 0.4, height: 0.3)
        spare.materials = [dark]
        let sp = SCNNode(geometry: spare)
        sp.position = SCNVector3(0, 0.45, 2.1)
        sp.eulerAngles.x = .pi / 2
        root.addChildNode(sp)
        headlights(root, x: 0.48, y: 0.12, z: -1.96)
        return [(SCNBox(width: 1.6, height: 0.7, length: 3.9, chamferRadius: 0), SCNVector3(0, 0, 0))]
    }

    /// Грузовичок: кабина с окнами впереди, кузов-платформа с бортами.
    private static func buildTruck(_ root: SCNNode, _ s: VehicleSpec) -> [(SCNGeometry, SCNVector3)] {
        let blue = mat(0.16, 0.32, 0.6, rough: 0.45, metal: 0.3)
        let wood = mat(0.55, 0.38, 0.22, rough: 0.9)
        let seatM = mat(0.2, 0.2, 0.22, rough: 0.9)
        // Рама.
        for x in [CGFloat(-0.5), 0.5] { box(root, 0.12, 0.16, 4.6, dark, SCNVector3(x, 0.05, 0.1)) }
        // Капот-моторный отсек и решётка.
        box(root, 1.5, 0.7, 0.9, blue, SCNVector3(0, 0.45, -2.15))
        box(root, 1.3, 0.4, 0.05, dark, SCNVector3(0, 0.42, -2.61))
        // Кабина: пол, двери до окон, стойки, крыша, стёкла.
        box(root, 1.5, 0.08, 1.3, blue, SCNVector3(0, 0.15, -1.1))
        for x in [CGFloat(-0.74), 0.74] {
            box(root, 0.06, 0.55, 1.3, blue, SCNVector3(x, 0.45, -1.1))             // двери
            box(root, 0.02, 0.5, 1.1, glass, SCNVector3(x, 1.0, -1.1))              // боковые стёкла
            bar(root, from: SCNVector3(x, 0.72, -1.75), to: SCNVector3(x, 1.3, -1.6), r: 0.04, m: blue)
            bar(root, from: SCNVector3(x, 0.72, -0.45), to: SCNVector3(x, 1.3, -0.45), r: 0.04, m: blue)
        }
        box(root, 1.55, 0.08, 1.35, blue, SCNVector3(0, 1.32, -1.08))                // крыша
        box(root, 1.45, 0.58, 0.03, glass, SCNVector3(0, 1.0, -1.7))                 // лобовое
        box(root, 1.5, 0.6, 0.06, blue, SCNVector3(0, 1.0, -0.43))                   // задняя стенка
        box(root, 0.45, 0.1, 0.45, seatM, SCNVector3(-0.36, 0.3, -1.0))
        box(root, 0.45, 0.6, 0.1, seatM, SCNVector3(-0.36, 0.6, -0.65))
        box(root, 0.45, 0.1, 0.45, seatM, SCNVector3(0.36, 0.3, -1.0))
        box(root, 1.3, 0.25, 0.3, dark, SCNVector3(0, 0.5, -1.6))                    // приборная панель
        // Крылья над колёсами.
        for x in [-s.track, s.track] {
            for z in [s.frontZ, s.rearZ] {
                box(root, s.tireWidth + 0.1, 0.08, 1.3, dark, SCNVector3(x, 0.47, z))
            }
        }
        // Кузов-платформа.
        box(root, 2.2, 0.1, 2.6, wood, SCNVector3(0, 0.62, 1.0))
        for x in [CGFloat(-1.08), 1.08] { box(root, 0.06, 0.45, 2.6, wood, SCNVector3(x, 0.9, 1.0)) }
        box(root, 2.2, 0.45, 0.06, wood, SCNVector3(0, 0.9, 2.28))
        box(root, 2.2, 0.45, 0.06, wood, SCNVector3(0, 0.9, -0.28))
        box(root, 2.0, 0.14, 0.3, dark, SCNVector3(0, 0.0, -2.7))                    // бамперы
        box(root, 2.0, 0.14, 0.2, dark, SCNVector3(0, 0.25, 2.4))
        headlights(root, x: 0.55, y: 0.5, z: -2.62)
        return [
            (SCNBox(width: 1.5, height: 1.2, length: 2.2, chamferRadius: 0), SCNVector3(0, 0.75, -1.55)),
            (SCNBox(width: 2.2, height: 0.6, length: 2.6, chamferRadius: 0), SCNVector3(0, 0.85, 1.0)),
            (SCNBox(width: 1.2, height: 0.3, length: 4.6, chamferRadius: 0), SCNVector3(0, 0.05, 0.1)),
        ]
    }

    /// Легковушка: низкий кузов-седан, стеклянный «аквариум» с крышей, колёса под кузовом.
    private static func buildCar(_ root: SCNNode, _ s: VehicleSpec) -> [(SCNGeometry, SCNVector3)] {
        let red = mat(0.78, 0.1, 0.1, rough: 0.25, metal: 0.55)
        let seatM = mat(0.18, 0.18, 0.2, rough: 0.9)
        box(root, 1.72, 0.42, 4.2, red, SCNVector3(0, 0.0, 0), chamfer: 0.12)
        box(root, 1.6, 0.12, 1.2, red, SCNVector3(0, 0.25, -1.45), chamfer: 0.05)       // капот
        box(root, 1.6, 0.12, 0.8, red, SCNVector3(0, 0.25, 1.65), chamfer: 0.05)        // багажник
        // Салон: стёкла, стойки, крыша.
        box(root, 1.5, 0.56, 1.9, glass, SCNVector3(0, 0.55, 0.1), chamfer: 0.08)
        box(root, 1.52, 0.06, 1.6, red, SCNVector3(0, 0.85, 0.2), chamfer: 0.04)
        for x in [CGFloat(-0.74), 0.74] {
            bar(root, from: SCNVector3(x, 0.28, -0.85), to: SCNVector3(x, 0.84, -0.55), r: 0.035, m: red)
            bar(root, from: SCNVector3(x, 0.28, 0.1), to: SCNVector3(x, 0.84, 0.1), r: 0.035, m: red)
            bar(root, from: SCNVector3(x, 0.28, 1.05), to: SCNVector3(x, 0.84, 0.95), r: 0.035, m: red)
        }
        box(root, 0.45, 0.1, 0.45, seatM, SCNVector3(-0.36, -0.08, 0.2))
        box(root, 0.45, 0.6, 0.1, seatM, SCNVector3(-0.36, 0.25, 0.48))
        box(root, 0.45, 0.1, 0.45, seatM, SCNVector3(0.36, -0.08, 0.2))
        box(root, 0.45, 0.6, 0.1, seatM, SCNVector3(0.36, 0.25, 0.48))
        box(root, 1.4, 0.2, 0.3, dark, SCNVector3(0, 0.3, -0.55))                       // панель
        box(root, 1.8, 0.14, 0.2, dark, SCNVector3(0, -0.12, -2.12), chamfer: 0.05)    // бамперы
        box(root, 1.8, 0.14, 0.2, dark, SCNVector3(0, -0.12, 2.12), chamfer: 0.05)
        headlights(root, x: 0.6, y: 0.08, z: -2.11)
        for x in [CGFloat(-0.62), 0.62] {
            let tl = SCNBox(width: 0.3, height: 0.1, length: 0.04, chamferRadius: 0.01)
            let m = mat(0.9, 0.05, 0.05, rough: 0.3)
            m.emission.contents = NSColor(calibratedRed: 0.6, green: 0, blue: 0, alpha: 1)
            tl.materials = [m]
            let n = SCNNode(geometry: tl)
            n.position = SCNVector3(x, 0.1, 2.11)
            root.addChildNode(n)
        }
        return [
            (SCNBox(width: 1.72, height: 0.45, length: 4.2, chamferRadius: 0), SCNVector3(0, 0, 0)),
            (SCNBox(width: 1.5, height: 0.6, length: 1.9, chamferRadius: 0), SCNVector3(0, 0.55, 0.1)),
        ]
    }

    /// Истребитель: обтекаемый корпус, конус носа, сужение к хвосту, фонарь и кили.
    private static func buildJet(_ root: SCNNode, _ s: VehicleSpec) -> [(SCNGeometry, SCNVector3)] {
        let hull = mat(0.52, 0.56, 0.63, rough: 0.32, metal: 0.7)
        let hull2 = mat(0.40, 0.44, 0.50, rough: 0.4, metal: 0.6)
        let darkSteel = mat(0.12, 0.13, 0.14, rough: 0.5, metal: 0.7)

        func add(_ g: SCNGeometry, _ p: SCNVector3, _ e: SCNVector3 = SCNVector3Zero) -> SCNNode {
            let n = SCNNode(geometry: g)
            n.position = p
            n.eulerAngles = e
            root.addChildNode(n)
            return n
        }

        // Обтекаемый корпус: капсула вдоль оси, конус носа и сужение к хвосту.
        let body = SCNCapsule(capRadius: 0.42, height: 4.6)
        body.materials = [hull]
        add(body, SCNVector3(0, 0.30, 0.1), SCNVector3(CGFloat.pi / 2, 0, 0))
        let nose = SCNCone(topRadius: 0.03, bottomRadius: 0.42, height: 1.7)
        nose.materials = [hull]
        add(nose, SCNVector3(0, 0.30, -2.95), SCNVector3(-CGFloat.pi / 2, 0, 0))
        let tailCone = SCNCone(topRadius: 0.24, bottomRadius: 0.42, height: 0.9)
        tailCone.materials = [hull2]
        add(tailCone, SCNVector3(0, 0.30, 2.75), SCNVector3(CGFloat.pi / 2, 0, 0))
        // Фонарь кабины и гребень за ним.
        let canopy = SCNBox(width: 0.46, height: 0.2, length: 1.3, chamferRadius: 0.1)
        canopy.materials = [glass]
        add(canopy, SCNVector3(0, 0.62, -0.9)).categoryBitMask = glassMask
        let spine = SCNBox(width: 0.4, height: 0.12, length: 2.4, chamferRadius: 0.06)
        spine.materials = [hull2]
        add(spine, SCNVector3(0, 0.66, 0.5))
        // Воздухозаборники по бокам.
        for side in [CGFloat(-1), 1] {
            let intake = SCNBox(width: 0.2, height: 0.3, length: 1.3, chamferRadius: 0.06)
            intake.materials = [darkSteel]
            add(intake, SCNVector3(side * 0.45, 0.24, -0.25))
        }
        // Киль и стабилизатор.
        for side in [CGFloat(-1), 1] {
            let fin = SCNBox(width: 0.06, height: 0.8, length: 0.95, chamferRadius: 0.02)
            fin.materials = [hull2]
            add(fin, SCNVector3(side * 0.34, 0.8, 2.25), SCNVector3(0, 0, side * 0.12))
        }
        let stab = SCNBox(width: 2.2, height: 0.055, length: 0.65, chamferRadius: 0.02)
        stab.materials = [hull2]
        add(stab, SCNVector3(0, 0.34, 2.4))
        // Тело для физики — только фюзеляж: крылья не должны цеплять препятствия.
        return [(SCNBox(width: 1.5, height: 0.78, length: 5.8, chamferRadius: 0), SCNVector3(0, 0.3, 0.1))]
    }

    private static func headlights(_ root: SCNNode, x: CGFloat, y: CGFloat, z: CGFloat) {
        for sx in [-x, x] {
            let l = SCNCylinder(radius: 0.12, height: 0.06)
            let lm = mat(1, 0.95, 0.8, rough: 0.2)
            lm.emission.contents = NSColor(calibratedRed: 1, green: 0.95, blue: 0.75, alpha: 1)
            l.materials = [lm]
            let n = SCNNode(geometry: l)
            n.position = SCNVector3(sx, y, z)
            n.eulerAngles.x = .pi / 2
            root.addChildNode(n)
        }
    }
}
