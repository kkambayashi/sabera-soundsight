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

print("\nAcousticCore Tests Summary: \(passedCount) passed, \(failedCount) failed")
if failedCount > 0 {
    exit(1)
}
