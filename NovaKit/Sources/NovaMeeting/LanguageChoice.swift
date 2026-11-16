import Foundation

/// One Whisper decode of a piece of speech in one language.
public struct LanguageDecode: Sendable, Equatable {
    public var language: String
    public var text: String
    /// Mean token log-probability (higher = the model was surer of these words).
    public var meanLogProb: Double

    public init(language: String, text: String, meanLogProb: Double) {
        self.language = language
        self.text = text
        self.meanLogProb = meanLogProb
    }
}

/// How the language of a turn is chosen. Whisper's own language detection is fine for English, Hindi and Tamil
/// but nearly blind to Telugu (0.2 % on a clear Telugu line in the Nov 16 spike, which it wrote out in Devanagari).
/// So: trust detection only when it is clearly sure among the meeting's languages; otherwise decode in each
/// candidate, drop decodes written in the wrong script, and keep the one Whisper was surest of.
public enum LanguageChoice {
    /// Detection at or above this share (among the meeting's languages) is taken without re-decoding.
    public static let sure = 0.8
    /// Below this the language is not tried at all (English only; the Indic languages are always tried).
    public static let englishFloor = 0.05
    /// Decodes this close in mean log-probability count as a tie, broken by detection.
    public static let tie = 0.005

    /// Detection probabilities kept to the meeting's languages and scaled to sum to 1.
    public static func restricted(_ all: [String: Double], to languages: [String]) -> [String: Double] {
        var kept: [String: Double] = [:]
        for l in languages { kept[l] = max(0, all[l] ?? 0) }
        let total = kept.values.reduce(0, +)
        guard total > 0 else { return Dictionary(uniqueKeysWithValues: languages.map { ($0, 1 / Double(languages.count)) }) }
        return kept.mapValues { $0 / total }
    }

    /// The language detection is sure of, if any.
    public static func sureLanguage(_ restricted: [String: Double]) -> String? {
        guard let top = restricted.max(by: { $0.value < $1.value }), top.value >= sure else { return nil }
        return top.key
    }

    /// Languages worth a forced decode, most likely first.
    public static func candidates(_ restricted: [String: Double]) -> [String] {
        restricted.filter { $0.key != "en" || $0.value >= englishFloor }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
    }

    /// The best decode: right script first, then surest words, ties broken by detection.
    public static func pick(_ decodes: [LanguageDecode], restricted: [String: Double]) -> LanguageDecode? {
        let valid = decodes.filter { scriptMatches($0.text, language: $0.language) && !$0.text.isEmpty }
        return valid.max { a, b in
            if abs(a.meanLogProb - b.meanLogProb) < tie { return (restricted[a.language] ?? 0) < (restricted[b.language] ?? 0) }
            return a.meanLogProb < b.meanLogProb
        }
    }

    // MARK: scripts

    enum Script { case latin, devanagari, tamil, telugu, otherIndic, other }

    static let expected: [String: Script] = ["hi": .devanagari, "mr": .devanagari, "ta": .tamil, "te": .telugu, "en": .latin]

    static func script(of scalar: Unicode.Scalar) -> Script? {
        guard scalar.properties.isAlphabetic else { return nil } // digits, spaces, punctuation, marks do not vote
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: return .latin
        case 0x900...0x97F: return .devanagari
        case 0xB80...0xBFF: return .tamil
        case 0xC00...0xC7F: return .telugu
        case 0x980...0xDFF: return .otherIndic
        default: return .other
        }
    }

    /// Whether `text` is written the way `language` is written. English words inside an Indian-language line are
    /// normal (code-mixing), so Latin letters do not count against it; letters of another Indian script do.
    public static func scriptMatches(_ text: String, language: String) -> Bool {
        guard let want = expected[language] else { return true }
        var counts: [Script: Int] = [:]
        for s in text.unicodeScalars { if let k = script(of: s) { counts[k, default: 0] += 1 } }
        let indic = [Script.devanagari, .tamil, .telugu, .otherIndic].reduce(0) { $0 + (counts[$1] ?? 0) }
        let other = counts[.other] ?? 0
        if want == .latin {
            let latin = counts[.latin] ?? 0
            return latin > 0 && Double(indic + other) <= 0.2 * Double(latin + indic + other)
        }
        guard indic > 0 else { return false } // all Latin: that is English, not this language
        return Double(counts[want] ?? 0) >= 0.8 * Double(indic) && other <= indic / 5
    }
}
