import AppKit
import Carbon.HIToolbox
import Combine
import NovaActivityMonitor
import NovaClaudeConnector
import NovaBrain
import NovaCompanionUI
import NovaConversation
import NovaCore
import NovaEmotion
import NovaPermissions
import NovaSessionManager
import NovaSettings
import NovaVoice
import SwiftUI

/// Runs Nova inside another app (Toplet) instead of as its own menu bar app: it builds the modules once, holds
/// Nova's one-at-a-time lock, answers the notch's buttons, shows the approval and folder-settings dialogs, and
/// watches the fn key for push to talk. What NovaApp's delegate did, minus the menu bar, the floating panel and
/// the socket: the host app reads `frameJSON()` directly, in the same format the socket sent.
@MainActor
public final class NovaHost {
    /// Nova's own preferences domain, shared with Nova.app, so both read and write the same settings and a
    /// rollback to the app finds everything as it was.
    public static let settingsDomain = "dev.nova.app"

    public enum StartResult: Equatable { case started, alreadyRunning, lockedByAnotherNova }

    public let settings: NovaSettings
    public let permissions = PermissionCenter()
    public let conversation = ConversationStore()
    public let activity = ActivityMonitor()
    public let emotion = EmotionMonitor()
    public let git = GitChangesMonitor()
    public let managed = ManagedSession()
    public let engine = EngineMonitor()
    public let turns: TurnTracer
    public let memory = PersonalMemory()
    public let parlar: ParlarClient
    public let sessions: SessionManager
    public let model: CompanionModel

    /// Called by the details' settings button; the host app opens its Nova settings.
    public var onOpenSettings: () -> Void = {}
    public private(set) var isRunning = false

    private let lock: NovaLock
    private var bag = Set<AnyCancellable>()
    private var fnMonitors: [Any] = []
    private var isFnDown = false
    private var isReviewing = false
    private var detailsPanel: DetailsWindow?
    private var hotKey: NovaHotKey?
    private var isTabWatched = false
    private var phraseTask: Task<Void, Never>?
    public var isShowingDetails: Bool { detailsPanel?.isVisible == true }

    public init(defaults: UserDefaults = UserDefaults(suiteName: NovaHost.settingsDomain) ?? .standard,
                lock: NovaLock = NovaLock(url: NovaLock.defaultURL)) {
        let settings = NovaSettings(defaults: defaults)
        self.settings = settings
        self.lock = lock
        turns = TurnTracer(storeURL: TurnTracer.defaultStoreURL)
        parlar = ParlarClient(pathOverride: { settings.parlarPath.isEmpty ? nil : settings.parlarPath })
        sessions = SessionManager(parlar: parlar)
        // The voice-permission shadow log, as Nova.app keeps it (counts and tiers, never command text).
        activity.shadowLogURL = PermissionShadow.defaultLogURL
        model = CompanionModel(isReadOnly: false, parlar: parlar, conversation: conversation, activity: activity,
                               sessions: sessions, emotion: emotion, settings: settings, permissions: permissions,
                               git: git, managed: managed, engine: engine, turns: turns, memory: memory,
                               events: UtteranceLog(storeURL: UtteranceLog.defaultStoreURL))
        // The offline brain: Qwen3-4B (chat) and EmbeddingGemma (router) run by llama.cpp from local files, no network.
        // Only when the runtime and both model files are on this Mac; switch off with `defaults write ... nova.offlineBrain -bool NO`.
        if UserDefaults.standard.object(forKey: "nova.offlineBrain") as? Bool ?? true, let config = LlamaModels.Config.installed() {
            let models = LlamaModels(config)
            localModels = models
            model.setBrain(SecondBrain(models: models))
            Task.detached(priority: .utility) { await models.prewarm() }
        }
    }

    /// The offline models, when set up; stopped with Nova.
    private var localModels: LlamaModels?

