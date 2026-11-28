import AVFoundation

/// Звук полигона, синтезируется на лету (без файлов): мотор, шорох колёс, пробуксовка, удары.
/// Параметры пишет поток рендера SceneKit, читает аудиопоток; для звука редкие «разорванные» чтения не страшны.
final class DriveAudio {
    // Управление (0…1, кроме rpm).
    var rpm: Double = 900
    var throttle: Double = 0
    var rolling: Double = 0      // шорох шин/подвески от скорости
    var slip: Double = 0         // пробуксовка/занос — визг и хруст грунта
    var horn = false
    var muted = false
    var jet: Double = 0          // рёв турбины 0…1

    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var pendingImpact: Double = 0
    private let impactLock = NSLock()

    // Состояние синтеза — только аудиопоток.
    private var phase: Double = 0
    private var smoothRpm: Double = 900
    private var smoothThrottle: Double = 0
    private var smoothRolling: Double = 0
    private var smoothSlip: Double = 0
    private var lp1: Double = 0, lp2: Double = 0, lpNoise: Double = 0, brown: Double = 0, hp: Double = 0
    private var impactEnv: Double = 0, impactPhase: Double = 0, impactLP: Double = 0
    private var seed: UInt32 = 22222
    private var hornEnv: Double = 0, hornPh1: Double = 0, hornPh2: Double = 0
    private var smoothJet: Double = 0, jetLP: Double = 0, jetPh: Double = 0, whinePh: Double = 0
    private var pendingGun = false, pendingRocket = false, pendingBoom: Double = 0
    private var gunEnv: Double = 0, gunT: Double = 0, gunLP: Double = 0
    private var rocketEnv: Double = 0, rocketT: Double = 0, rocketLP: Double = 0, rocketHP: Double = 0
    private var boomEnv: Double = 0, boomT: Double = 0, boomLP: Double = 0

