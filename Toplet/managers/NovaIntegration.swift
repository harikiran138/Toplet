import Combine
import Defaults
import Foundation
import NovaClaudeConnector
import NovaConversation
import NovaCore
import NovaHost
import NovaPermissions
import NovaSettings
import NovaVoice
import os.log

// Glue between NovaKit (Nova's modules, see NovaKit/ and docs/NOVA_IN_TOPLET_PLAN_2026-11-07.md) and Toplet.
//
// While `enableBuiltInNova` is off NOTHING of Nova runs and the Nova tab is empty (Nova.app and its live socket were
// retired on 2026-11-14). While it is on, Toplet runs Nova itself. Nova's lock file still guards against a second
// Nova (an old Nova.app started by hand): Toplet then waits and tries again every 10 seconds.

/// Counts and states only, never words. Read it with:
/// /usr/bin/log show --last 5m --predicate 'subsystem == "app.toplet.Toplet" AND category == "nova"'
enum NovaIntegrationLog {
    static let log = OSLog(subsystem: "app.toplet.Toplet", category: "nova")
    static func note(_ message: String) {
        os_log("%{public}@", log: log, type: .default, message)
    }
}

extension Notification.Name {
    /// Posted (object: nil) to make the Settings window select the "Nova" page.
    static let topletOpenNovaSettings = Notification.Name("app.toplet.openNovaSettings")
}

@MainActor
final class NovaIntegration: ObservableObject {
    static let shared = NovaIntegration()

    enum State: Equatable {
        /// The switch is off: nothing of Nova runs and the Nova tab is empty.
        case off
        /// The switch is on, but another Nova (an old Nova.app started by hand) holds Nova's lock.
        case waitingForNovaApp
        case running
    }

    @Published private(set) var state: State = .off

    // MARK: Connections (shown in Settings › Nova)

    /// True while Nova's tool list follows live Claude Code hooks (see `connectHooks`).
    @Published private(set) var liveToolFeed = false
    /// The Claude account the `claude` tool is signed in with; nil until checked or when `claude` is missing.
    @Published private(set) var claudeAccount: ClaudeAccountStatus?
    /// Your plan limits as `claude /usage` reports them, from the last check.
    @Published private(set) var claudeLimits: ClaudeCLIUsagePayload?
    @Published private(set) var lastConnectionCheck: Date?
    @Published private(set) var isCheckingConnections = false

    /// Asks the signed-in `claude` tool for the account and the limits, and parlard whether it answers.
    func checkConnections() {
        guard !isCheckingConnections else { return }
        isCheckingConnections = true
        refreshWake()
        refreshHookFeed()
        Task { @MainActor in
            async let account = ClaudeCLIUsage.accountStatus()
            async let limits = ClaudeCLIUsage.fetchLimits()
            claudeAccount = await account
            claudeLimits = await limits
            lastConnectionCheck = Date()
            isCheckingConnections = false
            NovaIntegrationLog.note("connections: claude \(claudeAccount?.loggedIn == true ? "signed in" : "not signed in"), limits \(claudeLimits == nil ? "unavailable" : "read"), voice \(daemonAnswering ? "up" : "down"), live tools \(liveToolFeed ? "on" : "off")")
        }
    }

    /// Built once and reused: building it starts nothing, `start()` does.
    private lazy var host: NovaHost = {
        let host = NovaHost()
        host.onOpenSettings = {
            SettingsWindowController.shared.showWindow()
            NotificationCenter.default.post(name: .topletOpenNovaSettings, object: nil)
        }
        return host
    }()
    private var configured = false
    private var cancellables = Set<AnyCancellable>()
    private var retry: Timer?
    /// Watches whether the agents layer can feed Nova live tool events (see `connectHooks`).
    fileprivate var hookWatch: AnyCancellable?
    /// The agents center whose hook events Nova is subscribed to.
    fileprivate weak var hookCenter: AgentCenter?

    private init() {}

    /// Nova's preferences (domain `dev.nova.app`) for the Settings page. Building the host starts nothing.
    var settings: NovaSettings { host.settings }
    var permissions: PermissionCenter { host.permissions }

    /// The voice personality (parlar's `[voice] persona`): neutral, concise, butler or coach.
    @Published private(set) var persona = "neutral"
    var personas: [String] { LocalCommand.personas }

    /// Reads the personality from parlar's config; a spoken "switch to butler mode" changes it from outside.
    func refreshPersona() {
        let now = host.model.persona
        if now != persona { persona = now }
    }

    /// Which model answers Nova's own questions (Claude, Codex or the local model). A button or the spoken
    /// "switch to Codex" changes it; both write `NovaProvider.current`, so it is re-read like the personality.
    @Published private(set) var provider = NovaProvider.current
    /// Why the last button press was refused (Codex not installed, no local model), until the next change.
    @Published private(set) var providerProblem: String?

