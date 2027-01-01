import AppKit
import SwiftUI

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
    @State private var page: TilePilotPage = .tiling
    /// What each tab showed last, so going back to one finds it as it was.
    @State private var lastPages: [TilePilotTab: TilePilotPage] = [:]
    @State private var hasAppliedInitialPage = false

    private var tabSelection: Binding<TilePilotTab> {
        Binding(
            get: { page.tab },
            set: { tab in
                guard tab != page.tab else { return }
                page = lastPages[tab] ?? tab.pages[0]
            }
        )
    }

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
            pageContent
        }
        .frame(minWidth: 1120, minHeight: 720)
        .environment(\.controlActiveState, .key)
        .environment(\.selectedPage, $page)
        .onChange(of: model.requestedPage) { newValue in
            if let newValue {
                page = newValue
                model.currentVisiblePage = page
                model.publishLatestLiveStateForCurrentPage(force: true)
                _ = model.consumeRequestedPage()
            }
        }
        .onChange(of: page) { newValue in
            NSColorPanel.shared.orderOut(nil)
            lastPages[newValue.tab] = newValue
            model.currentVisiblePage = newValue
            model.publishLatestLiveStateForCurrentPage(force: true)
        }
        .task {
            if !hasAppliedInitialPage {
                page = model.consumeShouldStartOnSetupPage() ? .general : model.currentVisiblePage
                hasAppliedInitialPage = true
            }
            model.currentVisiblePage = page
            model.publishLatestLiveStateForCurrentPage(force: true)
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
        TilePilotTabStrip(selection: tabSelection)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .tiling:
            TilingDashboardView()
        case .templates:
            TemplatesDashboardView()
        case .workSets:
            WorkSetsDashboardView()
        case .workArea:
            WorkAreaDashboardView()
        case .focus:
            FocusDashboardView()
        case .mouse:
            MouseDashboardView()
        case .actions:
            ShortcutsDashboardView()
        case .keyboardLayers:
            KeyboardLayersDashboardView()
        case .general:
            SettingsDashboardView()
        case .configFiles:
            FilesDashboardView()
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
                .padding(.horizontal, 14)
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
