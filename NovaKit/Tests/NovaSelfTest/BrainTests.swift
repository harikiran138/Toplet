import Foundation
@testable import NovaBrain
@testable import NovaTools

/// Models that answer from tables: each text embeds to a one-hot vector by the tool its words point
/// at, and the chat model returns a fixed reply. Enough to test the brain's decisions without Ollama.
final class FakeModels: LocalModels, @unchecked Sendable {
    var embedCalls = 0, chatCalls = 0
    var reply = ModelReply()
    var failing = false
    static let axes: [(String, [String])] = [
        ("app.open", ["open", "launch", "switch", "bring", "start", "pull up", "chrome"]),
        ("app.focus", ["to the front", "already open", "to the top"]),
        ("app.quit", ["quit", "close", "exit", "shut"]),
        ("apps.list", ["running", "apps are open"]),
        ("volume.set", ["louder", "lower", "volume 30", "fifty", "mute", "turn it", "down"]),
        ("volume.get", ["what's the volume", "volume level", "loud", "how loud"]),
        ("shortcuts.list", ["list my shortcuts", "shortcuts do i"]),
        ("shortcut.run", ["shortcut"]),
        ("battery.status", ["battery"]),
        ("wifi.status", ["wifi", "online"]),
        ("timer.start", ["timer for", "countdown for"]),
        ("timer.cancel", ["stop the timer", "cancel my countdown", "turn off the timer"]),
        ("timer.list", ["left on"]),
        ("link.open", ["dot com", ".com", "website"]),
        ("web.search", ["search for", "google", "look up"]),
        ("music.control", ["song", "music", "track", "playback"]),
        ("focus.set", ["disturb", "notifications", "focus mode"]),
        ("clock.now", ["what time", "date today", "what day"]),
        ("system.cpu", ["processor", "cpu usage", "working hard"]),
        ("system.memory", ["memory", "ram"]),
        ("system.disk", ["disk", "storage", "free space"]),
        ("system.uptime", ["been on", "restart"]),
        ("system.busiest", ["slowing", "most cpu", "apps are using"]),
        ("clipboard.read", ["clipboard", "copy"]),
        ("clipboard.write", ["to my clipboard", "on the clipboard", "copy the text"]),
        ("file.find", ["find my", "where is the", "search my files"]),
        ("file.open", ["quarterly", "resume pdf", "file called", "document", "spreadsheet", "slides", "plan doc"]),
        ("file.reveal", ["finder", "on disk", "reveal"]),
        ("mail.draft", ["email", "mail to"]),
        ("calendar.today", ["calendar today", "meetings today", "schedule today"]),
        ("calendar.tomorrow", ["calendar tomorrow", "meetings tomorrow", "schedule tomorrow"]),
        ("calendar.next", ["next meeting", "next call", "coming up next"]),
        ("reminders.list", ["my reminders", "need to do"]),
        ("reminder.create", ["remind me to", "set a reminder"]),
        ("calendar.add", ["add a meeting", "on my calendar", "schedule a call"]),
    ]

    func embed(_ texts: [String]) async throws -> [[Double]] {
        if failing { throw BrainError.unavailable }
        embedCalls += 1
        return texts.map { text in
            let t = text.lowercased()
            var v = Self.axes.map { _, words in Double(words.filter { t.contains($0) }.count) }
            v.append(0.3) // a shared baseline, so an unrelated sentence still has a small similarity
            return v
        }
    }

    func chat(system: String, user: String, tools: [ToolSpec]) async throws -> ModelReply {
        if failing { throw BrainError.unavailable }
        chatCalls += 1
        return reply
    }
}

struct BrainTests {
    func run() async {
        everyExampleHitsAnAxis()
        await phrasesNeedNoModel()
        await routerPicksAndFillsArguments()
        await unknownAndBrokenAreDeclined()
        cosineIsSane()
        appNamesAreHiddenFromTheRouter()
    }

    func phrasesNeedNoModel() async {
        let models = FakeModels()
        let brain = SecondBrain(models: models, apps: ["Safari"])
        let d = await brain.decide("Open Safari!")
        check(d.call == ToolCall("app.open", ["name": "Safari"]) && d.step == .phrase)
        check(models.embedCalls == 0 && models.chatCalls == 0)
    }

