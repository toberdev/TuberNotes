import Foundation
import os

/// How hard the system is pressed for memory, as its pressure source says:
/// what a cache sized to the memory left gives back, and how much.
package enum MemoryPressure: Sendable, Equatable {
    case normal
    case warning
    case critical
}

/// What this process may still allocate before the system's limit for it
/// ends the app, read afresh each time it is asked.
package enum MemoryHeadroom {
    /// The bytes left. On an iPad, the system's own count. The simulator has
    /// no limit and answers 0, so there it stands in for an iPad's: half the
    /// memory the simulated device is given, less what the app uses.
    package static func available() -> Int {
        #if targetEnvironment(simulator)
        return max(0, Int(ProcessInfo.processInfo.physicalMemory / 2) - Int(footprint()))
        #else
        return Int(os_proc_available_memory())
        #endif
    }

    /// The memory the system counts against the app: its physical
    /// footprint, the GPU's allocations included.
    package static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
