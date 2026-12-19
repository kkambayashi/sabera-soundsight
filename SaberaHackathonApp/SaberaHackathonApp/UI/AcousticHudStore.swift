import Foundation
import Observation
import os

/// Snapshot produced on the background DSP queue and delivered to the UI at a throttled cadence.
private struct DspTelemetrySnapshot: Sendable {
    let rms: Float
    let scoresBySlotId: [UUID: Float]
    let transition: DetectionStateTransition
}

/// Coordinates the Stage 0 acoustic fingerprint pipeline:
/// AudioFrameSource -> RingBuffer -> FeatureExtractor (vDSP) -> SoundMatcher -> DetectionStateMachine -> GlassesHUDRenderer.
@MainActor
@Observable
final class AcousticHudStore {
    let sabera: SaberaService
    let hudRenderer: GlassesHUDRenderer

    // User-facing configuration & state
    var config: AcousticConfig {
        didSet {
            let updated = config
            dspQueue.async { [stateMachine] in
                stateMachine.config = updated
            }
        }
    }

    /// Stage 0 supports up to 2 sound slots.
    private(set) var slots: [SoundSlot]
    private(set) var selectedInputSource: AudioInputSourceKind
    private(set) var isMonitoring = false
    private(set) var hudState: AcousticHudState = .idle
    private(set) var inputRms: Float = 0
    private(set) var liveScoresBySlotId: [UUID: Float] = [:]
    private(set) var detectionLogs: [DetectionEvent] = []
    private(set) var recordingSlotId: UUID?
    private(set) var recordingProgress: Double = 0
    private(set) var statusMessage: String = "音声監視を開始して音を登録してください"
    private(set) var lastErrorMessage: String?

    var simulatedNoiseLevel: Float = 0.004 {
        didSet {
            simulatedSource.ambientNoiseLevel = simulatedNoiseLevel
        }
    }

    var enableHudIconBitmap: Bool = true {
        didSet {
            hudRenderer.enableIconBitmap = enableHudIconBitmap
        }
    }

    // Audio sources
    private let saberaMicSource: SaberaMicAudioSource
    private let iPhoneMicSource = IPhoneMicAudioSource()
    private let simulatedSource = SimulatedAudioSource()
    private var activeSource: AudioFrameSource?

    // Real-time DSP & matching components (run off MainActor)
    private let ringBuffer = RingBuffer<Float>(capacity: 32_768, repeating: 0)
    private let extractor: FeatureExtractor
    private let matcher: any SoundMatcher
    private let stateMachine: DetectionStateMachine
    private let dspQueue = DispatchQueue(label: "com.sabera.acoustic.dsp", qos: .userInitiated)
    private let dspStateLock = OSAllocatedUnfairLock(initialState: DspSharedState())

    private var dspLoopTask: Task<Void, Never>?
    private var hudTickTask: Task<Void, Never>?

    private struct DspSharedState: Sendable {
        var slots: [SoundSlot] = []
        var isRecording = false
        var recordingSlotId: UUID?
        var recordingTargetSamples = 16_000
        var recordedSamples: [Float] = []
    }

    init(
        sabera: SaberaService,
        config: AcousticConfig = AcousticConfig(),
        matcher: any SoundMatcher = CosineWindowMatcher()
    ) {
        self.sabera = sabera
        self.config = config
        self.hudRenderer = GlassesHUDRenderer(sabera: sabera)
        self.extractor = FeatureExtractor(
            sampleRate: config.sampleRate,
            fftSize: config.fftSize,
            hopSize: config.hopSize,
            bandCount: config.bandCount
        )
        self.matcher = matcher
        self.stateMachine = DetectionStateMachine(config: config)

        let defaultSlots = [
            SoundSlot(label: "TIMER", iconKind: .circle),
            SoundSlot(label: "CHIME", iconKind: .doubleFrame)
        ]
        self.slots = defaultSlots

        #if targetEnvironment(simulator)
        self.selectedInputSource = .simulator
        #else
        self.selectedInputSource = sabera.isConnected ? .saberaMic : .simulator
        #endif

        self.saberaMicSource = SaberaMicAudioSource(
            startStream: { [weak sabera] in sabera?.startMic() },
            stopStream: { [weak sabera] in sabera?.stopMic() },
            registerPcmHandler: { [weak sabera] handler in sabera?.setRawPcmHandler(handler) }
        )

        syncSlotsToDsp()
        bindSaberaCallbacks()
        startHudTickLoop()
        hudRenderer.renderIdle(registeredSlotCount: registeredSlotCount, rmsLevel: 0, forceFull: true)
    }

