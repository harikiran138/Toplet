import Foundation
import NovaClaudeConnector
import NovaCore

/// A moment worth telling you about while Claude works: never every tool call, only the steps a
/// person would mention ("on it", "looking through the files", "tests passed", "that failed").
public struct Milestone: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case received, delivered, started, inspecting, editing, testsStarted, testsPassed, testsFailed, error, completed, failed
    }
    public let id = UUID()
    public let kind: Kind
    /// Said the way a colleague would say it.
    public let text: String
    public let at: Date

    public static func == (a: Milestone, b: Milestone) -> Bool { a.kind == b.kind && a.text == b.text && a.at == b.at }
}

/// Turns transcript events into milestones. Pure and value-typed, so it is tested on recorded
/// event sequences. It claims work started only when Claude's first real tool call appears.
public struct MilestoneTracker: Sendable {
    public private(set) var isWorking = false
    private var hasStarted = false
    private var failures = 0
    private var toolNames: [String: String] = [:]
    private var testCalls: Set<String> = []
    private var lastKind: Milestone.Kind?
    private var lastAt: [Milestone.Kind: Date] = [:]
    private var inspectedThisBurst = 0
    // What this burst of work was about and what came of it, for the closing line.
    private var ask: String?
    private var editedFiles: [String] = []
    private var testSummary: String?
    private var lastReply: String?

    /// Tools that are bookkeeping, not work: never narrated.
    static let quietTools: Set<String> = ["say", "update_plan", "wrap_up", "TodoWrite", "ToolSearch", "mark_chapter", "Skill"]
    static let inspectTools: Set<String> = ["Read", "Grep", "Glob", "LS", "WebFetch", "WebSearch", "Explore"]
    static let editTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]
    /// The same kind of milestone is not repeated within this many seconds.
    static let quietFor: TimeInterval = 6

    public init() {}

    public mutating func feed(_ event: TranscriptEvent, now: Date = Date()) -> Milestone? {
        switch event {
        case let .prompt(text, _, at):
            isWorking = true
            hasStarted = false
            failures = 0
            startBurst(ask: text)
            return make(.received, "Heard you: “\(Self.short(text))”", at ?? now, force: true)
        case let .voiceDelivered(text, at):
            // parlar hands spoken words over at a tool boundary; this is when Claude really has them.
            if !isWorking { isWorking = true; hasStarted = false; failures = 0; startBurst(ask: text) }
            else if ask == nil { ask = text }
            return make(.delivered, "Claude has your words now: “\(Self.short(text))”", at ?? now, force: true)
        case let .toolUse(id, name, summary):
            toolNames[id] = name
            guard !Self.quietTools.contains(name) else { return nil }
            if Self.editTools.contains(name), !summary.isEmpty, !editedFiles.contains(summary) { editedFiles.append(summary) }
            if Self.isTestCommand(name: name, summary: summary) {
                testCalls.insert(id)
                hasStarted = true
                return make(.testsStarted, "Running the tests now.", now, force: true)
            }
            if isWorking && !hasStarted {
                hasStarted = true
                return make(.started, "On it. Starting with \(Self.describe(name: name, summary: summary)).", now, force: true)
            }
            if Self.inspectTools.contains(name) {
                inspectedThisBurst += 1
                guard lastKind != .inspecting else { return nil }
                return make(.inspecting, "Looking through \(Self.describe(name: name, summary: summary)).", now)
            }
            inspectedThisBurst = 0
            if Self.editTools.contains(name) {
                return make(.editing, "Changing \(summary).", now)
            }
            return nil
        case let .toolOutput(id, text):
            guard testCalls.contains(id) else { return nil }
            testCalls.remove(id)
            let result = Self.testResult(text)
            if result.failed > 0 {
                failures += 1
                testSummary = "tests failed: \(result.failed) of \(result.failed + result.passed)"
                return make(.testsFailed, "Tests failed: \(result.failed) of \(result.failed + result.passed).", now, force: true)
            }
            if result.passed > 0 { testSummary = "tests passed, all \(result.passed)" }
            if result.passed > 0 { return make(.testsPassed, "Tests passed, all \(result.passed).", now, force: true) }
            return nil
        case let .toolResult(id, isError):
            guard isError, let name = toolNames[id], !Self.quietTools.contains(name) else { return nil }
            failures += 1
            if testCalls.remove(id) != nil { testSummary = "the tests didn't pass"; return make(.testsFailed, "The tests didn't pass.", now, force: true) }
            return make(.error, "Hit a snag with \(name). Claude is working around it.", now)
        case let .turnEnded(at):
            guard isWorking else { return nil }
            isWorking = false
            hasStarted = false
            let message = CompletionSummary.compose(ask: ask, files: editedFiles, tests: testSummary, failures: failures, reply: lastReply)
            startBurst(ask: nil)
            return make(failures == 0 ? .completed : .failed, message, at ?? now, force: true)
        case let .assistantText(text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastReply = text }
            return nil
        default:
            return nil
        }
    }

    private mutating func startBurst(ask: String?) {
        self.ask = ask
        editedFiles = []
        testSummary = nil
        lastReply = nil
    }

    private mutating func make(_ kind: Milestone.Kind, _ text: String, _ at: Date, force: Bool = false) -> Milestone? {
        if !force, let last = lastAt[kind], at.timeIntervalSince(last) < Self.quietFor { return nil }
        lastAt[kind] = at
        lastKind = kind
        return Milestone(kind: kind, text: text, at: at)
    }

    // MARK: Reading tool calls

    static func isTestCommand(name: String, summary: String) -> Bool {
        guard name == "Bash" else { return false }
        let s = summary.lowercased()
        let patterns = ["\\btests?\\b", "pytest", "jest", "vitest", "swift test", "novaselftest", "go test", "cargo test", "rspec", "mocha", "unittest", "make (verify|check)", "playwright"]
        return patterns.contains { s.range(of: $0, options: .regularExpression) != nil }
    }

    /// Passed and failed counts from common test runners' summaries.
    static func testResult(_ text: String) -> (passed: Int, failed: Int) {
        let t = text.lowercased()
        func number(_ pattern: String) -> Int {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.matches(in: t, range: NSRange(t.startIndex..., in: t)).last,
                  let r = Range(m.range(at: 1), in: t) else { return 0 }
            return Int(t[r]) ?? 0
        }
        var failed = number("(\\d+) failed")
        var passed = number("(\\d+) passed")
        if passed == 0 { passed = number("(\\d+) checks") }
        if passed == 0 { passed = number("executed (\\d+) tests?") }
        if failed == 0, t.range(of: "\\bfail(ed|ure|ures)?\\b", options: .regularExpression) != nil, passed == 0 { failed = 1 }
        if failed > 0, passed >= failed, t.contains("checks") { passed -= failed } // "60 checks, 2 failed"
        return (passed, failed)
    }

    static func describe(name: String, summary: String) -> String {
        if inspectTools.contains(name) { return summary.isEmpty || summary == name ? "the code" : summary }
        if editTools.contains(name) { return "changes to \(summary)" }
        if name == "Bash" { return summary.prefix(1).lowercased() + summary.dropFirst() }
        return summary.isEmpty ? name : summary
    }

    static func short(_ text: String, limit: Int = 70) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        return one.count > limit ? String(one.prefix(limit - 2)) + "…" : one
    }
}

