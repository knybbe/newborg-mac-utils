import Foundation
import MetricKit
import os

/// Writes MetricKit diagnostic payloads (crashes, hangs, disk-write and CPU exceptions that macOS
/// recorded for this app) to `DiagnosticsLog` as `metrickit` reports. Diagnostics only: metric
/// payloads are not requested. MetricKit calls back on an arbitrary queue; this class has no
/// mutable state, so it is `Sendable` without locks.
public final class MetricKitReporter: NSObject, MXMetricManagerSubscriber, Sendable {
    public static let shared = MetricKitReporter()

    /// Payloads delivered before this launch are written once; this remembers the newest one written.
    private static let lastPastPayloadKey = "diagnostics.metrickit.lastPastPayloadEnd"

    private let reports: DiagnosticsLog
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "diagnostics")

    public init(reports: DiagnosticsLog = .shared) {
        self.reports = reports
        super.init()
    }

    /// Subscribes and writes not-yet-written past payloads. Call once, after launch.
    @MainActor
    public func start() {
        let manager = MXMetricManager.shared
        manager.add(self)
        let past = manager.pastDiagnosticPayloads
        let defaults = UserDefaults.standard
        let last = defaults.double(forKey: Self.lastPastPayloadKey)
        var newest = last
        for p in past {
            let end = p.timeStampEnd.timeIntervalSince1970
            guard end > last else { continue }
            reports.write(kind: "metrickit", json: p.jsonRepresentation())
            newest = max(newest, end)
        }
        if newest > last { defaults.set(newest, forKey: Self.lastPastPayloadKey) }
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            reports.write(kind: "metrickit", json: p.jsonRepresentation())
        }
        if let newest = payloads.map({ $0.timeStampEnd.timeIntervalSince1970 }).max() {
            let defaults = UserDefaults.standard
            if newest > defaults.double(forKey: Self.lastPastPayloadKey) {
                defaults.set(newest, forKey: Self.lastPastPayloadKey)
            }
        }
        let n = payloads.count
        log.notice("MetricKit delivered \(n, privacy: .public) diagnostic payload(s)")
    }
}
