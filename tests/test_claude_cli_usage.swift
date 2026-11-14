import Foundation

// Standalone checks for ClaudeCLIUsagePayload (the text of `claude -p /usage`). Run by local/tests/run.sh.
@main
enum ClaudeCLIUsageTests {
    static func main() {
        let tz = TimeZone(identifier: "Asia/Calcutta")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        }
        let now = at(2026, 11, 14, 10, 5)

        // The real output, recorded 2026-11-14 (the advice lines after it must be ignored).
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 42% used · resets Nov 14 at 12:50pm (Asia/Calcutta)
        Current week (all models): 93% used · resets Nov 17 at 5:30am (Asia/Calcutta)
        Current week (Fable): 0% used · resets Nov 17 at 5:30am (Asia/Calcutta)

        What's contributing to your usage?
          90%  Start fresh when you switch tasks · run /clear
        """
        guard let p = ClaudeCLIUsagePayload.parse(text, now: now) else { fail("real output did not parse") }
        expect(p.session?.usedPercent == 42, "session percent")
        expect(p.session?.resetsAt == at(2026, 11, 14, 12, 50), "session reset time")
        expect(p.week?.usedPercent == 93, "weekly percent")
        expect(p.week?.resetsAt == at(2026, 11, 17, 5, 30), "weekly reset time")
        expect(p.models.map(\.name) == ["Fable"] && p.models.first?.window.usedPercent == 0, "per-model weekly row")

        // Decimals, a time-only reset (later today, or tomorrow once passed), and hour-only times.
        let q = ClaudeCLIUsagePayload.parse("Current session: 7.5% used · resets 9am (Asia/Calcutta)", now: now)
        expect(q?.session?.usedPercent == 7.5, "decimal percent")
        expect(q?.session?.resetsAt == at(2026, 11, 15, 9, 0), "time-only reset already passed today -> tomorrow")
        let r = ClaudeCLIUsagePayload.parse("Current session: 1% used · resets 11:15pm (Asia/Calcutta)", now: now)
        expect(r?.session?.resetsAt == at(2026, 11, 14, 23, 15), "time-only reset later today")

        // A December reading of a January reset rolls into next year.
        let dec = at(2026, 12, 30, 12, 0)
        let j = ClaudeCLIUsagePayload.parse("Current week (all models): 10% used · resets Jan 2 at 5:30am (Asia/Calcutta)", now: dec)
        expect(j?.week?.resetsAt == at(2027, 1, 2, 5, 30), "year rollover")

        // No reset printed, and not signed in / unknown text.
        expect(ClaudeCLIUsagePayload.parse("Current week (all models): 3% used", now: now)?.week?.resetsAt == nil, "no reset time")
        expect(ClaudeCLIUsagePayload.parse("Not logged in · Please run /login", now: now) == nil, "not signed in -> nil")
        expect(ClaudeCLIUsagePayload.parse("", now: now) == nil, "empty -> nil")
        print("ClaudeCLIUsage tests passed")
    }

    static func expect(_ ok: Bool, _ name: String) { if !ok { fail(name) } }
    static func fail(_ name: String) -> Never { print("FAIL: \(name)"); exit(1) }
}
