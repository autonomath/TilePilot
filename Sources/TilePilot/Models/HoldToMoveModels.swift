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

/// The window corner a resize pulls, from where the pointer was when it started: the left or top
/// side only from the window's left or top third, so the bottom-right corner covers the other
/// two thirds of each side and needs no aiming.
struct HoldToMoveResizeCorner: Equatable, Sendable {
    let left: Bool
    let top: Bool

    init(left: Bool, top: Bool) {
        self.left = left
        self.top = top
    }

    init(pointer: CGPoint, in frame: CGRect) {
        left = pointer.x < frame.minX + frame.width / 3
        top = pointer.y < frame.minY + frame.height / 3
    }
}

/// Frames for Hold to Move & Resize, in screen points with the origin at the top left.
enum HoldToMovePlanner {
    static let minimumSize = CGSize(width: 160, height: 100)

    static func movedFrame(_ start: CGRect, by delta: CGVector) -> CGRect {
        start.offsetBy(dx: delta.dx, dy: delta.dy)
    }

    /// Moves the grabbed corner by the pointer's travel; the opposite corner stays put. A window
    /// never shrinks below the minimum size, or below its starting size if that was smaller.
    static func resizedFrame(_ start: CGRect, corner: HoldToMoveResizeCorner, by delta: CGVector) -> CGRect {
        let minimumWidth = min(minimumSize.width, start.width)
        let minimumHeight = min(minimumSize.height, start.height)
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY
        if corner.left {
            minX = min(start.minX + delta.dx, maxX - minimumWidth)
        } else {
            maxX = max(start.maxX + delta.dx, minX + minimumWidth)
        }
        if corner.top {
            minY = min(start.minY + delta.dy, maxY - minimumHeight)
        } else {
            maxY = max(start.maxY + delta.dy, minY + minimumHeight)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Apps may refuse a size, for example below their own minimum. Puts the window so the
    /// opposite corner stays where it was with the size the app accepted.
    static func origin(forAcceptedSize size: CGSize, requested frame: CGRect, corner: HoldToMoveResizeCorner) -> CGPoint {
        CGPoint(
            x: corner.left ? frame.maxX - size.width : frame.minX,
            y: corner.top ? frame.maxY - size.height : frame.minY
        )
    }
}
