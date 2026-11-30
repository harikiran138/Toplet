import Foundation
import NovaCore

/// What Claude Code's stream-json `result` event says about a finished run, beyond the cost and the
/// refusals: the fields `StreamParser` reads (`duration_ms`, `duration_api_ms`, `num_turns`, `is_error`
/// and `usage`). Each is nil when the event leaves it out.
public struct ResultStats: Equatable, Sendable {
    public var durationMs: Int?
    public var apiDurationMs: Int?
    public var numTurns: Int?
    public var isError: Bool?
    /// The result's own `subtype` (`success`, `error_max_budget_usd`, ...).
    public var subtype: String?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cacheReadTokens: Int?
    public var cacheCreationTokens: Int?

    public init(durationMs: Int? = nil, apiDurationMs: Int? = nil, numTurns: Int? = nil, isError: Bool? = nil,
                inputTokens: Int? = nil, outputTokens: Int? = nil, cacheReadTokens: Int? = nil, cacheCreationTokens: Int? = nil,
                subtype: String? = nil) {
        self.subtype = subtype
        self.durationMs = durationMs
        self.apiDurationMs = apiDurationMs
        self.numTurns = numTurns
        self.isError = isError
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreationTokens = cacheCreationTokens
    }

    static func from(_ o: [String: Any]) -> ResultStats {
        func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
        let usage = o["usage"] as? [String: Any] ?? [:]
        return ResultStats(durationMs: int(o["duration_ms"]), apiDurationMs: int(o["duration_api_ms"]),
                           numTurns: int(o["num_turns"]), isError: o["is_error"] as? Bool,
                           inputTokens: int(usage["input_tokens"]), outputTokens: int(usage["output_tokens"]),
                           cacheReadTokens: int(usage["cache_read_input_tokens"]),
                           cacheCreationTokens: int(usage["cache_creation_input_tokens"]),
                           subtype: o["subtype"] as? String)
    }
}

/// One finished managed run: timings, cost, token counts and counts of calls. Never any prompt or
/// reply words, and no folder or session id.
public struct RunRecord: Codable, Equatable, Sendable {
    public var v = 1
    public var at: Date
    public var model: String
    /// Wall clock, from starting `claude` to its exit.
    public var durationMs: Int
    /// API time as Claude Code reports it.
    public var apiDurationMs: Int?
    public var costUSD: Double
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cacheReadTokens: Int?
    public var cacheCreationTokens: Int?
    public var numTurns: Int?
    public var toolCalls: Int
    public var permissionDenials: Int
    public var isError: Bool

    enum CodingKeys: String, CodingKey {
        case v, at, model
        case durationMs = "duration_ms"
        case apiDurationMs = "api_duration_ms"
        case costUSD = "cost_usd"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheCreationTokens = "cache_creation_tokens"
        case numTurns = "num_turns"
        case toolCalls = "tool_calls"
        case permissionDenials = "permission_denials"
        case isError = "is_error"
    }

    public init(at: Date, model: String, durationMs: Int, apiDurationMs: Int? = nil, costUSD: Double,
                inputTokens: Int? = nil, outputTokens: Int? = nil, cacheReadTokens: Int? = nil, cacheCreationTokens: Int? = nil,
                numTurns: Int? = nil, toolCalls: Int, permissionDenials: Int, isError: Bool) {
        self.at = at
        self.model = model
        self.durationMs = durationMs
        self.apiDurationMs = apiDurationMs
        self.costUSD = costUSD
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.numTurns = numTurns
        self.toolCalls = toolCalls
        self.permissionDenials = permissionDenials
        self.isError = isError
    }

