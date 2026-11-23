import Foundation
@testable import NovaClaudeConnector
@testable import NovaConversation
@testable import NovaCore
@testable import NovaTools

/// Phase 2 (after OpenJarvis): secrets are redacted before text leaves the Mac or is saved, links to
/// local addresses are refused, and every managed run leaves one numbers-only metrics line.
/// Secrets here are built from pieces so no scanner mistakes this file for a leak.
struct BoundaryAndMetricsTests {
    static let anthropicKey = "sk-ant-" + "api03-" + String(repeating: "a1B2c3D4", count: 6)
    static let openAIKey = "sk-" + "proj-" + String(repeating: "Zx9Yw8", count: 6)
    static let githubToken = "ghp" + "_" + String(repeating: "A1b2C3", count: 6)
    static let githubPAT = "github" + "_pat_" + String(repeating: "11ABCDEFG0", count: 4)
    static let awsKey = "AKIA" + "IOSFODNN7EXAMPLE"
    static let slackToken = "xox" + "b-" + "123456789012-1234567890123-" + String(repeating: "aB3", count: 8)
    static let googleKey = "AIza" + "Sy" + String(String(repeating: "A1b2C3d4E5f6G", count: 3).prefix(33))
    static let jwt = "eyJ" + "hbGciOiJIUzI1NiJ9" + "." + "eyJzdWIiOiIxMjM0NTY3ODkwIn0" + "." + "dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"

