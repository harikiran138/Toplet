import AppKit
import NovaActivityMonitor
import NovaClaudeConnector
import NovaConversation
import NovaCore
import NovaEmotion
import NovaSessionManager
import SwiftUI

/// The floating companion: the pill, and the panel that opens beneath it.
public struct CompanionView: View {
    @ObservedObject var model: CompanionModel
    var onOpenSettings: () -> Void

    public init(model: CompanionModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.settings.miniMode { MiniPillView(model: model) } else { PillView(model: model) }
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
                .frame(maxWidth: 480 * model.settings.companionScale, alignment: .leading)
                .background(GlassBackground(cornerRadius: 18))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Your words were not delivered")
            }
            if let waited = model.turns.queuedSeconds, model.droppedSpeech == nil {
                Text("Claude is busy, so your words are queued (\(waited) s). They arrive when it finishes its step.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NovaTheme.text)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(maxWidth: 480 * model.settings.companionScale, alignment: .leading)
                    .background(GlassBackground(cornerRadius: 18))
                    .accessibilityLabel("Your words are queued for \(waited) seconds while Claude is busy")
            }
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NovaTheme.text)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(maxWidth: 480 * model.settings.companionScale, alignment: .leading)
                    .background(GlassBackground(cornerRadius: 18))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityLabel("Notice: \(toast)")
            }
            if model.isExpanded && !model.settings.miniMode {
                ExpandedPanel(model: model, onOpenSettings: onOpenSettings)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .onAppear { model.refreshDevices() }
            }
        }
        .padding(14) // room for the shadow
        .fixedSize()
        .environment(\.novaGlass, GlassConfig(isLiquid: model.settings.glassStyle == "liquid", tint: model.settings.glassTint))
    }
}

public struct PillView: View {
    @ObservedObject var model: CompanionModel

    public init(model: CompanionModel) { self.model = model }

    public var body: some View {
        let s = model.settings.companionScale
        let accent = NovaTheme.accent(for: model.emotion.mood)
        VStack(alignment: .leading, spacing: 18 * s) {
            HStack(spacing: 18 * s) {
                if model.settings.faceOnPill {
                    CompanionFace(mood: model.emotion.mood, phase: model.parlar.phase, voiceLevel: model.voiceLevel, accent: accent, size: 34 * s)
                }
                PromptText(prompt: model.prompt, color: accent, size: 21 * s)
                    .layoutPriority(1)
                Spacer(minLength: 12 * s)
                Button(action: model.toggleMute) {
                    Image(systemName: model.parlar.micMuted ? "mic.slash" : "mic.fill")
                        .font(.system(size: 19 * s, weight: .medium))
                        .foregroundStyle(model.parlar.micMuted ? NovaTheme.aquaDim : accent)
                        .frame(width: 26 * s, height: 26 * s)
                }
                .buttonStyle(.plain)
                .help(model.parlar.micMuted ? "Unmute" : "Mute")
                .accessibilityLabel(model.parlar.micMuted ? "Unmute microphone" : "Mute microphone")
                .disabled(!model.parlar.phase.isLive)

                MeterDots(meter: model.meter, color: accent, dot: 6 * s, gap: 5 * s)
                    .accessibilityLabel("Voice level")

                Button(action: model.toggleVoice) {
                    Group {
                        if model.parlar.active {
                            RoundedRectangle(cornerRadius: 4 * s, style: .continuous).fill(accent).frame(width: 20 * s, height: 20 * s)
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 17 * s)).foregroundStyle(accent)
                        }
                    }
                    .frame(width: 26 * s, height: 26 * s)
                }
                .buttonStyle(.plain)
                .help(model.parlar.active ? "Stop the conversation" : "Start talking")
                .accessibilityLabel(model.parlar.active ? "Stop voice conversation" : "Start voice conversation")
                .disabled(model.parlar.phase == .unavailable)
            }

