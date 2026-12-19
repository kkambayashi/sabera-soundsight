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
final class DetectionStateMachine: @unchecked Sendable {
    var config: AcousticConfig

    private(set) var state: AcousticHudState = .idle
    private var streakSlotId: UUID?
    private var streakCount: Int = 0
    private var lastTriggeredBySlot: [UUID: Date] = [:]
    private var alertExpiresAt: Date?

    init(config: AcousticConfig = AcousticConfig()) {
        self.config = config
    }

    /// Evaluates one frame-level match result and returns the resulting state transition.
    func evaluate(
        matchResult: MatchResult?,
        inputRms: Float,
        now: Date = Date()
    ) -> DetectionStateTransition {
        let previousState = state

        // 1. Auto-dismiss expired detected alert
        if case .detected = state, let expiresAt = alertExpiresAt, now >= expiresAt {
            state = .idle
            alertExpiresAt = nil
        }

        // 2. Check signal presence & similarity threshold
        guard let matchResult,
              inputRms >= config.minSignalRms,
              matchResult.bestScore >= config.similarityThreshold else {
            resetStreak()
            return DetectionStateTransition(
                state: state,
                stateChanged: state != previousState,
                triggeredEvent: nil
            )
        }

        let slot = matchResult.bestSlot

        // 3. Per-slot cooldown guard
        if let lastTime = lastTriggeredBySlot[slot.id],
           now.timeIntervalSince(lastTime) < config.cooldownSeconds {
            resetStreak()
            return DetectionStateTransition(
                state: state,
                stateChanged: state != previousState,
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

        let requiredHits = max(1, config.consecutiveHits)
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
            state = .detected(event)
            alertExpiresAt = now.addingTimeInterval(config.alertDisplaySeconds)

            return DetectionStateTransition(
                state: state,
                stateChanged: true,
                triggeredEvent: event
            )
        }

        return DetectionStateTransition(
            state: state,
            stateChanged: state != previousState,
            triggeredEvent: nil
        )
    }

    /// Periodic tick to auto-clear an expired alert even when no new frames arrive.
    func tick(now: Date = Date()) -> DetectionStateTransition {
        let previousState = state
        if case .detected = state, let expiresAt = alertExpiresAt, now >= expiresAt {
            state = .idle
            alertExpiresAt = nil
        }
        return DetectionStateTransition(
            state: state,
            stateChanged: state != previousState,
            triggeredEvent: nil
        )
    }

    /// Immediately clears the detected HUD alert (e.g., on SABERA temple single tap).
    func dismissAlert() -> DetectionStateTransition {
        let previousState = state
        state = .idle
        alertExpiresAt = nil
        resetStreak()
        return DetectionStateTransition(
            state: state,
            stateChanged: state != previousState,
            triggeredEvent: nil
        )
    }

    func resetAll() {
        state = .idle
        alertExpiresAt = nil
        lastTriggeredBySlot.removeAll()
        resetStreak()
    }

    private func resetStreak() {
        streakSlotId = nil
        streakCount = 0
    }
}
