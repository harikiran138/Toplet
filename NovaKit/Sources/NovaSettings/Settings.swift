import Foundation
import NovaCore

/// Nova's own preferences, in UserDefaults (`dev.nova.app`). Voice settings that parlar owns,
/// such as quiet mode or the mic device, are not stored here: Nova reads them from parlar.
@MainActor
public final class NovaSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published public var parlarPath: String { didSet { defaults.set(parlarPath, forKey: Keys.parlarPath) } }
    @Published public var holdFnToTalk: Bool { didSet { defaults.set(holdFnToTalk, forKey: Keys.holdFn) } }
    @Published public var followFocusedSession: Bool { didSet { defaults.set(followFocusedSession, forKey: Keys.followFocus) } }
    /// Start a voice conversation with the focused session when Nova launches (the mod's autoStart).
    @Published public var autoStartVoice: Bool { didSet { defaults.set(autoStartVoice, forKey: Keys.autoStart) } }
    /// Companion size, 0.3 (tiny) to 1.8 (large).
    @Published public var companionScale: Double { didSet { defaults.set(companionScale, forKey: Keys.scale) } }
    /// "liquid" (macOS 26 Liquid Glass) or "frosted" (classic blur).
    @Published public var glassStyle: String { didSet { defaults.set(glassStyle, forKey: Keys.glassStyle) } }
    /// How much teal tints the glass, 0 (clear) to 1 (solid).
    @Published public var glassTint: Double { didSet { defaults.set(glassTint, forKey: Keys.glassTint) } }
    /// Keep the spoken conversation between runs (on this Mac only).
    @Published public var keepHistory: Bool { didSet { defaults.set(keepHistory, forKey: Keys.keepHistory) } }

    /// A shorter one-line pill.
    @Published public var miniMode: Bool { didSet { defaults.set(miniMode, forKey: Keys.miniMode) } }
    /// Show Nova's animated face on the pill too (it always shows in the details).
    @Published public var faceOnPill: Bool { didSet { defaults.set(faceOnPill, forKey: Keys.faceOnPill) } }
    /// Fold the details away after a quiet spell.
    @Published public var autoCollapse: Bool { didSet { defaults.set(autoCollapse, forKey: Keys.autoCollapse) } }
    /// Open the details by themselves when a tool fails.
    @Published public var autoExpandOnFailure: Bool { didSet { defaults.set(autoExpandOnFailure, forKey: Keys.autoExpand) } }
    /// Hand voice focus back when a conversation is on and no session has it.
    @Published public var autoRefocus: Bool { didSet { defaults.set(autoRefocus, forKey: Keys.autoRefocus) } }
    /// Turn voice back on if parlard closes the mic by itself (never after you pressed Stop in Nova).
    @Published public var keepVoiceOn: Bool { didSet { defaults.set(keepVoiceOn, forKey: Keys.keepVoiceOn) } }
    /// Open a new Claude session by itself when you ask for new work while the current one is busy.
    @Published public var autoNewSession: Bool { didSet { defaults.set(autoNewSession, forKey: Keys.autoNewSession) } }
    /// When no Claude Code session takes a spoken question or instruction, Nova asks Claude itself (its own session).
    @Published public var askClaudeWhenNoSession: Bool { didSet { defaults.set(askClaudeWhenNoSession, forKey: Keys.askClaudeWhenNoSession) } }
    /// The voice personality you chose, kept here too so a rewritten parlar config gets it back at launch.
    @Published public var voicePersona: String { didSet { defaults.set(voicePersona, forKey: Keys.voicePersona) } }

    public static let scaleRange = 0.3...1.8
    public static let scaleStep = 0.1

    /// Sets the size, kept in range and rounded to 5 % so steps land on even numbers.
    public func setScale(_ value: Double) {
        let clamped = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, value))
        companionScale = (clamped * 20).rounded() / 20
    }

    public func growCompanion() { setScale(companionScale + Self.scaleStep) }
    public func shrinkCompanion() { setScale(companionScale - Self.scaleStep) }
    public func resetCompanionSize() { setScale(1.0) }

    enum Keys {
        static let parlarPath = "parlarPath"
        static let holdFn = "holdFnToTalk"
        static let followFocus = "followFocusedSession"
        static let autoStart = "autoStartVoice"
        static let scale = "companionScale"
        static let glassStyle = "glassStyle"
        static let glassTint = "glassTint"
        static let keepHistory = "keepHistory"
        static let miniMode = "miniMode"
        static let faceOnPill = "faceOnPill"
        static let autoCollapse = "autoCollapse"
        static let autoExpand = "autoExpandOnFailure"
        static let autoRefocus = "autoRefocus"
        static let autoNewSession = "autoNewSession"
        static let askClaudeWhenNoSession = "askClaudeWhenNoSession"
        static let keepVoiceOn = "keepVoiceOn"
        static let voicePersona = "voicePersona"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.followFocus: true, Keys.holdFn: false, Keys.autoStart: false,
            Keys.scale: 1.0, Keys.glassStyle: "liquid", Keys.glassTint: 0.55, Keys.keepHistory: true,
            Keys.miniMode: false, Keys.faceOnPill: false, Keys.autoCollapse: true, Keys.autoExpand: true, Keys.autoRefocus: true, Keys.autoNewSession: true, Keys.askClaudeWhenNoSession: true, Keys.keepVoiceOn: true,
        ])
        parlarPath = defaults.string(forKey: Keys.parlarPath) ?? ""
        holdFnToTalk = defaults.bool(forKey: Keys.holdFn)
        followFocusedSession = defaults.bool(forKey: Keys.followFocus)
        autoStartVoice = defaults.bool(forKey: Keys.autoStart)
        companionScale = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, defaults.double(forKey: Keys.scale)))
        glassStyle = defaults.string(forKey: Keys.glassStyle) ?? "liquid"
        glassTint = min(1, max(0, defaults.double(forKey: Keys.glassTint)))
        keepHistory = defaults.bool(forKey: Keys.keepHistory)
        miniMode = defaults.bool(forKey: Keys.miniMode)
        faceOnPill = defaults.bool(forKey: Keys.faceOnPill)
        autoCollapse = defaults.bool(forKey: Keys.autoCollapse)
        autoExpandOnFailure = defaults.bool(forKey: Keys.autoExpand)
        autoRefocus = defaults.bool(forKey: Keys.autoRefocus)
        autoNewSession = defaults.bool(forKey: Keys.autoNewSession)
        askClaudeWhenNoSession = defaults.bool(forKey: Keys.askClaudeWhenNoSession)
        keepVoiceOn = defaults.bool(forKey: Keys.keepVoiceOn)
        voicePersona = defaults.string(forKey: Keys.voicePersona) ?? ""
    }
}
