import Combine
import Foundation
import NovaCore

/// Nova's single view of voice state. parlard owns the microphone, speech recognition, speech
/// and session focus; Nova never opens the mic. It follows `parlar ctl watch` (the event stream
/// parlar's own indicators use), polls `parlar ctl state` for sessions, and sends `parlar ctl`
/// commands for the buttons.
@MainActor
public final class ParlarClient: ObservableObject {
    @Published public private(set) var phase: VoicePhase = .unavailable
    @Published public private(set) var micMuted = true
    @Published public private(set) var voiceOff = false
    @Published public private(set) var active = false
    @Published public private(set) var sessions: [VoiceSession] = []
    /// parlard's wake gate: nil when it has none, false while asleep (nothing heard is kept).
    @Published public private(set) var awake: Bool?
    /// The wake gate switched on or off; nil on a parlard without one (stock parlar).
    @Published public private(set) var wakeGate: Bool?
    /// "Hey Jarvis", from parlard, when it has a gate.
    @Published public private(set) var wakePhrase: String?
    /// Adaptive endpointing (nil when parlard does not learn pauses): the wait after a finished sentence, ms,
    /// and how many pauses it was learned from.
    @Published public private(set) var turnHoldMs: Int?
    @Published public private(set) var pausesSeen: Int?
    /// Latest audio levels. Deliberately not published: they change 30 times a second, and
    /// publishing them redrew the whole companion each time. The meter reads them on its own tick.
    public private(set) var userLevel: Double = 0
    public private(set) var agentLevel: Double = 0
    @Published public private(set) var notice: String?
    @Published public private(set) var binary: URL?
    /// Every event, for the conversation and activity modules.
    public let events = PassthroughSubject<ParlarEvent, Never>()
    /// Every event as it arrives, with its arrival time, before any UI throttling (for timing).
    public let timedEvents = PassthroughSubject<(ParlarEvent, Date), Never>()

    public var focusedSession: VoiceSession? { sessions.first(where: \.focused) }
    /// The session that last had focus, for putting it back.
    public private(set) var lastFocusedSession: String?
    /// When a focused session was last seen, so a drop can tell whether that session is still the one being talked to.
    public private(set) var lastFocusSeenAt: Date?

    private var watch: Process?
    private var buffer = Data()
    private(set) var backoff = Backoff()
    private var watchStartedAt = Date()
    private var reconnectTimer: Timer?
    private var watchGeneration = 0
    /// `ctl state` failures in a row; an open watch with a daemon that no longer answers is wedged.
    private var stateFailures = 0
    private var pollTimer: Timer?
    private var pollInterval: TimeInterval = 2
    private var isStopping = false
    private var isStarted = false
    /// Finds parlar's binary. Replaced in tests, which must never find (and start) the real one.
    var locate: (String?) -> URL? = { ParlarLocator.locate(override: $0) }
    /// True while a retry of the watch is scheduled. For tests.
    var isRetryScheduled: Bool { reconnectTimer?.isValid == true }
    var isWatching: Bool { watch?.isRunning == true }
    private var lastLevelsAt = Date.distantPast
    private let pathOverride: () -> String?
    /// Replaces the `parlar ctl` call. For tests only.
    var ctlOverride: (([String], TimeInterval) async -> (ok: Bool, out: String))?

    /// Levels arrive at 30 Hz; the UI redraws at most this often.
    private static let levelInterval: TimeInterval = 1.0 / 15

    public init(pathOverride: @escaping () -> String? = { nil }) {
        self.pathOverride = pathOverride
    }

    /// Starts following parlard. With no parlar on this Mac it says so and keeps looking (see `startWatch`), so
    /// installing parlar or setting its path later is picked up without switching Nova off and on.
    public func start() {
        isStopping = false
        isStarted = true
        backoff = Backoff()
        startWatch()
    }

    /// Looks for parlar again now: call it when the custom path setting changes. A new location replaces the
    /// running watch; the same location changes nothing. Does nothing before `start()` or after `stop()`.
    public func relocate() {
        guard isStarted, !isStopping else { return }
        guard locate(pathOverride()) != binary else { return }
        watchGeneration += 1 // whatever the old watch still reports is ignored
        if let watch, watch.isRunning { watch.terminate() }
        watch = nil
        buffer = Data()
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        backoff = Backoff()
        startWatch()
    }

    /// Focus changes send no event, so sessions are polled: every 2 s while the companion is on
    /// screen, every 10 s while it is hidden (each poll starts a process).
    public func setPolling(visible: Bool) {
        let wanted: TimeInterval = visible ? 2 : 10
        guard wanted != pollInterval else { return }
        pollInterval = wanted
        if pollTimer != nil { schedulePolling() }
    }

