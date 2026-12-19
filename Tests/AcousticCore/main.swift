import Foundation

// Standalone macOS unit test suite for SaberaHackathonApp core acoustic modules
// (Models / DSP / Matcher / State).
//
// Invariant-based assertions only: does not rely on default AcousticConfig thresholds
// or exact numeric values from NoiseProfile.normalize so DSP tuning can evolve freely.

private var passedCount = 0
private var failedCount = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passedCount += 1
        print("  [PASS] \(message)")
    } else {
        failedCount += 1
        print("  [FAIL] \(message)")
    }
}

private func l2Norm(_ vector: [Float]) -> Float {
    CosineWindowMatcher.l2Norm(vector)
}

/// Generates colored steady room noise (low-frequency hum + broadband noise) with a deterministic seed.
private func makeColoredRoomNoise(sampleCount: Int, amplitude: Float, seed: UInt64) -> [Float] {
    var out = [Float](repeating: 0, count: sampleCount)
    var rng = seed
    let twoPi = 2.0 * Double.pi
    for i in 0..<sampleCount {
        let t = Double(i) / 16_000.0
        let hum = Float(0.65 * sin(twoPi * 200.0 * t) + 0.35 * sin(twoPi * 350.0 * t))
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        let white = (Float((rng >> 33) & 0x7FFFFFFF) / Float(0x7FFFFFFF) * 2.0 - 1.0) * 0.45
        out[i] = max(-1.0, min(1.0, (hum + white) * amplitude))
    }
    return out
}

/// Generates a clean tonal burst (dual-frequency chime) for matcher & onset tests.
private func makeTonalBurst(
    sampleCount: Int,
    freqA: Double,
    freqB: Double,
    amplitude: Float
) -> [Float] {
    var out = [Float](repeating: 0, count: sampleCount)
    let twoPi = 2.0 * Double.pi
    for i in 0..<sampleCount {
        let t = Double(i) / 16_000.0
        let s = sin(twoPi * freqA * t) + 0.4 * sin(twoPi * freqB * t)
        out[i] = max(-1.0, min(1.0, Float(s) * amplitude))
    }
    return out
}

// MARK: - 1. NoiseProfile Properties

print("=== 1. NoiseProfile Properties ===")
do {
    let extractor = FeatureExtractor(sampleRate: 16_000, fftSize: 512, hopSize: 256, bandCount: 24)

    // Build calibration noise frames
    let calSamples = makeColoredRoomNoise(sampleCount: 16_000, amplitude: 0.05, seed: 0x1001)
    var calRawFrames: [[Float]] = []
    var calRmsValues: [Float] = []
    var offset = 0
    while offset + extractor.fftSize <= calSamples.count {
        let slice = calSamples[offset..<(offset + extractor.fftSize)]
        calRawFrames.append(extractor.extractRawLogBands(from: slice))
        calRmsValues.append(FeatureExtractor.computeRms(Array(slice)))
        offset += extractor.hopSize
    }

    // Property 1a: When uncalibrated (no profile) or strength == 0, output matches FeatureExtractor.normalizeBands
    let testTone = makeTonalBurst(sampleCount: 512, freqA: 1200, freqB: 2400, amplitude: 0.35)
    let rawTone = extractor.extractRawLogBands(from: testTone[...])
    let baselineNormalized = FeatureExtractor.normalizeBands(rawTone)
    let extractFrameResult = extractor.extractFrame(from: testTone[...])
    expect(
        baselineNormalized == extractFrameResult,
        "Uncalibrated feature extraction matches FeatureExtractor.normalizeBands"
    )

    let profile = NoiseProfile.estimate(rawLogFrames: calRawFrames, frameRmsValues: calRmsValues)
    expect(profile != nil, "NoiseProfile.estimate produces a valid profile from ambient frames")

    if let profile {
        let zeroStrengthResult = profile.normalize(rawLogBands: rawTone, strength: 0.0)
        expect(
            zeroStrengthResult == baselineNormalized,
            "NoiseProfile.normalize with strength=0 matches FeatureExtractor.normalizeBands"
        )

        // Property 1b: Noise-only frames become smaller in magnitude after noise-floor compensation
        let evalNoise = makeColoredRoomNoise(sampleCount: 8_192, amplitude: 0.05, seed: 0x2002)
        var beforeNormSum: Float = 0
        var afterNormSum: Float = 0
        var frameCount = 0
        var pos = 0
        while pos + extractor.fftSize <= evalNoise.count {
            let raw = extractor.extractRawLogBands(from: evalNoise[pos..<(pos + extractor.fftSize)])
            let before = FeatureExtractor.normalizeBands(raw)
            let after = profile.normalize(rawLogBands: raw, strength: 1.0)
            beforeNormSum += l2Norm(before)
            afterNormSum += l2Norm(after)
            frameCount += 1
            pos += extractor.hopSize
        }
        let avgBefore = beforeNormSum / Float(max(1, frameCount))
        let avgAfter = afterNormSum / Float(max(1, frameCount))
        expect(
            avgAfter < avgBefore,
            String(format: "Noise-only frame energy shrinks after calibration (%.3f -> %.3f)", avgBefore, avgAfter)
        )
    }
}

