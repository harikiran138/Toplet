import Defaults
import NovaCore
import NovaPermissions
import NovaSettings
import SwiftUI

/// Settings page "Nova" (Developer group). The switch that runs Nova inside Toplet, and Nova's own preferences.
/// These are bound to the same `NovaSettings` object the built-in Nova uses, which reads and writes Nova's own
/// preferences domain (`dev.nova.app`), kept from the retired Nova.app so its settings carried over. Options that
/// only meant something for Nova.app's floating pill (size, glass, mini pill) are left out; the notch has none of them.
struct NovaSettingsPage: View {
    @ObservedObject private var integration = NovaIntegration.shared
    @ObservedObject private var settings = NovaIntegration.shared.settings
    @ObservedObject private var permissions = NovaIntegration.shared.permissions
    @Default(.enableBuiltInNova) private var builtIn

    private func highlightID(_ title: String) -> String { "nova-\(title)" }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .enableBuiltInNova) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Run Nova inside Toplet")
                        Text("Toplet runs Nova itself; Nova.app is no longer needed. If an old Nova.app is opened, Toplet takes over once you quit it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsHighlight(id: highlightID("Run Nova inside Toplet"))
                LabeledContent("Status", value: statusText)
                if integration.state != .running {
                    Text("Changes here are saved now and take effect the next time Nova starts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Nova")
            }

            Section {
                LabeledContent("Claude account", value: accountText)
                LabeledContent("Session limit (5 hours)", value: limitText(integration.claudeLimits?.session))
                LabeledContent("Weekly limit", value: limitText(integration.claudeLimits?.week))
                LabeledContent("Voice (parlard)", value: integration.daemonAnswering ? "Connected" : "Not answering")
                LabeledContent("Live tool feed", value: integration.state != .running ? "Nova is not running"
                    : integration.liveToolFeed ? "On — from Claude Code hooks" : "Off — reading the transcript")
                HStack {
                    Button(integration.isCheckingConnections ? "Checking…" : "Check again") { integration.checkConnections() }
                        .disabled(integration.isCheckingConnections)
                    if let at = integration.lastConnectionCheck {
                        Text("Checked \(at.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Nova reaches Claude only through the signed-in claude tool, with your own account. Toplet never reads or sends your Claude token for this.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Connections")
            }
            .onAppear { if integration.lastConnectionCheck == nil { integration.checkConnections() } }

            Section {
                Toggle("Hold fn to talk", isOn: Binding(get: { settings.holdFnToTalk }, set: { on in
                    settings.holdFnToTalk = on
                    // Ask macOS only now, because the person turned it on.
                    if on && !permissions.isAccessibilityTrusted { permissions.requestAccessibility() }
                }))
                .settingsHighlight(id: highlightID("Hold fn to talk"))
                if settings.holdFnToTalk {
                    LabeledContent("Accessibility", value: permissions.isAccessibilityTrusted ? "Allowed" : "Not allowed")
                    if !permissions.isAccessibilityTrusted {
                        Button("Open Accessibility settings") { permissions.openAccessibilitySettings() }
                    }
                    Text("Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing”, or fn also opens emoji or dictation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: $settings.askClaudeWhenNoSession) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ask Claude when no session listens")
                        Text("With no Claude Code session open, Nova sends your spoken questions and instructions to its own Claude session and speaks the answer. Short replies like “okay” are never sent.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsHighlight(id: highlightID("Ask Claude when no session listens"))
                TextField("Custom parlar path", text: $settings.parlarPath, prompt: Text("Found automatically"))
                    .settingsHighlight(id: highlightID("Custom parlar path"))
            } header: {
                Text("Voice")
            }

            Section {
                Picker("Answers from", selection: Binding(get: { integration.provider }, set: { integration.setProvider($0) })) {
                    ForEach(NovaProvider.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .settingsHighlight(id: highlightID("Answers from"))
                Text(integration.providerProblem ?? "Which model answers Nova's own questions when no session takes them. The same as saying “switch to Codex”. A session you opened yourself is never moved.")
                    .font(.caption)
                    .foregroundStyle(integration.providerProblem == nil ? Color.secondary : Color.orange)
            } header: {
                Text("Model")
            }

            Section {
                Picker("Voice personality", selection: Binding(get: { integration.persona }, set: { integration.setPersona($0) })) {
                    ForEach(integration.personas, id: \.self) { Text($0.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                .settingsHighlight(id: highlightID("Voice personality"))
                Text("The same setting as saying “switch to butler mode”. parlar uses it from the next thing Claude says.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Personality")
            }

            Section {
                if let gate = integration.wakeGate {
                    Toggle("Listen only after “\(integration.wakePhrase)”", isOn: Binding(get: { gate }, set: { integration.setWakeGate($0) }))
                        .settingsHighlight(id: highlightID("Wake word"))
                    Text(gate ? "Nova hears you only after you say “\(integration.wakePhrase)”." : "Always listening: everything you say goes to Claude.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("The running parlar has no wake word set up, so Nova always listens.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Wake word")
            }

            Section {
                Toggle("Start talking when Nova starts", isOn: $settings.autoStartVoice)
                    .settingsHighlight(id: highlightID("Start talking when Nova starts"))
                Toggle("Follow the session that has voice focus", isOn: $settings.followFocusedSession)
                Toggle("Restore voice focus when none is set", isOn: $settings.autoRefocus)
                Toggle("Turn voice back on if it stops by itself", isOn: $settings.keepVoiceOn)
                Toggle(isOn: $settings.autoNewSession) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open a new session for new work when the current one is busy")
                        Text("A session opened this way starts real work in that folder, without its folder settings. It never opens while another one runs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .settingsHighlight(id: highlightID("Open a new session for new work"))
            } header: {
                Text("Behaviour")
            }

            Section {
                Toggle("Keep conversation history", isOn: $settings.keepHistory)
                    .settingsHighlight(id: highlightID("Keep conversation history"))
                Text("Kept in ~/Library/Application Support/Nova/conversation.json, readable only by you.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Conversation")
            }

            Section {
                Text("Nova does not use the microphone. parlar records, and macOS shows its recording indicator. Nova reads Claude Code transcripts on this Mac only and sends nothing over the network itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Privacy")
            }
        }
        .navigationTitle("Nova")
        .onAppear {
            permissions.refresh()
            integration.refreshPersona()
            integration.refreshProvider()
            integration.refreshWake()
        }
    }

    private var accountText: String {
        guard let a = integration.claudeAccount else {
            return integration.isCheckingConnections ? "Checking…" : "Unknown — is Claude Code installed?"
        }
        guard a.loggedIn else { return "Not signed in — run claude, then /login" }
        var parts = ["Signed in"]
        if let plan = a.planLabel { parts.append(plan) }
        if let until = a.expiresAt { parts.append("until \(until.formatted(date: .abbreviated, time: .omitted))") }
        return parts.joined(separator: " · ")
    }

    private func limitText(_ w: ClaudeCLIUsagePayload.Window?) -> String {
        guard let w else { return integration.isCheckingConnections ? "Checking…" : "Unavailable" }
        let used = "\(Int(w.usedPercent.rounded()))% used"
        guard let at = w.resetsAt else { return used }
        let sameDay = Calendar.current.isDateInToday(at)
        return "\(used) · resets \(sameDay ? at.formatted(date: .omitted, time: .shortened) : at.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }

    private var statusText: String {
        switch integration.state {
        case .off: return builtIn ? "Starting…" : "Off"
        case .waitingForNovaApp: return "Waiting — another Nova (Nova.app) holds the lock"
        case .running: return "Running inside Toplet"
        }
    }
}
