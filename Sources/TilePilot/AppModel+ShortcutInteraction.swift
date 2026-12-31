import Foundation

@MainActor
extension AppModel {
func displayShortcutComboWords(_ entry: ShortcutEntry) -> String {
    cachedShortcutComboWordsByStableKey[entry.stableKey] ?? parseShortcutComboDisplay(entry.combo).words
}

func displayShortcutComboSymbols(_ entry: ShortcutEntry) -> String {
    parseShortcutComboDisplay(entry.combo).symbols
}

func displayShortcutComboSymbolsSpaced(_ entry: ShortcutEntry) -> String {
    cachedShortcutComboSymbolsSpacedByStableKey[entry.stableKey] ?? parseShortcutComboDisplay(entry.combo).symbolsSpaced
}

func displayShortcutComboSymbols(from combo: String) -> String {
    parseShortcutComboDisplay(combo).symbols
}

func displayShortcutComboWords(from combo: String) -> String {
    parseShortcutComboDisplay(combo).words
}

func buildPinnedShortcutEntries(orderRank: [String: Int]) -> [ShortcutEntry] {
    var byKey: [String: ShortcutEntry] = [:]
    for entry in shortcutEntries {
        byKey[entry.stableKey] = entry
    }
    let fallbackRank = Dictionary(uniqueKeysWithValues: pinnedShortcutKeys.enumerated().map { ($0.element, $0.offset) })
    return pinnedShortcutKeys.compactMap { byKey[$0] }.sorted { lhs, rhs in
        let lhsOrder = orderRank[flatOrderID(for: lhs)] ?? Int.max
        let rhsOrder = orderRank[flatOrderID(for: rhs)] ?? Int.max
        if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
        let lhsFallback = fallbackRank[lhs.stableKey] ?? Int.max
        let rhsFallback = fallbackRank[rhs.stableKey] ?? Int.max
        if lhsFallback != rhsFallback { return lhsFallback < rhsFallback }
        return lhs.sourceLine < rhs.sourceLine
    }
}

func buildPinnedDirectionalGroupBindings(orderRank: [String: Int]) -> [(group: DirectionalShortcutGroup, bindings: [DirectionalShortcutBinding])] {
    let fallbackRank = Dictionary(uniqueKeysWithValues: pinnedDirectionalGroupIDs.enumerated().map { ($0.element, $0.offset) })
    let groups = pinnedDirectionalGroupIDs
        .compactMap(DirectionalShortcutGroup.init(rawValue:))
        .sorted { lhs, rhs in
            let lhsOrder = orderRank[flatOrderID(for: lhs)] ?? Int.max
            let rhsOrder = orderRank[flatOrderID(for: rhs)] ?? Int.max
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            let lhsFallback = fallbackRank[lhs.rawValue] ?? Int.max
            let rhsFallback = fallbackRank[rhs.rawValue] ?? Int.max
            return lhsFallback < rhsFallback
        }

    return groups.map { group in
        (group: group, bindings: directionalShortcutBindings(for: group))
    }
}

var pinnedShortcutContextItems: [PinnedShortcutContextItem] {
    cachedPinnedShortcutContextItems
}

/// Puts the pins in this order, for both right-click menus. Other rows keep their saved places.
func setPinOrder(_ ids: [String]) {
    let saved = flatShortcutsItems().map(\.id)
    var pins = ids.filter(Set(saved).contains)[...]
    let places = Set(pins)
    let order = saved.map { places.contains($0) ? pins.removeFirst() : $0 }
    guard order != shortcutsCustomOrderIDs else { return }
    shortcutsCustomOrderIDs = order
    persistShortcutsCustomOrderIDs()
    rebuildShortcutPresentationCaches()
}

/// A new pin goes after the others.
func movePinLast(_ id: String) {
    setPinOrder(pinnedShortcutContextItems.map(\.id).filter { $0 != id } + [id])
}

/// Says which pin came or went, so that one removed by accident is easy to put back.
func notePin(_ name: String, isNew: Bool) {
    lastActionMessage = isNew ? "Added \(name) to the right-click menu." : "Removed \(name) from the right-click menu."
    lastErrorMessage = nil
}

/// Nil for rows that can't be pinned: the ones with a key for each desktop.
func isPinned(_ item: ShortcutsDisplayItem) -> Bool? {
    switch item {
    case .featureRow(let row): return row.featureID.map(isFeaturePinned) ?? row.shortcutEntry.map(isShortcutPinned)
    case .directionalFamily(let group, _): return isDirectionalGroupPinned(group)
    case .desktopJumpFamily, .desktopMoveFamily: return nil
    }
}

func togglePin(_ item: ShortcutsDisplayItem) {
    switch item {
    case .featureRow(let row):
        if let featureID = row.featureID {
            toggleFeaturePinned(featureID)
        } else if let entry = row.shortcutEntry {
            toggleShortcutPinned(entry)
        }
    case .directionalFamily(let group, _): toggleDirectionalGroupPinned(group)
    case .desktopJumpFamily, .desktopMoveFamily: break
    }
}

func unpin(_ item: PinnedShortcutContextItem) {
    switch item {
    case .feature(let row): row.featureID.map(toggleFeaturePinned)
    case .directional(let group, _): toggleDirectionalGroupPinned(group)
    case .shortcut(let entry): toggleShortcutPinned(entry)
    }
}

func pinnedMenuTitle(_ row: FeatureControlRow, appName: String? = nil) -> String {
    if let appName, !appName.isEmpty {
        switch row.featureID?.rawValue {
        case "app.keep-on-top-when-floating": return "Keep \(appName) on Top"
        case "app.never-auto-tile": return "Never Auto-Tile \(appName)"
        default: break
        }
    }
    if row.featureID == Self.undoArrangementFeatureID, let arrangement = nextArrangement(redoing: false) {
        return "Undo \(arrangement.name)"
    }
    if row.featureID == Self.redoArrangementFeatureID, let arrangement = nextArrangement(redoing: true) {
        return "Redo \(arrangement.name)"
    }
    switch TilePilotTool(row.featureID) {
    case .soloWindow where soloWindowID != nil: return "Exit Solo Window"
    case .backdrop where backdrop.isOnDesktopInUse: return "Hide Backdrop"
    case .workArea where workAreas.isEmpty: return "Set Up Work Area…"
    case .workArea, .holdToMove: return row.shortTitle ?? row.title
    default: return row.title
    }
}

/// Whether something that stays on is on. Nil for other actions, and while a desktop's layout isn't known.
func switchState(_ id: FeatureControlID) -> Bool? {
    switch TilePilotTool(id) {
    case .workArea where !workAreas.isEmpty: return hasEnabledWorkArea
    case .holdToMove: return holdToMoveSettings.enabled
    default: break
    }
    switch QuickSetting(id) {
    case .tiling: return menuTilingState(for: desktopForQuickMenu())
    case .desktopScrub: return desktopScrubEnabled
    case .hoverFocus: return windowBehaviorPolicyDraft.hoverFocusMode != .off
    case .pointerFollowsFocus: return windowBehaviorPolicyDraft.mouseFollowsFocusEnabled
    case .windowBadges: return showWindowBadgeOverlay
    case .windowOutlines: return showWindowOutlineOverlay
    case .workAreaMenuBar: return isSystemBarSettingOn
    case nil: return nil
    }
}

/// A badge's menu switches tiling for the desktop its window is on, whichever has the keyboard.
func badgeTiling(windowID: Int) -> (desktop: Int, isOn: Bool)? {
    guard let desktop = (latestLiveStateSnapshot ?? liveStateSnapshot)?.windows.first(where: { $0.id == windowID })?.space,
          let isOn = desktopTilingEnabled(spaceIndex: desktop) else { return nil }
    return (desktop, isOn)
}

func setTilingFromBadge(desktop: Int, enabled: Bool) {
    if lastActionMessage != nil { lastActionMessage = nil }
    Self.$notesFailures.withValue(true) { setDesktopTilingEnabled(spaceIndex: desktop, enabled: enabled) }
}

/// What the switches in a badge's menu show. The badge is drawn again when this changes.
func badgeSwitchStates(windowID: Int) -> [Bool?] {
    let ids = TilePilotTool.allCases.map(\.featureID) + QuickSetting.allCases.filter { $0 != .tiling }.map(\.featureID)
    let tiling = badgeTiling(windowID: windowID)
    return ids.map(switchState) + [tiling?.isOn]
}

func runPinnedFeature(_ id: FeatureControlID, appContext: String? = nil, target: SoloMenuTarget? = nil) {
    if id.rawValue == "app.open-tilepilot" {
        openTilePilotDashboard()
        return
    }
    switch TilePilotTool(id) {
    case .soloWindow:
        guard soloWindowID != nil || target != nil else {
            reportFailure("Focus a window before opening the menu to use Solo Window.")
            return
        }
        soloWindow.toggle(menuTarget: target)
    case .workArea where workAreas.isEmpty:
        bringMainWindowForward(showing: .workArea)
    default:
        runFeatureControl(id, appContext: appContext)
    }
}

func buildPinnedShortcutContextItems(
    orderRank: [String: Int],
    pinnedFeatureRows: [FeatureControlRow],
    pinnedDirectionalBindings: [(group: DirectionalShortcutGroup, bindings: [DirectionalShortcutBinding])],
    pinnedEntries: [ShortcutEntry]
) -> [PinnedShortcutContextItem] {
    var items: [PinnedShortcutContextItem] = []

    items.append(contentsOf: pinnedFeatureRows.map(PinnedShortcutContextItem.feature))
    items.append(contentsOf: pinnedDirectionalBindings.map { PinnedShortcutContextItem.directional(group: $0.group, bindings: $0.bindings) })

    let nonFeaturePinnedShortcuts = pinnedEntries.filter { featureControlRow(forShortcutEntry: $0)?.featureID == nil }
    items.append(contentsOf: nonFeaturePinnedShortcuts.map(PinnedShortcutContextItem.shortcut))

    return items.sorted { lhs, rhs in
        let lhsRank = orderRank[pinnedContextOrderID(lhs)] ?? Int.max
        let rhsRank = orderRank[pinnedContextOrderID(rhs)] ?? Int.max
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        return pinnedContextOrderID(lhs) < pinnedContextOrderID(rhs)
    }
}

func isShortcutPinned(_ entry: ShortcutEntry) -> Bool {
    if let featureID = featureDefinition(for: entry)?.id {
        return isFeaturePinned(featureID)
    }
    return pinnedShortcutKeys.contains(entry.stableKey)
}

func isDirectionalGroupPinned(_ group: DirectionalShortcutGroup) -> Bool {
    pinnedDirectionalGroupIDs.contains(group.rawValue)
}

func toggleShortcutPinned(_ entry: ShortcutEntry) {
    if let featureID = featureDefinition(for: entry)?.id {
        toggleFeaturePinned(featureID)
        return
    }
    let isNew = !isShortcutPinned(entry)
    if isNew {
        pinnedShortcutKeys.append(entry.stableKey)
    } else {
        pinnedShortcutKeys.removeAll { $0 == entry.stableKey }
    }
    persistPinnedShortcutKeys()
    rebuildShortcutPresentationCaches()
    if isNew { movePinLast(flatOrderID(for: entry)) }
    notePin(shortcutTitle(entry), isNew: isNew)
}

func toggleDirectionalGroupPinned(_ group: DirectionalShortcutGroup) {
    let isNew = !isDirectionalGroupPinned(group)
    if isNew {
        pinnedDirectionalGroupIDs.append(group.rawValue)
    } else {
        pinnedDirectionalGroupIDs.removeAll { $0 == group.rawValue }
    }
    persistPinnedDirectionalGroupIDs()
    rebuildShortcutPresentationCaches()
    if isNew { movePinLast(flatOrderID(for: group)) }
    notePin(group.menuTitle, isNew: isNew)
}

func runShortcut(_ entry: ShortcutEntry) {
    runShortcutCommand(entry.command, shortcutLabel: "\(entry.combo) - \(shortcutExplanation(entry))")
}

func runPinnedShortcut(stableKey: String) {
    guard let entry = shortcutEntries.first(where: { $0.stableKey == stableKey }) else {
        lastErrorMessage = "Pinned shortcut is no longer in skhdrc. Open Shortcuts to refresh or unpin it."
        lastActionMessage = nil
        return
    }
    if let featureID = featureDefinition(for: entry)?.id {
        runFeatureControl(featureID)
        return
    }
    runShortcut(entry)
}

func directionalShortcutBindings(for group: DirectionalShortcutGroup) -> [DirectionalShortcutBinding] {
    shortcutEntries.compactMap { entry in
        guard let binding = directionalShortcutBinding(for: entry), binding.group == group else { return nil }
        return binding
    }
    .sorted { lhs, rhs in
        if lhs.direction.sortRank != rhs.direction.sortRank { return lhs.direction.sortRank < rhs.direction.sortRank }
        return lhs.entry.sourceLine < rhs.entry.sourceLine
    }
}

func parseShortcutComboDisplay(_ combo: String) -> (symbols: String, symbolsSpaced: String, words: String) {
    let presses = combo.split(separator: ",").map { parseShortcutPressDisplay(String($0)) }
    guard presses.count > 1 else { return parseShortcutPressDisplay(combo) }
    let isTwice = presses.count == 2 && presses[0].symbols == presses[1].symbols
    return (
        presses.map(\.symbols).joined(separator: " "),
        presses.map(\.symbolsSpaced).joined(separator: ", "),
        isTwice ? "\(presses[0].words), twice" : presses.map(\.words).joined(separator: ", then ")
    )
}

private func parseShortcutPressDisplay(_ combo: String) -> (symbols: String, symbolsSpaced: String, words: String) {
    let trimmed = combo.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return ("", "", combo) }

