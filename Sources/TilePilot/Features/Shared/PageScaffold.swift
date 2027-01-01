import SwiftUI

private struct SelectedPageKey: EnvironmentKey {
    static let defaultValue: Binding<TilePilotPage> = .constant(.tiling)
}

extension EnvironmentValues {
    /// The page the main window shows.
    var selectedPage: Binding<TilePilotPage> {
        get { self[SelectedPageKey.self] }
        set { self[SelectedPageKey.self] = newValue }
    }
}

/// What the button in an intro does, and why it can't right now.
struct IntroStart {
    var disabledReason: String?
    /// Returns whether it worked. The intro closes then.
    let run: @MainActor () async -> Bool
}

/// A page with a row on top: the switch between a tab's pages, and what the feature is if most people
/// haven't met it before. That opens into a picture, a sentence, and a button to start.
struct PageScaffold<Accessory: View, Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.selectedPage) private var selectedPage
    /// Kept from when the page appeared, so the intro never closes under the pointer while someone tries
    /// the feature.
    @State private var isIntroOpen: Bool?

    private let page: TilePilotPage
    private let start: IntroStart?
    private let accessory: Accessory
    private let content: Content

    init(
        _ page: TilePilotPage,
        start: IntroStart? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.page = page
        self.start = start
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        let intro = FeatureIntro(page)
        let isOpen = intro.map { isIntroOpen ?? model.isIntroOpen($0) } ?? false

        VStack(spacing: 0) {
            VStack(spacing: 8) {
                ZStack {
                    HStack(spacing: 12) {
                        if let intro { introLine(intro, isOpen: isOpen) }
                        Spacer(minLength: 0)
                        accessory
                    }
                    if page.tab.pages.count > 1 { pageSwitch }
                }
                .frame(height: 26)

                if let intro, isOpen {
                    FeatureIntroPanel(intro: intro, start: start) { setOpen(intro, false) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            content
        }
        .onAppear { isIntroOpen = intro.map(model.isIntroOpen) }
    }

    private var pageSwitch: some View {
        Picker(page.tab.title, selection: selectedPage) {
            ForEach(page.tab.pages, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private func introLine(_ intro: FeatureIntro, isOpen: Bool) -> some View {
        Button {
            setOpen(intro, !isOpen)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 10)
                Text(intro.question)
                    .font(.callout.weight(isOpen ? .semibold : .regular))
            }
            .foregroundStyle(isOpen ? .primary : .secondary)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(intro.question)
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .accessibilityIdentifier("TilePilot.Intro.\(intro.rawValue)")
    }

    private func setOpen(_ intro: FeatureIntro, _ isOpen: Bool) {
        model.setIntroOpen(intro, isOpen)
        withAnimation(.easeInOut(duration: 0.18)) { isIntroOpen = isOpen }
    }
}

extension PageScaffold where Accessory == EmptyView {
    init(_ page: TilePilotPage, start: IntroStart? = nil, @ViewBuilder content: () -> Content) {
        self.init(page, start: start, accessory: { EmptyView() }, content: content)
    }
}

/// What a feature is for: a sentence, a picture of before and after, and a button to start.
private struct FeatureIntroPanel: View {
    @EnvironmentObject private var model: AppModel
    let intro: FeatureIntro
    let start: IntroStart?
    let close: () -> Void
    @State private var showsDetails = false
    @State private var problem: String?
    @State private var isStarting = false

    private static let pictureHeight: CGFloat = 150

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                Text(intro.explanation)
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    if let start {
                        Button(intro.startTitle) { begin(start) }
                            .buttonStyle(.borderedProminent)
                            .disabled(start.disabledReason != nil || isStarting)
                            .help(start.disabledReason ?? "")
                    }
                    Button("More Details") { showsDetails.toggle() }
                        .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                            ContextHelpCard(topic: intro.helpTopic, showsDiagram: false)
                        }
                }

                if let problem = problem ?? start?.disabledReason {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 290, alignment: .leading)

            ContextHelpDiagram(topic: intro.helpTopic, height: Self.pictureHeight)
        }
        .padding(.leading, 18)
        .padding(.trailing, 40)
        .padding(.vertical, 14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            CatalogIconButton(systemImage: "xmark", help: "Close. The line above opens it again.", action: close)
                .padding(8)
        }
    }

    private func begin(_ start: IntroStart) {
        problem = nil
        isStarting = true
        Task {
            let worked = await start.run()
            isStarting = false
            if worked { close() } else { problem = model.lastErrorMessage }
        }
    }
}
