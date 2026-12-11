enum SetupGuideAutomaticPresentationPolicy {
    static func shouldPresentImmediatelyOnFirstLaunch(initialSetupLandingShown: Bool) -> Bool {
        !initialSetupLandingShown
    }

    /// Waits out a locked screen: nobody sees the guide there, and the refresh after the unlock
    /// starts window control when TilePilot held that back.
    static func shouldPresent(
        startupGraceElapsed: Bool,
        screenLocked: Bool,
        hasBootstrapSnapshot: Bool,
        hasDoctorSnapshot: Bool,
        hasIncompleteEssentialSteps: Bool,
        dismissedThisSession: Bool
    ) -> Bool {
        startupGraceElapsed
            && !screenLocked
            && hasBootstrapSnapshot
            && hasDoctorSnapshot
            && hasIncompleteEssentialSteps
            && !dismissedThisSession
    }
}
