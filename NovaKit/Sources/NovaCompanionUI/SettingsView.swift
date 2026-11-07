import AppKit
import NovaCore
import NovaSettings
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var model: CompanionModel

    public init(model: CompanionModel) { self.model = model }

    public var body: some View {
        Form {
            Section("Voice") {
                LabeledContent("parlar") {
                    Text(model.parlar.binary?.path ?? "Not found").font(.system(size: 11)).textSelection(.enabled).lineLimit(2)
                }
                TextField("Custom parlar path", text: Binding(get: { model.settings.parlarPath }, set: { model.settings.parlarPath = $0 }), prompt: Text("Found automatically"))
                Toggle("Quiet mode (captions only)", isOn: Binding(get: { model.parlar.voiceOff }, set: { _ in model.toggleQuiet() }))
                LabeledContent("State", value: model.parlar.phase.rawValue.capitalized)
            }
            Section("Hold fn to talk") {
                Toggle("Hold fn to talk", isOn: Binding(get: { model.settings.holdFnToTalk }, set: { on in
                    model.settings.holdFnToTalk = on
                    // Ask macOS only now, because the person turned it on.
                    if on && !model.permissions.isAccessibilityTrusted { model.permissions.requestAccessibility() }
                }))
                LabeledContent("Accessibility", value: model.permissions.isAccessibilityTrusted ? "Allowed" : "Not allowed")
                if model.settings.holdFnToTalk && !model.permissions.isAccessibilityTrusted {
                    Button("Open Accessibility settings") { model.permissions.openAccessibilitySettings() }
                }
                Text("Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing”, or fn also opens emoji or dictation.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("Behaviour") {
                Toggle("Mini pill (one line)", isOn: Binding(get: { model.settings.miniMode }, set: { _ in model.toggleMini() }))
                Toggle("Fold the details away when quiet", isOn: Binding(get: { model.settings.autoCollapse }, set: { model.settings.autoCollapse = $0 }))
                Toggle("Open the details when a tool fails", isOn: Binding(get: { model.settings.autoExpandOnFailure }, set: { model.settings.autoExpandOnFailure = $0 }))
                Toggle("Restore voice focus when none is set", isOn: Binding(get: { model.settings.autoRefocus }, set: { model.settings.autoRefocus = $0 }))
                Toggle("Turn voice back on if it stops by itself", isOn: Binding(get: { model.settings.keepVoiceOn }, set: { model.settings.keepVoiceOn = $0 }))
                Toggle("Open a new session for new work when the current one is busy", isOn: Binding(get: { model.settings.autoNewSession }, set: { model.settings.autoNewSession = $0 }))
                Text("Quiet means 90 seconds with no pointer, tool or typing. A panel you close yourself stays closed for two minutes.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("Look") {
                LabeledContent("Size") {
                    HStack {
                        Slider(value: Binding(get: { model.settings.companionScale }, set: { model.settings.setScale($0) }), in: NovaSettings.scaleRange)
                        Text("\(Int(model.settings.companionScale * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Glass", selection: Binding(get: { model.settings.glassStyle }, set: { model.settings.glassStyle = $0 })) {
                    Text("Liquid Glass").tag("liquid")
                    Text("Frosted").tag("frosted")
                }
                LabeledContent("Teal tint") {
                    Slider(value: Binding(get: { model.settings.glassTint }, set: { model.settings.glassTint = $0 }), in: 0...1)
                }
                if #unavailable(macOS 26.0) {
                    Text("Liquid Glass needs macOS 26 or later; Frosted is used.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Section("Conversation") {
                Toggle("Keep conversation history", isOn: Binding(get: { model.settings.keepHistory }, set: { model.settings.keepHistory = $0 }))
                Text("Saved only on this Mac, readable only by you, last 200 lines. Turning this off deletes the saved copy.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Button("Clear conversation") { model.conversation.clear() }
            }
            Section("Companion") {
                Toggle("Show Nova's face on the pill", isOn: Binding(get: { model.settings.faceOnPill }, set: { model.settings.faceOnPill = $0 }))
                Toggle("Start talking when Nova launches", isOn: Binding(get: { model.settings.autoStartVoice }, set: { model.settings.autoStartVoice = $0 }))
                Toggle("Follow the session that has voice focus", isOn: Binding(get: { model.settings.followFocusedSession }, set: { model.settings.followFocusedSession = $0 }))
            }
            Section("Keyboard") {
                LabeledContent("Show or hide Nova", value: "⌃⌥Space")
                LabeledContent("Push to talk", value: "Hold fn")
                LabeledContent("Settings", value: "⌘,")
                LabeledContent("Larger / smaller / default size", value: "⌘+  ⌘−  ⌘0")
                LabeledContent("Resize with the trackpad", value: "Pinch the pill")
            }
            Section("Privacy") {
                Text("Nova does not use the microphone. parlar records, and macOS shows its recording indicator. Nova reads Claude Code transcripts on this Mac only and sends nothing over the network itself. Observed sessions' permission prompts are answered in Claude; sessions Nova starts ask you in Nova.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 720)
        .onAppear { model.permissions.refresh() }
    }
}

/// The menu bar icon: a laptop with a face on a teal capsule, as in the design. Gray while
/// parlard is unreachable.
public enum MenuBarIcon {
    /// One image per state, built once: rebuilding it on every change redrew the menu bar needlessly.
    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]

    public static func image(isAvailable: Bool, isListening: Bool) -> NSImage {
        let key = "\(isAvailable)-\(isListening)"
        if let cached = cache[key] { return cached }
        let made = draw(isAvailable: isAvailable, isListening: isListening)
        cache[key] = made
        return made
    }

    static func draw(isAvailable: Bool, isListening: Bool) -> NSImage {
        let size = NSSize(width: 34, height: 20)
        let image = NSImage(size: size, flipped: false) { rect in
            let fill = isAvailable ? NSColor(red: 0.12, green: 0.62, blue: 0.66, alpha: 1) : NSColor(white: 0.45, alpha: 1)
            fill.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 1), xRadius: 9.5, yRadius: 9.5).fill()
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: isListening ? .bold : .semibold)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: "macbook", accessibilityDescription: "Nova")?.withSymbolConfiguration(config)
                ?? NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: "Nova")?.withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Nova"
        return image
    }
}
