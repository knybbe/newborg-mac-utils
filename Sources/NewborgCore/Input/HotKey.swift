import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut via Carbon `RegisterEventHotKey` (public, no Input Monitoring needed).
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

    static let keyNames: [UInt32: String] = {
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

    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextId: UInt32 = 1
    private static var handlerInstalled = false

    private var ref: EventHotKeyRef?
    private let id: UInt32

    public init?(_ combo: Combo, handler: @escaping () -> Void) {
        HotKey.installHandlerIfNeeded()
        id = HotKey.nextId
        HotKey.nextId += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E424755) /* 'NBGU' */, id: id)
        var r: EventHotKeyRef?
        guard RegisterEventHotKey(combo.keyCode, combo.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &r) == noErr, let r else { return nil }
        ref = r
        HotKey.handlers[id] = handler
    }

    deinit { unregister() }

    public func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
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
            if let h = HotKey.handlers[hk.id] { DispatchQueue.main.async(execute: h) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
