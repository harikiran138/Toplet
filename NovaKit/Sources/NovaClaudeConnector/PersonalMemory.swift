import Foundation
import NovaCore

/// A task on record in your personal memory (`~/.claude/personal-memory/pm.py`).
public struct MemoryTask: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var session: String
    public var project: String
    public var state: String
    public var blocker: String
    public var evidence: String
    public var approval: String
    public var updated: String

    /// "needs_verification" reads as "needs checking".
    public var stateLabel: String {
        switch state {
        case "needs_verification": return "needs checking"
        case "on_hold": return "on hold"
        default: return state.replacingOccurrences(of: "_", with: " ")
        }
    }
}

/// A note Nova can recall (active notes only).
public struct MemoryNote: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
}

public struct MemoryPrivacy: Codable, Equatable, Sendable {
    public struct Counts: Codable, Equatable, Sendable {
        public var active: Int?
        public var tasksOpen: Int?
        public var tasksOnHold: Int?
        public var forgotten: Int?
        public var superseded: Int?
    }
    public var folder: String?
    public var notes: Counts?
    public var recallPaused: Bool?
    public var network: String?
}

/// Nova's connection to your personal memory and task list. It runs the local `pm.py` with an
/// argument list (never a shell) and nothing goes over the network. Nova reads your tasks; the
/// only change it makes is the one pm.py asks for at launch (`task recover`: a task left
/// "running" by a crash becomes "needs checking"), and never from probe or snapshot runs.
@MainActor
public final class PersonalMemory: ObservableObject {
    @Published public private(set) var tasks: [MemoryTask] = []
    @Published public private(set) var privacy: MemoryPrivacy?
    @Published public private(set) var isAvailable = false
    @Published public private(set) var lastError: String?
    @Published public private(set) var notes: [MemoryNote] = []
    /// The note you forgot last, for Undo (pm.py keeps it 24 h).
    @Published public private(set) var lastForgotten: MemoryNote?

    public let script: URL
    public let python: URL
    private var timer: Timer?
    /// Extra environment for pm.py (tests point PM_ROOT at a scratch store).
    private let environment: [String: String]

