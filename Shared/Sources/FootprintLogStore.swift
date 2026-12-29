import Foundation

/// キーボード拡張が記録し、本体アプリが表示するメモリ計測ログ。
struct FootprintLog: Equatable {
    var launchBytes: UInt64?
    var latestBytes: UInt64?
    var peakBytes: UInt64?
    var updatedAt: Date?
    var sessionCount: Int
    var sampleCount: Int
    var source: String
    // 関門2: 拡張側から見た App Group / Mozc の状態（本体アプリでの突合用）
    var extensionGroupIdentifier: String
    var extensionEntitledGroups: [String]
    var extensionWriteOK: Bool?
    var mozcStatus: String
    // v0.5.0-exp1: 拡張側の音声入力の最終状態（判定材料の要約・利用不可の理由）
    var dictationStatus: String

    static let empty = FootprintLog(
        launchBytes: nil,
        latestBytes: nil,
        peakBytes: nil,
        updatedAt: nil,
        sessionCount: 0,
        sampleCount: 0,
        source: "",
        extensionGroupIdentifier: "",
        extensionEntitledGroups: [],
        extensionWriteOK: nil,
        mozcStatus: "",
        dictationStatus: ""
    )

    var hasData: Bool {
        launchBytes != nil || latestBytes != nil || peakBytes != nil
    }
}

/// App Group の UserDefaults(suiteName:) に読み書きする薄いラッパー。
enum FootprintLogStore {
    private enum Key {
        static let launch = "gate1.memory.launchBytes"
        static let latest = "gate1.memory.latestBytes"
        static let peak = "gate1.memory.peakBytes"
        static let updatedAt = "gate1.memory.updatedAt"
        static let sessionCount = "gate1.memory.sessionCount"
        static let sampleCount = "gate1.memory.sampleCount"
        static let source = "gate1.memory.source"
        // 関門2で追加
        static let extensionGroupID = "gate2.ag.extensionGroupID"
        static let extensionEntitledGroups = "gate2.ag.extensionEntitledGroups"
        static let extensionWriteOK = "gate2.ag.extensionWriteOK"
        static let mozcStatus = "gate2.mozc.status"
        // v0.5.0-exp1で追加
        static let dictationStatus = "v050.dictation.status"
    }

    /// 拡張側から記録する追加情報。
    struct ExtensionInfo {
        var groupIdentifier: String
        var entitledGroups: [String]
        var mozcStatus: String
        var dictationStatus: String = ""

        static let empty = ExtensionInfo(groupIdentifier: "", entitledGroups: [], mozcStatus: "")
    }

    /// 計測1回分の結果。
    struct SampleResult {
        let log: FootprintLog
        /// 書き込んだ直後に同じ UserDefaults から読み戻せたか
        let wrote: Bool
    }

    // v0.4: 2 秒ごとの App Group 書き込みを間引くためのプロセス内キャッシュ。
    // 拡張側はバックグラウンドの直列キューから記録する。
    private static var cachedLog: FootprintLog?
    private static var lastPersistAt: Date?
    // v0.4.1: UserDefaults(suiteName:) と App Group 解決を毎回やり直さず、プロセス内で 1 つに固定する。
    private static var cachedDefaults: (identifier: String, defaults: UserDefaults)?
    private static var cachedResolvedIdentifier: String?

    private static func resolvedIdentifier() -> String {
        if let identifier = cachedResolvedIdentifier {
            return identifier
        }
        let identifier = AppGroup.resolve().identifier
        cachedResolvedIdentifier = identifier
        return identifier
    }

    private static func suiteDefaults(for identifier: String) -> UserDefaults? {
        if let cached = cachedDefaults, cached.identifier == identifier {
            return cached.defaults
        }
        guard let suite = UserDefaults(suiteName: identifier) else { return nil }
        cachedDefaults = (identifier, suite)
        return suite
    }

    private static var defaults: UserDefaults? {
        return suiteDefaults(for: resolvedIdentifier())
    }

    static func load() -> FootprintLog {
        guard let defaults = defaults else { return .empty }
        return load(from: defaults)
    }

