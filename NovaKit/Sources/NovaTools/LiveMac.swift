import AppKit
import NovaCore

/// The real Mac: NSWorkspace for apps, NSPasteboard for the clipboard, and processes by argv
/// (never a shell). Runs under Nova's own permissions.
public struct LiveMac: MacSystem, @unchecked Sendable {
    /// Where apps are looked up, in order; a name found earlier wins.
    static let appFolders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                             "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]

    public init() {}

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
}
