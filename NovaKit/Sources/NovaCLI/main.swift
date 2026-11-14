import AppKit
import Combine
import NovaActivityMonitor
import NovaClaudeConnector
import NovaCompanionUI
import NovaConversation
import NovaCore
import NovaEmotion
import NovaPermissions
import NovaSessionManager
import NovaSettings
import NovaTools
import NovaVoice
import SwiftUI

// NovaCLI: the command-line checks Nova.app used to carry (`--probe`, `--turn-report`, ...), moved here
// so they keep working now that Nova runs only inside Toplet. Every mode is read-only: it watches the live system
// but never takes nova.lock, never writes Nova's files and never steers voice focus, so it is safe while Toplet runs.
//
//   swift run NovaCLI --probe [seconds]
//   swift run NovaCLI --turn-report
//   swift run NovaCLI --metrics                 (cost and latency of Nova's managed Claude runs)
//   swift run NovaCLI --publish-rate [seconds]
//   swift run NovaCLI --snapshot out.png [--expanded] [seconds]
//   swift run NovaCLI --managed-probe <folder> <prompt> [model]   (runs a real `claude -p` session)
//   swift run NovaCLI --build-info

/// Nova's parts wired the way the host wires them, but read-only (no lock, no stores written).
@MainActor
final class ReadOnlyRuntime {
    let settings = NovaSettings(defaults: UserDefaults(suiteName: "dev.nova.app") ?? .standard)
    let permissions = PermissionCenter()
    let conversation = ConversationStore()
    let activity = ActivityMonitor()
    let emotion = EmotionMonitor()
    let git = GitChangesMonitor()
    let managed = ManagedSession()
    let engine = EngineMonitor()
    let turns = TurnTracer(storeURL: nil)
    let memory = PersonalMemory()
    let parlar: ParlarClient
    let sessions: SessionManager
    let model: CompanionModel

    init() {
        let settings = self.settings
        parlar = ParlarClient(pathOverride: { settings.parlarPath.isEmpty ? nil : settings.parlarPath })
        sessions = SessionManager(parlar: parlar)
        model = CompanionModel(isReadOnly: true, parlar: parlar, conversation: conversation, activity: activity,
                               sessions: sessions, emotion: emotion, settings: settings, permissions: permissions,
                               git: git, managed: managed, engine: engine, turns: turns, memory: memory,
                               events: UtteranceLog(storeURL: nil))
        managed.metrics = nil // read-only: no metrics line either
    }

    func start() {
        parlar.start()
        emotion.start()
        engine.start()
    }

    func stop() {
        parlar.stop()
        emotion.stop()
        engine.stop()
        memory.stop()
        activity.stop()
    }
}