// MARK: - 2. OnsetGate Properties

print("=== 2. OnsetGate Properties ===")
do {
    var cfg = AcousticConfig()
    cfg.enableOnsetGate = true
    cfg.minSignalRms = 0.008
    cfg.onsetSnrThresholdDb = 6.0
    cfg.onsetFluxThreshold = 1.2
    cfg.onsetHoldSeconds = 1.5

    let gate = OnsetGate(config: cfg)
    let floorBands = [Float](repeating: -10.0, count: 24)
    let profile = NoiseProfile(
        bandFloors: floorBands,
        rmsFloor: 0.012,
        frameCount: 60,
        calibratedAt: Date(timeIntervalSince1970: 1_000)
    )
    let t0 = Date(timeIntervalSince1970: 2_000)

    // Property 2a: Silence keeps gate closed
    let silentDecision = gate.evaluate(
        rms: 0.0005,
        rawLogBands: [Float](repeating: -18.0, count: 24),
        noiseProfile: profile,
        now: t0
    )
    expect(!silentDecision.isOpen, "Silence keeps OnsetGate closed")

    // Property 2b: Steady noise around noise floor keeps gate closed
    var allSteadyClosed = true
    for step in 1...10 {
        let d = gate.evaluate(
            rms: 0.0125,
            rawLogBands: floorBands,
            noiseProfile: profile,
            now: t0.addingTimeInterval(Double(step) * 0.05)
        )
        if d.isOpen {
            allSteadyClosed = false
        }
    }
    expect(allSteadyClosed, "Steady ambient noise at floor level keeps OnsetGate closed")

    // Property 2c: Clear sound onset opens gate and holds for onsetHoldSeconds
    let onsetTime = t0.addingTimeInterval(1.0)
    let onsetBands = [Float](repeating: -5.5, count: 24)
    let onsetDecision = gate.evaluate(
        rms: 0.055,
        rawLogBands: onsetBands,
        noiseProfile: profile,
        now: onsetTime
    )
    expect(onsetDecision.isOpen && onsetDecision.didTriggerOnset, "Sound onset opens OnsetGate")

    let holdDecision = gate.evaluate(
        rms: 0.012,
        rawLogBands: floorBands,
        noiseProfile: profile,
        now: onsetTime.addingTimeInterval(0.8)
    )
    expect(holdDecision.isOpen, "OnsetGate remains open during onsetHoldSeconds")

    let afterHoldDecision = gate.evaluate(
        rms: 0.012,
        rawLogBands: floorBands,
        noiseProfile: profile,
        now: onsetTime.addingTimeInterval(1.8)
    )
    expect(!afterHoldDecision.isOpen, "OnsetGate closes after onsetHoldSeconds elapses")

    // Property 2d: Stage 0 fallback (enableOnsetGate = false) bypasses gate
    var bypassCfg = cfg
    bypassCfg.enableOnsetGate = false
    gate.config = bypassCfg
    let bypassDecision = gate.evaluate(
        rms: 0.0005,
        rawLogBands: [Float](repeating: -18.0, count: 24),
        noiseProfile: profile,
        now: onsetTime.addingTimeInterval(2.0)
    )
    expect(bypassDecision.isOpen, "Disabling OnsetGate bypasses gating (Stage 0 compatibility)")
}

// MARK: - 3. CosineWindowMatcher Properties

print("=== 3. CosineWindowMatcher Properties ===")
do {
    let extractor = FeatureExtractor(sampleRate: 16_000, fftSize: 512, hopSize: 256, bandCount: 24)
    let matcher = CosineWindowMatcher()

    let toneA = makeTonalBurst(sampleCount: 8_192, freqA: 660, freqB: 1320, amplitude: 0.4)
    let toneB = makeTonalBurst(sampleCount: 8_192, freqA: 2800, freqB: 4200, amplitude: 0.4)
    let framesA = extractor.extractFrames(from: toneA)
    let framesB = extractor.extractFrames(from: toneB)

    expect(matcher.match(recentFrames: framesA, slots: []) == nil, "Matcher returns nil when no slots are registered")

    let slotA = SoundSlot(label: "CHIME", iconKind: .doubleFrame, templateFrames: framesA)
    let slotB = SoundSlot(label: "TIMER", iconKind: .circle, templateFrames: framesB)
    let negSlot = SoundSlot(label: "NEG", iconKind: .triangle, templateFrames: framesA, isNegative: true)

    let matchA = matcher.match(recentFrames: framesA, slots: [slotA, slotB, negSlot])
    expect(matchA?.bestSlot.id == slotA.id, "Tone A selects slot A over slot B")
    expect(matchA?.scoresBySlotId[negSlot.id] == nil, "Negative slots are excluded from positive matching")

    let scoreAA = matchA?.scoresBySlotId[slotA.id] ?? 0
    let scoreAB = matchA?.scoresBySlotId[slotB.id] ?? 1
    expect(scoreAA > scoreAB + 0.3, String(format: "Same-sound similarity clearly exceeds cross-sound (%.3f vs %.3f)", scoreAA, scoreAB))
}