            Button { model.toggleDetails() } label: {
                Text(model.headline)
                    .font(.system(size: 19 * s))
                    .foregroundStyle(NovaTheme.text)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Older words fade, as in the design.
                    .mask(LinearGradient(colors: [.white.opacity(0.55), .white], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isExpanded ? "Hide details" : "Show details")
        }
        .padding(.horizontal, 34 * s)
        .padding(.vertical, 26 * s)
        .frame(width: 480 * s)
        .background(GlassBackground(cornerRadius: 58 * s))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .overlay(alignment: .topLeading) { RecordingDot(isOn: model.parlar.phase.isLive && !model.parlar.micMuted, inset: 30 * s) }
        .overlay(alignment: .bottomLeading) { ResizeCorner(model: model).offset(x: -8, y: 8) }
        // Pinch on a trackpad to resize; right-click for size steps.
        .simultaneousGesture(MagnifyGesture().onEnded { value in model.settings.setScale(s * value.magnification) })
        .contextMenu {
            Button("Larger") { model.settings.growCompanion() }
            Button("Smaller") { model.settings.shrinkCompanion() }
            Button("Default size") { model.settings.resetCompanionSize() }
            Button("Mini mode") { model.toggleMini() }
            Text("Size: \(Int((model.settings.companionScale * 100).rounded()))%")
        }
    }
}

/// The shorter pill: one line with the state, the mic, the level meter and start or stop. Tap the state to
/// open the details; the corner button goes back to the full pill.
public struct MiniPillView: View {
    @ObservedObject var model: CompanionModel

    public init(model: CompanionModel) { self.model = model }

    public var body: some View {
        let s = model.settings.companionScale
        let accent = NovaTheme.accent(for: model.emotion.mood)
        HStack(spacing: 14 * s) {
            Button { model.toggleDetails() } label: {
                PromptText(prompt: model.prompt, color: accent, size: 16 * s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.headline)
            .accessibilityLabel("Nova: \(model.prompt.plain). \(model.headline)")
            .layoutPriority(1)
            Spacer(minLength: 8 * s)
            Button(action: model.toggleMute) {
                Image(systemName: model.parlar.micMuted ? "mic.slash" : "mic.fill")
                    .font(.system(size: 14 * s, weight: .medium))
                    .foregroundStyle(model.parlar.micMuted ? NovaTheme.aquaDim : accent)
                    .frame(width: 20 * s, height: 20 * s)
            }
            .buttonStyle(.plain)
            .help(model.parlar.micMuted ? "Unmute" : "Mute")
            .accessibilityLabel(model.parlar.micMuted ? "Unmute microphone" : "Mute microphone")
            .disabled(!model.parlar.phase.isLive)
            MeterDots(meter: model.meter, color: accent, dot: 4 * s, gap: 3.5 * s)
                .accessibilityLabel("Voice level")
            Button(action: model.toggleVoice) {
                Group {
                    if model.parlar.active {
                        RoundedRectangle(cornerRadius: 3 * s, style: .continuous).fill(accent).frame(width: 14 * s, height: 14 * s)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 13 * s)).foregroundStyle(accent)
                    }
                }
                .frame(width: 20 * s, height: 20 * s)
            }
            .buttonStyle(.plain)
            .help(model.parlar.active ? "Stop the conversation" : "Start talking")
            .accessibilityLabel(model.parlar.active ? "Stop voice conversation" : "Start voice conversation")
            .disabled(model.parlar.phase == .unavailable)
        }
        .padding(.horizontal, 24 * s)
        .padding(.vertical, 13 * s)
        .frame(width: 340 * s)
        .background(GlassBackground(cornerRadius: 23 * s))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        .overlay(alignment: .topLeading) { RecordingDot(isOn: model.parlar.phase.isLive && !model.parlar.micMuted, inset: 18 * s) }
        .overlay(alignment: .bottomLeading) { ResizeCorner(model: model).offset(x: -8, y: 8) }
        .simultaneousGesture(MagnifyGesture().onEnded { value in model.settings.setScale(s * value.magnification) })
        .contextMenu {
            Button("Full pill") { model.toggleMini() }
            Button("Larger") { model.settings.growCompanion() }
            Button("Smaller") { model.settings.shrinkCompanion() }
            Button("Default size") { model.settings.resetCompanionSize() }
        }
    }
}

