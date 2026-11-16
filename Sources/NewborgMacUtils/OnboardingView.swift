import NewborgCore
import SwiftUI

/// One welcome window. Explains each permission in plain words; asks only once per button press.
struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var permissions = Permissions.shared
    let done: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            AppGlyph(size: 72).padding(.top, 26)
            VStack(spacing: 4) {
                Text("Welcome to Newborg Mac Utils").font(.system(.title, design: .rounded).weight(.bold))
                Text("Four small tools that live in your menu bar.").foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(model.modules, id: \.id) { m in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: m.symbol).font(.system(size: 18)).frame(width: 28).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.title).font(.body.weight(.semibold))
                            Text(m.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 30)
            Card {
                PermissionRow(title: "Accessibility", detail: "Needed to move windows and show app menus.", granted: permissions.accessibility,
                              action: { permissions.requestAccessibility() }, open: { permissions.openSettings(.accessibility) },
                              clearStale: { permissions.clearStaleAccessibilityGrant() })
                Divider()
                PermissionRow(title: "Screen Recording", detail: "Only for window screenshots. You can allow it later.", granted: permissions.screenRecording,
                              action: { permissions.requestScreenRecording() }, open: { permissions.openSettings(.screenRecording) },
                              clearStale: { permissions.clearStaleScreenRecordingGrant() }, clearStaleTitle: "Reset & re-grant")
            }
            .padding(.horizontal, 30)
            Text("macOS asks you to allow each one in System Settings. Newborg never changes these settings itself.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
            Button("Get Started", action: done).buttonStyle(PrimaryButtonStyle()).frame(width: 220).padding(.bottom, 22)
        }
        .frame(width: 560)
    }
}
