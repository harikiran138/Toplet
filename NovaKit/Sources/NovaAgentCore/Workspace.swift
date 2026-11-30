import Foundation
import NovaCore

/// Where a job works. A folder in a git repository is never edited in place: the job gets its own worktree on
/// branch `nova/<id>`. A folder that is not a repository (or has no commits yet) is read-only.
public struct PreparedWorkspace: Sendable, Equatable {
    /// The worktree, or the original folder when read-only.
    public var folder: URL
    public var readOnly: Bool
    public var dirtyNote: String?
    public var allowlist: [String]
    /// The repository's top-level CLAUDE.md, first 4,000 characters.
    public var projectNotes: String?

    public init(folder: URL, readOnly: Bool, dirtyNote: String?, allowlist: [String], projectNotes: String?) {
        self.folder = folder
        self.readOnly = readOnly
        self.dirtyNote = dirtyNote
        self.allowlist = allowlist
        self.projectNotes = projectNotes
    }
}

public enum WorkspaceError: Error, Equatable, Sendable {
    case pathInUse(String)
    case gitFailed(String)
}

public protocol Workspace: Sendable {
    func prepare(jobID: String, folder: URL, paths: AgentPaths) async throws -> PreparedWorkspace
    /// What changed in a prepared folder since its branch was cut, in one line; nil when git cannot say.
    func diffStat(folder: URL) async -> String?
}

public struct GitWorkspace: Workspace {
    // Copied from NovaActivityMonitor/GitChanges.swift (basePrefix, hardenedPrefix): this module does not depend on it.
    // --no-optional-locks keeps `git status` from taking index.lock under the owner's own git commands.
    private static let basePrefix = ["--no-optional-locks", "--no-pager", "-c", "core.fsmonitor=false"]
    private static let hardenedPrefix = basePrefix + ["-c", "core.hooksPath=/dev/null"]
    private static let git = URL(fileURLWithPath: "/usr/bin/git")
    private static let timeout: TimeInterval = 60

    public init() {}

    public func prepare(jobID: String, folder: URL, paths: AgentPaths) async throws -> PreparedWorkspace {
        let canonical = folder.resolvingSymlinksInPath()
        let top = await Self.git(["-C", canonical.path, "rev-parse", "--show-toplevel"])
        guard top.ok else { return Self.readOnly(folder, note: nil) }
        let topLevel = URL(fileURLWithPath: top.out.trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath()

        // An unborn HEAD has nothing to branch from.
        guard (await Self.git(["-C", topLevel.path, "rev-parse", "--verify", "-q", "HEAD"])).ok else {
            return Self.readOnly(folder, note: "This folder's git repository has no commits yet, so Nova can only read it.")
        }

        let branch = "nova/\(jobID)"
        let worktree = paths.worktree(jobID)
        if FileManager.default.fileExists(atPath: worktree.path) {
            try await Self.checkResumable(worktree, branch: branch)
        } else {
            try FileManager.default.createDirectory(at: paths.job(jobID), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let added = await Self.git(["-C", topLevel.path, "worktree", "add", "-b", branch, worktree.path, "HEAD"], hardened: true)
            guard added.ok else { throw WorkspaceError.gitFailed(added.err) }
        }

        // The subfolder the owner named, inside the worktree.
        let relative = Self.relativePath(of: canonical, in: topLevel)
        let workFolder = relative.isEmpty ? worktree : worktree.appendingPathComponent(relative, isDirectory: true)

        let status = await Self.git(["-C", topLevel.path, "status", "--porcelain"])
        return PreparedWorkspace(
            folder: workFolder,
            readOnly: false,
            dirtyNote: status.ok ? Self.dirtyNote(porcelain: status.out) : nil,
            allowlist: Self.allowlist(for: workFolder, readOnly: false),
            projectNotes: Self.notes(in: worktree))
    }

    /// `git diff --stat HEAD`'s summary line plus the number of new (untracked) files, e.g.
    /// "1 file changed, 1 insertion(+); 2 new files". Workers do not commit, so HEAD is still the branch's base.
    public func diffStat(folder: URL) async -> String? {
        let diff = await Self.git(["-C", folder.path, "diff", "--no-ext-diff", "--no-textconv", "--stat", "HEAD"], hardened: true)
        let status = await Self.git(["-C", folder.path, "status", "--porcelain", "--untracked-files=all"], hardened: true)
        guard diff.ok, status.ok else { return nil }
        let summary = diff.out.split(separator: "\n").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let untracked = status.out.split(separator: "\n").filter { $0.hasPrefix("??") }.count
        var parts: [String] = []
        if !summary.isEmpty { parts.append(summary) }
        if untracked > 0 { parts.append(untracked == 1 ? "1 new file" : "\(untracked) new files") }
        return parts.isEmpty ? "No changes." : parts.joined(separator: "; ")
    }

    /// Tools Nova's workers may use without asking. Reading and an exact `git status` always. A writable job also gets
    /// Edit and Write confined to `folder`, plus build and test commands for the project types found there. A
    /// read-only job gets nothing that runs project code or writes. (No `rg`, `git diff`, `git log` or `ls` prefixes:
    /// `rg --pre` runs programs and `git diff --output` writes anywhere; Grep and Glob cover them.)
    public static func allowlist(for folder: URL, readOnly: Bool) -> [String] {
        var rules = ["Read", "Grep", "Glob", "Bash(git status)"]
        guard !readOnly else { return rules }
        let root = folder.resolvingSymlinksInPath().path
        rules += ["Edit(/\(root)/**)", "Write(/\(root)/**)"] // the leading double slash is Claude Code's absolute-path form
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: folder.appendingPathComponent(name).path) }
        if has("Package.swift") { rules += ["Bash(swift build:*)", "Bash(swift test:*)", "Bash(swift run:*)"] }
        if hasNpmTestScript(folder) { rules += ["Bash(npm test:*)", "Bash(npm run test:*)"] }
        if has("pyproject.toml") || has("pytest.ini") { rules += ["Bash(pytest:*)", "Bash(python -m pytest:*)"] }
        return rules
    }