@MainActor
enum Modes {
    static func probe(seconds: Double) {
        let runtime = ReadOnlyRuntime()
        var events = 0
        var kinds = Set<String>()
        let cancel = runtime.parlar.events.sink { event in
            events += 1
            kinds.insert(String(describing: event).components(separatedBy: "(").first ?? "")
        }
        runtime.start()
        Task { await runtime.memory.refresh() }
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            Task { @MainActor in
                _ = cancel
                let a = runtime.activity
                let report: [String: Any] = [
                    "parlarBinary": runtime.parlar.binary?.path ?? NSNull(),
                    "phase": runtime.parlar.phase.rawValue,
                    "active": runtime.parlar.active,
                    "micMuted": runtime.parlar.micMuted,
                    "quiet": runtime.parlar.voiceOff,
                    "sessions": runtime.sessions.sessions.count,
                    "focusedProject": runtime.sessions.focused?.project ?? NSNull(),
                    "watchEvents": events,
                    "watchEventKinds": kinds.sorted(),
                    "transcriptFound": a.isTranscriptFound,
                    "sessionTitle": a.title ?? NSNull(),
                    "planSteps": a.plan.count,
                    "toolCallsSeen": a.tools.count,
                    "toolFailures": a.errorCount,
                    "mood": "\(runtime.emotion.mood.emotion) \(String(format: "%.2f", runtime.emotion.mood.intensity))",
                    "gitRepos": runtime.git.repos.map(\.name),
                    "gitFilesChanged": runtime.git.files.count,
                    "memoryAvailable": runtime.memory.isAvailable,
                    "headline": runtime.model.headline,
                ]
                let data = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                print(String(decoding: data, as: UTF8.self))
                runtime.stop()
                exit(0)
            }
        }
    }

    static func snapshot(path: String, expanded: Bool, seconds: Double) {
        let runtime = ReadOnlyRuntime()
        runtime.start()
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            Task { @MainActor in
                runtime.model.isExpanded = expanded
                let view = DetailsPanel(model: runtime.model, onOpenSettings: {})
                    .environment(\.novaSnapshot, true)
                    .padding(30)
                    .background(Color.black)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    print("snapshot failed"); exit(1)
                }
                try? png.write(to: URL(fileURLWithPath: path))
                print("wrote \(path)")
                runtime.stop()
                exit(0)
            }
        }
    }

    static func managedProbe(folder: String, prompt: String, model: String) {
        let session = ManagedSession()
        session.metrics = nil // a probe run is not one of yours
        session.model = model
        session.use(folder: URL(fileURLWithPath: folder))
        var watch: AnyCancellable?
        watch = session.$isRunning.dropFirst().sink { running in
            guard !running else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                // Unlike Nova.app's probe, nothing is approved here: refused calls are only listed.
                for line in session.lines { print("\(line.kind): \(line.text.prefix(160))") }
                print(String(format: "pending=%d cost=$%.4f session=%@", session.pending.count, session.totalCost, session.sessionID ?? "none"))
                _ = watch
                exit(0)
            }
        }
        session.send(prompt)
        Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in print("timed out"); exit(2) }
    }

    static func turnReport() {
        let records = TurnTracer.load(TurnTracer.defaultStoreURL)
        let s = TurnSummary.of(Array(records.suffix(100)))
        func line(_ name: String, _ st: TurnSummary.Stat?) -> String {
            guard let st else { return "\(name): no data" }
            return "\(name): median \(st.median) ms, p90 \(st.p90) ms (\(st.count) turns)"
        }
        print("turns recorded: \(records.count) (last 100 summarised); interruptions: \(s.interruptions)")
        print(line("end of turn (you stop → released)", s.endOfTurn))
        print(line("delivery (released → Claude has it)", s.delivery))
        print(line("reply (Claude has it → first say)", s.reply))
        print(line("  of which tool calls", s.tools))
        print(line("  of which Claude thinking", s.model))
        print(line("first audio (released → you hear Claude)", s.firstAudio))
        exit(0)
    }

    /// Cost and latency of managed runs, from metrics.jsonl (read-only).
    static func metricsReport() {
        let records = RunMetrics.load(RunMetrics.defaultStoreURL)
        let s = RunMetricsSummary.of(records)
        print("managed runs recorded: \(records.count) (\(RunMetrics.defaultStoreURL.path))")
        guard s.runs > 0 else { exit(0) }
        print("duration (wall clock): median \(s.medianMs ?? 0) ms, p90 \(s.p90Ms ?? 0) ms" + (s.medianApiMs.map { "; API median \($0) ms" } ?? ""))
        print(String(format: "cost: $%.4f total, $%.4f per run", s.totalCostUSD, s.totalCostUSD / Double(s.runs)))
        print(String(format: "errors: %d of %d (%.1f%%); tool calls: %d; permission refusals: %d", s.errors, s.runs, s.errorRate * 100, s.toolCalls, s.permissionDenials))
        for d in s.perDay.suffix(14) { print(String(format: "  %@  %3d runs  $%.4f", d.day as NSString, d.runs, d.costUSD)) }
        exit(0)
    }

    static func publishRate(seconds: Double) {
        let runtime = ReadOnlyRuntime()
        var counts: [String: Int] = [:]
        var keep: [AnyCancellable] = []
        func watch(_ name: String, _ p: ObservableObjectPublisher) { keep.append(p.sink { _ in counts[name, default: 0] += 1 }) }
        watch("parlar", runtime.parlar.objectWillChange)
        watch("conversation", runtime.conversation.objectWillChange)
        watch("activity", runtime.activity.objectWillChange)
        watch("sessions", runtime.sessions.objectWillChange)
        watch("emotion", runtime.emotion.objectWillChange)
        watch("engine", runtime.engine.objectWillChange)
        watch("git", runtime.git.objectWillChange)
        watch("memory", runtime.memory.objectWillChange)
        watch("model (all)", runtime.model.objectWillChange)
        runtime.start()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in
            MainActor.assumeIsolated { counts = [:] }
            Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
                MainActor.assumeIsolated {
                    _ = keep
                    for (k, v) in counts.sorted(by: { $0.value > $1.value }) {
                        print(String(format: "%-14@ %4d publishes  (%.1f per second)", k as NSString, v, Double(v) / seconds))
                    }
                    runtime.stop()
                    exit(0)
                }
            }
        }
    }
}

let args = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

func number(after i: Int, default value: Double) -> Double {
    args.count > i + 1 ? Double(args[i + 1]) ?? value : value
}

if args.contains("--build-info") {
    print("faults: \(Faults.isCompiledIn ? "compiled in" : "not compiled in")")
} else if let i = args.firstIndex(of: "--probe") {
    MainActor.assumeIsolated { Modes.probe(seconds: number(after: i, default: 4)) }
    app.run()
} else if let i = args.firstIndex(of: "--managed-probe"), args.count > i + 2 {
    let model = args.count > i + 3 ? args[i + 3] : "haiku"
    MainActor.assumeIsolated { Modes.managedProbe(folder: args[i + 1], prompt: args[i + 2], model: model) }
    app.run()
} else if let i = args.firstIndex(of: "--publish-rate") {
    MainActor.assumeIsolated { Modes.publishRate(seconds: number(after: i, default: 10)) }
    app.run()
} else if args.contains("--metrics") {
    MainActor.assumeIsolated { Modes.metricsReport() }
} else if args.contains("--turn-report") {
    MainActor.assumeIsolated { Modes.turnReport() }
} else if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
    let seconds = args.last.flatMap(Double.init) ?? 3
    MainActor.assumeIsolated { Modes.snapshot(path: args[i + 1], expanded: args.contains("--expanded"), seconds: seconds) }
    app.run()
} else {
    print("usage: NovaCLI --probe [s] | --turn-report | --metrics | --publish-rate [s] | --snapshot out.png [--expanded] [s] | --managed-probe <folder> <prompt> [model] | --build-info")
    exit(64)
}
