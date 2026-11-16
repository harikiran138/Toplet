import Foundation
@testable import NovaCore
@testable import NovaMeeting

/// Meeting mode without Whisper or the speaker models: the language rule, how turns become pieces, the WAV
/// slicing, the parsers and the local-server ownership helpers. Numbers come from the Nov 16 spike
/// (docs/NOVA-PHASE1-SPIKE.md), where a 6-line en/hi/ta/te meeting was built from macOS voices.
struct MeetingTests {
    static let telugu = "మనం కొత్త డిజైన్ను క్లైంట్కు సోమవారం చూపించాలి"
    static let teluguInDevanagari = "मनं कोत्त डिजैन्नु क्लैंट कु सोमवारं चूपिन्चाली"
    static let tamil = "நான் சோதனை அறிக்கையை நாளை அனுப்புகிறேன்"
    static let hindiMixed = "ठीक है, मैं database migration का काम गुरुवार तक पूरा कर दूँगी"

    func run() async {
        scripts()
        languageRule()
        await resolveUsesFewDecodesWhenSureAndRescoresWhenNot()
        piecesFollowPausesAndIgnoreBriefFlips()
        wavRoundTripAndSlices()
        parsers()
        serverOwnership()
    }

    func scripts() {
        check(LanguageChoice.scriptMatches(Self.telugu, language: "te"))
        check(!LanguageChoice.scriptMatches(Self.telugu, language: "hi"))
        check(!LanguageChoice.scriptMatches(Self.teluguInDevanagari, language: "te")) // the spike's wrong Telugu
        check(LanguageChoice.scriptMatches(Self.tamil, language: "ta"))
        check(!LanguageChoice.scriptMatches(Self.hindiMixed, language: "ta")) // a Tamil decode that came out in Devanagari
        check(LanguageChoice.scriptMatches(Self.hindiMixed, language: "hi")) // English words inside Hindi are fine
        check(!LanguageChoice.scriptMatches("Okay, decision: PostgreSQL.", language: "hi")) // all Latin is English
        check(LanguageChoice.scriptMatches("Okay, decision: PostgreSQL.", language: "en"))
        check(!LanguageChoice.scriptMatches(Self.hindiMixed, language: "en"))
    }

    func languageRule() {
        let langs = ["en", "hi", "ta", "te"]
        let english = LanguageChoice.restricted(["en": 0.9998, "hi": 0.0001], to: langs)
        check(abs(english.values.reduce(0, +) - 1) < 1e-9)
        check(LanguageChoice.isSurelyEnglish(english))
        // real failure (te11): a Telugu line Whisper puts at 0.94 Hindi among the four. Not English, so not trusted.
        let teluguAsHindi = LanguageChoice.restricted(["en": 0.01, "hi": 0.9, "ta": 0.05, "te": 0.0], to: langs)
        check(!LanguageChoice.isSurelyEnglish(teluguAsHindi))
        check(LanguageChoice.likeliestIndian(teluguAsHindi) == "hi") // what an uncertain piece is labelled with
        check(!LanguageChoice.isSurelyEnglish(LanguageChoice.restricted([:], to: langs)))
    }

