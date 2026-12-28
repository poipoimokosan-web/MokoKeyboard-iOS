import Combine
import SwiftUI
import UIKit

/// 関門2の本体アプリ最小画面。
/// キーボード有効化手順と、App Group 経由の phys_footprint 計測ログ・拡張側の状態を表示する。
struct ContentView: View {
    @State private var log: FootprintLog = FootprintLogStore.load()
    @State private var resolution: AppGroup.Resolution = AppGroup.resolve()
    @State private var appFootprintText: String = MemoryFormat.megabytes(MemoryProbe.current().primaryBytes)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                setupSection
                memorySection
                groupSection
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            reload()
        }
    }

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("キーボードの有効化手順")
                .font(.headline)
            Text("1. 「設定」アプリを開く\n2. 「一般」→「キーボード」→「キーボード」→「新しいキーボードを追加」\n3. 「MokoKeyboard」を選んで追加\n4. 「MokoKeyboard」をタップして「フルアクセスを許可」をオンにする\n5. メモアプリなどの入力欄で地球儀キーを押し、MokoKeyboard に切り替える")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("※ 4 のフルアクセスは、本体アプリと計測ログを共有する App Group を使うために必要です。\n※ このアプリとキーボードはネットワーク通信を一切行いません。入力内容の収集や外部への送信もありません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("メモリ計測（phys_footprint）")
                .font(.headline)

            if log.hasData {
                metricRow(title: "拡張 起動時（辞書読込後）", value: MemoryFormat.megabytes(log.launchBytes))
                metricRow(title: "拡張 現在", value: MemoryFormat.megabytes(log.latestBytes))
                metricRow(title: "拡張 ピーク", value: MemoryFormat.megabytes(log.peakBytes))
                metricRow(title: "最終更新", value: MemoryFormat.dateTime(log.updatedAt))
                metricRow(title: "記録回数 / 起動回数", value: "\(log.sampleCount) / \(log.sessionCount)")
                if !log.source.isEmpty {
                    metricRow(title: "計測元", value: log.source)
                }
                if !log.mozcStatus.isEmpty {
                    metricRow(title: "拡張側 Mozc", value: log.mozcStatus)
                }
            } else {
                Text("まだ拡張側の計測ログがありません。キーボードを有効化して一度開くとここに表示されます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            metricRow(title: "本体アプリ 現在", value: appFootprintText)

            HStack(spacing: 12) {
                Button {
                    reload()
                } label: {
                    Text("ログ更新")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button(role: .destructive) {
                    FootprintLogStore.reset()
                    reload()
                } label: {
                    Text("ログリセット")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
    }

    private var groupSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("App Group")
                .font(.headline)
            Text("本体側 使用中: \(resolution.identifier)")
                .font(.subheadline.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
            Text("本体側 Entitlements: \(entitlementsText(resolution))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if log.extensionGroupIdentifier.isEmpty {
                Text("拡張側の App Group 情報はまだありません（キーボードを一度開くと記録されます）。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("拡張側 使用中: \(log.extensionGroupIdentifier)")
                    .font(.subheadline.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                Text("拡張側 Entitlements: \(extensionEntitlementsText)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("拡張側 書込: \(extensionWriteText)")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("本体 ↔ 拡張 の App Group: \(groupMatchText)")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func entitlementsText(_ value: AppGroup.Resolution) -> String {
        if value.isFromEntitlement {
            return value.entitledGroups.joined(separator: ", ")
        }
        return "未検出（設定値を使用）"
    }

    private var extensionEntitlementsText: String {
        if log.extensionEntitledGroups.isEmpty {
            return "未検出"
        }
        return log.extensionEntitledGroups.joined(separator: ", ")
    }

    private var extensionWriteText: String {
        guard let ok = log.extensionWriteOK else { return "—" }
        return ok ? "OK（読み戻し確認済み）" : "NG"
    }

    private var groupMatchText: String {
        resolution.identifier == log.extensionGroupIdentifier ? "一致" : "不一致"
    }

    private func metricRow(title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reload() {
        log = FootprintLogStore.load()
        resolution = AppGroup.resolve()
        appFootprintText = MemoryFormat.megabytes(MemoryProbe.current().primaryBytes)
    }
}
