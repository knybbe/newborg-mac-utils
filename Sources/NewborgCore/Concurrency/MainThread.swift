import Dispatch
import Foundation

/// Runs `body` on the main actor: synchronously when already on the main thread (so a C callback
/// that the main run loop delivers keeps its synchronous semantics), otherwise on the next turn
/// of the main queue. Never traps: `assumeIsolated` is only reached after `Thread.isMainThread`
/// proved we are on the main thread, and main-queue blocks always run on the main thread.
///
/// Use this from every C callback (CGEvent tap, AXObserver, CGDisplay reconfiguration, Carbon
/// hot key), `@Sendable` Foundation block (Timer, NotificationCenter, DispatchWorkItem) and
/// background queue that touches main-actor state.
public func runOnMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { body() }
    } else {
        DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }
}

/// Always defers `body` to a later turn of the main queue (optionally after `delay` seconds),
/// even when called on the main thread. Use where the old code used `DispatchQueue.main.async`
/// / `asyncAfter` to leave the current callback first.
public func asyncOnMain(after delay: TimeInterval = 0, _ body: @escaping @MainActor @Sendable () -> Void) {
    if delay > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { body() } }
    } else {
        DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }
}

/// A cancellable piece of main-actor work scheduled on the main queue (replaces the
/// `DispatchWorkItem` + `DispatchQueue.main.asyncAfter` pattern, whose block is `@Sendable` and so
/// cannot call main-actor code directly).
@MainActor
public final class MainWork {
    private var item: DispatchWorkItem?

    public init() {}

    /// Schedules `body` after `delay` seconds, cancelling any previously scheduled body.
    public func schedule(after delay: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) {
        item?.cancel()
        let w = DispatchWorkItem { runOnMain(body) }
        item = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: w)
    }

    public func cancel() {
        item?.cancel()
        item = nil
    }
}

extension NotificationCenter {
    /// Block observer delivered on the main queue whose body is main-actor code. Remove the
    /// returned token with `removeObserver(_:)` as usual.
    public func addMainObserver(forName name: Notification.Name, object: AnyObject? = nil,
                                using body: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        addObserver(forName: name, object: object, queue: .main) { _ in runOnMain(body) }
    }

    /// Like `addMainObserver(forName:object:using:)`, passing a Sendable value extracted from the
    /// notification (e.g. a pid from `userInfo`) to the main-actor body.
    public func addMainObserver<Value: Sendable>(forName name: Notification.Name, object: AnyObject? = nil,
                                                 extract: @escaping @Sendable (Notification) -> Value,
                                                 using body: @escaping @MainActor @Sendable (Value) -> Void) -> NSObjectProtocol {
        addObserver(forName: name, object: object, queue: .main) { n in
            let value = extract(n)
            runOnMain { body(value) }
        }
    }
}
