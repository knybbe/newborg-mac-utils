import NewborgCore
import SwiftUI

/// Compact floating toolbar for the full-screen layout editor.
struct EditorToolbar: View {
    @ObservedObject var model: EditorModel
    let onCancel: () -> Void
    let onSave: () -> Void

    @State private var x = ""
    @State private var y = ""
    @State private var w = ""
    @State private var h = ""

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField("Layout name", text: $model.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                Menu {
                    ForEach(LayoutTemplate.allCases, id: \.self) { t in
                        Button { model.apply(template: t) } label: { Label(t.title, systemImage: t.symbol) }
                    }
                } label: { Label("Start From", systemImage: "square.grid.2x2") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                Divider().frame(height: 20)
                tool("rectangle.split.2x1", "Split into columns") { model.split(vertically: true) }
                tool("rectangle.split.1x2", "Split into rows") { model.split(vertically: false) }
                tool("rectangle.compress.vertical", "Merge selected") { model.merge() }
                    .disabled(model.selection.count < 2)
                tool("arrow.left.and.right.square", "Equal widths") { model.equalize(.horizontal) }
                    .disabled(model.selection.count < 2)
                tool("arrow.up.and.down.square", "Equal heights") { model.equalize(.vertical) }
                    .disabled(model.selection.count < 2)
                tool("trash", "Delete selected") { model.deleteSelection() }
                    .disabled(model.selection.isEmpty)
                Divider().frame(height: 20)
                tool("arrow.uturn.backward", "Undo (⌘Z)") { model.undo() }.disabled(!model.canUndo)
                tool("arrow.uturn.forward", "Redo (⇧⌘Z)") { model.redo() }.disabled(!model.canRedo)
                Divider().frame(height: 20)
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Save", action: onSave).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            if let z = model.singleSelected {
                HStack(spacing: 6) {
                    Text("Zone").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    field("X", $x); field("Y", $y); field("W", $w); field("H", $h)
                    Button("Set") {
                        if let a = Int(x), let b = Int(y), let c = Int(w), let d = Int(h) {
                            model.setRect(PixelRect(x: a, y: b, width: c, height: d))
                        } else {
                            model.message = "Enter whole pixel numbers."
                        }
                    }
                    Text("px · arrows nudge the last edge, ⇧ for 10 px").font(.caption).foregroundStyle(.secondary)
                }
                .onAppear { load(z) }
                .onChange(of: z) { load($0) }
            } else {
                Text(model.selection.isEmpty ? "Click a zone to select it, ⌘-click to select more. Drag edges to resize; hold ⌥ to turn off magnetic snapping."
                                             : "\(model.selection.count) zones selected")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let m = model.message {
                Label(m, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .shadow(radius: 18, y: 6)
        .fixedSize()
    }

    private func load(_ z: Zone) {
        x = String(z.rect.x); y = String(z.rect.y); w = String(z.rect.width); h = String(z.rect.height)
    }

    private func field(_ label: String, _ b: Binding<String>) -> some View {
        HStack(spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: b).textFieldStyle(.roundedBorder).frame(width: 58)
        }
    }

    private func tool(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 20) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }
}