    func resolveUsesFewDecodesWhenSureAndRescoresWhenNot() async {
        func result(_ l: String, _ text: String, _ lp: Double, _ probs: [String: Double] = [:]) -> WhisperServer.Result {
            WhisperServer.Result(decode: LanguageDecode(language: l, text: text, meanLogProb: lp), probabilities: probs)
        }
        let teluguAsHindi = ["en": 0.01, "hi": 0.9, "ta": 0.05, "te": 0.0] // te11's pattern
        var calls: [String?] = []
        // sure English: one decode, "detected"
        let sure = try? await MeetingTranscriber.resolve(languages: ["en", "hi", "ta", "te"]) { lang in
            calls.append(lang); return result("en", "We will use PostgreSQL.", -0.1, ["en": 0.999])
        }
        check(sure?.by == "detected" && sure?.decode.language == "en" && calls == [nil])
        // one Indian language in the meeting: a "sure Hindi" Telugu line is decoded as Telugu
        calls = []
        let one = try? await MeetingTranscriber.resolve(languages: ["en", "te"]) { lang in
            calls.append(lang)
            return lang == nil ? result("hi", Self.teluguInDevanagari, -0.1, teluguAsHindi) : result("te", Self.telugu, -0.2)
        }
        check(one?.by == "meeting" && one?.decode.language == "te" && calls.count == 2 && calls.last! == "te")
        // several Indian languages: Whisper's guess, marked uncertain, never "detected"; no extra decodes
        calls = []
        let several = try? await MeetingTranscriber.resolve(languages: ["en", "hi", "ta", "te"]) { lang in
            calls.append(lang); return result("hi", Self.teluguInDevanagari, -0.1, teluguAsHindi)
        }
        check(several?.by == "uncertain" && several?.decode.language == "hi" && calls == [nil])
        // Whisper's top language outside the meeting's set is replaced by the likeliest one inside it
        let outside = try? await MeetingTranscriber.resolve(languages: ["en", "hi", "ta"]) { _ in
            result("th", Self.tamil, -0.3, ["th": 0.5, "ta": 0.3, "hi": 0.1])
        }
        check(outside?.by == "uncertain" && outside?.decode.language == "ta")
        // English text under a sure-English detection that is not Latin is not "detected"
        let odd = try? await MeetingTranscriber.resolve(languages: ["en", "hi"]) { lang in
            lang == nil ? result("en", Self.hindiMixed, -0.2, ["en": 0.9]) : result("hi", Self.hindiMixed, -0.2)
        }
        check(odd?.by == "meeting" && odd?.decode.language == "hi")
        // empty speech gives nothing
        let silent = try? await MeetingTranscriber.resolve(languages: ["en"]) { _ in result("en", "", -1, ["en": 1]) }
        check(silent == nil)
    }

    func piecesFollowPausesAndIgnoreBriefFlips() {
        // the helper's real output for the spike meeting (speaker 1 is a mid-word flip inside the Hindi line)
        let turns = [SpeakerTurn(start: 0.031, end: 6.005, speaker: 0, meSimilarity: 0.95),
                     SpeakerTurn(start: 6.865, end: 8.03, speaker: 1, meSimilarity: 0.07),
                     SpeakerTurn(start: 8.03, end: 11.287, speaker: 2, meSimilarity: 0.19),
                     SpeakerTurn(start: 12.164, end: 17.21, speaker: 2, meSimilarity: 0.19),
                     SpeakerTurn(start: 18.053, end: 18.965, speaker: 2, meSimilarity: 0.2),
                     SpeakerTurn(start: 18.965, end: 23.808, speaker: 4, meSimilarity: 0.24),
                     SpeakerTurn(start: 24.685, end: 34.47, speaker: 0, meSimilarity: 0.93),
                     SpeakerTurn(start: 35.37, end: 40.14, speaker: 1, meSimilarity: 0.19),
                     SpeakerTurn(start: 40.5, end: 40.6, speaker: 3)] // a click: dropped
        let p = TurnPlan.pieces(turns)
        check(p.count == 6)
        check(p.map(\.speaker) == ["Me", "Speaker 1", "Speaker 1", "Speaker 2", "Me", "Speaker 3"])
        check(abs(p[1].start - 6.865) < 0.001 && abs(p[1].end - 11.287) < 0.001) // the flip is inside one piece
        check(abs(p[3].start - 18.053) < 0.001) // the 0.9 s flip joins the Telugu speaker's run
        check(p[0].isMe && p[4].isMe && !p[2].isMe)
        // no similarity on the turn: the speaker's meeting-wide similarity decides
        let byAverage = TurnPlan.pieces([SpeakerTurn(start: 0, end: 3, speaker: 7)], speakerSimilarity: [7: 0.8])
        check(byAverage.first?.speaker == "Me")
        // a 60 s monologue becomes three pieces of 20 s, end to end
        let long = TurnPlan.pieces([SpeakerTurn(start: 0, end: 60, speaker: 0)])
        check(long.count == 3 && long.allSatisfy { $0.end - $0.start <= TurnPlan.maxPiece } && long.last?.end == 60)
        // two people with a real pause between them stay separate
        let two = TurnPlan.pieces([SpeakerTurn(start: 0, end: 1, speaker: 0), SpeakerTurn(start: 1.5, end: 2.5, speaker: 1)])
        check(two.map(\.speaker) == ["Speaker 1", "Speaker 2"])
    }

