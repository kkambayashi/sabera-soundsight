import Foundation
import Observation
import os

/// Snapshot produced on the background DSP loop and delivered to MainActor at a throttled cadence.
private struct DspTelemetrySnapshot: Sendable {
    let rms: Float
    let snrDb: Float
    let isOnsetGateOpen: Bool
    let isMotionSuppressed: Bool
    let micChunksPerSecond: Int
    let rawLogBands: [Float]
    let noiseFloorBands: [Float]?
    let scoresBySlotId: [UUID: Float]
    let bestNegativeScore: Float
    let transition: DetectionStateTransition
}

/// Coordinates the acoustic fingerprint pipeline:
/// AudioFrameSource -> RingBuffer -> FeatureExtractor (vDSP) -> [Stage 1] NoiseProfile & OnsetGate
/// -> SoundMatcher -> DetectionStateMachine -> GlassesHUDRenderer.
@MainActor
@Observable
final class AcousticHudStore {
    let sabera: SaberaService
    let hudRenderer: GlassesHUDRenderer

    // User-facing configuration & state
    var config: AcousticConfig {
        didSet {
            let updated = config
            stateMachine.config = updated
            onsetGate.config = updated
            dspStateLock.withLock { state in
                state.config = updated
            }
            if oldValue.enableNoiseProfile != updated.enableNoiseProfile
                || oldValue.noiseSuppressionStrength != updated.noiseSuppressionStrength {
                rebuildAllSlotTemplates()
            }
            if oldValue.showHudSnr != updated.showHudSnr && !hudState.isDetected {
                renderIdleNow(forceFull: false)
            }
            if oldValue.hideIdleHud != updated.hideIdleHud && !hudState.isDetected {
                renderIdleNow(forceFull: true)
            }
            if oldValue.enableMotionSuppression != updated.enableMotionSuppression {
                syncMotionSuppressionImuState(enabled: updated.enableMotionSuppression)
            }
        }
    }

    /// Stage 0/1 supports up to 2 sound slots.
    private(set) var slots: [SoundSlot]
    private(set) var selectedInputSource: AudioInputSourceKind
    private(set) var isMonitoring = false
    private(set) var hudState: AcousticHudState = .idle
    private(set) var inputRms: Float = 0
    private(set) var currentSnrDb: Float = 0
    private(set) var isOnsetGateOpen: Bool = false
    /// True while the wearer is moving (Stage 2 IMU); detection then needs `similarityThreshold + motionThresholdBoost`.
    private(set) var isMotionSuppressed: Bool = false
    /// Audio chunks received per second from the active input source (SABERA mic normal rate: ~50 chunks/s).
    private(set) var micChunksPerSecond: Int = 0
    /// Uncompensated 24-band log-energy values from the latest telemetry snapshot.
    private(set) var liveBandEnergies: [Float] = []
    /// Calibrated 24-band noise floor snapshot aligned with `liveBandEnergies` (nil when uncalibrated).
    private(set) var liveNoiseFloorBands: [Float]?
    private(set) var liveScoresBySlotId: [UUID: Float] = [:]
    /// Highest similarity against learned negative examples on the latest frame (Stage 2).
    private(set) var liveNegativeScore: Float = 0
    /// Learned false-positive acoustic patterns (Stage 2, max 8 FIFO).
    private(set) var negativeSlots: [SoundSlot] = []
    /// Short-term peak similarity per slot (held for 3 seconds) so users can read peak match scores easily.
    private(set) var peakScoresBySlotId: [UUID: Float] = [:]
    private var peakScoreTimestampBySlotId: [UUID: Date] = [:]
    private(set) var detectionLogs: [DetectionEvent] = []
    private(set) var recordingSlotId: UUID?
    private(set) var recordingProgress: Double = 0
    private(set) var noiseProfile: NoiseProfile?
    private(set) var isCalibratingNoise = false
    private(set) var noiseCalibrationProgress: Double = 0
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

    /// Convenience binding for quick Stage 0 fallback (disables both NoiseProfile and OnsetGate).
    var isStage1Enabled: Bool {
        config.enableNoiseProfile || config.enableOnsetGate
    }

    // Audio sources
    private let saberaMicSource: SaberaMicAudioSource
    private let iPhoneMicSource = IPhoneMicAudioSource()
    private let simulatedSource = SimulatedAudioSource()
    private let speakerPlayer = TestToneSpeakerPlayer()
    private var activeSource: AudioFrameSource?

    // Real-time DSP & matching components (thread-safe, run off MainActor)
    private let ringBuffer = RingBuffer<Float>(capacity: 32_768, repeating: 0)
    private let extractor: FeatureExtractor
    private let onsetGate: OnsetGate
    private let cosineMatcher: any SoundMatcher
    private let dtwMatcher: any SoundMatcher
    private let stateMachine: DetectionStateMachine
    private let dspQueue = DispatchQueue(label: "com.sabera.acoustic.dsp", qos: .userInitiated)
    private let dspStateLock: OSAllocatedUnfairLock<DspSharedState>

    private var dspLoopTask: Task<Void, Never>?
    private var hudTickTask: Task<Void, Never>?
    private var negativeFeedbackTask: Task<Void, Never>?
    private var isShowingNegativeFeedback = false
    private var previewDismissTask: Task<Void, Never>?
    private var isShowingPreviewAlert = false
    private var autoEnrollSpeakerTask: Task<Void, Never>?

    private static let maxNegativeSlots = 8
    private static let savedSlotsStorageKey = "soundsight.enrolledSlots.v1"

