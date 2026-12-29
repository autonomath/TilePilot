import AppKit

struct SoloWindowSettings: Codable, Equatable, Sendable {
    static let defaultsKey = "TilePilot.soloWindow"

    var color = OverlayAccentColor.workSetBackdropDefault
    var opacity = 1.0
    var allDisplays = false
    var peek = true
    var followFocus = true

    func shouldPeek(with flags: NSEvent.ModifierFlags) -> Bool {
        peek && flags.intersection([.control, .shift, .option, .command, .function]) == .option
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// A menu can take focus while it tracks the pointer. Keep the document's identity,
/// never its position, until the user chooses Solo Window.
struct SoloMenuTarget: Equatable, Sendable {
    let windowID: Int
    let pid: Int

    func resolve(in windows: [WindowState], spaces: [SpaceState]) -> WindowState? {
        guard let window = windows.first(where: { $0.id == windowID && $0.pid == pid }),
              SoloWindowPlanner.eligible(window),
              spaces.contains(where: { $0.index == window.space && $0.visible }) else { return nil }
        return window
    }
}

enum SoloWindowPlanner {
    static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }

    static func sameTile(_ frame: CGRect, _ slot: CGRect) -> Bool {
        sameSize(frame.size, slot.size) && abs(frame.minX - slot.minX) < 1 && abs(frame.minY - slot.minY) < 1
    }

    /// Return only an origin. Even a window larger than the Work Area keeps its size.
    /// Keep its title bar reachable when there's no way to fit vertically.
    static func origin(for size: CGSize, in area: CGRect) -> CGPoint {
        CGPoint(x: (area.midX - size.width / 2).rounded(),
                y: max(area.minY, (area.midY - size.height / 2).rounded()))
    }

    static func eligible(_ window: WindowState) -> Bool {
        window.isVisible && !window.isHidden && !window.isMinimized && !window.isNativeFullscreen
            && window.pid > 0 && window.id > 0 && window.hasWindowServerMatch
            && (window.role.isEmpty || window.role == "AXWindow")
            && (window.subrole.isEmpty || window.subrole == "AXStandardWindow")
    }

    /// A window without a yabai AX reference may never get its has-focus flag.
    /// A stale flag on the previous app must not win over the frontmost PID.
    static func focusedWindow(in windows: [WindowState], frontPID: Int, accessibilityID: Int? = nil) -> WindowState? {
        guard frontPID > 0 else { return nil }
        let appWindows = windows.filter { $0.pid == frontPID }
        if let accessibilityID {
            return appWindows.first { $0.id == accessibilityID }
        }
        if let focused = appWindows.first(where: \.focused) { return focused }
        // Without a focus ID, never guess between a document and a sibling or dialog.
        let visible = appWindows.filter { $0.hasWindowServerMatch && !$0.isHidden && !$0.isMinimized }
        guard visible.count == 1, let only = visible.first, !only.hasAXReference, eligible(only) else { return nil }
        return only
    }

    enum Decision: Equatable {
        case stay, leave, follow(Int)
    }

    static func decision(current: WindowState, windows: [WindowState], frontPID: Int, followFocus: Bool) -> Decision {
        guard let live = windows.first(where: { $0.id == current.id && $0.pid == current.pid }),
              eligible(live), live.display == current.display, live.space == current.space else { return .leave }
        guard let focused = focusedWindow(in: windows, frontPID: frontPID), focused.id != live.id else { return .stay }
        // A sheet, popover or save dialog is part of the current task.
        if focused.pid == live.pid && !eligible(focused) { return .stay }
        guard followFocus, focused.space == live.space, focused.display == live.display,
              eligible(focused) else { return .leave }
        return .follow(focused.id)
    }
}
