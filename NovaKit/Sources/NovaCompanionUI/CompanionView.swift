import AppKit
import NovaActivityMonitor
import NovaClaudeConnector
import NovaConversation
import NovaCore
import NovaEmotion
import NovaSessionManager
import SwiftUI

/// Nova's details, in tabs, shown by `DetailsPanel` under Toplet's notch.
struct ExpandedPanel: View {
    @ObservedObject var model: CompanionModel
    var onOpenSettings: () -> Void

    var body: some View {
        let s = model.settings.companionScale
        VStack(alignment: .leading, spacing: 14) {
            header(model.activity)
            Picker("View", selection: $model.tab) {
                ForEach(CompanionModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch model.tab {
            case .now: NowTab(model: model)
            case .changes: ChangesTab(git: model.git)
            case .talk: TalkTab(model: model)
            case .run: RunTab(model: model, session: model.managed)
            }
            footer
        }
        .padding(22)
        // The details stay readable when the pill is made small.
        .frame(width: max(420, 480 * s), alignment: .leading)
        .background(GlassBackground(cornerRadius: 26))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        .foregroundStyle(NovaTheme.text)
    }

    private func header(_ activity: ActivityMonitor) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                CompanionFace(mood: model.emotion.mood, phase: model.parlar.phase, voiceLevel: model.voiceLevel,
                              accent: NovaTheme.accent(for: model.emotion.mood), size: 34)
                Text(activity.title ?? activity.project ?? "No session followed")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                personaPicker
                sessionPicker
            }
            HStack(spacing: 10) {
                if let project = activity.project { Label(project, systemImage: "folder").lineLimit(1) }
                if let branch = activity.branch { Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1) }
                if activity.errorCount > 0 {
                    Label("\(activity.errorCount) failed", systemImage: "exclamationmark.triangle").foregroundStyle(NovaTheme.failure)
                }
            }
            .font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.7))
        }
    }

    /// The voice personality, the same setting as saying "switch to butler mode".
    private var personaPicker: some View {
        let current = model.persona
        return Menu {
            ForEach(LocalCommand.personas, id: \.self) { preset in
                Button { model.setPersona(preset) } label: {
                    if preset == current { Label(preset.capitalized, systemImage: "checkmark") } else { Text(preset.capitalized) }
                }
            }
        } label: {
            Label(current.capitalized, systemImage: "theatermasks").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Voice personality: how Claude talks to you (also by voice: \"switch to butler mode\")")
    }

    private var sessionPicker: some View {
        Menu {
            if model.sessions.sessions.isEmpty { Text("No sessions are attached to parlar") }
            ForEach(model.sessions.sessions) { session in
                Button { model.focus(session) } label: {
                    if session.isFocused { Label(session.label, systemImage: "checkmark") } else { Text(session.label) }
                }
            }
        } label: {
            Label("Session", systemImage: "rectangle.stack").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose which Claude session gets your voice")
    }

    /// "MacBook Air Microphone" reads as "MacBook Air" in the footer; the menu shows full names.
    static func shortName(_ name: String) -> String {
        let trimmed = name.replacingOccurrences(of: " Microphone", with: "").replacingOccurrences(of: " Speakers", with: "")
        return trimmed.count > 16 ? String(trimmed.prefix(15)) + "…" : trimmed
    }

    /// Mic or speaker choice, from parlard's device list.
    private func deviceMenu(_ symbol: String, _ list: [AudioDevice], pick: @escaping (AudioDevice) -> Void) -> some View {
        Menu {
            if list.isEmpty { Text("No devices reported by parlar") }
            ForEach(list) { device in
                Button { pick(device) } label: {
                    if device.current { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                }
            }
        } label: {
            Label(Self.shortName(list.first(where: \.current)?.name ?? "Device"), systemImage: symbol).font(.system(size: 11)).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 130)
        .layoutPriority(-1) // gives way to Quiet and Settings in a narrow panel
        .help(symbol == "mic" ? "Microphone" : "Speaker")
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Toggle("Quiet", isOn: Binding(get: { model.parlar.voiceOff }, set: { _ in model.toggleQuiet() }))
                .toggleStyle(.switch).controlSize(.mini).fixedSize().help("Captions only: Claude's replies are not spoken")
            deviceMenu("mic", model.devices.inputs) { model.use(input: $0) }
            deviceMenu("speaker.wave.2", model.devices.outputs) { model.use(output: $0) }
            Spacer()
            Button("Settings", action: onOpenSettings).buttonStyle(NovaTextButtonStyle()).font(.system(size: 12)).fixedSize()
        }
        .font(.system(size: 12))
    }
}

/// Plan with the pet, tool activity, skills used and the routing switch (the mod's skills pane).
struct NowTab: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        let activity = model.activity
        let pet = model.pet
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(pet.face).font(.system(size: 13, design: .monospaced)).foregroundStyle(NovaTheme.aqua)
                Text(pet.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Text("Routing: \(activity.taskFirstRouting)").font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary).fixedSize()
                    .help("Task-first routing, from ~/.claude/task-first-workflow.state")
            }
            if !activity.plan.isEmpty {
                ProgressView(value: activity.progress ?? 0).tint(NovaTheme.aqua)
                ForEach(activity.plan.prefix(6)) { step in
                    HStack(spacing: 8) {
                        Image(systemName: step.status == .completed ? "checkmark.circle.fill" : step.status == .inProgress ? "circle.dotted" : "circle")
                            .foregroundStyle(step.status == .pending ? NovaTheme.text.opacity(0.4) : NovaTheme.aqua)
                        Text(step.content).font(.system(size: 12)).lineLimit(1)
                            .foregroundStyle(step.status == .completed ? NovaTheme.textSecondary : NovaTheme.text)
                    }
                }
            }
            if !activity.tools.isEmpty {
                Text("Activity").font(.system(size: 12, weight: .semibold))
                ForEach(activity.tools.suffix(5).reversed()) { tool in
                    HStack(spacing: 8) {
                        Image(systemName: tool.status == .running ? "circle.dotted" : tool.status == .ok ? "checkmark.circle" : "xmark.octagon")
                            .foregroundStyle(tool.status == .failed ? NovaTheme.failure : NovaTheme.aqua)
                        Text(tool.name).font(.system(size: 12, weight: .medium))
                        Text(tool.summary).font(.system(size: 12)).foregroundStyle(NovaTheme.textSecondary).lineLimit(1)
                    }
                }
            }
            if let offer = model.completionOffer { CompletionOffer(model: model, title: offer.task.title, evidence: offer.evidence) }
            if model.memory.isAvailable && (!model.memory.tasks.isEmpty) { TasksSection(memory: model.memory) }
            if !activity.milestones.isEmpty { ProgressSection(milestones: activity.milestones) }
            if model.turns.summary.turns > 0 || model.pauseLearning != nil {
                TimingSection(summary: model.turns.summary, learned: model.pauseLearning)
            }
            if let engine = model.engine.status { EngineSection(status: engine) }
            VoiceHealthSection(model: model)
            Text("Skills in use").font(.system(size: 12, weight: .semibold))
            if activity.skills.isEmpty {
                Text("No skills used yet in what Nova has read.").font(.system(size: 12)).foregroundStyle(NovaTheme.textSecondary)
            }
            ForEach(activity.skills.suffix(6).reversed()) { skill in
                HStack(spacing: 8) {
                    Text(skill.isDone ? "done" : "active").font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(skill.isDone ? NovaTheme.textSecondary : NovaTheme.aqua)
                    Text(skill.name).font(.system(size: 12)).lineLimit(1)
                }
            }
        }
    }
}

