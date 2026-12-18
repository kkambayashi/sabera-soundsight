# SABERA Swift SDK チートシート（AI駆動開発用リファレンス）

> 対象: **Sabera App SDK 1.2.1** (`SaberaIOS` product / iOS 18.2+ / `arm64`)
> 公式ドキュメント原本: `vendor/sabera-sdk/docs/`
> 実ヘッダ確認済み: `SaberaAppSDK.h` / `SaberaIOSBridge.swiftinterface`

---

## 1. ハードウェア仕様（前提条件）

| 項目 | 仕様 |
|---|---|
| ディスプレイ | 右眼単眼・**グリーン単色**（パネル 640×480 / 自由配置キャンバス **576×360 px**） |
| 通信 | BLE 5.3（単体 Wi-Fi / セルラーなし） |
| マイク | 2基（SDK が Opus デコード＋3倍増幅済みの **16kHz モノラル PCM16 LE** で配信、1チャンク 640B = 20ms） |
| タッチセンサー | 1基（`singleTap` / `doubleTap` / `hold`）※バックグラウンドでも受信可能 |
| センサー | 6軸 IMU（加速度・角速度・補正済み Pitch / Yaw）、環境光、装着検出 |
| 無いもの | **カメラなし・スピーカーなし・磁力計（地磁気コンパス）なし** |

---

## 2. iOS 必須セットアップ（スターターに組み込み済み）

- **SPM Product**: `SaberaIOS`（`SaberaAppSDK` + `SaberaIOSBridge` + `OggOpus`）
- **Import**: `import SaberaAppSDK` / `import SaberaIOSBridge`
- **Build Settings**: `IPHONEOS_DEPLOYMENT_TARGET = 18.2`, `ARCHS = arm64`, `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64`
- **Info.plist 必須キー**:
  - `NSBluetoothAlwaysUsageDescription`
  - `NSAccessorySetupBluetoothServices`: `["00005536-0000-1000-8000-00805F9B34FB"]`
  - `NSAccessorySetupKitSupports`: `["Bluetooth"]`
  - `UIBackgroundModes`: `["bluetooth-central"]`
- **アプリライフサイクル必須呼び出し**:
  - 起動時: `GlassesSDK.shared.setDevicePersistence(...)` → `SaberaIOS.initialize(productImage:)`
  - アクティブ復帰時 (`scenePhase == .active`): `SaberaIOS.onAppActivated()`

---

## 3. 主要 Swift API クイックリファレンス

### 接続管理 (`GlassManager`)
```swift
let manager = GlassManager.companion.shared
// 購読: manager.connectedDevice (StateFlow<GlassClient?>)
// 選択ダイアログ: manager.showAutomaticSelectionDialog(context: IOSPlatformContext()) { client, error in ... }
// 切断: manager.disconnect(glassClient: client) { error in ... }
// CommandManager 取得: let cmd = client.createCommandManager()
```

### 自由配置キャンバス (`0x1B`, 576×360 px, 左上原点)
```swift
// 全置換（画面も自動でキャンバスに切り替わる）
let elem = CommandManagerCanvasElement(id: 0, x: 16, y: 16, width: 544, height: 60, text: "見出し")
cmd.sendCanvas(elements: [elem])

// 部分更新（他の要素を残したまま指定 id だけ差し替え・高速＆チラつきなし）
// text を "" にするとその id の要素だけ消去
cmd.sendCanvasElements(elements: [updatedElem])

// 全消去（キャンバス画面は開いたまま）/ 閉じてホームへ戻る
cmd.clearCanvas()
cmd.closeCanvas()
```

### 画像・アニメーション（キャンバス上）
```swift
// 画像配置（id: 0..7, x+width <= 576, y+height <= 360, grayscale: 1画素1バイト 0..255 行優先）
// 3bit量子化・RLE圧縮・チャンク分割は SDK が自動実行
cmd.sendCanvasImage(id: 0, x: 16, y: 80, width: 128, height: 128, grayscale: kotlinByteArray)
cmd.removeCanvasImage(id: 0)

// 動画アニメーション（静止画とバッファ共有のため同時使用不可、テキストは重ねられる）
cmd.startCanvasAnimation(x: 224, y: 132, width: 128, height: 96, intervalMs: 100)
cmd.sendCanvasAnimationFrame(width: 128, height: 96, grayscale: frameBytes)
cmd.stopCanvasAnimation()
```