    private struct DspSharedState: Sendable {
        var config: AcousticConfig
        var slots: [SoundSlot] = []
        var noiseProfile: NoiseProfile?
        var isRecording = false
        var recordingSlotId: UUID?
        var recordingTargetSamples = 32_000
        var recordedSamples: [Float] = []
        var isCalibratingNoise = false
        var calibrationTargetFrames = 125
        var calibrationRawFrames: [[Float]] = []
        var calibrationRmsValues: [Float] = []
        /// Raw 24-band frames captured at the moment of the latest detection for Stage 2 double-tap negative learning.
        var lastTriggeredRawFrames: [[Float]] = []
        /// Bumped whenever slot templates are re-normalized, so the DSP loop drops history built the old way.
        var normalizationGeneration = 0
        /// Stage 2 IMU motion suppression gate updated from MainActor (`onImuSample`) and read by DSP loop.
        var motionGate = MotionGate()
        /// Arrival timestamps (CFAbsoluteTime) of recent audio chunks for measuring chunks/sec off MainActor.
        var micChunkArrivalTimes: [TimeInterval] = []

        mutating func recordMicChunk(at nowSeconds: TimeInterval) {
            micChunkArrivalTimes.append(nowSeconds)
            if micChunkArrivalTimes.count > 256 {
                micChunkArrivalTimes.removeFirst(micChunkArrivalTimes.count - 256)
            }
        }

        mutating func micChunksInLastSecond(nowSeconds: TimeInterval) -> Int {
            let cutoff = nowSeconds - 1.0
            if let firstValid = micChunkArrivalTimes.firstIndex(where: { $0 >= cutoff }) {
                if firstValid > 0 {
                    micChunkArrivalTimes.removeFirst(firstValid)
                }
                return micChunkArrivalTimes.count
            } else {
                micChunkArrivalTimes.removeAll(keepingCapacity: true)
                return 0
            }
        }
    }

    init(
        sabera: SaberaService,
        config: AcousticConfig = AcousticConfig(),
        cosineMatcher: any SoundMatcher = CosineWindowMatcher(),
        dtwMatcher: any SoundMatcher = DTWWindowMatcher()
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
        self.onsetGate = OnsetGate(config: config)
        self.cosineMatcher = cosineMatcher
        self.dtwMatcher = dtwMatcher
        self.stateMachine = DetectionStateMachine(config: config)
        self.dspStateLock = OSAllocatedUnfairLock(initialState: DspSharedState(config: config))

        let defaultSlots = [
            SoundSlot(label: "インターホン", iconKind: .doorbell),
            SoundSlot(label: "スマホ通知", iconKind: .notification)
        ]
        self.slots = Self.loadSavedSlots() ?? defaultSlots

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
        sabera.autoStartImuOnConnect = config.enableMotionSuppression
        if config.enableMotionSuppression {
            sabera.startImu()
        }
        bindSaberaCallbacks()
        startHudTickLoop()
        renderIdleNow(forceFull: true)
    }

    var registeredSlotCount: Int {
        slots.filter(\.isRegistered).count
    }

    var stateBadgeText: String {
        if isCalibratingNoise {
            return "CAL"
        }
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

    private var activeHudSnrDb: Float? {
        guard config.showHudSnr, isMonitoring else { return nil }
        return currentSnrDb
    }

    // MARK: - SABERA Callbacks

    private func bindSaberaCallbacks() {
        sabera.onGesture = { [weak self] gesture in
            guard let self else { return }
            switch gesture {
            case .singleTap:
                self.dismissDetectedAlert()
            case .doubleTap:
                if self.config.enableNegativeSuppression {
                    self.registerLastDetectionAsNegative()
                } else {
                    self.dismissDetectedAlert()
                }
            case .hold:
                break
            }
        }
        sabera.onImuSample = { [weak self] sample in
            guard let self else { return }
            let motionSample = MotionSample(
                timestampMs: sample.timestampMs,
                gyroXDps: sample.gyroXDps,
                gyroYDps: sample.gyroYDps,
                gyroZDps: sample.gyroZDps,
                accelXMilliG: sample.accelXMilliG,
                accelYMilliG: sample.accelYMilliG,
                accelZMilliG: sample.accelZMilliG
            )
            let now = Date()
            let suppressed = self.dspStateLock.withLock { state -> Bool in
                state.motionGate.observe(sample: motionSample, config: state.config, receivedAt: now)
                return state.motionGate.isWearerMoving(config: state.config, now: now)
            }
            if self.isMotionSuppressed != suppressed {
                self.isMotionSuppressed = suppressed
            }
        }
        sabera.onConnectionChanged = { [weak self] connected in
            guard let self else { return }
            if connected {
                self.selectInputSource(.saberaMic, restartIfMonitoring: true)
                self.forceRefreshHud()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard let self, self.sabera.isConnected else { return }
                    self.forceRefreshHud()
                }
            } else {
                self.dspStateLock.withLock { $0.motionGate.reset() }
                self.isMotionSuppressed = false
                if self.selectedInputSource == .saberaMic {
                    self.selectInputSource(.simulator, restartIfMonitoring: self.isMonitoring)
                }
            }
        }
    }

    private func syncMotionSuppressionImuState(enabled: Bool) {
        sabera.autoStartImuOnConnect = enabled
        dspStateLock.withLock { $0.motionGate.reset() }
        if enabled {
            sabera.startImu()
            sabera.appendLog("IMU motion suppression ON")
        } else {
            sabera.stopImu()
            isMotionSuppressed = false
            sabera.appendLog("IMU motion suppression OFF")
        }
    }

    /// Forces a full redraw of the current HUD state to the glasses (and live mirror).
    func forceRefreshHud() {
        switch hudState {
        case .idle:
            renderIdleNow(forceFull: true)
        case .detected(let event):
            hudRenderer.renderDetected(
                event: event,
                showNegativeHint: config.enableNegativeSuppression
            )
        }
        sabera.appendLog("HUD refreshed -> \(stateBadgeText)")
    }