    func refreshProvider() {
        if NovaProvider.current != provider { provider = NovaProvider.current }
    }

    func setProvider(_ choice: NovaProvider) {
        providerProblem = host.model.chooseProvider(choice)
        provider = NovaProvider.current
        NovaIntegrationLog.note("provider set")
    }

    /// parlard's wake gate: true listens only after the wake phrase, false is always listening, nil when the running
    /// parlar has no wake gate (stock parlar), and then the switch is hidden.
    @Published private(set) var wakeGate: Bool?
    @Published private(set) var wakePhrase = "Hey Jarvis"

    /// Reads parlard's state without starting anything, for while Nova is not running inside Toplet: it has no
    /// watcher and no model, so asking it never wakes the built-in Nova's listeners.
    private lazy var wakeReader: ParlarClient = {
        let settings = host.settings
        return ParlarClient(pathOverride: { settings.parlarPath.isEmpty ? nil : settings.parlarPath })
    }()

    /// The sessions parlard knows and whether parlard answered the last check, for the notch's session list. Filled
    /// by `refreshWake`, which the notch calls every few seconds.
    @Published private(set) var sessions: [VoiceSession] = []
    @Published private(set) var daemonAnswering = false

    /// The client that talks to parlard: Nova's own while it runs inside Toplet, else the read-only one.
    private var voiceClient: ParlarClient { state == .running ? host.parlar : wakeReader }

    /// Gives voice focus to a session, so your voice goes to it.
    func focusSession(_ id: String) {
        NovaIntegrationLog.note("focus session")
        Task { @MainActor in
            await voiceClient.focus(id)
            refreshWake(force: true)
        }
    }

    /// While Nova does not run inside Toplet each read launches `parlar ctl state`, and two notch views ask every 3 s:
    /// a read is skipped while one is running or when one started less than this many seconds ago.
    static let wakeReadMinInterval: TimeInterval = 2.5
    private var wakeReadInFlight = false
    private var lastWakeRead: Date?

    /// Re-reads the wake gate and the session list. `force` reads now, for right after a change made here.
    func refreshWake(force: Bool = false) {
        if state == .running {
            setWake(host.parlar.wakeGate, phrase: host.model.wakePhrase)
            setSessions(host.parlar.sessions, answering: host.parlar.phase != .unavailable)
            return
        }
        let now = Date()
        if !force {
            guard !wakeReadInFlight,
                  !FetchReuse.canReuse(fetchedAt: lastWakeRead, now: now, maxAge: Self.wakeReadMinInterval) else { return }
        }
        wakeReadInFlight = true
        lastWakeRead = now
        Task { @MainActor in
            let answered = await wakeReader.refreshState()
            wakeReadInFlight = false
            setWake(answered ? wakeReader.wakeGate : nil, phrase: wakeReader.wakePhrase)
            setSessions(answered ? wakeReader.sessions : [], answering: answered)
        }
    }

    private func setSessions(_ list: [VoiceSession], answering: Bool) {
        if sessions != list { sessions = list }
        if daemonAnswering != answering { daemonAnswering = answering }
    }

    /// On: listen only after the wake phrase. Off: always listening. Through Nova's own helper while Nova runs inside
    /// Toplet, else the same `ctl wake on|off` that helper sends.
    func setWakeGate(_ on: Bool) {
        wakeGate = on
        if state == .running {
            host.model.setWakeGate(on)
        } else {
            Task { @MainActor in await wakeReader.setWakeGate(on) }
        }
        NovaIntegrationLog.note("wake gate \(on ? "on" : "off")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.refreshWake(force: true) }
        }
    }

    private func setWake(_ gate: Bool?, phrase: String?) {
        if wakeGate != gate { wakeGate = gate }
        if let phrase, !phrase.isEmpty, phrase != wakePhrase { wakePhrase = phrase }
    }

    /// Sets the personality through Nova's own `setPersona`, exactly what the spoken command does. It works whether
    /// or not Nova is running: the setting is parlar's file, and parlar reads it at every delivery.
    func setPersona(_ preset: String) {
        if host.model.setPersona(preset) { persona = preset }
        NovaIntegrationLog.note("persona set")
    }

    /// Call once from applicationDidFinishLaunching.
    func configure() {
        guard !configured else { return }
        configured = true
        Defaults.publisher(.enableBuiltInNova, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                MainActor.assumeIsolated { self?.setEnabled(change.newValue) }
            }
            .store(in: &cancellables)
        if Defaults[.enableBuiltInNova] { setEnabled(true) }
    }

