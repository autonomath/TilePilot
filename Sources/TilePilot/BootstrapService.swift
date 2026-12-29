import ApplicationServices
import Foundation

struct BootstrapRunResult: Sendable {
    let snapshot: SetupBootstrapSnapshot
    let managedHelperInstallState: ManagedHelperInstallState?
    /// Which yabai TilePilot runs.
    var helperBinaries: [HelperBinaryUsage] = []
    let commandLogs: [CommandLogEntry]
}

final class BootstrapService: @unchecked Sendable {
    static let startAtLogonLaunchAgentLabel = "com.klode.tilepilot.launcher"
    static let startAtLogonLaunchAgentFileName = "com.klode.tilepilot.launcher.plist"
    private let helperService = ManagedHelperService.shared

    func runBootstrapChecks() async -> BootstrapRunResult {
        async let yabaiBinaryTask = helperService.binaryStatus(for: .yabai)
        async let yabaiServiceTask = helperService.serviceStatusItem(for: .yabai)
        let yabaiBinary = await yabaiBinaryTask

        let items = [
            bundledHelpersItem(),
            yabaiBinary.item,
            await yabaiServiceTask,
            startAtLogonItem(),
            accessibilityItem(),
        ]

        return BootstrapRunResult(
            snapshot: SetupBootstrapSnapshot(
                generatedAt: Date(),
                items: items
            ),
            managedHelperInstallState: helperService.loadInstallState(),
            helperBinaries: [yabaiBinary.usage].compactMap { $0 },
            commandLogs: []
        )
    }

    private func bundledHelpersItem() -> SetupCheckItem {
        if helperService.bundledHelpersAvailable() {
            return SetupCheckItem(
                id: "bundled-helpers",
                title: "Bundled components",
                state: .installed,
                detail: "This TilePilot build includes yabai for tiling, and skhd.zig for shortcuts TilePilot can’t listen for itself."
            )
        }
        return SetupCheckItem(
            id: "bundled-helpers",
            title: "Bundled components",
            state: .warning,
            detail: "This build does not include yabai and skhd.zig. Use the packaged app from /Applications."
        )
    }

    private func accessibilityItem() -> SetupCheckItem {
        let trusted = AXIsProcessTrusted()
        return SetupCheckItem(
            id: "accessibility-permission",
            title: "TilePilot Accessibility access",
            state: trusted ? .installed : .missing,
            detail: trusted ? "Granted" : "TilePilot needs it to see and move windows."
        )
    }

    private func startAtLogonItem() -> SetupCheckItem {
        let launchAgentURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent(Self.startAtLogonLaunchAgentFileName)
        if FileManager.default.fileExists(atPath: launchAgentURL.path) {
            return SetupCheckItem(
                id: "start-at-logon",
                title: "Start TilePilot at logon",
                state: .installed,
                detail: "Configured via \(launchAgentURL.path)."
            )
        }
        return SetupCheckItem(
            id: "start-at-logon",
            title: "Start TilePilot at logon",
            state: .warning,
            detail: "Not enabled. Recommended for menu bar availability after sign-in."
        )
    }
}
