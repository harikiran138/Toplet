import Foundation

/// Claude's plan limits as the signed-in `claude` tool reports them (`claude -p /usage`):
///
///     Current session: 42% used · resets Nov 14 at 12:50pm (Asia/Calcutta)
///     Current week (all models): 93% used · resets Nov 17 at 5:30am (Asia/Calcutta)
///     Current week (Fable): 0% used · resets Nov 17 at 5:30am (Asia/Calcutta)
///
/// This is the supported way to read the limits: Claude's own tool, with your own login, no token handling.
/// Pure (Foundation only) so `tests/test_claude_cli_usage.swift` can compile it on its own.
struct ClaudeCLIUsagePayload: Equatable {
    struct Window: Equatable {
        var usedPercent: Double
        var resetsAt: Date?
    }

    var session: Window?
    var week: Window?
    /// Weekly windows for one model family ("Fable", "Sonnet", "Opus"), in the order printed.
    var models: [(name: String, window: Window)] = []

    static func == (a: Self, b: Self) -> Bool {
        a.session == b.session && a.week == b.week
            && a.models.map(\.name) == b.models.map(\.name) && a.models.map(\.window) == b.models.map(\.window)
    }

    /// nil when the text has neither a session nor a weekly line (not signed in, an error, a format change).
    static func parse(_ text: String, now: Date = Date()) -> ClaudeCLIUsagePayload? {
        var out = ClaudeCLIUsagePayload()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("Current "), let colon = line.firstIndex(of: ":") else { continue }
            let label = String(line[line.index(line.startIndex, offsetBy: 8)..<colon]) // after "Current "
            let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let pct = rest.range(of: "% used") else { continue }
            guard let used = Double(rest[..<pct.lowerBound].trimmingCharacters(in: .whitespaces)) else { continue }
            var resets: Date?
            if let r = rest.range(of: "resets ") { resets = resetDate(String(rest[r.upperBound...]), now: now) }
            let window = Window(usedPercent: used, resetsAt: resets)
            if label == "session" {
                out.session = window
            } else if label.hasPrefix("week") {
                let scope = label.drop(while: { $0 != "(" }).dropFirst().prefix(while: { $0 != ")" })
                if scope.isEmpty || scope == "all models" { out.week = window } else { out.models.append((String(scope), window)) }
            }
        }
        return out.session == nil && out.week == nil ? nil : out
    }

    /// "Nov 14 at 12:50pm (Asia/Calcutta)", "Nov 14 at 1pm", or "12:50pm (Asia/Calcutta)" (today or tomorrow).
    static func resetDate(_ text: String, now: Date) -> Date? {
        var body = text.trimmingCharacters(in: .whitespaces)
        var zone = TimeZone.current
        if let open = body.lastIndex(of: "("), let close = body.lastIndex(of: ")"), open < close {
            let id = String(body[body.index(after: open)..<close])
            if let tz = TimeZone(identifier: id) { zone = tz }
            body = body[..<open].trimmingCharacters(in: .whitespaces)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        // Missing fields come from defaultDate: give it only the year (midnight, 1 Jan), never now's minutes,
        // or "9am" read at 10:05 would become 9:05.
        f.defaultDate = cal.date(from: DateComponents(year: cal.component(.year, from: now), month: 1, day: 1))
        for format in ["MMM d 'at' h:mma", "MMM d 'at' ha", "MMM d, yyyy 'at' h:mma", "MMM d, yyyy 'at' ha"] {
            f.dateFormat = format
            if var d = f.date(from: body) {
                // No year printed: a date well in the past means next year (a reset in early January seen in December).
                if !format.contains("yyyy"), d < now.addingTimeInterval(-86_400), let next = cal.date(byAdding: .year, value: 1, to: d) { d = next }
                return d
            }
        }
        for format in ["h:mma", "ha"] {
            f.dateFormat = format
            guard let t = f.date(from: body) else { continue }
            let parts = cal.dateComponents([.hour, .minute], from: t)
            guard var d = cal.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: now) else { continue }
            if d < now, let next = cal.date(byAdding: .day, value: 1, to: d) { d = next }
            return d
        }
        return nil
    }
}
