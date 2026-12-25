import AVFoundation
import SnowCore

/// All sound is synthesised: continuous wind and carving, plus short effects.
@MainActor
final class AudioEngine {
    enum Effect: CaseIterable { case tick, go, jump, land, crash, fish, finish, power, whoosh }

    /// Written by the game, read by the audio thread. Single aligned floats, smoothed on read.
    private final class Levels: @unchecked Sendable { var wind: Float = 0, carve: Float = 0, bright: Float = 0.1, ice: Float = 0 }

    private let engine = AVAudioEngine(), levels = Levels()
    private var players: [AVAudioPlayerNode] = [], next = 0, buffers: [Effect: AVAudioPCMBuffer] = [:]
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    init() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        #endif
        _ = source()
        for _ in 0..<6 { let p = AVAudioPlayerNode(); engine.attach(p); try? engine.connectNode(p, to: engine.mainMixerNode, format: format); players.append(p) }
        for e in Effect.allCases { buffers[e] = render(e) }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.start() }
        }
        start()
    }

    func start() { if !engine.isRunning { try? engine.start() }; if engine.isRunning { players.forEach { try? $0.playAudio() } } }
    func stop() { engine.pause() }

    func update(speed: Float, slip: Float, ice: Float, airborne: Bool) {
        let s = clamp(speed / 32, 0, 1)
        levels.wind = s * s * 0.30 + s * 0.03
        levels.bright = 0.03 + s * 0.16
        levels.carve = airborne ? 0 : min(1, speed / 9) * (0.035 + min(slip, 9) * 0.030)
        levels.ice = ice
    }

    func play(_ e: Effect, volume: Float = 1) {
        guard engine.isRunning, let b = buffers[e] else { return }
        let p = players[next]; next = (next + 1) % players.count
        p.stop(); p.volume = volume; p.scheduleBuffer(b); try? p.playAudio()
    }

    private func source() -> AVAudioSourceNode {
        let levels = self.levels
        let node = Self.makeSource(format, levels)
        engine.attach(node); try? engine.connectNode(node, to: engine.mainMixerNode, format: format)
        return node
    }

    nonisolated private static func makeSource(_ format: AVAudioFormat, _ levels: Levels) -> AVAudioSourceNode {
        var seed: UInt32 = 12345, low: Float = 0, low2: Float = 0, hiss: Float = 0, wind: Float = 0, carve: Float = 0, bright: Float = 0.1, phase: Float = 0
        return AVAudioSourceNode(format: format) { _, _, frames, list in
            let out = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self)
            let tw = levels.wind, tc = levels.carve, tb = levels.bright, ice = levels.ice
            for i in 0..<Int(frames) {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let white = Float(Int32(bitPattern: seed)) / Float(Int32.max)
                wind += (tw - wind) * 0.0004; carve += (tc - carve) * 0.0016; bright += (tb - bright) * 0.0004
                phase += 0.000021; if phase > 1 { phase -= 1 }
                low += (white - low) * bright; low2 += (low - low2) * bright
                hiss += (white - hiss) * (0.32 - 0.18 * ice)
                let gust = 1 + 0.25 * sinf(phase * 6.2832) * sinf(phase * 18.85)
                out[i] = tanhf(low2 * wind * gust * 3.4 + (white - hiss) * carve * (0.55 - 0.3 * ice))
            }
            return noErr
        }
    }

    private func render(_ e: Effect) -> AVAudioPCMBuffer {
        let rate: Float = 44_100
        func make(_ seconds: Float, _ f: (Float, Float) -> Float) -> AVAudioPCMBuffer {
            let n = Int(seconds * rate), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            b.frameLength = AVAudioFrameCount(n)
            for i in 0..<n {
                let t = Float(i) / rate, edge = min(1, Float(n - i) / 400) * min(1, Float(i) / 60)
                b.floatChannelData![0][i] = f(t, Float.random(in: -1...1)) * edge
            }
            return b
        }
        func bell(_ t: Float, _ f: Float, _ start: Float, _ decay: Float) -> Float {
            guard t >= start else { return 0 }
            let u = t - start
            return (sin(2 * .pi * f * u) + 0.35 * sin(2 * .pi * f * 2.01 * u) * exp(-u * 9) + 0.12 * sin(2 * .pi * f * 3.98 * u) * exp(-u * 16)) * exp(-u * decay)
        }
        var lp: Float = 0
        switch e {
        case .tick: return make(0.25) { t, _ in bell(t, 660, 0, 16) * 0.3 }
        case .go: return make(0.7) { t, _ in (bell(t, 990, 0, 6) + bell(t, 1320, 0, 7)) * 0.22 }
        case .fish: return make(0.5) { t, _ in (bell(t, 1174.7, 0, 13) + bell(t, 1760, 0.055, 9)) * 0.17 }
        case .jump: return make(0.3) { t, w in lp += (w - lp) * (0.08 + t * 0.9); return lp * exp(-t * 11) * 0.8 + sin(2 * .pi * (190 * t + 330 * t * t)) * exp(-t * 13) * 0.16 }
        case .land: return make(0.4) { t, w in lp += (w - lp) * 0.10; return sin(2 * .pi * (85 * t - 60 * t * t)) * exp(-t * 15) * 0.8 + lp * exp(-t * 9) * 1.5 }
        case .crash: return make(0.6) { t, w in lp += (w - lp) * 0.24; return sin(2 * .pi * (120 * t - 70 * t * t)) * exp(-t * 11) * 0.8 + lp * exp(-t * 7) * 1.3 }
        case .power: return make(0.8) { t, _ in [587.33, 880, 1174.7].enumerated().reduce(Float(0)) { $0 + bell(t, $1.element, Float($1.offset) * 0.06, 7) } * 0.16 }
        case .whoosh: return make(0.45) { t, w in lp += (w - lp) * (0.05 + 0.5 * sin(min(1, t / 0.45) * .pi)); return lp * sin(min(1, t / 0.45) * .pi) * 0.35 }
        case .finish: return make(1.8) { t, _ in [523.25, 659.25, 783.99, 1046.5].enumerated().reduce(Float(0)) { $0 + bell(t, $1.element, Float($1.offset) * 0.11, 3) } * 0.15 }
        }
    }
}
