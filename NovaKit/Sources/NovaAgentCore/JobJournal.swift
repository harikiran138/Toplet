import Foundation

/// Where Nova Agent keeps its files.
public struct AgentPaths: Sendable {
    public let root: URL

    public init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Nova")) {
        self.root = root
    }

    public var jobs: URL { root.appendingPathComponent("jobs") }
    public func job(_ id: String) -> URL { jobs.appendingPathComponent(id) }
    public func worktree(_ id: String) -> URL { job(id).appendingPathComponent("worktree") }
    public var socket: URL { root.appendingPathComponent("agent.sock") }
    public var lock: URL { root.appendingPathComponent("agent.lock") }
}

public enum JobJournalError: Error, Equatable, Sendable {
    case alreadyExists(String)
    case corrupt(String, line: Int)
}

/// A job on disk: `job.json` is the job as created, `journal.jsonl` is every event since, one per line.
/// The current job is the first replayed through `JobMachine.apply`, so a restart loses nothing.
public final class JobJournal: @unchecked Sendable {
    private struct Entry: Codable {
        var at: Date
        var event: JobEvent
    }

    private let paths: AgentPaths
    private let lock = NSLock()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(paths: AgentPaths) { self.paths = paths }

    private func jobFile(_ id: String) -> URL { paths.job(id).appendingPathComponent("job.json") }
    private func journalFile(_ id: String) -> URL { paths.job(id).appendingPathComponent("journal.jsonl") }

    /// The job's folder may exist already (the runner cuts the job's worktree into it first); `job.json` may not.
    public func create(_ job: Job) throws {
        lock.lock(); defer { lock.unlock() }
        let fileManager = FileManager.default
        let folder = paths.job(job.id)
        if fileManager.fileExists(atPath: jobFile(job.id).path) { throw JobJournalError.alreadyExists(job.id) }
        try fileManager.createDirectory(at: paths.jobs, withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: folder.path) {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let private600: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        guard fileManager.createFile(atPath: jobFile(job.id).path, contents: try encoder.encode(job), attributes: private600),
              fileManager.createFile(atPath: journalFile(job.id).path, contents: Data(), attributes: private600)
        else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Writes the event as one line, then returns the job as `load` now sees it.
    public func append(_ id: String, _ event: JobEvent, at: Date) throws -> Job {
        lock.lock(); defer { lock.unlock() }
        var line = try encoder.encode(Entry(at: at, event: event))
        line.append(0x0A)
        let handle = try FileHandle(forUpdating: journalFile(id))
        defer { try? handle.close() }
        // Cut a torn last line off first, or this event would be glued onto it.
        let existing = try handle.readToEnd() ?? Data()
        if let last = existing.last, last != 0x0A {
            let keep = existing.lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
            try handle.truncate(atOffset: UInt64(keep))
        }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
        try handle.synchronize()
        return try replay(id)
    }

    public func load(_ id: String) throws -> Job {
        lock.lock(); defer { lock.unlock() }
        return try replay(id)
    }

    /// Every job that loads, oldest first. A folder that does not load is skipped.
    public func all() -> [Job] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.jobs.path)) ?? []
        return names.compactMap { try? load($0) }.sorted { $0.createdAt < $1.createdAt }
    }

    /// Caller holds the lock.
    private func replay(_ id: String) throws -> Job {
        var job = try decoder.decode(Job.self, from: Data(contentsOf: jobFile(id)))
        let data = try Data(contentsOf: journalFile(id))
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        // The last piece is whatever follows the final newline: empty when the file is clean, a torn write otherwise.
        lines.removeLast()
        for (number, line) in lines.enumerated() where !line.isEmpty {
            guard let entry = try? decoder.decode(Entry.self, from: Data(line)) else {
                throw JobJournalError.corrupt(id, line: number + 1)
            }
            job = JobMachine.apply(entry.event, to: job, now: entry.at)
        }
        return job
    }
}
