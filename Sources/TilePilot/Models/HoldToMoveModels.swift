import CoreGraphics
import Foundation

/// A key that can make up the Hold to Move & Resize keys, in the order the Behaviors tab shows them.
enum HoldToMoveKey: String, Codable, CaseIterable, Sendable, Identifiable {
    case shift
    case fn
    case control
    case option
    case command

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .shift: return "⇧"
        case .fn: return "fn"
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        }
    }

    var displayName: String {
        switch self {
        case .shift: return "Shift"
        case .fn: return "fn"
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        }
    }

    var eventFlag: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .fn: return .maskSecondaryFn
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .command: return .maskCommand
        }
    }

    /// Caps Lock and the flags arrow and keypad keys add are left out, so they never get in the way.
    static let watchedFlags: CGEventFlags = [.maskShift, .maskSecondaryFn, .maskControl, .maskAlternate, .maskCommand]

    static func normalized(_ keys: [HoldToMoveKey]) -> [HoldToMoveKey] {
        allCases.filter { keys.contains($0) }
    }

    static func flags(for keys: [HoldToMoveKey]) -> CGEventFlags {
        keys.reduce(into: CGEventFlags()) { $0.insert($1.eventFlag) }
    }

    static func symbolsText(_ keys: [HoldToMoveKey]) -> String {
        normalized(keys).map(\.symbol).joined(separator: " ")
    }
}

enum HoldToMoveMode: Sendable, Equatable {
    case move
    case resize
}

/// Hold the move keys and move the pointer: the window under it follows, without a click.
/// Hold the resize keys to resize it. An empty key list turns that half off.
struct HoldToMoveSettings: Codable, Equatable, Sendable {
    var enabled: Bool
    var moveKeys: [HoldToMoveKey]
    var resizeKeys: [HoldToMoveKey]
    var bringsWindowToFront: Bool

    static let `default` = HoldToMoveSettings(
        enabled: true,
        moveKeys: [.fn],
        resizeKeys: [.shift, .fn],
        bringsWindowToFront: true
    )

    init(enabled: Bool, moveKeys: [HoldToMoveKey], resizeKeys: [HoldToMoveKey], bringsWindowToFront: Bool) {
        self.enabled = enabled
        self.moveKeys = HoldToMoveKey.normalized(moveKeys)
        self.resizeKeys = HoldToMoveKey.normalized(resizeKeys)
        self.bringsWindowToFront = bringsWindowToFront
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.default
        self.init(
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled,
            moveKeys: try container.decodeIfPresent([HoldToMoveKey].self, forKey: .moveKeys) ?? fallback.moveKeys,
            resizeKeys: try container.decodeIfPresent([HoldToMoveKey].self, forKey: .resizeKeys) ?? fallback.resizeKeys,
            bringsWindowToFront: try container.decodeIfPresent(Bool.self, forKey: .bringsWindowToFront) ?? fallback.bringsWindowToFront
        )
    }

    func keys(for mode: HoldToMoveMode) -> [HoldToMoveKey] {
        mode == .move ? moveKeys : resizeKeys
    }

    /// What the held keys ask for. They must match exactly, so ⇧ fn never also counts as fn and
    /// a shortcut that adds a key to them is left alone.
    func mode(for flags: CGEventFlags) -> HoldToMoveMode? {
        guard enabled else { return nil }
        let held = flags.intersection(HoldToMoveKey.watchedFlags)
        if !moveKeys.isEmpty, held == HoldToMoveKey.flags(for: moveKeys) { return .move }
        if !resizeKeys.isEmpty, held == HoldToMoveKey.flags(for: resizeKeys) { return .resize }
        return nil
    }
}

/// The window edges a resize moves, picked from where the pointer was in the window when it
/// started. Each axis splits into thirds: an outer third grabs that edge, both outer thirds grab
/// the corner, and the middle grabs the bottom-right corner.
struct HoldToMoveResizeEdges: Equatable, Sendable {
    var left = false
    var right = false
    var top = false
    var bottom = false

    init(left: Bool = false, right: Bool = false, top: Bool = false, bottom: Bool = false) {
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom
    }

    init(pointer: CGPoint, in frame: CGRect) {
        let x = (pointer.x - frame.minX) / max(frame.width, 1)
        let y = (pointer.y - frame.minY) / max(frame.height, 1)
        left = x < 1.0 / 3
        right = x > 2.0 / 3
        top = y < 1.0 / 3
        bottom = y > 2.0 / 3
        if !left, !right, !top, !bottom {
            right = true
            bottom = true
        }
    }
}

/// Frames for Hold to Move & Resize, in screen points with the origin at the top left.
enum HoldToMovePlanner {
    /// How far the pointer travels with the keys held before a window starts to follow it, so a
    /// nudge while pressing a shortcut moves nothing.
    static let startDistance: CGFloat = 4
    static let minimumSize = CGSize(width: 160, height: 100)

    static func movedFrame(_ start: CGRect, by delta: CGVector) -> CGRect {
        start.offsetBy(dx: delta.dx, dy: delta.dy)
    }

    /// Moves the grabbed edges by the pointer's travel; the other edges stay put. A window never
    /// shrinks below the minimum size, or below its starting size if that was smaller.
    static func resizedFrame(_ start: CGRect, edges: HoldToMoveResizeEdges, by delta: CGVector) -> CGRect {
        let minimumWidth = min(minimumSize.width, start.width)
        let minimumHeight = min(minimumSize.height, start.height)
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY
        if edges.left { minX = min(start.minX + delta.dx, maxX - minimumWidth) }
        if edges.right { maxX = max(start.maxX + delta.dx, minX + minimumWidth) }
        if edges.top { minY = min(start.minY + delta.dy, maxY - minimumHeight) }
        if edges.bottom { maxY = max(start.maxY + delta.dy, minY + minimumHeight) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Apps may refuse a size, for example below their own minimum. Puts the window so the edges
    /// that weren't grabbed stay where they were with the size the app accepted.
    static func origin(forAcceptedSize size: CGSize, requested frame: CGRect, edges: HoldToMoveResizeEdges) -> CGPoint {
        CGPoint(
            x: edges.left ? frame.maxX - size.width : frame.minX,
            y: edges.top ? frame.maxY - size.height : frame.minY
        )
    }
}
