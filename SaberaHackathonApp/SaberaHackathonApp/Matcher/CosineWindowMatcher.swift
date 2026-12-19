import Accelerate
import Foundation

/// Stage 0/1 template matcher using sliding-window weighted cosine similarity.
/// Compares the tail of `recentFrames` against each registered positive `SoundSlot`
/// across alignment offsets and weights each template frame by its spectral norm so
/// weak tail/gap frames do not dilute strong tonal peaks.
struct CosineWindowMatcher: SoundMatcher {
    /// Maximum number of frame offsets scanned backwards from the tail of `recentFrames`.
    var maxSlideOffsets: Int = 12
    /// Step size between candidate slide offsets (1 = every frame).
    var slideStep: Int = 1

    init(maxSlideOffsets: Int = 12, slideStep: Int = 1) {
        self.maxSlideOffsets = max(1, maxSlideOffsets)
        self.slideStep = max(1, slideStep)
    }

    func match(recentFrames: [[Float]], slots: [SoundSlot]) -> MatchResult? {
        let positiveSlots = slots.filter { !$0.templateFrames.isEmpty && !$0.isNegative }
        guard !positiveSlots.isEmpty, !recentFrames.isEmpty else {
            return nil
        }

        var scoresBySlotId: [UUID: Float] = [:]
        var bestSlot: SoundSlot?
        var bestScore: Float = -1

        for slot in positiveSlots {
            let score = bestWindowSimilarity(recentFrames: recentFrames, template: slot.templateFrames)
            scoresBySlotId[slot.id] = score
            if score > bestScore {
                bestScore = score
                bestSlot = slot
            }
        }

        // Stage 2: also evaluate registered negative examples if present
        let negativeSlots = slots.filter { !$0.templateFrames.isEmpty && $0.isNegative }
        var bestNegativeScore: Float = 0
        for neg in negativeSlots {
            let score = bestWindowSimilarity(recentFrames: recentFrames, template: neg.templateFrames)
            if score > bestNegativeScore {
                bestNegativeScore = score
            }
        }

        guard let bestSlot else { return nil }
        return MatchResult(
            bestSlot: bestSlot,
            bestScore: max(0, bestScore),
            scoresBySlotId: scoresBySlotId,
            bestNegativeScore: max(0, bestNegativeScore)
        )
    }

    /// Slides `template` over the tail of `recentFrames` and returns the highest weighted cosine similarity.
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
        var weightedSum: Float = 0
        var weightTotal: Float = 0

        for i in 0..<template.count {
            let tpl = template[i]
            let tplNorm = Self.l2Norm(tpl)
            // Skip near-empty template frames (e.g., inter-pulse gaps or quiet tails)
            guard tplNorm > 1e-4 else { continue }

            let sim = Self.cosineSimilarity(recentFrames[startIndex + i], tpl)
            weightedSum += sim * tplNorm
            weightTotal += tplNorm
        }

        guard weightTotal > 1e-6 else { return 0 }
        return max(0, min(1, weightedSum / weightTotal))
    }

    static func l2Norm(_ v: [Float]) -> Float {
        guard !v.isEmpty else { return 0 }
        var sumSq: Float = 0
        vDSP_dotpr(v, 1, v, 1, &sumSq, vDSP_Length(v.count))
        return sqrtf(sumSq)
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
        guard denom > 1e-6 else { return 0 }
        return max(0, min(1, dot / denom))
    }
}
