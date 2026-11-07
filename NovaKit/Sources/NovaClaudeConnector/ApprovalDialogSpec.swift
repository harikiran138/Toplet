import Foundation

/// How the approval dialog is built, kept apart from AppKit so it can be checked.
///
/// The dialog appears by itself while the person is doing something else, so a stray Return or
/// Space must never allow a command: "Don't Allow" is the default button, and "Allow" cannot be
/// pressed for the first moments after the dialog appears.
public enum ApprovalDialogSpec {
    /// Button titles in the order they are added; the first is the default (Return).
    public static let buttons = ["Don't Allow", "Allow and Continue"]
    public static let defaultIndex = 0
    public static let allowIndex = 1
    /// Seconds before Allow can be pressed.
    public static let allowEnabledAfter: TimeInterval = 1.5
}
