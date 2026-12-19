import Foundation

/// Selectable audio input source for live monitoring & enrollment.
enum AudioInputSourceKind: String, CaseIterable, Identifiable, Sendable {
    case saberaMic = "SABERA Mic"
    case iPhoneMic = "iPhone Mic"
    case simulator = "Simulated"

    var id: String { rawValue }
}

/// Common protocol for streaming normalized mono float audio (-1.0 ... 1.0) at 16 kHz.
/// Stage 1/2 processors can subscribe transparently regardless of hardware or mock backend.
protocol AudioFrameSource: AnyObject {
    var sampleRate: Double { get }
    var isRunning: Bool { get }
    var onSamples: (@Sendable ([Float]) -> Void)? { get set }

    func start() throws
    func stop()
}
