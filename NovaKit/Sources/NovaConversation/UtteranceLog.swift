import Foundation
import NovaCore

/// One step in the life of a spoken utterance, as one JSON line. Never the words: only counts,
/// the kind of turn, timings and the Claude session id.
public struct UtteranceEvent: Codable, Equatable, Sendable {
    public enum Step: String, Codable, Sendable {
        /// parlard released a finished turn (its final caption).
        case captured
        /// Which session had voice focus at release; `session` is nil when none did.
        case routed
        /// Nova resent the words after a drop (your click on Resend).
        case resent
        /// Claude Code has the words (transcript time).
        case delivered
        /// Claude's first spoken reply after delivery.
        case replied
        /// The end of the utterance: see `outcome`.
        case outcome
    }

    public enum Outcome: String, Codable, Sendable {
        case replied, dropped, empty, stale
    }

    /// Schema version.
    public var v = 1
    /// This Nova process; changes on every start, so a restart shows as a new run.
    public var run: String
    /// Utterance id within the run, "n1", "n2"…
    public var id: String
    /// Line number within the run, so a reader can spot gaps.
    public var seq: Int
    public var step: Step
    public var at: Date
    public var session: String?
    /// Milliseconds since `captured`.
    public var ms: Int?
    public var words: Int?
    public var intent: Intent?
    public var outcome: Outcome?
}

/// Pure bookkeeping for the event log, fed timestamped steps; `UtteranceLog` adds the file.
/// A delivery matches the waiting utterances it carries by their words (see `SpokenMatch`); a reply
/// answers the oldest delivered one.
public struct UtteranceTracker: Sendable {
    public static let giveUpAfter: TimeInterval = 180

    struct Open: Sendable {
        var id: String
        var capturedAt: Date
        var session: String?
        var delivered: Date?
        var routedAt: Date?
        var offered = false
        /// Its words, only to match deliveries; never written to the log.
        var words: [String] = []
    }

    public let run: String
    private var nextID = 0
    private var seq = 0
    private var open: [Open] = []
    /// Words of recent utterances by id, so one dropped and later resent can still be matched. Last 50 only.
    private var recentWords: [(id: String, words: [String])] = []

    public init(run: String = String(UUID().uuidString.prefix(8)).lowercased()) {
        self.run = run
    }

    public var openCount: Int { open.count }

    private mutating func line(_ id: String, _ step: UtteranceEvent.Step, _ at: Date, session: String? = nil, since: Date? = nil,
                               words: Int? = nil, intent: Intent? = nil, outcome: UtteranceEvent.Outcome? = nil) -> UtteranceEvent {
        seq += 1
        return UtteranceEvent(run: run, id: id, seq: seq, step: step, at: at, session: session,
                              ms: since.map { max(0, Int((at.timeIntervalSince($0) * 1000).rounded())) },
                              words: words, intent: intent, outcome: outcome)
    }

    /// A final caption. An empty one ends at once with outcome `empty`. Returns the id and the lines.
    public mutating func captured(text: String, at: Date) -> (id: String, lines: [UtteranceEvent]) {
        nextID += 1
        let id = "n\(nextID)"
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = clean.split(separator: " ").count
        var out = [line(id, .captured, at, words: words, intent: clean.isEmpty ? nil : Intent.of(clean))]
        if clean.isEmpty {
            out.append(line(id, .outcome, at, since: at, outcome: .empty))
        } else {
            let w = SpokenMatch.words(clean)
            open.append(Open(id: id, capturedAt: at, words: w))
            recentWords.append((id, w))
            if recentWords.count > 50 { recentWords.removeFirst(recentWords.count - 50) }
        }
        return (id, out)
    }

    /// The focused session at release. No session means parlard dropped the words. When Nova could
    /// not read the focus (`known` false) the line has no session and the utterance stays open.
    public mutating func routed(_ id: String, session: String?, known: Bool = true, at: Date) -> [UtteranceEvent] {
        guard let i = open.firstIndex(where: { $0.id == id }) else { return [] }
        open[i].session = session
        if known, session != nil { open[i].routedAt = at }
        let start = open[i].capturedAt
        var out = [line(id, .routed, at, session: known ? session : nil, since: start)]
        if known, session == nil {
            open.remove(at: i)
            out.append(line(id, .outcome, at, since: start, outcome: .dropped))
        }
        return out
    }

    /// A dropped utterance sent again by hand; it waits for delivery once more.
    public mutating func resent(_ id: String, session: String?, at: Date) -> [UtteranceEvent] {
        open.append(Open(id: id, capturedAt: at, session: session, words: recentWords.last(where: { $0.id == id })?.words ?? []))
        return [line(id, .resent, at, session: session)]
    }

    /// Claude Code received spoken words: the waiting utterances whose words the line carries are delivered.
    /// A line that matches none (another session's, or a second copy of one already delivered) counts nothing.
    public mutating func delivered(text: String, at: Date) -> [UtteranceEvent] {
        let waiting = open.indices
            .filter { open[$0].delivered == nil && open[$0].capturedAt <= at.addingTimeInterval(2) }
            .map { (index: $0, words: open[$0].words) }
        return SpokenMatch.match(delivered: text, waiting: waiting).map { i in
            open[i].delivered = at
            return line(open[i].id, .delivered, at, session: open[i].session, since: open[i].capturedAt)
        }
    }

