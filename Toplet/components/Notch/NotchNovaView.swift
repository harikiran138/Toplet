import AppKit
import NovaCore
import SwiftUI

/// The Nova tab, which is where Nova is shown: its caption, Claude's reply or what Claude is doing, its face, voice meter
/// and controls, in Nova's teal glass look. The frames come from the Nova running inside Toplet (see `NovaLiveClient`); when Nova is not
/// running the tab says so instead of showing stale words.
struct NotchNovaView: View {
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @ObservedObject private var nova = NovaLiveClient.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollGestureToken = UUID()

    /// NovaKit's theme colours (NovaCompanionUI `NovaTheme`), which this file does not import. One copy, so they cannot drift.
    private enum Palette {
        static let aqua = Color(red: 0.25, green: 0.90, blue: 0.90)
        static let glassTop = Color(red: 0.09, green: 0.42, blue: 0.45)
        static let glassBottom = Color(red: 0.06, green: 0.31, blue: 0.35)
    }

    var body: some View {
        Group {
            if let frame = nova.frame {
                content(frame)
            } else {
                offline
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            nova.setWatched(true)
        }
        .onDisappear {
            nova.setWatched(false)
            vm.setScrollGestureSuppression(false, token: scrollGestureToken)
        }
    }

    private func content(_ frame: NovaFrame) -> some View {
        let accent = frame.accentColor
        return HStack(spacing: 12) {
            NovaFaceView(frame: frame, accent: accent, reduceMotion: reduceMotion)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(frame.label.isEmpty ? frame.phase.capitalized : frame.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                if let toast = frame.toast, !toast.isEmpty {
                    // The notch is short, so Nova's notice (a long answer with its code) takes the place of the
                    // status, meter and voice rows until it clears itself or is closed.
                    Text(frame.headline)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                    NovaToastCard(text: toast, accent: accent, scrollGestureToken: scrollGestureToken,
                                  resend: frame.lost == true ? { nova.send(.resend) } : nil) {
                        nova.send(.dismiss)
                    }
                } else {
                    caption(frame)
                    if let status = frame.status, !status.isEmpty {
                        Text(status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
                    }
                    NovaMeterView(levels: frame.levels, accent: accent)
                        .frame(height: 16)
                    NovaVoiceModeRow(accent: accent)
                }
            }
            controls(frame, accent: accent)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Palette.glassTop, Palette.glassBottom], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(accent.opacity(0.35), lineWidth: 1))
        )
        .padding(.horizontal, NotchTabInset.cards)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Nova, \(frame.label)")
    }

    /// Short lines sit still; a long reply scrolls up and down, and that scroll must not close the notch.
    private func caption(_ frame: NovaFrame) -> some View {
        let text = Text(frame.headline)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.88))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        return ViewThatFits(in: .vertical) {
            text
            ScrollView(.vertical, showsIndicators: false) { text }
                .onHover { vm.setScrollGestureSuppression($0, token: scrollGestureToken) }
        }
    }

    private func controls(_ frame: NovaFrame, accent: Color) -> some View {
        let isTalking = frame.voiceActive ?? frame.isLive
        return VStack(spacing: 6) {
            NovaControlButton(label: isTalking ? "Stop talking" : "Start talking", icon: isTalking ? "stop.fill" : "play.fill", accent: accent) {
                nova.send(.voice)
            }
            NovaControlButton(label: frame.micMuted ? "Unmute" : "Mute", icon: frame.micMuted ? "mic.slash.fill" : "mic.fill", accent: accent) {
                nova.send(.mute)
            }
            .disabled(!isTalking)
            .opacity(isTalking ? 1 : 0.4)
            // Opens Nova's details under the notch (also ⌃⌥Space).
            NovaControlButton(label: "Show details", icon: "arrow.up.right.square", accent: accent) {
                nova.send(.details)
            }
        }
    }

    private var offline: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform.circle").font(.system(size: 26)).foregroundStyle(.secondary)
            Text(nova.isConnected ? "Waiting for Nova" : "Nova is not running")
                .font(.system(size: 13, weight: .medium))
            if !nova.isConnected {
                Button("Turn on Nova…", action: openNovaSettings)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.aqua)
            }
            NovaSessionsMenu(accent: Palette.aqua)
        }
    }

    /// Nova runs inside Toplet now; the old Nova.app is retired (opening it would take Nova's lock and leave the
    /// built-in one waiting). The switch that starts it is in Settings › Nova.
    private func openNovaSettings() {
        SettingsWindowController.shared.showWindow()
        NotificationCenter.default.post(name: .topletOpenNovaSettings, object: nil)
    }
}

