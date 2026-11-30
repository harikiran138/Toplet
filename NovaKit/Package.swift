// swift-tools-version: 6.0
import PackageDescription

// NovaKit: Nova's modules as libraries, so Toplet runs Nova itself instead of talking to a separate Nova.app.
// The only home of Nova since 2026-11-14 (the Nova repo is archived at 0840798, last synced a929831); the menu bar app
// (NovaApp) was left behind. Each module has one job. They stay separate Swift modules because Toplet compiles
// all of Toplet/ into one module, where Nova's ProcessRunner and transcript types would clash with the agents layer.
// Language mode 5 keeps the AppKit/Process code free of Sendable noise; shared state lives on the main actor.
let package = Package(
    name: "NovaKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "NovaCore", targets: ["NovaCore"]),
        .library(name: "NovaSettings", targets: ["NovaSettings"]),
        .library(name: "NovaPermissions", targets: ["NovaPermissions"]),
        .library(name: "NovaVoice", targets: ["NovaVoice"]),
        .library(name: "NovaEmotion", targets: ["NovaEmotion"]),
        .library(name: "NovaConversation", targets: ["NovaConversation"]),
        .library(name: "NovaClaudeConnector", targets: ["NovaClaudeConnector"]),
        .library(name: "NovaSessionManager", targets: ["NovaSessionManager"]),
        .library(name: "NovaActivityMonitor", targets: ["NovaActivityMonitor"]),
        .library(name: "NovaCompanionUI", targets: ["NovaCompanionUI"]),
        .library(name: "NovaTools", targets: ["NovaTools"]),
        .library(name: "NovaBrain", targets: ["NovaBrain"]),
        .library(name: "NovaHost", targets: ["NovaHost"]),
        .library(name: "NovaMeeting", targets: ["NovaMeeting"]),
        .library(name: "NovaAgentCore", targets: ["NovaAgentCore"]),
    ],
    targets: [
        .target(name: "NovaCore"),
        .target(name: "NovaSettings", dependencies: ["NovaCore"]),
        .target(name: "NovaPermissions", dependencies: ["NovaCore"]),
        .target(name: "NovaVoice", dependencies: ["NovaCore"]),
        .target(name: "NovaEmotion", dependencies: ["NovaCore"]),
        .target(name: "NovaConversation", dependencies: ["NovaCore"]),
        .target(name: "NovaClaudeConnector", dependencies: ["NovaCore"]),
        .target(name: "NovaSessionManager", dependencies: ["NovaCore", "NovaVoice", "NovaClaudeConnector"]),
        .target(name: "NovaActivityMonitor", dependencies: ["NovaCore", "NovaClaudeConnector"]),
        // Native Mac tools (apps, Shortcuts, volume, clipboard) under Nova's own permissions, each with a tier.
        .target(name: "NovaTools", dependencies: ["NovaCore"]),
        // The brain seam (router and argument filler). Nil by default since 2026-11-14: Nova runs no local model
        // and no Ollama; the self-tests exercise it with fake models.
        .target(name: "NovaBrain", dependencies: ["NovaCore", "NovaTools"]),
        // In-person meetings, fully offline: speaker turns (sherpa-onnx helper), per-turn language among the user's
        // languages, Whisper (whisper.cpp) transcripts. Setup: NovaKit/Helpers/setup-meeting.sh.
        .target(name: "NovaMeeting", dependencies: ["NovaCore"]),
        // Nova Agent: background jobs run through Claude Code workers. The job model, state machine, journal and runner.
        .target(name: "NovaAgentCore", dependencies: ["NovaCore", "NovaClaudeConnector"]),
        .target(
            name: "NovaCompanionUI",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaEmotion", "NovaConversation", "NovaSessionManager",
                "NovaActivityMonitor", "NovaSettings", "NovaPermissions", "NovaTools", "NovaBrain",
            ]
        ),
        // Runs Nova inside a host app (Toplet): what NovaApp's delegate did, minus the menu bar and the socket.
        .target(
            name: "NovaHost",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaEmotion", "NovaConversation", "NovaClaudeConnector",
                "NovaSessionManager", "NovaActivityMonitor", "NovaCompanionUI", "NovaSettings", "NovaPermissions", "NovaBrain",
            ]
        ),
        .executableTarget(name: "NovaAgent", dependencies: ["NovaCore", "NovaClaudeConnector", "NovaAgentCore"]),
        // Read-only command-line checks (--probe, --turn-report, ...) that Nova.app used to carry.
        .executableTarget(
            name: "NovaCLI",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaConversation", "NovaClaudeConnector", "NovaActivityMonitor",
                "NovaCompanionUI", "NovaEmotion", "NovaSettings", "NovaSessionManager", "NovaPermissions", "NovaTools", "NovaBrain", "NovaMeeting", "NovaAgentCore",
            ]
        ),
        // Run with `swift run NovaSelfTest` (see the file's header for why it is not a test target).
        .executableTarget(
            name: "NovaSelfTest",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaConversation", "NovaClaudeConnector", "NovaActivityMonitor",
                "NovaCompanionUI", "NovaEmotion", "NovaSettings", "NovaSessionManager", "NovaPermissions", "NovaHost", "NovaTools", "NovaBrain", "NovaMeeting", "NovaAgentCore",
            ],
            path: "Tests/NovaSelfTest",
            exclude: ["Fixtures"] // read from the source folder at run time
        ),
    ],
    swiftLanguageModes: [.v5]
)
