import SwiftUI

struct ContentView: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @State private var showSettingsSheet = false
    @State private var showHowToUseSheet = false
    @State private var showElementBounds = false
    @State private var testPlaybackUsesSpeaker = true

    init(sabera: SaberaService, store: AcousticHudStore) {
        self.sabera = sabera
        self.store = store
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                List {
                    if store.registeredSlotCount == 0 {
                        quickStartBannerSection
                    }
                    connectionAndMonitorSection
                    glassesPreviewSection
                    registeredSoundsSection
                    demoSoundsSection
                    notificationHistorySection
                }
                .listStyle(.insetGrouped)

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
            .navigationTitle("SoundSight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showHowToUseSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("使い方")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                            .overlay(alignment: .topTrailing) {
                                if store.isMotionSuppressed {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 8, height: 8)
                                        .offset(x: 3, y: -3)
                                }
                            }
                    }
                    .accessibilityLabel("設定")
                }
            }
            .sheet(isPresented: $showHowToUseSheet) {
                HowToUseSheetView()
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsSheetView(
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

    // MARK: - Section 0: First-Time Quick Start Hint (auto-hides once a sound is registered)

    private var quickStartBannerSection: some View {
        Section {
            Button {
                showHowToUseSheet = true
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.blue.opacity(0.15))
                            .frame(width: 36, height: 36)
                        Image(systemName: "sparkles")
                            .font(.subheadline.bold())
                            .foregroundStyle(.blue)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("はじめての方へ（3ステップで開始）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("① 接続＆監視オン → ② 音を2秒録音 → ③ グラスに通知")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Section 1: Connection & Sound Monitoring

    private var connectionAndMonitorSection: some View {
        Section {
            // Glasses connection row
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((sabera.isConnected ? Color.green : Color.orange).opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: "eyeglasses")
                        .font(.subheadline.bold())
                        .foregroundStyle(sabera.isConnected ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(sabera.isConnected ? (sabera.deviceName ?? "SABERA 接続中") : "SABERA 未接続")
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 8) {
                        Text(sabera.isConnected ? "グラスに接続済み" : "仮想HUDモード")
                        if let battery = sabera.batteryLevel {
                            Label("\(battery)%", systemImage: "battery.75")
                        }
                        if isSaberaMicRateLow {
                            Label("通信不安定", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption)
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

            // Live sound monitoring toggle
            Toggle(isOn: Binding(
                get: { store.isMonitoring },
                set: { shouldMonitor in
                    if shouldMonitor {
                        store.startMonitoring()
                    } else {
                        store.stopMonitoring()
                    }
                }
            )) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("音の監視")
                        Text(store.isMonitoring ? "登録した音をリアルタイムで検知しています" : "オンにすると音の検知を開始します")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "waveform")
                        .foregroundStyle(store.isMonitoring ? .green : .secondary)
                }
            }

            // Audio source picker
            Picker(selection: Binding(
                get: { store.selectedInputSource },
                set: { store.selectInputSource($0, restartIfMonitoring: true) }
            )) {
                ForEach(AudioInputSourceKind.allCases) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            } label: {
                Label("マイク入力", systemImage: "mic")
            }

            // Compact live input level + quick link to Settings
            Button {
                showSettingsSheet = true
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("音量レベル")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        statusBadge(
                            text: store.isStage1Enabled ? "ノイズ対策 ON" : "ノイズ対策 OFF",
                            color: store.isStage1Enabled ? .blue : .secondary
                        )
                        if store.config.hideIdleHud {
                            statusBadge(
                                text: "集中モード",
                                color: .purple
                            )
                        }
                        if store.config.enableMotionSuppression {
                            statusBadge(
                                text: store.isMotionSuppressed ? "動き検知中" : "動き抑制 ON",
                                color: store.isMotionSuppressed ? .orange : .green
                            )
                        }
                        if !store.negativeSlots.isEmpty {
                            statusBadge(
                                text: "除外 \(store.negativeSlots.count)件",
                                color: .red
                            )
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    ProgressView(value: Double(min(1.0, store.inputRms / 0.25)), total: 1.0)
                        .tint(store.inputRms >= store.config.minSignalRms ? .green : .secondary)
                }
            }
            .buttonStyle(.plain)
        } header: {
            Text("スマートグラス")
        } footer: {
            if let error = store.lastErrorMessage {
                Text(error)
                    .foregroundStyle(.red)
            }
        }
    }

    private var isSaberaMicRateLow: Bool {
        store.isMonitoring && store.selectedInputSource == .saberaMic && store.micChunksPerSecond < 35
    }

    private func statusBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - Section 2: Glasses HUD Live Preview

    private var glassesPreviewSection: some View {
        Section {
            VirtualGlassesPreview(
                displayMode: sabera.displayMode,
                canvasImages: sabera.canvasImages,
                isConnected: sabera.isConnected,
                stateBadge: store.stateBadgeText,
                showElementBounds: showElementBounds
            )
            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

            HStack(spacing: 8) {
                Circle()
                    .fill(store.hudState.isDetected ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(store.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("お試し通知") {
                    store.previewNotification()
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.mini)
                .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)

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
        } header: {
            Text("グラス表示プレビュー")
        }
    }

    // MARK: - Section 3: Registered Sound Slots (Max 2)

    private var registeredSoundsSection: some View {
        Section {
            ForEach(Array(store.slots.enumerated()), id: \.element.id) { index, slot in
                slotListRow(index: index, slot: slot)
            }
        } header: {
            HStack {
                Text("通知する音")
                Spacer()
                Text("\(store.registeredSlotCount)/\(store.slots.count) 登録済")
                    .font(.caption2.monospaced())
            }
        } footer: {
            Text("アイコンをタップすると種類を変更できます。録音ボタンを押してから対象を鳴らしてください。")
        }
    }

    private func slotListRow(index: Int, slot: SoundSlot) -> some View {
        let score = store.liveScoresBySlotId[slot.id] ?? 0
        let peakScore = store.peakScoresBySlotId[slot.id] ?? 0
        let isRecordingThis = store.recordingSlotId == slot.id
        let isAboveThreshold = slot.isRegistered && score >= store.config.similarityThreshold

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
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
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(slot.isRegistered ? Color.green.opacity(0.18) : Color.secondary.opacity(0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: slot.iconKind.sfSymbolName)
                            .font(.body.bold())
                            .foregroundStyle(slot.isRegistered ? .green : .secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    TextField("通知名 (例: インターホン)", text: Binding(
                        get: { slot.label },
                        set: { store.updateSlotLabel(slotId: slot.id, label: $0) }
                    ))
                    .font(.subheadline.weight(.semibold))

                    Text(slot.isRegistered ? slot.iconKind.notificationSubtitle : "未登録 · 録音して登録")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.0f%%", score * 100))
                        .font(.subheadline.monospaced().bold())
                        .foregroundStyle(isAboveThreshold ? .green : .primary)
                    if slot.isRegistered {
                        Text(String(format: "最大 %.0f%%", peakScore * 100))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if slot.isRegistered {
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
                    Text(store.selectedInputSource == .simulator ? "テスト登録" : "自動登録")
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
        .padding(.vertical, 4)
    }

    // MARK: - Section 4: Demo Test Sounds & Ambient Noise Calibration

    private var demoSoundsSection: some View {
        Section {
            Picker("再生方法", selection: $testPlaybackUsesSpeaker) {
                Text("iPhoneスピーカー（実機テスト）").tag(true)
                Text("アプリ内部入力（シミュレータ）").tag(false)
            }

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
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(testPlaybackUsesSpeaker ? .green : .blue)
                    .controlSize(.small)
                }
            }
            .padding(.vertical, 2)

            Button {
                store.startNoiseCalibration()
            } label: {
                HStack {
                    Label(
                        store.isCalibratingNoise ? "周囲の音を計測中..." : "周囲のノイズを計測する（2秒）",
                        systemImage: "waveform.path.ecg"
                    )
                    Spacer()
                    if store.isCalibratingNoise {
                        Text(String(format: "%.0f%%", store.noiseCalibrationProgress * 100))
                            .font(.caption.monospaced())
                            .foregroundStyle(.blue)
                    } else if store.noiseProfile != nil {
                        Text("計測済")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                }
            }
            .disabled(store.isCalibratingNoise || store.recordingSlotId != nil)
        } header: {
            Text("テスト音・環境調整")
        }
    }

    // MARK: - Section 5: Notification History

    private var notificationHistorySection: some View {
        Section {
            if store.detectionLogs.isEmpty {
                Label("検知した音はここに通知として記録されます", systemImage: "bell.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.detectionLogs.prefix(8)) { event in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.green.opacity(0.16))
                                .frame(width: 34, height: 34)
                            Image(systemName: event.iconKind.sfSymbolName)
                                .font(.caption.bold())
                                .foregroundStyle(.green)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.label)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(event.iconKind.notificationSubtitle)
                                .font(.caption)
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
                                .background(Color.green.opacity(0.16), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text("通知履歴")
                Spacer()
                if !store.detectionLogs.isEmpty {
                    Button("クリア") {
                        store.clearDetectionLogs()
                    }
                    .font(.caption)
                    .textCase(nil)
                }
            }
        }
    }
}

// MARK: - Consumer-Friendly Settings Sheet

private enum DetectionSensitivityPreset: String, CaseIterable, Identifiable {
    case strict = "誤検知をおさえる"
    case balanced = "標準"
    case sensitive = "拾いやすくする"

    var id: String { rawValue }

    var threshold: Float {
        switch self {
        case .strict: return 0.78
        case .balanced: return 0.74
        case .sensitive: return 0.66
        }
    }

    var consecutiveHits: Int {
        switch self {
        case .strict: return 4
        case .balanced: return 3
        case .sensitive: return 2
        }
    }

    var descriptionText: String {
        switch self {
        case .strict: return "にぎやかな場所向け。はっきり鳴った音だけを通知します。"
        case .balanced: return "普段使いにおすすめ。検知しやすさと誤通知防止のバランス型です。"
        case .sensitive: return "静かな室内向け。小さめの音や遠い音も気づきやすくなります。"
        }
    }

    static func matching(config: AcousticConfig) -> DetectionSensitivityPreset? {
        allCases.first {
            abs(config.similarityThreshold - $0.threshold) < 0.015
                && config.consecutiveHits == $0.consecutiveHits
        }
    }
}

private struct SettingsSheetView: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @Binding var showElementBounds: Bool
    @Environment(\.dismiss) private var dismiss

    private var selectedPreset: DetectionSensitivityPreset {
        DetectionSensitivityPreset.matching(config: store.config) ?? .balanced
    }

    private var isCustomSensitivity: Bool {
        DetectionSensitivityPreset.matching(config: store.config) == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                // 1. Simple Sensitivity Preset
                Section {
                    Picker("検知のしやすさ", selection: Binding(
                        get: { selectedPreset },
                        set: { preset in
                            var updated = store.config
                            updated.similarityThreshold = preset.threshold
                            updated.consecutiveHits = preset.consecutiveHits
                            store.config = updated
                        }
                    )) {
                        ForEach(DetectionSensitivityPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)

                    if isCustomSensitivity {
                        Text(String(format: "カスタム設定中（一致率 %.0f%% / %d回連続）", store.config.similarityThreshold * 100, store.config.consecutiveHits))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(selectedPreset.descriptionText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("通知の感度")
                }

                // 2. Everyday Noise & False-Alarm Reduction
                Section {
                    Toggle(isOn: Binding(
                        get: { store.isStage1Enabled },
                        set: { store.setStage1Mode(enabled: $0) }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("周囲のノイズに合わせる")
                                Text("話し声や空調など一定の雑音を自動で除きます")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "ear.and.waveform")
                                .foregroundStyle(.blue)
                        }
                    }

                    Button {
                        store.startNoiseCalibration()
                    } label: {
                        HStack {
                            Label(
                                store.isCalibratingNoise ? "周囲の音を計測中..." : "今の周囲の音を計測する（2秒）",
                                systemImage: "waveform.path.ecg"
                            )
                            Spacer()
                            if store.noiseProfile != nil {
                                Text("計測済")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                    .disabled(store.isCalibratingNoise || store.recordingSlotId != nil)

                    Toggle(isOn: Binding(
                        get: { store.config.enableMotionSuppression },
                        set: { store.config.enableMotionSuppression = $0 }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("動いている間は誤通知をおさえる")
                                    if store.config.enableMotionSuppression {
                                        Text(store.isMotionSuppressed ? "動き検知中" : "静止")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background((store.isMotionSuppressed ? Color.orange : Color.green).opacity(0.2), in: Capsule())
                                            .foregroundStyle(store.isMotionSuppressed ? .orange : .green)
                                    }
                                }
                                Text("歩行や首振り中は判定を厳しくし、はっきりした音だけ通知します")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "figure.walk")
                                .foregroundStyle(.orange)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { store.config.enableNegativeSuppression },
                        set: { store.config.enableNegativeSuppression = $0 }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ダブルタップで誤検知を学習")
                                Text("間違って鳴ったとき、テンプルを2回タップで次から除外します")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "hand.tap")
                                .foregroundStyle(.red)
                        }
                    }

                    if !store.negativeSlots.isEmpty {
                        HStack {
                            Text("学習済みの除外音")
                                .font(.subheadline)
                            Spacer()
                            Text("\(store.negativeSlots.count)件")
                                .foregroundStyle(.secondary)
                            Button("リセット", role: .destructive) {
                                store.clearNegativeSlots()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                } header: {
                    Text("誤通知をへらす")
                }

                // 3. Glasses Display Preferences
                Section {
                    Toggle(isOn: Binding(
                        get: { store.config.hideIdleHud },
                        set: { store.config.hideIdleHud = $0 }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("通知のときだけ表示（集中モード）")
                                Text("待機中は何も表示せず、作業中の視界をクリアに保ちます")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "eye.slash")
                                .foregroundStyle(.purple)
                        }
                    }

                    Toggle(isOn: $store.enableHudIconBitmap) {
                        Label("グラスに通知アイコンを表示", systemImage: "bell.badge")
                    }

                    if !store.config.hideIdleHud {
                        Toggle(isOn: Binding(
                            get: { store.config.showHudSnr },
                            set: { store.config.showHudSnr = $0 }
                        )) {
                            Label("待機中に音の強さ (SNR) を表示", systemImage: "chart.bar")
                        }
                    }
                } header: {
                    Text("グラスの表示")
                }

                // 4. Help & Developer Diagnostics
                Section {
                    NavigationLink {
                        HowToUseListContent()
                            .navigationTitle("使い方ガイド")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("使い方ガイド")
                                Text("音の登録方法・テンプル操作・うまく反応しないとき")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "questionmark.circle")
                                .foregroundStyle(.blue)
                        }
                    }

                    NavigationLink {
                        DeveloperDiagnosticsView(
                            sabera: sabera,
                            store: store,
                            showElementBounds: $showElementBounds
                        )
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("開発者向け詳細・診断")
                                Text("24バンド波形・しきい値微調整・BLE受信状況・ログ")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "wrench.and.screwdriver")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("設定")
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
}

// MARK: - How-to-Use Guide Sheet & Shared Content

private struct HowToUseSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HowToUseListContent()
                .navigationTitle("使い方ガイド")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("閉じる") {
                            dismiss()
                        }
                        .bold()
                    }
                }
        }
    }
}

private struct HowToUseListContent: View {
    var body: some View {
        List {
            Section {
                guideRow(
                    stepBadge: "1",
                    color: .blue,
                    title: "グラスを接続して「音の監視」をオン",
                    detail: "SABERA と接続すると自動でグラスのマイクに切り替わります。グラスがないときも iPhone マイクや仮想プレビューで試せます。"
                )
                guideRow(
                    stepBadge: "2",
                    color: .red,
                    title: "知らせてほしい音を 2 秒録音",
                    detail: "「通知する音」で赤い録音ボタンを押し、インターホンやスマホ通知音、タイマーなどを鳴らします。名前やアイコンも自由に変えられます。"
                )
                guideRow(
                    stepBadge: "3",
                    color: .green,
                    title: "音が鳴ると視界にスマホ通知風で表示",
                    detail: "登録した音が鳴ると、グラスの右目にアイコンと通知名がポップアップします。イヤホンを着けたままでも気づけます。"
                )
            } header: {
                Text("3ステップでかんたん開始")
            }

            Section {
                iconRow(
                    symbol: "hand.tap",
                    color: .green,
                    title: "1回タップ：通知を確認して閉じる",
                    detail: "グラスのつる（テンプル）を軽く1回タップすると、表示中の通知をすぐ消せます。"
                )
                iconRow(
                    symbol: "hand.raised.slash",
                    color: .orange,
                    title: "2回タップ：誤検知をその場で学習",
                    detail: "関係ない音で間違って通知が出たら、2回タップ（消去後2秒以内もOK）。その音を除外パターンとして覚え、次から出にくくなります。"
                )
            } header: {
                Text("グラスのテンプル操作")
            }

            Section {
                iconRow(
                    symbol: "waveform.path.ecg",
                    color: .blue,
                    title: "にぎやかな場所では「周囲のノイズを計測」",
                    detail: "エアコン音や話し声がある場所では、静かに2秒計測しておくと誤通知が減って反応が安定します。"
                )
                iconRow(
                    symbol: "slider.horizontal.3",
                    color: .purple,
                    title: "反応のしやすさは「設定」から3段階で調整",
                    detail: "静かな部屋なら「拾いやすくする」、雑音が多い場所では「誤検知をおさえる」を選ぶと快適です。"
                )
                iconRow(
                    symbol: "lock.shield",
                    color: .teal,
                    title: "音声は外部に送信されません",
                    detail: "録音や音の判定はすべて iPhone の中だけで完結（完全オンデバイス・オフライン対応）なのでプライバシーも安心です。"
                )
            } header: {
                Text("うまく使うコツ・安心設計")
            }
        }
        .listStyle(.insetGrouped)
    }

    private func guideRow(stepBadge: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.16))
                    .frame(width: 30, height: 30)
                Text(stepBadge)
                    .font(.subheadline.bold())
                    .foregroundStyle(color)
            }
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    private func iconRow(symbol: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: symbol)
                    .font(.caption.bold())
                    .foregroundStyle(color)
            }
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Developer & Venue Diagnostics Sub-Screen (All Stage 0/1/2 Knobs & Telemetry)

private struct DeveloperDiagnosticsView: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @Binding var showElementBounds: Bool

    var body: some View {
        List {
            stage1Section
            stage2Section
            slidersSection
            logsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("開発者向け詳細・診断")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var stage1Section: some View {
        Section {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("現在 SNR").font(.caption2).foregroundStyle(.secondary)
                    Text(GlassesHUDRenderer.formatSnr(store.currentSnrDb).replacingOccurrences(of: "SNR ", with: ""))
                        .font(.subheadline.monospaced().bold())
                        .foregroundStyle(store.isMonitoring && store.currentSnrDb >= store.config.onsetSnrThresholdDb ? .green : .primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("オンセットゲート").font(.caption2).foregroundStyle(.secondary)
                    Text(gateStatusLabel)
                        .font(.caption.monospaced().bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(gateStatusColor.opacity(0.2), in: Capsule())
                        .foregroundStyle(gateStatusColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("ノイズ床").font(.caption2).foregroundStyle(.secondary)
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

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("24バンド周波数エネルギー")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if store.liveNoiseFloorBands != nil || store.noiseProfile != nil {
                        HStack(spacing: 4) {
                            Rectangle().fill(Color.orange).frame(width: 10, height: 2)
                            Text("ノイズ床").font(.caption2).foregroundStyle(.secondary)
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

            Toggle("ノイズ床補正", isOn: Binding(
                get: { store.config.enableNoiseProfile },
                set: { store.config.enableNoiseProfile = $0 }
            ))

            Toggle("オンセットゲート", isOn: Binding(
                get: { store.config.enableOnsetGate },
                set: { store.config.enableOnsetGate = $0 }
            ))

            Toggle("ノイズ床の自動追従 (NoiseFloorTracker)", isOn: Binding(
                get: { store.config.autoNoiseFloor },
                set: { store.config.autoNoiseFloor = $0 }
            ))

            if store.noiseProfile != nil {
                Button("ノイズ床をクリア", role: .destructive) {
                    store.clearNoiseProfile()
                }
            }
        } header: {
            HStack {
                Text("会場ノイズ診断 (Stage 1)")
                Spacer()
                Button(store.isStage1Enabled ? "Stage 0 へ" : "Stage 1 へ") {
                    store.setStage1Mode(enabled: !store.isStage1Enabled)
                }
                .font(.caption)
                .textCase(nil)
            }
        }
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

    private var stage2Section: some View {
        Section {
            HStack {
                Text("マイク受信レート")
                Spacer()
                Text("\(store.micChunksPerSecond) chunks/s")
                    .font(.subheadline.monospaced().bold())
                    .foregroundStyle(micChunkRateColor)
            }

            HStack {
                Text("照合アルゴリズム")
                Spacer()
                Text(store.config.useDtwMatcher ? "DTW" : "Cosine")
                    .font(.caption.monospaced().bold())
                    .foregroundStyle(store.config.useDtwMatcher ? .purple : .secondary)
            }

            Toggle("DTW照合 (実験用・速さ吸収)", isOn: Binding(
                get: { store.config.useDtwMatcher },
                set: { store.config.useDtwMatcher = $0 }
            ))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("学習済み負例: \(store.negativeSlots.count)件")
                    if !store.negativeSlots.isEmpty {
                        Text(String(format: "負例スコア %.0f%%", store.liveNegativeScore * 100))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("直前を誤検知学習") {
                    store.registerLastDetectionAsNegative()
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.small)
                .disabled(!store.config.enableNegativeSuppression)
            }
        } header: {
            Text("照合・BLE・IMU 診断 (Stage 2)")
        }
    }

    private var micChunkRateColor: Color {
        guard store.isMonitoring else { return .secondary }
        if store.selectedInputSource == .saberaMic {
            if store.micChunksPerSecond == 0 { return .red }
            return store.micChunksPerSecond < 40 ? .orange : .green
        }
        return store.micChunksPerSecond > 0 ? .green : .orange
    }

    private var slidersSection: some View {
        Section {
            sliderRow(
                title: "一致しきい値",
                valueText: String(format: "%.0f%%", store.config.similarityThreshold * 100),
                value: Binding(
                    get: { Double(store.config.similarityThreshold) },
                    set: { store.config.similarityThreshold = Float($0) }
                ),
                range: 0.45...0.96,
                step: 0.01
            )

            sliderRow(
                title: "連続一致フレーム数",
                valueText: "\(store.config.consecutiveHits) hits",
                value: Binding(
                    get: { Double(store.config.consecutiveHits) },
                    set: { store.config.consecutiveHits = Int($0.rounded()) }
                ),
                range: 1...6,
                step: 1
            )

            sliderRow(
                title: "オンセット SNR しきい値",
                valueText: String(format: "+%.0f dB", store.config.onsetSnrThresholdDb),
                value: Binding(
                    get: { Double(store.config.onsetSnrThresholdDb) },
                    set: { store.config.onsetSnrThresholdDb = Float($0) }
                ),
                range: 2...18,
                step: 1
            )

            sliderRow(
                title: "クールダウン秒数",
                valueText: String(format: "%.1fs", store.config.cooldownSeconds),
                value: Binding(
                    get: { store.config.cooldownSeconds },
                    set: { store.config.cooldownSeconds = $0 }
                ),
                range: 1.0...8.0,
                step: 0.5
            )

            sliderRow(
                title: "ノイズ床補正強度",
                valueText: String(format: "%.0f%%", store.config.noiseSuppressionStrength * 100),
                value: Binding(
                    get: { Double(store.config.noiseSuppressionStrength) },
                    set: { store.config.noiseSuppressionStrength = Float($0) }
                ),
                range: 0.0...1.0,
                step: 0.05
            )

            sliderRow(
                title: "オンセットゲート保持秒数",
                valueText: String(format: "%.1fs", store.config.onsetHoldSeconds),
                value: Binding(
                    get: { store.config.onsetHoldSeconds },
                    set: { store.config.onsetHoldSeconds = $0 }
                ),
                range: 0.8...3.0,
                step: 0.2
            )

            sliderRow(
                title: "最小RMSゲート",
                valueText: String(format: "%.4f", store.config.minSignalRms),
                value: Binding(
                    get: { Double(store.config.minSignalRms) },
                    set: { store.config.minSignalRms = Float($0) }
                ),
                range: 0.001...0.05,
                step: 0.001
            )

            sliderRow(
                title: "負例マージン",
                valueText: String(format: "+%.0f%%", store.config.negativeMargin * 100),
                value: Binding(
                    get: { Double(store.config.negativeMargin) },
                    set: { store.config.negativeMargin = Float($0) }
                ),
                range: 0.0...0.20,
                step: 0.01
            )

            sliderRow(
                title: "IMU 角速度しきい値",
                valueText: String(format: "%.0f deg/s", store.config.motionGyroThresholdDps),
                value: Binding(
                    get: { Double(store.config.motionGyroThresholdDps) },
                    set: { store.config.motionGyroThresholdDps = Float($0) }
                ),
                range: 30...250,
                step: 5
            )

            sliderRow(
                title: "IMU 動き抑制保持秒数",
                valueText: String(format: "%.1fs", store.config.motionHoldSeconds),
                value: Binding(
                    get: { store.config.motionHoldSeconds },
                    set: { store.config.motionHoldSeconds = $0 }
                ),
                range: 0.2...1.5,
                step: 0.1
            )

            sliderRow(
                title: "Simulated 会場ノイズ強度",
                valueText: String(format: "%.3f", store.simulatedNoiseLevel),
                value: Binding(
                    get: { Double(store.simulatedNoiseLevel) },
                    set: { store.simulatedNoiseLevel = Float($0) }
                ),
                range: 0.001...0.08,
                step: 0.002
            )

            Toggle("プレビューに要素枠を表示", isOn: $showElementBounds)
        } header: {
            Text("パラメータ微調整")
        }
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(valueText).font(.caption.monospaced())
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private var logsSection: some View {
        Section {
            if sabera.logs.isEmpty {
                Text("ログはありません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sabera.logs.prefix(12)) { entry in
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
        } header: {
            Text("SDK / BLE ログ")
        }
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
