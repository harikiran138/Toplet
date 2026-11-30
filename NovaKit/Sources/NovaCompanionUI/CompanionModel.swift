import Combine
import Foundation
import NovaActivityMonitor
import NovaBrain
import NovaClaudeConnector
import NovaConversation
import NovaCore
import NovaEmotion
import NovaPermissions
import NovaSessionManager
import NovaSettings
import NovaTools
import NovaVoice
import SwiftUI

/// Everything the companion draws, gathered from the modules, plus the actions its controls run.
/// It holds no voice state of its own: parlar is the single source of truth.
@MainActor
public final class CompanionModel: ObservableObject {
    public let parlar: ParlarClient
    public let conversation: ConversationStore
    public let activity: ActivityMonitor
    public let sessions: SessionManager
    public let emotion: EmotionMonitor
    public let settings: NovaSettings
    public let permissions: PermissionCenter
    public let git: GitChangesMonitor
    public let managed: ManagedSession
    public let engine: EngineMonitor
    public let turns: TurnTracer
    /// One line per utterance step, for NovaBench and for finding lost speech (no words kept).
    public let events: UtteranceLog
    private var droppedID: String?
    /// When a live conversation stopped, and whether you stopped it in Nova (then it stays stopped).
    private var voiceStoppedAt: Date?
    private var voiceStoppedByUser = false
    private var voiceRestarts: [Date] = []
    private var gaveUpRestarting = false
    /// When Nova opened sessions of its own (for the cool-down and the hourly limit).
    private var autoOpens: [Date] = []
    /// The task Nova is tracking for the session it opened; `id` is set once pm.py has it.
    private var managedTask: (title: String, id: String?)?
    public let memory: PersonalMemory
    /// A task Claude's work just gave proof for: Nova offers to mark it done; you decide.
    @Published public private(set) var completionOffer: (task: MemoryTask, evidence: String)?
    /// Words parlar released while no session was listening: shown with a Resend button.
    @Published public private(set) var droppedSpeech: String?
    /// The speech doctor's last report (read-only), shown on request.
    @Published public private(set) var voiceHealth: VoiceHealth?
    @Published public var memoryDraft = ""
    @Published public var editingNoteID: String?
    @Published public var editDraft = ""
    /// Asks the app to show a folder picker for a new managed session.
    public var chooseFolder: () -> Void = {}
    @Published public var runDraft = ""

    public enum Tab: String, CaseIterable, Identifiable {
        case now = "Now", changes = "Changes", talk = "Talk", run = "Run"
        public var id: String { rawValue }
    }
    @Published public var tab: Tab = .now
    /// True while the pointer is over the pill: the size controls at its corner show.
    @Published public var isHoveringPill = false { didSet { if isHoveringPill { noteInteraction() } } }
    /// The size and screen point where a corner drag began (screen coordinates, so the
    /// panel moving while it resizes does not skew the drag).
    private var didAutoStart = false
    // Housekeeping: when the details last mattered, whether the person closed them, and the voice-focus repair.
    private var lastInteraction = Date()
    private var lastUserClosed: Date?
    private var seenFailures = 0
    private var lastFocusAttempt: Date?
    private var rememberedFocus: String?
    /// Sessions that held voice focus, newest first: where focus goes back when the focused one ends.
    private var focusHistory: [String] = []
    private var housekeeper: Timer?
    /// Dropped utterances already resent or offered, so none is ever sent twice.
    private var handledDrops: [String] = []

    @Published public var isExpanded = false
    /// The composer's text. Kept here: the command line tools lack SwiftUI's @State macro.
    @Published public var draft = ""
    /// The level meter has its own small state: a change redraws only the dots, never the whole
    /// companion (at 15 times a second that was most of Nova's CPU during a conversation).
    public let meter = LevelMeter()
    public var levels: [Double] { meter.levels }
    @Published public private(set) var status: String?
    /// A short notice under the pill (parlard stopped or came back, a mic problem); clears itself.
    @Published public private(set) var toast: String?
    @Published public private(set) var devices = AudioDevices()
    private var toastWork: DispatchWorkItem?
    private var wasLive = false
    private var wasUnavailable = false

    private var bag = Set<AnyCancellable>()
    /// Meter state: the newest level parlard sent, and the level drawn now, which falls off
    /// smoothly when parlard goes quiet (it sends nothing below 1 %).
    private var latestLevel = 0.0
    private var shownLevel = 0.0
    private var meterTimer: Timer?

    /// Probe, snapshot and measuring runs: Nova watches but never acts. It does not start voice,
    /// move voice focus, change task states or save the conversation.
    public let isReadOnly: Bool

