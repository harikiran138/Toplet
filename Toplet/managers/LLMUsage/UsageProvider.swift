import Foundation
import Defaults

enum ProviderID: String, CaseIterable, Identifiable {
    case claude, codex, cursor, antigravity, newAPI
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .antigravity: return "Antigravity"
        case .newAPI: return "New API"
        }
    }
    var enabledKey: Defaults.Key<Bool> {
        switch self {
        case .claude: return .enableClaudeProvider
        case .codex: return .enableCodexProvider
        case .cursor: return .enableCursorProvider
        case .antigravity: return .enableAntigravityProvider
        case .newAPI: return .enableNewAPIProvider
        }
    }
}

struct UsageTotals: Equatable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var costUSD: Double = 0
    var hasUnpricedModel: Bool = false
    var isPercentage: Bool = false
    var totalTokens: Int { inputTokens + outputTokens }
}

struct ModelUsage: Equatable, Identifiable {
    let model: String
    let totals: UsageTotals
    let pool: String? // "gemini" or "claude" for Antigravity
    let resetsAt: Date? // quota reset time for percentage-based providers
    var id: String { model }

    init(model: String, totals: UsageTotals, pool: String? = nil, resetsAt: Date? = nil) {
        self.model = model
        self.totals = totals
        self.pool = pool
        self.resetsAt = resetsAt
    }
}

struct UsageLimit: Equatable {
    let used: Double
    let limit: Double
    var resetsAt: Date? = nil
    var fraction: Double { limit > 0 ? min(used / limit, 1) : 0 }
}

struct UsageSnapshot: Equatable {
    var session: UsageTotals = .init()
    var today: UsageTotals = .init()
    var week: UsageTotals = .init()
    var sessionLimit: UsageLimit? = nil // 5h window quota
    var weekLimit: UsageLimit? = nil // 7d window quota
    var models: [ModelUsage] = []
    var modelLimits: [UsageLimitRow] = [] // Per-model weekly limits (Claude "Sonnet only" / "Opus only"), when the plan has them.
    var plan: String? = nil // Subscription plan label (e.g. "Max 5x"); provided by Claude only, nil otherwise.
    var hasLocalTotals = false // true when session/today/week were read from local logs; false for a limits-only fetch.
    var newAPIAccounts: [NewAPIAccountSnapshot] = []
    var lastUpdated: Date = .distantPast
}

extension UsageSnapshot {
    var hasLimits: Bool { sessionLimit != nil || weekLimit != nil }

    /// What to store when this fresh reading lands on top of `current`, the snapshot shown right now.
    /// Two refreshes can overlap (the pinned limits-only one and the one the user asks for), and one failed
    /// quota request must not blank limits that were known a moment ago:
    /// - a limits-only reading never drops token totals a full fetch stored meanwhile;
    /// - a reading without limits keeps the last known ones.
    func merged(onto current: UsageSnapshot?) -> UsageSnapshot {
        guard let current else { return self }
        if current.hasLocalTotals && !hasLocalTotals {
            guard hasLimits, lastUpdated >= current.lastUpdated else { return current }
            var out = current
            out.sessionLimit = sessionLimit
            out.weekLimit = weekLimit
            out.modelLimits = modelLimits
            out.plan = plan ?? current.plan
            out.lastUpdated = lastUpdated
            return out
        }
        guard !hasLimits, current.hasLimits else { return self }
        var out = self
        out.sessionLimit = current.sessionLimit
        out.weekLimit = current.weekLimit
        out.modelLimits = current.modelLimits
        out.plan = plan ?? current.plan
        return out
    }
}

enum UsageResult {
    case loading
    case success(UsageSnapshot)
    case failure(String)
}

protocol UsageProvider {
    var id: ProviderID { get }
    func fetchSnapshot(now: Date) async throws -> UsageSnapshot
    /// Plan limits only, without scanning local logs. `previous` carries the last good snapshot so its
    /// token totals survive; providers with no cheaper path just fetch everything.
    func fetchLimitsOnly(now: Date, previous: UsageSnapshot?) async throws -> UsageSnapshot
}

extension UsageProvider {
    func fetchLimitsOnly(now: Date, previous: UsageSnapshot?) async throws -> UsageSnapshot {
        try await fetchSnapshot(now: now)
    }
}
