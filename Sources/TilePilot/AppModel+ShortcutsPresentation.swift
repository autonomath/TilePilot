import Foundation
import SwiftUI

@MainActor
extension AppModel {
func buildUnifiedControlRows() -> [UnifiedControlRow] {
    var byIntent: [String: UnifiedControlRow] = [:]
    var actionIDsBoundToShortcut: Set<TilePilotActionID> = []

    for entry in shortcutEntries {
        let intent = shortcutIntentKey(for: entry)
        // Keep the line TilePilot manages when another line does the same thing.
        if entry.managedFeatureID == nil, byIntent[intent]?.shortcutEntry?.managedFeatureID != nil { continue }
        let group = unifiedGroup(for: entry)
        let matchingAction = matchingActionID(forShortcutIntentKey: intent)
        if let matchingAction {
            actionIDsBoundToShortcut.insert(matchingAction)
        }

        let row = UnifiedControlRow(
            id: "shortcut-\(entry.stableKey)",
            group: group,
            title: shortcutTitle(entry),
            description: shortcutExplanation(entry),
            shortcutEntry: entry,
            actionID: matchingAction,
            secondaryActionIDs: [],
            disabledReason: matchingAction.flatMap { actionCard(for: $0)?.disabledReason },
            intentKey: intent,
            featureID: nil
        )
        byIntent[intent] = row
    }

    for card in actionCards {
        let intent = actionIntentKey(for: card.id)
        if var existing = byIntent[intent] {
            if existing.actionID == nil {
                existing = UnifiedControlRow(
                    id: existing.id,
                    group: existing.group,
                    title: existing.title,
                    description: existing.description,
                    shortcutEntry: existing.shortcutEntry,
                    actionID: card.id,
                    secondaryActionIDs: existing.secondaryActionIDs,
                    disabledReason: card.disabledReason,
                    intentKey: existing.intentKey,
                    featureID: existing.featureID
                )
                byIntent[intent] = existing
            } else if existing.actionID != card.id {
                var secondary = existing.secondaryActionIDs
                secondary.append(card.id)
                var dedupedSecondary: [TilePilotActionID] = []
                for actionID in secondary where !dedupedSecondary.contains(actionID) {
                    dedupedSecondary.append(actionID)
                }
                existing = UnifiedControlRow(
                    id: existing.id,
                    group: existing.group,
                    title: existing.title,
                    description: existing.description,
                    shortcutEntry: existing.shortcutEntry,
                    actionID: existing.actionID,
                    secondaryActionIDs: dedupedSecondary,
                    disabledReason: existing.disabledReason ?? card.disabledReason,
                    intentKey: existing.intentKey,
                    featureID: existing.featureID
                )
                byIntent[intent] = existing
            }
            continue
        }

        if actionIDsBoundToShortcut.contains(card.id) {
            continue
        }

        let group = unifiedGroup(forActionCategory: card.category)
        byIntent[intent] = UnifiedControlRow(
            id: "action-\(card.id.rawValue)",
            group: group,
            title: card.title,
            description: card.subtitle,
            shortcutEntry: nil,
            actionID: card.id,
            secondaryActionIDs: [],
            disabledReason: card.disabledReason,
            intentKey: intent,
            featureID: nil
        )
    }

    return byIntent.values.sorted { lhs, rhs in
        if lhs.group.sortRank != rhs.group.sortRank { return lhs.group.sortRank < rhs.group.sortRank }
        if lhs.title != rhs.title { return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending }
        return lhs.id < rhs.id
    }
}

var featureControlRows: [FeatureControlRow] {
    cachedFeatureControlRows
}

func buildFeatureControlRows(from baseRows: [UnifiedControlRow]) -> [FeatureControlRow] {
    var usedFeatureIDs: Set<FeatureControlID> = []
    var result: [FeatureControlRow] = []
    var featureRowsByID: [FeatureControlID: FeatureControlRow] = [:]
    var seenNonFeatureSignatures: Set<String> = []

    for row in baseRows {
        let mappedDefinition = row.shortcutEntry.flatMap(featureDefinition(for:))
            ?? row.actionID.flatMap(featureDefinition(forActionID:))
        if let mappedDefinition {
            usedFeatureIDs.insert(mappedDefinition.id)
        }
        let disabledReason = mappedDefinition.map { featureDisabledReason(for: $0) } ?? row.disabledReason
        let candidate = FeatureControlRow(
            id: mappedDefinition.map { "feature-\($0.id.rawValue)" } ?? row.id,
            featureID: mappedDefinition?.id,
            group: mappedDefinition?.group ?? row.group,
            title: mappedDefinition?.title ?? row.title,
            description: mappedDefinition?.description ?? row.description,
            shortcutEntry: row.shortcutEntry,
            actionID: mappedDefinition?.actionID ?? row.actionID,
            preferredCommand: mappedDefinition?.preferredCommand,
            assignedCombo: row.shortcutEntry?.combo,
            disabledReason: disabledReason,
            shortTitle: mappedDefinition?.shortTitle
        )
        if let featureID = candidate.featureID {
            if let existing = featureRowsByID[featureID] {
                featureRowsByID[featureID] = preferredFeatureRow(existing: existing, candidate: candidate)
            } else {
                featureRowsByID[featureID] = candidate
            }
        } else {
            let signature = nonFeatureRowSignature(candidate)
            if seenNonFeatureSignatures.insert(signature).inserted {
                result.append(candidate)
            }
        }
    }

    result.append(contentsOf: featureRowsByID.values)

    for definition in featureDefinitions where !usedFeatureIDs.contains(definition.id) {
        let disabledReason = featureDisabledReason(for: definition)
        result.append(
            FeatureControlRow(
                id: "feature-\(definition.id.rawValue)",
                featureID: definition.id,
                group: definition.group,
                title: definition.title,
                description: definition.description,
                shortcutEntry: nil,
                actionID: definition.actionID,
                preferredCommand: definition.preferredCommand,
                assignedCombo: nil,
                disabledReason: disabledReason,
                shortTitle: definition.shortTitle
            )
        )
    }

    return result.sorted { lhs, rhs in
        if lhs.group.sortRank != rhs.group.sortRank { return lhs.group.sortRank < rhs.group.sortRank }
        let lhsPriority = featureControlRowSortPriority(lhs)
        let rhsPriority = featureControlRowSortPriority(rhs)
        if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
        if lhs.title != rhs.title { return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending }
        return lhs.id < rhs.id
    }
}

/// Tools and layout actions have a set order, and Work Sets go one set at a time. Other categories
/// go by name, with TilePilot's own actions ahead of other skhdrc lines.
func featureControlRowSortPriority(_ row: FeatureControlRow) -> Int {
    if let tool = TilePilotTool(row.featureID) { return TilePilotTool.allCases.firstIndex(of: tool) ?? 0 }
    if row.group == .workSets, let featureID = row.featureID {
        if let id = workSetID(from: featureID) ?? workSetIDForAssignWindowFeature(from: featureID) {
            return 1 + (workSets.firstIndex { $0.id == id } ?? workSets.count)
        }
        return 0
    }
    guard row.group == .tilingLayout else { return row.featureID == nil ? 2_000 : 1_000 }
    if let featureID = row.featureID {
        switch featureID.rawValue {
        case "screen.set-floating-all-visible": return 10
        case "screen.set-tiled-all-visible": return 20
        case "screen.bring-floating-front": return 25
        case "screen.grid-floating": return 30
        case "screen.grid-auto-tiled": return 40
        case "screen.undo-arrangement": return 46
        case "screen.redo-arrangement": return 47
        case "screen.balance-current-desktop": return 50
        case "screen.current-desktop-tiling-on": return 55
        case "screen.current-desktop-tiling-off": return 56
        case "screen.layout-bsp-balance": return 60
        case "action.layout-stack": return 70
        case "screen.rotate-layout": return 80
        default: return 500
        }
    }

    let command = row.shortcutEntry?.command.lowercased() ?? row.preferredCommand?.lowercased() ?? ""
    if command.contains("yabai -m space --rotate") { return 80 }
    if command.contains("yabai -m space --layout stack") { return 70 }
    if command.contains("yabai -m space --layout float") { return 56 }
    if command.contains("yabai -m space --layout bsp"), !command.contains("space --balance") { return 55 }
    if command.contains("yabai -m space --layout bsp") { return 60 }
    if command.contains("yabai -m space --balance") { return 50 }
    return 500
}

func shortcutsCatalogGroup(for item: ShortcutsDisplayItem) -> UnifiedControlGroup {
    switch item {
    case .featureRow(let row): return row.group
    case .directionalFamily: return .keyboardTiling
    case .desktopJumpFamily, .desktopMoveFamily: return .desktops
    }
}

/// The page's categories, each with its rows. A search keeps the rows whose name, category, or
/// shortcut has every word, and looks in descriptions only when none do. The order is always the
/// same; reordering the right-click menu doesn't move rows here.
func shortcutsCatalogSections(query: String = "") -> [ShortcutsCatalogSection] {
    let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init).filter { $0 != "+" && $0 != "-" }
    let all = buildFlatShortcutsItemsBaseOrder()
    var items = all
    if !words.isEmpty {
        items = all.filter { shortcutsCatalogText(for: $0).containsEvery(words) }
        if items.isEmpty {
            items = all.filter { (shortcutsCatalogText(for: $0) + "\n" + shortcutsCatalogDescription(for: $0)).containsEvery(words) }
        }
    }
    let byGroup = Dictionary(grouping: items, by: shortcutsCatalogGroup(for:))
    return UnifiedControlGroup.allCases.compactMap { group in
        byGroup[group].map { ShortcutsCatalogSection(group: group, items: $0) }
    }
}