/// The multi-repo diff: repo, compare mode, changed files, and the selected file's diff.
struct ChangesTab: View {
    @ObservedObject var git: GitChangesMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if git.repos.count > 1 {
                    Menu(git.repo?.name ?? "Repo") {
                        ForEach(git.repos) { repo in Button(repo.name) { Task { await git.select(repo: repo) } } }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                } else if let repo = git.repo {
                    Label(repo.name, systemImage: "shippingbox").font(.system(size: 12)).lineLimit(1)
                }
                Picker("Compare", selection: Binding(get: { git.mode }, set: { mode in Task { await git.select(mode: mode) } })) {
                    ForEach(GitChangesMonitor.Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Button { Task { await git.refresh() } } label: { Image(systemName: "arrow.clockwise").novaIconTarget() }
                    .buttonStyle(.plain).help("Rescan").accessibilityLabel("Rescan")
            }
            if git.worktrees.count > 1 {
                Menu {
                    ForEach(git.worktrees) { tree in
                        Button { Task { await git.select(worktree: tree) } } label: {
                            if tree.path == (git.checkout ?? git.repo?.path) { Label(tree.label, systemImage: "checkmark") } else { Text(tree.label) }
                        }
                    }
                } label: {
                    Label(git.worktrees.first(where: { $0.path == (git.checkout ?? git.repo?.path) })?.label ?? "Worktree", systemImage: "arrow.triangle.branch")
                        .font(.system(size: 12)).lineLimit(1)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Compare inside another worktree of this repo")
            }
            if let note = git.note { Text(note).font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary) }
            if let error = git.error { Text(error).font(.system(size: 11)).foregroundStyle(NovaTheme.failure) }
            if git.files.isEmpty && git.error == nil {
                Text(git.isScanning ? "Checking git… If macOS asks to allow Nova into this folder, answer that first." : git.root == nil ? "Waiting for a session folder." : git.repo == nil ? "No git repository here." : "No changes.").font(.system(size: 12)).foregroundStyle(NovaTheme.textSecondary)
            } else {
                Text("\(git.files.count) file\(git.files.count == 1 ? "" : "s") changed").font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(git.files) { file in
                            Button { Task { await git.select(file: file) } } label: {
                                HStack(spacing: 8) {
                                    Text(file.letter).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(color(for: file.letter)).frame(width: 12)
                                    Text(file.path).font(.system(size: 12)).lineLimit(1).truncationMode(.head)
                                        .foregroundStyle(file == git.file ? NovaTheme.aqua : NovaTheme.text)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 120)
                if !git.diff.isEmpty {
                    ScrollView([.vertical, .horizontal]) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(git.diff) { line in
                                Text(line.text.isEmpty ? " " : line.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(line.kind == .hunk ? NovaTheme.textSecondary : NovaTheme.text)
                                    .padding(.horizontal, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(background(for: line.kind))
                            }
                        }
                    }
                    .frame(height: 220)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.22)))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func color(for letter: String) -> Color {
        switch letter {
        case "A", "?": return .green
        case "D": return NovaTheme.failure
        case "R", "C": return .cyan
        default: return .yellow
        }
    }

    private func background(for kind: GitChangesMonitor.DiffLine.Kind) -> Color {
        switch kind {
        case .add: return Color.green.opacity(0.18)
        case .del: return Color.red.opacity(0.18)
        default: return .clear
        }
    }
}

/// The conversation and typing to Claude through parlar.
struct TalkTab: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.conversation.lines.isEmpty {
                Text("Nothing said yet in this run of Nova.").font(.system(size: 12)).foregroundStyle(NovaTheme.textSecondary)
            }
            ForEach(model.conversation.lines.suffix(8)) { line in
                HStack(alignment: .top, spacing: 8) {
                    Text(line.speaker == .user ? "You" : line.speaker == .nova ? "Nova" : "Claude").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(line.speaker == .user ? NovaTheme.aqua : line.speaker == .nova ? NovaTheme.aquaDim : NovaTheme.text)
                        .frame(width: NovaTheme.speakerLabelWidth, alignment: .leading)
                    Text(line.text).font(.system(size: 12)).lineLimit(3)
                }
            }
            if !model.conversation.lines.isEmpty {
                Button("Clear conversation") { model.conversation.clear() }
                    .buttonStyle(NovaTextButtonStyle()).font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary)
            }
            if model.memory.isAvailable { MemorySection(model: model, memory: model.memory) }
            TextField("Type to Claude…", text: $model.draft)
                .font(.system(size: 13))
                .novaField()
                .onSubmit {
                    model.send(model.draft)
                    model.draft = ""
                }
                .accessibilityLabel("Message to the focused Claude session")
            if let status = model.status { Text(status).font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary) }
        }
    }
}

