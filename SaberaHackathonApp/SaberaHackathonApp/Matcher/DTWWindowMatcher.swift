import Accelerate
import Foundation

/// Stage 2 acoustic matcher using Sakoe-Chiba constrained Dynamic Time Warping (DTW)
/// over normalized cosine frame distances.
///
/// Absorbs tempo/speed variations (e.g., human callouts or slight chime/timer pacing shifts)
/// using rolling DP rows and pre-normalized frame vectors.
///
/// Cost (Mac, 2 slots): ~0.5-0.7 ms per hop in Release but ~9-18 ms in Debug (-Onone) with 0-8
/// negatives, against a 16 ms hop budget. Off by default (`AcousticConfig.useDtwMatcher`).
struct DTWWindowMatcher: SoundMatcher {
    /// Sakoe-Chiba warping band ratio relative to template length (0.28 allows ~±28% speed warp).
    var bandRatio: Float = 0.28
    /// Minimum Sakoe-Chiba band radius in frames.
    var minBandRadius: Int = 3
    /// Candidate query window length multipliers tested at the tail of `recentFrames`.
    var lengthScales: [Float] = [0.82, 1.0, 1.22]
    /// Trailing frame offsets scanned to tolerate brief post-sound silence.
    var tailOffsets: [Int] = [0, 3, 6]

    init(
        bandRatio: Float = 0.28,
        minBandRadius: Int = 3,
        lengthScales: [Float] = [0.82, 1.0, 1.22],
        tailOffsets: [Int] = [0, 3, 6]
    ) {
        self.bandRatio = max(0.05, min(0.5, bandRatio))
        self.minBandRadius = max(1, minBandRadius)
        self.lengthScales = lengthScales.isEmpty ? [1.0] : lengthScales
        self.tailOffsets = tailOffsets.isEmpty ? [0] : tailOffsets
    }