/// A row's name, category, and shortcuts, as symbols, as words, and as written in skhdrc. A line
/// TilePilot doesn't name also counts by its command. Others would all match "open".
private func shortcutsCatalogText(for item: ShortcutsDisplayItem) -> String {
    var parts = [shortcutsCatalogGroup(for: item).title]
    let entries: [ShortcutEntry]
    switch item {
    case .featureRow(let row):
        parts.append(row.title)
        if row.featureID == nil, let command = row.shortcutEntry?.command { parts.append(command) }
        entries = [row.shortcutEntry].compactMap { $0 } + (row.featureID.map(otherShortcutEntries(for:)) ?? [])
    case .directionalFamily(let directions, let bindings):
        parts += ["i3", directions.title, "window left down up right"]
        entries = bindings.map(\.entry)
    case .desktopJumpFamily(let desktops):
        parts.append("Go to Desktop, jump, switch space")
        entries = desktops
    case .desktopMoveFamily(let desktops):
        parts.append("Move Window to Desktop, send to space")
        entries = desktops
    }
    for entry in entries {
        parts += [entry.combo, displayShortcutComboWords(entry), displayShortcutComboSymbols(entry)]
    }
    return parts.joined(separator: "\n").lowercased()
}

private func shortcutsCatalogDescription(for item: ShortcutsDisplayItem) -> String {
    switch item {
    case .featureRow(let row): return row.description.lowercased()
    case .directionalFamily(let directions, _): return directions.explanation.lowercased()
    case .desktopJumpFamily, .desktopMoveFamily: return ""
    }
}

