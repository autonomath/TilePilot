#if canImport(XCTest)
import AppKit
import SwiftUI
import XCTest
@testable import TilePilot

/// Draws the pages of the main window to PNG files with made-up windows, for looking them over and for
/// the README and website. Nothing appears on screen, and no one's window titles end up in a picture:
///
///     TILEPILOT_PICTURES=/tmp/pages DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter PagePictureTests
///
/// Add `TILEPILOT_PICTURES_DARK=1` to draw them in dark mode.
@MainActor
final class PagePictureTests: XCTestCase {
    func testDrawPages() throws {
        guard let path = ProcessInfo.processInfo.environment["TILEPILOT_PICTURES"] else {
            throw XCTSkip("Draws pictures. Set TILEPILOT_PICTURES to a folder to run it.")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let isDark = ProcessInfo.processInfo.environment["TILEPILOT_PICTURES_DARK"] != nil
        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        AppModel.otherHoldToMoveAppBundleIDs = []

        let model = Demo.model()
        let areas = model.workAreas
        for page in TilePilotPage.allCases {
            // A Work Area changes the shape that templates have to fit.
            model.workAreas = page == .workArea ? areas : []
            try draw(page, of: model, name: "\(page)", in: folder)
        }
        try draw(.tiling, of: model, height: 1160, name: "tiling-whole", in: folder)
        model.recentWindowTilerState = Demo.picker
        try draw(
            RecentWindowTilerPickerView(model: model).frame(width: 650, height: 680),
            title: "Window Picker", of: model, size: CGSize(width: 650, height: 708), name: "picker", in: folder
        )

        let newcomer = Demo.model(isNew: true)
        for page in TilePilotPage.allCases where FeatureIntro(page) != nil {
            try draw(page, of: newcomer, name: "\(page)-new", in: folder)
        }
        for index in SetupGuideWelcomeContent.pages.indices {
            newcomer.setupGuidePresentationState.welcomePageIndex = index
            try draw(SetupGuideView(), title: nil, of: newcomer, size: CGSize(width: 1080, height: 720), name: "tour-\(index + 1)", in: folder)
        }
        // The pages would now start reading the real windows and settings of this Mac.
        _exit(0)
    }

    private func draw(_ page: TilePilotPage, of model: AppModel, height: CGFloat = 760, name: String, in folder: URL) throws {
        model.currentVisiblePage = page
        try draw(
            VStack(spacing: 0) {
                TilePilotTabStrip(selection: .constant(page.tab))
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                Divider()
                switch page {
                case .tiling: TilingDashboardView()
                case .templates: TemplatesDashboardView()
                case .workSets: WorkSetsDashboardView()
                case .workArea: WorkAreaDashboardView()
                case .focus: FocusDashboardView()
                case .mouse: MouseDashboardView()
                case .actions: ShortcutsDashboardView()
                case .keyboardLayers: KeyboardLayersDashboardView()
                case .general: SettingsDashboardView()
                case .configFiles: FilesDashboardView()
                }
            }
            .environment(\.selectedPage, .constant(page)),
            title: "TilePilot", of: model, size: CGSize(width: 1180, height: height), name: name, in: folder
        )
    }

    /// With a title, the picture gets a title bar and the corners of a window.
    private func draw(_ view: some View, title: String?, of model: AppModel, size: CGSize, name: String, in folder: URL) throws {
        let host = NSHostingView(rootView: VStack(spacing: 0) {
            if let title {
                TitleBar(title: title)
            }
            view
        }
            .environmentObject(model)
            .environment(\.controlActiveState, .key)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = Stage(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "TilePilot"
        window.contentView = host
        model.ensureOverviewCachesIfNeeded()
        model.rebuildShortcutPresentationCaches()
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        hideSelections(in: host)
        let page = try bitmap(size)
        host.cacheDisplay(in: host.bounds, to: page)
        window.contentView = nil

        let picture = try bitmap(size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        let bounds = CGRect(origin: .zero, size: size)
        let corners = title == nil ? 0 : Self.cornerRadius
        NSBezierPath(roundedRect: bounds, xRadius: corners, yRadius: corners).addClip()
        page.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if title != nil {
            let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: corners, yRadius: corners)
            NSColor(white: 0, alpha: 0.18).setStroke()
            edge.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }

    private static let cornerRadius: CGFloat = 12

    /// The selection of a list only comes out on a real screen. Here it would be a black box.
    private func hideSelections(in view: NSView) {
        (view as? NSTableView)?.selectionHighlightStyle = .none
        view.subviews.forEach(hideSelections)
    }

    private func bitmap(_ size: CGSize) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = size
        return bitmap
    }
}

private struct TitleBar: View {
    let title: String

    var body: some View {
        ZStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.373, blue: 0.341), Color(red: 0.996, green: 0.737, blue: 0.180), Color(red: 0.157, green: 0.784, blue: 0.251)], id: \.self) {
                    Circle().fill($0).frame(width: 12, height: 12)
                }
                Spacer()
            }
            .padding(.leading, 12)
        }
        .frame(height: 28)
    }
}

