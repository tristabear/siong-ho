import Foundation
import os

/// Debug-only: prints a line with the app's memory footprint, so a run on a
/// device (launched with `devicectl … --console`) shows where memory goes.
enum MemoryLog {
    static func note(_ what: String) {
        #if DEBUG
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let used = kr == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : -1
        let left = Int(os_proc_available_memory() >> 20)
        print("[mem] \(Date().formatted(date: .omitted, time: .standard)) \(what): footprint \(used) MB, \(left) MB left before the limit")
        fflush(stdout)
        #endif
    }
}
