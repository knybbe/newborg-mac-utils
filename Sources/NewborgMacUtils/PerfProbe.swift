import AppKit
import Darwin
import NewborgCore

/// `NewborgMacUtils --perf-probe [seconds]`: prints launch-to-ready (process start → first main
/// run-loop turn after didFinishLaunching), then idle CPU% and memory over the window, then exits.
/// Hidden developer flag; does nothing unless passed.
enum PerfProbe {
    /// `--simulate-hang <seconds>`: blocks the main thread once, 2 s after launch, then exits 6 s
    /// later, so the hang watchdog's report can be checked end to end. Developer flag only.
    static func simulateHangIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--simulate-hang") else { return }
        let seconds = args.indices.contains(i + 1) ? (Double(args[i + 1]) ?? 3) : 3
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            print("HANG_SIM blocking main for \(seconds) s")
            Thread.sleep(forTimeInterval: seconds)
            print("HANG_SIM done")
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(0) }
        }
    }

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
                    let (rss, footprint) = ProcessMetrics.memory()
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
}
