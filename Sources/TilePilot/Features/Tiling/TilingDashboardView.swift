import SwiftUI

/// Which desktops tile and which apps stay out of it. A live map of the desktops comes first, with a
/// tiling switch on each, then app rules, what tiled windows do, and a list to float or tile a single
/// window.
struct TilingDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("TilePilot.showsWindowList") private var showsWindowList = false
    @State private var selectedWindowID: Int?
    /// Width available to the mini-map, so desktop cards can grow to use it.
    @State private var miniMapWidth: CGFloat = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if model.shouldShowAvailableUpdateBanner,
                           let release = model.availableAppUpdateRelease {
                            availableUpdateBanner(release: release)
                        }

                        if model.shouldShowWindowBehaviorRecommendation {
                            GroupBox {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Windows moving around too much?")
                                        .font(.headline)
                                    Text("Stabilize your Mac by floating new windows by default and disabling hover focus.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    HStack {
                                        Button("Float New Windows by Default") { model.enableManualTilingMode() }
                                        Button("Disable Hover Focus") { model.disableHoverFocus() }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            } label: {
                                Label("Recommended", systemImage: "sparkles")
                            }
                        }

                        if let snapshot = model.liveStateSnapshot {
                            if !model.canControlWindows {
                                accessibilityNotice
                            } else if model.tilingIsNeeded, !snapshot.tilingIsLive {
                                tilingNotice(snapshot.lastErrorMessage)
                            }

                            if snapshot.source == .live {
                                desktopsCard(snapshot, scrollProxy: scrollProxy)
                            } else {
                                degradedBanner(reason: snapshot.lastErrorMessage ?? "TilePilot can’t read your desktops right now.")
                                fallbackMapCard(snapshot)
                            }
                        } else {
                            EmptyStateView(
                                title: "Loading windows",
                                systemImage: "rectangle.3.group",
                                message: "Loading your windows and desktops."
                            )
                        }

                        Group {
                            AppRulesCard()
                            TiledWindowsCard()
                        }
                        // Only the map moves along with the windows.
                        .transaction { $0.animation = nil }

                        if model.liveStateSnapshot?.source == .live {
                            windowListCard
                        }
                    }
                    .padding()
                    .animation(model.overlayRefreshPolicy == .full ? .default : nil, value: model.overviewDisplayPreviews)
                    .animation(model.overlayRefreshPolicy == .full ? .default : nil, value: model.overviewDisplaySections)
                    .animation(model.overlayRefreshPolicy == .full ? .default : nil, value: model.liveStateSnapshot)
                }
                .navigationTitle("TilePilot")
                .task {
                    await model.refreshLiveState()
                    model.ensureOverviewCachesIfNeeded()
                }
                .task { await model.refreshWindowBehaviorConfig() }
                .onAppear {
                    model.ensureOverviewCachesIfNeeded()
                }
            }
        }
    }

    private func availableUpdateBanner(release: AppUpdateReleaseInfo) -> some View {
        GroupBox {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.down.app.fill")
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("TilePilot \(release.tagName) is available")
                        .font(.headline)
                    Text("Open the GitHub release page when you want to update.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button("Open Release Page") {
                        model.openLatestReleasePage()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Dismiss") {
                        model.dismissAvailableUpdateBanner()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Update Available", systemImage: "arrow.down.app")
        }
    }

    // MARK: - Desktops

    private func desktopsCard(_ snapshot: LiveStateSnapshot, scrollProxy: ScrollViewProxy) -> some View {
        let previews = model.overviewDisplayPreviews
        let maxDisplayArea = previews
            .map { max($0.frameW, 1) * max($0.frameH, 1) }
            .max() ?? 1
        let cardScale = miniMapCardScale(previews: previews, maxDisplayArea: maxDisplayArea)
        let blocker = snapshot.spaces.compactMap { model.desktopTilingDisabledReason(spaceIndex: $0.index) }.first
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("On tiles the windows on that desktop. Off leaves them floating.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if previews.isEmpty {
                    Text("No preview available for current displays.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    // Displays sit side by side when they fit, and wrap when they don't.
                    WrappingFlowLayout(horizontalSpacing: Self.miniMapDisplaySpacing, verticalSpacing: 12) {
                        ForEach(previews) { display in
                            let cardWidth = (previewDesktopCardMinimumWidth(for: display, maxDisplayArea: maxDisplayArea) * cardScale).rounded(.down)
                            VStack(alignment: .leading, spacing: 6) {
                                Label(display.name, systemImage: display.focused ? "display.and.arrow.down" : "display")
                                    .font(.caption.weight(.semibold))

                                WrappingFlowLayout(horizontalSpacing: Self.miniMapCardSpacing, verticalSpacing: Self.miniMapCardSpacing) {
                                    ForEach(display.desktops) { desktop in
                                        OverviewDesktopPreviewCard(
                                        desktop: desktop,
                                        displayAspectRatio: display.aspectRatio,
                                        selectedWindowID: selectedWindowID,
                                        tilingDisabledReason: model.desktopTilingDisabledReason(spaceIndex: desktop.desktopIndex),
                                        onDesktopSelect: { desktopIndex in
                                            model.focusDesktop(index: desktopIndex)
                                        },
                                        onDesktopTilingChange: { desktopIndex, enabled in
                                            model.setDesktopTilingEnabled(spaceIndex: desktopIndex, enabled: enabled)
                                        },
                                        onWindowActivate: { windowID, desktopIndex in
                                            selectedWindowID = windowID
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                scrollProxy.scrollTo("overview-window-\(windowID)", anchor: .center)
                                            }
                                            model.focusWindow(windowID: windowID, desktopIndex: desktopIndex)
                                        }
                                        )
                                        .frame(width: cardWidth)
                                    }
                                }
                            }
                            .padding(Self.miniMapDisplayPadding)
                            .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                if let blocker {
                    Label(blocker, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { miniMapWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { miniMapWidth = $0 }
                }
            )
        } label: {
            HStack(spacing: 8) {
                HelpSectionLabel(title: "Desktops", systemImage: "rectangle.3.group", topic: .desktopAutoTiling)
                Spacer(minLength: 8)
                if snapshot.spaces.count > 1 {
                    allDesktopsSwitch(snapshot, disabledReason: blocker)
                        .padding(.trailing, 8)
                }
                Button("Open MegaMap") {
                    model.presentMegamap()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("See every desktop as a real screenshot.")
            }
        }
    }

    /// Neither side is chosen while only some desktops tile.
    private func allDesktopsSwitch(_ snapshot: LiveStateSnapshot, disabledReason: String?) -> some View {
        let states = snapshot.spaces.map { space in
            model.desktopTilingEnabled(spaceIndex: space.index) ?? (((space.layout ?? "").lowercased()) != "float")
        }
        return HStack(spacing: 8) {
            Text("Tiling on all desktops")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TilingToggle(isOn: Set(states).count == 1 ? states[0] : nil) { model.setAllDesktopTilingEnabled(enabled: $0) }
                .frame(width: 92)
                .disabled(disabledReason != nil)
                .help(disabledReason ?? "")
        }
    }

    private static let miniMapDisplaySpacing: CGFloat = 12
    private static let miniMapCardSpacing: CGFloat = 8
    private static let miniMapDisplayPadding: CGFloat = 8

    /// Grows the desktop cards together, up to 1.6 times their base size, when every desktop fits
    /// on one row with room to spare. Otherwise cards keep their base size and wrap.
    private func miniMapCardScale(previews: [OverviewDisplayPreview], maxDisplayArea: Double) -> CGFloat {
        guard miniMapWidth > 0, !previews.isEmpty else { return 1 }
        var fixedWidth = CGFloat(previews.count - 1) * Self.miniMapDisplaySpacing
        var flexibleWidth: CGFloat = 0
        for display in previews {
            let count = CGFloat(max(display.desktops.count, 1))
            fixedWidth += Self.miniMapDisplayPadding * 2 + (count - 1) * Self.miniMapCardSpacing
            flexibleWidth += count * previewDesktopCardMinimumWidth(for: display, maxDisplayArea: maxDisplayArea)
        }
        guard flexibleWidth > 0 else { return 1 }
        let fit = (miniMapWidth - fixedWidth - 1) / flexibleWidth
        return min(1.6, max(1, fit))
    }

    private func degradedBanner(reason: String) -> some View {
        notice(title: "Limited View", detail: "\(reason) Until then, only the number of windows on each display is known.") {
            Button("Recheck") { Task { await model.refreshLiveState() } }
        }
    }

    private var accessibilityNotice: some View {
        notice(
            title: "TilePilot Can’t Move Windows Yet",
            detail: "Turn on TilePilot in System Settings > Privacy & Security > Accessibility."
        ) {
            Button("Allow Accessibility") { model.presentSetupGuide(source: .manual, startingAt: .accessibility) }
        }
    }

    private func tilingNotice(_ reason: String?) -> some View {
        let isStarting = RunningYabai.processExists
        return notice(
            title: isStarting ? "Tiling Is Starting" : "Tiling Isn’t Working",
            detail: isStarting
                ? "yabai looks at every open window first. This can take a few seconds."
                : reason ?? "A desktop is set to tile, but yabai isn’t running."
        ) {
            if !isStarting { Button("Start yabai") { model.startYabaiBestEffort() } }
        }
    }

    private func notice(title: String, detail: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            action()
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Windows

    private var windowListCard: some View {
        let sections = model.overviewDisplaySections
        let windowCount = sections.reduce(0) { $0 + $1.totalWindowCount }
        return GroupBox {
            DisclosureGroup(isExpanded: $showsWindowList) {
                windowList(sections)
                    .padding(.top, 8)
            } label: {
                Text("Float, tile, or go to one of your \(windowCount) windows")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Windows", systemImage: "macwindow.on.rectangle")
        }
    }

    private func windowList(_ sections: [OverviewDisplaySection]) -> some View {
        let runtimeEnabled = model.canControlWindows
        let runtimeDisabledReason = model.windowControlDisabledReason ?? "Unavailable"

        return VStack(alignment: .leading, spacing: 12) {
            if sections.isEmpty {
                Text("No displays found.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sections) { displaySection in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(displaySection.display.name, systemImage: displaySection.display.focused ? "display.and.arrow.down" : "display")
                                .font(.headline)
                            Spacer()
                            Text(windowCountText(visible: displaySection.visibleWindowCount, total: displaySection.totalWindowCount))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if displaySection.spaces.isEmpty {
                            Text("No desktops returned for this display.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(displaySection.spaces) { spaceSection in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Button {
                                            model.focusDesktop(index: spaceSection.space.index)
                                        } label: {
                                            Text(spaceTitle(spaceSection.space))
                                                .font(.subheadline.weight(.semibold))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Switch to Desktop \(spaceSection.space.index).")
                                        statusPill(spaceSection.tilingEnabled ? "Tiling On" : "Tiling Off", color: spaceSection.tilingEnabled ? .blue : .orange)
                                        Spacer()
                                        Text(windowCountText(visible: spaceSection.visibleWindowCount, total: spaceSection.totalWindowCount))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    if spaceSection.totalWindowCount == 0 {
                                        Text("No windows on this desktop.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        if spaceSection.visibleWindowCount == 0 {
                                            Text("No visible windows on this desktop (Total: \(spaceSection.totalWindowCount)).")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        ForEach(spaceSection.windows) { window in
                                            windowControlRow(
                                                window: window,
                                                desktopTilingEnabled: spaceSection.tilingEnabled,
                                                runtimeEnabled: runtimeEnabled,
                                                runtimeDisabledReason: runtimeDisabledReason
                                            )
                                        }
                                    }
                                }
                                .padding(8)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fallbackMapCard(_ snapshot: LiveStateSnapshot) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if snapshot.fallbackDisplays.isEmpty {
                    Text("Fallback monitor counts unavailable.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.fallbackDisplays) { display in
                        HStack {
                            Label(display.name, systemImage: "display")
                            Spacer()
                            Text("\(display.windowCount) visible windows")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Displays (fallback view)", systemImage: "display.2")
        }
    }

    private func spaceTitle(_ space: SpaceState) -> String {
        var parts: [String] = ["Desktop \(space.index)"]
        if let label = space.label, !label.isEmpty {
            parts.append("“\(label)”")
        }
        if space.focused { parts.append("• Focused") }
        else if space.visible { parts.append("• Visible") }
        return parts.joined(separator: " ")
    }

    private func windowCountText(visible: Int, total: Int) -> String {
        if visible == total {
            return total == 1 ? "1 window" : "\(total) windows"
        }
        return "\(visible) visible · \(total) total"
    }

    private func windowControlRow(
        window: WindowState,
        desktopTilingEnabled: Bool?,
        runtimeEnabled: Bool,
        runtimeDisabledReason: String
    ) -> some View {
        let appRule = model.appTilingBehavior(for: window.app)
        let effectiveFloating = desktopTilingEnabled == false || window.floating
        let trimmedTitle = window.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .center, spacing: 8) {
            OverviewWindowIconControl(
                window: window,
                runtimeEnabled: runtimeEnabled,
                runtimeDisabledReason: runtimeDisabledReason
            )

            Text(window.app)
                .font(.caption.weight(.semibold))

            if !trimmedTitle.isEmpty {
                Text(trimmedTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if window.focused {
                statusPill("Focused", color: .blue)
            }
            if window.isMinimized {
                statusPill("Minimized", color: .secondary)
            } else if window.isHidden {
                statusPill("Hidden", color: .secondary)
            }
            if appRule != .useDefault {
                statusPill(appRule.displayName, color: .secondary)
                    .help("App rule for \(window.app). Change it in this row’s menu or under App Rules.")
            }

            Button {
                model.toggleWindowFloating(windowID: window.id)
            } label: {
                if window.isRuntimeManageable {
                    statusPill(effectiveFloating ? "Floating" : "Tiled", color: effectiveFloating ? .orange : .blue)
                } else {
                    statusPill("Limited", color: .gray)
                }
            }
            .buttonStyle(.plain)
            .disabled(!runtimeEnabled || !window.isRuntimeManageable)
            .help(
                !window.isRuntimeManageable
                ? "\(window.app) does not expose move/control hooks for this window right now."
                : (runtimeEnabled
                   ? (desktopTilingEnabled == false
                      ? "Floating because tiling is Off on this desktop. Click to tile it anyway."
                      : "Click to switch between floating and tiled.")
                   : runtimeDisabledReason)
            )

            Menu {
                Button("Set Floating") {
                    model.setWindowFloating(windowID: window.id, shouldFloat: true)
                }
                .disabled(effectiveFloating || !runtimeEnabled || !window.isRuntimeManageable)
                Button("Set Tiled") {
                    model.setWindowFloating(windowID: window.id, shouldFloat: false)
                }
                .disabled(!effectiveFloating || !runtimeEnabled || !window.isRuntimeManageable)

                Divider()

                Picker("Rule for \(window.app)", selection: Binding(
                    get: { model.appTilingBehavior(for: window.app) },
                    set: { model.setAppTilingBehavior($0, for: window.app) }
                )) {
                    ForEach(AppTilingBehavior.allCases, id: \.self) { behavior in
                        Text(behavior.displayName).tag(behavior)
                    }
                }

                Toggle("Keep \(window.app) on Top", isOn: Binding(
                    get: { model.appForegroundPolicy(for: window.app) == .keepFrontWhenFloating },
                    set: { model.setAppForegroundPolicy($0 ? .keepFrontWhenFloating : .useDefault, for: window.app) }
                ))
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedWindowID = window.id
        }
        .onTapGesture(count: 2) {
            selectedWindowID = window.id
            model.focusWindow(windowID: window.id)
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(selectedWindowID == window.id ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(selectedWindowID == window.id ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .id("overview-window-\(window.id)")
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func previewDesktopCardMinimumWidth(for display: OverviewDisplayPreview, maxDisplayArea: Double) -> CGFloat {
        guard maxDisplayArea > 1 else { return 300 }
        let area = max(display.frameW, 1) * max(display.frameH, 1)
        let normalized = max(0.35, min(1.0, area / maxDisplayArea))
        let scale = sqrt(normalized)
        let minWidth: Double = 240
        let maxWidth: Double = 340
        return CGFloat(minWidth + (maxWidth - minWidth) * scale)
    }
}
