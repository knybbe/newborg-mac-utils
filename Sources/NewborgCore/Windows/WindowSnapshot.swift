import AppKit

/// Immutable description of a window at one moment. `window` is an ephemeral AX handle.
public struct WindowSnapshot: Equatable {
    public let window: AXWindow
    public let pid: pid_t
    public let appName: String
    public let bundleIdentifier: String?
    public let appIcon: NSImage?
    public let title: String
    /// Global logical frame, top-left origin.
    public let frame: CGRect
    public let isFullScreen: Bool

    public init(window: AXWindow, app: NSRunningApplication) {
        self.window = window
        self.pid = app.processIdentifier
        self.appName = app.localizedName ?? "App"
        self.bundleIdentifier = app.bundleIdentifier
        self.appIcon = app.icon
        self.title = window.title
        self.frame = window.frame ?? .zero
        self.isFullScreen = window.isFullScreen
    }

    public static func == (l: WindowSnapshot, r: WindowSnapshot) -> Bool {
        l.window == r.window && l.frame == r.frame && l.title == r.title && l.isFullScreen == r.isFullScreen
    }

    public var displayTitle: String { title.isEmpty ? "Untitled window" : title }
}
