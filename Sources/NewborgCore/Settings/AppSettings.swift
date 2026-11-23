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

/// Caps2Ctrl preferences (`settings.json` → `caps2ctrl`). The keyboard mappings themselves live in
/// the system preference; this only says whether Newborg keeps applying them.
public struct Caps2CtrlSettings: Codable, Equatable, Sendable {
    /// True after the user turned Caps2Ctrl on in Newborg, false after they turned it off. Only
    /// while true does Newborg apply it at launch and to newly connected keyboards.
    public var autoApply = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoApply = try c.decodeIfPresent(Bool.self, forKey: .autoApply) ?? false
    }

    private enum CodingKeys: String, CodingKey { case autoApply }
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
    public var caps2ctrl = Caps2CtrlSettings()

    public init() {}

    /// Missing keys take their defaults, so a `settings.json` from an older version (without a
    /// newer key such as `caps2ctrl`) still loads instead of being reported as unreadable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? d.schemaVersion
        enabledModules = try c.decodeIfPresent([String: Bool].self, forKey: .enabledModules) ?? d.enabledModules
        snapModifier = try c.decodeIfPresent(SnapModifier.self, forKey: .snapModifier) ?? d.snapModifier
        menuHotKey = try c.decodeIfPresent(HotKey.Combo.self, forKey: .menuHotKey) ?? d.menuHotKey
        playSounds = try c.decodeIfPresent(Bool.self, forKey: .playSounds) ?? d.playSounds
        showSnapDimensions = try c.decodeIfPresent(Bool.self, forKey: .showSnapDimensions) ?? d.showSnapDimensions
        onboardingCompleted = try c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? d.onboardingCompleted
        caps2ctrl = try c.decodeIfPresent(Caps2CtrlSettings.self, forKey: .caps2ctrl) ?? d.caps2ctrl
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, enabledModules, snapModifier, menuHotKey, playSounds, showSnapDimensions, onboardingCompleted, caps2ctrl
    }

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
