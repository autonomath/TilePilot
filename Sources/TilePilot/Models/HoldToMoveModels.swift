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
    /// How many pixels the pointer travels with the keys held before the window starts to follow,
    /// so a nudge while pressing a shortcut moves nothing.
    var startThreshold: Int

    static let `default` = HoldToMoveSettings(
        enabled: true,
        moveKeys: [.fn],
        resizeKeys: [.shift],
        bringsWindowToFront: true,
        startThreshold: 4
    )

    init(
        enabled: Bool,
        moveKeys: [HoldToMoveKey],
        resizeKeys: [HoldToMoveKey],
        bringsWindowToFront: Bool,
        startThreshold: Int
    ) {
        self.enabled = enabled
        self.moveKeys = HoldToMoveKey.normalized(moveKeys)
        self.resizeKeys = HoldToMoveKey.normalized(resizeKeys)
        self.bringsWindowToFront = bringsWindowToFront
        self.startThreshold = Self.validStartThreshold(startThreshold)
    }

    static func validStartThreshold(_ pixels: Int) -> Int {
        min(max(pixels, 0), 200)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.default
        self.init(
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled,
            moveKeys: try container.decodeIfPresent([HoldToMoveKey].self, forKey: .moveKeys) ?? fallback.moveKeys,
            resizeKeys: try container.decodeIfPresent([HoldToMoveKey].self, forKey: .resizeKeys) ?? fallback.resizeKeys,
            bringsWindowToFront: try container.decodeIfPresent(Bool.self, forKey: .bringsWindowToFront) ?? fallback.bringsWindowToFront,
            startThreshold: try container.decodeIfPresent(Int.self, forKey: .startThreshold) ?? fallback.startThreshold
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

/// The window sides a resize pulls; the opposite sides stay put. Starting in the outer quarter
/// next to a side grabs that side, so it can grow or shrink. From the middle, the pointer's first
/// clear movement along an axis picks the side it moves toward, so growing needs no aiming. Until
/// an axis is decided it keeps its size.
struct HoldToMoveResizeSides: Equatable, Sendable {
    /// Travel along one axis that decides it, so a wobble while moving across picks nothing.
    static let decidingDistance: CGFloat = 8
    /// The share of the window next to each side that grabs that side.
    static let sideBand: CGFloat = 0.25

    /// Whether the left side follows; nil while undecided.
    var left: Bool?
    /// Whether the top side follows; nil while undecided.
    var top: Bool?

    mutating func decide(from delta: CGVector) {
        if left == nil, abs(delta.dx) >= Self.decidingDistance { left = delta.dx < 0 }
        if top == nil, abs(delta.dy) >= Self.decidingDistance { top = delta.dy < 0 }
    }

    /// True for the left or top side, false for the right or bottom side, nil in the middle.
    private static func grabbedSide(at fraction: CGFloat) -> Bool? {
        if fraction < sideBand { return true }
        if fraction > 1 - sideBand { return false }
        return nil
    }
}

extension HoldToMoveResizeSides {
    init(pointer: CGPoint, in frame: CGRect) {
        self.init(
            left: Self.grabbedSide(at: (pointer.x - frame.minX) / max(frame.width, 1)),
            top: Self.grabbedSide(at: (pointer.y - frame.minY) / max(frame.height, 1))
        )
    }
}

/// Frames for Hold to Move & Resize, in screen points with the origin at the top left.
enum HoldToMovePlanner {
    static let minimumSize = CGSize(width: 160, height: 100)

    static func movedFrame(_ start: CGRect, by delta: CGVector) -> CGRect {
        start.offsetBy(dx: delta.dx, dy: delta.dy)
    }

    /// Moves the pulled sides by the pointer's travel; the opposite sides stay put. A window
    /// never shrinks below the minimum size, or below its starting size if that was smaller.
    static func resizedFrame(_ start: CGRect, sides: HoldToMoveResizeSides, by delta: CGVector) -> CGRect {
        let minimumWidth = min(minimumSize.width, start.width)
        let minimumHeight = min(minimumSize.height, start.height)
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY
        switch sides.left {
        case true:
            minX = min(start.minX + delta.dx, maxX - minimumWidth)
        case false:
            maxX = max(start.maxX + delta.dx, minX + minimumWidth)
        case nil:
            break
        }
        switch sides.top {
        case true:
            minY = min(start.minY + delta.dy, maxY - minimumHeight)
        case false:
            maxY = max(start.maxY + delta.dy, minY + minimumHeight)
        case nil:
            break
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Apps may refuse a size, for example below their own minimum. Puts the window so the
    /// sides that weren't pulled stay where they were with the size the app accepted.
    static func origin(forAcceptedSize size: CGSize, requested frame: CGRect, sides: HoldToMoveResizeSides) -> CGPoint {
        CGPoint(
            x: sides.left == true ? frame.maxX - size.width : frame.minX,
            y: sides.top == true ? frame.maxY - size.height : frame.minY
        )
    }
}
