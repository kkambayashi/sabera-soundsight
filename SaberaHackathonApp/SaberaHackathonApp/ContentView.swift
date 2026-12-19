import SwiftUI

struct ContentView: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @State private var showElementBounds = false
    @State private var showAdvancedTuning = false

    init(sabera: SaberaService, store: AcousticHudStore) {
        self.sabera = sabera
        self.store = store
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    connectionHeaderCard
                    hudPreviewCard
                    audioControlCard
                    stage1NoiseCard
                    stage2MatcherCard
                    soundSlotsCard
                    simulatorPlaygroundCard
                    thresholdCard
                    detectionLogCard
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .navigationTitle("Sound Fingerprint HUD")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - 1. SABERA Connection Header

    private var connectionHeaderCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sabera.isConnected ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    Text(sabera.isConnected ? (sabera.deviceName ?? "SABERA Connected") : "未接続（仮想HUDモード）")
                        .font(.subheadline.bold())
                }
                HStack(spacing: 10) {
                    if let battery = sabera.batteryLevel {
                        Label("\(battery)%", systemImage: "battery.75")
                    }
                    Label(store.isMonitoring ? "LIVE" : "STOPPED", systemImage: "waveform")
                        .foregroundStyle(store.isMonitoring ? .green : .secondary)
                    Text("Tap: \(sabera.lastGesture)")
                }
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            }

            Spacer()

            if sabera.isConnected {
                Button("切断", role: .destructive) {
                    sabera.disconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("SABERA接続") {
                    sabera.connect()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 2. 576x360 Monochrome Green HUD Preview

    private var hudPreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VirtualGlassesPreview(
                displayMode: sabera.displayMode,
                canvasImages: sabera.canvasImages,
                isConnected: sabera.isConnected,
                stateBadge: store.stateBadgeText,
                showElementBounds: showElementBounds
            )

            HStack(spacing: 8) {
                Circle()
                    .fill(store.hudState.isDetected ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(store.statusMessage)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("HUD再描画") {
                    store.forceRefreshHud()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                if sabera.isConnected {
                    Button("ホーム") {
                        sabera.closeCanvas()
                        sabera.returnHome()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("再起動") {
                        sabera.rebootGlasses()
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .controlSize(.mini)
                }
                if store.hudState.isDetected {
                    Button("確認消去") {
                        store.dismissDetectedAlert()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if store.config.enableNegativeSuppression {
                        Button("誤検知") {
                            store.registerLastDetectionAsNegative()
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.mini)
                    }
                }
            }

            if let error = store.lastErrorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - 3. Audio Input Source & Real-time RMS Meter

    private var audioControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("音声入力 & モニタリング")
                    .font(.headline)
                Spacer()
                Button(store.isMonitoring ? "監視停止" : "監視開始") {
                    store.toggleMonitoring()
                }
                .buttonStyle(.borderedProminent)
                .tint(store.isMonitoring ? .red : .green)
                .controlSize(.small)
            }

            Picker("音源", selection: Binding(
                get: { store.selectedInputSource },
                set: { store.selectInputSource($0, restartIfMonitoring: true) }
            )) {
                ForEach(AudioInputSourceKind.allCases) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("入力 RMS レベル")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("受信 \(store.micChunksPerSecond) chunks/s")
                        .font(.caption2.monospaced())
                        .foregroundStyle(micChunkRateColor)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.4f", store.inputRms))
                        .font(.caption2.monospaced())
                        .foregroundStyle(store.inputRms >= store.config.minSignalRms ? .green : .secondary)
                }
                ProgressView(value: Double(min(1.0, store.inputRms / 0.25)), total: 1.0)
                    .tint(.green)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var micChunkRateColor: Color {
        guard store.isMonitoring else { return .secondary }
        if store.selectedInputSource == .saberaMic {
            if store.micChunksPerSecond == 0 { return .red }
            return store.micChunksPerSecond < 40 ? .orange : .green
        }
        return store.micChunksPerSecond > 0 ? .green : .orange
    }

    // MARK: - 4. Stage 1 Venue Noise Mitigation (NoiseProfile & OnsetGate)

    private var stage1NoiseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("会場ノイズ対策 (Stage 1)")
                    .font(.headline)
                Spacer()
                Button(store.isStage1Enabled ? "Stage 0 に戻す" : "Stage 1 有効化") {
                    store.setStage1Mode(enabled: !store.isStage1Enabled)
                }
                .buttonStyle(.bordered)
                .tint(store.isStage1Enabled ? .secondary : .blue)
                .controlSize(.mini)
            }

            // Live SNR, Gate status, Noise floor summary
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("現在 SNR")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(GlassesHUDRenderer.formatSnr(store.currentSnrDb).replacingOccurrences(of: "SNR ", with: ""))
                        .font(.subheadline.monospaced().bold())
                        .foregroundStyle(
                            store.isMonitoring && store.currentSnrDb >= store.config.onsetSnrThresholdDb
                                ? .green
                                : .primary
                        )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("オンセットゲート")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(gateStatusLabel)
                        .font(.caption.monospaced().bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(gateStatusColor.opacity(0.2), in: Capsule())
                        .foregroundStyle(gateStatusColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("ノイズ床")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let profile = store.noiseProfile {
                        Text(String(format: "%.4f", profile.rmsFloor))
                            .font(.caption.monospaced().bold())
                            .foregroundStyle(.blue)
                    } else {
                        Text("未計測")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if store.isCalibratingNoise {
                ProgressView(value: store.noiseCalibrationProgress, total: 1.0)
                    .tint(.blue)
            }

            // 24-band raw log-energy spectrum bars with calibrated noise-floor reference markers
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("24バンド周波数エネルギー")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if store.liveNoiseFloorBands != nil || store.noiseProfile != nil {
                        HStack(spacing: 4) {
                            Rectangle()
                                .fill(Color.orange)
                                .frame(width: 10, height: 2)
                            Text("ノイズ床")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                BandEnergySpectrumView(
                    bandEnergies: store.liveBandEnergies,
                    noiseFloorBands: store.liveNoiseFloorBands ?? store.noiseProfile?.bandFloors,
                    bandCount: store.config.bandCount
                )
                .frame(height: 54)
            }

            HStack(spacing: 8) {
                Button {
                    store.startNoiseCalibration()
                } label: {
                    Label(
                        store.isCalibratingNoise
                            ? "ノイズ計測中..."
                            : String(format: "ノイズ床計測 (%.0f秒)", store.config.noiseCalibrationSeconds),
                        systemImage: "waveform.path.ecg"
                    )
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                .disabled(store.isCalibratingNoise || store.recordingSlotId != nil)

                if store.noiseProfile != nil {
                    Button(role: .destructive) {
                        store.clearNoiseProfile()
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isCalibratingNoise)
                }
            }

            // Individual toggles so user can keep NoiseProfile or OnsetGate independently
            HStack(spacing: 12) {
                Toggle("ノイズ床補正", isOn: Binding(
                    get: { store.config.enableNoiseProfile },
                    set: { store.config.enableNoiseProfile = $0 }
                ))
                .font(.caption)

                Toggle("オンセットゲート", isOn: Binding(
                    get: { store.config.enableOnsetGate },
                    set: { store.config.enableOnsetGate = $0 }
                ))
                .font(.caption)
            }

            if store.config.enableOnsetGate {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("オンセット SNR しきい値")
                            .font(.caption)
                        Spacer()
                        Text(String(format: "+%.0f dB", store.config.onsetSnrThresholdDb))
                            .font(.caption.monospaced().bold())
                    }
                    Slider(
                        value: Binding(
                            get: { Double(store.config.onsetSnrThresholdDb) },
                            set: { store.config.onsetSnrThresholdDb = Float($0) }
                        ),
                        in: 2...18,
                        step: 1
                    )
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var gateStatusLabel: String {
        if !store.config.enableOnsetGate { return "BYPASS" }
        if !store.isMonitoring { return "OFF" }
        return store.isOnsetGateOpen ? "OPEN" : "CLOSED"
    }

    private var gateStatusColor: Color {
        if !store.config.enableOnsetGate { return .orange }
        if !store.isMonitoring { return .secondary }
        return store.isOnsetGateOpen ? .green : .secondary
    }

    // MARK: - 4.5. Stage 2 DTW & Double-Tap Negative Learning

    private var stage2MatcherCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("精度強化 & 誤検知学習 (Stage 2)")
                    .font(.headline)
                Spacer()
                Text(store.config.useDtwMatcher ? "DTW" : "Cosine")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((store.config.useDtwMatcher ? Color.purple : Color.secondary).opacity(0.2), in: Capsule())
                    .foregroundStyle(store.config.useDtwMatcher ? .purple : .secondary)
            }

            HStack(spacing: 12) {
                Toggle("DTW照合 (速さ吸収)", isOn: Binding(
                    get: { store.config.useDtwMatcher },
                    set: { store.config.useDtwMatcher = $0 }
                ))
                .font(.caption)

                Toggle("負例抑制", isOn: Binding(
                    get: { store.config.enableNegativeSuppression },
                    set: { store.config.enableNegativeSuppression = $0 }
                ))
                .font(.caption)
            }

            Divider()

            // IMU motion suppression (off by default to verify BLE mic chunk stability on device)
            HStack(spacing: 8) {
                Toggle("IMU 動き抑制", isOn: Binding(
                    get: { store.config.enableMotionSuppression },
                    set: { store.config.enableMotionSuppression = $0 }
                ))
                .font(.caption)

                if store.config.enableMotionSuppression {
                    Text(store.isMotionSuppressed ? "動き検知中" : "静止")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((store.isMotionSuppressed ? Color.orange : Color.green).opacity(0.2), in: Capsule())
                        .foregroundStyle(store.isMotionSuppressed ? .orange : .green)
                }
            }

            HStack {
                Text("マイク受信: \(store.micChunksPerSecond) chunks/s")
                    .font(.caption2.monospaced())
                    .foregroundStyle(micChunkRateColor)
                Spacer()
                Text(store.config.enableMotionSuppression ? "動き中は検知を抑制（IMU途絶時は自動解除）" : "BLE帯域確認のため既定OFF")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("学習済み負例: \(store.negativeSlots.count)件")
                        .font(.caption.monospaced().bold())
                    if !store.negativeSlots.isEmpty {
                        Text(String(format: "負例スコア: %.0f%% (マージン +%.0f%%)", store.liveNegativeScore * 100, store.config.negativeMargin * 100))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("誤検知が出たらテンプルをダブルタップで学習")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Button {
                    store.registerLastDetectionAsNegative()
                } label: {
                    Label("直前の検知を誤検知として学習 (2xTAP)", systemImage: "hand.raised.slash")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.small)
                .disabled(!store.config.enableNegativeSuppression)

                if !store.negativeSlots.isEmpty {
                    Button(role: .destructive) {
                        store.clearNegativeSlots()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 5. Registered Sound Slots (Max 2 Slots)

    private var soundSlotsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("登録サウンドスロット (最大2)")
                    .font(.headline)
                Spacer()
                Text("\(store.registeredSlotCount)/\(store.slots.count) 登録済")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(store.slots.enumerated()), id: \.element.id) { index, slot in
                slotRow(index: index, slot: slot)
                if index < store.slots.count - 1 {
                    Divider()
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func slotRow(index: Int, slot: SoundSlot) -> some View {
        let score = store.liveScoresBySlotId[slot.id] ?? 0
        let peakScore = store.peakScoresBySlotId[slot.id] ?? 0
        let isRecordingThis = store.recordingSlotId == slot.id
        let isAboveThreshold = slot.isRegistered && score >= store.config.similarityThreshold

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("SLOT \(index + 1)")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(slot.isRegistered ? Color.green.opacity(0.2) : Color.secondary.opacity(0.15), in: Capsule())
                    .foregroundStyle(slot.isRegistered ? .green : .secondary)

                TextField("ラベル (例: TIMER)", text: Binding(
                    get: { slot.label },
                    set: { store.updateSlotLabel(slotId: slot.id, label: $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.subheadline.monospaced())

                Picker("Icon", selection: Binding(
                    get: { slot.iconKind },
                    set: { store.updateSlotIcon(slotId: slot.id, iconKind: $0) }
                )) {
                    ForEach(SoundIconKind.allCases) { kind in
                        Image(systemName: kind.sfSymbolName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 112)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(slot.isRegistered ? "類似度 (\(slot.templateFrames.count) frames)" : "未登録")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if slot.isRegistered {
                        Text(String(format: "Peak %.0f%%", peakScore * 100))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text(String(format: "%.0f%%", score * 100))
                        .font(.caption.monospaced().bold())
                        .foregroundStyle(isAboveThreshold ? .green : .primary)
                }
                ProgressView(value: Double(score), total: 1.0)
                    .tint(isAboveThreshold ? .green : .blue)
            }

            if isRecordingThis {
                ProgressView(value: store.recordingProgress, total: 1.0)
                    .tint(.red)
            }

            HStack(spacing: 8) {
                Button {
                    store.startRecording(slotId: slot.id)
                } label: {
                    Label(isRecordingThis ? "録音中..." : String(format: "%.0f秒 録音", store.config.recordDurationSeconds), systemImage: "record.circle")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)

                Button {
                    let preset: SimulatedSoundPreset = index == 0 ? .timerChime : .electronicBeep
                    store.recordSimulatedPreset(preset, into: slot.id)
                } label: {
                    Label("テスト音登録", systemImage: "waveform.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)

                Button(role: .destructive) {
                    store.clearSlot(slotId: slot.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!slot.isRegistered || store.recordingSlotId != nil || store.isCalibratingNoise)
            }
        }
    }

    // MARK: - 6. Test Sound Playback (iPhone Speaker & Internal Simulator)

    private var simulatorPlaygroundCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("テスト音を鳴らす (実音スピーカー)")
                    .font(.headline)
                Spacer()
                Text("iPhone本体から再生")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Text("SABERA Mic 監視中のまま、iPhone スピーカーから実音を鳴らして録音・検知テストができます（音量オン推奨）。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(SimulatedSoundPreset.allCases) { preset in
                    Button {
                        store.playSpeakerTestSound(preset)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: preset == .broadbandNoise ? "speaker.wave.2" : "speaker.wave.3.fill")
                                .font(.caption2)
                            Text(preset.rawValue)
                                .font(.caption2.bold())
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(preset == .broadbandNoise ? .orange : .indigo)
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                Text("内部シミュレート入力 (無音テスト)")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Simulated音源へ切替")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(SimulatedSoundPreset.allCases) { preset in
                    Button {
                        store.playSimulatedSound(preset)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: preset == .broadbandNoise ? "aqi.medium" : "play.fill")
                                .font(.caption2)
                            Text(preset.rawValue)
                                .font(.caption2.bold())
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(preset == .broadbandNoise ? .orange : .blue)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 7. Threshold & Advanced Parameters

    private var thresholdCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(store.config.useDtwMatcher ? "一致しきい値 (DTW Similarity)" : "一致しきい値 (Cosine Similarity)")
                        .font(.subheadline.bold())
                    Spacer()
                    Text(String(format: "%.0f%%", store.config.similarityThreshold * 100))
                        .font(.subheadline.monospaced().bold())
                }
                Slider(
                    value: Binding(
                        get: { Double(store.config.similarityThreshold) },
                        set: { store.config.similarityThreshold = Float($0) }
                    ),
                    in: 0.45...0.96,
                    step: 0.01
                )
            }

            DisclosureGroup("詳細パラメータ (Stage 0 / 1 / 2)", isExpanded: $showAdvancedTuning) {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("連続一致フレーム数")
                                .font(.caption)
                            Spacer()
                            Text("\(store.config.consecutiveHits) hits")
                                .font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.config.consecutiveHits) },
                                set: { store.config.consecutiveHits = Int($0.rounded()) }
                            ),
                            in: 1...6,
                            step: 1
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("クールダウン秒数").font(.caption)
                            Spacer()
                            Text(String(format: "%.1fs", store.config.cooldownSeconds)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { store.config.cooldownSeconds },
                                set: { store.config.cooldownSeconds = $0 }
                            ),
                            in: 1.0...8.0,
                            step: 0.5
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("ノイズ床補正強度").font(.caption)
                            Spacer()
                            Text(String(format: "%.0f%%", store.config.noiseSuppressionStrength * 100)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.config.noiseSuppressionStrength) },
                                set: { store.config.noiseSuppressionStrength = Float($0) }
                            ),
                            in: 0.0...1.0,
                            step: 0.05
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("オンセットゲート保持秒数").font(.caption)
                            Spacer()
                            Text(String(format: "%.1fs", store.config.onsetHoldSeconds)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { store.config.onsetHoldSeconds },
                                set: { store.config.onsetHoldSeconds = $0 }
                            ),
                            in: 0.8...3.0,
                            step: 0.2
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("最小RMSゲート").font(.caption)
                            Spacer()
                            Text(String(format: "%.4f", store.config.minSignalRms)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.config.minSignalRms) },
                                set: { store.config.minSignalRms = Float($0) }
                            ),
                            in: 0.001...0.05,
                            step: 0.001
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Simulated 会場ノイズ強度").font(.caption)
                            Spacer()
                            Text(String(format: "%.3f", store.simulatedNoiseLevel)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.simulatedNoiseLevel) },
                                set: { store.simulatedNoiseLevel = Float($0) }
                            ),
                            in: 0.001...0.08,
                            step: 0.002
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("負例マージン (Stage 2)").font(.caption)
                            Spacer()
                            Text(String(format: "+%.0f%%", store.config.negativeMargin * 100)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.config.negativeMargin) },
                                set: { store.config.negativeMargin = Float($0) }
                            ),
                            in: 0.0...0.20,
                            step: 0.01
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("IMU 角速度しきい値 (Stage 2)").font(.caption)
                            Spacer()
                            Text(String(format: "%.0f deg/s", store.config.motionGyroThresholdDps)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(store.config.motionGyroThresholdDps) },
                                set: { store.config.motionGyroThresholdDps = Float($0) }
                            ),
                            in: 30...250,
                            step: 5
                        )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("IMU 動き抑制保持秒数").font(.caption)
                            Spacer()
                            Text(String(format: "%.1fs", store.config.motionHoldSeconds)).font(.caption.monospaced())
                        }
                        Slider(
                            value: Binding(
                                get: { store.config.motionHoldSeconds },
                                set: { store.config.motionHoldSeconds = $0 }
                            ),
                            in: 0.2...1.5,
                            step: 0.1
                        )
                    }

                    Toggle("会場ノイズ床の自動追従 (NoiseFloorTracker)", isOn: Binding(
                        get: { store.config.autoNoiseFloor },
                        set: { store.config.autoNoiseFloor = $0 }
                    ))
                    .font(.caption)

                    Toggle("HUD右上に SNR 表示 (Stage 1)", isOn: Binding(
                        get: { store.config.showHudSnr },
                        set: { store.config.showHudSnr = $0 }
                    ))
                    .font(.caption)

                    Toggle("HUD検知アイコンをビットマップ送信 (0x1B Image)", isOn: $store.enableHudIconBitmap)
                        .font(.caption)

                    Toggle("プレビューに要素枠を表示", isOn: $showElementBounds)
                        .font(.caption)
                }
                .padding(.top, 6)
            }
            .font(.caption.bold())
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 8. Detection Logs

    private var detectionLogCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("検知ログ")
                    .font(.headline)
                Spacer()
                if !store.detectionLogs.isEmpty {
                    Button("クリア") {
                        store.clearDetectionLogs()
                    }
                    .font(.caption)
                }
            }

            if store.detectionLogs.isEmpty {
                Text("まだ検知イベントはありません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.detectionLogs.prefix(8)) { event in
                    HStack(spacing: 8) {
                        Image(systemName: event.iconKind.sfSymbolName)
                            .foregroundStyle(.green)
                            .font(.caption)
                        Text(event.label)
                            .font(.caption.monospaced().bold())
                        Text(String(format: "%.0f%%", event.confidence * 100))
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.18), in: Capsule())
                        Spacer()
                        Text(event.timestamp, style: .time)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !sabera.logs.isEmpty {
                Divider()
                Text("SDK / BLE ログ")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                ForEach(sabera.logs.prefix(5)) { entry in
                    HStack(alignment: .top, spacing: 6) {
                        Text(entry.timestamp, style: .time)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        Text(entry.message)
                            .font(.caption2.monospaced())
                        Spacer()
                    }
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Lightweight single-Canvas 24-band log-energy bar meter with optional per-band noise-floor markers.
private struct BandEnergySpectrumView: View {
    let bandEnergies: [Float]
    let noiseFloorBands: [Float]?
    let bandCount: Int

    // Typical natural-log band energy range from FeatureExtractor (log(1e-10) ~= -23 ... ~-1)
    private let minLogEnergy: Float = -18.0
    private let maxLogEnergy: Float = -1.0

    var body: some View {
        Canvas { context, size in
            let count = max(1, bandCount)
            let spacing: CGFloat = 2
            let totalSpacing = spacing * CGFloat(count - 1)
            let barWidth = max(2, (size.width - totalSpacing) / CGFloat(count))
            let height = size.height

            let bgRect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(roundedRect: bgRect, cornerRadius: 6),
                with: .color(Color.black.opacity(0.18))
            )

            for i in 0..<count {
                let x = CGFloat(i) * (barWidth + spacing)
                let rawValue = i < bandEnergies.count ? bandEnergies[i] : minLogEnergy
                let norm = normalizedHeight(for: rawValue)
                let barHeight = max(2, norm * (height - 4))

                let floorValue: Float? = (noiseFloorBands != nil && i < (noiseFloorBands?.count ?? 0))
                    ? noiseFloorBands?[i]
                    : nil
                let isAboveFloor = floorValue.map { rawValue > $0 } ?? (norm > 0.25)

                let barRect = CGRect(
                    x: x,
                    y: height - 2 - barHeight,
                    width: barWidth,
                    height: barHeight
                )
                let barColor: Color = bandEnergies.isEmpty
                    ? Color.secondary.opacity(0.25)
                    : (isAboveFloor ? Color.green : Color.blue.opacity(0.55))
                context.fill(Path(barRect), with: .color(barColor))

                if let floorValue {
                    let floorNorm = normalizedHeight(for: floorValue)
                    let floorY = height - 2 - max(1, floorNorm * (height - 4))
                    let markerRect = CGRect(x: x, y: floorY - 1, width: barWidth, height: 2)
                    context.fill(Path(markerRect), with: .color(Color.orange))
                }
            }
        }
    }

    private func normalizedHeight(for logEnergy: Float) -> CGFloat {
        let clamped = max(minLogEnergy, min(maxLogEnergy, logEnergy))
        return CGFloat((clamped - minLogEnergy) / (maxLogEnergy - minLogEnergy))
    }
}

#Preview {
    let sabera = SaberaService()
    ContentView(sabera: sabera, store: AcousticHudStore(sabera: sabera))
}
