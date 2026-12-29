import AppKit
import SwiftUI

/// In the order the tab bar shows them.
enum TilePilotTab: CaseIterable {
    case now
    case windowBehavior
    case workArea
    case actions
    case keyboardLayers
    case templates
    case workSets
    case appearance
    case files
    case system

    var title: String {
        switch self {
        case .now:
            return "Overview"
        case .appearance:
            return "Appearance"
        case .templates:
            return "Templates"
        case .workSets:
            return "Work Sets"
        case .windowBehavior:
            return "Behaviors"
        case .workArea:
            return "Work Area"
        case .actions:
            return "Actions & Shortcuts"
        case .keyboardLayers:
            return "Keyboard Layers"
        case .system:
            return "System"
        case .files:
            return "Config Files"
        }
    }

    /// The tab this many places to the right, or the last one that way.
    func moved(by offset: Int) -> TilePilotTab {
        let tabs = Self.allCases
        let index = (tabs.firstIndex(of: self) ?? 0) + offset
        return tabs[min(max(index, 0), tabs.count - 1)]
    }
}

@main
struct TilePilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Settings {
            SettingsPlaceholderView()
                .environmentObject(model)
        }
    }
}

struct TilePilotRootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedTab: TilePilotTab = .now
    @State private var hasAppliedInitialTabSelection = false

    private var showSetupGuideBinding: Binding<Bool> {
        Binding(
            get: { model.setupGuidePresentationState.isPresented },
            set: { isPresented in
                if !isPresented {
                    model.dismissSetupGuide()
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            selectedTabContent
        }
        .frame(minWidth: 1120, minHeight: 720)
        .environment(\.controlActiveState, .key)
        .onChange(of: model.requestedTilePilotTab) { newValue in
            if let newValue {
                selectedTab = newValue
                model.currentVisibleTab = selectedTab
                model.publishLatestLiveStateForCurrentTab(force: true)
                _ = model.consumeRequestedTilePilotTab()
            }
        }
        .onChange(of: selectedTab) { newValue in
            if newValue != .appearance {
                NSColorPanel.shared.orderOut(nil)
            }
            model.currentVisibleTab = newValue
            model.publishLatestLiveStateForCurrentTab(force: true)
        }
        .task {
            if !hasAppliedInitialTabSelection {
                selectedTab = model.consumeShouldStartOnSetupTab() ? .system : model.currentVisibleTab
                hasAppliedInitialTabSelection = true
            }
            model.currentVisibleTab = selectedTab
            model.publishLatestLiveStateForCurrentTab(force: true)
            model.startIfNeeded()
            if model.doctorSnapshot == nil {
                await model.refreshDoctor()
            }
        }
        .sheet(isPresented: showSetupGuideBinding) {
            SetupGuideView()
                .environmentObject(model)
        }
    }

    private var tabBar: some View {
        TilePilotTabStrip(selection: $selectedTab)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
    }

    @ViewBuilder
    private var selectedTabContent: some View {
        switch selectedTab {
        case .now:
            NowDashboardView()
        case .windowBehavior:
            WindowBehaviorDashboardView()
        case .workArea:
            WorkAreaDashboardView()
        case .actions:
            ShortcutsDashboardView()
        case .keyboardLayers:
            ScrollView {
                KeyboardLayersCard()
                    .padding()
            }
            .navigationTitle("TilePilot")
        case .templates:
            TemplatesDashboardView()
        case .workSets:
            WorkSetsDashboardView()
        case .appearance:
            AppearanceDashboardView()
        case .files:
            FilesDashboardView()
        case .system:
            SystemDashboardView()
        }
    }
}

struct TilePilotTabStrip: View {
    static let maximumWidth: CGFloat = 1080
    static let height: CGFloat = 20

    @Binding var selection: TilePilotTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TilePilotTab.allCases, id: \.self) { tab in
                if tab != TilePilotTab.allCases.first {
                    Rectangle()
                        .fill(Color(NSColor.separatorColor).opacity(0.75))
                        .frame(width: 1, height: 12)
                        .accessibilityHidden(true)
                }

                tabButton(for: tab)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: Self.height)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(Color(NSColor.separatorColor).opacity(0.55), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("TilePilot Sections")
        .frame(maxWidth: Self.maximumWidth)
    }

    private func tabButton(for tab: TilePilotTab) -> some View {
        let isSelected = selection == tab

        return Button {
            selection = tab
        } label: {
            Text(tab.title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                .allowsTightening(true)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: Self.height, maxHeight: Self.height)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(NSColor.controlAccentColor))
            }
        }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("TilePilot.Tab.\(tab.title)")
        .onMoveCommand { direction in
            switch direction {
            case .left:
                selection = selection.moved(by: -1)
            case .right:
                selection = selection.moved(by: 1)
            default:
                break
            }
        }
    }
}
