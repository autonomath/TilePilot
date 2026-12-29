import AppKit
import SwiftUI

/// Every action and shortcut, in categories that open and close. A row is one line, a short
/// name and its shortcut, and says what it does while the pointer is over it.
struct ShortcutsDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(ExpandedShortcutSections.defaultsKey) private var expandedSections = ExpandedShortcutSections()
    @State private var searchText = ""
    @State private var isReordering = false
    @State private var optionsEntry: ShortcutEntry?
    @State private var reorderPinnedDraftIDs: [String] = []

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                searchBar

                if !model.shortcutParseIssues.isEmpty {
                    issuesCard
                }

                if isReordering, !isSearching {
                    reorderPage
                } else {
                    catalog
                }

                // Below the list, so a message doesn't move the rows out from under the pointer.
                shortcutFeedback
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .navigationTitle("TilePilot")
            .task {
                if model.shortcutEntries.isEmpty && !model.isRefreshingShortcuts {
                    await model.refreshShortcuts()
                }
                model.ensureShortcutPresentationCachesIfNeeded()
            }
            .onAppear {
                model.ensureShortcutPresentationCachesIfNeeded()
            }
            .onChange(of: searchText) { _ in
                if isSearching {
                    isReordering = false
                }
            }
            .onChange(of: isReordering) { enabled in
                if enabled {
                    syncPinnedReorderDraft()
                } else {
                    reorderPinnedDraftIDs = []
                }
            }
            .onChange(of: model.pinnedShortcutContextItems.map(\.id)) { _ in
                if isReordering {
                    syncPinnedReorderDraft()
                }
            }
            .onDisappear {
                model.stopShortcutRecording()
            }
            .sheet(item: $optionsEntry) { entry in
                ShortcutOptionsSheet(entry: entry, title: model.featureDefinition(for: entry)?.title ?? model.shortcutTitle(entry))
                    .environmentObject(model)
            }
        }
    }

    // MARK: Top

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search actions or shortcuts", text: $searchText)
                    .textFieldStyle(.plain)
                    .onExitCommand { searchText = "" }
                if !searchText.isEmpty {
                    CatalogIconButton(systemImage: "xmark.circle.fill", help: "Clear search") { searchText = "" }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            Button(expandedSections == .all ? "Collapse All" : "Expand All") {
                expandedSections = expandedSections == .all ? .none : .all
            }
            .disabled(isSearching || isReordering)
        }
    }

    @ViewBuilder
    private var shortcutFeedback: some View {
        if let error = model.lastErrorMessage {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .textSelection(.enabled)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if let message = model.lastActionMessage {
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var issuesCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("\(model.shortcutParseIssues.count) lines were skipped while loading shortcuts.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(model.isRefreshingShortcuts ? "Reloading..." : "Reload") {
                Task { await model.refreshShortcuts() }
            }
            .disabled(model.isRefreshingShortcuts)
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button("Logs") {
                model.requestOpenCommandLog()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Categories

    private var catalog: some View {
        let sections = model.shortcutsCatalogSections(query: searchText)
        return ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                sections.first { $0.group == .tools }.map(categoryCard)
                if !isSearching {
                    rightClickMenuCard
                    ShortcutSettingsCard(isExpanded: $expandedSections[ExpandedShortcutSections.shortcutSettingsID])
                }
                ForEach(sections.filter { $0.group != .tools }) { categoryCard($0) }
                if isSearching, sections.isEmpty {
                    EmptyStateView(title: "No matches", systemImage: "keyboard", message: "Try fewer or shorter words.")
                }
            }
            // Clear of the scroll bar when macOS always shows it.
            .padding(.trailing, 4)
        }
    }

    private func categoryCard(_ section: ShortcutsCatalogSection) -> some View {
        CatalogCard(
            title: section.group.title,
            summary: section.group.summary,
            systemImage: section.group.systemImage,
            helpTopic: section.group.helpTopic,
            count: section.items.count,
            isTinted: section.group == .tools,
            isExpanded: isSearching ? .constant(true) : $expandedSections[section.id]
        ) {
            if let tab = section.group.editingTab, expandedSections[section.id] || isSearching {
                Button("Edit…") { model.requestOpenTilePilotTab(tab) }
                    .controlSize(.small)
                    .help("In \(tab.title)")
            }
        } rows: {
            ForEach(section.items) { catalogRow($0) }
        }
    }

    private var rightClickMenuCard: some View {
        let pinned = model.pinnedShortcutContextItems
        return CatalogCard(
            title: "Right-Click Menu",
            summary: "Pinned actions on the menu bar icon and window badges",
            systemImage: "pin.fill",
            helpTopic: .rightClickMenu,
            count: pinned.count,
            isExpanded: $expandedSections[ExpandedShortcutSections.rightClickMenuID]
        ) {
            if pinned.count > 1, expandedSections[ExpandedShortcutSections.rightClickMenuID] {
                reorderToggleButton
            }
        } rows: {
            ForEach(pinned) { pinnedRow($0) }
            CatalogNote {
                Text("Use the pins to change Pinned Actions. Quick Settings and TilePilot controls stay in the menu.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func catalogRow(_ item: ShortcutsDisplayItem) -> some View {
        switch item {
        case .featureRow(let row):
            if let tool = TilePilotTool(row.featureID) {
                toolRow(tool, row)
            } else {
                actionRow(row, title: row.shortTitle ?? row.title)
            }
        case .directionalFamily(let group, let bindings):
            directionRow(group, bindings, title: group.title)
        case .desktopJumpFamily(let entries):
            desktopRow("Go to Desktop", entries, desktop: model.desktopJumpTarget(from:))
            CatalogNote {
                Text("If a desktop doesn’t switch, turn on its key in")
                    .foregroundStyle(.secondary)
                Button("macOS Keyboard Shortcuts…") { model.openMissionControlKeyboardShortcuts() }
                    .buttonStyle(.link)
                    .help("Under Mission Control, turn on Switch to Desktop")
            }
        case .desktopMoveFamily(let entries):
            desktopRow("Move Window to Desktop", entries, desktop: model.desktopMoveTarget(from:))
        }
    }

    @ViewBuilder
    private func pinnedRow(_ item: PinnedShortcutContextItem) -> some View {
        switch item {
        case .feature(let row):
            if let tool = TilePilotTool(row.featureID) {
                toolRow(tool, row)
            } else {
                actionRow(row, title: row.title)
            }
        case .directional(let group, let bindings):
            directionRow(group, bindings, title: group.menuTitle)
        case .shortcut(let entry):
            actionRow(title: model.shortcutTitle(entry), description: model.shortcutSecondaryText(entry), featureID: nil, entry: entry, disabledReason: nil)
        }
    }

    /// A tool is more than one action, so its row says what it does and ends with a way into its own
    /// window or settings.
    private func toolRow(_ tool: TilePilotTool, _ row: FeatureControlRow) -> some View {
        let name = row.shortTitle ?? row.title
        let entrance = tool.settingsTab == nil ? "Open" : tool == .workArea && model.workAreas.isEmpty ? "Set Up…" : "Settings…"
        return CatalogRow(
            title: name, description: nil, systemImage: tool.systemImage, helpTopic: tool.helpTopic,
            isPinned: model.isFeaturePinned(tool.featureID),
            togglePin: { model.toggleFeaturePinned(tool.featureID) }
        ) {
            recorder(featureID: row.featureID, entry: row.shortcutEntry)
            if let reach = row.shortcutEntry.flatMap(model.shortcutReachText) { CatalogTag(text: reach) }
            alsoLinks(row.featureID.map(model.otherShortcutEntries(for:)) ?? [])
            Text(tool.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            toolSwitch(tool)
            Button {
                if let tab = tool.settingsTab {
                    model.requestOpenTilePilotTab(tab)
                } else {
                    model.runFeatureControl(tool.featureID)
                }
            } label: {
                Text(entrance)
                    .frame(width: 64)
            }
            .controlSize(.small)
            .disabled(tool.settingsTab == nil && row.disabledReason != nil)
            .help(tool.settingsTab.map { "In \($0.title)" } ?? row.disabledReason ?? row.title)
            .accessibilityLabel("\(entrance) \(name)")
        }
    }

    /// Work Area and Hold to Move & Resize stay on until they are turned off.
    @ViewBuilder
    private func toolSwitch(_ tool: TilePilotTool) -> some View {
        switch tool {
        case .workArea where !model.workAreas.isEmpty:
            Toggle("Use Work Areas", isOn: Binding(get: { model.hasEnabledWorkArea }, set: { _ in model.toggleAllWorkAreas() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        case .holdToMove:
            Toggle("Use Hold to Move & Resize", isOn: Binding(get: { model.holdToMoveSettings.enabled }, set: { model.setHoldToMoveEnabled($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        case .soloWindow, .windowPicker, .megamap, .workArea:
            EmptyView()
        }
    }

    private func actionRow(_ row: FeatureControlRow, title: String) -> some View {
        actionRow(title: title, description: row.description, featureID: row.featureID, entry: row.shortcutEntry, disabledReason: row.disabledReason)
    }

    private func actionRow(
        title: String,
        description: String?,
        featureID: FeatureControlID?,
        entry: ShortcutEntry?,
        disabledReason: String?
    ) -> some View {
        CatalogRow(
            title: title,
            description: entry?.warning == nil ? description : nil,
            isPinned: featureID.map(model.isFeaturePinned) ?? entry.map(model.isShortcutPinned) ?? false,
            togglePin: {
                if let featureID {
                    model.toggleFeaturePinned(featureID)
                } else if let entry {
                    model.toggleShortcutPinned(entry)
                }
            },
            sourceLine: entry?.sourceLine,
            openSource: { if let entry { model.openShortcutSource(entry) } },
            openOptions: entry.map { entry in { optionsEntry = entry } }
        ) {
            recorder(featureID: featureID, entry: entry)
            CatalogIconButton(systemImage: "play.fill", help: disabledReason ?? "Run \(title) now") {
                if let featureID {
                    model.runFeatureControl(featureID)
                } else if let entry {
                    model.runShortcut(entry)
                }
            }
            .disabled(disabledReason != nil)
            if let reach = entry.flatMap(model.shortcutReachText) { CatalogTag(text: reach) }
            alsoLinks(featureID.map(model.otherShortcutEntries(for:)) ?? [])
            if let warning = entry?.warning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(warning)
            }
        }
    }

    /// Left, down, up, and right on one line.
    private func directionRow(_ group: DirectionalShortcutGroup, _ bindings: [DirectionalShortcutBinding], title: String) -> some View {
        let entries = Dictionary(grouping: bindings, by: \.direction).mapValues { $0.map(\.entry) }
        return CatalogRow(
            title: title,
            description: group.explanation,
            isPinned: model.isDirectionalGroupPinned(group),
            togglePin: { model.toggleDirectionalGroupPinned(group) }
        ) {
            HStack(spacing: 14) {
                ForEach([DirectionalShortcutDirection.left, .down, .up, .right], id: \.self) { direction in
                    CatalogKey(label: direction.arrow, name: direction.label) {
                        if let entry = entries[direction]?.first {
                            recorder(featureID: nil, entry: entry, compactWidth: 84)
                        } else if group == .focusWindow {
                            recorder(featureID: model.focusFeatureID(for: direction), entry: nil, compactWidth: 84)
                        } else {
                            Text("—")
                                .foregroundStyle(.tertiary)
                                .frame(width: 84)
                        }
                    }
                }
            }
            alsoLinks(entries.values.flatMap { $0.dropFirst() }.sorted { $0.sourceLine < $1.sourceLine })
        }
    }

    private func desktopRow(_ title: String, _ entries: [ShortcutEntry], desktop: @escaping (String) -> Int?) -> some View {
        CatalogRow(title: title, description: nil) {
            WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 4) {
                ForEach(entries, id: \.stableKey) { entry in
                    let number = desktop(entry.command) ?? 0
                    CatalogKey(label: "\(number)", name: "Desktop \(number)") {
                        recorder(featureID: nil, entry: entry, compactWidth: 60)
                    }
                    .help(model.shortcutExplanation(entry))
                }
            }
            .padding(.vertical, 3)
        }
    }

    /// Records for the action when there is one, which adds or rewrites its line in TilePilot's part
    /// of skhdrc. Otherwise it rewrites the entry's own line.
    private func recorder(featureID: FeatureControlID?, entry: ShortcutEntry?, compactWidth: CGFloat? = nil) -> some View {
        // Only lines TilePilot wrote can be cleared from here, including one for a deleted template.
        let clearable = entry?.managedFeatureID.map(FeatureControlID.init(rawValue:))
        return ShortcutRecorderField(
            symbols: entry.map { model.displayShortcutComboSymbols($0) } ?? "",
            spelledOut: entry.map { [model.displayShortcutComboWords($0), model.shortcutReachText($0)].compactMap { $0 }.joined(separator: ", ") },
            isRecording: featureID.map { model.recordingFeatureID == $0 } ?? (model.recordingShortcutStableKey == entry?.stableKey),
            onRecord: {
                if let featureID {
                    model.beginShortcutRecording(for: featureID)
                } else if let entry {
                    model.beginShortcutRecording(for: entry)
                }
            },
            onCancelRecording: { model.stopShortcutRecording() },
            onClear: clearable.map { id in { model.removeShortcut(for: id) } },
            width: compactWidth ?? CatalogMetrics.recorderWidth,
            placeholder: compactWidth == nil ? "Record Shortcut" : "Record",
            isCompact: compactWidth != nil
        )
        .contextMenu {
            if let entry {
                Button("Shortcut Options…") { optionsEntry = entry }
                Button("Open Line \(entry.sourceLine) of skhdrc") { model.openShortcutSource(entry) }
            }
        }
    }

    /// Other lines in skhdrc that run the same action.
    @ViewBuilder
    private func alsoLinks(_ entries: [ShortcutEntry]) -> some View {
        if !entries.isEmpty {
            HStack(spacing: 6) {
                Text("also")
                    .foregroundStyle(.secondary)
                ForEach(entries, id: \.stableKey) { entry in
                    Button(model.displayShortcutComboSymbols(entry)) { model.openShortcutSource(entry) }
                        .buttonStyle(.link)
                        .help("Line \(entry.sourceLine) of skhdrc also runs this. Click to open it.")
                }
            }
            .font(.callout)
            .fixedSize()
        }
    }

    // MARK: Reordering the right-click menu

    private var reorderPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Label("Right-Click Menu", systemImage: "pin.fill")
                    .font(CatalogMetrics.headingFont)
                ContextHelpButton(topic: .rightClickMenu)
                Text("Drag to reorder")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
                Spacer(minLength: 0)
                reorderToggleButton
            }
            .padding(.horizontal, 8)

            List {
                ForEach(pinnedReorderItems) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.secondary)
                        Text(pinnedTitle(item))
                        Spacer(minLength: 8)
                        Text(pinnedShortcut(item) ?? "")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: CatalogMetrics.rowHeight)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowSeparator(.hidden)
                }
                .onMove(perform: movePinnedReorderItems)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private var reorderToggleButton: some View {
        Button {
            isReordering.toggle()
        } label: {
            if isReordering {
                Label("Done", systemImage: "checkmark")
            } else {
                Label("Reorder…", systemImage: "arrow.up.arrow.down")
            }
        }
        .controlSize(.small)
        .help(isReordering ? "Finish reordering the right-click menu" : "Change the order of pinned items in the right-click menu")
    }

    private var pinnedReorderItems: [PinnedShortcutContextItem] {
        let baseItems = model.pinnedShortcutContextItems
        let byID = Dictionary(uniqueKeysWithValues: baseItems.map { ($0.id, $0) })
        let ids = reorderPinnedDraftIDs.isEmpty ? baseItems.map(\.id) : reorderPinnedDraftIDs
        return ids.compactMap { byID[$0] }
    }

    private func pinnedTitle(_ item: PinnedShortcutContextItem) -> String {
        switch item {
        case .feature(let row): return row.title
        case .directional(let group, _): return group.menuTitle
        case .shortcut(let entry): return model.shortcutTitle(entry)
        }
    }

    private func pinnedShortcut(_ item: PinnedShortcutContextItem) -> String? {
        switch item {
        case .feature(let row): return row.assignedCombo.map { model.displayShortcutComboSymbols(from: $0) }
        case .directional: return nil
        case .shortcut(let entry): return model.displayShortcutComboSymbols(entry)
        }
    }

    private func syncPinnedReorderDraft() {
        let allIDs = model.pinnedShortcutContextItems.map(\.id)
        let kept = reorderPinnedDraftIDs.filter(allIDs.contains)
        reorderPinnedDraftIDs = kept + allIDs.filter { !kept.contains($0) }
    }

    private func movePinnedReorderItems(fromOffsets: IndexSet, toOffset: Int) {
        var nextIDs = reorderPinnedDraftIDs
        nextIDs.move(fromOffsets: fromOffsets, toOffset: toOffset)
        guard nextIDs != reorderPinnedDraftIDs else { return }
        reorderPinnedDraftIDs = nextIDs

        let pinnedSet = Set(nextIDs)
        var remainingPinned = nextIDs[...]
        let mergedIDs = model.flatShortcutsItems().map(\.id).map { id in
            if pinnedSet.contains(id), let replacement = remainingPinned.popFirst() {
                return replacement
            }
            return id
        }

        model.applyShortcutsCustomOrderIDs(mergedIDs)
        syncPinnedReorderDraft()
    }
}

private extension UnifiedControlGroup {
    var helpTopic: ContextHelpTopic? {
        switch self {
        case .tilingLayout: return .layoutOutcomes
        case .templates: return .templates
        case .workSets: return .workSets
        case .tools, .focusedWindow, .desktops, .keyboardTiling, .tilePilot, .custom: return nil
        }
    }

    /// The tab where the items in this category are made.
    var editingTab: TilePilotTab? {
        switch self {
        case .templates: return .templates
        case .workSets: return .workSets
        default: return nil
        }
    }
}

/// Columns shared by headings and rows, so names and shortcuts line up down the page.
enum CatalogMetrics {
    static let headingFont = Font.system(size: 15, weight: .semibold)
    static let inset: CGFloat = 12
    static let spacing: CGFloat = 8
    static let chevronWidth: CGFloat = 12
    static let iconWidth: CGFloat = 26
    static let titleWidth: CGFloat = 230
    static let recorderWidth: CGFloat = 150
    static let rowHeight: CGFloat = 30
    static let headingHeight: CGFloat = 38
    static let cornerRadius: CGFloat = 8

    /// Where names start, measured from the card's edge.
    static let titleX = inset + chevronWidth + spacing + iconWidth + spacing
}

/// A category: a heading larger than its rows, which opens and closes them.
struct CatalogCard<Accessory: View, Rows: View>: View {
    let title: String
    let summary: String
    let systemImage: String
    let helpTopic: ContextHelpTopic?
    let count: Int
    var isTinted = false
    @Binding var isExpanded: Bool
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let rows: Rows
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            if isExpanded {
                rows
            }
        }
        .padding(.bottom, isExpanded ? 6 : 0)
        .background(isTinted ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: CatalogMetrics.cornerRadius))
    }

    /// One button across the whole heading. The title sits on top without taking clicks; the ⓘ and
    /// any other control there take their own.
    private var heading: some View {
        ZStack {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text(summary)
                        .lineLimit(1)
                        .padding(.leading, CatalogMetrics.titleX + CatalogMetrics.titleWidth + CatalogMetrics.spacing)
                    Spacer(minLength: 0)
                    Text("\(count)")
                        .monospacedDigit()
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.trailing, CatalogMetrics.inset)
                .frame(height: CatalogMetrics.headingHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? "Open" : "Closed")
            .accessibilityHint(summary)
            .accessibilityAddTraits(.isHeader)

            HStack(spacing: 5) {
                HStack(spacing: CatalogMetrics.spacing) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: CatalogMetrics.chevronWidth)
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: CatalogMetrics.iconWidth)
                    Text(title)
                        .font(CatalogMetrics.headingFont)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                if let helpTopic {
                    ContextHelpButton(topic: helpTopic)
                }
                Spacer(minLength: 0)
                accessory
            }
            .padding(.leading, CatalogMetrics.inset)
            // Leaves the count uncovered.
            .padding(.trailing, 44)
        }
        .background(Color.primary.opacity(isHovering ? 0.05 : 0))
        .onHover { isHovering = $0 }
    }
}

/// One line in a category: a pin for the right-click menu, a name, and its shortcut or shortcuts.
/// With the pointer over it, also a link to its line in skhdrc and what it does.
struct CatalogRow<Shortcuts: View>: View {
    let title: String
    let description: String?
    var systemImage: String?
    var helpTopic: ContextHelpTopic?
    var isPinned = false
    /// Nil leaves out the pin, for rows that can't go in the right-click menu.
    var togglePin: (() -> Void)?
    var sourceLine: Int?
    var openSource: () -> Void = {}
    /// Nil for rows without a shortcut to set options for.
    var openOptions: (() -> Void)?
    @ViewBuilder let shortcuts: Shortcuts
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: CatalogMetrics.spacing) {
            ZStack {
                // Holds the width when there's no pin.
                Color.clear.frame(height: 1)
                if let togglePin {
                    CatalogIconButton(
                        systemImage: isPinned ? "pin.fill" : "pin",
                        help: isPinned ? "Remove from the right-click menu" : "Add to the right-click menu",
                        tint: isPinned ? .accentColor : .secondary,
                        action: togglePin
                    )
                }
            }
            .frame(width: CatalogMetrics.iconWidth)

            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
                    .help([title, description].compactMap { $0 }.joined(separator: "\n"))
                    .accessibilityHint(description ?? "")
                if let helpTopic {
                    ContextHelpButton(topic: helpTopic)
                }
            }
            .frame(width: CatalogMetrics.titleWidth, alignment: .leading)

            shortcuts

            if isHovering {
                if let openOptions {
                    CatalogIconButton(systemImage: "ellipsis.circle", help: "Press it twice, or choose its apps", action: openOptions)
                }
                if let sourceLine {
                    CatalogIconButton(systemImage: "doc.text", help: "Open line \(sourceLine) of skhdrc", action: openSource)
                }
                if let description {
                    Text(description)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, CatalogMetrics.titleX - CatalogMetrics.spacing - CatalogMetrics.iconWidth)
        .padding(.trailing, CatalogMetrics.inset)
        .frame(minHeight: CatalogMetrics.rowHeight)
        .background(Color.primary.opacity(isHovering ? 0.05 : 0))
        .overlay(alignment: .top) {
            Divider()
                .opacity(0.6)
                .padding(.leading, CatalogMetrics.titleX)
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// Small print under a row, lined up with the shortcuts.
private struct CatalogNote<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 4) {
            content
        }
        .font(.caption)
        .padding(.leading, CatalogMetrics.titleX + CatalogMetrics.titleWidth + CatalogMetrics.spacing)
        .padding(.bottom, 6)
    }
}

/// A labeled key in a row that has several, such as ← or a desktop number.
private struct CatalogKey<Recorder: View>: View {
    let label: String
    let name: String
    @ViewBuilder let recorder: Recorder

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 10)
                .accessibilityLabel(name)
            recorder
        }
    }
}

/// A few quiet words beside a shortcut, such as the apps it is off in.
struct CatalogTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

struct CatalogIconButton: View {
    let systemImage: String
    let help: String
    var tint: Color = .secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
