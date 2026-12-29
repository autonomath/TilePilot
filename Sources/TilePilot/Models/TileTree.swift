import CoreGraphics

/// Where yabai tiles on a desktop, and how far it keeps the tiles apart.
struct TileRoom: Equatable, Sendable {
    var area: CGRect
    var gap: CGFloat = 0
}

/// How tiles divide a desktop, worked out from where their windows are, so that the same tiles can be
/// made again. yabai keeps such a tree but doesn't share it.
indirect enum TileTree: Equatable, Sendable {
    /// The windows on one tile, back to front. More than one are stacked.
    case tile([Int])
    /// `share` is how much of the room the first part takes.
    case split(sideBySide: Bool, share: CGFloat, TileTree, TileTree)

    /// A window taking its place next to one that had the room for both, or on top of it.
    struct Step: Equatable, Sendable {
        enum Place: Equatable, Sendable {
            case right(of: Int, share: CGFloat)
            case below(Int, share: CGFloat)
            case onTop(of: Int)
            /// Wherever there is room. For the first window, that is all of it.
            case anywhere
        }

        let window: Int
        let place: Place
    }

    /// Places this close to each other count as the same.
    private static let tolerance: CGFloat = 8

    /// The windows come front to back. Nil when no tiles could have put them there.
    init?(_ windows: [(id: Int, frame: CGRect)], room: TileRoom?) {
        guard let first = windows.first else { return nil }
        let reach = windows.reduce(first.frame) { $0.union($1.frame) }
        // The first tile begins in the corner. If it doesn't, yabai's padding is off for this desktop.
        let area = room?.area ?? reach
        let fits = abs(area.minX - reach.minX) <= Self.tolerance && abs(area.minY - reach.minY) <= Self.tolerance
        self.init(windows, in: fits ? area : reach, gap: room?.gap ?? 0)
    }

    /// Every window sits in the top left corner of its tile, even one that is too large or too small for
    /// it. So the corners show where tiles begin, and the sizes only decide between ways to divide them.
    private init?(_ windows: [(id: Int, frame: CGRect)], in area: CGRect, gap: CGFloat) {
        if windows.allSatisfy({
            abs($0.frame.minX - windows[0].frame.minX) <= Self.tolerance && abs($0.frame.minY - windows[0].frame.minY) <= Self.tolerance
        }) {
            self = .tile(windows.reversed().map(\.id))
            return
        }
        // The lines that could part them. yabai divides the longer side first.
        var lines: [(sideBySide: Bool, position: CGFloat, share: CGFloat, overlap: CGFloat)] = []
        for sideBySide in area.width >= area.height ? [true, false] : [false, true] {
            // Along the direction that is divided, and across it.
            func start(_ frame: CGRect) -> CGFloat { sideBySide ? frame.minX : frame.minY }
            func end(_ frame: CGRect) -> CGFloat { sideBySide ? frame.maxX : frame.maxY }
            func isAtEdge(_ frame: CGRect) -> Bool { (sideBySide ? frame.minY - area.minY : frame.minX - area.minX) <= Self.tolerance }
            for position in Set(windows.map { start($0.frame) }).sorted() {
                let first = windows.filter { start($0.frame) < position - Self.tolerance }
                // Each part has a tile in its own corner.
                func hasCorner(at place: CGFloat) -> Bool {
                    windows.contains { abs(start($0.frame) - place) <= Self.tolerance && isAtEdge($0.frame) }
                }
                guard !first.isEmpty, hasCorner(at: start(area)), hasCorner(at: position) else { continue }
                let share = (position - gap - start(area)) / max(1, end(area) - start(area) - gap)
                lines.append((sideBySide, position, share, max(0, first.map { end($0.frame) }.max()! - position + gap)))
            }
        }
        // Windows shouldn't reach over the line, give or take a few points. Of those that will do, the
        // one nearest the middle.
        func rank(_ line: (sideBySide: Bool, position: CGFloat, share: CGFloat, overlap: CGFloat)) -> (Int, Int) {
            (Int(line.overlap / 12), Int(abs(line.share - 0.5) * 1000))
        }
        for line in lines.sorted(by: { rank($0) < rank($1) }) {
            var (firstArea, secondArea) = area.divided(
                atDistance: line.position - (line.sideBySide ? area.minX : area.minY), from: line.sideBySide ? .minXEdge : .minYEdge
            )
            if line.sideBySide { firstArea.size.width -= gap } else { firstArea.size.height -= gap }
            let isFirst: (CGRect) -> Bool = { (line.sideBySide ? $0.minX : $0.minY) < line.position - Self.tolerance }
            if let first = TileTree(windows.filter { isFirst($0.frame) }, in: firstArea, gap: gap),
               let second = TileTree(windows.filter { !isFirst($0.frame) }, in: secondArea, gap: gap) {
                self = .split(sideBySide: line.sideBySide, share: line.share, first, second)
                return
            }
        }
        return nil
    }

    /// The same tiles without the windows that are gone. Their neighbors take the room.
    func keeping(_ windowIDs: Set<Int>) -> TileTree? {
        switch self {
        case .tile(let windows):
            let left = windows.filter(windowIDs.contains)
            return left.isEmpty ? nil : .tile(left)
        case .split(let sideBySide, let share, let first, let second):
            guard let first = first.keeping(windowIDs) else { return second.keeping(windowIDs) }
            guard let second = second.keeping(windowIDs) else { return first }
            return .split(sideBySide: sideBySide, share: share, first, second)
        }
    }

    /// What to do, window by window, to get these tiles on an empty desktop.
    var steps: [Step] { [Step(window: firstWindow, place: .anywhere)] + following }

    private var firstWindow: Int {
        switch self {
        case .tile(let windows): windows[0]
        case .split(_, _, let first, _): first.firstWindow
        }
    }

    private var following: [Step] {
        switch self {
        case .tile(let windows):
            return windows.dropFirst().map { Step(window: $0, place: .onTop(of: windows[0])) }
        case .split(let sideBySide, let share, let first, let second):
            let place: Step.Place = sideBySide ? .right(of: first.firstWindow, share: share) : .below(first.firstWindow, share: share)
            return [Step(window: second.firstWindow, place: place)] + first.following + second.following
        }
    }
}
