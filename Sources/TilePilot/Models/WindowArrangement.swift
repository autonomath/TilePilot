import CoreGraphics
import Foundation

/// How a desktop was before something arranged its windows, for Undo.
struct WindowArrangement: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        let id: Int
        /// The desktop it was on, by macOS's own name.
        let desktop: UInt64
        let frame: CGRect
        let isTiled: Bool
        let isMinimized: Bool
    }

    /// What Work Sets and the window picker leave on a desktop besides its windows.
    struct Surroundings: Equatable, Sendable {
        var workSetID: UUID?
        /// The colors of the backdrops that show.
        var workSetBackdrop: OverlayAccentColor?
        var pickerBackdrop: OverlayAccentColor?
        /// What a tiled Work Set gives back once it ends.
        var borrowedLayout: String?
    }

    /// What arranged them, as in "Undo Floating Grid".
    let name: String
    let desktop: UInt64
    /// The display it was on. Once that has moved, changed size, or gone, the frames mean nothing.
    let display: CGRect
    let layout: String
    /// The windows of all desktops, front to back.
    let windows: [Window]
    let surroundings: Surroundings
    /// Windows behind the backdrop, front to back.
    let behindBackdrop: [Int]
    /// Nil on a floating desktop.
    let tileRoom: TileRoom?
    /// Windows that were taken from another desktop or out of the Dock. Only these go back there: one
    /// that someone has moved or minimized since then stays where it is.
    var fetched: Set<Int> = []

    /// Nil when nobody can tell where the windows are, as in Mission Control and Show Desktop.
    init?(
        _ name: String, desktop index: Int, in state: LiveStateService.State, surroundings: Surroundings = .init(),
        behindBackdrop: [Int] = [], tileRoom: TileRoom? = nil
    ) {
        guard !state.windowServerLooksTransformed,
              let space = state.spaces.first(where: { $0.index == index }), let desktop = space.macOSID,
              let display = state.displays.first(where: { $0.id == space.displayId }) else {
            return nil
        }
        self.name = name
        self.desktop = desktop
        self.display = CGRect(x: display.frameX, y: display.frameY, width: display.frameW, height: display.frameH)
        layout = Self.layout(of: space)
        windows = Self.frontToBack(state.windows.filter { !$0.isHidden }).compactMap { Self.window($0, in: state) }
        self.surroundings = surroundings
        self.behindBackdrop = behindBackdrop
        self.tileRoom = tileRoom
    }

    /// Notes which windows are on this desktop now that weren't before.
    mutating func noteFetched(_ state: LiveStateService.State) {
        let here = Set(state.windows.compactMap { Self.window($0, in: state) }.filter(isHere).map(\.id))
        fetched = Set(windows.filter { here.contains($0.id) && !isHere($0) }.map(\.id))
    }

    /// The windows Undo puts back, front to back, as they were and as they are.
    func windows(in state: LiveStateService.State) -> [(was: Window, now: WindowState)] {
        let now = Dictionary(state.windows.map { ($0.id, $0) }) { one, _ in one }
        return windows.compactMap { was in
            guard let now = now[was.id], !now.isHidden, let window = Self.window(now, in: state) else { return nil }
            let (wasHere, isHere) = (isHere(was), isHere(window))
            // Someone may have moved a fetched window on. Redo fetches it from wherever it is.
            return wasHere && isHere || fetched.contains(was.id) && (wasHere || isHere) ? (was, now) : nil
        }
    }

    /// The windows that had a tile here, front to back.
    var tiles: [Window] { windows.filter { $0.isTiled && isHere($0) } }

    /// Whether everything is like this now. Windows that are gone don't count.
    func matches(_ state: LiveStateService.State, surroundings: Surroundings) -> Bool {
        guard let space = state.spaces.first(where: { $0.macOSID == desktop }),
              Self.layout(of: space) == layout, surroundings == self.surroundings else { return false }
        let windows = windows(in: state)
        return windows.allSatisfy { was, now in
            guard let now = Self.window(now, in: state) else { return true }
            return now.desktop == was.desktop && now.isTiled == was.isTiled && now.isMinimized == was.isMinimized
                && WindowControl.isClose(now.frame, was.frame, tolerance: 1)
        } && coverEachOther(windows.map(\.was).filter(isHere), as: Self.frontToBack(state.windows).map(\.id))
    }

    /// Whether the same windows cover the same others. Which of two that lie side by side is in front
    /// makes no difference.
    private func coverEachOther(_ windows: [Window], as order: [Int]) -> Bool {
        let places = Dictionary(order.enumerated().map { ($0.element, $0.offset) }) { one, _ in one }
        return windows.indices.allSatisfy { index in
            windows[(index + 1)...].allSatisfy { behind in
                let shared = windows[index].frame.intersection(behind.frame)
                return shared.width <= 8 || shared.height <= 8 || (places[windows[index].id] ?? 0) < (places[behind.id] ?? .max)
            }
        }
    }

    private func isHere(_ window: Window) -> Bool { window.desktop == desktop && !window.isMinimized }

    private static func frontToBack(_ windows: [WindowState]) -> [WindowState] {
        windows.sorted { ($0.windowServerOrderIndex ?? .max, $0.id) < ($1.windowServerOrderIndex ?? .max, $1.id) }
    }

    private static func layout(of space: SpaceState) -> String { space.layout?.lowercased() ?? "float" }

    private static func window(_ window: WindowState, in state: LiveStateService.State) -> Window? {
        guard let space = state.spaces.first(where: { $0.index == window.space }), let desktop = space.macOSID else { return nil }
        return Window(
            id: window.id,
            desktop: desktop,
            frame: CGRect(x: window.frameX, y: window.frameY, width: window.frameW, height: window.frameH),
            isTiled: !window.floating && layout(of: space) != "float",
            isMinimized: window.isMinimized
        )
    }
}