    public init(
        isReadOnly: Bool = false,
        parlar: ParlarClient, conversation: ConversationStore, activity: ActivityMonitor, sessions: SessionManager,
        emotion: EmotionMonitor, settings: NovaSettings, permissions: PermissionCenter, git: GitChangesMonitor, managed: ManagedSession, engine: EngineMonitor, turns: TurnTracer, memory: PersonalMemory,
        events: UtteranceLog? = nil
    ) {
        self.events = events ?? UtteranceLog()
        self.isReadOnly = isReadOnly
        self.engine = engine
        self.turns = turns
        self.memory = memory
        self.git = git
        self.managed = managed
        self.parlar = parlar
        self.conversation = conversation
        self.activity = activity
        self.sessions = sessions
        self.emotion = emotion
        self.settings = settings
        self.permissions = permissions

        // Redraw when any module changes.
        for publisher in [
            parlar.objectWillChange.eraseToAnyPublisher(), conversation.objectWillChange.eraseToAnyPublisher(),
            activity.objectWillChange.eraseToAnyPublisher(), sessions.objectWillChange.eraseToAnyPublisher(),
            emotion.objectWillChange.eraseToAnyPublisher(), settings.objectWillChange.eraseToAnyPublisher(),
            permissions.objectWillChange.eraseToAnyPublisher(), git.objectWillChange.eraseToAnyPublisher(),
            managed.objectWillChange.eraseToAnyPublisher(), engine.objectWillChange.eraseToAnyPublisher(),
        ] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
        parlar.events.sink { [weak self] event in self?.receive(event) }.store(in: &bag)
        // Nova's own session finished a turn you spoke: say the answer.
        managed.$isRunning.removeDuplicates().dropFirst().filter { !$0 }
            .sink { [weak self] _ in DispatchQueue.main.async { self?.finishVoiceRun() } }.store(in: &bag)
        // An approval was answered. Allowed: a run is going and ends in finishVoiceRun. Refused: nothing runs, so
        // the spoken turn is closed here. (Hop first: @Published emits before the value is stored.)
        managed.$pending.map(\.isEmpty).removeDuplicates().dropFirst().filter { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.voiceApprovalAnswered() }.store(in: &bag)
        // Words routed to a session that never took them: offered with Resend instead of lost in silence.
        if !isReadOnly {
            self.events.attachedSessions = { [weak parlar] in Set(parlar?.sessions.compactMap(\.session) ?? []) }
            self.events.onUndelivered = { [weak self] id, session, closed in self?.offerUndelivered(id: id, session: session, closed: closed) }
        }
        // Timing and instant answers use every event with its arrival time.
        parlar.timedEvents.sink { [weak self] pair in self?.hear(pair.0, at: pair.1) }.store(in: &bag)
        activity.timeline.sink { [weak self] event in
            #if NOVA_FAULTS
            if Faults.on(.claudeDisconnect) { return }
            #endif
            switch event {
            case let .apiError(text):
                self?.updateFallback { $0.claudeFailed(text) }
            case .said:
                self?.updateFallback { $0.claudeAnswered() }
            default:
                break
            }
            switch event {
            case let .voiceDelivered(text, at):
                self?.turns.delivered(text: text, at: at ?? Date())
                self?.events.delivered(text: text, at: at ?? Date())
                #if NOVA_FAULTS
                if Faults.on(.duplicateDelivery) { self?.events.delivered(text: text, at: at ?? Date()) }
                #endif
            case let .said(_, at):
                self?.turns.said(at: at ?? Date())
                self?.events.replied(at: at ?? Date())
            case let .toolTimed(id, started, at):
                self?.turns.tool(id: id, started: started, at: at ?? Date())
            default: break
            }
        }.store(in: &bag)
        turns.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        memory.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        managed.onSessionStarted = { [weak self] id in self?.managedSessionStarted(id) }
        managed.onRunEnded = { [weak self] end in self?.managedRunEnded(end) }
        // Verified task events: work started in the task's session moves it to running; passing
        // tests offer "Mark done" with the result as proof. Nothing is marked done on its own.
        activity.$milestones.compactMap(\.last).removeDuplicates().sink { [weak self] m in self?.taskEvent(m) }.store(in: &bag)
        // Notices worth a look: anything parlard flags, and parlard stopping or coming back.
        parlar.$notice.compactMap { $0 }.removeDuplicates().sink { [weak self] text in self?.show(toast: text) }.store(in: &bag)
        parlar.$phase.removeDuplicates().sink { [weak self] p in self?.noticePhase(p) }.store(in: &bag)
        // Keep or drop the saved conversation as the setting changes.
        settings.$keepHistory.removeDuplicates().filter { _ in !isReadOnly }.sink { [weak conversation] keep in
            conversation?.storeURL = keep ? ConversationStore.defaultStoreURL : nil
        }.store(in: &bag)
        // The polled state counts too, for a conversation already on when Nova starts.
        parlar.$phase.removeDuplicates().sink { [weak self] p in p.isLive ? self?.startMeter() : self?.stopMeter() }.store(in: &bag)
        // Follow the session that has voice focus.
        parlar.$sessions.sink { [weak self] list in
            guard let self, self.settings.followFocusedSession else { return }
            self.activity.track(session: list.first(where: \.focused)?.session)
        }.store(in: &bag)
        // Changes follow the session's folder, and refresh a second after a tool that can change
        // files finishes (the mod refreshed after Edit, Write, NotebookEdit and Bash).
        activity.$cwd.removeDuplicates().sink { [weak self] cwd in self?.git.follow(cwd) }.store(in: &bag)
        activity.$tools
            .map { tools in tools.filter { Self.fileTools.contains($0.name) && $0.status != .running }.map(\.id) }
            .removeDuplicates()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.git.refresh() } }
            .store(in: &bag)
        // Auto-start: once parlard first answers, start talking to the focused session.
        parlar.$sessions.sink { [weak self] list in
            guard let self, !self.isReadOnly, !self.didAutoStart, self.settings.autoStartVoice, !list.isEmpty else { return }
            self.didAutoStart = true
            if !self.parlar.active { self.toggleVoice() }
        }.store(in: &bag)
        // A newly failed tool opens the details once, unless the person just closed them.
        activity.$tools.map { tools in tools.filter { $0.status == .failed }.count }.removeDuplicates().dropFirst().sink { [weak self] count in
            guard let self else { return }
            let new = max(0, count - self.seenFailures)
            self.seenFailures = count
            guard self.settings.autoExpandOnFailure, !self.settings.miniMode else { return }
            let closedAgo = self.lastUserClosed.map { Date().timeIntervalSince($0) }
            if PanelRules.shouldExpand(isExpanded: self.isExpanded, newFailures: new, secondsSinceUserClosed: closedAgo) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { self.isExpanded = true }
                self.noteInteraction()
            }
        }.store(in: &bag)
        // Repair a live conversation that has no focused session, as soon as the list changes.
        // (@Published emits before the value is stored, and refocusIfNeeded re-reads parlar: hop first, or it judges
        // the list and phase from before the change.)
        parlar.$sessions.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refocusIfNeeded() }.store(in: &bag)
        // And the moment a conversation comes back (idle reload, parlard restart): that is when the real drops
        // happened, before the session list changed or the 10 s tick came round (NovaBench SPE-023).
        parlar.$phase.removeDuplicates().filter(\.isLive).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refocusIfNeeded() }.store(in: &bag)
        start()
    }

    /// Starts the slow tick: fold the details away after a quiet spell, retry a refocus. Called at creation, and
    /// again by a host that stopped this model and starts it once more.
    public func start() {
        guard housekeeper == nil else { return }
        housekeeper = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.housekeep() }
        }
    }

    /// Nova was switched off: no timer may keep running, or the tick would go on moving voice focus
    /// (`parlar ctl focus`) for a Nova that is off. The meter starts again by itself with the next conversation.
    public func stop() {
        housekeeper?.invalidate()
        housekeeper = nil
        stopMeter()
        statusWork?.cancel()
        statusWork = nil
        if status != nil { status = nil }
    }

    /// True while any of the model's timers is scheduled. For tests.
    var hasTimers: Bool { housekeeper != nil || meterTimer != nil }

    /// Marks that the person (or a tool) just used the panel, so it will not fold away yet.
    public func noteInteraction() { lastInteraction = Date() }

    /// Opens or closes the details for the person. Closing it by hand pauses automatic opening for a while.
    /// In the mini pill there is no room for details, so opening them switches to the full pill
    /// first (the click used to set a state the mini pill never showed, so it did nothing).
    public func toggleDetails() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            if settings.miniMode {
                settings.miniMode = false
                isExpanded = true
            } else {
                isExpanded.toggle()
            }
        }
        if !isExpanded { lastUserClosed = Date() }
        noteInteraction()
    }

    func housekeep(now: Date = Date()) {
        refocusIfNeeded(now)
        guard settings.autoCollapse else { return }
        let lastTool = activity.tools.last?.at ?? .distantPast
        let idle = now.timeIntervalSince(max(lastInteraction, lastTool))
        let busy = activity.tools.contains { $0.status == .running }
        if PanelRules.shouldCollapse(isExpanded: isExpanded, secondsIdle: idle, isHovering: isHoveringPill, isBusy: busy) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { isExpanded = false }
        }
    }

    /// parlard drops what it hears when no session holds voice focus. If a conversation is on and nobody
    /// has focus, give it back to the session that had it (or the only one attached). Never steals focus.
    func refocusIfNeeded(_ now: Date = Date()) {
        let list = parlar.sessions
        let focusedID = list.first(where: \.focused)?.session
        if let focusedID {
            rememberedFocus = focusedID
            if focusHistory.first != focusedID { focusHistory = FocusRules.remember(focusedID, in: focusHistory) }
        }
        guard settings.autoRefocus, !isReadOnly else { return }
        guard let id = FocusRules.sessionToFocus(
            ids: list.compactMap(\.session), focusedID: focusedID, remembered: rememberedFocus,
            isLive: parlar.phase.isLive, secondsSinceAttempt: lastFocusAttempt.map { now.timeIntervalSince($0) },
            history: focusHistory
        ) else { return }
        lastFocusAttempt = now
        // Logged so a real repair can be confirmed later: log show --predicate 'subsystem == "dev.nova.app"'
        NovaLog.voice.notice("voice focus was lost during a conversation; restoring it to \(id, privacy: .public)")
        Task {
            await parlar.focus(id)
            await parlar.refreshState()
            show(toast: "Voice focus restored.", for: 3)
        }
    }

    /// Every parlar event with its arrival time: the turn tracer, and an instant answer when you
    /// ask how the work is going (Claude still gets your words; Nova just answers first).
    func hear(_ event: ParlarEvent, at: Date) {
        turns.ingest(event, at: at)
        if case let .local(text) = event {
            Task { await runLocal(text) }
            return
        }
        if case let .unclaimed(text) = event {
            Task { await answerWithBrain(text) }
            return
        }
        if case let .ask(id, text) = event {
            Task { await answerAsk(id, text) }
            return
        }
        guard case let .caption(c) = event, c.who == "user", !c.partial else { return }
        let id = events.captured(text: c.text, at: at)
        rememberSpeech(id, c.text)
        #if NOVA_FAULTS
        if Faults.on(.restart) { exit(75) }
        #endif
        guard !c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if Intent.of(c.text) == .statusQuestion { answerStatus() }
        if let command = LocalCommand.match(c.text) { run(command) } else { learnStyle(from: c.text) }
        checkDelivered(c.text, id: id)
        considerNewSession(c.text)
    }

    /// New work spoken while the current session is busy gets a session of its own, tracked in your task
    /// list. Strict on purpose (see `NewWorkRule`): starting a session is real work. parlar still hands
    /// your words to the focused session, which Nova cannot stop; the new session is the one tracked here.
    func considerNewSession(_ text: String, now: Date = Date()) {
        guard !isReadOnly else { return }
        let folder = parlar.focusedSession.map { URL(fileURLWithPath: $0.cwd) }
        autoOpens.removeAll { now.timeIntervalSince($0) > 3600 }
        let decision = NewWorkRule.decide(
            text: text, enabled: settings.autoNewSession && managed.claudeBinary != nil, focusedIsBusy: activity.isWorking,
            managedRunning: managed.isRunning, hasFolder: folder != nil,
            secondsSinceLast: autoOpens.last.map { now.timeIntervalSince($0) }, opensThisHour: autoOpens.count)
        guard case let .open(title, request) = decision, let folder else { return }
        autoOpens.append(now)
        managedTask = (title, nil)
        NovaLog.voice.notice("opening a new session for new work")
        managed.startNew(in: folder, prompt: request)
        let said = "Opened a new session for: \(title)"
        conversation.addNova(said)
        show(toast: said, for: 6)
    }

    func managedSessionStarted(_ sessionID: String) {
        guard !isReadOnly, let work = managedTask else { return }
        Task {
            if let id = work.id {
                await memory.track(id, state: "running")
            } else if let id = await memory.addTask(title: work.title, project: managed.folder?.lastPathComponent ?? "", session: sessionID) {
                managedTask?.id = id
                await memory.track(id, state: "running")
            }
        }
    }

    /// Every state change goes to pm.py. Finished work is "needs checking" with Claude's own words as the
    /// note, never "done": done needs your click and proof.
    func managedRunEnded(_ end: ManagedSession.RunEnd) {
        guard !isReadOnly, let work = managedTask else { return }
        let state: String, blocker: String
        var evidence = ""
        if !end.denials.isEmpty {
            (state, blocker) = ("blocked", "waiting for your approval of \(end.denials.count) call\(end.denials.count == 1 ? "" : "s") in Nova")
        } else if end.status == 0 {
            let said = end.lastText.map { StatusAnswer.firstSentence($0) } ?? ""
            (state, blocker) = ("needs_verification", "")
            evidence = "Claude session \(end.sessionID?.prefix(8) ?? "?") finished" + (said.isEmpty ? "." : ": \(said)")
            conversation.addNova("The new session finished “\(work.title)”." + (said.isEmpty ? "" : " \(said)"))
        } else if end.status == 15 {
            (state, blocker) = ("cancelled", "")
        } else {
            (state, blocker) = ("failed", "Claude Code exited with code \(end.status)")
            conversation.addNova("The new session for “\(work.title)” stopped with an error.")
        }
        if state != "blocked" { managedTask = nil }
        let project = managed.folder?.lastPathComponent ?? ""
        Task {
            var id = work.id
            if id == nil { id = await memory.addTask(title: work.title, project: project, session: end.sessionID) } // never started
            if let id { await memory.track(id, state: state, blocker: blocker, evidence: evidence) }
        }
    }

    /// parlard drops what it hears when no session has voice focus, and says nothing. Check the real state
    /// right after a finished turn. If nobody was listening, send the words again to the session that had focus
    /// a moment ago, or keep them on screen with a Resend button (see `DropRecovery`). Never silent, never twice.
    func checkDelivered(_ text: String, id: String? = nil) {
        Task {
            let known = await parlar.refreshState()
            if let id { events.routed(id, session: parlar.focusedSession?.session, known: known) }
            let key = id ?? text
            let action = DropRecovery.decide(
                stateKnown: known, focusedID: parlar.focusedSession?.session, attached: parlar.sessions.compactMap(\.session),
                lastFocused: parlar.lastFocusedSession, secondsSinceFocusSeen: parlar.lastFocusSeenAt.map { Date().timeIntervalSince($0) },
                alreadyHandled: handledDrops.contains(key), autoResend: settings.autoRefocus && !isReadOnly)
            guard action != .none else { return }
            handledDrops.append(key)   // before any await, so a second check can not act on the same words
            if handledDrops.count > 200 { handledDrops.removeFirst(handledDrops.count - 200) }
            // parlard writes the drop line as it releases the words; give it a moment, then require it.
            var confirmed = false
            if case .resend = action {
                for _ in 0..<3 where !confirmed {
                    confirmed = DropRecovery.confirmedDropped(logTail: DropRecovery.logTail(), text: text)
                    if !confirmed { try? await Task.sleep(nanoseconds: 150_000_000) }
                }
            }
            guard case let .resend(target) = action, confirmed else {
                droppedID = id
                droppedSpeech = text
                NovaLog.voice.notice("an utterance was released with no session in focus")
                return
            }
            NovaLog.voice.notice("an utterance was released with no session in focus; sending it once to \(target, privacy: .public), which had focus a moment ago")
            await parlar.focus(target)
            let ok = await parlar.send(text: text)
            if ok {
                if let id { events.resent(id, session: target) }
                show(toast: "Voice focus was lost for a moment, so Nova sent your words again: “\(text.prefix(50))”", for: 6)
            } else {
                droppedID = id   // could not send: the person decides, with the words on screen
                droppedSpeech = text
            }
        }
    }

    /// Where Nova's own Claude session runs when no Claude Code session is open: a private, empty folder, so
    /// Claude can not touch a project without an approval you give on screen.
    public static var defaultOwnSessionFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/Workspace")
    }

    var ownSessionFolder = CompanionModel.defaultOwnSessionFolder

    /// True from a spoken turn sent to Nova's own session until its reply is shown and spoken (or it is refused).
    private var isVoiceRunOpen = false
    /// The last line before a voice-started run, so its reply can be found after the capped list has rolled over.
    private var voiceRunAfter: UUID?

    /// Voice with no Claude Code session to take it: Nova's own session (the signed-in `claude` tool, your
    /// account) answers, and the reply is shown and spoken. Works without Claude Code open in any window.
    func askOwnSession(_ text: String) {
        guard !isReadOnly else { return }
        // Only real requests start a Claude turn on your plan: "okay", "yeah", a fragment or small talk never do.
        guard Self.worthAskingClaude(text) else { return }
        switch NovaProvider.current {
        case .codex:
            askCodex(text)
            return
        case .local:
            show(toast: "The local model isn't set up on this Mac, so Nova can't answer that offline.", for: 5)
            return
        case .claude:
            break
        }
        guard settings.askClaudeWhenNoSession else {
            show(toast: "No Claude Code session is listening. Open one, or switch on “Ask Claude when no session listens” in Settings › Nova.", for: 6)
            return
        }
        guard !managed.isRunning, !isRecalling else {
            show(toast: "Nova's Claude session is still answering. Say it again in a moment.", for: 5)
            return
        }
        // Only ever Nova's private folder, never a project you opened in the Run tab: a turn nobody clicked must not
        // reach a project's files, its trusted settings or its MCP servers. A project session stays untouched.
        let folder = ownSessionFolder
        if let open = managed.folder, open.standardizedFileURL != folder.standardizedFileURL {
            // A project session that is waiting for your approval is still in use: leave it alone and say so.
            guard managed.pending.isEmpty else {
                show(toast: "No Claude Code session took that, and Nova's Claude session is waiting for your approval in \(open.lastPathComponent), so Nova didn't send it there.", for: 6)
                return
            }
            // An idle one is set aside (and picked up again when you choose its folder): the voice turn goes to
            // Nova's private folder, or one project opened once (by you in Run, or by Nova for new work) would
            // refuse every later question until a restart.
            NovaLog.voice.notice("leaving the idle project session for Nova's own folder to answer a spoken question")
        }
        if managed.folder?.standardizedFileURL != folder.standardizedFileURL {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            managed.use(folder: folder, parkingCurrent: true)
        }
        if managed.trustFolderConfig { managed.setTrust(false) } // voice never loads folder settings or MCP servers
        voiceRunAfter = managed.lines.last?.id
        isVoiceRunOpen = true
        isRecalling = true
        show(toast: "No Claude Code session is open, so Nova is asking Claude itself.", for: 4)
        // Nova's own session loads none of your hooks, so the memory the prompt hook would add is fetched here.
        Task { [weak self] in
            let recalled = await self?.memory.recall(text) ?? ""
            await MainActor.run {
                guard let self else { return }
                self.isRecalling = false
                self.managed.send(Self.spokenPrompt(text, memory: recalled))
                // Claude Code missing or failing to start never flips isRunning, so no run would end to report it.
                if !self.managed.isRunning { self.finishVoiceRun() }
            }
        }
    }

    /// True between a spoken turn being accepted and its memory lookup finishing, so a second one cannot slip in.
    private var isRecalling = false

    /// What Nova sends for a spoken request: your words, the relevant memory notes if any, and how to answer.
    nonisolated static func spokenPrompt(_ text: String, memory: String) -> String {
        let notes = memory.trimmingCharacters(in: .whitespacesAndNewlines)
        return text + (notes.isEmpty ? "" : "\n\n" + notes)
            + "\n\n(Said aloud to Nova. Answer in two or three short spoken sentences, without code or lists.)"
    }

    /// The Codex thread of Nova's own session, so a follow-up question continues it.
    var codexThread: String?
    private var codexRunning = false

    /// Ask Codex (the signed-in `codex` tool, read-only, in Nova's private folder) and say its answer.
    func askCodex(_ text: String) {
        guard !isReadOnly, Self.worthAskingClaude(text) else { return }
        guard !codexRunning else {
            show(toast: "Codex is still answering. Say it again in a moment.", for: 5)
            return
        }
        codexRunning = true
        show(toast: "Asking Codex.", for: 4)
        let folder = ownSessionFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let thread = codexThread
        Task { [weak self] in
            let recalled = await self?.memory.recall(text) ?? ""
            let reply = await CodexTurn.ask(Self.spokenPrompt(text, memory: recalled), folder: folder, resume: thread)
            await MainActor.run {
                guard let self else { return }
                self.codexRunning = false
                if let id = reply.threadID { self.codexThread = id }
                guard reply.error == nil, !reply.text.isEmpty else {
                    let why = reply.error ?? "Codex had nothing to say to that."
                    self.show(toast: why, for: 6)
                    Task { await self.parlar.speak(why) }
                    return
                }
                self.show(toast: reply.text, for: 15)
                Task { await self.parlar.speak(String(reply.text.prefix(500))) }
            }
        }
    }

    /// Make `provider` answer Nova's own questions. Nil on success, or why it can't be chosen (said to you, not thrown).
    /// A button and the spoken "switch to Codex" both come here.
    @discardableResult
    public func chooseProvider(_ provider: NovaProvider) -> String? {
        if provider == .local, brain == nil { return "The local model isn't set up on this Mac." }
        if provider == .codex, CodexTurn.locate() == nil { return "Codex isn't installed here." }
        NovaProvider.current = provider
        return nil
    }

    /// "switch to Codex" and friends: Nova's own answers come from that model from now on.
    func switchProvider(to provider: NovaProvider) async {
        let say = chooseProvider(provider) ?? "Okay. Nova's own answers now come from \(provider.spokenName)."
        show(toast: say, for: 5)
        await parlar.speak(say)
    }

    /// A question or an instruction of at least three words; everything else stays on your Mac.
    static func worthAskingClaude(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).count
        switch Intent.of(text) {
        case .question, .instruction, .statusQuestion: return words >= 3
        default: return false
        }
    }

    /// A voice-started run ended: show and speak Claude's reply. A run waiting for your approval speaks later.
    func finishVoiceRun() {
        guard isVoiceRunOpen else { return }
        guard managed.pending.isEmpty else { return } // the approval dialog is up; the resumed run ends here again
        guard !managed.isRunning else { return } // an approval already resumed the turn; it ends here again
        isVoiceRunOpen = false
        let said = Self.lines(managed.lines, after: voiceRunAfter)
        voiceRunAfter = nil
        let reply = said.filter { $0.kind == .claude }.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else {
            let failed = said.contains { $0.kind == .error }
            show(toast: failed ? "Nova couldn't reach Claude. Check Settings › Nova › Connections." : "Claude had nothing to say to that.", for: 5)
            return
        }
        show(toast: reply, for: 15)
        Task { await parlar.speak(String(reply.prefix(500))) }
    }

    /// The approval dialog for a spoken turn was closed. If nothing is running after it (Don't Allow, or nothing
    /// could be allowed safely), no run will end to close the turn: close it here and say so, or the next reply
    /// typed in the Run tab would be spoken aloud as if it answered your voice.
    func voiceApprovalAnswered() {
        guard isVoiceRunOpen, managed.pending.isEmpty, !managed.isRunning else { return }
        isVoiceRunOpen = false
        voiceRunAfter = nil
        show(toast: "Claude's request wasn't allowed, so it stopped there.", for: 5)
    }

    /// True while a spoken turn in Nova's own session is waiting for its reply. For tests.
    var hasOpenVoiceRun: Bool { isVoiceRunOpen }

    /// The lines that came after the marked one. A marker that is gone (no lines yet, or rolled off the capped list)
    /// means everything still held belongs to the run.
    static func lines(_ all: [ManagedSession.Line], after marker: UUID?) -> ArraySlice<ManagedSession.Line> {
        guard let marker, let at = all.lastIndex(where: { $0.id == marker }) else { return all[...] }
        return all[(at + 1)...]
    }

    /// Your last words, in memory only (never written), so words a session never took can be offered again.
    private var recentSpeech: [(id: String, text: String)] = []

    func rememberSpeech(_ id: String, _ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        recentSpeech.append((id, text))
        if recentSpeech.count > 20 { recentSpeech.removeFirst(recentSpeech.count - 20) }
    }

    /// parlard routed these words to a session that has not taken them: keep them on screen with Resend.
    /// A closed session will never take them; an open one may still (it takes voice at a tool boundary).
    func offerUndelivered(id: String, session: String, closed: Bool) {
        guard droppedSpeech == nil, let text = recentSpeech.first(where: { $0.id == id })?.text else { return }
        droppedID = id
        droppedSpeech = text
        let name = parlar.sessions.first { $0.session == session }.map { URL(fileURLWithPath: $0.cwd).lastPathComponent } ?? "that session"
        show(toast: closed ? "Your words went to a session that's closed, so Claude never got them. Resend?"
                           : "\(name) hasn't taken your words yet (it may still be busy). Resend to the session in focus?", for: 8)
        NovaLog.voice.notice("an utterance was not delivered (\(closed ? "session closed" : "session not taking it", privacy: .public)); offered to resend")
    }

    /// Puts focus back and sends your exact words once. Duplicate-safe: the offer is cleared first.
    public func resendDropped() {
        guard let text = droppedSpeech else { return }
        droppedSpeech = nil
        Task {
            let attached = Set(parlar.sessions.compactMap(\.session))
            // The session in focus now first; then the last focused one if it is still there; then the only one.
            let target = parlar.focusedSession?.session
                ?? parlar.lastFocusedSession.flatMap { attached.contains($0) ? $0 : nil }
                ?? (parlar.sessions.count == 1 ? parlar.sessions[0].session : nil)
            guard let target else { show(toast: "Pick a session in Session ▾ first, then say it again.", for: 6); return }
            await parlar.focus(target)
            let ok = await parlar.send(text: text)
            if ok, let id = droppedID { events.resent(id, session: target) }
            droppedID = nil
            show(toast: ok ? "Sent again: “\(text.prefix(50))”" : "Could not resend. Say it again, please.", for: 5)
        }
    }

    public func dismissDropped() { droppedSpeech = nil }

    public func checkVoiceHealth() {
        Task { voiceHealth = await VoiceHealth.run() }
    }

    func taskEvent(_ m: Milestone) {
        guard !isReadOnly, let task = memory.task(forSession: parlar.focusedSession?.session ?? activity.sessionID) else { return }
        switch m.kind {
        case .started, .delivered, .testsStarted, .editing:
            Task { await memory.markRunning(task) }
        case .testsPassed:
            let time = DateFormatter.localizedString(from: m.at, dateStyle: .none, timeStyle: .short)
            completionOffer = (task, "\(m.text) (Claude session \(activity.sessionID?.prefix(8) ?? "?"), \(time))")
        case .testsFailed, .failed:
            if completionOffer?.task.id == task.id { completionOffer = nil } // proof no longer holds
        default:
            break
        }
    }

    public func acceptCompletion() {
        guard let offer = completionOffer else { return }
        completionOffer = nil
        Task { await memory.complete(offer.task, evidence: offer.evidence) }
    }

    public func dismissCompletion() { completionOffer = nil }

    /// A spoken command Nova handles itself, at once (see `LocalCommand`). Claude still gets the words.
    public func run(_ command: LocalCommand) {
        guard !isReadOnly else { return }
        let said: String
        switch command {
        case .quietOn:
            Task { await parlar.setQuiet(true); await parlar.refreshState() }
            said = "Quiet mode on: captions only."
        case .quietOff:
            Task { await parlar.setQuiet(false); await parlar.refreshState() }
            said = "Quiet mode off."
        case .mute:
            Task { await parlar.mute(); await parlar.refreshState() }
            said = "Mic muted. Unmute with the mic button."
        case .repeatLast:
            guard let last = conversation.lines.last(where: { $0.speaker == .agent }) else { return }
            said = "Claude said: \(last.text)"
        case .styleForget:
            guard let label = updateStyle({ $0.forgetLast() }) else { return }
            said = "Forgotten: \(label)."
        case .styleReset:
            updateStyle { profile in profile = StyleProfile(); return "reset" }
            said = "Style reset: back to the personality as it is."
        case .personaConcise, .personaButler, .personaCoach, .personaNeutral, .personaFriend, .personaWitty:
            guard let preset = command.persona else { return }
            said = setPersona(preset) ? "Voice personality: \(preset)." : "Could not change the voice personality."
        }
        conversation.addNova(said)
        show(toast: said, for: 8)
    }

    /// parlar's config file, where the voice personality lives (`[voice] persona`). Tests point it elsewhere.
    public var parlarConfigPath = NSHomeDirectory() + "/.config/parlar/config.toml"

    /// The voice personality now set in parlar's config (neutral when none is).
    public var persona: String {
        LocalCommand.persona(inConfig: (try? String(contentsOfFile: parlarConfigPath, encoding: .utf8)) ?? "")
    }

    /// Sets the voice personality, as the spoken "switch to butler mode" does. parlar reads it at every
    /// delivery, so the next spoken message uses it. Returns whether it was written.
    @discardableResult
    public func setPersona(_ preset: String) -> Bool {
        guard !isReadOnly, LocalCommand.personas.contains(preset) else { return false }
        let old = (try? String(contentsOfFile: parlarConfigPath, encoding: .utf8)) ?? ""
        do {
            try FileManager.default.createDirectory(atPath: (parlarConfigPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try LocalCommand.setting(persona: preset, in: old).write(toFile: parlarConfigPath, atomically: true, encoding: .utf8)
            settings.voicePersona = preset
            objectWillChange.send()
            return true
        } catch {
            return false
        }
    }

    /// At launch: give parlar's config back the personality you chose if the config lost it (rewritten or
    /// new). A personality already in the config wins, and Nova's setting follows it.
    public func restorePersona() {
        guard !isReadOnly else { return }
        let config = (try? String(contentsOfFile: parlarConfigPath, encoding: .utf8)) ?? ""
        if let preset = PersonaRestore.toWrite(config: config, saved: settings.voicePersona) {
            setPersona(preset)
        } else if persona != settings.voicePersona {
            settings.voicePersona = persona
        }
    }

    /// The Mac the local tools act on; the self-tests swap in a fake.
    var mac: MacSystem = LiveMac()
    /// Nova's local sentences, keyed as parlar compares them.
    private(set) var toolPhrases: [String: ToolCall] = [:]
    var localSentencesFile = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Nova/local-sentences.txt")

    /// Rebuild the sentences for the apps installed now and hand them to parlar. parlard keeps the
    /// list in memory only, so NovaApp sends it again every few minutes and after parlard restarts.
    public func refreshToolPhrases() async {
        guard !isReadOnly else { return }
        wireTimers()
        let apps = Array(mac.installedApps().keys)
        toolPhrases = ToolPhrase.sentences(apps: apps)
        // Exact Mac commands (open Safari, volume 30) run without any model. Offline mode and the gate need a
        // brain, and there is none (nil since 2026-11-14, set by tests only): every other turn goes to Claude.
        let modes = (brain == nil ? [] : Array(Self.modePhrases.keys)) + Array(NovaProvider.phrases.keys)
        await parlar.setLocalSentences((Array(toolPhrases.keys) + modes).sorted(), file: localSentencesFile)
        guard let brain else {
            await parlar.setGate(ms: 0)
            return
        }
        watchNetwork()
        // the gate: parlar asks about short turns first; a warm router answers them in time
        await brain.setApps(apps)
        // with the brain down, holding every short turn would only delay Claude: gate off until it's back
        await parlar.setGate(ms: await brain.warm() ? Self.gateHoldMs : 0)
    }

    /// The brain seam. Nil by default since 2026-11-14: Nova runs no local model, and Claude (through the signed-in
    /// `claude` tool) answers every turn. Exact Mac commands still run. Only the self-tests set one, a fake, so the
    /// code behind the seam stays tested.
    var brain: SecondBrain?

    /// Set the brain (the offline local models, from the host). Nil leaves every turn to Claude.
    public func setBrain(_ brain: SecondBrain?) { self.brain = brain }

    /// A turn no Claude session took: the second brain picks a safe Mac tool, or says it can't.
    /// Risky tools still need an approval voice doesn't have yet, so they are declined here.
    /// `claudeIsThere`: the turn was taken from Claude by the gate, so one the brain can't finish
    /// goes back to Claude (as if spoken again) instead of being lost.
    func answerWithBrain(_ text: String, claudeIsThere: Bool = false) async {
        guard !isReadOnly, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let pending = pendingApproval, pending.expires > Date(), Self.isShortAnswer(text) {
            await resolveApproval(pending, answer: text)
            return
        }
        pendingApproval = nil // a question answers only the very next turn
        // Claude first: with Claude chosen and reachable, Nova's own Claude session answers, never the local model.
        // The brain is only the fallback (offline, usage limit) or what you chose (Local, Codex).
        guard let brain, !claudeFirst else {
            // No Claude Code session took the turn: Nova asks Claude itself, on your account.
            askOwnSession(text)
            return
        }
        let decision = await brain.decide(text)
        if claudeIsThere, decision.call.map({ NovaTools.tier(of: $0.tool) == .critical }) ?? true {
            _ = await parlar.send(text: text)
            return
        }
        guard let call = decision.call else {
            // You chose Codex or the local model for Nova's own answers: a request no Mac tool fits goes there.
            switch NovaProvider.current {
            case .codex:
                if Self.worthAskingClaude(text) { askCodex(text) } // "okay" and fragments get no reply
                return
            case .local:
                if let answer = await brain.answer(text) {
                    show(toast: answer, for: 20)
                    await parlar.speak(SecondBrain.spoken(answer))
                    return
                }
            case .claude:
                break
            }
            // Claude can't answer and no Mac tool fits: the local model answers questions (code is shown, not run)
            if fallback.reason != nil, decision.step == .router, let answer = await brain.answer(text) {
                show(toast: answer, for: 20)
                await parlar.speak(SecondBrain.spoken(answer))
                return
            }
            let say = fallback.reason.map(Fallback.cantDo) ?? decision.say
            show(toast: say, for: 4)
            await parlar.speak(say)
            return
        }
        switch NovaTools.tier(of: call.tool) {
        case .safe:
            break
        case .sensitive: // read back the exact target and wait for a strict spoken yes
            guard let exact = await NovaTools.resolve(call, on: mac) else {
                let say = call.tool == "shortcut.run" ? "I can't find that Shortcut."
                    : call.tool == "calendar.add" ? "When is it? Say the day and time." : "That app isn't open."
                show(toast: say, for: 4)
                await parlar.speak(say)
                return
            }
            let question = Self.approvalQuestion(exact)
            pendingApproval = PendingApproval(call: exact, expires: Date().addingTimeInterval(Self.approvalWindow))
            show(toast: question, for: Self.approvalWindow)
            await parlar.speak(question)
            return
        case .critical:
            let say = "That one can't be done by voice. Ask Claude, or do it on screen."
            show(toast: say, for: 4)
            await parlar.speak(say)
            return
        }
        let result = await NovaToolRunner.run(call.tool, call.args, on: mac) { _, _ in false }
        show(toast: result.say, for: 4)
        await parlar.speak(result.say)
    }

    /// Why Claude can't answer right now (offline, usage limit, or offline mode you switched on).
    public private(set) var fallback = Fallback()
    let network = NetworkWatch()

    /// "offline mode on" and friends: handled by Nova alone (parlar never gives them to Claude).
    static let modePhrases: [String: Bool] = {
        var out: [String: Bool] = [:]
        for s in ["offline mode on", "switch to offline mode", "turn on offline mode", "go offline", "use offline mode"] { out[ToolPhrase.key(s)] = true }
        for s in ["offline mode off", "switch to online mode", "turn off offline mode", "go online", "back to online mode"] { out[ToolPhrase.key(s)] = false }
        return out
    }()

    /// Change the fallback state; when who answers changes, say so out loud and on screen.
    func updateFallback(_ change: (inout Fallback) -> Void) {
        let old = fallback.reason
        change(&fallback)
        guard let say = Fallback.announcement(from: old, to: fallback.reason, localBrain: brain != nil) else { return }
        objectWillChange.send()
        show(toast: say, for: 6)
        Task { await parlar.speak(say) }
    }

    func watchNetwork() {
        guard !network.isStarted else { return }
        network.onChange = { [weak self] online in
            Task { @MainActor in self?.updateFallback { $0.offline = !online } }
        }
        network.start()
    }

    /// A timer that ends is said out loud and shown, whatever started it (a phrase, the brain).
    func wireTimers() {
        guard let live = mac as? LiveMac, live.timerCenter.onFire == nil else { return }
        live.timerCenter.onFire = { [weak self] label in
            Task { @MainActor in self?.timerFinished(label) }
        }
    }

    func timerFinished(_ label: String) {
        let say = label == "Your timer" ? "Your timer is done." : "Time's up: \(label)."
        show(toast: say, for: 8)
        Task { await parlar.speak(say) }
    }

    /// A risky action read back and waiting for your spoken yes.
    struct PendingApproval: Equatable {
        var call: ToolCall
        var expires: Date
    }
    var pendingApproval: PendingApproval?
    static let approvalWindow: TimeInterval = 20

    /// "Quit Safari? Say yes to go ahead."
    static func approvalQuestion(_ call: ToolCall) -> String {
        let what: String
        switch call.tool {
        case "app.quit": what = "Quit \(call.args["name"] ?? "that app")"
        case "shortcut.run": what = "Run your \(call.args["name"] ?? "") Shortcut"
        case "clipboard.read": what = "Read your clipboard out loud"
        case "calendar.add":
            let when = call.args["start"].flatMap { Double($0) }.map { SpokenDate.spoken(Date(timeIntervalSince1970: $0), now: Date()) } ?? "then"
            what = "Add \(call.args["title"] ?? "that") to your calendar, \(when)"
        case "clipboard.write":
            let text = call.args["text"] ?? ""
            let words = text.split(separator: " ")
            let start = words.prefix(6).joined(separator: " ") + (words.count > 6 ? "…" : "")
            what = "Replace your clipboard with “\(start)”"
        default: what = NovaTools.tool(named: call.tool)?.summary ?? call.tool
        }
        return "\(what)? Say yes to go ahead."
    }

    /// An answer is a few words ("yes", "yes go ahead", "no thanks"); anything longer is a new request.
    static func isShortAnswer(_ text: String) -> Bool { text.split(separator: " ").count <= 4 }

    /// The spoken answer to an approval question: only a strict yes runs it (no "yes but…", no "okay?").
    func resolveApproval(_ pending: PendingApproval, answer: String) async {
        pendingApproval = nil
        guard VoicePermission.interpret(answer, strict: true) == .yes else {
            await parlar.speak("Okay, I won't.")
            return
        }
        let result = await NovaToolRunner.run(pending.call.tool, pending.call.args, on: mac) { _, tier in tier == .sensitive }
        // what the clipboard held is spoken, never left on screen
        show(toast: pending.call.tool == "clipboard.read" && result.ok ? "Read your clipboard (\(result.say.count) characters)." : result.say, for: 4)
        await parlar.speak(result.say)
    }

    /// Claude is Nova's chosen provider and can answer now: Claude gets every turn before the local model.
    /// On by default (owner, 2026-11-16); `defaults write app.toplet.Toplet nova.claudeFirst -bool NO` brings back the
    /// local router taking short Mac commands before Claude.
    var claudeFirst: Bool {
        (UserDefaults.standard.object(forKey: Self.claudeFirstKey) as? Bool ?? true)
            && NovaProvider.current == .claude && fallback.reason == nil
    }
    static let claudeFirstKey = "nova.claudeFirst"

    /// How long parlar holds a short turn for Nova's verdict; Nova answers well inside it or passes.
    static let gateHoldMs = 400

    /// parlar's gate: take a short turn only when the router is sure it's a safe Mac command, and
    /// only if that was decided in time; otherwise Claude gets it as before. Taking it means Nova
    /// alone acts, since parlar never delivers a taken turn.
    func answerAsk(_ id: UInt64, _ text: String) async {
        guard !isReadOnly else { return }
        if let pending = pendingApproval, pending.expires > Date() {
            if Self.isShortAnswer(text) { // the answer to "Quit Safari?": Nova keeps it
                await parlar.verdict(id, take: true)
                await resolveApproval(pending, answer: text)
                return
            }
            pendingApproval = nil // a new request instead of an answer cancels the question
        }
        guard let brain, !claudeFirst else { // no local brain, or Claude chosen and reachable: every turn is Claude's
            await parlar.verdict(id, take: false)
            return
        }
        // Claude can't answer, or you chose Codex or the local model for Nova's answers: Nova takes every turn it is
        // offered and answers it itself, so the switch changes who replies, not only which turns nobody took.
        // (A session you opened yourself no longer hears you until you switch back to Claude.)
        if fallback.reason != nil || NovaProvider.current != .claude {
            await parlar.verdict(id, take: true)
            await answerWithBrain(text)
            return
        }
        let start = Date()
        let sure = await brain.claims(text)
        let inTime = Date().timeIntervalSince(start) * 1000 < Double(Self.gateHoldMs) * 0.8
        await parlar.verdict(id, take: sure && inTime)
        if sure && inTime { await answerWithBrain(text, claudeIsThere: true) }
    }

    /// A turn parlar gave to Nova instead of Claude: run the tool and say what happened. Only safe
    /// tools have sentences; anything else is refused here too, since voice has no approval step yet.
    func runLocal(_ text: String) async {
        guard !isReadOnly else { return }
        pendingApproval = nil // any other command cancels a waiting question
        if let provider = NovaProvider.phrases[ToolPhrase.key(text)] {
            await switchProvider(to: provider)
            return
        }
        if brain != nil, let on = Self.modePhrases[ToolPhrase.key(text)] {
            updateFallback { $0.manual = on }
            return
        }
        guard let call = toolPhrases[ToolPhrase.key(text)] else {
            await parlar.speak("I didn't catch which command that was.")
            return
        }
        let result = await NovaToolRunner.run(call.tool, call.args, on: mac) { _, _ in false }
        show(toast: result.say, for: 4)
        await parlar.speak(result.say)
    }

    /// parlar's `style.json`, beside its config: what Nova learned from your reactions.
    public var stylePath: String { (parlarConfigPath as NSString).deletingLastPathComponent + "/style.json" }

    public var style: StyleProfile {
        (try? Data(contentsOf: URL(fileURLWithPath: stylePath))).flatMap { try? StyleProfile.decoder.decode(StyleProfile.self, from: $0) } ?? StyleProfile()
    }

    /// Change the style profile and save it (0600). Returns what `change` returns.
    @discardableResult
    func updateStyle(_ change: (inout StyleProfile) -> String?) -> String? {
        guard !isReadOnly else { return nil }
        var profile = style
        let result = change(&profile)
        guard result != nil, let data = try? StyleProfile.encoder.encode(profile) else { return result }
        let dir = (stylePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if (try? data.write(to: URL(fileURLWithPath: stylePath), options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stylePath)
        }
        objectWillChange.send()
        return result
    }

    /// A short reaction ("too long", "be serious", a laugh) nudges the learned style.
    func learnStyle(from text: String) {
        guard let label = updateStyle({ $0.learn(from: text) }) else { return }
        show(toast: "Noted: \(label).", for: 4)
    }

    public func answerStatus() {
        let plan = activity.plan
        let step = activity.currentStep
        let number = step.flatMap { s in plan.firstIndex(where: { $0.id == s.id }).map { $0 + 1 } }
        var answer = StatusAnswer.compose(isWorking: activity.isWorking, currentStep: step?.content, stepNumber: number,
                                          stepCount: plan.count, latest: activity.latestMilestone, lastReply: activity.lastReply)
        // The task on record for this session, from your personal memory.
        if let task = memory.task(forSession: parlar.focusedSession?.session) {
            answer += " On your list: \(task.title) (\(task.stateLabel))."
        }
        conversation.addNova(answer)
        show(toast: answer, for: 8)
    }

    func receive(_ event: ParlarEvent) {
        conversation.apply(event)
        if case let .levels(user, agent) = event {
            latestLevel = parlar.phase == .speaking ? agent : max(user, agent)
            if parlar.phase.isLive, latestLevel >= Self.noiseGate { startMeter() } // wake a sleeping meter
        } else if case let .phase(p, _, _) = event {
            p.isLive ? startMeter() : stopMeter()
        }
    }

    /// The meter ticks at 15 Hz while a conversation is on and stops otherwise, so it costs
    /// nothing at rest. Each tick the newest level enters on the right and the matrix scrolls
    /// left like a waveform; with no new level it decays instead of freezing.
    func startMeter() {
        guard meterTimer == nil else { return }
        // The timer fires on the main run loop; no Task is created per tick.
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickMeter() }
        }
    }

    func stopMeter() {
        meterTimer?.invalidate()
        meterTimer = nil
        latestLevel = 0
        shownLevel = 0
        if meter.levels.contains(where: { $0 != 0 }) { meter.set(Array(repeating: 0, count: DotMatrix.columns)) }
    }

    /// Levels are rounded to the steps the dots can show, so tiny changes do not redraw anything.
    /// Below this the sound is the room, not a voice; the dots stay still.
    static let noiseGate = 0.08
    static func quantise(_ level: Double) -> Double { level < noiseGate ? 0 : (level * 20).rounded() / 20 }

    func tickMeter() {
        // Rise at once, fall over about a third of a second.
        shownLevel = max(latestLevel, shownLevel * 0.72)
        latestLevel = 0
        let next = Array((meter.levels + [Self.quantise(shownLevel)]).suffix(DotMatrix.columns))
        if next != meter.levels { meter.set(next) } // publish only what the dots would actually change
        // All quiet: the meter sleeps until the next sound wakes it (see receive).
        if shownLevel < Self.noiseGate && next.allSatisfy({ $0 == 0 }) {
            meterTimer?.invalidate()
            meterTimer = nil
        }
    }

    /// Claude's voice level for the face's mouth, from the meter (already rounded).
    public var voiceLevel: Double { parlar.phase == .speaking ? (levels.last ?? 0) : 0 }

    /// Asks the app to show the approval dialog for the managed session's refused calls.
    public var reviewApprovals: () -> Void = {}
    public func managedNeedsReview() { reviewApprovals() }

    public func show(toast text: String, for seconds: Double = 6) {
        toastWork?.cancel()
        toast = text
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Clears the notice now (the notch's close button).
    public func dismissToast() {
        toastWork?.cancel()
        toastWork = nil
        toast = nil
    }

    func noticePhase(_ p: VoicePhase) {
        if p == .unavailable, wasLive { show(toast: "Voice stopped: parlard is not running. Nova will reconnect when it is back.") }
        if p != .unavailable, wasUnavailable, wasLive { show(toast: "Voice is back.") }
        if p.isLive {
            voiceStoppedAt = nil
            voiceStoppedByUser = false
        } else if p == .stopped, wasLive {
            voiceStoppedAt = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + VoiceKeepAlive.settle + 0.3) { [weak self] in self?.keepVoiceAlive() }
        }
        if p.isLive { wasLive = true } else if p == .stopped { wasLive = false }
        wasUnavailable = p == .unavailable
    }

    /// A conversation that stopped by itself is turned back on, once it has stayed stopped for a moment. Never
    /// after you pressed Stop in Nova, and never more than `VoiceKeepAlive.giveUpAfter` times in ten minutes.
    func keepVoiceAlive(now: Date = Date()) {
        guard !isReadOnly else { return }
        voiceRestarts.removeAll { now.timeIntervalSince($0) > VoiceKeepAlive.window }
        let target = parlar.focusedSession?.session ?? parlar.lastFocusedSession
        guard VoiceKeepAlive.shouldRestart(
            enabled: settings.keepVoiceOn, phase: parlar.phase, stoppedForSeconds: voiceStoppedAt.map { now.timeIntervalSince($0) },
            stoppedByUser: voiceStoppedByUser, hasSession: target != nil,
            secondsSinceRestart: voiceRestarts.last.map { now.timeIntervalSince($0) }, restartsInWindow: voiceRestarts.count
        ), let target else {
            if settings.keepVoiceOn, !voiceStoppedByUser, voiceRestarts.count >= VoiceKeepAlive.giveUpAfter, voiceStoppedAt != nil, !gaveUpRestarting {
                gaveUpRestarting = true
                show(toast: "Voice keeps stopping by itself, so Nova will stop turning it back on for a while. Press the mic to restart it.", for: 8)
            }
            return
        }
        gaveUpRestarting = false
        voiceRestarts.append(now)
        NovaLog.voice.notice("voice stopped by itself; turning it back on")
        Task {
            await parlar.turnOn(session: target)
            await parlar.refreshState()
            show(toast: "Voice stopped by itself, so Nova turned it back on.", for: 5)
        }
    }

    public func refreshDevices() {
        Task { devices = await parlar.devices() }
    }

    public func use(input device: AudioDevice) {
        Task {
            await parlar.useInput(device)
            devices = await parlar.devices()
            show(toast: "Microphone: \(device.name)", for: 3)
        }
    }

    public func use(output device: AudioDevice) {
        Task {
            await parlar.useOutput(device)
            devices = await parlar.devices()
            show(toast: "Speaker: \(device.name)", for: 3)
        }
    }

    static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "Bash"]

    /// The skills pane's pet: asleep with no plan, busy while a step runs, happy when all are done.
    public var pet: (face: String, label: String) {
        let plan = activity.plan
        if plan.isEmpty { return ("(-_-) zzz", "Resting") }
        let done = plan.filter { $0.status == .completed }.count
        if done == plan.count { return ("(=^o^=)", "All steps done") }
        let current = activity.currentStep.map { ": \($0.content)" } ?? ""
        return ("(=^.^=)", "Step \(done + 1) of \(plan.count)\(current)")
    }

    // MARK: - What the pill says

    public var isFnReady: Bool { settings.holdFnToTalk && permissions.isAccessibilityTrusted }

    /// The phrase that wakes parlard: its first acoustic wake word model (`hey_jarvis.onnx` → "Hey Jarvis"),
    /// read from parlar's config, else "Hey Nova" (the spoken phrase the text gate accepts).
    public var wakePhrase: String {
        parlar.wakePhrase ?? WakePhrase.from(config: (try? String(contentsOfFile: parlarConfigPath, encoding: .utf8)) ?? "")
    }

    /// "0.8 s, learned from 12 pauses": what adaptive endpointing waits after you finish, or nil when it is off.
    public var pauseLearning: String? {
        guard let hold = parlar.turnHoldMs else { return nil }
        let seconds = String(format: "%.1f s", Double(hold) / 1000)
        let seen = parlar.pausesSeen ?? 0
        return seen < 5 ? "\(seconds), still learning (\(seen) of 5 pauses)" : "\(seconds), learned from \(seen) pauses"
    }

    public func resetPauses() {
        guard !isReadOnly else { return }
        Task {
            await parlar.resetPauses()
            await parlar.refreshState()
            show(toast: "Pause learning starts over.", for: 4)
        }
    }

    /// Switch the wake word on (listen only after it) or off (always listening), as the menu and Toplet do.
    public func setWakeGate(_ on: Bool) {
        guard !isReadOnly else { return }
        Task {
            await parlar.setWakeGate(on)
            await parlar.refreshState()
            show(toast: on ? "Wake word on: say “\(wakePhrase)” first." : "Wake word off: always listening.", for: 4)
        }
    }

    public var prompt: Prompt {
        Prompt.for(phase: parlar.phase, micMuted: parlar.micMuted, isFnReady: isFnReady, awake: parlar.awake, wakePhrase: wakePhrase)
    }

    public var headline: String {
        // A caption is shown while the conversation is on, or for two minutes after it was said;
        // an old line from an earlier conversation would only confuse.
        if let partial = conversation.partial { return partial }
        if let last = conversation.lines.last, parlar.phase.isLive || Date().timeIntervalSince(last.at) < 120 { return last.text }
        if let notice = parlar.notice, parlar.phase == .unavailable { return notice }
        // What Claude is doing, as the latest milestone, while it is fresh.
        if let m = activity.latestMilestone, Date().timeIntervalSince(m.at) < 90 { return m.text }
        if let step = activity.currentStep { return step.content }
        if let project = activity.project { return "Following \(project)" }
        return "Nova is ready."
    }

    // MARK: - Actions

    public func toggleVoice() {
        Task {
            if parlar.active { voiceStoppedByUser = true; await parlar.turnOff() } else { await parlar.turnOn(session: parlar.focusedSession?.session) }
            await parlar.refreshState()
        }
    }

    public func toggleMute() {
        Task {
            if parlar.micMuted { await parlar.unmute() } else { await parlar.mute() }
            await parlar.refreshState()
        }
    }

    public func toggleQuiet() {
        Task {
            await parlar.setQuiet(!parlar.voiceOff)
            await parlar.refreshState()
        }
    }

    public func send(_ text: String) {
        Task {
            let ok = await parlar.send(text: text)
            show(status: ok ? "Sent to \(sessions.focused?.project ?? "the focused session")." : "Not sent: no session is listening.")
        }
    }

    /// How long "Sent to …" stays up. It is copied into every notch frame, so it must not outlive its moment.
    var statusLifetime: TimeInterval = 6
    private var statusWork: DispatchWorkItem?

    /// Shows the composer's result line, and takes it down again after `statusLifetime`.
    func show(status text: String) {
        statusWork?.cancel()
        status = text
        let work = DispatchWorkItem { [weak self] in
            if self?.status != nil { self?.status = nil }
        }
        statusWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + statusLifetime, execute: work)
    }

    public func focus(_ session: SessionManager.Session) {
        Task { await sessions.focus(session) }
    }
}

