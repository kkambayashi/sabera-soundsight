import Foundation
import os

/// Synthesized life-sound presets for speaker playback, Simulator verification, and live venue backup.
enum SimulatedSoundPreset: String, CaseIterable, Identifiable, Sendable {
    case timerChime = "インターホン"
    case electronicBeep = "スマホ通知音"
    case doorAlarm = "キッチンタイマー"
    case broadbandNoise = "拍手・雑音"

    var id: String { rawValue }

    var suggestedLabel: String {
        switch self {
        case .timerChime: return "インターホン"
        case .electronicBeep: return "スマホ通知"
        case .doorAlarm: return "キッチンタイマー"
        case .broadbandNoise: return "周囲の雑音"
        }
    }

    var suggestedIcon: SoundIconKind {
        switch self {
        case .timerChime: return .doorbell
        case .electronicBeep: return .notification
        case .doorAlarm: return .timer
        case .broadbandNoise: return .voiceCall
        }
    }
}

/// Real-time mock `AudioFrameSource` generating 16 kHz mono audio in 20 ms (320-sample) chunks.
/// Supports injecting realistic doorbell / notification / timer sounds plus configurable background noise.
final class SimulatedAudioSource: AudioFrameSource, @unchecked Sendable {
    let sampleRate: Double = 16_000
    private let chunkSize: Int = 320 // 20 ms at 16 kHz (matches SABERA SDK chunk cadence)
    private(set) var isRunning = false
    var onSamples: (@Sendable ([Float]) -> Void)?

    private let queue = DispatchQueue(label: "com.sabera.acoustic.sim-audio", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var lock = os_unfair_lock_s()

    /// Constant low-level ambient noise floor amplitude (0.0 ... 0.15).
    private var ambientNoiseLevelStorage: Float = 0.004
    private var queuedSignal: [Float] = []
    private var queuedReadOffset: Int = 0
    private var noiseSeed: UInt64 = 0x9E3779B97F4A7C15

    var ambientNoiseLevel: Float {
        get {
            os_unfair_lock_lock(&lock)
            defer { os_unfair_lock_unlock(&lock) }
            return ambientNoiseLevelStorage
        }
        set {
            os_unfair_lock_lock(&lock)
            defer { os_unfair_lock_unlock(&lock) }
            ambientNoiseLevelStorage = max(0, min(0.2, newValue))
        }
    }

    func start() throws {
        guard !isRunning else { return }
        isRunning = true

        let sourceTimer = DispatchSource.makeTimerSource(queue: queue)
        sourceTimer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(2))
        sourceTimer.setEventHandler { [weak self] in
            self?.emitNextChunk()
        }
        timer = sourceTimer
        sourceTimer.resume()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.cancel()
        timer = nil
    }

    /// Injects a synthesized preset sound into the live audio stream.
    func trigger(preset: SimulatedSoundPreset, durationSeconds: Double = 1.0, extraNoise: Float = 0.01) {
        let samples = Self.synthesize(
            preset: preset,
            sampleRate: sampleRate,
            durationSeconds: durationSeconds,
            noiseAmplitude: extraNoise
        )
        os_unfair_lock_lock(&lock)
        queuedSignal = samples
        queuedReadOffset = 0
        os_unfair_lock_unlock(&lock)
    }

