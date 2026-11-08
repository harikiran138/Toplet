import Foundation
import NovaCore

// The second slice (AGENTIC_TOOLS_FOR_NOVA_2026-11-08.md, the five easiest): battery and Wi-Fi,
// timers, links and search, music keys, Do Not Disturb. All safe: each is read-only or undone in
// one step, and none sends anything anywhere.

private let pmset = URL(fileURLWithPath: "/usr/bin/pmset")
private let networksetup = URL(fileURLWithPath: "/usr/sbin/networksetup")
private let shortcutsTool = URL(fileURLWithPath: "/usr/bin/shortcuts")

struct BatteryStatus: NovaTool {
    let name = "battery.status"
    let summary = "Say the battery level and whether it's charging"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let r = await mac.run(pmset, ["-g", "batt"])
        guard r.ok, let line = r.out.split(separator: "\n").first(where: { $0.contains("%") }) else {
            return .failed("This Mac doesn't report a battery.")
        }
        // " -InternalBattery-0 (id=…)\t82%; charging; 1:02 remaining present: true"
        let parts = line.split(separator: "\t").last?.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        guard let percent = parts.first, percent.hasSuffix("%") else { return .failed("I couldn't read the battery.") }
        let state = parts.count > 1 ? parts[1] : ""
        let plugged = r.out.contains("AC Power")
        switch state {
        case "charging": return .done("Battery at \(percent), charging.")
        case "charged": return .done("Battery at \(percent), fully charged.")
        default: return .done(plugged ? "Battery at \(percent), plugged in." : "Battery at \(percent), on battery power.")
        }
    }
}

struct WifiStatus: NovaTool {
    let name = "wifi.status"
    let summary = "Say whether Wi-Fi is on and which network"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let power = await mac.run(networksetup, ["-getairportpower", "en0"])
        guard power.ok else { return .failed("I couldn't read the Wi-Fi.") }
        guard power.out.contains(": On") else { return .done("Wi-Fi is off.") }
        let net = await mac.run(networksetup, ["-getairportnetwork", "en0"])
        // "Current Wi-Fi Network: Home"; macOS hides the name without Location access
        if let range = net.out.range(of: "Network: ") {
            let ssid = net.out[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !ssid.isEmpty { return .done("Wi-Fi is on, connected to \(ssid).") }
        }
        return .done("Wi-Fi is on.")
    }
}

struct StartTimer: NovaTool {
    let name = "timer.start"
    let summary = "Start a countdown timer (minutes, optional label)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let raw = args["minutes"], let minutes = Double(raw.trimmingCharacters(in: .whitespaces)),
              minutes > 0, minutes <= 24 * 60 else { return .failed("How many minutes?") }
        let seconds = Int((minutes * 60).rounded())
        let label = (args["label"]?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? "Your timer"
        guard mac.startTimer(seconds: seconds, label: label) else { return .failed("I couldn't start a timer.") }
        return .done("Timer set for \(Self.spoken(seconds)).")
    }

    static func spoken(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        var parts: [String] = []
        if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
        if m > 0 { parts.append(m == 1 ? "1 minute" : "\(m) minutes") }
        if s > 0 && h == 0 { parts.append(s == 1 ? "1 second" : "\(s) seconds") }
        return parts.isEmpty ? "no time" : parts.joined(separator: " ")
    }
}

struct CancelTimers: NovaTool {
    let name = "timer.cancel"
    let summary = "Stop all timers"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        switch mac.cancelTimers() {
        case 0: return .done("There's no timer running.")
        case 1: return .done("Timer stopped.")
        case let n: return .done("Stopped \(n) timers.")
        }
    }
}

struct ListTimers: NovaTool {
    let name = "timer.list"
    let summary = "Say how long is left on the timers"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let running = mac.timers()
        guard !running.isEmpty else { return .done("There's no timer running.") }
        let lines = running.map { "\(StartTimer.spoken($0.secondsLeft)) left on \($0.label.lowercased() == "your timer" ? "your timer" : $0.label)" }
        return .done(lines.joined(separator: "; ") + ".")
    }
}

