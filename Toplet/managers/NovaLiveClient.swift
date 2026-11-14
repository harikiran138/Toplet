import Combine
import Foundation
import NovaHost
import SwiftUI

/// One frame of what Nova shows in the notch, read from the Nova running inside Toplet (`NovaHost.frameJSON`).
struct NovaFrame: Decodable, Equatable {
    var v: Int
    var phase: String
    var headline: String
    var status: String?
    /// Nova's notice (an offline answer, code included, or an approval question). Missing from older Nova builds.
    var toast: String?
    /// True while words a session never took wait for Resend. Missing from older frames.
    var lost: Bool?
    var emotion: String
    var intensity: Double
    var accent: [Double]
    var levels: [Double]
    var voiceLevel: Double
    var micMuted: Bool
    /// Missing from older Nova builds.
    var voiceActive: Bool?
    var face: String
    var label: String

    var accentColor: Color {
        guard accent.count == 3 else { return Color(red: 0.25, green: 0.90, blue: 0.90) }
        return Color(red: accent[0], green: accent[1], blue: accent[2])
    }

    var isLive: Bool { phase != "stopped" && phase != "unavailable" }
}

/// What the notch can ask Nova to do.
enum NovaCommand: String {
    case voice, mute, details, dismiss, resend
}

/// Keeps the latest frame of the Nova running inside Toplet (`NovaIntegration`) and sends the notch's buttons to it.
/// Nova.app and its live socket were retired on 2026-11-14 (plan step 8), so there is no other source: while the
/// built-in Nova is not running the tab shows nothing. Words only live in memory.
@MainActor
final class NovaLiveClient: ObservableObject {
    static let shared = NovaLiveClient()

    @Published private(set) var frame: NovaFrame?
    @Published private(set) var isConnected = false
    /// True while the built-in Nova runs. Kept for the views that read it.
    @Published private(set) var isBuiltIn = false

    private let decoder = JSONDecoder()
    private var builtIn: NovaHost?
    private var builtInTimer: Timer?
    private var isWatched = false

    /// Nothing to start any more (the socket is gone); kept so existing callers stay valid.
    func start() {}

    func send(_ command: NovaCommand) {
        builtIn?.perform(command.rawValue)
    }

    func attachBuiltIn(_ host: NovaHost) {
        builtIn = host
        isBuiltIn = true
        isConnected = true
        host.setWatched(isWatched)
        readBuiltIn()
        if isWatched { startBuiltInFrames() }
    }

    func detachBuiltIn() {
        builtInTimer?.invalidate()
        builtInTimer = nil
        builtIn = nil
        isBuiltIn = false
        isConnected = false
        frame = nil
    }

    /// The Nova tab is on screen or not. The built-in Nova is read ten times a second only while it is, and polls
    /// parlard less often while it is not.
    func setWatched(_ watched: Bool) {
        guard watched != isWatched else { return }
        isWatched = watched
        guard let builtIn else { return }
        builtIn.setWatched(watched)
        if watched {
            readBuiltIn()
            startBuiltInFrames()
        } else {
            builtInTimer?.invalidate()
            builtInTimer = nil
        }
    }

    private func startBuiltInFrames() {
        guard builtInTimer == nil else { return }
        builtInTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readBuiltIn() }
        }
    }

    private func readBuiltIn() {
        guard let data = builtIn?.frameJSON(), let decoded = try? decoder.decode(NovaFrame.self, from: data) else { return }
        if decoded != frame { frame = decoded }
    }
}
