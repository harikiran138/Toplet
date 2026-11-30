import Combine
import Foundation
import NovaCore

/// The timing of one spoken turn, from your voice to Claude's first spoken reply. Numbers only:
/// no audio and no words are kept, just the word count and what kind of turn it was.
public struct TurnRecord: Codable, Equatable, Sendable {
    public var releasedAt: Date
    public var words: Int
    public var intent: Intent
    /// How long you spoke (first to last voiced audio).
    public var speechMs: Int?
    /// From your last voiced audio to parlar releasing the turn (end-of-turn wait).
    public var endOfTurnMs: Int?
    /// From release to Claude Code receiving the words (parlar delivers at a tool boundary).
    public var deliveryMs: Int?
    /// From Claude receiving the words to its first spoken reply (model and tool time).
    public var replyMs: Int?
    /// The part of `replyMs` spent in tool calls (shell, file reads, searches); the rest is the
    /// model itself. As Pipecat's latency breakdown attributes a turn to each stage. nil in records
    /// written before it was measured.
    public var toolMs: Int?
    /// From release to the first sound of Claude's voice.
    public var firstAudioMs: Int?
    /// Times you were cut off or cut Claude off during this turn.
    public var interruptions: Int = 0
}

/// Pure timing logic, fed timestamped events; the app wraps it in `TurnTracer`.
public struct TurnTimer: Sendable {
    /// User level from parlard (peak × 6, capped at 1) counted as speech.
    public static let voiced = 0.1
    /// Agent level counted as Claude's voice.
    public static let agentVoiced = 0.05
    /// A turn still waiting for Claude is closed after this long, with what it has.
    public static let giveUpAfter: TimeInterval = 180
    /// A turn Claude Code has not received after this long shows the "queued" notice.
    public static let queuedAfter: TimeInterval = 8

    private var speechStart: Date?
    private var lastVoiced: Date?
    private var interruptions = 0
    /// Start times of tool calls still running, by call id.
    private var toolStarts: [String: Date] = [:]
    public private(set) var open: [TurnRecord] = []
    /// The words of each open turn (same order as `open`), only to match deliveries; never stored.
    private var openWords: [[String]] = []

    public init() {}

    public mutating func audio(user: Double, agent: Double, at: Date) {
        if user >= Self.voiced {
            if speechStart == nil { speechStart = at }
            lastVoiced = at
        }
        if agent >= Self.agentVoiced, let i = open.lastIndex(where: { $0.firstAudioMs == nil }) {
            open[i].firstAudioMs = ms(open[i].releasedAt, at)
        }
    }

    public mutating func interrupted() { interruptions += 1 }

    /// parlar released a finished turn (its final caption).
    public mutating func released(text: String, at: Date) {
        var record = TurnRecord(releasedAt: at, words: text.split(separator: " ").count, intent: Intent.of(text))
        if let start = speechStart, let last = lastVoiced, last >= start {
            record.speechMs = ms(start, last)
            record.endOfTurnMs = ms(last, at)
        }
        record.interruptions = interruptions
        open.append(record)
        openWords.append(SpokenMatch.words(text))
        speechStart = nil
        lastVoiced = nil
        interruptions = 0
    }

    /// Claude Code received spoken words (transcript time). The line is matched to the waiting turns
    /// it carries by their words (see `SpokenMatch`), never just to the oldest one: a turn that went
    /// to a session Nova is not following would otherwise take the next delivery's time.
    public mutating func delivered(text: String, at: Date) {
        let waiting = open.indices
            .filter { open[$0].deliveryMs == nil && open[$0].releasedAt <= at.addingTimeInterval(2) }
            .map { (index: $0, words: openWords[$0]) }
        for i in SpokenMatch.match(delivered: text, waiting: waiting) {
            open[i].deliveryMs = max(0, ms(open[i].releasedAt, at))
            open[i].toolMs = 0 // measured from here; nil means a record from before the breakdown
        }
    }

    /// Claude spoke (transcript time of its say call).
    public mutating func said(at: Date) {
        guard let i = open.firstIndex(where: { $0.deliveryMs != nil && $0.replyMs == nil }) else { return }
        let deliveredAt = open[i].releasedAt.addingTimeInterval(Double(open[i].deliveryMs ?? 0) / 1000)
        open[i].replyMs = max(0, ms(deliveredAt, at))
    }

    /// A tool call started or finished (transcript time). A finished call's time counts toward each
    /// turn that Claude had received and not yet answered, from whichever came later: the call's
    /// start or the delivery.
    public mutating func tool(id: String, started: Bool, at: Date) {
        if started { toolStarts[id] = at; return }
        guard let start = toolStarts.removeValue(forKey: id) else { return }
        for i in open.indices where open[i].deliveryMs != nil && open[i].replyMs == nil {
            let deliveredAt = open[i].releasedAt.addingTimeInterval(Double(open[i].deliveryMs ?? 0) / 1000)
            let from = max(start, deliveredAt)
            guard at > from else { continue }
            open[i].toolMs = (open[i].toolMs ?? 0) + ms(from, at)
        }
    }

    /// Whole seconds the oldest turn has waited for Claude Code to receive it, once that passes
    /// `queuedAfter`. parlar hands words over at a tool boundary, so a busy Claude holds them.
    public func queuedSeconds(now: Date) -> Int? {
        guard let r = open.first(where: { $0.deliveryMs == nil }) else { return nil }
        let waited = now.timeIntervalSince(r.releasedAt)
        return waited >= Self.queuedAfter ? Int(waited) : nil
    }

