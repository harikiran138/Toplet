import Foundation
import NovaCore

/// A calendar event or reminder as the tools see it.
public struct CalendarItem: Equatable, Sendable {
    public var title: String
    public var start: Date?
    public var allDay: Bool

    public init(title: String, start: Date?, allDay: Bool = false) {
        self.title = title
        self.start = start
        self.allDay = allDay
    }
}

/// When something is, read from the user's own words (NSDataDetector: "tomorrow at 9am", "6pm",
/// "on Friday at 3"), never from the model, which invents dates. Nil when no time was said.
public enum SpokenDate {
    public static func find(in text: String, now: Date) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let match = detector.matches(in: text, options: [], range: range).first
        // a bare "at nine" wins over the detector's "tomorrow" (which it reads as a date with no hour)
        guard var date = bareHour(in: text, now: now) ?? match?.date else { return nil }
        // "at 6" said in the evening means the next 6, not one that just passed
        if date < now, date > now.addingTimeInterval(-12 * 3600), !text.lowercased().contains("yesterday") {
            date = date.addingTimeInterval(12 * 3600) > now ? date.addingTimeInterval(12 * 3600) : date.addingTimeInterval(86_400)
        }
        return date
    }

    static let hourWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                            "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]

    /// "at 6", "at six", "at 6:30" with no am/pm, which NSDataDetector skips: the next time the
    /// clock shows it. Keeps "tomorrow" if it was said.
    static func bareHour(in text: String, now: Date) -> Date? {
        let t = text.lowercased()
        guard let re = try? NSRegularExpression(pattern: #"\bat (\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?::(\d{2}))?\b(?!\s*(?:am|pm|a\.m|p\.m|o'clock in the))"#),
              let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let hr = Range(m.range(at: 1), in: t) else { return nil }
        let word = String(t[hr])
        guard let hour = Int(word) ?? hourWords[word], (1...23).contains(hour) else { return nil }
        let minute = Range(m.range(at: 2), in: t).flatMap { Int(t[$0]) } ?? 0
        guard minute < 60 else { return nil }
        let cal = Calendar.current
        var day = cal.startOfDay(for: now)
        if t.contains("tomorrow") { day = cal.date(byAdding: .day, value: 1, to: day) ?? day }
        let candidates = (hour > 12 ? [hour] : [hour % 12, hour % 12 + 12]).compactMap {
            cal.date(bySettingHour: $0, minute: minute, second: 0, of: day)
        }
        if let soonest = candidates.first(where: { $0 > now }) { return soonest }
        return candidates.first.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
    }

    /// "Monday 10 Nov at 3:00 PM"; "today at 6:00 PM".
    public static func spoken(_ date: Date, now: Date, allDay: Bool = false) -> String {
        let cal = Calendar.current
        let day: String
        if cal.isDate(date, inSameDayAs: now) { day = "today" }
        else if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: t) { day = "tomorrow" }
        else { day = format("EEEE d MMM", date) }
        return allDay ? day : "\(day) at \(format("h:mm a", date))"
    }

    static func format(_ pattern: String, _ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: date)
    }
}

struct CalendarDay: NovaTool {
    let name: String
    let summary: String
    let tier = VoicePermission.Tier.safe
    /// 0 today, 1 tomorrow.
    let offset: Int

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let now = ClockNow.now()
        let cal = Calendar.current
        guard let dayStart = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)),
              let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return .failed("I couldn't work out the day.") }
        guard let items = await mac.events(from: offset == 0 ? now : dayStart, to: dayEnd) else {
            return .failed("I don't have access to your calendar. Allow it in System Settings, Privacy, Calendars.")
        }
        let label = offset == 0 ? "today" : "tomorrow"
        guard !items.isEmpty else { return .done(offset == 0 ? "Nothing else on your calendar today." : "Nothing on your calendar tomorrow.") }
        let lines = items.prefix(5).map { e in e.allDay || e.start == nil ? e.title : "\(SpokenDate.format("h:mm a", e.start!)) \(e.title)" }
        let more = items.count > 5 ? ", and \(items.count - 5) more" : ""
        return .done("\(label.capitalized): \(lines.joined(separator: "; "))\(more).")
    }
}

struct NextEvent: NovaTool {
    let name = "calendar.next"
    let summary = "Say your next meeting"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let now = ClockNow.now()
        guard let items = await mac.events(from: now, to: now.addingTimeInterval(7 * 86_400)) else {
            return .failed("I don't have access to your calendar. Allow it in System Settings, Privacy, Calendars.")
        }
        guard let next = items.first(where: { !$0.allDay && $0.start != nil }) else { return .done("Nothing on your calendar this week.") }
        return .done("Next: \(next.title), \(SpokenDate.spoken(next.start!, now: now)).")
    }
}

struct ListReminders: NovaTool {
    let name = "reminders.list"
    let summary = "Say your open reminders"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let items = await mac.reminders() else {
            return .failed("I don't have access to your reminders. Allow it in System Settings, Privacy, Reminders.")
        }
        guard !items.isEmpty else { return .done("You have no open reminders.") }
        let now = ClockNow.now()
        let lines = items.prefix(5).map { r in r.start.map { "\(r.title), \(SpokenDate.spoken($0, now: now))" } ?? r.title }
        let more = items.count > 5 ? ", and \(items.count - 5) more" : ""
        return .done("Reminders: \(lines.joined(separator: "; "))\(more).")
    }
}

struct AddReminder: NovaTool {
    let name = "reminder.create"
    let summary = "Add a reminder (title; the time comes from what you said)"
    /// It only adds to your own list, and says exactly what it added.
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let title = (args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 200 else { return .failed("What should I remind you about?") }
        let now = ClockNow.now()
        let due = args["due"].flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
            ?? SpokenDate.find(in: args["spoken"] ?? "", now: now)
        guard let added = await mac.addReminder(title: title, due: due) else {
            return .failed("I don't have access to your reminders. Allow it in System Settings, Privacy, Reminders.")
        }
        guard added else { return .failed("I couldn't add that reminder.") }
        return .done(due.map { "Reminder set: \(title), \(SpokenDate.spoken($0, now: now))." } ?? "Reminder added: \(title).")
    }
}

struct AddEvent: NovaTool {
    let name = "calendar.add"
    let summary = "Add an event to your calendar (title; the time comes from what you said)"
    /// It lands on calendars others may see, so it's read back for a yes first.
    let tier = VoicePermission.Tier.sensitive

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let title = (args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 200 else { return .failed("What's the event called?") }
        let now = ClockNow.now()
        guard let start = args["start"].flatMap({ Double($0) }).map({ Date(timeIntervalSince1970: $0) })
            ?? SpokenDate.find(in: args["spoken"] ?? "", now: now) else { return .failed("When is it?") }
        guard let added = await mac.addEvent(title: title, start: start, end: start.addingTimeInterval(3600)) else {
            return .failed("I don't have access to your calendar. Allow it in System Settings, Privacy, Calendars.")
        }
        return added ? .done("Added \(title), \(SpokenDate.spoken(start, now: now)).") : .failed("I couldn't add that event.")
    }
}
