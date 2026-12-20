# SoundSight

[![Core Tests](https://github.com/kkambayashi/sabera-soundsight/actions/workflows/core-tests.yml/badge.svg)](https://github.com/kkambayashi/sabera-soundsight/actions/workflows/core-tests.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> **音を、目で見る。** — SABERA スマートグラス向け・完全オンデバイス音響通知 HUD

**SoundSight** は、**SABERA 1 DAY HACKATHON（2026-12-19）** で制作した iOS（Swift / SwiftUI / Accelerate）アプリです。  
玄関インターホン・スマホ通知音・キッチンタイマーなどの生活音を 2 秒録音しておくだけで、SABERA グラスのマイクで常時リアルタイム照合し、**目線を逸らさずに右目の 576×360 グリーン HUD へスマホ通知風にお知らせ**します。

クラウド LLM や文字起こし API は一切使わず、**すべて iPhone 内でオフライン完結**するため、低遅延かつプライバシーも安心です。

---

## 解決する課題

- **ノイズキャンセリング / イヤホン装着中**：作業や音楽に集中していてチャイムや呼びかけに気づけない
- **耳が聞こえない・聞こえにくい**：玄関チャイムや家電アラームなどの生活音を見逃しやすい
- **目を離せない作業中**：調理・PC 作業などでスマホや時計の画面を確認できない

SABERA の **右目単眼 HUD**・**耳元マイク**・**テンプルタップ** を組み合わせることで、普段は透明なメガネのまま、必要な音が鳴った瞬間だけ視界に通知が浮かび上がり、iPhone を取り出さずに確認できます。

---

## 主な機能

- **2 秒ワンショット音登録（最大 2 スロット・自動保存）**
  - 録音したクリップから無音部分を自動トリミングして特徴量を抽出・端末内保存。通知名とアイコン（インターホン / スマホ通知 / タイマー / 呼びかけ / 汎用波形）を自由に設定可能。
- **完全オンデバイス DSP パイプライン（Accelerate / vDSP）**
  - 16 kHz PCM16 音声を 16 ms ホップ（FFT 512 / 24 メルバンド対数エネルギー）でリアルタイム解析。
- **にぎやかな会場でも安定するノイズ対策**
  - 周囲ノイズ床キャリブレーション＆自動追従（`NoiseFloorTracker`）＋ 音の出だしだけ照合するオンセットゲート（`OnsetGate`）。
- **テンプル操作＆その場で誤検知学習**
  - **1 回タップ**：通知を確認して閉じる
  - **2 回タップ**：誤検知をその場で「除外パターン（負例）」として学習し、次回から抑制（登録音と酷似した音は誤学習防止ガードで保護）
- **IMU 動きノイズ対策**
  - 歩行や首振りによる衣擦れ・風切り音の間は自動で判定しきい値を引き上げ、誤通知を抑えつつ本物のチャイムは逃さない設計（BLE 帯域確認用に既定 OFF、設定から ON 可能）。
- **8 階調グレースケール HUD & 集中モード**
  - SABERA の 3-bit（8 階調）グレースケール画像プロトコルを活用し、角丸アイコンタイル・信頼度バー・フェードラインを描画。
  - **集中モード（通知のときだけ表示）**：待機中はキャンバスを完全クリアして視界 100% 透明に保ち、検知時だけ通知を表示。
- **3 系統の音声入力 & 仮想 HUD ライブミラー**
  - **SABERA マイク** / **iPhone 本体マイク**（Bluetooth イヤホン装着時でも本体マイク固定）/ **内蔵シミュレータ** を切り替え可能。実機未接続でも 576×360 の 8 階調仮想プレビューで一気通貫に動作確認可能。
- **初見でも迷わない「通常 / 体験」モード & 使い方ガイド**
  - ナビゲーションバー中央の **`[ 通常 | 体験 ]`** で、展示・初見向けのワンタップ体験画面と通常画面を切り替え可能。録音前でも「光らせてみる」でグラス通知を即プレビュー可能。

---

## 処理パイプライン

```text
AudioFrameSource (SABERA Mic / iPhone Built-in Mic / Simulated, 16kHz mono Float)
  -> RingBuffer<Float> (ロック保護・MainActor 非経由)
  -> FeatureExtractor (Accelerate / vDSP: Hann 窓 -> 512 FFT -> 24 メルバンド対数エネルギー)
  -> NoiseProfile + NoiseFloorTracker (ノイズ床補正 & 環境変化の自動追従)
  -> OnsetGate (SNR 上昇 / スペクトルフラックスによる発音区間の抽出)
  -> SoundMatcher (CosineWindowMatcher / オプションで DTWWindowMatcher)
  -> MotionGate (IMU による歩行・首振り時のしきい値引き上げ)
  -> DetectionStateMachine (連続ヒット・スロット別クールダウン・負例マージン)
  -> GlassesHUDRenderer (576x360 190B 制限対応テキスト + 8 階調 3-bit RLE ビットマップ)
     + VirtualGlassesPreview (iPhone 側ライブミラー)
```

---

## プロジェクト構成

```text
.
├── .github/workflows/core-tests.yml        # GitHub Actions CI（macOS コアテスト自動実行）
├── SaberaHackathonApp/
│   ├── SaberaHackathonApp.xcodeproj        # Xcode プロジェクト (SaberaIOS 1.2.1 via SPM)
│   └── SaberaHackathonApp/
│       ├── SaberaHackathonApp.swift        # エントリーポイント・SDK 初期化
│       ├── SaberaService.swift             # BLE 接続・Canvas・IMU・マイク・モック HUD
│       ├── VirtualGlassesPreview.swift     # 576x360 8 階調ライブミラー
│       ├── ContentView.swift               # ホーム画面・体験（Demo）モード・通知バナー
│       ├── Audio/                          # 音声入力 3 系統・RingBuffer・テスト音スピーカー再生
│       ├── DSP/                            # FeatureExtractor / NoiseProfile / NoiseFloorTracker / OnsetGate / MotionGate
│       ├── Matcher/                        # SoundMatcher / Cosine / DTW / NegativeExampleCapture
│       ├── State/                          # DetectionStateMachine
│       ├── HUD/                            # GlassesHUDRenderer (8 階調ピクトグラム & 通知レイアウト)
│       ├── UI/                             # AcousticHudStore / SettingsSheetView / DeveloperDiagnosticsView / HowToUseView
│       └── Models/                         # AcousticConfig / SoundSlot / DetectionEvent
├── Tests/AcousticCore/main.swift           # コア DSP・照合・状態遷移のユニットテスト (56 件)
├── scripts/run-core-tests.sh               # macOS 上でコアテストを実行するスクリプト
├── docs/
│   ├── DESIGN.md                           # 詳細設計書・パイプライン設計
│   └── SABERA_SDK_CHEATSHEET.md            # Sabera App SDK 1.2.1 Swift API まとめ
└── LICENSE                                 # MIT License
```

---

## セットアップ & 実行方法

### 動作要件
- **Xcode 16 以降**
- **iOS 18.2 以降**（`SaberaIOS` 1.2.1 の AccessorySetupKit 対応）
- SABERA スマートグラス（未接続でも Simulator / iPhone 単体で仮想 HUD モードが使えます）

### Xcode でビルド＆実行
1. プロジェクトを開く：
   ```bash
   open SaberaHackathonApp/SaberaHackathonApp.xcodeproj
   ```
2. `SaberaHackathonApp` ターゲットの **Signing & Capabilities** で自身の **Team** と **Bundle Identifier** を設定する。
3. iPhone 実機または iOS Simulator を選んで **Run（⌘R）**。
   - **公式アプリとペアリング済みの SABERA 実機を使う場合**：先に公式アプリの「設定 → 端末情報 → ペアリング解除」を行ってから、アプリ内の「接続」ボタンでペアリングしてください。

### コアテストの実行（macOS 単体・Xcode 不要）
DSP・ノイズ床・オンセットゲート・照合（Cosine / DTW）・負例学習ガード・IMU 動き判定・状態遷移を検証する 56 件のユニットテストを実行できます：

```bash
./scripts/run-core-tests.sh
```

### コマンドラインからのビルド確認
```bash
xcodebuild build \
  -project SaberaHackathonApp/SaberaHackathonApp.xcodeproj \
  -scheme SaberaHackathonApp \
  -destination "generic/platform=iOS Simulator" \
  CODE_SIGNING_ALLOWED=NO
```

---

## 関連ドキュメント

- [docs/DESIGN.md](docs/DESIGN.md) — 課題整理・機能一覧・パイプライン設計
- [docs/SABERA_SDK_CHEATSHEET.md](docs/SABERA_SDK_CHEATSHEET.md) — Sabera App SDK 1.2.1 の Swift API・BLE 190 バイト制限などの注意点

---

## ライセンス

[MIT License](LICENSE)
