#if canImport(XCTest)
import AppKit
import SwiftUI
import XCTest
@testable import TilePilot

final class TilePilotTabTests: XCTestCase {
    func testTabOrderAndTitlesStayStable() {
        XCTAssertEqual(
            TilePilotTab.allCases.map(\.title),
            [
                "Overview",
                "Behaviors",
                "Work Area",
                "Actions & Shortcuts",
                "Keyboard Layers",
                "Templates",
                "Work Sets",
                "Appearance",
                "Config Files",
                "System",
            ]
        )
    }

    func testKeyboardNavigationMovesBetweenTabsAndStopsAtBoundaries() {
        XCTAssertEqual(TilePilotTab.now.moved(by: -1), .now)
        XCTAssertEqual(TilePilotTab.now.moved(by: 1), .windowBehavior)
        XCTAssertEqual(TilePilotTab.actions.moved(by: 1), .keyboardLayers)
        XCTAssertEqual(TilePilotTab.system.moved(by: -1), .files)
        XCTAssertEqual(TilePilotTab.system.moved(by: 1), .system)
    }

    @MainActor
    func testHostedTabStripFitsMinimumSlotWithoutNativeSegmentedControl() {
        let hostingView = NSHostingView(rootView: TilePilotTabStrip(selection: .constant(.now)))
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