    /// Pure deterministic synthesizer for realistic household sounds usable for speaker playback & unit tests.
    static func synthesize(
        preset: SimulatedSoundPreset,
        sampleRate: Double = 16_000,
        durationSeconds: Double = 1.0,
        noiseAmplitude: Float = 0.01
    ) -> [Float] {
        let totalSamples = max(512, Int(sampleRate * durationSeconds))
        var out = [Float](repeating: 0, count: totalSamples)
        var rng: UInt64 = 0x517CC1B727220A95

        func nextUnitNoise() -> Float {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let u = Float((rng >> 33) & 0x7FFFFFFF) / Float(0x7FFFFFFF)
            return u * 2.0 - 1.0
        }

        let twoPi = 2.0 * Double.pi

        for i in 0..<totalSamples {
            let t = Double(i) / sampleRate
            let fadeIn = min(1.0, t / 0.006)
            let fadeOut = min(1.0, (durationSeconds - t) / 0.025)
            let globalEnv = Float(max(0, min(fadeIn, fadeOut)))

            let signal: Float
            switch preset {
            case .timerChime:
                // Classic Japanese home intercom chime ("Pin-Pon!": E5 659.25 Hz -> C5 523.25 Hz)
                let split = durationSeconds * 0.38
                var value: Double = 0
                // Note 1 ("Pin" - E5) decays smoothly into Note 2
                let t1 = t
                let env1 = exp(-t1 * 4.2) * min(1.0, t1 / 0.005)
                let f1 = 659.25
                value += env1 * (
                    sin(twoPi * f1 * t1)
                    + 0.38 * sin(twoPi * (f1 * 2.0) * t1) * exp(-t1 * 6.0)
                    + 0.14 * sin(twoPi * (f1 * 2.756) * t1) * exp(-t1 * 12.0)
                )
                // Note 2 ("Pon" - C5) strikes at `split`
                if t >= split {
                    let t2 = t - split
                    let env2 = exp(-t2 * 3.0) * min(1.0, t2 / 0.005)
                    let f2 = 523.25
                    value += env2 * (
                        sin(twoPi * f2 * t2)
                        + 0.36 * sin(twoPi * (f2 * 2.0) * t2) * exp(-t2 * 5.0)
                        + 0.12 * sin(twoPi * (f2 * 2.756) * t2) * exp(-t2 * 10.0)
                    )
                }
                signal = Float(value * 0.42) * globalEnv

            case .electronicBeep:
                // Crisp smartphone notification sound ("Te-ron!": A5 880 Hz -> E6 1318.5 Hz)
                let split = durationSeconds * 0.22
                var value: Double = 0
                if t < split + 0.18 {
                    let env1 = exp(-t * 14.0) * min(1.0, t / 0.004)
                    let f1 = 880.0
                    value += env1 * (sin(twoPi * f1 * t) + 0.28 * sin(twoPi * (f1 * 2.0) * t))
                }
                if t >= split {
                    let t2 = t - split
                    let env2 = exp(-t2 * 6.5) * min(1.0, t2 / 0.004)
                    let f2 = 1318.51
                    value += env2 * (
                        sin(twoPi * f2 * t2)
                        + 0.30 * sin(twoPi * (f2 * 2.0) * t2) * exp(-t2 * 9.0)
                        + 0.12 * sin(twoPi * (f2 * 3.0) * t2) * exp(-t2 * 14.0)
                    )
                }
                signal = Float(value * 0.48) * globalEnv

            case .doorAlarm:
                // Electronic kitchen timer ("Pi-Pi-Pi-Pi!": crisp 2850 Hz piezo pulses)
                let cycle = 0.14
                let inCycle = t.truncatingRemainder(dividingBy: cycle)
                let isPulse = t < min(durationSeconds - 0.03, cycle * 4.0) && inCycle < 0.075
                if isPulse {
                    let attack = min(1.0, inCycle / 0.003)
                    let release = min(1.0, (0.075 - inCycle) / 0.005)
                    let pEnv = max(0, min(attack, release))
                    let f = 2850.0
                    let piezo = sin(twoPi * f * t)
                        + 0.32 * sin(twoPi * (f * 2.0) * t)
                        + 0.18 * sin(twoPi * (f * 3.0) * t)
                    signal = Float(piezo * 0.38 * pEnv) * globalEnv
                } else {
                    signal = 0
                }

            case .broadbandNoise:
                // Double hand-clap bursts + ambient chatter noise (for false-positive rejection tests)
                let clap1 = exp(-max(0, t - 0.15) * 45.0) * (t >= 0.15 ? 1.0 : 0.0)
                let clap2 = exp(-max(0, t - 0.48) * 45.0) * (t >= 0.48 ? 1.0 : 0.0)
                let burstEnv = Float(max(clap1, clap2))
                let clapNoise = nextUnitNoise() * (0.45 * burstEnv + 0.08)
                signal = clapNoise * globalEnv
            }

            let ambient = nextUnitNoise() * noiseAmplitude
            out[i] = max(-1.0, min(1.0, signal + ambient))
        }

        return out
    }

    private func emitNextChunk() {
        var chunk = [Float](repeating: 0, count: chunkSize)

        os_unfair_lock_lock(&lock)
        let noiseLevel = ambientNoiseLevelStorage
        for i in 0..<chunkSize {
            noiseSeed = noiseSeed &* 6364136223846793005 &+ 1442695040888963407
            let u = Float((noiseSeed >> 33) & 0x7FFFFFFF) / Float(0x7FFFFFFF)
            var value = (u * 2.0 - 1.0) * noiseLevel

            if queuedReadOffset < queuedSignal.count {
                value += queuedSignal[queuedReadOffset]
                queuedReadOffset += 1
            }
            chunk[i] = max(-1.0, min(1.0, value))
        }
        if queuedReadOffset >= queuedSignal.count && !queuedSignal.isEmpty {
            queuedSignal.removeAll(keepingCapacity: true)
            queuedReadOffset = 0
        }
        os_unfair_lock_unlock(&lock)

        onSamples?(chunk)
    }

    deinit {
        stop()
    }
}
