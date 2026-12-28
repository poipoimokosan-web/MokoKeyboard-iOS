import Foundation

/// 関門2〜3b: C ブリッジ（MozcBridge.h）経由で libMozcEngine.a の変換エンジンを呼ぶ薄いラッパー。
/// 辞書 mozc.data は拡張バンドルに同梱され、エンジンが読み取り専用で mmap して使う。
final class MozcEngine {
    private var handle: OpaquePointer?
    private(set) var statusText: String = "Mozc: 未読込"
    private(set) var isReady: Bool = false

    deinit {
        if let handle = handle {
            moko_mozc_destroy(handle)
        }
    }

    /// 拡張バンドルの mozc.data を読み込む。
    @discardableResult
    func loadFromBundle() -> Bool {
        if handle != nil {
            return isReady
        }
        guard let url = Bundle.main.url(forResource: "mozc", withExtension: "data") else {
            statusText = "Mozc: mozc.data なし"
            return false
        }
        var statusPointer: UnsafeMutablePointer<CChar>?
        let created = url.path.withCString { path in
            moko_mozc_create(path, &statusPointer)
        }
        let status = Self.takeString(statusPointer)
        guard let engine = created else {
            statusText = "Mozc: NG (\(status))"
            return false
        }
        handle = engine
        isReady = true
        statusText = "Mozc: \(status)"
        return true
    }

    func reset() {
        if let handle = handle {
            moko_mozc_reset(handle)
        }
    }

    struct ConversionResult {
        let preedit: String
        let candidates: [String]
    }

    /// 候補を 1 つ確定した結果。
    /// 複数文節の文の途中では、確定した文節（text）に加えて、
    /// 残りの composing（remainingPreedit / remainingCandidates）が返る。
    struct CommitOutcome {
        let text: String
        let remainingPreedit: String
        let remainingCandidates: [String]

        var hasRemaining: Bool {
            return !remainingPreedit.isEmpty
        }
    }

    /// 関門3b: 1 文字（ローマ字・かな・記号）を状態を持った Mozc セッションへ送り、
    /// プリエディットと候補一覧を返す。コンテキストはリセットしない。
    /// ローマ字→ひらがなの変換と未確定ローマ字の保持は Mozc 自身（QWERTY_JA の
    /// qwerty_mobile-hiragana テーブル）が行う（Android 版と同じ経路）。
    func input(_ text: String, maxCandidates: Int32 = 30) -> (result: ConversionResult?, error: String?) {
        guard let handle = handle else {
            return (nil, "engine not loaded")
        }
        var preeditPointer: UnsafeMutablePointer<CChar>?
        var candidatesPointer: UnsafeMutablePointer<CChar>?
        var count: Int32 = 0
        var errorPointer: UnsafeMutablePointer<CChar>?
        let ok = text.withCString { textPointer in
            moko_mozc_input(
                handle,
                textPointer,
                maxCandidates,
                &preeditPointer,
                &candidatesPointer,
                &count,
                &errorPointer
            )
        }
        return Self.conversionOutcome(
            ok: ok,
            preeditPointer: preeditPointer,
            candidatesPointer: candidatesPointer,
            errorPointer: errorPointer
        )
    }

    /// 関門3b: 変換中の最後の 1 文字を Mozc 自身に削除させる（未確定ローマ字は 1 文字、かなは 1 文字）。
    func backspace(maxCandidates: Int32 = 30) -> (result: ConversionResult?, error: String?) {
        guard let handle = handle else {
            return (nil, "engine not loaded")
        }
        var preeditPointer: UnsafeMutablePointer<CChar>?
        var candidatesPointer: UnsafeMutablePointer<CChar>?
        var count: Int32 = 0
        var errorPointer: UnsafeMutablePointer<CChar>?
        let ok = moko_mozc_backspace(
            handle,
            maxCandidates,
            &preeditPointer,
            &candidatesPointer,
            &count,
            &errorPointer
        )
        return Self.conversionOutcome(
            ok: ok,
            preeditPointer: preeditPointer,
            candidatesPointer: candidatesPointer,
            errorPointer: errorPointer
        )
    }

    private static func conversionOutcome(
        ok: Int32,
        preeditPointer: UnsafeMutablePointer<CChar>?,
        candidatesPointer: UnsafeMutablePointer<CChar>?,
        errorPointer: UnsafeMutablePointer<CChar>?
    ) -> (result: ConversionResult?, error: String?) {
        let preedit = takeString(preeditPointer)
        let joined = takeString(candidatesPointer)
        let error = takeString(errorPointer)
        guard ok != 0 else {
            return (nil, error.isEmpty ? "input failed" : error)
        }
        let candidates = joined.isEmpty ? [] : joined.components(separatedBy: "\n")
        return (ConversionResult(preedit: preedit, candidates: candidates), nil)
    }

    /// かな読みを（コンテキストをリセットして）変換し、プリエディットと候補一覧を返す。
    func convert(_ reading: String, maxCandidates: Int32 = 30) -> (result: ConversionResult?, error: String?) {
        guard let handle = handle else {
            return (nil, "engine not loaded")
        }
        var preeditPointer: UnsafeMutablePointer<CChar>?
        var candidatesPointer: UnsafeMutablePointer<CChar>?
        var count: Int32 = 0
        var errorPointer: UnsafeMutablePointer<CChar>?
        let ok = reading.withCString { readingPointer in
            moko_mozc_convert(
                handle,
                readingPointer,
                maxCandidates,
                &preeditPointer,
                &candidatesPointer,
                &count,
                &errorPointer
            )
        }
        let preedit = Self.takeString(preeditPointer)
        let joined = Self.takeString(candidatesPointer)
        let error = Self.takeString(errorPointer)
        guard ok != 0 else {
            return (nil, error.isEmpty ? "convert failed" : error)
        }
        let candidates = joined.isEmpty ? [] : joined.components(separatedBy: "\n")
        return (ConversionResult(preedit: preedit, candidates: candidates), nil)
    }

    /// 直前の変換結果から index 番目の候補を確定する。
    /// 残りの composing があれば Mozc のコンテキストを維持したまま返す（複数文節対応）。
    func commitCandidate(at index: Int) -> (outcome: CommitOutcome?, error: String?) {
        guard let handle = handle else {
            return (nil, "engine not loaded")
        }
        var preeditPointer: UnsafeMutablePointer<CChar>?
        var candidatesPointer: UnsafeMutablePointer<CChar>?
        var remainingCount: Int32 = 0
        var errorPointer: UnsafeMutablePointer<CChar>?
        let resultPointer = moko_mozc_commit_ex(
            handle,
            Int32(index),
            &preeditPointer,
            &candidatesPointer,
            &remainingCount,
            &errorPointer
        )
        let error = Self.takeString(errorPointer)
        let remainingPreedit = Self.takeString(preeditPointer)
        let joined = Self.takeString(candidatesPointer)
        guard let resultPointer = resultPointer else {
            return (nil, error.isEmpty ? "commit failed" : error)
        }
        let text = String(cString: resultPointer)
        moko_mozc_free(UnsafeMutableRawPointer(resultPointer))
        let remainingCandidates = joined.isEmpty ? [] : joined.components(separatedBy: "\n")
        let outcome = CommitOutcome(
            text: text,
            remainingPreedit: remainingPreedit,
            remainingCandidates: remainingCandidates
        )
        return (outcome, nil)
    }

    private static func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer = pointer else {
            return ""
        }
        let text = String(cString: pointer)
        moko_mozc_free(UnsafeMutableRawPointer(pointer))
        return text
    }
}
