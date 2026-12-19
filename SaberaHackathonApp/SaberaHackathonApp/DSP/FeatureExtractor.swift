import Accelerate
import Foundation

/// On-device spectral feature extractor using Accelerate / vDSP.
/// Pipeline: DC removal -> Hann window -> Real FFT -> Power Spectrum -> 24 Mel-spaced log-energy bands.
///
/// Immutable after initialization (`fftSetup` is read-only during `vDSP_fft_zrip`), making
/// `extractFrame` and `extractFrames` safe to call from background DSP queues.
final class FeatureExtractor: @unchecked Sendable {
    let sampleRate: Double
    let fftSize: Int
    let hopSize: Int
    let bandCount: Int

    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private let hannWindow: [Float]
    private let filterBank: [[(bin: Int, weight: Float)]]
    private let epsilon: Float = 1e-10

    init(
        sampleRate: Double = 16_000,
        fftSize: Int = 512,
        hopSize: Int = 256,
        bandCount: Int = 24
    ) {
        precondition(fftSize > 0 && (fftSize & (fftSize - 1)) == 0, "fftSize must be a power of 2")
        precondition(hopSize > 0 && hopSize <= fftSize, "hopSize must be in 1...fftSize")
        precondition(bandCount > 0, "bandCount must be positive")

        self.sampleRate = sampleRate
        self.fftSize = fftSize
        self.hopSize = hopSize
        self.bandCount = bandCount
        self.log2n = vDSP_Length(log2(Double(fftSize)))

        guard let setup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("Failed to allocate vDSP FFTSetup for size \(fftSize)")
        }
        self.fftSetup = setup

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.hannWindow = window

