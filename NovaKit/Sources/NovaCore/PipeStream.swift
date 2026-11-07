import Foundation

/// What a child process's output pipe produces, in order: its bytes, then its exit.
public enum PipeEvent: Sendable, Equatable {
    case data(Data)
    case exited(Int32)
}

/// Reads a child's output to the end of the pipe, on one background thread, and delivers the
/// chunks and then the exit status in order.
///
/// `readabilityHandler` plus a `terminationHandler` that clears it can drop the last bytes the
/// child wrote (measured: 1 to 3 % of runs lose the final line). The final line of a managed
/// session is its `result`, which carries the permission requests, so this reads until EOF.
/// If a grandchild keeps the pipe open after the child exits, the exit is still reported after
/// `grace` seconds so a caller is never stuck.
public enum PipeStream {
    public static func events(of process: Process, pipe: Pipe, grace: TimeInterval = 1.0) -> AsyncStream<PipeEvent> {
        AsyncStream { continuation in
            let finished = Finished()
            let finish: @Sendable () -> Void = {
                guard finished.claim() else { return }
                continuation.yield(.exited(process.terminationStatus))
                continuation.finish()
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let handle = pipe.fileHandleForReading
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    continuation.yield(.data(chunk))
                }
                process.waitUntilExit()
                finish()
            }
            // Backstop for a pipe held open by a grandchild.
            let watcher = DispatchQueue.global(qos: .utility)
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                watcher.asyncAfter(deadline: .now() + grace) { finish() }
            }
        }
    }

    private final class Finished: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

/// Reconnect delays that grow while a connection keeps failing and reset only after one has
/// actually lasted. Resetting on any event let a daemon that sent one line and died be
/// retried every second forever.
public struct Backoff: Equatable, Sendable {
    public var delay: TimeInterval
    public let initial: TimeInterval
    public let maximum: TimeInterval
    public let healthyAfter: TimeInterval

    public init(initial: TimeInterval = 1, maximum: TimeInterval = 10, healthyAfter: TimeInterval = 10) {
        self.delay = initial
        self.initial = initial
        self.maximum = maximum
        self.healthyAfter = healthyAfter
    }

    /// The wait before the next attempt, after a connection that lasted `lived` seconds.
    public mutating func next(afterConnectionLasted lived: TimeInterval) -> TimeInterval {
        if lived >= healthyAfter { delay = initial }
        let wait = delay
        delay = min(maximum, delay * 2)
        return wait
    }
}
