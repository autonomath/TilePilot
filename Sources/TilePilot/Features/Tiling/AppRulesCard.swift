import SwiftUI

/// Whether new windows float or tile, and the apps that do otherwise. This is the only place that lists
/// every rule.
struct AppRulesCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var newRuleAppName = ""
    @State private var newRuleBehavior: AppTilingBehavior = .neverTile

    var body: some View {
        let rows = appRuleRows
        return GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                newWindowsRow

                if let autosaveError = model.windowBehaviorAutosaveErrorMessage {
                    Text(autosaveError)
                        .font(.caption2)
                        .foregroundStyle(.red)
                } else if let autosaveMessage = model.windowBehaviorAutosaveActionMessage {
                    Text(autosaveMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider()

                if rows.isEmpty {
                    Text("Open apps show up here once TilePilot can read your windows.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    appRulesTable(rows)
                }

                addRuleRow

                Text("Rules in your yabairc outside TilePilot's section also apply.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HelpSectionLabel(title: "App Rules", systemImage: "list.bullet.clipboard", topic: .appRules)
        }
    }

    private var newWindowsRow: some View {
        let floatsByDefault = model.windowBehaviorPolicyDraft.manualTilingModeEnabled
        return HStack(alignment: .center, spacing: 12) {
            Text("New windows")
                .font(.subheadline.weight(.semibold))
            Picker("New windows", selection: Binding(
                get: { model.windowBehaviorPolicyDraft.manualTilingModeEnabled },
                set: { model.updateManualTilingModeDraft($0) }
            )) {
                Text("Float").tag(true)
                Text("Tile").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 130)
            Text(floatsByDefault
                 ? "Apps without a rule float. Always Tile makes exceptions."
                 : "Apps without a rule tile. Never Auto-Tile makes exceptions.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            if let symbols = toggleFloatShortcutSymbols {
                Label {
                    Text("Float or tile the focused window: ") + Text(symbols).fontWeight(.semibold)
                } icon: {
                    Image(systemName: "keyboard")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    private static let keepOnTopColumnWidth: CGFloat = 80

    private func appRulesTable(_ rows: [AppRuleRowState]) -> some View {
        let ruled = rows.filter(\.hasRule)
        let others = rows.filter { !$0.hasRule }
        return VStack(alignment: .leading, spacing: 12) {
            if !ruled.isEmpty {
                appRuleSection(title: others.isEmpty ? nil : "With a rule", rows: ruled, showsHeader: true)
            }
            if !others.isEmpty {
                appRuleSection(title: ruled.isEmpty ? nil : "Other open apps", rows: others, showsHeader: ruled.isEmpty)
            }
        }
    }

    /// Two columns read top to bottom, so a long app list uses the card's width instead of its
    /// height. Both sections share the same column widths, so their controls line up.
    private func appRuleSection(title: String?, rows: [AppRuleRowState], showsHeader: Bool) -> some View {
        let half = (rows.count + 1) / 2
        let leading = Array(rows.prefix(half))
        let trailing = Array(rows.dropFirst(half))
        return VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 36) {
                appRuleColumn(leading, showsHeader: showsHeader)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                appRuleColumn(trailing, showsHeader: showsHeader && !trailing.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func appRuleColumn(_ rows: [AppRuleRowState], showsHeader: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            if showsHeader {
                GridRow {
                    tableHeader("App")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    tableHeader("Tiling")
                    tableHeader("Keep on Top")
                        .frame(width: Self.keepOnTopColumnWidth)
                        .help("Raise this app's floating windows above other windows.")
                }
            }
            ForEach(rows) { row in
                appRuleGridRows(row)
            }
        }
    }

    @ViewBuilder
    private func appRuleGridRows(_ row: AppRuleRowState) -> some View {
        GridRow {
            AppNameWithIconView(appName: row.appName)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Tiling for \(row.appName)", selection: Binding(
                get: { row.tilingBehavior },
                set: { model.setAppTilingBehavior($0, for: row.appName) }
            )) {
                ForEach(AppTilingBehavior.allCases, id: \.self) { behavior in
                    Text(behavior.displayName).tag(behavior)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            Toggle("Keep \(row.appName) on Top", isOn: Binding(
                get: { row.foregroundPolicy == .keepFrontWhenFloating },
                set: { model.setAppForegroundPolicy($0 ? .keepFrontWhenFloating : .useDefault, for: row.appName) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: Self.keepOnTopColumnWidth)
        }
        if row.tilingBehavior == .alwaysTile, let conflictDesktop = row.alwaysTileConflictDesktopIndex {
            GridRow {
                HStack(spacing: 8) {
                    Label("Desktop \(conflictDesktop) has tiling Off, so this rule waits.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Button("Turn On Tiling for Desktop \(conflictDesktop)") {
                        model.setDesktopTilingEnabled(spaceIndex: conflictDesktop, enabled: true)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2.weight(.semibold))
                }
                .padding(.leading, 24)
                .gridCellColumns(3)
            }
        }
    }

    private func tableHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private var addRuleRow: some View {
        let trimmedName = newRuleAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 8) {
            TextField("Add an app that isn't open, e.g. Finder", text: $newRuleAppName)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .onSubmit(addRule)
            Picker("Rule for the new app", selection: $newRuleBehavior) {
                Text(AppTilingBehavior.neverTile.displayName).tag(AppTilingBehavior.neverTile)
                Text(AppTilingBehavior.alwaysTile.displayName).tag(AppTilingBehavior.alwaysTile)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            Button("Add Rule", action: addRule)
                .disabled(trimmedName.isEmpty)
            Spacer(minLength: 0)
        }
    }

    private func addRule() {
        let name = newRuleAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.setAppTilingBehavior(newRuleBehavior, for: name)
        newRuleAppName = ""
    }

    /// Apps with a rule first, so a rule never hides among the other open apps.
    private var appRuleRows: [AppRuleRowState] {
        let rows = model.appNamesForBehaviorEditor.map { appName in
            AppRuleRowState(
                appName: appName,
                tilingBehavior: model.appTilingBehavior(for: appName),
                foregroundPolicy: model.appForegroundPolicy(for: appName),
                alwaysTileConflictDesktopIndex: model.alwaysTileConflictDesktopIndex(for: appName)
            )
        }
        return rows.filter(\.hasRule) + rows.filter { !$0.hasRule }
    }

    private var toggleFloatShortcutSymbols: String? {
        guard let entry = model.featureControlRow(forID: FeatureControlID(rawValue: "action.toggle-float"))?.shortcutEntry else {
            return nil
        }
        let symbols = model.displayShortcutComboSymbolsSpaced(entry).trimmingCharacters(in: .whitespaces)
        return symbols.isEmpty ? nil : symbols
    }
}

private struct AppRuleRowState: Identifiable, Hashable {
    let appName: String
    let tilingBehavior: AppTilingBehavior
    let foregroundPolicy: AppForegroundPolicy
    let alwaysTileConflictDesktopIndex: Int?

    var id: String { appName }

    var hasRule: Bool {
        tilingBehavior != .useDefault || foregroundPolicy != .useDefault
    }
}
