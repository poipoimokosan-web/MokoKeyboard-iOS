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

    static let empty = FootprintLog(
        launchBytes: nil,
        latestBytes: nil,
        peakBytes: nil,
        updatedAt: nil,
        sessionCount: 0,
        sampleCount: 0,
        source: ""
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
    }

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: AppGroup.resolve().identifier)
    }

    static func load() -> FootprintLog {
        guard let defaults = defaults else { return .empty }
        return load(from: defaults)
    }

    @discardableResult
    static func recordSample(
        bytes: UInt64,
        isLaunch: Bool,
        source: MemoryProbe.Source,
        now: Date = Date()
    ) -> FootprintLog {
        guard let defaults = defaults else { return .empty }
        let existing = load(from: defaults)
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

        write(updated, to: defaults)
        return updated
    }

    static func reset() {
        guard let defaults = defaults else { return }
        let keys = [
            Key.launch,
            Key.latest,
            Key.peak,
            Key.updatedAt,
            Key.sessionCount,
            Key.sampleCount,
            Key.source
        ]
        for key in keys {
            defaults.removeObject(forKey: key)
        }
        _ = defaults.synchronize()
    }

    private static func load(from defaults: UserDefaults) -> FootprintLog {
        FootprintLog(
            launchBytes: storedBytes(defaults, Key.launch),
            latestBytes: storedBytes(defaults, Key.latest),
            peakBytes: storedBytes(defaults, Key.peak),
            updatedAt: defaults.object(forKey: Key.updatedAt) as? Date,
            sessionCount: defaults.integer(forKey: Key.sessionCount),
            sampleCount: defaults.integer(forKey: Key.sampleCount),
            source: defaults.string(forKey: Key.source) ?? ""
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
        // cfprefsd 経由で別プロセス（本体アプリ／拡張）へ早く反映させるため同期する。
        // iOS 12 以降は非推奨 API だが App Group 共有の定番で、動作に問題はない。
        _ = defaults.synchronize()
    }
}
