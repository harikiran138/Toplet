import Foundation
import NovaCore

/// The spoken conversation as captions: what the person said and what Claude said back,
/// newest last. Built only from parlar's caption events, so it shows exactly what was heard
/// and spoken. The last 200 lines; saved between runs only when a store file is set
/// (the Keep conversation history setting), readable only by this user.
@MainActor
public final class ConversationStore: ObservableObject {
    public struct Line: Identifiable, Equatable, Sendable, Codable {
        public enum Speaker: String, Sendable, Codable { case user, agent, parlar, nova }
        public let id: UUID
        public let speaker: Speaker
        public let text: String
        public let session: String?
        public let at: Date
    }

    @Published public private(set) var lines: [Line] = []
    /// The words heard so far for the line being spoken; replaced by each partial, cleared by the final line.
    @Published public private(set) var partial: String?

    public static let limit = 200

    /// Where the conversation is kept between runs, or nil to keep it in memory only.
    public var storeURL: URL? {
        didSet { if storeURL == nil { removeSavedFile(oldValue) } else { load() } }
    }
    private var saveWork: DispatchWorkItem?

    public static var defaultStoreURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Nova/conversation.json")
    }

    public init(storeURL: URL? = nil) {
        self.storeURL = storeURL
        load()
    }

    private func load() {
        guard let storeURL, let data = try? Data(contentsOf: storeURL),
              let saved = try? JSONDecoder().decode([Line].self, from: data) else { return }
        lines = Array(saved.suffix(Self.limit))
    }

    /// Saves a second after the last change, readable only by this user.
    private func scheduleSave() {
        guard let storeURL else { return }
        saveWork?.cancel()
        // keys, tokens and passwords never reach the disk; only the words of each line are touched
        let snapshot = lines.map { Line(id: $0.id, speaker: $0.speaker, text: SecretRedactor.clean($0.text), session: $0.session, at: $0.at) }
        let work = DispatchWorkItem {
            let fm = FileManager.default
            try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            // protected until the first unlock after boot, then writable while the screen is locked:
            // Nova (and Toplet) keep listening behind a locked screen, and complete protection
            // refused every save then, so the history was silently lost
            try? data.write(to: storeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func removeSavedFile(_ url: URL?) {
        saveWork?.cancel()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    /// Writes any pending save now (on quit).
    public func flush() {
        guard let work = saveWork, !work.isCancelled else { return }
        work.perform()
        work.cancel()
    }

    public func apply(_ event: ParlarEvent) {
        guard case let .caption(caption) = event else { return }
        let text = caption.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if caption.partial {
            partial = text.isEmpty ? nil : text
            return
        }
        let speaker = Line.Speaker(rawValue: caption.who) ?? .agent
        if speaker == .user { partial = nil } // also for a final with no words, or the half-heard text stays up
        guard !text.isEmpty else { return }
        lines.append(Line(id: UUID(), speaker: speaker, text: text, session: caption.session, at: Date()))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        scheduleSave()
    }

    /// The single line the compact companion shows: the words being heard, else the last line.
    public var headline: String? { partial ?? lines.last?.text }

    /// Adds a line Nova said itself (an instant status answer), kept apart from Claude's.
    public func addNova(_ text: String) {
        lines.append(Line(id: UUID(), speaker: .nova, text: text, session: nil, at: Date()))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        scheduleSave()
    }

    /// Forgets the conversation, here and on disk.
    public func clear() {
        lines.removeAll()
        partial = nil
        removeSavedFile(storeURL)
    }
}
