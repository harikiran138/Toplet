import Foundation
import NovaCore

// System information, read-only (safe): CPU, memory, disk, uptime and the busiest apps, from the
// stock tools by argv (top, df, sysctl, ps). Process names are shortened to the app's name; no
// arguments or paths are read out.

private let top = URL(fileURLWithPath: "/usr/bin/top")
private let df = URL(fileURLWithPath: "/bin/df")
private let sysctl = URL(fileURLWithPath: "/usr/sbin/sysctl")
private let ps = URL(fileURLWithPath: "/bin/ps")

struct CPUStatus: NovaTool {
    let name = "system.cpu"
    let summary = "Say how busy the processor is and which apps use it most"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let t = await mac.run(top, ["-l", "1", "-n", "0"])
        // "CPU usage: 19.90% user, 14.62% sys, 65.46% idle"
        guard t.ok, let line = t.out.split(separator: "\n").first(where: { $0.hasPrefix("CPU usage") }),
              let idle = Self.percent(before: "idle", in: String(line)) else { return .failed("I couldn't read the processor.") }
        let busy = Int((100 - idle).rounded())
        let apps = await BusiestApps.top(3, on: mac)
        let tail = apps.isEmpty ? "" : " Busiest: \(apps.joined(separator: ", "))."
        return .done("The processor is \(busy)% busy.\(tail)")
    }

    /// The number before "% <word>" in a top line.
    static func percent(before word: String, in line: String) -> Double? {
        for part in line.split(separator: ",") where part.contains(word) {
            let digits = part.split(separator: " ").first { $0.hasSuffix("%") }.map { $0.dropLast() }
            if let d = digits.flatMap({ Double($0) }) { return d }
        }
        return nil
    }
}

struct MemoryStatus: NovaTool {
    let name = "system.memory"
    let summary = "Say how much memory is used"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let t = await mac.run(top, ["-l", "1", "-n", "0"])
        // "PhysMem: 15G used (2772M wired, 2776M compressor), 134M unused."
        guard t.ok, let line = t.out.split(separator: "\n").first(where: { $0.hasPrefix("PhysMem") }) else {
            return .failed("I couldn't read the memory.")
        }
        let words = line.split(separator: " ")
        let used = words.firstIndex(of: "used").flatMap { $0 > 0 ? Self.spoken(words[$0 - 1]) : nil }
        let free = words.firstIndex { $0.hasPrefix("unused") }.flatMap { $0 > 0 ? Self.spoken(words[$0 - 1]) : nil }
        guard let used else { return .failed("I couldn't read the memory.") }
        return .done("\(used) of memory in use\(free.map { ", \($0) free" } ?? "").")
    }

    /// "15G" → "15 gigabytes", "134M" → "134 megabytes".
    static func spoken(_ token: Substring) -> String? {
        let t = token.trimmingCharacters(in: CharacterSet(charactersIn: ",.()"))
        guard let unit = t.last, let n = Double(t.dropLast()) else { return nil }
        let value = n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", n)
        switch unit {
        case "G": return "\(value) gigabytes"
        case "M": return "\(value) megabytes"
        case "K": return "\(value) kilobytes"
        default: return nil
        }
    }
}

struct DiskStatus: NovaTool {
    let name = "system.disk"
    let summary = "Say how much disk space is free"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let r = await mac.run(df, ["-k", "/System/Volumes/Data"])
        // "/dev/disk3s5  239362496  193...  16769164  92% ..."
        guard r.ok, let line = r.out.split(separator: "\n").dropFirst().first else { return .failed("I couldn't read the disk.") }
        let cols = line.split(separator: " ")
        guard cols.count >= 5, let total = Double(cols[1]), let free = Double(cols[3]) else { return .failed("I couldn't read the disk.") }
        let gb = { (k: Double) in Int((k / 1_048_576).rounded()) }
        return .done("\(gb(free)) gigabytes free of \(gb(total)), \(cols[4]) used.")
    }
}

struct UptimeStatus: NovaTool {
    let name = "system.uptime"
    let summary = "Say how long the Mac has been on"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let r = await mac.run(sysctl, ["-n", "kern.boottime"])
        // "{ sec = 1794025779, usec = 98785 } Sat Nov  7 09:59:39 2026"
        guard r.ok, let range = r.out.range(of: "sec = "),
              let secs = Double(r.out[range.upperBound...].prefix { $0.isNumber }) else { return .failed("I couldn't read the uptime.") }
        let up = Int(ClockNow.now().timeIntervalSince1970 - secs)
        guard up >= 0 else { return .failed("I couldn't read the uptime.") }
        let days = up / 86_400, hours = (up % 86_400) / 3600, minutes = (up % 3600) / 60
        var parts: [String] = []
        if days > 0 { parts.append(days == 1 ? "1 day" : "\(days) days") }
        if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
        if days == 0 { parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes") }
        return .done("This Mac has been on for \(parts.joined(separator: " ")).")
    }
}

struct BusiestApps: NovaTool {
    let name = "system.busiest"
    let summary = "Say which apps use the most processor"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let apps = await Self.top(5, on: mac)
        return apps.isEmpty ? .failed("I couldn't read the running apps.") : .done("Busiest: \(apps.joined(separator: ", ")).")
    }

    /// "Toplet 10%" for the `n` busiest processes, by short name (no paths, no arguments).
    static func top(_ n: Int, on mac: MacSystem) async -> [String] {
        let r = await mac.run(ps, ["-Ao", "pcpu=,comm=", "-r"])
        guard r.ok else { return [] }
        return r.out.split(separator: "\n").prefix(n).compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let cpu = Double(parts[0]) else { return nil }
            return "\(shortName(String(parts[1]))) \(Int(cpu.rounded()))%"
        }
    }

    /// "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" → "Google Chrome"; ".../suggestd" → "suggestd".
    static func shortName(_ path: String) -> String {
        if let app = path.range(of: ".app/", options: .backwards) {
            return String(path[..<app.lowerBound].split(separator: "/").last ?? Substring(path))
        }
        return String(path.split(separator: "/").last ?? Substring(path))
    }
}
