import AppKit
import Combine
import NewborgCore

/// Restores Zenbook Duo arrangements (Left, Right, Tent, Top strip) through public Quartz
/// Display Services transactions. Remembers Kim's last confirmed choice per connected combination;
/// it never claims to detect physical orientation.
@MainActor
public final class DisplaysModule: ObservableObject, AppModule {
    public let id = "displays"
    public let title = "Displays"
    public let symbol = "display.2"
    public let summary = "One click puts your Zenbook Duo screens left, right, in tent mode or as a strip above the MacBook."

    @Published public private(set) var isRunning = false
    @Published public private(set) var endpoints: [Endpoint] = []
    @Published public private(set) var connection: DuoConnection = .notEnrolled
    @Published public var profiles: DisplayProfiles { didSet { saveProfiles() } }
    @Published public private(set) var status: String?
    @Published public private(set) var pendingConfirmation: PendingConfirmation?
    @Published public private(set) var awaitingDisconnect: String?

    public struct PendingConfirmation: Equatable, Sendable {
        public var arrangement: Arrangement
        public var deadline: Date
    }

    private let backend: DisplayConfigBackend
    private let store: JSONFileStore<DisplayProfiles>
    private var settler = TopologySettler()
    private let settleWork = MainWork()
    private var selfChangeUntil = Date.distantPast
    private var revertSnapshot: DisplaySnapshot?
    private var confirmTimer: Timer?
    private var tokens: [NSObjectProtocol] = []
    private var callbackRegistered = false
    private var hookToken: HookToken?
    private lazy var identify = IdentifyOverlay()
    private lazy var confirmPanel = ConfirmPanelController()

    public init(backend: DisplayConfigBackend = CGDisplayConfigBackend(),
                directory: URL = JSONFileStore<DisplayProfiles>.supportDirectory()) {
        self.backend = backend
        store = JSONFileStore(url: directory.appendingPathComponent("display-profiles.json"))
        profiles = (try? store.load()) ?? DisplayProfiles()
        refresh()
    }

    private func saveProfiles() { try? store.save(profiles) }