    /// Starts Nova unless another Nova (the old app, or another host) holds the lock; then nothing starts, so
    /// two Novas never both steer voice focus.
    public func start() -> StartResult {
        guard !isRunning else { return .alreadyRunning }
        guard lock.acquire() else { return .lockedByAnotherNova }
        isRunning = true
        // The personality you chose last, as Nova.app restores it first.
        model.restorePersona()
        model.start() // its slow tick again, after a stop() ended it
        parlar.start()
        // parlard keeps Nova's local sentences (open safari, volume 30) in memory only: send them now and every
        // five minutes, as Nova.app does, or those phrases just go to Claude.
        phraseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.model.refreshToolPhrases()
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
            }
        }
        emotion.start()
        engine.start()
        // Recovering tasks left running by a crash is safe here: the lock means no other Nova does it too.
        memory.start(recover: true)
        model.chooseFolder = { [weak self] in self?.chooseManagedFolder() }
        model.reviewApprovals = { [weak self] in self?.reviewApprovals() }
        managed.onFolderConfigChanged = { [weak self] in DispatchQueue.main.async { self?.askAboutFolderConfig() } }
        // A session Nova runs asked for something it needs your yes for.
        managed.$pending.removeDuplicates().sink { [weak self] list in
            guard !list.isEmpty else { return }
            DispatchQueue.main.async { self?.reviewApprovals() }
        }.store(in: &bag)
        settings.$holdFnToTalk.sink { [weak self] _ in DispatchQueue.main.async { self?.updateFnMonitor() } }.store(in: &bag)
        permissions.$isAccessibilityTrusted.sink { [weak self] _ in DispatchQueue.main.async { self?.updateFnMonitor() } }.store(in: &bag)
        // A custom parlar path typed in settings takes effect once the typing pauses, without restarting Nova.
        settings.$parlarPath.removeDuplicates().dropFirst().debounce(for: .seconds(0.8), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.parlar.relocate() }.store(in: &bag)
        // ⌃⌥Space shows or hides the details, as in Nova.app. Safe to register: the lock means Nova.app is not running.
        hotKey = NovaHotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            MainActor.assumeIsolated { self?.toggleDetails() }
        }
        setWatched(false)
        NovaLog.app.info("Nova started inside the host app")
        return .started
    }

    /// Stops every child process Nova started (parlard keeps running) and frees the lock.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        phraseTask?.cancel()
        phraseTask = nil
        localModels?.stop()
        hotKey = nil
        detailsPanel?.orderOut(nil)
        detailsPanel = nil
        if model.isExpanded { model.isExpanded = false }
        bag.removeAll()
        fnMonitors.forEach(NSEvent.removeMonitor)
        fnMonitors = []
        conversation.flush()
        managed.stop()
        model.stop() // before parlar: its tick must not send one more `ctl focus`
        parlar.stop()
        emotion.stop()
        engine.stop()
        memory.stop()
        activity.stop()
        lock.release()
    }

    /// Each poll of parlard starts a process, so polling slows to 10 s while nobody is looking at Nova.
    public func setWatched(_ watched: Bool) {
        isTabWatched = watched
        updatePolling()
    }

    private func updatePolling() {
        guard isRunning else { return }
        parlar.setPolling(visible: isTabWatched || isShowingDetails)
    }

    /// Shows the details (Now, Changes, Talk, Run) under the notch, or hides them.
    public func toggleDetails() {
        guard isRunning else { return }
        if isShowingDetails {
            closeDetails()
        } else {
            let panel = detailsPanel ?? DetailsWindow(content: DetailsPanel(model: model, onOpenSettings: { [weak self] in self?.onOpenSettings() }))
            panel.onCancel = { [weak self] in self?.closeDetails() }
            detailsPanel = panel
            if !model.isExpanded { model.isExpanded = true }
            panel.showUnderMenuBar()
            updatePolling()
        }
    }

    /// Every way the details close (the shortcut, the notch button, Escape) ends here, so `isExpanded` is true only
    /// while they show and parlard is polled slowly again once nobody is looking.
    private func closeDetails() {
        detailsPanel?.orderOut(nil)
        if model.isExpanded { model.isExpanded = false }
        updatePolling()
    }

    /// The notch's buttons, by the same words the socket used: `voice`, `mute`, `details` or `dismiss` (the notice).
    public func perform(_ command: String) {
        guard isRunning else { return }
        switch command {
        case "voice": model.toggleVoice()
        case "mute": model.toggleMute()
        case "details": toggleDetails()
        case "dismiss":
            model.dismissToast()
            model.dismissDropped() // closing the offer about words a session never took clears it too
        case "resend":
            model.dismissToast()
            model.resendDropped()
        default: break
        }
    }

    /// One frame of what the notch draws, as the JSON line Nova.app's socket sent (without the newline).
    public func frameJSON() -> Data? {
        guard isRunning else { return nil }
        return try? LiveFrame.encoder.encode(LiveFrame(model: model))
    }

    // MARK: Sessions Nova runs

    private func chooseManagedFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = false
        open.prompt = "Use This Folder"
        open.message = "Choose the folder Claude works in."
        NSApp.activate(ignoringOtherApps: true)
        if open.runModal() == .OK, let url = open.url {
            managed.use(folder: url)
            model.tab = .run
            askAboutFolderConfig()
        }
    }

    /// A folder's own Claude settings and MCP servers can run commands, so they load only after you have seen
    /// what they contain.
    private func askAboutFolderConfig() {
        let config = managed.folderConfig
        guard !config.isEmpty else { return }
        var lines = ["Files: " + config.files.joined(separator: ", ")]
        if config.hookCount > 0 { lines.append("Hooks: \(config.hookCount) command\(config.hookCount == 1 ? "" : "s") that run automatically") }
        if !config.allowRules.isEmpty { lines.append("Pre-approved permissions: " + config.allowRules.prefix(8).joined(separator: ", ") + (config.allowRules.count > 8 ? " …" : "")) }
        if !config.mcpServers.isEmpty { lines.append("MCP servers: " + config.mcpServers.joined(separator: ", ")) }
        if !config.otherKeys.isEmpty { lines.append("Other settings that can run code or change permissions: " + config.otherKeys.joined(separator: ", ")) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "This folder has its own Claude settings"
        alert.informativeText = lines.joined(separator: "\n") + "\n\nLoad them only if you trust this folder. Without them, Claude still works here, just without these settings."
        alert.addButton(withTitle: "Don't Load")
        alert.addButton(withTitle: "Load Them")
        NSApp.activate(ignoringOtherApps: true)
        managed.setTrust(alert.runModal() == .alertSecondButtonReturn)
    }

    /// The approval dialog: every refused call in full; allow them all or none.
    private func reviewApprovals() {
        // One dialog at a time: the list can change while one is open, and that dialog re-checks it when it closes.
        guard !isReviewing else { return }
        let pending = managed.pending
        guard !pending.isEmpty else { return }
        isReviewing = true
        defer { isReviewing = false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Claude wants to run \(pending.count == 1 ? "this" : "these \(pending.count)") in \(managed.folder?.lastPathComponent ?? "its folder")"
        alert.informativeText = pending.map { d -> String in
            let what = "• \(d.tool): \(d.detail.isEmpty ? "(no details)" : d.detail)"
            if d.rule == nil { return what + "\n   Cannot be allowed narrowly, so it will not be allowed. Claude will be asked to do it another way." }
            if let note = d.scopeNote { return what + "\n   ⚠︎ " + note }
            return what
        }.joined(separator: "\n\n") + "\n\nAllowing lets Claude run exactly what is listed, then continue."
        // The dialog appears on its own, maybe while you are typing elsewhere, so Return denies and Allow cannot
        // be pressed for the first moment.
        ApprovalDialogSpec.buttons.forEach { alert.addButton(withTitle: $0) }
        let allow = alert.buttons[ApprovalDialogSpec.allowIndex]
        allow.keyEquivalent = ""
        allow.isEnabled = false
        let enable = Timer(timeInterval: ApprovalDialogSpec.allowEnabledAfter, repeats: false) { _ in
            MainActor.assumeIsolated { allow.isEnabled = true }
        }
        RunLoop.main.add(enable, forMode: .common) // the modal loop does not run the default mode
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        enable.invalidate()
        let allowed = answer.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + ApprovalDialogSpec.allowIndex
        // Only what was shown is answered. If the list changed meanwhile, show the new one instead.
        if managed.pending != pending {
            DispatchQueue.main.async { [weak self] in self?.reviewApprovals() }
            return
        }
        if allowed { managed.approvePending(shown: pending) } else { managed.denyPending(shown: pending) }
    }

    // MARK: Hold fn to talk

    private func updateFnMonitor() {
        fnMonitors.forEach(NSEvent.removeMonitor)
        fnMonitors = []
        guard isRunning, settings.holdFnToTalk, permissions.isAccessibilityTrusted else { return }
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == UInt16(kVK_Function) else { return }
            let down = event.modifierFlags.contains(.function)
            Task { @MainActor in self?.fn(down) }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler) { fnMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handler($0); return $0 }) { fnMonitors.append(local) }
    }

    private func fn(_ down: Bool) {
        guard down != isFnDown else { return }
        isFnDown = down
        parlar.pushToTalk(down)
    }
}

