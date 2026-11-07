import Foundation
@testable import NovaCore

/// Regression tests for NovaBench SPE-023 (words dropped while no session had voice focus).
struct DropRecoveryTests {
    func go(known: Bool = true, focused: String? = nil, attached: [String] = ["a", "b"], last: String? = "a",
            since: TimeInterval? = 5, handled: Bool = false, auto: Bool = true) -> DropRecovery.Action {
        DropRecovery.decide(stateKnown: known, focusedID: focused, attached: attached, lastFocused: last,
                            secondsSinceFocusSeen: since, alreadyHandled: handled, autoResend: auto)
    }

    func droppedWordsGoBackToTheSessionThatJustHadFocus() {
        // The real cases: focus vanished on an idle reload or a parlard restart, the same session is still attached.
        check(go() == .resend(to: "a"))
        check(go(attached: ["a"], since: 0) == .resend(to: "a"))
        check(go(since: DropRecovery.window) == .resend(to: "a"))
    }

    func neverSentTwice() {
        // Delivered (some session has focus), already handled, or parlard did not answer: never send again.
        check(go(focused: "a") == .none)
        check(go(focused: "b") == .none)
        check(go(handled: true) == .none)
        check(go(known: false) == .none)
    }

    func neverRedirectedToAnUnrelatedSession() {
        // The remembered session is gone: do not pick another one, ask.
        check(go(attached: ["b", "c"]) == .offer)
        check(go(attached: ["b"]) == .offer) // even a single other session is not assumed to be the right one
        check(go(last: nil) == .offer) // Nova started after focus was lost
        check(go(since: DropRecovery.window + 1) == .offer) // too long ago to be the same conversation
        check(go(since: nil) == .offer)
        check(go(since: -3) == .offer) // clock went backwards: do not trust it
        check(go(auto: false) == .offer) // switched off: the person decides
    }

    func resendNeedsParlardsOwnDropLine() {
        // Lines copied from the real parlard log of 1 Nov 2026.
        let log = """
        turn score 0.99: A Noah Can you open chat?
        heard u2 with no session in focus, dropped: A Noah Can you open chat?
        heard u2: A Noah Can you open chat?
        heard u230 -> /Users/x/IgenU_LMS/app/frontend/src: Okay. But Oh
        heard u175 with no session in focus, dropped: Okay,
        """
        check(DropRecovery.confirmedDropped(logTail: log, text: "A Noah Can you open chat?"))
        check(DropRecovery.confirmedDropped(logTail: log, text: "Okay, uh")) // parlard logged a shorter final
        check(!DropRecovery.confirmedDropped(logTail: log, text: "Okay. But Oh")) // delivered, not dropped: never resend
        check(!DropRecovery.confirmedDropped(logTail: log, text: "Something never heard"))
        check(!DropRecovery.confirmedDropped(logTail: log, text: "   "))
        // the wake-gate parlard logs a word count only: that never confirms, so Nova asks before resending
        let quiet = "heard u7 with no session in focus, dropped (4 words)"
        check(!DropRecovery.confirmedDropped(logTail: quiet, text: "Can you open chat?"))
        check(!DropRecovery.confirmedDropped(logTail: "", text: "A Noah Can you open chat?")) // log unreadable: ask
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-drop-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("parlard.log")
        try? (String(repeating: "x\n", count: 50_000) + "heard u9 with no session in focus, dropped: tail line\n").write(to: url, atomically: true, encoding: .utf8)
        check(DropRecovery.confirmedDropped(logTail: DropRecovery.logTail(url, bytes: 4096), text: "tail line"))
        check(DropRecovery.logTail(dir.appendingPathComponent("missing.log")).isEmpty)
        try? FileManager.default.removeItem(at: dir)
    }

    func neverSilentlyDiscarded() {
        // With nothing attached the words still stay on screen.
        check(go(attached: []) == .offer)
        check(go(attached: [], last: nil, since: nil) == .offer)
    }
}
