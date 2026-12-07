import Carbon.HIToolbox
import DisplaysModule
import NewborgCore
import SnapModule
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general, windowMenu, snap, displays, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .windowMenu: return "Window Menu"
        case .snap: return "Snap"
        case .displays: return "Displays"
        case .about: return "About & Updates"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .windowMenu: return "menubar.rectangle"
        case .snap: return "rectangle.split.3x1"
        case .displays: return "display.2"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State var tab: SettingsTab
    /// Offscreen previews pass a SnapModule backed by a seeded temp store; nil = the app's own.
    let snapOverride: SnapModule?

    init(model: AppModel, initialTab: SettingsTab, snap: SnapModule? = nil) {
        self.model = model
        _tab = State(initialValue: initialTab)
        snapOverride = snap
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: $tab) { t in
                Label(t.title, systemImage: t.symbol).tag(t)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 190, max: 240)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(tab.title).font(.system(.title2, design: .rounded).weight(.bold))
                    switch tab {
                    case .general: GeneralSettings(model: model)
                    case .windowMenu: WindowMenuSettings(model: model)
                    case .snap: SnapSettings(model: model, snap: snapOverride ?? model.snap)
                    case .displays: DisplaysSettings(displays: model.displays)
                    case .about: AboutSettings()
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: General

struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings = SettingsStore.shared
    @ObservedObject var permissions = Permissions.shared

    var body: some View {
        if let e = settings.loadError {
            PermissionBanner(text: e, button: "Use These Settings") { settings.repair() }
        }
        Card {
            SectionTitle("Features", symbol: "square.grid.2x2")
            ForEach(model.modules, id: \.id) { m in
                Toggle(isOn: model.binding(for: m.id)) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: m.symbol).frame(width: 22).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.title).font(.body.weight(.semibold))
                            Text(m.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    // Fill the row so every switch lines up on the right edge.
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                if m.id != model.modules.last?.id { Divider() }
            }
        }
        KeyboardSettings(caps2ctrl: model.caps2ctrl)
        Card {
            SectionTitle("Permissions", symbol: "lock.shield")
            PermissionRow(title: "Accessibility", detail: "Move windows and read menus.", granted: permissions.accessibility,
                          action: { permissions.requestAccessibility() }, open: { permissions.openAccessibilitySettings() },
                          clearStale: { permissions.clearStaleAccessibilityGrant() })
            Divider()
            PermissionRow(title: "Screen Recording", detail: "Only for window screenshots. Nothing is saved or uploaded.", granted: permissions.screenRecording,
                          action: { permissions.requestScreenRecording() }, open: { permissions.openSettings(.screenRecording) },
                          clearStale: { permissions.clearStaleScreenRecordingGrant() }, clearStaleTitle: "Reset & re-grant")
        }
        Card {
            SectionTitle("Feedback", symbol: "speaker.wave.2")
            Toggle("Play sounds after resizing and capturing", isOn: $settings.settings.playSounds)
        }
    }
}

struct KeyboardSettings: View {
    @ObservedObject var caps2ctrl: Caps2CtrlController

    var body: some View {
        Card {
            SectionTitle("Keyboard", symbol: "keyboard")
            Toggle(isOn: Binding(get: { caps2ctrl.isOn }, set: { caps2ctrl.setEnabled($0) })) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "capslock").frame(width: 22).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Caps2Ctrl").font(.body.weight(.semibold))
                        Text("Make Caps Lock work as Control on your keyboards. Uses the same setting as System Settings › Keyboard › Modifier Keys.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if let note = caps2ctrl.note {
                            // Under the description, aligned with the title.
                            Text(note).font(.caption)
                                .foregroundStyle((caps2ctrl.status?.failed ?? 0) > 0 ? Color.orange : Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .disabled(caps2ctrl.busy)
        }
        .onAppear { caps2ctrl.refresh(); caps2ctrl.startObserving() }
        .onDisappear { caps2ctrl.stopObserving() }
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void
    let open: () -> Void
    var clearStale: (() -> Void)? = nil
    var clearStaleTitle: String = "Clear Stale Grant"

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if granted {
                StatusBadge("Allowed", color: .green)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 6) {
                        Button("Allow…", action: action)
                        Button("Open Settings", action: open).buttonStyle(.borderless)
                    }
                    if let clearStale {
                        Button(clearStaleTitle, action: clearStale).buttonStyle(.borderless).font(.caption)
                    }
                }
            }
        }
    }
}