/// Counts as the main window in front without being on screen.
private final class Stage: NSWindow {
    /// Without this, AppKit draws switches gray, as in a window behind others.
    @objc(hasKeyAppearance) var drawsAsKey: Bool { true }
    override var isVisible: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

@MainActor
private enum Demo {
    static func model(isNew: Bool = false) -> AppModel {
        let model = AppModel()
        model.latestLiveStateSnapshot = snapshot
        model.windowLayoutTemplates = ReleaseDefaultsService().defaultWindowLayoutTemplates()
        model.workSets = []
        model.workAreas = []
        model.keyboardLayers = []
        model.resetIntros()
        model.windowBehaviorPolicyDraft = ReleaseDefaultsService().currentProfile().configState.windowBehaviorPolicy
        model.pinnedFeatureControlIDs = ReleaseDefaultsService().currentProfile().userState.pinnedFeatureControlIDs
        model.floatingGridGap = 0
        model.showWindowOutlineOverlay = true
        model.showWindowBadgeOverlay = true
        model.desktopScrubEnabled = true
        model.shortcutEntries = ShortcutEntryLoader().read(DefaultShortcutProfile.managedSectionBody(), filePath: "skhdrc").entries
        guard !isNew else { return model }

        model.windowBehaviorPolicyDraft.neverTileApps = ["Calculator", "Music", "System Settings"]
        model.windowBehaviorPolicyDraft.windowGap = 8
        model.windowBehaviorPolicyDraft.outerPadding = 8
        let scope = WorkSetScopeKey(displayID: 1, spaceIndex: 2)
        model.workSets = [
            WorkSet(name: "Writing", sourceDisplayName: "Studio Display", sourceDisplayWidth: 2560, sourceDisplayHeight: 1440,
                    scopeKey: scope, members: windows.filter { $0.space == 2 && ["Notes", "Safari", "Preview"].contains($0.app) }.map(WorkSetMember.init(window:)),
                    backdropEnabled: true),
            WorkSet(name: "Planning", sourceDisplayName: "Studio Display", sourceDisplayWidth: 2560, sourceDisplayHeight: 1440,
                    scopeKey: scope, members: windows.filter { ["Calendar", "Mail"].contains($0.app) }.map(WorkSetMember.init(window:))),
        ]
        model.workAreas = [WorkAreaConfiguration(
            displayUUID: "DEMO", displayName: "Studio Display", displayWidth: 2560, displayHeight: 1440,
            normalizedRect: CGRect(x: 0.14, y: 0.16, width: 0.72, height: 0.8), excludedApps: ["Music"], backgroundEnabled: true, systemBarEnabled: true
        )]
        model.keyboardLayers = layers
        for intro in FeatureIntro.allCases { model.setIntroOpen(intro, false) }
        return model
    }

    static let picker = RecentWindowTilerPresentationState(
        candidates: [
            candidate(1, "Safari", "Flights to Lisbon", focused: true),
            candidate(2, "Finder", "Trip Documents"),
            candidate(3, "Notes", "Packing List"),
            candidate(4, "Maps", "Old Town"),
            candidate(5, "Music", "Music"),
            candidate(6, "Messages", "Messages"),
            candidate(7, "Finder", "Downloads", minimized: true),
            candidate(8, "Safari", "Museum Opening Hours", here: false),
            candidate(9, "Photos", "May", here: false),
        ],
        selectedWindowIDs: [1, 2, 3, 4, 5], mode: .floatingGrid, targetSpaceIndex: 2, targetDisplayID: 1,
        targetOptions: [.init(displayID: 1, displayName: "Studio Display", spaceIndex: 2), .init(displayID: 2, displayName: "Built-in Display", spaceIndex: 1)],
        displayAspectRatio: 16.0 / 9, displayFrame: nil, templateOptions: [], selectedTemplateID: nil, templateSlotWindowIDs: []
    )

    private static func candidate(
        _ id: Int, _ app: String, _ title: String, focused: Bool = false, minimized: Bool = false, here: Bool = true
    ) -> RecentWindowTilerCandidate {
        RecentWindowTilerCandidate(windowID: id, pid: 90_000 + id, app: app, title: title, focused: focused, floating: true, minimized: minimized,
                                   isOnTargetDisplay: here, frontToBackOrder: id)
    }

    /// Far from the real displays, whose menu bar and Dock would otherwise show up on the Work Area page.
    private static let origin: CGFloat = 100_000

