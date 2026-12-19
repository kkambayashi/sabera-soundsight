import SwiftUI

struct ContentView: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @State private var showSettingsSheet = false
    @State private var showElementBounds = false
    @State private var testPlaybackUsesSpeaker = true

    init(sabera: SaberaService, store: AcousticHudStore) {
        self.sabera = sabera
        self.store = store
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 14) {
                        statusAndMonitorCard
                        hudPreviewCard
                        soundSlotsCard
                        demoTestSoundCard
                        notificationHistoryCard
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }

                // Live smartphone-style push notification overlay when a sound is detected
                if case .detected(let event) = store.hudState {
                    detectedNotificationBanner(event: event)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(10)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.84), value: store.hudState)
            .navigationTitle("Sound HUD")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .overlay(alignment: .topTrailing) {
                                if store.isMotionSuppressed {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 8, height: 8)
                                        .offset(x: 3, y: -3)
                                }
                            }
                    }
                    .accessibilityLabel("詳細設定")
                }
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsTuningSheet(
                    sabera: sabera,
                    store: store,
                    showElementBounds: $showElementBounds
                )
            }
        }
    }

    // MARK: - Live Smartphone Notification Overlay Banner

    private func detectedNotificationBanner(event: DetectionEvent) -> some View {
        let percent = Int(round(event.confidence * 100))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.green, Color(red: 0.08, green: 0.65, blue: 0.34)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 44, height: 44)
                    Image(systemName: event.iconKind.sfSymbolName)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("SOUND HUD")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("たった今 · \(percent)%")
                            .font(.caption2.monospaced().bold())
                            .foregroundStyle(.green)
                    }
                    Text(event.label)
                        .font(.headline.bold())
                        .lineLimit(1)
                    Text(event.iconKind.notificationSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 8) {
                Button {
                    store.dismissDetectedAlert()
                } label: {
                    Text("OK")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)

                if store.config.enableNegativeSuppression {
                    Button {
                        store.registerLastDetectionAsNegative()
                    } label: {
                        Label("誤検知として学習", systemImage: "hand.raised.slash")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.green.opacity(0.65), lineWidth: 1.5)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 14, y: 6)
    }

    // MARK: - 1. Connection & Live Monitoring Card

    private var statusAndMonitorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(sabera.isConnected ? Color.green : Color.orange)
                            .frame(width: 9, height: 9)
                        Text(sabera.isConnected ? (sabera.deviceName ?? "SABERA 接続中") : "未接続（仮想HUD）")
                            .font(.subheadline.bold())
                    }
                    HStack(spacing: 10) {
                        if let battery = sabera.batteryLevel {
                            Label("\(battery)%", systemImage: "battery.75")
                        }
                        Label(store.isMonitoring ? "監視中" : "停止中", systemImage: "waveform")
                            .foregroundStyle(store.isMonitoring ? .green : .secondary)
                        Text("受信 \(store.micChunksPerSecond)/s")
                            .foregroundStyle(micChunkRateColor)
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
                    Button("接続") {
                        sabera.connect()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Picker("音源", selection: Binding(
                    get: { store.selectedInputSource },
                    set: { store.selectInputSource($0, restartIfMonitoring: true) }
                )) {
                    ForEach(AudioInputSourceKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                Button(store.isMonitoring ? "停止" : "開始") {
                    store.toggleMonitoring()
                }
                .buttonStyle(.borderedProminent)
                .tint(store.isMonitoring ? .red : .green)
                .controlSize(.small)
            }

            // Compact live RMS bar + clickable status chips that jump into Settings Sheet
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(min(1.0, store.inputRms / 0.25)), total: 1.0)
                    .tint(store.inputRms >= store.config.minSignalRms ? .green : .secondary)

                Button {
                    showSettingsSheet = true
                } label: {
                    HStack(spacing: 6) {
                        statusChip(
                            text: GlassesHUDRenderer.formatSnr(store.currentSnrDb),
                            color: store.isMonitoring && store.currentSnrDb >= store.config.onsetSnrThresholdDb ? .green : .secondary
                        )
                        statusChip(
                            text: gateStatusLabel,
                            color: gateStatusColor
                        )
                        if store.config.enableMotionSuppression {
                            statusChip(
                                text: store.isMotionSuppressed ? "動き検知中" : "IMU静止",
                                color: store.isMotionSuppressed ? .orange : .green
                            )
                        }
                        if !store.negativeSlots.isEmpty {
                            statusChip(
                                text: "除外 \(store.negativeSlots.count)",
                                color: .red
                            )
                        }
                        Spacer()
                        HStack(spacing: 3) {
                            Text("詳細")
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func statusChip(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.monospaced().bold())
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var micChunkRateColor: Color {
        guard store.isMonitoring else { return .secondary }
        if store.selectedInputSource == .saberaMic {
            if store.micChunksPerSecond == 0 { return .red }
            return store.micChunksPerSecond < 40 ? .orange : .green
        }
        return store.micChunksPerSecond > 0 ? .green : .orange
    }

    private var gateStatusLabel: String {
        if !store.config.enableOnsetGate { return "GATE OFF" }
        if !store.isMonitoring { return "STANDBY" }
        return store.isOnsetGateOpen ? "OPEN" : "CLOSED"
    }

    private var gateStatusColor: Color {
        if !store.config.enableOnsetGate { return .orange }
        if !store.isMonitoring { return .secondary }
        return store.isOnsetGateOpen ? .green : .secondary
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
                Button("再描画") {
                    store.forceRefreshHud()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if sabera.isConnected {
                    Menu {
                        Button("ホーム画面に戻す") {
                            sabera.closeCanvas()
                            sabera.returnHome()
                        }
                        Button("グラスを再起動", role: .destructive) {
                            sabera.rebootGlasses()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if let error = store.lastErrorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - 3. Registered Sound Notification Slots (Max 2)

    private var soundSlotsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("通知する音")
                    .font(.headline)
                Spacer()
                Text("\(store.registeredSlotCount)/\(store.slots.count) 登録済")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(store.slots.enumerated()), id: \.element.id) { index, slot in
                slotNotificationCard(index: index, slot: slot)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func slotNotificationCard(index: Int, slot: SoundSlot) -> some View {
        let score = store.liveScoresBySlotId[slot.id] ?? 0
        let peakScore = store.peakScoresBySlotId[slot.id] ?? 0
        let isRecordingThis = store.recordingSlotId == slot.id
        let isAboveThreshold = slot.isRegistered && score >= store.config.similarityThreshold

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                // Notification-style app icon tile with icon picker menu
                Menu {
                    ForEach(SoundIconKind.allCases) { kind in
                        Button {
                            store.updateSlotIcon(slotId: slot.id, iconKind: kind)
                        } label: {
                            Label(kind.displayName, systemImage: kind.sfSymbolName)
                        }
                    }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(slot.isRegistered ? Color.green.opacity(0.22) : Color.secondary.opacity(0.14))
                            .frame(width: 42, height: 42)
                        Image(systemName: slot.iconKind.sfSymbolName)
                            .font(.body.bold())
                            .foregroundStyle(slot.isRegistered ? .green : .secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    TextField("通知名 (例: インターホン)", text: Binding(
                        get: { slot.label },
                        set: { store.updateSlotLabel(slotId: slot.id, label: $0) }
                    ))
                    .font(.subheadline.bold())
                    .textFieldStyle(.plain)

                    Text(slot.isRegistered ? slot.iconKind.notificationSubtitle : "未登録 · 録音して登録")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.0f%%", score * 100))
                        .font(.subheadline.monospaced().bold())
                        .foregroundStyle(isAboveThreshold ? .green : .primary)
                    if slot.isRegistered {
                        Text(String(format: "Peak %.0f%%", peakScore * 100))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ProgressView(value: Double(score), total: 1.0)
                .tint(isAboveThreshold ? .green : .blue)

            if isRecordingThis {
                ProgressView(value: store.recordingProgress, total: 1.0)
                    .tint(.red)
            }

            HStack(spacing: 8) {
                Button {
                    store.startRecording(slotId: slot.id)
                } label: {
                    Label(
                        isRecordingThis ? "録音中..." : String(format: "%.0f秒 録音", store.config.recordDurationSeconds),
                        systemImage: "record.circle"
                    )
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
                    Label("テスト登録", systemImage: "waveform.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)

                if slot.isRegistered {
                    Button(role: .destructive) {
                        store.clearSlot(slotId: slot.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 4. Quick Demo Sound & Noise Calibration Bar

    private var demoTestSoundCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("テスト音 & 環境ノイズ")
                    .font(.headline)
                Spacer()
                Button {
                    store.startNoiseCalibration()
                } label: {
                    Label(
                        store.isCalibratingNoise ? "計測中..." : "ノイズ計測",
                        systemImage: "waveform.path.ecg"
                    )
                    .font(.caption.bold())
                }
                .buttonStyle(.bordered)
                .tint(.blue)
                .controlSize(.mini)
                .disabled(store.isCalibratingNoise || store.recordingSlotId != nil)
            }

            if store.isCalibratingNoise {
                ProgressView(value: store.noiseCalibrationProgress, total: 1.0)
                    .tint(.blue)
            }

            Picker("再生方式", selection: $testPlaybackUsesSpeaker) {
                Text("スピーカー再生（実機用）").tag(true)
                Text("内部入力（Sim用）").tag(false)
            }
            .pickerStyle(.segmented)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(SimulatedSoundPreset.allCases) { preset in
                    Button {
                        if testPlaybackUsesSpeaker {
                            store.playSpeakerTestSound(preset)
                        } else {
                            store.playSimulatedSound(preset)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: preset.suggestedIcon.sfSymbolName)
                                .font(.caption)
                            Text(preset.rawValue)
                                .font(.caption.bold())
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(testPlaybackUsesSpeaker ? .green : .blue)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 5. Notification-Center Style Detection History

    private var notificationHistoryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("通知履歴")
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
                HStack(spacing: 8) {
                    Image(systemName: "bell.slash")
                        .foregroundStyle(.secondary)
                    Text("検知した音はここに通知として表示されます")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                ForEach(store.detectionLogs.prefix(8)) { event in
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.green.opacity(0.18))
                                .frame(width: 34, height: 34)
                            Image(systemName: event.iconKind.sfSymbolName)
                                .font(.caption.bold())
                                .foregroundStyle(.green)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.label)
                                .font(.subheadline.bold())
                                .lineLimit(1)
                            Text(event.iconKind.notificationSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(event.timestamp, style: .time)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text(String(format: "%.0f%%", event.confidence * 100))
                                .font(.caption2.monospaced().bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.18), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Settings & Advanced Tuning Sheet (Stage 1 / Stage 2 / IMU / Spectrum / Logs)

private struct SettingsTuningSheet: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @Binding var showElementBounds: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    stage1NoiseCard
                    stage2MatcherAndImuCard
                    thresholdAndTuningCard
                    sdkDebugLogCard
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .navigationTitle("詳細設定・チューニング")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完了") {
                        dismiss()
                    }
                    .bold()
                }
            }
        }
    }

    // MARK: Stage 1 Noise Mitigation & 24-Band Spectrum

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
                .frame(height: 58)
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
                        Text("オンセット SNR しきい値").font(.caption)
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

    // MARK: Stage 2 Matcher, Negative Learning & IMU Motion Suppression

    private var stage2MatcherAndImuCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("精度強化 & IMU動き抑制 (Stage 2)")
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
                Toggle("DTW照合", isOn: Binding(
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

    private var micChunkRateColor: Color {
        guard store.isMonitoring else { return .secondary }
        if store.selectedInputSource == .saberaMic {
            if store.micChunksPerSecond == 0 { return .red }
            return store.micChunksPerSecond < 40 ? .orange : .green
        }
        return store.micChunksPerSecond > 0 ? .green : .orange
    }

    // MARK: Threshold & Detailed Parameters

    private var thresholdAndTuningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("パラメータ調整")
                .font(.headline)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(store.config.useDtwMatcher ? "一致しきい値 (DTW)" : "一致しきい値 (Cosine)")
                        .font(.caption.bold())
                    Spacer()
                    Text(String(format: "%.0f%%", store.config.similarityThreshold * 100))
                        .font(.caption.monospaced().bold())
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

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("連続一致フレーム数").font(.caption)
                    Spacer()
                    Text("\(store.config.consecutiveHits) hits").font(.caption.monospaced())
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

            Divider()

            Toggle("会場ノイズ床の自動追従 (NoiseFloorTracker)", isOn: Binding(
                get: { store.config.autoNoiseFloor },
                set: { store.config.autoNoiseFloor = $0 }
            ))
            .font(.caption)

            Toggle("HUD右上に SNR 表示", isOn: Binding(
                get: { store.config.showHudSnr },
                set: { store.config.showHudSnr = $0 }
            ))
            .font(.caption)

            Toggle("HUD通知アイコンをビットマップ送信 (72×72)", isOn: $store.enableHudIconBitmap)
                .font(.caption)

            Toggle("プレビューに要素枠を表示", isOn: $showElementBounds)
                .font(.caption)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: SDK / BLE Debug Logs

    private var sdkDebugLogCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SDK / BLE ログ")
                .font(.headline)
            if sabera.logs.isEmpty {
                Text("ログはありません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sabera.logs.prefix(10)) { entry in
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
