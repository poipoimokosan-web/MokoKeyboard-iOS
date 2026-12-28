import Darwin
import Foundation

private typealias SecTaskCreateFromSelfFn = @convention(c) (CFAllocator?) -> OpaquePointer?
private typealias SecTaskCopyValueForEntitlementFn = @convention(c) (
    OpaquePointer?,
    CFString,
    UnsafeMutablePointer<Unmanaged<CFError>?>?
) -> Unmanaged<CFTypeRef>?

/// 本体アプリとキーボード拡張で共有する App Group の解決。
///
/// 設計上の既定は `group.jp.moko.keyboard.ios` の1つだけ。
/// SideStore / AltStore の無料署名では team ID 付きの App Group 名へ
/// 書き換えられることがあるため、実行時に署名の Entitlements から実際の値を読む。
///
/// SecTask 系は iOS の SDK では Swift に公開されていないため、
/// Security.framework のシンボルを dlsym で解決する（取れなければ既定値にフォールバック）。
enum AppGroup {
    static let configuredIdentifier = "group.jp.moko.keyboard.ios"

    /// 署名の Entitlements に含まれる App Group と設定値の一致具合。
    enum EntitlementStatus {
        /// 設定値そのままの App Group が Entitlements にあった
        case exact
        /// SideStore 等が team ID 付きの名前（`<設定値>.<suffix>`）へ書き換えた
        case prefixed
        /// Entitlements はあるが設定値と無関係な名前
        case mismatch
        /// Entitlements から App Group を検出できなかった
        case none

        var shortText: String {
            switch self {
            case .exact: return "一致"
            case .prefixed: return "接頭辞一致"
            case .mismatch: return "別名"
            case .none: return "未検出"
            }
        }
    }

    struct Resolution {
        /// 実際に UserDefaults(suiteName:) へ渡す App Group 識別子
        let identifier: String
        /// 署名の Entitlements に含まれていた App Group
        let entitledGroups: [String]

        var isFromEntitlement: Bool { !entitledGroups.isEmpty }

        var entitlementStatus: EntitlementStatus {
            if entitledGroups.isEmpty { return .none }
            if entitledGroups.contains(AppGroup.configuredIdentifier) { return .exact }
            if entitledGroups.contains(where: { $0.hasPrefix(AppGroup.configuredIdentifier + ".") }) {
                return .prefixed
            }
            return .mismatch
        }
    }

    static func resolve() -> Resolution {
        let groups = entitledGroups()
        return Resolution(identifier: groups.first ?? configuredIdentifier, entitledGroups: groups)
    }

    private static func entitledGroups() -> [String] {
        guard let handle = dlopen(
            "/System/Library/Frameworks/Security.framework/Security",
            RTLD_NOW
        ) else {
            return []
        }
        defer { dlclose(handle) }

        guard let createSymbol = dlsym(handle, "SecTaskCreateFromSelf"),
              let copySymbol = dlsym(handle, "SecTaskCopyValueForEntitlement") else {
            return []
        }
        let createTask = unsafeBitCast(createSymbol, to: SecTaskCreateFromSelfFn.self)
        let copyEntitlement = unsafeBitCast(copySymbol, to: SecTaskCopyValueForEntitlementFn.self)

        guard let task = createTask(nil) else { return [] }
        defer { Unmanaged<CFTypeRef>.fromOpaque(UnsafeRawPointer(task)).release() }

        guard let rawValue = copyEntitlement(
            task,
            "com.apple.security.application-groups" as CFString,
            nil
        ) else {
            return []
        }
        let value = rawValue.takeRetainedValue()
        return (value as? [String]) ?? []
    }
}
