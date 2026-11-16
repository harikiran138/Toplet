import Foundation
import NovaCore

/// Runs NovaKit/Helpers/nova_speakers.py (sherpa-onnx, offline) from meeting mode's own venv.
public struct SpeakerHelper: Sendable {
    public struct Diarization: Sendable {
        public var turns: [SpeakerTurn]
        /// Each speaker's whole-meeting similarity to the enrolled voice.
        public var speakerSimilarity: [Int: Double]
    }

    public enum Failure: Error { case failed(String) }

    let setup: MeetingSetup

    public init(setup: MeetingSetup) { self.setup = setup }

    public func diarize(_ wav: URL, speakers: Int? = nil, threshold: Double = 0.5) async throws -> Diarization {
        var args = [setup.helper.path, "diarize", wav.path, "--models", setup.speakerModels.path, "--threshold", String(threshold)]
        if let speakers { args += ["--speakers", String(speakers)] }
        if FileManager.default.fileExists(atPath: setup.myVoice.path) { args += ["--me", setup.myVoice.path] }
        let r = await ProcessRunner.run(setup.python, args, timeout: 1800)
        guard r.ok else { throw Failure.failed(r.err.isEmpty ? "speaker helper failed" : r.err) }
        return try Self.parse(Data(r.out.utf8))
    }

    public static func parse(_ data: Data) throws -> Diarization {
        struct Raw: Decodable {
            struct Spk: Decodable { var me_similarity: Double? }
            var turns: [SpeakerTurn]
            var speakers: [String: Spk]
        }
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        var sims: [Int: Double] = [:]
        for (k, v) in raw.speakers { if let i = Int(k), let s = v.me_similarity { sims[i] = s } }
        return Diarization(turns: raw.turns, speakerSimilarity: sims)
    }

    /// Saves the user's voice print (an embedding; the audio itself is not kept by the helper).
    public func enroll(_ wav: URL) async throws -> Double {
        try FileManager.default.createDirectory(at: setup.data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let r = await ProcessRunner.run(setup.python, [setup.helper.path, "enroll", wav.path, "--models", setup.speakerModels.path,
                                                       "--out", setup.myVoice.path], timeout: 300)
        guard r.ok, let d = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
              let seconds = (d["seconds"] as? NSNumber)?.doubleValue else { throw Failure.failed(r.err.isEmpty ? "enrolment failed" : r.err) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: setup.myVoice.path)
        return seconds
    }
}
