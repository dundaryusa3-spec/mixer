#if os(iOS) && canImport(KodaCore)
import Foundation
import os

nonisolated enum RenderDiagnostics {
    private static let log = Logger(subsystem:"io.sosy.acestep",category:"RenderMemory")
    private static let names = ["prepare","planner","inputs","diffusion","decoder"]
    static func monitor() async {
        var last = -1
        var low = UInt64.max
        var lastReport = UInt64.max
        while !Task.isCancelled {
            let stage = Int(mixerStage())
            let remaining = UInt64(os_proc_available_memory()) / 1_048_576
            low = min(low,remaining)
            if stage != last || (low < lastReport && lastReport-low >= 128) {
                let name = names.indices.contains(stage) ? names[stage] : "unknown"
                log.info("Render stage \(name, privacy: .public), available MiB \(remaining, privacy: .public), minimum MiB \(low, privacy: .public)")
                last = stage
                lastReport = low
            }
            do { try await Task.sleep(for:.milliseconds(500)) } catch { break }
        }
    }
}
#endif
