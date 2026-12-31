import CoreGraphics
import Foundation

struct BackdropSettings: Codable, Equatable, Sendable {
    static let defaultsKey = "TilePilot.backdrop"

    var color = OverlayAccentColor.workSetBackdropDefault
    var opacity = 1.0

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

enum BackdropStep: Sendable {
    /// Toward the viewer, which covers one more window.
    case forward
    /// Away from the viewer, which shows one more window.
    case back
}

/// Where a backdrop is among the windows of its desktop. macOS keeps that order like any other: a window
/// someone clicks or opens comes in front of the backdrop by itself.
struct BackdropPlace: Equatable, Sendable {
    /// The windows it can go between.
    var total = 0
    /// How many of them are in front of it.
    var inFront = 0

    /// Without a window in front, there would be nothing left to look at.
    var canGoForward: Bool { inFront > 1 }
    var canGoBack: Bool { inFront < total }

    func after(_ step: BackdropStep) -> Int? {
        switch step {
        case .forward: return canGoForward ? inFront - 1 : nil
        case .back: return canGoBack ? inFront + 1 : nil
        }
    }
}

/// `order` is the window numbers of everything on screen, front to back.
enum BackdropPlanner {
    /// The windows a backdrop goes between on one desktop, front to back. A dialog or palette goes along
    /// with the window behind it, unless it is all its app shows there.
    static func windows(on desktop: Int, display: Int, among windows: [WindowState], order: [Int]) -> [WindowState] {
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = windows.compactMap { window -> (place: Int, window: WindowState)? in
            guard window.space == desktop, window.display == display, window.isVisible, !window.isMinimized,
                  !window.isHidden, !window.isNativeFullscreen, window.hasWindowServerMatch,
                  let place = places[window.id] else { return nil }
            return (place, window)
        }
        .sorted { $0.place < $1.place }
        .map(\.window)
        let appsWithWindows = Set(shown.filter(isStandard).map(\.pid))
        return shown.filter { isStandard($0) || !appsWithWindows.contains($0.pid) }
    }

    /// An app that is too busy to answer leaves both empty.
    private static func isStandard(_ window: WindowState) -> Bool {
        RecentWindowTilerInventoryPolicy.supportsRole(role: window.role, subrole: window.subrole)
    }

    /// How many of these windows are in front of another one, or nil when that isn't on screen.
    static func count(of windows: [Int], inFrontOf id: Int, order: [Int]) -> Int? {
        guard let place = order.firstIndex(of: id) else { return nil }
        return Set(order[..<place]).intersection(windows).count
    }

    /// A new backdrop goes right behind the window in use. Windows kept above that one stay in front too.
    static func firstCount(of windows: [Int], focused: Int?, order: [Int]) -> Int {
        guard let focused, let above = count(of: windows, inFrontOf: focused, order: order) else { return min(1, windows.count) }
        return min(above + 1, windows.count)
    }
}

/// The corner of a display with the backdrop's buttons. The bottom ones come first, away from the menu bar
/// and notifications. Rectangles have a top-left origin.
enum BackdropCorner: CaseIterable, Sendable {
    case bottomRight, bottomLeft, topRight, topLeft

    func frame(for size: CGSize, in area: CGRect, margin: CGFloat) -> CGRect {
        CGRect(
            x: self == .bottomLeft || self == .topLeft ? area.minX + margin : area.maxX - margin - size.width,
            y: self == .topLeft || self == .topRight ? area.minY + margin : area.maxY - margin - size.height,
            width: size.width, height: size.height
        )
    }

    /// The first corner that none of the windows in front reaches, or nil. The current one is best, so the
    /// buttons don't wander.
    static func free(for size: CGSize, in area: CGRect, margin: CGFloat, windows: [CGRect], current: BackdropCorner?) -> BackdropCorner? {
        ([current].compactMap { $0 } + allCases).first { corner in
            let frame = corner.frame(for: size, in: area, margin: margin)
            return !windows.contains { $0.intersects(frame) }
        }
    }
}
