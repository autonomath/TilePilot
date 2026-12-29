import Foundation

@MainActor
extension AppModel {
    static let soloWindowFeatureID: FeatureControlID = "action.solo-window"

    struct FeatureDefinition: Sendable {
        let id: FeatureControlID
        let group: UnifiedControlGroup
        let title: String
        let description: String
        let capabilityGate: FeatureCapabilityGate
        let commandMatchers: [String]
        let matchAllCommandMatchers: Bool
        let preferredCommand: String?
        let actionID: TilePilotActionID?
        let isExperimental: Bool
        /// The title inside its own category, where the heading already says Templates or Work Sets.
        var shortTitle: String? = nil
    }

    func tilePilotFeatureURL(_ featureID: FeatureControlID) -> String {
        "tilepilot://feature/\(featureID.rawValue)"
    }

    func tilePilotFeatureCommand(_ featureID: FeatureControlID) -> String {
        "/usr/bin/open -g \"\(tilePilotFeatureURL(featureID))\""
    }

    var featureDefinitions: [FeatureDefinition] {
        var definitions: [FeatureDefinition] = [
            FeatureDefinition(
                id: "screen.set-floating-all-visible",
                group: .tilingLayout,
                title: "Float All Windows",
                description: "Turns tiling off for this desktop so you can move and overlap its windows freely.",
                capabilityGate: .windowControl,
                commandMatchers: [
                    tilePilotFeatureURL("screen.set-floating-all-visible"),
                    "tilepilot:/feature/screen.set-floating-all-visible",
                    "/.config/yabai/scripts/disable-tiling-all-visible.sh",
                ],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("screen.set-floating-all-visible"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.set-tiled-all-visible",
                group: .tilingLayout,
                title: "Tile All Windows",
                description: "Puts eligible windows on this desktop back into tiles and leaves Never Auto-Tile apps floating.",
                capabilityGate: .windowControl,
                commandMatchers: [
                    tilePilotFeatureURL("screen.set-tiled-all-visible"),
                    "tilepilot:/feature/screen.set-tiled-all-visible",
                    "/.config/yabai/scripts/enable-tiling-all-visible.sh",
                ],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("screen.set-tiled-all-visible"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.bring-floating-front",
                group: .tilingLayout,
                title: "Bring Floating to Front",
                description: "Raises floating windows above the other windows on this desktop.",
                capabilityGate: .windowControl,
                commandMatchers: [
                    tilePilotFeatureURL("screen.bring-floating-front"),
                    "tilepilot:/feature/screen.bring-floating-front",
                ],
                matchAllCommandMatchers: false,
                preferredCommand: "/usr/bin/open -g \"tilepilot://feature/screen.bring-floating-front\"",
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.current-desktop-tiling-on",
                group: .tilingLayout,
                title: "Desktop Tiling On",
                description: "Turns tiling on for the current desktop.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m space --layout bsp"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m space --layout bsp",
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.current-desktop-tiling-off",
                group: .tilingLayout,
                title: "Desktop Tiling Off",
                description: "Turns tiling off for the current desktop (floating layout).",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m space --layout float"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m space --layout float",
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.grid-floating",
                group: .tilingLayout,
                title: "Floating Grid",
                description: "Places the windows on this desktop into a simple grid and leaves them floating.",
                capabilityGate: .windowControl,
                commandMatchers: [
                    tilePilotFeatureURL("screen.grid-floating"),
                    "tilepilot:/feature/screen.grid-floating",
                    "/.config/yabai/scripts/grid-tiling-floating.sh",
                    "/.config/yabai/scripts/grid-pack-toggle.sh",
                    "/.config/yabai/scripts/auto-layout-current-desktop.sh",
                    "/.config/yabai/scripts/readable-current-space.sh",
                ],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("screen.grid-floating"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.grid-auto-tiled",
                group: .tilingLayout,
                title: "Retile & Balance",
                description: "Retiles eligible windows on this desktop into a balanced layout and leaves Never Auto-Tile apps floating.",
                capabilityGate: .windowControl,
                commandMatchers: [
                    tilePilotFeatureURL("screen.grid-auto-tiled"),
                    "tilepilot:/feature/screen.grid-auto-tiled",
                    "/.config/yabai/scripts/rebuild-balanced-tile-layout.sh",
                    "/.config/yabai/scripts/grid-tiling-auto-tiled.sh"
                ],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("screen.grid-auto-tiled"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.pick-windows-to-tile",
                group: .tilingLayout,
                title: "Pick Windows to Tile…",
                description: "Choose frontmost windows on this desktop, then tile only those windows.",
                capabilityGate: .windowControl,
                commandMatchers: [tilePilotFeatureURL("screen.pick-windows-to-tile")],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("screen.pick-windows-to-tile"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.layout-bsp-balance",
                group: .tilingLayout,
                title: "Desktop Tiling On & Rebalance",
                description: "Turns on tiled layout for this desktop and rebalances existing tiles. Floating windows stay floating.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m space --layout bsp", "yabai -m space --balance"],
                matchAllCommandMatchers: true,
                preferredCommand: "yabai -m space --layout bsp; yabai -m space --balance",
                actionID: .layoutBSPAndBalance,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.balance-current-desktop",
                group: .tilingLayout,
                title: "Rebalance Tile Sizes",
                description: "Redistributes space so tiled windows on this desktop are closer in size.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m space --balance"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m space --balance",
                actionID: .balanceSpace,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "action.layout-stack",
                group: .tilingLayout,
                title: "Stack Layout",
                description: "Sets stack layout on the current desktop.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m space --layout stack"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m space --layout stack",
                actionID: .layoutStack,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "screen.rotate-layout",
                group: .tilingLayout,
                title: "Rotate Layout",
                description: "Rotates layout by 90 degrees on the current desktop.",
                capabilityGate: .windowControl,
                commandMatchers: [
                    tilePilotFeatureURL("screen.rotate-layout"),
                    "tilepilot:/feature/screen.rotate-layout",
                    "yabai -m space --rotate"
                ],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m space --rotate 90",
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "action.toggle-float",
                group: .focusedWindow,
                title: "Toggle Floating/Tiled",
                description: "Toggles the focused window between floating and tiled.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m window --toggle float"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m window --toggle float",
                actionID: .toggleFloat,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "app.open-tilepilot",
                group: .tilePilot,
                title: "Open TilePilot",
                description: "Brings TilePilot to the front so you can access the mini-map fast.",
                capabilityGate: .none,
                commandMatchers: [
                    "open -a tilepilot",
                    "open -a \"tilepilot\"",
                    "/contents/macos/tilepilot",
                ],
                matchAllCommandMatchers: false,
                preferredCommand: "/usr/bin/open -a \"TilePilot\"",
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "app.open-megamap",
                group: .desktops,
                title: "Open MegaMap",
                description: "Opens the large screenshot-based view of all desktops.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL("app.open-megamap")],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("app.open-megamap"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: Self.workAreaFillFeatureID,
                group: .focusedWindow,
                title: "Fill Work Area",
                description: "Resizes the focused floating window to fill the Work Area on its display.",
                capabilityGate: .windowControl,
                commandMatchers: [tilePilotFeatureURL(Self.workAreaFillFeatureID)],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand(Self.workAreaFillFeatureID),
                actionID: .fillWorkArea,
                isExperimental: false
            ),
            FeatureDefinition(
                id: Self.workAreaToggleFeatureID,
                group: .desktops,
                title: "Work Area On/Off",
                description: "Turns every saved Work Area off, or back on when they are all off.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL(Self.workAreaToggleFeatureID)],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand(Self.workAreaToggleFeatureID),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "app.run-guided-setup",
                group: .tilePilot,
                title: "Run Guided Setup",
                description: "Opens the step-by-step setup assistant for window control, shortcuts, and optional permissions.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL("app.run-guided-setup")],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("app.run-guided-setup"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: Self.holdToMoveToggleFeatureID,
                group: .tilePilot,
                title: "Hold to Move & Resize On/Off",
                description: "Turns moving and resizing the window under the pointer by holding keys on or off.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL(Self.holdToMoveToggleFeatureID)],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand(Self.holdToMoveToggleFeatureID),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: Self.changeShortcutFeatureID,
                group: .tilePilot,
                title: "Change a Shortcut…",
                description: "Opens a small window. Press any shortcut or layer key there to change it; it doesn't run.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL(Self.changeShortcutFeatureID)],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand(Self.changeShortcutFeatureID),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "app.refresh-megamap",
                group: .desktops,
                title: "Refresh MegaMap",
                description: "Visibly sweeps desktops and captures fresh MegaMap screenshots.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL("app.refresh-megamap")],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("app.refresh-megamap"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "app.keep-on-top-when-floating",
                group: .focusedWindow,
                title: "Keep App on Top",
                description: "Toggles keep-on-top for the focused app (or the badge app from a window badge).",
                capabilityGate: .windowControl,
                commandMatchers: [tilePilotFeatureURL("app.keep-on-top-when-floating")],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("app.keep-on-top-when-floating"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "app.never-auto-tile",
                group: .focusedWindow,
                title: "Never Auto-Tile App",
                description: "Keeps the focused app (or the badge app from a window menu) out of tiled layouts.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL("app.never-auto-tile")],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand("app.never-auto-tile"),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: Self.soloWindowFeatureID,
                group: .soloWindow,
                title: "Solo Window",
                description: "Center the focused window at its current size and cover the others. Run again to return.",
                capabilityGate: .none,
                commandMatchers: [tilePilotFeatureURL(Self.soloWindowFeatureID)],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand(Self.soloWindowFeatureID),
                actionID: nil,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "action.focus-left",
                group: .keyboardTiling,
                title: "Focus Left",
                description: "Moves focus to the window on the left.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m window --focus west"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m window --focus west || " + tilePilotFeatureCommand("action.focus-left"),
                actionID: .focusWest,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "action.focus-right",
                group: .keyboardTiling,
                title: "Focus Right",
                description: "Moves focus to the window on the right.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m window --focus east"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m window --focus east || " + tilePilotFeatureCommand("action.focus-right"),
                actionID: .focusEast,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "action.focus-up",
                group: .keyboardTiling,
                title: "Focus Up",
                description: "Moves focus to the window above.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m window --focus north"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m window --focus north || " + tilePilotFeatureCommand("action.focus-up"),
                actionID: .focusNorth,
                isExperimental: false
            ),
            FeatureDefinition(
                id: "action.focus-down",
                group: .keyboardTiling,
                title: "Focus Down",
                description: "Moves focus to the window below.",
                capabilityGate: .windowControl,
                commandMatchers: ["yabai -m window --focus south"],
                matchAllCommandMatchers: false,
                preferredCommand: "yabai -m window --focus south || " + tilePilotFeatureCommand("action.focus-down"),
                actionID: .focusSouth,
                isExperimental: false
            ),
        ]
        definitions.append(
            FeatureDefinition(
                id: Self.cycleWorkSetsFeatureID,
                group: .workSets,
                title: "Cycle Work Sets",
                description: "Activates the next Work Set on the current desktop and wraps back to the first one.",
                capabilityGate: .windowControl,
                commandMatchers: [tilePilotFeatureURL(Self.cycleWorkSetsFeatureID)],
                matchAllCommandMatchers: false,
                preferredCommand: tilePilotFeatureCommand(Self.cycleWorkSetsFeatureID),
                actionID: nil,
                isExperimental: false
            )
        )
        definitions.append(contentsOf: windowLayoutTemplates.map(templateFeatureDefinition))
        definitions.append(contentsOf: workSets.map(workSetFeatureDefinition))
        definitions.append(contentsOf: workSets.map(workSetAssignWindowFeatureDefinition))
        return definitions
    }

    func templateFeatureDefinition(_ template: WindowLayoutTemplate) -> FeatureDefinition {
        let featureID = templateFeatureID(for: template)
        return FeatureDefinition(
            id: featureID,
            group: .templates,
            title: "Apply Template: \(template.name)",
            description: "Applies this floating window template to the current desktop. On a display of another shape, the layout shrinks to keep its shape.",
            capabilityGate: .windowControl,
            commandMatchers: [tilePilotFeatureURL(featureID)],
            matchAllCommandMatchers: false,
            preferredCommand: tilePilotFeatureCommand(featureID),
            actionID: nil,
            isExperimental: false,
            shortTitle: template.name
        )
    }

    func workSetFeatureDefinition(_ workSet: WorkSet) -> FeatureDefinition {
        let featureID = workSetFeatureID(for: workSet)
        let description: String
        switch workSet.layoutMode {
        case .stackOnly:
            description = "Activates this Work Set and brings its windows forward without changing their current positions."
        case .tiled:
            description = "Activates this Work Set and tiles only its windows on that desktop."
        case .template:
            description = "Activates this Work Set and places its matched windows into the linked template layout."
        }
        return FeatureDefinition(
            id: featureID,
            group: .workSets,
            title: "Activate Work Set: \(workSet.name)",
            description: description,
            capabilityGate: .windowControl,
            commandMatchers: [tilePilotFeatureURL(featureID)],
            matchAllCommandMatchers: false,
            preferredCommand: tilePilotFeatureCommand(featureID),
            actionID: nil,
            isExperimental: false,
            shortTitle: "Activate \(workSet.name)"
        )
    }

    func workSetAssignWindowFeatureDefinition(_ workSet: WorkSet) -> FeatureDefinition {
        let featureID = workSetAssignWindowFeatureID(for: workSet)
        return FeatureDefinition(
            id: featureID,
            group: .workSets,
            title: "Add Window to Work Set: \(workSet.name)",
            description: "Adds the focused window to this Work Set. From a window badge, it adds the clicked window instead.",
            capabilityGate: .none,
            commandMatchers: [tilePilotFeatureURL(featureID)],
            matchAllCommandMatchers: false,
            preferredCommand: tilePilotFeatureCommand(featureID),
            actionID: nil,
            isExperimental: false,
            shortTitle: "Add Window to \(workSet.name)"
        )
    }

    func featureDefinition(for entry: ShortcutEntry) -> FeatureDefinition? {
        let definitions = featureDefinitions
        if let id = entry.managedFeatureID, let definition = definitions.first(where: { $0.id.rawValue == id }) {
            return definition
        }
        let command = normalizedFeatureMatchCommand(entry.command.lowercased())
        let matches = { (definition: FeatureDefinition) -> Bool in
            guard !definition.commandMatchers.isEmpty else { return false }
            if definition.matchAllCommandMatchers {
                return definition.commandMatchers.allSatisfy { command.contains($0) }
            }
            return definition.commandMatchers.contains(where: { command.contains($0) })
        }
        // Needing every matcher is more specific: "layout bsp; balance" is not plain "layout bsp".
        return definitions.first { $0.matchAllCommandMatchers && matches($0) } ?? definitions.first(where: matches)
    }

    func normalizedFeatureMatchCommand(_ raw: String) -> String {
        FeatureCommandNormalizer.normalize(raw)
    }
}
