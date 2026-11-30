import Foundation

/// Nova's one-at-a-time lock: an exclusive `flock` on `~/Library/Application Support/Nova/nova.lock`, the same
/// file Nova.app locks. The system releases it if the process exits or crashes, so it never goes stale.
public final class NovaLock {
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/nova.lock")
    }

    private let url: URL
    private var descriptor: Int32 = -1

    public init(url: URL) { self.url = url }

    deinit { release() }

    public var isHeld: Bool { descriptor >= 0 }

    /// True when this lock now holds the file. Unlike Nova.app, a lock file that cannot be opened counts as
    /// taken: inside another app, not starting Nova is the safe side.
    public func acquire() -> Bool {
        if descriptor >= 0 { return true }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
        descriptor = fd
        return true
    }

    public func release() {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }
}
