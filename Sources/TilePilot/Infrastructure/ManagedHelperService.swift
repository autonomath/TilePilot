import Darwin
import Foundation

struct ManagedHelperOperationResult: Sendable {
    let installState: ManagedHelperInstallState?
    let commandLogs: [CommandLogEntry]
    let successMessage: String?
    let errorMessage: String?
}

private struct ManagedHelperLaunchAgentActivationResult: Sendable {
    let commandLogs: [CommandLogEntry]
    let servicesBootstrapped: Bool
}

final class ManagedHelperService: @unchecked Sendable {
    static let shared = ManagedHelperService()

    private let runner = CommandRunner()

    private let systemFallbackSearchPaths = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    func bundledManifest(bundle: Bundle = .main) -> BundledHelperManifest? {
        guard let url = bundledManifestURL(bundle: bundle),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(BundledHelperManifest.self, from: data)
    }

    func bundledHelperURL(for helper: ManagedHelperKind, bundle: Bundle = .main) -> URL? {
        guard let resourceURL = bundle.resourceURL else { return nil }
        let url = resourceURL
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent(helper.executableName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func managedHelperURL(for helper: ManagedHelperKind) -> URL {
        managedBinDirectory().appendingPathComponent(helper.executableName)
    }

    func hasManagedHelperInstall() -> Bool {
        if let state = loadInstallState(), state.helpers.contains(where: { ManagedHelperKind.services.contains($0.helper) }) {
            return true
        }
        return ManagedHelperKind.services.contains { FileManager.default.isExecutableFile(atPath: managedHelperURL(for: $0).path) }
    }

    func resolvedHelperURL(for helper: ManagedHelperKind) -> URL? {
        let managedURL = managedHelperURL(for: helper)
        if FileManager.default.isExecutableFile(atPath: managedURL.path) {
            return managedURL
        }
        return externalHelperURL(for: helper)
    }

    func helperCommand(_ helper: ManagedHelperKind, arguments: [String], timeout: TimeInterval = 2.0) -> ShellCommand {
        if let url = resolvedHelperURL(for: helper) {
            return ShellCommand(url.path, arguments, timeout: timeout)
        }
        return ShellCommand("/usr/bin/env", [helper.executableName] + arguments, timeout: timeout)
    }

    func environmentWithManagedHelpers(
        base: [String: String] = ProcessInfo.processInfo.environment,
        for helper: ManagedHelperKind? = nil
    ) -> [String: String] {
        var env = base
        let systemPreferred = "/opt/homebrew/bin:/usr/local/bin:/opt/homebrew/sbin:/usr/local/sbin"
        let existingPath = base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        // The folder with TilePilot's own "yabai" command comes first, so commands reach it before yabai.
        // What yabai runs itself, like yabairc, goes straight to yabai.
        let pathParts = (helper == .yabai ? [] : [commandsDirectory().path]) + [managedBinDirectory().path, systemPreferred]
            + existingPath.split(separator: ":").map(String.init)
        env["PATH"] = uniquePathComponents(from: pathParts).joined(separator: ":")
        return env
    }

    func loadInstallState() -> ManagedHelperInstallState? {
        let url = installStateURL()
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ManagedHelperInstallState.self, from: data)
    }

    /// Installs TilePilot's copies of the helpers launchd runs, and starts only those in use.
    func installBundledHelpers(
        bundle: Bundle = .main,
        startServicesAfterInstall: Bool? = nil,
        helpersInUse: [ManagedHelperKind]
    ) async -> ManagedHelperOperationResult {
        guard let manifest = bundledManifest(bundle: bundle) else {
            return ManagedHelperOperationResult(
                installState: loadInstallState(),
                commandLogs: [],
                successMessage: nil,
                errorMessage: "This TilePilot build does not include bundled helper binaries."
            )
        }

        do {
            try ensureManagedDirectories()
            let previousState = loadInstallState()
            var installed: [ManagedInstalledHelper] = []
            for definition in manifest.helpers where ManagedHelperKind.services.contains(definition.helper) {
                guard let bundledURL = bundledHelperURL(for: definition.helper, bundle: bundle) else {
                    return ManagedHelperOperationResult(
                        installState: loadInstallState(),
                        commandLogs: [],
                        successMessage: nil,
                        errorMessage: "Missing bundled helper binary for \(definition.helper.displayName)."
                    )
                }
                let destination = managedHelperURL(for: definition.helper)
                try copyExecutableAtomically(from: bundledURL, to: destination)
                installed.append(
                    ManagedInstalledHelper(
                        helper: definition.helper,
                        version: definition.version,
                        architecture: definition.architecture,
                        installedPath: destination.path,
                        sourceChecksumSHA256: definition.checksumSHA256
                    )
                )
            }

            let requestedServiceStart = startServicesAfterInstall ?? shouldBootstrapManagedServicesAfterInstall(previousState: previousState)
            // Protect every install/upgrade caller, including legacy state that still
            // has TilePilot LaunchAgent files. Those agents must not be loaded until
            // the user has explicitly started window control once.
            let shouldStartServices = requestedServiceStart && HelperStartConsentPolicy.allowsAutomaticStart()
            let launchAgentLogs: [CommandLogEntry]
            let launchAgentsInstalled: Bool
            let servicesBootstrapped: Bool
            if shouldStartServices {
                let activation = try await installOrUpdateLaunchAgents(for: helpersInUse)
                launchAgentLogs = activation.commandLogs
                launchAgentsInstalled = true
                servicesBootstrapped = activation.servicesBootstrapped
            } else {
                launchAgentLogs = []
                launchAgentsInstalled = false
                servicesBootstrapped = false
            }
            let installState = ManagedHelperInstallState(
                updatedAt: Date(),
                helpers: installed.sorted { $0.helper.rawValue < $1.helper.rawValue },
                launchAgentsInstalled: launchAgentsInstalled,
                servicesBootstrapped: servicesBootstrapped
            )
            try writeInstallState(installState)
            return ManagedHelperOperationResult(
                installState: installState,
                commandLogs: launchAgentLogs,
                successMessage: installState.servicesBootstrapped
                    ? "Installed and started TilePilot's components."
                    : "Installed TilePilot's copy of yabai. It runs only while a desktop is tiled.",
                errorMessage: nil
            )
        } catch {
            return ManagedHelperOperationResult(
                installState: loadInstallState(),
                commandLogs: [],
                successMessage: nil,
                errorMessage: "TilePilot could not install its copy of yabai: \(error.localizedDescription)"
            )
        }
    }

    func detectExistingExternalHelpers() async -> [ExistingHelperInstall] {
        guard !hasManagedHelperInstall() else { return [] }

        var installs: [ExistingHelperInstall] = []
        for helper in ManagedHelperKind.allCases {
            if let install = await externalInstall(of: helper) { installs.append(install) }
        }

        return installs
    }

    private func externalInstall(of helper: ManagedHelperKind) async -> ExistingHelperInstall? {
        let binaryURL = externalHelperURL(for: helper)
        let processResult = await runner.run(.init("/usr/bin/pgrep", ["-x", helper.executableName], timeout: 1.0))
        let running = processResult.isSuccess
        let homebrewAgent = homebrewLaunchAgentURL(for: helper)
        let externalAgents = externalLaunchAgentURLs(for: helper)
        let source: ExistingHelperInstallSource
        if homebrewAgent != nil || isHomebrewPath(binaryURL?.path) {
            source = .homebrew
        } else if !externalAgents.isEmpty {
            source = .launchAgent
        } else {
            source = .binaryOnly
        }

        guard binaryURL != nil || running || homebrewAgent != nil || !externalAgents.isEmpty else { return nil }

        return ExistingHelperInstall(
            helper: helper,
            binaryPath: binaryURL?.path,
            runningExternally: running,
            source: source,
            launchAgentPaths: externalAgents.map(\.path)
        )
    }

    /// Stops one helper the user ran, and keeps it from starting at the next login.
    func stopExternalHelper(_ helper: ManagedHelperKind) async -> [CommandLogEntry] {
        guard let install = await externalInstall(of: helper) else { return [] }
        return await stopExternalHelperServices([install]).logs
    }

    func installBundledHelpersReplacingExternalServices(
        bundle: Bundle = .main,
        helpersInUse: [ManagedHelperKind]
    ) async -> ManagedHelperOperationResult {
        let existingInstalls = await detectExistingExternalHelpers()
        let stopped = await stopExternalHelperServices(existingInstalls)
        let installResult = await installBundledHelpers(
            bundle: bundle,
            startServicesAfterInstall: true,
            helpersInUse: helpersInUse
        )
        let successMessage: String?
        if installResult.errorMessage == nil, stopped.movedLaunchAgents > 0 {
            successMessage = "Stopped the tools you used before, moved the files that started them at login to TilePilot's Backups folder, and installed TilePilot's copy of yabai."
        } else if installResult.errorMessage == nil, !existingInstalls.isEmpty {
            successMessage = "Stopped the tools you used before and installed TilePilot's copy of yabai."
        } else {
            successMessage = installResult.successMessage
        }

        return ManagedHelperOperationResult(
            installState: installResult.installState,
            commandLogs: stopped.logs + installResult.commandLogs,
            successMessage: successMessage,
            errorMessage: installResult.errorMessage
        )
    }

    func startManagedServices(_ helpers: [ManagedHelperKind]) async -> ManagedHelperOperationResult {
        let names = helpers.map(\.displayName).joined(separator: " and ")
        do {
            try ensureManagedDirectories()
            let activation = try await installOrUpdateLaunchAgents(for: helpers)
            let previous = loadInstallState()
            let installState = ManagedHelperInstallState(
                updatedAt: Date(),
                helpers: previous?.helpers ?? [],
                launchAgentsInstalled: true,
                servicesBootstrapped: activation.servicesBootstrapped
            )
            try writeInstallState(installState)
            return ManagedHelperOperationResult(
                installState: installState,
                commandLogs: activation.commandLogs,
                successMessage: installState.servicesBootstrapped ? "Started \(names)." : nil,
                errorMessage: installState.servicesBootstrapped ? nil : "TilePilot could not start \(names). macOS may require Accessibility approval for the helper named in the system prompt; approve that entry, then try again."
            )
        } catch {
            return ManagedHelperOperationResult(
                installState: loadInstallState(),
                commandLogs: [],
                successMessage: nil,
                errorMessage: "TilePilot could not start \(names): \(error.localizedDescription)"
            )
        }
    }

    /// Stops a managed helper and keeps it from starting at the next login.
    func stopManagedService(_ helper: ManagedHelperKind) async -> [CommandLogEntry] {
        let result = await runner.run(
            .init("/bin/launchctl", ["bootout", "\(launchctlDomain())/\(helper.launchAgentLabel)"], timeout: 3.0)
        )
        try? FileManager.default.removeItem(at: launchAgentURL(for: helper))
        return [makeLog(from: result)]
    }

    func hasLaunchAgent(for helper: ManagedHelperKind) -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL(for: helper).path)
    }

    // MARK: - Commands for shortcuts and scripts

    /// Puts TilePilot's own commands first on the path of shortcuts.
    func installCommands(bundle: Bundle = .main) {
        installYabaiCommand()
        // A shortcut can press other keys with "skhd -k", which skhd.zig does as well.
        guard let program = bundledHelperURL(for: .shortcutListener, bundle: bundle) else { return }
        let link = commandsDirectory().appendingPathComponent(program.lastPathComponent)
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == program.path { return }
        try? FileManager.default.removeItem(at: link)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: program)
    }

    /// This "yabai" passes everything to yabai while yabai runs, and hands commands and queries to
    /// TilePilot while it doesn't, so shortcuts and scripts written for yabai keep working either way.
    private func installYabaiCommand() {
        let url = commandsDirectory().appendingPathComponent("yabai")
        let script = YabaiCommandScript.text(
            managedPath: managedHelperURL(for: .yabai).path,
            socketPath: commandSocketURL.path
        )
        if (try? String(contentsOf: url, encoding: .utf8)) == script { return }
        do {
            try FileManager.default.createDirectory(at: commandsDirectory(), withIntermediateDirectories: true)
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: url)
        }
    }

    var commandSocketURL: URL { commandsDirectory().appendingPathComponent("tilepilot.socket") }

    // MARK: - Shortcuts

    var shortcutHelperConfigURL: URL { managedStateDirectory().appendingPathComponent("skhdrc") }
    var shortcutLogURL: URL { managedLogsDirectory().appendingPathComponent("shortcuts.log") }

    /// Whether the program TilePilot 0.4 kept running for shortcuts is still here.
    var hasOldShortcutHelper: Bool {
        hasLaunchAgent(for: .shortcutListener) || FileManager.default.fileExists(atPath: managedHelperURL(for: .shortcutListener).path)
    }

    /// Stops that program and removes it with its logs.
    func removeOldShortcutHelper() async -> [CommandLogEntry] {
        let program = managedHelperURL(for: .shortcutListener)
        var logs = await stopManagedService(.shortcutListener)
        logs.append(makeLog(from: await runner.run(.init("/usr/bin/pkill", ["-f", program.path], timeout: 2.0))))
        for url in [program, helperOutputLogURL(for: .shortcutListener), helperErrorLogURL(for: .shortcutListener)] {
            try? FileManager.default.removeItem(at: url)
        }
        if let state = loadInstallState() {
            try? writeInstallState(ManagedHelperInstallState(
                updatedAt: Date(),
                helpers: state.helpers.filter { ManagedHelperKind.services.contains($0.helper) },
                launchAgentsInstalled: state.launchAgentsInstalled,
                servicesBootstrapped: state.servicesBootstrapped
            ))
        }
        return logs
    }

    /// The setup item for a helper binary, plus which copy runs and how it compares with the bundled one.
    func binaryStatus(for helper: ManagedHelperKind, bundle: Bundle = .main) async -> (item: SetupCheckItem, usage: HelperBinaryUsage?) {
        let result = await runner.run(helperCommand(helper, arguments: ["--version"], timeout: 1.5))
        if result.isSuccess {
            let version = cleanedLine(from: result.stdout) ?? "Detected"
            let source = sourceLabel(for: helper)
            let item = SetupCheckItem(id: "\(helper.rawValue)-binary", title: helper.displayName, state: .installed, detail: "\(version) (\(source))")
            let usage = resolvedHelperURL(for: helper).map { url in
                HelperBinaryUsage(
                    helper: helper,
                    path: url.path,
                    versionOutput: cleanedLine(from: result.stdout),
                    isManaged: url.path == managedHelperURL(for: helper).path,
                    bundledVersion: bundledHelperURL(for: helper, bundle: bundle) == nil
                        ? nil
                        : bundledManifest(bundle: bundle)?.helpers.first { $0.helper == helper }?.version
                )
            }
            return (item, usage)
        }
        return (SetupCheckItem(id: "\(helper.rawValue)-binary", title: helper.displayName, state: .missing, detail: "\(helper.displayName) is not installed yet."), nil)
    }

    func serviceStatusItem(for helper: ManagedHelperKind) async -> SetupCheckItem {
        let processResult = await runner.run(.init("/usr/bin/pgrep", ["-x", helper.executableName], timeout: 1.0))
        let plistURL = launchAgentURL(for: helper)
        let hasLaunchAgent = FileManager.default.fileExists(atPath: plistURL.path)
        let hasManagedBinary = FileManager.default.isExecutableFile(atPath: managedHelperURL(for: helper).path)
        if processResult.isSuccess {
            let detail = hasLaunchAgent ? "Running from TilePilot-managed LaunchAgent." : "Running from an external install."
            return SetupCheckItem(id: "helper-service-\(helper.rawValue)", title: "\(helper.displayName) service", state: .installed, detail: detail)
        }
        if hasLaunchAgent {
            return SetupCheckItem(id: "helper-service-\(helper.rawValue)", title: "\(helper.displayName) service", state: .warning, detail: "Installed but not running.")
        }
        if hasManagedBinary {
            return SetupCheckItem(
                id: "helper-service-\(helper.rawValue)",
                title: "\(helper.displayName) service",
                state: .warning,
                detail: "Installed by TilePilot but not started yet. Start it when you are ready for any macOS permission prompt."
            )
        }
        return SetupCheckItem(id: "helper-service-\(helper.rawValue)", title: "\(helper.displayName) service", state: .missing, detail: "Not running yet.")
    }

    func bundledHelpersAvailable(bundle: Bundle = .main) -> Bool {
        guard let manifest = bundledManifest(bundle: bundle) else { return false }
        return manifest.helpers.allSatisfy { bundledHelperURL(for: $0.helper, bundle: bundle) != nil }
    }

    /// Current error-log sizes. Pass them to `helperErrorLogText(for:since:)` to read only
    /// what a helper wrote after this point.
    func helperErrorLogMarks() -> [ManagedHelperKind: UInt64] {
        var marks: [ManagedHelperKind: UInt64] = [:]
        for helper in ManagedHelperKind.services {
            let attributes = try? FileManager.default.attributesOfItem(atPath: helperErrorLogURL(for: helper).path)
            marks[helper] = (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
        }
        return marks
    }

    func helperErrorLogText(for helper: ManagedHelperKind, since mark: UInt64?, maxBytes: UInt64 = 16_384) -> String {
        guard let handle = try? FileHandle(forReadingFrom: helperErrorLogURL(for: helper)) else { return "" }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return "" }
        var start = mark ?? 0
        if start > size {
            // The log was replaced since the mark was taken.
            start = 0
        }
        if size - start > maxBytes {
            start = size - maxBytes
        }
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.readToEnd() else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    func managedHelpersNeedUpgrade(bundle: Bundle = .main, currentState: ManagedHelperInstallState? = nil) -> Bool {
        guard let manifest = bundledManifest(bundle: bundle) else { return false }
        let state = currentState ?? loadInstallState()
        guard let state, !state.helpers.isEmpty else { return false }

        for definition in manifest.helpers where ManagedHelperKind.services.contains(definition.helper) {
            guard let installed = state.helpers.first(where: { $0.helper == definition.helper }) else {
                return true
            }
            guard installed.version == definition.version,
                  installed.architecture == definition.architecture,
                  installed.sourceChecksumSHA256 == definition.checksumSHA256,
                  installed.installedPath == managedHelperURL(for: definition.helper).path,
                  FileManager.default.isExecutableFile(atPath: installed.installedPath) else {
                return true
            }
        }

        return false
    }

    func managedLaunchAgentsRequirePromptLoopRepair() -> Bool {
        ManagedHelperKind.services.contains { helper in
            let url = launchAgentURL(for: helper)
            guard let data = try? Data(contentsOf: url) else { return false }
            return ManagedHelperLaunchPolicy.requiresPromptLoopRepair(plistData: data)
        }
    }

    /// Starts a managed helper's loaded LaunchAgent if the helper isn't running. Without `-k`,
    /// kickstart leaves a running helper alone.
    func startManagedServiceIfStopped(_ helper: ManagedHelperKind) async -> CommandResult {
        await runner.run(
            .init("/bin/launchctl", ["kickstart", "\(launchctlDomain())/\(helper.launchAgentLabel)"], timeout: 2.0)
        )
    }

    /// Starts the managed helpers that aren't running and leaves running ones alone, so a check
    /// that wrongly reads a running helper as stopped costs nothing. Only when launchd doesn't
    /// know a helper's LaunchAgent does it fall back to loading them all.
    func startStoppedManagedServices(_ helpers: [ManagedHelperKind]) async -> ManagedHelperOperationResult {
        var logs: [CommandLogEntry] = []
        for helper in helpers {
            let result = await startManagedServiceIfStopped(helper)
            logs.append(makeLog(from: result))
            guard result.isSuccess else {
                let fullStart = await startManagedServices(helpers)
                return ManagedHelperOperationResult(
                    installState: fullStart.installState,
                    commandLogs: logs + fullStart.commandLogs,
                    successMessage: fullStart.successMessage,
                    errorMessage: fullStart.errorMessage
                )
            }
        }
        return ManagedHelperOperationResult(
            installState: loadInstallState(),
            commandLogs: logs,
            successMessage: "Started \(helpers.map(\.displayName).joined(separator: " and ")).",
            errorMessage: nil
        )
    }

    func repairPromptLoopingLaunchAgentsIfNeeded(
        allowServiceStart: Bool,
        helpersInUse: [ManagedHelperKind]
    ) async -> ManagedHelperOperationResult? {
        guard managedLaunchAgentsRequirePromptLoopRepair() else { return nil }

        if allowServiceStart {
            let result = await startManagedServices(helpersInUse)
            return ManagedHelperOperationResult(
                installState: result.installState,
                commandLogs: result.commandLogs,
                successMessage: result.errorMessage == nil
                    ? "Updated helper startup to prevent repeated permission prompts."
                    : nil,
                errorMessage: result.errorMessage
            )
        }

        var logs: [CommandLogEntry] = []
        let domain = launchctlDomain()
        for helper in ManagedHelperKind.allCases {
            let plistURL = launchAgentURL(for: helper)
            guard FileManager.default.fileExists(atPath: plistURL.path) else { continue }

            let result = await runner.run(
                .init("/bin/launchctl", ["bootout", "\(domain)/\(helper.launchAgentLabel)"], timeout: 2.0)
            )
            logs.append(makeLog(from: result))
            try? FileManager.default.removeItem(at: plistURL)
        }

        let previous = loadInstallState()
        let installState = ManagedHelperInstallState(
            updatedAt: Date(),
            helpers: previous?.helpers ?? [],
            launchAgentsInstalled: false,
            servicesBootstrapped: false
        )
        do {
            try ensureManagedDirectories()
            try writeInstallState(installState)
            return ManagedHelperOperationResult(
                installState: installState,
                commandLogs: logs,
                successMessage: "Stopped an old helper restart loop.",
                errorMessage: nil
            )
        } catch {
            return ManagedHelperOperationResult(
                installState: previous,
                commandLogs: logs,
                successMessage: nil,
                errorMessage: "TilePilot could not remove an old helper restart loop: \(error.localizedDescription)"
            )
        }
    }

    private func externalHelperURL(for helper: ManagedHelperKind) -> URL? {
        let envPath = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        for directory in uniquePathComponents(from: systemFallbackSearchPaths + envPath) {
            let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(helper.executableName)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private func sourceLabel(for helper: ManagedHelperKind) -> String {
        if FileManager.default.isExecutableFile(atPath: managedHelperURL(for: helper).path) {
            return "managed"
        }
        if let external = externalHelperURL(for: helper) {
            return external.path
        }
        return "missing"
    }

    private func bundledManifestURL(bundle: Bundle) -> URL? {
        bundle.resourceURL?
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("helper-manifest.json")
    }

    private func managedSupportDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TilePilot", isDirectory: true)
    }

    private func managedBinDirectory() -> URL {
        managedSupportDirectory().appendingPathComponent("bin", isDirectory: true)
    }

    private func commandsDirectory() -> URL {
        managedSupportDirectory().appendingPathComponent("commands", isDirectory: true)
    }

    private func managedStateDirectory() -> URL {
        managedSupportDirectory().appendingPathComponent("Helpers", isDirectory: true)
    }

    private func managedLogsDirectory() -> URL {
        managedSupportDirectory().appendingPathComponent("Logs", isDirectory: true)
    }

    private func helperOutputLogURL(for helper: ManagedHelperKind) -> URL {
        managedLogsDirectory().appendingPathComponent("\(helper.rawValue).stdout.log")
    }

    private func helperErrorLogURL(for helper: ManagedHelperKind) -> URL {
        managedLogsDirectory().appendingPathComponent("\(helper.rawValue).stderr.log")
    }

    private func installStateURL() -> URL {
        managedStateDirectory().appendingPathComponent("managed-helper-install-state.json")
    }

    private func launchAgentURL(for helper: ManagedHelperKind) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(helper.launchAgentLabel).plist")
    }

    private func homebrewLaunchAgentURL(for helper: ManagedHelperKind) -> URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("homebrew.mxcl.\(helper.executableName).plist")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// LaunchAgents outside TilePilot that start this helper, matched by the program they run.
    private func externalLaunchAgentURLs(for helper: ManagedHelperKind) -> [URL] {
        let launchAgentsDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(at: launchAgentsDirectory, includingPropertiesForKeys: nil) else {
            return []
        }

        return entries.filter { url in
            let name = url.lastPathComponent.lowercased()
            guard name.hasSuffix(".plist"), !name.hasPrefix("com.klode.tilepilot."),
                  let data = try? Data(contentsOf: url) else {
                return false
            }
            return ExternalHelperLaunchAgent.starts(helper, plistData: data)
        }
    }

    private func ensureManagedDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: managedBinDirectory(), withIntermediateDirectories: true)
        try fm.createDirectory(at: managedStateDirectory(), withIntermediateDirectories: true)
        try fm.createDirectory(at: managedLogsDirectory(), withIntermediateDirectories: true)
        try fm.createDirectory(
            at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    private func copyExecutableAtomically(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let tempURL = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        if fm.fileExists(atPath: tempURL.path) {
            try? fm.removeItem(at: tempURL)
        }
        try fm.copyItem(at: source, to: tempURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempURL.path)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempURL, to: destination)
    }

    private func installOrUpdateLaunchAgents(for helpers: [ManagedHelperKind]) async throws -> ManagedHelperLaunchAgentActivationResult {
        installYabaiCommand()
        for helper in helpers {
            try launchAgentPlist(for: helper).write(to: launchAgentURL(for: helper), atomically: true, encoding: .utf8)
        }
        var logs: [CommandLogEntry] = []
        var servicesBootstrapped = true
        for helper in helpers {
            let plistPath = launchAgentURL(for: helper).path
            let domain = launchctlDomain()
            let argumentSets = ManagedHelperLaunchPolicy.activationArguments(
                domain: domain,
                label: helper.launchAgentLabel,
                plistPath: plistPath
            )
            for arguments in argumentSets {
                let command = ShellCommand("/bin/launchctl", arguments, timeout: 2.0)
                let result = await runner.run(command)
                logs.append(makeLog(from: result))
                if arguments.first == "bootstrap", !result.isSuccess {
                    servicesBootstrapped = false
                }
            }
        }
        return ManagedHelperLaunchAgentActivationResult(
            commandLogs: logs,
            servicesBootstrapped: servicesBootstrapped
        )
    }

    private func shouldBootstrapManagedServicesAfterInstall(previousState: ManagedHelperInstallState?) -> Bool {
        if previousState?.launchAgentsInstalled == true {
            return true
        }
        return ManagedHelperKind.services.contains { helper in
            FileManager.default.fileExists(atPath: launchAgentURL(for: helper).path)
        }
    }

    func launchAgentPlist(for helper: ManagedHelperKind) -> String {
        let executablePath = managedHelperURL(for: helper).path
        let stdoutPath = helperOutputLogURL(for: helper).path
        let stderrPath = helperErrorLogURL(for: helper).path
        let workingDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        let path = environmentWithManagedHelpers(for: helper)["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(helper.launchAgentLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscaped(executablePath))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>WorkingDirectory</key>
            <string>\(xmlEscaped(workingDirectory))</string>
            <key>EnvironmentVariables</key>
            <dict>
                <key>PATH</key>
                <string>\(xmlEscaped(path))</string>
            </dict>
            <key>StandardOutPath</key>
            <string>\(xmlEscaped(stdoutPath))</string>
            <key>StandardErrorPath</key>
            <string>\(xmlEscaped(stderrPath))</string>
        </dict>
        </plist>
        """
    }

    private func launchctlDomain() -> String {
        "gui/\(getuid())"
    }

    /// Stops external helpers and moves their LaunchAgent files to Backups, so they don't start again at login.
    private func stopExternalHelperServices(_ installs: [ExistingHelperInstall]) async -> (logs: [CommandLogEntry], movedLaunchAgents: Int) {
        var logs: [CommandLogEntry] = []
        var movedLaunchAgents = 0
        let domain = launchctlDomain()
        let backupDirectory = managedSupportDirectory()
            .appendingPathComponent("Backups/LaunchAgents", isDirectory: true)

        for install in installs {
            if install.source == .homebrew {
                let brewStop = await runner.run(.init("/usr/bin/env", ["brew", "services", "stop", install.helper.executableName], timeout: 12.0))
                logs.append(makeLog(from: brewStop))
            }

            for launchAgentPath in install.launchAgentPaths {
                let bootout = await runner.run(.init("/bin/launchctl", ["bootout", domain, launchAgentPath], timeout: 3.0))
                if bootout.errorType != .none {
                    logs.append(makeLog(from: CommandResult(command: bootout.command, startedAt: bootout.startedAt, endedAt: bootout.endedAt, exitStatus: 0, stdout: bootout.stdout, stderr: "", errorType: .none)))
                } else {
                    logs.append(makeLog(from: bootout))
                }

                // brew services stop already removes its own file.
                guard FileManager.default.fileExists(atPath: launchAgentPath) else { continue }
                try? FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
                let destination = ExternalHelperLaunchAgent.backupURL(
                    for: URL(fileURLWithPath: launchAgentPath),
                    in: backupDirectory,
                    date: Date()
                ) { FileManager.default.fileExists(atPath: $0.path) }
                let move = await runner.run(.init("/bin/mv", [launchAgentPath, destination.path], timeout: 2.0))
                logs.append(makeLog(from: move))
                if move.isSuccess {
                    movedLaunchAgents += 1
                }
            }

            let kill = await runner.run(.init("/usr/bin/pkill", ["-x", install.helper.executableName], timeout: 2.0))
            if kill.errorType != .none {
                logs.append(makeLog(from: CommandResult(command: kill.command, startedAt: kill.startedAt, endedAt: kill.endedAt, exitStatus: 0, stdout: kill.stdout, stderr: "", errorType: .none)))
            } else {
                logs.append(makeLog(from: kill))
            }
        }

        return (logs, movedLaunchAgents)
    }

    private func writeInstallState(_ state: ManagedHelperInstallState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: installStateURL(), options: .atomic)
    }

    private func cleanedLine(from output: String) -> String? {
        output
            .split(separator: "\n")
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeLog(from result: CommandResult) -> CommandLogEntry {
        CommandLogEntry(
            id: UUID(),
            command: result.command,
            startedAt: result.startedAt,
            endedAt: result.endedAt,
            durationMs: result.durationMs,
            exitStatus: result.exitStatus,
            stdoutSnippet: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160).description,
            stderrSnippet: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160).description,
            errorType: result.errorType
        )
    }

    private func xmlEscaped(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private func uniquePathComponents(from parts: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in parts {
            for piece in raw.split(separator: ":").map(String.init) {
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
                seen.insert(trimmed)
                result.append(trimmed)
            }
        }
        return result
    }

    private func isHomebrewPath(_ path: String?) -> Bool {
        guard let path else { return false }
        return path.hasPrefix("/opt/homebrew/") || path.hasPrefix("/usr/local/")
    }
}

func yabaiCommand(_ arguments: [String], timeout: TimeInterval = 2.0) -> ShellCommand {
    ManagedHelperService.shared.helperCommand(.yabai, arguments: arguments, timeout: timeout)
}
