import Foundation
import os

/// Shared logger. Messages go to the unified log under subsystem `dev.nova.app`
/// (`log stream --predicate 'subsystem == "dev.nova.app"'`).
public enum NovaLog {
    public static let voice = Logger(subsystem: "dev.nova.app", category: "voice")
    public static let claude = Logger(subsystem: "dev.nova.app", category: "claude")
    public static let app = Logger(subsystem: "dev.nova.app", category: "app")
}

/// The voice phase as parlard reports it, plus `unavailable` when Nova cannot reach parlard.
public enum VoicePhase: String, Codable, Sendable, CaseIterable {
    case stopped, connecting, ready, listening, working, speaking, interrupting
    case unavailable

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // A phase a newer parlard adds should not break decoding.
        self = VoicePhase(rawValue: raw) ?? .ready
    }

    public var isLive: Bool { self != .stopped && self != .unavailable }
}

/// One harness session parlard knows about (`parlar ctl state`).
public struct VoiceSession: Codable, Equatable, Sendable, Identifiable {
    public var session: String?
    public var harness: String
    public var cwd: String
    public var focused: Bool
    public var pending: Int
    public var waiting: Bool

    public var id: String { session ?? cwd }

    public init(session: String?, harness: String, cwd: String, focused: Bool, pending: Int = 0, waiting: Bool = false) {
        self.session = session
        self.harness = harness
        self.cwd = cwd
        self.focused = focused
        self.pending = pending
        self.waiting = waiting
    }
}

/// `parlar ctl state` output.
public struct VoiceStateReport: Codable, Equatable, Sendable {
    public var phase: VoicePhase
    public var active: Bool
    public var micMuted: Bool
    public var voiceOff: Bool
    public var sessions: [VoiceSession]
    /// With parlard's wake gate on: whether it is awake ("Hey Nova" heard, not yet idle). nil without one.
    public var awake: Bool? = nil
    /// The wake gate switched on (true) or off (false, always listening); nil when parlard has none.
    public var wakeGate: Bool? = nil
    /// The phrase that wakes it ("Hey Jarvis"), when parlard has a gate.
    public var wakePhrase: String? = nil
    /// With parlard's adaptive endpointing on: the learned usual pause, the wait after a finished
    /// sentence now in use (ms), and how many pauses it learned from. nil when it is off.
    public var learnedPauseMs: Int? = nil
    public var turnHoldMs: Int? = nil
    public var pausesSeen: Int? = nil
}

public struct Caption: Equatable, Sendable {
    public var who: String
    public var text: String
    public var session: String?
    public var partial: Bool
    public var call: String?
}

/// One line of `parlar ctl watch`: the events parlar's own indicators draw from.
public enum ParlarEvent: Equatable, Sendable {
    case notice(String)
    case phase(VoicePhase, micMuted: Bool, voiceOff: Bool)
    case levels(user: Double, agent: Double)
    case tool(ok: Bool, name: String?)
    case caption(Caption)
    /// parlard's wake gate opened or closed.
    case wake(awake: Bool)
    /// The wake gate was switched on or off (`parlar ctl wake on|off`).
    case wakeGate(on: Bool, phrase: String)
    /// A turn that matched one of Nova's local sentences (`parlar ctl local`): Nova runs it, and
    /// parlar gave it to no session.
    case local(String)
    /// A turn no session took (none running or focused): Nova asks Claude itself through the `claude` tool
    /// (a brain, when one is set, gets it first; none is by default since 2026-11-14).
    case unclaimed(String)
    /// parlar's gate asks whether Nova takes this short turn before Claude gets it (`parlar ctl verdict`).
    case ask(id: UInt64, text: String)
    case unknown(String)

    private struct Raw: Decodable {
        var ui: String
        var text: String?
        var phase: VoicePhase?
        var micMuted: Bool?
        var voiceOff: Bool?
        var user: Double?
        var agent: Double?
        var ok: Bool?
        var name: String?
        var who: String?
        var session: String?
        var partial: Bool?
        var call: String?
        var awake: Bool?
        var on: Bool?
        var phrase: String?
        var id: UInt64?
    }

    /// Decodes one JSON line; nil for a line that is not JSON at all.
    public static func decode(line: String) -> ParlarEvent? {
        guard let data = line.data(using: .utf8), let raw = try? JSONCoding.decoder.decode(Raw.self, from: data) else {
            return nil
        }
        switch raw.ui {
        case "notice": return .notice(raw.text ?? "")
        case "phase": return .phase(raw.phase ?? .ready, micMuted: raw.micMuted ?? false, voiceOff: raw.voiceOff ?? false)
        case "levels": return .levels(user: clamp(raw.user), agent: clamp(raw.agent))
        case "tool": return .tool(ok: raw.ok ?? true, name: raw.name)
        case "caption":
            return .caption(Caption(who: raw.who ?? "agent", text: raw.text ?? "", session: raw.session, partial: raw.partial ?? false, call: raw.call))
        case "wake": return .wake(awake: raw.awake ?? false)
        case "wake_gate": return .wakeGate(on: raw.on ?? true, phrase: raw.phrase ?? "")
        case "local": return .local(raw.text ?? "")
        case "unclaimed": return .unclaimed(raw.text ?? "")
        case "ask": return raw.id.map { .ask(id: $0, text: raw.text ?? "") } ?? .unknown("ask")
        default: return .unknown(raw.ui)
        }
    }

    private static func clamp(_ v: Double?) -> Double { min(1, max(0, v ?? 0)) }
}

public enum JSONCoding {
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
}

/// A step of the agent's task plan, from the plan tool or Claude Code's todo list.
public struct PlanStep: Equatable, Sendable, Identifiable {
    public enum Status: String, Sendable { case pending, inProgress = "in_progress", completed }
    public var content: String
    public var status: Status
    public var id: String { content }

    public init(content: String, status: Status) {
        self.content = content
        self.status = status
    }
}

public extension String {
    /// Last path component of a folder path, for showing a project name.
    var folderName: String {
        let trimmed = hasSuffix("/") ? String(dropLast()) : self
        return (trimmed as NSString).lastPathComponent
    }
}

/// A microphone or speaker parlard can use (`parlar ctl devices`).
public struct AudioDevice: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var current: Bool
}

public struct AudioDevices: Codable, Equatable, Sendable {
    public var inputs: [AudioDevice]
    public var outputs: [AudioDevice]

    public init(inputs: [AudioDevice] = [], outputs: [AudioDevice] = []) {
        self.inputs = inputs
        self.outputs = outputs
    }

    /// One entry per name (some systems list a device several times), the current one kept,
    /// at most six of each kind.
    public var tidy: AudioDevices {
        func clean(_ list: [AudioDevice]) -> [AudioDevice] {
            var seen = Set<String>()
            let ordered = list.filter(\.current) + list.filter { !$0.current }
            return Array(ordered.filter { seen.insert($0.name).inserted }.prefix(6))
        }
        return AudioDevices(inputs: clean(inputs), outputs: clean(outputs))
    }
}

