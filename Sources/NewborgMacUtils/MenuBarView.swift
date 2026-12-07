import AppKit
import DisplaysModule
import NewborgCore
import ScreenshotModule
import SnapModule
import SwiftUI

enum PopoverTab: String, CaseIterable, Identifiable {
    case screenshot, snap, displays
    var id: String { rawValue }
    var title: String { switch self { case .screenshot: return "Screenshot"; case .snap: return "Snap"; case .displays: return "Displays" } }
    var symbol: String { switch self { case .screenshot: return "camera.viewfinder"; case .snap: return "rectangle.split.3x1"; case .displays: return "display.2" } }
    var moduleId: String { switch self { case .screenshot: return "screenshot"; case .snap: return "snap"; case .displays: return "displays" } }
}

struct MenuBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var permissions = Permissions.shared
    @ObservedObject private var settings = SettingsStore.shared
    let openSettings: (SettingsTab) -> Void
    let quit: () -> Void
    @AppStorage("popoverTab") private var tab: PopoverTab = .screenshot

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !permissions.accessibility {
                PermissionBanner(
                    text: "Accessibility required.",
                    button: "Open Settings",
                    secondary: "Clear Stale Grant",
                    action: { permissions.openAccessibilitySettings() },
                    secondaryAction: { permissions.clearStaleAccessibilityGrant() })
            }
            Toggle(isOn: model.binding(for: "windowMenu")) {
                Label("Window Menu", systemImage: "menubar.rectangle")
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            Picker("", selection: $tab) {
                ForEach(PopoverTab.allCases) { t in Label(t.title, systemImage: t.symbol).tag(t) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ViewThatFits(in: .vertical) {
                panel
                ScrollView { panel }
            }
            .frame(maxHeight: PopoverSizing.maxPanelHeight(screenVisibleHeight: NSScreen.main?.visibleFrame.height))
            footer
        }
        .padding(14)
        .frame(width: 380)
    }

    /// Sized to its content; ViewThatFits only falls back to a ScrollView when the panel is taller
    /// than the screen allows (see PopoverSizing).
    private var panel: some View {
        Group {
            if !model.settings.settings.isEnabled(tab.moduleId) {
                DisabledCard(title: tab.title) { model.setEnabled(tab.moduleId, true) }
            } else {
                switch tab {
                case .screenshot: ScreenshotPanel(module: model.screenshot)
                case .snap: SnapPanel(snap: model.snap, openSettings: { openSettings(.snap) })
                case .displays: DisplaysPanel(displays: model.displays, openSettings: { openSettings(.displays) })
                }
            }
        }
        .padding(.bottom, 4)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppGlyph(size: 28)
            Text("Newborg Mac Utils").font(.system(.headline, design: .rounded))
            Spacer()
            Button { openSettings(.general) } label: { Image(systemName: "gearshape").font(.system(size: 15)) }
                .buttonStyle(.borderless)
                .help("Settings")
                .accessibilityLabel("Settings")
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Quit") { quit() }.buttonStyle(.borderless).keyboardShortcut("q")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

struct AppGlyph: View {
    let size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.004, green: 0.604, blue: 0.922), Color(red: 0, green: 0.388, blue: 0.639)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                Grid(horizontalSpacing: size * 0.07, verticalSpacing: size * 0.07) {
                    GridRow {
                        RoundedRectangle(cornerRadius: size * 0.06).fill(.white)
                        RoundedRectangle(cornerRadius: size * 0.06).fill(.white.opacity(0.55))
                    }
                    GridRow {
                        RoundedRectangle(cornerRadius: size * 0.06).fill(.white.opacity(0.55))
                        RoundedRectangle(cornerRadius: size * 0.06).fill(.white.opacity(0.55))
                    }
                }
                .padding(size * 0.2))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct PermissionBanner: View {
    let text: String
    var detail: String? = nil
    let button: String
    var secondary: String? = nil
    let action: () -> Void
    var secondaryAction: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(button, action: action).controlSize(.small).buttonStyle(.borderedProminent)
                if let secondary, let secondaryAction {
                    Button(secondary, action: secondaryAction).controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

struct DisabledCard: View {
    let title: String
    let enable: () -> Void
    var body: some View {
        Card {
            Text("\(title) is off").font(.headline)
            Button("Turn On", action: enable).buttonStyle(.borderedProminent)
        }
    }
}

// MARK: Snap

struct SnapPanel: View {
    @ObservedObject var snap: SnapModule
    let openSettings: () -> Void
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                SectionTitle("How to snap", symbol: "hand.draw")
                Text("Drag a window and hold \(SettingsStore.shared.settings.snapModifier.label). Drop it on a zone — or on the line between zones to fill both.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(snap.displays, id: \.displayId) { d in
                Card {
                    HStack {
                        Image(systemName: d.isBuiltin ? "laptopcomputer" : "display").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.name).font(.system(.body, design: .rounded).weight(.semibold))
                            Text(d.key.sizeLabel).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    LayoutThumbnail(layout: snap.activeLayout(for: d), display: d)
                        .frame(height: 70)
                    Text(snap.layoutStatus(for: d)).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { snap.editLayout(on: d) } label: { Label(snap.activeLayout(for: d) == nil ? "Create Layout" : "Edit Layout", systemImage: "pencil") }
                        let targets = snap.copyTargets(from: d)
                        if !targets.isEmpty {
                            Menu("Copy to") {
                                ForEach(targets, id: \.displayId) { t in
                                    Button(t.name) { message = snap.copyLayout(from: d, to: t) ?? "Copied to \(t.name)." }
                                }
                            }
                            .fixedSize()
                        }
                    }
                    let twins = snap.sharesLayout(d)
                    if !twins.isEmpty {
                        Text("Shared with \(twins.map(\.name).joined(separator: ", ")) — same model and size.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            let inactive = snap.inactiveDisplays.count
            if inactive > 0 {
                Text(inactive == 1 ? "1 saved screen isn’t connected — see Settings › Snap."
                                   : "\(inactive) saved screens aren’t connected — see Settings › Snap.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Button("Layouts & Options…", action: openSettings).buttonStyle(.borderless).font(.callout)
        }
    }
}

struct LayoutThumbnail: View {
    let layout: ZoneLayout?
    let pixelWidth: Int
    let pixelHeight: Int

    init(layout: ZoneLayout?, display: DisplayInfo) {
        self.init(layout: layout, pixelWidth: display.geometry.pixelWidth, pixelHeight: display.geometry.pixelHeight)
    }

    /// For a screen that isn't connected (or a paste preview): only the pixel canvas is needed.
    init(layout: ZoneLayout?, pixelWidth: Int, pixelHeight: Int) {
        self.layout = layout
        self.pixelWidth = max(pixelWidth, 1)
        self.pixelHeight = max(pixelHeight, 1)
    }

    var body: some View {
        GeometryReader { geo in
            let w = CGFloat(pixelWidth), h = CGFloat(pixelHeight)
            let s = min(geo.size.width / w, geo.size.height / h)
            let ox = (geo.size.width - w * s) / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06))
                    .frame(width: w * s, height: h * s).offset(x: ox)
                if let layout {
                    ForEach(layout.zones) { z in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.accentColor.opacity(0.25))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
                            .frame(width: max(CGFloat(z.rect.width) * s - 2, 1), height: max(CGFloat(z.rect.height) * s - 2, 1))
                            .offset(x: ox + CGFloat(z.rect.x) * s + 1, y: CGFloat(z.rect.y) * s + 1)
                    }
                } else {
                    Text("No zones yet").font(.caption).foregroundStyle(.secondary)
                        .frame(width: w * s, height: h * s).offset(x: ox)
                }
            }
        }
        .accessibilityLabel(layout.map { "\($0.zones.count) zones" } ?? "No layout")
    }
}

// MARK: Displays

struct DisplaysPanel: View {
    @ObservedObject var displays: DisplaysModule
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                HStack {
                    SectionTitle("Zenbook Duo", symbol: "display.2")
                    Spacer()
                    connectionBadge
                }
                Text(connectionText).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if case .notEnrolled = displays.connection {
                    Button("Set Up Duo Screens…", action: openSettings).buttonStyle(.borderedProminent)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Arrangement.allCases) { a in
                    ArrangementTile(arrangement: a, remembered: displays.rememberedArrangement == a, enabled: canApply(a)) {
                        displays.apply(a)
                    }
                }
            }
            if let note = displays.awaitingDisconnect {
                PermissionBanner(text: note, button: "Displays…") { Permissions.shared.openSettings(.displays) }
            }
            if let s = displays.status { Text(s).font(.caption).foregroundStyle(.secondary) }
            if displays.offerUndo { Button("Undo") { displays.revert() }.controlSize(.small) }
        }
    }

    private func canApply(_ a: Arrangement) -> Bool {
        switch displays.connection {
        case .both: return true
        case .upperOnly, .lowerOnly: return a != .tent
        default: return false
        }
    }

    private var connectionText: String {
        switch displays.connection {
        case .notEnrolled: return "Tell Newborg which screen is the upper one once, then switch arrangements with one click."
        case .absent: return "Duo isn’t connected."
        case .upperOnly: return "Upper screen connected."
        case .lowerOnly: return "Lower screen connected."
        case .both: return displays.rememberedArrangement.map { "Both screens connected · last used \($0.title)" } ?? "Both screens connected."
        case .ambiguous: return "The two screens report the same identity. Choose an arrangement yourself; Newborg won’t guess."
        }
    }

    @ViewBuilder private var connectionBadge: some View {
        switch displays.connection {
        case .both: StatusBadge("Connected", color: .green)
        case .upperOnly, .lowerOnly: StatusBadge("One screen", color: .orange)
        case .ambiguous: StatusBadge("Unsure", color: .orange)
        default: StatusBadge("Not connected", color: .secondary)
        }
    }
}