    func wavRoundTripAndSlices() {
        let samples = (0..<32_000).map { Int16(truncatingIfNeeded: $0) } // 2 s
        let pcm = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let file = WavAudio.wav(pcm)
        let audio = WavAudio(wav: file)
        check(audio?.pcm == pcm && audio?.seconds == 2)
        let half = audio.flatMap { WavAudio(wav: $0.slice(from: 0.5, to: 1.0)) }
        check(half?.pcm.count == 16_000)
        check(audio?.slice(from: 1.9, to: 5).count == 44 + 3_200) // clamped to the end
        // a LIST chunk before the data is skipped
        var withList = Data(file.prefix(36))
        withList.append(Data("LIST".utf8)); withList.append(contentsOf: [4, 0, 0, 0]); withList.append(Data("INFO".utf8))
        withList.append(file.suffix(from: 36))
        check(WavAudio(wav: withList)?.pcm == pcm)
        // 44.1 kHz is refused (ffmpeg converts before this point)
        var wrongRate = file
        wrongRate.replaceSubrange(24..<28, with: [0x44, 0xAC, 0, 0])
        check(WavAudio(wav: wrongRate) == nil)
        check(WavAudio(wav: Data("not a wav".utf8)) == nil)
    }

    func parsers() {
        let verbose = """
        {"text": " बजटिंका आम\\nोधिन्च लेदू ।  Done .", "language_probabilities": {"hi": 0.6, "ta": 0.3},
         "segments": [{"tokens": [1, 2, 3], "avg_logprob": -0.1}, {"tokens": [1], "avg_logprob": -0.5}]}
        """
        let r = try? WhisperServer.parse(Data(verbose.utf8), forced: nil)
        check(r?.decode.language == "hi" && r?.probabilities["ta"] == 0.3)
        check(abs((r?.decode.meanLogProb ?? 0) - (-0.2)) < 1e-9) // token-weighted: (3 × -0.1 + -0.5) / 4
        check(r?.decode.text == "बजटिंका आमोधिन्च लेदू। Done.")
        let forced = try? WhisperServer.parse(Data(verbose.utf8), forced: "te")
        check(forced?.decode.language == "te" && forced?.probabilities.isEmpty == true)
        check((try? WhisperServer.parse(Data(#"{"error": "failed to read audio"}"#.utf8), forced: nil)) == nil)

        let helper = #"{"turns": [{"start": 0.0, "end": 2.5, "speaker": 0, "me_similarity": 0.9}, {"start": 3, "end": 4, "speaker": 1, "me_similarity": null}], "speakers": {"0": {"me_similarity": 0.91}}}"#
        let d = try? SpeakerHelper.parse(Data(helper.utf8))
        check(d?.turns.count == 2 && d?.turns[1].meSimilarity == nil && d?.speakerSimilarity[0] == 0.91)

        let seg = MeetingSegment(start: 65.2, end: 70, speaker: "Me", isMe: true, language: "te", languageBy: "rescored", text: Self.telugu)
        check(TranscriptFile.decode(TranscriptFile.encode(seg) + "\n" + "garbage\n") == [seg])
        check(seg.line.hasPrefix("[01:05 Me · te] "))
    }

    func serverOwnership() {
        check(LocalServerAuth.newKey().count == 64 && LocalServerAuth.newKey() != LocalServerAuth.newKey())
        guard let port = LocalServerAuth.freePort() else { check(false); return }
        check(LocalServerAuth.listenerPIDs(port: port).isEmpty) // free means nobody listens
        // this process listening: lsof reports our own PID, so a server we did not start would be told apart
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        check(bound == 0 && listen(fd, 1) == 0)
        check(LocalServerAuth.listenerPIDs(port: port) == [getpid()])
        // orphan servers: only parent-less processes of that binary on Nova's model folder
        let ps = """
          52713     1 /opt/homebrew/bin/llama-server -m /Users/x/Library/Application Support/Toplet/nova-models/Qwen.gguf --port 58731
          52800  4242 /opt/homebrew/bin/llama-server -m /Users/x/Library/Application Support/Toplet/nova-models/Qwen.gguf --port 61000
          52900     1 /opt/homebrew/bin/llama-server -m /Users/x/other-app/model.gguf
          53000     1 /usr/bin/vim /Users/x/Library/Application Support/Toplet/nova-models/notes llama-server
          53100     1 /opt/homebrew/bin/whisper-server -m /Users/x/Library/Application Support/Toplet/nova-models/ggml.bin
        """
        let marker = "/Users/x/Library/Application Support/Toplet/nova-models"
        check(LocalServerAuth.orphans(inPS: ps, binary: "llama-server", marker: marker) == [52713])
        check(LocalServerAuth.orphans(inPS: ps, binary: "whisper-server", marker: marker) == [53100])
        // setup checks report what is missing in plain words
        var setup = MeetingSetup()
        setup.support = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nova-no-such-support")
        check(setup.missing().contains { $0.contains("Whisper model") })
    }
}