/// Every row in one list, in the right-click menu's order.
func flatShortcutsItems() -> [ShortcutsDisplayItem] {
    applyShortcutsCustomOrder(buildFlatShortcutsItemsBaseOrder())
}

func applyShortcutsCustomOrderIDs(_ ids: [String]) {
    let normalized = Array(NSOrderedSet(array: ids)) as? [String] ?? ids
    guard normalized != shortcutsCustomOrderIDs else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
        shortcutsCustomOrderIDs = normalized
    }
    persistShortcutsCustomOrderIDs()
    rebuildShortcutPresentationCaches()
}

/// The category order. Direction keys and numbered desktops each become one row, ahead of the
/// other rows in their category.
private func buildFlatShortcutsItemsBaseOrder() -> [ShortcutsDisplayItem] {
    var desktopJumpEntries: [ShortcutEntry] = []
    var desktopMoveEntries: [ShortcutEntry] = []
    var rows: [ShortcutsDisplayItem] = []

    for row in featureControlRows {
        // Focus always has a row, so a direction without a shortcut can be recorded there.
        if row.featureID.flatMap(focusDirection(for:)) != nil { continue }
        if let entry = row.shortcutEntry {
            if directionalShortcutBinding(for: entry) != nil { continue }
            if desktopJumpTarget(from: entry.command) != nil {
                desktopJumpEntries.append(entry)
                continue
            }
            if desktopMoveTarget(from: entry.command) != nil {
                desktopMoveEntries.append(entry)
                continue
            }
        }
        rows.append(.featureRow(row))
    }

    func byDesktop(_ entries: [ShortcutEntry], _ target: (String) -> Int?) -> [ShortcutEntry] {
        entries.sorted { (target($0.command) ?? .max, $0.sourceLine) < (target($1.command) ?? .max, $1.sourceLine) }
    }
    var families: [ShortcutsDisplayItem] = DirectionalShortcutGroup.allCases.compactMap { group in
        let bindings = directionalShortcutBindings(for: group)
        return bindings.isEmpty && group != .focusWindow ? nil : .directionalFamily(group: group, bindings: bindings)
    }
    if !desktopJumpEntries.isEmpty {
        families.append(.desktopJumpFamily(entries: byDesktop(desktopJumpEntries, desktopJumpTarget(from:))))
    }
    if !desktopMoveEntries.isEmpty {
        families.append(.desktopMoveFamily(entries: byDesktop(desktopMoveEntries, desktopMoveTarget(from:))))
    }

    let items = Dictionary(grouping: families + rows, by: shortcutsCatalogGroup(for:))
    return UnifiedControlGroup.allCases.flatMap { items[$0] ?? [] }
}