/// A Claude session Nova starts and owns: pick a folder, talk to it, approve what it asks for.
struct RunTab: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var session: ManagedSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { model.chooseFolder() } label: {
                    Label(session.folder?.path.folderName ?? "Choose a folder…", systemImage: "folder.badge.plus").font(.system(size: 12)).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("The folder Claude works in")
                Spacer()
                Picker("Model", selection: $session.model) {
                    ForEach(ManagedSession.models, id: \.self) { Text($0.isEmpty ? "Default model" : $0.capitalized).tag($0) }
                }
                .labelsHidden().fixedSize()
                if session.isRunning {
                    Button("Stop") { session.stop() }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.failure)
                }
            }
            if session.claudeBinary == nil {
                Text("Claude Code was not found on this Mac.").font(.system(size: 11)).foregroundStyle(NovaTheme.failure)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if session.lines.isEmpty {
                        Text("Start a Claude session that Nova runs itself. Its permission requests come to you here as approval dialogs. It runs without your personal hooks and plugins.")
                            .font(.system(size: 12)).foregroundStyle(NovaTheme.textSecondary)
                    }
                    ForEach(session.lines.suffix(40)) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(label(line.kind)).font(.system(size: 11, weight: .semibold)).foregroundStyle(color(line.kind)).frame(width: NovaTheme.speakerLabelWidth, alignment: .leading)
                            Text(line.text).font(.system(size: 12, design: line.kind == .tool ? .monospaced : .default)).lineLimit(line.kind == .claude ? 6 : 2)
                                .foregroundStyle(line.kind == .note ? NovaTheme.textSecondary : NovaTheme.text)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: session.lines.count > 6 ? 220 : nil)
            if !session.pending.isEmpty {
                HStack {
                    Text("Waiting for your approval (\(session.pending.count))").font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                    Spacer()
                    Button("Review…") { model.managedNeedsReview() }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 12, weight: .semibold))
                }
            }
            HStack(spacing: 8) {
                TextField(session.folder == nil ? "Choose a folder first" : (session.sessionID == nil ? "Ask Claude to…" : "Reply to Claude…"), text: $model.runDraft)
                    .font(.system(size: 13))
                    .novaField()
                    .disabled(session.folder == nil || session.isRunning)
                    .onSubmit {
                        session.send(model.runDraft)
                        model.runDraft = ""
                    }
                    .accessibilityLabel("Message to Nova's Claude session")
                if session.isRunning { ProgressView().controlSize(.small) }
            }
            if session.totalCost > 0 {
                Text(String(format: "This session so far: $%.3f", session.totalCost)).font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary)
            }
        }
    }

    private func label(_ kind: ManagedSession.Line.Kind) -> String {
        switch kind {
        case .you: return "You"
        case .claude: return "Claude"
        case .tool: return "Tool"
        case .toolFailed: return "Refused"
        case .note: return "Nova"
        case .error: return "Error"
        }
    }

    private func color(_ kind: ManagedSession.Line.Kind) -> Color {
        switch kind {
        case .you: return NovaTheme.aqua
        case .toolFailed, .error: return NovaTheme.failure
        default: return NovaTheme.text.opacity(0.75)
        }
    }
}

