#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

@MainActor
final class MainWindowVisibilityTests: XCTestCase {
    func testMapIsThereAtOnceAndCatchesUpWhenTheWindowIsUncovered() {
        _ = NSApplication.shared
        let window = CoverableWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "TilePilot"
        let model = AppModel()
        model.currentVisiblePage = .tiling

        let atOpening = snapshot(at: 0)
        model.latestLiveStateSnapshot = atOpening
        bringUpToDate(model)
        XCTAssertEqual(model.liveStateSnapshot, atOpening, "A page that opens shows what is known, covered or not")
        XCTAssertEqual(model.overviewDisplayPreviews.map(\.name), ["Studio Display"], "The map is drawn from this")

        let later = snapshot(at: 10)
        model.latestLiveStateSnapshot = later
        model.publishLiveStateSnapshotIfNeeded(later)
        XCTAssertEqual(model.liveStateSnapshot, atOpening, "A covered page isn't drawn again for every change")

        window.isCovered = false
        bringUpToDate(model)
        XCTAssertEqual(model.liveStateSnapshot, later)
    }

    /// Without its second look, which reads the real windows of this Mac.
    private func bringUpToDate(_ model: AppModel) {
        model.bringCurrentPageUpToDate()
        model.windowEventRefreshTask?.cancel()
    }

    private func snapshot(at seconds: TimeInterval) -> LiveStateSnapshot {
        LiveStateSnapshot(
            displays: [DisplayState(id: 1, name: "Studio Display", frameX: 0, frameY: 0, frameW: 2560, frameH: 1440, focused: true, windowCount: 0, source: .live)],
            spaces: [SpaceState(index: 1, label: nil, displayId: 1, focused: true, visible: true, layout: "float", windowCount: 0, source: .live)],
            windows: [], fallbackDisplays: [], source: .live,
            lastUpdatedAt: Date(timeIntervalSince1970: seconds), lastErrorMessage: nil, tilingIsLive: false
        )
    }
}

private final class CoverableWindow: NSWindow {
    var isCovered = true
    override var isVisible: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { isCovered ? [] : .visible }
}
#endif
