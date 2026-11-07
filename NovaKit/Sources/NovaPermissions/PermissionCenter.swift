import AppKit
import ApplicationServices
import Foundation
import NovaCore

/// What Nova needs from macOS, and nothing more.
///
/// - Microphone: none. parlard records; Nova only reads parlard's state. macOS shows its own
///   recording indicator for parlard whenever the mic is open.
/// - Accessibility: only for "Hold fn to talk", because reading the fn key outside Nova's own
///   windows needs it. Nova asks only when the person turns that option on, and never escalates
///   on its own.
@MainActor
public final class PermissionCenter: ObservableObject {
    @Published public private(set) var isAccessibilityTrusted = AXIsProcessTrusted()

    public init() {}

    public func refresh() {
        isAccessibilityTrusted = AXIsProcessTrusted()
    }

    /// Shows the system prompt. Call only from an explicit action of the person.
    public func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
