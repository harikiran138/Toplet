import Foundation
import NovaCore

/// The multi-repo diff from the nova mod, in the app: the git repos in the followed session's
/// folder, what changed in one of them, and the diff of one file.
///
/// Every git call is hardened the way the mod's are: no filesystem monitor, no hooks, no
/// external diff or textconv, and every filter driver defined by the repo itself (local or
/// worktree config, includes followed) blanked. If that filter lookup fails, the call is refused.
@MainActor
public final class GitChangesMonitor: ObservableObject {
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        case head = "Uncommitted"
        case staged = "Staged"
        case base = "Branch vs base"
        case opened = "Since opened"
        public var id: String { rawValue }
    }

    public struct Repo: Identifiable, Hashable, Sendable {
        public let path: String
        public var id: String { path }
        public var name: String { path.folderName }
    }

    public struct FileChange: Identifiable, Hashable, Sendable {
        public let path: String
        public let status: String
        public let from: String?
        public var id: String { path }
        /// One letter for the list: M, A, D, R, ? …
        public var letter: String { status == "??" ? "?" : String(status.trimmingCharacters(in: .whitespaces).prefix(1)) }
    }

    public struct DiffLine: Identifiable, Hashable, Sendable {
        public enum Kind: Sendable { case hunk, add, del, context }
        public let id: Int
        public let kind: Kind
        public let text: String
    }

    @Published public private(set) var root: String?
    @Published public private(set) var repos: [Repo] = []
    @Published public private(set) var repo: Repo?
    /// The repo's checkouts: its main folder first, then linked worktrees.
    @Published public private(set) var worktrees: [Worktree] = []
    /// The checkout being compared (a worktree's folder, or the repo's own).
    @Published public private(set) var checkout: String?

    public struct Worktree: Identifiable, Hashable, Sendable {
        public let path: String
        public let branch: String?
        public var id: String { path }
        public var label: String { "\(path.folderName) · \(branch ?? "detached")" }
    }

    /// "Since opened": the tree of each checkout as it was when Nova first showed it.
    private var baselines: [String: String] = [:]
    @Published public var mode: Mode = .head
    @Published public private(set) var files: [FileChange] = []
    @Published public private(set) var file: FileChange?
    @Published public private(set) var diff: [DiffLine] = []
    @Published public private(set) var note: String?
    @Published public private(set) var error: String?
    /// True while a scan runs. A first scan of a protected folder waits for the macOS permission prompt.
    @Published public private(set) var isScanning = false

    nonisolated public static let diffLineLimit = 1500
    static let git = URL(fileURLWithPath: "/usr/bin/git")

    private var filterCache: [String: [String]] = [:]
    /// Why the last scan found no repo, when git said why.
    private var discoverError: String?
    private var ticket = 0

    public init() {}

    /// Follow a folder (the session's working directory). Rescans when it changes.
    public func follow(_ folder: String?) {
        guard folder != root else { return }
        root = folder
        filterCache.removeAll()
        repos = []
        repo = nil
        files = []
        file = nil
        diff = []
        Task { await refresh() }
    }

    public func refresh() async {
        guard let root else { return }
        ticket += 1
        let mine = ticket
        isScanning = true
        defer { if mine == ticket { isScanning = false } }
        let found = await discover(root)
        guard mine == ticket else { return }
        repos = found
        if repo == nil || !found.contains(where: { $0 == repo }) { repo = found.first }
        await loadFiles(ticket: mine)
    }

    public func select(repo: Repo) async {
        self.repo = repo
        checkout = nil
        worktrees = []
        file = nil
        await reload()
    }

    public func select(worktree: Worktree) async {
        checkout = worktree.path
        file = nil
        await reload()
    }

    public func select(mode: Mode) async {
        self.mode = mode
        file = nil
        await reload()
    }

    public func select(file: FileChange) async {
        self.file = file
        await loadDiff()
    }

    private func reload() async {
        ticket += 1
        await loadFiles(ticket: ticket)
    }

    // MARK: Discovery

    /// The repo the folder is in, plus every child folder that is a repo of its own.
    func discover(_ folder: String) async -> [Repo] {
        var found: [Repo] = []
        discoverError = nil
        let top = await run(folder, ["rev-parse", "--show-toplevel"], hardened: false)
        if top.ok {
            found.append(Repo(path: top.out.trimmingCharacters(in: .whitespacesAndNewlines)))
        } else {
            discoverError = Self.explain(top.err, folder: folder)
            if let discoverError { NovaLog.claude.error("git in \(folder, privacy: .public): \(discoverError, privacy: .public)") }
        }
        // Off the main thread: listing a protected folder (Desktop, Documents) waits for the macOS
        // privacy prompt, and on the main thread that froze all of Nova until it was answered.
        let children = await Task.detached(priority: .utility) { Self.childRepos(of: folder) }.value
        for path in children where !found.contains(where: { $0.path == path }) { found.append(Repo(path: path)) }
        return found
    }

    /// Child folders that are git repos of their own. Runs off the main actor.
    nonisolated static func childRepos(of folder: String) -> [String] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted()
        return names.filter { !$0.hasPrefix(".") }.map { (folder as NSString).appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent(".git")) }
    }

    // MARK: Files

    private func loadFiles(ticket mine: Int) async {
        guard let repo else {
            files = []
            diff = []
            error = root == nil ? nil : discoverError ?? "No git repository in \(root?.folderName ?? "this folder")."
            return
        }
        error = nil
        if worktrees.isEmpty || worktrees.first?.path != repo.path { worktrees = await listWorktrees(repo.path) }
        let dir = checkout ?? repo.path
        let listing: (files: [FileChange], note: String?, error: String?)
        switch mode {
        case .head:
            let r = await run(dir, ["status", "--porcelain=v1", "-uall", "-z"])
            listing = r.ok ? (Self.parseStatus(r.out), nil, nil) : ([], nil, r.err)
        case .staged:
            let r = await run(dir, ["diff", "--cached", "--name-status", "-z", "-M"])
            listing = r.ok ? (Self.parseNameStatus(r.out), nil, nil) : ([], nil, r.err)
        case .opened:
            if let trees = await openedTrees(dir) {
                let r = await run(dir, ["diff", "--name-status", "-z", "-M", trees.base, trees.now])
                listing = r.ok ? (Self.parseNameStatus(r.out), "Every change since Nova first showed this checkout, by Claude or anyone", nil) : ([], nil, r.err)
            } else {
                listing = ([], nil, "Could not take a snapshot of this checkout.")
            }
        case .base:
            if let base = await findBase(dir) {
                let r = await run(dir, ["diff", "--name-status", "-z", "-M", base.sha, "HEAD"])
                listing = r.ok ? (Self.parseNameStatus(r.out), "Commits since \(base.ref) (\(base.sha.prefix(7)))", nil) : ([], nil, r.err)
            } else {
                listing = ([], nil, "No base branch found (origin/HEAD, origin/main, origin/master, main, master).")
            }
        }
        guard mine == ticket else { return }
        files = listing.files.sorted { $0.path < $1.path }
        note = listing.note
        error = listing.error
        if let keep = file, files.contains(keep) { await loadDiff() } else if let first = files.first { file = first; await loadDiff() } else { file = nil; diff = [] }
    }

    private func findBase(_ repo: String) async -> (ref: String, sha: String)? {
        let head = await run(repo, ["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"])
        var refs = [head.out.trimmingCharacters(in: .whitespacesAndNewlines)]
        refs += ["origin/main", "origin/master", "main", "master"]
        var seen = Set<String>()
        for ref in refs where !ref.isEmpty && seen.insert(ref).inserted {
            guard (await run(repo, ["rev-parse", "--verify", "--quiet", "\(ref)^{commit}"])).ok else { continue }
            let mb = await run(repo, ["merge-base", "HEAD", ref])
            if mb.ok { return (ref, mb.out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        return nil
    }

    // MARK: Diff

    private func loadDiff() async {
        guard let repo, let file else { diff = []; return }
        let dir = checkout ?? repo.path
        let diffArgs = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-M"]
        let paths = file.from.map { ["--", $0, file.path] } ?? ["--", file.path]
        let r: ProcessRunner.Result
        if file.status == "??" {
            // --no-index exits 1 when the files differ, which they always do here.
            r = await run(dir, diffArgs + ["--no-index", "--", "/dev/null", file.path])
        } else {
            switch mode {
            case .head: r = await run(dir, diffArgs + ["HEAD"] + paths)
            case .staged: r = await run(dir, diffArgs + ["--cached"] + paths)
            case .opened:
                guard let trees = await openedTrees(dir) else { diff = []; return }
                r = await run(dir, diffArgs + [trees.base, trees.now] + paths)
            case .base:
                guard let base = await findBase(dir) else { diff = []; return }
                r = await run(dir, diffArgs + [base.sha, "HEAD"] + paths)
            }
        }
        guard self.file == file else { return }
        diff = Self.parseDiff(r.out)
    }

    // MARK: Worktrees and snapshots

    private func listWorktrees(_ repo: String) async -> [Worktree] {
        let r = await run(repo, ["worktree", "list", "--porcelain"])
        let list = r.ok ? Self.parseWorktrees(r.out) : []
        return list.isEmpty ? [Worktree(path: repo, branch: nil)] : list
    }

    /// The checkout's baseline tree (taken now if it has none) and its tree as it is now.
    private func openedTrees(_ dir: String) async -> (base: String, now: String)? {
        guard let now = await writeTree(dir) else { return nil }
        if baselines[dir] == nil { baselines[dir] = now }
        return (baselines[dir]!, now)
    }

    /// Hashes the checkout's files into git through a private index file inside its git
    /// folder, so your staging area, branches and files are never touched. Untracked files
    /// that usually hold credentials are left out.
    private func writeTree(_ dir: String) async -> String? {
        let indexPath = await run(dir, ["rev-parse", "--path-format=absolute", "--git-path", "nova-index"])
        guard indexPath.ok else { return nil }
        let env = ["GIT_INDEX_FILE": indexPath.out.trimmingCharacters(in: .whitespacesAndNewlines)]
        _ = await run(dir, ["read-tree", "HEAD"], environment: env) // fails harmlessly with no commits
        guard (await run(dir, ["add", "-A", "--", "."] + Self.secretExcludes, environment: env, timeout: 120)).ok else { return nil }
        let tree = await run(dir, ["write-tree"], environment: env)
        return tree.ok ? tree.out.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Every git call starts with these. `--no-optional-locks` matters most: a plain `git status`
    /// takes `index.lock` to refresh the index, which can make the session's own `git add` or
    /// `commit` fail with "Unable to create index.lock".
    nonisolated static let basePrefix = ["--no-optional-locks", "--no-pager", "-c", "core.fsmonitor=false"]
    nonisolated static let hardenedPrefix = basePrefix + ["-c", "core.hooksPath=/dev/null"]

    /// Files that usually hold credentials are never hashed into the private index: hashing writes
    /// the contents into `.git/objects`, where they would outlive the file.
    nonisolated static let secretExcludes = [
        ".env", ".env.*", "*.pem", "*.key", "*.p12", "*.pfx", "*.keystore", "*.jks", "id_rsa*", "id_ed25519*", "id_ecdsa*",
        ".npmrc", ".pypirc", ".netrc", ".git-credentials", "credentials*", "secrets.*", "secret.*", "service-account*.json", "*serviceaccount*.json",
        ".aws/**", ".ssh/**", ".gnupg/**", "*.tfvars", "terraform.tfstate*", ".dockercfg", "kubeconfig*",
    ].map { ":(exclude,glob)**/\($0)" }

    /// `git worktree list --porcelain`: blocks of "worktree PATH", "branch refs/heads/NAME" or "detached".
    nonisolated static func parseWorktrees(_ out: String) -> [Worktree] {
        var result: [Worktree] = []
        var path: String?
        var branch: String?
        for line in out.components(separatedBy: "\n") + [""] {
            if line.hasPrefix("worktree ") {
                path = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("branch ") {
                branch = String(line.dropFirst("branch ".count)).replacingOccurrences(of: "refs/heads/", with: "")
            } else if line.isEmpty, let p = path {
                result.append(Worktree(path: p, branch: branch))
                path = nil
                branch = nil
            }
        }
        return result
    }

    // MARK: git

    private func run(_ cwd: String, _ args: [String], hardened: Bool = true, environment: [String: String] = [:], timeout: TimeInterval = 20) async -> ProcessRunner.Result {
        var prefix = Self.hardenedPrefix
        if hardened {
            guard let filters = await filterOverrides(cwd) else {
                return ProcessRunner.Result(ok: false, out: "", err: "Could not read this repo's git config, so Nova did not run git there.")
            }
            prefix += filters
        }
        let r = await ProcessRunner.run(Self.git, prefix + args, timeout: timeout, in: URL(fileURLWithPath: cwd), environment: environment)
        // `diff --no-index` reports a difference with exit 1.
        if !r.ok, r.status == 1, args.contains("--no-index") {
            return ProcessRunner.Result(ok: true, out: r.out, err: r.err, status: 1)
        }
        return r
    }

    /// `-c filter.<name>.<key>=` for each filter key from the repo's own config; nil if that lookup failed.
    private func filterOverrides(_ cwd: String) async -> [String]? {
        if let known = filterCache[cwd] { return known }
        let r = await ProcessRunner.run(
            Self.git,
            Self.basePrefix + ["config", "--includes", "--show-scope", "--null", "--name-only", "--get-regexp", "^filter\\."],
            timeout: 10, in: URL(fileURLWithPath: cwd)
        )
        guard r.status == 0 || r.status == 1 else { return nil } // 1: no filters configured
        let overrides = Self.filterOverrides(fromConfigOutput: r.out)
        filterCache[cwd] = overrides
        return overrides
    }

    // MARK: Parsers (pure, tested)

    /// Turns git's error into a sentence. "Operation not permitted" means macOS privacy protection
    /// (Desktop, Documents, Downloads…) has not let Nova into the folder; only the person can allow it.
    nonisolated static func explain(_ stderr: String, folder: String) -> String? {
        let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.localizedCaseInsensitiveContains("operation not permitted") {
            return "macOS has not allowed Nova into \(folder.folderName). Allow it in System Settings › Privacy & Security › Files and Folders › Nova, then press ⟳."
        }
        if text.localizedCaseInsensitiveContains("not a git repository") { return nil }
        return text.isEmpty ? nil : text
    }

    /// `git config --show-scope --null --name-only` prints "scope NUL key NUL" per entry.
    nonisolated static func filterOverrides(fromConfigOutput out: String) -> [String] {
        let parts = out.components(separatedBy: "\0")
        var keys: [String] = []
        var i = 0
        while i + 1 < parts.count {
            let scope = parts[i], key = parts[i + 1]
            if (scope == "local" || scope == "worktree"), key.hasPrefix("filter."),
               ["clean", "smudge", "process", "required"].contains(where: { key.hasSuffix(".\($0)") }), !keys.contains(key) {
                keys.append(key)
            }
            i += 2
        }
        return keys.flatMap { ["-c", $0.hasSuffix(".required") ? "\($0)=false" : "\($0)="] }
    }

    /// `git status --porcelain=v1 -z`: "XY path", a rename followed by its original path.
    nonisolated static func parseStatus(_ out: String) -> [FileChange] {
        var result: [FileChange] = []
        var parts = out.components(separatedBy: "\0").filter { !$0.isEmpty }[...]
        while let entry = parts.popFirst() {
            guard entry.count > 3 else { continue }
            let status = String(entry.prefix(2))
            let path = String(entry.dropFirst(3))
            let from = (status.contains("R") || status.contains("C")) ? parts.popFirst() : nil
            result.append(FileChange(path: path, status: status, from: from))
        }
        return result
    }

    /// `git diff --name-status -z`: "M NUL path", or "R100 NUL old NUL new".
    nonisolated static func parseNameStatus(_ out: String) -> [FileChange] {
        var result: [FileChange] = []
        var parts = out.components(separatedBy: "\0").filter { !$0.isEmpty }[...]
        while let status = parts.popFirst() {
            if status.hasPrefix("R") || status.hasPrefix("C") {
                guard let old = parts.popFirst(), let new = parts.popFirst() else { break }
                result.append(FileChange(path: new, status: String(status.prefix(1)), from: old))
            } else if let path = parts.popFirst() {
                result.append(FileChange(path: path, status: status, from: nil))
            }
        }
        return result
    }

    /// Unified diff text to rows, headers dropped, capped at `diffLineLimit`.
    nonisolated static func parseDiff(_ text: String) -> [DiffLine] {
        var rows: [DiffLine] = []
        var inHunk = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@@") { inHunk = true; rows.append(DiffLine(id: rows.count, kind: .hunk, text: String(line))); continue }
            guard inHunk else {
                if line.hasPrefix("Binary files") { rows.append(DiffLine(id: rows.count, kind: .hunk, text: "Binary file")) }
                continue
            }
            if line.hasPrefix("diff --git") { inHunk = false; continue }
            if line.hasPrefix("\\") { continue }
            let kind: DiffLine.Kind = line.hasPrefix("+") ? .add : line.hasPrefix("-") ? .del : .context
            rows.append(DiffLine(id: rows.count, kind: kind, text: String(line)))
            if rows.count >= diffLineLimit {
                rows.append(DiffLine(id: rows.count, kind: .hunk, text: "… diff cut at \(diffLineLimit) lines"))
                break
            }
        }
        return rows
    }
}
