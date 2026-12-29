import SwiftUI

/// What is pinned to the right-click menus, in their order. It looks different from the categories
/// below because it isn't one: every pin also has its row in a category, and a click goes there.
struct RightClickMenuPanel: View {
    @EnvironmentObject private var model: AppModel
    let sections: [ShortcutsCatalogSection]
    /// Goes to the row with this ID.
    let showRow: (String) -> Void
    @State private var frames: [String: CGRect] = [:]
    @GestureState private var drag: Drag?

    private struct Drag {
        let id: String
        let location: CGPoint
        let translation: CGSize
    }

    private static let space = "pins"
    private static let spacing: CGFloat = 6

    var body: some View {
        let pins = model.pinnedShortcutContextItems
        VStack(alignment: .leading, spacing: 8) {
            heading
            WrappingFlowLayout(horizontalSpacing: Self.spacing, verticalSpacing: Self.spacing) {
                ForEach(pins) { chip($0, in: pins) }
                addMenu
                if pins.isEmpty {
                    Text("Nothing is pinned yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(height: PinChip.height)
                }
            }
            .coordinateSpace(name: Self.space)
            .onPreferenceChange(PinFrames.self) { [$frames] in $frames.wrappedValue = $0 }
            .overlay(alignment: .topLeading) {
                if let drag, let drop = drop(of: drag.id, at: drag.location, in: pins) {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3, height: PinChip.height)
                        .position(drop.mark)
                }
            }
            .padding(.leading, CatalogMetrics.chevronWidth + CatalogMetrics.spacing)
        }
        .padding(.horizontal, CatalogMetrics.inset)
        .padding(.top, 9)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: CatalogMetrics.cornerRadius))
    }

    /// In line with the headings below, without their arrow.
    private var heading: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 5) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: CatalogMetrics.iconWidth)
                    .padding(.trailing, CatalogMetrics.spacing - 5)
                    .accessibilityHidden(true)
                Text("Right-Click Menu")
                    .font(CatalogMetrics.headingFont)
                    .accessibilityAddTraits(.isHeader)
                ContextHelpButton(topic: .rightClickMenu)
            }
            .padding(.leading, CatalogMetrics.chevronWidth + CatalogMetrics.spacing)

            HStack {
                Text("Your pins, on the menu bar icon and window badges")
                    .padding(.leading, CatalogMetrics.titleX - CatalogMetrics.inset + CatalogMetrics.titleWidth + CatalogMetrics.spacing)
                Spacer(minLength: CatalogMetrics.spacing)
                if model.pinnedShortcutContextItems.count > 1 {
                    Text("Drag to reorder")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    // MARK: Pins

    private func chip(_ pin: PinnedShortcutContextItem, in pins: [PinnedShortcutContextItem]) -> some View {
        let ids = pins.map(\.id)
        let index = ids.firstIndex(of: pin.id) ?? 0
        let category = sections.first { $0.items.contains { $0.id == pin.id } }?.group.title
        let dragged = drag?.id == pin.id ? drag : nil
        func move(to index: Int) { model.setPinOrder(ids.moving(pin.id, to: index)) }
        return PinChip(
            title: title(of: pin),
            systemImage: systemImage(of: pin),
            help: [shortcut(of: pin), category.map { "Click to see it in \($0)" }].compactMap { $0 }.joined(separator: "\n"),
            isDragged: dragged != nil
        ) {
            model.unpin(pin)
        }
        .offset(dragged?.translation ?? .zero)
        .zIndex(dragged == nil ? 0 : 1)
        // After the offset, so that a pin being dragged still counts where it came from.
        .background(GeometryReader { Color.clear.preference(key: PinFrames.self, value: [pin.id: $0.frame(in: .named(Self.space))]) })
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                .updating($drag) { value, drag, _ in
                    drag = Drag(id: pin.id, location: value.location, translation: value.translation)
                }
                .onEnded { value in
                    if let drop = drop(of: pin.id, at: value.location, in: pins) { move(to: drop.index) }
                }
                .exclusively(before: TapGesture().onEnded { showRow(pin.id) })
        )
        .contextMenu {
            if let category {
                Button("Show in \(category)") { showRow(pin.id) }
                Divider()
            }
            Button("Move Left") { move(to: index - 1) }
                .disabled(index == 0)
            Button("Move Right") { move(to: index + 2) }
                .disabled(index == ids.count - 1)
            Divider()
            Button("Remove from Menu") { model.unpin(pin) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title(of: pin))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(category.map { "Goes to its row in \($0)" } ?? "")
        .accessibilityAction { showRow(pin.id) }
        .accessibilityAction(named: "Move Left") { if index > 0 { move(to: index - 1) } }
        .accessibilityAction(named: "Move Right") { if index < ids.count - 1 { move(to: index + 2) } }
        .accessibilityAction(named: "Remove from Menu") { model.unpin(pin) }
    }

    /// Nil while a pin is over its own place or away from the others, where letting go changes nothing.
    private func drop(of id: String, at point: CGPoint, in pins: [PinnedShortcutContextItem]) -> PinDrop? {
        let places = pins.compactMap { frames[$0.id] }
        guard places.count == pins.count, let from = pins.firstIndex(where: { $0.id == id }),
              let drop = PinDrop(at: point, frames: places, spacing: Self.spacing),
              drop.index != from, drop.index != from + 1 else { return nil }
        return drop
    }

    /// Everything that isn't pinned, by category.
    private var addMenu: some View {
        Menu {
            ForEach(sections) { section in
                let items = section.items.filter { model.isPinned($0) == false }
                if !items.isEmpty {
                    Menu(section.group.title) {
                        ForEach(items) { item in
                            Button(title(of: item)) { model.togglePin(item) }
                        }
                    }
                }
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .controlSize(.small)
        .fixedSize()
        .frame(height: PinChip.height)
    }

    // MARK: Names

    private func title(of pin: PinnedShortcutContextItem) -> String {
        switch pin {
        case .feature(let row): return TilePilotTool(row.featureID) == nil ? row.title : row.shortTitle ?? row.title
        case .directional(let group, _): return group.menuTitle
        case .shortcut(let entry): return model.shortcutTitle(entry)
        }
    }

    private func title(of item: ShortcutsDisplayItem) -> String {
        switch item {
        case .featureRow(let row): return row.shortTitle ?? row.title
        case .directionalFamily(let group, _): return group.menuTitle
        case .desktopJumpFamily, .desktopMoveFamily: return ""
        }
    }

    private func systemImage(of pin: PinnedShortcutContextItem) -> String? {
        guard case .feature(let row) = pin else { return nil }
        return TilePilotTool(row.featureID)?.systemImage ?? QuickSetting(row.featureID)?.systemImage
    }

    private func shortcut(of pin: PinnedShortcutContextItem) -> String? {
        switch pin {
        case .feature(let row): return row.assignedCombo.map { model.displayShortcutComboSymbols(from: $0) }
        case .directional: return nil
        case .shortcut(let entry): return model.displayShortcutComboSymbols(entry)
        }
    }
}

/// Where a dragged pin lands when it is let go.
struct PinDrop: Equatable {
    /// The pin it goes in front of, counted before the move, or the number of pins for the end.
    let index: Int
    /// The middle of the gap it goes into.
    let mark: CGPoint

    /// `frames` are the pins in order, on lines from left to right. Nil when `point` is away from them.
    init?(at point: CGPoint, frames: [CGRect], spacing: CGFloat) {
        let reach: CGFloat = 30
        guard let nearest = frames.min(by: { abs($0.midY - point.y) < abs($1.midY - point.y) }),
              frames.reduce(nearest, { $0.union($1) }).insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }
        let line = frames.indices.filter { abs(frames[$0].midY - nearest.midY) < 1 }
        if let next = line.first(where: { point.x < frames[$0].midX }) {
            index = next
            mark = CGPoint(x: frames[next].minX - spacing / 2, y: nearest.midY)
        } else {
            let last = line[line.count - 1]
            index = last + 1
            mark = CGPoint(x: frames[last].maxX + spacing / 2, y: nearest.midY)
        }
    }
}

extension [String] {
    /// With `id` in front of what is at `index` now.
    func moving(_ id: String, to index: Int) -> [String] {
        guard let from = firstIndex(of: id) else { return self }
        var moved = self
        moved.move(fromOffsets: [from], toOffset: index)
        return moved
    }
}

private struct PinFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// A pin by name, with a button to take it out of the menu.
private struct PinChip: View {
    static let height: CGFloat = 26

    let title: String
    let systemImage: String?
    let help: String
    let isDragged: Bool
    let remove: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            Text(title)
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isHovering ? .secondary : .tertiary)
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove from the right-click menu")
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .frame(height: Self.height)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(isHovering ? 0.22 : 0.10)))
        .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: 5, y: 2)
        .opacity(isDragged ? 0.9 : 1)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .help(help)
    }
}