    /// Claude spoke: the oldest delivered utterance is answered and ends.
    public mutating func replied(at: Date) -> [UtteranceEvent] {
        guard let i = open.firstIndex(where: { $0.delivered != nil }) else { return [] }
        let u = open.remove(at: i)
        return [line(u.id, .replied, at, session: u.session, since: u.capturedAt),
                line(u.id, .outcome, at, session: u.session, since: u.capturedAt, outcome: .replied)]
    }

    /// Words parlard routed to a session that has not taken them: offered once each so they are never lost in
    /// silence. A session that is no longer attached is reported after `closedAfter`; one still attached (it may
    /// be busy, and voice only goes in at a tool boundary) after `waitingAfter`. Marks what it returns as offered.
    public static let closedAfter: TimeInterval = 20
    public static let waitingAfter: TimeInterval = 90

    public mutating func undeliveredToOffer(attached: Set<String>, now: Date) -> [(id: String, session: String, closed: Bool)] {
        var out: [(id: String, session: String, closed: Bool)] = []
        for i in open.indices where open[i].delivered == nil && !open[i].offered {
            guard let s = open[i].session, let at = open[i].routedAt else { continue }
            let closed = !attached.contains(s)
            guard now.timeIntervalSince(at) >= (closed ? Self.closedAfter : Self.waitingAfter) else { continue }
            open[i].offered = true
            out.append((open[i].id, s, closed))
        }
        return out
    }

    /// Utterances waiting longer than `giveUpAfter` end as `stale`.
    public mutating func expire(now: Date) -> [UtteranceEvent] {
        let stale = open.filter { now.timeIntervalSince($0.capturedAt) > Self.giveUpAfter }
        open.removeAll { now.timeIntervalSince($0.capturedAt) > Self.giveUpAfter }
        return stale.map { line($0.id, .outcome, now, session: $0.session, since: $0.capturedAt, outcome: .stale) }
    }
}

/// Appends each utterance step to `~/Library/Application Support/Nova/events.jsonl` (readable only
/// by you), for NovaBench and for diagnosing lost speech. Numbers only, never words. The file rolls
/// over to `events.1.jsonl` at 5 MB.
@MainActor
public final class UtteranceLog {
    public private(set) var tracker = UtteranceTracker()
    private let storeURL: URL?
    private var tick: Timer?
    /// Every line written, for tests and for runs without a file.
    public private(set) var written: [UtteranceEvent] = []

    public static let maxBytes = 5 * 1024 * 1024
    public static var defaultStoreURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/events.jsonl")
    }

    public init(storeURL: URL? = nil) {
        self.storeURL = storeURL
    }

    @discardableResult
    public func captured(text: String, at: Date = Date()) -> String {
        let r = tracker.captured(text: text, at: at)
        write(r.lines)
        startTicking()
        return r.id
    }

    public func routed(_ id: String, session: String?, known: Bool = true, at: Date = Date()) { write(tracker.routed(id, session: session, known: known, at: at)) }
    public func resent(_ id: String, session: String?, at: Date = Date()) { write(tracker.resent(id, session: session, at: at)); startTicking() }
    public func delivered(text: String, at: Date) { write(tracker.delivered(text: text, at: at)) }
    public func replied(at: Date) { write(tracker.replied(at: at)) }
    /// Called on every 10 s tick while words are waiting: the session ids parlard knows now, and what to do with
    /// words a session has not taken (see `UtteranceTracker.undeliveredToOffer`).
    public var attachedSessions: () -> Set<String> = { [] }
    public var onUndelivered: (_ id: String, _ session: String, _ closed: Bool) -> Void = { _, _, _ in }

    public func offerUndelivered(now: Date = Date()) {
        for u in tracker.undeliveredToOffer(attached: attachedSessions(), now: now) { onUndelivered(u.id, u.session, u.closed) }
    }

    public func expire(now: Date = Date()) {
        write(tracker.expire(now: now))
        if tracker.openCount == 0 { tick?.invalidate(); tick = nil }
    }

    private func startTicking() {
        guard tick == nil else { return }
        tick = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.offerUndelivered()
                self?.expire()
            }
        }
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var c = enc.singleValueContainer()
            try c.encode(f.string(from: date))
        }
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private func write(_ lines: [UtteranceEvent]) {
        guard !lines.isEmpty else { return }
        written.append(contentsOf: lines)
        if written.count > 1000 { written.removeFirst(written.count - 1000) }
        guard let storeURL else { return }
        let text = lines.compactMap { (try? Self.encoder.encode($0)).map { String(decoding: $0, as: UTF8.self) } }.joined(separator: "\n") + "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let size = (try? fm.attributesOfItem(atPath: storeURL.path))?[.size] as? Int, size > Self.maxBytes {
            let old = storeURL.deletingPathExtension().appendingPathExtension("1.jsonl")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: storeURL, to: old)
        }
        if !fm.fileExists(atPath: storeURL.path) {
            fm.createFile(atPath: storeURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: storeURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }
}
