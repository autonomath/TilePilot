import AppKit
import CoreGraphics
import Foundation

struct LiveStatePollResult: Sendable {
    let timestamp: Date
    /// Nil only when the window server can't be read.
    let state: LiveStateService.State?
    let fallbackDisplays: [FallbackDisplayCount]
    let errorMessage: String?
}

/// Reads displays, desktops, and windows from macOS. yabai is asked only for what it alone knows,
/// which windows are tiled and how each desktop is laid out, and only while it is in use.
final class LiveStateService: @unchecked Sendable {
    struct State: Sendable, Equatable {
        var displays: [DisplayState]
        var spaces: [SpaceState]
        var windows: [WindowState]
        /// Mission Control, App Exposé, or Show Desktop is showing windows away from their real frames.
        var windowServerLooksTransformed = false
        var tilingIsLive = false
    }

    /// yabai's side of the picture. Everything floats without it.
    struct Tiling: Sendable, Equatable {
        /// Whether each window yabai controls is floating.
        var floatingByWindowID: [Int: Bool] = [:]
        var layoutByDesktop: [Int: String] = [:]
        var labelByDesktop: [Int: String] = [:]
    }

    struct Answers: Sendable {
        var attributes: [Int: WindowAttributeReader.Attributes] = [:]
        var focusedWindowID: Int?
    }

    private let runner = CommandRunner()
    private let queryTimeout: TimeInterval = 1.5
    private let lock = NSLock()
    private var displayNames: [String: String] = [:]
    private var appNames: [Int: String] = [:]
    private var lastTiling: (yabai: pid_t, tiling: Tiling)?

    func pollLiveState(includingTiling: Bool) async -> LiveStatePollResult {
        let timestamp = Date()
        guard let desktops = WindowServer.desktops(), !desktops.spaces.isEmpty else {
            return LiveStatePollResult(
                timestamp: timestamp,
                state: nil,
                fallbackDisplays: await fallbackDisplayCounts(),
                errorMessage: "macOS isn’t sharing its list of desktops. TilePilot will retry automatically."
            )
        }
        async let tilingAnswer = includingTiling ? tiling() : (nil, nil)
        let windows = WindowServer.windows(on: desktops)
        let frontPID = WindowServer.frontmostPID().map(Int.init)
        let answers = await answers(for: windows, frontPID: frontPID)
        let names = await displayNames(for: desktops.displays)
        let (tiling, errorMessage) = await tilingAnswer
        let state = Self.state(
            desktops: desktops,
            windows: windows,
            answers: answers,
            tiling: tiling,
            appNames: appNames(for: windows),
            displayNames: names,
            ownPID: Int(getpid()),
            timestamp: timestamp
        )
        return LiveStatePollResult(timestamp: timestamp, state: state, fallbackDisplays: [], errorMessage: errorMessage)
    }

    // MARK: - Combining

