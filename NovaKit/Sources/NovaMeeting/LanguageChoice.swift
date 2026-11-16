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

/// How the language of a piece is chosen (interim rule, 2026-11-16).
///
/// Whisper large-v3-turbo cannot tell the Indian languages apart reliably. On 24 synthetic Telugu lines it never
/// picked Telugu, and 12 of them came out at 0.8 or more for Hindi or Tamil; one Tamil line was 0.91 "Hindi".
/// Comparing forced decodes did not help either (12/34 right): the Hindi decode is a confident Devanagari
/// spelling of whatever was said. So:
/// - English is the only language taken from detection (English lines detect at 0.99+).
/// - With one Indian language in the meeting, everything else is decoded in it ("meeting").
/// - With several, the piece keeps Whisper's own guess and is marked "uncertain" — never "detected".
public enum LanguageChoice {
    /// Detection at or above this share (among the meeting's languages) is trusted, for English only.
    public static let sure = 0.8

    /// Detection probabilities kept to the meeting's languages and scaled to sum to 1.
    public static func restricted(_ all: [String: Double], to languages: [String]) -> [String: Double] {
        var kept: [String: Double] = [:]
        for l in languages { kept[l] = max(0, all[l] ?? 0) }
        let total = kept.values.reduce(0, +)
        guard total > 0 else { return Dictionary(uniqueKeysWithValues: languages.map { ($0, 1 / Double(languages.count)) }) }
        return kept.mapValues { $0 / total }
    }

    /// True when detection is sure the piece is English.
    public static func isSurelyEnglish(_ restricted: [String: Double]) -> Bool {
        (restricted["en"] ?? 0) >= sure
    }

    /// Whisper's most likely language among the meeting's non-English languages (its guess for an uncertain piece).
    public static func likeliestIndian(_ restricted: [String: Double]) -> String? {
        restricted.filter { $0.key != "en" }.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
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
