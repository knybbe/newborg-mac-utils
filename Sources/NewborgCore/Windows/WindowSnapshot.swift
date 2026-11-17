import AppKit

/// Immutable description of a window at one moment. `window` is an ephemeral AX handle and may
/// be nil when the window was identified from the window server only (capture still works).
public struct WindowSnapshot: Equatable {
    public let window: AXWindow?
    public let pid: pid_t
    public let appName: String
    public let bundleIdentifier: String?
    public let appIcon: NSImage?
    public let title: String
    /// Global logical frame, top-left origin.
    public let frame: CGRect
    public let isFullScreen: Bool
    public let cgWindowID: CGWindowID?

    public init(window: AXWindow?, app: NSRunningApplication, cgWindowID: CGWindowID? = nil,
                titleOverride: String? = nil, frameOverride: CGRect? = nil) {
        self.window = window
        self.pid = app.processIdentifier
        self.appName = app.localizedName ?? "App"
        self.bundleIdentifier = app.bundleIdentifier
        self.appIcon = app.icon
        if let titleOverride, !titleOverride.isEmpty {
            self.title = titleOverride
        } else {
            self.title = window?.title ?? ""
        }
        self.frame = frameOverride ?? window?.frame ?? .zero
        self.isFullScreen = window?.isFullScreen ?? false
        self.cgWindowID = cgWindowID ?? window?.cgWindowID
    }

    public static func == (l: WindowSnapshot, r: WindowSnapshot) -> Bool {
        l.pid == r.pid && l.frame == r.frame && l.title == r.title && l.isFullScreen == r.isFullScreen
            && l.cgWindowID == r.cgWindowID
    }

    public var displayTitle: String { title.isEmpty ? "Untitled window" : title }
}