    // MARK: Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        registerReconfigurationCallback()
        let ws = NSWorkspace.shared.notificationCenter
        tokens.append(ws.addMainObserver(forName: NSWorkspace.didWakeNotification) { [weak self] in
            self?.noteTopologyEvent()
        })
        // Event-only hook: re-registers the reconfiguration callback after a session switch or if lost.
        hookToken = HookSupervisor.shared.register(self)
        refresh()
        lastCombination = combination
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        HookSupervisor.shared.unregister(hookToken)
        hookToken = nil
        removeReconfigurationCallback()
        tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        tokens.removeAll()
        settleWork.cancel()
        settler.reset()
        // Leaving automation off never rearranges screens; an open confirmation keeps the new layout.
        confirmTimer?.invalidate()
        confirmPanel.close()
        pendingConfirmation = nil
        identify.hide()
    }

    public func refresh() {
        endpoints = DisplayEnumeration.endpoints()
        connection = DuoConnection.resolve(endpoints, enrollment: profiles.enrollment)
        if awaitingDisconnect != nil, case .upperOnly = connection { awaitingDisconnect = nil; status = "Top strip is ready." }
    }

    public var builtin: Endpoint? { endpoints.first(where: \.isBuiltin) }
    public var externals: [Endpoint] { endpoints.filter { !$0.isBuiltin } }
    public var combination: CombinationKey { CombinationKey(endpoints: endpoints) }
    public var rememberedArrangement: Arrangement? { profiles.lastConfirmed[combination.value] }

    // MARK: Reconfiguration (callback only enqueues; work happens after the topology settles)

    private func registerReconfigurationCallback() {
        guard !callbackRegistered else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        callbackRegistered = CGDisplayRegisterReconfigurationCallback(displayReconfigured, me) == .success
    }

    private func removeReconfigurationCallback() {
        guard callbackRegistered else { return }
        CGDisplayRemoveReconfigurationCallback(displayReconfigured, Unmanaged.passUnretained(self).toOpaque())
        callbackRegistered = false
    }

    fileprivate func noteTopologyEvent() {
        settler.note(eventAt: Date().timeIntervalSinceReferenceDate)
        guard let fire = settler.fireTime() else { return }
        settleWork.schedule(after: max(0, fire - Date().timeIntervalSinceReferenceDate)) { [weak self] in self?.settled() }
    }

    private var lastCombination: CombinationKey?

    private func settled() {
        settler.reset()
        refresh()
        let combo = combination
        defer { lastCombination = combo }
        guard Date() > selfChangeUntil else { return } // our own transaction, not Kim's change
        // Only react to screens being connected or removed — never fight changes made in System Settings.
        guard combo != lastCombination else { return }
        guard profiles.autoRestore, pendingConfirmation == nil else { return }
        switch connection {
        case .both, .upperOnly:
            if let a = rememberedArrangement {
                apply(a, manual: false)
            } else {
                status = "Duo connected — choose an arrangement from the menu bar."
            }
        case .ambiguous:
            status = "Newborg can’t tell the Duo screens apart. Choose an arrangement from the menu bar."
        default: break
        }
    }

    // MARK: Enrollment

    /// Shows a big letter on every external screen so Kim can say which one is upper.
    public func identifyScreens() {
        refresh()
        identify.show(on: externals)
    }

    public func identifyLabel(for e: Endpoint) -> String { identify.label(for: e, in: externals) }

    public func enroll(upper: Endpoint, lower: Endpoint) {
        guard upper.displayId != lower.displayId else { return }
        profiles.enrollment = DuoEnrollment(upper: upper.identity, lower: lower.identity)
        identify.hide()
        refresh()
        if case .ambiguous = connection {
            status = "These two screens report the same identity, so Newborg can’t tell them apart reliably."
        } else {
            status = "Duo screens saved."
        }
    }

    public func forgetEnrollment() {
        profiles.enrollment = nil
        profiles.lastConfirmed = [:]
        refresh()
    }

    // MARK: Apply

    public func apply(_ arrangement: Arrangement, manual: Bool = true) {
        refresh()
        do {
            let plan = try ArrangementPlanner.plan(arrangement, builtin: builtin, connection: connection, topStripOffset: profiles.topStripOffset)
            let before = backend.snapshot()
            selfChangeUntil = Date().addingTimeInterval(4)
            try DisplayArranger.apply(plan, backend: backend)
            revertSnapshot = before
            asyncOnMain(after: 0.8) { [weak self] in self?.verify(plan, manual: manual) }
        } catch {
            status = (error as? LocalizedError)?.errorDescription ?? "The arrangement couldn’t be applied."
        }
    }

    private func verify(_ plan: DisplayPlan, manual: Bool) {
        refresh()
        let bad = DisplayArranger.mismatches(plan, actual: backend.snapshot())
        if !bad.isEmpty {
            status = "macOS adjusted the arrangement slightly. Check System Settings › Displays."
        }
        awaitingDisconnect = plan.awaitingDisconnect.isEmpty ? nil
            : "Switch off or unplug the lower Duo screen to finish Top Strip. macOS has no public switch to turn a single screen off."
        if manual || rememberedArrangement != plan.arrangement {
            askToKeep(plan.arrangement)
        } else {
            status = "Restored \(plan.arrangement.title)."
            offerUndo = true
        }
    }

    @Published public private(set) var offerUndo = false

    private func askToKeep(_ a: Arrangement) {
        let deadline = Date().addingTimeInterval(15)
        pendingConfirmation = PendingConfirmation(arrangement: a, deadline: deadline)
        confirmPanel.show(arrangement: a, deadline: deadline, onKeep: { [weak self] in self?.keep() }, onRevert: { [weak self] in self?.revert() })
        confirmTimer?.invalidate()
        confirmTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            runOnMain { [weak self] in self?.revert() }
        }
    }

    public func keep() {
        guard let p = pendingConfirmation else { return }
        confirmTimer?.invalidate()
        confirmPanel.close()
        pendingConfirmation = nil
        profiles.lastConfirmed[combination.value] = p.arrangement
        status = "\(p.arrangement.title) saved for this set of screens."
    }

    public func revert() {
        confirmTimer?.invalidate()
        confirmPanel.close()
        let a = pendingConfirmation?.arrangement ?? .right
        pendingConfirmation = nil
        offerUndo = false
        guard let snap = revertSnapshot else { return }
        do {
            selfChangeUntil = Date().addingTimeInterval(4)
            try DisplayArranger.apply(DisplayArranger.revertPlan(to: snap, arrangement: a), backend: backend)
            status = "Went back to the previous arrangement."
            awaitingDisconnect = nil
        } catch {
            profiles.autoRestore = false
            status = "Couldn’t undo automatically, so automatic restore was turned off. Use System Settings › Displays."
            Permissions.shared.openSettings(.displays)
        }
        asyncOnMain(after: 0.8) { [weak self] in self?.refresh() }
    }

    public func diagnostics() -> String { IORegistryProbe.report(endpoints: endpoints) }
}

/// CoreGraphics may call this on any thread; it only enqueues onto the main actor.
private func displayReconfigured(_ display: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags, _ user: UnsafeMutableRawPointer?) {
    guard let user, !flags.contains(.beginConfigurationFlag) else { return }
    let module = Unmanaged<DisplaysModule>.fromOpaque(user).takeUnretainedValue()
    asyncOnMain { module.noteTopologyEvent() }
}

extension DisplaysModule: SupervisedHook {
    public var hookName: String { "displays-reconfiguration" }
    /// Event-only: no timer is started for this hook alone.
    public var wantsTimerChecks: Bool { false }

    public func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        guard isRunning else { return .healthy }
        if !callbackRegistered { return .unhealthy(reason: "callback-not-registered") }
        if trigger == .session { return .unhealthy(reason: "session") }
        if tokens.isEmpty { return .unhealthy(reason: "observers-missing") }
        return .healthy
    }

    /// Registers the reconfiguration callback again (after a session switch: remove, then add) and
    /// the wake observer if it is missing. Wake itself is already handled by that observer.
    @discardableResult
    public func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        guard isRunning else { return true }
        if trigger == .session { removeReconfigurationCallback() }
        registerReconfigurationCallback()
        if tokens.isEmpty {
            tokens.append(NSWorkspace.shared.notificationCenter.addMainObserver(forName: NSWorkspace.didWakeNotification) { [weak self] in
                self?.noteTopologyEvent()
            })
        }
        if trigger == .session { noteTopologyEvent() } // screens may differ in this session
        return callbackRegistered
    }
}
