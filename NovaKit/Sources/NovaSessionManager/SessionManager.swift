import Combine
import Foundation
import NovaClaudeConnector
import NovaCore
import NovaVoice

/// The sessions Nova can show, and how far Nova may act on each.
///
/// - Observed: a Claude Code session the person started. Nova reads its transcript and, through
///   parlar, can give it voice focus and deliver spoken or typed words to it, because parlar is
///   attached to it. Nova cannot approve its permission prompts or stop its tools.
///
/// A session Nova starts itself is not listed here: that is `ManagedSession`, shown in the Run tab.
@MainActor
public final class SessionManager: ObservableObject {
    public enum Mode: String, Sendable { case observed }

    public struct Session: Identifiable, Equatable, Sendable {
        public let id: String
        public let sessionID: String?
        public let cwd: String
        public let harness: String
        public let isFocused: Bool
        public let mode: Mode
        public var title: String?

        public var project: String { cwd.folderName }
        public var label: String { title.map { "\($0) · \(project)" } ?? project }
    }

    @Published public private(set) var sessions: [Session] = []
    public var focused: Session? { sessions.first(where: \.isFocused) }

    private let parlar: ParlarClient
    private var titles: [String: String] = [:]
    private var cancellable: AnyCancellable?

    public init(parlar: ParlarClient) {
        self.parlar = parlar
        cancellable = parlar.$sessions.sink { [weak self] list in
            Task { @MainActor in self?.update(from: list) }
        }
    }

    func update(from list: [VoiceSession]) {
        sessions = list.map { s in
            Session(
                id: s.id, sessionID: s.session, cwd: s.cwd, harness: s.harness, isFocused: s.focused,
                mode: .observed, title: s.session.flatMap(title(for:))
            )
        }
    }

    public func focus(_ session: Session) async {
        guard let id = session.sessionID else { return }
        await parlar.focus(id)
    }

    /// The session's title, read once from the end of its transcript.
    private func title(for session: String) -> String? {
        if let known = titles[session] { return known.isEmpty ? nil : known }
        var found = ""
        if let url = TranscriptLocator.find(session: session) {
            for line in TranscriptTailer(url: url).readNewLines() {
                for case let .title(t) in TranscriptParser.parse(line: line) { found = t }
            }
        }
        titles[session] = found
        return found.isEmpty ? nil : found
    }
}