    private func renderIdleNow(forceFull: Bool) {
        hudRenderer.renderIdle(
            registeredSlotCount: registeredSlotCount,
            rmsLevel: inputRms,
            snrDb: activeHudSnrDb,
            hideDisplay: config.hideIdleHud,
            forceFull: forceFull
        )
    }

    // MARK: - Stage 1 Noise Calibration & Fallback Toggle

    /// Switches Stage 1 features on or off together for rapid live-demo fallback to Stage 0.
    func setStage1Mode(enabled: Bool) {
        var updated = config
        updated.enableNoiseProfile = enabled
        updated.enableOnsetGate = enabled
        config = updated
        sabera.appendLog(enabled ? "Stage 1 mode ON" : "Fallback to Stage 0 mode")
    }

    /// Captures ambient background audio for `config.noiseCalibrationSeconds` and builds a `NoiseProfile`.
    func startNoiseCalibration() {
        guard recordingSlotId == nil, !isCalibratingNoise else { return }

        if !isMonitoring {
            startMonitoring()
            guard isMonitoring else { return }
        }

        let framesPerSecond = config.sampleRate / Double(config.hopSize)
        let targetFrames = max(16, Int(round(config.noiseCalibrationSeconds * framesPerSecond)))

        isCalibratingNoise = true
        noiseCalibrationProgress = 0
        statusMessage = String(format: "ノイズ床計測中 (%.1f秒)... 静かにしてください", config.noiseCalibrationSeconds)

        dspStateLock.withLock { state in
            state.isCalibratingNoise = true
            state.calibrationTargetFrames = targetFrames
            state.calibrationRawFrames.removeAll(keepingCapacity: true)
            state.calibrationRmsValues.removeAll(keepingCapacity: true)
            state.calibrationRawFrames.reserveCapacity(targetFrames + 8)
            state.calibrationRmsValues.reserveCapacity(targetFrames + 8)
        }

        hudRenderer.renderCalibratingNoise(progress: 0)
        sabera.appendLog("Noise calibration started (\(targetFrames) frames)")
    }

    func clearNoiseProfile() {
        cancelNoiseCalibration()
        discardNoiseProfile()
        statusMessage = "ノイズ床をクリアしました"
        sabera.appendLog("Noise profile cleared")
    }

    private func discardNoiseProfile() {
        noiseProfile = nil
        dspStateLock.withLock { state in
            state.noiseProfile = nil
        }
        onsetGate.reset()
        rebuildAllSlotTemplates()
    }

    // MARK: - Monitoring Lifecycle

    func selectInputSource(_ source: AudioInputSourceKind, restartIfMonitoring: Bool = true) {
        let wasMonitoring = isMonitoring
        let sourceChanged = source != selectedInputSource
        if wasMonitoring && restartIfMonitoring {
            stopMonitoring()
        }
        selectedInputSource = source
        lastErrorMessage = nil

        // A floor measured on another input (different mic gain / response) is wrong for this one.
        if sourceChanged && noiseProfile != nil {
            discardNoiseProfile()
            sabera.appendLog("Noise profile discarded (input changed to \(source.rawValue))")
        }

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
        onsetGate.reset()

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
        let sharedLock = dspStateLock
        sharedLock.withLock { $0.micChunkArrivalTimes.removeAll(keepingCapacity: true) }
        source.onSamples = { samples in
            buffer.write(samples)
            let arrivalTime = CFAbsoluteTimeGetCurrent()
            sharedLock.withLock { state in
                state.recordMicChunk(at: arrivalTime)
            }
        }

        do {
            try source.start()
            activeSource = source
            isMonitoring = true
            statusMessage = "監視中 (\(selectedInputSource.rawValue))"
            sabera.appendLog("Acoustic monitor ON (\(selectedInputSource.rawValue))")
            startDspProcessingLoop()
            renderIdleNow(forceFull: true)
        } catch {
            source.onSamples = nil
            lastErrorMessage = error.localizedDescription
            statusMessage = "音声入力の開始に失敗しました"
            sabera.appendLog("Audio start error: \(error.localizedDescription)")
        }
    }

    func stopMonitoring() {
        cancelRecording()
        cancelNoiseCalibration()
        dspLoopTask?.cancel()
        dspLoopTask = nil

        activeSource?.stop()
        activeSource?.onSamples = nil
        activeSource = nil
        isMonitoring = false
        inputRms = 0
        currentSnrDb = 0
        isOnsetGateOpen = false
        micChunksPerSecond = 0
        dspStateLock.withLock { $0.micChunkArrivalTimes.removeAll(keepingCapacity: true) }
        liveScoresBySlotId = [:]
        peakScoresBySlotId = [:]
        peakScoreTimestampBySlotId = [:]
        statusMessage = "監視停止中"
        sabera.appendLog("Acoustic monitor OFF")
        renderIdleNow(forceFull: true)
    }

    // MARK: - Slot Management & Enrollment

