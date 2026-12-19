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

/// Manages hysteresis (`consecutiveHits`), per-slot cooldown, and HUD auto-dismiss timers.
///
/// Thread-safe: `evaluate` runs on the background DSP loop while `tick` (MainActor), `dismissAlert`
/// and `config` updates arrive from other threads, so every access goes through `lock`.
final class DetectionStateMachine: @unchecked Sendable {
    private let lock = NSLock()

    private var _config: AcousticConfig
    private var _state: AcousticHudState = .idle
    private var streakSlotId: UUID?
    private var streakCount: Int = 0
    private var lastTriggeredBySlot: [UUID: Date] = [:]
    private var alertExpiresAt: Date?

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
        now: Date = Date()
    ) -> DetectionStateTransition {
        lock.withLock {
            evaluateLocked(matchResult: matchResult, inputRms: inputRms, now: now)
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
    func dismissAlert() -> DetectionStateTransition {
        lock.withLock {
            let previousState = _state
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

    func resetAll() {
        lock.withLock {
            _state = .idle
            alertExpiresAt = nil
            lastTriggeredBySlot.removeAll()
            resetStreak()
        }
    }

    // MARK: - Lock-held helpers (call only inside `lock.withLock`)

    private func evaluateLocked(
        matchResult: MatchResult?,
        inputRms: Float,
        now: Date
    ) -> DetectionStateTransition {
        let previousState = _state

        // 1. Auto-dismiss expired detected alert
        expireAlertIfNeeded(now: now)

        // 2. Check signal presence & similarity threshold
        guard let matchResult,
              inputRms >= _config.minSignalRms,
              matchResult.bestScore >= _config.similarityThreshold else {
            resetStreak()
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }

        let slot = matchResult.bestSlot

        // 3. Per-slot cooldown guard
        if let lastTime = lastTriggeredBySlot[slot.id],
           now.timeIntervalSince(lastTime) < _config.cooldownSeconds {
            resetStreak()
            return DetectionStateTransition(
                state: _state,
                stateChanged: _state != previousState,
                triggeredEvent: nil
            )
        }

        // 4. Consecutive hit hysteresis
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
        if case .detected = _state, let expiresAt = alertExpiresAt, now >= expiresAt {
            _state = .idle
            alertExpiresAt = nil
        }
    }

    private func resetStreak() {
        streakSlotId = nil
        streakCount = 0
    }
}