/// The pill's first line. `fn` is drawn bold, as in the design.
public struct Prompt: Equatable, Sendable {
    public var lead: String
    public var key: String?
    public var tail: String

    public var plain: String { lead + (key ?? "") + tail }

    public static func `for`(phase: VoicePhase, micMuted: Bool, isFnReady: Bool, awake: Bool? = nil, wakePhrase: String = "Hey Nova") -> Prompt {
        // With a wake gate, an open mic that is asleep hears only the wake phrase: say so instead of "Listening…".
        if awake == false, !micMuted, phase == .ready || phase == .listening || phase == .interrupting {
            return Prompt(lead: "Say “\(wakePhrase)”", tail: "")
        }
        switch phase {
        case .unavailable: return Prompt(lead: "Voice is not running", tail: "")
        case .connecting: return Prompt(lead: "Connecting…", tail: "")
        case .listening: return Prompt(lead: "Listening…", tail: "")
        case .working: return Prompt(lead: "Thinking…", tail: "")
        case .speaking: return Prompt(lead: "Speaking", tail: "")
        case .interrupting: return Prompt(lead: "Go ahead…", tail: "")
        case .stopped, .ready:
            if phase == .ready && !micMuted { return Prompt(lead: "Listening…", tail: "") }
            return isFnReady ? Prompt(lead: "Hold ", key: "fn", tail: " to talk") : Prompt(lead: "", key: "▶", tail: " to talk")
        }
    }
}

