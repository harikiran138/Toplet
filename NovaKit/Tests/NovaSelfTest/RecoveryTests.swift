import Foundation
@testable import NovaClaudeConnector
@testable import NovaCompanionUI
@testable import NovaCore
@testable import NovaVoice

/// Checks for things that used to get stuck: an approval dropped while Claude was exiting, parlar missing or
/// moved, a refused spoken turn left open, timers that outlived a stop, and a status line that never cleared.
/// Every process here is a small shell script in a temporary folder, never the real `claude` or `parlar`.
struct RecoveryTests {
    @MainActor func run() async {
        current = "RecoveryTests.approvalGivenWhileClaudeExitsIsCarriedOut"; await approvalGivenWhileClaudeExitsIsCarriedOut()
        current = "RecoveryTests.parlarMissingOrMovedIsFoundAgain"; await parlarMissingOrMovedIsFoundAgain()
        current = "RecoveryTests.refusedVoiceApprovalClosesTheVoiceRun"; await refusedVoiceApprovalClosesTheVoiceRun()
        current = "RecoveryTests.stopEndsTheModelsTimers"; stopEndsTheModelsTimers()
        current = "RecoveryTests.sentStatusClearsItself"; await sentStatusClearsItself()
    }

    static func scratch(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func script(_ text: String, at url: URL, mode: Int = 0o700) {
        try? text.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    /// Waits (at most `seconds`) until the condition holds, and counts as one check whether it did.
    @MainActor static func expect(_ seconds: Double = 5, file: String = #fileID, line: Int = #line, _ done: () -> Bool) async {
        for _ in 0..<Int(seconds * 20) where !done() { try? await Task.sleep(nanoseconds: 50_000_000) }
        check(done(), file: file, line: line)
    }

    /// A fake `claude`: the first turn is refused one shell command and takes a second to exit; a turn started
    /// with `--allowedTools` finishes at once. Each call's arguments go to calls.txt, one line per call.
    static func refusingClaude(in tmp: URL, exitDelay: String = "sleep 1") -> URL {
        let fake = tmp.appendingPathComponent("claude")
        script("""
        #!/bin/sh
        echo "$*" | tr '\\n' ' ' >> "\(tmp.path)/calls.txt"
        echo >> "\(tmp.path)/calls.txt"
        echo '{"type":"system","subtype":"init","cwd":"x","session_id":"fake-2","tools":[]}'
        case "$*" in
        *--allowedTools*)
            echo '{"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"Done."}]}}'
            echo '{"type":"result","subtype":"success","is_error":false,"total_cost_usd":0,"session_id":"fake-2","permission_denials":[]}'
            ;;
        *)
            echo '{"type":"result","subtype":"success","is_error":false,"total_cost_usd":0,"session_id":"fake-2","permission_denials":[{"tool_name":"Bash","tool_use_id":"t1","tool_input":{"command":"ls"}}]}'
            \(exitDelay)
            ;;
        esac
        """, at: fake)
        return fake
    }

    static func calls(in tmp: URL) -> [String] {
        ((try? String(contentsOf: tmp.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    /// The requests are shown when the `result` line is read, before the process exits. Allow pressed in that
    /// moment used to be accepted and then dropped; now the approved turn starts as soon as the process is gone.
    @MainActor func approvalGivenWhileClaudeExitsIsCarriedOut() async {
        let tmp = Self.scratch("approve")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let managed = ManagedSession()
        managed.metrics = nil
        managed.claudeBinary = Self.refusingClaude(in: tmp)
        managed.use(folder: tmp)
        var ends: [ManagedSession.RunEnd] = []
        managed.onRunEnded = { ends.append($0) }
        managed.send("list the files")
        await Self.expect { !managed.pending.isEmpty }
        check(managed.isRunning) // the result line is in, the process is not out yet
        let shown = managed.pending
        check(shown.first?.rule != nil)
        check(managed.approvePending(shown: shown))
        check(managed.pending.isEmpty && managed.approvedWhileExiting != nil)
        await Self.expect { Self.calls(in: tmp).count == 2 && !managed.isRunning }
        let calls = Self.calls(in: tmp)
        check(calls.count == 2 && calls.last?.contains("--allowedTools") == true && calls.last?.contains("--resume fake-2") == true)
        check(managed.approvedWhileExiting == nil)
        check(ends.count == 1 && ends.last?.status == 0 && ends.last?.denials.isEmpty == true) // one turn, one end
        check(managed.lines.contains { $0.kind == .claude && $0.text == "Done." })
        // Stop cancels an approval that was still waiting for the exit: nothing starts afterwards.
        managed.send("list them again")
        await Self.expect { !managed.pending.isEmpty }
        check(managed.approvePending(shown: managed.pending))
        managed.stop()
        check(managed.approvedWhileExiting == nil && !managed.isRunning)
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        check(Self.calls(in: tmp).count == 3 && !managed.isRunning)
    }

    /// parlar missing at start, then a binary that will not launch, then a working one: Nova keeps looking with a
    /// growing wait, and `relocate()` (a changed path setting) picks up the new place at once.
    @MainActor func parlarMissingOrMovedIsFoundAgain() async {
        let tmp = Self.scratch("parlar")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let client = ParlarClient()
        client.ctlOverride = { args, _ in
            args.first == "state" ? (true, #"{"phase":"ready","active":true,"mic_muted":true,"voice_off":false,"sessions":[]}"#) : (true, "")
        }
        var found: URL?
        client.locate = { _ in found }
        client.relocate() // before start(): nothing
        check(!client.isRetryScheduled && client.binary == nil)
        client.start()
        check(client.binary == nil && client.phase == .unavailable && client.notice?.contains("not found") == true)
        check(client.isRetryScheduled && client.backoff.delay == 2) // looking again in 1 s, then 2 s
        // A file that is there but cannot be launched (moved, half-installed): each failed launch waits longer.
        let broken = tmp.appendingPathComponent("broken")
        Self.script("not a program", at: broken, mode: 0o600)
        found = broken
        client.relocate()
        check(client.binary == broken && !client.isWatching && client.isRetryScheduled && client.backoff.delay == 2)
        await Self.expect(3) { client.backoff.delay == 4 } // the retry failed too: the wait grew, it did not reset
        // The path is corrected: the watch starts without toggling Nova.
        let working = tmp.appendingPathComponent("parlar")
        Self.script("#!/bin/sh\necho '{\"ui\":\"phase\",\"phase\":\"ready\",\"mic_muted\":true,\"voice_off\":false}'\nexec sleep 20\n", at: working)
        found = working
        client.relocate()
        check(client.binary == working && client.isWatching && !client.isRetryScheduled)
        await Self.expect(3) { client.phase == .ready }
        client.relocate() // same place: the running watch is left alone
        check(client.isWatching)
        client.stop()
        check(!client.isWatching && !client.isRetryScheduled)
        client.relocate() // after stop(): nothing
        check(!client.isWatching && !client.isRetryScheduled)
    }

    /// Don't Allow on a spoken turn's request: no run follows, so the turn is closed with a notice and the next
    /// reply typed in the Run tab is not spoken as if it answered your voice.
    @MainActor func refusedVoiceApprovalClosesTheVoiceRun() async {
        let tmp = Self.scratch("deny")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var spoken: [[String]] = []
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { args, _ in if args.first == "speak" { spoken.append(args) }; return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        model.managed.metrics = nil
        model.ownSessionFolder = tmp.appendingPathComponent("Workspace")
        model.managed.claudeBinary = Self.refusingClaude(in: tmp, exitDelay: "")
        await model.answerWithBrain("what files are here")
        check(model.hasOpenVoiceRun)
        await Self.expect { !model.managed.isRunning && !model.managed.pending.isEmpty }
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(model.hasOpenVoiceRun) // waiting for your answer
        model.managed.denyPending(shown: model.managed.pending)
        await Self.expect(2) { !model.hasOpenVoiceRun }
        check(model.toast?.contains("wasn't allowed") == true && spoken.isEmpty)
        // Allow instead: the turn stays open until the resumed run ends, then its reply is spoken once.
        await model.answerWithBrain("what files are here")
        await Self.expect { !model.managed.isRunning && !model.managed.pending.isEmpty }
        check(model.managed.approvePending(shown: model.managed.pending))
        await Self.expect { !model.hasOpenVoiceRun && !spoken.isEmpty }
        check(spoken == [["speak", "Done."]])
        // Idle now, on a project: the next spoken question goes back to Nova's own folder instead of being refused.
        let project = tmp.appendingPathComponent("project")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        model.managed.use(folder: project)
        await model.answerWithBrain("what files are here")
        check(model.managed.folder == model.ownSessionFolder && model.hasOpenVoiceRun)
        model.managed.stop()
        // The project session was set aside, not lost: choosing its folder again brings its lines back.
        check(!model.managed.lines.contains { $0.text.contains("New session in project") })
        model.managed.use(folder: project)
        check(model.managed.lines.first?.text.contains("New session in project") == true)
        check(model.managed.lines.last?.text.contains("Back in project") == true)
        // Brand-new work in that folder never continues a set-aside session.
        model.managed.use(folder: model.ownSessionFolder, parkingCurrent: true)
        model.managed.prepareNew(in: project)
        check(!model.managed.lines.contains { $0.text.contains("Back in project") })
    }

    @MainActor func stopEndsTheModelsTimers() {
        let model = SafetyTests.makeModel(readOnly: false, parlar: ParlarClient(pathOverride: { "/nonexistent" }))
        check(model.hasTimers) // the 10 s tick
        model.startMeter()
        model.stop()
        check(!model.hasTimers)
        model.start()
        check(model.hasTimers)
        model.start() // twice is one timer
        model.stop()
        check(!model.hasTimers)
    }

    @MainActor func sentStatusClearsItself() async {
        let parlar = ParlarClient(pathOverride: { "/nonexistent" })
        parlar.ctlOverride = { _, _ in (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        model.statusLifetime = 0.3
        model.send("hello")
        await Self.expect(2) { model.status != nil }
        check(model.status?.hasPrefix("Sent to") == true)
        await Self.expect(2) { model.status == nil }
        model.show(status: "Sent to x.")
        model.stop()
        check(model.status == nil)
        model.stop()
    }
}
