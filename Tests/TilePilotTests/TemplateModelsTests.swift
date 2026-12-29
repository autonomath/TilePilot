#if canImport(XCTest)
import CoreGraphics
import XCTest
@testable import TilePilot

final class TemplateModelsTests: XCTestCase {
    func testDisplayShapeKeyMatchesEquivalentAspectRatios() {
        let key = DisplayShapeKey.from(width: 3840, height: 2160)

        XCTAssertNotNil(key)
        XCTAssertTrue(key?.matches(width: 2560, height: 1440) == true)
        XCTAssertFalse(key?.matches(width: 1512, height: 982) == true)
    }

    func testFitNoticeDescribesTheShrink() {
        let key = DisplayShapeKey.from(width: 3840, height: 2160)!

        XCTAssertNil(key.fitNotice(width: 2560, height: 1440))
        XCTAssertTrue(key.fitNotice(width: 1800, height: 1169)?.contains("87% height, leaving empty bands above and below") == true)
        XCTAssertTrue(key.fitNotice(width: 5120, height: 1440)?.contains("50% width, leaving empty bands left and right") == true)
    }

    func testWindowLayoutTemplateSortsTopToBottomThenLeftToRight() {
        let lowerLeft = WindowLayoutSlot(normalizedX: 0.05, normalizedY: 0.55, normalizedWidth: 0.3, normalizedHeight: 0.3)
        let topRight = WindowLayoutSlot(normalizedX: 0.55, normalizedY: 0.08, normalizedWidth: 0.3, normalizedHeight: 0.3)
        let topLeft = WindowLayoutSlot(normalizedX: 0.05, normalizedY: 0.08, normalizedWidth: 0.3, normalizedHeight: 0.3)

        let ordered = WindowLayoutTemplate.sortedSlots([lowerLeft, topRight, topLeft])

        XCTAssertEqual(ordered.map(\.id), [topLeft.id, topRight.id, lowerLeft.id])
    }

    func testWindowLayoutSlotDecodesMissingAllowedAppsAsAnyApp() throws {
        let json = """
        {
          "id": "00000000-0000-0000-0000-000000000111",
          "normalizedX": 0.1,
          "normalizedY": 0.2,
          "normalizedWidth": 0.3,
          "normalizedHeight": 0.4,
          "zIndex": 2
        }
        """

        let slot = try JSONDecoder().decode(WindowLayoutSlot.self, from: Data(json.utf8))

        XCTAssertEqual(slot.allowedApps, [])
        XCTAssertEqual(slot.zIndex, 2)
    }

    func testWindowLayoutSlotCanonicalizesAllowedApps() {
        let slot = WindowLayoutSlot(
            normalizedX: 0.1,
            normalizedY: 0.1,
            normalizedWidth: 0.4,
            normalizedHeight: 0.4,
            allowedApps: [" Telegram ", "telegram", "Slack"]
        )

        XCTAssertEqual(slot.allowedApps, ["Slack", "Telegram"])
    }

    func testReleaseDefaultsIncludeTemplateLibrary() {
        let templates = ReleaseDefaultsService().currentProfile().userState.windowLayoutTemplates

        XCTAssertGreaterThanOrEqual(templates.count, 24)
        XCTAssertTrue(templates.contains { $0.name == "Focus Split" })
        XCTAssertTrue(templates.contains { $0.name == "TV Ops Wall 3x3" })
        XCTAssertTrue(templates.contains { $0.name == "Ultrawide Hero" })
        XCTAssertTrue(templates.contains { $0.name == "Dual Display Periphery" })
        XCTAssertTrue(templates.allSatisfy { !$0.slots.isEmpty })
    }