    func match(recentFrames: [[Float]], slots: [SoundSlot]) -> MatchResult? {
        let positiveSlots = slots.filter { !$0.templateFrames.isEmpty && !$0.isNegative }
        guard !positiveSlots.isEmpty, !recentFrames.isEmpty else {
            return nil
        }

        // Pre-normalize recent frames once per hop
        let preparedQuery = Self.prepareFrames(recentFrames)

        var scoresBySlotId: [UUID: Float] = [:]
        var bestSlot: SoundSlot?
        var bestScore: Float = -1

        for slot in positiveSlots {
            let score = bestDtwSimilarity(preparedQuery: preparedQuery, template: slot.templateFrames)
            scoresBySlotId[slot.id] = score
            if score > bestScore {
                bestScore = score
                bestSlot = slot
            }
        }

        let negativeSlots = slots.filter { !$0.templateFrames.isEmpty && $0.isNegative }
        var bestNegativeScore: Float = 0
        for neg in negativeSlots {
            let score = bestDtwSimilarity(preparedQuery: preparedQuery, template: neg.templateFrames)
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

    /// Computes the best DTW similarity across candidate length scales and tail offsets.
    func bestDtwSimilarity(recentFrames: [[Float]], template: [[Float]]) -> Float {
        let preparedQuery = Self.prepareFrames(recentFrames)
        return bestDtwSimilarity(preparedQuery: preparedQuery, template: template)
    }

    private struct PreparedFrame {
        let unit: [Float]
        let norm: Float
    }

    private static func prepareFrames(_ frames: [[Float]]) -> [PreparedFrame] {
        frames.map { frame in
            let norm = CosineWindowMatcher.l2Norm(frame)
            if norm > 1e-6 {
                var inv = 1.0 / norm
                var unit = [Float](repeating: 0, count: frame.count)
                vDSP_vsmul(frame, 1, &inv, &unit, 1, vDSP_Length(frame.count))
                return PreparedFrame(unit: unit, norm: norm)
            } else {
                return PreparedFrame(unit: frame, norm: 0)
            }
        }
    }

    private func bestDtwSimilarity(
        preparedQuery: [PreparedFrame],
        template: [[Float]]
    ) -> Float {
        let templateLen = template.count
        guard templateLen > 0 else { return 0 }

        let preparedTemplate = Self.prepareFrames(template)
        let queryCount = preparedQuery.count
        var bestScore: Float = 0

        for tailOffset in tailOffsets {
            let endExclusive = queryCount - tailOffset
            guard endExclusive >= max(4, Int(Float(templateLen) * 0.65)) else { continue }

            for scale in lengthScales {
                let candidateLen = max(4, Int(round(Float(templateLen) * scale)))
                guard candidateLen <= endExclusive else { continue }
                let startIndex = endExclusive - candidateLen
                let slice = preparedQuery[startIndex..<endExclusive]

                let score = bandedDtwSimilarity(
                    query: slice,
                    template: preparedTemplate
                )
                if score > bestScore {
                    bestScore = score
                }
            }
        }

        return bestScore
    }

    /// Energy-weighted Sakoe-Chiba banded DTW between `query` (length M) and `template` (length N).
    /// Returns normalized similarity in 0.0 ... 1.0.
    private func bandedDtwSimilarity(
        query: ArraySlice<PreparedFrame>,
        template: [PreparedFrame]
    ) -> Float {
        let n = template.count
        let m = query.count
        guard n > 0, m > 0 else { return 0 }

        let queryBase = query.startIndex
        let bandRadius = max(minBandRadius, Int(ceil(Float(max(n, m)) * bandRatio)) + abs(n - m))
        let inf = Float.greatestFiniteMagnitude * 0.25

        // Rolling DP rows tracking accumulated weighted cosine cost and accumulated weight
        var prevCost = [Float](repeating: inf, count: m)
        var currCost = [Float](repeating: inf, count: m)
        var prevWeight = [Float](repeating: 0, count: m)
        var currWeight = [Float](repeating: 0, count: m)

        for i in 0..<n {
            let tpl = template[i]
            let frameWeight = tpl.norm > 1e-4 ? tpl.norm : 0.05
            let expectedJ = (n == 1) ? 0 : Int(round(Float(i) * Float(m - 1) / Float(n - 1)))
            let jMin = max(0, expectedJ - bandRadius)
            let jMax = min(m - 1, expectedJ + bandRadius)

            for j in 0..<m {
                currCost[j] = inf
                currWeight[j] = 0
            }

            for j in jMin...jMax {
                let q = query[queryBase + j]
                let sim = Self.unitCosineSimilarity(q, tpl)
                let stepCost = (1.0 - sim) * frameWeight

                if i == 0 && j == 0 {
                    currCost[0] = stepCost
                    currWeight[0] = frameWeight
                    continue
                }

                var bestPrevCost = inf
                var bestPrevWeight: Float = 0

                // Diagonal (i-1, j-1)
                if i > 0 && j > 0 && prevCost[j - 1] < bestPrevCost {
                    bestPrevCost = prevCost[j - 1]
                    bestPrevWeight = prevWeight[j - 1]
                }
                // Vertical (i-1, j) — template advances while query holds (handles faster query)
                if i > 0 && prevCost[j] < bestPrevCost {
                    bestPrevCost = prevCost[j]
                    bestPrevWeight = prevWeight[j]
                }
                // Horizontal (i, j-1) — query advances while template holds (handles slower query)
                if j > 0 && currCost[j - 1] < bestPrevCost {
                    bestPrevCost = currCost[j - 1]
                    bestPrevWeight = currWeight[j - 1]
                }

                if bestPrevCost < inf {
                    currCost[j] = bestPrevCost + stepCost
                    currWeight[j] = bestPrevWeight + frameWeight
                }
            }

            swap(&prevCost, &currCost)
            swap(&prevWeight, &currWeight)
        }

        let finalCost = prevCost[m - 1]
        let finalWeight = prevWeight[m - 1]
        guard finalCost < inf, finalWeight > 1e-6 else { return 0 }

        let avgDistance = finalCost / finalWeight
        return max(0, min(1, 1.0 - avgDistance))
    }

    private static func unitCosineSimilarity(_ a: PreparedFrame, _ b: PreparedFrame) -> Float {
        guard a.norm > 1e-6, b.norm > 1e-6, a.unit.count == b.unit.count, !a.unit.isEmpty else {
            return 0
        }
        var dot: Float = 0
        vDSP_dotpr(a.unit, 1, b.unit, 1, &dot, vDSP_Length(a.unit.count))
        return max(0, min(1, dot))
    }
}