/// The voice engine's live state: its delivery, the last event it reacted to, its narration, and
/// what it heard most recently.
struct EngineSection: View {
    var status: EngineStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Voice engine").font(.system(size: 12, weight: .semibold))
                if let v = status.version { Text("v\(v)").font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary) }
                Spacer()
                if let d = status.delivery {
                    Text(d.capitalized + (status.intensity.map { String(format: " %.0f%%", $0 * 100) } ?? ""))
                        .font(.system(size: 11)).foregroundStyle(NovaTheme.aqua)
                }
            }
            HStack(spacing: 10) {
                if let e = status.lastEvent {
                    Label("\(e)\(status.lastEventAt.map { " · " + Self.ago($0) } ?? "")", systemImage: e == "failure" ? "exclamationmark.triangle" : "bolt")
                        .foregroundStyle(e == "failure" ? NovaTheme.failure : NovaTheme.text.opacity(0.7))
                }
                Label("\(status.narrations) narrated\(status.lastNarrationAt.map { " · last " + Self.ago($0) } ?? "")", systemImage: "text.bubble")
                    .foregroundStyle(NovaTheme.text.opacity(0.7))
                if status.isNarrationHeld { Text("held while you speak").foregroundStyle(NovaTheme.aqua) }
            }
            .font(.system(size: 11)).lineLimit(1)
            if let heard = status.recentlyHeard.last {
                Text("Heard: \(heard)").font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary).lineLimit(2)
            }
        }
    }

    static func ago(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }
}

