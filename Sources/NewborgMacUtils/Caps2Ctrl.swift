import Combine
import CoreFoundation
import Foundation
import IOKit
import NewborgCore
import os

// Caps2Ctrl, app side. The merge logic and the engine are in NewborgCore
// (Input/ModifierMapping.swift, Input/Caps2CtrlEngine.swift); this file holds the side effects:
// IORegistry keyboard discovery, the -currentHost global preference, `hidutil`, and the
// keyboard-attach notification that exists only while auto-apply is on.

private let caps2ctrlLog = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "caps2ctrl")

// MARK: Keyboard discovery (IORegistry only — no IOHIDManagerOpen, so no Input Monitoring prompt)

enum KeyboardRegistry {
    static let classes = ["IOHIDDevice", "IOHIDInterface"]

    /// `<class>` with PrimaryUsagePage 1 / PrimaryUsage 6. The properties are re-checked in code,
    /// so a family that ignores the property match costs only extra callbacks, never wrong results.
    static func matching(_ cls: String) -> CFDictionary? {
        guard let cf = IOServiceMatching(cls) else { return nil }
        let d = cf as NSMutableDictionary
        d["IOPropertyMatch"] = ["PrimaryUsagePage": 1, "PrimaryUsage": 6] as NSDictionary
        return (d as NSDictionary) as CFDictionary
    }

    static func connectedKeyboards() -> [KeyboardID] {
        var found: [KeyboardID] = []
        for cls in classes {
            guard let m = matching(cls) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, m, &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            while case let s = IOIteratorNext(iterator), s != 0 {
                defer { IOObjectRelease(s) }
                if let kb = keyboard(s) { found.append(kb) }
            }
        }
        return ModifierMapping.uniqueKeyboards(found)
    }

    static func keyboard(_ service: io_service_t) -> KeyboardID? {
        func int(_ key: String) -> Int? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
        }
        return ModifierMapping.keyboard(primaryUsagePage: int("PrimaryUsagePage"), primaryUsage: int("PrimaryUsage"),
                                        vendorID: int("VendorID"), productID: int("ProductID"))
    }
}

// MARK: Live system

struct LiveModifierMappingSystem: ModifierMappingSystem {
    func connectedKeyboards() -> [KeyboardID] { KeyboardRegistry.connectedKeyboards() }

    func storedMapping(for keyboard: KeyboardID) -> StoredModifierMapping {
        _ = CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let value: CFPropertyList? = CFPreferencesCopyValue(keyboard.preferenceKey as CFString, kCFPreferencesAnyApplication,
                                                            kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return ModifierMapping.stored(fromPreference: value)
    }

    func setStoredMapping(_ pairs: [ModifierPair]?, for keyboard: KeyboardID) -> Bool {
        let value: CFPropertyList? = pairs.map { ModifierMapping.preferenceValue($0) }
        CFPreferencesSetValue(keyboard.preferenceKey as CFString, value, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let ok = CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        if !ok { caps2ctrlLog.error("Could not save the modifier mapping for keyboard \(keyboard.description, privacy: .public)") }
        return ok
    }

    func activate(_ pairs: [ModifierPair], on keyboard: KeyboardID) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        p.arguments = ModifierMapping.hidutilArguments(for: keyboard, pairs: pairs)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            caps2ctrlLog.error("hidutil could not run: \(error.localizedDescription, privacy: .public)")
            return false
        }
        if p.terminationStatus != 0 {
            caps2ctrlLog.error("hidutil exited \(p.terminationStatus, privacy: .public) for keyboard \(keyboard.description, privacy: .public)")
        }
        return p.terminationStatus == 0
    }
}

// MARK: Keyboard attach notification

/// `kIOFirstMatchNotification` for keyboards, delivered on `queue`. Exists only while auto-apply
/// is on. Create, start and stop it on `queue`.
final class KeyboardAttachWatcher: @unchecked Sendable {
    private let queue: DispatchQueue
    private let onAttach: @Sendable () -> Void
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var retainedSelf: Unmanaged<KeyboardAttachWatcher>?

    init(queue: DispatchQueue, onAttach: @escaping @Sendable () -> Void) {
        self.queue = queue
        self.onAttach = onAttach
    }

    func start() {
        guard port == nil, let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(p, queue)
        port = p
        let me = Unmanaged.passRetained(self)
        retainedSelf = me
        for cls in KeyboardRegistry.classes {
            guard let m = KeyboardRegistry.matching(cls) else { continue }
            var it: io_iterator_t = 0
            let kr = IOServiceAddMatchingNotification(p, kIOFirstMatchNotification, m, { refcon, iterator in
                // Drain to re-arm; only react when a matching keyboard really arrived.
                guard KeyboardAttachWatcher.drain(iterator), let refcon else { return }
                Unmanaged<KeyboardAttachWatcher>.fromOpaque(refcon).takeUnretainedValue().onAttach()
            }, me.toOpaque(), &it)
            guard kr == KERN_SUCCESS else { continue }
            // The first drain arms the notification and lists keyboards already present (ignored).
            _ = Self.drain(it)
            iterators.append(it)
        }
    }

    func stop() {
        for it in iterators { IOObjectRelease(it) }
        iterators = []
        if let p = port { IONotificationPortDestroy(p) }
        port = nil
        retainedSelf?.release()
        retainedSelf = nil
    }

    /// Releases every service in `iterator`; true when one of them is a keyboard.
    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var any = false
        while case let s = IOIteratorNext(iterator), s != 0 {
            if KeyboardRegistry.keyboard(s) != nil { any = true }
            IOObjectRelease(s)
        }
        return any
    }
}

