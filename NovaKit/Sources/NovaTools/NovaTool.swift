import Foundation
import NovaCore

/// One thing Nova can do on the Mac by itself, under its own permissions, with no Claude session:
/// open an app, run a Shortcut, set the volume. Round 2's #1 (the native tool layer); the local
/// brain and Claude (through MCP) will call the same tools, so both pass the same gate.
///
/// Every tool says how risky it is with a `VoicePermission.Tier`. A tool that does not say is
/// critical, so a new tool can never slip through as harmless by omission (Home Assistant's
/// `ToolAnnotations` default, `destructive: bool = True`).
public protocol NovaTool: Sendable {
    /// Dotted and lowercase: "app.open".
    var name: String { get }
    /// One line for menus, the audit log, and the tool list of a brain when one is set (none by default).
    var summary: String { get }
    var tier: VoicePermission.Tier { get }
    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult
}

extension NovaTool {
    public var tier: VoicePermission.Tier { .critical }
}

/// What a tool did, as one short sentence Nova can say.
public struct ToolResult: Equatable, Sendable {
    public var ok: Bool
    public var say: String

    public init(ok: Bool, say: String) {
        self.ok = ok
        self.say = say
    }

    static func done(_ say: String) -> ToolResult { ToolResult(ok: true, say: say) }
    static func failed(_ say: String) -> ToolResult { ToolResult(ok: false, say: say) }
}

/// A running app as the tools see it.
public struct AppInfo: Equatable, Sendable {
    public var name: String
    public var bundleID: String
    public var isActive: Bool

    public init(name: String, bundleID: String, isActive: Bool = false) {
        self.name = name
        self.bundleID = bundleID
        self.isActive = isActive
    }
}

/// The parts of macOS the tools touch, behind one protocol so the self-tests run them against a
/// fake Mac that opens nothing. `LiveMac` is the real one.
public protocol MacSystem: Sendable {
    func runningApps() -> [AppInfo]
    /// Installed app bundle names, without ".app" ("Safari", "System Settings").
    func installedApps() -> [String: URL]
    func open(app: URL) async -> Bool
    func activate(bundleID: String) -> Bool
    func quit(bundleID: String) -> Bool
    func run(_ executable: URL, _ args: [String]) async -> ProcessRunner.Result
    func clipboard() -> String?
    func setClipboard(_ text: String) -> Bool
    /// Open an http(s) link in the default browser.
    func open(url: URL) async -> Bool
    /// Press a system media key, as the keyboard's play/next/previous keys do: any player answers.
    func press(_ key: MediaKey) -> Bool
    /// Start a countdown that says `label` when it ends; false if it couldn't start.
    func startTimer(seconds: Int, label: String) -> Bool
    /// Stop every running countdown; how many there were.
    func cancelTimers() -> Int
    /// Running countdowns, soonest first: what they're for and the seconds left.
    func timers() -> [(label: String, secondsLeft: Int)]
    /// The user's home folder (where Spotlight searches).
    var homeFolder: URL { get }
    /// Open a document with its default app.
    func openFile(_ url: URL) async -> Bool
    /// Show a file selected in Finder.
    func reveal(_ url: URL) -> Bool
    /// Open a new message in the default mail app, filled in, not sent.
    func composeMail(to: String, subject: String, body: String) async -> Bool
    /// Calendar events between two dates, soonest first; nil without calendar access.
    func events(from: Date, to: Date) async -> [CalendarItem]?
    /// Open reminders, soonest due first; nil without reminders access.
    func reminders() async -> [CalendarItem]?
    /// Add a reminder to the default list; nil without access.
    func addReminder(title: String, due: Date?) async -> Bool?
    /// Add an event to the default calendar; nil without access.
    func addEvent(title: String, start: Date, end: Date) async -> Bool?
}

/// The keyboard's media keys (NX_KEYTYPE_PLAY, _NEXT, _PREVIOUS).
public enum MediaKey: Int, Sendable {
    case playPause = 16, next = 17, previous = 18
}

// A host that hosts only the first slice keeps compiling: these answer "can't" until it adds them.
extension MacSystem {
    public func open(url: URL) async -> Bool { false }
    public func press(_ key: MediaKey) -> Bool { false }
    public func startTimer(seconds: Int, label: String) -> Bool { false }
    public func cancelTimers() -> Int { 0 }
    public func timers() -> [(label: String, secondsLeft: Int)] { [] }
    public var homeFolder: URL { URL(fileURLWithPath: NSHomeDirectory()) }
    public func openFile(_ url: URL) async -> Bool { false }
    public func reveal(_ url: URL) -> Bool { false }
    public func composeMail(to: String, subject: String, body: String) async -> Bool { false }
    public func events(from: Date, to: Date) async -> [CalendarItem]? { nil }
    public func reminders() async -> [CalendarItem]? { nil }
    public func addReminder(title: String, due: Date?) async -> Bool? { nil }
    public func addEvent(title: String, start: Date, end: Date) async -> Bool? { nil }
}

