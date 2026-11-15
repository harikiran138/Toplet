import AppKit
import NovaEmotion
import SwiftUI

/// Colours and glass taken from the design: a deep teal glass capsule, bright aqua accents,
/// soft white text.
public enum NovaTheme {
    public static let aqua = Color(red: 0.25, green: 0.90, blue: 0.90)
    public static let aquaDim = Color(red: 0.16, green: 0.55, blue: 0.56)
    public static let glassTop = Color(red: 0.09, green: 0.42, blue: 0.45)
    public static let glassBottom = Color(red: 0.06, green: 0.31, blue: 0.35)
    public static let text = Color.white.opacity(0.88)
    /// Small secondary text (10 to 12 pt: counts, hints, times). Dimmer than `text` but still readable on the
    /// teal glass; the 0.45 to 0.6 opacities it replaces were under 3:1.
    public static let textSecondary = Color.white.opacity(0.75)
    /// One column for the speaker's name in both transcripts (Talk and Run), so their text lines up.
    static let speakerLabelWidth: CGFloat = 48
    /// The smallest pointer target for a button that is only a word or a glyph.
    static let minTarget: CGFloat = 24
    public static let failure = Color(red: 1.0, green: 0.45, blue: 0.42)

    /// The accent shifts a little with the voice engine's mood; teal stays the base.
    public static func accent(for mood: Mood) -> Color {
        let shift = mood.intensity * 0.35
        switch mood.emotion {
        case "concerned", "serious", "apologetic": return Color(red: 0.25 + shift * 0.6, green: 0.86 - shift * 0.2, blue: 0.88)
        case "excited", "happy", "warm", "playful": return Color(red: 0.30, green: 0.95, blue: 0.80 - shift * 0.3)
        default: return aqua
        }
    }
}

/// A button that is only words: drawn like a plain button, but at least `minTarget` tall and clickable over
/// its whole frame, not just the 15 pt of its letters.
struct NovaTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minHeight: NovaTheme.minTarget)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// The one look for Nova's text fields: same padding, same corner, same fill.
    func novaField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))
    }

    /// A glyph-only button's label: a `minTarget` square that takes the click anywhere inside it.
    func novaIconTarget() -> some View {
        frame(width: NovaTheme.minTarget, height: NovaTheme.minTarget).contentShape(Rectangle())
    }
}

/// Snapshots render without the live blur (it only exists on screen), using a flat fill instead.
private struct SnapshotKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var novaSnapshot: Bool {
        get { self[SnapshotKey.self] }
        set { self[SnapshotKey.self] = newValue }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// How the glass looks: Liquid Glass (macOS 26 and later) or the classic frosted blur, and how
/// strongly teal tints it.
public struct GlassConfig: Equatable, Sendable {
    public var isLiquid = true
    public var tint = 0.55
    public init(isLiquid: Bool = true, tint: Double = 0.55) {
        self.isLiquid = isLiquid
        self.tint = tint
    }
}

private struct GlassKey: EnvironmentKey { static let defaultValue = GlassConfig() }
public extension EnvironmentValues {
    var novaGlass: GlassConfig {
        get { self[GlassKey.self] }
        set { self[GlassKey.self] = newValue }
    }
}

/// The teal glass. Liquid: the system's Liquid Glass, which refracts and lights what is behind
/// it, tinted teal. Frosted: a live blur with a teal wash. Both get a soft light pooling low in
/// the middle and a bright rim, as in the design.
struct GlassBackground: View {
    var cornerRadius: CGFloat
    @Environment(\.novaSnapshot) private var isSnapshot
    @Environment(\.novaGlass) private var glass

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // A bright rim on the lit top-left, fading round the sides, catching again bottom-right.
        let rim = shape.strokeBorder(
            LinearGradient(colors: [Color.white.opacity(0.6), Color.white.opacity(0.08), Color.white.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 1.2
        )
        let glow = RadialGradient(colors: [Color.white.opacity(0.14), .clear], center: UnitPoint(x: 0.45, y: 0.85), startRadius: 4, endRadius: 220)
        // Light catching the top edge of the glass, and a little depth along the bottom.
        let specular = LinearGradient(
            stops: [.init(color: Color.white.opacity(0.28), location: 0), .init(color: Color.white.opacity(0.06), location: 0.32), .init(color: .clear, location: 0.55)],
            startPoint: .top, endPoint: .bottom
        )
        let depth = LinearGradient(colors: [.clear, Color.black.opacity(0.16)], startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom)
        Group {
            if #available(macOS 26.0, *), glass.isLiquid, !isSnapshot {
                // The glass takes on the active app's look; when Nova is in the background that
                // drains the tint, so the teal is painted in as well.
                // A light teal wash, so the refraction of what is behind still shows.
                ZStack {
                    LinearGradient(
                        colors: [NovaTheme.glassTop.opacity(0.08 + glass.tint * 0.38), NovaTheme.glassBottom.opacity(0.12 + glass.tint * 0.42)],
                        startPoint: .top, endPoint: .bottom
                    )
                    glow
                    specular
                    depth
                }
                .clipShape(shape)
                .glassEffect(.regular.tint(NovaTheme.glassTop.opacity(0.1 + glass.tint * 0.55)), in: shape) // a panel, not a control: no interactive()
            } else {
                ZStack {
                    if !isSnapshot { VisualEffect() }
                    LinearGradient(
                        colors: [NovaTheme.glassTop.opacity(isSnapshot ? 1 : 0.35 + glass.tint * 0.6), NovaTheme.glassBottom.opacity(isSnapshot ? 1 : 0.4 + glass.tint * 0.55)],
                        startPoint: .top, endPoint: .bottom
                    )
                    glow
                    specular
                    depth
                }
                .clipShape(shape)
            }
        }
        .overlay(rim)
    }
}
