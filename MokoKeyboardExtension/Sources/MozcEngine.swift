import Foundation

/// 関門2: C ブリッジ（MozcBridge.h）経由で libMozcEngine.a の変換エンジンを呼ぶ薄いラッパー。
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

    /// かな読みを変換し、プリエディットと候補一覧を返す。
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
    func commitCandidate(at index: Int) -> (text: String?, error: String?) {
        guard let handle = handle else {
            return (nil, "engine not loaded")
        }
        var errorPointer: UnsafeMutablePointer<CChar>?
        let resultPointer = moko_mozc_commit(handle, Int32(index), &errorPointer)
        let error = Self.takeString(errorPointer)
        if let resultPointer = resultPointer {
            let text = String(cString: resultPointer)
            moko_mozc_free(UnsafeMutableRawPointer(resultPointer))
            return (text, nil)
        }
        return (nil, error.isEmpty ? "commit failed" : error)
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
