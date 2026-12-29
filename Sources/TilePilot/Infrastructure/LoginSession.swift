import CoreGraphics

/// Reads the login session's lock state without prompting.
enum LoginSession {
    static var screenIsLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// True while starting yabai would leave it broken: on a locked screen it gets no Accessibility
    /// references for the windows already open.
    static var blocksHelperStart: Bool { screenIsLocked }
}