    private func schedulePolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshState() }
        }
    }

    public func stop() {
        isStopping = true
        isStarted = false
        watchGeneration += 1 // the stopped watch's exit must not end a watch started right after
        pollTimer?.invalidate()
        pollTimer = nil
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        if let watch, watch.isRunning { watch.terminate() }
        watch = nil
    }

    // MARK: - Commands (each one parlar ctl call)

    public func turnOn(session: String?) async {
        if let session { await ctl(["talk", "--session", session], timeout: 15) } else { await ctl(["on"]) }
    }
    public func turnOff() async { await ctl(["off"]) }
    public func mute() async { await ctl(["mute"]) }
    public func unmute() async { await ctl(["unmute"]) }
    public func setQuiet(_ quiet: Bool) async { await ctl([quiet ? "voice-off" : "voice-on"]) }
    /// Wake gate on (listen only after the wake phrase) or off (always listening), at run time.
    public func setWakeGate(_ on: Bool) async { await ctl(["wake", on ? "on" : "off"]) }
    /// Forget the learned pause length (adaptive endpointing starts over).
    public func resetPauses() async { await ctl(["pauses", "reset"]) }
    /// Tell parlar which sentences Nova answers itself (one per line, through a 0600 file); a turn
    /// that is exactly one of them comes back as `.local` and never reaches a session.
    @discardableResult
    public func setLocalSentences(_ sentences: [String], file: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? Data(sentences.joined(separator: "\n").utf8).write(to: file, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return await ctl(["local", file.path]).ok
    }
    /// Ask about short turns before Claude gets them, holding each up to `ms` (0 turns it off).
    public func setGate(ms: Int) async { await ctl(["gate", "\(ms)"]) }
    /// Answer a gate ask: take the turn (Nova handles it) or pass it on to Claude.
    public func verdict(_ id: UInt64, take: Bool) async { await ctl(["verdict", "\(id)", take ? "take" : "pass"]) }
    /// Say a line out loud outside any session: the answer to a local command.
    public func speak(_ text: String) async { await ctl(["speak", text]) }
    public func focus(_ session: String) async { await ctl(["focus", session]); await refreshState() }

    /// Delivers typed text to the focused session as if it had been spoken.
    public func send(text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        #if NOVA_FAULTS
        if Faults.on(.submissionTimeout) { try? await Task.sleep(nanoseconds: 5_000_000_000); return false }
        #endif
        return await ctl(["hear", trimmed]).ok
    }

    private var pttWanted = false
    private var pttApplied: Bool?
    private var pttRunning = false
    var isPushToTalkBusy: Bool { pttRunning }

    /// Push to talk: open the mic (starting the conversation if it is off), close it on release.
    /// One worker applies key events in order and always ends in the state of the latest one, so
    /// a quick tap can never send `mute` before `unmute` and leave the microphone open.
    public func pushToTalk(_ isDown: Bool) {
        pttWanted = isDown
        guard !pttRunning else { return }
        pttRunning = true
        Task { @MainActor in
            while pttApplied != pttWanted {
                let target = pttWanted
                if target {
                    if !active { await turnOn(session: focusedSession?.session) }
                    await unmute()
                } else {
                    await mute()
                }
                pttApplied = target
            }
            pttRunning = false
        }
    }

    /// The mics and speakers parlard can use.
    public func devices() async -> AudioDevices {
        let r = await ctl(["devices"])
        guard r.ok, let data = r.out.data(using: .utf8), let list = try? JSONCoding.decoder.decode(AudioDevices.self, from: data) else {
            return AudioDevices()
        }
        return list.tidy
    }

    public func useInput(_ device: AudioDevice) async { await ctl(["input", device.id]) }
    public func useOutput(_ device: AudioDevice) async { await ctl(["output", device.id]) }

    @discardableResult
    public func ctl(_ args: [String], timeout: TimeInterval = 5) async -> (ok: Bool, out: String) {
        if let ctlOverride { return await ctlOverride(args, timeout) }
        // A client that was never started (a reader that only asks parlard for its state) finds parlar here.
        if binary == nil { binary = ParlarLocator.locate(override: pathOverride()) }
        guard let binary else { return (false, "") }
        let result = await ProcessRunner.run(binary, ["ctl"] + args, timeout: timeout)
        if !result.ok { NovaLog.voice.error("parlar ctl \(args.first ?? "", privacy: .public) failed: \(result.err, privacy: .public)") }
        return (result.ok, result.out)
    }

    // MARK: - State poll

    /// Returns false when parlard did not answer, so the focus is not known.
    @discardableResult
    public func refreshState() async -> Bool {
        var r = await ctl(["state"], timeout: 3)
        #if NOVA_FAULTS
        if Faults.on(.routerFailure) { r = (false, "") }
        #endif
        guard r.ok, let data = r.out.data(using: .utf8), let report = try? JSONCoding.decoder.decode(VoiceStateReport.self, from: data) else {
            stateFailures += 1
            if (watch?.isRunning != true || stateFailures >= 3), phase != .unavailable { phase = .unavailable }
            return false
        }
        stateFailures = 0
        apply(report)
        return true
    }

    func apply(_ report: VoiceStateReport) {
        // Assign only real changes: every assignment of a @Published value redraws Nova.
        if phase != report.phase { phase = report.phase }
        if active != report.active { active = report.active }
        if micMuted != report.micMuted { micMuted = report.micMuted }
        if voiceOff != report.voiceOff { voiceOff = report.voiceOff }
        if sessions != report.sessions { sessions = report.sessions }
        if awake != report.awake { awake = report.awake }
        if wakeGate != report.wakeGate { wakeGate = report.wakeGate }
        if wakePhrase != report.wakePhrase { wakePhrase = report.wakePhrase }
        if turnHoldMs != report.turnHoldMs { turnHoldMs = report.turnHoldMs }
        if pausesSeen != report.pausesSeen { pausesSeen = report.pausesSeen }
        if let id = report.sessions.first(where: \.focused)?.session { lastFocusedSession = id; lastFocusSeenAt = Date() }
    }

    // MARK: - Watch stream

    /// Starts `parlar ctl watch`. parlar is looked up again on every attempt: it may have been installed, moved
    /// or given a custom path since the last one, and a stale path would fail the same way forever.
    private func startWatch() {
        guard watch?.isRunning != true else { return }
        let found = locate(pathOverride())
        if binary != found { binary = found }
        // Set before anything can fail, so a failed attempt counts as a connection that did not last.
        watchStartedAt = Date()
        guard let binary else {
            let text = "parlar was not found. Install it, or set its path in Nova settings."
            if notice != text {
                notice = text
                NovaLog.voice.error("parlar binary not found")
            }
            watchEnded()
            return
        }
        let process = Process()
        process.executableURL = binary
        process.arguments = ["ctl", "watch"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            watch = process
            watchGeneration += 1
            let mine = watchGeneration
            NovaLog.voice.info("watching parlard")
            // One reader, in order, to the end of the pipe; a stale stream is ignored.
            let events = PipeStream.events(of: process, pipe: out)
            Task { @MainActor [weak self] in
                for await event in events {
                    guard let self, self.watchGeneration == mine else { return }
                    switch event {
                    case let .data(chunk): self.consume(chunk)
                    case .exited: self.watchEnded()
                    }
                }
            }
            Task { await refreshState() }
            if pollTimer == nil { schedulePolling() }
        } catch {
            NovaLog.voice.error("could not start parlar ctl watch: \(error.localizedDescription, privacy: .public)")
            watchEnded()
        }
    }

    /// parlard stopped or restarted, or the watch could not start (parlar missing or moved): show it, and try
    /// again with backoff (1 s up to 10 s). The wait resets only after a connection that lasted, so a daemon that
    /// sends one line and dies, or a binary that will not launch, is not retried every second forever.
    private func watchEnded() {
        watch = nil
        buffer = Data()
        guard !isStopping else { return }
        if phase != .unavailable { phase = .unavailable }
        let delay = backoff.next(afterConnectionLasted: Date().timeIntervalSince(watchStartedAt))
        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isStopping else { return }
                self.startWatch()
            }
        }
    }

    func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            if var event = ParlarEvent.decode(line: line) {
                #if NOVA_FAULTS
                if Faults.on(.droppedFrames), Faults.dropThisEvent() { continue }
                if Faults.on(.emptyFinal), case var .caption(c) = event, c.who == "user", !c.partial {
                    c.text = ""
                    event = .caption(c)
                }
                #endif
                timedEvents.send((event, Date()))
                handle(event)
                #if NOVA_FAULTS
                if Faults.on(.queueOverflow), case let .caption(c) = event, c.who == "user", !c.partial {
                    for _ in 0..<2000 {
                        timedEvents.send((.levels(user: 0.3, agent: 0), Date()))
                        handle(.levels(user: 0.3, agent: 0))
                    }
                }
                #endif
            }
        }
    }

    func handle(_ event: ParlarEvent) {
        switch event {
        case let .phase(p, muted, off):
            if phase != p { phase = p }
            if micMuted != muted { micMuted = muted }
            if voiceOff != off { voiceOff = off }
            if active != (p != .stopped) { active = p != .stopped }
            if !p.isLive { userLevel = 0; agentLevel = 0 }
        case let .levels(user, agent):
            let now = Date()
            guard now.timeIntervalSince(lastLevelsAt) >= Self.levelInterval else { return }
            lastLevelsAt = now
            userLevel = user
            agentLevel = agent
        case let .notice(text):
            notice = text
        case let .wake(now):
            if awake != now { awake = now }
        case let .wakeGate(on, phrase):
            if wakeGate != on { wakeGate = on }
            if !phrase.isEmpty, wakePhrase != phrase { wakePhrase = phrase }
            if !on, awake != nil { awake = nil }
        default:
            break
        }
        events.send(event)
    }
}