/// The direction a Focus action goes, for the actions that share the Focus row.
func focusDirection(for featureID: FeatureControlID) -> DirectionalShortcutDirection? {
    DirectionalShortcutDirection.allCases.first { focusFeatureID(for: $0) == featureID }
}

func focusFeatureID(for direction: DirectionalShortcutDirection) -> FeatureControlID {
    FeatureControlID(rawValue: "action.focus-\(direction.rawValue)")
}

private func applyShortcutsCustomOrder(_ items: [ShortcutsDisplayItem]) -> [ShortcutsDisplayItem] {
    var byID: [String: ShortcutsDisplayItem] = [:]
    for item in items {
        byID[item.id] = item
    }
    var ordered: [ShortcutsDisplayItem] = []
    var seen: Set<String> = []

    for id in shortcutsCustomOrderIDs {
        guard let item = byID[id], seen.insert(id).inserted else { continue }
        ordered.append(item)
    }
    for item in items {
        guard seen.insert(item.id).inserted else { continue }
        ordered.append(item)
    }
    return ordered
}

func reconcileShortcutsCustomOrderIDsToCurrentItems() {
    let availableIDs = buildFlatShortcutsItemsBaseOrder().map(\.id)
    let availableSet = Set(availableIDs)
    var reconciled: [String] = []
    var seen: Set<String> = []

    for id in shortcutsCustomOrderIDs where availableSet.contains(id) {
        guard seen.insert(id).inserted else { continue }
        reconciled.append(id)
    }
    for id in availableIDs where !seen.contains(id) {
        seen.insert(id)
        reconciled.append(id)
    }

    if reconciled != shortcutsCustomOrderIDs {
        shortcutsCustomOrderIDs = reconciled
        persistShortcutsCustomOrderIDs()
    }
}

func flatOrderID(for row: FeatureControlRow) -> String {
    if let featureID = row.featureID {
        return "feature.\(featureID.rawValue)"
    }
    if let stableKey = row.shortcutEntry?.stableKey {
        return "shortcut.\(stableKey)"
    }
    if let actionID = row.actionID {
        return "action.\(actionID.rawValue)"
    }
    return "row.\(row.id)"
}

func flatOrderID(for group: DirectionalShortcutGroup) -> String {
    "directional.\(group.rawValue)"
}

func flatOrderID(for entry: ShortcutEntry) -> String {
    if let featureID = featureDefinition(for: entry)?.id {
        return "feature.\(featureID.rawValue)"
    }
    return "shortcut.\(entry.stableKey)"
}

func desktopJumpTarget(from command: String) -> Int? {
    let c = FeatureCommandNormalizer.desktopEquivalent(command).lowercased()
    guard !c.contains("yabai -m window --space") else { return nil }
    guard let range = c.range(of: "yabai -m space --focus ") else { return nil }
    let suffix = c[range.upperBound...]
    let digits = suffix.prefix { $0.isNumber }
    return Int(digits)
}

func desktopMoveTarget(from command: String) -> Int? {
    let c = FeatureCommandNormalizer.desktopEquivalent(command).lowercased()
    guard let range = c.range(of: "yabai -m window --space ") else { return nil }
    let suffix = c[range.upperBound...]
    let digits = suffix.prefix { $0.isNumber }
    return Int(digits)
}

func pinnedContextOrderID(_ item: PinnedShortcutContextItem) -> String {
    switch item {
    case .feature(let row):
        return flatOrderID(for: row)
    case .directional(let group, _):
        return flatOrderID(for: group)
    case .shortcut(let entry):
        return flatOrderID(for: entry)
    }
}

func buildFlatShortcutsOrderRankByID() -> [String: Int] {
    let orderedIDs = applyShortcutsCustomOrder(buildFlatShortcutsItemsBaseOrder()).map(\.id)
    return Dictionary(uniqueKeysWithValues: orderedIDs.enumerated().map { ($0.element, $0.offset) })
}

