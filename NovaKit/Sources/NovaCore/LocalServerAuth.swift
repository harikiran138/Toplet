import Foundation
import Security

/// Helpers for the local model servers Nova starts (llama.cpp, whisper.cpp): a random secret per launch and a
/// port that was free a moment ago. Together they keep another local process from answering in a server's place.
public enum LocalServerAuth {
    /// 32 random bytes as hex.
    public static func newKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// A TCP port on 127.0.0.1 that the kernel reports free; nil if no socket could be bound.
    public static func freePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { return nil }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        guard named == 0 else { return nil }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    /// PIDs listening on TCP `port` (any address), from `lsof`. Empty when nothing listens or lsof is missing.
    public static func listenerPIDs(port: Int) -> Set<Int32> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-t", "-iTCP:\(port)", "-sTCP:LISTEN"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { Int32($0) })
    }

    /// Stops servers a crashed Nova left behind: processes of `binary` whose parent is gone (re-parented to
    /// launchd, PID 1) and whose command line names `marker` (Nova's own model folder). Fresh ports mean a new
    /// launch never reuses them, so without this every crash would strand another few GB of memory.
    /// Servers owned by a running app (parent alive) are never touched. Returns the PIDs stopped.
    @discardableResult
    public static func reapOrphans(binary: String, marker: String) -> [Int32] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid=,ppid=,command="]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let found = orphans(inPS: text, binary: binary, marker: marker)
        for pid in found { kill(pid, SIGTERM) }
        return found
    }

    /// The parsing half of `reapOrphans`, separate so it can be checked without real processes.
    static func orphans(inPS text: String, binary: String, marker: String) -> [Int32] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), parts[1] == "1" else { return nil }
            let command = String(parts[2])
            let exe = command.split(separator: " ").first.map(String.init) ?? ""
            guard exe == binary || exe.hasSuffix("/" + binary), command.contains(marker) else { return nil }
            return pid
        }
    }
}