/// The dot-matrix level meter: 3 rows × 9 columns. A column lights from the middle row out as
/// its level rises; unlit dots stay faintly visible, as in the design.
public enum DotMatrix {
    public static let rows = 3
    public static let columns = 9

    /// Brightness 0…1 for each dot, rows top to bottom.
    public static func brightness(levels: [Double]) -> [[Double]] {
        let cols = Array((Array(repeating: 0.0, count: columns) + levels).suffix(columns))
        return (0..<rows).map { row in
            cols.map { level in
                // A square-root curve so soft speech still lights the middle row, then the
                // top and bottom rows as it gets louder. Lit dots brighten with the level.
                let loud = level.squareRoot()
                let threshold = row == 1 ? 0.12 : 0.5
                return loud >= threshold ? min(1, 0.45 + loud * 0.6) : 0.16
            }
        }
    }
}

/// The speech doctor's findings (`~/.claude/voice-engine/speechdoctor.py --json`): read-only, from
/// parlard's log, ids and counts only.
public struct VoiceHealth: Equatable, Sendable {
    public var heard = 0
    public var delivered = 0
    public var dropped: [Int] = []
    public var events: [String: Int] = [:]
    public var advice: [String] = []
    public var error: String?

    public static let script = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/voice-engine/speechdoctor.py")

    static func run() async -> VoiceHealth {
        guard FileManager.default.fileExists(atPath: script.path) else { return VoiceHealth(error: "The speech doctor is not installed.") }
        let r = await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/python3"), [script.path, "--json"], timeout: 20)
        guard r.ok else { return VoiceHealth(error: "The speech doctor did not run.") }
        return parse(Data(r.out.utf8)) ?? VoiceHealth(error: "The speech doctor's report could not be read.")
    }

    public static func parse(_ data: Data) -> VoiceHealth? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var h = VoiceHealth()
        h.heard = o["heard"] as? Int ?? 0
        h.delivered = o["delivered"] as? Int ?? 0
        h.dropped = o["dropped_no_focus"] as? [Int] ?? []
        h.events = o["events"] as? [String: Int] ?? [:]
        h.advice = o["advice"] as? [String] ?? []
        return h
    }
}

/// The dots' state, kept apart from the companion so that only the dots redraw.
@MainActor
public final class LevelMeter: ObservableObject {
    @Published public private(set) var levels: [Double] = Array(repeating: 0, count: DotMatrix.columns)
    func set(_ next: [Double]) { if next != levels { levels = next } }
}