    func routerPicksAndFillsArguments() async {
        let models = FakeModels()
        let brain = SecondBrain(models: models)
        let list = await brain.decide("what's running")
        check(list.call == ToolCall("apps.list") && list.step == .router && models.chatCalls == 0) // no arguments: no chat model
        models.reply = ModelReply(function: "volume_set", args: ["level": "20", "extra": "x"])
        let down = await brain.decide("turn it down to twenty percent")
        check(down.call == ToolCall("volume.set", ["level": "20"]) && down.step == .model) // unknown arguments dropped
        check(models.chatCalls == 1)
        models.reply = ModelReply(function: "mail_draft", args: ["to": "priya@example.com", "body": "About the demo"])
        let invented = await brain.decide("write an email to priya about the demo")
        check(invented.call?.args["to"] == "priya") // an address nobody said is dropped
        models.reply = ModelReply(function: "mail_draft", args: ["to": "priya@acme.in", "body": "About the demo"])
        let said = await brain.decide("write an email to priya@acme.in about the demo")
        check(said.call?.args["to"] == "priya@acme.in")
        let embedsBefore = models.embedCalls
        _ = await brain.decide("what's running")
        check(models.embedCalls == embedsBefore + 1) // the example index is built once; each turn embeds only itself
    }

    func unknownAndBrokenAreDeclined() async {
        let models = FakeModels()
        let brain = SecondBrain(models: models)
        let offTopic = await brain.decide("what is the capital of france")
        check(offTopic.call == nil && offTopic.say.contains("Claude") && (offTopic.score ?? 1) < 0.5)
        models.reply = ModelReply(function: "volume_set", args: [:]) // the model left the level out
        let vague = await brain.decide("make it louder")
        check(vague.call == nil && vague.step == .model)
        models.reply = ModelReply(function: "app_quit", args: ["name": "Safari"]) // the model named another tool
        let wrong = await brain.decide("make it louder")
        check(wrong.call == nil)
        models.failing = true
        let down = await SecondBrain(models: models).decide("open chrome please now")
        check(down.call == nil && down.say.contains("isn't available"))
    }

    /// The fake embeds an example with no keyword like off-topic text; keep every example on an axis.
    func everyExampleHitsAnAxis() {
        for list in SecondBrain.examples.values {
            for phrase in list { check(FakeModels.axes.contains { _, words in words.contains { phrase.lowercased().contains($0) } }) }
        }
        check(Set(SecondBrain.specs.map(\.tool)) == Set(SecondBrain.examples.keys)) // every offered tool has examples
        check(SecondBrain.specs.allSatisfy { NovaTools.tool(named: $0.tool) != nil }) // and is a real tool
    }

    func appNamesAreHiddenFromTheRouter() {
        let names = SecondBrain.appWords(["Google Chrome", "Safari", "TV", "Music", "Notes"])
        check(names.first == "google chrome" && names.contains("chrome") && !names.contains("tv")) // too short to hide
        check(!names.contains("music") && !names.contains("notes")) // everyday words keep their meaning
        check(SecondBrain.withoutApps("play some music", names) == "play some music")
        check(SecondBrain.withoutApps("Can you pull up Google Chrome?", names) == "can you pull up the app?")
        check(SecondBrain.withoutApps("what's on safari", names) == "what's on the app") // the rest is left as said
        check(SecondBrain.withoutApps("close the safari", names) == "close the app")
        check(SecondBrain.withoutApps("refactor the payment module", names) == "refactor the payment module")
    }

    func cosineIsSane() {
        check(abs(SecondBrain.cosine([1, 0], [1, 0]) - 1) < 1e-9 && abs(SecondBrain.cosine([1, 0], [0, 1])) < 1e-9)
        check(SecondBrain.cosine([], []) == -1 && SecondBrain.cosine([0, 0], [1, 1]) == -1 && SecondBrain.cosine([1], [1, 2]) == -1)
    }
}
