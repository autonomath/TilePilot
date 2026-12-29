import CoreGraphics

/// Works out when each window should join an empty tiled desktop, so that they end up in reading
/// order: the first one top left, then along the rows.
///
/// yabai gives a window that joins half of the tile with the fewest splits. That makes tiles of about
/// the same size, but it scatters the windows: of eight, the fifth lands right next to the first.
enum TileJoinOrder {
    /// The windows in the order they should join. They come in the order they should read. yabai would
    /// keep splitting the focused window's tile, so that window joins last.
    static func joining<ID: Equatable>(_ windows: [ID], focused: ID?, in area: CGSize) -> [ID] {
        var joining = places(count: windows.count, in: area).map { windows[$0] }
        if let turn = joining.firstIndex(where: { $0 == focused }) { joining.swapAt(turn, joining.count - 1) }
        return joining
    }

    /// The pairs that must trade places, one after the other, until the windows that joined in this
    /// order read as `wanted`.
    static func swaps<ID: Equatable>(joined: [ID], wanted: [ID], in area: CGSize) -> [(ID, ID)] {
        var tiles = wanted
        for (turn, place) in places(count: joined.count, in: area).enumerated() { tiles[place] = joined[turn] }
        var swaps: [(ID, ID)] = []
        for (place, window) in wanted.enumerated() where tiles[place] != window {
            guard let current = tiles.firstIndex(of: window) else { continue }
            swaps.append((window, tiles[place]))
            tiles.swapAt(place, current)
        }
        return swaps
    }

    /// For each turn, the place in reading order that the window joining then ends up with.
    static func places(count: Int, in area: CGSize) -> [Int] {
        let order = layout(count: count, in: area).enumerated().sorted { one, other in
            // Tiles in a row can start a few points apart.
            abs(one.element.minY - other.element.minY) > 8
                ? one.element.minY < other.element.minY
                : one.element.minX < other.element.minX
        }
        var places = [Int](repeating: 0, count: count)
        for (place, tile) in order.enumerated() { places[tile.offset] = place }
        return places
    }

    /// The tiles of so many windows, in reading order.
    static func tiles(count: Int, in area: CGSize) -> [CGRect] {
        let layout = layout(count: count, in: area)
        var tiles = layout
        for (turn, place) in places(count: count, in: area).enumerated() { tiles[place] = layout[turn] }
        return tiles
    }

    /// Where each window ends up once yabai has balanced the desktop, by the turn it joined.
    static func layout(count: Int, in area: CGSize) -> [CGRect] {
        guard count > 0 else { return [] }
        let root = Tile(turn: 0, frame: CGRect(origin: .zero, size: area))
        // The tile to split next comes first.
        var next = [root]
        for turn in 1..<max(count, 1) {
            let tile = next.removeFirst()
            tile.split(for: turn)
            next += tile.halves
        }
        _ = root.balance(inside: nil)
        root.place(in: root.frame)
        return next.sorted { $0.turn < $1.turn }.map(\.frame)
    }

    /// Follows window_node_split and window_node_balance in yabai's view.c.
    private final class Tile {
        let turn: Int
        var frame: CGRect
        var halves: [Tile] = []
        private var isSideBySide = false
        private var share: CGFloat = 0.5

        init(turn: Int, frame: CGRect) {
            self.turn = turn
            self.frame = frame
        }

        func split(for newTurn: Int) {
            isSideBySide = frame.width >= frame.height
            halves = [Tile(turn: turn, frame: frame), Tile(turn: newTurn, frame: frame)]
            place(in: frame)
        }

        func place(in frame: CGRect) {
            self.frame = frame
            guard halves.count == 2 else { return }
            let parts = isSideBySide
                ? frame.divided(atDistance: frame.width * share, from: .minXEdge)
                : frame.divided(atDistance: frame.height * share, from: .minYEdge)
            halves[0].place(in: parts.slice)
            halves[1].place(in: parts.remainder)
        }

        /// Gives every window along a row or column the same share. Returns how many there are.
        func balance(inside parent: Tile?) -> (across: Int, down: Int) {
            var total = (across: 0, down: 0)
            if halves.count == 2 {
                let first = halves[0].balance(inside: self), second = halves[1].balance(inside: self)
                total = (first.across + second.across, first.down + second.down)
                let part = isSideBySide ? CGFloat(first.across) / CGFloat(total.across) : CGFloat(first.down) / CGFloat(total.down)
                // yabai falls back to halves beyond these.
                share = (0.1...0.9).contains(part) ? part : 0.5
                if isSideBySide { total.across -= 1 } else { total.down -= 1 }
            }
            if let parent {
                if parent.isSideBySide { total.across += 1 } else { total.down += 1 }
            }
            return total
        }
    }
}
