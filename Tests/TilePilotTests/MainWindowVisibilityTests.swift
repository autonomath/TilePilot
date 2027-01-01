#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

@MainActor
final class MainWindowVisibilityTests: XCTestCase {
    func testMapCatchesUpOnceTheWindowCanBeSeen() {
        _ = NSApplication.shared
        let window = CoverableWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "TilePilot"
        let model = AppModel()
        model.currentVisiblePage = .tiling
        let snapshot = LiveStateSnapshot(
            displays: [], spaces: [], windows: [], fallbackDisplays: [], source: .live,
            lastUpdatedAt: Date(timeIntervalSince1970: 0), lastErrorMessage: nil, tilingIsLive: false
        )
        model.latestLiveStateSnapshot = snapshot

        model.ensureOverviewCachesIfNeeded()
        XCTAssertNil(model.liveStateSnapshot, "Nothing is published for a covered window")

        window.isCovered = false
        model.mainWindowBecameVisible()
        // It would go on to read the real windows of this Mac.
        model.windowEventRefreshTask?.cancel()
        XCTAssertEqual(model.liveStateSnapshot, snapshot)
    }
}

private final class CoverableWindow: NSWindow {
    var isCovered = true
    override var isVisible: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { isCovered ? [] : .visible }
}
#endif
