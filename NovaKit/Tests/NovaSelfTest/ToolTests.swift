import Foundation
@testable import NovaCore
@testable import NovaVoice
@testable import NovaCompanionUI
@testable import NovaTools
@testable import NovaBrain

/// A Mac that opens nothing: it records what the tools asked for.
final class FakeMac: MacSystem, @unchecked Sendable {
    var apps: [AppInfo] = [AppInfo(name: "Safari", bundleID: "com.apple.Safari", isActive: true),
                           AppInfo(name: "Google Chrome", bundleID: "com.google.Chrome")]
    var installed: [String: URL] = ["Safari": URL(fileURLWithPath: "/Applications/Safari.app"),
                                    "Google Chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                                    "System Settings": URL(fileURLWithPath: "/System/Applications/System Settings.app")]
    var shortcuts = "Morning Summary\nwork\noffice work zoho\n"
    var volume = "42"
    var pasteboard: String? = "copied text"
    var opened: [URL] = [], activated: [String] = [], quit: [String] = [], commands: [[String]] = []

    func runningApps() -> [AppInfo] { apps }
    func installedApps() -> [String: URL] { installed }
    func open(app: URL) async -> Bool { opened.append(app); return true }
    func activate(bundleID: String) -> Bool { activated.append(bundleID); return true }
    func quit(bundleID: String) -> Bool { quit.append(bundleID); return true }
    func run(_ executable: URL, _ args: [String]) async -> ProcessRunner.Result {
        commands.append([executable.path] + args)
        if args == ["list"] { return .init(ok: true, out: shortcuts, err: "") }
        if args.first == "-e", args[1].hasPrefix("output volume") { return .init(ok: true, out: volume + "\n", err: "") }
        return .init(ok: true, out: "", err: "")
    }
    func clipboard() -> String? { pasteboard }
    func setClipboard(_ text: String) -> Bool { pasteboard = text; return true }
}

/// A tool that forgot to declare its tier.
private struct Undeclared: NovaTool {
    let name = "test.undeclared"
    let summary = "No tier"
    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult { .done("ran") }
}

struct ToolTests {
    @MainActor func run() async {
        tiersAreDeclaredAndUnknownIsCritical()
        appNamesMatchHowPeopleSayThem()
        await appsOpenFocusAndQuit()
        await shortcutsRunOnlyByTheirRealName()
        await volumeTakesOnlyANumber()
        await theGateAsksForEverythingButSafe()
        phrasesAreExactAndSafeOnly()
        await localTurnsRunTheToolAndSpeak()
        await unclaimedTurnsGoToTheBrain()
        await theGateTakesOnlySureSafeCommands()
    }

    func tiersAreDeclaredAndUnknownIsCritical() {
        check(Undeclared().tier == .critical) // forgetting the tier never makes a tool harmless
        check(NovaTools.tier(of: "nothing.like.this") == .critical)
        check(NovaTools.tier(of: "app.open") == .safe && NovaTools.tier(of: "APP.OPEN") == .safe)
        check(NovaTools.tier(of: "app.quit") == .sensitive && NovaTools.tier(of: "shortcut.run") == .sensitive)
        check(NovaTools.tier(of: "clipboard.read") == .sensitive && NovaTools.tier(of: "clipboard.write") == .sensitive)
        check(Set(NovaTools.all.map(\.name)).count == NovaTools.all.count) // names are unique
        check(NovaTools.all.allSatisfy { !$0.summary.isEmpty && $0.name == $0.name.lowercased() })
    }

    func appNamesMatchHowPeopleSayThem() {
        let names = ["Safari", "Google Chrome", "System Settings", "Notes", "Notes Helper"]
        check(AppMatch.best("chrome", in: names) == "Google Chrome")
        check(AppMatch.best("Safari.app", in: names) == "Safari")
        check(AppMatch.best("settings", in: names) == "System Settings") // a word inside the name
        check(AppMatch.best("goo", in: names) == "Google Chrome") // a prefix
        check(AppMatch.best("notes", in: names) == "Notes") // exact beats a longer prefix match
        check(AppMatch.best("photoshop", in: names) == nil)
        check(AppMatch.best("", in: names) == nil && AppMatch.best("  ", in: names) == nil)
    }

