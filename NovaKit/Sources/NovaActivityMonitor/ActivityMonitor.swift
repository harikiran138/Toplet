import Combine
import Foundation
import NovaClaudeConnector
import NovaCore

/// Real task awareness for one Claude Code session, built from its transcript: the project and
/// branch, the plan and its progress, recent tool calls with their outcome, and errors.
/// Nothing here is guessed; a value is shown only once the transcript has said it.
@MainActor
public final class ActivityMonitor: ObservableObject {
    public struct ToolActivity: Identifiable, Equatable, Sendable {
        public enum Status: Sendable { case running, ok, failed }
        public let id: String
        public let name: String
        public let summary: String
        public var status: Status
        public let at: Date
    }

    @Published public private(set) var sessionID: String?
    @Published public private(set) var title: String?
    @Published public private(set) var cwd: String?
    @Published public private(set) var branch: String?
    @Published public private(set) var plan: [PlanStep] = []
    @Published public private(set) var tools: [ToolActivity] = []
    @Published public private(set) var errorCount = 0
    @Published public private(set) var lastReply: String?
    @Published public private(set) var isTranscriptFound = false
    /// Skills the session used, newest last (the nova mod's skills pane).
    @Published public private(set) var skills: [SkillUse] = []
    /// The task-first routing switch (`~/.claude/task-first-workflow.state`); missing counts as on.
    @Published public private(set) var taskFirstRouting = "on"

    /// Recent milestones, newest last (the "Progress" list and the pill's live line).
    @Published public private(set) var milestones: [Milestone] = []
    /// Live transcript moments for the turn tracer: prompts, voice deliveries, say calls, turn ends.
    public let timeline = PassthroughSubject<TranscriptEvent, Never>()

    /// When true, tool starts and ends come live from Claude Code's hooks (the host's agents layer, via `applyHook`)
    /// and the transcript keeps supplying only the plan, skills, title, replies and milestones. When false (no hooks,
    /// or the host has no agents layer) the transcript supplies everything, as before.
    public var toolsFromHooks = false
    /// Shadow-mode permission decisions (see `PermissionShadow`): counted here, and appended to
    /// `shadowLogURL` when it is set (the real app only), mode 0600, no command text.
    @Published public private(set) var shadowCounts: [VoicePermission.Decision: Int] = [:]
    public var shadowLogURL: URL?
    private var shadow = PermissionShadow()
    private var tracker = MilestoneTracker()
    /// True while reading the history already in the transcript: state catches up silently.
    private var isCatchingUp = false
    public var isWorking: Bool { tracker.isWorking }
    public var latestMilestone: Milestone? { milestones.last }

    public static let toolLimit = 40
    public static let skillLimit = 100

    public struct SkillUse: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public var isDone: Bool
    }

    let routingFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/task-first-workflow.state")

    private var tailer: TranscriptTailer?
    private var timer: Timer?
    private let locate: (String) -> URL?

    public init(locate: @escaping (String) -> URL? = { TranscriptLocator.find(session: $0) }) {
        self.locate = locate
    }

    public var project: String? { cwd?.folderName }
    public var completedSteps: Int { plan.filter { $0.status == .completed }.count }
    public var currentStep: PlanStep? { plan.first { $0.status == .inProgress } }
    public var progress: Double? { plan.isEmpty ? nil : Double(completedSteps) / Double(plan.count) }

    /// Follows one session; nil stops following.
    public func track(session: String?) {
        // The same session again is nothing to do, unless stop() ended the reading: then follow it afresh, or the
        // plan, title and milestones stay frozen after Nova is switched off and on.
        guard session != sessionID || (session != nil && timer == nil) else { return }
        reset()
        sessionID = session
        guard let session else { return }
        if let url = locate(session) {
            tailer = TranscriptTailer(url: url)
            isTranscriptFound = true
            isCatchingUp = true // the first read is history: no milestones for it
            poll()
        }
        // One read a second; a read with nothing new costs one stat and one seek.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    func poll() {
        readRouting()
        if tailer == nil, let session = sessionID, let url = locate(session) {
            tailer = TranscriptTailer(url: url)
            isTranscriptFound = true
        }
        guard let tailer else { return }
        let lines = tailer.readNewLines()
        for line in lines {
            for event in TranscriptParser.parse(line: line) { apply(event) }
        }
        isCatchingUp = false
    }

    public func apply(_ event: TranscriptEvent) {
        if let milestone = tracker.feed(event), !isCatchingUp {
            milestones.append(milestone)
            if milestones.count > 30 { milestones.removeFirst(milestones.count - 30) }
        }
        // history is followed (who asked, what was read) but only live calls are recorded
        if let record = shadow.feed(event), !isCatchingUp { recordShadow(record) }
        switch event {
        case .prompt, .voiceDelivered, .said, .turnEnded, .toolTimed, .apiError:
            if !isCatchingUp { timeline.send(event) }
        case .toolOutput:
            break
        case let .title(t):
            title = t
        case let .context(c, b):
            if let c, c != cwd { cwd = c }
            if let b, b != branch { branch = b }
        case let .toolUse(id, name, summary):
            if !toolsFromHooks { startTool(id: id, name: name, summary: summary) }
            if name == "Skill" {
                skills.append(SkillUse(id: id, name: summary, isDone: false))
                if skills.count > Self.skillLimit { skills.removeFirst(skills.count - Self.skillLimit) }
            }
        case let .toolResult(id, isError):
            if !toolsFromHooks { endTool(id: id, isError: isError) }
            if let i = skills.lastIndex(where: { $0.id == id }) { skills[i].isDone = true }
        case let .plan(update):
            plan = update.applied(to: plan)
        case let .assistantText(text):
            lastReply = String(text.prefix(400))
        }
    }

    /// A tool start or end from Claude Code's hooks for the followed session (only `.toolUse` and `.toolResult`
    /// matter). Ignored unless `toolsFromHooks` is on, so the two sources never both count one tool.
    public func applyHook(_ event: TranscriptEvent) {
        guard toolsFromHooks, sessionID != nil else { return }
        switch event {
        case let .toolUse(id, name, summary):
            guard !tools.contains(where: { $0.id == id }) else { return }
            startTool(id: id, name: name, summary: summary)
        case let .toolResult(id, isError):
            endTool(id: id, isError: isError)
        default:
            break
        }
    }

    private func startTool(id: String, name: String, summary: String) {
        tools.append(ToolActivity(id: id, name: name, summary: summary, status: .running, at: Date()))
        if tools.count > Self.toolLimit { tools.removeFirst(tools.count - Self.toolLimit) }
    }

    private func endTool(id: String, isError: Bool) {
        if let i = tools.lastIndex(where: { $0.id == id }) {
            guard tools[i].status == .running else { return } // already ended: never count one tool twice
            tools[i].status = isError ? .failed : .ok
        }
        // A tool that scrolled out of the list still counts, as it always did.
        if isError { errorCount += 1 }
    }

    private func recordShadow(_ r: PermissionShadow.Record) {
        shadowCounts[r.decision, default: 0] += 1
        guard let url = shadowLogURL, let line = try? PermissionShadow.encoder.encode(r) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: line + Data("\n".utf8))
    }

    func readRouting() {
        let text = (try? String(contentsOf: routingFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = text == "off" ? "off" : "on"
        if value != taskFirstRouting { taskFirstRouting = value }
    }

    private func reset() {
        stop()
        skills = []
        tailer = nil
        tracker = MilestoneTracker()
        milestones = []
        isTranscriptFound = false
        title = nil
        cwd = nil
        branch = nil
        plan = []
        tools = []
        errorCount = 0
        lastReply = nil
    }
}
