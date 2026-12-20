import SwiftUI

struct ContentView: View {
    let sabera: SaberaService
    @Bindable var store: AcousticHudStore
    @State private var showSettingsSheet = false
    @State private var showHowToUseSheet = false
    @State private var showElementBounds = false
    @State private var isDemoMode = false

    init(sabera: SaberaService, store: AcousticHudStore) {
        self.sabera = sabera
        self.store = store
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()

                ScrollView {
                    if isDemoMode {
                        demoExperienceBody
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 28)
                    } else {
                        VStack(spacing: 18) {
                            glassesHeroCard

                            if store.registeredSlotCount == 0 {
                                firstTimeGuideCard
                            }

                            registeredSoundsSection
                            quickSoundLabSection

                            if !store.detectionLogs.isEmpty {
                                recentNotificationsSection
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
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
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: store.hudState)
            .animation(.easeInOut(duration: 0.22), value: isDemoMode)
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

                ToolbarItem(placement: .principal) {
                    Picker("表示モード", selection: $isDemoMode) {
                        Text("通常").tag(false)
                        Text("体験").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 132)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                            .overlay(alignment: .topTrailing) {
                                if store.isMotionSuppressed || isSaberaMicRateLow {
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
        let accent = event.iconKind.accentColor

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(accent.gradient)
                        .frame(width: 46, height: 46)
                    Image(systemName: event.iconKind.sfSymbolName)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("SOUNDSIGHT")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("たった今 · \(percent)%")
                            .font(.caption2.monospaced().bold())
                            .foregroundStyle(accent)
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
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)

                if store.config.enableNegativeSuppression {
                    Button {
                        store.registerLastDetectionAsNegative()
                    } label: {
                        Label("誤検知だった", systemImage: "hand.raised.slash")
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(accent.opacity(0.55), lineWidth: 1.5)
        )
        .shadow(color: Color.black.opacity(0.24), radius: 16, y: 8)
    }

    // MARK: - Guest Experience / Demo Mode (Zero-Instruction Screen)

    private var demoExperienceBody: some View {
        let slot0 = store.slots.first
        let slot1 = store.slots.count > 1 ? store.slots[1] : nil

        return VStack(spacing: 16) {
            glassesHeroCard

            // Big self-explanatory action deck for guests handed the phone + glasses
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ボタンを押して体験してみよう")
                        .font(.title3.bold())
                    Text("グラスを掛けたまま押すと、音を検知して右目に通知が出ます")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let slot0 {
                    demoActionTile(
                        icon: slot0.iconKind.sfSymbolName,
                        color: slot0.iconKind.accentColor,
                        title: slot0.isRegistered ? "\(slot0.label)を鳴らす" : "\(slot0.label)を自動登録する",
                        subtitle: slot0.isRegistered
                            ? "音を鳴らしてグラスの通知を体験"
                            : "タップして2秒待つだけで自動登録されます",
                        badge: slot0.isRegistered ? "鳴らす" : "1回で準備",
                        isBusy: store.recordingSlotId == slot0.id
                    ) {
                        if slot0.isRegistered {
                            playDemoSoundSmartly(.timerChime)
                        } else {
                            store.recordSimulatedPreset(.timerChime, into: slot0.id)
                        }
                    }
                }

                if let slot1 {
                    demoActionTile(
                        icon: slot1.iconKind.sfSymbolName,
                        color: slot1.iconKind.accentColor,
                        title: slot1.isRegistered ? "\(slot1.label)を鳴らす" : "\(slot1.label)を自動登録する",
                        subtitle: slot1.isRegistered
                            ? "2つ目の音を区別して通知します"
                            : "タップして2秒待つだけで自動登録されます",
                        badge: slot1.isRegistered ? "鳴らす" : "1回で準備",
                        isBusy: store.recordingSlotId == slot1.id
                    ) {
                        if slot1.isRegistered {
                            playDemoSoundSmartly(.electronicBeep)
                        } else {
                            store.recordSimulatedPreset(.electronicBeep, into: slot1.id)
                        }
                    }
                }

                // False-positive resilience check button
                demoActionTile(
                    icon: "hands.clap.fill",
                    color: .secondary,
                    title: "拍手・雑音を鳴らしてみる",
                    subtitle: "関係ない音には反応しないことを確認できます",
                    badge: "誤報テスト",
                    isBusy: false
                ) {
                    playDemoSoundSmartly(.broadbandNoise)
                }

                if let slot0 {
                    Button {
                        store.startRecording(slotId: slot0.id)
                    } label: {
                        Label(
                            store.recordingSlotId != nil ? "録音中... 音を鳴らしてください" : "自分の声・好きな音を2秒で登録する",
                            systemImage: "mic.circle.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)
                }
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            // Simple temple gesture visual hint card
            HStack(spacing: 12) {
                demoGestureHint(
                    symbol: "hand.tap.fill",
                    color: .green,
                    title: "1回タップ",
                    subtitle: "通知を閉じる"
                )
                demoGestureHint(
                    symbol: "hand.raised.slash.fill",
                    color: .orange,
                    title: "2回タップ",
                    subtitle: "誤検知を学習"
                )
                demoGestureHint(
                    symbol: "lock.shield.fill",
                    color: .blue,
                    title: "オフライン",
                    subtitle: "端末内で完結"
                )
            }
        }
    }

    private func demoActionTile(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        badge: String,
        isBusy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(color.opacity(0.18))
                        .frame(width: 46, height: 46)
                    Image(systemName: icon)
                        .font(.title3.bold())
                        .foregroundStyle(color)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isBusy ? "録音中..." : title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Text(isBusy ? "計測中" : badge)
                    .font(.caption2.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(color.opacity(0.16), in: Capsule())
                    .foregroundStyle(color)
            }
            .padding(12)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)
    }

    private func demoGestureHint(symbol: String, color: Color, title: String, subtitle: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(color)
            Text(title)
                .font(.caption.bold())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 1. Hero Glasses Live Stage (Immediately explains what the app is & does)

    private var glassesHeroCard: some View {
        let hudGreen = Color(red: 0.18, green: 1.0, blue: 0.48)
        let isDetected = store.hudState.isDetected

        return VStack(spacing: 12) {
            // Top bar: connection pill + live listening pill
            HStack(spacing: 8) {
                if sabera.isConnected {
                    Menu {
                        Button("グラス画面を再描画") {
                            store.forceRefreshHud()
                        }
                        Button("ホーム画面に戻す") {
                            sabera.closeCanvas()
                            sabera.returnHome()
                        }
                        Divider()
                        Button("グラスを再起動", role: .destructive) {
                            sabera.rebootGlasses()
                        }
                        Button("接続を切る", role: .destructive) {
                            sabera.disconnect()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                            Text(sabera.deviceName ?? "SABERA")
                                .font(.caption.weight(.semibold))
                            if let battery = sabera.batteryLevel {
                                Text("\(battery)%")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.green.opacity(0.14), in: Capsule())
                        .foregroundStyle(.primary)
                    }
                } else {
                    Button {
                        sabera.connect()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "eyeglasses")
                                .font(.caption.bold())
                            Text("グラスを接続")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                    }
                }

                Spacer()

                // One-tap live listening toggle pill
                Button {
                    store.toggleMonitoring()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: store.isMonitoring ? "waveform" : "pause.fill")
                            .font(.caption.bold())
                            .symbolEffect(.variableColor.iterative, isActive: store.isMonitoring)
                        Text(store.isMonitoring ? "聴き取り中" : "一時停止")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        (store.isMonitoring ? Color.green : Color.secondary).opacity(0.16),
                        in: Capsule()
                    )
                    .foregroundStyle(store.isMonitoring ? .green : .secondary)
                }
            }

            // Centerpiece: 576x360 right-eye HUD live display
            VirtualGlassesPreview(
                displayMode: sabera.displayMode,
                canvasImages: sabera.canvasImages,
                isConnected: sabera.isConnected,
                stateBadge: store.stateBadgeText,
                showElementBounds: showElementBounds
            )
            .shadow(color: isDetected ? hudGreen.opacity(0.35) : .clear, radius: 14)

            // Bottom live bar: reactive waveform + clear human-readable status + 1-tap "光らせてみる"
            HStack(spacing: 10) {
                LiveAudioBarsView(level: store.isMonitoring ? store.inputRms : 0)
                    .frame(width: 34, height: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(friendlyStatusTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if let sub = friendlyStatusSubtitle {
                        Text(sub)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button {
                    store.previewNotification()
                } label: {
                    Label("光らせてみる", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)
            }

            // Active mode badges (shown only when relevant — never cluttered)
            if store.config.hideIdleHud || store.config.enableMotionSuppression || !store.negativeSlots.isEmpty || isSaberaMicRateLow {
                HStack(spacing: 6) {
                    if store.config.hideIdleHud {
                        modePill(text: "集中モード", icon: "eye.slash", color: .purple)
                    }
                    if store.config.enableMotionSuppression {
                        modePill(
                            text: store.isMotionSuppressed ? "動き検知中" : "動き対策",
                            icon: "figure.walk",
                            color: store.isMotionSuppressed ? .orange : .green
                        )
                    }
                    if !store.negativeSlots.isEmpty {
                        modePill(text: "誤検知学習 \(store.negativeSlots.count)件", icon: "hand.raised.slash", color: .red)
                    }
                    if isSaberaMicRateLow {
                        modePill(text: "通信不安定", icon: "exclamationmark.triangle.fill", color: .orange)
                    }
                    Spacer()
                }
            }

            if let error = store.lastErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(error)
                }
                .font(.caption2)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(isDetected ? hudGreen.opacity(0.6) : Color.primary.opacity(0.06), lineWidth: isDetected ? 1.5 : 1)
        )
    }

    private var friendlyStatusTitle: String {
        if store.isCalibratingNoise {
            return "部屋の静かさを計測しています..."
        }
        if let recId = store.recordingSlotId,
           let slot = store.slots.first(where: { $0.id == recId }) {
            return "「\(slot.label)」を録音中 — 音を鳴らしてください"
        }
        if case .detected(let event) = store.hudState {
            return "「\(event.label)」をグラスに通知しました"
        }
        if !store.isMonitoring {
            return "「聴き取り中」をオンにすると反応します"
        }
        if store.registeredSlotCount == 0 {
            return "下のカードから通知したい音を覚えてみましょう"
        }
        return store.config.hideIdleHud
            ? "集中モードで待機中（音が鳴ると光ります）"
            : "周囲の音をリアルタイムで聴いています"
    }

    private var friendlyStatusSubtitle: String? {
        if store.recordingSlotId != nil || store.isCalibratingNoise {
            return nil
        }
        if !sabera.isConnected {
            return store.selectedInputSource == .iPhoneMic
                ? "iPhone のマイクで体験中"
                : "グラスなしでも画面で体験できます"
        }
        return "テンプル1回タップで閉じる · 2回で誤検知学習"
    }

    private var isSaberaMicRateLow: Bool {
        store.isMonitoring && store.selectedInputSource == .saberaMic && store.micChunksPerSecond < 35
    }

    private func modePill(text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - First-Time Visual Walkthrough Card (Auto-hides once any sound is enrolled)

    private var firstTimeGuideCard: some View {
        Button {
            showHowToUseSheet = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.15))
                        .frame(width: 38, height: 38)
                    Image(systemName: "hand.wave.fill")
                        .font(.subheadline)
                        .foregroundStyle(.blue)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("はじめての方へ · 10秒で体験")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("下の「サンプルで覚える」を押すだけで試せます")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Registered Sound Cards (Big, Tactile, Self-Explanatory)

    private var registeredSoundsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("お知らせする音")
                    .font(.title3.bold())
                Spacer()
                Text("\(store.registeredSlotCount) / \(store.slots.count) 登録済み")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            ForEach(Array(store.slots.enumerated()), id: \.element.id) { index, slot in
                soundCard(index: index, slot: slot)
            }
        }
    }

    private func soundCard(index: Int, slot: SoundSlot) -> some View {
        let score = store.liveScoresBySlotId[slot.id] ?? 0
        let isRecordingThis = store.recordingSlotId == slot.id
        let isAboveThreshold = slot.isRegistered && score >= store.config.similarityThreshold
        let accent = slot.iconKind.accentColor
        let defaultPreset: SimulatedSoundPreset = index == 0 ? .timerChime : .electronicBeep

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // Tappable icon tile to choose notification category
                Menu {
                    ForEach(SoundIconKind.allCases) { kind in
                        Button {
                            store.updateSlotIcon(slotId: slot.id, iconKind: kind)
                        } label: {
                            Label(kind.displayName, systemImage: kind.sfSymbolName)
                        }
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(slot.isRegistered ? accent.opacity(0.18) : Color.secondary.opacity(0.12))
                            .frame(width: 48, height: 48)
                            .overlay(
                                Image(systemName: slot.iconKind.sfSymbolName)
                                    .font(.title3.bold())
                                    .foregroundStyle(slot.isRegistered ? accent : .secondary)
                            )
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .padding(3)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .foregroundStyle(.secondary)
                            .offset(x: 3, y: 3)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    TextField("音の名前 (例: インターホン)", text: Binding(
                        get: { slot.label },
                        set: { store.updateSlotLabel(slotId: slot.id, label: $0) }
                    ))
                    .font(.headline)

                    HStack(spacing: 6) {
                        if slot.isRegistered {
                            Label("準備OK", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                        } else {
                            Text("まだ覚えていません")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if slot.isRegistered {
                    Menu {
                        Button {
                            store.previewNotification(slotId: slot.id)
                        } label: {
                            Label("この通知をグラスでプレビュー", systemImage: "sparkles")
                        }
                        Button {
                            store.startRecording(slotId: slot.id)
                        } label: {
                            Label("音を録音し直す（2秒）", systemImage: "mic.fill")
                        }
                        Button {
                            store.recordSimulatedPreset(defaultPreset, into: slot.id)
                        } label: {
                            Label("サンプル音で上書き登録", systemImage: "waveform.badge.plus")
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.clearSlot(slotId: slot.id)
                        } label: {
                            Label("この音を削除", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Recording progress bar OR live match response bar
            if isRecordingThis {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("録音中 — 今、音を鳴らしてください")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        Spacer()
                        Text(String(format: "%.0f%%", store.recordingProgress * 100))
                            .font(.caption.monospaced().bold())
                            .foregroundStyle(.red)
                    }
                    ProgressView(value: store.recordingProgress, total: 1.0)
                        .tint(.red)
                }
            } else if slot.isRegistered {
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(isAboveThreshold ? Color.green : accent.opacity(0.75))
                                .frame(width: max(6, geo.size.width * CGFloat(min(1, score))))
                                .animation(.easeOut(duration: 0.12), value: score)
                        }
                    }
                    .frame(height: 6)

                    Text(String(format: "%.0f%%", score * 100))
                        .font(.caption2.monospaced().bold())
                        .foregroundStyle(isAboveThreshold ? .green : .secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            // Primary action buttons tailored to whether the slot is enrolled or empty
            if slot.isRegistered {
                HStack(spacing: 8) {
                    Button {
                        playDemoSoundSmartly(defaultPreset)
                    } label: {
                        Label("鳴らして試す", systemImage: "speaker.wave.2.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .controlSize(.regular)
                    .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)

                    Button {
                        store.startRecording(slotId: slot.id)
                    } label: {
                        Label("録り直す", systemImage: "mic.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        store.startRecording(slotId: slot.id)
                    } label: {
                        Label("2秒で音を覚える", systemImage: "mic.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.regular)
                    .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)

                    Button {
                        store.recordSimulatedPreset(defaultPreset, into: slot.id)
                    } label: {
                        Label("サンプル登録", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(accent)
                    .controlSize(.regular)
                    .disabled(store.recordingSlotId != nil || store.isCalibratingNoise)
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(isAboveThreshold ? Color.green.opacity(0.7) : Color.primary.opacity(0.05), lineWidth: isAboveThreshold ? 1.5 : 1)
        )
    }

    /// Plays a demo sound via the right path automatically — zero technical picker needed for guests.
    private func playDemoSoundSmartly(_ preset: SimulatedSoundPreset) {
        if store.selectedInputSource == .simulator {
            store.playSimulatedSound(preset)
        } else {
            store.playSpeakerTestSound(preset)
        }
    }

    // MARK: - 3. Quick Demo Sound Pad & Ambient Noise Fit

    private var quickSoundLabSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("いろんな音で試す")
                    .font(.title3.bold())
                Spacer()
                Text(store.selectedInputSource == .simulator ? "アプリ内テスト" : "スピーカー再生")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(SimulatedSoundPreset.allCases) { preset in
                        Button {
                            playDemoSoundSmartly(preset)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: preset.suggestedIcon.sfSymbolName)
                                    .font(.subheadline)
                                    .foregroundStyle(preset.suggestedIcon.accentColor)
                                Text(preset.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()

                // Ambient room noise fit button
                Button {
                    store.startNoiseCalibration()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.subheadline.bold())
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(store.isCalibratingNoise ? "部屋の雑音を計測しています..." : "今の部屋の雑音に合わせる（2秒）")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("にぎやかな場所での誤通知をおさえます")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.isCalibratingNoise {
                            Text(String(format: "%.0f%%", store.noiseCalibrationProgress * 100))
                                .font(.caption.monospaced().bold())
                                .foregroundStyle(.blue)
                        } else if store.noiseProfile != nil {
                            Label("調整済み", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(store.isCalibratingNoise || store.recordingSlotId != nil)

                if store.isCalibratingNoise {
                    ProgressView(value: store.noiseCalibrationProgress, total: 1.0)
                        .tint(.blue)
                }
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    // MARK: - 4. Recent Notification History (Clean iOS Notification Timeline)

    private var recentNotificationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近の通知")
                    .font(.title3.bold())
                Spacer()
                Button("すべて消去") {
                    store.clearDetectionLogs()
                }
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(store.detectionLogs.prefix(6).enumerated()), id: \.element.id) { idx, event in
                    let accent = event.iconKind.accentColor
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(accent.opacity(0.16))
                                .frame(width: 36, height: 36)
                            Image(systemName: event.iconKind.sfSymbolName)
                                .font(.caption.bold())
                                .foregroundStyle(accent)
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
                                .background(accent.opacity(0.15), in: Capsule())
                                .foregroundStyle(accent)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if idx < min(5, store.detectionLogs.count - 1) {
                        Divider().padding(.leading, 62)
                    }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

// MARK: - Accent Color per Sound Category (UI-only extension to keep Models SwiftUI-free)

private extension SoundIconKind {
    var accentColor: Color {
        switch self {
        case .doorbell: return .green
        case .notification: return .blue
        case .timer: return .orange
        case .voiceCall: return .purple
        case .generic: return .teal
        }
    }
}

// MARK: - Subtle 5-Bar Live Audio Indicator

private struct LiveAudioBarsView: View {
    let level: Float

    private let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.75, 0.50]

    var body: some View {
        let norm = CGFloat(min(1.0, max(0.0, level / 0.14)))
        HStack(spacing: 3) {
            ForEach(0..<weights.count, id: \.self) { i in
                let barH = max(4, 4 + 14 * norm * weights[i])
                Capsule()
                    .fill(norm > 0.04 ? Color.green : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: barH)
                    .animation(.easeOut(duration: 0.10), value: norm)
            }
        }
    }
}

#Preview {
    let sabera = SaberaService()
    ContentView(sabera: sabera, store: AcousticHudStore(sabera: sabera))
}
