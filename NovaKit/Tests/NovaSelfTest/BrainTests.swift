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
        ("app.quit", ["quit", "close", "exit", "shut"]),
        ("apps.list", ["running", "apps are open"]),
        ("volume.set", ["louder", "lower", "volume 30", "fifty", "mute", "turn it", "down"]),
        ("volume.get", ["what's the volume", "volume level", "loud", "how loud"]),
        ("shortcuts.list", ["list my shortcuts", "shortcuts do i"]),
        ("shortcut.run", ["shortcut"]),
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
        await phrasesNeedNoModel()
        await routerPicksAndFillsArguments()
        await unknownAndBrokenAreDeclined()
        cosineIsSane()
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

    func cosineIsSane() {
        check(abs(SecondBrain.cosine([1, 0], [1, 0]) - 1) < 1e-9 && abs(SecondBrain.cosine([1, 0], [0, 1])) < 1e-9)
        check(SecondBrain.cosine([], []) == -1 && SecondBrain.cosine([0, 0], [1, 1]) == -1 && SecondBrain.cosine([1], [1, 2]) == -1)
    }
}
