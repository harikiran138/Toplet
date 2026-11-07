import Foundation
import NovaClaudeConnector
import NovaCore

/// Shadow mode for `VoicePermission`: follows the transcript, works out what each tool call would
/// have needed (by its tier, whether the turn was spoken, and whether outside content was read
/// earlier in the turn), and records it. Nothing is blocked or asked. A record carries the tool's
/// name and the decision only, never the command or its arguments.
public struct PermissionShadow: Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public var at: Date
        public var tool: String
        public var tier: VoicePermission.Tier
        public var decision: VoicePermission.Decision
        public var origin: VoicePermission.Origin
        public var tainted: Bool
    }

    private var origin: VoicePermission.Origin = .typed
    private var tainted = false
    private var names: [String: String] = [:]

    public init() {}

    public static var defaultLogURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/permissions-shadow.jsonl")
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    /// The record for a tool call, or nil for any other event.
    public mutating func feed(_ event: TranscriptEvent, now: Date = Date()) -> Record? {
        switch event {
        case let .prompt(_, viaVoice, _):
            origin = viaVoice ? .voice : .typed
            tainted = false
        case .voiceDelivered:
            // spoken words handed over mid-turn make the rest of the turn spoken
            origin = .voice
        case .turnEnded:
            tainted = false
        case let .toolUse(id, name, summary):
            names[id] = name
            let v = VoicePermission.decide(tool: name, command: summary, origin: origin, tainted: tainted)
            return Record(at: now, tool: name, tier: v.tier, decision: v.decision, origin: origin, tainted: tainted)
        case let .toolResult(id, _):
            // its text is now in Claude's context: what follows in this turn is tainted
            if let name = names.removeValue(forKey: id), VoicePermission.isExternalSource(name) { tainted = true }
        default:
            break
        }
        return nil
    }
}
