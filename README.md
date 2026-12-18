# SABERA 1 DAY HACKATHON — iOS Starter Project

2026年12月19日（土）開催の **SABERA 1 DAY HACKATHON** 向け iOS（Swift / SwiftUI）スタータープロジェクトです。

## フォルダ構成

```text
sabera-hackathon/
├── SaberaHackathonApp/          # Xcode プロジェクト（SwiftUI + SaberaIOS 1.2.1 組み込み済み）
│   ├── SaberaHackathonApp.xcodeproj
│   └── SaberaHackathonApp/      # ここに .swift ファイルを追加するだけで自動コンパイルされます
│       ├── SaberaHackathonApp.swift       # SDK 初期化 & onAppActivated
│       ├── SaberaService.swift            # 接続・表示・IMU・マイク・ジェスチャー・モックHUDラッパー
│       ├── VirtualGlassesPreview.swift    # 右目576×360グリーン単色HUDの仮想プレビュー＆発表用ミラー
│       ├── ContentView.swift              # テスト用コックピットUI
│       ├── SdkFlowObserver.swift          # Kotlin Flow -> Swift 購読ヘルパー
│       ├── UserDefaultsDevicePersistence.swift
│       └── Info.plist                     # AccessorySetupKit & BLE バックグラウンド権限設定済み
├── vendor/sabera-sdk/           # 公式 jig-SABERA/sabera-sdk（ドキュメント・サンプル・Package.swift）
├── .spm-cache/                  # 解決済み XCFramework キャッシュ（オフラインでも安心）
└── README.md
```

## 初回だけ必要な設定（Xcode で開く前〜直後）

1. **`xcode-select` の向き先を Xcode.app に切り替える**（ターミナルからビルドする場合に推奨）
   ```bash
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   ```
2. **Xcode でプロジェクトを開く**
   ```bash
   open SaberaHackathonApp/SaberaHackathonApp.xcodeproj
   ```
3. **Signing & Capabilities の設定（iPhone 実機ビルド用）**
   - 左ペインで `SaberaHackathonApp` プロジェクト → `SaberaHackathonApp` ターゲット → **Signing & Capabilities** タブを開く
   - **Team** にご自身の Apple ID / Developer Team を選択
   - **Bundle Identifier**（現在 `com.hackathon.sabera.app`）をユニークなものに変更（例: `com.<yourname>.sabera.hackathon`）
4. **iPhone（iOS 18.2 以降）または Simulator で Run（⌘R）**
   - 実機がない状態でも、画面内の **VIRTUAL SABERA HUD（576×360 グリーン表示）** と **擬似ジェスチャーボタン** でそのまま動作確認できます。
   - 当日 SABERA 実機を受け取ったら、画面右上の **「接続」** ボタンから AccessorySetupKit ダイアログで接続できます。

## 公式ドキュメント（ローカル参照先）

- Getting Started: `vendor/sabera-sdk/docs/getting-started.md`
- ページごとの使い方: `vendor/sabera-sdk/docs/pages/`
  - 自由配置キャンバス: `vendor/sabera-sdk/docs/pages/canvas.md`
  - 画像表示（最大 196×196）: `vendor/sabera-sdk/docs/pages/image.md`
  - テレプロンプター: `vendor/sabera-sdk/docs/pages/teleprompter.md`
  - AIチャット: `vendor/sabera-sdk/docs/pages/ai-chat.md`
- API リファレンス: `vendor/sabera-sdk/docs/api/`
- 公式アプリとの接続切り替え: `vendor/sabera-sdk/docs/guides/connection-handoff.md`

## 当日の注意点（重要）

- **公式アプリとすでにペアリング済みの場合**: 公式アプリの「設定 → 端末情報 → ペアリングを解除する」を行ってから接続してください。
- **対応 iOS バージョン**: `SaberaIOS`（AccessorySetupKit + Opus マイクデコーダ込み）は **iOS 18.2 以降** が必要です。iPhone の iOS バージョンを事前に確認しておきましょう。
- **開発時のファイル追加**: このプロジェクトは Xcode 16+ の `PBXFileSystemSynchronizedRootGroup` を使用しているため、`SaberaHackathonApp/SaberaHackathonApp/` 配下に `.swift` ファイルを追加するだけで `.xcodeproj` を編集せずに自動ビルドされます。
