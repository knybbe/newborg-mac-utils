import AppKit
import Darwin

/// `NewborgMacUtils --perf-probe [seconds]`: prints launch-to-ready (process start → first main
/// run-loop turn after didFinishLaunching), then idle CPU% and memory over the window, then exits.
/// Hidden developer flag; does nothing unless passed.
enum PerfProbe {
    static func startIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--perf-probe") else { return }
        let window = args.indices.contains(i + 1) ? (Double(args[i + 1]) ?? 30) : 30
        DispatchQueue.main.async {
            let readyMs = (now() - processStart()) * 1000
            print(String(format: "PERF ready_ms=%.1f", readyMs))
            // Let launch work settle before sampling idle.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                let c0 = cpuSeconds(), t0 = now()
                DispatchQueue.main.asyncAfter(deadline: .now() + window) {
                    let cpu = (cpuSeconds() - c0) / (now() - t0) * 100
                    let (rss, footprint) = memory()
                    print(String(format: "PERF idle_cpu_pct=%.3f rss_mb=%.1f footprint_mb=%.1f",
                                 cpu, Double(rss) / 1_048_576, Double(footprint) / 1_048_576))
                    exit(0)
                }
            }
        }
    }

    private static func now() -> Double {
        var tv = timeval(); gettimeofday(&tv, nil)
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6
    }

    private static func processStart() -> Double {
        var info = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let st = info.kp_proc.p_un.__p_starttime
        return Double(st.tv_sec) + Double(st.tv_usec) / 1e6
    }

    private static func cpuSeconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
            + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }

    private static func memory() -> (UInt64, UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        return (info.resident_size, info.phys_footprint)
    }
}
