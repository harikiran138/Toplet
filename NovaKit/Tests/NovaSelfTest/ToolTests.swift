import Foundation
@testable import NovaCore
@testable import NovaTools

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
}