    public nonisolated static var defaultScript: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/personal-memory/pm.py")
    }

    public init(script: URL = PersonalMemory.defaultScript, python: URL = URL(fileURLWithPath: "/usr/bin/python3"), environment: [String: String] = [:]) {
        self.script = script
        self.python = python
        self.environment = environment
        isAvailable = FileManager.default.fileExists(atPath: script.path)
    }

    /// Tasks Nova shows. On-hold tasks stay out of sight until you name them, so a parked task
    /// never nags.
    public var visibleTasks: [MemoryTask] { tasks.filter { $0.state != "on_hold" } }
    public var onHoldCount: Int { tasks.filter { $0.state == "on_hold" }.count }

    /// The task recorded for a Claude session, matched by its id (pm.py may keep a short prefix).
    public func task(forSession id: String?) -> MemoryTask? {
        guard let id, !id.isEmpty else { return nil }
        return visibleTasks.first { !$0.session.isEmpty && (id.hasPrefix($0.session) || $0.session.hasPrefix(id)) }
    }

    /// `recover` only from the real app launch.
    public func start(recover: Bool) {
        guard isAvailable else { return }
        Task {
            if recover { _ = await run(["task", "recover"]) }
            await refresh()
        }
        // Tasks change slowly; a look every 30 s costs one short python run.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func refresh() async {
        guard isAvailable else { return }
        if let data = await run(["task", "list", "--json"]) {
            let next = Self.decodeTasks(data)
            if next != tasks { tasks = next }
        }
        if let data = await run(["list", "--json"]), let list = try? JSONDecoder().decode([MemoryNote].self, from: data), list != notes {
            notes = list
        }
        if let data = await run(["privacy", "--json"]), let p = try? JSONCoding.decoder.decode(MemoryPrivacy.self, from: data), p != privacy {
            privacy = p
        }
    }

    /// Notes that match some words (active notes only), for showing what Nova knows.
    public func search(_ words: String) async -> [String] {
        guard isAvailable, let data = await run(["search"] + words.split(separator: " ").map(String.init) + ["--json"]),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { $0["text"] as? String }
    }

    /// The memory block for one spoken request: what the Claude Code prompt hook would add (at most three notes
    /// and one related one, under 800 characters), or "" when nothing is relevant enough or the store is absent.
    /// Nova's own Claude and Codex turns run without the user's hooks, so they get their memory here. Two seconds
    /// at most: a spoken turn must not wait on memory.
    public func recall(_ text: String) async -> String {
        guard isAvailable else { return "" }
        let r = await ProcessRunner.run(python, [script.path, "recall", text], timeout: 2, environment: environment)
        let block = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && block.hasPrefix("Personal memory") ? block : ""
    }

    // MARK: Your controls (every change goes through pm.py; nothing is deleted outright)

    /// Saves a note. Returns its id.
    @discardableResult
    public func remember(_ text: String, tag: String? = nil) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let out = await run(["add", clean] + (tag.map { ["--tag", $0] } ?? []))
        await refresh()
        return out.flatMap { Self.firstID(in: String(decoding: $0, as: UTF8.self)) }
    }

    /// Replaces a note's text; pm.py keeps the old one as superseded.
    public func correct(_ id: String, to text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        _ = await run(["correct", id, clean])
        await refresh()
    }

    /// Takes a note out of recall at once; Undo within 24 h. It is not deleted.
    public func forget(_ note: MemoryNote) async {
        guard await run(["forget", note.id]) != nil else { return }
        lastForgotten = note
        await refresh()
    }

    public func undoForget() async {
        guard let note = lastForgotten else { return }
        _ = await run(["restore", note.id])
        lastForgotten = nil
        await refresh()
    }

    /// Records that work on a task is under way.
    public func markRunning(_ task: MemoryTask) async {
        guard task.state != "running", task.state != "on_hold", task.state != "done" else { return }
        _ = await run(["task", "update", task.id, "--state", "running"])
        await refresh()
    }

    /// Adds a task for work Nova started, and returns its id. pm.py can set a task's session only
    /// when the task is created, so Nova adds it once the session id is known.
    @discardableResult
    public func addTask(title: String, project: String, session: String?) async -> String? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAvailable, !clean.isEmpty else { return nil }
        let out = await run(["task", "add", clean, "--project", project] + (session.map { ["--session", $0] } ?? []))
        await refresh()
        return out.flatMap { Self.taskID(in: String(decoding: $0, as: UTF8.self)) }
    }

    /// Moves a task Nova is tracking to a new state. `blocker` is cleared unless given, so a task that
    /// was waiting for approval does not keep saying so after it runs again. Never `done`: that needs
    /// your click and proof (see `complete`).
    public func track(_ id: String, state: String, blocker: String = "", evidence: String? = nil) async {
        guard isAvailable, state != "done" else { return }
        var args = ["task", "update", id, "--state", state, "--blocker", blocker]
        if let evidence, !evidence.isEmpty { args += ["--evidence", String(evidence.prefix(300))] }
        _ = await run(args)
        await refresh()
    }

    static func taskID(in text: String) -> String? {
        text.range(of: "t-[0-9a-f]{4,}", options: .regularExpression).map { String(text[$0]) }
    }

    /// Marks a task done with its evidence. Only ever called from your click.
    public func complete(_ task: MemoryTask, evidence: String) async {
        let proof = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !proof.isEmpty else { return } // pm.py would record it as needs checking; Nova never asks without proof
        _ = await run(["task", "done", task.id, "--evidence", proof])
        await refresh()
    }

    static func firstID(in text: String) -> String? {
        text.range(of: "[0-9]{8}-[0-9]{6}-[0-9a-f]{4}", options: .regularExpression).map { String(text[$0]) }
    }

    private func run(_ args: [String]) async -> Data? {
        let r = await ProcessRunner.run(python, [script.path] + args, timeout: 10, environment: environment)
        guard r.ok else {
            lastError = r.err.isEmpty ? "pm.py \(args.first ?? "") failed" : String(r.err.prefix(200))
            return nil
        }
        lastError = nil
        return Data(r.out.utf8)
    }

    public nonisolated static func decodeTasks(_ data: Data) -> [MemoryTask] {
        (try? JSONDecoder().decode([MemoryTask].self, from: data)) ?? []
    }
}