    /// Turns that are finished (replied and heard) or given up on; they leave `open`.
    public mutating func closed(now: Date) -> [TurnRecord] {
        var done: [TurnRecord] = []
        var keep: [TurnRecord] = []
        var keepWords: [[String]] = []
        for (r, w) in zip(open, openWords) {
            let complete = r.replyMs != nil && r.firstAudioMs != nil
            let stale = now.timeIntervalSince(r.releasedAt) > Self.giveUpAfter
            if complete || stale { done.append(r) } else { keep.append(r); keepWords.append(w) }
        }
        open = keep
        openWords = keepWords
        return done
    }

    private func ms(_ a: Date, _ b: Date) -> Int { Int((b.timeIntervalSince(a) * 1000).rounded()) }
}

/// Median and 90th percentile of each timing, over recent turns.
public struct TurnSummary: Equatable, Sendable {
    public struct Stat: Equatable, Sendable {
        public var median: Int
        public var p90: Int
        public var count: Int
    }
    public var turns: Int
    public var endOfTurn: Stat?
    public var delivery: Stat?
    public var reply: Stat?
    public var firstAudio: Stat?
    /// The reply split in two: time in tool calls, and the model's own time.
    public var tools: Stat?
    public var model: Stat?
    public var interruptions: Int

    public static func of(_ records: [TurnRecord]) -> TurnSummary {
        func stat(_ values: [Int]) -> Stat? {
            guard !values.isEmpty else { return nil }
            let s = values.sorted()
            return Stat(median: s[s.count / 2], p90: s[min(s.count - 1, Int(Double(s.count) * 0.9))], count: s.count)
        }
        return TurnSummary(
            turns: records.count,
            endOfTurn: stat(records.compactMap(\.endOfTurnMs)),
            delivery: stat(records.compactMap(\.deliveryMs)),
            reply: stat(records.compactMap(\.replyMs)),
            firstAudio: stat(records.compactMap(\.firstAudioMs)),
            tools: stat(records.compactMap { r in r.replyMs.flatMap { reply in r.toolMs.map { min(reply, $0) } } }),
            model: stat(records.compactMap { r in r.replyMs.flatMap { reply in r.toolMs.map { max(0, reply - $0) } } }),
            interruptions: records.reduce(0) { $0 + $1.interruptions }
        )
    }
}

/// Times every spoken turn from parlar's live events and Claude's transcript, and keeps the last
/// 500 records in `~/Library/Application Support/Nova/turns.jsonl` (numbers only, readable only by you).
@MainActor
public final class TurnTracer: ObservableObject {
    @Published public private(set) var summary = TurnSummary.of([])
    @Published public private(set) var recent: [TurnRecord] = []
    /// Seconds your last words have waited for Claude Code; nil when nothing is queued.
    @Published public private(set) var queuedSeconds: Int?
    private var timer = TurnTimer()
    private let storeURL: URL?
    private var tick: Timer?

    public static let keep = 500
    public static var defaultStoreURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/turns.jsonl")
    }

    public init(storeURL: URL? = nil) {
        self.storeURL = storeURL
        recent = Self.load(storeURL)
        summary = TurnSummary.of(Array(recent.suffix(100)))
    }

    public func ingest(_ event: ParlarEvent, at: Date) {
        switch event {
        case let .levels(user, agent):
            timer.audio(user: user, agent: agent, at: at)
        case let .caption(c) where c.who == "user" && !c.partial && !c.text.trimmingCharacters(in: .whitespaces).isEmpty:
            timer.released(text: c.text, at: at)
            startTicking()
        case let .phase(p, _, _) where p == .interrupting:
            timer.interrupted()
        default:
            return
        }
        collect(now: at)
    }

    public func delivered(text: String, at: Date) { timer.delivered(text: text, at: at); collect(now: Date()) }
    public func said(at: Date) { timer.said(at: at); collect(now: Date()) }
    public func tool(id: String, started: Bool, at: Date) { timer.tool(id: id, started: started, at: at) }

    private func startTicking() {
        guard tick == nil else { return }
        // Only while turns are open, to close stale ones; stops itself.
        tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.collect(now: Date()) }
        }
    }

    private func collect(now: Date) {
        let done = timer.closed(now: now)
        if timer.open.isEmpty { tick?.invalidate(); tick = nil }
        // Assign only a real change: every assignment of a @Published value redraws Nova.
        let queued = timer.queuedSeconds(now: now)
        if queued != queuedSeconds { queuedSeconds = queued }
        guard !done.isEmpty else { return }
        recent = Array((recent + done).suffix(Self.keep))
        summary = TurnSummary.of(Array(recent.suffix(100)))
        save(done)
    }

    private func save(_ records: [TurnRecord]) {
        guard let storeURL else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let lines = recent.compactMap { (try? enc.encode($0)).map { String(decoding: $0, as: UTF8.self) } }.joined(separator: "\n") + "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data(lines.utf8).write(to: storeURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
    }

    public static func load(_ url: URL?) -> [TurnRecord] {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? dec.decode(TurnRecord.self, from: Data($0.utf8)) }
    }

    public func clear() {
        recent = []
        summary = TurnSummary.of([])
        if let storeURL { try? FileManager.default.removeItem(at: storeURL) }
    }
}
