import Foundation

/// Which model answers Nova's own spoken questions, when no Claude Code session took the turn.
/// Switch by voice ("switch to Codex", "switch to Claude", "switch to local") or with
/// the Provider row in the Nova tab, Settings › Nova, or `defaults write app.toplet.Toplet nova.provider codex`. It changes only Nova's own session; a Claude Code or Codex
/// session you opened yourself is never moved.
public enum NovaProvider: String, CaseIterable, Sendable {
    case claude, codex, local

    public static let key = "nova.provider"

    public static var current: NovaProvider {
        get { UserDefaults.standard.string(forKey: key).flatMap(NovaProvider.init(rawValue:)) ?? .claude }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// The button text.
    public var label: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .local: return "Local"
        }
    }

    public var spokenName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .local: return "the local model"
        }
    }

    /// Sentences that switch provider, as parlar's gate matches them (lowercase, no punctuation).
    public static let phrases: [String: NovaProvider] = {
        var out: [String: NovaProvider] = [:]
        for (provider, names) in [(NovaProvider.claude, ["claude"]), (.codex, ["codex", "codecs"]), (.local, ["local", "the local model", "local model", "offline model"])] {
            for name in names {
                for verb in ["switch to", "use", "change to", "go to"] { out["\(verb) \(name)"] = provider }
            }
        }
        return out
    }()
}
