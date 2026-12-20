import SwiftUI

/// Modal wrapper for the 3-step onboarding and temple-gesture guide.
struct HowToUseSheetView: View {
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

/// Shared insetGrouped guide content reused by both the modal sheet and the Settings navigation stack.
struct HowToUseListContent: View {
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
