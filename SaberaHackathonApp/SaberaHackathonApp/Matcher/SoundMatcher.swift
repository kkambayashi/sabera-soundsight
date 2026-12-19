import Foundation

/// Evaluation output from a `SoundMatcher` implementation.
struct MatchResult: Equatable, Sendable {
    let bestSlot: SoundSlot
    let bestScore: Float
    let scoresBySlotId: [UUID: Float]
}

/// Pluggable acoustic template matching protocol.
/// Stage 0 uses `CosineWindowMatcher`; Stage 2 can swap in a DTW + negative-example matcher.
protocol SoundMatcher: Sendable {
    func match(recentFrames: [[Float]], slots: [SoundSlot]) -> MatchResult?
}
