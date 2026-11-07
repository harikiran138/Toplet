import Foundation

/// What to do with words parlard released while no session held voice focus (parlard drops them and says
/// nothing). Pure rules, so every branch is tested without a microphone.
///
/// Found on 1 Nov 2026 (NovaBench SPE-023): all 5 drops in the real parlard log came right after the
/// conversation came back (idle reload, or parlard restarting after the mic disconnected) and before any
/// session had focus again. Nova sees the words anyway (the final caption), so nothing has to be lost.
public enum DropRecovery {
    public enum Action: Equatable {
        /// Put focus back on this session and send the exact words once.
        case resend(to: String)
        /// Keep the words on screen with a Resend button: the person decides.
        case offer
        /// Nothing to do: delivered, already handled, or the state is unknown.
        case none
    }

    /// How long after focus was last seen the session that held it still counts as the one being talked to.
    public static let window: TimeInterval = 1800

    /// - Parameters:
    ///   - stateKnown: parlard answered `ctl state` after the release. Unknown never resends: the words may
    ///     have been delivered, and sending them again could run a command twice.
    ///   - focusedID: the session with focus now. Any focus means parlard delivered the words.
    ///   - attached: sessions attached to parlard now.
    ///   - lastFocused: the session that held focus most recently (in this Nova process).
    ///   - secondsSinceFocusSeen: how long ago that focus was last seen.
    ///   - alreadyHandled: this utterance was resent or offered before.
    ///   - autoResend: the person's setting (restore voice focus automatically).
    public static func decide(
        stateKnown: Bool, focusedID: String?, attached: [String], lastFocused: String?,
        secondsSinceFocusSeen: TimeInterval?, alreadyHandled: Bool, autoResend: Bool
    ) -> Action {
        guard stateKnown, focusedID == nil, !alreadyHandled else { return .none }
        guard autoResend, let target = lastFocused, attached.contains(target),
              let since = secondsSinceFocusSeen, since >= 0, since <= window else { return .offer }
        // Only the session the person was talking to a moment ago, never a guess among others: speech is
        // never redirected to an unrelated session.
        return .resend(to: target)
    }

    /// parlard's own log is the proof that the words were dropped: `heard uN with no session in focus, dropped: <text>`.
    /// The wake-gate build logs only a word count (`dropped (K words)`), which proves nothing about which words, so
    /// such lines never confirm: Nova then asks before resending, the safe side.
    /// Focus could vanish in the moment between delivery and Nova's state check; without this line in the log,
    /// an automatic resend could deliver the words twice, so the person is asked instead.
    public static func confirmedDropped(logTail: String, text: String) -> Bool {
        let want = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !want.isEmpty else { return false }
        let marker = " with no session in focus, dropped: "
        return logTail.split(separator: "\n").suffix(400).contains { line in
            guard line.hasPrefix("heard u") else { return false }
            guard let r = line.range(of: marker) else { return false }
            let dropped = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            // parlard may log a shorter final than the caption Nova saw (or the other way round): one must contain the other.
            return !dropped.isEmpty && (want.hasPrefix(dropped) || dropped.hasPrefix(want))
        }
    }

    public static let parlardLog = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/share/parlar/parlard.log")

    /// The last `bytes` of parlard's log, or "" when it can not be read.
    public static func logTail(_ url: URL = parlardLog, bytes: Int = 65_536) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > UInt64(bytes) ? end - UInt64(bytes) : 0)
        return String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
