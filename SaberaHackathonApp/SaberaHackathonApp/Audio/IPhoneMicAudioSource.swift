import AVFoundation
import Foundation

/// Captures live audio from the iPhone built-in microphone and resamples it to 16 kHz mono Float.
/// Useful for enrolling sounds near the target appliance or as a venue fallback.
final class IPhoneMicAudioSource: AudioFrameSource {
    let sampleRate: Double = 16_000
    private(set) var isRunning = false
    var onSamples: (@Sendable ([Float]) -> Void)?

    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private let targetFormat: AVAudioFormat

    init() {
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!
    }

    func start() throws {
        guard !isRunning else { return }

        // Always record from the iPhone's built-in mic. Target users often wear Bluetooth earphones:
        // allowing HFP would capture from the earphone mic and drop their audio to call quality.
        // A2DP + mixWithOthers keeps their music playing in full quality while we listen.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]
        )
        if let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try session.setPreferredInput(builtInMic)
        }
        try session.setActive(true)

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "IPhoneMicAudioSource",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "iPhone マイクのオーディオフォーマットを取得できませんでした"]
            )
        }

        let audioConverter = AVAudioConverter(from: inputFormat, to: targetFormat)
        self.converter = audioConverter
        let callback = self.onSamples
        let outFormat = self.targetFormat
        let ratio = outFormat.sampleRate / inputFormat.sampleRate

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            guard let audioConverter else { return }
            let estimatedFrames = max(1, AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32)
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: estimatedFrames) else {
                return
            }

            var hasProvidedInput = false
            var conversionError: NSError?
            let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
                if hasProvidedInput {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                hasProvidedInput = true
                outStatus.pointee = .haveData
                return buffer
            }

            let status = audioConverter.convert(to: outBuffer, error: &conversionError, withInputFrom: inputBlock)
            guard status != .error, conversionError == nil,
                  let channelData = outBuffer.floatChannelData?[0] else {
                return
            }

            let frameCount = Int(outBuffer.frameLength)
            if frameCount > 0 {
                let samples = Array(UnsafeBufferPointer(start: channelData, count: frameCount))
                callback?(samples)
            }
        }

        audioEngine.prepare()
        try audioEngine.start()
        self.engine = audioEngine
        self.isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        converter = nil
        isRunning = false
    }

    deinit {
        stop()
    }
}