/// Nova's notice in the notch: prose in the caption font, fenced code in monospace on a darker panel. Long answers
/// scroll (without closing the notch); copy puts the whole notice on the clipboard, close clears it in Nova.
private struct NovaToastCard: View {
    @EnvironmentObject private var vm: DynamicIslandViewModel
    let text: String
    let accent: Color
    let scrollGestureToken: UUID
    /// Shown when your words never reached a session: sends them again to the session in focus.
    var resend: (() -> Void)? = nil
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.segments(of: text).enumerated()), id: \.offset) { _, segment in
                        if segment.isCode {
                            Text(segment.text)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.3)))
                        } else {
                            Text(segment.text)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .textSelection(.enabled)
                .padding(.trailing, resend == nil ? 56 : 84)
                .padding(8)
            }
            .onHover { vm.setScrollGestureSuppression($0, token: scrollGestureToken) }
            HStack(spacing: 4) {
                if let resend { cardButton("Resend", icon: "arrow.clockwise", action: resend) }
                cardButton("Copy", icon: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                cardButton("Close", icon: "xmark", action: dismiss)
            }
            .padding(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.25), lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Nova notice")
    }

    private func cardButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24, height: 24)
                .background(Circle().fill(accent.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// Splits on Markdown code fences; the language tag after an opening fence is dropped.
    static func segments(of text: String) -> [(text: String, isCode: Bool)] {
        text.components(separatedBy: "```").enumerated().compactMap { index, part in
            let isCode = index % 2 == 1
            var body = part
            if isCode, let newline = body.firstIndex(of: "\n"), !body[..<newline].contains(" ") {
                body = String(body[body.index(after: newline)...])
            }
            body = body.trimmingCharacters(in: .newlines)
            return body.isEmpty ? nil : (body, isCode)
        }
    }
}

private struct NovaControlButton: View {
    let label: String
    let icon: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 30, height: 30)
                .background(Circle().fill(accent.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Nova's face, simplified: eyes that open wider while listening, a mouth that follows the mood, a thinking spark.
private struct NovaFaceView: View {
    let frame: NovaFrame
    let accent: Color
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !frame.isLive)) { context in
            Canvas { gc, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let s = min(size.width, size.height)
                let breathe = reduceMotion ? 1 : 1 + 0.02 * sin(t * 1.6)
                let head = CGRect(x: s * 0.06, y: s * 0.08, width: s * 0.88 * breathe, height: s * 0.82 * breathe)
                gc.fill(Path(roundedRect: head, cornerRadius: s * 0.3, style: .continuous), with: .color(accent.opacity(0.22)))
                gc.stroke(Path(roundedRect: head, cornerRadius: s * 0.3, style: .continuous), with: .color(accent.opacity(0.7)), lineWidth: 1.5)

                let listening = frame.phase == "listening" || frame.phase == "interrupting"
                let thinking = frame.phase == "working" || frame.phase == "connecting"
                let blink = reduceMotion ? 1 : (t.truncatingRemainder(dividingBy: 4) < 0.12 ? 0.1 : 1)
                let eyeH = s * (listening ? 0.16 : 0.12) * blink
                let look = thinking ? s * 0.04 : 0
                for dx in [-0.2, 0.2] {
                    let eye = CGRect(x: head.midX + s * dx - s * 0.04 + look, y: head.midY - s * 0.1 - eyeH / 2 - look, width: s * 0.08, height: max(2, eyeH))
                    gc.fill(Path(ellipseIn: eye), with: .color(accent))
                }
                let happy = ["happy", "excited", "playful", "warm"].contains(frame.emotion)
                let sad = ["concerned", "apologetic", "sad"].contains(frame.emotion)
                let curve = (happy ? 0.55 : sad ? -0.35 : 0.2) * (0.4 + frame.intensity * 0.6)
                let open = frame.phase == "speaking" ? frame.voiceLevel * s * 0.14 : 0
                var mouth = Path()
                let y = head.midY + s * 0.16
                mouth.move(to: CGPoint(x: head.midX - s * 0.14, y: y))
                mouth.addQuadCurve(to: CGPoint(x: head.midX + s * 0.14, y: y), control: CGPoint(x: head.midX, y: y + s * curve * 0.5 + open))
                gc.stroke(mouth, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                if thinking && !reduceMotion {
                    let a = t * 3
                    let r = s * 0.46
                    gc.fill(Path(ellipseIn: CGRect(x: s / 2 + cos(a) * r - 3, y: s / 2 + sin(a) * r - 3, width: 6, height: 6)), with: .color(accent))
                }
            }
        }
    }
}

/// Nova's voice-level meter as a row of rounded bars.
private struct NovaMeterView: View {
    let levels: [Double]
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(accent.opacity(0.25 + 0.75 * min(1, level)))
                        .frame(height: max(2, geo.size.height * min(1, max(0, level))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .accessibilityHidden(true)
    }
}

/// The voice controls you can use while you talk: the personality (the same setting as the spoken "switch to butler
/// mode") and the wake word switch (listen only after "Hey Jarvis", or always listen). Both are re-read every few
/// seconds while the tab is on screen, so a change made by voice or in Nova.app shows here too.
struct NovaVoiceModeRow: View {
    @ObservedObject private var integration = NovaIntegration.shared
    let accent: Color
    private let refresh = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    /// Three rows on one grid: a fixed label column (4 pt grid, 44 pt wide) and the choices left-aligned beside it.
    /// Model (who answers), Style (personality), Voice (which session hears you, and the wake word).
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Model") { NovaProviderRow(accent: accent) }
            row("Style") { NovaPersonaRow(accent: accent) }
            row("Voice") {
                NovaSessionsMenu(accent: accent)
                NovaWakeButton(accent: accent)
            }
        }
        .onAppear(perform: refreshAll)
        .onReceive(refresh) { _ in refreshAll() }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 36, alignment: .leading)
                .accessibilityHidden(true)
            content()
            Spacer(minLength: 0)
        }
    }

    private func refreshAll() {
        integration.refreshPersona()
        integration.refreshProvider()
        integration.refreshWake()
    }
}

