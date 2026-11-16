import Foundation
@testable import NovaCore
@testable import NovaClaudeConnector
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
    var links: [URL] = [], keys: [MediaKey] = [], countdowns: [(label: String, secondsLeft: Int)] = []
    var battery = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t82%; discharging; 3:10 remaining present: true\n"
    var wifiPower = "Wi-Fi Power (en0): On\n", wifiNetwork = "Current Wi-Fi Network: Home\n"
    /// Output by argument list, for the system tools (top, ps, df, sysctl).
    var extra: [String: String] = [:]

    func runningApps() -> [AppInfo] { apps }
    func installedApps() -> [String: URL] { installed }
    func open(app: URL) async -> Bool { opened.append(app); return true }
    func activate(bundleID: String) -> Bool { activated.append(bundleID); return true }
    func quit(bundleID: String) -> Bool { quit.append(bundleID); return true }
    func run(_ executable: URL, _ args: [String]) async -> ProcessRunner.Result {
        commands.append([executable.path] + args)
        if args == ["list"] { return .init(ok: true, out: shortcuts, err: "") }
        if args == ["-g", "batt"] { return .init(ok: true, out: battery, err: "") }
        if args == ["-getairportpower", "en0"] { return .init(ok: true, out: wifiPower, err: "") }
        if args == ["-getairportnetwork", "en0"] { return .init(ok: true, out: wifiNetwork, err: "") }
        if let out = extra[args.joined(separator: " ")] { return .init(ok: true, out: out, err: "") }
        if args.first == "-e", args[1].hasPrefix("output volume") { return .init(ok: true, out: volume + "\n", err: "") }
        return .init(ok: true, out: "", err: "")
    }
    func clipboard() -> String? { pasteboard }
    func setClipboard(_ text: String) -> Bool { pasteboard = text; return true }
    func open(url: URL) async -> Bool { links.append(url); return true }
    func press(_ key: MediaKey) -> Bool { keys.append(key); return true }
    func startTimer(seconds: Int, label: String) -> Bool { countdowns.append((label, seconds)); return true }
    func cancelTimers() -> Int { defer { countdowns = [] }; return countdowns.count }
    var homeFolder: URL { URL(fileURLWithPath: "/Users/me") }
    var openedFiles: [URL] = [], revealed: [URL] = [], drafts: [(to: String, subject: String, body: String)] = []
    func openFile(_ url: URL) async -> Bool { openedFiles.append(url); return true }
    func reveal(_ url: URL) -> Bool { revealed.append(url); return true }
    func composeMail(to: String, subject: String, body: String) async -> Bool { drafts.append((to, subject, body)); return true }
    var calendarAllowed = true
    var agenda: [CalendarItem] = [], todo: [CalendarItem] = [], addedReminders: [(String, Date?)] = [], addedEvents: [(String, Date)] = []
    func events(from: Date, to: Date) async -> [CalendarItem]? {
        calendarAllowed ? agenda.filter { ($0.start ?? from) >= from && ($0.start ?? from) < to } : nil
    }
    func reminders() async -> [CalendarItem]? { calendarAllowed ? todo : nil }
    func addReminder(title: String, due: Date?) async -> Bool? { guard calendarAllowed else { return nil }; addedReminders.append((title, due)); return true }
    func addEvent(title: String, start: Date, end: Date) async -> Bool? { guard calendarAllowed else { return nil }; addedEvents.append((title, start)); return true }
    func timers() -> [(label: String, secondsLeft: Int)] { countdowns }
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
        await voiceWithNoSessionAsksNovasOwnClaude()
        await claudeFirstSkipsTheBrain()
        await unclaimedTurnsGoToTheBrain()
        await theGateTakesOnlySureSafeCommands()
        await everydayToolsReadAndActSafely()
        await timersCountDownAndFire()
        await systemToolsReadOnlyAndShort()
        await filesAndMailDrafts()
        await calendarAndReminders()
        fallbackRules()
        await offlineModeHandsShortTurnsToNova()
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

    /// No Claude Code session takes the turn and Nova has no local brain: Nova's own session (a fake `claude` here,
    /// never the real one) gets the words in Nova's private folder, and the reply is shown and spoken.
    @MainActor func voiceWithNoSessionAsksNovasOwnClaude() async {
        var calls: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in calls.append(args); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        model.managed.metrics = nil
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nova-own-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        model.ownSessionFolder = tmp.appendingPathComponent("Workspace")
        let fake = tmp.appendingPathComponent("claude")
        let script = """
        #!/bin/sh
        printf '%s\\n' "$@" > "\(tmp.path)/args.txt"
        echo '{"type":"system","subtype":"init","cwd":"x","session_id":"fake-1","tools":[]}'
        echo '{"type":"assistant","message":{"model":"claude-haiku-5-5","content":[{"type":"text","text":"It is ten past ten."}]}}'
        echo '{"type":"result","subtype":"success","is_error":false,"total_cost_usd":0.001,"session_id":"fake-1","permission_denials":[]}'
        """
        try? script.write(to: fake, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        model.managed.claudeBinary = fake
        check(model.brain == nil) // the default: no local brain
        await model.answerWithBrain("what time is it")
        check(model.managed.folder == model.ownSessionFolder) // Nova's own private folder, not a project
        for _ in 0..<50 where model.managed.isRunning || calls.last?.first != "speak" { try? await Task.sleep(nanoseconds: 100_000_000) }
        check(calls.last == ["speak", "It is ten past ten."])
        check(model.toast == "It is ten past ten.")
        let args = (try? String(contentsOf: tmp.appendingPathComponent("args.txt"), encoding: .utf8)) ?? ""
        check(args.contains("what time is it") && args.contains("--strict-mcp-config")) // no MCP servers, no settings
        let attrs = try? FileManager.default.attributesOfItem(atPath: model.ownSessionFolder.path)
        check((attrs?[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        // A project opened in the Run tab is never used for a voice turn nobody clicked, trusted or not.
        let project = tmp.appendingPathComponent("project")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        model.managed.use(folder: project)
        model.managed.setTrust(true)
        // While that project session waits for your approval it is in use: the voice turn is refused.
        model.managed.pending = [ManagedSession.Denial(id: "a", tool: "Bash", detail: "ls", rule: "Bash(ls)")]
        let before = model.managed.lines.count
        await model.answerWithBrain("delete the build folder")
        check(model.managed.folder == project && model.managed.lines.count == before && !model.managed.isRunning)
        check(model.toast?.contains("didn't send it there") == true)
        // Idle, it is left behind: the turn runs in Nova's own folder, never in the project, and without its trust.
        model.managed.pending = []
        await model.answerWithBrain("what time is it")
        check(model.managed.folder == model.ownSessionFolder && !model.managed.trustFolderConfig)
        for _ in 0..<50 where model.managed.isRunning || model.hasOpenVoiceRun { try? await Task.sleep(nanoseconds: 100_000_000) }
        check(!model.managed.isRunning && !model.hasOpenVoiceRun)
        // Back on Nova's own folder, trust switched on by hand is turned off before a voice turn.
        model.managed.use(folder: model.ownSessionFolder)
        model.managed.setTrust(true)
        await model.answerWithBrain("what time is it")
        check(!model.managed.trustFolderConfig)
        for _ in 0..<50 where model.managed.isRunning { try? await Task.sleep(nanoseconds: 100_000_000) }
        // Only real requests reach Claude; acknowledgements, fragments and small talk never start a turn.
        check(CompanionModel.worthAskingClaude("what time is it") && CompanionModel.worthAskingClaude("fix the login test"))
        check(!CompanionModel.worthAskingClaude("okay") && !CompanionModel.worthAskingClaude("yeah sure")
              && !CompanionModel.worthAskingClaude("hmm") && !CompanionModel.worthAskingClaude("why"))
        let count = model.managed.lines.count
        await model.answerWithBrain("okay thanks")
        check(model.managed.lines.count == count && !model.managed.isRunning)
        // The switch off: nothing is sent, and the notch says why.
        model.settings.askClaudeWhenNoSession = false
        await model.answerWithBrain("what is the weather today")
        check(model.managed.lines.count == count && model.toast?.contains("Ask Claude when no session listens") == true)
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

    @MainActor func claudeFirstSkipsTheBrain() async {
        UserDefaults.standard.removeObject(forKey: CompanionModel.claudeFirstKey) // the default: Claude first
        var calls: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in calls.append(args); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        let mac = FakeMac()
        model.mac = mac
        let fake = FakeModels()
        model.brain = SecondBrain(models: fake)
        fake.reply = ModelReply(function: "volume_set", args: ["level": "20"])
        check(model.claudeFirst)
        await model.answerAsk(9, "turn it down to twenty percent") // the gate never holds a turn for the local model
        check(calls.last == ["verdict", "9", "pass"] && mac.commands.isEmpty)
        await model.answerWithBrain("turn it down to twenty percent") // no session took it: Claude, not the brain
        check(mac.commands.isEmpty && !calls.contains(["speak", "Volume set to 20."]))
    }

    @MainActor func unclaimedTurnsGoToTheBrain() async {
        UserDefaults.standard.set(false, forKey: CompanionModel.claudeFirstKey) // the local-router mode under test
        defer { UserDefaults.standard.removeObject(forKey: CompanionModel.claudeFirstKey) }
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
        check(mac.quit.isEmpty && calls.last == ["speak", "Quit Safari? Say yes to go ahead."]) // risky: asked, not run
        await model.answerWithBrain("yes") // no Claude here: the brain hears the answer
        check(mac.quit == ["com.apple.Safari"])
        await model.answerWithBrain("what is the capital of france")
        check(calls.last?.last?.contains("Claude") == true)
    }

    @MainActor func theGateTakesOnlySureSafeCommands() async {
        UserDefaults.standard.set(false, forKey: CompanionModel.claudeFirstKey) // the local-router mode under test
        defer { UserDefaults.standard.removeObject(forKey: CompanionModel.claudeFirstKey) }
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
        fake.reply = ModelReply(function: "app_quit", args: ["name": "Safari"])
        await model.answerAsk(4, "close safari") // sensitive: taken and read back for a yes
        check(calls.contains(["verdict", "4", "take"]) && calls.last == ["speak", "Quit Safari? Say yes to go ahead."] && mac.quit.isEmpty)
        await model.answerAsk(41, "yes but wait") // a conditional yes is not a yes
        check(calls.contains(["verdict", "41", "take"]) && calls.last == ["speak", "Okay, I won't."] && mac.quit.isEmpty)
        await model.answerAsk(42, "close safari")
        check(model.pendingApproval?.call.args["bundleID"] == "com.apple.Safari") // the exact app, not a name to match later
        await model.answerAsk(43, "yes go ahead")
        check(mac.quit == ["com.apple.Safari"] && calls.last == ["speak", "Asked Safari to quit."])
        check(CompanionModel.approvalQuestion(ToolCall("clipboard.write", ["text": "my new home address is twelve main street"]))
            == "Replace your clipboard with “my new home address is twelve…”? Say yes to go ahead.")
        let gone = await QuitApp().run(["name": "Safari", "bundleID": "com.example.gone"], on: mac)
        check(gone.say == "That app isn't open any more." && mac.quit.count == 1) // approved app closed meanwhile: nothing else quits
        await model.answerAsk(44, "close safari")
        await model.answerAsk(45, "please look at the failing tests in the payment module") // a new request cancels it
        check(model.pendingApproval == nil && mac.quit.count == 1)
        fake.reply = ModelReply(function: "app_quit", args: ["name": "photoshop"])
        await model.answerAsk(47, "close photoshop") // nothing by that name is open: never asked
        check(model.pendingApproval == nil && calls.last == ["speak", "That app isn't open."])
        fake.reply = ModelReply(function: "shortcut_run", args: ["name": "morning summary"])
        await model.answerAsk(48, "run my morning summary shortcut")
        check(calls.last == ["speak", "Run your Morning Summary Shortcut? Say yes to go ahead."]) // the exact name, read back
        check(model.pendingApproval?.call == ToolCall("shortcut.run", ["name": "Morning Summary"]))
        await model.runLocal("volume 30") // any other command in between cancels it
        check(model.pendingApproval == nil)
        model.pendingApproval = .init(call: ToolCall("app.quit", ["name": "Safari"]), expires: Date().addingTimeInterval(-1))
        await model.answerAsk(46, "yes") // too late: the question expired, "yes" is just a turn
        check(mac.quit.count == 1)
        await model.answerAsk(5, "what is the capital of france") // not a Mac command
        check(calls.last == ["verdict", "5", "pass"])
        fake.reply = ModelReply(function: "volume_set", args: [:]) // taken, but the model can't fill the level
        await model.answerAsk(7, "make it louder")
        check(calls.contains(["verdict", "7", "take"]) && calls.last == ["hear", "make it louder"]) // back to Claude, never lost
        fake.failing = true
        model.brain = SecondBrain(models: fake)
        await model.answerAsk(6, "what's running") // brain down: pass, never guess
        check(calls.last == ["verdict", "6", "pass"])
    }

    func everydayToolsReadAndActSafely() async {
        let mac = FakeMac()
        let bat = await BatteryStatus().run([:], on: mac)
        check(bat.say == "Battery at 82%, on battery power.")
        mac.battery = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t100%; charged; 0:00 remaining present: true\n"
        let full = await BatteryStatus().run([:], on: mac)
        check(full.say == "Battery at 100%, fully charged.")
        mac.battery = "Now drawing from 'AC Power'\n"
        let none = await BatteryStatus().run([:], on: mac)
        check(none.ok == false) // a desktop Mac: no battery line
        let wifi = await WifiStatus().run([:], on: mac)
        check(wifi.say == "Wi-Fi is on, connected to Home.")
        mac.wifiNetwork = "You are not associated with an AirPort network.\n"
        let hidden = await WifiStatus().run([:], on: mac)
        check(hidden.say == "Wi-Fi is on.")
        mac.wifiPower = "Wi-Fi Power (en0): Off\n"
        let off = await WifiStatus().run([:], on: mac)
        check(off.say == "Wi-Fi is off.")

        check(OpenLink.webURL("youtube dot com")?.absoluteString == "https://youtube.com")
        check(OpenLink.webURL("https://github.com/x")?.host == "github.com" && OpenLink.webURL("iitb.ac.in") != nil)
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "facetime://123", "hello", "", ".com",
                    "http://192.168.1.1/admin", "localhost:8080", "http://127.0.0.1", "https://[::1]/", "printer.local",
                    "https://user:pw@example.com", "https://example.com:8443", "router.home", "nas.lan", "1.1.1.1",
                    "0x7f.0.0.1", "0177.0.0.1", "127.1", "2130706433", "http://0x7f000001", "https://example.c0m"] {
            check(OpenLink.webURL(bad) == nil)
        }
        // where a name points: the local and private ranges, and that real names resolve to public ones
        check(HostCheck.isLocal([127, 0, 0, 1]) && HostCheck.isLocal([10, 1, 2, 3]) && HostCheck.isLocal([172, 20, 0, 1]))
        check(HostCheck.isLocal([192, 168, 1, 1]) && HostCheck.isLocal([169, 254, 9, 9]) && HostCheck.isLocal([100, 64, 0, 1]))
        check(!HostCheck.isLocal([8, 8, 8, 8]) && !HostCheck.isLocal([172, 32, 0, 1]) && !HostCheck.isLocal([1, 1, 1, 1]))
        check(HostCheck.isLocal([UInt8](repeating: 0, count: 15) + [1])) // ::1
        check(HostCheck.isLocal([0xFD] + [UInt8](repeating: 0, count: 15)) && HostCheck.isLocal([0xFE, 0x80] + [UInt8](repeating: 0, count: 14)))
        check(HostCheck.isLocal([UInt8](repeating: 0, count: 10) + [0xFF, 0xFF, 127, 0, 0, 1])) // ::ffff:127.0.0.1
        check(!HostCheck.isLocal([0x26, 0x06, 0x47, 0x00] + [UInt8](repeating: 0, count: 12)))
        let z = { (n: Int) in [UInt8](repeating: 0, count: n) }
        for ip in [[192, 0, 0, 8], [198, 18, 0, 1], [224, 0, 0, 1], [255, 255, 255, 255], [203, 0, 113, 5]] as [[UInt8]] {
            check(HostCheck.isLocal(ip))
        }
        check(HostCheck.isLocal([0x00, 0x64, 0xFF, 0x9B] + z(8) + [127, 0, 0, 1])) // NAT64 of loopback
        check(!HostCheck.isLocal([0x00, 0x64, 0xFF, 0x9B] + z(8) + [8, 8, 8, 8])) // NAT64 of a public one
        check(HostCheck.isLocal([0x20, 0x02, 192, 168, 1, 1] + z(10))) // 6to4 of a private one
        check(HostCheck.isLocal([0x20, 0x01, 0x00, 0x00] + z(12))) // Teredo
        check(HostCheck.isLocal([0xFF, 0x02] + z(14)) && HostCheck.isLocal([0x3F, 0xFF] + z(14)) == false) // multicast; 3fff is in 2000::/3
        check(HostCheck.isLocal([0x40] + z(15))) // outside 2000::/3
        check(HostCheck.isPublic("localhost") == false)
        let opened = await OpenLink().run(["url": "apple.com"], on: mac)
        check(opened.say == "Opened apple.com." && mac.links.last?.absoluteString == "https://apple.com")
        let search = await WebSearch().run(["query": "weather in hyderabad & delhi"], on: mac)
        check(search.ok && mac.links.last?.absoluteString == "https://duckduckgo.com/?q=weather%20in%20hyderabad%20%26%20delhi")

        let pause = await MusicControl().run(["action": "pause"], on: mac)
        let next = await MusicControl().run(["action": "next"], on: mac)
        let odd = await MusicControl().run(["action": "delete library"], on: mac)
        check(pause.say == "Paused." && next.say == "Next track." && odd.ok == false && mac.keys == [.playPause, .next])

        let noShortcut = await FocusMode().run(["on": "true"], on: mac)
        check(noShortcut.ok == false && noShortcut.say.contains("Nova Focus On"))
        mac.shortcuts += "Nova Focus On\n"
        let dnd = await FocusMode().run(["on": "true"], on: mac)
        check(dnd.say == "Do Not Disturb is on." && mac.commands.last == ["/usr/bin/shortcuts", "run", "Nova Focus On"])

        check(NovaTools.all.allSatisfy { NovaTools.tool(named: $0.name) != nil })
        for t in ["battery.status", "wifi.status", "timer.start", "timer.cancel", "timer.list", "link.open", "web.search", "music.control", "focus.set"] {
            check(NovaTools.tier(of: t) == .safe)
        }
        ClockNow.now = { Date(timeIntervalSince1970: 1_794_000_000) }
        let clock = await ClockNow().run([:], on: mac)
        check(clock.ok && clock.say.hasPrefix("It's ") && clock.say.contains(" AM, ") || clock.say.contains(" PM, "))
        let p = ToolPhrase.sentences(apps: [])
        check(p["set a timer for 10 minutes"] == ToolCall("timer.start", ["minutes": "10"]) && p["set a 1 minute timer"] != nil)
        check(p["pause"] == nil && p["pause the music"] == ToolCall("music.control", ["action": "pause"]))
        check(p["turn on do not disturb"] == ToolCall("focus.set", ["on": "true"]) && p["whats my battery"] == ToolCall("battery.status"))
    }

    func timersCountDownAndFire() async {
        let mac = FakeMac()
        let set = await StartTimer().run(["minutes": "1.5", "label": "pasta"], on: mac)
        check(set.say == "Timer set for 1 minute 30 seconds." && mac.countdowns.first?.secondsLeft == 90)
        for bad in ["0", "-3", "2000", "ten"] {
            let r = await StartTimer().run(["minutes": bad], on: mac)
            check(r.ok == false)
        }
        let left = await ListTimers().run([:], on: mac)
        check(left.say == "1 minute 30 seconds left on pasta.")
        let stopped = await CancelTimers().run([:], on: mac)
        let none = await CancelTimers().run([:], on: mac)
        check(stopped.say == "Timer stopped." && none.say == "There's no timer running.")
        check(StartTimer.spoken(3600) == "1 hour" && StartTimer.spoken(5400) == "1 hour 30 minutes")

        // the real countdown keeper: fires once with its label, and cancel stops the rest
        let center = TimerCenter()
        let fired = Fired()
        center.onFire = { label in fired.add(label) }
        check(center.start(seconds: 1, label: "tea") && center.start(seconds: 60, label: "laundry"))
        check(center.start(seconds: 0, label: "x") == false && center.start(seconds: 100_000, label: "x") == false)
        check(center.running().map(\.label) == ["tea", "laundry"])
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        check(fired.labels == ["tea"] && center.running().map(\.label) == ["laundry"])
        check(center.cancelAll() == 1 && center.running().isEmpty)
    }
    @MainActor func systemToolsReadOnlyAndShort() async {
        let mac = FakeMac()
        mac.extra["-l 1 -n 0"] = "Load Avg: 4.29\nCPU usage: 19.90% user, 14.62% sys, 65.46% idle \nPhysMem: 15G used (2772M wired, 2776M compressor), 134M unused.\n"
        mac.extra["-Ao pcpu=,comm= -r"] = " 96.1 /System/Library/PrivateFrameworks/CoreSuggestions.framework/Versions/A/Support/suggestd\n 13.6 /usr/sbin/coreaudiod\n 10.1 /Users/me/Applications/Toplet.app/Contents/MacOS/Toplet\n"
        mac.extra["-k /System/Volumes/Data"] = "Filesystem 1024-blocks Used Available Capacity\n/dev/disk3s5 239362496 193000000 16769164 92% 1 2 0% /System/Volumes/Data\n"
        mac.extra["-n kern.boottime"] = "{ sec = 1794025779, usec = 98785 } Sat Nov  7 09:59:39 2026\n"
        let cpu = await CPUStatus().run([:], on: mac)
        check(cpu.say == "The processor is 35% busy. Busiest: suggestd 96%, coreaudiod 14%, Toplet 10%.")
        let mem = await MemoryStatus().run([:], on: mac)
        check(mem.say == "15 gigabytes of memory in use, 134 megabytes free.")
        let disk = await DiskStatus().run([:], on: mac)
        check(disk.say == "16 gigabytes free of 228, 92% used.")
        ClockNow.now = { Date(timeIntervalSince1970: 1_794_025_779 + 86_400 + 3 * 3600) }
        let up = await UptimeStatus().run([:], on: mac)
        check(up.say == "This Mac has been on for 1 day 3 hours.")
        check(BusiestApps.shortName("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome") == "Google Chrome")
        for t in ["system.cpu", "system.memory", "system.disk", "system.uptime", "system.busiest"] { check(NovaTools.tier(of: t) == .safe) }
        check(CompanionModel.approvalQuestion(ToolCall("shortcut.run", ["name": "Morning Summary"])) == "Run your Morning Summary Shortcut? Say yes to go ahead.")
    }

    func filesAndMailDrafts() async {
        let mac = FakeMac()
        mac.extra["-onlyin /Users/me -name resume"] = [
            "/Users/me/code/site/node_modules/x/resume.js", "/Users/me/Desktop/github/app/dist/resume.pdf",
            "/Users/me/old/projects/resume.app", "/Users/me/.cache/resume.pdf",
            "/Users/me/Documents/resume.pdf", "/Users/me/Archive/2020/resume-old.docx",
        ].joined(separator: "\n")
        let found = await FindFile().run(["query": "resume"], on: mac)
        check(found.say == "Found resume.pdf in Documents; resume.app in projects; resume-old.docx in 2020.") // no build output, no hidden folders
        check(FileSearch.cleaned("my resume") == "resume" && FileSearch.cleaned("the budget file") == "budget" && FileSearch.cleaned("file") == "file")
        let opened = await OpenFile().run(["name": "my resume"], on: mac)
        check(opened.say == "Opened resume.pdf in Documents." && mac.openedFiles.map(\.path) == ["/Users/me/Documents/resume.pdf"])
        mac.extra["-onlyin /Users/me -name installer"] = "/Users/me/Downloads/installer.pkg\n/Users/me/Desktop/run.command\n"
        let script = await OpenFile().run(["name": "installer"], on: mac)
        check(script.ok == false && mac.openedFiles.count == 1) // apps, scripts and installers never open by voice
        let shown = await RevealFile().run(["name": "resume"], on: mac)
        check(shown.ok && mac.revealed.map(\.lastPathComponent) == ["resume.pdf"])
        let none = await FindFile().run(["query": "nothing here"], on: mac)
        check(none.say == "I couldn't find a file called nothing here.")
        for ext in ["app", "command", "sh", "pkg", "dmg", "scpt", "workflow", "webloc", "jar", "py", "terminal", "fileloc", "zzz",
                    "html", "htm", "xhtml", "svg", "shortcut", "wflow", "xpc", "plugin", "bundle", "osax", "qlgenerator", "appex",
                    "url", "vbs", "ps1", "playground", "itermcolors", "xml", "svgz", "shtml", "mhtml", "webarchive"] {
            check(!FileSearch.isDocument(URL(fileURLWithPath: "/x/y.\(ext)")))
        }
        check(!FileSearch.isDocument(URL(fileURLWithPath: "/x/README"))) // no extension: never a document
        for ext in ["pdf", "txt", "png", "jpg", "mp4", "docx", "xlsx", "pptx", "md", "csv", "rtf"] {
            check(FileSearch.isDocument(URL(fileURLWithPath: "/x/y.\(ext)")))
        }
        // the real check on disk: a link named like a document but pointing at a script never opens
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-open-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let evil = dir.appendingPathComponent("evil.command")
        try? "#!/bin/sh\necho hi\n".write(to: evil, atomically: true, encoding: .utf8)
        let link = dir.appendingPathComponent("report.pdf")
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: evil)
        let exec = dir.appendingPathComponent("notes.txt")
        try? "x".write(to: exec, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exec.path)
        let live = LiveMac()
        let viaLink = await live.openFile(link)
        let executable = await live.openFile(exec)
        check(!viaLink && !executable) // refused before anything opens

        let named = await DraftMail().run(["to": "Ravi", "body": "I'll be ten minutes late to the standup"], on: mac)
        check(named.say == "Draft ready for Ravi. Add their address, then send it yourself." && mac.drafts.last?.to == "")
        check(mac.drafts.last?.subject == "I'll be ten minutes late to")
        let addressed = await DraftMail().run(["to": "ravi@example.com", "body": "Running late"], on: mac)
        check(addressed.say == "Draft ready. Check it and press Send yourself." && mac.drafts.last?.to == "ravi@example.com")
        for bad in ["ravi@example.com?bcc=x@y.com", "a@b.com,c@d.com", "Ravi <ravi@example.com>", "ravi@localhost"] {
            check(!DraftMail.isAddress(bad)) // nothing extra rides into the mailto link
        }
        let empty = await DraftMail().run(["to": "ravi@example.com", "body": " "], on: mac)
        check(empty.ok == false)
        for t in ["file.find", "file.open", "file.reveal", "mail.draft"] { check(NovaTools.tier(of: t) == .safe) }
    }

    @MainActor func calendarAndReminders() async {
        // "Today" is the real current day at 5:00 PM local time: NSDataDetector reads "6pm" and
        // "tomorrow" against the system clock, so a fixed calendar date would fail once it passes.
        // at(8, …) is today, at(9, …) is tomorrow.
        let cal = Calendar.current
        let realToday = cal.startOfDay(for: Date())
        let at = { (d: Int, h: Int, m: Int) in
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: d - 8, to: realToday)!)!
        }
        let now = at(8, 17, 0)
        ClockNow.now = { now }
        check(SpokenDate.find(in: "remind me to call mom at 6pm", now: now) == at(8, 18, 0))
        check(SpokenDate.find(in: "tomorrow at 9am", now: now) == at(9, 9, 0))
        check(SpokenDate.find(in: "at 6", now: now) == at(8, 18, 0)) // "at 6" in the evening is the coming 6, not this morning's
        check(SpokenDate.find(in: "call mom at six", now: now) == at(8, 18, 0) && SpokenDate.find(in: "at 4:30", now: now) == at(9, 4, 30))
        check(SpokenDate.find(in: "tomorrow at nine", now: now) == at(9, 9, 0))
        let morning = at(8, 8, 0)
        check(SpokenDate.find(in: "at 6 pm", now: morning) == at(8, 18, 0)) // an explicit pm is the detector's, not the next 6
        check(SpokenDate.find(in: "remind me to buy milk", now: now) == nil) // no time said: none invented
        check(SpokenDate.spoken(at(9, 9, 0), now: now) == "tomorrow at 9:00 AM")

        let mac = FakeMac()
        mac.agenda = [CalendarItem(title: "Standup", start: at(8, 9, 0)), CalendarItem(title: "Demo with Priya", start: at(8, 18, 30)),
                      CalendarItem(title: "Holiday", start: at(9, 0, 0), allDay: true), CalendarItem(title: "1:1", start: at(9, 11, 0))]
        let today = await CalendarDay(name: "calendar.today", summary: "", offset: 0).run([:], on: mac)
        check(today.say == "Today: 6:30 PM Demo with Priya.") // only what's still ahead today
        let tomorrow = await CalendarDay(name: "calendar.tomorrow", summary: "", offset: 1).run([:], on: mac)
        check(tomorrow.say == "Tomorrow: Holiday; 11:00 AM 1:1.")
        let next = await NextEvent().run([:], on: mac)
        check(next.say == "Next: Demo with Priya, today at 6:30 PM.")
        mac.todo = [CalendarItem(title: "Pay rent", start: at(9, 10, 0)), CalendarItem(title: "Buy milk", start: nil)]
        let list = await ListReminders().run([:], on: mac)
        check(list.say == "Reminders: Pay rent, tomorrow at 10:00 AM; Buy milk.")
        let added = await AddReminder().run(["title": "call mom", "spoken": "remind me to call mom at 6pm"], on: mac)
        check(added.say == "Reminder set: call mom, today at 6:00 PM." && mac.addedReminders.last?.1 == at(8, 18, 0))
        let noTime = await AddReminder().run(["title": "buy milk", "spoken": "remind me to buy milk"], on: mac)
        check(noTime.say == "Reminder added: buy milk." && mac.addedReminders.last?.1 == nil)
        let noTitle = await AddReminder().run(["title": " "], on: mac)
        check(noTitle.ok == false)

        // adding an event is read back with its exact time first
        let call = await NovaTools.resolve(ToolCall("calendar.add", ["title": "Dentist", "spoken": "put dentist on my calendar tomorrow at 10am"]), on: mac)
        check(call?.args["start"] == String(Int(at(9, 10, 0).timeIntervalSince1970)))
        check(CompanionModel.approvalQuestion(call!).hasPrefix("Add Dentist to your calendar, tomorrow at 10:00 AM?"))
        let noWhen = await NovaTools.resolve(ToolCall("calendar.add", ["title": "Dentist", "spoken": "add dentist to my calendar"]), on: mac)
        check(noWhen == nil) // no time said: nothing to approve
        let event = await AddEvent().run(call!.args, on: mac)
        check(event.say == "Added Dentist, tomorrow at 10:00 AM." && mac.addedEvents.last?.1 == at(9, 10, 0))
        check(NovaTools.tier(of: "calendar.add") == .sensitive && NovaTools.tier(of: "reminder.create") == .safe)

        mac.calendarAllowed = false
        let denied = await NextEvent().run([:], on: mac)
        check(denied.ok == false && denied.say.contains("System Settings"))
        ClockNow.now = { Date() }
    }

    func fallbackRules() {
        var f = Fallback()
        check(f.reason == nil)
        f.claudeFailed("API Error: 500 internal server error")
        check(f.reason == nil) // a passing server error isn't a limit
        f.claudeFailed("You've hit your session limit · resets 7:50pm (Asia/Calcutta)") // the real wording
        check(f.reason == .usageLimit)
        f.offline = true
        check(f.reason == .offline) // offline explains more than the limit
        f.manual = true
        check(f.reason == .manual)
        f.manual = false; f.offline = false; f.claudeAnswered()
        check(f.reason == nil)
        check(Fallback.announcement(from: nil, to: .offline)?.contains("offline") == true)
        check(Fallback.announcement(from: .manual, to: nil) == "Offline mode off. Claude's back.")
        check(Fallback.announcement(from: .offline, to: .offline) == nil) // no repeat
        // No local brain (the default): it must never promise to answer locally.
        for reason in [Fallback.Reason.offline, .usageLimit] {
            let said = Fallback.announcement(from: nil, to: reason, localBrain: false) ?? ""
            check(!said.isEmpty && !said.lowercased().contains("local") && !said.contains("myself"))
        }
        check(Fallback.announcement(from: .usageLimit, to: nil, localBrain: false) == "Claude's back.")
        check(Fallback.announcement(from: nil, to: .manual, localBrain: false) == nil)
        let line = #"{"type":"assistant","isApiErrorMessage":true,"error":"rate_limit","message":{"role":"assistant","content":[{"type":"text","text":"You've hit your weekly limit · resets Oct 28 at 4:30am"}]}}"#
        check(TranscriptParser.parse(line: line) == [.apiError("You've hit your weekly limit · resets Oct 28 at 4:30am")])
    }

    @MainActor func offlineModeHandsShortTurnsToNova() async {
        var calls: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in calls.append(args); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        model.mac = FakeMac()
        let fake = FakeModels()
        model.brain = SecondBrain(models: fake)
        await model.runLocal("Offline mode on")
        check(model.fallback.reason == .manual)
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(calls.last?.first == "speak" && calls.last?.last?.hasPrefix("Offline mode on") == true)
        await model.answerAsk(9, "what is the capital of france") // Claude would normally get this; the model says nothing
        check(calls.contains(["verdict", "9", "take"]) && calls.last == ["speak", Fallback.cantDo(.manual)])
        let code = "This reverses the words.\n```python\ndef reverse_words(s):\n    return ' '.join(s.split()[::-1])\n```"
        fake.reply = ModelReply(text: code)
        await model.answerAsk(12, "write a python function to reverse words") // offline: the local model answers
        check(calls.contains(["verdict", "12", "take"]) && calls.last == ["speak", "This reverses the words. The code's on screen."])
        check(model.toast == code) // the code is shown, never spoken or run
        model.dismissToast()
        check(model.toast == nil) // the notch's close button clears it at once
        fake.reply = ModelReply()
        await model.answerAsk(10, "what's running") // a Mac command still runs
        check(calls.last == ["speak", "Open: Google Chrome, Safari."])
        await model.runLocal("go online")
        check(model.fallback.reason == nil)
        await model.answerAsk(11, "what is the capital of france")
        check(calls.contains(["verdict", "11", "pass"])) // back to normal: Claude gets it
        check(CompanionModel.modePhrases.keys.allSatisfy { ToolPhrase.sentences(apps: ["Safari"])[$0] == nil }) // no clash with tools
    }
}

final class Fired: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    func add(_ s: String) { lock.lock(); all.append(s); lock.unlock() }
    var labels: [String] { lock.lock(); defer { lock.unlock() }; return all }
}
