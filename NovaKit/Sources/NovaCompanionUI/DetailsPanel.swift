import SwiftUI

/// The details on their own (Now, Changes, Talk, Run), without the pill, for an app that shows Nova somewhere
/// else, such as Toplet's notch. Words Nova heard while no session was listening are offered here too, so they
/// can still be resent. Added in NovaKit for Toplet; harmless for Nova.app, which keeps using `CompanionView`.
public struct DetailsPanel: View {
    @ObservedObject var model: CompanionModel
    var onOpenSettings: () -> Void

    public init(model: CompanionModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lost = model.droppedSpeech {
                VStack(alignment: .leading, spacing: 6) {
                    Text("I heard you, but no Claude session was listening.").font(.system(size: 12, weight: .semibold))
                    Text("“\(lost.prefix(90))”").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.7)).lineLimit(2)
                    HStack(spacing: 14) {
                        Button("Resend") { model.resendDropped() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                        Button("Dismiss") { model.dismissDropped() }.buttonStyle(.plain).font(.system(size: 12))
                    }
                }
                .foregroundStyle(NovaTheme.text)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: 480, alignment: .leading)
                .background(GlassBackground(cornerRadius: 18))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Your words were not delivered")
            }
            ExpandedPanel(model: model, onOpenSettings: onOpenSettings)
                .onAppear { model.refreshDevices() }
        }
        .padding(14) // room for the shadow
        .fixedSize()
        .environment(\.novaGlass, GlassConfig(isLiquid: model.settings.glassStyle == "liquid", tint: model.settings.glassTint))
    }
}