        self.filterBank = Self.buildMelFilterBank(
            sampleRate: sampleRate,
            fftSize: fftSize,
            bandCount: bandCount,
            minFreqHz: 120.0,
            maxFreqHz: min(7_800.0, sampleRate * 0.49)
        )
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    /// Computes RMS amplitude of an audio buffer using vDSP.
    static func computeRms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        return rms
    }

    /// Extracts a single `bandCount`-dimensional mean-centered log-energy feature vector from `fftSize` samples.
    func extractFrame(from samples: ArraySlice<Float>) -> [Float] {
        let rawBands = extractRawLogBands(from: samples)
        return Self.normalizeBands(rawBands)
    }

    /// Extracts un-centered 24-band Mel-spaced log-energy values (`log(max(energy, eps))`).
    /// Used by Stage 1 `NoiseProfile` and `OnsetGate` before frame-wise mean removal.
    func extractRawLogBands(from samples: ArraySlice<Float>) -> [Float] {
        guard samples.count == fftSize else {
            var padded = Array(samples.prefix(fftSize))
            if padded.count < fftSize {
                padded.append(contentsOf: repeatElement(0, count: fftSize - padded.count))
            }
            return extractRawLogBands(from: padded[...])
        }

        let halfSize = fftSize / 2

        // 1. Copy frame & remove DC offset
        var windowed = Array(samples)
        var mean: Float = 0
        vDSP_meanv(windowed, 1, &mean, vDSP_Length(fftSize))
        var negMean = -mean
        vDSP_vsadd(windowed, 1, &negMean, &windowed, 1, vDSP_Length(fftSize))

        // 2. Apply Hann window
        vDSP_vmul(windowed, 1, hannWindow, 1, &windowed, 1, vDSP_Length(fftSize))

        // 3. Real FFT using safely scoped pointers
        var realPart = [Float](repeating: 0, count: halfSize)
        var imagPart = [Float](repeating: 0, count: halfSize)
        var magnitudes = [Float](repeating: 0, count: halfSize + 1)

        realPart.withUnsafeMutableBufferPointer { realBuf in
            imagPart.withUnsafeMutableBufferPointer { imagBuf in
                guard let realBase = realBuf.baseAddress,
                      let imagBase = imagBuf.baseAddress else { return }
                var splitComplex = DSPSplitComplex(realp: realBase, imagp: imagBase)

                windowed.withUnsafeBufferPointer { inputBuf in
                    inputBuf.baseAddress?.withMemoryRebound(to: DSPComplex.self, capacity: halfSize) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(halfSize))
                    }
                }

                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(FFT_FORWARD))

                // Packed Nyquist lives in imagp[0]; extract DC & Nyquist before zvmags
                let dcReal = splitComplex.realp[0]
                let nyquistReal = splitComplex.imagp[0]
                splitComplex.imagp[0] = 0

                magnitudes.withUnsafeMutableBufferPointer { magBuf in
                    guard let magBase = magBuf.baseAddress else { return }
                    vDSP_zvmags(&splitComplex, 1, magBase, 1, vDSP_Length(halfSize))
                    magBase[0] = dcReal * dcReal
                    magBase[halfSize] = nyquistReal * nyquistReal
                }
            }
        }

        // Normalize FFT power scaling (vDSP real FFT multiplies by 2)
        var scale = 1.0 / Float(4 * fftSize)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(magnitudes.count))

        // 4. Mel-spaced 24-band log energy with epsilon clamping
        var bands = [Float](repeating: 0, count: bandCount)
        for bandIndex in 0..<bandCount {
            var energy: Float = 0
            for (bin, weight) in filterBank[bandIndex] {
                energy += magnitudes[bin] * weight
            }
            bands[bandIndex] = logf(max(energy, epsilon))
        }

        return bands
    }

    /// Removes per-frame mean gain offset so cosine similarity focuses on spectral shape.
    static func normalizeBands(_ bands: [Float]) -> [Float] {
        guard !bands.isEmpty else { return [] }
        var centered = bands
        var bandMean: Float = 0
        vDSP_meanv(centered, 1, &bandMean, vDSP_Length(centered.count))
        var negBandMean = -bandMean
        vDSP_vsadd(centered, 1, &negBandMean, &centered, 1, vDSP_Length(centered.count))
        return centered
    }

    /// Extracts overlapping frames across an arbitrary sample buffer (used for enrollment templates).
    func extractFrames(from samples: [Float]) -> [[Float]] {
        guard samples.count >= fftSize else { return [] }
        var frames: [[Float]] = []
        let expectedCount = ((samples.count - fftSize) / hopSize) + 1
        frames.reserveCapacity(expectedCount)

        var start = 0
        while start + fftSize <= samples.count {
            let slice = samples[start..<(start + fftSize)]
            frames.append(extractFrame(from: slice))
            start += hopSize
        }
        return frames
    }

    // MARK: - Mel-like Triangular Filter Bank Construction

    private static func hzToMel(_ hz: Double) -> Double {
        2595.0 * log10(1.0 + hz / 700.0)
    }

    private static func melToHz(_ mel: Double) -> Double {
        700.0 * (pow(10.0, mel / 2595.0) - 1.0)
    }

    private static func buildMelFilterBank(
        sampleRate: Double,
        fftSize: Int,
        bandCount: Int,
        minFreqHz: Double,
        maxFreqHz: Double
    ) -> [[(bin: Int, weight: Float)]] {
        let minMel = hzToMel(minFreqHz)
        let maxMel = hzToMel(maxFreqHz)
        let numBins = (fftSize / 2) + 1

        let melPoints = (0...(bandCount + 1)).map { i in
            minMel + (maxMel - minMel) * (Double(i) / Double(bandCount + 1))
        }
        let hzPoints = melPoints.map(melToHz)
        let binPoints = hzPoints.map { hz in
            max(0, min(numBins - 1, Int(floor((Double(fftSize) + 1.0) * hz / sampleRate))))
        }

        var bank: [[(bin: Int, weight: Float)]] = []
        bank.reserveCapacity(bandCount)

        for m in 1...bandCount {
            let left = binPoints[m - 1]
            let center = max(left + 1, binPoints[m])
            let right = max(center + 1, min(numBins - 1, binPoints[m + 1]))

            var weights: [(bin: Int, weight: Float)] = []
            if center > left {
                for k in left..<center where k < numBins {
                    let w = Float(k - left) / Float(center - left)
                    if w > 0 { weights.append((k, w)) }
                }
            }
            if right > center {
                for k in center...right where k < numBins {
                    let w = Float(right - k) / Float(right - center)
                    if w > 0 { weights.append((k, w)) }
                }
            }
            // Guarantee at least the center bin contributes if band is very narrow
            if weights.isEmpty {
                let safeCenter = min(numBins - 1, max(0, binPoints[m]))
                weights.append((safeCenter, 1.0))
            }
            bank.append(weights)
        }
        return bank
    }
}
