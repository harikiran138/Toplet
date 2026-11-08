import Foundation
import NovaCore
import UniformTypeIdentifiers

// Files and mail drafts. Finding and showing are safe; opening is safe for documents only (apps,
// scripts and installers never open by voice); a mail draft opens in your mail app and is never
// sent: you press Send yourself.

private let mdfind = URL(fileURLWithPath: "/usr/bin/mdfind")

/// Spotlight, in your home folder, without build output, caches and hidden folders.
enum FileSearch {
    static let skip = ["/node_modules/", "/.build/", "/dist/", "/build/", "/.git/", "/Library/", "/target/", "/DerivedData/",
                       "/Pods/", "/.venv/", "/venv/", "/__pycache__/", "/.next/", "/coverage/"]

    /// "my resume" and "the budget file" search for "resume" and "budget".
    static func cleaned(_ query: String) -> String {
        var words = query.lowercased().split(separator: " ").map(String.init)
        while let w = words.first, ["my", "the", "a", "an", "our", "that"].contains(w) { words.removeFirst() }
        while let w = words.last, ["file", "document", "doc", "please"].contains(w), words.count > 1 { words.removeLast() }
        return words.joined(separator: " ")
    }

    static func find(_ query: String, on mac: MacSystem, limit: Int = 5) async -> [URL] {
        let q = cleaned(query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 80 else { return [] }
        let r = await mac.run(mdfind, ["-onlyin", mac.homeFolder.path, "-name", q])
        guard r.ok else { return [] }
        let hits = r.out.split(separator: "\n").map(String.init).filter { path in
            !skip.contains { path.contains($0) } && !path.split(separator: "/").contains { $0.hasPrefix(".") }
        }
        // the user's own folders first, then the shortest paths
        let mine = ["/Desktop/", "/Documents/", "/Downloads/"]
        return hits.sorted { a, b in
            let ra = mine.contains { a.contains($0) } ? 0 : 1, rb = mine.contains { b.contains($0) } ? 0 : 1
            return ra != rb ? ra < rb : a.count < b.count
        }.prefix(limit).map { URL(fileURLWithPath: $0) }
    }

    /// "report.pdf in Documents"
    static func spoken(_ url: URL) -> String { "\(url.lastPathComponent) in \(url.deletingLastPathComponent().lastPathComponent)" }

    /// What may open by voice: an allow list of document kinds (PDF, text, images, audio and video,
    /// office documents), never anything that runs code (apps, scripts, installers, shortcuts to
    /// places). A file without an extension is never a document.
    static let documentKinds: [UTType] = [.pdf, .plainText, .rtf, .image, .audiovisualContent, .spreadsheet, .presentation]
    static let codeKinds: [UTType] = [.executable, .application, .applicationBundle, .script, .shellScript, .unixExecutable,
                                      .package, .bundle, .internetShortcut, .internetLocation, .aliasFile, .symbolicLink,
                                      .diskImage, .html, .svg, .xml] // web pages and SVG open as file:// with JavaScript
    static let officeExtensions: Set<String> = ["doc", "docx", "pages", "odt", "md", "csv", "key", "numbers"]

    static func isDocument(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty, !url.hasDirectoryPath, let type = UTType(filenameExtension: ext) else { return false }
        if codeKinds.contains(where: { type.conforms(to: $0) }) { return false }
        return officeExtensions.contains(ext) || documentKinds.contains { type.conforms(to: $0) }
    }
}

struct FindFile: NovaTool {
    let name = "file.find"
    let summary = "Find files by name (query)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let hits = await FileSearch.find(args["query"] ?? "", on: mac, limit: 3)
        guard !hits.isEmpty else { return .done("I couldn't find a file called \(args["query"] ?? "that").") }
        return .done("Found \(hits.map(FileSearch.spoken).joined(separator: "; ")).")
    }
}

struct OpenFile: NovaTool {
    let name = "file.open"
    let summary = "Open a document by name (name)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let file = await FileSearch.find(args["name"] ?? "", on: mac, limit: 10).first(where: FileSearch.isDocument) else {
            return .failed("I couldn't find a document called \(args["name"] ?? "that").")
        }
        return await mac.openFile(file) ? .done("Opened \(FileSearch.spoken(file)).") : .failed("It didn't open.")
    }
}

struct RevealFile: NovaTool {
    let name = "file.reveal"
    let summary = "Show a file in Finder (name)"
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        guard let file = await FileSearch.find(args["name"] ?? "", on: mac, limit: 1).first else {
            return .failed("I couldn't find a file called \(args["name"] ?? "that").")
        }
        return mac.reveal(file) ? .done("Showing \(FileSearch.spoken(file)) in Finder.") : .failed("Finder didn't open.")
    }
}

struct DraftMail: NovaTool {
    let name = "mail.draft"
    let summary = "Open an email draft in your mail app; you send it yourself (to, body)"
    /// Nothing leaves the Mac: the draft waits for your own Send.
    let tier = VoicePermission.Tier.safe

    func run(_ args: [String: String], on mac: MacSystem) async -> ToolResult {
        let body = (args["body"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .failed("What should the email say?") }
        let to = (args["to"] ?? "").trimmingCharacters(in: .whitespaces)
        let address = Self.isAddress(to) ? to : ""
        let subject = (args["subject"]?.isEmpty == false ? args["subject"]! : body.split(separator: " ").prefix(6).joined(separator: " "))
        guard await mac.composeMail(to: address, subject: subject, body: body) else { return .failed("The mail app didn't open.") }
        if address.isEmpty && !to.isEmpty { return .done("Draft ready for \(to). Add their address, then send it yourself.") }
        return .done("Draft ready. Check it and press Send yourself.")
    }

    /// A plain address only (no names, lists or extra headers), so nothing can be smuggled into the link.
    static func isAddress(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,253}\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil
    }
}
