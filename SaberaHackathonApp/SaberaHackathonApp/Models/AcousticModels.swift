import Foundation

/// Geometric icon displayed on the 576x360 monochrome green HUD when a sound slot is detected.
enum SoundIconKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case circle
    case triangle
    case doubleFrame

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .circle: return "Circle"
        case .triangle: return "Triangle"
        case .doubleFrame: return "Double Frame"
        }
    }

    var sfSymbolName: String {
        switch self {
        case .circle: return "circle.circle"
        case .triangle: return "exclamationmark.triangle"
        case .doubleFrame: return "square.on.square"
        }
    }

    var asciiGlyph: String {
        switch self {
        case .circle: return "(O)"
        case .triangle: return "/!\\"
        case .doubleFrame: return "[#]"
        }
    }
}

/// Registered acoustic fingerprint template slot.
struct SoundSlot: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var label: String
    var iconKind: SoundIconKind
    /// Sequence of 24-band log-energy feature vectors captured during enrollment.
    var templateFrames: [[Float]]
    /// Reserved for Stage 2 negative-example suppression.
    var isNegative: Bool

    init(
        id: UUID = UUID(),
        label: String,
        iconKind: SoundIconKind = .circle,
        templateFrames: [[Float]] = [],
        isNegative: Bool = false
    ) {
        self.id = id
        self.label = label
        self.iconKind = iconKind
        self.templateFrames = templateFrames
        self.isNegative = isNegative
    }

    var isRegistered: Bool {
        !templateFrames.isEmpty
    }
}

/// Confirmed sound match emitted by `DetectionStateMachine`.
struct DetectionEvent: Identifiable, Equatable, Sendable {
    let id: UUID
    let slotId: UUID
    let label: String
    let iconKind: SoundIconKind
    let confidence: Float
    let timestamp: Date

    init(
        id: UUID = UUID(),
        slotId: UUID,
        label: String,
        iconKind: SoundIconKind = .circle,
        confidence: Float,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.slotId = slotId
        self.label = label
        self.iconKind = iconKind
        self.confidence = confidence
        self.timestamp = timestamp
    }
}

/// Shared DSP, matching, and state-machine parameters for Stage 0 MVP.
struct AcousticConfig: Equatable, Codable, Sendable {
    var sampleRate: Double = 16_000
    var fftSize: Int = 512
    var hopSize: Int = 256
    var bandCount: Int = 24
    /// Recording duration when enrolling a new sound slot. Leading/trailing silence is trimmed afterwards,
    /// so a longer window only gives the user more time between pressing record and making the sound.
    var recordDurationSeconds: Double = 2.0
    /// Cosine similarity threshold (0.0 ... 1.0).
    var similarityThreshold: Float = 0.78
    /// Minimum signal RMS to evaluate matching (prevents silence from matching).
    var minSignalRms: Float = 0.008
    /// Number of consecutive matching frames required before firing an alert.
    var consecutiveHits: Int = 3
    /// Per-slot cooldown interval to prevent duplicate triggers.
    var cooldownSeconds: TimeInterval = 3.0
    /// How long the detected HUD overlay stays visible before auto-returning to Idle.
    var alertDisplaySeconds: TimeInterval = 3.0
}
