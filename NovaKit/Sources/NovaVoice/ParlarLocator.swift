import Foundation

/// Finds parlar's native binary. An app opened from Finder does not get the shell's PATH, and the
/// `parlar` on PATH is a Node launcher (`#!/usr/bin/env node`) that fails without node, so Nova
/// calls the native binary that sits beside it (`npm/bin/native/parlar`).
public enum ParlarLocator {
    public static func locate(override: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let override, !override.isEmpty, let found = native(for: URL(fileURLWithPath: (override as NSString).expandingTildeInPath)) {
            return found
        }
        for dir in searchDirectories(environment: environment) {
            if let found = native(for: dir.appendingPathComponent("parlar")) { return found }
        }
        return nil
    }

    /// PATH first, then the places a GUI app would not see: nvm's Node versions (newest first),
    /// Homebrew, /usr/local, ~/.local and ~/.cargo.
    static func searchDirectories(environment: [String: String]) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        for v in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
            dirs.append(nvm.appendingPathComponent(v).appendingPathComponent("bin"))
        }
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
        dirs += [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".cargo/bin")]
        return dirs
    }

    /// The native binary for a `parlar` path: itself when it is not a script, else the
    /// `native/parlar` beside the launcher it points to.
    public static func native(for url: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        if isScript(resolved) {
            let candidate = resolved.deletingLastPathComponent().appendingPathComponent("native/parlar")
            return fm.isExecutableFile(atPath: candidate.path) ? candidate : nil
        }
        return fm.isExecutableFile(atPath: resolved.path) ? resolved : nil
    }

    static func isScript(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 2)) ?? Data()
        return head == Data("#!".utf8)
    }
}
