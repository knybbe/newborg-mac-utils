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
        case .needsPermission: return "Allow Screen Recording for Newborg Mac Utils in System Settings to capture windows. If it is already listed but still fails, use Reset & re-grant in Settings, allow it again, and reopen the app."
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
/// Stateless, so `Sendable`: the async capture runs off the main actor.
public final class CaptureService: Sendable {
    public init() {}

    public func capture(windowID: CGWindowID) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.needsPermission }
        if #available(macOS 14.0, *) {
            do {
                return try await captureWithScreenCaptureKit(windowID: windowID)
            } catch let e as CaptureError {
                throw e
            } catch {
                if let mapped = CaptureFailureMap.fromScreenCaptureKit(error) { throw mapped }
                // Non-permission SCK failures still fall back to screencapture.
            }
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
            let box = ProcessBox()
            let p = box.process
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-t", "png", "-l", String(windowID), tmp.path]
            let once = ResumeOnce(cont)
            p.terminationHandler = { once.resume(.success($0.terminationStatus)) }
            do { try p.run() } catch { once.resume(.failure(CaptureError.failed)); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.process.isRunning { box.process.terminate(); once.resume(.failure(CaptureError.timedOut)) }
            }
        }
        guard status == 0, let src = CGImageSourceCreateWithURL(tmp as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            // A stale grant can trip the CLI even after a true preflight at the start of capture.
            if !CGPreflightScreenCaptureAccess() { throw CaptureError.needsPermission }
            throw CaptureError.protectedWindow
        }
        return img
    }

    /// Encodes first, then replaces the clipboard only when encoding succeeded.
    @MainActor @discardableResult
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

/// Maps ScreenCaptureKit / Foundation errors onto `CaptureError`. Permission-shaped failures
/// must not be reported as a “protected window”.
enum CaptureFailureMap {
    /// `SCStreamError.userDeclined` (-3801) and `missingEntitlements` (-3803).
    static let permissionCodes: Set<Int> = [-3801, -3803]
    /// `failedNoMatchingApplicationContext` (-3806), `noWindowList` (-3813),
    /// `noDisplayList` (-3814), `noCaptureSource` (-3815).
    static let missingWindowCodes: Set<Int> = [-3806, -3813, -3814, -3815]

    static func fromScreenCaptureKit(_ error: Error) -> CaptureError? {
        if let c = error as? CaptureError { return c }
        let ns = error as NSError
        let text = (ns.localizedDescription + " " + (ns.localizedFailureReason ?? "")).lowercased()
        let permissionHint = text.contains("denied") || text.contains("not authorized")
            || text.contains("not permitted") || text.contains("tcc") || text.contains("permission")
        let isSCK = ns.domain.contains("ScreenCaptureKit") || ns.domain.contains("SCStreamError")
        if #available(macOS 14.0, *), isSCK || ns.domain == SCStreamError.errorDomain {
            if let code = SCStreamError.Code(rawValue: ns.code) {
                switch code {
                case .userDeclined, .missingEntitlements: return .needsPermission
                case .noWindowList, .noDisplayList, .noCaptureSource, .failedNoMatchingApplicationContext:
                    return .noWindow
                default: break
                }
            }
        }
        if isSCK {
            if permissionCodes.contains(ns.code) || permissionHint { return .needsPermission }
            if missingWindowCodes.contains(ns.code) || text.contains("no window") || text.contains("missing window") {
                return .noWindow
            }
            return nil
        }
        if permissionHint { return .needsPermission }
        return nil
    }
}

/// Resumes a continuation exactly once from whichever of several callbacks fires first.
/// `@unchecked Sendable`: the only mutable state, `cont`, is guarded by `lock`.
final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T, Error>?
    init(_ c: CheckedContinuation<T, Error>) { cont = c }
    func resume(_ r: sending Result<T, Error>) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(with: r)
    }
}

/// Lets the timeout block reach the `Process`. `@unchecked Sendable`: `isRunning` and
/// `terminate()` are safe to call from any thread, and the reference never changes.
final class ProcessBox: @unchecked Sendable {
    let process = Process()
}