    let separatorIndex = trimmed.lastIndex(of: "-")
    let modifiersPart = separatorIndex.map { String(trimmed[..<$0]) } ?? ""
    let keyPartRaw = separatorIndex.map { String(trimmed[trimmed.index(after: $0)...]) } ?? trimmed

    let modifierTokens = modifiersPart
        .split(separator: "+")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    let keyTokens = keyPartRaw
        .split(whereSeparator: \.isWhitespace)
        .map(String.init)
        .filter { !$0.isEmpty }

    var modifierWords: [String] = []
    var modifierSymbols: [String] = []
    for token in modifierTokens {
        let lower = token.lowercased()
        switch lower {
        case "alt":
            modifierWords.append("Option")
            modifierSymbols.append("⌥")
        case "cmd":
            modifierWords.append("Command")
            modifierSymbols.append("⌘")
        case "ctrl":
            modifierWords.append("Control")
            modifierSymbols.append("⌃")
        case "shift":
            modifierWords.append("Shift")
            modifierSymbols.append("⇧")
        case "fn":
            modifierWords.append("Fn")
            modifierSymbols.append("fn")
        case "hyper":
            modifierWords.append("Hyper")
            modifierSymbols.append("⌃⌥⇧⌘")
        default:
            modifierWords.append(token)
            modifierSymbols.append(token)
        }
    }