/// The tools and their tiers.
public enum NovaTools {
    public static let all: [any NovaTool] = [
        ListApps(), OpenApp(), FocusApp(), QuitApp(),
        ListShortcuts(), RunShortcut(),
        GetVolume(), SetVolume(),
        ReadClipboard(), WriteClipboard(),
        BatteryStatus(), WifiStatus(),
        StartTimer(), CancelTimers(), ListTimers(),
        OpenLink(), WebSearch(),
        MusicControl(),
        FocusMode(),
        ClockNow(),
        CPUStatus(), MemoryStatus(), DiskStatus(), UptimeStatus(), BusiestApps(),
        FindFile(), OpenFile(), RevealFile(), DraftMail(),
        CalendarDay(name: "calendar.today", summary: "Say what's on your calendar today", offset: 0),
        CalendarDay(name: "calendar.tomorrow", summary: "Say what's on your calendar tomorrow", offset: 1),
        NextEvent(), ListReminders(), AddReminder(), AddEvent(),
    ]

    public static func tool(named name: String) -> (any NovaTool)? {
        all.first { $0.name == name.lowercased() }
    }

    /// The exact thing a call would act on, before anyone is asked to approve it: "safari" becomes the
    /// running app "Safari", "morning summary" the Shortcut "Morning Summary". Nil when it matches
    /// nothing, so a question is never asked about something that isn't there. Calls without a
    /// target come back unchanged.
    public static func resolve(_ call: ToolCall, on mac: MacSystem) async -> ToolCall? {
        switch call.tool {
        case "app.quit", "app.focus":
            guard let app = running(call.args["name"], on: mac) else { return nil }
            return ToolCall(call.tool, ["name": app.name, "bundleID": app.bundleID])
        case "shortcut.run":
            guard let spoken = call.args["name"], let name = AppMatch.best(spoken, in: await shortcutNames(on: mac)) else { return nil }
            return ToolCall(call.tool, ["name": name])
        case "calendar.add":
            guard let start = SpokenDate.find(in: call.args["spoken"] ?? "", now: ClockNow.now()) else { return nil }
            var args = call.args
            args["start"] = String(Int(start.timeIntervalSince1970))
            return ToolCall(call.tool, args)
        default:
            return call
        }
    }

    /// A name no tool answers to is critical: the gate treats the unknown as the worst case.
    public static func tier(of name: String) -> VoicePermission.Tier {
        tool(named: name)?.tier ?? .critical
    }
}

/// Runs a tool through the gate. Safe tools run at once. Sensitive and critical ones run only if
/// `allow` says yes: the caller announces a sensitive one and asks for a strict yes on a critical
/// one (`VoicePermission`'s rules), so the tool layer itself never decides what counts as a yes.
public enum NovaToolRunner {
    public static func run(
        _ name: String, _ args: [String: String] = [:], on mac: MacSystem,
        allow: (_ tool: String, _ tier: VoicePermission.Tier) async -> Bool
    ) async -> ToolResult {
        guard let tool = NovaTools.tool(named: name) else { return .failed("I don't have a tool called \(name).") }
        if tool.tier != .safe {
            let allowed = await allow(tool.name, tool.tier)
            if !allowed { return .failed("Okay, I won't.") }
        }
        return await tool.run(args, on: mac)
    }
}

/// Matches a spoken app name to an installed or running app: "chrome" finds "Google Chrome",
/// "settings" finds "System Settings". Exact beats prefix beats word; ties go to the shortest.
enum AppMatch {
    static func best(_ spoken: String, in names: [String]) -> String? {
        let want = normal(spoken)
        guard !want.isEmpty else { return nil }
        let scored = names.compactMap { name -> (String, Int)? in
            let have = normal(name)
            if have == want { return (name, 0) }
            if have.hasPrefix(want) { return (name, 1) }
            if have.split(separator: " ").contains(where: { $0 == Substring(want) || $0.hasPrefix(want) }) { return (name, 2) }
            return nil
        }
        return scored.min { ($0.1, $0.0.count) < ($1.1, $1.0.count) }?.0
    }

    static func normal(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: ".app", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
            .split(separator: " ").joined(separator: " ")
    }
}
