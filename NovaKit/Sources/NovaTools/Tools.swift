import Foundation
import NovaCore

// The first slice of tools: apps, Shortcuts, volume, clipboard. Tiers follow round 2 §4: launch,
// focus and read are safe; anything that can lose work or expose private text is sensitive.

private let shortcutsTool = URL(fileURLWithPath: "/usr/bin/shortcuts")
private let osascript = URL(fileURLWithPath: "/usr/bin/osascript")

struct ListApps: NovaTool {
    let name = "apps.list"
    let summary = "Say which apps are open"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let names = mac.runningApps().map(\.name).sorted()
        return names.isEmpty ? .done("No apps are open.") : .done("Open: \(names.joined(separator: ", ")).")
    }
}

struct OpenApp: NovaTool {
    let name = "app.open"
    let summary = "Open an app by name (name)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let spoken = args["name"], !spoken.isEmpty else { return .failed("Which app?") }
        let installed = mac.installedApps()
        guard let match = AppMatch.best(spoken, in: Array(installed.keys)), let url = installed[match] else {
            return .failed("I can't find an app called \(spoken).")
        }
        return await mac.open(app: url) ? .done("Opened \(match).") : .failed("\(match) didn't open.")
    }
}

struct FocusApp: NovaTool {
    let name = "app.focus"
    let summary = "Bring an open app to the front (name)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let app = running(args["name"], on: mac) else { return .failed("That app isn't open.") }
        return mac.activate(bundleID: app.bundleID) ? .done("\(app.name) is in front.") : .failed("\(app.name) didn't come to the front.")
    }
}

struct QuitApp: NovaTool {
    let name = "app.quit"
    let summary = "Quit an open app; it may ask to save (name)"
    /// The app asks about unsaved work itself, but a quit still closes windows the user may want.
    let tier = VoicePermission.Tier.sensitive

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        // an approved quit carries the exact app (bundle ID) that was read back: only that one, if still open
        if let id = args["bundleID"] {
            guard let app = mac.runningApps().first(where: { $0.bundleID == id }) else { return .failed("That app isn't open any more.") }
            return mac.quit(bundleID: id) ? .done("Asked \(app.name) to quit.") : .failed("\(app.name) didn't quit.")
        }
        guard let app = running(args["name"], on: mac) else { return .failed("That app isn't open.") }
        return mac.quit(bundleID: app.bundleID) ? .done("Asked \(app.name) to quit.") : .failed("\(app.name) didn't quit.")
    }
}

func running(_ spoken: String?, on mac: MacSystem) -> AppInfo? {
    guard let spoken else { return nil }
    let apps = mac.runningApps()
    guard let match = AppMatch.best(spoken, in: apps.map(\.name)) else { return nil }
    return apps.first { $0.name == match }
}

struct ListShortcuts: NovaTool {
    let name = "shortcuts.list"
    let summary = "Say which Shortcuts there are"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let names = await shortcutNames(on: mac)
        return names.isEmpty ? .done("You have no Shortcuts.") : .done("Your Shortcuts: \(names.joined(separator: ", ")).")
    }
}

struct RunShortcut: NovaTool {
    let name = "shortcut.run"
    let summary = "Run one of your Shortcuts by name (name)"
    /// A Shortcut can do anything, including send a message, so Nova says it before it runs one.
    let tier = VoicePermission.Tier.sensitive

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let spoken = args["name"], !spoken.isEmpty else { return .failed("Which Shortcut?") }
        // Only a Shortcut that exists, by its exact name, goes to `shortcuts run` (as argv, never a shell).
        guard let match = AppMatch.best(spoken, in: await shortcutNames(on: mac)) else {
            return .failed("I can't find a Shortcut called \(spoken).")
        }
        let result = await mac.run(shortcutsTool, ["run", match])
        return result.ok ? .done("Ran \(match).") : .failed("\(match) didn't finish.")
    }
}

func shortcutNames(on mac: MacSystem) async -> [String] {
    let result = await mac.run(shortcutsTool, ["list"])
    guard result.ok else { return [] }
    return result.out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

struct GetVolume: NovaTool {
    let name = "volume.get"
    let summary = "Say the output volume"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let result = await mac.run(osascript, ["-e", "output volume of (get volume settings)"])
        guard result.ok, let level = Int(result.out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .failed("I couldn't read the volume.")
        }
        return .done("The volume is at \(level).")
    }
}

struct SetVolume: NovaTool {
    let name = "volume.set"
    let summary = "Set the output volume, 0 to 100 (level)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        // Only a whole number 0–100 reaches the script, so nothing spoken can become AppleScript.
        guard let raw = args["level"], let level = Int(raw.trimmingCharacters(in: .whitespaces)), (0...100).contains(level) else {
            return .failed("Give me a volume from 0 to 100.")
        }
        let result = await mac.run(osascript, ["-e", "set volume output volume \(level)"])
        return result.ok ? .done("Volume set to \(level).") : .failed("I couldn't change the volume.")
    }
}

struct ReadClipboard: NovaTool {
    let name = "clipboard.read"
    let summary = "Read the text on the clipboard"
    /// The clipboard often holds a password or a private message.
    let tier = VoicePermission.Tier.sensitive

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let text = mac.clipboard(), !text.isEmpty else { return .done("The clipboard has no text.") }
        return .done(text)
    }
}

struct WriteClipboard: NovaTool {
    let name = "clipboard.write"
    let summary = "Put text on the clipboard (text)"
    /// It replaces whatever was there.
    let tier = VoicePermission.Tier.sensitive

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let text = args["text"], !text.isEmpty else { return .failed("What should I copy?") }
        return mac.setClipboard(text) ? .done("Copied.") : .failed("I couldn't copy that.")
    }
}