    let keyWordTokens = (keyTokens.isEmpty ? [keyPartRaw.trimmingCharacters(in: .whitespacesAndNewlines)] : keyTokens).filter { !$0.isEmpty }
    let keyWords = keyWordTokens.map { displayKeyWord(lower: $0.lowercased(), original: $0) }
    let keySymbols = keyWordTokens.map { displayKeySymbol(lower: $0.lowercased(), original: $0) }

    let words = (modifierWords + keyWords).joined(separator: " + ")
    let keySymbolPart = keySymbols.joined(separator: keySymbols.count > 1 ? " " : "")
    let symbolTokens = modifierSymbols + (keySymbolPart.isEmpty ? [] : [keySymbolPart])
    let symbols = symbolTokens.joined()
    let symbolsSpaced = symbolTokens.joined(separator: " ")
    return (symbols, symbolsSpaced, words.isEmpty ? combo : words)
}

private func displayKeyWord(lower: String, original: String) -> String {
    switch lower {
    case "return", "enter": return "Return"
    case "escape", "esc": return "Escape"
    case "space": return "Space"
    case "tab": return "Tab"
    case "left": return "Left Arrow"
    case "right": return "Right Arrow"
    case "up": return "Up Arrow"
    case "down": return "Down Arrow"
    case "grave", "backtick": return "` / ~"
    case "0x32": return "` / ~"
    case "mouse1": return "Left Click"
    case "mouse2": return "Right Click"
    case "mouse3": return "Middle Click"
    case "mouse4": return "Mouse Button 4 (Back)"
    case "mouse5": return "Mouse Button 5 (Forward)"
    default:
        if original.count == 1 { return original.uppercased() }
        return original
    }
}

private func displayKeySymbol(lower: String, original: String) -> String {
    switch lower {
    case "return", "enter": return "↩"
    case "escape", "esc": return "⎋"
    case "space": return "␣"
    case "tab": return "⇥"
    case "left": return "←"
    case "right": return "→"
    case "up": return "↑"
    case "down": return "↓"
    case "grave", "backtick": return "~"
    case "0x32": return "~"
    case "mouse1": return "Left Click"
    case "mouse2": return "Right Click"
    case "mouse3": return "Middle Click"
    case "mouse4": return "Button 4"
    case "mouse5": return "Button 5"
    default:
        if original.count == 1 { return original.uppercased() }
        return original
    }
}
}