    static func state(
        desktops: WindowServer.Desktops,
        windows: [WindowServer.Window],
        answers: Answers,
        tiling: Tiling?,
        appNames: [Int: String],
        displayNames: [String: String],
        ownPID: Int,
        timestamp: Date
    ) -> State {
        let spacesByID = Dictionary(desktops.spaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Accessibility frames stay put during Show Desktop and Mission Control.
        var frameSamples: [(windowServer: CGRect, accessibility: CGRect)] = []

        let windowStates: [WindowState] = windows.compactMap { window in
            let attributes = answers.attributes[window.id]
            let displayIndex = bestDisplay(for: window.bounds, displays: desktops.displays)
            let display = desktops.displays.first { $0.index == displayIndex }
            guard isListed(window, attributes: attributes, display: display, ownPID: ownPID) else { return nil }
            let spaces = window.spaceIDs.compactMap { spacesByID[$0] }
            // A window shown on several desktops counts for the one in view on its display.
            guard let space = spaces.first(where: { $0.isVisible && $0.displayIndex == displayIndex })
                ?? spaces.first(where: \.isVisible)
                ?? spaces.first else {
                return nil
            }
            let isDrawn = window.orderIndex != nil && window.layer == 0 && window.alpha > 0.01
                && window.bounds.width * window.bounds.height >= 400
            if isDrawn, let frame = attributes?.frame {
                frameSamples.append((window.bounds, frame))
            }
            let title = attributes?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return WindowState(
                id: window.id,
                pid: window.pid,
                app: appNames[window.pid] ?? (window.ownerName.isEmpty ? "Unknown" : window.ownerName),
                space: space.index,
                display: displayIndex ?? space.displayIndex,
                frameX: window.bounds.minX,
                frameY: window.bounds.minY,
                frameW: window.bounds.width,
                frameH: window.bounds.height,
                floating: tiling?.floatingByWindowID[window.id] ?? true,
                hasAXReference: attributes != nil,
                canMove: attributes?.canMove ?? false,
                canResize: attributes?.canResize ?? false,
                title: title.isEmpty ? window.title.trimmingCharacters(in: .whitespacesAndNewlines) : title,
                role: attributes?.role ?? "",
                subrole: attributes?.subrole ?? "",
                focused: window.id == answers.focusedWindowID,
                isVisible: window.orderIndex != nil,
                isMinimized: attributes?.isMinimized ?? window.marks.isMinimized,
                isHidden: window.marks.isHiddenWithApp,
                hasWindowServerMatch: isDrawn,
                windowServerOrderIndex: isDrawn ? window.orderIndex : nil,
                source: .live,
                lastUpdatedAt: timestamp,
                isNativeFullscreen: space.isFullScreen || attributes?.isFullScreen == true
            )
        }
        .sorted { ($0.display, $0.space, $0.id) < ($1.display, $1.space, $1.id) }

        let countByDisplay = Dictionary(grouping: windowStates, by: \.display).mapValues(\.count)
        let countBySpace = Dictionary(grouping: windowStates, by: \.space).mapValues(\.count)
        return State(
            displays: desktops.displays.map { display in
                DisplayState(
                    id: display.index,
                    name: displayNames[display.uuid] ?? "Display \(display.index)",
                    frameX: display.frame.minX,
                    frameY: display.frame.minY,
                    frameW: display.frame.width,
                    frameH: display.frame.height,
                    focused: display.isActive,
                    windowCount: countByDisplay[display.index] ?? 0,
                    source: .live,
                    lastUpdatedAt: timestamp,
                    uuid: display.uuid
                )
            },
            spaces: desktops.spaces.map { space in
                SpaceState(
                    index: space.index,
                    label: tiling?.labelByDesktop[space.index],
                    displayId: space.displayIndex,
                    focused: space.isActive,
                    visible: space.isVisible,
                    layout: tiling?.layoutByDesktop[space.index] ?? "float",
                    windowCount: countBySpace[space.index] ?? 0,
                    source: .live,
                    lastUpdatedAt: timestamp,
                    isFullScreen: space.isFullScreen,
                    macOSID: space.id,
                    uuid: space.uuid
                )
            },
            windows: windowStates,
            windowServerLooksTransformed: WorkAreaGeometry.windowServerLooksTransformed(frameSamples),
            tilingIsLive: tiling != nil
        )
    }

    private static func isListed(
        _ window: WindowServer.Window,
        attributes: WindowAttributeReader.Attributes?,
        display: WindowServer.Display?,
        ownPID: Int
    ) -> Bool {
        // The invisible stand-in that holds a solo window's tile.
        if window.ownerName == "TilePilotSlot" { return false }
        // TilePilot's outlines, backdrops, and bars are panels, not windows to manage.
        if window.pid == ownPID { return attributes != nil }
        // Notification Centre keeps an empty, invisible window with all the marks of a real one. The
        // unknown subrole gives it away. Terminals without a title bar have it too, but can resize.
        if let attributes, attributes.subrole == "AXUnknown", !attributes.canResize { return false }
        if window.marks.isStandardOrDialog { return true }
        // Palettes and panels count when their app lists them. A panel over a whole display is an
        // invisible layer to draw or click on, such as ChatGPT's.
        let coversDisplay = display.map { window.bounds.insetBy(dx: -1, dy: -1).contains($0.frame) } ?? false
        return attributes?.role == "AXWindow" && !coversDisplay
    }

    private static func bestDisplay(for bounds: CGRect, displays: [WindowServer.Display]) -> Int? {
        displays
            .map { display -> (index: Int, area: CGFloat) in
                let overlap = bounds.intersection(display.frame)
                return (display.index, overlap.isNull ? 0 : overlap.width * overlap.height)
            }
            .filter { $0.area > 0 }
            .max { $0.area < $1.area }?
            .index
    }

    // MARK: - Asking apps

    private func answers(for windows: [WindowServer.Window], frontPID: Int?) async -> Answers {
        let ownPID = Int(getpid())
        let requests = Dictionary(grouping: windows, by: \.pid).compactMap { pid, windows -> WindowAttributeReader.Request? in
            // Asking our own process would run AppKit off the main thread.
            guard pid != ownPID else { return nil }
            let expected = windows.filter(\.marks.isStandardOrDialog)
            guard !expected.isEmpty || pid == frontPID else { return nil }
            return .init(pid: pid_t(pid), windowIDs: Set(windows.map(\.id)), expectedWindowIDs: Set(expected.map(\.id)))
        }
        async let own = ownWindows()
        let read = await WindowAttributeReader.shared.read(requests)
        var answers = await own
        answers.attributes.merge(read.attributes) { own, _ in own }
        if let frontPID, frontPID != ownPID {
            answers.focusedWindowID = read.focusedWindowIDs[pid_t(frontPID)] ?? onlyVisibleWindow(of: frontPID, in: windows)
        }
        return answers
    }

    /// Stands in for an app that didn't say which window has focus. With several, it could be any.
    private func onlyVisibleWindow(of pid: Int, in windows: [WindowServer.Window]) -> Int? {
        let visible = windows.filter { $0.pid == pid && $0.orderIndex != nil && $0.marks.isStandardOrDialog }
        return visible.count == 1 ? visible[0].id : nil
    }

    @MainActor
    private func ownWindows() -> Answers {
        var answers = Answers()
        for window in NSApp?.windows ?? [] where window.styleMask.contains(.titled) && (window.isVisible || window.isMiniaturized) {
            answers.attributes[window.windowNumber] = .init(
                title: window.title,
                role: "AXWindow",
                subrole: window.accessibilitySubrole()?.rawValue ?? "",
                canMove: window.isMovable,
                canResize: window.styleMask.contains(.resizable),
                isMinimized: window.isMiniaturized,
                isFullScreen: window.styleMask.contains(.fullScreen)
            )
        }
        if NSApp?.isActive == true {
            answers.focusedWindowID = (NSApp.keyWindow ?? NSApp.mainWindow)?.windowNumber
        }
        return answers
    }

    private func appNames(for windows: [WindowServer.Window]) -> [Int: String] {
        let pids = Set(windows.map(\.pid))
        return lock.withLock {
            appNames = appNames.filter { pids.contains($0.key) }
            for pid in pids where appNames[pid] == nil {
                appNames[pid] = NSRunningApplication(processIdentifier: pid_t(pid))?.localizedName
            }
            return appNames
        }
    }

    private func displayNames(for displays: [WindowServer.Display]) async -> [String: String] {
        let known = lock.withLock { displayNames }
        if displays.allSatisfy({ known[$0.uuid] != nil }) { return known }
        let fresh = await MainActor.run {
            Dictionary(NSScreen.screens.compactMap { screen in
                AppModel.workAreaScreenUUID(screen).map { ($0.uppercased(), screen.localizedName) }
            }, uniquingKeysWith: { first, _ in first })
        }
        lock.withLock { displayNames = fresh }
        return fresh
    }

    // MARK: - Asking yabai

    private func tiling() async -> (Tiling?, String?) {
        async let windowsTask = runner.run(yabaiCommand(["-m", "query", "--windows"], timeout: queryTimeout))
        async let spacesTask = runner.run(yabaiCommand(["-m", "query", "--spaces"], timeout: queryTimeout))
        let (windows, spaces) = await (windowsTask, spacesTask)
        let yabai = RunningYabai.pid
        let failure = YabaiQueryFailure.summary(windows: windows, spaces: spaces, timeout: queryTimeout)
        if failure == nil, let tiling = Self.tiling(windowsJSON: windows.stdout, spacesJSON: spaces.stdout) {
            lock.withLock { lastTiling = yabai.map { ($0, tiling) } }
            return (tiling, nil)
        }
        // Tiles stay tiles while yabai is too busy to answer.
        let known = lock.withLock { lastTiling }
        return (
            known?.yabai == yabai ? known?.tiling : nil,
            failure ?? "yabai’s answer couldn’t be read. TilePilot will retry automatically."
        )
    }

    static func tiling(windowsJSON: String, spacesJSON: String) -> Tiling? {
        struct Window: Decodable {
            let id: Int
            let isFloating: Bool
            let hasAXReference: Bool?
            enum CodingKeys: String, CodingKey {
                case id, isFloating = "is-floating", hasAXReference = "has-ax-reference"
            }
        }
        struct Space: Decodable {
            let index: Int
            let type: String
            let label: String?
        }
        guard let windows = try? JSONDecoder().decode([Window].self, from: Data(windowsJSON.utf8)),
              let spaces = try? JSONDecoder().decode([Space].self, from: Data(spacesJSON.utf8)) else {
            return nil
        }
        return Tiling(
            // yabai can't tile a window it has no Accessibility reference for, whatever it says.
            floatingByWindowID: Dictionary(
                windows.filter { $0.hasAXReference ?? true }.map { ($0.id, $0.isFloating) },
                uniquingKeysWith: { first, _ in first }
            ),
            layoutByDesktop: Dictionary(spaces.map { ($0.index, $0.type) }, uniquingKeysWith: { first, _ in first }),
            labelByDesktop: Dictionary(
                spaces.compactMap { space in space.label.flatMap { $0.isEmpty ? nil : (space.index, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    // MARK: - Fallback

    /// Windows per monitor, for a macOS that no longer shares its desktops.
    @MainActor
    private func fallbackDisplayCounts() -> [FallbackDisplayCount] {
        let timestamp = Date()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows: [CGRect] = list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.01,
                  let boundsValue = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsValue),
                  bounds.width * bounds.height >= 400 else {
                return nil
            }
            return bounds
        }
        return NSScreen.screens.enumerated().map { index, screen in
            let frame = screen.displayID.map(CGDisplayBounds) ?? .zero
            return FallbackDisplayCount(
                id: "\(index + 1)",
                name: screen.localizedName,
                windowCount: windows.filter { frame.contains(CGPoint(x: $0.midX, y: $0.midY)) }.count,
                source: .fallback,
                lastUpdatedAt: timestamp
            )
        }
    }
}
