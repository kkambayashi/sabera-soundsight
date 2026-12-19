import AVFoundation
import Foundation

/// Plays synthesized test tones out of the iPhone speaker so the user can test
/// real-world acoustic capture through SABERA's microphones without a second device.
@MainActor
final class TestToneSpeakerPlayer {
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private let format: AVAudioFormat

    init() {
        self.format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!
    }

    /// Plays a peak-normalized test sound at full media speaker volume.
    /// Pass `keepMicSessionActive = true` only when `IPhoneMicAudioSource` is actively recording.
    func play(
        preset: SimulatedSoundPreset,
        durationSeconds: Double = 1.0,
        keepMicSessionActive: Bool = false
    ) throws {
        let session = AVAudioSession.sharedInstance()
        if keepMicSessionActive {
            // Never use .allowBluetoothHFP (AGENTS.md rule 8)
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]
            )
            try session.setActive(true)
            try? session.overrideOutputAudioPort(.speaker)
        } else {
            // Full media playback volume (ignores mute switch, no call-volume attenuation)
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        }

        if engine == nil {
            let newEngine = AVAudioEngine()
            let newPlayer = AVAudioPlayerNode()
            newEngine.attach(newPlayer)
            newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: format)
            newEngine.mainMixerNode.outputVolume = 1.0
            newEngine.prepare()
            try newEngine.start()
            engine = newEngine
            playerNode = newPlayer
        } else if let engine, !engine.isRunning {
            try engine.start()
        }

        guard let playerNode else { return }

        let rawSamples = SimulatedAudioSource.synthesize(
            preset: preset,
            sampleRate: format.sampleRate,
            durationSeconds: durationSeconds,
            noiseAmplitude: 0.0
        )

        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(rawSamples.count)
        ) else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(rawSamples.count)

        let maxAbs = rawSamples.reduce(Float(0)) { max($0, abs($1)) }
        let normGain: Float = maxAbs > 1e-4 ? (0.95 / maxAbs) : 1.0

        if let channel = buffer.floatChannelData?[0] {
            for i in 0..<rawSamples.count {
                channel[i] = max(-0.98, min(0.98, rawSamples[i] * normGain))
            }
        }

        playerNode.stop()
        playerNode.scheduleBuffer(buffer, at: nil, options: [])
        playerNode.play()
    }

    func stop() {
        playerNode?.stop()
        engine?.stop()
        engine = nil
        playerNode = nil
    }
}
