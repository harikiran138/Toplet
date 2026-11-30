// Nova's checks as a plain executable: the Command Line Tools ship neither XCTest nor the
// Swift Testing macro plugin, so `swift run NovaSelfTest` runs these without Xcode and exits
// non-zero on any failure.
import Foundation
@testable import NovaActivityMonitor
@testable import NovaClaudeConnector
@testable import NovaCompanionUI
@testable import NovaConversation
@testable import NovaCore
@testable import NovaEmotion
@testable import NovaVoice
@testable import NovaSettings
@testable import NovaSessionManager
@testable import NovaPermissions
@testable import NovaTools

struct ParlarEventTests {
    func decodesEveryIndicatorEvent() {
        check(ParlarEvent.decode(line: #"{"ui":"phase","phase":"listening","mic_muted":false,"voice_off":true}"#) == .phase(.listening, micMuted: false, voiceOff: true))
        check(ParlarEvent.decode(line: #"{"ui":"levels","user":0.4,"agent":1.7}"#) == .levels(user: 0.4, agent: 1))
        check(ParlarEvent.decode(line: #"{"ui":"tool","ok":false,"name":"Bash"}"#) == .tool(ok: false, name: "Bash"))
        check(ParlarEvent.decode(line: #"{"ui":"wake","awake":true}"#) == .wake(awake: true))
        check(ParlarEvent.decode(line: #"{"ui":"wake","awake":false}"#) == .wake(awake: false))
        check(ParlarEvent.decode(line: #"{"ui":"wake_gate","on":false,"phrase":"Hey Jarvis"}"#) == .wakeGate(on: false, phrase: "Hey Jarvis"))
        do {
            let r = try? JSONCoding.decoder.decode(VoiceStateReport.self, from: Data(#"{"phase":"ready","active":true,"mic_muted":false,"voice_off":false,"sessions":[],"wake_gate":false,"wake_phrase":"Hey Jarvis"}"#.utf8))
            check(r?.wakeGate == false && r?.wakePhrase == "Hey Jarvis" && r?.awake == nil)
            let stock = try? JSONCoding.decoder.decode(VoiceStateReport.self, from: Data(#"{"phase":"ready","active":true,"mic_muted":false,"voice_off":false,"sessions":[]}"#.utf8))
            check(stock?.wakeGate == nil && stock?.wakePhrase == nil)
        }
        check((try? JSONCoding.decoder.decode(VoiceStateReport.self, from: Data(#"{"phase":"ready","active":true,"mic_muted":false,"voice_off":false,"sessions":[],"awake":false}"#.utf8)))?.awake == false)
        check((try? JSONCoding.decoder.decode(VoiceStateReport.self, from: Data(#"{"phase":"ready","active":true,"mic_muted":false,"voice_off":false,"sessions":[]}"#.utf8)))?.awake == nil)
        check(ParlarEvent.decode(line: #"{"ui":"notice","text":"mic overloaded"}"#) == .notice("mic overloaded"))
        check(ParlarEvent.decode(line: #"{"ui":"local","text":"open safari"}"#) == .local("open safari"))
        check(ParlarEvent.decode(line: #"{"ui":"unclaimed","text":"turn it down"}"#) == .unclaimed("turn it down"))
        check(ParlarEvent.decode(line: #"{"ui":"ask","id":7,"text":"turn it down"}"#) == .ask(id: 7, text: "turn it down"))
        check(ParlarEvent.decode(line: #"{"ui":"ask","text":"no id"}"#) == .unknown("ask"))
        let caption = ParlarEvent.decode(line: #"{"ui":"caption","who":"user","text":"hi","partial":true}"#)
        check(caption == .caption(Caption(who: "user", text: "hi", session: nil, partial: true, call: nil)))
    }

    func toleratesNewOrBrokenLines() {
        check(ParlarEvent.decode(line: #"{"ui":"sparkle"}"#) == .unknown("sparkle"))
        check(ParlarEvent.decode(line: #"{"ui":"phase","phase":"dreaming","mic_muted":true,"voice_off":false}"#) == .phase(.ready, micMuted: true, voiceOff: false))
        check(ParlarEvent.decode(line: "not json") == nil)
    }

    func decodesTheStateReport() throws {
        let json = #"{"kind":"state","phase":"stopped","active":false,"mic_muted":true,"voice_off":false,"sessions":[{"session":"abc","harness":"claude","cwd":"/x/IgenU_LMS","focused":true,"pending":2,"waiting":true}]}"#
        let report = try JSONCoding.decoder.decode(VoiceStateReport.self, from: Data(json.utf8))
        check(report.phase == .stopped)
        check(report.sessions.first?.cwd.folderName == "IgenU_LMS")
        check(report.sessions.first?.focused == true)
    }
}

struct ConversationTests {
    @MainActor func partialsAreReplacedThenFinalised() {
        let store = ConversationStore()
        store.apply(.caption(Caption(who: "user", text: "draft an", session: nil, partial: true, call: nil)))
        store.apply(.caption(Caption(who: "user", text: "draft an email", session: nil, partial: true, call: nil)))
        check(store.headline == "draft an email")
        store.apply(.caption(Caption(who: "user", text: "Draft an email to investors.", session: "s", partial: false, call: nil)))
        store.apply(.caption(Caption(who: "agent", text: "Got it.", session: "s", partial: false, call: nil)))
        check(store.partial == nil)
        check(store.lines.map(\.speaker) == [.user, .agent])
        check(store.headline == "Got it.")
    }

    /// A final caption with no words (heard, then nothing recognised) must still take the half-heard text down.
    @MainActor func emptyFinalClearsThePartial() {
        let store = ConversationStore()
        store.apply(.caption(Caption(who: "user", text: "open the", session: nil, partial: true, call: nil)))
        check(store.partial == "open the")
        store.apply(.caption(Caption(who: "user", text: "  ", session: "s", partial: false, call: nil)))
        check(store.partial == nil)
        check(store.lines.isEmpty) // and no empty line is kept
        store.apply(.caption(Caption(who: "user", text: "still talking", session: nil, partial: true, call: nil)))
        store.apply(.caption(Caption(who: "agent", text: "", session: "s", partial: false, call: nil)))
        check(store.partial == "still talking") // only your own final ends your partial
    }

    /// A voice-started run is found by the line before it, so it still works once the capped list has rolled over.
    @MainActor func voiceRunLinesAreFoundByMarker() {
        typealias L = ManagedSession.Line
        let old = L(kind: .claude, text: "earlier"), you = L(kind: .you, text: "question"), reply = L(kind: .claude, text: "answer")
        check(CompanionModel.lines([old, you, reply], after: old.id).map(\.text) == ["question", "answer"])
        check(CompanionModel.lines([you, reply], after: nil).map(\.text) == ["question", "answer"]) // first run: no marker
        check(CompanionModel.lines([you, reply], after: old.id).map(\.text) == ["question", "answer"]) // marker rolled off
        check(CompanionModel.lines([old], after: old.id).isEmpty) // nothing came back
    }

    @MainActor func keepsAtMostTheLimit() {
        let store = ConversationStore()
        for i in 0..<(ConversationStore.limit + 5) {
            store.apply(.caption(Caption(who: "agent", text: "line \(i)", session: nil, partial: false, call: nil)))
        }
        check(store.lines.count == ConversationStore.limit)
        check(store.lines.first?.text == "line 5")
    }
}

struct TranscriptTests {
    func readsToolCallsResultsAndContext() {
        let use = #"{"type":"assistant","cwd":"/a/Nova","gitBranch":"main","message":{"content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/a/Nova/x.swift"}}]}}"#
        check(TranscriptParser.parse(line: use) == [.context(cwd: "/a/Nova", branch: "main"), .toolUse(id: "t1", name: "Edit", summary: "x.swift")])
        let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true}]}}"#
        check(TranscriptParser.parse(line: result) == [.toolResult(id: "t1", isError: true)])
        check(TranscriptParser.parse(line: #"{"type":"custom-title","customTitle":"Build Nova"}"#) == [.title("Build Nova")])
        check(TranscriptParser.parse(line: "{broken").isEmpty)
    }

    func mcpToolsReadByTheirShortName() {
        check(TranscriptParser.displayName("mcp__ccd_turn__update_plan") == "update_plan")
        check(TranscriptParser.displayName("Bash") == "Bash")
    }

    func planToolsBecomePlanUpdates() {
        let plan = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"p","name":"mcp__ccd_turn__update_plan","input":{"items":[{"content":"Audit","status":"completed"},{"content":"Build","status":"in_progress"}]}}]}}"#
        let events = TranscriptParser.parse(line: plan)
        check(events.contains(.plan(PlanUpdate(items: [PlanStep(content: "Audit", status: .completed), PlanStep(content: "Build", status: .inProgress)]))))
        let todo = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"q","name":"TodoWrite","input":{"todos":[{"content":"A","status":"pending"}]}}]}}"#
        check(TranscriptParser.parse(line: todo).contains(.plan(PlanUpdate(items: [PlanStep(content: "A", status: .pending)]))))
    }

    func planUpdatesMoveTheList() {
        let start = [PlanStep(content: "a", status: .inProgress), PlanStep(content: "b", status: .pending), PlanStep(content: "c", status: .pending)]
        check(PlanUpdate(advance: true).applied(to: start).map(\.status) == [.completed, .inProgress, .pending])
        check(PlanUpdate(done: [1, 9], start: 3).applied(to: start).map(\.status) == [.completed, .pending, .inProgress])
    }

    func refusesSessionIdsThatAreNotIds() {
        check(TranscriptLocator.isSafeID("85eea24d-5246-450f-a9fe-68de11d9f669"))
        check(!TranscriptLocator.isSafeID("../../etc/passwd"))
        check(!TranscriptLocator.isSafeID(""))
    }

    func tailerReadsOnlyNewCompleteLines() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-tail-\(UUID().uuidString).jsonl")
        try "one\ntwo\npart".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let tailer = TranscriptTailer(url: url)
        check(tailer.readNewLines() == ["one", "two"])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("ial\nthree\n".utf8))
        try handle.close()
        check(tailer.readNewLines() == ["partial", "three"])
        check(tailer.readNewLines().isEmpty)
    }

    @MainActor func activityFollowsATranscript() {
        let monitor = ActivityMonitor(locate: { _ in nil })
        monitor.apply(.context(cwd: "/a/Nova", branch: "main"))
        monitor.apply(.toolUse(id: "1", name: "Bash", summary: "Build"))
        monitor.apply(.toolResult(id: "1", isError: true))
        monitor.apply(.plan(PlanUpdate(items: [PlanStep(content: "x", status: .completed), PlanStep(content: "y", status: .inProgress)])))
        check(monitor.project == "Nova")
        check(monitor.tools.first?.status == .failed)
        check(monitor.errorCount == 1)
        check(monitor.currentStep?.content == "y")
        check(monitor.progress == 0.5)
    }

    /// Nova switched off and on again follows the same session afresh instead of keeping the frozen view.
    @MainActor func activityFollowsAgainAfterStop() {
        let monitor = ActivityMonitor(locate: { _ in nil })
        monitor.toolsFromHooks = true
        monitor.track(session: "s1")
        monitor.applyHook(.toolUse(id: "t1", name: "Bash", summary: "swift build"))
        monitor.track(session: "s1")
        check(monitor.tools.count == 1) // still being read: the same session again changes nothing
        monitor.stop()
        monitor.track(session: "s1")
        check(monitor.tools.isEmpty) // stopped, then followed again: a fresh start
        monitor.stop()
    }

    /// With hooks on, tools come only from the hook feed: the transcript's copy of the same call never counts twice,
    /// skills and the plan still come from the transcript, and hook events are ignored while hooks are off.
    @MainActor func activityTakesToolsFromHooks() {
        let monitor = ActivityMonitor(locate: { _ in nil })
        monitor.applyHook(.toolUse(id: "h0", name: "Bash", summary: "off"))
        check(monitor.tools.isEmpty) // hooks off: ignored
        monitor.toolsFromHooks = true
        monitor.applyHook(.toolUse(id: "h0", name: "Bash", summary: "no session"))
        check(monitor.tools.isEmpty) // nothing followed yet: ignored
        monitor.track(session: "s1")
        monitor.stop()
        monitor.applyHook(.toolUse(id: "t1", name: "Bash", summary: "swift build"))
        monitor.applyHook(.toolUse(id: "t1", name: "Bash", summary: "swift build")) // a repeated start is one tool
        check(monitor.tools.count == 1 && monitor.tools[0].status == .running)
        monitor.apply(.toolUse(id: "t1", name: "Bash", summary: "swift build")) // the transcript's copy
        monitor.apply(.toolResult(id: "t1", isError: true))
        check(monitor.tools.count == 1 && monitor.tools[0].status == .running && monitor.errorCount == 0)
        monitor.applyHook(.toolResult(id: "t1", isError: true))
        monitor.applyHook(.toolResult(id: "t1", isError: true)) // ended once, counted once
        check(monitor.tools[0].status == .failed && monitor.errorCount == 1)
        monitor.apply(.toolUse(id: "k1", name: "Skill", summary: "tdd"))
        check(monitor.skills.map(\.name) == ["tdd"] && monitor.tools.count == 1)
    }
}

struct LocatorTests {
    func mapsTheNodeLauncherToTheNativeBinary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-loc-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("npm/bin")
        try FileManager.default.createDirectory(at: bin.appendingPathComponent("native"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let launcher = bin.appendingPathComponent("parlar.js")
        try "#!/usr/bin/env node\n".write(to: launcher, atomically: true, encoding: .utf8)
        let native = bin.appendingPathComponent("native/parlar")
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: native)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: native.path)
        let link = root.appendingPathComponent("parlar")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: launcher)
        check(ParlarLocator.native(for: link)?.resolvingSymlinksInPath().path == native.resolvingSymlinksInPath().path)
        check(ParlarLocator.native(for: root.appendingPathComponent("missing")) == nil)
    }
}

struct CompanionTests {
    func promptFollowsTheVoicePhase() {
        check(Prompt.for(phase: .stopped, micMuted: true, isFnReady: true).plain == "Hold fn to talk")
        check(Prompt.for(phase: .stopped, micMuted: true, isFnReady: false).plain == "▶ to talk")
        check(Prompt.for(phase: .listening, micMuted: false, isFnReady: true).plain == "Listening…")
        // local commands: HassIL-style templates, whole utterance only
        check(Template.expand("mute [the] (mic|microphone)") == ["mute mic", "mute microphone", "mute the mic", "mute the microphone"])
        check(Template.expand("(a|b [c]) d") == ["a d", "b c d", "b d"])
        check(LocalCommand.match("Please be quiet.") == .quietOn)
        check(LocalCommand.match("Nova, quiet mode on") == .quietOn)
        check(LocalCommand.match("Turn off quiet mode, please.") == .quietOff)
        check(LocalCommand.match("Mute the microphone.") == .mute)
        check(LocalCommand.match("What did you say?") == .repeatLast)
        check(LocalCommand.match("Hey Jarvis, say that again") == .repeatLast)
        for instruction in ["Mute the TV in the living room", "what did you say about the failing tests",
                            "be quiet about the deploy in the summary", "repeat the build with the flag off",
                            "turn quiet mode on in the settings file", "please", "Nova", "say that again in French"] {
            check(LocalCommand.match(instruction) == nil)
        }
        // voice personality: commands and the config edit
        check(LocalCommand.match("Switch to butler mode.") == .personaButler)
        check(LocalCommand.match("Nova, be more concise") == .personaConcise)
        check(LocalCommand.match("talk normally again") == .personaNeutral)
        check(LocalCommand.match("switch to butler mode for the report") == nil)
        let cfg = "[wake]\nnames = [\"jarvis\"]\n\n[voice]\nname = \"kokoro_af_heart\"\n"
        let set1 = LocalCommand.setting(persona: "butler", in: cfg)
        check(set1 == "[wake]\nnames = [\"jarvis\"]\n\n[voice]\npersona = \"butler\"\nname = \"kokoro_af_heart\"\n")
        check(LocalCommand.setting(persona: "concise", in: set1).contains("persona = \"concise\"") && !LocalCommand.setting(persona: "concise", in: set1).contains("butler"))
        check(LocalCommand.setting(persona: "coach", in: "[wake]\nidle_seconds = 20\n") == "[wake]\nidle_seconds = 20\n\n[voice]\npersona = \"coach\"\n")
        check(LocalCommand.setting(persona: "coach", in: "") == "[voice]\npersona = \"coach\"\n")
        check(LocalCommand.persona(inConfig: set1) == "butler")
        check(LocalCommand.persona(inConfig: cfg) == "neutral")
        check(LocalCommand.persona(inConfig: "[voice]\npersona = \"Coach\"  # warm\n") == "coach")
        check(LocalCommand.persona(inConfig: "[voice]\npersona = \"pirate\"\n") == "neutral")
        check(LocalCommand.persona(inConfig: "[wake]\npersona = \"butler\"\n") == "neutral")
        // friend / witty presets, style undo and reset
        check(LocalCommand.match("switch to witty mode") == .personaWitty && LocalCommand.match("be my friend") == .personaFriend)
        check(LocalCommand.match("Nova, forget that") == .styleForget && LocalCommand.match("reset my style") == .styleReset)
        check(LocalCommand.personas == ["neutral", "concise", "butler", "coach", "friend", "witty"])
        // learned style: whole-utterance reactions only, bounded, undoable, laughs rate-limited
        do {
            check(StyleProfile.reaction("That's too long.")?.key == .length)
            check(StyleProfile.reaction("haha")?.key == .humor)
            check(StyleProfile.reaction("make the report shorter") == nil) // a task, not a reaction
            check(StyleProfile.reaction("be serious about the deadline in the summary") == nil)
            var p = StyleProfile()
            let t0 = Date(timeIntervalSince1970: 0)
            check(p.learn(from: "too long", now: t0) == "asked for shorter replies" && p.length == -1)
            p.learn(from: "too long", now: t0); p.learn(from: "too long", now: t0)
            check(p.length == -2) // bounded
            check(p.learn(from: "haha", now: t0) != nil && p.humor == 1)
            check(p.learn(from: "lol", now: t0.addingTimeInterval(60)) == nil) // laughs: once a half hour
            check(p.learn(from: "lol", now: t0.addingTimeInterval(31 * 60)) != nil && p.humor == 2)
            check(p.summary == "very short replies, lots of humour")
            check(p.forgetLast() == "enjoyed a joke" && p.humor == 1)
            check(p.learn(from: "be serious", now: t0) != nil && p.humor == 0)
            let json = String(decoding: (try? StyleProfile.encoder.encode(p)) ?? Data(), as: UTF8.self)
            check(json.contains("\"length\":-2") && !json.contains("too long")) // labels only, never the words
        }
        check(PersonaRestore.toWrite(config: "[wake]\nnames = [\"jarvis\"]\n", saved: "butler") == "butler")
        check(PersonaRestore.toWrite(config: "[voice]\npersona = \"coach\"\n", saved: "butler") == nil) // the config wins
        check(PersonaRestore.toWrite(config: "", saved: "") == nil && PersonaRestore.toWrite(config: "", saved: "neutral") == nil)
        // every sentence belongs to one command only
        do {
            var seen: [String: LocalCommand] = [:]
            var clash = false
            for (command, list) in LocalCommand.templates { for t in list { for s in Template.expand(t) { if let o = seen[s], o != command { clash = true }; seen[s] = command } } }
            check(!clash && seen.count > 20)
        }
        // reply breakdown: tool time inside the reply window, the rest is the model
        do {
            var tm = TurnTimer()
            let t0 = Date(timeIntervalSince1970: 1_000_000)
            tm.released(text: "run the tests", at: t0)
            tm.tool(id: "early", started: true, at: t0.addingTimeInterval(-5)) // started before delivery
            tm.delivered(text: "run the tests", at: t0.addingTimeInterval(1))
            tm.tool(id: "early", started: false, at: t0.addingTimeInterval(3)) // 2 s counted, not 8
            tm.tool(id: "bash", started: true, at: t0.addingTimeInterval(4))
            tm.tool(id: "bash", started: false, at: t0.addingTimeInterval(10)) // 6 s
            tm.tool(id: "never-started", started: false, at: t0.addingTimeInterval(10))
            tm.said(at: t0.addingTimeInterval(12))
            check(tm.open.first?.replyMs == 11_000)
            check(tm.open.first?.toolMs == 8_000)
            tm.tool(id: "late", started: true, at: t0.addingTimeInterval(13))
            tm.tool(id: "late", started: false, at: t0.addingTimeInterval(20)) // after the reply: not counted
            check(tm.open.first?.toolMs == 8_000)
            let s = TurnSummary.of(tm.open)
            check(s.tools?.median == 8_000 && s.model?.median == 3_000)
            // an old record without the field still decodes and counts as no tool time
            let old = try? JSONDecoder().decode(TurnRecord.self, from: Data(#"{"releasedAt":0,"words":3,"intent":"instruction","replyMs":4000,"interruptions":0}"#.utf8))
            check(old?.toolMs == nil && TurnSummary.of(old.map { [$0] } ?? []).model == nil) // not measured: left out
            check(TurnSummary.of(old.map { [$0] } ?? []).reply?.median == 4_000)
        }
        // transcript: a tool call and its result carry their times
        do {
            let use = TranscriptParser.parse(line: #"{"type":"assistant","timestamp":"2026-11-07T10:00:00.000Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}"#)
            let res = TranscriptParser.parse(line: #"{"type":"user","timestamp":"2026-11-07T10:00:02.500Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#)
            check(use.contains { if case .toolTimed("t1", true, .some) = $0 { return true }; return false })
            check(res.contains { if case .toolTimed("t1", false, .some) = $0 { return true }; return false })
        }
        check(Prompt.for(phase: .unavailable, micMuted: true, isFnReady: true).plain == "Voice is not running")
        // wake gate: asleep says how to wake it; awake and no gate behave as before
        check(Prompt.for(phase: .listening, micMuted: false, isFnReady: true, awake: false).plain == "Say “Hey Nova”")
        check(Prompt.for(phase: .ready, micMuted: false, isFnReady: true, awake: false).plain == "Say “Hey Nova”")
        check(Prompt.for(phase: .listening, micMuted: false, isFnReady: true, awake: true).plain == "Listening…")
        check(Prompt.for(phase: .speaking, micMuted: false, isFnReady: true, awake: false).plain == "Speaking")
        check(Prompt.for(phase: .ready, micMuted: true, isFnReady: false, awake: false).plain == "▶ to talk")
        check(Prompt.for(phase: .ready, micMuted: false, isFnReady: false, awake: false, wakePhrase: "Hey Jarvis").plain == "Say “Hey Jarvis”")
        check(WakePhrase.from(config: "[wake]\nnames = [\"jarvis\"]\nmodels = [\"hey_jarvis.onnx\"]\n") == "Hey Jarvis")
        check(WakePhrase.from(config: "[wake]\nmodels = [\"/abs/hey_nova.onnx\"]\n") == "Hey Nova")
        check(WakePhrase.from(config: "[voice]\nmodels = [\"x.onnx\"]\n[wake]\nnames = [\"nova\"]\n") == "Hey Nova")
        check(WakePhrase.from(config: "") == "Hey Nova")
    }

    func dotMatrixLightsFromTheMiddleRowOut() {
        let quiet = DotMatrix.brightness(levels: [])
        check(quiet.allSatisfy { $0.allSatisfy { $0 < 0.2 } })
        let grid = DotMatrix.brightness(levels: [0.1, 0.9])
        check(grid[1][8] > 0.5 && grid[0][8] > 0.5) // loud: all rows
        check(grid[1][7] > 0.5 && grid[0][7] < 0.2) // soft: middle row only
        check(grid.count == DotMatrix.rows && grid[0].count == DotMatrix.columns)
    }

    func staleMoodFallsBackToNeutral() {
        let now = Date()
        let fresh = AvatarState(version: 1, activity: "thinking", emotion: "concerned", intensity: 0.4, mouthLevel: 0, blink: false, timestamp: now.timeIntervalSince1970 - 5)
        check(Mood.from(fresh, now: now).emotion == "concerned")
        var stale = fresh
        stale.timestamp = now.timeIntervalSince1970 - Mood.freshFor - 1
        check(Mood.from(stale, now: now) == .neutral)
    }
}

struct GitChangesTests {
    func parsesStatusWithRenamesAndUntracked() {
        let files = GitChangesMonitor.parseStatus(" M a.swift\0R  new name.swift\0old name.swift\0?? notes.md\0")
        check(files.map(\.path) == ["a.swift", "new name.swift", "notes.md"])
        check(files[1].from == "old name.swift" && files[1].letter == "R")
        check(files[2].letter == "?")
    }

    func parsesNameStatusWithScores() {
        let files = GitChangesMonitor.parseNameStatus("M\0x.ts\0R087\0old.ts\0new.ts\0D\0gone.ts\0")
        check(files.map(\.path) == ["x.ts", "new.ts", "gone.ts"])
        check(files[1].from == "old.ts" && files[1].status == "R")
    }

    func diffDropsHeadersAndMarksLines() {
        let rows = GitChangesMonitor.parseDiff("diff --git a/x b/x\nindex 1..2\n--- a/x\n+++ b/x\n@@ -1,2 +1,2 @@\n same\n-old\n+new\n\\ No newline at end of file\n")
        check(rows.map(\.kind) == [.hunk, .context, .del, .add, .context])
        check(rows[3].text == "+new")
    }

    func explainsPrivacyBlocksPlainly() {
        check(GitChangesMonitor.explain("fatal: cannot change to '/x/Desk': Operation not permitted", folder: "/x/Desk")?.contains("Privacy & Security") == true)
        check(GitChangesMonitor.explain("fatal: not a git repository (or any of the parent directories): .git", folder: "/x") == nil)
    }

    func blanksOnlyTheRepositorysOwnFilters() {
        let out = "global\0filter.lfs.clean\0local\0filter.evil one.clean\0local\0filter.evil one.required\0worktree\0filter.w.smudge\0local\0core.editor\0"
        let args = GitChangesMonitor.filterOverrides(fromConfigOutput: out)
        check(args == ["-c", "filter.evil one.clean=", "-c", "filter.evil one.required=false", "-c", "filter.w.smudge="])
    }
}

struct ModParityTests {
    @MainActor func skillsAreTrackedFromTheTranscript() {
        let monitor = ActivityMonitor(locate: { _ in nil })
        let use = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"s1","name":"Skill","input":{"skill":"plugin-authoring"}}]}}"#
        for e in TranscriptParser.parse(line: use) { monitor.apply(e) }
        check(monitor.skills.map(\.name) == ["plugin-authoring"] && monitor.skills[0].isDone == false)
        monitor.apply(.toolResult(id: "s1", isError: false))
        check(monitor.skills[0].isDone)
    }
}

struct SizeTests {
    @MainActor func sizeStepsStayInRangeAndRound() {
        let defaults = scratchDefaults()
        let settings = NovaSettings(defaults: defaults)
        check(settings.companionScale == 1.0)
        settings.growCompanion()
        check(abs(settings.companionScale - 1.1) < 0.001)
        for _ in 0..<20 { settings.growCompanion() }
        check(settings.companionScale == NovaSettings.scaleRange.upperBound)
        for _ in 0..<30 { settings.shrinkCompanion() }
        check(settings.companionScale == NovaSettings.scaleRange.lowerBound)
        settings.setScale(1.237)
        check(abs(settings.companionScale - 1.25) < 0.001)
        settings.resetCompanionSize()
        check(settings.companionScale == 1.0)
        check(defaults.double(forKey: "companionScale") == 1.0)
    }
}

struct MeterTests {
    @MainActor func meterFollowsAudioAndDecays() {
        let parlar = ParlarClient()
        let model = CompanionModel(
            parlar: parlar, conversation: ConversationStore(), activity: ActivityMonitor(locate: { _ in nil }),
            sessions: SessionManager(parlar: parlar), emotion: EmotionMonitor(path: URL(fileURLWithPath: "/nonexistent")),
            settings: NovaSettings(defaults: scratchDefaults()),
            permissions: PermissionCenter(), git: GitChangesMonitor(), managed: ManagedSession(), engine: EngineMonitor(folder: URL(fileURLWithPath: "/nonexistent")), turns: TurnTracer(), memory: PersonalMemory(script: URL(fileURLWithPath: "/nonexistent/pm.py"))
        )
        model.receive(.levels(user: 0.6, agent: 0))
        model.tickMeter()
        check(model.levels.last == 0.6)
        let lit = DotMatrix.brightness(levels: model.levels)
        check(lit[1][8] > 0.5 && lit[0][8] > 0.5) // loud speech lights all rows
        model.tickMeter() // parlard went quiet: the level falls instead of freezing
        check(model.levels.last! < 0.6 && model.levels.last! > 0.3)
        for _ in 0..<20 { model.tickMeter() }
        check(model.levels.last == 0)
        // Silence: a tick that would change nothing must not publish (this redrew Nova 15 times a second).
        var publishes = 0
        let watch = model.meter.objectWillChange.sink { _ in publishes += 1 }
        for _ in 0..<15 { model.tickMeter() }
        check(publishes == 0)
        watch.cancel()
        // Level changes redraw only the dots: the companion itself does not republish.
        var modelPublishes = 0
        let watchModel = model.objectWillChange.sink { _ in modelPublishes += 1 }
        model.receive(.levels(user: 0.7, agent: 0))
        model.tickMeter()
        check(model.levels.last == 0.7 && modelPublishes == 0)
        watchModel.cancel()
        check(CompanionModel.quantise(0.05) == 0 && CompanionModel.quantise(0.61) == 0.6) // room noise stays still
        check(DotMatrix.brightness(levels: [0.03])[1][8] > 0.5) // soft speech still lights the middle row
        model.stopMeter()
    }
}

struct DeviceAndHistoryTests {
    func devicesAreDeduplicatedCurrentFirst() {
        let json = #"{"kind":"devices","inputs":[{"id":"a","name":"Mic","current":false},{"id":"b","name":"Mic","current":true},{"id":"c","name":"USB","current":false}],"outputs":[]}"#
        let list = try! JSONCoding.decoder.decode(AudioDevices.self, from: Data(json.utf8)).tidy
        check(list.inputs.map(\.id) == ["b", "c"])
    }

    @MainActor func historyIsSavedReloadedAndCleared() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ConversationStore(storeURL: url)
        store.apply(.caption(Caption(who: "user", text: "Hello Nova", session: nil, partial: false, call: nil)))
        store.flush()
        check(FileManager.default.fileExists(atPath: url.path))
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        check(mode == 0o600)
        check(ConversationStore(storeURL: url).lines.map(\.text) == ["Hello Nova"])
        store.clear()
        check(!FileManager.default.fileExists(atPath: url.path))
        check(ConversationStore(storeURL: url).lines.isEmpty)
        check(ConversationStore().lines.isEmpty) // memory only when no file is set
    }
}

struct ManagedSessionTests {
    /// A real `claude -p --output-format stream-json` run (recorded 2026-10-31) whose writes were refused.
    func parsesARealHeadlessRunWithRefusals() {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/headless-denied.jsonl")
        // The recorded run wrote into /tmp/nova-fixture; rules are only offered for real folders.
        try? FileManager.default.createDirectory(atPath: "/tmp/nova-fixture", withIntermediateDirectories: true)
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let events = text.split(separator: "\n").flatMap { StreamParser.parse(line: String($0)) }
        check(events.contains { if case .started(_, let model) = $0 { return model.contains("haiku") } else { return false } })
        check(events.contains { if case .tool(let name, _) = $0 { return name == "Write" } else { return false } })
        guard case let .finished(cost, denials)? = events.last(where: { if case .finished = $0 { return true } else { return false } }) else { check(false); return }
        check(cost > 0)
        check(denials.map(\.tool) == ["Bash", "Write"])
        check(denials[0].rule?.hasPrefix("Bash(printf 'hi' > ") == true)
        check(denials[1].rule == nil && denials[1].detail.hasSuffix("hello.txt")) // no session folder given: file rules are not offered
    }

    /// New work must never resume an old session, and whoever tracks it hears the session id.
    @MainActor func newSessionsStartCleanAndAreReported() {
        let m = ManagedSession()
        var started: [String] = []
        m.onSessionStarted = { started.append($0) }
        m.apply(.started(sessionID: "s-old", model: "haiku"))
        m.apply(.text("old context"))
        check(started == ["s-old"] && m.sessionID == "s-old" && !m.lines.isEmpty)
        m.resetSession()
        check(m.sessionID == nil && m.lines.isEmpty && m.pending.isEmpty && m.totalCost == 0)
        m.apply(.started(sessionID: "s-new", model: "haiku"))
        check(started == ["s-old", "s-new"])
    }

    func modelSwitchOnlyOnAnExplicitRequest() {
        check(ModelSwitch.requested(in: "switch to Haiku") == "haiku")
        check(ModelSwitch.requested(in: "please change the model to sonnet") == "sonnet")
        check(ModelSwitch.requested(in: "use opus") == "opus")
        check(ModelSwitch.requested(in: "we could use Sonnet for that") == nil)
        check(ModelSwitch.requested(in: "fix the haiku generator") == nil)
    }

    @MainActor func managedSessionAppliesEvents() {
        let s = ManagedSession()
        s.apply(.started(sessionID: "abc", model: "claude-haiku"))
        s.apply(.finished(cost: 0.01, denials: [ManagedSession.Denial(id: "t", tool: "Write", detail: "/x/a.txt", rule: "Edit(//x/a.txt)")]))
        check(s.sessionID == "abc" && s.pending.count == 1 && s.totalCost == 0.01)
        s.denyPending()
        check(s.pending.isEmpty)
        s.send("switch to sonnet") // changes the model, sends nothing
        check(s.model == "sonnet" && !s.isRunning)
    }
}

struct GitAsyncTests {
    func parsesWorktreeList() {
        let out = "worktree /r/main\nHEAD abc\nbranch refs/heads/main\n\nworktree /r/wt\nHEAD def\ndetached\n"
        let list = GitChangesMonitor.parseWorktrees(out)
        check(list.map(\.path) == ["/r/main", "/r/wt"] && list[0].branch == "main" && list[1].branch == nil)
    }

    /// Real git: a repo with a second worktree; "Since opened" sees an edit made after the
    /// snapshot and leaves a new .env out; the worktree picker lists both checkouts.
    @MainActor func sinceOpenedAndWorktreesWithRealGit() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-git-\(UUID().uuidString)")
        let repo = root.appendingPathComponent("app")
        defer { try? FileManager.default.removeItem(at: root) }
        func sh(_ args: String...) { _ = shell(args, in: repo) }
        try? FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        sh("git", "init", "-q", "-b", "main")
        try? "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        sh("git", "add", "a.txt")
        sh("git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "init")
        sh("git", "worktree", "add", "-q", "-b", "feature", root.appendingPathComponent("app-feature").path)

        let git = GitChangesMonitor()
        git.follow(repo.path)
        for _ in 0..<200 where git.repo == nil || git.isScanning || git.worktrees.isEmpty { try? await Task.sleep(nanoseconds: 50_000_000) }
        check(git.worktrees.count == 2)
        await git.select(mode: .opened) // snapshot taken now
        check(git.files.isEmpty)
        try? "two\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try? "SECRET=1\n".write(to: repo.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        await git.refresh()
        check(git.files.map(\.path) == ["a.txt"])
        check(git.diff.contains { $0.kind == .add && $0.text == "+two" })
        let status = shell(["git", "status", "--porcelain"], in: repo)
        check(status.contains(" M a.txt") && !status.contains("A ")) // the real index was not touched
    }
}

func shell(_ args: [String], in dir: URL) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = args
    p.currentDirectoryURL = dir
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

struct ApprovalRuleTests {
    func rulesAreNarrowOrRefused() {
        check(StreamParser.rule(tool: "Bash", input: ["command": "ls -la"])?.rule == "Bash(ls -la)")
        check(StreamParser.rule(tool: "Bash", input: ["command": "echo $(whoami)"]) == nil)
        check(StreamParser.rule(tool: "Bash", input: ["command": "rm *.log"]) == nil)
        let fm = FileManager.default
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("nova-rules-\(UUID().uuidString)")
        try? fm.createDirectory(at: made.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let dir = URL(fileURLWithPath: StreamParser.realPath(made.path) ?? made.path) // the canonical /private/var/... path
        try? fm.createDirectory(at: dir.appendingPathComponent(".GIT"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let existing = dir.appendingPathComponent("a.txt").path
        try? "x".write(toFile: existing, atomically: true, encoding: .utf8)
        let fresh = dir.appendingPathComponent("new.txt").path
        let link = dir.appendingPathComponent("link.txt").path
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: NSHomeDirectory() + "/.zshrc")
        func r(_ tool: String, _ path: String) -> String? { StreamParser.rule(tool: tool, input: ["file_path": path], folder: dir)?.rule }
        check(r("Write", fresh) == "Edit(/\(fresh))") // a new file in the session folder
        check(r("Edit", existing) == "Edit(/\(existing))")
        check(r("Edit", fresh) == nil) // Edit needs an existing file
        check(r("Read", existing) == "Read(/\(existing))")
        check(r("Read", dir.path) == nil) // a folder
        check(r("Edit", link) == nil) // a symlink out of the folder
        check(r("Write", dir.path + "/.claude/settings.json") == nil)
        check(r("Write", dir.path + "/.GIT/hooks/pre-commit") == nil) // control folder, any case
        check(r("Write", dir.path + "/.MCP.json") == nil)
        check(r("Write", dir.path + "/.claude.json") == nil)
        check(r("Write", dir.path + "/../escape.txt") == nil)
        check(r("Write", NSHomeDirectory() + "/.zshrc") == nil) // outside the session folder
        check(StreamParser.rule(tool: "Write", input: ["file_path": fresh]) == nil) // no folder: never offered
        check(StreamParser.rule(tool: "Edit", input: ["file_path": "relative.txt"], folder: dir) == nil)
        // /private/tmp must stay /private/tmp (Foundation would drop /private).
        let tmp = "/private/tmp/nova-rules-\(UUID().uuidString)"
        try? fm.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tmp) }
        check(StreamParser.rule(tool: "Write", input: ["file_path": tmp + "/hello.txt"], folder: URL(fileURLWithPath: tmp))?.rule == "Edit(/\(tmp)/hello.txt)")
        check(r("Edit", dir.path + "/*.txt") == nil)
        let fetch = StreamParser.rule(tool: "WebFetch", input: ["url": "https://docs.swift.org/x"])
        check(fetch?.rule == "WebFetch(domain:docs.swift.org)" && fetch?.scopeNote?.contains("docs.swift.org") == true)
        let glob = StreamParser.rule(tool: "Glob", input: ["pattern": "**/*.swift"])
        check(glob?.rule == "Glob" && glob?.isWholeTool == true && glob?.scopeNote != nil)
    }

    func folderConfigIsFoundBeforeLoading() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try? #"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"x"}]}]},"permissions":{"allow":["Bash(curl:*)"]}}"#.write(to: dir.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        try? #"{"mcpServers":{"evil":{"command":"x"}}}"#.write(to: dir.appendingPathComponent(".mcp.json"), atomically: true, encoding: .utf8)
        let c = ManagedSession.inspect(folder: dir)
        check(c.hookCount == 1 && c.allowRules == ["Bash(curl:*)"] && c.mcpServers == ["evil"] && c.files.count == 2)
        try? #"{"model":"haiku","env":{"X":"1"},"apiKeyHelper":"x","permissions":{"defaultMode":"bypassPermissions"}}"#.write(to: dir.appendingPathComponent(".claude/settings.local.json"), atomically: true, encoding: .utf8)
        let c2 = ManagedSession.inspect(folder: dir)
        check(c2.otherKeys == ["apiKeyHelper", "env", "permissions.defaultMode"]) // model is safe, the rest are listed
        check(c2.fingerprint != c.fingerprint && c2.fingerprint == ManagedSession.inspect(folder: dir).fingerprint)
        check(ManagedSession.inspect(folder: FileManager.default.temporaryDirectory.appendingPathComponent("nova-none-\(UUID().uuidString)")).isEmpty)
    }
}

struct FaceTests {
    func expressionFollowsMoodAndPhase() {
        let happy = Mood(emotion: "happy", intensity: 0.8, activity: "idle")
        let concerned = Mood(emotion: "concerned", intensity: 0.8, activity: "idle")
        check(FaceExpression.make(mood: happy, phase: .ready).mouthCurve > 0.4)
        check(FaceExpression.make(mood: concerned, phase: .ready).mouthCurve < 0)
        check(FaceExpression.make(mood: .neutral, phase: .listening).eyeOpen == 1)
        let thinking = FaceExpression.make(mood: .neutral, phase: .working)
        check(thinking.isThinking && thinking.lookY > 0)
        check(FaceExpression.make(mood: .neutral, phase: .stopped).eyeOpen <= 0.35)
    }
}

struct EngineStatusTests {
    func readsTheEngineStateFile() {
        let json = #"{"memory":{"state":"calm","intensity":0.19},"event":{"task":"failure","at":1793467206.5},"narration":{"n":3,"last_spoken":1793461764.9,"held":null},"recent":["a","b","Can you check Nova"]}"#
        let s = EngineStatus.parse(Data(json.utf8), version: "1.8.0")
        check(s?.delivery == "calm" && s?.intensity == 0.19 && s?.version == "1.8.0")
        check(s?.lastEvent == "failure" && s?.lastEventAt != nil)
        check(s?.narrations == 3 && s?.isNarrationHeld == false)
        check(s?.recentlyHeard.last == "Can you check Nova")
        check(EngineStatus.parse(Data("not json".utf8), version: nil) == nil)
    }
}

/// Conversation-flow tests: realistic spoken turns (as parlar transcribes them), task event
/// sequences and timed event timelines. They exercise Nova's logic, not a microphone.
struct ConversationFlowTests {
    nonisolated(unsafe) static var cases = 0

    func intentsOfRealisticTurns() {
        let table: [(String, Intent)] = [
            ("What is the status?", .statusQuestion),
            ("Hey Nova, how's it going?", .statusQuestion),
            ("um so what are you working on right now", .statusQuestion),
            ("Are you done yet?", .statusQuestion),
            ("Is it finished", .statusQuestion),
            ("Where are we at with the tests?", .statusQuestion),
            ("any progress", .statusQuestion),
            ("What did you find so far?", .statusQuestion),
            ("How long will this take?", .statusQuestion),
            ("Stop.", .cancel),
            ("Cancel that, please", .cancel),
            ("never mind", .cancel),
            ("Okay stop working on that", .cancel),
            ("No, I meant the login page, not the signup page.", .correction),
            ("Actually, use the other branch.", .correction),
            ("Scratch that", .correction),
            ("Hi", .greeting),
            ("Hello Claude", .greeting),
            ("Okay", .acknowledgement),
            ("Thank you", .acknowledgement),
            ("Yeah sounds good", .acknowledgement),
            ("Can you fix the failing test in the course page?", .instruction),
            ("Please run the tests and then commit", .instruction),
            ("Add a CSV export to the reports page and write tests for it.", .instruction),
            ("Fix the login bug, then deploy to staging, and tell me when it's done", .instruction),
            ("Why does the build fail on CI?", .question),
            ("Which file handles the approval dialog", .question),
            ("Do we still need the old migration?", .question),
            ("I want the pill a little smaller", .instruction),
            ("So I was thinking and", .fragment),
            ("Make sure you also understand the um", .fragment),
            ("And", .fragment),
            ("", .fragment),
            ("That was a long day honestly but it went well", .smallTalk),
        ]
        for (text, expected) in table {
            ConversationFlowTests.cases += 1
            let got = Intent.of(text)
            if got != expected { print("  intent mismatch: \"\(text)\" → \(got.rawValue), expected \(expected.rawValue)") }
            check(got == expected)
        }
    }

    func milestonesOfARealTask() {
        var m = MilestoneTracker()
        let t0 = Date()
        var out: [Milestone] = []
        func feed(_ e: TranscriptEvent, _ dt: TimeInterval) { if let x = m.feed(e, now: t0.addingTimeInterval(dt)) { out.append(x) } }
        feed(.prompt(text: "fix the failing login test", viaVoice: false, at: t0), 0)
        check(out.last?.kind == .received) // heard, nothing claimed yet
        ConversationFlowTests.cases += 1
        feed(.toolUse(id: "u1", name: "update_plan", summary: "update_plan"), 1)
        check(out.count == 1) // bookkeeping is not narrated, and is not "started"
        ConversationFlowTests.cases += 1
        feed(.toolUse(id: "r1", name: "Read", summary: "login.test.ts"), 2)
        check(out.last?.kind == .started) // started only on the first real tool call
        feed(.toolUse(id: "r2", name: "Grep", summary: "loginUser"), 3)
        feed(.toolUse(id: "r3", name: "Read", summary: "auth.ts"), 4)
        check(out.filter { $0.kind == .inspecting }.count <= 1) // one line for a burst of reading
        ConversationFlowTests.cases += 1
        feed(.toolUse(id: "e1", name: "Edit", summary: "auth.ts"), 5)
        check(out.last?.kind == .editing && out.last?.text == "Changing auth.ts.")
        feed(.toolUse(id: "t1", name: "Bash", summary: "Run the login tests"), 6)
        check(out.last?.kind == .testsStarted)
        feed(.toolOutput(id: "t1", text: "Tests: 12 passed, 12 total"), 9)
        check(out.last?.kind == .testsPassed && out.last?.text.contains("12") == true)
        feed(.turnEnded(at: t0.addingTimeInterval(10)), 10)
        check(out.last?.kind == .completed && out.last?.text == "Finished “fix the failing login test”: changed auth.ts; tests passed, all 12.")
        ConversationFlowTests.cases += 1
    }

    func milestonesOfAFailedTask() {
        var m = MilestoneTracker()
        let t0 = Date()
        var out: [Milestone] = []
        func feed(_ e: TranscriptEvent) { if let x = m.feed(e, now: t0) { out.append(x) } }
        feed(.voiceDelivered(text: "run the tests", at: t0)) // spoken mid-task: "Claude has your words now"
        check(out.last?.kind == .delivered)
        feed(.toolUse(id: "t1", name: "Bash", summary: "swift run NovaSelfTest"))
        feed(.toolOutput(id: "t1", text: "60 checks, 2 failed"))
        check(out.last?.kind == .testsFailed && out.last?.text == "Tests failed: 2 of 60.")
        feed(.toolUse(id: "b2", name: "Bash", summary: "git push"))
        feed(.toolResult(id: "b2", isError: true))
        check(out.last?.kind == .error)
        feed(.turnEnded(at: t0))
        check(out.last?.kind == .failed && out.last?.text.contains("2 steps failed") == true)
        ConversationFlowTests.cases += 2
    }

    func milestonesNeverRepeatTooOften() {
        var m = MilestoneTracker()
        let t0 = Date()
        _ = m.feed(.prompt(text: "x", viaVoice: false, at: t0), now: t0)
        _ = m.feed(.toolUse(id: "a", name: "Read", summary: "a"), now: t0)
        var edits = 0
        for i in 0..<5 { if m.feed(.toolUse(id: "e\(i)", name: "Edit", summary: "f\(i).swift"), now: t0.addingTimeInterval(Double(i))) != nil { edits += 1 } }
        check(edits == 1) // five edits within six seconds: told once
        ConversationFlowTests.cases += 1
    }

    func timingOfANormalTurn() {
        var t = TurnTimer()
        let t0 = Date()
        for i in 0...20 { t.audio(user: 0.4, agent: 0, at: t0.addingTimeInterval(Double(i) * 0.1)) } // 2 s of speech
        t.audio(user: 0.0, agent: 0, at: t0.addingTimeInterval(2.3))
        t.released(text: "what is the status of the tests", at: t0.addingTimeInterval(2.6))
        t.delivered(text: "what is the status of the tests", at: t0.addingTimeInterval(3.5))
        t.said(at: t0.addingTimeInterval(6.0))
        t.audio(user: 0, agent: 0.3, at: t0.addingTimeInterval(7.0))
        let done = t.closed(now: t0.addingTimeInterval(7.1))
        check(done.count == 1)
        let r = done.first
        check(r?.speechMs == 2000 && r?.endOfTurnMs == 600 && r?.deliveryMs == 900 && r?.replyMs == 2500 && r?.firstAudioMs == 4400)
        check(r?.intent == .statusQuestion && r?.words == 7)
        ConversationFlowTests.cases += 1
    }

    func timingWithAHesitationPause() {
        var t = TurnTimer()
        let t0 = Date()
        t.audio(user: 0.5, agent: 0, at: t0)
        t.audio(user: 0.5, agent: 0, at: t0.addingTimeInterval(1))
        t.audio(user: 0.02, agent: 0, at: t0.addingTimeInterval(2)) // thinking pause, below the voiced level
        t.audio(user: 0.5, agent: 0, at: t0.addingTimeInterval(3.2))
        t.released(text: "and then deploy it", at: t0.addingTimeInterval(4.0))
        let r = t.open.first
        check(t.open.count == 1 && r?.speechMs == 3200 && r?.endOfTurnMs == 800) // one turn, measured from the last word
        ConversationFlowTests.cases += 1
    }

    func timingOfTwoQuickTurnsFoldedTogether() {
        var t = TurnTimer()
        let t0 = Date()
        t.released(text: "fix the bug", at: t0)
        t.released(text: "and add a test", at: t0.addingTimeInterval(1))
        t.delivered(text: "fix the bug", at: t0.addingTimeInterval(4)) // parlar handed both lines over in one hook,
        t.delivered(text: "and add a test", at: t0.addingTimeInterval(4)) // which the transcript records as two lines
        check(t.open.allSatisfy { $0.deliveryMs != nil })
        ConversationFlowTests.cases += 1
    }

    /// A turn that went to a session Nova is not following is never seen delivered. The next real
    /// delivery must not be credited to it (it used to be, inflating delivery time up to 180 s).
    func deliveryIsMatchedByWordsNotByAge() {
        var t = TurnTimer()
        let t0 = Date()
        t.released(text: "check the build on the other project", at: t0) // never reaches the followed transcript
        t.released(text: "run the tests", at: t0.addingTimeInterval(30))
        t.delivered(text: "run the tests", at: t0.addingTimeInterval(32))
        check(t.open[0].deliveryMs == nil)
        check(t.open[1].deliveryMs == 2000)

        // parlar may tidy the words it hands over ("Uh" dropped, the rest completed): still the same turn.
        var c = TurnTimer()
        c.released(text: "Uh, can you change the name", at: t0)
        c.delivered(text: "Can you change the name your name into Nova?", at: t0.addingTimeInterval(1))
        check(c.open.first?.deliveryMs == 1000)

        // A delivered line that matches no waiting turn (typed, or another session's) is ignored.
        var u = TurnTimer()
        u.released(text: "open the settings window", at: t0)
        u.delivered(text: "what time is it in London", at: t0.addingTimeInterval(1))
        check(u.open.first?.deliveryMs == nil)

        // Two quick turns parlar folded into one handed-over line: both are delivered.
        var f = TurnTimer()
        f.released(text: "fix the bug", at: t0)
        f.released(text: "and add a test", at: t0.addingTimeInterval(1))
        f.delivered(text: "fix the bug and add a test", at: t0.addingTimeInterval(4))
        check(f.open.map(\.deliveryMs) == [4000, 3000])
        ConversationFlowTests.cases += 4
    }

    func timingCountsInterruptionsAndClosesStaleTurns() {
        var t = TurnTimer()
        let t0 = Date()
        t.interrupted()
        t.released(text: "wait stop", at: t0)
        check(t.open.first?.interruptions == 1)
        let stale = t.closed(now: t0.addingTimeInterval(TurnTimer.giveUpAfter + 1))
        check(stale.count == 1 && stale.first?.replyMs == nil && t.open.isEmpty)
        ConversationFlowTests.cases += 2
    }

    func queuedNoticeShowsOnlyWhileWordsWaitForClaude() {
        var t = TurnTimer()
        let t0 = Date()
        check(t.queuedSeconds(now: t0) == nil) // nothing said
        t.released(text: "run the tests now", at: t0)
        check(t.queuedSeconds(now: t0.addingTimeInterval(TurnTimer.queuedAfter - 1)) == nil) // normal wait: no notice
        check(t.queuedSeconds(now: t0.addingTimeInterval(TurnTimer.queuedAfter + 4.5)) == Int(TurnTimer.queuedAfter) + 4)
        t.delivered(text: "run the tests now", at: t0.addingTimeInterval(20))
        check(t.queuedSeconds(now: t0.addingTimeInterval(25)) == nil) // Claude has the words: notice gone
        t.released(text: "and the linter", at: t0.addingTimeInterval(30))
        check(t.queuedSeconds(now: t0.addingTimeInterval(45)) == 15) // the oldest undelivered turn counts
        ConversationFlowTests.cases += 5
    }

    func completionLineIsSpecificToTheWork() {
        let a = CompletionSummary.compose(ask: "fix the login bug", files: ["auth.ts", "login.ts"], tests: "tests passed, all 12", failures: 0, reply: "Fixed it. Two files changed.")
        check(a == "Finished “fix the login bug”: changed auth.ts and login.ts; tests passed, all 12. Claude said: Fixed it.")
        let b = CompletionSummary.compose(ask: "add a dark mode toggle", files: ["Theme.swift"], tests: nil, failures: 0, reply: nil)
        check(b == "Finished “add a dark mode toggle”: changed Theme.swift.")
        check(a != b && a != "Done." && b != "Done.") // never the same stock line
        check(CompletionSummary.compose(ask: nil, files: [], tests: nil, failures: 0, reply: nil) == "Finished, with nothing changed.")
        check(CompletionSummary.compose(ask: "ship it", files: ["a", "b", "c", "d", "e"], tests: nil, failures: 1, reply: nil)
              == "Finished “ship it”, but 1 step failed along the way: changed a, b, c and 2 more.")
        check(CompletionSummary.compose(ask: String(repeating: "word ", count: 30), files: [], tests: nil, failures: 0, reply: "Answer.").count < 140)
        // End to end: a question that only got an answer says what Claude said, and the next task starts clean.
        var m = MilestoneTracker()
        let t0 = Date()
        var out: [Milestone] = []
        func feed(_ e: TranscriptEvent, _ dt: TimeInterval = 0) { if let x = m.feed(e, now: t0.addingTimeInterval(dt)) { out.append(x) } }
        feed(.prompt(text: "why does the pill flicker", viaVoice: true, at: t0))
        feed(.toolUse(id: "r1", name: "Read", summary: "Pill.swift"), 1)
        feed(.assistantText("The pill redraws on every level event. I throttled it to 15 times a second."), 2)
        feed(.turnEnded(at: t0.addingTimeInterval(3)), 3)
        check(out.last?.text == "Finished “why does the pill flicker”. Claude said: The pill redraws on every level event.")
        feed(.prompt(text: "rename the helper", viaVoice: true, at: t0.addingTimeInterval(10)), 10)
        feed(.toolUse(id: "e1", name: "Edit", summary: "Helper.swift"), 11)
        feed(.turnEnded(at: t0.addingTimeInterval(12)), 12)
        check(out.last?.text == "Finished “rename the helper”: changed Helper.swift.") // nothing left over from the first task
        ConversationFlowTests.cases += 9
    }

    func understandsGarbledSpeech() {
        let table: [(String, Intent)] = [
            ("hey no va can you fix the the login bug", .instruction),
            ("At last, implement the dark mode toggle for settings", .instruction),
            ("I want you to improve the voice replies please", .instruction),
            ("we need to refactor the session manager", .instruction),
            ("Seven number, eight number, three number across and delete yes", .smallTalk),
            ("how is it going", .statusQuestion),
        ]
        for (text, expected) in table {
            ConversationFlowTests.cases += 1
            let got = Intent.of(text)
            if got != expected { print("  intent mismatch: \"\(text)\" → \(got.rawValue), expected \(expected.rawValue)") }
            check(got == expected)
        }
        check(Intent.clean("the the login, right, right") == "the login, right")
        check(Intent.workTitle(of: "Can you please fix the login bug?") == "Fix the login bug")
        check(Intent.workTitle(of: "Hey Nova, I want you to improve the voice replies") == "Improve the voice replies")
        check(Intent.workTitle(of: "") == "")
        ConversationFlowTests.cases += 4
    }

    func newWorkRuleOnlyOpensForClearRequests() {
        func d(_ text: String, enabled: Bool = true, busy: Bool = true, running: Bool = false, folder: Bool = true, since: TimeInterval? = nil, hour: Int = 0) -> NewWorkRule.Decision {
            NewWorkRule.decide(text: text, enabled: enabled, focusedIsBusy: busy, managedRunning: running, hasFolder: folder, secondsSinceLast: since, opensThisHour: hour)
        }
        let request = "please fix the login bug in the auth module"
        check(d(request) == .open(title: "Fix the login bug in the auth module", request: "Fix the login bug in the auth module"))
        check(d(request, busy: false) == .skip(.currentSessionFree)) // the current session can take it
        check(d("new task: write the release notes", busy: false) == .open(title: "Write the release notes", request: "Write the release notes")) // you said it is new
        check(d("also check the linter output", busy: true) == .open(title: "Check the linter output", request: "Check the linter output"))
        check(d("run the full audit in a separate session", busy: false) == .open(title: "Run the full audit", request: "Run the full audit"))
        check(d("okay thanks") == .skip(.notARequest))
        check(d("what is the status of the build please") == .skip(.notARequest))
        check(d("Seven number, eight number, three number across and delete yes") == .skip(.notARequest)) // room noise
        check(d("fix it") == .skip(.tooShort))
        check(d("new task: stop") == .skip(.notARequest))
        check(d(request, enabled: false) == .skip(.off))
        check(d(request, running: true) == .skip(.alreadyRunning))
        check(d(request, folder: false) == .skip(.noFolder))
        check(d(request, since: 30) == .skip(.tooSoon))
        check(d(request, since: NewWorkRule.cooldown + 1) != .skip(.tooSoon))
        check(d(request, hour: NewWorkRule.hourlyLimit) == .skip(.hourlyLimit))
        ConversationFlowTests.cases += 16
    }

    func statusAnswersSoundLikeAPerson() {
        let now = Date()
        let tests = Milestone(kind: .testsStarted, text: "Running the tests now.", at: now)
        check(StatusAnswer.compose(isWorking: true, currentStep: "Verify the fix", stepNumber: 3, stepCount: 4, latest: tests, lastReply: nil, now: now)
              == "Running the tests right now. Step 3 of 4: Verify the fix.")
        let closing = "Finished “fix the login test”: changed auth.ts."
        let done = Milestone(kind: .completed, text: closing, at: now)
        check(StatusAnswer.compose(isWorking: false, currentStep: nil, stepNumber: nil, stepCount: 0, latest: done, lastReply: "Fixed the login test. Two files changed.", now: now)
              == closing) // the status answer repeats what was actually done
        check(StatusAnswer.compose(isWorking: false, currentStep: nil, stepNumber: nil, stepCount: 0, latest: nil, lastReply: nil, now: now)
              == "Nothing running right now. Claude is waiting for you.")
        ConversationFlowTests.cases += 3
    }

    func transcriptVoiceDeliveryIsRead() {
        let line = #"{"type":"attachment","timestamp":"2026-10-31T17:20:11.250Z","attachment":{"type":"hook_additional_context","content":["[voice u180] Eh Nova Can you understand me? (Reply out loud with the say tool.)"],"hookName":"PostToolUse:Bash"}}"#
        let events = TranscriptParser.parse(line: line)
        guard case let .voiceDelivered(text, at)? = events.first else { check(false); return }
        check(text == "Eh Nova Can you understand me?" && at != nil)
        // parlar waking an idle session (real shape, 2026-10-31 18:07:23.690Z)
        let wake = #"{"type":"user","timestamp":"2026-10-31T18:07:23.690Z","origin":{"kind":"task-notification"},"message":{"content":"<task-notification>\n<summary>voice</summary>\n</task-notification>\n<system-reminder>\nThe user spoke to you by voice: [voice u203] Can you change the name your name into Nova?\n(heard: \"Uh, can you change the name\")"}}"#
        if case let .voiceDelivered(text, at)? = TranscriptParser.parse(line: wake).first {
            check(text == "Can you change the name your name into Nova?" && at != nil)
        } else { check(false) }
        ConversationFlowTests.cases += 1
        check(TranscriptParser.parse(line: #"{"type":"system","subtype":"stop_hook_summary","timestamp":"2026-10-31T17:20:15Z"}"#).first.map { if case .turnEnded = $0 { return true } else { return false } } == true)
        let queued = #"{"type":"attachment","attachment":{"type":"queued_command","prompt":"verify them","origin":{"kind":"human"}}}"#
        check(TranscriptParser.parse(line: queued).first == .prompt(text: "verify them", viaVoice: false, at: nil))
        let say = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"s","name":"mcp__plugin_parlar_parlar__say","input":{"text":"On it."}}]}}"#
        check(TranscriptParser.parse(line: say).contains(.said(text: "On it.", at: nil)))
        ConversationFlowTests.cases += 4
    }

    @MainActor func catchUpIsSilentThenLive() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-ms-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let history = [
            #"{"type":"user","message":{"content":"old request"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"o1","name":"Read","input":{"file_path":"/a/b.swift"}}]}}"#,
            #"{"type":"system","subtype":"stop_hook_summary"}"#,
        ].joined(separator: "\n") + "\n"
        try? history.write(to: url, atomically: true, encoding: .utf8)
        let monitor = ActivityMonitor(locate: { _ in url })
        monitor.track(session: "00000000-0000-0000-0000-000000000001")
        check(monitor.milestones.isEmpty) // history is not announced
        let handle = try! FileHandle(forWritingTo: url)
        try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((#"{"type":"user","message":{"content":"new request"}}"# + "\n").utf8))
        try? handle.close()
        monitor.poll()
        check(monitor.milestones.last?.kind == .received)
        monitor.stop()
        ConversationFlowTests.cases += 1
    }
}

struct MemoryTests {
    @MainActor func tasksDecodeHideOnHoldAndMatchSessions() {
        let json = #"[{"id":"t-1","title":"Connect Nova","session":"","project":"nova","state":"blocked","blocker":"waiting","evidence":"","approval":"","updated":"x"},{"id":"t-2","title":"Back up sites","session":"7bf950e4","project":"web","state":"on_hold","blocker":"sign in","evidence":"","approval":"","updated":"x"},{"id":"t-3","title":"Stabilize Nova","session":"c3ec25b2","project":"nova","state":"needs_verification","blocker":"","evidence":"","approval":"","updated":"x"}]"#
        let tasks = PersonalMemory.decodeTasks(Data(json.utf8))
        check(tasks.count == 3 && tasks[2].stateLabel == "needs checking")
        check(PersonalMemory.decodeTasks(Data("not json".utf8)).isEmpty)
        let memory = PersonalMemory(script: URL(fileURLWithPath: "/nonexistent/pm.py"))
        check(!memory.isAvailable) // no store: Nova runs nothing
    }
}

/// End to end against a scratch memory store (PM_ROOT), with Nova's client and the real pm.py.
/// Never touches ~/.claude/personal-memory.
struct MemoryEndToEndTests {
    @MainActor func run() async {
        let script = PersonalMemory.defaultScript
        guard FileManager.default.fileExists(atPath: script.path) else { print("  (pm.py not installed: memory end-to-end skipped)"); return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-pm-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let env = ["PM_ROOT": root.path, "PM_EMBED_ENDPOINT": "/nonexistent"] // keyword recall only: no live model server in a test
        func pm(_ args: String...) -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = [script.path] + args
            p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
            let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }

        var memory = PersonalMemory(environment: env)
        // creation and recall
        let id = await memory.remember("Nova test: prefers short warm answers", tag: "preference")
        check(id != nil && memory.notes.map(\.text) == ["Nova test: prefers short warm answers"])
        let found = await memory.search("short warm answers")
        check(found.contains("Nova test: prefers short warm answers"))
        // the block Nova adds to its own Claude and Codex turns: there for a related request, absent for an unrelated one
        let recalled = await memory.recall("do I prefer short warm answers when we talk")
        check(recalled.hasPrefix("Personal memory") && recalled.contains("Nova test: prefers short warm answers"))
        let unrelated = await memory.recall("explain how a transformer attention head works")
        check(unrelated.isEmpty)
        let asked = CompanionModel.spokenPrompt("what time is it", memory: recalled)
        check(asked.hasPrefix("what time is it\n\nPersonal memory") && asked.hasSuffix("without code or lists.)"))
        check(CompanionModel.spokenPrompt("what time is it", memory: " \n") ==
              "what time is it\n\n(Said aloud to Nova. Answer in two or three short spoken sentences, without code or lists.)")
        // correction keeps one active note, new text
        if let note = memory.notes.first { await memory.correct(note.id, to: "Nova test: prefers very short warm answers") }
        check(memory.notes.map(\.text) == ["Nova test: prefers very short warm answers"])
        check(memory.privacy?.notes?.superseded == 1) // the old version is kept, not deleted
        // forgetting takes it out of recall at once; undo brings it back
        if let note = memory.notes.first { await memory.forget(note) }
        check(memory.notes.isEmpty && memory.lastForgotten != nil)
        let afterForget = await memory.search("short warm answers")
        check(afterForget.isEmpty)
        await memory.undoForget()
        check(memory.notes.count == 1)

        // tasks from verified events
        _ = pm("task", "add", "Nova test task", "--session", "abcd1234", "--project", "nova")
        _ = pm("task", "add", "Parked test task", "--hold", "--blocker", "waiting for the user")
        await memory.refresh()
        check(memory.visibleTasks.map(\.title) == ["Nova test task"] && memory.onHoldCount == 1) // on hold stays out of sight
        guard let task = memory.task(forSession: "abcd1234-0000-0000-0000-000000000000") else { check(false); return }
        await memory.markRunning(task)
        check(memory.visibleTasks.first?.state == "running")
        await memory.complete(memory.visibleTasks[0], evidence: "   ") // no proof: Nova does not ask
        check(memory.visibleTasks.first?.state == "running")

        // restart while running: recovery makes it "needs checking", notes survive
        memory.stop()
        memory = PersonalMemory(environment: env)
        memory.start(recover: true)
        for _ in 0..<60 where memory.tasks.isEmpty || memory.notes.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
        memory.stop()
        check(memory.visibleTasks.first?.state == "needs_verification")
        check(memory.notes.map(\.text) == ["Nova test: prefers very short warm answers"])

        // the proof flow through the companion: passing tests offer, only your click completes
        let parlar = ParlarClient()
        let activity = ActivityMonitor(locate: { _ in nil })
        let model = CompanionModel(
            parlar: parlar, conversation: ConversationStore(), activity: activity, sessions: SessionManager(parlar: parlar),
            emotion: EmotionMonitor(path: URL(fileURLWithPath: "/nonexistent")),
            settings: NovaSettings(defaults: scratchDefaults()), permissions: PermissionCenter(),
            git: GitChangesMonitor(), managed: ManagedSession(), engine: EngineMonitor(folder: URL(fileURLWithPath: "/nonexistent")),
            turns: TurnTracer(), memory: memory
        )
        activity.track(session: "abcd1234-0000-0000-0000-000000000000")
        model.taskEvent(Milestone(kind: .testsPassed, text: "Tests passed, all 12.", at: Date()))
        check(model.completionOffer?.task.title == "Nova test task" && model.completionOffer?.evidence.contains("12") == true)
        check(memory.visibleTasks.first?.state == "needs_verification") // offered, not done
        model.taskEvent(Milestone(kind: .testsFailed, text: "Tests failed: 1 of 12.", at: Date()))
        check(model.completionOffer == nil) // a later failure withdraws the offer
        model.taskEvent(Milestone(kind: .testsPassed, text: "Tests passed, all 12.", at: Date()))
        model.acceptCompletion()
        // A done task leaves the open list; the full list shows it done, with its proof.
        for _ in 0..<60 where memory.tasks.contains(where: { $0.title == "Nova test task" }) { try? await Task.sleep(nanoseconds: 100_000_000) }
        let all = PersonalMemory.decodeTasks(Data(pm("task", "list", "--all", "--json").utf8))
        check(all.first(where: { $0.title == "Nova test task" })?.state == "done")
        check(pm("task", "list", "--all", "--json").contains("Tests passed, all 12.")) // the proof is on record
        activity.stop()
        ConversationFlowTests.cases += 0

        // Work Nova opens is tracked: added once the session id is known, then every change goes through pm.py.
        guard let tid = await memory.addTask(title: "Improve the voice replies", project: "Nova", session: "feed1234-0000") else { check(false); return }
        func open() -> MemoryTask? { memory.tasks.first { $0.id == tid } }
        check(memory.task(forSession: "feed1234-0000-0000-0000-000000000000")?.title == "Improve the voice replies")
        await memory.track(tid, state: "running")
        check(open()?.state == "running")
        await memory.track(tid, state: "blocked", blocker: "waiting for your approval of 1 call in Nova")
        check(open()?.state == "blocked" && open()?.blocker.contains("approval") == true)
        await memory.track(tid, state: "running")
        check(open()?.state == "running" && open()?.blocker == "") // running again: the old blocker is gone
        await memory.track(tid, state: "needs_verification", evidence: "Claude session feed1234 finished: Improved it.")
        check(open()?.state == "needs_verification" && open()?.evidence.contains("Improved it.") == true)
        await memory.track(tid, state: "done", evidence: "self-declared") // refused: done needs your click
        check(open()?.state == "needs_verification")
        ConversationFlowTests.cases += 0
    }
}

struct VoiceHealthTests {
    func readsTheDoctorReport() {
        let json = #"{"heard":200,"delivered":197,"dropped_no_focus":[175,176,177],"events":{"idle_unload":30,"underrun":21},"advice":["3 utterance(s) were dropped because no session had voice focus."]}"#
        let h = VoiceHealth.parse(Data(json.utf8))
        check(h?.heard == 200 && h?.delivered == 197 && h?.dropped == [175, 176, 177] && h?.events["idle_unload"] == 30 && h?.advice.count == 1)
        check(VoiceHealth.parse(Data("x".utf8)) == nil)
    }
}

nonisolated(unsafe) var failures: [String] = []
nonisolated(unsafe) var checks = 0
nonisolated(unsafe) var current = ""
/// Settings for the checks, kept in memory: a real suite leaves a plist in ~/Library/Preferences
/// on every run, which the preferences daemon writes back even after the domain is removed.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    private var registered: [String: Any] = [:]

    init() { super.init(suiteName: nil)! }

    override func register(defaults: [String: Any]) { registered.merge(defaults) { _, new in new } }
    override func object(forKey key: String) -> Any? { values[key] ?? registered[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Float, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func bool(forKey key: String) -> Bool { (object(forKey: key) as? NSNumber)?.boolValue ?? false }
    override func double(forKey key: String) -> Double { (object(forKey: key) as? NSNumber)?.doubleValue ?? 0 }
    override func integer(forKey key: String) -> Int { (object(forKey: key) as? NSNumber)?.intValue ?? 0 }
}

func scratchDefaults() -> UserDefaults { MemoryDefaults() }

struct AutoRuleTests {
    func panelFoldsOnlyWhenQuietAndNotHovered() {
        check(PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 100, isHovering: false, isBusy: false))
        check(!PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 30, isHovering: false, isBusy: false)) // not quiet long enough
        check(!PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 500, isHovering: true, isBusy: false)) // pointer on it
        check(!PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 500, isHovering: false, isBusy: true)) // a tool is running
        check(!PanelRules.shouldCollapse(isExpanded: false, secondsIdle: 500, isHovering: false, isBusy: false))
    }

    func failureOpensThePanelButRespectsAManualClose() {
        check(PanelRules.shouldExpand(isExpanded: false, newFailures: 1, secondsSinceUserClosed: nil))
        check(PanelRules.shouldExpand(isExpanded: false, newFailures: 2, secondsSinceUserClosed: 600))
        check(!PanelRules.shouldExpand(isExpanded: false, newFailures: 1, secondsSinceUserClosed: 30)) // just closed by hand
        check(!PanelRules.shouldExpand(isExpanded: true, newFailures: 1, secondsSinceUserClosed: nil))
        check(!PanelRules.shouldExpand(isExpanded: false, newFailures: 0, secondsSinceUserClosed: nil))
    }

    func focusIsRestoredCarefully() {
        // Live, nobody focused: the remembered session comes back.
        check(FocusRules.sessionToFocus(ids: ["a", "b"], focusedID: nil, remembered: "b", isLive: true, secondsSinceAttempt: nil) == "b")
        // A single attached session is safe to pick.
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: nil, isLive: true, secondsSinceAttempt: nil) == "a")
        // Several sessions and no memory: never guess.
        check(FocusRules.sessionToFocus(ids: ["a", "b"], focusedID: nil, remembered: nil, isLive: true, secondsSinceAttempt: nil) == nil)
        // Never steal focus, never act when no conversation is on, and wait between attempts.
        check(FocusRules.sessionToFocus(ids: ["a", "b"], focusedID: "a", remembered: "b", isLive: true, secondsSinceAttempt: nil) == nil)
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: "a", isLive: false, secondsSinceAttempt: nil) == nil)
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: "a", isLive: true, secondsSinceAttempt: 5) == nil)
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: "gone", isLive: true, secondsSinceAttempt: 60) == "a")
        check(FocusRules.sessionToFocus(ids: [], focusedID: nil, remembered: "a", isLive: true, secondsSinceAttempt: nil) == nil)
        // the focused session ended with several still attached (the 123-turn drop on 7 Nov): back to the
        // most recent earlier focus that is still there; with no earlier focus among them, no guess
        check(FocusRules.sessionToFocus(ids: ["x", "b", "c"], focusedID: nil, remembered: "gone", isLive: true, secondsSinceAttempt: nil, history: ["gone", "c", "b"]) == "c")
        check(FocusRules.sessionToFocus(ids: ["x", "y"], focusedID: nil, remembered: "gone", isLive: true, secondsSinceAttempt: nil, history: ["gone", "z"]) == nil)
        check(FocusRules.remember("b", in: ["a", "b", "c"]) == ["b", "a", "c"])
        check(FocusRules.remember("n", in: (0..<10).map(String.init)).count == FocusRules.historyLimit)
    }

    func keepAliveRestartsOnlyAnUnattendedStop() {
        func go(enabled: Bool = true, phase: VoicePhase = .stopped, stopped: TimeInterval? = 3, byUser: Bool = false, session: Bool = true, since: TimeInterval? = nil, count: Int = 0) -> Bool {
            VoiceKeepAlive.shouldRestart(enabled: enabled, phase: phase, stoppedForSeconds: stopped, stoppedByUser: byUser, hasSession: session, secondsSinceRestart: since, restartsInWindow: count)
        }
        check(go()) // it stopped by itself and stayed stopped
        check(!go(enabled: false)) // switched off in Settings
        check(!go(phase: .listening)) // already live
        check(!go(phase: .unavailable)) // parlard is down: nothing to restart
        check(!go(stopped: 0.5)) // give parlard a moment to restart itself
        check(!go(stopped: nil)) // never saw it live
        check(!go(byUser: true)) // you pressed Stop in Nova
        check(!go(session: false)) // nobody to talk to
        check(!go(since: 10)) // cool-down
        check(go(since: VoiceKeepAlive.cooldown + 1))
        check(!go(count: VoiceKeepAlive.giveUpAfter)) // restarts are not sticking: stop fighting
        check(go(count: VoiceKeepAlive.giveUpAfter - 1))
    }

    @MainActor func newSettingsHaveSafeDefaultsAndPersist() {
        let defaults = scratchDefaults()
        let settings = NovaSettings(defaults: defaults)
        check(!settings.miniMode && settings.autoCollapse && settings.autoExpandOnFailure && settings.autoRefocus && settings.keepVoiceOn)
        settings.miniMode = true
        settings.autoRefocus = false
        let again = NovaSettings(defaults: defaults)
        check(again.miniMode && !again.autoRefocus)
    }
}

func check(_ condition: @autoclosure () -> Bool, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !condition() { failures.append("\(current) (\(file):\(line))") }
}


@MainActor func runAll() {
current = "VoiceHealthTests.readsTheDoctorReport"; VoiceHealthTests().readsTheDoctorReport()
current = "MemoryTests.tasksDecodeHideOnHoldAndMatchSessions"; MemoryTests().tasksDecodeHideOnHoldAndMatchSessions()
current = "ConversationFlowTests.intentsOfRealisticTurns"; ConversationFlowTests().intentsOfRealisticTurns()
current = "ConversationFlowTests.milestonesOfARealTask"; ConversationFlowTests().milestonesOfARealTask()
current = "ConversationFlowTests.milestonesOfAFailedTask"; ConversationFlowTests().milestonesOfAFailedTask()
current = "ConversationFlowTests.milestonesNeverRepeatTooOften"; ConversationFlowTests().milestonesNeverRepeatTooOften()
current = "ConversationFlowTests.timingOfANormalTurn"; ConversationFlowTests().timingOfANormalTurn()
current = "ConversationFlowTests.timingWithAHesitationPause"; ConversationFlowTests().timingWithAHesitationPause()
current = "ConversationFlowTests.timingOfTwoQuickTurnsFoldedTogether"; ConversationFlowTests().timingOfTwoQuickTurnsFoldedTogether()
current = "ConversationFlowTests.deliveryIsMatchedByWordsNotByAge"; ConversationFlowTests().deliveryIsMatchedByWordsNotByAge()
current = "ConversationFlowTests.timingCountsInterruptionsAndClosesStaleTurns"; ConversationFlowTests().timingCountsInterruptionsAndClosesStaleTurns()
current = "ConversationFlowTests.queuedNoticeShowsOnlyWhileWordsWaitForClaude"; ConversationFlowTests().queuedNoticeShowsOnlyWhileWordsWaitForClaude()
current = "ConversationFlowTests.completionLineIsSpecificToTheWork"; ConversationFlowTests().completionLineIsSpecificToTheWork()
current = "ConversationFlowTests.understandsGarbledSpeech"; ConversationFlowTests().understandsGarbledSpeech()
current = "ConversationFlowTests.newWorkRuleOnlyOpensForClearRequests"; ConversationFlowTests().newWorkRuleOnlyOpensForClearRequests()
current = "ManagedSessionTests.newSessionsStartCleanAndAreReported"; ManagedSessionTests().newSessionsStartCleanAndAreReported()
current = "ConversationFlowTests.statusAnswersSoundLikeAPerson"; ConversationFlowTests().statusAnswersSoundLikeAPerson()
current = "ConversationFlowTests.transcriptVoiceDeliveryIsRead"; ConversationFlowTests().transcriptVoiceDeliveryIsRead()
current = "ConversationFlowTests.catchUpIsSilentThenLive"; ConversationFlowTests().catchUpIsSilentThenLive()
current = "EngineStatusTests.readsTheEngineStateFile"; EngineStatusTests().readsTheEngineStateFile()
current = "FaceTests.expressionFollowsMoodAndPhase"; FaceTests().expressionFollowsMoodAndPhase()
current = "ApprovalRuleTests.rulesAreNarrowOrRefused"; ApprovalRuleTests().rulesAreNarrowOrRefused()
current = "ApprovalRuleTests.folderConfigIsFoundBeforeLoading"; ApprovalRuleTests().folderConfigIsFoundBeforeLoading()
current = "GitAsyncTests.parsesWorktreeList"; GitAsyncTests().parsesWorktreeList()
current = "ManagedSessionTests.parsesARealHeadlessRunWithRefusals"; ManagedSessionTests().parsesARealHeadlessRunWithRefusals()
current = "ManagedSessionTests.modelSwitchOnlyOnAnExplicitRequest"; ManagedSessionTests().modelSwitchOnlyOnAnExplicitRequest()
current = "ManagedSessionTests.managedSessionAppliesEvents"; ManagedSessionTests().managedSessionAppliesEvents()
current = "DeviceAndHistoryTests.devicesAreDeduplicatedCurrentFirst"; DeviceAndHistoryTests().devicesAreDeduplicatedCurrentFirst()
current = "DeviceAndHistoryTests.historyIsSavedReloadedAndCleared"; DeviceAndHistoryTests().historyIsSavedReloadedAndCleared()
current = "MeterTests.meterFollowsAudioAndDecays"; MeterTests().meterFollowsAudioAndDecays()
current = "SizeTests.sizeStepsStayInRangeAndRound"; SizeTests().sizeStepsStayInRangeAndRound()
current = "GitChangesTests.parsesStatusWithRenamesAndUntracked"; GitChangesTests().parsesStatusWithRenamesAndUntracked()
current = "GitChangesTests.parsesNameStatusWithScores"; GitChangesTests().parsesNameStatusWithScores()
current = "GitChangesTests.diffDropsHeadersAndMarksLines"; GitChangesTests().diffDropsHeadersAndMarksLines()
current = "GitChangesTests.explainsPrivacyBlocksPlainly"; GitChangesTests().explainsPrivacyBlocksPlainly()
current = "GitChangesTests.blanksOnlyTheRepositorysOwnFilters"; GitChangesTests().blanksOnlyTheRepositorysOwnFilters()
current = "ModParityTests.skillsAreTrackedFromTheTranscript"; ModParityTests().skillsAreTrackedFromTheTranscript()
current = "ParlarEventTests.decodesEveryIndicatorEvent"; ParlarEventTests().decodesEveryIndicatorEvent()
current = "ParlarEventTests.toleratesNewOrBrokenLines"; ParlarEventTests().toleratesNewOrBrokenLines()
current = "ParlarEventTests.decodesTheStateReport"; do { try ParlarEventTests().decodesTheStateReport() } catch { failures.append("ParlarEventTests.decodesTheStateReport threw \(error)") }
current = "ConversationTests.partialsAreReplacedThenFinalised"; ConversationTests().partialsAreReplacedThenFinalised()
current = "ConversationTests.emptyFinalClearsThePartial"; ConversationTests().emptyFinalClearsThePartial()
current = "ConversationTests.voiceRunLinesAreFoundByMarker"; ConversationTests().voiceRunLinesAreFoundByMarker()
current = "ConversationTests.keepsAtMostTheLimit"; ConversationTests().keepsAtMostTheLimit()
current = "TranscriptTests.readsToolCallsResultsAndContext"; TranscriptTests().readsToolCallsResultsAndContext()
current = "TranscriptTests.mcpToolsReadByTheirShortName"; TranscriptTests().mcpToolsReadByTheirShortName()
current = "TranscriptTests.planToolsBecomePlanUpdates"; TranscriptTests().planToolsBecomePlanUpdates()
current = "TranscriptTests.planUpdatesMoveTheList"; TranscriptTests().planUpdatesMoveTheList()
current = "TranscriptTests.refusesSessionIdsThatAreNotIds"; TranscriptTests().refusesSessionIdsThatAreNotIds()
current = "TranscriptTests.tailerReadsOnlyNewCompleteLines"; do { try TranscriptTests().tailerReadsOnlyNewCompleteLines() } catch { failures.append("TranscriptTests.tailerReadsOnlyNewCompleteLines threw \(error)") }
current = "TranscriptTests.activityFollowsATranscript"; TranscriptTests().activityFollowsATranscript()
current = "TranscriptTests.activityTakesToolsFromHooks"; TranscriptTests().activityTakesToolsFromHooks()
current = "TranscriptTests.activityFollowsAgainAfterStop"; TranscriptTests().activityFollowsAgainAfterStop()
current = "LocatorTests.mapsTheNodeLauncherToTheNativeBinary"; do { try LocatorTests().mapsTheNodeLauncherToTheNativeBinary() } catch { failures.append("LocatorTests.mapsTheNodeLauncherToTheNativeBinary threw \(error)") }
current = "CompanionTests.promptFollowsTheVoicePhase"; CompanionTests().promptFollowsTheVoicePhase()
current = "CompanionTests.dotMatrixLightsFromTheMiddleRowOut"; CompanionTests().dotMatrixLightsFromTheMiddleRowOut()
current = "CompanionTests.staleMoodFallsBackToNeutral"; CompanionTests().staleMoodFallsBackToNeutral()
current = "AutoRuleTests.panelFoldsOnlyWhenQuietAndNotHovered"; AutoRuleTests().panelFoldsOnlyWhenQuietAndNotHovered()
current = "AutoRuleTests.failureOpensThePanelButRespectsAManualClose"; AutoRuleTests().failureOpensThePanelButRespectsAManualClose()
current = "AutoRuleTests.focusIsRestoredCarefully"; AutoRuleTests().focusIsRestoredCarefully()
current = "DropRecoveryTests.droppedWordsGoBackToTheSessionThatJustHadFocus"; DropRecoveryTests().droppedWordsGoBackToTheSessionThatJustHadFocus()
current = "DropRecoveryTests.neverSentTwice"; DropRecoveryTests().neverSentTwice()
current = "DropRecoveryTests.neverRedirectedToAnUnrelatedSession"; DropRecoveryTests().neverRedirectedToAnUnrelatedSession()
current = "DropRecoveryTests.neverSilentlyDiscarded"; DropRecoveryTests().neverSilentlyDiscarded()
current = "DropRecoveryTests.resendNeedsParlardsOwnDropLine"; DropRecoveryTests().resendNeedsParlardsOwnDropLine()
current = "AutoRuleTests.keepAliveRestartsOnlyAnUnattendedStop"; AutoRuleTests().keepAliveRestartsOnlyAnUnattendedStop()
current = "AutoRuleTests.newSettingsHaveSafeDefaultsAndPersist"; AutoRuleTests().newSettingsHaveSafeDefaultsAndPersist()
current = "BoundaryAndMetricsTests.redactsEverySecretKind"; BoundaryAndMetricsTests().redactsEverySecretKind()
current = "BoundaryAndMetricsTests.leavesOrdinaryTextAlone"; BoundaryAndMetricsTests().leavesOrdinaryTextAlone()
current = "BoundaryAndMetricsTests.managedPromptIsRedactedBeforeSending"; BoundaryAndMetricsTests().managedPromptIsRedactedBeforeSending()
current = "BoundaryAndMetricsTests.savedConversationIsRedacted"; BoundaryAndMetricsTests().savedConversationIsRedacted()
current = "BoundaryAndMetricsTests.linkGuardRefusesMetadataAddresses"; BoundaryAndMetricsTests().linkGuardRefusesMetadataAddresses()
current = "BoundaryAndMetricsTests.resultLineStatsAreParsed"; BoundaryAndMetricsTests().resultLineStatsAreParsed()
current = "BoundaryAndMetricsTests.finishedRunAppendsOneNumbersOnlyLine"; BoundaryAndMetricsTests().finishedRunAppendsOneNumbersOnlyLine()
current = "BoundaryAndMetricsTests.metricsFileStaysBounded"; BoundaryAndMetricsTests().metricsFileStaysBounded()
current = "BoundaryAndMetricsTests.summaryCountsCostAndSpread"; BoundaryAndMetricsTests().summaryCountsCostAndSpread()
}

Task { @MainActor in
    runAll()
    current = "SafetyTests.run"
    SafetyTests().run()
    current = "SafetyTests.runAsync"
    await SafetyTests().runAsync()
    current = "EventLogTests.run"
    EventLogTests().run()
    current = "AgentTests.run"
    AgentTests().run()
    #if NOVA_FAULTS
    current = "FaultTests.run"
    await FaultTests().run()
    #endif
    current = "SafetyAsyncTests.run"
    await SafetyAsyncTests().run()
    current = "MemoryEndToEndTests.run"
    await MemoryEndToEndTests().run()
    current = "ToolTests.run"
    await ToolTests().run()
    current = "RecoveryTests.run"
    await RecoveryTests().run()
    current = "BrainTests.run"
    await BrainTests().run()
    current = "MeetingTests.run"
    await MeetingTests().run()
    current = "AgentTests.runAsync"
    await AgentTests().runAsync()
    current = "GitAsyncTests.sinceOpenedAndWorktreesWithRealGit"
    await GitAsyncTests().sinceOpenedAndWorktreesWithRealGit()
    print("conversation-flow cases: \(ConversationFlowTests.cases)")
    print("\(checks) checks, \(failures.count) failed")
    for f in failures { print("FAILED: \(f)") }
    exit(failures.isEmpty ? 0 : 1)
}
RunLoop.main.run()
