import Foundation
import NovaCore

/// Audio file in, speaker-labelled multilingual transcript out, all on this Mac.
/// Steps: ffmpeg to 16 kHz mono → speaker turns (sherpa-onnx) → one Whisper decode per turn, language chosen per
/// turn among the meeting's languages → `transcript.jsonl` in a private folder for the meeting.
public final class MeetingTranscriber: @unchecked Sendable {
    public struct Options: Sendable {
        public var languages = ["en", "hi", "ta", "te"]
        /// Known number of people, if any (better clustering); nil lets the helper decide.
        public var speakers: Int?
        public var clusterThreshold = 0.5
        public init() {}
    }

    public struct Report: Sendable {
        public var folder: URL
        public var segments: [MeetingSegment]
        public var audioSeconds: Double
        public var speakerSeconds: Double
        public var speechSeconds: Double
        public var decodes: Int
    }

    public enum Failure: Error, CustomStringConvertible {
        case missing([String]), unreadableAudio(String)
        public var description: String {
            switch self {
            case .missing(let m): return "Meeting mode is not installed: " + m.joined(separator: "; ")
            case .unreadableAudio(let why): return "Could not read the audio: \(why)"
            }
        }
    }

    let setup: MeetingSetup
    let whisper: WhisperServer?

    public init(setup: MeetingSetup = MeetingSetup()) {
        self.setup = setup
        if let server = setup.whisperServer { whisper = WhisperServer(server: server, model: setup.whisperModel) } else { whisper = nil }
    }

    public func stop() { whisper?.stop() }

    /// 16 kHz mono 16-bit WAV of any audio file ffmpeg reads.
    public func convert(_ input: URL, to out: URL) async throws {
        guard let ffmpeg = setup.ffmpeg else { throw Failure.missing(["ffmpeg"]) }
        let r = await ProcessRunner.run(ffmpeg, ["-nostdin", "-loglevel", "error", "-y", "-i", input.path, "-ar", "16000", "-ac", "1",
                                                 "-c:a", "pcm_s16le", "-bitexact", "-map_metadata", "-1", out.path], timeout: 900)
        guard r.ok else { throw Failure.unreadableAudio(r.err) }
    }

    public func transcribe(_ input: URL, options: Options = Options(), progress: ((MeetingSegment) -> Void)? = nil) async throws -> Report {
        let missing = setup.missing()
        guard missing.isEmpty, let whisper else { throw Failure.missing(missing) }
        let folder = try setup.newMeetingFolder()
        let wavURL = folder.appendingPathComponent("audio.wav")
        try await convert(input, to: wavURL)
        guard let audio = WavAudio(contentsOf: wavURL) else { throw Failure.unreadableAudio("not 16 kHz mono PCM after conversion") }

        let t0 = Date()
        let diarization = try await SpeakerHelper(setup: setup).diarize(wavURL, speakers: options.speakers, threshold: options.clusterThreshold)
        let speakerSeconds = Date().timeIntervalSince(t0)
        let pieces = TurnPlan.pieces(diarization.turns, speakerSimilarity: diarization.speakerSimilarity)

        let transcriptURL = folder.appendingPathComponent("transcript.jsonl")
        FileManager.default.createFile(atPath: transcriptURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let out = try FileHandle(forWritingTo: transcriptURL)
        defer { try? out.close() }
        let hint = setup.vocabularyHint()
        var segments: [MeetingSegment] = [], decodes = 0
        let t1 = Date()
        for piece in pieces {
            let wav = audio.slice(from: piece.start, to: piece.end)
            let chosen = try await Self.resolve(languages: options.languages) { language in
                decodes += 1
                return try await whisper.transcribe(wav, language: language, prompt: hint)
            }
            guard let chosen, !chosen.decode.text.isEmpty else { continue }
            let seg = MeetingSegment(start: piece.start, end: piece.end, speaker: piece.speaker, isMe: piece.isMe,
                                     language: chosen.decode.language, languageBy: chosen.by, text: chosen.decode.text)
            segments.append(seg)
            out.write(Data((TranscriptFile.encode(seg) + "\n").utf8))
            progress?(seg)
        }
        let report = Report(folder: folder, segments: segments, audioSeconds: audio.seconds, speakerSeconds: speakerSeconds,
                            speechSeconds: Date().timeIntervalSince(t1), decodes: decodes)
        let meta: [String: Any] = ["created": ISO8601DateFormatter().string(from: Date()), "source": input.lastPathComponent,
                                   "languages": options.languages, "audio_seconds": audio.seconds, "segments": segments.count,
                                   "speaker_seconds": speakerSeconds, "speech_seconds": report.speechSeconds, "decodes": decodes]
        if let d = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: folder.appendingPathComponent("meeting.json"))
        }
        return report
    }

    /// The language rule (see `LanguageChoice`), with the decoder passed in so it can be tested without Whisper.
    /// First an auto-detect decode; if detection is sure among `languages` and the text is in that script, done.
    /// Otherwise every candidate language is decoded and the best decode in the right script wins.
    public static func resolve(languages: [String],
                               decode: (String?) async throws -> WhisperServer.Result) async throws -> (decode: LanguageDecode, by: String)? {
        let auto = try await decode(nil)
        let restricted = LanguageChoice.restricted(auto.probabilities, to: languages)
        if let sure = LanguageChoice.sureLanguage(restricted), auto.decode.language == sure,
           LanguageChoice.scriptMatches(auto.decode.text, language: sure) {
            return (auto.decode, "detected")
        }
        var tried = [auto.decode]
        for language in LanguageChoice.candidates(restricted) where language != auto.decode.language {
            tried.append(try await decode(language).decode)
        }
        if let best = LanguageChoice.pick(tried, restricted: restricted) { return (best, "rescored") }
        return auto.decode.text.isEmpty ? nil : (auto.decode, "fallback")
    }
}
