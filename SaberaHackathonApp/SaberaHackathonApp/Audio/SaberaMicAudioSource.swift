import Foundation

/// Converts SABERA SDK 16 kHz mono PCM16 LE chunks (640 bytes = 320 samples / 20 ms)
/// into normalized Float (-1.0 ... 1.0) sample frames via `AudioFrameSource`.
final class SaberaMicAudioSource: AudioFrameSource {
    let sampleRate: Double = 16_000
    private(set) var isRunning = false
    var onSamples: (@Sendable ([Float]) -> Void)?

    private let startStream: @MainActor () -> Void
    private let stopStream: @MainActor () -> Void
    private let registerPcmHandler: @MainActor ((@Sendable (Data) -> Void)?) -> Void

    init(
        startStream: @escaping @MainActor () -> Void,
        stopStream: @escaping @MainActor () -> Void,
        registerPcmHandler: @escaping @MainActor ((@Sendable (Data) -> Void)?) -> Void
    ) {
        self.startStream = startStream
        self.stopStream = stopStream
        self.registerPcmHandler = registerPcmHandler
    }

    func start() throws {
        guard !isRunning else { return }
        isRunning = true

        let callback = onSamples
        Task { @MainActor [registerPcmHandler, startStream] in
            registerPcmHandler { data in
                let floats = Self.pcm16LeToNormalizedFloats(data)
                if !floats.isEmpty {
                    callback?(floats)
                }
            }
            startStream()
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        Task { @MainActor [registerPcmHandler, stopStream] in
            registerPcmHandler(nil)
            stopStream()
        }
    }

    /// Decodes little-endian signed 16-bit PCM bytes into normalized [-1.0, 1.0] floats.
    static func pcm16LeToNormalizedFloats(_ data: Data) -> [Float] {
        let sampleCount = data.count / 2
        guard sampleCount > 0 else { return [] }

        var output = [Float](repeating: 0, count: sampleCount)
        let scale: Float = 1.0 / 32_768.0

        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<sampleCount {
                let lo = UInt16(base[i * 2])
                let hi = UInt16(base[i * 2 + 1])
                let sample = Int16(bitPattern: lo | (hi << 8))
                output[i] = Float(sample) * scale
            }
        }
        return output
    }
}
