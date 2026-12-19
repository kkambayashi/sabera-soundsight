import Foundation

enum AcousticHudState: Equatable, Sendable {
    case idle
    case detected(DetectionEvent)

    var isDetected: Bool {
        if case .detected = self { return true }
        return false
    }
}

struct DetectionStateTransition: Equatable, Sendable {
    let state: AcousticHudState
    let stateChanged: Bool
    let triggeredEvent: DetectionEvent?
}

/// Manages hysteresis (`consecutiveHits`), per-slot cooldown, Stage 2 negative-example margin,
/// HUD auto-dismiss timers, and post-dismiss double-tap negative-learning grace window.
///
/// Thread-safe: `evaluate` runs on the background DSP loop while `tick` (MainActor), `dismissAlert`,
/// `consumeNegativeCandidate`, and `config` updates arrive from other threads, so every access goes through `lock`.
final class DetectionStateMachine: @unchecked Sendable {
    private let lock = NSLock()

    private var _config: AcousticConfig
    private var _state: AcousticHudState = .idle
    private var streakSlotId: UUID?
    private var streakCount: Int = 0
    private var lastTriggeredBySlot: [UUID: Date] = [:]
    private var alertExpiresAt: Date?

    // Stage 2: retain the most recent detection so a double-tap (even up to 2 s after a single-tap dismiss)
    // can mark it as a false positive.
    private var lastDetectedEvent: DetectionEvent?
    private var lastDismissedAt: Date?

    var config: AcousticConfig {
        get { lock.withLock { _config } }
        set { lock.withLock { _config = newValue } }
    }

    var state: AcousticHudState {
        lock.withLock { _state }
    }

    init(config: AcousticConfig = AcousticConfig()) {
        self._config = config
    }

    /// Evaluates one frame-level match result and returns the resulting state transition.
    func evaluate(
        matchResult: MatchResult?,
        inputRms: Float,
        isWearerMoving: Bool = false,
        now: Date = Date()
    ) -> DetectionStateTransition {
        lock.withLock {
            evaluateLocked(
                matchResult: matchResult,
                inputRms: inputRms,
                isWearerMoving: isWearerMoving,
                now: now
            )
        }
    }

    /// Periodic tick to auto-clear an expired alert even when no new frames arrive.
    func tick(now: Date = Date()) -> DetectionStateTransition {
        lock.withLock {
            let previousState = _state
            expireAlertIfNeeded(now: now)
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }
    }

    /// Immediately clears the detected HUD alert (e.g., on SABERA temple single tap).
    /// Preserves `lastDetectedEvent` for `config.negativeLearningGraceSeconds` so a follow-up double tap
    /// can still register the dismissed alert as a false positive.
    func dismissAlert(now: Date = Date()) -> DetectionStateTransition {
        lock.withLock {
            let previousState = _state
            if case .detected(let event) = _state {
                lastDetectedEvent = event
                lastDismissedAt = now
            }
            _state = .idle
            alertExpiresAt = nil
            resetStreak()
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }
    }

    /// Returns whether a recent detection is eligible for Stage 2 negative learning at `now`.
    func canRegisterNegative(now: Date = Date()) -> Bool {
        lock.withLock {
            eligibleNegativeCandidateLocked(now: now) != nil
        }
    }

    /// Consumes the active or recently-dismissed detection event for Stage 2 negative learning,
    /// clears any active alert, and returns `(event, transition)`.
    func consumeNegativeCandidate(now: Date = Date()) -> (event: DetectionEvent?, transition: DetectionStateTransition) {
        lock.withLock {
            let previousState = _state
            guard let candidate = eligibleNegativeCandidateLocked(now: now) else {
                return (
                    nil,
                    DetectionStateTransition(state: _state, stateChanged: false, triggeredEvent: nil)
                )
            }

            // Consume once so repeated double taps don't duplicate the same sample
            lastDetectedEvent = nil
            lastDismissedAt = nil
            _state = .idle
            alertExpiresAt = nil
            resetStreak()

            return (
                candidate,
                DetectionStateTransition(
                    state: _state,
                    stateChanged: _state != previousState,
                    triggeredEvent: nil
                )
            )
        }
    }

    func resetAll() {
        lock.withLock {
            _state = .idle
            alertExpiresAt = nil
            lastTriggeredBySlot.removeAll()
            lastDetectedEvent = nil
            lastDismissedAt = nil
            resetStreak()
        }
    }

    // MARK: - Lock-held helpers (call only inside `lock.withLock`)

    private func eligibleNegativeCandidateLocked(now: Date) -> DetectionEvent? {
        if case .detected(let activeEvent) = _state {
            return activeEvent
        }
        if let recent = lastDetectedEvent,
           let dismissedAt = lastDismissedAt,
           now.timeIntervalSince(dismissedAt) <= _config.negativeLearningGraceSeconds {
            return recent
        }
        return nil
    }

    private func evaluateLocked(
        matchResult: MatchResult?,
        inputRms: Float,
        isWearerMoving: Bool,
        now: Date
    ) -> DetectionStateTransition {
        let previousState = _state

        // 1. Auto-dismiss expired detected alert
        expireAlertIfNeeded(now: now)

        // 2. Check signal presence & similarity threshold.
        // Stage 2 IMU: while the wearer is moving, demand a clearer match instead of blocking detection,
        // so a real chime is still announced while walking (missing it is worse than a false alarm).
        let requiredScore = isWearerMoving
            ? min(0.99, _config.similarityThreshold + max(0, _config.motionThresholdBoost))
            : _config.similarityThreshold
        guard let matchResult,
              inputRms >= _config.minSignalRms,
              matchResult.bestScore >= requiredScore else {
            resetStreak()
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }

        // 3. Stage 2 negative-example margin suppression
        if _config.enableNegativeSuppression,
           matchResult.bestNegativeScore > 0,
           matchResult.bestScore < matchResult.bestNegativeScore + _config.negativeMargin {
            resetStreak()
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }

        let slot = matchResult.bestSlot

        // 4. Per-slot cooldown guard
        if let lastTime = lastTriggeredBySlot[slot.id],
           now.timeIntervalSince(lastTime) < _config.cooldownSeconds {
            resetStreak()
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }

        // 5. Consecutive hit hysteresis
        if streakSlotId == slot.id {
            streakCount += 1
        } else {
            streakSlotId = slot.id
            streakCount = 1
        }

        let requiredHits = max(1, _config.consecutiveHits)
        if streakCount >= requiredHits {
            let event = DetectionEvent(
                slotId: slot.id,
                label: slot.label,
                iconKind: slot.iconKind,
                confidence: matchResult.bestScore,
                timestamp: now
            )
            lastTriggeredBySlot[slot.id] = now
            lastDetectedEvent = event
            lastDismissedAt = nil
            resetStreak()
            _state = .detected(event)
            alertExpiresAt = now.addingTimeInterval(_config.alertDisplaySeconds)

            return DetectionStateTransition(
                state: _state,
                stateChanged: true,
                triggeredEvent: event
            )
        }

        return DetectionStateTransition(
            state: _state,
            stateChanged: _state != previousState,
            triggeredEvent: nil
        )
    }

    private func expireAlertIfNeeded(now: Date) {
        if case .detected(let event) = _state, let expiresAt = alertExpiresAt, now >= expiresAt {
            lastDetectedEvent = event
            lastDismissedAt = now
            _state = .idle
            alertExpiresAt = nil
        }
    }

    private func resetStreak() {
        streakSlotId = nil
        streakCount = 0
    }
}
