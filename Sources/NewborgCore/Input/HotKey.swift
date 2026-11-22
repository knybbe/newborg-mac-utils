import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut via Carbon `RegisterEventHotKey` (public, no Input Monitoring needed).
@MainActor
public final class HotKey {
    public struct Combo: Codable, Equatable, Sendable {
        public var keyCode: UInt32
        public var modifiers: UInt32 // Carbon modifier mask (cmdKey, optionKey, controlKey, shiftKey)
        public init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }

        /// ⌃⌥M — the Window Menu default.
        public static let controlOptionM = Combo(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey))

        public var label: String {
            var s = ""
            if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
            if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
            if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
            if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
            return s + (HotKey.keyNames[keyCode] ?? "?")
        }
    }

    nonisolated static let keyNames: [UInt32: String] = {
        var m: [UInt32: String] = [:]
        let letters: [(Int, String)] = [(kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"), (kVK_ANSI_E, "E"),
            (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"), (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"), (kVK_ANSI_K, "K"),
            (kVK_ANSI_L, "L"), (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"), (kVK_ANSI_P, "P"), (kVK_ANSI_Q, "Q"),
            (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"), (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"),
            (kVK_ANSI_X, "X"), (kVK_ANSI_Y, "Y"), (kVK_ANSI_Z, "Z"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"),
            (kVK_ANSI_4, "4"), (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"),
            (kVK_ANSI_0, "0"), (kVK_Space, "Space")]
        for (k, n) in letters { m[UInt32(k)] = n }
        return m
    }()

    /// Handlers by hot-key id. Main actor only; the Carbon callback hops here via `runOnMain`.
    private static var handlers: [UInt32: @MainActor () -> Void] = [:]
    private static var nextId: UInt32 = 1
    private static var handlerInstalled = false

    /// `EventHotKeyRef` bit pattern (0 = not registered). Stored as an integer so the nonisolated
    /// `deinit` may read it.
    private var refBits: UInt = 0
    private let id: UInt32
    private let combo: Combo
    private var token: HookToken?
    /// Called on the main actor whenever registration succeeds or fails (initially and on retries).
    public var onRegistrationChange: (@MainActor (Bool) -> Void)?

    public var isRegistered: Bool { refBits != 0 }

    /// Registers `combo`. If registration fails, `HookSupervisor` retries with backoff until it
    /// succeeds or `unregister()` is called; `isRegistered` tells the current state.
    public init(_ combo: Combo, handler: @escaping @MainActor () -> Void) {
        HotKey.installHandlerIfNeeded()
        self.combo = combo
        id = HotKey.nextId
        HotKey.nextId += 1
        HotKey.handlers[id] = handler
        let ok = register()
        token = HookSupervisor.shared.register(self)
        // `wantsTimerChecks` needs `token`; start the retry timer for a failed registration.
        if !ok { HookSupervisor.shared.hookStateChanged() }
    }

    deinit {
        // Normally `unregister()` already ran. Otherwise hop to the main actor with plain values.
        let bits = refBits, id = self.id
        runOnMain {
            if let ref = EventHotKeyRef(bitPattern: bits) { UnregisterEventHotKey(ref) }
            HotKey.handlers[id] = nil
        }
    }

    private func register() -> Bool {
        guard refBits == 0 else { return true }
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E424755) /* 'NBGU' */, id: id)
        var r: EventHotKeyRef?
        guard RegisterEventHotKey(combo.keyCode, combo.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &r) == noErr,
              let r else { return false }
        refBits = UInt(bitPattern: r)
        return true
    }

    public func unregister() {
        HookSupervisor.shared.unregister(token)
        token = nil
        if let ref = EventHotKeyRef(bitPattern: refBits) { UnregisterEventHotKey(ref) }
        refBits = 0
        HotKey.handlers[id] = nil
    }

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            // Handlers always ran on a later main-queue turn, outside the Carbon callback.
            asyncOnMain { HotKey.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

extension HotKey: SupervisedHook {
    public var hookName: String { "hotkey-\(id)" }
    /// Carbon hot keys do not die silently once registered; only a failed registration needs the
    /// timer's retries. Wake / session / screen passes still check every hot key.
    public var wantsTimerChecks: Bool { token != nil && !isRegistered }

    public func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        guard token != nil else { return .healthy } // unregistered on purpose
        return isRegistered ? .healthy : .unhealthy(reason: "not-registered")
    }

    @discardableResult
    public func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        let ok = register()
        if ok { onRegistrationChange?(true) }
        return ok
    }
}