    func testStarterLayoutsCoverTheirCanvasWithoutGapsOrOverlaps() {
        let templates = ReleaseDefaultsService().currentProfile().userState.windowLayoutTemplates
        for template in templates {
            // The 6 + 2 foreground pair and the scratchpad intentionally sit over the layout.
            let base = template.slots.filter { $0.zIndex < 4 }
            let area = base.reduce(0.0) { $0 + $1.normalizedWidth * $1.normalizedHeight }
            XCTAssertEqual(area, 1, accuracy: 1e-10, template.name)
            for bounds in [
                CGRect(x: 0, y: 0, width: 3840, height: 2160),
                CGRect(x: 0, y: 0, width: 1285, height: 982),
                CGRect(x: -1131, y: -1897, width: 2561, height: 1441),
                CGRect(x: 179, y: 99, width: 1512, height: 982)
            ] {
                let frames = base.map { slot in
                    RecentWindowTemplatePlanner.absoluteFrame(
                        for: slot, sourceAspectRatio: template.displayShapeKey.aspectRatio, displayFrame: bounds
                    )
                }
                let canvas = frames.reduce(CGRect.null) { $0.union($1) }
                XCTAssertEqual(frames.reduce(0) { $0 + $1.width * $1.height }, canvas.width * canvas.height, template.name)
                for (index, frame) in frames.enumerated() {
                    XCTAssertTrue(bounds.contains(frame), template.name)
                    for other in frames.dropFirst(index + 1) {
                        XCTAssertTrue(frame.intersection(other).isEmpty, template.name)
                    }
                }
            }
        }
    }

    func testSixPlusTwoForegroundWindowsMeetInTheMiddle() {
        let templates = ReleaseDefaultsService().currentProfile().userState.windowLayoutTemplates
        let pairs = templates.filter { $0.name.hasPrefix("6 + 2") }
        XCTAssertEqual(pairs.count, 2)
        for template in pairs {
            let front = template.slots.filter { $0.zIndex >= 4 }
            XCTAssertEqual(front.map(\.zIndex), [4, 5])
            XCTAssertEqual(front.first?.normalizedRect.maxX, 0.5)
            XCTAssertEqual(front.last?.normalizedRect.minX, 0.5)
            let frames = front.map {
                RecentWindowTemplatePlanner.absoluteFrame(
                    for: $0, sourceAspectRatio: template.displayShapeKey.aspectRatio,
                    displayFrame: CGRect(x: 0, y: 0, width: 1921, height: 1050)
                )
            }
            XCTAssertEqual(frames.first?.maxX, frames.last?.minX)
        }
    }

    func testNormalizedTemplateSlotZOrderPreservingOrderKeepsCanvasSequence() {
        let a = WindowLayoutSlot(normalizedX: 0.05, normalizedY: 0.05, normalizedWidth: 0.2, normalizedHeight: 0.2, zIndex: 0)
        let b = WindowLayoutSlot(normalizedX: 0.35, normalizedY: 0.05, normalizedWidth: 0.2, normalizedHeight: 0.2, zIndex: 1)
        let c = WindowLayoutSlot(normalizedX: 0.65, normalizedY: 0.05, normalizedWidth: 0.2, normalizedHeight: 0.2, zIndex: 2)

        let reordered = normalizedTemplateSlotZOrderPreservingOrder([a, c, b])

        XCTAssertEqual(reordered.map(\.id), [a.id, c.id, b.id])
        XCTAssertEqual(reordered.map(\.zIndex), [0, 1, 2])
    }

    func testClampedNormalizedTemplateRectStaysWithinCanvasBounds() {
        let rect = clampedNormalizedTemplateRect(CGRect(x: 0.92, y: 0.95, width: 0.2, height: 0.2))

        XCTAssertGreaterThanOrEqual(rect.minX, 0)
        XCTAssertGreaterThanOrEqual(rect.minY, 0)
        XCTAssertLessThanOrEqual(rect.maxX, 1)
        XCTAssertLessThanOrEqual(rect.maxY, 1)
        XCTAssertGreaterThanOrEqual(rect.width, 0.04)
        XCTAssertGreaterThanOrEqual(rect.height, 0.04)
    }

    func testSplitTemplateSlotRectVerticalProducesTwoHalves() {
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        let split = splitTemplateSlotRect(rect, axis: .vertical)

        XCTAssertNotNil(split)
        XCTAssertEqual(split?.0, CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(split?.1, CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
    }

    func testSplitTemplateSlotRectHorizontalProducesTwoHalves() {
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        let split = splitTemplateSlotRect(rect, axis: .horizontal)

        XCTAssertNotNil(split)
        XCTAssertEqual(split?.0, CGRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertEqual(split?.1, CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
    }
}
#endif