// MARK: Window Menu

struct WindowMenuSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings = SettingsStore.shared

    static let choices: [HotKey.Combo] = [
        .controlOptionM,
        HotKey.Combo(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
        HotKey.Combo(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey | cmdKey)),
    ]

    var body: some View {
        Card {
            SectionTitle("Window Menu", symbol: "menubar.rectangle")
            Toggle("Enabled", isOn: model.binding(for: "windowMenu"))
            Picker("Shortcut", selection: $settings.settings.menuHotKey) {
                ForEach(Self.choices, id: \.label) { Text($0.label).tag($0) }
            }
            .frame(maxWidth: 260)
            if !model.windowMenu.hotKeyAvailable {
                Text("Shortcut in use — pick another.").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

extension HotKey.Combo: Hashable {
    public func hash(into h: inout Hasher) { h.combine(keyCode); h.combine(modifiers) }
}

// MARK: Snap

struct SnapSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var snap: SnapModule
    @ObservedObject var settings = SettingsStore.shared
    @State private var note: GridRowNote?
    @State private var pendingPaste: PendingGridPaste?

    var body: some View {
        Card {
            SectionTitle("Snapping", symbol: "hand.draw")
            Picker("Hold while dragging", selection: $settings.settings.snapModifier) {
                ForEach(SnapModifier.allCases) { Text($0.label).tag($0) }
            }
            .frame(maxWidth: 300)
            Toggle("Show the size of the target zone", isOn: $settings.settings.showSnapDimensions)

        }
        Card {
            SectionTitle("Layouts", symbol: "rectangle.split.3x1")

            if let e = snap.store.loadError { Text(e).font(.caption).foregroundStyle(.orange) }
            ForEach(snap.displays, id: \.displayId) { d in
                Divider()
                connectedRow(d)
            }
            let inactive = snap.inactiveDisplays
            if !inactive.isEmpty {
                Divider()
                Text("Saved screens that aren’t connected")
                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                    .accessibilityAddTraits(.isHeader)
                ForEach(inactive) { i in
                    inactiveRow(i)
                    if i.id != inactive.last?.id { Divider().opacity(0.5) }
                }
            }
            Divider()
            HStack {
                Button("Import…") { snap.importLayouts() }
                Button("Export All…") { snap.exportAll() }
                    .disabled(snap.store.library.document.layouts.isEmpty)
            }
        }
        .sheet(item: $pendingPaste) { p in
            PasteGridSheet(plan: p.plan, onApply: {
                pendingPaste = nil
                show(snap.applyGridPlan(p.plan), on: p.rowId)
            }, onCancel: { pendingPaste = nil })
        }
    }

    private func connectedRow(_ d: DisplayInfo) -> some View {
        let rowId = "connected-\(d.displayId)"
        let layout = snap.activeLayout(for: d)
        var reasons: [String] = []
        if layout != nil {
            for (other, why) in snap.incompatibleReasons(from: d) { reasons.append("Can’t copy to \(other.name): \(why).") }
        }
        return ConnectedScreenRow(
            display: d, layout: layout, status: snap.layoutStatus(for: d), reasons: reasons,
            targets: snap.copyTargets(from: d), note: noteText(for: rowId), showsUndo: showsUndo(for: rowId),
            onEdit: { snap.editLayout(on: d) },
            onCopy: { t in show(snap.copyGrid(from: d, to: t), on: rowId) },
            onCopyGrid: { show(snap.copyGridToClipboard(from: d), on: rowId) },
            onPaste: {
                do {
                    let plan = try snap.pasteGridPlan(onto: d)
                    note = nil
                    pendingPaste = PendingGridPaste(plan: plan, rowId: rowId)
                } catch {
                    show(.error((error as? LocalizedError)?.errorDescription ?? "Couldn’t read the clipboard."), on: rowId)
                }
            },
            onUndo: { show(snap.undoLastGridChange(), on: rowId) })
    }

    private func inactiveRow(_ i: InactiveDisplay) -> some View {
        let rowId = "inactive-\(i.layout.id.uuidString)"
        return InactiveScreenRow(
            inactive: i, targets: snap.copyTargets(forInactive: i),
            unavailableReason: snap.copyUnavailableReason(forInactive: i),
            note: noteText(for: rowId), showsUndo: showsUndo(for: rowId),
            onCopy: { t in show(snap.copyInactive(i, to: t), on: rowId) },
            onCopyGrid: { show(snap.copyGridToClipboard(inactive: i), on: rowId) },
            onUndo: { show(snap.undoLastGridChange(), on: rowId) })
    }

    private func show(_ m: GridMessage, on rowId: String) {
        note = GridRowNote(rowId: rowId, message: m, undoLayoutId: m.offersUndo ? snap.pendingUndo?.addedLayoutId : nil)
    }

    private func noteText(for rowId: String) -> GridMessage? {
        guard let note, note.rowId == rowId else { return nil }
        return note.message
    }

    /// Undo only while the change this note describes is still the pending one.
    private func showsUndo(for rowId: String) -> Bool {
        guard let note, note.rowId == rowId, let id = note.undoLayoutId else { return false }
        return snap.pendingUndo?.addedLayoutId == id
    }
}

// MARK: Displays

struct DisplaysSettings: View {
    @ObservedObject var displays: DisplaysModule
    @State private var upper: CGDirectDisplayID?
    @State private var lower: CGDirectDisplayID?
    @State private var copied = false

    var body: some View {
        Card {
            SectionTitle("Your Duo screens", symbol: "display.2")
            Text("Connect both Duo screens, press Identify, then tell Newborg which letter is on the upper screen. You only do this once.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if displays.externals.count < 2 {
                Text("Newborg sees \(displays.externals.count) external screen\(displays.externals.count == 1 ? "" : "s"). Connect both Duo screens to set them up.")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button("Identify Screens") { displays.identifyScreens() }.disabled(displays.externals.isEmpty)
                Spacer()
            }
            Picker("Upper screen", selection: $upper) {
                Text("Choose…").tag(CGDirectDisplayID?.none)
                ForEach(displays.externals, id: \.displayId) { e in Text("\(displays.identifyLabel(for: e)) · \(e.name)").tag(Optional(e.displayId)) }
            }
            Picker("Lower screen", selection: $lower) {
                Text("Choose…").tag(CGDirectDisplayID?.none)
                ForEach(displays.externals, id: \.displayId) { e in Text("\(displays.identifyLabel(for: e)) · \(e.name)").tag(Optional(e.displayId)) }
            }
            HStack {
                Button("Save Duo Screens") {
                    if let u = displays.externals.first(where: { $0.displayId == upper }), let l = displays.externals.first(where: { $0.displayId == lower }) {
                        displays.enroll(upper: u, lower: l)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(upper == nil || lower == nil || upper == lower)
                if displays.profiles.enrollment != nil {
                    Button("Forget") { displays.forgetEnrollment() }
                }
            }
            if let s = displays.status { Text(s).font(.caption).foregroundStyle(.secondary) }
        }
        Card {
            SectionTitle("Automatic restore", symbol: "arrow.triangle.2.circlepath")
            Toggle("Restore my last arrangement when the Duo connects", isOn: $displays.profiles.autoRestore)
            Text("Newborg can’t see which side of the Duo a cable is in or how the screens stand on the desk. It remembers the arrangement you last kept for each set of screens, and asks when it isn’t sure.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Card {
            SectionTitle("Top Strip", symbol: "rectangle.tophalf.inset.filled")
            HStack {
                Text("Horizontal offset")
                Slider(value: Binding(get: { Double(displays.profiles.topStripOffset) },
                                      set: { displays.profiles.topStripOffset = Int($0.rounded()) }), in: -600...600, step: 10)
                Text(verbatim: "\(displays.profiles.topStripOffset) pt").monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            Text("Top Strip uses only the upper screen. macOS has no public way for apps to switch one screen off, so switch off or unplug the lower screen yourself.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Card {
            SectionTitle("Troubleshooting", symbol: "stethoscope")
            HStack {
                Button(copied ? "Copied" : "Copy Display Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(displays.diagnostics(), forType: .string)
                    copied = true
                }
                Button("Open Displays Settings") { Permissions.shared.openSettings(.displays) }.buttonStyle(.borderless)
            }
            Text("Diagnostics stay on your Mac and leave out serial numbers.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: About

struct AboutSettings: View {
    @State private var checking = false
    @State private var result: UpdateCheckResult?

    var body: some View {
        Card {
            HStack(spacing: 14) {
                AppGlyph(size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Newborg Mac Utils").font(.system(.title3, design: .rounded).weight(.bold))
                    Text("Version \(Updater.currentVersion)").foregroundStyle(.secondary)
                    Text("MIT licence · by Kim Nyberg").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        Card {
            SectionTitle("Updates", symbol: "arrow.down.circle")
            HStack {
                Button(checking ? "Checking…" : "Check for Updates") {
                    checking = true
                    Task {
                        let r = await Updater.check()
                        await MainActor.run { result = r; checking = false }
                    }
                }
                .disabled(checking)
            }
            if let result { UpdateResultView(result: result) }
        }
        Card {
            SectionTitle("Diagnostics", symbol: "stethoscope")
            Button("Open Logs Folder") {
                if let dir = DiagnosticsLog.shared.ensureDirectory() { NSWorkspace.shared.open(dir) }
            }
            Text("Crash and hang reports stay on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct UpdateResultView: View {
    let result: UpdateCheckResult
    @State private var busy = false
    @State private var status: String?
    var body: some View {
        switch result {
        case .upToDate(let v): Label("Up to date (\(v)).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let m): Label(m, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .needsNewerMacOS(let m): Label("Needs macOS \(m.minimumMacOS)+.", systemImage: "info.circle")
        case .available(let m):
            VStack(alignment: .leading, spacing: 6) {
                Text("\(m.version) available").font(.headline)
                Text(m.releaseNotes).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                HStack {
                    Button(busy ? "Preparing…" : "Download") {
                        busy = true; status = nil
                        Task {
                            do {
                                let dmg = try await UpdateArtifact.downloadAndPrepare(manifest: m)
                                let app = try UpdateArtifact.stageApp(fromDMG: dmg)
                                await MainActor.run {
                                    status = "Ready — drag to Applications."
                                    busy = false
                                    NSWorkspace.shared.activateFileViewerSelecting([app])
                                }
                            } catch {
                                await MainActor.run {
                                    status = (error as? UpdateArtifact.Error).map {
                                        switch $0 {
                                        case .checksumMismatch: return "Checksum mismatch — download discarded."
                                        case .clearQuarantineFailed: return "Couldn’t clear quarantine."
                                        case .downloadFailed(let s): return s
                                        case .notAFile: return "Missing file."
                                        }
                                    } ?? error.localizedDescription
                                    busy = false
                                }
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    Button("Browser") { NSWorkspace.shared.open(m.dmgURL) }.buttonStyle(.borderless)
                        .help("Browser downloads keep quarantine; use: xattr -d com.apple.quarantine ~/Downloads/NewborgMacUtils-*.dmg")
                }
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                Text("Browser downloads: xattr -d com.apple.quarantine ~/Downloads/NewborgMacUtils-*.dmg")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}
