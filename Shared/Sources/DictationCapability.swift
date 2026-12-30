import AVFoundation
import Foundation
import Speech

/// v0.6.0: 音声入力（オンデバイス音声認識）の前提チェック。
/// v0.6.1: 音声入力の判定は v0.6.0 から変更なし（ツールバー追加のみ）。
/// 本体アプリとキーボード拡張の両方で同じ判定を表示するために共有する。
///
/// - 通信・サーバー送信は一切しない。オンデバイス認識（supportsOnDeviceRecognition）が
///   使えない場合はサーバーへフォールバックせず失敗させる。
/// - v0.5.0-exp2 の切り分けは維持: 拡張側（.appex）では音声認識・マイクの許可が
///   .notDetermined / .undetermined と読めるケースがあるため、許可状態だけでは「利用不可」と
///   決めつけず実際に試行させる。止めるのは recognizer が作れない場合とオンデバイス認識に非対応の場合だけ。
enum DictationCapability {
    static let localeIdentifier = "ja-JP"

    struct Snapshot {
        /// SFSpeechRecognizer(locale: ja-JP) を作れるか
        let recognizerExists: Bool
        /// 認識器がいま利用可能か（isAvailable）
        let recognizerAvailable: Bool
        /// supportsOnDeviceRecognition（オンデバイス認識に対応しているか）
        let supportsOnDeviceRecognition: Bool
        /// SFSpeechRecognizer.authorizationStatus()
        let speechAuthorization: SFSpeechRecognizerAuthorizationStatus
        /// マイクの許可状態（recordPermission == .granted）
        let microphoneGranted: Bool
        let microphoneStatusText: String
        let speechStatusText: String
    }

    static func speechStatusText(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "許可済み"
        case .denied: return "拒否"
        case .restricted: return "制限"
        case .notDetermined: return "未許可"
        @unknown default: return "不明"
        }
    }

    static func microphoneStatus() -> AVAudioSession.RecordPermission {
        return AVAudioSession.sharedInstance().recordPermission
    }

    static func microphoneStatusText(_ permission: AVAudioSession.RecordPermission) -> String {
        switch permission {
        case .granted: return "許可済み"
        case .denied: return "拒否"
        case .undetermined: return "未許可"
        @unknown default: return "不明"
        }
    }

    /// 判定材料（recognizer 作成可否・supportsOnDeviceRecognition・許可状態）をまとめて取得する。
    static func snapshot() -> Snapshot {
        let status = SFSpeechRecognizer.authorizationStatus()
        let mic = microphoneStatus()
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
        return Snapshot(
            recognizerExists: recognizer != nil,
            recognizerAvailable: recognizer?.isAvailable ?? false,
            supportsOnDeviceRecognition: recognizer?.supportsOnDeviceRecognition ?? false,
            speechAuthorization: status,
            microphoneGranted: mic == .granted,
            microphoneStatusText: microphoneStatusText(mic),
            speechStatusText: speechStatusText(status)
        )
    }

    /// キーボード側で音声入力を始められるか。始められない場合は短い理由を返す。
    /// オンデバイス非対応（supportsOnDeviceRecognition == false）は必ず失敗させる。
    /// v0.6.0: .appex 側の未許可（notDetermined / undetermined）だけではブロックしない。
    static func blockingReason(for snapshot: Snapshot) -> String? {
        guard snapshot.recognizerExists else { return "ja-JPの音声認識が利用できません" }
        guard snapshot.supportsOnDeviceRecognition else { return "オンデバイス認識に非対応" }
        return nil
    }

    /// 判定材料の 1 行要約（キーボードの小さな案内・本体アプリの状態表示用）。
    static func materialSummary(for snapshot: Snapshot) -> String {
        let jp = snapshot.recognizerExists ? "ja-JP認識可" : "ja-JP認識不可"
        let onDevice = snapshot.supportsOnDeviceRecognition ? "オンデバイス対応" : "オンデバイス非対応"
        let speech = "音声認識\(snapshot.speechStatusText)"
        let mic = "マイク\(snapshot.microphoneStatusText)"
        return "\(jp)・\(onDevice)・\(speech)・\(mic)"
    }

    /// キーボード上部に出す 2 行の案内（待機時）。
    static func compactGuide(for snapshot: Snapshot) -> String {
        if let reason = blockingReason(for: snapshot) {
            return "音声: 利用不可（\(reason)）\n" + materialSummary(for: snapshot)
        }
        return "音声: 待機（オンデバイス対応）\n" + materialSummary(for: snapshot)
    }
}
