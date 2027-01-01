#if canImport(XCTest)
import AppKit
import SwiftUI
import XCTest
@testable import TilePilot

final class TilePilotTabTests: XCTestCase {
    func testSevenTabsInOrder() {
        XCTAssertEqual(TilePilotTab.allCases.map(\.title), ["Tiling", "Layouts", "Work Area", "Focus", "Mouse", "Shortcuts", "Settings"])
    }

    func testEveryPageHasItsTabAndTabsHaveAtMostTwo() {
        XCTAssertEqual(TilePilotTab.allCases.flatMap(\.pages), TilePilotPage.allCases, "Pages follow the order of the tabs")
        XCTAssertEqual(TilePilotTab.layouts.pages.map(\.title), ["Templates", "Work Sets"])
        XCTAssertEqual(TilePilotTab.shortcuts.pages.map(\.title), ["All Actions", "Keyboard Layers"])
        XCTAssertEqual(TilePilotTab.settings.pages.map(\.title), ["General", "Config Files"])
        for tab in TilePilotTab.allCases { XCTAssertTrue((1...2).contains(tab.pages.count), tab.title) }
    }

    func testLocationNamesThePageOnlyWhereATabHasTwo() {
        XCTAssertEqual(TilePilotPage.focus.location, "Focus")
        XCTAssertEqual(TilePilotPage.workSets.location, "Layouts → Work Sets")
    }

    func testKeyboardNavigationMovesBetweenTabsAndStopsAtBoundaries() {
        XCTAssertEqual(TilePilotTab.tiling.moved(by: -1), .tiling)
        XCTAssertEqual(TilePilotTab.tiling.moved(by: 1), .layouts)
        XCTAssertEqual(TilePilotTab.settings.moved(by: -1), .shortcuts)
        XCTAssertEqual(TilePilotTab.settings.moved(by: 1), .settings)
    }

    @MainActor
    func testHostedTabStripFitsMinimumSlotWithoutNativeSegmentedControl() {
        let hostingView = NSHostingView(rootView: TilePilotTabStrip(selection: .constant(.tiling)))
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: TilePilotTabStrip.maximumWidth,
            height: TilePilotTabStrip.height
        )
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertLessThan(hostingView.fittingSize.width, TilePilotTabStrip.maximumWidth)
        XCTAssertFalse(containsNativeSegmentedControl(in: hostingView))
    }

    @MainActor
    private func containsNativeSegmentedControl(in view: NSView) -> Bool {
        if String(describing: type(of: view)).localizedCaseInsensitiveContains("segmentedcontrol") {
            return true
        }
        return view.subviews.contains { containsNativeSegmentedControl(in: $0) }
    }
}
#endif
