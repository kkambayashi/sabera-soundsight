import SwiftUI

struct ContentView: View {
    @State private var sabera = SaberaService()
    @State private var inputText = "Hello SABERA! 鯖江ハッカソン"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    connectionCard
                    VirtualGlassesPreview(
                        displayMode: sabera.displayMode,
                        isConnected: sabera.isConnected
                    )
                    displayActionsCard
                    sensorsAndGesturesCard
                    eventLogCard
                }
                .padding()
            }
            .navigationTitle("SABERA Hackathon")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var connectionCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sabera.isConnected ? Color.green : Color.orange)
                        .frame(width: 10, height: 10)
                    Text(sabera.isConnected ? (sabera.deviceName ?? "SABERA Connected") : "未接続（モックHUDモード）")
                        .font(.headline)
                }
                if let battery = sabera.batteryLevel {
                    Text("Battery: \(battery)%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("実機がなくても下のHUDプレビューで動作確認できます")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if sabera.isConnected {
                Button("切断", role: .destructive) {
                    sabera.disconnect()
                }
                .buttonStyle(.bordered)
            } else {
                Button("接続") {
                    sabera.connect()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var displayActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("表示テスト")
                .font(.headline)

            TextField("グラスに送るテキスト", text: $inputText)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("テキスト送信") {
                    sabera.showText(inputText)
                }
                .buttonStyle(.borderedProminent)

                Button("キャンバス") {
                    sabera.showCanvas([
                        VirtualCanvasItem(id: 0, x: 20, y: 16, width: 320, height: 48, text: "SABERA HUD DEMO"),
                        VirtualCanvasItem(id: 1, x: 20, y: 96, width: 520, height: 100, text: inputText),
                        VirtualCanvasItem(id: 2, x: 20, y: 280, width: 260, height: 48, text: "TAP: 次へ"),
                        VirtualCanvasItem(id: 3, x: 340, y: 280, width: 210, height: 48, text: "HOLD: 終了")
                    ])
                }
                .buttonStyle(.bordered)

                Button("ホーム") {
                    sabera.returnHome()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var sensorsAndGesturesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("センサー・ジェスチャー")
                .font(.headline)

            HStack {
                Button(sabera.isImuStreaming ? "IMU 停止" : "IMU 開始") {
                    sabera.toggleImu()
                }
                .buttonStyle(.bordered)

                Text(String(format: "Pitch: %.1f° / Yaw: %.1f°", sabera.latestPitch, sabera.latestYaw))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button(sabera.isMicStreaming ? "マイク停止" : "マイク開始") {
                    sabera.toggleMic()
                }
                .buttonStyle(.bordered)

                ProgressView(value: Double(sabera.micLevel), total: 1.0)
                    .tint(.green)
            }

            Divider()

            HStack {
                Text("直近ジェスチャー: \(sabera.lastGesture)")
                    .font(.caption.monospaced())
                Spacer()
            }

            if !sabera.isConnected {
                HStack {
                    Button("擬似 Tap") { sabera.simulateGesture("SINGLE_TAP") }
                    Button("擬似 Double") { sabera.simulateGesture("DOUBLE_TAP") }
                    Button("擬似 Hold") { sabera.simulateGesture("HOLD") }
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var eventLogCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("イベントログ")
                .font(.headline)
            ForEach(sabera.logs.prefix(8)) { entry in
                HStack(alignment: .top, spacing: 8) {
                    Text(entry.timestamp, style: .time)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Text(entry.message)
                        .font(.caption.monospaced())
                    Spacer()
                }
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    ContentView()
}