/// Size controls at the pill's bottom-left corner: a grip to drag, and − / + with the size
/// while the pointer is over the pill.
struct ResizeCorner: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.left.and.arrow.up.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(NovaTheme.aqua)
                .frame(width: 22, height: 22)
                .background(Circle().fill(NovaTheme.glassBottom.opacity(0.92)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { _ in model.resizeDragChanged(mouse: NSEvent.mouseLocation) }
                        .onEnded { _ in model.resizeDragEnded() }
                )
                .help("Drag to resize Nova")
                .accessibilityLabel("Resize Nova")
            if model.isHoveringPill {
                Button { model.toggleMini() } label: {
                    Image(systemName: model.settings.miniMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(NovaTheme.aqua)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(NovaTheme.glassBottom.opacity(0.92)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(model.settings.miniMode ? "Full pill (⌘M)" : "Mini pill (⌘M)")
                .accessibilityLabel(model.settings.miniMode ? "Switch to the full pill" : "Switch to the mini pill")
                .transition(.opacity)
            }
            if model.isHoveringPill || model.resizeStart != nil {
                HStack(spacing: 4) {
                    sizeButton("minus", "Smaller (⌘−)") { model.settings.shrinkCompanion() }
                    Text("\(Int((model.settings.companionScale * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(NovaTheme.text)
                        .frame(minWidth: 32)
                    sizeButton("plus", "Larger (⌘+)") { model.settings.growCompanion() }
                }
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(Capsule().fill(NovaTheme.glassBottom.opacity(0.92)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.isHoveringPill)
    }

    private func sizeButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(NovaTheme.aqua).frame(width: 14, height: 14)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A small red dot on the pill whenever parlard's mic is open (macOS also shows its own).
struct RecordingDot: View {
    var isOn: Bool
    var inset: CGFloat
    var body: some View {
        if isOn {
            Circle().fill(Color.red).frame(width: 7, height: 7).padding(.leading, inset).padding(.top, 14)
                .accessibilityLabel("Microphone is on")
        }
    }
}

struct PromptText: View {
    var prompt: Prompt
    var color: Color
    var size: CGFloat

    var body: some View {
        var text = Text(prompt.lead)
        if let key = prompt.key { text = text + Text(key).fontWeight(.bold) }
        text = text + Text(prompt.tail)
        return text
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

public struct DotMatrixView: View {
    var levels: [Double]
    var color: Color
    var dot: CGFloat = 6
    var gap: CGFloat = 5

    public var body: some View {
        let grid = DotMatrix.brightness(levels: levels)
        VStack(spacing: gap) {
            ForEach(0..<DotMatrix.rows, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<DotMatrix.columns, id: \.self) { col in
                        Circle().fill(color.opacity(grid[row][col])).frame(width: dot, height: dot)
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.08), value: levels)
    }
}

/// Details under the pill, in three tabs.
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
            Button("Settings", action: onOpenSettings).buttonStyle(.plain).font(.system(size: 12)).fixedSize()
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
                Text("Routing: \(activity.taskFirstRouting)").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).fixedSize()
                    .help("Task-first routing, from ~/.claude/task-first-workflow.state")
            }
            if !activity.plan.isEmpty {
                ProgressView(value: activity.progress ?? 0).tint(NovaTheme.aqua)
                ForEach(activity.plan.prefix(6)) { step in
                    HStack(spacing: 8) {
                        Image(systemName: step.status == .completed ? "checkmark.circle.fill" : step.status == .inProgress ? "circle.dotted" : "circle")
                            .foregroundStyle(step.status == .pending ? NovaTheme.text.opacity(0.4) : NovaTheme.aqua)
                        Text(step.content).font(.system(size: 12)).lineLimit(1)
                            .foregroundStyle(step.status == .completed ? NovaTheme.text.opacity(0.55) : NovaTheme.text)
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
                        Text(tool.summary).font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(1)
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
                Text("No skills used yet in what Nova has read.").font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            ForEach(activity.skills.suffix(6).reversed()) { skill in
                HStack(spacing: 8) {
                    Text(skill.isDone ? "done" : "active").font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(skill.isDone ? NovaTheme.text.opacity(0.5) : NovaTheme.aqua)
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
                Button { Task { await git.refresh() } } label: { Image(systemName: "arrow.clockwise") }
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
            if let note = git.note { Text(note).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)) }
            if let error = git.error { Text(error).font(.system(size: 11)).foregroundStyle(NovaTheme.failure) }
            if git.files.isEmpty && git.error == nil {
                Text(git.isScanning ? "Checking git… If macOS asks to allow Nova into this folder, answer that first." : git.root == nil ? "Waiting for a session folder." : git.repo == nil ? "No git repository here." : "No changes.").font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.5))
            } else {
                Text("\(git.files.count) file\(git.files.count == 1 ? "" : "s") changed").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6))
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
                                    .foregroundStyle(line.kind == .hunk ? NovaTheme.text.opacity(0.5) : NovaTheme.text)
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
                Text("Nothing said yet in this run of Nova.").font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            ForEach(model.conversation.lines.suffix(8)) { line in
                HStack(alignment: .top, spacing: 6) {
                    Text(line.speaker == .user ? "You" : line.speaker == .nova ? "Nova" : "Claude").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(line.speaker == .user ? NovaTheme.aqua : line.speaker == .nova ? NovaTheme.aquaDim : NovaTheme.text)
                    Text(line.text).font(.system(size: 12)).lineLimit(3)
                }
            }
            if !model.conversation.lines.isEmpty {
                Button("Clear conversation") { model.conversation.clear() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6))
            }
            if model.memory.isAvailable { MemorySection(model: model, memory: model.memory) }
            TextField("Type to Claude…", text: $model.draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
                .onSubmit {
                    model.send(model.draft)
                    model.draft = ""
                }
                .accessibilityLabel("Message to the focused Claude session")
            if let status = model.status { Text(status).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)) }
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
                    Button("Stop") { session.stop() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.failure)
                }
            }
            if session.claudeBinary == nil {
                Text("Claude Code was not found on this Mac.").font(.system(size: 11)).foregroundStyle(NovaTheme.failure)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if session.lines.isEmpty {
                        Text("Start a Claude session that Nova runs itself. Its permission requests come to you here as approval dialogs. It runs without your personal hooks and plugins.")
                            .font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.55))
                    }
                    ForEach(session.lines.suffix(40)) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Text(label(line.kind)).font(.system(size: 11, weight: .semibold)).foregroundStyle(color(line.kind)).frame(width: 46, alignment: .leading)
                            Text(line.text).font(.system(size: 12, design: line.kind == .tool ? .monospaced : .default)).lineLimit(line.kind == .claude ? 6 : 2)
                                .foregroundStyle(line.kind == .note ? NovaTheme.text.opacity(0.6) : NovaTheme.text)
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
                    Button("Review…") { model.managedNeedsReview() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                }
            }
            HStack(spacing: 8) {
                TextField(session.folder == nil ? "Choose a folder first" : (session.sessionID == nil ? "Ask Claude to…" : "Reply to Claude…"), text: $model.runDraft)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
                    .disabled(session.folder == nil || session.isRunning)
                    .onSubmit {
                        session.send(model.runDraft)
                        model.runDraft = ""
                    }
                    .accessibilityLabel("Message to Nova's Claude session")
                if session.isRunning { ProgressView().controlSize(.small) }
            }
            if session.totalCost > 0 {
                Text(String(format: "This session so far: $%.3f", session.totalCost)).font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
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
                if let v = status.version { Text("v\(v)").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5)) }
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
                Text("Heard: \(heard)").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(2)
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
        VStack(alignment: .leading, spacing: 5) {
            Text("Progress").font(.system(size: 12, weight: .semibold))
            ForEach(milestones.suffix(5).reversed()) { m in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon(m.kind)).foregroundStyle(color(m.kind)).frame(width: 14)
                    Text(m.text).font(.system(size: 12)).lineLimit(2)
                    Spacer(minLength: 4)
                    Text(EngineSection.ago(m.at)).font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.45)).fixedSize()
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
                Text("\(summary.turns) turns · typical / slowest 10%").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            row("After you stop talking", summary.endOfTurn)
            row("Until Claude gets it", summary.delivery)
            row("Until Claude replies", summary.reply)
            row("   running tools", summary.tools)
            row("   thinking", summary.model)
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

    @ViewBuilder private func row(_ label: String, _ stat: TurnSummary.Stat?) -> some View {
        if let stat {
            HStack {
                Text(label).foregroundStyle(NovaTheme.text.opacity(0.75))
                Spacer()
                Text("\(Self.seconds(stat.median)) / \(Self.seconds(stat.p90))").monospacedDigit()
            }
        }
    }

    static func seconds(_ ms: Int) -> String { ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000) }
}