/// What the notch draws, field for field what Nova.app's socket sent (`v` 1), so the notch decodes the
/// built-in Nova and the old app the same way. `toast` (the pill's notice, such as Claude's spoken answer)
/// is left out while there is none, so frames stay readable by notches that predate it.
public struct LiveFrame: Encodable, Equatable {
    public var v = 1
    public var phase: String
    public var headline: String
    public var status: String?
    public var toast: String?
    /// Words a session never took are waiting with Resend (`CompanionModel.droppedSpeech`).
    public var lost: Bool?
    public var emotion: String
    public var intensity: Double
    public var accent: [Double]
    public var levels: [Double]
    public var voiceLevel: Double
    public var micMuted: Bool
    public var voiceActive: Bool
    public var face: String
    public var label: String

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    @MainActor
    public init(model: CompanionModel) {
        let mood = model.emotion.mood
        let color = NSColor(NovaTheme.accent(for: mood)).usingColorSpace(.sRGB) ?? .cyan
        phase = model.parlar.phase.rawValue
        headline = model.headline
        status = model.status
        toast = model.toast
        lost = model.droppedSpeech != nil
        emotion = mood.emotion
        intensity = mood.intensity
        accent = [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
        levels = model.levels
        voiceLevel = model.voiceLevel
        micMuted = model.parlar.micMuted
        voiceActive = model.parlar.active
        face = model.pet.face
        label = model.pet.label
    }
}

/// Nova's one-at-a-time lock: an exclusive `flock` on `~/Library/Application Support/Nova/nova.lock`, the same
/// file Nova.app locks. The system releases it if the process exits or crashes, so it never goes stale.
public final class NovaLock {
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/nova.lock")
    }

