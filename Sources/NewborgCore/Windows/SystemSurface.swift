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
    /// Notification Center, and similar session overlays. Windows from these processes are never
    /// a Screenshot or Window Menu target.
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

    /// Subset whose *visible*, large, elevated windows mean a transient overlay is covering the
    /// session, so Window Menu / Screenshot must temporarily hide their target.
    ///
    /// `com.apple.loginwindow` is intentionally excluded: its lock/shield windows stay in the
    /// on-screen window list (full-display, opaque, layer ~2000) even while a normal app is
    /// frontmost. Counting them as an overlay made `WindowTracker` clear the focused window
    /// permanently, so Screenshot resize had no target. A locked session is still detected when
    /// loginwindow is the frontmost app (`isIgnored`).
    public static let sessionOverlayBundleIdentifiers: Set<String> = [
        "com.apple.apps.launcher",
        "com.apple.dock",
        "com.apple.launchpad",
        "com.apple.launchpad.launcher",
        "com.apple.Spotlight",
        "com.apple.WindowManager",
        "com.apple.notificationcenterui",
        "com.apple.controlcenter",
        "com.apple.siri",
        "com.apple.Siri",
    ]

    /// Window-server layer of a normal app window (`kCGNormalWindowLevel`).
    public static let normalWindowLevel = 0

    /// Alpha below this is treated as hidden. Dismissed Spotlight still appears in
    /// `CGWindowListCopyWindowInfo(.optionOnScreenOnly)` at alpha 0.
    public static let visibleAlphaThreshold = 0.01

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

    public static func isSessionOverlay(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return sessionOverlayBundleIdentifiers.contains(bundleIdentifier)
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
        shouldIgnore(bundleIdentifier: snap.bundleIdentifier, windowLevel: snap.window?.windowLevel)
    }

    /// A large, elevated, visible window from a transient session-overlay process
    /// (Apps grid, Spotlight, Mission Control, Control Center, …).
    ///
    /// Menu-bar extras (Control Centre items at a high layer but tiny) are not overlays.
    /// Loginwindow shields and alpha-0 leftover windows are not overlays.
    public static func isLikelyOverlayWindow(
        bundleIdentifier: String?,
        windowLevel: Int,
        width: Double,
        height: Double,
        alpha: Double = 1
    ) -> Bool {
        guard isSessionOverlay(bundleIdentifier: bundleIdentifier),
              windowLevel > normalWindowLevel,
              alpha > visibleAlphaThreshold,
              width >= 400 && height >= 300 else { return false }
        return true
    }

    /// Whether a system overlay is currently covering the session. Used so Window Menu does not
    /// show a strip over the Apps grid. A locked session (loginwindow frontmost) counts; Control
    /// Center becoming frontmost when the menu-bar extra is clicked does not.
    @MainActor
    public static func isOverlayPresentOnScreen() -> Bool {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleIdentifier == "com.apple.loginwindow" { return true }
        return hasVisibleSessionOverlayWindow()
    }

    public static func hasVisibleSessionOverlayWindow() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        var bundleByPid: [pid_t: String?] = [:]
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let level = info[kCGWindowLayer as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1
            let bid: String?
            if let cached = bundleByPid[pid] {
                bid = cached
            } else {
                bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                bundleByPid[pid] = bid
            }
            if isLikelyOverlayWindow(bundleIdentifier: bid, windowLevel: level, width: rect.width, height: rect.height, alpha: alpha) {
                return true
            }
        }
        return false
    }
}
