import ColorSync
import Foundation

/// Answers yabai's queries in yabai's own format, so scripts that read windows and desktops work
/// while yabai is off.
enum YabaiQueryAnswer {
    /// "arguments" is what follows "query". Nil means yabai would have refused it too.
    /// "marked" are the windows a script has set to tile.
    static func json(for arguments: [String], state: LiveStateService.State, marked: Set<Int> = []) -> String? {
        func window(_ window: WindowState) -> [String: Any] {
            self.window(window, isFloating: window.floating && !marked.contains(window.id))
        }
        guard let subject = arguments.first else { return nil }
        var rest = Array(arguments.dropFirst())
        // An optional list of the properties wanted. Extra ones do no harm.
        if let first = rest.first, !first.hasPrefix("--") { rest.removeFirst() }
        let selector = rest.first
        let number = rest.count > 1 ? Int(rest[1]) : nil
        guard rest.count < 2 || number != nil else { return nil }

        let focusedDesktop = state.spaces.first(where: \.focused)
        let desktop = number.map { number in state.spaces.first { $0.index == number } } ?? focusedDesktop
        let display = number.map { number in state.displays.first { $0.id == number } } ?? state.displays.first(where: \.focused)

        let answer: Any?
        switch (subject, selector) {
        case ("--windows", nil): answer = state.windows.map(window)
        case ("--windows", "--space"): answer = desktop.map { desktop in state.windows.filter { $0.space == desktop.index }.map(window) }
        case ("--windows", "--display"): answer = display.map { display in state.windows.filter { $0.display == display.id }.map(window) }
        case ("--windows", "--window"):
            answer = state.windows.first { number == nil ? $0.focused : $0.id == number }.map(window)
        case ("--spaces", nil): answer = state.spaces.map { space($0, in: state) }
        case ("--spaces", "--space"): answer = desktop.map { space($0, in: state) }
        case ("--spaces", "--display"):
            answer = display.map { display in state.spaces.filter { $0.displayId == display.id }.map { space($0, in: state) } }
        case ("--displays", nil): answer = state.displays.map { self.display($0, in: state) }
        case ("--displays", "--display"): answer = display.map { self.display($0, in: state) }
        default: answer = nil
        }
        guard let answer, let data = try? JSONSerialization.data(withJSONObject: answer, options: [.prettyPrinted, .sortedKeys]) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func frame(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> [String: Double] {
        ["x": x, "y": y, "w": width, "h": height]
    }

    private static func window(_ window: WindowState, isFloating: Bool) -> [String: Any] {
        [
            "id": window.id,
            "pid": window.pid,
            "app": window.app,
            "title": window.title,
            "frame": frame(window.frameX, window.frameY, window.frameW, window.frameH),
            "role": window.role,
            "subrole": window.subrole,
            "root-window": true,
            "display": window.display,
            "space": window.space,
            "level": 0,
            "sub-level": 0,
            "layer": "normal",
            "sub-layer": "normal",
            "opacity": 1,
            "split-type": "none",
            "split-child": "none",
            "stack-index": 0,
            "can-move": window.canMove,
            "can-resize": window.canResize,
            "has-focus": window.focused,
            "has-shadow": true,
            "has-ax-reference": window.hasAXReference,
            "has-parent-zoom": false,
            "has-fullscreen-zoom": false,
            "is-native-fullscreen": window.isNativeFullscreen,
            "is-visible": window.isVisible,
            "is-minimized": window.isMinimized,
            "is-hidden": window.isHidden,
            "is-floating": isFloating,
            "is-sticky": false,
            "is-grabbed": false,
            "scratchpad": "",
        ]
    }

    private static func space(_ space: SpaceState, in state: LiveStateService.State) -> [String: Any] {
        let windows = state.windows.filter { $0.space == space.index }.map(\.id)
        return [
            "id": space.macOSID ?? 0,
            "uuid": space.uuid ?? "",
            "index": space.index,
            "label": space.label ?? "",
            "type": space.layout ?? "float",
            "display": space.displayId,
            "windows": windows,
            "first-window": windows.first ?? 0,
            "last-window": windows.last ?? 0,
            "has-focus": space.focused,
            "is-visible": space.visible,
            "is-native-fullscreen": space.isFullScreen ?? false,
        ]
    }

    private static func display(_ display: DisplayState, in state: LiveStateService.State) -> [String: Any] {
        [
            "id": display.uuid.flatMap { CFUUIDCreateFromString(nil, $0 as CFString) }.map(CGDisplayGetDisplayIDFromUUID) ?? 0,
            "index": display.id,
            "uuid": display.uuid ?? "",
            "label": "",
            "frame": frame(display.frameX, display.frameY, display.frameW, display.frameH),
            "spaces": state.spaces.filter { $0.displayId == display.id }.map(\.index),
            "has-focus": display.focused,
        ]
    }
}
