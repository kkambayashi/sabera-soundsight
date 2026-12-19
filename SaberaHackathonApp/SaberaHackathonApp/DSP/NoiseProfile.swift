import Foundation

/// Immutable snapshot of a calibrated venue background noise floor.
struct NoiseProfile: Equatable, Codable, Sendable {
    /// Per-band median log-energy of ambient background noise (length == `bandCount`).
    let bandFloors: [Float]
    /// Per-band spread (robust MAD-like margin above median) so normal room-noise jitter is gated out.
    let bandMargins: [Float]
    /// Background RMS floor used as reference for live SNR (dB) calculations.
    let rmsFloor: Float
    let frameCount: Int
    let calibratedAt: Date

    static let minimumRmsFloor: Float = 1e-4

    init(
        bandFloors: [Float],
        bandMargins: [Float]? = nil,
        rmsFloor: Float,
        frameCount: Int,
        calibratedAt: Date
    ) {
        self.bandFloors = bandFloors
        self.bandMargins = bandMargins ?? [Float](repeating: 0.6, count: bandFloors.count)
        self.rmsFloor = rmsFloor
        self.frameCount = frameCount
        self.calibratedAt = calibratedAt
    }

    /// Computes instantaneous SNR in dB relative to `rmsFloor` (clamped to -20 ... +60 dB).
    func snrDb(for rms: Float) -> Float {
        Self.computeSnrDb(rms: rms, floorRms: rmsFloor)
    }

    static func computeSnrDb(rms: Float, floorRms: Float) -> Float {
        let safeSignal = max(rms, 1e-6)
        let safeFloor = max(floorRms, minimumRmsFloor)
        let db = 20.0 * log10f(safeSignal / safeFloor)
        return max(-20.0, min(60.0, db))
    }

    /// Extracts positive above-floor spectral excess (ReLU-gated log-SNR).
    ///
    /// Why ReLU gating instead of mean-subtraction alone:
    /// In noisy rooms with a quiet target tone, ~20 of the 24 bands are still dominated by fluctuating
    /// ambient noise. Mean-centering keeps those 20 noisy bands in the L2 norm, dragging cosine similarity
    /// down to ~0.40. Gating out energy below `bandFloor + margin` zeroes out the background bands so
    /// cosine similarity focuses cleanly on the target sound's tonal peaks.
    func normalize(rawLogBands: [Float], strength: Float) -> [Float] {
        guard rawLogBands.count == bandFloors.count, strength > 0 else {
            return FeatureExtractor.normalizeBands(rawLogBands)
        }
        let clampedStrength = max(0, min(1, strength))
        var excess = [Float](repeating: 0, count: rawLogBands.count)

        for i in 0..<rawLogBands.count {
            let margin = i < bandMargins.count ? bandMargins[i] : 0.6
            let gateFloor = bandFloors[i] + margin * clampedStrength
            let delta = rawLogBands[i] - gateFloor
            excess[i] = delta > 0 ? delta : 0
        }

        return excess
    }

    /// Builds a robust `NoiseProfile` from ambient frames collected during calibration.
    /// Uses per-band median + 85th-percentile margin and lower-70% RMS mean.
    static func estimate(
        rawLogFrames: [[Float]],
        frameRmsValues: [Float],
        now: Date = Date()
    ) -> NoiseProfile? {
        guard !rawLogFrames.isEmpty,
              let bandCount = rawLogFrames.first?.count,
              bandCount > 0,
              !frameRmsValues.isEmpty else {
            return nil
        }

        var bandFloors = [Float](repeating: 0, count: bandCount)
        var bandMargins = [Float](repeating: 0.6, count: bandCount)
        var column = [Float]()
        column.reserveCapacity(rawLogFrames.count)

        for band in 0..<bandCount {
            column.removeAll(keepingCapacity: true)
            for frame in rawLogFrames where frame.count == bandCount {
                column.append(frame[band])
            }
            guard !column.isEmpty else { continue }
            column.sort()
            let mid = column.count / 2
            let median = (column.count % 2 == 1)
                ? column[mid]
                : 0.5 * (column[mid - 1] + column[mid])
            let p85Index = min(column.count - 1, Int(Double(column.count) * 0.85))
            let spread = max(0.35, min(2.0, column[p85Index] - median))

            bandFloors[band] = median
            bandMargins[band] = spread
        }

        let sortedRms = frameRmsValues.sorted()
        let keepCount = max(1, Int(ceil(Double(sortedRms.count) * 0.70)))
        let rmsSum = sortedRms.prefix(keepCount).reduce(Float(0), +)
        let robustRms = max(minimumRmsFloor, rmsSum / Float(keepCount))

        return NoiseProfile(
            bandFloors: bandFloors,
            bandMargins: bandMargins,
            rmsFloor: robustRms,
            frameCount: rawLogFrames.count,
            calibratedAt: now
        )
    }
}
