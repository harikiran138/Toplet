import Combine
import Defaults
import Foundation
import NovaConversation
import NovaHost
import NovaPermissions
import NovaSettings
import os.log

// Glue between NovaKit (Nova's modules, see NovaKit/ and docs/NOVA_IN_TOPLET_PLAN_2026-11-07.md) and Toplet.
//
// While `enableBuiltInNova` is off NOTHING of Nova runs inside Toplet: the Nova tab keeps reading the separate
// Nova.app over its socket (NovaLiveClient), exactly as before. While it is on, Toplet runs Nova itself, unless
// Nova.app is running: both use the same lock file, so only one Nova ever steers voice. Toplet then keeps showing
// Nova.app's frames and tries again every 10 seconds, so quitting Nova.app hands Nova over to Toplet by itself.

/// Counts and states only, never words. Read it with:
/// /usr/bin/log show --last 5m --predicate 'subsystem == "app.toplet.Toplet" AND category == "nova"'
enum NovaIntegrationLog {
    static let log = OSLog(subsystem: "app.toplet.Toplet", category: "nova")
    static func note(_ message: String) {
        os_log("%{public}@", log: log, type: .default, message)
    }
}

extension Notification.Name {
    /// Posted (object: nil) to make the Settings window select the "Nova" page.
    static let topletOpenNovaSettings = Notification.Name("app.toplet.openNovaSettings")
}

@MainActor
final class NovaIntegration: ObservableObject {
    static let shared = NovaIntegration()

    enum State: Equatable {
        /// The switch is off: Nova.app, if running, is what the tab shows.
        case off
        /// The switch is on, but Nova.app holds Nova's lock.
        case waitingForNovaApp
        case running
    }

    @Published private(set) var state: State = .off

    /// Built once and reused: building it starts nothing, `start()` does.
    private lazy var host: NovaHost = {
        let host = NovaHost()
        host.onOpenSettings = {
            SettingsWindowController.shared.showWindow()
            NotificationCenter.default.post(name: .topletOpenNovaSettings, object: nil)
        }
        return host
    }()
    private var configured = false
    private var cancellables = Set<AnyCancellable>()
    private var retry: Timer?

    private init() {}

    /// Nova's preferences (domain `dev.nova.app`) for the Settings page. Building the host starts nothing.
    var settings: NovaSettings { host.settings }
    var permissions: PermissionCenter { host.permissions }

    /// The voice personality (parlar's `[voice] persona`): neutral, concise, butler or coach.
    @Published private(set) var persona = "neutral"
    var personas: [String] { LocalCommand.personas }

    /// Reads the personality from parlar's config; a spoken "switch to butler mode" changes it from outside.
    func refreshPersona() {
        let now = host.model.persona
        if now != persona { persona = now }
    }

    /// Sets the personality through Nova's own `setPersona`, exactly what the spoken command does. It works whether
    /// Nova runs inside Toplet or in Nova.app: the setting is parlar's file, and parlar reads it at every delivery.
    func setPersona(_ preset: String) {
        if host.model.setPersona(preset) { persona = preset }
        NovaIntegrationLog.note("persona set")
    }

    /// Call once from applicationDidFinishLaunching.
    func configure() {
        guard !configured else { return }
        configured = true
        Defaults.publisher(.enableBuiltInNova, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                MainActor.assumeIsolated { self?.setEnabled(change.newValue) }
            }
            .store(in: &cancellables)
        if Defaults[.enableBuiltInNova] { setEnabled(true) }
    }

    /// Stops Nova's child processes and frees the lock. Called on quit and when the switch goes off.
    func shutdown() {
        retry?.invalidate()
        retry = nil
        guard state == .running else { state = .off; return }
        NovaLiveClient.shared.detachBuiltIn()
        host.stop()
        state = .off
        NovaIntegrationLog.note("stop")
    }

    private func setEnabled(_ on: Bool) {
        if on {
            tryStart()
            guard state != .running, retry == nil else { return }
            retry = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tryStart() }
            }
        } else {
            shutdown()
        }
    }

    private func tryStart() {
        guard Defaults[.enableBuiltInNova], state != .running else { return }
        switch host.start() {
        case .started, .alreadyRunning:
            retry?.invalidate()
            retry = nil
            state = .running
            NovaLiveClient.shared.attachBuiltIn(host)
            NovaIntegrationLog.note("start")
        case .lockedByAnotherNova:
            if state != .waitingForNovaApp { NovaIntegrationLog.note("waiting: Nova.app holds the lock") }
            state = .waitingForNovaApp
        }
    }
}
