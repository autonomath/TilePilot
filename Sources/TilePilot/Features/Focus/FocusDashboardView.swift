import SwiftUI

/// Solo Window and Backdrop, which cover what isn't needed, and the outlines and badges that tell windows
/// apart. The preview redraws as they change, so a setting shows its effect without an explanation.
struct FocusDashboardView: View {
    @EnvironmentObject private var model: AppModel
    /// From the first shortcut recorded here on, the page says how that went.
    @State private var showsShortcutFeedback = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        soloWindowCard
                        backdropCard
                    }
                    if showsShortcutFeedback {
                        ShortcutFeedback()
                    }
                    coverColorCard
                    outlinesCard
                }
                .padding()
            }
            .navigationTitle("TilePilot")
            .task { await model.refreshWindowBehaviorConfig() }
            .onAppear { model.rebuildShortcutPresentationCaches() }
            .onDisappear { model.stopShortcutRecording() }
            .onChange(of: model.recordingFeatureID) { if $0 != nil { showsShortcutFeedback = true } }
        }
    }

    // MARK: - Focus modes

    private var soloWindowCard: some View {
        modeCard(.soloWindow) {
            shortcutRow("Start or end it", AppModel.soloWindowFeatureID)
            opacityRow($model.soloWindowSettings.opacity)
        } options: {
            Toggle("Cover other displays", isOn: $model.soloWindowSettings.allDisplays)
            Toggle("Hold ⌥ to peek behind the window", isOn: $model.soloWindowSettings.peek)
            Toggle("Follow focus on this desktop", isOn: $model.soloWindowSettings.followFocus)
        }
    }

    private var backdropCard: some View {
        modeCard(.backdrop) {
            shortcutRow("Show or remove it", AppModel.backdropFeatureID)
            shortcutRow("Show one more window", AppModel.backdropBackFeatureID)
            shortcutRow("Cover one more window", AppModel.backdropForwardFeatureID)
            opacityRow($model.backdropSettings.opacity)
        } options: {
            EmptyView()
        }
    }

    private func modeCard(
        _ tool: TilePilotTool,
        @ViewBuilder rows: () -> some View,
        @ViewBuilder options: () -> some View
    ) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text(tool.summary + ".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    rows()
                }
                VStack(alignment: .leading, spacing: 8) {
                    options()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            if let topic = tool.helpTopic {
                HelpSectionLabel(title: topic.title, systemImage: tool.systemImage, topic: topic)
            }
        }
    }

    private func shortcutRow(_ title: String, _ featureID: FeatureControlID) -> some View {
        GridRow {
            Text(title)
            FeatureShortcutField(featureID: featureID, width: 180)
        }
    }

    private func opacityRow(_ opacity: Binding<Double>) -> some View {
        GridRow {
            Text("Cover opacity")
            HStack {
                Slider(value: opacity, in: 0.1 ... 1, step: 0.05) {
                    Text("Cover opacity")
                }
                .labelsHidden()
                .frame(maxWidth: 220)
                Text(opacity.wrappedValue, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }

    /// One color for everything that covers windows for a while.
    private var coverColorCard: some View {
        GroupBox {
            HStack(spacing: 12) {
                colorPicker("Cover color", color: model.coverColor) { model.coverColor = $0 }
                Text("Solo Window, Backdrop, and the Window Picker use this color. New Work Sets start with it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        } label: {
            Label("Cover Color", systemImage: "paintpalette")
        }
    }

    // MARK: - Outlines and badges

    private var outlinesCard: some View {
        let anyOverlay = model.showWindowBadgeOverlay || model.showWindowOutlineOverlay
        return GroupBox {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Drawn on your desktops. The maps in TilePilot keep their own colors.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("Window outlines")
                            Toggle("Window outlines", isOn: Binding(
                                get: { model.showWindowOutlineOverlay },
                                set: { model.setWindowOutlineOverlayEnabled($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        GridRow {
                            Text("Outline width")
                            IntegerField(
                                title: "Outline width",
                                unit: "px",
                                value: Binding(
                                    get: { Int(model.windowOutlineOverlayBaseWidth.rounded()) },
                                    set: { model.setWindowOutlineOverlayBaseWidth(Double($0)) }
                                ),
                                range: 1 ... 6
                            )
                            .disabled(!model.showWindowOutlineOverlay)
                        }
                        GridRow {
                            Text("Window badges")
                            Toggle("Window badges", isOn: Binding(
                                get: { model.showWindowBadgeOverlay },
                                set: { model.setWindowBadgeOverlayEnabled($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        GridRow {
                            Text("Tiled windows")
                            colorPicker("Tiled windows", color: model.tiledOverlayAccentColor) { model.setTiledOverlayAccentColor($0) }
                                .disabled(!anyOverlay)
                        }
                        GridRow {
                            Text("Floating windows")
                            colorPicker("Floating windows", color: model.floatingOverlayAccentColor) { model.setFloatingOverlayAccentColor($0) }
                                .disabled(!anyOverlay)
                        }
                    }
                }
                .frame(width: 300, alignment: .leading)

                DesktopPreview(
                    showBadges: model.showWindowBadgeOverlay,
                    showOutlines: model.showWindowOutlineOverlay,
                    outlineWidth: CGFloat(model.windowOutlineOverlayBaseWidth),
                    tiledColor: model.tiledOverlayAccentColor.swiftUIColor,
                    floatingColor: model.floatingOverlayAccentColor.swiftUIColor,
                    edgePadding: CGFloat(model.windowBehaviorPolicyDraft.outerPadding),
                    gap: CGFloat(model.windowBehaviorPolicyDraft.windowGap)
                )
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Outlines & Badges", systemImage: "square.stack.3d.up")
        }
    }

    private func colorPicker(_ title: String, color: OverlayAccentColor, set: @escaping @MainActor (OverlayAccentColor) -> Void) -> some View {
        ColorPicker(title, selection: Binding(
            get: { color.swiftUIColor },
            set: { newColor in
                if let converted = OverlayAccentColor.from(swiftUIColor: newColor) {
                    set(converted)
                }
            }
        ), supportsOpacity: false)
        .labelsHidden()
    }
}
