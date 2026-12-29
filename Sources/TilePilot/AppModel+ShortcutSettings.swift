import AppKit

/// Shortcut Settings in Actions & Shortcuts: apps where shortcuts are off, ⌘Q twice, and keys that
/// press other keys. All of it lives in skhdrc, in TilePilot's part.
@MainActor
extension AppModel {
    // MARK: - Apps where shortcuts are off

    var appsWithoutShortcuts: [ShortcutFile.QuietApp] { shortcutFile?.quietApps ?? [] }

    /// Whether TilePilot wrote the line, so it can take the app off again.
    func canTurnShortcutsBackOn(in app: ShortcutFile.QuietApp) -> Bool {
        shortcutFile?.statement(below: ManagedShortcuts.quietAppsMarker)?.line == app.line
    }

    func turnShortcutsOff(in name: String) {
        guard !appsWithoutShortcuts.contains(where: { $0.name.lowercased() == name.lowercased() }) else { return }
        setQuietApps(saying: "Shortcuts are off in \(name).") { $0.append(name) }
    }

    func turnShortcutsBackOn(in name: String) {
        setQuietApps(saying: "Shortcuts work in \(name) again.") { $0.removeAll { $0 == name } }
    }

    private func setQuietApps(saying message: String, _ change: @escaping (inout [String]) -> Void) {
        changeManagedShortcuts(saying: message) { body in
            let marker = ManagedShortcuts.quietAppsMarker
            var names = ManagedShortcuts.statement(below: marker, in: body).map { ShortcutFile($0) { _ in nil }.quietApps.map(\.name) } ?? []
            change(&names)
            return ManagedShortcuts.setting(ManagedShortcuts.quietAppsStatement(names), below: marker, in: body)
        }
    }

    // MARK: - ⌘Q twice

    var quitTwiceShortcut: ShortcutFile.Statement? {
        shortcutFile?.keySenders.first { $0.shortcut.map(ManagedShortcuts.isQuitTwice) ?? false }
    }

    /// Off again only when TilePilot wrote the line.
    var canChangeQuitTwice: Bool {
        guard let current = quitTwiceShortcut else { return true }
        return shortcutFile?.statement(below: ManagedShortcuts.quitTwiceMarker)?.line == current.line
    }

    func setQuitTwice(_ isOn: Bool) {
        changeManagedShortcuts(saying: isOn ? "Press ⌘Q twice to quit an app." : "⌘Q quits right away again.") {
            ManagedShortcuts.setting(isOn ? ManagedShortcuts.quitTwice : nil, below: ManagedShortcuts.quitTwiceMarker, in: $0)
        }
    }

    // MARK: - Keys that press other keys

    var keySenders: [ShortcutFile.Statement] {
        (shortcutFile?.keySenders ?? []).filter { !($0.shortcut.map(ManagedShortcuts.isQuitTwice) ?? false) }
    }

    func isManaged(_ statement: ShortcutFile.Statement) -> Bool {
        shortcutFile?.managedLines.contains(statement.line) ?? false
    }

    func addKeySender(keys: String, pressing target: String) {
        guard !shortcutIsTaken(keys) else { return }
        changeManagedShortcuts(saying: "\(displayShortcutComboSymbols(from: keys)) now presses \(displayShortcutComboSymbols(from: target)).") {
            ManagedShortcuts.adding(ShortcutStatement(presses: [keys], elsewhere: .press(target)).text, to: $0)
        }
    }

    func changeKeySender(_ sender: ShortcutFile.Statement, keys: String? = nil, pressing target: String? = nil) {
        guard let current = sender.shortcut else { return }
        if let keys, shortcutIsTaken(keys, exceptLine: sender.line) { return }
        Task {
            await changeShortcut(at: sender.line, keys: current.keys, saying: "Shortcuts saved.") { statement in
                var statement = statement
                if let keys { statement.record(keys) }
                if let target { statement.setMainAction(.press(target)) }
                return statement
            }
        }
    }

    func removeKeySender(_ sender: ShortcutFile.Statement) {
        guard let current = sender.shortcut else { return }
        Task {
            await changeShortcut(at: sender.line, keys: current.keys, saying: "\(displayShortcutComboSymbols(from: current.keys)) works as usual again.") { _ in nil }
        }
    }

    // MARK: - Options of one shortcut

    /// Saves how a shortcut is pressed and where it works. Returns whether that worked.
    func saveShortcutOptions(_ statement: ShortcutStatement, for entry: ShortcutEntry) async -> Bool {
        guard !shortcutIsTaken(statement.keys, exceptLine: entry.sourceLine) else { return false }
        return await changeShortcut(
            at: entry.sourceLine, keys: entry.combo, in: entry.sourceFile, saying: "Shortcut updated for \(shortcutTitle(entry))."
        ) { _ in statement }
    }

