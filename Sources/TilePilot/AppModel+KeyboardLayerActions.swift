import AppKit
import Foundation

@MainActor
extension AppModel {
    /// Says in the Keyboard Layers tab and on screen that a key's action needs changing.
    func reportKeyWithoutAction(_ message: String) {
        keyboardLayerMessage = message
        showWhyNothingHappened(message)
    }

    /// Why a built-in action can't run right now, or nil when it can.
    func keyboardLayerUnmetNote(_ requirement: KeyboardLayerRequirement) -> String? {
        switch requirement {
        case .none: return nil
        case .windowControl: return canControlWindows ? nil : "Needs Accessibility access for TilePilot"
        case .tiling: return desktopTilingEnabled(spaceIndex: activeDesktopIndex ?? 0) == true ? nil : "Needs a tiled desktop"
        }
    }

    func runKeyboardLayerBuiltIn(id: String, title: String) async {
        guard let builtIn = KeyboardLayerActionCatalog.builtIn(id: id) else {
            reportKeyWithoutAction("“\(title)” no longer exists. Choose another action for that key.")
            return
        }
        if let note = keyboardLayerUnmetNote(builtIn.requirement) {
            reportFailure("\(builtIn.title) didn’t work: \(note).")
            return
        }
        // A key press is user-initiated: keep App Nap from slowing it down several-fold.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Keyboard layer")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        switch builtIn.work {
        case .windowCommand(let arguments):
            _ = await runKeyboardLayerCommand(arguments, title: builtIn.title)
        case .snap(let slot):
            await snapFocusedWindow(to: slot, title: builtIn.title)
        case .goToDesktop(let index):
            focusDesktop(index: index)
        case .moveToDesktop(let space):
            _ = await runKeyboardLayerCommand(["window", "--space", space, "--focus"], title: builtIn.title)
        case .keys(let chords):
            for (index, chord) in chords.enumerated() {
                if index > 0 { try? await Task.sleep(for: .milliseconds(200)) }
                keyboardLayerEventTap.send(chord)
            }
        case .systemKey(let key):
            Self.postSystemKey(key)
        case .overview(let missionControlArgument):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = missionControlArgument.map { [$0] } ?? []
            openKeyboardLayerApplication(URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration, title: builtIn.title)
        case .openSystemApp(let path):
            openKeyboardLayerApplication(URL(fileURLWithPath: path), NSWorkspace.OpenConfiguration(), title: builtIn.title)
        case .process(let path, let arguments):
            let result = await doctorService.runSupportCommand(ShellCommand(path, arguments, timeout: 2))
            appendCommandLog(from: result)
            if !result.isSuccess { reportFailure(builtIn.title, result) }
        case .frontApp(let command):
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return }
            switch command {
            case .hide:
                app.hide()
            case .hideOthers:
                for other in NSWorkspace.shared.runningApplications
                where other.activationPolicy == .regular && other.processIdentifier != app.processIdentifier {
                    other.hide()
                }
            case .quit:
                app.terminate()
            }
        }
    }

    private func runKeyboardLayerCommand(_ arguments: [String], title: String) async -> Bool {
        let result = await runWindowCommand(arguments)
        if !result.isSuccess { reportFailure(title, result) }
        return result.isSuccess
    }

    /// Floats the focused window if it's tiled, then places it in `slot` of its Work Area (the
    /// visible screen when there's none), the same way Fill Work Area does.
    private func snapFocusedWindow(to slot: CGRect?, title: String) async {
        await refreshLiveState()
        guard let snapshot = workAreaSnapshot, snapshot.source == .live,
              let window = snapshot.windows.first(where: \.focused) else {
            reportFailure("\(title) didn’t work: no focused window.")
            return
        }
        if window.isNativeFullscreen {
            reportFailure("\(window.app) is in full screen. Exit full screen first.")
            return
        }
        guard let display = snapshot.displays.first(where: { $0.id == window.display }) else {
            reportFailure("\(title) didn’t work: the window’s display is unavailable.")
            return
        }
        if isTiled(window, in: snapshot.spaces) {
            guard await runKeyboardLayerCommand(["window", String(window.id), "--toggle", "float"], title: title) else { return }
        }
        let area = resolvedWorkArea(for: display) ?? workAreaVisibleFrame(for: display) ?? workAreaDisplayFrame(for: display)
        let target = WorkAreaGeometry.snapFrame(slot: slot, windowSize: CGSize(width: window.frameW, height: window.frameH), area: area)
        // An app may keep its window larger than the slot. It has moved all the same.
        if !(await placeWindow(window, at: target.integral)) {
            reportFailure("\(title) didn’t work: \(window.app) didn’t move.")
        }
        Task { await self.refreshLiveState() }
    }

    private func openKeyboardLayerApplication(_ url: URL, _ configuration: NSWorkspace.OpenConfiguration, title: String) {
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            let message = "\(title) didn’t work: \(error.localizedDescription)"
            Task { @MainActor in self?.reportFailure(message) }
        }
    }

    /// Presses a media, sound, or brightness key (NX_KEYTYPE_*), as the keyboard's own keys do.
    private static func postSystemKey(_ key: Int32) {
        for state in [0xA, 0xB] { // key down, key up
            NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: Int(key) << 16 | state << 8,
                data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