    // MARK: - Helpers

    private static func readOnly(_ folder: URL, note: String?) -> PreparedWorkspace {
        PreparedWorkspace(folder: folder, readOnly: true, dirtyNote: note,
                          allowlist: allowlist(for: folder, readOnly: true), projectNotes: nil)
    }

    private static func git(_ args: [String], hardened: Bool = false) async -> ProcessRunner.Result {
        await ProcessRunner.run(git, (hardened ? hardenedPrefix : basePrefix) + args, timeout: timeout)
    }

    /// A resumed job finds its worktree already there. Only a worktree on this job's branch is reused.
    private static func checkResumable(_ worktree: URL, branch: String) async throws {
        let top = await git(["-C", worktree.path, "rev-parse", "--show-toplevel"])
        let current = await git(["-C", worktree.path, "branch", "--show-current"])
        guard top.ok, current.ok,
              URL(fileURLWithPath: top.out.trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath().path
                == worktree.resolvingSymlinksInPath().path,
              current.out.trimmingCharacters(in: .whitespacesAndNewlines) == branch
        else { throw WorkspaceError.pathInUse(worktree.path) }
    }

    private static func relativePath(of folder: URL, in top: URL) -> String {
        let f = folder.pathComponents, t = top.pathComponents
        guard f.count > t.count, Array(f.prefix(t.count)) == t else { return "" }
        return f.dropFirst(t.count).joined(separator: "/")
    }

    static func dirtyNote(porcelain: String) -> String? {
        let paths = porcelain.split(separator: "\n").map { String($0.dropFirst(3)) }.filter { !$0.isEmpty }
        guard !paths.isEmpty else { return nil }
        var list = paths.prefix(5).joined(separator: ", ")
        if paths.count > 5 { list += " and \(paths.count - 5) more" }
        return "Your uncommitted changes are not in Nova's copy: \(list)."
    }

    /// CLAUDE.md only if it is a regular file (not a symlink) that resolves inside the repository; at most 4,000 bytes read.
    private static func notes(in top: URL) -> String? {
        let file = top.appendingPathComponent("CLAUDE.md")
        guard (try? FileManager.default.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType == .typeRegular else { return nil }
        let inside = top.resolvingSymlinksInPath().path + "/"
        guard file.resolvingSymlinksInPath().path.hasPrefix(inside),
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard var data = try? handle.read(upToCount: 4_000), !data.isEmpty else { return nil }
        // A cut in the middle of a multi-byte character is dropped.
        while !data.isEmpty, String(data: data, encoding: .utf8) == nil { data.removeLast() }
        let text = String(decoding: data, as: UTF8.self)
        return text.isEmpty ? nil : text
    }

    private static func hasNpmTestScript(_ folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: Any] else { return false }
        return scripts["test"] != nil
    }
}
