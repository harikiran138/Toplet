import Foundation

/// When the details panel closes or opens by itself. Pure rules, so they can be checked without a window.
public enum PanelRules {
    /// Seconds of quiet (no pointer, no tool running, no conversation) before the panel folds away.
    public static let idleLimit: TimeInterval = 90
    /// After the person closes the panel themselves, it will not pop open again for this long.
    public static let respectUserFor: TimeInterval = 120

    public static func shouldCollapse(isExpanded: Bool, secondsIdle: TimeInterval, isHovering: Bool, isBusy: Bool) -> Bool {
        isExpanded && !isHovering && !isBusy && secondsIdle >= idleLimit
    }

    /// A newly failed tool is worth a look, unless the person has just closed the panel on purpose.
    public static func shouldExpand(isExpanded: Bool, newFailures: Int, secondsSinceUserClosed: TimeInterval?) -> Bool {
        guard !isExpanded, newFailures > 0 else { return false }
        if let closed = secondsSinceUserClosed, closed < respectUserFor { return false }
        return true
    }
}

/// When Nova may hand voice focus back to a session. Speech heard with no session in focus is dropped by
/// parlard, so a live conversation with nobody focused is a fault worth repairing, carefully.
public enum FocusRules {
    public static let cooldown: TimeInterval = 20

    /// The session to focus, or nil. Never steals focus: only acts while a conversation is on and nothing is
    /// focused, and picks the one remembered from before, or the only one attached.
    public static func sessionToFocus(
        ids: [String], focusedID: String?, remembered: String?, isLive: Bool, secondsSinceAttempt: TimeInterval?
    ) -> String? {
        guard isLive, focusedID == nil, !ids.isEmpty else { return nil }
        if let last = secondsSinceAttempt, last < cooldown { return nil }
        if let remembered, ids.contains(remembered) { return remembered }
        return ids.count == 1 ? ids[0] : nil
    }
}

/// When Nova turns a conversation back on after it stopped by itself. parlard can close the mic while a
/// session is still working, and a closed mic means nothing you say is heard. Pure rules: it never acts
/// when you pressed Stop in Nova, and it gives up if the restarts do not stick.
public enum VoiceKeepAlive {
    /// The conversation must stay stopped this long before Nova acts (a restart on parlard's side is quick).
    public static let settle: TimeInterval = 2
    /// At most one restart per this many seconds.
    public static let cooldown: TimeInterval = 30
    /// After this many restarts inside `window`, Nova stops trying until the window passes.
    public static let giveUpAfter = 3
    public static let window: TimeInterval = 600

    public static func shouldRestart(
        enabled: Bool, phase: VoicePhase, stoppedForSeconds: TimeInterval?, stoppedByUser: Bool, hasSession: Bool,
        secondsSinceRestart: TimeInterval?, restartsInWindow: Int
    ) -> Bool {
        guard enabled, phase == .stopped, !stoppedByUser, hasSession, let stopped = stoppedForSeconds, stopped >= settle else { return false }
        if let last = secondsSinceRestart, last < cooldown { return false }
        return restartsInWindow < giveUpAfter
    }
}