// MARK: - 4. DetectionStateMachine (Consecutive Hits, Cooldown, Tap Dismiss -> Idle)

print("=== 4. DetectionStateMachine Properties ===")
do {
    var cfg = AcousticConfig()
    cfg.similarityThreshold = 0.78
    cfg.minSignalRms = 0.01
    cfg.consecutiveHits = 3
    cfg.cooldownSeconds = 3.0
    cfg.alertDisplaySeconds = 2.0

    let sm = DetectionStateMachine(config: cfg)
    let slotA = SoundSlot(label: "DOORBELL", iconKind: .doubleFrame, templateFrames: [[1, 0]])
    let slotB = SoundSlot(label: "TIMER", iconKind: .circle, templateFrames: [[0, 1]])

    let highA = MatchResult(bestSlot: slotA, bestScore: 0.90, scoresBySlotId: [slotA.id: 0.90])
    let highB = MatchResult(bestSlot: slotB, bestScore: 0.88, scoresBySlotId: [slotB.id: 0.88])
    let lowA = MatchResult(bestSlot: slotA, bestScore: 0.40, scoresBySlotId: [slotA.id: 0.40])

    let t0 = Date(timeIntervalSince1970: 5_000)

    // Consecutive hits hysteresis
    let h1 = sm.evaluate(matchResult: highA, inputRms: 0.05, now: t0)
    let h2 = sm.evaluate(matchResult: highA, inputRms: 0.05, now: t0.addingTimeInterval(0.05))
    expect(h1.triggeredEvent == nil && h2.triggeredEvent == nil && sm.state == .idle, "1-2 hits stay idle when consecutiveHits=3")

    // Interruption resets hit streak
    _ = sm.evaluate(matchResult: lowA, inputRms: 0.05, now: t0.addingTimeInterval(0.10))
    let afterBreak = sm.evaluate(matchResult: highA, inputRms: 0.05, now: t0.addingTimeInterval(0.15))
    expect(afterBreak.triggeredEvent == nil, "Below-threshold frame resets consecutive hit streak")

    // Reaching 3 consecutive hits triggers Detected state
    _ = sm.evaluate(matchResult: highA, inputRms: 0.05, now: t0.addingTimeInterval(0.20))
    let detected = sm.evaluate(matchResult: highA, inputRms: 0.05, now: t0.addingTimeInterval(0.25))
    expect(detected.state.isDetected && detected.triggeredEvent?.slotId == slotA.id, "3rd consecutive hit transitions idle -> detected")

    // Tap dismiss transitions detected -> idle immediately
    let dismissed = sm.dismissAlert()
    expect(dismissed.state == .idle && dismissed.stateChanged, "Tap dismissAlert transitions detected -> idle")

    // Per-slot cooldown suppresses re-triggering slot A within cooldownSeconds
    let tCooldown = t0.addingTimeInterval(1.0)
    _ = sm.evaluate(matchResult: highA, inputRms: 0.05, now: tCooldown)
    _ = sm.evaluate(matchResult: highA, inputRms: 0.05, now: tCooldown.addingTimeInterval(0.05))
    let blockedA = sm.evaluate(matchResult: highA, inputRms: 0.05, now: tCooldown.addingTimeInterval(0.10))
    expect(blockedA.triggeredEvent == nil && sm.state == .idle, "Cooldown blocks re-trigger for same slot")

    // Independent slot B triggers even while slot A is cooling down
    _ = sm.evaluate(matchResult: highB, inputRms: 0.05, now: tCooldown.addingTimeInterval(0.20))
    _ = sm.evaluate(matchResult: highB, inputRms: 0.05, now: tCooldown.addingTimeInterval(0.25))
    let triggeredB = sm.evaluate(matchResult: highB, inputRms: 0.05, now: tCooldown.addingTimeInterval(0.30))
    expect(triggeredB.state.isDetected && triggeredB.triggeredEvent?.slotId == slotB.id, "Cooldown is per-slot: slot B triggers independently")

    // Auto-dismiss timer via tick() returns detected -> idle
    let autoIdle = sm.tick(now: tCooldown.addingTimeInterval(2.5))
    expect(autoIdle.state == .idle && autoIdle.stateChanged, "tick() auto-dismisses expired alert back to idle")

    // After cooldown elapses (> 3.0s since t0+0.25), slot A can trigger again
    let tAfterCooldown = t0.addingTimeInterval(3.5)
    _ = sm.evaluate(matchResult: highA, inputRms: 0.05, now: tAfterCooldown)
    _ = sm.evaluate(matchResult: highA, inputRms: 0.05, now: tAfterCooldown.addingTimeInterval(0.05))
    let retriggeredA = sm.evaluate(matchResult: highA, inputRms: 0.05, now: tAfterCooldown.addingTimeInterval(0.10))
    expect(retriggeredA.state.isDetected && retriggeredA.triggeredEvent?.slotId == slotA.id, "Same slot triggers again once cooldown expires")
}

