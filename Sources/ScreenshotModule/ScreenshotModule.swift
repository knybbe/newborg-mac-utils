import AppKit
import AudioToolbox
import Combine
import NewborgCore

/// Resize the focused window to exact sizes or aspect ratios and capture it to the clipboard.
/// Sizes here are logical points (what macOS calls window size), not snap-layout pixels.
///
/// Not a `SupervisedHook`: capture is one-shot ScreenCaptureKit / `screencapture` (no persistent
/// `SCStream`), and the focused-window observer it relies on is `WindowTracker`, which is supervised.
@MainActor
public final class ScreenshotModule: ObservableObject, AppModule {
    public let id = "screenshot"
    public let title = "Screenshot"
    public let symbol = "camera.viewfinder"
    public let summary = "Resize windows to exact sizes and ratios, then copy a crisp, shadow-free capture."

    @Published public private(set) var isRunning = false
    @Published public private(set) var target: WindowSnapshot?
    @Published public var preservation: DimensionPreservation = .preserveWidth
    @Published public private(set) var lastMessage: String?
    @Published public private(set) var isCapturing = false
    @Published public private(set) var lastCapturePixels: CGSize?

    private let capture = CaptureService()
    private var sub: AnyCancellable?
    private let settings: SettingsStore

    public init(settings: SettingsStore = .shared) { self.settings = settings }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        WindowTracker.shared.retain()
        sub = WindowTracker.shared.$focused.receive(on: RunLoop.main).sink { [weak self] in self?.target = $0 }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        sub = nil
        WindowTracker.shared.release()
        target = nil
    }

    private func current() -> AXWindow? {
        guard let t = target, let w = t.window, w.isAlive, (w.frame ?? t.frame).width > 0 else {
            lastMessage = "Click the window you want to resize first."
            return nil
        }
        return w
    }

    public func resize(to ratio: AspectRatio) {
        guard let w = current(), let f = w.frame, f.width > 0, f.height > 0 else { return }
        let size: CGSize = preservation == .preserveWidth
            ? CGSize(width: f.width, height: (f.width / ratio.ratio).rounded())
            : CGSize(width: (f.height * ratio.ratio).rounded(), height: f.height)
        apply(w, current: f, size: size, ratio: ratio)
    }

    public func resize(width: CGFloat, height: CGFloat) {
        guard let w = current(), let f = w.frame else { return }
        apply(w, current: f, size: CGSize(width: width, height: height), ratio: nil)
    }

    private func apply(_ w: AXWindow, current f: CGRect, size: CGSize, ratio: AspectRatio?) {
        let usable = DisplayInventory.usableFrame(forWindow: f)
        let target = WindowFrameCalculator.calculateAdjustedFrame(currentFrame: f, targetSize: size, aspectRatio: ratio, screenVisibleRect: usable)
        let got = w.setFrame(target)
        if let got, abs(got.width - target.width) > 1 || abs(got.height - target.height) > 1 {
            lastMessage = "The app kept the window at \(Int(got.width)) × \(Int(got.height)) pt."
        } else {
            lastMessage = "Resized to \(Int(target.width)) × \(Int(target.height)) pt."
            if settings.settings.playSounds { AudioServicesPlaySystemSound(1057) }
        }
        WindowTracker.shared.scheduleRefresh()
    }

    public func captureToClipboard() async {
        guard let t = target, t.frame.width > 0 else { lastMessage = CaptureError.noWindow.errorDescription; return }
        guard Permissions.shared.screenRecording || CGPreflightScreenCaptureAccess() else {
            lastMessage = CaptureError.needsPermission.errorDescription
            Permissions.shared.requestScreenRecording()
            return
        }
        guard let wid = t.cgWindowID ?? t.window?.cgWindowID else { lastMessage = CaptureError.ambiguousWindow.errorDescription; return }
        isCapturing = true
        defer { isCapturing = false }
        do {
            let img = try await capture.capture(windowID: wid)
            guard CaptureService.copyToClipboard(img) else { lastMessage = CaptureError.failed.errorDescription; return }
            lastCapturePixels = CGSize(width: img.width, height: img.height)
            lastMessage = "Copied \(img.width) × \(img.height) px to the clipboard."
            if settings.settings.playSounds { AudioServicesPlaySystemSound(1108) }
        } catch {
            lastMessage = (error as? LocalizedError)?.errorDescription ?? CaptureError.failed.errorDescription
        }
    }
}
