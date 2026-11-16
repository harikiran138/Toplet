import Foundation
import NovaCore
import NovaTools

/// What the second brain decided for one spoken turn, and which step decided it.
public struct BrainDecision: Equatable, Sendable {
    public enum Step: String, Sendable { case phrase, router, model }

    public var call: ToolCall?
    /// Said when there is no tool to run: why not, in one short sentence.
    public var say: String
    public var step: Step
    /// The router's best similarity, for tuning the threshold.
    public var score: Double?

    static func decline(_ say: String, _ step: Step, score: Double? = nil) -> BrainDecision {
        BrainDecision(call: nil, say: say, step: step, score: score)
    }
}

/// The brain seam: a router for turns Claude can't take (no session listening, offline, out of usage).
/// Not used in the running app: `CompanionModel.brain` is nil by default since 2026-11-14 (no local model, no
/// Ollama), and only the self-tests construct one, with fake models. When it was live it worked like this.
/// Three steps, cheapest first, measured on this Mac (NovaBench/docs/LOCAL_BRAIN_BENCHMARK_2026-11-08.md):
///  1. an exact sentence from `ToolPhrase` (no model);
///  2. the embedding router: the nearest example phrase picks the tool (EmbeddingGemma, ~0.02 s,
///     10/10 on the test set), and a low score means "not a Mac command";
///  3. for a tool that needs arguments, the chat model fills them in, offered only that one tool
///     (Qwen3-4B, ~0.9 s, 10/10).
/// It never decides on its own to do something risky: only safe tools run (the caller's gate), and
/// anything it can't place is declined, so real work waits for Claude.
public actor SecondBrain {
    let models: LocalModels
    let specs: [String: ToolSpec]
    let examples: [(tool: String, phrase: String)]
    var phrases: [String: ToolCall]
    /// Below this similarity the router says "not a Mac command". Off-topic requests scored up to
    /// 0.44 and the weakest real command 0.59 in the benchmark.
    public var threshold = 0.5
    private var index: [[Double]]?

    public init(models: LocalModels, apps: [String] = []) {
        self.models = models
        specs = Dictionary(uniqueKeysWithValues: Self.specs.map { ($0.tool, $0) })
        examples = Self.examples.flatMap { tool, list in list.map { (tool, Self.withoutApps($0, Self.exampleApps)) } }
            .sorted { $0.phrase < $1.phrase }
        phrases = ToolPhrase.sentences(apps: apps)
        appNames = Self.appWords(apps)
    }

    public func setApps(_ apps: [String]) {
        phrases = ToolPhrase.sentences(apps: apps)
        appNames = Self.appWords(apps)
    }

    /// App names on this Mac, longest first, as the router hides them.
    private var appNames: [String] = []

    /// The apps the examples name, hidden the same way.
    static let exampleApps = ["safari", "slack", "spotify", "chrome"]

    /// App names that are everyday words ("play some music", "take notes"): never hidden, or the
    /// sentence would lose its meaning.
    static let commonWords: Set<String> = ["music", "mail", "notes", "calendar", "photos", "messages", "news", "books",
                                           "maps", "clock", "weather", "reminders", "contacts", "stocks", "home", "podcasts",
                                           "preview", "calculator", "dictionary", "freeform", "shortcuts", "settings",
                                           "system settings", "finder", "terminal", "passwords", "phone", "games"]

    static func appWords(_ apps: [String]) -> [String] {
        var words = Set<String>()
        for app in apps {
            let full = ToolPhrase.key(app)
            guard full.count >= 3, !commonWords.contains(full) else { continue }
            words.insert(full)
            if let last = full.split(separator: " ").last, last.count >= 4, full.contains(" "), !commonWords.contains(String(last)) {
                words.insert(String(last))
            }
        }
        return words.sorted { $0.count > $1.count }
    }

    /// "pull up google chrome" → "pull up the app": the embedding then weighs the verb, not the app's
    /// name, so "close chrome" and "pull up chrome" don't pull each other's way.
    /// Only the names change; everything else stays as said.
    static func withoutApps(_ text: String, _ names: [String]) -> String {
        var t = text.lowercased()
        for name in names {
            let words = name.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = "\\b" + words.joined(separator: "[\\s-]+") + "\\b"
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "the app")
        }
        return t.replacingOccurrences(of: "the the app", with: "the app")
    }

    /// Taking a turn from Claude needs more confidence than answering one Claude never got: the
    /// benchmark's real commands scored 0.59–0.87 and off-topic ones at most 0.44.
    public var takeThreshold = 0.65

    /// The quick question parlar's gate asks: is this a Mac command the router is sure of? Safe ones
    /// run; sensitive ones are read back for a spoken yes; critical ones are never taken by voice.
    /// Router only (no chat model), so it answers in tens of milliseconds once warm.
    public func claims(_ text: String) async -> Bool {
        if let call = phrases[ToolPhrase.key(text)] { return NovaTools.tier(of: call.tool) != .critical }
        guard let (tool, score) = try? await route(text), let tool, score >= takeThreshold else { return false }
        return NovaTools.tier(of: tool) != .critical
    }

    /// Build the example index now (loads the embedding model), so the first ask is fast; once built,
    /// a one-word probe keeps the model loaded and checks it still answers. False: the brain is
    /// unavailable (its models do not answer), and the caller turns parlar's gate off.
    @discardableResult
    public func warm() async -> Bool {
        do {
            if index == nil { index = try await models.embed(examples.map(\.phrase)) } else { _ = try await models.embed(["ping"]) }
            return true
        } catch {
            return false
        }
    }

    public func decide(_ text: String) async -> BrainDecision {
        if let call = phrases[ToolPhrase.key(text)] { return BrainDecision(call: call, say: "", step: .phrase) }
        do {
            let (tool, score) = try await route(text)
            guard let tool, let spec = specs[tool] else {
                return .decline("That's one for Claude, and Claude isn't here right now.", .router, score: score)
            }
            guard !spec.params.isEmpty else { return BrainDecision(call: ToolCall(tool), say: "", step: .router, score: score) }
            let reply = try await models.chat(system: Self.system, user: text, tools: [spec])
            guard reply.function == spec.functionName, spec.params.keys.allSatisfy({ !(reply.args[$0] ?? "").isEmpty }) else {
                return .decline("I'm not sure what you meant, so I'll leave it.", .model, score: score)
            }
            var args = reply.args.filter { spec.params[$0.key] != nil }
            // times come from the user's own words (NSDataDetector in the tool), never from the model
            if tool == "reminder.create" || tool == "calendar.add" { args["spoken"] = text }
            // a small model invents addresses ("priya@example.com"): keep one only if it was said
            if tool == "mail.draft", let to = args["to"], to.contains("@"), !text.lowercased().contains(to.lowercased()) {
                args["to"] = String(to.split(separator: "@").first ?? "")
            }
            return BrainDecision(call: ToolCall(tool, args), say: "", step: .model, score: score)
        } catch {
            return .decline("My local brain isn't available right now.", .router)
        }
    }

    /// While Claude can't answer: a short reply from the chat model for a question no Mac tool fits
    /// (a fact, a small coding question). Nil when the model is down or says nothing. Code in the
    /// reply is only shown, never run.
    public func answer(_ text: String) async -> String? {
        guard let reply = try? await models.chat(system: Self.answerSystem, user: text, tools: []) else { return nil }
        let t = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static let answerSystem = """
        You are Nova, a voice assistant on a Mac, answering while Claude is unavailable. Answer briefly. \
        Start with one plain sentence that can be spoken aloud. For code, then give one short code block. \
        Never say you ran anything.
        """

    /// What to say out loud for an answer: its first sentences outside any code, never the code itself.
    public static func spoken(_ answer: String) -> String {
        let parts = answer.components(separatedBy: "```")
        let prose = parts.enumerated().filter { $0.offset % 2 == 0 }.map(\.element).joined(separator: " ")
        let plain = prose.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "").split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        var sentences: [String] = []
        plain.enumerateSubstrings(in: plain.startIndex..., options: .bySentences) { s, _, _, stop in
            if let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty { sentences.append(s) }
            if sentences.count == 2 { stop = true }
        }
        let say = sentences.joined(separator: " ")
        if say.isEmpty { return "The code's on screen." }
        return parts.count > 1 ? say + " The code's on screen." : say
    }

    /// The nearest example's tool, or nil when nothing is close enough; and the best score.
    func route(_ text: String) async throws -> (String?, Double) {
        if index == nil { index = try await models.embed(examples.map(\.phrase)) }
        let hidden = Self.withoutApps(text, (appNames + Self.exampleApps).sorted { $0.count > $1.count })
        guard let index, let query = try await models.embed([hidden]).first else { throw BrainError.badReply }
        var best = (i: 0, score: -1.0)
        for (i, v) in index.enumerated() {
            let s = Self.cosine(query, v)
            if s > best.score { best = (i, s) }
        }
        return (best.score >= threshold ? examples[best.i].tool : nil, best.score)
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : -1
    }

    static let system = "You are Nova, a Mac voice assistant. Call the tool with its arguments taken from the request. "
        + "Numbers as digits (\"twenty percent\" is 20). App and file names as the user said them. "
        + "Use only what the user said: never add times, places, names, facts or a signature. "
        + "An email body is just the user's message, in at most two short sentences."

    /// The tools the router can pick. Only these are offered to the local model.
    static let specs: [ToolSpec] = [
        ToolSpec(tool: "app.open", description: "Open or switch to an app", params: ["name": "string"]),
        ToolSpec(tool: "app.focus", description: "Bring an app that is already open to the front", params: ["name": "string"]),
        ToolSpec(tool: "app.quit", description: "Quit an open app", params: ["name": "string"]),
        ToolSpec(tool: "apps.list", description: "Say which apps are open"),
        ToolSpec(tool: "volume.set", description: "Set the output volume, 0 to 100", params: ["level": "integer"]),
        ToolSpec(tool: "volume.get", description: "Say the output volume"),
        ToolSpec(tool: "shortcuts.list", description: "Say which Shortcuts there are"),
        ToolSpec(tool: "shortcut.run", description: "Run one of the user's Shortcuts", params: ["name": "string"]),
        ToolSpec(tool: "battery.status", description: "Say the battery level"),
        ToolSpec(tool: "wifi.status", description: "Say whether Wi-Fi is on"),
        ToolSpec(tool: "timer.start", description: "Start a countdown timer", params: ["minutes": "number"]),
        ToolSpec(tool: "timer.cancel", description: "Stop all timers"),
        ToolSpec(tool: "timer.list", description: "Say how long is left on the timers"),
        ToolSpec(tool: "link.open", description: "Open a website", params: ["url": "string"]),
        ToolSpec(tool: "web.search", description: "Search the web", params: ["query": "string"]),
        ToolSpec(tool: "music.control", description: "Music: play, pause, next or previous", params: ["action": "string"]),
        ToolSpec(tool: "focus.set", description: "Turn Do Not Disturb on or off", params: ["on": "boolean"]),
        ToolSpec(tool: "clock.now", description: "Say the time and date"),
        ToolSpec(tool: "system.cpu", description: "Say how busy the processor is"),
        ToolSpec(tool: "system.memory", description: "Say how much memory is used"),
        ToolSpec(tool: "system.disk", description: "Say how much disk space is free"),
        ToolSpec(tool: "system.uptime", description: "Say how long the Mac has been on"),
        ToolSpec(tool: "system.busiest", description: "Say which apps use the most processor"),
        ToolSpec(tool: "clipboard.read", description: "Read the clipboard text out loud"),
        ToolSpec(tool: "clipboard.write", description: "Put the given text on the clipboard, replacing what was there", params: ["text": "string"]),
        ToolSpec(tool: "calendar.today", description: "Say today's calendar"),
        ToolSpec(tool: "calendar.tomorrow", description: "Say tomorrow's calendar"),
        ToolSpec(tool: "calendar.next", description: "Say the next meeting"),
        ToolSpec(tool: "reminders.list", description: "Say the open reminders"),
        ToolSpec(tool: "reminder.create", description: "Add a reminder; title is what to be reminded of, without the time", params: ["title": "string"]),
        ToolSpec(tool: "calendar.add", description: "Add a calendar event; title is the event's name, without the time", params: ["title": "string"]),
        ToolSpec(tool: "file.find", description: "Find files by name", params: ["query": "string"]),
        ToolSpec(tool: "file.open", description: "Open a document by its name", params: ["name": "string"]),
        ToolSpec(tool: "file.reveal", description: "Show a file in Finder", params: ["name": "string"]),
        ToolSpec(tool: "mail.draft", description: "Open an email draft; the user sends it", params: ["to": "string", "body": "string"]),
    ]

    /// Example phrases per tool. The benchmark's test commands are deliberately not among them.
    static let examples: [String: [String]] = [
        "app.open": ["open safari", "launch notes", "switch to slack", "bring up the calendar app", "start spotify",
                     "pull up the mail app", "can you open chrome"],
        // only "already open, bring it forward" wording: launch and open phrases belong to app.open
        "app.focus": ["bring slack to the front", "put the mail window already open on top", "raise the notes window to the top"],
        // app names appear in open and quit examples alike, so the verb decides, not the name
        "app.quit": ["quit notes", "close the mail app", "exit slack", "shut the spotify app"],
        "apps.list": ["what apps are open", "which apps are running", "what's running right now"],
        "volume.set": ["volume 30", "set the volume to fifty", "make it louder", "lower the volume", "mute the sound",
                       "turn it up a bit"],
        "volume.get": ["what's the volume", "what is the volume level", "is the sound loud"],
        "shortcuts.list": ["list my shortcuts", "what shortcuts do i have"],
        "shortcut.run": ["run the work shortcut", "do my office shortcut", "start the focus shortcut"],
        "battery.status": ["how much battery is left", "is my battery low", "what's the battery at"],
        "wifi.status": ["is the wifi working", "which wifi am i on", "am i online"],
        // no "remind me…": reminders are Claude's until a reminder tool exists
        "timer.start": ["set a timer for five minutes", "start a countdown for an hour",
                        "timer for 20 minutes for the pasta"],
        "timer.cancel": ["stop the timer", "cancel my countdown", "turn off the timer"],
        "timer.list": ["how long is left on the timer", "how much time is left on my countdown"],
        "link.open": ["open youtube dot com", "go to github.com", "open the website apple.com"],
        "web.search": ["search for cheap flights to delhi", "google the weather in hyderabad", "look up how tall is mount everest"],
        "music.control": ["pause the song", "play some music", "skip to the next track", "go back a song", "resume playback"],
        "focus.set": ["turn on do not disturb", "silence notifications", "stop disturbing me", "turn off focus mode"],
        "clock.now": ["what time is it", "what's the date today", "what day is it"],
        "system.cpu": ["how busy is the processor", "what's the cpu usage", "is my mac working hard"],
        "system.memory": ["how much memory is used", "how much ram is free", "is my memory full"],
        "system.disk": ["how much disk space is left", "how full is my storage", "how much free space do i have"],
        "system.uptime": ["how long has my mac been on", "when did i last restart"],
        "system.busiest": ["which app is slowing my mac", "what's using the most cpu", "which apps are using the processor"],
        "clipboard.write": ["copy this to my clipboard: see you at five", "put hello world on the clipboard",
                            "copy the text meeting at noon"],
        "clipboard.read": ["what's on my clipboard", "read my clipboard", "what did i copy"],
        "file.find": ["find my resume", "where is the budget spreadsheet", "search my files for the invoice"],
        "file.open": ["open the quarterly report document", "open my resume pdf", "open the file called notes",
                      "open the status document", "open the budget spreadsheet", "open my presentation slides",
                      "open the project plan doc"],
        "file.reveal": ["show the invoice in finder", "where is the contract file on disk", "reveal the budget file"],
        "calendar.today": ["what's on my calendar today", "do i have meetings today", "what's my schedule today"],
        "calendar.tomorrow": ["what's on my calendar tomorrow", "do i have meetings tomorrow", "what's my schedule tomorrow"],
        "calendar.next": ["what's my next meeting", "when is my next call", "what's coming up next"],
        "reminders.list": ["what are my reminders", "what do i need to do", "read my reminders"],
        "reminder.create": ["remind me to call mom at 6pm", "remind me to buy milk", "set a reminder to pay rent tomorrow"],
        "calendar.add": ["add a meeting with priya tomorrow at 3pm", "put dentist on my calendar friday at 10am",
                         "schedule a call with the team on monday at 11"],
        "mail.draft": ["draft an email to ravi saying i'll be late", "write an email to priya about the meeting",
                       "compose a mail to my manager asking for leave"],
    ]
}
