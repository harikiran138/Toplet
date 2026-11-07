import Foundation

/// When a spoken request should open a session of its own instead of piling into the one that is
/// busy. Pure rules, so every condition is tested. Opening a session starts real work, so the rule
/// is strict: a clear request, not small talk or room noise, and never while another is running.
public enum NewWorkRule {
    /// A request with no "new task" wording needs this many words, so a stray phrase never counts.
    public static let minWords = 5
    /// At most one opened session per this many seconds, and `hourlyLimit` per hour.
    public static let cooldown: TimeInterval = 120
    public static let hourlyLimit = 3

    public enum Reason: String, Equatable, Sendable {
        case off, notARequest, tooShort, currentSessionFree, noFolder, alreadyRunning, tooSoon, hourlyLimit
    }

    public enum Decision: Equatable, Sendable {
        /// Open a new session. `title` is the task name; `request` is what the new session is asked.
        case open(title: String, request: String)
        case skip(Reason)
    }

    /// "New task: ...", "start a new session to ...", "also ...", "in a separate session": you said it is new.
    static let markers = [
        "(this is )?(a )?new (task|session|work|job)( is)?",
        "(start|open|begin|create|spin up) (a |another )?(new |separate )?(session|task)( to| for| and)?",
        "(another|one more|separate) (task|thing|job)",
        "also",
    ]

    /// The request with the "new task" wording taken off, and whether it was there.
    static func stripMarker(_ text: String) -> (rest: String, marked: Bool) {
        let clean = Intent.clean(text)
        for marker in markers {
            if let r = clean.range(of: "^(\(marker))\\b[:,]?\\s*", options: .regularExpression) {
                return (String(clean[r.upperBound...]), true)
            }
        }
        if let r = clean.range(of: "\\s+in (a|another) (new |separate )?session$", options: .regularExpression) {
            return (String(clean[..<r.lowerBound]), true)
        }
        return (clean, false)
    }

    public static func decide(
        text: String, enabled: Bool, focusedIsBusy: Bool, managedRunning: Bool, hasFolder: Bool,
        secondsSinceLast: TimeInterval?, opensThisHour: Int
    ) -> Decision {
        guard enabled else { return .skip(.off) }
        guard !managedRunning else { return .skip(.alreadyRunning) }
        guard hasFolder else { return .skip(.noFolder) }
        let (rest, marked) = stripMarker(text)
        let intent = Intent.of(rest)
        let words = rest.split(separator: " ").count
        if marked {
            let notWork: Set<Intent> = [.cancel, .statusQuestion, .acknowledgement, .greeting, .fragment]
            guard words >= 3, !notWork.contains(intent) else { return .skip(.notARequest) }
        } else {
            guard intent == .instruction else { return .skip(.notARequest) }
            guard words >= minWords else { return .skip(.tooShort) }
            guard focusedIsBusy else { return .skip(.currentSessionFree) }
        }
        if let last = secondsSinceLast, last < cooldown { return .skip(.tooSoon) }
        guard opensThisHour < hourlyLimit else { return .skip(.hourlyLimit) }
        let title = Intent.workTitle(of: rest)
        guard !title.isEmpty else { return .skip(.notARequest) }
        return .open(title: title, request: title)
    }
}
