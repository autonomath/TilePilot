import Carbon.HIToolbox
import CoreGraphics

/// Reads the login session's lock and Secure Keyboard Entry state without prompting.
enum LoginSession {
    static var screenIsLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// True while starting yabai or skhd would leave them broken: yabai started on a locked screen
    /// gets no Accessibility references for existing windows, and skhd quits at launch while any app,
    /// loginwindow on the lock screen included, has Secure Keyboard Entry on.
    static var blocksHelperStart: Bool {
        screenIsLocked || IsSecureEventInputEnabled()
    }
}
