import SwiftUI

/// Every feature module. `start`/`stop` are idempotent; stop removes all observers, hotkeys,
/// monitors, timers and panels but keeps saved data.
@MainActor
public protocol AppModule: AnyObject {
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    var summary: String { get }
    var isRunning: Bool { get }
    func start()
    func stop()
}

public enum ModuleStatus: Equatable, Sendable {
    case off
    case ready
    case needsPermission(String)
    case message(String)
}