    func start() {
        let format = engine.outputNode.inputFormat(forBus: 0)
        let sr = format.sampleRate > 0 ? format.sampleRate : 48000
        let mono = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        let node = AVAudioSourceNode(format: mono) { [unowned self] _, _, frameCount, abl in
            let buf = UnsafeMutableAudioBufferListPointer(abl)
            guard let out = buf[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.render(out, Int(frameCount), sr)
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: mono)
        engine.mainMixerNode.outputVolume = 0.8
        do { try engine.start() } catch { NSLog("Баранка: звук не запустился: \(error)") }
    }

    func stop() { engine.stop() }

    /// Выстрел пулемёта.
    func gun() { impactLock.lock(); pendingGun = true; impactLock.unlock() }
    /// Пуск ракеты.
    func rocket() { impactLock.lock(); pendingRocket = true; impactLock.unlock() }
    /// Взрыв: 0…1.
    func boom(_ strength: Double) { impactLock.lock(); pendingBoom = max(pendingBoom, strength); impactLock.unlock() }

    /// Удар: 0…1.
    func impact(_ strength: Double) {
        impactLock.lock(); pendingImpact = max(pendingImpact, strength); impactLock.unlock()
    }

    private func noise() -> Double {
        seed = seed &* 1664525 &+ 1013904223
        return Double(seed >> 8) / Double(1 << 24) * 2 - 1
    }

    private func render(_ out: UnsafeMutablePointer<Float>, _ n: Int, _ sr: Double) {
        if impactLock.try() {
            if pendingImpact > 0 { impactEnv = max(impactEnv, pendingImpact); impactPhase = 0; pendingImpact = 0 }
            if pendingGun { gunEnv = 1; gunT = 0; pendingGun = false }
            if pendingRocket { rocketEnv = 1; rocketT = 0; pendingRocket = false }
            if pendingBoom > 0 { boomEnv = max(boomEnv, pendingBoom); boomT = 0; pendingBoom = 0 }
            impactLock.unlock()
        }
        let tRpm = rpm, tThr = throttle, tRoll = rolling, tSlip = slip
        let k = 1 - exp(-1 / (sr * 0.06)) // сглаживание ~60 мс
        for i in 0..<n {
            smoothRpm += (tRpm - smoothRpm) * k
            smoothThrottle += (tThr - smoothThrottle) * k
            smoothRolling += (tRoll - smoothRolling) * k
            smoothSlip += (tSlip - smoothSlip) * k

            // Мотор: 4 цилиндра — вспышки с частотой rpm/30; гармоники + «бубнёж» от неровности вспышек.
            let f = smoothRpm / 30
            phase += f / sr
            if phase > 1 { phase -= 1 }
            let p = phase * 2 * .pi
            var e = sin(p) * 0.55 + sin(2 * p + 0.3) * 0.3 + sin(3 * p + 1.1) * 0.18 + sin(0.5 * p) * 0.22
            e += noise() * (0.08 + 0.25 * smoothThrottle)
            // Фильтр: на газу звук открывается.
            let cut = 0.05 + 0.22 * smoothThrottle + smoothRpm / 60000
            lp1 += (e - lp1) * cut
            lp2 += (lp1 - lp2) * cut
            let engineOut = lp2 * (0.32 + 0.3 * smoothThrottle)

            // Шорох: «коричневый» шум, громче с скоростью.
            let w = noise()
            brown = (brown + w * 0.02) * 0.995
            let rollOut = brown * 2.2 * smoothRolling

            // Пробуксовка: полосовой шум (хруст грунта + шипение).
            lpNoise += (w - lpNoise) * 0.25
            hp += (lpNoise - hp) * 0.02
            let slipOut = (lpNoise - hp) * 0.9 * smoothSlip

            // Удар: короткий хлопок шума + низкий «бум».
            var hit = 0.0
            if impactEnv > 0.001 {
                impactPhase += 1 / sr
                impactLP += (w - impactLP) * 0.15
                hit = (impactLP * 1.4 + sin(2 * .pi * 58 * impactPhase) * 0.9) * impactEnv
                impactEnv *= exp(-1 / (sr * 0.13))
            }

            // Гудок: два «квадратных» тона, как у старого клаксона.
            hornEnv += ((horn ? 1 : 0) - hornEnv) * 0.004
            var hornOut = 0.0
            if hornEnv > 0.001 {
                hornPh1 += 392 / sr; if hornPh1 > 1 { hornPh1 -= 1 }
                hornPh2 += 494 / sr; if hornPh2 > 1 { hornPh2 -= 1 }
                hornOut = ((hornPh1 < 0.5 ? 1 : -1) + (hornPh2 < 0.5 ? 1 : -1)) * 0.11 * hornEnv
            }

            // Турбина: шипящий рёв (шум) с гулом.
            smoothJet += (jet - smoothJet) * k
            var jetOut = 0.0
            if smoothJet > 0.01 {
                jetLP += (w - jetLP) * 0.35
                jetPh += 95 / sr; if jetPh > 1 { jetPh -= 1 }
                // Свист раскручивающейся турбины: тон растёт с мощностью.
                whinePh += (900 + 1900 * smoothJet) / sr; if whinePh > 1 { whinePh -= 1 }
                let whine = sin(2 * .pi * whinePh) * 0.12 + sin(4 * .pi * whinePh) * 0.04
                jetOut = (jetLP * 1.0 + sin(2 * .pi * jetPh) * 0.3 + whine) * smoothJet * 0.9
            }

            // Пулемёт: короткий хлопок шума + щелчок.
            var gunOut = 0.0
            if gunEnv > 0.001 {
                gunT += 1 / sr
                gunLP += (w - gunLP) * 0.5
                gunOut = (gunLP * 1.3 + sin(2 * .pi * 120 * gunT) * 0.8) * gunEnv
                gunEnv *= exp(-1 / (sr * 0.028))
            }
            // Ракета: шипящий «вжух», затихает за полсекунды.
            var rocketOut = 0.0
            if rocketEnv > 0.001 {
                rocketT += 1 / sr
                rocketLP += (w - rocketLP) * 0.3
                rocketHP += (rocketLP - rocketHP) * 0.05
                let attack = min(1, rocketT / 0.03)
                rocketOut = (rocketLP - rocketHP) * 1.6 * rocketEnv * attack
                rocketEnv *= exp(-1 / (sr * 0.45))
            }
            // Взрыв: удар, раскатистый низкий гул и треск.
            var boomOut = 0.0
            if boomEnv > 0.001 {
                boomT += 1 / sr
                boomLP += (w - boomLP) * 0.04
                let thump = sin(2 * .pi * (38 + 30 * exp(-boomT * 6)) * boomT) * exp(-boomT * 3)
                boomOut = (boomLP * 5 + thump * 1.4 + w * 0.3 * exp(-boomT * 12)) * boomEnv
                boomEnv *= exp(-1 / (sr * 0.7))
            }

            let s = engineOut + rollOut + slipOut + hit + hornOut + jetOut + gunOut + rocketOut + boomOut
            out[i] = muted ? 0 : Float(tanh(s * 1.2) * 0.9)
        }
    }
}
