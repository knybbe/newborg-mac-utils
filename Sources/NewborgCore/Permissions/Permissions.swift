import AppKit
import ApplicationServices
import CoreGraphics

/// Accessibility and Screen Recording status. Never resets TCC; the user grants in System Settings.
public final class Permissions: ObservableObject {
    public static let shared = Permissions()

    @Published public private(set) var accessibility = AXIsProcessTrusted()
    @Published public private(set) var screenRecording = CGPreflightScreenCaptureAccess()

    private var token: NSObjectProtocol?

    private init() {
        // Re-check whenever any app activates (e.g. returning from System Settings). No timer.
        token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    public func refresh() {
        let ax = AXIsProcessTrusted()
        let sr = CGPreflightScreenCaptureAccess()
        if ax != accessibility {
            accessibility = ax
            WindowTracker.shared.permissionsChanged()
        }
        if sr != screenRecording { screenRecording = sr }
    }

    /// Shows the system Accessibility prompt (once per macOS policy) and opens the right Settings pane.
    public func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        refresh()
    }

    public func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { openSettings(.screenRecording) }
        refresh()
    }

    public enum Pane: String {
        case accessibility = "Privacy_Accessibility"
        case screenRecording = "Privacy_ScreenCapture"
        case inputMonitoring = "Privacy_ListenEvent"
        case displays = "displays"
    }

    public func openSettings(_ pane: Pane) {
        let url: URL
        if pane == .displays {
            url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!
        } else {
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")!
        }
        NSWorkspace.shared.open(url)
    }
}