/// One line that says whether voice is connected and which session hears you; click it to pick another session.
/// Re-read every few seconds, so a focus change made elsewhere shows here too.
struct NovaSessionsMenu: View {
    @ObservedObject private var integration = NovaIntegration.shared
    let accent: Color
    private let refresh = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    private func name(_ s: VoiceSession) -> String {
        let folder = URL(fileURLWithPath: s.cwd).lastPathComponent
        let tag = s.session.map { String($0.prefix(4)) } ?? ""
        return tag.isEmpty ? folder : "\(folder) · \(tag)"
    }

    private var label: String {
        guard integration.daemonAnswering else { return "Voice not connected" }
        if let focused = integration.sessions.first(where: \.focused) { return "Voice → \(name(focused))" }
        return integration.sessions.isEmpty ? "Voice connected, no sessions" : "Voice connected, pick a session"
    }

    var body: some View {
        Menu {
            if integration.sessions.isEmpty {
                Text("No sessions")
            }
            ForEach(integration.sessions) { s in
                Button {
                    if let id = s.session { integration.focusSession(id) }
                } label: {
                    Text(s.focused ? "✓ \(name(s))" : name(s))
                }
                .disabled(s.session == nil)
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(integration.daemonAnswering ? accent : Color.orange)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
            .novaTallHitArea()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help("Choose which Claude session hears your voice")
        .onAppear { integration.refreshWake() }
        .onReceive(refresh) { _ in integration.refreshWake() }
    }
}

/// Claude, Codex, Local: which model answers Nova's own questions; the current one is lit. The same setting as
/// saying "switch to Codex". A choice that can't be used (Codex missing, no local model) says why in the tooltip.
struct NovaProviderRow: View {
    @ObservedObject private var integration = NovaIntegration.shared
    let accent: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(NovaProvider.allCases, id: \.self) { choice in
                let isOn = choice == integration.provider
                Button { integration.setProvider(choice) } label: {
                    NovaPill(text: choice.label, isOn: isOn, accent: accent)
                }
                .buttonStyle(.plain)
                .help(integration.providerProblem ?? "Answer Nova's own questions with \(choice.spokenName)")
                .accessibilityLabel("Answers from \(choice.spokenName)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Neutral, Concise, Butler, Coach; the current one is lit.
struct NovaPersonaRow: View {
    @ObservedObject private var integration = NovaIntegration.shared
    let accent: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(integration.personas, id: \.self) { preset in
                let isOn = preset == integration.persona
                Button { integration.setPersona(preset) } label: {
                    NovaPill(text: preset.capitalized, isOn: isOn, accent: accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Voice personality \(preset)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// "Listening for Hey Jarvis" or "Always listening"; a tap switches. Hidden when parlard has no wake gate.
struct NovaWakeButton: View {
    @ObservedObject private var integration = NovaIntegration.shared
    let accent: Color

    var body: some View {
        if let gate = integration.wakeGate {
            Button { integration.setWakeGate(!gate) } label: {
                HStack(spacing: 4) {
                    Image(systemName: gate ? "ear" : "ear.badge.waveform").font(.system(size: 9, weight: .semibold))
                    Text(gate ? "Listening for \(integration.wakePhrase)" : "Always listening")
                }
                .modifier(NovaPillStyle(isOn: gate, accent: accent))
            }
            .buttonStyle(.plain)
            .help(gate ? "Tap to listen all the time" : "Tap to listen only after \(integration.wakePhrase)")
            .accessibilityLabel(gate ? "Wake word on, listening for \(integration.wakePhrase)" : "Wake word off, always listening")
            .accessibilityHint("Switches the wake word")
        }
    }
}

struct NovaPill: View {
    let text: String
    let isOn: Bool
    let accent: Color

    var body: some View {
        Text(text).modifier(NovaPillStyle(isOn: isOn, accent: accent))
    }
}

extension View {
    /// The notch has no room for 24 pt rows, so small controls keep their drawn size and take clicks 4 pt above and
    /// below it (the negative padding hands the space back to the layout).
    func novaTallHitArea() -> some View {
        padding(.vertical, 4).contentShape(Rectangle()).padding(.vertical, -4)
    }
}

struct NovaPillStyle: ViewModifier {
    let isOn: Bool
    let accent: Color

    func body(content: Content) -> some View {
        content
            .font(.system(size: 10, weight: isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? .white : .white.opacity(0.88))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(isOn ? accent.opacity(0.4) : Color.white.opacity(0.08)))
            .novaTallHitArea()
    }
}