    /// 計測値を 1 回記録する。`minPersistInterval` を指定すると、App Group への
    /// 実書き込み（UserDefaults + synchronize）は起動直後・初回・間隔経過時だけに間引く。
    /// 間引いた間もピーク値などのログはプロセス内のキャッシュ上で最新に保たれる。
    @discardableResult
    static func recordSample(
        bytes: UInt64,
        isLaunch: Bool,
        source: MemoryProbe.Source,
        extensionInfo: ExtensionInfo = .empty,
        now: Date = Date(),
        minPersistInterval: TimeInterval = 0
    ) -> SampleResult {
        // 拡張側は Entitlements から解決した App Group 識別子で書き込む。
        let identifier = extensionInfo.groupIdentifier.isEmpty
            ? resolvedIdentifier()
            : extensionInfo.groupIdentifier
        guard let defaults = suiteDefaults(for: identifier) else {
            return SampleResult(log: .empty, wrote: false)
        }
        let existing = cachedLog ?? load(from: defaults)
        var updated = existing

        if isLaunch {
            updated.launchBytes = bytes
            updated.sessionCount = existing.sessionCount + 1
        } else if updated.launchBytes == nil {
            updated.launchBytes = bytes
        }
        updated.latestBytes = bytes
        updated.peakBytes = max(existing.peakBytes ?? 0, bytes)
        updated.updatedAt = now
        updated.sampleCount = existing.sampleCount + 1
        updated.source = source.rawValue

        updated.extensionGroupIdentifier = extensionInfo.groupIdentifier
        updated.extensionEntitledGroups = extensionInfo.entitledGroups
        updated.mozcStatus = extensionInfo.mozcStatus
        updated.dictationStatus = extensionInfo.dictationStatus

        let dueForPersist = isLaunch
            || lastPersistAt == nil
            || existing.extensionWriteOK == nil
            || now.timeIntervalSince(lastPersistAt ?? .distantPast) >= minPersistInterval
        if dueForPersist {
            write(updated, to: defaults)
            let readBack = defaults.object(forKey: Key.latest) != nil
                && UInt64(defaults.integer(forKey: Key.latest)) == bytes
            if updated.extensionWriteOK != readBack {
                updated.extensionWriteOK = readBack
                write(updated, to: defaults)
            }
            lastPersistAt = now
        }
        cachedLog = updated
        return SampleResult(log: updated, wrote: updated.extensionWriteOK ?? false)
    }

    static func reset() {
        cachedLog = nil
        lastPersistAt = nil
        guard let defaults = defaults else { return }
        let keys = [
            Key.launch,
            Key.latest,
            Key.peak,
            Key.updatedAt,
            Key.sessionCount,
            Key.sampleCount,
            Key.source,
            Key.extensionGroupID,
            Key.extensionEntitledGroups,
            Key.extensionWriteOK,
            Key.mozcStatus,
            Key.dictationStatus
        ]
        for key in keys {
            defaults.removeObject(forKey: key)
        }
        _ = defaults.synchronize()
    }

    private static func load(from defaults: UserDefaults) -> FootprintLog {
        let entitled = defaults.stringArray(forKey: Key.extensionEntitledGroups) ?? []
        let writeOK: Bool?
        if defaults.object(forKey: Key.extensionWriteOK) != nil {
            writeOK = defaults.bool(forKey: Key.extensionWriteOK)
        } else {
            writeOK = nil
        }
        return FootprintLog(
            launchBytes: storedBytes(defaults, Key.launch),
            latestBytes: storedBytes(defaults, Key.latest),
            peakBytes: storedBytes(defaults, Key.peak),
            updatedAt: defaults.object(forKey: Key.updatedAt) as? Date,
            sessionCount: defaults.integer(forKey: Key.sessionCount),
            sampleCount: defaults.integer(forKey: Key.sampleCount),
            source: defaults.string(forKey: Key.source) ?? "",
            extensionGroupIdentifier: defaults.string(forKey: Key.extensionGroupID) ?? "",
            extensionEntitledGroups: entitled,
            extensionWriteOK: writeOK,
            mozcStatus: defaults.string(forKey: Key.mozcStatus) ?? "",
            dictationStatus: defaults.string(forKey: Key.dictationStatus) ?? ""
        )
    }

    private static func storedBytes(_ defaults: UserDefaults, _ key: String) -> UInt64? {
        guard defaults.object(forKey: key) != nil else { return nil }
        let value = defaults.integer(forKey: key)
        return value >= 0 ? UInt64(value) : nil
    }

    private static func write(_ log: FootprintLog, to defaults: UserDefaults) {
        if let launchBytes = log.launchBytes {
            defaults.set(Int(launchBytes), forKey: Key.launch)
        } else {
            defaults.removeObject(forKey: Key.launch)
        }
        if let latestBytes = log.latestBytes {
            defaults.set(Int(latestBytes), forKey: Key.latest)
        } else {
            defaults.removeObject(forKey: Key.latest)
        }
        if let peakBytes = log.peakBytes {
            defaults.set(Int(peakBytes), forKey: Key.peak)
        } else {
            defaults.removeObject(forKey: Key.peak)
        }
        if let updatedAt = log.updatedAt {
            defaults.set(updatedAt, forKey: Key.updatedAt)
        } else {
            defaults.removeObject(forKey: Key.updatedAt)
        }
        defaults.set(log.sessionCount, forKey: Key.sessionCount)
        defaults.set(log.sampleCount, forKey: Key.sampleCount)
        defaults.set(log.source, forKey: Key.source)
        defaults.set(log.extensionGroupIdentifier, forKey: Key.extensionGroupID)
        defaults.set(log.extensionEntitledGroups, forKey: Key.extensionEntitledGroups)
        if let writeOK = log.extensionWriteOK {
            defaults.set(writeOK, forKey: Key.extensionWriteOK)
        } else {
            defaults.removeObject(forKey: Key.extensionWriteOK)
        }
        defaults.set(log.mozcStatus, forKey: Key.mozcStatus)
        defaults.set(log.dictationStatus, forKey: Key.dictationStatus)
        // cfprefsd 経由で別プロセス（本体アプリ／拡張）へ早く反映させるため同期する。
        // iOS 12 以降は非推奨 API だが App Group 共有の定番で、動作に問題はない。
        _ = defaults.synchronize()
    }
}