    private let url: URL
    private var descriptor: Int32 = -1

    public init(url: URL) { self.url = url }

    deinit { release() }

    public var isHeld: Bool { descriptor >= 0 }

    /// True when this lock now holds the file. Unlike Nova.app, a lock file that cannot be opened counts as
    /// taken: inside another app, not starting Nova is the safe side.
    public func acquire() -> Bool {
        if descriptor >= 0 { return true }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
        descriptor = fd
        return true
    }

    public func release() {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }
}

/// A borderless panel under the notch that can take typing (the Talk tab's composer) without making the host
/// app active. It sizes itself to the details.
final class DetailsWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Escape was pressed. The host closes the panel, so its own bookkeeping runs too.
    var onCancel: () -> Void = {}

    init<Content: View>(content: Content) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let hosting = FirstClickHostingView(rootView: content)
        hosting.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        contentView = hosting
    }

    func showUnderMenuBar() {
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            setFrameTopLeftPoint(NSPoint(x: visible.midX - frame.width / 2, y: visible.maxY - 2))
        }
        orderFrontRegardless()
    }

    override func cancelOperation(_ sender: Any?) { onCancel() } // Escape closes it, through the host
}

/// Buttons in the details take the first click even though the panel is usually not key.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A system-wide shortcut through Carbon's hot keys, which need no Accessibility permission. Unregistered when
/// released.
final class NovaHotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    nonisolated(unsafe) private static var actions: [UInt32: () -> Void] = [:]
    private static let id = EventHotKeyID(signature: OSType(0x4E4F5641), id: 1) // "NOVA"

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        NovaHotKey.actions[Self.id.id] = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            // Only Nova's own key: the host app may have hot keys of its own on the same event target.
            guard hk.signature == NovaHotKey.id.signature else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { NovaHotKey.actions[hk.id]?() }
            return noErr
        }, 1, &spec, nil, &handler)
        RegisterEventHotKey(keyCode, modifiers, Self.id, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        NovaHotKey.actions[Self.id.id] = nil
    }
}