    func redactsEverySecretKind() {
        func gone(_ secret: String, in text: String, as kind: String, file: String = #fileID, line: Int = #line) {
            let r = SecretRedactor.redact(text)
            check(!r.text.contains(secret), file: file, line: line)
            check(r.text.contains("[redacted: \(kind)]"), file: file, line: line)
            check(r.count >= 1, file: file, line: line)
        }
        gone(Self.anthropicKey, in: "use \(Self.anthropicKey) for the call", as: "api key")
        gone(Self.openAIKey, in: "OPENAI key \(Self.openAIKey).", as: "api key")
        gone(Self.githubToken, in: "git clone with \(Self.githubToken)", as: "github token")
        gone(Self.githubPAT, in: "token \(Self.githubPAT) expires soon", as: "github token")
        gone(Self.awsKey, in: "aws id \(Self.awsKey) in us-east-1", as: "aws key")
        gone(Self.slackToken, in: "slack \(Self.slackToken)", as: "slack token")
        check(Self.googleKey.count == 39)
        gone(Self.googleKey, in: "maps key=\(Self.googleKey)&x=1", as: "google api key")
        gone(Self.jwt, in: "cookie \(Self.jwt) here", as: "jwt")
        let pem = "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAu1SU1LfVLPHCozMxH2Mo\n4lgOEePzNm0tRgeLezV6ffAt0gunVTLw7onLRnrq0\n-----END RSA PRIVATE KEY-----"
        let pemOut = SecretRedactor.redact("key:\n\(pem)\nthanks")
        check(pemOut.text == "key:\n[redacted: private key]\nthanks" && pemOut.count == 1)
        check(SecretRedactor.redact("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\n-----END OPENSSH PRIVATE KEY-----").text == "[redacted: private key]")

        // assignments keep the key name and drop only the value
        check(SecretRedactor.clean("password=hunter2 and more") == "password=[redacted: secret] and more")
        check(SecretRedactor.clean("DB passwd: s3cr3t!") == "DB passwd: [redacted: secret]")
        check(SecretRedactor.clean("client_secret=abc123&grant=x") == "client_secret=[redacted: secret]&grant=x")
        check(SecretRedactor.clean("GITHUB_TOKEN=abcdef123") == "GITHUB_TOKEN=[redacted: secret]")
        check(SecretRedactor.clean(#"{"api_key": "abc-123", "name": "nova"}"#) == #"{"api_key": "[redacted: secret]", "name": "nova"}"#)
        check(SecretRedactor.clean("curl https://x.io/a?token=abc123&page=2") == "curl https://x.io/a?token=[redacted: secret]&page=2")
        check(SecretRedactor.clean("connect to postgres://admin:pa55word@db.example.com/app") == "connect to postgres://admin:[redacted: password]@db.example.com/app")

        // bearer tokens keep the header
        let bearer = SecretRedactor.clean(#"curl -H "Authorization: Bearer abc.def-ghi_123456" https://api.x.io"#)
        check(bearer == #"curl -H "Authorization: Bearer [redacted: bearer token]" https://api.x.io"#)
        check(SecretRedactor.clean("authorization: bearer \(Self.jwt)").contains("[redacted:"))

        // card numbers only when Luhn-valid
        check(SecretRedactor.clean("card 4111 1111 1111 1111 exp 12/29") == "card [redacted: card number] exp 12/29")
        check(SecretRedactor.clean("card 4111-1111-1111-1111.") == "card [redacted: card number].")
        check(SecretRedactor.clean("amex 378282246310005") == "amex [redacted: card number]")
        check(SecretRedactor.luhn("4111111111111111") && !SecretRedactor.luhn("4111111111111112") && !SecretRedactor.luhn("41a1"))

        // several at once are all counted
        let many = SecretRedactor.redact("\(Self.awsKey) and \(Self.githubToken) and password=x1")
        check(many.count == 3 && !many.text.contains(Self.awsKey) && !many.text.contains(Self.githubToken))
        // redacting twice changes nothing more
        check(SecretRedactor.redact(many.text).count == 0)
    }

    func leavesOrdinaryTextAlone() {
        let untouched = [
            "Please fix the login page and run the tests.",
            "The password is in the vault; ask for the token later.",
            "commit a94a8fe5ccb19ba61c4c0873d391e987982fbbd3 broke the build",
            "id 123e4567-e89b-12d3-a456-426614174000 and 12345678-1234-1234-1234-123456789012",
            "/Users/me/projects/sk-learn/token_utils.py and ~/.ssh/id_ed25519.pub",
            "max_tokens: 1024, password_hash is bcrypt",
            "sk-some-long-hyphenated-slug-name-here is a branch",
            "card 4111 1111 1111 1112 fails Luhn",
            "timestamp 1731590400000 and phone 9876543210",
            "pwd: /Users/me", "secret santa list", "https://example.com/path?page=2",
            "Bearer of bad news", "AKIA is a prefix", "eyJ alone",
            "",
        ]
        for text in untouched {
            let r = SecretRedactor.redact(text)
            check(r.text == text && r.count == 0)
        }
    }

    /// The prompt Nova hands `claude -p` is redacted; the approval rules are not (they must stay exact).
    func managedPromptIsRedactedBeforeSending() {
        let built = ManagedSession.arguments(prompt: "deploy with \(Self.anthropicKey) please", trustFolder: false, model: "haiku",
                                             sessionID: "s1", allowed: ["Bash(echo hi)"])
        check(built.args[0] == "-p" && built.args[1] == "deploy with [redacted: api key] please" && built.redactions == 1)
        check(!built.args.joined(separator: " ").contains(Self.anthropicKey))
        check(built.args.suffix(2) == ["--allowedTools", "Bash(echo hi)"])
        check(built.args.contains("--strict-mcp-config") && built.args.contains("--resume"))
        let plain = ManagedSession.arguments(prompt: "fix the tests", trustFolder: true, model: "", sessionID: nil, allowed: [])
        check(plain.args[1] == "fix the tests" && plain.redactions == 0 && !plain.args.contains("--model"))
        // the size check goes with every turn, new or resumed, and never displaces the approval rules
        for args in [built.args, plain.args] {
            guard let i = args.firstIndex(of: "--append-system-prompt") else { check(false); continue }
            check(args[i + 1] == ManagedSession.workloadHint)
        }
        check(ManagedSession.workloadHint.contains("Make all edits yourself") && ManagedSession.workloadHint.split(separator: " ").count < 70)
        // a helper agent shows up in the session list with what it was asked to do
        let helper = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"description":"Read and report note batch 1","prompt":"x"}}]}}"#
        check(StreamParser.parse(line: helper).contains { if case .tool(_, let detail) = $0 { return detail == "Read and report note batch 1" } else { return false } })
        // a helper's own words and failed attempts are not Claude's answer
        let said = #"{"type":"assistant","parent_tool_use_id":"t1","message":{"content":[{"type":"text","text":"helper talking"},{"type":"tool_use","name":"Read","input":{"file_path":"/tmp/a.txt"}}]}}"#
        let saidEvents = StreamParser.parse(line: said)
        check(saidEvents.count == 1)
        check(saidEvents.contains { if case .tool(_, let detail) = $0 { return detail == "/tmp/a.txt" } else { return false } })
        let failed = #"{"type":"user","parent_tool_use_id":"t1","message":{"content":[{"type":"tool_result","is_error":true,"content":"no such file"}]}}"#
        check(StreamParser.parse(line: failed).isEmpty)
        check(StreamParser.parse(line: failed.replacingOccurrences(of: #""parent_tool_use_id":"t1","#, with: "")).count == 1)
        // A real run (recorded 2026-11-17): 30 notes, three helpers, the parent merged all 30.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/headless-helpers.jsonl")
        let events = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").flatMap { StreamParser.parse(line: String($0)) }
        let tools = events.compactMap { event -> String? in if case .tool(let name, _) = event { return name } else { return nil } }
        check(tools.filter { $0 == "Agent" }.count == 3 && tools.filter { $0 == "Read" }.count == 30)
        let texts = events.compactMap { event -> String? in if case .text(let text) = event { return text } else { return nil } }
        check(texts.count == 1 && texts[0].contains("note30"))
        guard case let .finished(_, denials)? = events.last(where: { if case .finished = $0 { return true } else { return false } }) else { check(false); return }
        check(denials.map(\.tool) == ["Bash"])
    }

    @MainActor func savedConversationIsRedacted() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-conv-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("conversation.json")
        let store = ConversationStore(storeURL: url)
        store.apply(.caption(Caption(who: "user", text: "my key is \(Self.awsKey) ok", session: "s", partial: false, call: nil)))
        store.flush()
        let saved = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        check(!saved.isEmpty && !saved.contains(Self.awsKey) && saved.contains("[redacted: aws key]"))
        check(store.lines.last?.text.contains(Self.awsKey) == true) // on screen, as heard
        let reloaded = ConversationStore(storeURL: url)
        check(reloaded.lines.count == 1 && reloaded.lines[0].speaker == .user && reloaded.lines[0].session == "s")
    }

    /// HostCheck already blocks every range OpenJarvis's SSRF guard does; these pin the cloud metadata addresses.
    func linkGuardRefusesMetadataAddresses() {
        check(HostCheck.isLocal([169, 254, 169, 254])) // AWS, GCP, Azure metadata
        check(HostCheck.isLocal([100, 100, 100, 200])) // Alibaba metadata (CGNAT)
        check(HostCheck.isLocal([0xFD, 0x00, 0x0E, 0xC2] + [UInt8](repeating: 0, count: 10) + [0x02, 0x54])) // fd00:ec2::254
        check(OpenLink.webURL("http://169.254.169.254/latest/meta-data") == nil)
        check(OpenLink.webURL("ftp://example.com") == nil && OpenLink.webURL("https://a:b@example.com") == nil)
    }

    func resultLineStatsAreParsed() {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/headless-denied.jsonl")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let events = text.split(separator: "\n").flatMap { StreamParser.parse(line: String($0)) }
        let stats = events.compactMap { if case let .stats(s) = $0 { return s } else { return nil } }
        check(stats.count == 1)
        guard let s = stats.first else { return }
        check(s.durationMs == 10099 && s.apiDurationMs == 7711 && s.numTurns == 3 && s.isError == false)
        check(s.inputTokens == 6 && s.outputTokens == 975 && s.cacheReadTokens == 91891 && s.cacheCreationTokens == 18518)
        // stats come just before finished, so a run's tally has them when it ends
        let kinds = events.suffix(2).map { if case .stats = $0 { return "stats" } else if case .finished = $0 { return "finished" } else { return "?" } }
        check(kinds == ["stats", "finished"])
    }

    @MainActor func finishedRunAppendsOneNumbersOnlyLine() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-metrics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("metrics.jsonl")
        let m = ManagedSession()
        m.metrics = RunMetrics(storeURL: url)
        let t0 = Date(timeIntervalSince1970: 1_794_000_000)
        m.tally = ManagedSession.RunTally(startedAt: t0)
        m.apply(.started(sessionID: "secret-session", model: "claude-haiku-5-5"))
        m.apply(.text("here is the reply with words"))
        m.apply(.tool(name: "Bash", detail: "ls"))
        m.apply(.tool(name: "Read", detail: "/x/a.txt"))
        m.apply(.stats(ResultStats(durationMs: 2400, apiDurationMs: 1800, numTurns: 2, isError: false, inputTokens: 10, outputTokens: 20, cacheReadTokens: 30, cacheCreationTokens: 40)))
        m.apply(.finished(cost: 0.0123, denials: [ManagedSession.Denial(id: "d", tool: "Write", detail: "/x/b.txt", rule: nil)]))
        m.finished(status: 0, at: t0.addingTimeInterval(2.5))
        let records = RunMetrics.load(url)
        check(records.count == 1)
        if let r = records.first {
            check(r.model == "claude-haiku-5-5" && r.durationMs == 2500 && r.apiDurationMs == 1800 && r.costUSD == 0.0123)
            check(r.toolCalls == 2 && r.permissionDenials == 1 && !r.isError && r.numTurns == 2)
            check(r.inputTokens == 10 && r.outputTokens == 20 && r.cacheReadTokens == 30 && r.cacheCreationTokens == 40)
        }
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        check(raw.contains("\"duration_ms\":2500") && raw.contains("\"cost_usd\"") && raw.contains("\"is_error\":false"))
        check(!raw.contains("reply") && !raw.contains("secret-session") && !raw.contains("/x/") && !raw.contains("Bash"))
        let perms = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber
        check(perms?.intValue == 0o600)
        // no run in progress: nothing more is written; a failed exit with no result counts as an error
        m.finished(status: 0)
        check(RunMetrics.load(url).count == 1)
        m.tally = ManagedSession.RunTally(startedAt: t0)
        m.finished(status: 1, at: t0.addingTimeInterval(1))
        check(RunMetrics.load(url).last?.isError == true && RunMetrics.load(url).count == 2)
        // a stopped run is not recorded
        m.tally = ManagedSession.RunTally(startedAt: t0)
        m.stop()
        check(m.tally == nil && RunMetrics.load(url).count == 2)
    }