/// What Claude has been doing, as a person would tell it: newest first, a few lines.
struct ProgressSection: View {
    var milestones: [Milestone]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Progress").font(.system(size: 12, weight: .semibold))
            ForEach(milestones.suffix(5).reversed()) { m in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon(m.kind)).foregroundStyle(color(m.kind)).frame(width: 14)
                    Text(m.text).font(.system(size: 12)).lineLimit(2)
                    Spacer(minLength: 4)
                    Text(EngineSection.ago(m.at)).font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func icon(_ k: Milestone.Kind) -> String {
        switch k {
        case .received, .delivered: return "ear"
        case .started: return "play.circle"
        case .inspecting: return "doc.text.magnifyingglass"
        case .editing: return "pencil"
        case .testsStarted: return "checklist"
        case .testsPassed, .completed: return "checkmark.circle"
        case .testsFailed, .error, .failed: return "exclamationmark.triangle"
        }
    }

    private func color(_ k: Milestone.Kind) -> Color {
        switch k {
        case .testsFailed, .error, .failed: return NovaTheme.failure
        default: return NovaTheme.aqua
        }
    }
}

/// How long each part of a spoken turn takes, measured on your own conversations.
struct TimingSection: View {
    var summary: TurnSummary
    /// Adaptive endpointing's wait after you finish ("0.8 s, learned from 12 pauses"), when it is on.
    var learned: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Conversation timing").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(summary.turns) turns · typical / slowest 10%").font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary)
            }
            row("After you stop talking", summary.endOfTurn)
            row("Until Claude gets it", summary.delivery)
            row("Until Claude replies", summary.reply)
            row("running tools", summary.tools, isPart: true)
            row("thinking", summary.model, isPart: true)
            row("Until you hear it", summary.firstAudio)
            if let learned {
                HStack {
                    Text("Wait after you finish")
                    Spacer()
                    Text(learned).foregroundStyle(NovaTheme.text.opacity(0.7))
                }
            }
        }
        .font(.system(size: 11))
    }

    /// `isPart`: a share of the row above it (tools and thinking inside "Until Claude replies"), set in by 12 pt.
    @ViewBuilder private func row(_ label: String, _ stat: TurnSummary.Stat?, isPart: Bool = false) -> some View {
        if let stat {
            HStack {
                Text(label).foregroundStyle(NovaTheme.textSecondary)
                Spacer()
                Text("\(Self.seconds(stat.median)) / \(Self.seconds(stat.p90))").monospacedDigit()
            }
            .padding(.leading, isPart ? 12 : 0)
        }
    }

    static func seconds(_ ms: Int) -> String { ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000) }
}