    /// Stops Nova's child processes and frees the lock. Called on quit and when the switch goes off.
    func shutdown() {
        retry?.invalidate()
        retry = nil
        guard state == .running else { state = .off; return }
        disconnectHooks()
        NovaLiveClient.shared.detachBuiltIn()
        host.stop()
        state = .off
        NovaIntegrationLog.note("stop")
    }

    private func setEnabled(_ on: Bool) {
        if on {
            tryStart()
            guard state != .running, retry == nil else { return }
            retry = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tryStart() }
            }
        } else {
            shutdown()
        }
    }

    private func tryStart() {
        guard Defaults[.enableBuiltInNova], state != .running else { return }
        switch host.start() {
        case .started, .alreadyRunning:
            retry?.invalidate()
            retry = nil
            state = .running
            NovaLiveClient.shared.attachBuiltIn(host)
            connectHooks()
            NovaIntegrationLog.note("start")
        case .lockedByAnotherNova:
            if state != .waitingForNovaApp { NovaIntegrationLog.note("waiting: Nova.app holds the lock") }
            state = .waitingForNovaApp
        }
    }
}

// MARK: - One source for tool activity (plan step 6)

extension NovaIntegration {
    /// While the agents layer runs with Toplet's Claude hooks installed, Nova's tool list follows the live hook stream
    /// for the session Nova follows (no 1 s transcript poll for tools, failures show the moment they happen). The
    /// transcript still supplies the plan, skills, title and milestones. Without hooks, Nova reads tools from the
    /// transcript exactly as before. Hook and transcript use the same tool_use id, so switching mid-tool is safe.
    fileprivate func connectHooks() {
        // Toplet's agents run on AgentsRuntime's center, which is replaced when its settings change: follow the
        // current one (switchToLatest), never AgentCenter.shared.
        hookWatch = AgentsRuntime.shared.$center
            .map { center in
                center.$isRunning.combineLatest(center.$hooksState).map { (center, $0, $1) }
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] center, running, hooks in
                MainActor.assumeIsolated {
                    guard let self, self.state == .running else { return }
                    var claudeHooks = false
                    if case .installed(let claude, _) = hooks { claudeHooks = claude }
                    // A partial install (an event this Claude version doesn't offer, such as TeammateIdle, left out)
                    // still sends tool starts and ends, which is all Nova needs.
                    if !claudeHooks, running { claudeHooks = NovaIntegration.claudeHooksOnDisk() }
                    self.applyHookFeed(center: center, running: running, claudeHooks: claudeHooks)
                }
            }
    }

    /// The agents center's `hooksState` only changes on start, install, uninstall and "Refresh discovery", so hooks
    /// added or removed outside Toplet leave it stale. A connection check reads the settings file itself.
    fileprivate func refreshHookFeed() {
        guard state == .running, hookWatch != nil else { return }
        let center = AgentsRuntime.shared.center
        let running = center.isRunning
        applyHookFeed(center: center, running: running, claudeHooks: running && Self.claudeHooksOnDisk())
    }

    private static func claudeHooksOnDisk() -> Bool {
        switch HookInstaller().detailedState().claude {
        case .installed, .partial: return true
        default: return false
        }
    }

    private func applyHookFeed(center: AgentCenter, running: Bool, claudeHooks: Bool) {
        let on = running && claudeHooks
        NovaIntegrationLog.note("hook feed check: agents \(running ? "running" : "stopped"), claude hooks \(claudeHooks ? "installed" : "missing")")
        if hookCenter !== center { hookCenter?.onHookEvent = nil }
        hookCenter = center
        center.onHookEvent = on ? { [weak self] ev in self?.forwardHook(ev) } : nil
        guard on != host.activity.toolsFromHooks else { return }
        host.activity.toolsFromHooks = on
        liveToolFeed = on
        NovaIntegrationLog.note("tools from \(on ? "hooks" : "transcript")")
    }

    fileprivate func disconnectHooks() {
        hookWatch = nil
        hookCenter?.onHookEvent = nil
        hookCenter = nil
        host.activity.toolsFromHooks = false
        liveToolFeed = false
    }

    private func forwardHook(_ ev: AgentEvent) {
        guard ev.kind == .claudeCode, ev.agentID == nil, ev.sessionID == host.activity.sessionID else { return }
        switch ev.payload {
        case .toolStart(let info):
            guard let id = info.toolUseID else { return }
            host.activity.applyHook(.toolUse(id: id, name: info.name, summary: info.summary))
        case .toolEnd(let info, let failed):
            guard let id = info.toolUseID else { return }
            host.activity.applyHook(.toolResult(id: id, isError: failed))
        default:
            break
        }
    }
}