    func metricsFileStaysBounded() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-bound-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RunMetrics(storeURL: dir.appendingPathComponent("metrics.jsonl"))
        for i in 0..<12 {
            store.append(RunRecord(at: Date(timeIntervalSince1970: Double(i)), model: "m", durationMs: i, costUSD: 0, toolCalls: 0, permissionDenials: 0, isError: false), keep: 10)
        }
        let kept = RunMetrics.load(store.storeURL)
        check(kept.count == 10 && kept.first?.durationMs == 2 && kept.last?.durationMs == 11)
        check(RunMetrics.keep == 2000)
        check(RunMetrics.defaultStoreURL.path.hasSuffix("Application Support/Nova/metrics.jsonl"))
        try? "not json\n".write(to: store.storeURL, atomically: true, encoding: .utf8)
        check(RunMetrics.load(store.storeURL).isEmpty)
    }

    func summaryCountsCostAndSpread() {
        let utc = TimeZone(identifier: "UTC")!
        let day1 = Date(timeIntervalSince1970: 1_794_000_000) // 2026-11-07 UTC
        let day2 = day1.addingTimeInterval(86_400)
        var records: [RunRecord] = []
        for i in 1...10 {
            records.append(RunRecord(at: i <= 6 ? day1 : day2, model: "m", durationMs: i * 100, apiDurationMs: i * 50, costUSD: 0.01,
                                     toolCalls: 1, permissionDenials: i == 10 ? 2 : 0, isError: i % 5 == 0))
        }
        let s = RunMetricsSummary.of(records, timeZone: utc)
        check(s.runs == 10 && s.errors == 2 && abs(s.errorRate - 0.2) < 1e-9)
        check(s.medianMs == 600 && s.p90Ms == 1000 && s.medianApiMs == 300)
        check(abs(s.totalCostUSD - 0.10) < 1e-9 && s.toolCalls == 10 && s.permissionDenials == 2)
        check(s.perDay.count == 2 && s.perDay[0].runs == 6 && s.perDay[1].runs == 4 && s.perDay[0].day < s.perDay[1].day)
        check(abs(s.perDay[0].costUSD - 0.06) < 1e-9)
        let empty = RunMetricsSummary.of([])
        check(empty.runs == 0 && empty.medianMs == nil && empty.errorRate == 0 && empty.perDay.isEmpty)
    }
}
