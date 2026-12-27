import Combine
import SwiftUI
import UIKit

/// 関門1の本体アプリ最小画面。
/// キーボード有効化手順と、App Group 経由の phys_footprint 計測ログを表示する。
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
            Text("1. 「設定」アプリを開く\n2. 「一般」→「キーボード」→「キーボード」→「新しいキーボードを追加」\n3. 「MokoKeyboard」を選んで追加\n4. メモアプリなどの入力欄で地球儀キーを押し、MokoKeyboard に切り替える")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("※ 関門1ではフルアクセスは不要です（オフのまま使います）。")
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
                metricRow(title: "拡張 起動時", value: MemoryFormat.megabytes(log.launchBytes))
                metricRow(title: "拡張 現在", value: MemoryFormat.megabytes(log.latestBytes))
                metricRow(title: "拡張 ピーク", value: MemoryFormat.megabytes(log.peakBytes))
                metricRow(title: "最終更新", value: MemoryFormat.dateTime(log.updatedAt))
                metricRow(title: "記録回数 / 起動回数", value: "\(log.sampleCount) / \(log.sessionCount)")
                if !log.source.isEmpty {
                    metricRow(title: "計測元", value: log.source)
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
            Text("使用中: \(resolution.identifier)")
                .font(.subheadline.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
            Text("署名の Entitlements: \(entitlementsText)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var entitlementsText: String {
        if resolution.isFromEntitlement {
            return resolution.entitledGroups.joined(separator: ", ")
        }
        return "未検出（設定値を使用）"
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
