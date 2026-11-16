import AppKit
import CoreGraphics

/// System overlay surfaces Newborg must never target, activate over, or order a window in front of.
///
/// Right-clicking an icon in the macOS Apps grid (or Launchpad, Mission Control, Spotlight,
/// Notification Center) can activate Dock / Apps as the frontmost process. Treating that as a
/// normal focused window and calling `orderFrontRegardless` on the Window Menu strip dismisses
/// the overlay instead of showing its context menu.
public enum SystemSurface {
    /// Bundle identifiers of processes that host Dock, the Apps grid, Spotlight, Mission Control,
    /// Notification Center, and similar session overlays.
    public static let bundleIdentifiers: Set<String> = [
        "com.apple.apps.launcher",
        "com.apple.dock",
        "com.apple.launchpad",
        "com.apple.launchpad.launcher",
        "com.apple.Spotlight",
        "com.apple.WindowManager",
        "com.apple.notificationcenterui",
        "com.apple.controlcenter",
        "com.apple.loginwindow",
        "com.apple.UserNotificationCenter",
        "com.apple.systemuiserver",
        "com.apple.OSDUIHelper",
        "com.apple.siri",
        "com.apple.Siri",
    ]

    /// Window-server layer of a normal app window (`kCGNormalWindowLevel`).
    public static let normalWindowLevel = 0

    public static func isIgnored(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifiers.contains(bundleIdentifier)
    }

    public static func isIgnored(_ app: NSRunningApplication) -> Bool {
        isIgnored(bundleIdentifier: app.bundleIdentifier)
    }

    public static func isIgnored(pid: pid_t) -> Bool {
        isIgnored(bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
    }

    public static func isNormalWindowLevel(_ level: Int) -> Bool {
        level == normalWindowLevel
    }

    /// True when Window Menu, Snap, or Screenshot must not attach to this window.
    public static func shouldIgnore(bundleIdentifier: String?, windowLevel: Int?) -> Bool {
        if isIgnored(bundleIdentifier: bundleIdentifier) { return true }
        if let windowLevel, !isNormalWindowLevel(windowLevel) { return true }
        return false
    }

    public static func shouldIgnore(_ snap: WindowSnapshot) -> Bool {
        shouldIgnore(bundleIdentifier: snap.bundleIdentifier, windowLevel: snap.window.windowLevel)
    }

    /// A large, elevated window from a system overlay process — e.g. the Apps grid or Spotlight.
    /// Menu-bar extras (Control Centre items at a high layer but tiny) are not overlays.
    public static func isLikelyOverlayWindow(
        bundleIdentifier: String?,
        windowLevel: Int,
        width: Double,
        height: Double
    ) -> Bool {
        guard isIgnored(bundleIdentifier: bundleIdentifier), windowLevel > normalWindowLevel else { return false }
        return width >= 400 && height >= 300
    }

    /// Whether a system overlay is currently covering the session (frontmost process or a large
    /// elevated window). Used so Window Menu does not re-show a strip over the Apps grid.
    public static func isOverlayPresentOnScreen() -> Bool {
        if let app = NSWorkspace.shared.frontmostApplication, isIgnored(app) { return true }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        var bundleByPid: [pid_t: String?] = [:]
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let level = info[kCGWindowLayer as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            let bid: String?
            if let cached = bundleByPid[pid] {
                bid = cached
            } else {
                bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                bundleByPid[pid] = bid
            }
            if isLikelyOverlayWindow(bundleIdentifier: bid, windowLevel: level, width: rect.width, height: rect.height) {
                return true
            }
        }
        return false
    }
}