// MARK: - 5. NoiseFloorTracker Properties

print("=== 5. NoiseFloorTracker Properties ===")
do {
    let extractor = FeatureExtractor(sampleRate: 16_000, fftSize: 512, hopSize: 256, bandCount: 24)

    /// Feeds `samples` hop by hop (rolling 512 window, like the DSP loop) and returns every profile the tracker emits.
    func feed(_ tracker: inout NoiseFloorTracker, _ samples: [Float], profile: inout NoiseProfile?) -> [NoiseProfile] {
        var rolling = [Float](repeating: 0, count: extractor.fftSize)
        var emitted: [NoiseProfile] = []
        var start = 0
        while start + extractor.hopSize <= samples.count {
            rolling.replaceSubrange(0..<(extractor.fftSize - extractor.hopSize), with: rolling[extractor.hopSize...])
            rolling.replaceSubrange((extractor.fftSize - extractor.hopSize)..., with: samples[start..<(start + extractor.hopSize)])
            if let updated = tracker.observe(
                rawLogBands: extractor.extractRawLogBands(from: rolling[...]),
                rms: FeatureExtractor.computeRms(rolling),
                currentProfile: profile
            ) {
                profile = updated
                emitted.append(updated)
            }
            start += extractor.hopSize
        }
        return emitted
    }

    // 5a: Without a profile, the tracker produces one after its ~3 s window fills.
    var tracker = NoiseFloorTracker()
    var profile: NoiseProfile?
    let quiet = makeColoredRoomNoise(sampleCount: 16_000 * 4, amplitude: 0.01, seed: 0x5001)
    let first = feed(&tracker, quiet, profile: &profile)
    expect(first.count == 1 && profile != nil, "Tracker creates a profile once its window fills (no profile yet)")

    // 5b: A steady venue does not keep re-estimating the profile.
    let steady = feed(&tracker, makeColoredRoomNoise(sampleCount: 16_000 * 4, amplitude: 0.01, seed: 0x5002), profile: &profile)
    expect(steady.isEmpty, "Steady venue noise keeps the existing profile")

    // 5c: The venue gets much louder (stale floor) -> the profile is re-estimated with a higher floor.
    let quietFloor = profile?.rmsFloor ?? 0
    let loud = feed(&tracker, makeColoredRoomNoise(sampleCount: 16_000 * 4, amplitude: 0.06, seed: 0x5003), profile: &profile)
    expect(!loud.isEmpty && (profile?.rmsFloor ?? 0) > quietFloor * 2,
           String(format: "Louder venue re-estimates the floor (%.4f -> %.4f)", quietFloor, profile?.rmsFloor ?? 0))

    // 5d: A short loud sound inside a steady venue is not learned as noise.
    var eventTracker = NoiseFloorTracker()
    var eventProfile: NoiseProfile?
    _ = feed(&eventTracker, makeColoredRoomNoise(sampleCount: 16_000 * 4, amplitude: 0.01, seed: 0x5004), profile: &eventProfile)
    var withEvent = makeColoredRoomNoise(sampleCount: 16_000 * 4, amplitude: 0.01, seed: 0x5005)
    let burst = makeTonalBurst(sampleCount: 16_000, freqA: 660, freqB: 1320, amplitude: 0.4)
    for i in burst.indices { withEvent[16_000 + i] += burst[i] }
    let duringEvent = feed(&eventTracker, withEvent, profile: &eventProfile)
    expect(duringEvent.isEmpty, "A 1 s sound event does not trigger a noise-floor update")
}

// MARK: - 6. Stage 2 DTWWindowMatcher (Speed Warp & Negative Scoring)

