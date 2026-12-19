import Accelerate
import Foundation

/// Stage 0 template matcher using sliding-window average cosine similarity.
/// Compares the tail of `recentFrames` against each registered positive `SoundSlot`
/// across small alignment offsets and returns the highest-scoring slot.
struct CosineWindowMatcher: SoundMatcher {
    /// Maximum number of frame offsets scanned backwards from the tail of `recentFrames`.
    var maxSlideOffsets: Int = 6
    /// Step size between candidate slide offsets (1 = every frame).
    var slideStep: Int = 1

    init(maxSlideOffsets: Int = 6, slideStep: Int = 1) {
        self.maxSlideOffsets = max(1, maxSlideOffsets)
        self.slideStep = max(1, slideStep)
    }

    func match(recentFrames: [[Float]], slots: [SoundSlot]) -> MatchResult? {
        let activeSlots = slots.filter { !$0.templateFrames.isEmpty && !$0.isNegative }
        guard !activeSlots.isEmpty, !recentFrames.isEmpty else {
            return nil
        }

        var scoresBySlotId: [UUID: Float] = [:]
        var bestSlot: SoundSlot?
        var bestScore: Float = -1

        for slot in activeSlots {
            let score = bestWindowSimilarity(recentFrames: recentFrames, template: slot.templateFrames)
            scoresBySlotId[slot.id] = score
            if score > bestScore {
                bestScore = score
                bestSlot = slot
            }
        }

        guard let bestSlot else { return nil }
        return MatchResult(
            bestSlot: bestSlot,
            bestScore: max(0, bestScore),
            scoresBySlotId: scoresBySlotId
        )
    }

    /// Slides `template` over the tail of `recentFrames` and returns the highest average cosine similarity.
    func bestWindowSimilarity(recentFrames: [[Float]], template: [[Float]]) -> Float {
        let templateLength = template.count
        guard templateLength > 0, recentFrames.count >= templateLength else {
            return 0
        }

        let maxStart = recentFrames.count - templateLength
        let minStart = max(0, maxStart - (maxSlideOffsets - 1) * slideStep)

        var best: Float = 0
        var start = maxStart
        while start >= minStart {
            let similarity = windowCosineSimilarity(
                recentFrames: recentFrames,
                startIndex: start,
                template: template
            )
            if similarity > best {
                best = similarity
            }
            if start == minStart { break }
            start = max(minStart, start - slideStep)
        }
        return best
    }

    private func windowCosineSimilarity(
        recentFrames: [[Float]],
        startIndex: Int,
        template: [[Float]]
    ) -> Float {
        var total: Float = 0
        let count = template.count
        for i in 0..<count {
            total += Self.cosineSimilarity(recentFrames[startIndex + i], template[i])
        }
        return max(0, min(1, total / Float(count)))
    }

    static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let n = vDSP_Length(a.count)
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0

        vDSP_dotpr(a, 1, b, 1, &dot, n)
        vDSP_dotpr(a, 1, a, 1, &normA, n)
        vDSP_dotpr(b, 1, b, 1, &normB, n)

        let denom = sqrtf(normA * normB)
        guard denom > 1e-8 else { return 0 }
        return max(0, min(1, dot / denom))
    }
}
