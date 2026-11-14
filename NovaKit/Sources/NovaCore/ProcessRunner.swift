import Foundation

/// Runs a short-lived process with a timeout, off the main thread.
public enum ProcessRunner {
    public struct Result: Sendable {
        public var ok: Bool
        public var out: String
        public var err: String
        public var status: Int32 = 0

        public init(ok: Bool, out: String, err: String, status: Int32 = 0) {
            self.ok = ok
            self.out = out
            self.err = err
            self.status = status
        }
    }

    public static func run(_ executable: URL, _ args: [String], timeout: TimeInterval, in directory: URL? = nil, environment: [String: String] = [:]) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = args
                if let directory { process.currentDirectoryURL = directory }
                if !environment.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                // Set before run so a fast exit is never missed.
                let done = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in done.signal() }
                do { try process.run() } catch {
                    continuation.resume(returning: Result(ok: false, out: "", err: error.localizedDescription))
                    return
                }
                // Drain both pipes while the process runs, so a large output cannot fill a pipe and stall it.
                var outData = Data(), errData = Data()
                let reads = DispatchGroup()
                reads.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); reads.leave() }
                reads.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); reads.leave() }
                if done.wait(timeout: .now() + timeout) == .timedOut {
                    process.terminate()
                    // A process that ignores the polite signal is not left running behind a "timed out".
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                    continuation.resume(returning: Result(ok: false, out: "", err: "timed out"))
                    return
                }
                reads.wait()
                let o = String(decoding: outData, as: UTF8.self)
                let e = String(decoding: errData, as: UTF8.self)
                continuation.resume(returning: Result(ok: process.terminationStatus == 0, out: o, err: e.trimmingCharacters(in: .whitespacesAndNewlines), status: process.terminationStatus))
            }
        }
    }
}