print("=== 6. Stage 2 DTWWindowMatcher Properties ===")
do {
    let extractor = FeatureExtractor(sampleRate: 16_000, fftSize: 512, hopSize: 256, bandCount: 24)
    let dtw = DTWWindowMatcher()
    let cosine = CosineWindowMatcher()

    /// Two-note descending chime ("Pin-Pon") whose duration can be varied to test tempo warping.
    func makeTwoNoteChime(firstSec: Double, secondSec: Double) -> [Float] {
        let part1 = makeTonalBurst(sampleCount: Int(16_000 * firstSec), freqA: 659.25, freqB: 1318.5, amplitude: 0.4)
        let part2 = makeTonalBurst(sampleCount: Int(16_000 * secondSec), freqA: 523.25, freqB: 1046.5, amplitude: 0.4)
        return part1 + part2
    }

    let baseFrames = extractor.extractFrames(from: makeTwoNoteChime(firstSec: 0.28, secondSec: 0.28))
    let slowerFrames = extractor.extractFrames(from: makeTwoNoteChime(firstSec: 0.34, secondSec: 0.34))
    let differentFrames = extractor.extractFrames(from: makeTonalBurst(sampleCount: Int(16_000 * 0.56), freqA: 2600, freqB: 3900, amplitude: 0.4))

    let slotChime = SoundSlot(label: "DOORBELL", iconKind: .doubleFrame, templateFrames: baseFrames)
    let negSlot = SoundSlot(label: "NEG", iconKind: .triangle, templateFrames: differentFrames, isNegative: true)

    // 6a: Same-speed self-match is high
    let selfRes = dtw.match(recentFrames: baseFrames, slots: [slotChime])
    expect((selfRes?.bestScore ?? 0) > 0.90, String(format: "DTW self-match > 0.90 (got %.3f)", selfRes?.bestScore ?? 0))

    // 6b: Tempo-stretched (+21% slower) chime still matches strongly under DTW and beats rigid cosine
    let dtwSlow = dtw.match(recentFrames: slowerFrames, slots: [slotChime])?.bestScore ?? 0
    let cosSlow = cosine.match(recentFrames: slowerFrames, slots: [slotChime])?.bestScore ?? 0
    expect(dtwSlow > 0.85, String(format: "DTW absorbs slower chime tempo > 0.85 (got %.3f)", dtwSlow))
    expect(dtwSlow >= cosSlow, String(format: "DTW handles tempo warp >= Cosine (DTW %.3f vs Cos %.3f)", dtwSlow, cosSlow))

    // 6c: Different sound stays low on positive slot and scores high on negative slot
    let negRes = dtw.match(recentFrames: differentFrames, slots: [slotChime, negSlot])
    expect((negRes?.bestScore ?? 1) < 0.45, String(format: "DTW rejects unrelated sound < 0.45 (got %.3f)", negRes?.bestScore ?? 1))
    expect((negRes?.bestNegativeScore ?? 0) > 0.90, String(format: "DTW reports high bestNegativeScore for learned negative (got %.3f)", negRes?.bestNegativeScore ?? 0))
}

// MARK: - 7. Stage 2 Negative Margin & Post-Tap Double-Tap Grace Window

