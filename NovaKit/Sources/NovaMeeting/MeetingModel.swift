import Foundation

/// One line of a meeting transcript: who said what, when, in which language.
public struct MeetingSegment: Codable, Sendable, Equatable {
    public var start: Double
    public var end: Double
    /// "Me" or "Speaker 1", "Speaker 2", ... in order of first appearance.
    public var speaker: String
    public var isMe: Bool
    /// ISO 639-1 code (en, hi, ta, te).
    public var language: String
    /// "detected" (sure English), "meeting" (the meeting's only Indian language) or "uncertain" (several Indian
    /// languages in the meeting; Whisper's guess, often wrong for Telugu and Tamil — see `LanguageChoice`).
    public var languageBy: String
    public var text: String

    public init(start: Double, end: Double, speaker: String, isMe: Bool, language: String, languageBy: String, text: String) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.isMe = isMe
        self.language = language
        self.languageBy = languageBy
        self.text = text
    }

    /// `[00:25 Me · en] text`
    public var line: String {
        let t = Int(start.rounded(.down))
        return String(format: "[%02d:%02d %@ · %@] %@", t / 60, t % 60, speaker, language, text)
    }
}

/// A stretch of audio from one speaker, as the speaker helper reports it.
public struct SpeakerTurn: Codable, Sendable, Equatable {
    public var start: Double
    public var end: Double
    public var speaker: Int
    public var meSimilarity: Double?

    public init(start: Double, end: Double, speaker: Int, meSimilarity: Double? = nil) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.meSimilarity = meSimilarity
    }

    enum CodingKeys: String, CodingKey { case start, end, speaker, meSimilarity = "me_similarity" }
}

/// Turning raw speaker turns into the pieces that get transcribed, and naming the speakers.
public enum TurnPlan {
    /// A turn is the user's own voice at or above this similarity to the enrolled voice (spike: same voice 0.93,
    /// others 0.17–0.26).
    public static let meThreshold = 0.6
    /// Whisper reads 30 s windows; longer turns are cut into pieces no longer than this.
    public static let maxPiece = 25.0
    /// Shorter turns are dropped (coughs, clicks).
    public static let minTurn = 0.3
    /// Speech separated by a pause shorter than this is one stretch. Languages and speakers change at pauses,
    /// so pieces never join across a real pause (joining across 1 s glued a Hindi, a Tamil and a Telugu line
    /// into one Hindi decode in the Nov 16 check).
    public static let pause = 0.3
    /// Inside a stretch, a change of speaker counts only when the other speaker holds it this long; shorter
    /// switches are clustering noise (the helper split one Hindi sentence mid-word).
    public static let minSwitch = 2.0

    public struct Piece: Sendable, Equatable {
        public var start: Double
        public var end: Double
        public var speaker: String
        public var isMe: Bool
    }

    /// Whether a turn is the user's own voice: its own similarity decides; without one, its speaker's average does.
    public static func isMe(_ turn: SpeakerTurn, speakerSimilarity: [Int: Double]) -> Bool {
        if let s = turn.meSimilarity { return s >= meThreshold }
        return (speakerSimilarity[turn.speaker] ?? 0) >= meThreshold
    }

    public static func pieces(_ turns: [SpeakerTurn], speakerSimilarity: [Int: Double] = [:]) -> [Piece] {
        let sorted = turns.filter { $0.end - $0.start >= minTurn }.sorted { $0.start < $1.start }
        // 1. stretches of speech between pauses
        var stretches: [[SpeakerTurn]] = []
        var stretchEnd = -Double.infinity
        for t in sorted {
            if t.start - stretchEnd < pause, !stretches.isEmpty { stretches[stretches.count - 1].append(t) } else { stretches.append([t]) }
            stretchEnd = max(stretchEnd, t.end)
        }
        // 2. inside a stretch, runs of one speaker; a run shorter than minSwitch joins its neighbour
        struct Run { var start: Double; var end: Double; var turns: [SpeakerTurn] }
        var runs: [Run] = []
        for stretch in stretches {
            var local: [Run] = []
            for t in stretch {
                if var last = local.last, last.turns.last?.speaker == t.speaker {
                    last.end = max(last.end, t.end); last.turns.append(t); local[local.count - 1] = last
                } else { local.append(Run(start: t.start, end: t.end, turns: [t])) }
            }
            var i = 0
            while local.count > 1, i < local.count {
                if local[i].end - local[i].start < minSwitch {
                    let j = i == 0 ? 1 : (i == local.count - 1 ? i - 1 :
                        (local[i - 1].end - local[i - 1].start >= local[i + 1].end - local[i + 1].start ? i - 1 : i + 1))
                    let a = min(i, j), b = max(i, j)
                    local[a] = Run(start: min(local[a].start, local[b].start), end: max(local[a].end, local[b].end), turns: local[a].turns + local[b].turns)
                    local.remove(at: b)
                    i = 0
                } else { i += 1 }
            }
            runs += local
        }
        // 3. name each run by its main speaker (most seconds); "Me" by duration-weighted similarity
        var names: [Int: String] = [:]
        var next = 1
        var out: [Piece] = []
        for run in runs {
            var seconds: [Int: Double] = [:]
            var meWeight = 0.0, meTotal = 0.0
            for t in run.turns {
                let d = t.end - t.start
                seconds[t.speaker, default: 0] += d
                if let s = t.meSimilarity ?? speakerSimilarity[t.speaker] { meWeight += s * d; meTotal += d }
            }
            let main = seconds.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? 0
            let me = meTotal > 0 && meWeight / meTotal >= meThreshold
            let name: String
            if me { name = "Me" } else if let n = names[main] { name = n } else { name = "Speaker \(next)"; names[main] = name; next += 1 }
            let count = Int((run.end - run.start) / maxPiece) + 1
            let step = (run.end - run.start) / Double(count)
            for k in 0..<count {
                out.append(Piece(start: run.start + Double(k) * step, end: k == count - 1 ? run.end : run.start + Double(k + 1) * step,
                                 speaker: name, isMe: me))
            }
        }
        return out
    }
}

/// Transcript file: one JSON object per line, appended as each piece is done.
public enum TranscriptFile {
    public static func encode(_ segment: MeetingSegment) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? e.encode(segment)) ?? Data(), as: UTF8.self)
    }

    public static func decode(_ text: String) -> [MeetingSegment] {
        text.split(separator: "\n").compactMap { try? JSONDecoder().decode(MeetingSegment.self, from: Data($0.utf8)) }
    }
}
