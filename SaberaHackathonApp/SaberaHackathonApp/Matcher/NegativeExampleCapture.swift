import Foundation

/// Stage 2: raw frames of the latest detection, kept for double-tap negative learning.
///
/// A detection fires a few hops after the sound starts, so the frames before the trigger often hold
/// only the onset (DTW fires even earlier). The capture therefore keeps recording for
/// `postTriggerFrames` more hops, then trims to the loud part exactly like slot enrollment does,
/// so a learned negative has the same shape as the positive templates it is compared against.
struct NegativeExampleCapture: Sendable {
    private(set) var rawFrames: [[Float]]
    private(set) var rmsValues: [Float]
    private(set) var remainingFrames: Int

    init(preTriggerRawFrames: [[Float]], preTriggerRms: [Float], postTriggerFrames: Int) {
        let count = min(preTriggerRawFrames.count, preTriggerRms.count)
        rawFrames = Array(preTriggerRawFrames.suffix(count))
        rmsValues = Array(preTriggerRms.suffix(count))
        remainingFrames = max(0, postTriggerFrames)
    }

    var isComplete: Bool { remainingFrames == 0 }

    mutating func append(rawBands: [Float], rms: Float) {
        guard remainingFrames > 0 else { return }
        rawFrames.append(rawBands)
        rmsValues.append(rms)
        remainingFrames -= 1
    }

    /// The captured sound trimmed to its loud part (at most `maxTemplateFrames` frames).
    var trimmedRawFrames: [[Float]] {
        Self.trimToActiveFrames(rawFrames: rawFrames, rmsValues: rmsValues)
    }

    static let maxTemplateFrames = 40

    /// Keeps frames from one before the first to one after the last frame whose RMS reaches 28% of the peak.
    /// Shared with slot enrollment so positive and negative templates are cut the same way.
    static func trimToActiveFrames(rawFrames: [[Float]], rmsValues: [Float]) -> [[Float]] {
        guard rawFrames.count == rmsValues.count, let peakRms = rmsValues.max() else {
            return Array(rawFrames.prefix(maxTemplateFrames))
        }
        let activeThreshold = peakRms * 0.28
        if let firstActive = rmsValues.firstIndex(where: { $0 >= activeThreshold }),
           let lastActive = rmsValues.lastIndex(where: { $0 >= activeThreshold }) {
            let trimStart = max(0, firstActive - 1)
            let trimEnd = min(rawFrames.count - 1, lastActive + 1)
            let trimmed = rawFrames[trimStart...trimEnd]
            if trimmed.count >= 6 {
                return Array(trimmed.prefix(maxTemplateFrames))
            }
        }
        return Array(rawFrames.prefix(maxTemplateFrames))
    }

    /// Similarity between two normalized templates (the longer one slides over the shorter one).
    /// Used to refuse negatives that are nearly the enrolled sound itself: learning those would also
    /// suppress the real sound.
    static func templateSimilarity(_ a: [[Float]], _ b: [[Float]]) -> Float {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        // Slide over every offset, not just the tail window the live matcher checks.
        let matcher = CosineWindowMatcher(maxSlideOffsets: abs(a.count - b.count) + 1)
        return a.count >= b.count
            ? matcher.bestWindowSimilarity(recentFrames: a, template: b)
            : matcher.bestWindowSimilarity(recentFrames: b, template: a)
    }
}
