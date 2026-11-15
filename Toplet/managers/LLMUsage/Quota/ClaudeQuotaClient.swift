import Foundation

/// Claude's plan limits, from the signed-in `claude` tool only (`claude /usage`).
///
/// Toplet never reads Claude Code's sign-in token (not its credentials file, not the Keychain) and never calls
/// Anthropic's API with it: an owner decision of 2026-11-15, matching how Nova reaches Claude. When the tool is
/// missing, signed out or too old to report /usage, the limits are simply unavailable.
struct ClaudeQuotaClient {
    typealias Limits = (session: UsageLimit?, week: UsageLimit?, models: [UsageLimitRow])
    private static let noLimits: Limits = (nil, nil, [])

    func fetchLimits() async -> Limits {
        await ClaudeCLIUsage.fetchLimits()?.limits ?? Self.noLimits
    }
}
