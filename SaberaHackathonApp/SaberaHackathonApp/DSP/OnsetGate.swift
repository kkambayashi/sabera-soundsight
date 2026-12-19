import Foundation

struct OnsetGateDecision: Equatable, Sendable {
    /// True when the gate allows template matching (either actively open or Stage 1 gate disabled).
    let isOpen: Bool
    /// True on the frame where an onset edge opened or extended the gate.
    let didTriggerOnset: Bool
    /// Instantaneous SNR (dB) above the active noise floor.
    let snrDb: Float
    /// Mean positive log-energy spectral flux from the previous frame.
    let spectralFlux: Float
}

/// Stage 1 onset gate that restricts acoustic matching to sound onset windows,
/// reducing false positives during steady venue noise or background conversation.
///
/// Thread-safe: all mutable state is guarded by `lock` (AGENTS.md rule 6).
final class OnsetGate: @unchecked Sendable {
    private let lock = NSLock()

    private var _config: AcousticConfig
    private var previousRawBands: [Float]?
    private var gateOpenUntil: Date?
    /// Slow adaptive RMS floor fallback used when the user hasn't run explicit calibration yet.
    private var adaptiveFloorRms: Float = 0.004

    var config: AcousticConfig {
        get { lock.withLock { _config } }
        set { lock.withLock { _config = newValue } }
    }

    init(config: AcousticConfig = AcousticConfig()) {
        self._config = config
    }

    func reset() {
        lock.withLock {
            previousRawBands = nil
            gateOpenUntil = nil
            adaptiveFloorRms = 0.004
        }
    }

    /// Evaluates one frame and returns whether matching should run on this frame.
    func evaluate(
        rms: Float,
        rawLogBands: [Float],
        noiseProfile: NoiseProfile?,
        now: Date = Date()
    ) -> OnsetGateDecision {
        lock.withLock {
            evaluateLocked(
                rms: rms,
                rawLogBands: rawLogBands,
                noiseProfile: noiseProfile,
                now: now
            )
        }
    }

    // MARK: - Lock-held implementation

    private func evaluateLocked(
        rms: Float,
        rawLogBands: [Float],
        noiseProfile: NoiseProfile?,
        now: Date
    ) -> OnsetGateDecision {
        let flux = computePositiveFlux(current: rawLogBands)
        previousRawBands = rawLogBands

        // Reference RMS floor: calibrated profile when available, otherwise slow adaptive baseline
        let floorRms: Float
        if let noiseProfile {
            floorRms = noiseProfile.rmsFloor
        } else {
            updateAdaptiveFloor(rms: rms)
            floorRms = adaptiveFloorRms
        }

        let snrDb = NoiseProfile.computeSnrDb(rms: rms, floorRms: floorRms)

        // Stage 0 fallback mode: bypass gate completely while still reporting live SNR
        guard _config.enableOnsetGate else {
            return OnsetGateDecision(
                isOpen: true,
                didTriggerOnset: false,
                snrDb: snrDb,
                spectralFlux: flux
            )
        }

        let strongSnrRise = snrDb >= _config.onsetSnrThresholdDb
        let crispSpectralOnset = snrDb >= (_config.onsetSnrThresholdDb * 0.65)
            && flux >= _config.onsetFluxThreshold
        let meetsRmsFloor = rms >= _config.minSignalRms

        var didTrigger = false
        if meetsRmsFloor && (strongSnrRise || crispSpectralOnset) {
            gateOpenUntil = now.addingTimeInterval(_config.onsetHoldSeconds)
            didTrigger = true
        }

        let isOpen: Bool
        if let openUntil = gateOpenUntil, now <= openUntil {
            isOpen = true
        } else {
            gateOpenUntil = nil
            isOpen = false
        }

        return OnsetGateDecision(
            isOpen: isOpen,
            didTriggerOnset: didTrigger,
            snrDb: snrDb,
            spectralFlux: flux
        )
    }

    private func computePositiveFlux(current: [Float]) -> Float {
        guard let prev = previousRawBands, prev.count == current.count, !current.isEmpty else {
            return 0
        }
        var sum: Float = 0
        for i in 0..<current.count {
            let diff = current[i] - prev[i]
            if diff > 0 {
                sum += diff
            }
        }
        return sum / Float(current.count)
    }

    private func updateAdaptiveFloor(rms: Float) {
        let clamped = max(NoiseProfile.minimumRmsFloor, rms)
        // Follow drops quickly, rise very slowly so loud sounds don't inflate the fallback floor
        let alpha: Float = clamped < adaptiveFloorRms ? 0.08 : 0.005
        adaptiveFloorRms = adaptiveFloorRms * (1 - alpha) + clamped * alpha
    }
}