/// Your task list from personal memory. On-hold tasks are only counted, so they never nag.
struct TasksSection: View {
    @ObservedObject var memory: PersonalMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Your tasks").font(.system(size: 12, weight: .semibold))
                Spacer()
                if memory.onHoldCount > 0 {
                    Text("\(memory.onHoldCount) on hold").font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary)
                        .help("Parked tasks stay out of the way until you ask about them by name.")
                }
            }
            ForEach(memory.visibleTasks.prefix(4)) { task in
                HStack(alignment: .top, spacing: 8) {
                    Text(task.stateLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(color(task.state).opacity(0.22)))
                        .foregroundStyle(color(task.state))
                        .fixedSize()
                    // The blocker sits under the title it belongs to, on the same leading edge.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title).font(.system(size: 12)).lineLimit(2)
                        if !task.blocker.isEmpty {
                            Text(task.blocker).font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary).lineLimit(1)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func color(_ state: String) -> Color {
        switch state {
        case "done": return NovaTheme.aqua
        case "blocked", "failed": return NovaTheme.failure
        case "needs_verification": return .yellow
        default: return NovaTheme.text.opacity(0.8)
        }
    }
}

/// Passing tests are proof, but you decide whether the task is really finished.
struct CompletionOffer: View {
    @ObservedObject var model: CompanionModel
    var title: String
    var evidence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tests passed for “\(title)”. Mark it done?").font(.system(size: 12, weight: .semibold))
            Text("Proof: \(evidence)").font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary).lineLimit(2)
            HStack(spacing: 12) {
                Button("Mark done") { model.acceptCompletion() }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                Button("Not yet") { model.dismissCompletion() }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 12))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
    }
}

/// What Nova remembers about you, with your controls: remember, correct, forget, undo.
/// Everything stays on this Mac (pm.py, no network).
struct MemorySection: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var memory: PersonalMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Nova remembers").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(memory.notes.count) notes · this Mac only").font(.system(size: 10)).foregroundStyle(NovaTheme.textSecondary)
            }
            ForEach(memory.notes.suffix(4).reversed()) { note in
                if model.editingNoteID == note.id {
                    HStack(spacing: 8) {
                        TextField("Correct this note", text: $model.editDraft)
                            .font(.system(size: 12))
                            .novaField()
                            .onSubmit { save(note) }
                        Button("Save") { save(note) }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 11, weight: .semibold))
                        Button("Cancel") { model.editingNoteID = nil }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 11))
                    }
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        Text(note.text).font(.system(size: 12)).lineLimit(2)
                        Spacer(minLength: 4)
                        Button { model.editDraft = note.text; model.editingNoteID = note.id } label: { Image(systemName: "pencil").novaIconTarget() }
                            .buttonStyle(.plain).help("Correct").accessibilityLabel("Correct this note")
                        Button { Task { await memory.forget(note) } } label: { Image(systemName: "trash").novaIconTarget() }
                            .buttonStyle(.plain).help("Forget (undo within 24 hours)").accessibilityLabel("Forget this note")
                    }
                }
            }
            if let gone = memory.lastForgotten {
                HStack {
                    Text("Forgot “\(gone.text.prefix(40))”").font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary).lineLimit(1)
                    Spacer()
                    Button("Undo") { Task { await memory.undoForget() } }.buttonStyle(NovaTextButtonStyle()).font(.system(size: 11, weight: .semibold))
                }
            }
            TextField("Remember something about you…", text: $model.memoryDraft)
                .font(.system(size: 12))
                .novaField()
                .onSubmit {
                    let text = model.memoryDraft
                    model.memoryDraft = ""
                    Task { await memory.remember(text, tag: "preference") }
                }
                .accessibilityLabel("Something for Nova to remember")
        }
    }

    private func save(_ note: MemoryNote) {
        let text = model.editDraft
        model.editingNoteID = nil
        Task { await memory.correct(note.id, to: text) }
    }
}

/// Where spoken words got lost, from the speech doctor, on request (it reads parlard's log).
struct VoiceHealthSection: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Voice health").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(model.voiceHealth == nil ? "Check" : "Check again") { model.checkVoiceHealth() }
                    .buttonStyle(NovaTextButtonStyle()).font(.system(size: 11, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
            }
            if let h = model.voiceHealth {
                if let error = h.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(NovaTheme.textSecondary)
                } else {
                    Text("\(h.delivered) of \(h.heard) heard lines reached Claude\(h.dropped.isEmpty ? "." : "; \(h.dropped.count) were dropped with nobody listening.")")
                        .font(.system(size: 11)).foregroundStyle(h.dropped.isEmpty ? NovaTheme.text : NovaTheme.failure)
                    ForEach(h.advice.prefix(3), id: \.self) { line in
                        Text("• " + line).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.7)).lineLimit(3)
                    }
                }
            }
        }
    }
}