struct ArrangementTile: View {
    let arrangement: Arrangement
    let remembered: Bool
    let enabled: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ArrangementDiagram(arrangement: arrangement).frame(height: 44)
                Text(arrangement.title).font(.system(.callout, design: .rounded).weight(.semibold))
                Text(arrangement.subtitle).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 116)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hover && enabled ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(remembered ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hover = $0 }
        .accessibilityLabel("\(arrangement.title): \(arrangement.subtitle)")
    }
}

/// Tiny schematic: MacBook (dark) and Duo screens (accent).
struct ArrangementDiagram: View {
    let arrangement: Arrangement
    var body: some View {
        let mac = RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.55)).frame(width: 30, height: 20)
        let duo = RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: 26, height: 16)
        switch arrangement {
        case .left:
            HStack(alignment: .bottom, spacing: 3) { VStack(spacing: 2) { duo; duo }; mac }
        case .right:
            HStack(alignment: .bottom, spacing: 3) { mac; VStack(spacing: 2) { duo; duo } }
        case .tent:
            HStack(spacing: 6) {
                mac
                ZStack { duo.offset(x: -3, y: -3).opacity(0.6); duo.offset(x: 3, y: 3) }
            }
        case .topStrip:
            VStack(spacing: 2) { duo.frame(width: 30, height: 10); mac }
        }
    }
}
