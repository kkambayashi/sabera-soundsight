import Foundation

/// Notification icon displayed on the 576x360 monochrome green HUD and iPhone notification banner.
enum SoundIconKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case doorbell
    case notification
    case timer
    case voiceCall
    /// Any other enrolled sound (claps, test noise, ...).
    case generic

    // Backwards-compatible aliases used by earlier stages and unit tests.
    static let doubleFrame: SoundIconKind = .doorbell
    static let circle: SoundIconKind = .notification
    static let triangle: SoundIconKind = .timer

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .doorbell: return "インターホン"
        case .notification: return "スマホ通知"
        case .timer: return "タイマー"
        case .voiceCall: return "呼びかけ"
        case .generic: return "その他の音"
        }
    }

    var sfSymbolName: String {
        switch self {
        case .doorbell: return "bell.and.waves.left.and.right.fill"
        case .notification: return "iphone.radiowaves.left.and.right"
        case .timer: return "timer"
        case .voiceCall: return "person.wave.2.fill"
        case .generic: return "waveform"
        }
    }

    /// Short 1-line description shown below the title on both the glasses HUD and iPhone notification banner.
    var notificationSubtitle: String {
        switch self {
        case .doorbell: return "玄関チャイムを検知"
        case .notification: return "通知・着信音を検知"
        case .timer: return "アラーム音を検知"
        case .voiceCall: return "呼びかけの声を検知"
        case .generic: return "登録した音を検知"
        }
    }

    var asciiGlyph: String {
        switch self {
        case .doorbell: return "[BELL]"
        case .notification: return "[MSG]"
        case .timer: return "[TIME]"
        case .voiceCall: return "[CALL]"
        case .generic: return "[SND]"
        }
    }
}