    /// A record from what one run saw. An error is the result's own `is_error`, else a failed exit
    /// (15, a stop by you, is not counted as an error).
    public static func of(startedAt: Date, endedAt: Date, model: String, cost: Double, stats: ResultStats?,
                          toolCalls: Int, denials: Int, exitStatus: Int32) -> RunRecord {
        RunRecord(at: endedAt, model: model.isEmpty ? "default" : model,
                  durationMs: max(0, Int((endedAt.timeIntervalSince(startedAt) * 1000).rounded())),
                  apiDurationMs: stats?.apiDurationMs, costUSD: cost,
                  inputTokens: stats?.inputTokens, outputTokens: stats?.outputTokens,
                  cacheReadTokens: stats?.cacheReadTokens, cacheCreationTokens: stats?.cacheCreationTokens,
                  numTurns: stats?.numTurns, toolCalls: toolCalls, permissionDenials: denials,
                  isError: stats?.isError ?? (exitStatus != 0 && exitStatus != 15))
    }
}

/// Appends one JSON line per finished managed run to `~/Library/Application Support/Nova/metrics.jsonl`
/// (0600, numbers only), keeping the last `keep` lines. The file location is injected, so tests use a
/// temporary folder.
public final class RunMetrics: @unchecked Sendable {
    public let storeURL: URL
    public static let keep = 2000
    private let lock = NSLock()

    public static var defaultStoreURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/metrics.jsonl")
    }

    public init(storeURL: URL) {
        self.storeURL = storeURL
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Adds a record, dropping the oldest lines past `keep`.
    public func append(_ record: RunRecord, keep: Int = RunMetrics.keep) {
        guard let data = try? Self.encoder.encode(record) else { return }
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var lines = ((try? String(contentsOf: storeURL, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append(String(decoding: data, as: UTF8.self))
        if lines.count > keep { lines.removeFirst(lines.count - keep) }
        let text = lines.joined(separator: "\n") + "\n"
        if !fm.fileExists(atPath: storeURL.path) {
            fm.createFile(atPath: storeURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? Data(text.utf8).write(to: storeURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
    }

    /// Every readable record; broken lines are skipped.
    public static func load(_ url: URL) -> [RunRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? decoder.decode(RunRecord.self, from: Data($0.utf8)) }
    }
}

/// Totals and spreads over recorded runs, for `NovaCLI --metrics`.
public struct RunMetricsSummary: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        public var day: String // yyyy-MM-dd in the given time zone
        public var runs: Int
        public var costUSD: Double
    }
    public var runs: Int
    public var errors: Int
    public var errorRate: Double
    public var medianMs: Int?
    public var p90Ms: Int?
    public var medianApiMs: Int?
    public var totalCostUSD: Double
    public var toolCalls: Int
    public var permissionDenials: Int
    /// Oldest day first.
    public var perDay: [Day]

    public static func of(_ records: [RunRecord], timeZone: TimeZone = .current) -> RunMetricsSummary {
        func spread(_ values: [Int]) -> (Int, Int)? {
            guard !values.isEmpty else { return nil }
            let s = values.sorted()
            return (s[s.count / 2], s[min(s.count - 1, Int(Double(s.count) * 0.9))])
        }
        let wall = spread(records.map(\.durationMs))
        let api = spread(records.compactMap(\.apiDurationMs))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd"
        var days: [String: Day] = [:]
        for r in records {
            let key = f.string(from: r.at)
            var d = days[key] ?? Day(day: key, runs: 0, costUSD: 0)
            d.runs += 1
            d.costUSD += r.costUSD
            days[key] = d
        }
        let errors = records.filter(\.isError).count
        return RunMetricsSummary(runs: records.count, errors: errors,
                                 errorRate: records.isEmpty ? 0 : Double(errors) / Double(records.count),
                                 medianMs: wall?.0, p90Ms: wall?.1, medianApiMs: api?.0,
                                 totalCostUSD: records.reduce(0) { $0 + $1.costUSD },
                                 toolCalls: records.reduce(0) { $0 + $1.toolCalls },
                                 permissionDenials: records.reduce(0) { $0 + $1.permissionDenials },
                                 perDay: days.values.sorted { $0.day < $1.day })
    }
}
