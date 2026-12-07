import NewborgCore
import SnapModule
import SwiftUI

// Settings › Snap › Layouts: one row per connected screen, one per saved screen that isn't
// connected, the status line under a row (with one-shot Undo) and the Paste Grid confirmation.

/// The status line shown under the row it belongs to.
struct GridRowNote: Equatable {
    let rowId: String
    let message: GridMessage
    /// The added layout the Undo button would remove (it only shows while that undo is pending).
    let undoLayoutId: UUID?
}

struct GridNoteLine: View {
    let message: GridMessage
    let showsUndo: Bool
    let onUndo: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(message.isError ? Color.orange : Color.green)
                .font(.caption)
                .accessibilityHidden(true)
            Text(message.text)
                .font(.caption)
                .foregroundStyle(message.isError ? Color.primary : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsUndo {
                Button("Undo", action: onUndo)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .font(.caption.weight(.semibold))
                    .accessibilityLabel("Undo")
                    .help("Put back the grid this screen had before")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill((message.isError ? Color.orange : Color.primary).opacity(message.isError ? 0.10 : 0.04)))
    }
}

/// Copy Grid / Paste Grid buttons, shared look.
struct CopyGridButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("Copy Grid", systemImage: "doc.on.doc") }
            .accessibilityLabel("Copy grid to clipboard")
            .help("Copy this grid to the clipboard as text, to paste on another Mac or PC")
    }
}

struct PasteGridButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("Paste Grid…", systemImage: "doc.on.clipboard") }
            .accessibilityLabel("Paste grid from clipboard")
            .help("Use a grid copied in Newborg Mac Utils or Newborg Win Utils on this screen")
    }
}

struct CopyToMenu: View {
    let targets: [DisplayInfo]
    let onCopy: (DisplayInfo) -> Void
    var body: some View {
        Menu {
            ForEach(targets, id: \.displayId) { t in
                Button(t.name) { onCopy(t) }
            }
        } label: {
            Label("Copy to", systemImage: "rectangle.on.rectangle")
        }
        .fixedSize()
        .accessibilityLabel("Copy grid to another screen")
    }
}

// MARK: Connected screen

struct ConnectedScreenRow: View {
    let display: DisplayInfo
    let layout: ZoneLayout?
    let status: String
    let reasons: [String]
    let targets: [DisplayInfo]
    let note: GridMessage?
    let showsUndo: Bool
    let onEdit: () -> Void
    let onCopy: (DisplayInfo) -> Void
    let onCopyGrid: () -> Void
    let onPaste: () -> Void
    let onUndo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                LayoutThumbnail(layout: layout, display: display).frame(width: 120, height: 70)
                VStack(alignment: .leading, spacing: 3) {
                    Text(display.name).font(.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(display.key.sizeLabel).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(reasons, id: \.self) { why in
                        Text(why).font(.caption2).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { primaryButtons; transferButtons }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) { primaryButtons }
                    HStack(spacing: 8) { transferButtons }
                }
            }
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let note { GridNoteLine(message: note, showsUndo: showsUndo, onUndo: onUndo) }
        }
    }

    @ViewBuilder private var primaryButtons: some View {
        Button(action: onEdit) { Label("Edit Layout", systemImage: "pencil") }
        if !targets.isEmpty { CopyToMenu(targets: targets, onCopy: onCopy) }
    }

    @ViewBuilder private var transferButtons: some View {
        CopyGridButton(action: onCopyGrid)
        PasteGridButton(action: onPaste)
    }
}

// MARK: Saved screen that isn't connected

struct InactiveScreenRow: View {
    let inactive: InactiveDisplay
    let targets: [DisplayInfo]
    let unavailableReason: String?
    let note: GridMessage?
    let showsUndo: Bool
    let onCopy: (DisplayInfo) -> Void
    let onCopyGrid: () -> Void
    let onUndo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                LayoutThumbnail(layout: inactive.layout, pixelWidth: inactive.key.pixelWidth, pixelHeight: inactive.key.pixelHeight)
                    .saturation(0)
                    .opacity(0.55)
                    .frame(width: 120, height: 70)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(inactive.title).font(.body.weight(.semibold)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        StatusBadge("Inactive", color: .secondary)
                            .accessibilityLabel("Not connected")
                    }
                    Text(inactive.key.sizeLabel).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("“\(inactive.layout.name)” · \(inactive.layout.zones.count) zone\(inactive.layout.zones.count == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if !targets.isEmpty { CopyToMenu(targets: targets, onCopy: onCopy) }
                CopyGridButton(action: onCopyGrid)
            }
            .controlSize(.small)
            if let unavailableReason {
                Label(unavailableReason, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note { GridNoteLine(message: note, showsUndo: showsUndo, onUndo: onUndo) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(inactive.title), saved screen, not connected")
    }
}

// MARK: Paste confirmation

struct PendingGridPaste: Identifiable {
    let plan: GridImportPlan
    let rowId: String
    var id: UUID { plan.id }
}

struct PasteGridSheet: View {
    let plan: GridImportPlan
    let onApply: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Paste grid on \(plan.targetName)?").font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Check the preview, then apply it.").font(.caption).foregroundStyle(.secondary)
                }
            }
            LayoutThumbnail(layout: plan.layout, pixelWidth: plan.layout.displayKey.pixelWidth,
                            pixelHeight: plan.layout.displayKey.pixelHeight)
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.03)))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                GridRow { key("From"); Text(source).fixedSize(horizontal: false, vertical: true) }
                GridRow { key("Size"); Text(plan.pixelSizeLabel) }
                GridRow { key("Layout"); Text(layoutLine).fixedSize(horizontal: false, vertical: true) }
            }
            .font(.callout)
            if plan.adjusted {
                Label("Zones are adjusted slightly to fit the usable area (menu bar / Dock).",
                      systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label(replaceLine, systemImage: plan.replaces == nil ? "plus.rectangle.on.rectangle" : "arrow.triangle.2.circlepath")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button("Apply", action: onApply)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Apply grid")
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func key(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private var source: String {
        switch plan.sourcePlatform {
        case "Windows": return "\(plan.sourceName) · Windows PC"
        case "macOS": return "\(plan.sourceName) · Mac"
        default: return plan.sourceName
        }
    }

    private var layoutLine: String {
        let n = plan.layout.zones.count
        return "“\(plan.layout.name)” · \(n) zone\(n == 1 ? "" : "s")"
    }

    private var replaceLine: String {
        if let old = plan.replaces {
            return "Replaces “\(old.name)” as this screen’s grid. You can undo right after."
        }
        return "This screen has no grid yet; this becomes its grid."
    }
}