### その他の標準ページ（「開いてから送る」原則）
```swift
cmd.enterEmptyScreenPage()
cmd.sendEmptyScreenContent(content: "200バイト超もSDKが自動分割")

cmd.enterTeleprompterPage()
cmd.sendTeleprompterContent(content: "原稿テキスト")

cmd.enterHomePage() // 画面を閉じてホームへ戻る
```

### 6軸 IMU（6DoF）
```swift
// 購読: cmd.imuData (SharedFlow<CommandManagerImuData>)
cmd.startImuData()
cmd.stopImuData()
```
- `imu.pitchDegrees: Float` — 取付補正済みピッチ角（度）。**上向きが負、下向きが正**
- `imu.yawDegrees: Float` — ヨー角（度）。**磁力計なし（相対角）なので基準角からの差分を使う**
- `imu.accelXMilliG / accelYMilliG / accelZMilliG: Int32` — 加速度（mg）
- `imu.gyroXDps / gyroYDps / gyroZDps: Float` — 角速度（deg/s）
- `imu.timestampMs: Int64` — 経過時間（ms）。**時間間隔計算は受信時刻ではなく `timestampMs` を使う**

### マイク音声（16kHz PCM16 LE モノラル）
```swift
// 購読: cmd.micAudio (SharedFlow<KotlinByteArray>)
cmd.startMicStreaming()
cmd.stopMicStreaming()
```
- 1チャンク = 640バイト（20ms）。iOS `SFSpeechAudioBufferRecognitionRequest` には `AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)` でそのまま渡せる。

### タッチジェスチャー＆システム状態
```swift
// cmd.gestureEvents (SharedFlow<GestureType>): .singleTap / .doubleTap / .hold
// cmd.batteryLevel (StateFlow<KotlinInt?>): 0..100
// cmd.charging (StateFlow<KotlinBoolean?>)
// cmd.connected (StateFlow<KotlinBoolean>)
```

---

## 4. 絶対に踏んではいけない落とし穴（重要制約）

1. **キャンバステキストの 190 バイト制限**
   - `sendCanvas` / `sendCanvasElements` は **1 パケット合計 190 バイトまで**（UTF-8 日本語は 1 文字 3 バイト → 1回の送信で日本語約 45〜50 文字が上限）。
   - **対策**: 複数要素で超える場合は `sendCanvas([elem0])` の後に `sendCanvasElements([elem1])` と **1要素ずつ送る**。文章は短く設計する。
2. **部分更新の活用（高頻度更新のコツ）**
   - 毎フレーム `sendCanvas` で全消し＆再描画するとチラつき＆BLE帯域圧迫の原因になる。
   - **対策**: 固定ヘッダ（id=0）や固定フッタ（id=3）は残し、変化する要素（例: 矢印 id=1 やタイマー id=2）だけを **`sendCanvasElements`** で更新し、送信頻度は **3〜5 Hz（200〜300ms 間隔）にスロットリング**する。
3. **IMU の向きと再接続**
   - `pitchDegrees` は **上向きが負、下向きが正**。
   - 磁力計がないため `yawDegrees` は時間とともにドリフトする → タスク開始時に現在値を「正面 0°」として都度リセットする設計にする。
   - BLE が切れるとグラス側で IMU 送信が止まるため、再接続時は `startImuData()` を呼び直す。
4. **公式アプリとのペアリング競合**
   - 貸与実機が公式アプリとペアリング済みの場合は、先に公式アプリの「設定 → 端末情報 → ペアリング解除」が必要。
5. **Kotlin Flow の購読キャンセル**
   - `SdkFlowObserver` 経由で購読し、切断・画面離脱時に必ず `cancel()` する。