    var registeredSlotCount: Int {
        slots.filter(\.isRegistered).count
    }

    var stateBadgeText: String {
        if recordingSlotId != nil {
            return "REC"
        }
        switch hudState {
        case .idle:
            return "READY (\(registeredSlotCount))"
        case .detected(let event):
            return "MATCH: \(event.label)"
        }
    }

    // MARK: - SABERA Callbacks

    private func bindSaberaCallbacks() {
        sabera.onGesture = { [weak self] gesture in
            guard let self else { return }
            if gesture == .singleTap || gesture == .doubleTap {
                self.dismissDetectedAlert()
            }
        }
        sabera.onConnectionChanged = { [weak self] connected in
            guard let self else { return }
            if connected {
                self.selectInputSource(.saberaMic, restartIfMonitoring: true)
                self.forceRefreshHud()
                // Re-send once after BLE GATT services settle on initial connect/reconnect
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard let self, self.sabera.isConnected else { return }
                    self.forceRefreshHud()
                }
            } else if self.selectedInputSource == .saberaMic {
                self.selectInputSource(.simulator, restartIfMonitoring: self.isMonitoring)
            }
        }
    }

    /// Forces a full redraw of the current HUD state to the glasses (and live mirror).
    func forceRefreshHud() {
        switch hudState {
        case .idle:
            hudRenderer.renderIdle(
                registeredSlotCount: registeredSlotCount,
                rmsLevel: inputRms,
                forceFull: true
            )
        case .detected(let event):
            hudRenderer.renderDetected(event: event)
        }
        sabera.appendLog("HUD refreshed -> \(stateBadgeText)")
    }

    // MARK: - Monitoring Lifecycle

    func selectInputSource(_ source: AudioInputSourceKind, restartIfMonitoring: Bool = true) {
        let wasMonitoring = isMonitoring
        if wasMonitoring && restartIfMonitoring {
            stopMonitoring()
        }
        selectedInputSource = source
        lastErrorMessage = nil

        if wasMonitoring && restartIfMonitoring {
            startMonitoring()
        }
    }

    func toggleMonitoring() {
        if isMonitoring {
            stopMonitoring()
        } else {
            startMonitoring()
        }
    }

    func startMonitoring() {
        guard !isMonitoring else { return }
        lastErrorMessage = nil

        if selectedInputSource == .saberaMic && !sabera.isConnected {
            lastErrorMessage = "SABERA が未接続です。接続するか、iPhone Mic / Simulated を選択してください。"
            statusMessage = "SABERA 未接続のため開始できません"
            return
        }

        ringBuffer.reset()

        let source: AudioFrameSource
        switch selectedInputSource {
        case .saberaMic:
            source = saberaMicSource
        case .iPhoneMic:
            source = iPhoneMicSource
        case .simulator:
            source = simulatedSource
        }

        let buffer = ringBuffer
        source.onSamples = { samples in
            buffer.write(samples)
        }

        do {
            try source.start()
            activeSource = source
            isMonitoring = true
            statusMessage = "監視中 (\(selectedInputSource.rawValue))"
            sabera.appendLog("Acoustic monitor ON (\(selectedInputSource.rawValue))")
            startDspProcessingLoop()
            hudRenderer.renderIdle(registeredSlotCount: registeredSlotCount, rmsLevel: 0, forceFull: true)
        } catch {
            source.onSamples = nil
            lastErrorMessage = error.localizedDescription
            statusMessage = "音声入力の開始に失敗しました"
            sabera.appendLog("Audio start error: \(error.localizedDescription)")
        }
    }

    func stopMonitoring() {
        cancelRecording()
        dspLoopTask?.cancel()
        dspLoopTask = nil

        activeSource?.stop()
        activeSource?.onSamples = nil
        activeSource = nil
        isMonitoring = false
        inputRms = 0
        liveScoresBySlotId = [:]
        statusMessage = "監視停止中"
        sabera.appendLog("Acoustic monitor OFF")
    }

    // MARK: - Slot Management & Enrollment

    func updateSlotLabel(slotId: UUID, label: String) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].label = label
        syncSlotsToDsp()
    }

    func updateSlotIcon(slotId: UUID, iconKind: SoundIconKind) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].iconKind = iconKind
        syncSlotsToDsp()
    }

    func clearSlot(slotId: UUID) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].templateFrames = []
        liveScoresBySlotId[slotId] = 0
        syncSlotsToDsp()
        sabera.appendLog("Cleared slot: \(slots[idx].label)")
        if !hudState.isDetected {
            hudRenderer.renderIdle(registeredSlotCount: registeredSlotCount, rmsLevel: inputRms, forceFull: true)
        }
    }

    /// Starts a `config.recordDurationSeconds` recording into the specified slot using the currently active audio source.
    func startRecording(slotId: UUID) {
        guard let slot = slots.first(where: { $0.id == slotId }) else { return }

        if !isMonitoring {
            startMonitoring()
            guard isMonitoring else { return }
        }

        let targetSamples = Int(config.sampleRate * config.recordDurationSeconds)
        recordingSlotId = slotId
        recordingProgress = 0
        let durationText = String(format: "%.1f", config.recordDurationSeconds)
        statusMessage = "録音中: \(slot.label) (\(durationText)秒)..."

        dspStateLock.withLock { state in
            state.isRecording = true
            state.recordingSlotId = slotId
            state.recordingTargetSamples = targetSamples
            state.recordedSamples.removeAll(keepingCapacity: true)
            state.recordedSamples.reserveCapacity(targetSamples + 1024)
        }

        hudRenderer.renderRecording(slotLabel: slot.label, progress: 0)
        sabera.appendLog("Recording \(durationText)s -> \(slot.label)")
    }

    /// Convenience helper for Simulator/Demo: switches to Simulated source, plays a preset tone,
    /// and immediately enrolls it into the given slot via the real DSP pipeline.
    func recordSimulatedPreset(_ preset: SimulatedSoundPreset, into slotId: UUID) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        if slots[idx].label.isEmpty || slots[idx].label == "TIMER" || slots[idx].label == "CHIME" {
            slots[idx].label = preset.suggestedLabel
        }
        slots[idx].iconKind = preset.suggestedIcon
        syncSlotsToDsp()

        if selectedInputSource != .simulator {
            selectInputSource(.simulator, restartIfMonitoring: true)
        }
        if !isMonitoring {
            startMonitoring()
        }
        startRecording(slotId: slotId)
        // Keep the preset at its native 1.0 s length: presets stretch with duration, and `playSimulatedSound`
        // plays them at 0.9 s, so a longer enrollment tone would no longer match the test playback.
        simulatedSource.trigger(preset: preset, durationSeconds: 1.0)
    }

    /// Plays a synthesized test sound through `SimulatedAudioSource` to test live detection end-to-end.
    func playSimulatedSound(_ preset: SimulatedSoundPreset) {
        if selectedInputSource != .simulator {
            selectInputSource(.simulator, restartIfMonitoring: true)
        }
        if !isMonitoring {
            startMonitoring()
        }
        simulatedSource.trigger(preset: preset, durationSeconds: 0.9, extraNoise: 0.015)
        statusMessage = "テスト音再生中: \(preset.rawValue)"
        sabera.appendLog("Simulated play: \(preset.rawValue)")
    }

    func dismissDetectedAlert() {
        dspQueue.async { [weak self, stateMachine] in
            let transition = stateMachine.dismissAlert()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hudState = transition.state
                if transition.stateChanged {
                    self.statusMessage = "アラートを確認消去しました"
                    self.hudRenderer.renderIdle(
                        registeredSlotCount: self.registeredSlotCount,
                        rmsLevel: self.inputRms,
                        forceFull: true
                    )
                }
            }
        }
    }

    func clearDetectionLogs() {
        detectionLogs.removeAll()
    }

    // MARK: - Background DSP Loop

    private func startDspProcessingLoop() {
        dspLoopTask?.cancel()

        let fftSize = config.fftSize
        let hopSize = config.hopSize
        let buffer = ringBuffer
        let extractor = extractor
        let matcher = matcher
        let stateMachine = stateMachine
        let sharedLock = dspStateLock

        dspLoopTask = Task.detached(priority: .userInitiated) { [weak self] in
            var rollingSamples = [Float](repeating: 0, count: fftSize)
            var hopChunk = [Float]()
            hopChunk.reserveCapacity(hopSize)
            var recentFrames: [[Float]] = []
            recentFrames.reserveCapacity(120)
            var lastUiEmit = Date.distantPast

            while !Task.isCancelled {
                guard buffer.popExact(hopSize, into: &hopChunk) else {
                    try? await Task.sleep(for: .milliseconds(8))
                    continue
                }

                // Shift rolling FFT window left by hopSize and append new hop
                rollingSamples.replaceSubrange(0..<(fftSize - hopSize), with: rollingSamples[hopSize..<fftSize])
                rollingSamples.replaceSubrange((fftSize - hopSize)..<fftSize, with: hopChunk)

                let frameRms = FeatureExtractor.computeRms(rollingSamples)

                // Check recording state
                let capturedHop = hopChunk
                let recordingResult: (completedSlotId: UUID, samples: [Float])? = sharedLock.withLock { state in
                    guard state.isRecording, let targetSlotId = state.recordingSlotId else {
                        return nil
                    }
                    state.recordedSamples.append(contentsOf: capturedHop)
                    if state.recordedSamples.count >= state.recordingTargetSamples {
                        let captured = state.recordedSamples
                        state.isRecording = false
                        state.recordingSlotId = nil
                        state.recordedSamples.removeAll(keepingCapacity: true)
                        return (targetSlotId, captured)
                    }
                    return nil
                }

                if let completed = recordingResult {
                    let template = Self.extractTrimmedTemplate(
                        from: completed.samples,
                        extractor: extractor
                    )
                    await MainActor.run { [weak self] in
                        self?.finishRecording(slotId: completed.completedSlotId, templateFrames: template)
                    }
                    recentFrames.removeAll(keepingCapacity: true)
                    continue
                }

                // If still recording, update progress smoothly and skip matching
                let activeRecordingProgress: (UUID, Double)? = sharedLock.withLock { state in
                    guard state.isRecording, let sid = state.recordingSlotId, state.recordingTargetSamples > 0 else {
                        return nil
                    }
                    return (sid, min(1.0, Double(state.recordedSamples.count) / Double(state.recordingTargetSamples)))
                }
                if let (_, progress) = activeRecordingProgress {
                    let now = Date()
                    if now.timeIntervalSince(lastUiEmit) >= 0.08 {
                        lastUiEmit = now
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.inputRms = frameRms
                            self.recordingProgress = progress
                        }
                    }
                    continue
                }

                // Live feature extraction + sliding-window matching
                let featureVector = extractor.extractFrame(from: rollingSamples[...])
                recentFrames.append(featureVector)

                let currentSlots = sharedLock.withLock { $0.slots }
                let maxTemplateLen = currentSlots.map(\.templateFrames.count).max() ?? 32
                let maxHistory = max(48, maxTemplateLen + 14)
                if recentFrames.count > maxHistory {
                    recentFrames.removeFirst(recentFrames.count - maxHistory)
                }

                let matchResult = matcher.match(recentFrames: recentFrames, slots: currentSlots)
                let transition = stateMachine.evaluate(
                    matchResult: matchResult,
                    inputRms: frameRms,
                    now: Date()
                )

                let now = Date()
                let shouldEmitUi = transition.stateChanged || now.timeIntervalSince(lastUiEmit) >= 0.07
                if shouldEmitUi {
                    lastUiEmit = now
                    let snapshot = DspTelemetrySnapshot(
                        rms: frameRms,
                        scoresBySlotId: matchResult?.scoresBySlotId ?? [:],
                        transition: transition
                    )
                    await MainActor.run { [weak self] in
                        self?.applyDspSnapshot(snapshot)
                    }
                }
            }
        }
    }

    private func startHudTickLoop() {
        hudTickTask?.cancel()
        hudTickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { break }
                if self.hudState.isDetected {
                    let transition = self.stateMachine.tick(now: Date())
                    if transition.stateChanged {
                        self.hudState = transition.state
                        self.hudRenderer.renderIdle(
                            registeredSlotCount: self.registeredSlotCount,
                            rmsLevel: self.inputRms,
                            forceFull: true
                        )
                    }
                }
            }
        }
    }

    private func applyDspSnapshot(_ snapshot: DspTelemetrySnapshot) {
        inputRms = snapshot.rms
        liveScoresBySlotId = snapshot.scoresBySlotId
        hudState = snapshot.transition.state

        if let triggered = snapshot.transition.triggeredEvent {
            detectionLogs.insert(triggered, at: 0)
            if detectionLogs.count > 30 {
                detectionLogs.removeLast()
            }
            let pct = Int(round(triggered.confidence * 100))
            statusMessage = "検知: \(triggered.label) (\(pct)%)"
            sabera.appendLog("MATCH: \(triggered.label) \(pct)%")
            hudRenderer.renderDetected(event: triggered)
        } else if snapshot.transition.stateChanged && !snapshot.transition.state.isDetected {
            statusMessage = "監視中 (\(selectedInputSource.rawValue))"
            hudRenderer.renderIdle(
                registeredSlotCount: registeredSlotCount,
                rmsLevel: snapshot.rms,
                forceFull: true
            )
        } else if !hudState.isDetected && recordingSlotId == nil {
            hudRenderer.renderIdle(
                registeredSlotCount: registeredSlotCount,
                rmsLevel: snapshot.rms,
                forceFull: false
            )
        }
    }

    private func finishRecording(slotId: UUID, templateFrames: [[Float]]) {
        recordingSlotId = nil
        recordingProgress = 0

        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }

        guard templateFrames.count >= 4 else {
            lastErrorMessage = "録音された音が小さすぎるため登録できませんでした。もう一度お試しください。"
            statusMessage = "録音失敗（音量不足）"
            hudRenderer.renderIdle(registeredSlotCount: registeredSlotCount, rmsLevel: inputRms, forceFull: true)
            return
        }

        slots[idx].templateFrames = templateFrames
        syncSlotsToDsp()
        lastErrorMessage = nil
        statusMessage = "登録完了: \(slots[idx].label) (\(templateFrames.count) frames)"
        sabera.appendLog("Enrolled \(slots[idx].label) (\(templateFrames.count) frames)")
        hudRenderer.renderIdle(registeredSlotCount: registeredSlotCount, rmsLevel: inputRms, forceFull: true)
    }

    private func cancelRecording() {
        recordingSlotId = nil
        recordingProgress = 0
        dspStateLock.withLock { state in
            state.isRecording = false
            state.recordingSlotId = nil
            state.recordedSamples.removeAll(keepingCapacity: true)
        }
    }

    private func syncSlotsToDsp() {
        let snapshot = slots
        dspStateLock.withLock { state in
            state.slots = snapshot
        }
    }

    /// Extracts feature frames from a recorded sample clip and trims leading/trailing near-silence
    /// so the template focuses tightly on the target acoustic signature.
    nonisolated static func extractTrimmedTemplate(
        from samples: [Float],
        extractor: FeatureExtractor
    ) -> [[Float]] {
        let fftSize = extractor.fftSize
        let hopSize = extractor.hopSize
        guard samples.count >= fftSize else { return [] }

        var frameEntries: [(rms: Float, features: [Float])] = []
        var start = 0
        while start + fftSize <= samples.count {
            let slice = samples[start..<(start + fftSize)]
            let rms = FeatureExtractor.computeRms(Array(slice))
            let feat = extractor.extractFrame(from: slice)
            frameEntries.append((rms, feat))
            start += hopSize
        }

        guard let peakRms = frameEntries.map(\.rms).max(), peakRms >= 0.005 else {
            return []
        }

        // Keep frames around the energetic core (>= 18% of clip peak RMS)
        let activeThreshold = peakRms * 0.18
        if let firstActive = frameEntries.firstIndex(where: { $0.rms >= activeThreshold }),
           let lastActive = frameEntries.lastIndex(where: { $0.rms >= activeThreshold }) {
            let trimStart = max(0, firstActive - 1)
            let trimEnd = min(frameEntries.count - 1, lastActive + 1)
            let trimmed = frameEntries[trimStart...trimEnd].map(\.features)
            if trimmed.count >= 6 {
                return Array(trimmed.prefix(48))
            }
        }

        return Array(frameEntries.map(\.features).prefix(48))
    }
}
