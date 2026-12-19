import Foundation
import os

/// Synthesized test sound presets for Simulator verification and live venue backup.
enum SimulatedSoundPreset: String, CaseIterable, Identifiable, Sendable {
    case electronicBeep = "Beep (2k/4kHz)"
    case timerChime = "Chime (C-E-G)"
    case doorAlarm = "Alarm (880/1320Hz)"
    case broadbandNoise = "Noise Burst"

    var id: String { rawValue }

    var suggestedLabel: String {
        switch self {
        case .electronicBeep: return "BEEP"
        case .timerChime: return "CHIME"
        case .doorAlarm: return "ALARM"
        case .broadbandNoise: return "NOISE"
        }
    }

    var suggestedIcon: SoundIconKind {
        switch self {
        case .electronicBeep: return .circle
        case .timerChime: return .doubleFrame
        case .doorAlarm: return .triangle
        case .broadbandNoise: return .circle
        }
    }
}

/// Real-time mock `AudioFrameSource` generating 16 kHz mono audio in 20 ms (320-sample) chunks.
/// Supports injecting multi-tone chimes/beeps plus configurable background noise.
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
    func trigger(preset: SimulatedSoundPreset, durationSeconds: Double = 0.9, extraNoise: Float = 0.01) {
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

    /// Pure deterministic synthesizer usable both for live playback and unit tests.
    static func synthesize(
        preset: SimulatedSoundPreset,
        sampleRate: Double = 16_000,
        durationSeconds: Double = 0.9,
        noiseAmplitude: Float = 0.01
    ) -> [Float] {
        let totalSamples = max(512, Int(sampleRate * durationSeconds))
        var out = [Float](repeating: 0, count: totalSamples)
        var rng: UInt64 = 0x517CC1B727220A95

        func nextNoise() -> Float {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let u = Float((rng >> 33) & 0x7FFFFFFF) / Float(0x7FFFFFFF)
            return (u * 2.0 - 1.0) * noiseAmplitude
        }

        let twoPi = 2.0 * Double.pi

        for i in 0..<totalSamples {
            let t = Double(i) / sampleRate
            let progress = Double(i) / Double(totalSamples)
            let fadeIn = min(1.0, t / 0.015)
            let fadeOut = min(1.0, (durationSeconds - t) / 0.025)
            let env = Float(max(0, min(fadeIn, fadeOut)))

            let signal: Float
            switch preset {
            case .electronicBeep:
                // Double-pulse electronic beep (2000 Hz + 4000 Hz harmonic)
                let pulseGate: Float = (progress < 0.42 || (progress > 0.54 && progress < 0.96)) ? 1.0 : 0.05
                let s1 = sin(twoPi * 2000.0 * t)
                let s2 = 0.45 * sin(twoPi * 4000.0 * t)
                signal = Float(s1 + s2) * 0.42 * pulseGate * env

            case .timerChime:
                // Three-step ascending chime (C5 -> E5 -> G5 with gentle decay)
                let freq: Double
                let localT: Double
                if progress < 0.33 {
                    freq = 523.25
                    localT = t
                } else if progress < 0.66 {
                    freq = 659.25
                    localT = t - durationSeconds * 0.33
                } else {
                    freq = 783.99
                    localT = t - durationSeconds * 0.66
                }
                let decay = Float(exp(-localT * 4.0))
                let fundamental = sin(twoPi * freq * t)
                let harmonic = 0.35 * sin(twoPi * (freq * 2.0) * t)
                signal = Float(fundamental + harmonic) * 0.5 * decay * env

            case .doorAlarm:
                // Alternating two-tone buzzer (880 Hz / 1320 Hz every 150 ms)
                let cycle = Int(t / 0.15) % 2
                let freq = cycle == 0 ? 880.0 : 1320.0
                let s1 = sin(twoPi * freq * t)
                let s2 = 0.3 * sin(twoPi * freq * 3.0 * t)
                signal = Float(s1 + s2) * 0.42 * env

            case .broadbandNoise:
                // White noise burst (for false-positive rejection testing)
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let u = Float((rng >> 33) & 0x7FFFFFFF) / Float(0x7FFFFFFF)
                signal = (u * 2.0 - 1.0) * 0.35 * env
            }

            out[i] = max(-1.0, min(1.0, signal + nextNoise()))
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