/// Your task list from personal memory. On-hold tasks are only counted, so they never nag.
struct TasksSection: View {
    @ObservedObject var memory: PersonalMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Your tasks").font(.system(size: 12, weight: .semibold))
                Spacer()
                if memory.onHoldCount > 0 {
                    Text("\(memory.onHoldCount) on hold").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
                        .help("Parked tasks stay out of the way until you ask about them by name.")
                }
            }
            ForEach(memory.visibleTasks.prefix(4)) { task in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(task.stateLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(color(task.state).opacity(0.22)))
                            .foregroundStyle(color(task.state))
                            .fixedSize()
                        Text(task.title).font(.system(size: 12)).lineLimit(2)
                    }
                    if !task.blocker.isEmpty {
                        Text(task.blocker).font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5)).lineLimit(1).padding(.leading, 4)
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
            Text("Proof: \(evidence)").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(2)
            HStack(spacing: 14) {
                Button("Mark done") { model.acceptCompletion() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                Button("Not yet") { model.dismissCompletion() }.buttonStyle(.plain).font(.system(size: 12))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
    }
}

/// What Nova remembers about you, with your controls: remember, correct, forget, undo.
/// Everything stays on this Mac (pm.py, no network).
struct MemorySection: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var memory: PersonalMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Nova remembers").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(memory.notes.count) notes · this Mac only").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            ForEach(memory.notes.suffix(4).reversed()) { note in
                if model.editingNoteID == note.id {
                    HStack(spacing: 6) {
                        TextField("Correct this note", text: $model.editDraft)
                            .textFieldStyle(.plain).font(.system(size: 12))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))
                            .onSubmit { save(note) }
                        Button("Save") { save(note) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                        Button("Cancel") { model.editingNoteID = nil }.buttonStyle(.plain).font(.system(size: 11))
                    }
                } else {
                    HStack(alignment: .top, spacing: 6) {
                        Text(note.text).font(.system(size: 12)).lineLimit(2)
                        Spacer(minLength: 4)
                        Button { model.editDraft = note.text; model.editingNoteID = note.id } label: { Image(systemName: "pencil") }
                            .buttonStyle(.plain).help("Correct").accessibilityLabel("Correct this note")
                        Button { Task { await memory.forget(note) } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).help("Forget (undo within 24 hours)").accessibilityLabel("Forget this note")
                    }
                }
            }
            if let gone = memory.lastForgotten {
                HStack {
                    Text("Forgot “\(gone.text.prefix(40))”").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(1)
                    Spacer()
                    Button("Undo") { Task { await memory.undoForget() } }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                }
            }
            TextField("Remember something about you…", text: $model.memoryDraft)
                .textFieldStyle(.plain).font(.system(size: 12))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))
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
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
            }
            if let h = model.voiceHealth {
                if let error = h.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6))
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

/// The dot matrix bound to the meter alone, so a level change redraws just these dots.
struct MeterDots: View {
    @ObservedObject var meter: LevelMeter
    var color: Color
    var dot: CGFloat
    var gap: CGFloat
    var body: some View { DotMatrixView(levels: meter.levels, color: color, dot: dot, gap: gap) }
}