/// The closing line for a finished piece of work: what you asked, what changed, how the tests went
/// and what Claude said, never a stock "Done.".
public enum CompletionSummary {
    public static func compose(ask: String?, files: [String], tests: String?, failures: Int, reply: String?) -> String {
        var text = "Finished"
        if let ask, !ask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text += " “\(MilestoneTracker.short(ask, limit: 60))”"
        }
        if failures > 0 { text += ", but \(failures) step\(failures == 1 ? "" : "s") failed along the way" }
        var did: [String] = []
        if !files.isEmpty { did.append("changed " + list(files)) }
        if let tests { did.append(tests) }
        if !did.isEmpty { text += ": " + did.joined(separator: "; ") }
        else if reply == nil { text += failures > 0 ? "" : ", with nothing changed" }
        text += "."
        if let reply {
            let said = StatusAnswer.firstSentence(reply)
            if !said.isEmpty { text += " Claude said: " + (said.count > 160 ? String(said.prefix(158)) + "…" : said) }
        }
        return text
    }

    /// "a", "a and b", "a, b and c", "a, b, c and 2 more".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default: return "\(names[0]), \(names[1]), \(names[2]) and \(names.count - 3) more"
        }
    }
}

/// Nova's own answer to "what's the status?", from what Claude is visibly doing right now. Said
/// the way a colleague would: what is happening first, then one useful detail.
public enum StatusAnswer {
    public static func compose(isWorking: Bool, currentStep: String?, stepNumber: Int?, stepCount: Int, latest: Milestone?, lastReply: String?, now: Date = Date()) -> String {
        let fresh = latest.map { now.timeIntervalSince($0.at) < 300 } ?? false
        if isWorking {
            var lead = "Still on it."
            if let m = latest, fresh {
                switch m.kind {
                case .testsStarted: lead = "Running the tests right now."
                case .testsFailed: lead = "Some tests failed, and Claude is looking at why."
                case .testsPassed: lead = "The tests just passed."
                case .editing: lead = "Making changes: \(m.text.replacingOccurrences(of: "Changing ", with: "").replacingOccurrences(of: ".", with: ""))."
                case .inspecting: lead = "Reading through the code."
                case .error: lead = "Hit a snag a moment ago, and working around it."
                case .delivered, .received, .started: lead = "Just getting started."
                default: break
                }
            }
            if let step = currentStep, let n = stepNumber, stepCount > 0 {
                return "\(lead) Step \(n) of \(stepCount): \(step)."
            }
            return lead
        }
        if let m = latest, fresh, m.kind == .completed || m.kind == .failed {
            return m.text // the closing line already says what was asked and what was done
        }
        return "Nothing running right now. Claude is waiting for you."
    }

    public static func firstSentence(_ text: String) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        if let end = one.range(of: "[.!?](\\s|$)", options: .regularExpression) { return String(one[..<end.upperBound]).trimmingCharacters(in: .whitespaces) }
        return one.count > 120 ? String(one.prefix(118)) + "…" : one
    }
}
