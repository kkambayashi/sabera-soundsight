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
            .navigationTitle(isDemoMode ? "SoundSight 体験" : "SoundSight")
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

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isDemoMode.toggle()
                    } label: {
                        Text(isDemoMode ? "通常" : "体験")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                (isDemoMode ? Color.green : Color.accentColor).opacity(0.16),
                                in: Capsule()
                            )
                            .foregroundStyle(isDemoMode ? .green : .accentColor)
                    }
                    .accessibilityLabel("体験デモモード切替")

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

                // 3. Glasses Display & Mic Source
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

                    Picker(selection: Binding(
                        get: { store.selectedInputSource },
                        set: { store.selectInputSource($0, restartIfMonitoring: true) }
                    )) {
                        ForEach(AudioInputSourceKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    } label: {
                        Label("使うマイク", systemImage: "mic")
                    }
                } header: {
                    Text("グラス・マイク")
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
                    title: "グラスを掛けて「聴き取り中」を確認",
                    detail: "SABERA と接続すると自動でグラスのマイクが有効になります。未接続でも iPhone 単体で試せます。"
                )
                guideRow(
                    stepBadge: "2",
                    color: .red,
                    title: "「2秒で音を覚える」または「サンプル登録」",
                    detail: "インターホンやタイマーなどを鳴らして登録します。すぐ試したいときは「サンプル登録」を押すだけで完了します。"
                )
                guideRow(
                    stepBadge: "3",
                    color: .green,
                    title: "音が鳴ると視界に通知がポップアップ",
                    detail: "登録した音が鳴ると、右目にアイコンと通知名が浮かび上がります。イヤホン装着中でも気づけます。"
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
                    symbol: "eye.slash",
                    color: .purple,
                    title: "集中したいときは「集中モード」",
                    detail: "設定から「通知のときだけ表示」をオンにすると、普段は完全に透明なメガネとして使えます。"
                )
                iconRow(
                    symbol: "waveform.path.ecg",
                    color: .blue,
                    title: "にぎやかな場所では「部屋の雑音に合わせる」",
                    detail: "エアコン音や話し声がある場所では、静かに2秒計測しておくと誤通知が減って安定します。"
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