    private static let windows: [WindowState] = [
        window(1, "Safari", "Trip ideas", space: 2, CGRect(x: 300, y: 90, width: 1180, height: 1000), focused: true),
        window(2, "Notes", "Packing list", space: 2, CGRect(x: 1500, y: 120, width: 760, height: 720)),
        window(3, "Mail", "Inbox", space: 2, CGRect(x: 90, y: 420, width: 1040, height: 880)),
        window(4, "Calendar", "January", space: 2, CGRect(x: 1180, y: 560, width: 1200, height: 800)),
        window(5, "Preview", "Map.pdf", space: 2, CGRect(x: 1760, y: 300, width: 680, height: 900)),
        window(6, "Terminal", "make test", space: 3, CGRect(x: 8, y: 33, width: 1400, height: 1399), tiled: true),
        window(7, "Xcode", "Project", space: 3, CGRect(x: 1416, y: 33, width: 1136, height: 695), tiled: true),
        window(8, "Safari", "Documentation", space: 3, CGRect(x: 1416, y: 736, width: 1136, height: 696), tiled: true),
        window(9, "Music", "Library", space: 1, display: 2, CGRect(x: 2640, y: 120, width: 980, height: 640)),
        window(10, "Messages", "Messages", space: 1, display: 2, CGRect(x: 3300, y: 240, width: 620, height: 560)),
    ]

    private static func window(
        _ id: Int, _ app: String, _ title: String, space: Int, display: Int = 1, _ frame: CGRect, focused: Bool = false, tiled: Bool = false
    ) -> WindowState {
        WindowState(
            id: id, pid: 90_000 + id, app: app, space: space, display: display, frameX: origin + frame.minX, frameY: frame.minY, frameW: frame.width,
            frameH: frame.height, floating: !tiled, hasAXReference: true, canMove: true, canResize: true, title: title, role: "AXWindow",
            subrole: "AXStandardWindow", focused: focused, isVisible: space != 3, isMinimized: false, isHidden: false,
            hasWindowServerMatch: true, windowServerOrderIndex: id, source: .live
        )
    }

    private static let snapshot = LiveStateSnapshot(
        displays: [
            DisplayState(id: 1, name: "Studio Display", frameX: origin, frameY: 0, frameW: 2560, frameH: 1440, focused: true, windowCount: 8, source: .live, uuid: "DEMO"),
            DisplayState(id: 2, name: "Built-in Display", frameX: origin + 2560, frameY: 0, frameW: 1512, frameH: 982, focused: false, windowCount: 2, source: .live, uuid: "DEMO-2"),
        ],
        spaces: [
            SpaceState(index: 1, label: nil, displayId: 2, focused: false, visible: true, layout: "float", windowCount: 2, source: .live),
            SpaceState(index: 2, label: nil, displayId: 1, focused: true, visible: true, layout: "float", windowCount: 5, source: .live),
            SpaceState(index: 3, label: nil, displayId: 1, focused: false, visible: false, layout: "bsp", windowCount: 3, source: .live),
        ],
        windows: windows,
        fallbackDisplays: [],
        source: .live,
        lastUpdatedAt: Date(timeIntervalSince1970: 1_800_000_000),
        lastErrorMessage: nil,
        tilingIsLive: true
    )

    private static var layers: [KeyboardLayer] {
        func key(_ code: UInt16, _ label: String, _ action: KeyboardLayerAction, note: String? = nil) -> KeyboardLayerBinding {
            KeyboardLayerBinding(key: KeyboardLayerKey(keyCode: code, modifiers: [], keyLabel: label), action: action, note: note)
        }
        func app(_ path: String) -> KeyboardLayerAction { .openApp(KeyboardLayerApp(url: URL(fileURLWithPath: path))) }
        func builtIn(_ title: String) -> KeyboardLayerAction {
            .builtIn(id: KeyboardLayerActionCatalog.builtIns.first { $0.title == title }?.id ?? "", title: title)
        }
        return [
            KeyboardLayer(isEnabled: true, trigger: .tab, bindings: [
                key(8, "C", app("/Applications/Google Chrome.app")),
                key(17, "T", app("/System/Applications/Utilities/Terminal.app")),
                key(46, "M", app("/System/Applications/Mail.app")),
                key(5, "G", .openURL("https://github.com"), note: "Check GitHub"),
                key(14, "E", .typeText("Thanks! I'll get back to you tomorrow."), note: "Quick reply"),
                key(49, "Space", builtIn("Play or Pause")),
            ]),
            KeyboardLayer(isEnabled: true, trigger: .rightClick, bindings: [
                key(0, "A", builtIn("Snap Left Half")),
                key(2, "D", builtIn("Snap Right Half")),
                key(1, "S", builtIn("Center Window")),
                key(31, "O", builtIn("Move to Next Display")),
                key(46, "M", builtIn("Minimize")),
                key(13, "W", builtIn("Close Window"), note: "Close the window under the pointer"),
            ]),
            KeyboardLayer(isEnabled: true, trigger: .grave, unboundKeys: .sendHyper, bindings: [
                key(18, "1", builtIn("Go to Desktop 1")),
                key(19, "2", builtIn("Go to Desktop 2")),
            ]),
        ]
    }
}
#endif
