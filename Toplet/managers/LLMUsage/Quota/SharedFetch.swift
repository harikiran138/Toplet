import Foundation

/// Shares one slow fetch between callers: concurrent callers wait for the same call, and a good result is reused
/// while it is younger than the caller's `maxAge`. A failed result (nil) is never kept, so the next caller tries
/// again. Foundation only, so tests/pure can run it.
actor SharedFetch<Value: Sendable> {
    private let fetch: @Sendable () async -> Value?
    private var inFlight: Task<Value?, Never>?
    private var last: Value?
    private var lastAt: Date?

    init(_ fetch: @escaping @Sendable () async -> Value?) {
        self.fetch = fetch
    }

    /// The kept result when it is fresh enough, else the running call's result, else a new call's result.
    func value(maxAge: TimeInterval, now: @Sendable () -> Date = { Date() }) async -> Value? {
        if let last, FetchReuse.canReuse(fetchedAt: lastAt, now: now(), maxAge: maxAge) { return last }
        if let inFlight { return await inFlight.value }
        let fetch = self.fetch
        let task = Task { await fetch() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        if let result {
            last = result
            lastAt = now()
        }
        return result
    }
}

enum FetchReuse {
    /// Whether a result fetched at `fetchedAt` may be reused at `now`. Never when there is none, when `maxAge` is
    /// zero or less (a forced refresh), or when the clock went backwards.
    static func canReuse(fetchedAt: Date?, now: Date, maxAge: TimeInterval) -> Bool {
        guard let fetchedAt, maxAge > 0 else { return false }
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age < maxAge
    }
}
