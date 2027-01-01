#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

/// What the pages of unfamiliar features say at the top, and when that is open.
@MainActor
final class FeatureIntroTests: XCTestCase {
    override func setUp() async throws {
        _ = NSApplication.shared
        AppModel().resetIntros()
    }

    override func tearDown() async throws {
        AppModel().resetIntros()
    }

    func testEveryIntroHasAPageAndAPicture() {
        XCTAssertEqual(Set(TilePilotPage.allCases.compactMap(FeatureIntro.init)), Set(FeatureIntro.allCases))
        for intro in FeatureIntro.allCases {
            XCTAssertTrue(intro.helpTopic.hasDiagram, intro.rawValue)
            XCTAssertTrue(intro.question.hasSuffix("?"), intro.question)
            XCTAssertLessThan(intro.explanation.count, 100, "Short enough to read at a glance")
        }
    }

    func testOpenOnANewInstall() {
        let model = newInstall()
        for intro in FeatureIntro.allCases { XCTAssertTrue(model.isIntroOpen(intro), intro.rawValue) }
    }

    func testClosedOnceTheFeatureIsSetUp() {
        let model = newInstall()
        model.workAreas = [WorkAreaConfiguration(displayUUID: "ABC", displayName: "Test", displayWidth: 1000, displayHeight: 700, enabled: false,
                                                 normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1))]
        model.windowLayoutTemplates.append(WindowLayoutTemplate(
            name: "Mine", sourceDisplayName: "Test", displayShapeKey: model.windowLayoutTemplates[0].displayShapeKey, slots: []
        ))
        model.workSets = [WorkSet(name: "Writing", sourceDisplayName: "Test", scopeKey: WorkSetScopeKey(displayID: 1, spaceIndex: 1), members: [])]
        model.keyboardLayers = [KeyboardLayer(trigger: .tab, bindings: [])]

        for intro in FeatureIntro.allCases { XCTAssertFalse(model.isIntroOpen(intro), intro.rawValue) }
    }

    func testStaysAsSomeoneLeftIt() {
        let model = newInstall()
        model.setIntroOpen(.workSets, false)
        XCTAssertFalse(model.isIntroOpen(.workSets))
        XCTAssertTrue(model.isIntroOpen(.templates), "Only that one")

        model.workSets = [WorkSet(name: "Writing", sourceDisplayName: "Test", scopeKey: WorkSetScopeKey(displayID: 1, spaceIndex: 1), members: [])]
        model.setIntroOpen(.workSets, true)
        XCTAssertTrue(AppModel().isIntroOpen(.workSets), "Also after a restart")
    }

    func testApplyingAStarterTemplateClosesItOnlyIfNobodyChose() {
        let model = newInstall()
        model.closeIntroAfterFirstUse(.templates)
        XCTAssertFalse(model.isIntroOpen(.templates))

        model.setIntroOpen(.templates, true)
        model.closeIntroAfterFirstUse(.templates)
        XCTAssertTrue(model.isIntroOpen(.templates))
    }

    func testTourNamesEveryTabAndEveryUnfamiliarFeature() {
        let pages = SetupGuideWelcomeContent.pages
        XCTAssertEqual(pages[0].highlights.map(\.title), TilePilotTab.allCases.map(\.title))
        let later = Set(pages.dropFirst().flatMap(\.highlights).map(\.title))
        for title in ["Work Area", "Templates", "Work Sets", "Keyboard Layers"] { XCTAssertTrue(later.contains(title), title) }
        for page in pages { XCTAssertEqual(Set(page.highlights.map(\.id)).count, page.highlights.count, page.id) }
    }

    private func newInstall() -> AppModel {
        let model = AppModel()
        let defaults = ReleaseDefaultsService().currentProfile().userState
        model.workAreas = defaults.workAreas
        model.windowLayoutTemplates = defaults.windowLayoutTemplates
        model.workSets = defaults.workSets
        model.keyboardLayers = []
        return model
    }
}
#endif