    func updateSlotLabel(slotId: UUID, label: String) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].label = label
        syncSlotsToDsp()
        saveSlots()
    }

    func updateSlotIcon(slotId: UUID, iconKind: SoundIconKind) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].iconKind = iconKind
        syncSlotsToDsp()
        saveSlots()
    }

    func clearSlot(slotId: UUID) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].templateFrames = []
        slots[idx].rawTemplateFrames = []
        liveScoresBySlotId[slotId] = 0
        peakScoresBySlotId[slotId] = 0
        peakScoreTimestampBySlotId[slotId] = nil
        syncSlotsToDsp()
        saveSlots()
        sabera.appendLog("Cleared slot: \(slots[idx].label)")
        if !hudState.isDetected {
            renderIdleNow(forceFull: true)
        }
    }

    /// Starts a `config.recordDurationSeconds` recording into the specified slot using the currently active audio source.
    func startRecording(slotId: UUID) {
        guard !isCalibratingNoise, let slot = slots.first(where: { $0.id == slotId }) else { return }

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

    /// One-tap auto enrollment helper:
    /// - When using the Simulated source, feeds the preset directly into the DSP pipeline.
    /// - When using a real mic (SABERA or iPhone), keeps the current mic input intact, starts recording,
    ///   and plays the preset through the iPhone speaker 0.35s later so real-hardware demos work seamlessly.
    func recordSimulatedPreset(_ preset: SimulatedSoundPreset, into slotId: UUID) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        let defaultLabels: Set<String> = [
            "", "DOORBELL", "NOTIFY", "TIMER", "CHIME",
            "インターホン", "スマホ通知", "キッチンタイマー", "周囲の雑音"
        ]
        if defaultLabels.contains(slots[idx].label) {
            slots[idx].label = preset.suggestedLabel
        }
        slots[idx].iconKind = preset.suggestedIcon
        syncSlotsToDsp()
        saveSlots()

        if !isMonitoring {
            startMonitoring()
            guard isMonitoring else { return }
        }
        startRecording(slotId: slotId)

        autoEnrollSpeakerTask?.cancel()
        if selectedInputSource == .simulator {
            simulatedSource.trigger(preset: preset, durationSeconds: 1.0)
        } else {
            autoEnrollSpeakerTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self, self.recordingSlotId == slotId else { return }
                self.playSpeakerTestSound(preset)
            }
        }
    }

    /// Shows a 3-second preview notification on both the glasses HUD and iPhone banner so first-time guests
    /// can experience the visual alert immediately before recording any sounds.
    func previewNotification(slotId: UUID? = nil) {
        let targetSlot = slots.first(where: { $0.id == slotId })
            ?? slots.first(where: \.isRegistered)
            ?? slots.first
        guard let targetSlot else { return }

        negativeFeedbackTask?.cancel()
        isShowingNegativeFeedback = false
        previewDismissTask?.cancel()

        let event = DetectionEvent(
            slotId: targetSlot.id,
            label: targetSlot.label,
            iconKind: targetSlot.iconKind,
            confidence: 0.92
        )
        isShowingPreviewAlert = true
        hudState = .detected(event)
        statusMessage = "お試し通知を表示中: \(event.label)"
        hudRenderer.renderDetected(
            event: event,
            showNegativeHint: config.enableNegativeSuppression
        )
        sabera.appendLog("Preview alert: \(event.label)")

        let duration = max(1.5, config.alertDisplaySeconds)
        previewDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
            guard !Task.isCancelled, let self, self.isShowingPreviewAlert else { return }
            self.isShowingPreviewAlert = false
            self.hudState = .idle
            self.statusMessage = self.isMonitoring ? "監視中 (\(self.selectedInputSource.rawValue))" : "音声監視を開始して音を登録してください"
            self.renderIdleNow(forceFull: true)
        }
    }

    /// Plays a synthesized test sound through `SimulatedAudioSource` (internal mock pipeline).
    func playSimulatedSound(_ preset: SimulatedSoundPreset) {
        if selectedInputSource != .simulator {
            selectInputSource(.simulator, restartIfMonitoring: true)
        }
        if !isMonitoring {
            startMonitoring()
        }
        simulatedSource.trigger(preset: preset, durationSeconds: 1.0, extraNoise: 0.015)
        statusMessage = "内部シミュレート再生: \(preset.rawValue)"
        sabera.appendLog("Simulated play: \(preset.rawValue)")
    }

    /// Plays a real audible test tone from the iPhone speaker without changing the active mic source,
    /// so SABERA's real microphone can pick it up over the air.
    func playSpeakerTestSound(_ preset: SimulatedSoundPreset) {
        do {
            try speakerPlayer.play(
                preset: preset,
                durationSeconds: 1.0,
                keepMicSessionActive: selectedInputSource == .iPhoneMic && isMonitoring
            )
            lastErrorMessage = nil
            statusMessage = "スピーカー再生中: \(preset.rawValue)"
            sabera.appendLog("Speaker play: \(preset.rawValue)")
        } catch {
            lastErrorMessage = "スピーカー再生に失敗しました: \(error.localizedDescription)"
            sabera.appendLog("Speaker play error: \(error.localizedDescription)")
        }
    }

    func dismissDetectedAlert() {
        if isShowingPreviewAlert {
            previewDismissTask?.cancel()
            isShowingPreviewAlert = false
            hudState = .idle
            statusMessage = "プレビュー通知を閉じました"
            renderIdleNow(forceFull: true)
            return
        }
        dspQueue.async { [weak self, stateMachine] in
            let transition = stateMachine.dismissAlert(now: Date())
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hudState = transition.state
                if transition.stateChanged {
                    self.statusMessage = "アラートを確認消去しました"
                    self.renderIdleNow(forceFull: true)
                }
            }
        }
    }

    /// Stage 2: marks the active or recently-dismissed (<= 2 s) detection as a false positive,
    /// enrolls its captured raw frames as a negative template, and flashes confirmation on the HUD.
    func registerLastDetectionAsNegative() {
        let now = Date()
        let (candidate, transition) = stateMachine.consumeNegativeCandidate(now: now)
        hudState = transition.state

        guard let candidate else {
            if transition.stateChanged {
                renderIdleNow(forceFull: true)
            } else {
                statusMessage = "学習できる直近の検知がありません（消去後2秒以内）"
            }
            return
        }

        let rawFrames = dspStateLock.withLock { $0.lastTriggeredRawFrames }
        guard rawFrames.count >= 4 else {
            statusMessage = "負例フレームが不足していたため学習できませんでした"
            renderIdleNow(forceFull: true)
            return
        }

        let activeProfile = config.enableNoiseProfile ? noiseProfile : nil
        let normalized = Self.buildNormalizedTemplate(
            rawFrames: rawFrames,
            noiseProfile: activeProfile,
            strength: config.noiseSuppressionStrength
        )

        // Refuse negatives that are nearly an enrolled sound: learning one would also silence the real
        // sound (an accidental double tap on a real doorbell, or a near-identical neighbour's chime).
        let closest = slots
            .filter { !$0.templateFrames.isEmpty }
            .map { (slot: $0, similarity: NegativeExampleCapture.templateSimilarity(normalized, $0.templateFrames)) }
            .max { $0.similarity < $1.similarity }
        if let closest, closest.similarity >= config.negativeGuardSimilarity {
            let pct = Int(round(closest.similarity * 100))
            statusMessage = "「\(closest.slot.label)」とほぼ同じ音（\(pct)%）のため学習しませんでした。学習すると本物も検知できなくなります"
            sabera.appendLog("Negative rejected: \(pct)% similar to \(closest.slot.label)")
            flashNegativeFeedback(milliseconds: 1800) { renderer in
                renderer.renderNegativeRejected(similarSlotLabel: closest.slot.label)
            }
            return
        }

        let negSlot = SoundSlot(
            label: "NEG(\(candidate.label))",
            iconKind: .triangle,
            templateFrames: normalized,
            rawTemplateFrames: rawFrames,
            isNegative: true
        )
        negativeSlots.append(negSlot)
        if negativeSlots.count > Self.maxNegativeSlots {
            negativeSlots.removeFirst(negativeSlots.count - Self.maxNegativeSlots)
        }
        syncSlotsToDsp()

        let count = negativeSlots.count
        statusMessage = "誤検知を学習しました（負例 \(count)件）"
        sabera.appendLog("Negative learned from \(candidate.label) (\(rawFrames.count)f, total \(count))")

        flashNegativeFeedback(milliseconds: 1100) { renderer in
            renderer.renderNegativeLearned(totalNegativeCount: count)
        }
    }

    /// Shows a short negative-learning message on the glasses, then returns to the idle HUD.
    private func flashNegativeFeedback(milliseconds: Int, render: (GlassesHUDRenderer) -> Void) {
        negativeFeedbackTask?.cancel()
        isShowingNegativeFeedback = true
        render(hudRenderer)
        negativeFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard !Task.isCancelled, let self else { return }
            self.isShowingNegativeFeedback = false
            if !self.hudState.isDetected {
                self.renderIdleNow(forceFull: true)
            }
        }
    }

    func clearNegativeSlots() {
        negativeSlots.removeAll()
        liveNegativeScore = 0
        syncSlotsToDsp()
        statusMessage = "学習済み負例をクリアしました"
        sabera.appendLog("Negative slots cleared")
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
        let onsetGate = onsetGate
        let cosineMatcher = cosineMatcher
        let dtwMatcher = dtwMatcher
        let stateMachine = stateMachine
        let sharedLock = dspStateLock

        dspLoopTask = Task.detached(priority: .userInitiated) { [weak self] in
            var rollingSamples = [Float](repeating: 0, count: fftSize)
            var hopChunk = [Float]()
            hopChunk.reserveCapacity(hopSize)
            var recentFrames: [[Float]] = []
            recentFrames.reserveCapacity(120)
            var recentRawFrames: [[Float]] = []
            recentRawFrames.reserveCapacity(120)
            var recentRms: [Float] = []
            recentRms.reserveCapacity(120)
            var lastUiEmit = Date.distantPast
            var floorTracker = NoiseFloorTracker()
            var seenNormalizationGeneration = -1
            var negativeCapture: NegativeExampleCapture?

            while !Task.isCancelled {
                guard buffer.popExact(hopSize, into: &hopChunk) else {
                    try? await Task.sleep(for: .milliseconds(8))
                    continue
                }

                // Shift rolling FFT window left by hopSize and append new hop
                rollingSamples.replaceSubrange(0..<(fftSize - hopSize), with: rollingSamples[hopSize..<fftSize])
                rollingSamples.replaceSubrange((fftSize - hopSize)..<fftSize, with: hopChunk)

                let frameRms = FeatureExtractor.computeRms(rollingSamples)
                let rawBands = extractor.extractRawLogBands(from: rollingSamples[...])

                // 1. Check slot enrollment recording state
                let capturedHop = hopChunk
                let recordingResult: (completedSlotId: UUID, samples: [Float], profile: NoiseProfile?, cfg: AcousticConfig)? = sharedLock.withLock { state in
                    guard state.isRecording, let targetSlotId = state.recordingSlotId else {
                        return nil
                    }
                    state.recordedSamples.append(contentsOf: capturedHop)
                    if state.recordedSamples.count >= state.recordingTargetSamples {
                        let captured = state.recordedSamples
                        state.isRecording = false
                        state.recordingSlotId = nil
                        state.recordedSamples.removeAll(keepingCapacity: true)
                        return (targetSlotId, captured, state.noiseProfile, state.config)
                    }
                    return nil
                }

                if let completed = recordingResult {
                    let rawTemplate = Self.extractTrimmedRawTemplate(
                        from: completed.samples,
                        extractor: extractor
                    )
                    let activeProfile = completed.cfg.enableNoiseProfile ? completed.profile : nil
                    let normalizedTemplate = Self.buildNormalizedTemplate(
                        rawFrames: rawTemplate,
                        noiseProfile: activeProfile,
                        strength: completed.cfg.noiseSuppressionStrength
                    )
                    await MainActor.run { [weak self] in
                        self?.finishRecording(
                            slotId: completed.completedSlotId,
                            rawFrames: rawTemplate,
                            templateFrames: normalizedTemplate
                        )
                    }
                    recentFrames.removeAll(keepingCapacity: true)
                    recentRawFrames.removeAll(keepingCapacity: true)
                    recentRms.removeAll(keepingCapacity: true)
                    continue
                }

                let activeRecordingProgress: Double? = sharedLock.withLock { state in
                    guard state.isRecording, state.recordingTargetSamples > 0 else { return nil }
                    return min(1.0, Double(state.recordedSamples.count) / Double(state.recordingTargetSamples))
                }
                if let progress = activeRecordingProgress {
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

                // 2. Check Stage 1 noise-floor calibration state
                let calibrationResult: (completed: NoiseProfile?, progress: Double)? = sharedLock.withLock { state in
                    guard state.isCalibratingNoise else { return nil }
                    state.calibrationRawFrames.append(rawBands)
                    state.calibrationRmsValues.append(frameRms)
                    let progress = min(1.0, Double(state.calibrationRawFrames.count) / Double(max(1, state.calibrationTargetFrames)))
                    if state.calibrationRawFrames.count >= state.calibrationTargetFrames {
                        let profile = NoiseProfile.estimate(
                            rawLogFrames: state.calibrationRawFrames,
                            frameRmsValues: state.calibrationRmsValues
                        )
                        state.isCalibratingNoise = false
                        state.calibrationRawFrames.removeAll(keepingCapacity: true)
                        state.calibrationRmsValues.removeAll(keepingCapacity: true)
                        state.noiseProfile = profile
                        return (profile, 1.0)
                    }
                    return (nil, progress)
                }

                if let cal = calibrationResult {
                    if let profile = cal.completed {
                        recentFrames.removeAll(keepingCapacity: true)
                        recentRawFrames.removeAll(keepingCapacity: true)
                        recentRms.removeAll(keepingCapacity: true)
                        floorTracker.reset()
                        onsetGate.reset()
                        await MainActor.run { [weak self] in
                            self?.finishNoiseCalibration(profile: profile)
                        }
                    } else {
                        let now = Date()
                        if now.timeIntervalSince(lastUiEmit) >= 0.08 {
                            lastUiEmit = now
                            let progress = cal.progress
                            await MainActor.run { [weak self] in
                                guard let self else { return }
                                self.inputRms = frameRms
                                self.noiseCalibrationProgress = progress
                            }
                        }
                    }
                    continue
                }

                // 3. Stage 1 NoiseProfile compensation + OnsetGate + Matching
                let (currentCfg, currentSlots, sharedProfile, normalizationGeneration) = sharedLock.withLock {
                    ($0.config, $0.slots, $0.noiseProfile, $0.normalizationGeneration)
                }
                if normalizationGeneration != seenNormalizationGeneration {
                    // Templates were re-normalized (profile, strength or toggle changed):
                    // history built with the old normalization would be compared against the new templates.
                    seenNormalizationGeneration = normalizationGeneration
                    recentFrames.removeAll(keepingCapacity: true)
                    recentRawFrames.removeAll(keepingCapacity: true)
                    recentRms.removeAll(keepingCapacity: true)
                }

                var storedProfile = sharedProfile
                if currentCfg.enableNoiseProfile && currentCfg.autoNoiseFloor,
                   let refreshed = floorTracker.observe(
                       rawLogBands: rawBands,
                       rms: frameRms,
                       currentProfile: sharedProfile
                   ),
                   !Task.isCancelled {
                    let wasMissing = sharedProfile == nil
                    sharedLock.withLock { $0.noiseProfile = refreshed }
                    storedProfile = refreshed
                    onsetGate.reset()
                    await MainActor.run { [weak self] in
                        self?.applyAutoNoiseProfile(refreshed, wasMissing: wasMissing)
                    }
                }
                let activeProfile = currentCfg.enableNoiseProfile ? storedProfile : nil
                let now = Date()

                let gateDecision = onsetGate.evaluate(
                    rms: frameRms,
                    rawLogBands: rawBands,
                    noiseProfile: storedProfile,
                    now: now
                )

                let featureVector: [Float]
                if let activeProfile {
                    featureVector = activeProfile.normalize(
                        rawLogBands: rawBands,
                        strength: currentCfg.noiseSuppressionStrength
                    )
                } else {
                    featureVector = FeatureExtractor.normalizeBands(rawBands)
                }

                // Always keep rolling feature, raw-band & RMS history fresh so onset edges have full pre-context
                recentFrames.append(featureVector)
                recentRawFrames.append(rawBands)
                recentRms.append(frameRms)
                let maxTemplateLen = currentSlots.map(\.templateFrames.count).max() ?? 32
                let maxHistory = max(48, maxTemplateLen + 14)
                if recentFrames.count > maxHistory {
                    let dropCount = recentFrames.count - maxHistory
                    recentFrames.removeFirst(dropCount)
                    recentRawFrames.removeFirst(min(dropCount, recentRawFrames.count))
                    recentRms.removeFirst(min(dropCount, recentRms.count))
                }

                let activeMatcher: any SoundMatcher = currentCfg.useDtwMatcher ? dtwMatcher : cosineMatcher
                let matchResult: MatchResult?
                if gateDecision.isOpen {
                    matchResult = activeMatcher.match(recentFrames: recentFrames, slots: currentSlots)
                } else {
                    matchResult = nil
                }

                // Use the peak RMS across the matched window rather than only the final decaying hop,
                // because sliding-window similarity peaks right as a chime finishes decaying.
                let windowSpan = min(recentRms.count, max(8, matchResult?.bestSlot.templateFrames.count ?? 16) + 12)
                let windowPeakRms = recentRms.suffix(windowSpan).max() ?? frameRms

                let isMotionSuppressed = sharedLock.withLock { state in
                    state.motionGate.isWearerMoving(config: currentCfg, now: now)
                }

                let transition = stateMachine.evaluate(
                    matchResult: matchResult,
                    inputRms: windowPeakRms,
                    isWearerMoving: isMotionSuppressed,
                    now: now
                )

                // Stage 2: capture the detected sound so a double-tap can learn it as a negative.
                // The trigger fires a few hops into the sound, so keep recording for about one template
                // length afterwards and publish the loud part once the sound has had time to finish.
                if var capture = negativeCapture {
                    capture.append(rawBands: rawBands, rms: frameRms)
                    if capture.isComplete {
                        let completed = capture.trimmedRawFrames
                        sharedLock.withLock { state in
                            state.lastTriggeredRawFrames = completed
                        }
                        negativeCapture = nil
                    } else {
                        negativeCapture = capture
                    }
                }
                if transition.triggeredEvent != nil {
                    let captureLen = max(12, min(NegativeExampleCapture.maxTemplateFrames, matchResult?.bestSlot.templateFrames.count ?? 28))
                    let capture = NegativeExampleCapture(
                        preTriggerRawFrames: Array(recentRawFrames.suffix(captureLen)),
                        preTriggerRms: Array(recentRms.suffix(captureLen)),
                        postTriggerFrames: captureLen
                    )
                    negativeCapture = capture
                    // Publish what is available now in case the double tap comes before the capture completes
                    let partial = capture.trimmedRawFrames
                    sharedLock.withLock { state in
                        state.lastTriggeredRawFrames = partial
                    }
                }

                let shouldEmitUi = transition.stateChanged || now.timeIntervalSince(lastUiEmit) >= 0.07
                if shouldEmitUi {
                    lastUiEmit = now
                    let nowAbsolute = CFAbsoluteTimeGetCurrent()
                    let chunksPerSecond = sharedLock.withLock { state in
                        state.micChunksInLastSecond(nowSeconds: nowAbsolute)
                    }
                    let snapshot = DspTelemetrySnapshot(
                        rms: frameRms,
                        snrDb: gateDecision.snrDb,
                        isOnsetGateOpen: gateDecision.isOpen,
                        isMotionSuppressed: isMotionSuppressed,
                        micChunksPerSecond: chunksPerSecond,
                        rawLogBands: rawBands,
                        noiseFloorBands: storedProfile?.bandFloors,
                        scoresBySlotId: matchResult?.scoresBySlotId ?? [:],
                        bestNegativeScore: matchResult?.bestNegativeScore ?? 0,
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
                let now = Date()
                let nowAbsolute = CFAbsoluteTimeGetCurrent()
                let (suppressed, chunksPerSec) = self.dspStateLock.withLock { state in
                    (
                        state.motionGate.isWearerMoving(config: state.config, now: now),
                        state.micChunksInLastSecond(nowSeconds: nowAbsolute)
                    )
                }
                if self.isMotionSuppressed != suppressed {
                    self.isMotionSuppressed = suppressed
                }
                let liveChunks = self.isMonitoring ? chunksPerSec : 0
                if self.micChunksPerSecond != liveChunks {
                    self.micChunksPerSecond = liveChunks
                }
                if self.hudState.isDetected && !self.isShowingPreviewAlert {
                    let transition = self.stateMachine.tick(now: now)
                    if transition.stateChanged {
                        self.hudState = transition.state
                        self.renderIdleNow(forceFull: true)
                    }
                }
            }
        }
    }

    private func applyDspSnapshot(_ snapshot: DspTelemetrySnapshot) {
        inputRms = snapshot.rms
        currentSnrDb = snapshot.snrDb
        isOnsetGateOpen = snapshot.isOnsetGateOpen
        isMotionSuppressed = snapshot.isMotionSuppressed
        micChunksPerSecond = snapshot.micChunksPerSecond
        liveBandEnergies = snapshot.rawLogBands
        liveNoiseFloorBands = snapshot.noiseFloorBands
        liveScoresBySlotId = snapshot.scoresBySlotId
        liveNegativeScore = snapshot.bestNegativeScore
        if snapshot.transition.triggeredEvent != nil || !isShowingPreviewAlert {
            hudState = snapshot.transition.state
        }

        // Track 3-second rolling peak score per slot for easy live tuning
        let now = Date()
        for slot in slots {
            let current = snapshot.scoresBySlotId[slot.id] ?? 0
            let prevPeak = peakScoresBySlotId[slot.id] ?? 0
            let prevTime = peakScoreTimestampBySlotId[slot.id] ?? .distantPast
            if current >= prevPeak || now.timeIntervalSince(prevTime) >= 3.0 {
                peakScoresBySlotId[slot.id] = current
                peakScoreTimestampBySlotId[slot.id] = now
            }
        }

        if let triggered = snapshot.transition.triggeredEvent {
            previewDismissTask?.cancel()
            isShowingPreviewAlert = false
            negativeFeedbackTask?.cancel()
            isShowingNegativeFeedback = false
            detectionLogs.insert(triggered, at: 0)
            if detectionLogs.count > 30 {
                detectionLogs.removeLast()
            }
            let pct = Int(round(triggered.confidence * 100))
            statusMessage = "検知: \(triggered.label) (\(pct)%)"
            sabera.appendLog("MATCH: \(triggered.label) \(pct)%")
            hudRenderer.renderDetected(
                event: triggered,
                showNegativeHint: config.enableNegativeSuppression
            )
        } else if snapshot.transition.stateChanged && !snapshot.transition.state.isDetected {
            statusMessage = "監視中 (\(selectedInputSource.rawValue))"
            if !isShowingNegativeFeedback {
                renderIdleNow(forceFull: true)
            }
        } else if !hudState.isDetected && recordingSlotId == nil && !isCalibratingNoise && !isShowingNegativeFeedback {
            renderIdleNow(forceFull: false)
        }
    }

    private func finishRecording(slotId: UUID, rawFrames: [[Float]], templateFrames: [[Float]]) {
        recordingSlotId = nil
        recordingProgress = 0

        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }

        guard templateFrames.count >= 4 else {
            lastErrorMessage = "録音された音が小さすぎるため登録できませんでした。もう一度お試しください。"
            statusMessage = "録音失敗（音量不足）"
            renderIdleNow(forceFull: true)
            return
        }

        slots[idx].rawTemplateFrames = rawFrames
        slots[idx].templateFrames = templateFrames
        syncSlotsToDsp()
        saveSlots()
        lastErrorMessage = nil
        statusMessage = "登録完了: \(slots[idx].label) (\(templateFrames.count) frames)"
        sabera.appendLog("Enrolled \(slots[idx].label) (\(templateFrames.count) frames)")
        renderIdleNow(forceFull: true)
    }

    private func saveSlots() {
        guard let data = try? JSONEncoder().encode(slots) else { return }
        UserDefaults.standard.set(data, forKey: Self.savedSlotsStorageKey)
    }

    private static func loadSavedSlots() -> [SoundSlot]? {
        guard let data = UserDefaults.standard.data(forKey: savedSlotsStorageKey),
              let decoded = try? JSONDecoder().decode([SoundSlot].self, from: data),
              decoded.count == 2 else {
            return nil
        }
        return decoded
    }

    private func finishNoiseCalibration(profile: NoiseProfile) {
        isCalibratingNoise = false
        noiseCalibrationProgress = 0
        noiseProfile = profile
        rebuildAllSlotTemplates()
        let floorText = String(format: "%.4f", profile.rmsFloor)
        statusMessage = "ノイズ床計測完了 (RMS床: \(floorText))"
        sabera.appendLog("Noise floor calibrated (RMS \(floorText), \(profile.frameCount)f)")
        renderIdleNow(forceFull: true)
    }

    /// Applies a profile produced by `NoiseFloorTracker` (first estimate, or the venue got louder/quieter).
    private func applyAutoNoiseProfile(_ profile: NoiseProfile, wasMissing: Bool) {
        noiseProfile = profile
        rebuildAllSlotTemplates()
        let floorText = String(format: "%.4f", profile.rmsFloor)
        if !hudState.isDetected && recordingSlotId == nil {
            statusMessage = wasMissing
                ? "ノイズ床を自動計測しました (RMS床: \(floorText))"
                : "会場の音量が変わったため、ノイズ床を自動更新しました (RMS床: \(floorText))"
        }
        sabera.appendLog("Noise floor auto-\(wasMissing ? "calibrated" : "updated") (RMS \(floorText))")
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

    private func cancelNoiseCalibration() {
        isCalibratingNoise = false
        noiseCalibrationProgress = 0
        dspStateLock.withLock { state in
            state.isCalibratingNoise = false
            state.calibrationRawFrames.removeAll(keepingCapacity: true)
            state.calibrationRmsValues.removeAll(keepingCapacity: true)
        }
    }

    /// Re-normalizes all enrolled positive & negative slots from their stored raw frames so toggling
    /// or re-calibrating the Stage 1 noise profile never requires the user to re-record sounds.
    private func rebuildAllSlotTemplates() {
        let activeProfile = config.enableNoiseProfile ? noiseProfile : nil
        let strength = config.noiseSuppressionStrength
        for idx in slots.indices {
            guard !slots[idx].rawTemplateFrames.isEmpty else { continue }
            slots[idx].templateFrames = Self.buildNormalizedTemplate(
                rawFrames: slots[idx].rawTemplateFrames,
                noiseProfile: activeProfile,
                strength: strength
            )
        }
        for idx in negativeSlots.indices {
            guard !negativeSlots[idx].rawTemplateFrames.isEmpty else { continue }
            negativeSlots[idx].templateFrames = Self.buildNormalizedTemplate(
                rawFrames: negativeSlots[idx].rawTemplateFrames,
                noiseProfile: activeProfile,
                strength: strength
            )
        }
        let combined = slots + negativeSlots
        dspStateLock.withLock { state in
            state.slots = combined
            state.normalizationGeneration &+= 1
        }
    }

    private func syncSlotsToDsp() {
        let combined = slots + negativeSlots
        dspStateLock.withLock { state in
            state.slots = combined
        }
    }

    /// Extracts raw 24-band log-energy frames from a recorded clip and trims leading/trailing near-silence.
    nonisolated static func extractTrimmedRawTemplate(
        from samples: [Float],
        extractor: FeatureExtractor
    ) -> [[Float]] {
        let fftSize = extractor.fftSize
        let hopSize = extractor.hopSize
        guard samples.count >= fftSize else { return [] }

        var frameEntries: [(rms: Float, rawBands: [Float])] = []
        var start = 0
        while start + fftSize <= samples.count {
            let slice = samples[start..<(start + fftSize)]
            let rms = FeatureExtractor.computeRms(Array(slice))
            let raw = extractor.extractRawLogBands(from: slice)
            frameEntries.append((rms, raw))
            start += hopSize
        }

        guard let peakRms = frameEntries.map(\.rms).max(), peakRms >= 0.005 else {
            return []
        }

        return NegativeExampleCapture.trimToActiveFrames(
            rawFrames: frameEntries.map(\.rawBands),
            rmsValues: frameEntries.map(\.rms)
        )
    }

    nonisolated static func buildNormalizedTemplate(
        rawFrames: [[Float]],
        noiseProfile: NoiseProfile?,
        strength: Float
    ) -> [[Float]] {
        rawFrames.map { raw in
            if let noiseProfile {
                return noiseProfile.normalize(rawLogBands: raw, strength: strength)
            } else {
                return FeatureExtractor.normalizeBands(raw)
            }
        }
    }
}
