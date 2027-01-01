import SwiftUI

/// What the pointer can do: move and resize windows, switch desktops, and take focus along.
struct MouseDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @State private var desktopScrubSensitivityDraft = 1.0
    @State private var isEditingDesktopScrubSensitivity = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    holdToMoveCard
                    desktopScrubCard
                    pointerFocusCard
                }
                .padding()
            }
            .transaction { transaction in
                transaction.animation = nil
            }
            .navigationTitle("TilePilot")
            .onAppear {
                syncDesktopScrubDraftsFromModel()
            }
            .onChange(of: model.desktopScrubSensitivity) { newValue in
                guard !isEditingDesktopScrubSensitivity else { return }
                desktopScrubSensitivityDraft = newValue
            }
            .task { await model.refreshWindowBehaviorConfig() }
        }
    }

    // MARK: - Hold to Move & Resize

    private var holdToMoveCard: some View {
        let settings = model.holdToMoveSettings
        return GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(model.holdToMoveSummaryText)
                        .font(.callout)
                        .foregroundStyle(settings.enabled ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Toggle("Use Hold to Move & Resize", isOn: Binding(
                        get: { model.holdToMoveSettings.enabled },
                        set: { model.setHoldToMoveEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                HStack(alignment: .top, spacing: 0) {
                    holdToMoveKeysColumn(
                        .move,
                        title: "Move",
                        systemImage: "arrow.up.and.down.and.arrow.left.and.right",
                        outcome: "The window follows the pointer."
                    )
                    Divider()
                        .padding(.horizontal, 16)
                    holdToMoveKeysColumn(
                        .resize,
                        title: "Resize",
                        systemImage: "arrow.up.left.and.arrow.down.right",
                        outcome: "The bottom-right corner follows the pointer, unless you start near the left or top."
                    )
                }
                .opacity(settings.enabled ? 1 : 0.55)

                HStack(spacing: 8) {
                    Text("Start after the pointer moves")
                    TextField("Pixels", value: Binding(
                        get: { model.holdToMoveSettings.startThreshold },
                        set: { model.setHoldToMoveStartThreshold($0) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    Stepper("Pixels", value: Binding(
                        get: { model.holdToMoveSettings.startThreshold },
                        set: { model.setHoldToMoveStartThreshold($0) }
                    ), in: 0...200)
                    .labelsHidden()
                    Text("px")
                        .foregroundStyle(.secondary)
                }

                Toggle("Bring the window to the front", isOn: Binding(
                    get: { model.holdToMoveSettings.bringsWindowToFront },
                    set: { model.setHoldToMoveBringsWindowToFront($0) }
                ))
                .toggleStyle(.checkbox)

                Text("Windows end floating. No click needed: press the keys, then move the pointer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(model.holdToMoveKeyWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let status = model.holdToMoveStatusMessage {
                    Label(status, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HelpSectionLabel(title: "Hold to Move & Resize", systemImage: "hand.point.up.left", topic: .holdToMove)
        }
    }

    private func holdToMoveKeysColumn(_ mode: HoldToMoveMode, title: String, systemImage: String, outcome: String) -> some View {
        let keys = model.holdToMoveSettings.keys(for: mode)
        return VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            HStack(spacing: 6) {
                ForEach(HoldToMoveKey.allCases) { key in
                    modifierChip(key.symbol, isSelected: keys.contains(key)) {
                        model.toggleHoldToMoveKey(key, for: mode)
                    }
                    .help(key.displayName)
                }
            }
            Text(keys.isEmpty ? "Off. Pick keys to turn it on." : outcome)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Pointer and focus

    private var pointerFocusCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Focus can follow the pointer, or the pointer can follow focus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Hover focus")
                        Picker("Hover focus", selection: Binding(
                            get: { model.windowBehaviorPolicyDraft.hoverFocusMode },
                            set: { model.updateHoverFocusModeDraft($0) }
                        )) {
                            ForEach(HoverFocusMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    GridRow {
                        Text("Pointer jumps to focused window")
                        Toggle("Pointer jumps to focused window", isOn: Binding(
                            get: { model.windowBehaviorPolicyDraft.mouseFollowsFocusEnabled },
                            set: { model.updateMouseFollowsFocusDraft($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
                if model.windowBehaviorPolicyDraft.hoverFocusMode != .off {
                    Label("Hover focus can get in the way when you reach for the menu bar.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let error = model.windowBehaviorAutosaveErrorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        } label: {
            HelpSectionLabel(title: "Pointer & Focus", systemImage: "cursorarrow.motionlines", topic: .focusAndCursor)
        }
    }

    // MARK: - Desktop scrub

    private var desktopScrubCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Hold \(model.desktopScrubTriggerSummaryText) and move the mouse left or right to switch desktops.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                    GridRow {
                        Text("Use Desktop Scrub")
                        Toggle("Use Desktop Scrub", isOn: Binding(
                            get: { model.desktopScrubEnabled },
                            set: { model.setDesktopScrubEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    GridRow {
                        Text("Trigger keys")
                        HStack(spacing: 8) {
                            ForEach(DesktopScrubModifier.allCases) { modifier in
                                desktopScrubModifierButton(modifier)
                            }
                            Text("+")
                                .foregroundStyle(.secondary)
                            desktopScrubCharacterKeyPicker
                        }
                        .help("Pick at least two modifier keys. An extra letter or number key is optional.")
                    }
                    GridRow {
                        Text("Sensitivity")
                        HStack(spacing: 8) {
                            Slider(
                                value: $desktopScrubSensitivityDraft,
                                in: 0.4 ... 5.0,
                                step: 0.1,
                                onEditingChanged: handleDesktopScrubSensitivityEditingChanged
                            )
                            .frame(width: 200)
                            Text(String(format: "%.1f×", desktopScrubSensitivityDraft))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .leading)
                        }
                        .help("Higher sensitivity moves through more desktops with the same mouse movement.")
                    }
                    GridRow {
                        Text("Reverse direction")
                        Toggle("Reverse direction", isOn: Binding(
                            get: { model.desktopScrubInvertDirection },
                            set: { model.setDesktopScrubInvertDirection($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }

                if let statusMessage = model.desktopScrubStatusMessage {
                    Text(statusMessage)
                        .font(.caption2)
                        .foregroundStyle(model.desktopScrubStatusIsError ? .orange : .secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HelpSectionLabel(title: "Desktop Scrub", systemImage: "arrow.left.arrow.right.circle", topic: .desktopScrub)
        }
    }

    private var desktopScrubCharacterKeyPicker: some View {
        Picker("Extra key", selection: Binding(
            get: { model.desktopScrubTriggerCharacter },
            set: { model.setDesktopScrubTriggerCharacter($0) }
        )) {
            ForEach(DesktopScrubCharacterKey.allCases) { key in
                Text(key.displayName).tag(key)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 84, alignment: .leading)
    }

    private func desktopScrubModifierButton(_ modifier: DesktopScrubModifier) -> some View {
        modifierChip(modifier.chipLabel, isSelected: model.desktopScrubTriggerModifiers.contains(modifier)) {
            model.toggleDesktopScrubModifier(modifier)
        }
    }

    private func modifierChip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.12))
                )
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.18), lineWidth: 1)
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func syncDesktopScrubDraftsFromModel() {
        desktopScrubSensitivityDraft = model.desktopScrubSensitivity
    }

    private func handleDesktopScrubSensitivityEditingChanged(_ isEditing: Bool) {
        isEditingDesktopScrubSensitivity = isEditing
        guard !isEditing else { return }
        model.setDesktopScrubSensitivity(desktopScrubSensitivityDraft)
    }
}
