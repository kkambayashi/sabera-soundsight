# SABERA 1 DAY HACKATHON — AI エージェント共通ルール

このリポジトリは **SABERA 1 DAY HACKATHON（2026-12-19）** 向けの iOS（Swift / SwiftUI）開発プロジェクトです。
Claude・Gemini のどちらで作業する場合も、まず以下の 2 ファイルを必ず参照してください。

- **SDK の正確な Swift API・制約**: `docs/SABERA_SDK_CHEATSHEET.md`
- **アプリ設計・HUD レイアウト**: `docs/DESIGN.md`
- **公式 SDK ドキュメント原本**: `vendor/sabera-sdk/docs/`（ローカルに展開済みの場合）

---

## プロジェクト構造

- `SaberaHackathonApp/SaberaHackathonApp.xcodeproj`: Xcode プロジェクト（SPM として `https://github.com/jig-SABERA/sabera-sdk` の `SaberaIOS` 1.2.1 をリンク）
- `SaberaHackathonApp/SaberaHackathonApp/`: SwiftUI ソース群
  - **重要**: Xcode 16+ の `PBXFileSystemSynchronizedRootGroup` を使用しているため、このフォルダ配下に `.swift` ファイルを追加・削除するだけで自動コンパイルされます。`project.pbxproj` は基本的に編集しないでください。
  - `SaberaHackathonApp.swift`: エントリーポイント（`SaberaIOS.initialize` / `onAppActivated` 実装済み）
  - `SaberaService.swift`: BLE 接続・表示・IMU・マイク・ジェスチャー・モック HUD のラッパー
  - `VirtualGlassesPreview.swift`: 576×360 右目 8 階調グリーン HUD のプレビュー＆発表用ミラー
  - `SdkFlowObserver.swift`: Kotlin Flow → Swift 購読ヘルパー
  - `ContentView.swift`: iPhone 側のホーム画面・体験（Demo）モード・ライブ通知バナー
  - `Audio/`: 音声入力 3 系統（SABERA マイク / iPhone マイク / テスト音）と RingBuffer
  - `DSP/`: 特徴量抽出（24 バンド log エネルギー、Accelerate / vDSP）、ノイズ床補正・自動追従、オンセットゲート、IMU 動き判定
  - `Matcher/`: `SoundMatcher` protocol と Cosine / DTW 照合・負例キャプチャ
  - `State/`: 検知の状態遷移（`DetectionStateMachine`）
  - `HUD/`: グラスへの描画（`GlassesHUDRenderer`、8 階調 3-bit RLE ビットマップ対応）
  - `UI/`: `AcousticHudStore`、`SettingsSheetView`、`DeveloperDiagnosticsView`、`HowToUseView`
  - `Models/`: 共有の型と設定値（`AcousticConfig` / `SoundSlot` / `DetectionEvent`）
- `Tests/AcousticCore/main.swift` & `scripts/run-core-tests.sh`: macOS 単体で動くコア DSP・照合・状態遷移ユニットテスト（56 件）

---

## ビルド＆検証コマンド

```bash
# macOS 単体コアユニットテスト（DSP / Matcher / State / MotionGate）
./scripts/run-core-tests.sh

# iOS 実機向けコンパイル確認（署名スキップ）
xcodebuild build \
  -project SaberaHackathonApp/SaberaHackathonApp.xcodeproj \
  -scheme SaberaHackathonApp \
  -destination generic/platform=iOS \
  -clonedSourcePackagesDirPath .spm-cache \
  -derivedDataPath .derived-data \
  CODE_SIGNING_ALLOWED=NO

# iOS Simulator（arm64）向けコンパイル確認
xcodebuild build \
  -project SaberaHackathonApp/SaberaHackathonApp.xcodeproj \
  -scheme SaberaHackathonApp \
  -destination "generic/platform=iOS Simulator" \
  -clonedSourcePackagesDirPath .spm-cache \
  -derivedDataPath .derived-data \
  CODE_SIGNING_ALLOWED=NO
```

※ `xcode-select` が `CommandLineTools` を向いている場合は `/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild` を使用してください。

---

## 実装時の厳守事項

1. **実ヘッダに存在する API のみ使う**: 推測でメソッド名を書かず、`docs/SABERA_SDK_CHEATSHEET.md` または公式 SDK ドキュメントを確認すること。
2. **キャンバスの 190 バイト制限**: `sendCanvas` は 1 パケット合計 190 バイトまで（日本語約 45〜50 文字）。超える場合は `sendCanvasElements` で 1 要素ずつ送る。高頻度更新は変更 ID のみ 200〜300ms 間隔で部分更新する。
3. **IMU の符号と再接続**: `pitchDegrees` は上向きが負・下向きが正。磁力計がないため `yawDegrees` は基準角からの相対差分を使う。再接続時は `startImuData()` を呼び直す。
4. **モック HUD との両立**: `SaberaService` を通じて実機未接続時でも仮想 HUD プレビューが同じように動く状態を維持すること（プレゼン時のミラー投影にも使用するため）。
5. **変更のたびに小さくビルド確認**: 機能追加ごとに `xcodebuild` でコンパイルエラーがないことを確認し、こまめに Git コミットする。
6. **スレッドをまたぐ状態はロックを通す**: `DetectionStateMachine` は DSP ループ・MainActor・`dspQueue` から同時に呼ばれるため、内部のロックで守っている。状態や設定を追加するときも必ずロックの内側で読み書きし、ロックを外したり迂回したりしない。
7. **マイク音声はメインスレッドを経由させない**: SABERA マイクは `SdkFlowObserver(deliverOnMain: false)` で SDK のスレッドのまま受け取り、そのまま RingBuffer に書き込む。メインスレッドが重いと SDK 側のストリームが詰まるため、音声処理を `Task { @MainActor }` に載せない（UI 表示用の値だけを間引いて MainActor に渡す）。
8. **iPhone マイクは本体のマイクに固定する**: 対象ユーザーは Bluetooth イヤホンをしていることが多い。`.allowBluetoothHFP` を許可するとイヤホンのマイクで録音され、イヤホンの音も通話用の音質に落ちるため使わない。
9. **使わない `.swift` を置いたままにしない**: アプリのフォルダ配下の `.swift` はすべて自動でビルドに入る。git 管理外のファイルでも手元のビルドだけに入ってしまうので、不要になったファイルは削除する。
