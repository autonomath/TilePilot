import AppKit

/// Keep the split alive while its window is away. Removing the last window collapses a BSP
/// leaf, and toggling float a second time would then insert it at an unrelated split.
@MainActor
final class SoloTileReservation {
    private struct Entry: Decodable {
        struct Frame: Decodable {
            let x, y, w, h: Double
            var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
        }
        let id, pid, space: Int
        let frame: Frame
        let floating, minimized, hidden, fullscreen: Bool
        enum CodingKeys: String, CodingKey {
            case id, pid, space, frame
            case floating = "is-floating", minimized = "is-minimized", hidden = "is-hidden", fullscreen = "is-native-fullscreen"
        }
    }

    private let process = Process()
    private let lifetime = Pipe()
    private let runner = CommandRunner()
    private let target: WindowState
    private var slotID: Int?

    init(window: WindowState) {
        target = window
    }

    private func run(_ args: [String]) async -> CommandResult {
        await runner.run(yabaiCommand(["-m"] + args, timeout: 1.0))
    }

    private func pair() async -> (window: Entry, slot: Entry)? {
        let properties = "id,pid,space,frame,is-floating,is-minimized,is-hidden,is-native-fullscreen"
        let result = await run(["query", "--windows", properties, "--space", String(target.space)])
        guard result.isSuccess,
              let list = try? JSONDecoder().decode([Entry].self, from: Data(result.stdout.utf8)),
              let window = list.first(where: { $0.id == target.id && $0.pid == target.pid }),
              let slot = list.first(where: { $0.pid == process.processIdentifier }),
              slotID == nil || slotID == slot.id, !window.minimized, !window.hidden, !window.fullscreen,
              window.space == target.space, slot.space == target.space else { return nil }
        return (window, slot)
    }

    /// Start floating even on auto-tiled desktops. The rule is unique to this one window and
    /// never touches the config file. Close the pipe on every failure as well as normal exit.
    func reserve(on screen: NSScreen, frame: CGRect) async -> Bool {
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TilePilotSlot")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return false }
        let label = "TilePilotSlot-" + UUID().uuidString
        let rule = await run(["rule", "--add", "--one-shot", "label=\(label)", "app=^TilePilotSlot$", "title=^\(label)$", "manage=off"])
        guard rule.isSuccess else { return false }
        process.executableURL = executable
        process.arguments = [label, String(Double(screen.frame.midX)), String(Double(screen.frame.midY))]
        process.standardInput = lifetime
        do {
            try process.run()
        } catch {
            _ = await run(["rule", "--remove", "label=\(label)"])
            return false
        }
        let deadline = ContinuousClock.now + .seconds(1)
        while process.isRunning && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(35))
            if let (window, slot) = await pair(), slot.floating, !window.floating {
                slotID = slot.id
                break
            }
        }
        // Already consumed on a normal launch. Remove a rule still present after a failed match.
        _ = await run(["rule", "--remove", "label=\(label)"])
        guard let slotID, process.isRunning,
              await run(["window", String(target.id), "--stack", String(slotID)]).isSuccess else {
            close()
            return false
        }
        // Wait for yabai to finish placing the placeholder before releasing the real window.
        var reserved = false
        for _ in 0..<4 {
            guard let (window, slot) = await pair(), !window.floating, !slot.floating else { break }
            if SoloWindowPlanner.sameTile(frame, slot.frame.rect) && SoloWindowPlanner.sameTile(frame, window.frame.rect) {
                reserved = true
                break
            }
            try? await Task.sleep(for: .milliseconds(35))
        }
        guard reserved else { close(); return false }
        let result = await run(["window", String(target.id), "--toggle", "float"])
        let detached = await pair()?.window.floating ?? result.isSuccess
        if !detached { close() }
        return detached
    }

    func restore() async -> Bool {
        defer { close() }
        guard process.isRunning, let (window, slot) = await pair(),
              window.floating, !slot.floating else { return false }
        let actual = await Task.detached(priority: .userInitiated) { [target] in
            AccessibilityWindowFrames.frames(windowIDsByPID: [target.pid: [target.id]])[target.id]
        }.value
        guard let actual, SoloWindowPlanner.sameSize(actual.size, slot.frame.rect.size),
              SoloWindowPlanner.sameSize(window.frame.rect.size, slot.frame.rect.size) else { return false }
        // Never force a manually resized window into a differently sized slot.
        guard await run(["window", String(slot.id), "--stack", String(window.id)]).isSuccess,
              let restored = await pair() else { return false }
        return !restored.window.floating
    }

    private func close() {
        try? lifetime.fileHandleForWriting.close()
    }
}