print("=== 7. Stage 2 Negative Suppression & Double-Tap Grace ===")
do {
    var cfg = AcousticConfig()
    cfg.similarityThreshold = 0.74
    cfg.minSignalRms = 0.01
    cfg.consecutiveHits = 2
    cfg.cooldownSeconds = 3.0
    cfg.alertDisplaySeconds = 3.0
    cfg.enableNegativeSuppression = true
    cfg.negativeMargin = 0.08
    cfg.negativeLearningGraceSeconds = 2.0

    let sm = DetectionStateMachine(config: cfg)
    let slot = SoundSlot(label: "DOORBELL", iconKind: .doubleFrame, templateFrames: [[1, 0]])
    let t0 = Date(timeIntervalSince1970: 9_000)

    // 7a: Positive 0.82 vs Negative 0.80 (margin 0.02 < 0.08) -> suppressed
    let suppressedMatch = MatchResult(
        bestSlot: slot,
        bestScore: 0.82,
        scoresBySlotId: [slot.id: 0.82],
        bestNegativeScore: 0.80
    )
    _ = sm.evaluate(matchResult: suppressedMatch, inputRms: 0.05, now: t0)
    let rSuppressed = sm.evaluate(matchResult: suppressedMatch, inputRms: 0.05, now: t0.addingTimeInterval(0.05))
    expect(rSuppressed.triggeredEvent == nil && sm.state == .idle, "Negative margin suppresses false alarm (pos 0.82 vs neg 0.80)")

    // 7b: Positive 0.90 vs Negative 0.30 (margin 0.60 >= 0.08) -> fires normally
    let cleanMatch = MatchResult(
        bestSlot: slot,
        bestScore: 0.90,
        scoresBySlotId: [slot.id: 0.90],
        bestNegativeScore: 0.30
    )
    _ = sm.evaluate(matchResult: cleanMatch, inputRms: 0.05, now: t0.addingTimeInterval(0.20))
    let rClean = sm.evaluate(matchResult: cleanMatch, inputRms: 0.05, now: t0.addingTimeInterval(0.25))
    expect(rClean.state.isDetected && rClean.triggeredEvent?.slotId == slot.id, "Clear positive beats negative margin and triggers")

    // 7c: Single-tap dismisses alert, then follow-up double-tap within 2.0 s still consumes candidate
    let tDismiss = t0.addingTimeInterval(0.50)
    let dismissed = sm.dismissAlert(now: tDismiss)
    expect(dismissed.state == .idle, "Single-tap dismiss clears HUD to idle")
    expect(sm.canRegisterNegative(now: tDismiss.addingTimeInterval(1.2)), "Negative learning remains available within 2.0 s after single-tap")

    let consumed = sm.consumeNegativeCandidate(now: tDismiss.addingTimeInterval(1.2))
    expect(consumed.event?.slotId == slot.id, "Follow-up double-tap within 2.0 s consumes last detection for negative learning")
    expect(!sm.canRegisterNegative(now: tDismiss.addingTimeInterval(1.3)), "Consumed candidate cannot be double-registered")

    // 7d: After grace window (> 2.0 s), double-tap does NOT register stale detection
    let tNext = t0.addingTimeInterval(5.0)
    _ = sm.evaluate(matchResult: cleanMatch, inputRms: 0.05, now: tNext)
    _ = sm.evaluate(matchResult: cleanMatch, inputRms: 0.05, now: tNext.addingTimeInterval(0.05))
    _ = sm.dismissAlert(now: tNext.addingTimeInterval(0.20))
    expect(!sm.canRegisterNegative(now: tNext.addingTimeInterval(2.50)), "Negative candidate expires after 2.0 s grace window")
}

// MARK: - 8. Stage 2 Negative Example Capture & Look-Alike Guard

print("=== 8. Stage 2 Negative Capture & Guard ===")
do {
    let extractor = FeatureExtractor(sampleRate: 16_000, fftSize: 512, hopSize: 256, bandCount: 24)

    /// Raw bands + RMS per hop, using a rolling 512 window like the DSP loop.
    func rawAndRms(_ samples: [Float]) -> (raw: [[Float]], rms: [Float]) {
        var rolling = [Float](repeating: 0, count: extractor.fftSize)
        var raw: [[Float]] = [], rms: [Float] = []
        var start = 0
        while start + extractor.hopSize <= samples.count {
            rolling.replaceSubrange(0..<(extractor.fftSize - extractor.hopSize), with: rolling[extractor.hopSize...])
            rolling.replaceSubrange((extractor.fftSize - extractor.hopSize)..., with: samples[start..<(start + extractor.hopSize)])
            raw.append(extractor.extractRawLogBands(from: rolling[...]))
            rms.append(FeatureExtractor.computeRms(rolling))
            start += extractor.hopSize
        }
        return (raw, rms)
    }

    // 0.5 s quiet, 0.5 s chime, 0.5 s quiet
    let quiet = makeColoredRoomNoise(sampleCount: 8_000, amplitude: 0.005, seed: 0x8001)
    let chime = makeTonalBurst(sampleCount: 8_000, freqA: 880, freqB: 1760, amplitude: 0.4)
    let clip = rawAndRms(quiet + chime + makeColoredRoomNoise(sampleCount: 8_000, amplitude: 0.005, seed: 0x8002))
    let chimeStart = 8_000 / 256, chimeEnd = 16_000 / 256

    // 8a: Trimming keeps the loud part only (like slot enrollment)
    let trimmed = NegativeExampleCapture.trimToActiveFrames(rawFrames: clip.raw, rmsValues: clip.rms)
    expect(trimmed.count >= chimeEnd - chimeStart && trimmed.count <= chimeEnd - chimeStart + 4,
           "Trimming keeps only the loud part (\(trimmed.count) frames for a \(chimeEnd - chimeStart)-frame sound)")

    // 8b: A trigger a few hops into the sound still captures the whole sound once the capture completes
    let triggerHop = chimeStart + 4
    var capture = NegativeExampleCapture(
        preTriggerRawFrames: Array(clip.raw[..<triggerHop].suffix(30)),
        preTriggerRms: Array(clip.rms[..<triggerHop].suffix(30)),
        postTriggerFrames: 30
    )
    let atTrigger = capture.trimmedRawFrames.count
    var hop = triggerHop
    while !capture.isComplete && hop < clip.raw.count {
        capture.append(rawBands: clip.raw[hop], rms: clip.rms[hop])
        hop += 1
    }
    expect(capture.isComplete && capture.trimmedRawFrames.count >= chimeEnd - chimeStart,
           "Capture completes after the trigger and holds the whole sound (\(atTrigger) -> \(capture.trimmedRawFrames.count) frames)")

    // 8c: Guard similarity is high for the same sound and low for an unrelated one
    let template = trimmed.map { FeatureExtractor.normalizeBands($0) }
    let sameSound = capture.trimmedRawFrames.map { FeatureExtractor.normalizeBands($0) }
    let otherClip = rawAndRms(quiet + makeTonalBurst(sampleCount: 8_000, freqA: 300, freqB: 2900, amplitude: 0.4))
    let otherSound = NegativeExampleCapture.trimToActiveFrames(rawFrames: otherClip.raw, rmsValues: otherClip.rms)
        .map { FeatureExtractor.normalizeBands($0) }
    let defaultGuard = AcousticConfig().negativeGuardSimilarity
    let sameSim = NegativeExampleCapture.templateSimilarity(sameSound, template)
    let otherSim = NegativeExampleCapture.templateSimilarity(otherSound, template)
    expect(sameSim >= defaultGuard, String(format: "Guard catches the enrolled sound itself (%.2f >= %.2f)", sameSim, defaultGuard))
    expect(otherSim < defaultGuard, String(format: "Guard lets an unrelated sound be learned (%.2f < %.2f)", otherSim, defaultGuard))
    expect(NegativeExampleCapture.templateSimilarity(template, sameSound) == sameSim, "Guard similarity does not depend on argument order")
}

