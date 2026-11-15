import Foundation

/// When Claude can't answer, and why: no network, the usage limit, or you switched to offline mode.
/// While it holds and a brain is set, the brain takes every short spoken turn and says why it can't do more.
/// The brain seam is nil by default since 2026-11-14 and exercised by tests only; without one, Nova just says
/// that Claude can't answer (see `announcement`).
public struct Fallback: Equatable, Sendable {
    public enum Reason: String, Sendable { case manual, offline, usageLimit }

    public var manual = false
    public var offline = false
    public var limited = false

    public init() {}

    /// The reason Nova is answering instead of Claude, or nil when Claude is there.
    public var reason: Reason? { manual ? .manual : offline ? .offline : limited ? .usageLimit : nil }

    /// Claude Code's own API error line: a usage or rate limit puts Nova in charge until Claude answers again.
    public mutating func claudeFailed(_ text: String) {
        let t = text.lowercased()
        if t.contains("limit") || t.contains("quota") || t.contains("overloaded") { limited = true }
    }

    /// Claude answered (it spoke, or a turn ended without an error): the limit is over.
    public mutating func claudeAnswered() { limited = false }

    /// What Nova says when it takes over, or hands back.
    /// With no local brain (the default since 2026-11-14) nothing answers in Claude's place, so it must not say so.
    public static func announcement(from old: Reason?, to new: Reason?, localBrain: Bool = true) -> String? {
        guard old != new else { return nil }
        if !localBrain {
            switch new {
            case .manual: return nil
            case .offline: return "You're offline. Claude will be back when the connection is."
            case .usageLimit: return "Claude's usage limit is reached. That has to wait until it resets."
            case nil: return "Claude's back."
            }
        }
        switch new {
        case .manual: return "Offline mode on. I'll answer locally until you switch it off."
        case .offline: return "You're offline. I'll handle Mac commands myself until the connection's back."
        case .usageLimit: return "Claude's usage limit is reached. I'll handle what I can locally."
        case nil: return old == .manual ? "Offline mode off. Claude's back." : "Claude's back."
        }
    }

    /// Said for a request the local brain can't do, in place of the usual "that's one for Claude".
    public static func cantDo(_ reason: Reason) -> String {
        switch reason {
        case .manual: return "I'm in offline mode and couldn't answer that one locally. Try Claude when you switch back."
        case .offline: return "You're offline and I couldn't answer that one locally. It'll have to wait for Claude."
        case .usageLimit: return "Claude's limit is reached, so that one has to wait. I can do Mac commands meanwhile."
        }
    }
}

/// The network: calls `onChange(true)` when this Mac can reach the internet, `false` when it can't.
/// One instance per host, started once.
public final class NetworkWatch: @unchecked Sendable {
    private var monitor: AnyObject?
    public var onChange: (@Sendable (Bool) -> Void)?

    public init() {}

    public var isStarted: Bool { monitor != nil }

    public func start() {
        #if canImport(Network)
        guard monitor == nil else { return }
        let m = NWPathMonitorBox()
        m.start { [weak self] online in self?.onChange?(online) }
        monitor = m
        #endif
    }
}

#if canImport(Network)
import Network

final class NWPathMonitorBox: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private var last: Bool?

    func start(_ report: @escaping @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            guard let self, self.last != online else { return }
            self.last = online
            report(online)
        }
        monitor.start(queue: DispatchQueue(label: "nova.network"))
    }
}
#endif
