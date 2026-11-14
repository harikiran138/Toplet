import Foundation
import NovaCore

/// What the voice engine (`~/.claude/voice-engine`) publishes for a companion: its emotion
/// controller writes `avatar-state.json` on every hook. Nova reads it; it never writes it.
public struct AvatarState: Codable, Equatable, Sendable {
    public var version: Int?
    public var activity: String?
    public var emotion: String?
    public var intensity: Double?
    public var mouthLevel: Double?
    public var blink: Bool?
    public var timestamp: Double?
}

/// The companion's mood, reduced to what the UI draws: a name and a strength from 0 to 1.
public struct Mood: Equatable, Sendable {
    public var emotion: String
    public var intensity: Double
    public var activity: String

    public static let neutral = Mood(emotion: "neutral", intensity: 0.1, activity: "idle")

    /// A state older than this is stale; the companion goes back to neutral.
    public static let freshFor: TimeInterval = 600

    public static func from(_ state: AvatarState, now: Date = Date()) -> Mood {
        guard let at = state.timestamp, now.timeIntervalSince1970 - at < freshFor else { return .neutral }
        return Mood(
            emotion: state.emotion ?? "neutral",
            intensity: min(1, max(0, state.intensity ?? 0.1)),
            activity: state.activity ?? "idle"
        )
    }
}

@MainActor
public final class EmotionMonitor: ObservableObject {
    @Published public private(set) var mood: Mood = .neutral

    public let path: URL
    private var timer: Timer?
    private var lastModified: Date?

    public init(path: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/voice-engine/avatar-state.json")) {
        self.path = path
    }

    public func start() {
        read()
        // A stat every half second; the file is only decoded when it changed.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.read() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    func read() {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path.path))?[.modificationDate] as? Date
        if modified == nil { if mood != .neutral { mood = .neutral }; return }
        if modified == lastModified {
            // Let a stale mood fade back to neutral even when the file stops changing.
            if let at = lastModified, Date().timeIntervalSince(at) > Mood.freshFor, mood != .neutral { mood = .neutral }
            return
        }
        lastModified = modified
        guard let data = try? Data(contentsOf: path), let state = try? JSONCoding.decoder.decode(AvatarState.self, from: data) else { return }
        let next = Mood.from(state)
        if next != mood { mood = next }
    }
}

/// What the voice engine (`~/.claude/voice-engine/state.json`) reports beyond the mood: its
/// delivery state, the last Claude Code event it reacted to, its narration, and what it heard
/// most recently. Read-only; the engine stays a set of Claude Code hooks.
public struct EngineStatus: Equatable, Sendable {
    public var version: String?
    public var delivery: String?
    public var intensity: Double?
    public var lastEvent: String?
    public var lastEventAt: Date?
    public var narrations: Int = 0
    public var lastNarrationAt: Date?
    public var isNarrationHeld = false
    public var recentlyHeard: [String] = []

    public init() {}

    /// Parses `state.json`; unknown or missing fields are left empty.
    public static func parse(_ data: Data, version: String?) -> EngineStatus? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var s = EngineStatus()
        s.version = version
        let delivery = (o["memory"] as? [String: Any]) ?? (o["last"] as? [String: Any])
        s.delivery = delivery?["state"] as? String
        s.intensity = delivery?["intensity"] as? Double
        if let event = o["event"] as? [String: Any] {
            s.lastEvent = event["task"] as? String
            s.lastEventAt = (event["at"] as? Double).map(Date.init(timeIntervalSince1970:))
        }
        if let n = o["narration"] as? [String: Any] {
            s.narrations = n["n"] as? Int ?? 0
            s.lastNarrationAt = (n["last_spoken"] as? Double).map(Date.init(timeIntervalSince1970:))
            s.isNarrationHeld = !(n["held"] is NSNull) && n["held"] != nil
        }
        s.recentlyHeard = ((o["recent"] as? [String]) ?? []).suffix(3).map { String($0.prefix(140)) }
        return s
    }
}

@MainActor
public final class EngineMonitor: ObservableObject {
    @Published public private(set) var status: EngineStatus?

    public let folder: URL
    private var timer: Timer?
    private var lastModified: Date?

    public init(folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/voice-engine")) {
        self.folder = folder
    }

    public func start() {
        read()
        // The engine rewrites state.json on every hook; a stat a second is enough.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.read() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    func read() {
        let file = folder.appendingPathComponent("state.json")
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        guard let modified else { if status != nil { status = nil }; return }
        guard modified != lastModified, let data = try? Data(contentsOf: file) else { return }
        lastModified = modified
        let version = (try? String(contentsOf: folder.appendingPathComponent("VERSION"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let next = EngineStatus.parse(data, version: version), next != status { status = next }
    }
}
