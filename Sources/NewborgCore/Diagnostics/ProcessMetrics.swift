import NewborgCrashC

/// Process memory figures (used by the hidden `--perf-probe` flag).
public enum ProcessMetrics {
    /// Resident size and physical footprint in bytes, or zeros when unavailable.
    public static func memory() -> (resident: UInt64, footprint: UInt64) {
        var resident: UInt64 = 0, footprint: UInt64 = 0
        guard nmu_task_memory(&resident, &footprint) == 0 else { return (0, 0) }
        return (resident, footprint)
    }
}
