import Foundation

/// Failures NovaBench can switch on to test Nova's reliability. Each one is simulated at Nova's own
/// boundary (Nova never touches audio or parlard itself):
///
/// - `droppedFrames`: every second event from `parlar ctl watch` is lost before Nova sees it.
/// - `emptyFinal`: final captions of your speech arrive with no words.
/// - `routerFailure`: `parlar ctl state` fails, so Nova cannot see which session has focus.
/// - `claudeDisconnect`: Claude's transcript stops reaching Nova (no deliveries, no replies).
/// - `submissionTimeout`: sending words to parlard (Resend, typed text) times out.
/// - `duplicateDelivery`: each delivery to Claude is reported twice.
/// - `queueOverflow`: each final caption is followed by a burst of 2,000 level events.
/// - `restart`: Nova exits (status 75) right after the first final caption, as in a crash.
public enum Fault: String, CaseIterable, Sendable {
    case droppedFrames = "dropped-frames"
    case emptyFinal = "empty-final"
    case routerFailure = "router-failure"
    case claudeDisconnect = "claude-disconnect"
    case submissionTimeout = "submission-timeout"
    case duplicateDelivery = "duplicate-delivery"
    case queueOverflow = "queue-overflow"
    case restart
}

/// The switch for `Fault`s. Faults exist only in a build made with `-DNOVA_FAULTS`
/// (`scripts/build-faults.sh`); the normal and installed builds compile none of this in, and
/// `on(_:)` is always false there. In a fault build they are chosen with the environment variable
/// `NOVA_FAULTS`, a comma-separated list such as `empty-final,router-failure`.
public enum Faults {
    #if NOVA_FAULTS
    public static let isCompiledIn = true
    nonisolated(unsafe) public static var active: Set<Fault> = parse(ProcessInfo.processInfo.environment["NOVA_FAULTS"])
    #else
    public static let isCompiledIn = false
    #endif

    @inline(__always)
    public static func on(_ fault: Fault) -> Bool {
        #if NOVA_FAULTS
        return active.contains(fault)
        #else
        return false
        #endif
    }

    /// Unknown names are ignored.
    public static func parse(_ list: String?) -> Set<Fault> {
        Set((list ?? "").split(separator: ",").compactMap { Fault(rawValue: $0.trimmingCharacters(in: .whitespaces)) })
    }

    #if NOVA_FAULTS
    nonisolated(unsafe) private static var dropToggle = false
    /// For `droppedFrames`: true for every second event.
    public static func dropThisEvent() -> Bool {
        dropToggle.toggle()
        return dropToggle
    }
    #endif
}
