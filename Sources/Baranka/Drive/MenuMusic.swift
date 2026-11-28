import AVFoundation

/// Фоновая музыка меню в духе гонок начала 2000-х — синтезируется на лету, без файлов.
/// 140 ударов в минуту, ля минор: бочка «на каждую долю», хэт на слабые, малый на 2 и 4,
/// октавный бас и арпеджио по аккордам Am – F – C – G, мягкий пэд.
final class MenuMusic {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var started = false
    /// Громкость к которой плавно идём (0 — тишина).
    var target: Double = 0

    // Состояние синтеза — только аудиопоток.
    private var t: Double = 0
    private var vol: Double = 0
    private var bassPh: Double = 0, leadPh: Double = 0, padPh: [Double] = [0, 0, 0, 0]
    private var lp: Double = 0, leadLP: Double = 0, hatHP: Double = 0, hatPrev: Double = 0
    private var seed: UInt32 = 1234

    private let bpm: Double = 140
    // Аккорды по тактам: корень и три ноты (MIDI).
    private let chords: [[Int]] = [[57, 60, 64, 69], [53, 57, 60, 65], [48, 52, 55, 60], [55, 59, 62, 67]]
    private let arp = [0, 1, 2, 3, 2, 1, 2, 3, 0, 1, 2, 3, 2, 3, 2, 1]

    func start() {
        guard !started else { return }
        started = true
        let format = engine.outputNode.inputFormat(forBus: 0)
        let sr = format.sampleRate > 0 ? format.sampleRate : 48000
        let mono = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        let node = AVAudioSourceNode(format: mono) { [unowned self] _, _, frames, abl in
            let buf = UnsafeMutableAudioBufferListPointer(abl)
            guard let out = buf[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.render(out, Int(frames), sr)
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: mono)
        engine.mainMixerNode.outputVolume = 0.55
        do { try engine.start() } catch { NSLog("Баранка: музыка не запустилась: \(error)") }
    }

    func stop() { engine.stop(); started = false }

    private func noise() -> Double {
        seed = seed &* 1664525 &+ 1013904223
        return Double(seed >> 8) / Double(1 << 24) * 2 - 1
    }

    private func freq(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }

    private func render(_ out: UnsafeMutablePointer<Float>, _ n: Int, _ sr: Double) {
        let beat = 60 / bpm
        let sixteenth = beat / 4
        let tgt = target
        for i in 0..<n {
            vol += (tgt - vol) * 0.00004
            if vol < 0.0005 && tgt == 0 { out[i] = 0; continue }
            t += 1 / sr
            let bar = Int(t / (beat * 4)) % 4
            let chord = chords[bar]
            let inBeat = t.truncatingRemainder(dividingBy: beat)
            let step = Int(t / sixteenth) % 16
            let inStep = t.truncatingRemainder(dividingBy: sixteenth)
            let beatIndex = Int(t / beat) % 4

            // Бочка: синус с падающим тоном.
            let kEnv = exp(-inBeat * 18)
            let kick = sin(2 * .pi * (48 * inBeat + 110 * (1 - exp(-inBeat * 30)) / 30)) * kEnv * 0.9

            // Малый на 2 и 4: шум с коротким хвостом.
            let w = noise()
            var snare = 0.0
            if beatIndex == 1 || beatIndex == 3 { snare = w * exp(-inBeat * 22) * 0.45 }

            // Хэт на слабые шестнадцатые (верхние частоты шума).
            hatHP = 0.6 * (hatHP + w - hatPrev); hatPrev = w
            let hatGain = step % 2 == 1 ? 0.22 : (step % 4 == 2 ? 0.35 : 0.0)
            let hat = hatHP * exp(-inStep * 60) * hatGain

            // Бас: октавы на восьмые, «пила» через фильтр.
            let bassNote = chord[0] - 24 + ((step / 2) % 2 == 1 ? 12 : 0)
            bassPh += freq(bassNote) / sr; if bassPh > 1 { bassPh -= 1 }
            let saw = bassPh * 2 - 1
            lp += (saw - lp) * 0.08
            let bassEnv = 0.55 + 0.45 * exp(-inStep * 8)
            let bass = lp * bassEnv * 0.5

            // Арпеджио: квадрат по нотам аккорда шестнадцатыми, на октаву вверх.
            let leadNote = chord[arp[step]] + 12
            leadPh += freq(leadNote) / sr; if leadPh > 1 { leadPh -= 1 }
            let sq = leadPh < 0.5 ? 1.0 : -1.0
            leadLP += (sq - leadLP) * 0.2
            let lead = leadLP * exp(-inStep * 10) * 0.16

            // Пэд: три ноты аккорда мягкой «пилой».
            var pad = 0.0
            for k in 1...3 {
                padPh[k] += freq(chord[k]) * 1.003 / sr; if padPh[k] > 1 { padPh[k] -= 1 }
                pad += sin(2 * .pi * padPh[k]) * 0.6 + (padPh[k] * 2 - 1) * 0.15
            }
            pad *= 0.05

            let mix = kick + snare + hat + bass + lead + pad
            out[i] = Float(tanh(mix * 0.9) * vol)
        }
    }
}
