import Foundation

/// v0.6.1: 定型文（本体アプリで登録・編集し、キーボードのツールバー「📝 定型文」からワンタップ入力する）。
/// App Group の UserDefaults に JSON（文字列の配列）で保存し、外部へは送信しない。
/// 初期サンプルは一般的な挨拶だけで、個人情報は一切含めない。
enum QuickPhraseStore {
    static let defaultsKey = "quickPhrases.v1"
    static let maxPhraseCount = 30
    static let maxPhraseLength = 200

    /// 初回（まだ 1 度も保存していない）ときだけ見せるサンプル。個人情報ゼロ。
    static let samplePhrases: [String] = [
        "お疲れさまです。",
        "ありがとうございます！",
        "確認しました。"
    ]

    /// 保存済みの定型文を返す。未保存ならサンプルを返す（このときは保存しない）。
    static func load(resolution: AppGroup.Resolution = AppGroup.resolve()) -> [String] {
        guard let defaults = UserDefaults(suiteName: resolution.identifier) else {
            return samplePhrases
        }
        guard let raw = defaults.object(forKey: defaultsKey) else {
            return samplePhrases
        }
        if let data = raw as? Data,
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            return sanitize(decoded)
        }
        if let array = raw as? [String] {
            return sanitize(array)
        }
        return []
    }

    /// 空白だけの行を除いて保存する（本体アプリの編集後に呼ぶ）。
    static func save(_ phrases: [String], resolution: AppGroup.Resolution = AppGroup.resolve()) {
        guard let defaults = UserDefaults(suiteName: resolution.identifier) else { return }
        let clean = sanitize(phrases)
        if let data = try? JSONEncoder().encode(clean) {
            defaults.set(data, forKey: defaultsKey)
            _ = defaults.synchronize()
        }
    }

    /// 前後の空白を除き、空行を捨て、件数と文字数の上限に収める。
    static func sanitize(_ phrases: [String]) -> [String] {
        var result: [String] = []
        for phrase in phrases {
            let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            result.append(String(trimmed.prefix(maxPhraseLength)))
            if result.count >= maxPhraseCount { break }
        }
        return result
    }
}