private func preferredFeatureRow(existing: FeatureControlRow, candidate: FeatureControlRow) -> FeatureControlRow {
    // Recording rewrites the line under this feature's marker, so show that line.
    if let featureID = candidate.featureID?.rawValue {
        let existingIsManaged = existing.shortcutEntry?.managedFeatureID == featureID
        let candidateIsManaged = candidate.shortcutEntry?.managedFeatureID == featureID
        if existingIsManaged != candidateIsManaged { return candidateIsManaged ? candidate : existing }
    }
    if existing.shortcutEntry == nil, candidate.shortcutEntry != nil { return candidate }
    if existing.shortcutEntry != nil, candidate.shortcutEntry == nil { return existing }
    if existing.disabledReason != nil, candidate.disabledReason == nil { return candidate }
    if existing.assignedCombo == nil, candidate.assignedCombo != nil { return candidate }
    if let existingLine = existing.shortcutEntry?.sourceLine,
       let candidateLine = candidate.shortcutEntry?.sourceLine,
       candidateLine < existingLine {
        return candidate
    }
    return existing
}

private func nonFeatureRowSignature(_ row: FeatureControlRow) -> String {
    let combo = row.assignedCombo ?? ""
    let action = row.actionID?.rawValue ?? ""
    let command = row.shortcutEntry?.command ?? row.preferredCommand ?? ""
    return "\(row.group.rawValue)|\(row.title)|\(combo)|\(action)|\(command)"
}

func buildPinnedFeatureControlRows(orderRank: [String: Int]) -> [FeatureControlRow] {
    var byID: [String: FeatureControlRow] = [:]
    for row in featureControlRows {
        guard let id = row.featureID else { continue }
        byID[id.rawValue] = row
    }
    let fallbackRank = Dictionary(uniqueKeysWithValues: pinnedFeatureControlIDs.enumerated().map { ($0.element, $0.offset) })
    return pinnedFeatureControlIDs.compactMap { byID[$0] }.sorted { lhs, rhs in
        let lhsOrder = orderRank[flatOrderID(for: lhs)] ?? Int.max
        let rhsOrder = orderRank[flatOrderID(for: rhs)] ?? Int.max
        if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
        let lhsFallback = lhs.featureID.flatMap { fallbackRank[$0.rawValue] } ?? Int.max
        let rhsFallback = rhs.featureID.flatMap { fallbackRank[$0.rawValue] } ?? Int.max
        if lhsFallback != rhsFallback { return lhsFallback < rhsFallback }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
}

func featureControlRow(forShortcutEntry entry: ShortcutEntry) -> FeatureControlRow? {
    cachedFeatureControlRowByShortcutStableKey[entry.stableKey]
}

func featureControlRow(forID featureID: FeatureControlID) -> FeatureControlRow? {
    cachedFeatureControlRowByFeatureID[featureID.rawValue]
}

func otherShortcutEntries(for featureID: FeatureControlID) -> [ShortcutEntry] {
    cachedOtherShortcutEntriesByFeatureID[featureID.rawValue] ?? []
}

func isFeaturePinned(_ featureID: FeatureControlID) -> Bool {
    pinnedFeatureControlIDs.contains(featureID.rawValue)
}

func toggleFeaturePinned(_ featureID: FeatureControlID) {
    if isFeaturePinned(featureID) {
        pinnedFeatureControlIDs.removeAll { $0 == featureID.rawValue }
        lastActionMessage = "Removed feature from right-click menu."
    } else {
        pinnedFeatureControlIDs.append(featureID.rawValue)
        pinnedFeatureControlIDs = Array(NSOrderedSet(array: pinnedFeatureControlIDs)) as? [String] ?? pinnedFeatureControlIDs
        lastActionMessage = "Pinned feature to right-click menu."
    }
    persistPinnedFeatureControlIDs()
    rebuildShortcutPresentationCaches()
    lastErrorMessage = nil
}
}

private extension String {
    /// A single letter or digit has to stand alone, so "option d" finds the D key and not every
    /// name with a d in it.
    func containsEvery(_ words: [String]) -> Bool {
        let tokens = Set(split { !$0.isLetter && !$0.isNumber })
        return words.allSatisfy { word in
            if word.count == 1, word.allSatisfy({ $0.isLetter || $0.isNumber }) { return tokens.contains(Substring(word)) }
            return contains(word)
        }
    }
}
