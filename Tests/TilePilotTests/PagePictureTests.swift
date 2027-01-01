#if canImport(XCTest)
import AppKit
import SwiftUI
import XCTest
@testable import TilePilot

/// Draws the pages of the main window to PNG files with made-up windows, for looking them over and for
/// the README and website. Nothing appears on screen, and no one's window titles end up in a picture:
///
///     TILEPILOT_PICTURES=/tmp/pages DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter PagePictureTests
@MainActor
final class PagePictureTests: XCTestCase {
    func testDrawPages() throws {
        guard let path = ProcessInfo.processInfo.environment["TILEPILOT_PICTURES"] else {
            throw XCTSkip("Draws pictures. Set TILEPILOT_PICTURES to a folder to run it.")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .aqua)

        let model = Demo.model()
        for page in TilePilotPage.allCases {
            try draw(page, of: model, name: "\(page)", in: folder)
        }
        try draw(.tiling, of: model, height: 1500, name: "tiling-whole", in: folder)

        let newcomer = Demo.model(isNew: true)
        for page in TilePilotPage.allCases where FeatureIntro(page) != nil {
            try draw(page, of: newcomer, name: "\(page)-new", in: folder)
        }
        for index in SetupGuideWelcomeContent.pages.indices {
            newcomer.setupGuidePresentationState.welcomePageIndex = index
            try draw(SetupGuideView(), of: newcomer, size: CGSize(width: 1080, height: 720), name: "tour-\(index + 1)", in: folder)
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
            of: model, size: CGSize(width: 1180, height: height), name: name, in: folder
        )
    }

    private func draw(_ view: some View, of model: AppModel, size: CGSize, name: String, in folder: URL) throws {
        let host = NSHostingView(rootView: view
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
        let picture = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        picture.size = size
        host.cacheDisplay(in: host.bounds, to: picture)
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
    }
}

/// Counts as the main window in front without being on screen.
private final class Stage: NSWindow {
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
        model.shortcutEntries = ShortcutEntryLoader().read(DefaultShortcutProfile.managedSectionBody(), filePath: "skhdrc").entries
        guard !isNew else { return model }

        model.windowBehaviorPolicyDraft.neverTileApps = ["Calculator", "Music", "System Settings"]
        model.windowBehaviorPolicyDraft.windowGap = 8
        model.windowBehaviorPolicyDraft.outerPadding = 8
        let scope = WorkSetScopeKey(displayID: 1, spaceIndex: 2)
        model.workSets = [
            WorkSet(name: "Writing", sourceDisplayName: "Studio Display", sourceDisplayWidth: 2560, sourceDisplayHeight: 1440,
                    scopeKey: scope, members: windows.filter { ["Notes", "Safari", "Preview"].contains($0.app) }.map(WorkSetMember.init(window:)),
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
            id: id, pid: 90_000 + id, app: app, space: space, display: display, frameX: frame.minX, frameY: frame.minY, frameW: frame.width,
            frameH: frame.height, floating: !tiled, hasAXReference: true, canMove: true, canResize: true, title: title, role: "AXWindow",
            subrole: "AXStandardWindow", focused: focused, isVisible: space != 3, isMinimized: false, isHidden: false,
            hasWindowServerMatch: true, windowServerOrderIndex: id, source: .live
        )
    }

    private static let snapshot = LiveStateSnapshot(
        displays: [
            DisplayState(id: 1, name: "Studio Display", frameX: 0, frameY: 0, frameW: 2560, frameH: 1440, focused: true, windowCount: 8, source: .live, uuid: "DEMO"),
            DisplayState(id: 2, name: "Built-in Display", frameX: 2560, frameY: 0, frameW: 1512, frameH: 982, focused: false, windowCount: 2, source: .live, uuid: "DEMO-2"),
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
        return [
            KeyboardLayer(isEnabled: true, trigger: .tab, bindings: [
                key(1, "S", app("/Applications/Safari.app")),
                key(46, "M", app("/System/Applications/Mail.app")),
                key(38, "J", .builtIn(id: "window.left-half", title: "Snap Left Half")),
                key(37, "L", .builtIn(id: "window.right-half", title: "Snap Right Half")),
            ]),
            KeyboardLayer(isEnabled: true, trigger: .rightClick, bindings: [
                key(3, "F", app("/System/Library/CoreServices/Finder.app"), note: "Files"),
                key(35, "P", .typeText("Kind regards,\nSam"), note: "Sign off an email"),
            ]),
        ]
    }
}
#endif
