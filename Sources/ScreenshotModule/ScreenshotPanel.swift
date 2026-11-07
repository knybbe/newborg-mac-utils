import NewborgCore
import SwiftUI

/// Screenshot section of the menu bar popover.
public struct ScreenshotPanel: View {
    @ObservedObject var module: ScreenshotModule
    @ObservedObject var permissions = Permissions.shared
    @State private var customW = "1920"
    @State private var customH = "1080"

    public init(module: ScreenshotModule) { self.module = module }

    private let grid = [GridItem(.adaptive(minimum: 64), spacing: 6)]

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            targetCard
            Card {
                HStack {
                    SectionTitle("Aspect ratio", symbol: "aspectratio")
                    Spacer()
                    Picker("", selection: $module.preservation) {
                        Image(systemName: "arrow.left.and.right").tag(DimensionPreservation.preserveWidth)
                            .help("Keep width, adjust height")
                        Image(systemName: "arrow.up.and.down").tag(DimensionPreservation.preserveHeight)
                            .help("Keep height, adjust width")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 84)
                    .accessibilityLabel("Keep width or height")
                }
                LazyVGrid(columns: grid, spacing: 6) {
                    ForEach(AspectRatio.standardPresets) { r in
                        ChipButton(r.displayLabel) { module.resize(to: r) }
                    }
                }
            }
            Card {
                SectionTitle("Exact size (points)", symbol: "ruler")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                    ForEach(WindowSizePreset.standardPresets) { p in
                        ChipButton(p.sizeDescription, subtitle: p.name) { module.resize(width: p.width, height: p.height) }
                    }
                }
                HStack(spacing: 6) {
                    TextField("Width", text: $customW).frame(width: 70)
                    Text("×").foregroundStyle(.secondary)
                    TextField("Height", text: $customH).frame(width: 70)
                    Spacer()
                    Button("Apply") {
                        if let w = Double(customW), let h = Double(customH), w >= 50, h >= 50 { module.resize(width: w, height: h) }
                    }
                }
                .textFieldStyle(.roundedBorder)
            }
            Button {
                Task { await module.captureToClipboard() }
            } label: {
                Label(module.isCapturing ? "Capturing…" : "Copy Window Screenshot", systemImage: "camera.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(module.isCapturing)
            if let m = module.lastMessage {
                Text(m).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var targetCard: some View {
        Card {
            HStack(spacing: 10) {
                if let icon = module.target?.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                } else {
                    Image(systemName: "macwindow").font(.system(size: 24)).frame(width: 32, height: 32).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(module.target?.appName ?? "No window selected").font(.system(.body, design: .rounded).weight(.semibold)).lineLimit(1)
                    Text(module.target?.displayTitle ?? "Click a window, then come back here").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let f = module.target?.frame {
                    Text(verbatim: "\(Int(f.width)) × \(Int(f.height)) pt")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
