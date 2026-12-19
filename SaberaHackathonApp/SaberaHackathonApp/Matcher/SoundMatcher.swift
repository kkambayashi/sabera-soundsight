import Foundation

/// Evaluation output from a `SoundMatcher` implementation.
struct MatchResult: Equatable, Sendable {
    let bestSlot: SoundSlot
    let bestScore: Float
    let scoresBySlotId: [UUID: Float]
    /// Highest similarity against registered negative (`isNegative == true`) slots (Stage 2).
    let bestNegativeScore: Float

    init(
        bestSlot: SoundSlot,
        bestScore: Float,
        scoresBySlotId: [UUID: Float],
        bestNegativeScore: Float = 0
    ) {
        self.bestSlot = bestSlot
        self.bestScore = bestScore
        self.scoresBySlotId = scoresBySlotId
        self.bestNegativeScore = bestNegativeScore
    }
}

/// Pluggable acoustic template matching protocol.
/// Stage 0/1 uses `CosineWindowMatcher`; Stage 2 swaps in `DTWWindowMatcher`.
protocol SoundMatcher: Sendable {
    func match(recentFrames: [[Float]], slots: [SoundSlot]) -> MatchResult?
}