// MARK: Worker (serial queue; all blocking work happens here)

final class Caps2CtrlWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fi.iki.kny.NewborgMacUtils.caps2ctrl")
    private let engine: Caps2CtrlEngine
    /// Called on `queue` with the status after an automatic apply or a keyboard-attach refresh.
    private let onAutoApplied: @Sendable (Caps2CtrlStatus) -> Void
    // Confined to `queue`.
    private var watcher: KeyboardAttachWatcher?
    /// Only while Settings → General is visible: re-read the status when a keyboard connects.
    private var refreshWatcher: KeyboardAttachWatcher?
    private var applyScheduled = false

    init(engine: Caps2CtrlEngine, onAutoApplied: @escaping @Sendable (Caps2CtrlStatus) -> Void) {
        self.engine = engine
        self.onAutoApplied = onAutoApplied
    }

    func status(_ done: @escaping @Sendable (Caps2CtrlStatus) -> Void) {
        queue.async(qos: .userInitiated) { [engine] in done(engine.status()) }
    }

    func enable(qos: DispatchQoS = .userInitiated, _ done: @escaping @Sendable (Caps2CtrlStatus) -> Void) {
        queue.async(qos: qos) { [engine] in done(engine.enable()) }
    }

    func disable(_ done: @escaping @Sendable (Caps2CtrlStatus) -> Void) {
        queue.async(qos: .userInitiated) { [engine] in done(engine.disable()) }
    }

    func startWatching() {
        queue.async(qos: .background) { [self] in
            guard watcher == nil else { return }
            let w = KeyboardAttachWatcher(queue: queue) { [weak self] in self?.scheduleAutoApply() }
            w.start()
            watcher = w
        }
    }

    /// While the Keyboard section is on screen: a keyboard connecting re-reads the status (no writes).
    func startRefreshWatching() {
        queue.async(qos: .utility) { [self] in
            guard refreshWatcher == nil else { return }
            let w = KeyboardAttachWatcher(queue: queue) { [weak self] in
                guard let self else { return }
                // Let the device settle, then read only.
                self.queue.asyncAfter(deadline: .now() + 1.0, qos: .utility) { [self] in
                    guard refreshWatcher != nil else { return }
                    onAutoApplied(engine.status())
                }
            }
            w.start()
            refreshWatcher = w
        }
    }

    func stopRefreshWatching() {
        queue.async(qos: .utility) { [self] in
            refreshWatcher?.stop()
            refreshWatcher = nil
        }
    }

    func stopWatching() {
        queue.async(qos: .userInitiated) { [self] in
            watcher?.stop()
            watcher = nil
        }
    }

    /// Called on `queue`. A keyboard attach often reports several HID services; apply once, after
    /// the device has settled.
    private func scheduleAutoApply() {
        guard !applyScheduled else { return }
        applyScheduled = true
        queue.asyncAfter(deadline: .now() + 1.5, qos: .background) { [self] in
            applyScheduled = false
            guard watcher != nil else { return } // turned off meanwhile
            let s = engine.enable()
            caps2ctrlLog.notice("Caps2Ctrl applied after keyboard attach: \(s.on, privacy: .public) of \(s.connected, privacy: .public)")
            onAutoApplied(s)
        }
    }
}

// MARK: Controller (main actor, drives the Settings toggle)

@MainActor
final class Caps2CtrlController: ObservableObject {
    /// Last status read from the system; nil until the General tab first appears.
    @Published private(set) var status: Caps2CtrlStatus?
    @Published private(set) var busy = false
    /// The value the user just picked, shown while the change is applied.
    @Published private var target: Bool?

    private let settings: SettingsStore
    private var worker: Caps2CtrlWorker!
    private var generation = 0

    init(settings: SettingsStore,
         engine: Caps2CtrlEngine = Caps2CtrlEngine(system: LiveModifierMappingSystem(), stash: UserDefaultsCaps2CtrlStash())) {
        self.settings = settings
        worker = Caps2CtrlWorker(engine: engine) { s in
            runOnMain { self.status = s }
        }
    }

    var isOn: Bool { target ?? status?.isOn ?? false }

    var note: String? { busy ? nil : status?.note }

    /// Settings → General appeared / disappeared: watch for keyboards connecting only meanwhile.
    func startObserving() { worker.startRefreshWatching() }
    func stopObserving() { worker.stopRefreshWatching() }

    /// Reads the connected keyboards' mappings (cheap); called when the General tab appears.
    func refresh() {
        let g = generation
        worker.status { s in
            runOnMain {
                // A toggle started after this read supersedes it.
                guard self.generation == g else { return }
                self.status = s
            }
        }
    }

    /// The Settings toggle.
    func setEnabled(_ on: Bool) {
        settings.settings.caps2ctrl.autoApply = on
        generation += 1
        let g = generation
        target = on
        busy = true
        let done: @Sendable (Caps2CtrlStatus) -> Void = { s in
            runOnMain {
                guard self.generation == g else { return }
                self.status = s
                self.target = nil
                self.busy = false
            }
        }
        if on {
            worker.enable(done)
            worker.startWatching()
        } else {
            worker.stopWatching()
            worker.disable(done)
        }
    }

    /// Launch path, called after the app is ready and only when auto-apply is on: apply to
    /// keyboards lacking Caps2Ctrl and watch for new ones, at background QoS.
    func startAutoApply() {
        guard settings.settings.caps2ctrl.autoApply else { return }
        worker.enable(qos: .background) { s in runOnMain { self.status = s } }
        worker.startWatching()
    }
}