    func appsOpenFocusAndQuit() async {
        let mac = FakeMac()
        let opened = await OpenApp().run(["name": "chrome"], on: mac)
        check(opened == ToolResult(ok: true, say: "Opened Google Chrome."))
        check(mac.opened.map(\.lastPathComponent) == ["Google Chrome.app"])
        let missing = await OpenApp().run(["name": "photoshop"], on: mac)
        check(missing.ok == false && mac.opened.count == 1)
        let noName = await OpenApp().run([:], on: mac)
        check(noName.say == "Which app?")
        let focused = await FocusApp().run(["name": "chrome"], on: mac)
        check(focused.ok && mac.activated == ["com.google.Chrome"])
        let notOpen = await FocusApp().run(["name": "notes"], on: mac)
        check(notOpen.say == "That app isn't open.")
        let quit = await QuitApp().run(["name": "safari"], on: mac)
        check(quit.ok && mac.quit == ["com.apple.Safari"])
        let list = await ListApps().run([:], on: mac)
        check(list.say == "Open: Google Chrome, Safari.")
    }

    func shortcutsRunOnlyByTheirRealName() async {
        let mac = FakeMac()
        let list = await ListShortcuts().run([:], on: mac)
        check(list.say == "Your Shortcuts: Morning Summary, work, office work zoho.")
        let ran = await RunShortcut().run(["name": "morning summary"], on: mac)
        check(ran.say == "Ran Morning Summary.")
        check(mac.commands.last == ["/usr/bin/shortcuts", "run", "Morning Summary"]) // the real name, as argv
        let before = mac.commands.count
        let bogus = await RunShortcut().run(["name": "delete everything; rm -rf ~"], on: mac)
        check(bogus.ok == false)
        check(mac.commands.count == before + 1 && mac.commands.last == ["/usr/bin/shortcuts", "list"]) // listed, never run
    }

    func volumeTakesOnlyANumber() async {
        let mac = FakeMac()
        let level = await GetVolume().run([:], on: mac)
        check(level.say == "The volume is at 42.")
        let set = await SetVolume().run(["level": "30"], on: mac)
        check(set.say == "Volume set to 30.")
        check(mac.commands.last == ["/usr/bin/osascript", "-e", "set volume output volume 30"])
        let before = mac.commands.count
        for bad in ["101", "-1", "30 with output muted", "\" & do shell script \"id", ""] {
            let refused = await SetVolume().run(["level": bad], on: mac)
            check(refused.ok == false)
        }
        check(mac.commands.count == before) // no bad value ever reached the script
    }

    func theGateAsksForEverythingButSafe() async {
        let mac = FakeMac()
        var asked: [String] = []
        let ok = await NovaToolRunner.run("app.open", ["name": "safari"], on: mac) { tool, _ in asked.append(tool); return true }
        check(ok.ok && asked.isEmpty) // safe: no question
        let no = await NovaToolRunner.run("app.quit", ["name": "safari"], on: mac) { tool, tier in asked.append("\(tool):\(tier)"); return false }
        check(no == ToolResult(ok: false, say: "Okay, I won't.") && mac.quit.isEmpty && asked == ["app.quit:sensitive"])
        let yes = await NovaToolRunner.run("clipboard.read", on: mac) { _, _ in true }
        check(yes.say == "copied text")
        let unknown = await NovaToolRunner.run("rm.everything", on: mac) { _, _ in true }
        check(unknown.ok == false)
    }

    func phrasesAreExactAndSafeOnly() {
        let p = ToolPhrase.sentences(apps: ["Safari", "Google Chrome", "System Settings", "Zoho Settings", "Notes"])
        check(p["open safari"] == ToolCall("app.open", ["name": "Safari"]))
        check(p["please open google chrome"] == ToolCall("app.open", ["name": "Google Chrome"]))
        check(p["switch to chrome"] == ToolCall("app.open", ["name": "Google Chrome"])) // unique last word
        check(p["open settings"] == nil) // two apps end in "settings": never guessed
        check(p["volume 30"] == ToolCall("volume.set", ["level": "30"]) && p["set the volume to 100"] != nil)
        check(p["volume 101"] == nil && p["whats the volume"] == ToolCall("volume.get"))
        check(p["open safari and check the pull request"] == nil) // longer requests stay with Claude
        check(Set(p.values.map(\.tool)).allSatisfy { NovaTools.tier(of: $0) == .safe }) // no sentence reaches a risky tool
        check(p.keys.allSatisfy { $0 == ToolPhrase.key($0) }) // keys are already in parlar's normal form
        check(ToolPhrase.key("  What's  the VOLUME? ") == "whats the volume" && ToolPhrase.key("Google-Chrome.") == "google chrome")
    }