// MARK: - 9. Stage 2 IMU Motion Suppression (MotionGate & StateMachine Integration)

print("=== 9. Stage 2 IMU Motion Suppression ===")
do {
    // Default config must have motion suppression OFF until BLE bandwidth is verified on device
    expect(AcousticConfig().enableMotionSuppression == false, "Motion suppression is OFF by default")

    var cfg = AcousticConfig()
    cfg.enableMotionSuppression = true
    cfg.motionGyroThresholdDps = 90.0
    cfg.motionAccelDeviationMilliG = 350.0
    cfg.motionHoldSeconds = 0.5
    cfg.motionStaleTimeoutSeconds = 0.5

    var gate = MotionGate()
    let t0 = Date(timeIntervalSince1970: 12_000)

    // 9a: Stationary -> not suppressed
    let still0 = MotionSample(timestampMs: 1_000, gyroXDps: 3, gyroYDps: -2, gyroZDps: 1, accelXMilliG: 10, accelYMilliG: -20, accelZMilliG: 1000)
    gate.observe(sample: still0, config: cfg, receivedAt: t0)
    expect(!gate.isWearerMoving(config: cfg, now: t0), "Stationary IMU is not treated as moving")

    // 9b: Large angular velocity -> suppressed
    let headTurn = MotionSample(timestampMs: 1_100, gyroXDps: 110, gyroYDps: 20, gyroZDps: 0, accelXMilliG: 0, accelYMilliG: 0, accelZMilliG: 1000)
    gate.observe(sample: headTurn, config: cfg, receivedAt: t0.addingTimeInterval(0.10))
    expect(gate.isWearerMoving(config: cfg, now: t0.addingTimeInterval(0.10)), "Large gyro rotation is treated as moving")

    // 9c: Hold window uses sensor timestampMs (not wall-clock arrival time) and clears after hold expires
    // Advance wall clock by 0.60 s across two still samples whose timestampMs only moved +200 ms -> still held!
    let stillHold1 = MotionSample(timestampMs: 1_200, gyroXDps: 1, gyroYDps: 0, gyroZDps: 0, accelXMilliG: 0, accelYMilliG: 0, accelZMilliG: 1000)
    gate.observe(sample: stillHold1, config: cfg, receivedAt: t0.addingTimeInterval(0.40))
    expect(gate.isWearerMoving(config: cfg, now: t0.addingTimeInterval(0.45)), "Moving state holds during post-motion window (+100ms timestampMs)")

    let stillHold2 = MotionSample(timestampMs: 1_300, gyroXDps: 0, gyroYDps: 0, gyroZDps: 0, accelXMilliG: 0, accelYMilliG: 0, accelZMilliG: 1000)
    gate.observe(sample: stillHold2, config: cfg, receivedAt: t0.addingTimeInterval(0.70))
    expect(gate.isWearerMoving(config: cfg, now: t0.addingTimeInterval(0.75)), "Hold window relies on timestampMs (+200ms <= 500ms) even when wall-clock since motion exceeded 0.5s")

    let stillCleared = MotionSample(timestampMs: 1_650, gyroXDps: 0, gyroYDps: 0, gyroZDps: 0, accelXMilliG: 0, accelYMilliG: 0, accelZMilliG: 1000)
    gate.observe(sample: stillCleared, config: cfg, receivedAt: t0.addingTimeInterval(0.80))
    expect(!gate.isWearerMoving(config: cfg, now: t0.addingTimeInterval(0.80)), "Moving state clears once timestampMs advances past holdSeconds (+550ms > 500ms)")

    // 9d: Acceleration deviation from 1G (walking/impact) also suppresses, and stale/dropped IMU fails open
    let footstep = MotionSample(timestampMs: 2_000, gyroXDps: 5, gyroYDps: 0, gyroZDps: 0, accelXMilliG: 0, accelYMilliG: 0, accelZMilliG: 1450)
    let tStep = t0.addingTimeInterval(2.0)
    gate.observe(sample: footstep, config: cfg, receivedAt: tStep)
    expect(gate.isWearerMoving(config: cfg, now: tStep.addingTimeInterval(0.20)), "Large accel deviation from 1G is treated as moving")
    expect(!gate.isWearerMoving(config: cfg, now: tStep.addingTimeInterval(0.60)), "Dropped/stale IMU (> staleTimeoutSeconds) fails open (not moving)")

    // 9e: Feature OFF has no effect even under violent motion
    var offCfg = cfg
    offCfg.enableMotionSuppression = false
    var offGate = MotionGate()
    let violent = MotionSample(timestampMs: 3_000, gyroXDps: 300, gyroYDps: 200, gyroZDps: 100, accelXMilliG: 1000, accelYMilliG: 1000, accelZMilliG: 2000)
    offGate.observe(sample: violent, config: offCfg, receivedAt: t0)
    expect(!offGate.isWearerMoving(config: offCfg, now: t0), "Motion suppression OFF has no effect even during violent motion")

    // 9f: While moving, a clear match still fires but a marginal one needs the boosted threshold
    var smCfg = AcousticConfig()
    smCfg.similarityThreshold = 0.70
    smCfg.motionThresholdBoost = 0.08
    smCfg.minSignalRms = 0.005
    smCfg.consecutiveHits = 3
    smCfg.cooldownSeconds = 2.0
    smCfg.enableNegativeSuppression = false
    let slot = SoundSlot(label: "DOORBELL", iconKind: .doubleFrame, templateFrames: [[1, 0]])
    let clear = MatchResult(bestSlot: slot, bestScore: 0.92, scoresBySlotId: [slot.id: 0.92])
    let marginal = MatchResult(bestSlot: slot, bestScore: 0.74, scoresBySlotId: [slot.id: 0.74])

    let smClear = DetectionStateMachine(config: smCfg)
    _ = smClear.evaluate(matchResult: clear, inputRms: 0.05, isWearerMoving: true, now: t0)
    _ = smClear.evaluate(matchResult: clear, inputRms: 0.05, isWearerMoving: true, now: t0.addingTimeInterval(0.02))
    let rClear = smClear.evaluate(matchResult: clear, inputRms: 0.05, isWearerMoving: true, now: t0.addingTimeInterval(0.04))
    expect(rClear.triggeredEvent?.slotId == slot.id, "A clear chime (0.92) is still announced while the wearer is moving")

    let smMarginal = DetectionStateMachine(config: smCfg)
    _ = smMarginal.evaluate(matchResult: marginal, inputRms: 0.05, isWearerMoving: true, now: t0)
    _ = smMarginal.evaluate(matchResult: marginal, inputRms: 0.05, isWearerMoving: true, now: t0.addingTimeInterval(0.02))
    let rMarginal = smMarginal.evaluate(matchResult: marginal, inputRms: 0.05, isWearerMoving: true, now: t0.addingTimeInterval(0.04))
    expect(rMarginal.triggeredEvent == nil && smMarginal.state == .idle, "A marginal match (0.74 < 0.70 + 0.08) does not fire while moving")

    // Moving resets the streak of marginal hits; once still, 3 fresh marginal hits fire normally
    _ = smMarginal.evaluate(matchResult: marginal, inputRms: 0.05, isWearerMoving: false, now: t0.addingTimeInterval(0.06))
    let rStill2 = smMarginal.evaluate(matchResult: marginal, inputRms: 0.05, isWearerMoving: false, now: t0.addingTimeInterval(0.08))
    expect(rStill2.triggeredEvent == nil, "Hits counted while moving do not carry over")
    let rStill3 = smMarginal.evaluate(matchResult: marginal, inputRms: 0.05, isWearerMoving: false, now: t0.addingTimeInterval(0.10))
    expect(rStill3.triggeredEvent?.slotId == slot.id, "The same marginal match fires normally once the wearer is still")
}

print("\nAcousticCore Tests Summary: \(passedCount) passed, \(failedCount) failed")
if failedCount > 0 {
    exit(1)
}