/// Registered acoustic fingerprint template slot.
struct SoundSlot: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var label: String
    var iconKind: SoundIconKind
    /// Sequence of 24-band feature vectors used for matching (noise-compensated when Stage 1 NoiseProfile is active).
    var templateFrames: [[Float]]
    /// Raw 24-band log-energy frames captured during enrollment so templates can be rebuilt
    /// immediately if the user re-calibrates or toggles the Stage 1 noise profile.
    var rawTemplateFrames: [[Float]]
    /// Reserved for Stage 2 negative-example suppression.
    var isNegative: Bool

    init(
        id: UUID = UUID(),
        label: String,
        iconKind: SoundIconKind = .circle,
        templateFrames: [[Float]] = [],
        rawTemplateFrames: [[Float]] = [],
        isNegative: Bool = false
    ) {
        self.id = id
        self.label = label
        self.iconKind = iconKind
        self.templateFrames = templateFrames
        self.rawTemplateFrames = rawTemplateFrames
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

/// Shared DSP, matching, Stage 1 noise-resilience, and state-machine parameters.
struct AcousticConfig: Equatable, Codable, Sendable {
    var sampleRate: Double = 16_000
    var fftSize: Int = 512
    var hopSize: Int = 256
    var bandCount: Int = 24
    /// Recording duration when enrolling a new sound slot. Leading/trailing silence is trimmed afterwards,
    /// so a longer window only gives the user more time between pressing record and making the sound.
    var recordDurationSeconds: Double = 2.0
    /// Cosine similarity threshold (0.0 ... 1.0).
    /// 0.74 / 3 hits: with the auto noise floor this gave 0 false alarms and 0 misses in synthetic venue tests,
    /// and stays closer to Stage 0 (0.78) when Stage 1 is switched off.
    var similarityThreshold: Float = 0.74
    /// Minimum signal RMS to evaluate matching (prevents silence from matching).
    var minSignalRms: Float = 0.006
    /// Number of consecutive matching frames required before firing an alert.
    var consecutiveHits: Int = 3
    /// Per-slot cooldown interval to prevent duplicate triggers.
    var cooldownSeconds: TimeInterval = 3.0
    /// How long the detected HUD overlay stays visible before auto-returning to Idle.
    var alertDisplaySeconds: TimeInterval = 3.0

    // MARK: - Stage 1 (Venue Noise Mitigation — toggleable back to Stage 0 behavior)

    /// Applies calibrated per-band noise-floor subtraction before cosine matching.
    var enableNoiseProfile: Bool = true
    /// Re-estimates the noise floor automatically (no profile yet, or the venue moved by more than ±6 dB).
    /// A stale floor makes every band look like signal and causes false-alarm storms (see `NoiseFloorTracker`).
    var autoNoiseFloor: Bool = true
    /// Gates matching to energetic sound onsets (SNR rise / spectral flux) to reject steady background chatter.
    var enableOnsetGate: Bool = true
    /// Duration of ambient sampling when calibrating the venue noise floor.
    var noiseCalibrationSeconds: Double = 2.0
    /// Per-band log-energy subtraction weight (0.0 ... 1.0).
    var noiseSuppressionStrength: Float = 0.85
    /// SNR rise (dB above calibrated RMS floor) required to open the onset gate.
    var onsetSnrThresholdDb: Float = 4.0
    /// Positive spectral flux threshold (average log-band rise per hop) assisting crisp onset triggers.
    var onsetFluxThreshold: Float = 1.2
    /// How long the onset gate stays open after an onset is detected.
    var onsetHoldSeconds: TimeInterval = 1.6
    /// Displays `SNR +XXdB` on the top-right of the glasses Idle HUD.
    var showHudSnr: Bool = true
    /// Focus mode: clears the glasses canvas completely while idle so the view stays 100% unobstructed,
    /// lighting up only when a sound alert (or recording/calibration) occurs.
    var hideIdleHud: Bool = false

    // MARK: - Stage 2 (DTW & Double-Tap Negative Learning — toggleable back to Stage 0/1)

    /// Uses Sakoe-Chiba banded DTW instead of fixed-rate sliding cosine matching.
    /// Off by default: cosine already tolerates 0.75-1.35x tempo for chimes, DTW roughly doubled
    /// background-music false alarms, and in Debug builds it costs 9-18 ms per 16 ms hop.
    /// Kept as a toggle for voice-call detection experiments.
    var useDtwMatcher: Bool = false
    /// Suppresses positive matches when a learned negative example scores within `negativeMargin`.
    var enableNegativeSuppression: Bool = true
    /// Positive score must beat `bestNegativeScore + negativeMargin` to fire.
    var negativeMargin: Float = 0.08
    /// Grace period after single-tap dismissal during which a follow-up double-tap still learns the false alarm.
    var negativeLearningGraceSeconds: TimeInterval = 2.0
    /// A double-tapped detection is not learned when it is at least this similar to an enrolled sound:
    /// learning it would also suppress the real sound (e.g. an accidental double tap on a real doorbell).
    /// Synthetic tests: real doorbell / near-identical chime 0.86-1.00, background-music false alarms <= 0.80.
    var negativeGuardSimilarity: Float = 0.84

    // MARK: - Stage 2 (IMU Motion Suppression — off by default until BLE bandwidth is verified on device)

    /// While the wearer is turning their head or walking (clothes rustle / footsteps / wind), require a clearer
    /// match (`motionThresholdBoost`). Detection is not blocked: walking steps can keep the wearer "moving"
    /// continuously, and a deaf user walking to the door must still see the doorbell.
    /// Off by default so IMU streaming does not compete with BLE mic bandwidth unless explicitly enabled.
    var enableMotionSuppression: Bool = false
    /// Added to `similarityThreshold` while the wearer is moving (0.74 -> 0.82 by default).
    /// Real chimes score about 0.90-1.00; background-music false alarms about 0.74-0.80.
    var motionThresholdBoost: Float = 0.08
    /// Angular velocity magnitude threshold (deg/s) above which the wearer is considered moving.
    var motionGyroThresholdDps: Float = 90.0
    /// Acceleration magnitude deviation from 1G (1000 mG) above which impact/walking motion is detected.
    var motionAccelDeviationMilliG: Float = 350.0
    /// How long suppression remains active after motion settles (evaluated using IMU `timestampMs`).
    var motionHoldSeconds: TimeInterval = 0.5
    /// If no IMU sample arrives within this wall-clock duration, stop suppressing (fail open on BLE drops).
    var motionStaleTimeoutSeconds: TimeInterval = 0.5
}
