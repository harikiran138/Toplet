import AppKit
import NovaCore

/// The real Mac: NSWorkspace for apps, NSPasteboard for the clipboard, and processes by argv
/// (never a shell). Runs under Nova's own permissions.
public struct LiveMac: MacSystem, @unchecked Sendable {
    /// Where apps are looked up, in order; a name found earlier wins.
    static let appFolders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                             "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]

    /// The countdowns this Mac runs; the host sets `onFire` to say when one ends.
    public let timerCenter: TimerCenter
    public let eventStore: EventStore

    public init(timers: TimerCenter = TimerCenter(), events: EventStore = EventStore()) {
        timerCenter = timers
        eventStore = events
    }

    public func events(from: Date, to: Date) async -> [CalendarItem]? { await eventStore.events(from: from, to: to) }
    public func reminders() async -> [CalendarItem]? { await eventStore.reminders() }
    public func addReminder(title: String, due: Date?) async -> Bool? { await eventStore.addReminder(title: title, due: due) }
    public func addEvent(title: String, start: Date, end: Date) async -> Bool? {
        await eventStore.addEvent(title: title, start: start, end: end)
    }

    public func runningApps() -> [AppInfo] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let name = app.localizedName, let id = app.bundleIdentifier else { return nil }
                return AppInfo(name: name, bundleID: id, isActive: app.isActive)
            }
    }

    public func installedApps() -> [String: URL] {
        var found: [String: URL] = [:]
        for folder in Self.appFolders {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            for entry in entries where entry.hasSuffix(".app") {
                let name = String(entry.dropLast(4))
                if found[name] == nil { found[name] = URL(fileURLWithPath: folder).appendingPathComponent(entry) }
            }
        }
        return found
    }

    public func open(app: URL) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        return await withCheckedContinuation { done in
            NSWorkspace.shared.openApplication(at: app, configuration: config) { running, _ in done.resume(returning: running != nil) }
        }
    }

    public func activate(bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate() ?? false
    }

    public func quit(bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.terminate() ?? false
    }

    public func run(_ executable: URL, _ args: [String]) async -> ProcessRunner.Result {
        await ProcessRunner.run(executable, args, timeout: 30)
    }

    public func clipboard() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    public func setClipboard(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    public func open(url: URL) async -> Bool {
        guard ["http", "https"].contains(url.scheme ?? ""), let host = url.host else { return false }
        // DNS off the calling thread; a name that points at this Mac or the local network is refused
        let isPublic = await Task.detached { HostCheck.isPublic(host) }.value
        guard isPublic else { return false }
        return NSWorkspace.shared.open(url)
    }

    /// A real media-key press (system-defined event, subtype 8), not an AppleScript key code, so
    /// whichever player owns Now Playing answers. Posting events needs Accessibility, which the
    /// host app holds.
    public func press(_ key: MediaKey) -> Bool {
        func post(down: Bool) -> Bool {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = (key.rawValue << 16) | ((down ? 0xA : 0xB) << 8)
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                                 windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent else { return false }
            event.post(tap: .cghidEventTap)
            return true
        }
        return post(down: true) && post(down: false)
    }

    /// Follow aliases and links first, then check the file that would really open: a regular,
    /// non-executable document. That same resolved file is what opens.
    public func openFile(_ url: URL) async -> Bool {
        guard url.isFileURL else { return false }
        let real = ((try? URL(resolvingAliasFileAt: url)) ?? url).resolvingSymlinksInPath()
        let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .isPackageKey])
        guard values?.isRegularFile == true, values?.isPackage != true, FileSearch.isDocument(real),
              !FileManager.default.isExecutableFile(atPath: real.path) else { return false }
        return NSWorkspace.shared.open(real)
    }

    public func reveal(_ url: URL) -> Bool {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    /// A mailto: link built by URLComponents (every part encoded), opened by the default mail app as
    /// a draft. Nothing is sent.
    public func composeMail(to: String, subject: String, body: String) async -> Bool {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = DraftMail.isAddress(to) ? to : ""
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        guard let url = c.url else { return false }
        return NSWorkspace.shared.open(url)
    }

    public func startTimer(seconds: Int, label: String) -> Bool { timerCenter.start(seconds: seconds, label: label) }
    public func cancelTimers() -> Int { timerCenter.cancelAll() }
    public func timers() -> [(label: String, secondsLeft: Int)] { timerCenter.running() }
}
