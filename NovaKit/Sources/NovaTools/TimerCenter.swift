import Foundation

/// Countdowns, one instance per host (no global state). When one ends, `onFire` gets its label;
/// the host says it out loud. At most 20 at once, each up to a day.
public final class TimerCenter: @unchecked Sendable {
    private struct Entry {
        var label: String
        var ends: Date
        var task: Task<Void, Never>
    }

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    /// Set by the host; called off the main thread when a countdown ends.
    public var onFire: (@Sendable (String) -> Void)?
    var now: @Sendable () -> Date = { Date() }

    public init(onFire: (@Sendable (String) -> Void)? = nil) {
        self.onFire = onFire
    }

    public func start(seconds: Int, label: String) -> Bool {
        guard seconds > 0, seconds <= 24 * 3600 else { return false }
        let id = UUID()
        lock.lock()
        defer { lock.unlock() }
        guard entries.count < 20 else { return false }
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.fire(id)
        }
        entries[id] = Entry(label: label, ends: now().addingTimeInterval(TimeInterval(seconds)), task: task)
        return true
    }

    func fire(_ id: UUID) {
        lock.lock()
        let entry = entries.removeValue(forKey: id)
        let callback = onFire
        lock.unlock()
        if let entry { callback?(entry.label) }
    }

    public func cancelAll() -> Int {
        lock.lock()
        let all = entries
        entries.removeAll()
        lock.unlock()
        all.values.forEach { $0.task.cancel() }
        return all.count
    }

    public func running() -> [(label: String, secondsLeft: Int)] {
        lock.lock()
        defer { lock.unlock() }
        let t = now()
        return entries.values.sorted { $0.ends < $1.ends }.map { ($0.label, max(0, Int($0.ends.timeIntervalSince(t).rounded()))) }
    }
}
