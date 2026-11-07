import SwiftUI

/// Shared consumer-style building blocks: rounded cards, section titles, pill buttons.
public struct Card<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

public struct SectionTitle: View {
    let title: String
    let symbol: String
    public init(_ title: String, symbol: String) { self.title = title; self.symbol = symbol }
    public var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

public struct ChipButton: View {
    let title: String
    let subtitle: String?
    let symbol: String?
    let action: () -> Void
    @State private var hover = false

    public init(_ title: String, subtitle: String? = nil, symbol: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle; self.symbol = symbol; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .medium)) }
                Text(title).font(.system(.callout, design: .rounded).weight(.medium)).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hover ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
    }
}

public struct PrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, design: .rounded).weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(configuration.isPressed ? 0.75 : 1)))
    }
}

public struct StatusBadge: View {
    let text: String
    let color: Color
    public init(_ text: String, color: Color) { self.text = text; self.color = color }
    public var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }
}
