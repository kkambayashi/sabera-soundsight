import SwiftUI

enum DetectionSensitivityPreset: String, CaseIterable, Identifiable {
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

/// Consumer-friendly settings sheet with sensitivity presets, false-alarm toggles,
/// glasses display options, and links to the How-to-Use guide and Developer Diagnostics.
struct SettingsSheetView: View {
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