struct OpenLink: NovaTool {
    let name = "link.open"
    let summary = "Open a website (url)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let url = Self.webURL(args["url"] ?? "") else { return .failed("That doesn't look like a website.") }
        return await mac.open(url: url) ? .done("Opened \(url.host ?? "it").") : .failed("I won't open that one.")
    }

    /// Only a public website: http(s), a named host on the default port, no user:password@. Never
    /// file:, javascript: or an app scheme, and never this Mac or the local network (localhost,
    /// .local, IP addresses), so a spoken link can't poke a router or a local server.
    static func webURL(_ spoken: String) -> URL? {
        var text = spoken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        text = text.replacingOccurrences(of: " dot ", with: ".")
        if !text.contains("://") { text = "https://" + text.replacingOccurrences(of: " ", with: "") }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme ?? ""),
              url.user == nil, url.password == nil, url.port == nil,
              let host = url.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."),
              !host.contains(":"), // an IPv6 literal
              // the last label must be letters ("com", "in"): rules out every IPv4 spelling a browser
              // accepts (127.0.0.1, 0x7f.1, 0177.0.0.1, 2130706433), which all end in digits
              let tld = host.split(separator: ".").last, tld.count >= 2, tld.allSatisfy({ $0.isLetter && $0.isASCII }),
              !["localhost", "local", "internal", "lan", "home", "arpa"].contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else { return nil }
        return url
    }
}

struct WebSearch: NovaTool {
    let name = "web.search"
    let summary = "Search the web in the browser (query)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let query = args["query"]?.trimmingCharacters(in: .whitespaces), !query.isEmpty,
              var c = URLComponents(string: "https://duckduckgo.com/") else { return .failed("What should I search for?") }
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = c.url else { return .failed("I couldn't search for that.") }
        return await mac.open(url: url) ? .done("Searching for \(query).") : .failed("The browser didn't open.")
    }
}

struct MusicControl: NovaTool {
    let name = "music.control"
    let summary = "Play or pause, next or previous track (action)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let action = (args["action"] ?? "").lowercased()
        let key: MediaKey, said: String
        switch action {
        case "play", "pause", "resume", "stop", "toggle", "playpause", "play_pause": key = .playPause; said = action == "pause" || action == "stop" ? "Paused." : "Playing."
        case "next", "skip": key = .next; said = "Next track."
        case "previous", "back", "prev": key = .previous; said = "Previous track."
        default: return .failed("Play, pause, next or previous?")
        }
        return mac.press(key) ? .done(said) : .failed("I couldn't reach the music.")
    }
}

struct FocusMode: NovaTool {
    let name = "focus.set"
    let summary = "Do Not Disturb on or off (on: true/false), through your 'Nova Focus On/Off' Shortcuts"
    let tier = VoicePermission.Tier.safe
    static let onShortcut = "Nova Focus On", offShortcut = "Nova Focus Off"

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let on = ["true", "on", "yes", "1"].contains((args["on"] ?? "").lowercased())
        let name = on ? Self.onShortcut : Self.offShortcut
        // macOS has no public call for Focus; a Shortcut you make once does it. Only that exact name runs.
        let list = await mac.run(shortcutsTool, ["list"])
        guard list.ok, list.out.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).contains(name) else {
            return .failed("Make a Shortcut called \(name) that sets Do Not Disturb, and I'll use it.")
        }
        let r = await mac.run(shortcutsTool, ["run", name])
        return r.ok ? .done(on ? "Do Not Disturb is on." : "Do Not Disturb is off.") : .failed("The \(name) Shortcut didn't finish.")
    }
}

struct ClockNow: NovaTool {
    let name = "clock.now"
    let summary = "Say the time and date"
    let tier = VoicePermission.Tier.safe
    static var now: @Sendable () -> Date = { Date() }

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a', 'EEEE d MMMM"
        return .done("It's \(f.string(from: Self.now())).")
    }
}
