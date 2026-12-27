import Darwin
import Foundation

/// 現在プロセスのメモリ使用量を取得する。
///
/// 代表値は `task_vm_info.phys_footprint`（物理メモリ使用量）。
/// 取得できない場合は `mach_task_basic_info.resident_size` にフォールバックする。
/// 関門2のメモリ計測（40MB ライン判定）でもこの計測を使う。
enum MemoryProbe {
    struct Snapshot {
        /// task_vm_info.phys_footprint（取得できた場合）
        let physFootprintBytes: UInt64?
        /// mach_task_basic_info.resident_size（フォールバック）
        let residentSizeBytes: UInt64?
        /// 表示・記録に使う代表値
        let primaryBytes: UInt64?
        let source: Source
    }

    enum Source: String {
        case physFootprint = "phys_footprint"
        case residentSize = "resident_size"
        case unavailable = "unavailable"
    }

    static func current() -> Snapshot {
        let footprint = physFootprint()
        let resident = residentSize()
        let primary: UInt64?
        let source: Source
        if let footprint = footprint {
            primary = footprint
            source = .physFootprint
        } else if let resident = resident {
            primary = resident
            source = .residentSize
        } else {
            primary = nil
            source = .unavailable
        }
        return Snapshot(
            physFootprintBytes: footprint,
            residentSizeBytes: resident,
            primaryBytes: primary,
            source: source
        )
    }

    static func physFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { infoPointer in
            infoPointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return UInt64(info.phys_footprint)
    }

    static func residentSize() -> UInt64? {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { infoPointer in
            infoPointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return UInt64(info.resident_size)
    }
}