    /// Where a shortcut works, in a few words, when that isn't everywhere.
    func shortcutReachText(_ entry: ShortcutEntry) -> String? { entry.statement.flatMap(shortcutReachText) }

    func shortcutReachText(_ shortcut: ShortcutStatement) -> String? {
        func list(_ names: [String]) -> String { names.count > 2 ? "\(names.count) apps" : names.joined(separator: " and ") }
        switch shortcut.reach {
        case .except(let names): return "off in \(list(names))"
        case .only(let names): return "only in \(list(names))"
        case .mixed: return "differs by app"
        case .everyApp: return nil
        }
    }

    // MARK: - Clashes

    /// The key that already presses others with these keys, or starts with them.
    func keySender(using keys: String) -> ShortcutFile.Statement? {
        let target = normalizedShortcutCombo(keys)
        return shortcutFile?.keySenders.first {
            guard let shortcut = $0.shortcut else { return false }
            return normalizedShortcutCombo(shortcut.keys) == target || shortcut.presses.first.map(normalizedShortcutCombo) == target
        }
    }

    /// Says so when a key sender has these keys.
    func keySenderUses(_ keys: String) -> Bool {
        guard keySender(using: keys) != nil else { return false }
        lastErrorMessage = "\(displayShortcutComboSymbols(from: keys)) already presses other keys. See Shortcut Settings."
        lastActionMessage = nil
        return true
    }

    /// Says so when something else in skhdrc has these keys.
    private func shortcutIsTaken(_ keys: String, exceptLine: Int? = nil) -> Bool {
        let target = normalizedShortcutCombo(keys)
        if let entry = shortcutEntries.first(where: { $0.sourceLine != exceptLine && normalizedShortcutCombo($0.combo) == target }) {
            lastErrorMessage = "Shortcut already used by \(featureDefinition(for: entry)?.title ?? shortcutTitle(entry))."
            lastActionMessage = nil
            return true
        }
        if let sender = keySender(using: keys), sender.line != exceptLine { return keySenderUses(keys) }
        return false
    }

    /// Quick changes wait for each other, so none is lost and each starts from the last one's file.
    func changeManagedShortcuts(saying message: String = "Shortcuts saved.", _ change: @escaping (String) -> String) {
        let last = shortcutSettingsTask
        shortcutSettingsTask = Task {
            await last?.value
            while isSavingConfig { try? await Task.sleep(for: .milliseconds(30)) }
            await reloadManagedConfigDraft()
            // Someone with a skhdrc of their own gets what they asked for, without the default shortcuts.
            managedConfigDraft = change(configFileExists && !configHasManagedSection ? "" : managedConfigDraft)
            recomputeConfigDiffPreview()
            saveManagedConfigSection(saying: message)
        }
    }

    // MARK: - Reminder while a shortcut waits for its next press

    func showShortcutReminder(for candidates: [ShortcutBinding], after pressCount: Int) {
        shortcutReminderTask?.cancel()
        let shortcuts = candidates.compactMap { candidate in
            shortcutFile?.statements.first { $0.line == candidate.line }?.shortcut
        }
        guard !shortcuts.isEmpty else {
            shortcutReminder.hide()
            return
        }
        let text = Self.shortcutReminderText(
            shortcuts, after: pressCount, app: NSWorkspace.shared.frontmostApplication?.localizedName,
            symbols: { self.displayShortcutComboSymbols(from: $0) }
        )
        shortcutReminderTask = Task { [weak self] in
            // Pressing the rest right away needs no reminder.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.shortcutReminder.show(text, systemImage: "keyboard")
        }
    }

    static func shortcutReminderText(
        _ shortcuts: [ShortcutStatement], after pressCount: Int, app: String?, symbols: (String) -> String
    ) -> String {
        guard let first = shortcuts.first, first.presses.count > pressCount else { return "" }
        if shortcuts.count == 1, first.isPressedTwice {
            let press = "Press \(symbols(first.presses[0])) again"
            return ManagedShortcuts.isQuitTwice(first) ? "\(press) to quit \(app ?? "the app")" : press
        }
        let pressed = first.presses.prefix(pressCount).map(symbols).joined(separator: " ")
        let next = Set(shortcuts.map { symbols($0.presses[pressCount]) })
        return next.count == 1 ? "\(pressed), then \(next.first!)" : "\(pressed), then…"
    }
}
