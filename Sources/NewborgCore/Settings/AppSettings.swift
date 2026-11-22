import AppKit
import Combine

public enum SnapModifier: String, Codable, CaseIterable, Sendable, Identifiable {
    case shift, option, control, command
    public var id: String { rawValue }
    public var flag: NSEvent.ModifierFlags {
        switch self { case .shift: return .shift; case .option: return .option; case .control: return .control; case .command: return .command }
    }
    public var label: String {
        switch self { case .shift: return "⇧ Shift"; case .option: return "⌥ Option"; case .control: return "⌃ Control"; case .command: return "⌘ Command" }
    }
}

/// `settings.json`.
public struct AppSettings: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var enabledModules: [String: Bool] = ["screenshot": true, "windowMenu": true, "snap": true, "displays": true]
    public var snapModifier: SnapModifier = .shift
    public var menuHotKey: HotKey.Combo = .controlOptionM
    public var playSounds = true
    public var showSnapDimensions = true
    public var onboardingCompleted = false

    public init() {}

    public func isEnabled(_ module: String) -> Bool { enabledModules[module] ?? true }
}

/// Observable settings persisted atomically under Application Support.
@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    @Published public var settings: AppSettings {
        didSet { if settings != oldValue { save() } }
    }
    @Published public private(set) var loadError: String?

    private let store: JSONFileStore<AppSettings>

    public init(directory: URL = JSONFileStore<AppSettings>.supportDirectory()) {
        store = JSONFileStore(url: directory.appendingPathComponent("settings.json"))
        do {
            settings = try store.load() ?? AppSettings()
        } catch {
            // Keep the broken file untouched; run on the last good copy or defaults.
            settings = (try? store.loadLastKnownGood()) ?? AppSettings()
            loadError = "Your settings file couldn’t be read, so Newborg is using the last good copy. The original file was left as it is."
        }
    }

    private func save() {
        guard loadError == nil else { return }
        try? store.save(settings)
    }

    /// Explicit user action after a load error: overwrite the broken file with current settings.
    public func repair() {
        loadError = nil
        save()
    }
}
