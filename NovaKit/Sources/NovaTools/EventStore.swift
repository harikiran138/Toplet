import EventKit
import Foundation

/// Calendar and reminders through EventKit, Apple's supported API, under the host's own Calendars
/// and Reminders permission (asked once by macOS). One instance per host.
public final class EventStore: @unchecked Sendable {
    private let store = EKEventStore()

    public init() {}

    func access(_ type: EKEntityType) async -> Bool {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess, .authorized: return true
        case .writeOnly: return false // full access is needed to read, for events and reminders alike
        case .notDetermined:
            do {
                return type == .event ? try await store.requestFullAccessToEvents() : try await store.requestFullAccessToReminders()
            } catch { return false }
        default: return false
        }
    }

    func events(from: Date, to: Date) async -> [CalendarItem]? {
        guard await access(.event) else { return nil }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
            .map { CalendarItem(title: $0.title ?? "Untitled", start: $0.startDate, allDay: $0.isAllDay) }
    }

    func reminders() async -> [CalendarItem]? {
        guard await access(.reminder) else { return nil }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let found: [EKReminder] = await withCheckedContinuation { done in
            store.fetchReminders(matching: predicate) { done.resume(returning: $0 ?? []) }
        }
        let items = found.map { r in
            CalendarItem(title: r.title ?? "Untitled", start: r.dueDateComponents.flatMap { Calendar.current.date(from: $0) })
        }
        return items.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }

    func addReminder(title: String, due: Date?) async -> Bool? {
        guard await access(.reminder) else { return nil }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = store.defaultCalendarForNewReminders()
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
        }
        do { try store.save(r, commit: true); return true } catch { return false }
    }

    func addEvent(title: String, start: Date, end: Date) async -> Bool? {
        guard await access(.event) else { return nil }
        let e = EKEvent(eventStore: store)
        e.title = title
        e.startDate = start
        e.endDate = end
        e.calendar = store.defaultCalendarForNewEvents
        do { try store.save(e, span: .thisEvent, commit: true); return true } catch { return false }
    }
}
