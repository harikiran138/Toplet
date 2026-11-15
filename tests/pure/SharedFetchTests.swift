// Tests for managers/LLMUsage/Quota/SharedFetch.swift (run by tests/pure/run.sh): the reuse window and the
// shared in-flight call behind ClaudeCLIUsage.fetchLimits.
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String, _ line: Int = #line) { if !ok { failures += 1; print("FAIL line \(line): \(what)") } }

let t0 = Date(timeIntervalSince1970: 1_000_000)
// The age rule.
check(!FetchReuse.canReuse(fetchedAt: nil, now: t0, maxAge: 20), "nothing fetched yet")
check(FetchReuse.canReuse(fetchedAt: t0, now: t0, maxAge: 20), "just fetched")
check(FetchReuse.canReuse(fetchedAt: t0, now: t0.addingTimeInterval(19.9), maxAge: 20), "inside the window")
check(!FetchReuse.canReuse(fetchedAt: t0, now: t0.addingTimeInterval(20), maxAge: 20), "at the window edge")
check(!FetchReuse.canReuse(fetchedAt: t0, now: t0.addingTimeInterval(60), maxAge: 20), "old")
check(!FetchReuse.canReuse(fetchedAt: t0, now: t0, maxAge: 0), "maxAge 0 forces a fetch")
check(!FetchReuse.canReuse(fetchedAt: t0, now: t0, maxAge: -1), "negative maxAge forces a fetch")
check(!FetchReuse.canReuse(fetchedAt: t0, now: t0.addingTimeInterval(-5), maxAge: 20), "clock went backwards")

// The shared call.
actor Counter { var n = 0; var fail = false; func next() -> Int? { n += 1; return fail ? nil : n }; func setFail(_ f: Bool) { fail = f } }
final class Clock: @unchecked Sendable { var now = t0 }
let counter = Counter()
let clock = Clock()
let shared = SharedFetch<Int> {
    try? await Task.sleep(nanoseconds: 100_000_000) // slow, like `claude -p /usage`
    return await counter.next()
}
let now: @Sendable () -> Date = { clock.now }
// Five callers at once share one call.
let together = await withTaskGroup(of: Int?.self) { g -> [Int?] in
    for _ in 0..<5 { g.addTask { await shared.value(maxAge: 20, now: now) } }
    var out: [Int?] = []; for await v in g { out.append(v) }; return out
}
check(together == [1, 1, 1, 1, 1], "concurrent callers share one call, got \(together)")
check(await counter.n == 1, "one call for five callers")
clock.now = t0.addingTimeInterval(10)
check(await shared.value(maxAge: 20, now: now) == 1, "reused inside the window")
check(await counter.n == 1, "no new call inside the window")
check(await shared.value(maxAge: 0, now: now) == 2, "maxAge 0 runs afresh")
clock.now = t0.addingTimeInterval(40)
await counter.setFail(true)
check(await shared.value(maxAge: 20, now: now) == nil, "failure is returned")
check(await shared.value(maxAge: 20, now: now) == nil, "failure is not kept: tried again")
check(await counter.n == 4, "a failed result is never reused, calls \(await counter.n)")
await counter.setFail(false)
check(await shared.value(maxAge: 20, now: now) == 5, "recovers after a failure")

if failures > 0 { print("\(failures) failure(s)"); exit(1) }
print("17 checks")