    @MainActor func localTurnsRunTheToolAndSpeak() async {
        var calls: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in calls.append(args); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        let mac = FakeMac()
        model.mac = mac
        model.localSentencesFile = FileManager.default.temporaryDirectory.appendingPathComponent("nova-local-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: model.localSentencesFile) }
        model.brain = SecondBrain(models: FakeModels()) // never the real Ollama in a self-test
        await model.refreshToolPhrases()
        check(calls.suffix(2) == [["local", model.localSentencesFile.path], ["gate", "400"]])
        let written = (try? String(contentsOf: model.localSentencesFile, encoding: .utf8)) ?? ""
        check(written.contains("open safari\n") && written.contains("volume 30"))
        let down = FakeModels()
        down.failing = true
        model.brain = SecondBrain(models: down)
        await model.refreshToolPhrases()
        check(calls.last == ["gate", "0"]) // brain unavailable: the gate is off, turns aren't held
        down.failing = false
        await model.refreshToolPhrases()
        check(calls.last == ["gate", "400"]) // back: re-armed on the next refresh
        let attrs = try? FileManager.default.attributesOfItem(atPath: model.localSentencesFile.path)
        check((attrs?[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        await model.runLocal("Open Safari!")
        check(mac.opened.map(\.lastPathComponent) == ["Safari.app"] && calls.last == ["speak", "Opened Safari."])
        await model.runLocal("volume 30")
        check(mac.commands.last == ["/usr/bin/osascript", "-e", "set volume output volume 30"])
        await model.runLocal("delete my files")
        check(calls.last == ["speak", "I didn't catch which command that was."])
        let readOnly = SafetyTests.makeModel(readOnly: true, parlar: parlar)
        readOnly.mac = FakeMac()
        let before = calls.count
        await readOnly.runLocal("open safari")
        check(calls.count == before) // a read-only Nova (snapshots) never acts
    }

    @MainActor func unclaimedTurnsGoToTheBrain() async {
        var calls: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in calls.append(args); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        let mac = FakeMac()
        model.mac = mac
        let fake = FakeModels()
        model.brain = SecondBrain(models: fake)
        fake.reply = ModelReply(function: "volume_set", args: ["level": "20"])
        await model.answerWithBrain("turn it down to twenty percent")
        check(mac.commands.last == ["/usr/bin/osascript", "-e", "set volume output volume 20"] && calls.last == ["speak", "Volume set to 20."])
        fake.reply = ModelReply(function: "app_quit", args: ["name": "Safari"])
        await model.answerWithBrain("close safari")
        check(mac.quit.isEmpty && calls.last?.last?.contains("needs your OK") == true) // risky: declined, not run
        await model.answerWithBrain("what is the capital of france")
        check(calls.last?.last?.contains("Claude") == true)
    }

    @MainActor func theGateTakesOnlySureSafeCommands() async {
        var calls: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in calls.append(args); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        let mac = FakeMac()
        model.mac = mac
        let fake = FakeModels()
        model.brain = SecondBrain(models: fake)
        await model.answerAsk(3, "what's running")
        check(calls.contains(["verdict", "3", "take"]) && calls.last == ["speak", "Open: Google Chrome, Safari."])
        await model.answerAsk(4, "close safari") // sure, but not safe: Claude keeps it
        check(calls.last == ["verdict", "4", "pass"] && mac.quit.isEmpty)
        await model.answerAsk(5, "what is the capital of france") // not a Mac command
        check(calls.last == ["verdict", "5", "pass"])
        fake.failing = true
        model.brain = SecondBrain(models: fake)
        await model.answerAsk(6, "what's running") // brain down: pass, never guess
        check(calls.last == ["verdict", "6", "pass"])
    }
}
