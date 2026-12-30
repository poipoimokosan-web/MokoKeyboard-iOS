import AVFoundation
import Combine
import Speech
import SwiftUI
import UIKit

/// 関門2の本体アプリ最小画面。
/// キーボード有効化手順と、App Group 経由の phys_footprint 計測ログ・拡張側の状態を表示する。
/// v0.6.0: 音声入力（オンデバイス音声認識）の許可ボタンと判定材料の表示（準備短縮・話し終わり自動オフ）。
/// v0.6.1: 定型文の登録・編集画面を追加（App Group でキーボードのツールバー「📝 定型文」と共有）。
struct ContentView: View {
    @State private var log: FootprintLog = FootprintLogStore.load()
    @State private var resolution: AppGroup.Resolution = AppGroup.resolve()
    @State private var appFootprintText: String = MemoryFormat.megabytes(MemoryProbe.current().primaryBytes)
    @State private var dictationSnapshot: DictationCapability.Snapshot? = nil
    @State private var permissionRequestInFlight: Bool = false
    @State private var quickPhrases: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                setupSection
                dictationSection
                quickPhraseSection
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
            Text("バージョン: \(versionLabel)")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("1. 「設定」アプリを開く\n2. 「一般」→「キーボード」→「キーボード」→「新しいキーボードを追加」\n3. 「MokoKeyboard」を選んで追加\n4. 「MokoKeyboard」をタップして「フルアクセスを許可」をオンにする\n5. メモアプリなどの入力欄で地球儀キーを押し、MokoKeyboard に切り替える")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("※ 4 のフルアクセスは、本体アプリと計測ログを共有する App Group を使うために必要です。\n※ このアプリとキーボードはネットワーク通信を一切行いません。入力内容の収集や外部への送信もありません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dictationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("音声入力（オンデバイス認識のみ）")
                .font(.headline)

            if let snapshot = dictationSnapshot {
                metricRow(title: "マイク許可状態", value: snapshot.microphoneStatusText)
                metricRow(title: "音声認識許可状態", value: snapshot.speechStatusText)
                metricRow(title: "ja-JP recognizer", value: snapshot.recognizerExists ? "作成可" : "作成不可")
                metricRow(title: "ja-JP recognizer 利用可能", value: snapshot.recognizerAvailable ? "YES" : "NO")
                metricRow(
                    title: "supportsOnDeviceRecognition",
                    value: snapshot.supportsOnDeviceRecognition ? "YES" : "NO"
                )
                if let reason = DictationCapability.blockingReason(for: snapshot) {
                    Text("現在の判定: 利用不可（\(reason)）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("現在の判定: 利用可能（オンデバイス認識のみ・サーバー送信なし）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("判定材料: \(DictationCapability.materialSummary(for: snapshot))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("判定材料を確認中…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if !log.dictationStatus.isEmpty {
                Text("キーボード側の最終状態: \(log.dictationStatus)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                requestDictationPermissions()
            } label: {
                Text("マイクと音声認識を許可する")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(permissionRequestInFlight)

            Text("※ キーボード拡張からは許可のダイアログを出せないため、この本体アプリで一度許可してください。\n※ 音声はオンデバイス音声認識（requiresOnDeviceRecognition = true）だけで処理し、サーバーへは送信しません。オンデバイス非対応の端末では音声入力は利用不可になります。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var quickPhraseSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("定型文（v0.6.1・キーボードのツールバー「📝 定型文」）")
                .font(.headline)
            Text("ここで登録・編集した定型文は、キーボード上部の「📝 定型文」からワンタップで入力できます。App Group 経由でキーボードと共有し、外部へは送信しません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(quickPhrases.indices), id: \.self) { index in
                HStack(spacing: 8) {
                    TextField("定型文 \(index + 1)", text: quickPhraseBinding(at: index))
                        .textFieldStyle(.roundedBorder)
                        .font(.body)
                    Button(role: .destructive) {
                        removeQuickPhrase(at: index)
                    } label: {
                        Text("削除")
                    }
                    .buttonStyle(.bordered)
                }
            }

            if quickPhrases.count < QuickPhraseStore.maxPhraseCount {
                Button {
                    addQuickPhrase()
                } label: {
                    Text("＋ 定型文を追加")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }

            Text("登録数: \(quickPhrases.count) / \(QuickPhraseStore.maxPhraseCount)（1件 \(QuickPhraseStore.maxPhraseLength) 文字まで・空欄は保存されません）")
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

    private var versionLabel: String {
        let label = Bundle.main.object(forInfoDictionaryKey: "MokoVersionLabel") as? String
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "\(label ?? "v0.6.1")（\(short ?? "0.6.1")）"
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
        dictationSnapshot = DictationCapability.snapshot()
        quickPhrases = QuickPhraseStore.load(resolution: resolution)
    }

    private func quickPhraseBinding(at index: Int) -> Binding<String> {
        Binding(
            get: {
                guard index < quickPhrases.count else { return "" }
                return quickPhrases[index]
            },
            set: { newValue in
                guard index < quickPhrases.count else { return }
                quickPhrases[index] = newValue
                QuickPhraseStore.save(quickPhrases, resolution: resolution)
            }
        )
    }

    private func addQuickPhrase() {
        guard quickPhrases.count < QuickPhraseStore.maxPhraseCount else { return }
        quickPhrases.append("")
    }

    private func removeQuickPhrase(at index: Int) {
        guard index < quickPhrases.count else { return }
        quickPhrases.remove(at: index)
        QuickPhraseStore.save(quickPhrases, resolution: resolution)
    }

    /// マイク → 音声認識の順に許可を求める（ダイアログは本体アプリでしか出せない）。
    private func requestDictationPermissions() {
        guard !permissionRequestInFlight else { return }
        permissionRequestInFlight = true
        requestMicrophonePermission { _ in
            SFSpeechRecognizer.requestAuthorization { _ in
                DispatchQueue.main.async {
                    permissionRequestInFlight = false
                    reload()
                }
            }
        }
    }

    private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }
}
