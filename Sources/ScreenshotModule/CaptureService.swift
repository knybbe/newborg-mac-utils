import AppKit
import NewborgCore
import ScreenCaptureKit

public enum CaptureError: Error, Equatable, LocalizedError {
    case needsPermission
    case noWindow
    case ambiguousWindow
    case protectedWindow
    case timedOut
    case failed

    public var errorDescription: String? {
        switch self {
        case .needsPermission: return "Allow Screen Recording for Newborg Mac Utils in System Settings to capture windows."
        case .noWindow: return "Click the window you want to capture first."
        case .ambiguousWindow: return "Newborg couldn’t tell which window to capture. Click the window and try again."
        case .protectedWindow: return "This window can’t be captured. The app may protect its content."
        case .timedOut: return "Capturing took too long and was cancelled."
        case .failed: return "The window couldn’t be captured."
        }
    }
}

/// Tight, shadow-free capture of one window to the clipboard (PNG + TIFF).
/// ScreenCaptureKit on macOS 14+, `screencapture -l` (async, time-bounded) as fallback.
public final class CaptureService {
    public init() {}

    public func capture(windowID: CGWindowID) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.needsPermission }
        if #available(macOS 14.0, *) {
            if let img = try? await captureWithScreenCaptureKit(windowID: windowID) { return img }
        }
        return try await captureWithCLI(windowID: windowID)
    }

    @available(macOS 14.0, *)
    private func captureWithScreenCaptureKit(windowID: CGWindowID) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let w = content.windows.first(where: { $0.windowID == windowID }) else { throw CaptureError.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int((w.frame.width * scale).rounded())
        config.height = Int((w.frame.height * scale).rounded())
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func captureWithCLI(windowID: CGWindowID, timeout: TimeInterval = 6) async throws -> CGImage {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("newborg-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let status: Int32 = try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-t", "png", "-l", String(windowID), tmp.path]
            let once = ResumeOnce(cont)
            p.terminationHandler = { once.resume(.success($0.terminationStatus)) }
            do { try p.run() } catch { once.resume(.failure(CaptureError.failed)); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if p.isRunning { p.terminate(); once.resume(.failure(CaptureError.timedOut)) }
            }
        }
        guard status == 0, let src = CGImageSourceCreateWithURL(tmp as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw CaptureError.protectedWindow }
        return img
    }

    /// Encodes first, then replaces the clipboard only when encoding succeeded.
    @discardableResult
    public static func copyToClipboard(_ image: CGImage) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]),
              let tiff = rep.representation(using: .tiff, properties: [:]) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        pb.setData(tiff, forType: .tiff)
        return true
    }
}

/// Resumes a continuation exactly once from whichever of several callbacks fires first.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T, Error>?
    init(_ c: CheckedContinuation<T, Error>) { cont = c }
    func resume(_ r: Result<T, Error>) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(with: r)
    }
}
