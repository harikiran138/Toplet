import Foundation

/// Where meeting mode's tools, models and records live. Everything is local; NovaKit/Helpers/setup-meeting.sh
/// installs it once.
public struct MeetingSetup: Sendable {
    public var support = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Toplet")
    public var models: URL { support.appendingPathComponent("nova-models") }
    public var whisperModel: URL { models.appendingPathComponent("ggml-large-v3-turbo-q5_0.bin") }
    public var speakerModels: URL { models.appendingPathComponent("speakers") }
    public var home: URL { support.appendingPathComponent("nova-meeting") }
    public var python: URL { home.appendingPathComponent("venv/bin/python") }
    public var helper: URL { home.appendingPathComponent("nova_speakers.py") }
    /// The user's data: voice print, vocabulary and meetings. `NOVA_MEETING_DATA` points it at a scratch folder
    /// for checks, so a test voice never replaces the user's own.
    public var data: URL = ProcessInfo.processInfo.environment["NOVA_MEETING_DATA"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Toplet/nova-meeting")
    /// The user's enrolled voice (an embedding, not audio).
    public var myVoice: URL { data.appendingPathComponent("me.json") }
    /// Names and terms, one per line, given to Whisper as a hint ("Hari", "PostgreSQL").
    public var vocabulary: URL { data.appendingPathComponent("vocabulary.txt") }
    /// One folder per meeting.
    public var meetings: URL { data.appendingPathComponent("meetings") }
    public var whisperServer: URL? { Self.tool("whisper-server") }
    public var ffmpeg: URL? { Self.tool("ffmpeg") }

    public init() {}

    static func tool(_ name: String) -> URL? {
        ["/opt/homebrew/bin/", "/usr/local/bin/"].map { URL(fileURLWithPath: $0 + name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// What is missing, in plain words; empty when meeting mode can run.
    public func missing() -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        if whisperServer == nil { out.append("whisper.cpp (brew install whisper-cpp)") }
        if ffmpeg == nil { out.append("ffmpeg (brew install ffmpeg)") }
        let size = (try? whisperModel.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if size < 574_000_000 { out.append("Whisper model \(whisperModel.lastPathComponent)") }
        if !fm.isExecutableFile(atPath: python.path) || !fm.fileExists(atPath: helper.path) { out.append("speaker helper (run NovaKit/Helpers/setup-meeting.sh)") }
        if !fm.fileExists(atPath: speakerModels.appendingPathComponent("sherpa-onnx-pyannote-segmentation-3-0/model.onnx").path) {
            out.append("speaker models (run NovaKit/Helpers/setup-meeting.sh)")
        }
        return out
    }

    public func vocabularyHint() -> String? {
        guard let text = try? String(contentsOf: vocabulary, encoding: .utf8) else { return nil }
        let words = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return words.isEmpty ? nil : words.prefix(60).joined(separator: ", ") + "."
    }

    /// A new private (0700) folder for one meeting, named by its start time.
    public func newMeetingFolder(now: Date = Date()) throws -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HHmmss"
        var url = meetings.appendingPathComponent(f.string(from: now))
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = meetings.appendingPathComponent(f.string(from: now) + "-\(n)"); n += 1 }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: meetings.path)
        return url
    }
}
