import Foundation

/// Keeps the Stage 1 noise floor in step with the venue while monitoring.
///
/// Why: `NoiseProfile.normalize` keeps only energy above the calibrated floor. If the room gets louder
/// after calibration (e.g. calibrated before the crowd arrived), every band sits above the stale floor,
/// all feature vectors become broadly positive, and cosine matching fires on chatter and music
/// (20-30 false alarms/min in synthetic tests). A floor measured in the current venue gave 0.
///
/// The tracker watches the last ~3 s of frames. About once a second it compares the 20th-percentile RMS
/// (a noise level that ignores short sound events) with the profile's floor. When there is no profile yet,
/// or the venue moved by more than ±6 dB, it re-estimates the profile from the quieter half of the window,
/// so the target sound itself is not learned as noise.
///
/// Not thread-safe by design: owned and driven by the single DSP loop task.
struct NoiseFloorTracker {
    /// Window length in frames (~3 s at 16 kHz / hop 256).
    var windowFrames: Int = 188
    /// Frames between staleness checks (~1 s).
    var checkIntervalFrames: Int = 63
    /// Minimum number of quiet frames needed to estimate a profile.
    var minQuietFrames: Int = 48
    /// Re-estimate when the venue's noise level is this many times above / below the profile floor.
    var riseRatio: Float = 2.0   // +6 dB
    var dropRatio: Float = 0.5   // -6 dB

    private var rawFrames: [[Float]] = []
    private var rmsValues: [Float] = []
    private var framesSinceCheck = 0

    init() {}

    mutating func reset() {
        rawFrames.removeAll(keepingCapacity: true)
        rmsValues.removeAll(keepingCapacity: true)
        framesSinceCheck = 0
    }

    /// Feeds one frame. Returns a new profile when the current one is missing or stale, otherwise nil.
    mutating func observe(
        rawLogBands: [Float],
        rms: Float,
        currentProfile: NoiseProfile?,
        now: Date = Date()
    ) -> NoiseProfile? {
        rawFrames.append(rawLogBands)
        rmsValues.append(rms)
        if rawFrames.count > windowFrames {
            let drop = rawFrames.count - windowFrames
            rawFrames.removeFirst(drop)
            rmsValues.removeFirst(drop)
        }
        framesSinceCheck += 1
        guard rawFrames.count >= windowFrames, framesSinceCheck >= checkIntervalFrames else {
            return nil
        }
        framesSinceCheck = 0

        let sortedRms = rmsValues.sorted()
        let venueLevel = sortedRms[sortedRms.count / 5]
        if let currentProfile {
            let floor = max(currentProfile.rmsFloor, NoiseProfile.minimumRmsFloor)
            guard venueLevel > floor * riseRatio || venueLevel < floor * dropRatio else {
                return nil
            }
        }

        let medianRms = sortedRms[sortedRms.count / 2]
        var quietRaw: [[Float]] = []
        var quietRms: [Float] = []
        quietRaw.reserveCapacity(rawFrames.count / 2 + 1)
        quietRms.reserveCapacity(rawFrames.count / 2 + 1)
        for i in rawFrames.indices where rmsValues[i] <= medianRms {
            quietRaw.append(rawFrames[i])
            quietRms.append(rmsValues[i])
        }
        guard quietRaw.count >= minQuietFrames else { return nil }
        return NoiseProfile.estimate(rawLogFrames: quietRaw, frameRmsValues: quietRms, now: now)
    }
}
