import Foundation

/// 表示用のフォーマット。
enum MemoryFormat {
    private static let bytesPerMegabyte = 1_048_576.0

    static func megabytes(_ bytes: UInt64?) -> String {
        guard let bytes = bytes else { return "—" }
        return String(format: "%.1f MB", Double(bytes) / bytesPerMegabyte)
    }

    static func dateTime(_ date: Date?) -> String {
        guard let date = date else { return "—" }
        return dateFormatter.string(from: date)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M/d HH:mm:ss"
        return formatter
    }()
}
