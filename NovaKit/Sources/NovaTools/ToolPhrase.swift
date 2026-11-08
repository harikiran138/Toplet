import Foundation

/// One tool and its arguments, from a spoken sentence.
public struct ToolCall: Equatable, Sendable {
    public var tool: String
    public var args: [String: String]

    public init(_ tool: String, _ args: [String: String] = [:]) {
        self.tool = tool
        self.args = args
    }
}

/// The sentences Nova answers with a tool, without any model: "open safari", "volume 30". Each is
/// written out in full for the apps and Shortcuts on this Mac, and parlar is given the list
/// (`parlar ctl local`): a turn that is exactly one of them goes to Nova and never to Claude, so a
/// longer request that only starts the same way ("open safari and check the pull request") still
/// reaches Claude. Only safe tools are reachable this way; quitting, Shortcuts and the clipboard
/// need an approval step that voice does not have yet, so Claude keeps those.
public enum ToolPhrase {
    static let openVerbs = ["open", "launch", "start"]
    static let focusVerbs = ["switch to", "go to", "focus", "bring up", "show me"]
    static let volumeLeads = ["volume", "set volume to", "set the volume to", "volume to", "turn the volume to"]
    static let fixed: [String: ToolCall] = [
        "what apps are open": ToolCall("apps.list"), "which apps are open": ToolCall("apps.list"),
        "what is open": ToolCall("apps.list"), "whats open": ToolCall("apps.list"),
        "whats the volume": ToolCall("volume.get"), "what is the volume": ToolCall("volume.get"),
        "how loud is it": ToolCall("volume.get"),
        "list my shortcuts": ToolCall("shortcuts.list"), "what shortcuts do i have": ToolCall("shortcuts.list"),
        "mute the sound": ToolCall("volume.set", ["level": "0"]), "mute the volume": ToolCall("volume.set", ["level": "0"]),
        "max volume": ToolCall("volume.set", ["level": "100"]), "full volume": ToolCall("volume.set", ["level": "100"]),
        "whats my battery": ToolCall("battery.status"), "how much battery do i have": ToolCall("battery.status"),
        "battery level": ToolCall("battery.status"), "is wifi on": ToolCall("wifi.status"), "wifi status": ToolCall("wifi.status"),
        "am i connected to wifi": ToolCall("wifi.status"),
        "pause the music": ToolCall("music.control", ["action": "pause"]), // never bare "pause": that may be meant for Claude
        "play the music": ToolCall("music.control", ["action": "play"]), "play music": ToolCall("music.control", ["action": "play"]),
        "resume the music": ToolCall("music.control", ["action": "play"]),
        "next song": ToolCall("music.control", ["action": "next"]), "next track": ToolCall("music.control", ["action": "next"]),
        "skip this song": ToolCall("music.control", ["action": "next"]),
        "previous song": ToolCall("music.control", ["action": "previous"]), "previous track": ToolCall("music.control", ["action": "previous"]),
        "stop the timer": ToolCall("timer.cancel"), "cancel the timer": ToolCall("timer.cancel"), "cancel my timers": ToolCall("timer.cancel"),
        "how much time is left": ToolCall("timer.list"), "how long is left on my timer": ToolCall("timer.list"),
        "turn on do not disturb": ToolCall("focus.set", ["on": "true"]), "do not disturb on": ToolCall("focus.set", ["on": "true"]),
        "turn off do not disturb": ToolCall("focus.set", ["on": "false"]), "do not disturb off": ToolCall("focus.set", ["on": "false"]),
        "what time is it": ToolCall("clock.now"), "whats the time": ToolCall("clock.now"), "whats the date": ToolCall("clock.now"),
        "what day is it": ToolCall("clock.now"),
    ]

    /// Every sentence for these apps, keyed the way parlar compares them (`key`).
    public static func sentences(apps: [String]) -> [String: ToolCall] {
        var out: [String: ToolCall] = [:]
        func add(_ sentence: String, _ call: ToolCall) {
            let k = key(sentence)
            guard !k.isEmpty else { return }
            out[k] = call
            out[key("please " + sentence)] = call
            out[key(sentence + " please")] = call
        }
        for (sentence, call) in fixed { add(sentence, call) }
        for minutes in 1...120 {
            let unit = minutes == 1 ? "minute" : "minutes"
            for lead in ["set a timer for", "timer for", "start a timer for", "set a"] {
                let tail = lead == "set a" ? "\(minutes) \(unit) timer" : "\(minutes) \(unit)"
                add("\(lead) \(tail)", ToolCall("timer.start", ["minutes": "\(minutes)"]))
            }
        }
        for level in 0...100 {
            for lead in volumeLeads { add("\(lead) \(level)", ToolCall("volume.set", ["level": "\(level)"])) }
            add("volume \(level) percent", ToolCall("volume.set", ["level": "\(level)"]))
        }
        for (spoken, app) in names(for: apps) {
            for verb in openVerbs { add("\(verb) \(spoken)", ToolCall("app.open", ["name": app])) }
            // Opening an app that is already running brings it to the front, so "switch to" opens too.
            for verb in focusVerbs { add("\(verb) \(spoken)", ToolCall("app.open", ["name": app])) }
        }
        return out
    }

    /// How each app can be called: its full name, and its last word when that names no other app
    /// ("chrome" for Google Chrome, but not "settings" when two apps end in it).
    static func names(for apps: [String]) -> [String: String] {
        var out: [String: String] = [:]
        var lastWords: [String: [String]] = [:]
        for app in apps {
            let full = key(app)
            guard !full.isEmpty else { continue }
            out[full] = app
            let words = full.split(separator: " ")
            if words.count > 1, let last = words.last, last.count >= 3 { lastWords[String(last), default: []].append(app) }
        }
        for (word, owners) in lastWords where owners.count == 1 && out[word] == nil { out[word] = owners[0] }
        return out
    }

    /// The same normal form as parlar's `format::local_key`: lowercase, apostrophes dropped, other
    /// punctuation a space, spaces collapsed.
    public static func key(_ text: String) -> String {
        var out = ""
        for c in text.lowercased() {
            if c == "'" || c == "\u{2019}" { continue }
            out.append(c.isLetter || c.isNumber ? c : " ")
        }
        return out.split(separator: " ").joined(separator: " ")
    }
}
