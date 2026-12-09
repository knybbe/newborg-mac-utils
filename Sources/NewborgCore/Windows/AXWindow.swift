import AppKit
import ApplicationServices

/// Thin wrapper over one AX window element. Handles are ephemeral: never persist them, and
/// revalidate (`isAlive`) right before acting on one.
///
/// `@unchecked Sendable`: both stored properties are immutable, and the Accessibility C API may be
/// called from any thread (Snap reads and writes frames on a background queue).
public final class AXWindow: Equatable, @unchecked Sendable {
    public let element: AXUIElement
    public let pid: pid_t
    /// Finite AX messaging timeout so a hung app cannot freeze Newborg.
    public static let messagingTimeout: Float = 0.3

    public init(element: AXUIElement, pid: pid_t) {
        self.element = element
        self.pid = pid
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
    }

    public static func == (l: AXWindow, r: AXWindow) -> Bool { CFEqual(l.element, r.element) }

    // MARK: Lookup

    public static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        return app
    }

    /// The focused window of an app, if it is a real `AXWindow` with a frame.
    /// Some apps (and some Accessibility answers) return the application element here; that is ignored.
    public static func focused(pid: pid_t) -> AXWindow? {
        usableWindow(from: application(pid), attribute: kAXFocusedWindowAttribute as String, pid: pid)
    }

    /// The main window of an app, if it is a real `AXWindow` with a frame.
    public static func main(pid: pid_t) -> AXWindow? {
        usableWindow(from: application(pid), attribute: kAXMainWindowAttribute as String, pid: pid)
    }

    /// Every real `AXWindow` in `kAXWindows`. Application / menu-bar placeholders are dropped.
    public static func windows(pid: pid_t) -> [AXWindow] {
        let app = application(pid)
        return axElements(from: app, attribute: kAXWindowsAttribute as String)
            .map { AXWindow(element: $0, pid: pid) }
            .filter { $0.role == (kAXWindowRole as String) && $0.frame != nil }
    }

    private static func usableWindow(from app: AXUIElement, attribute: String, pid: pid_t) -> AXWindow? {
        guard let el: AXUIElement = copy(app, attribute) else { return nil }
        let w = AXWindow(element: el, pid: pid)
        guard w.role == (kAXWindowRole as String), let f = w.frame, f.width >= 50, f.height >= 50 else { return nil }
        return w
    }

    /// CFArray of `AXUIElement` at `attribute`, using a pointer walk so the Swift overlay cannot
    /// collapse every entry onto the application element.
    static func axElements(from el: AXUIElement, attribute: String) -> [AXUIElement] {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == CFArrayGetTypeID() else { return [] }
        let array = unsafeDowncast(raw, to: CFArray.self) // type ID checked above
        var out: [AXUIElement] = []
        for i in 0..<CFArrayGetCount(array) {
            guard let ptr = CFArrayGetValueAtIndex(array, i) else { continue }
            let item = Unmanaged<AXUIElement>.fromOpaque(ptr).takeUnretainedValue()
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else { continue }
            out.append(item)
        }
        return out
    }

    /// The window under a global (top-left) point.
    public static func at(_ point: CGPoint) -> AXWindow? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, messagingTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, var el = hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        if pid == getpid() || SystemSurface.isIgnored(pid: pid) { return nil }
        for _ in 0..<12 {
            if (copy(el, kAXRoleAttribute) as String?) == (kAXWindowRole as String) {
                return AXWindow(element: el, pid: pid)
            }
            if let w: AXUIElement = copy(el, kAXWindowAttribute) { return AXWindow(element: w, pid: pid) }
            guard let parent: AXUIElement = copy(el, kAXParentAttribute) else { return nil }
            el = parent
        }
        return nil
    }

    static func copy<T>(_ el: AXUIElement, _ attr: String) -> T? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let v else { return nil }
        if T.self == AXUIElement.self {
            guard CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        }
        return v as? T
    }

    // MARK: Attributes

    public var role: String? { Self.copy(element, kAXRoleAttribute) }
    public var subrole: String? { Self.copy(element, kAXSubroleAttribute) }
    public var title: String { Self.copy(element, kAXTitleAttribute) ?? "" }
    public var isMinimized: Bool { (Self.copy(element, kAXMinimizedAttribute) as Bool?) ?? false }
    public var isFullScreen: Bool { (Self.copy(element, "AXFullScreen") as Bool?) ?? false }
    public var isAlive: Bool { role != nil }

    /// Standard, movable app windows only (no sheets, dialogs, panels or system surfaces).
    public var isSnappable: Bool {
        guard role == (kAXWindowRole as String), subrole == (kAXStandardWindowSubrole as String),
              !isFullScreen, !isMinimized else { return false }
        if SystemSurface.shouldIgnore(bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                                      windowLevel: windowLevel) {
            return false
        }
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &settable) == .success && settable.boolValue
    }

    public var position: CGPoint? {
        guard let v: AXValue = Self.copyAXValue(element, kAXPositionAttribute) else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v, .cgPoint, &p) ? p : nil
    }

    public var size: CGSize? {
        guard let v: AXValue = Self.copyAXValue(element, kAXSizeAttribute) else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v, .cgSize, &s) ? s : nil
    }

    /// Global logical frame, top-left origin.
    public var frame: CGRect? {
        guard let p = position, let s = size else { return nil }
        return CGRect(origin: p, size: s)
    }

    static func copyAXValue(_ el: AXUIElement, _ attr: String) -> AXValue? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        return (v as! AXValue)
    }

    /// Frame of the zoom (green) traffic-light button.
    public var zoomButtonFrame: CGRect? {
        buttonFrame(kAXZoomButtonAttribute) ?? buttonFrame(kAXFullScreenButtonAttribute)
            ?? buttonFrame(kAXMinimizeButtonAttribute) ?? buttonFrame(kAXCloseButtonAttribute)
    }

    /// Union of close / minimize / zoom button frames (traffic-light cluster).
    public var trafficLightsFrame: CGRect? {
        let attrs = [kAXCloseButtonAttribute as String, kAXMinimizeButtonAttribute as String,
                     kAXZoomButtonAttribute as String, kAXFullScreenButtonAttribute as String]
        var union: CGRect?
        for attr in attrs {
            guard let f = buttonFrame(attr), f.width > 0 else { continue }
            union = union.map { $0.union(f) } ?? f
        }
        return union
    }

    private func buttonFrame(_ attr: String) -> CGRect? {
        guard let b: AXUIElement = Self.copy(element, attr) else { return nil }
        AXUIElementSetMessagingTimeout(b, Self.messagingTimeout)
        let w = AXWindow(element: b, pid: pid)
        guard let f = w.frame, f.width > 0 else { return nil }
        return f
    }

    // MARK: Mutation

    /// Applies the frame as size, position, size, position (see `AXFrameWritePlan`), then reads back.
    /// Size first: a tall window must already fit its (shorter) target before it moves, or the window
    /// server clamps it against the display/Dock. Size again after the move: many apps restore or
    /// ignore AXSize once AXPosition is written after it. If the read-back is still more than 1 pt off,
    /// the same four writes run once more.
    ///
    /// `visible` (the screen's `visibleFrame` in top-left coordinates) makes Snap safe for windows
    /// taller than their zone: the request is clamped to it (`SnapFrameMath.clamp`), and a window
    /// whose app refuses the smaller size is moved up so it ends at the Dock instead of hanging
    /// under it to the bottom of the screen (`SnapFrameMath.keepInsideOrigin`).
    ///
    /// While writing, the app's `AXEnhancedUserInterface` is switched off (and restored after):
    /// with it on (VoiceOver, some window tools, Chromium/Electron apps) the app animates each
    /// change, and a size written mid-animation is dropped — the window keeps its old height.
    /// Returns the frame the app actually accepted (it may enforce a minimum size), or nil if unreadable.
    @discardableResult
    public func setFrame(_ r: CGRect, within visible: CGRect? = nil) -> CGRect? {
        let target = visible.map { SnapFrameMath.clamp(r, to: $0) } ?? r
        var origin = target.origin, size = target.size
        guard let pos = AXValueCreate(.cgPoint, &origin), let sz = AXValueCreate(.cgSize, &size) else { return nil }
        return withEnhancedUserInterfaceOff {
            var got = AXFrameWritePlan.apply(target: target, write: { w in
                switch w {
                case .size: _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sz)
                case .position: _ = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, pos)
                }
            }, read: { frame })
            if let v = visible, let g = got, var o = SnapFrameMath.keepInsideOrigin(actual: g, target: target, visible: v),
               let p = AXValueCreate(.cgPoint, &o) {
                _ = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, p)
                got = frame
            }
            return got
        }
    }

    static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface" as CFString

    /// Runs `body` with the owning app's `AXEnhancedUserInterface` off, restoring it afterwards
    /// (only touched when it was on).
    private func withEnhancedUserInterfaceOff<T>(_ body: () -> T) -> T {
        let app = Self.application(pid)
        var value: AnyObject?
        let wasOn = AXUIElementCopyAttributeValue(app, Self.enhancedUserInterfaceAttribute, &value) == .success
            && (value as? Bool) == true
        if wasOn { _ = AXUIElementSetAttributeValue(app, Self.enhancedUserInterfaceAttribute, kCFBooleanFalse) }
        defer { if wasOn { _ = AXUIElementSetAttributeValue(app, Self.enhancedUserInterfaceAttribute, kCFBooleanTrue) } }
        return body()
    }

    /// CG window number for capture, matched by owner pid and exact bounds. nil when ambiguous.
    public var cgWindowID: CGWindowID? {
        matchingCGWindow(requireNormalLevel: true)?[kCGWindowNumber as String] as? CGWindowID
    }

    /// Window-server layer of this window, if a unique on-screen match exists.
    public var windowLevel: Int? {
        matchingCGWindow(requireNormalLevel: false)?[kCGWindowLayer as String] as? Int
    }

    private func matchingCGWindow(requireNormalLevel: Bool) -> [String: Any]? {
        guard let f = frame else { return nil }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let matches = list.filter { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: b) else { return false }
            if requireNormalLevel && (info[kCGWindowLayer as String] as? Int) != SystemSurface.normalWindowLevel {
                return false
            }
            return abs(rect.minX - f.minX) < 1 && abs(rect.minY - f.minY) < 1 && abs(rect.width - f.width) < 1 && abs(rect.height - f.height) < 1
        }
        guard matches.count == 1 else { return nil }
        return matches[0]
    }
}
