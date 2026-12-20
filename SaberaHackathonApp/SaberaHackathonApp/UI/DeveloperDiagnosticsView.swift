import SwiftUI

/// Developer and venue-tuning diagnostics screen housing Stage 0/1/2 telemetry,
/// the 24-band spectrum meter, fine-grained DSP sliders, and SDK/BLE logs.
struct DeveloperDiagnosticsView: View {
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
struct BandEnergySpectrumView: View {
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
