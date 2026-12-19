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

    // MARK: - 4. Registered Sound Slots (Stage 0: Up to 2 Slots)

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

            // Live similarity meter for this slot
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(slot.isRegistered ? "類似度 (\(slot.templateFrames.count) frames)" : "未登録")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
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
                .disabled(store.recordingSlotId != nil)

                Button {
                    let preset: SimulatedSoundPreset = index == 0 ? .electronicBeep : .timerChime
                    store.recordSimulatedPreset(preset, into: slot.id)
                } label: {
                    Label("テスト音登録", systemImage: "waveform.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.recordingSlotId != nil)

                Button(role: .destructive) {
                    store.clearSlot(slotId: slot.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!slot.isRegistered || store.recordingSlotId != nil)
            }
        }
    }

    // MARK: - 5. Simulated Sound Playback (Simulator & Venue Backup)

    private var simulatorPlaygroundCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("テスト音シミュレート再生")
                    .font(.headline)
                Spacer()
                Text("Simulated音源")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Text("Simulatorや実機なしでも「テスト音登録 → 下の再生ボタン」で検知とHUD表示を一気通貫で確認できます。")
                .font(.caption2)
                .foregroundStyle(.secondary)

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

    // MARK: - 6. Threshold & Advanced Parameters

    private var thresholdCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("一致しきい値 (Cosine Similarity)")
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

            DisclosureGroup("詳細パラメータ (Stage 0)", isExpanded: $showAdvancedTuning) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("連続一致フレーム数")
                            .font(.caption)
                        Spacer()
                        Stepper(
                            "\(store.config.consecutiveHits) hits",
                            value: Binding(
                                get: { store.config.consecutiveHits },
                                set: { store.config.consecutiveHits = $0 }
                            ),
                            in: 1...6
                        )
                        .font(.caption.monospaced())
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

    // MARK: - 7. Detection Logs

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

#Preview {
    let sabera = SaberaService()
    ContentView(sabera: sabera, store: AcousticHudStore(sabera: sabera))
}
