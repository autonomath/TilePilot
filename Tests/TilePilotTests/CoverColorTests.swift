#if canImport(XCTest)
import AppKit
import XCTest
@testable import TilePilot

/// Solo Window, Backdrop, and the Window Picker share one color. Up to 0.7.0, each had its own.
final class CoverColorTests: XCTestCase {
    private var suite = ""
    private var defaults = UserDefaults.standard
    private let blue = OverlayAccentColor(red: 0, green: 0.2, blue: 0.6, alpha: 1)
    private let green = OverlayAccentColor(red: 0.1, green: 0.5, blue: 0.2, alpha: 1)

    override func setUp() async throws {
        suite = "CoverColorTests-" + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testStartsAsTheDarkGrayAllThreeHad() throws {
        XCTAssertEqual(CoverColor.load(from: defaults), .coverDefault)
        try saveEarlier(solo: .coverDefault, backdrop: .coverDefault, picker: .coverDefault)
        XCTAssertEqual(CoverColor.load(from: defaults), .coverDefault)
        XCTAssertEqual(ReleaseDefaultsService().currentProfile().userState.coverColor, .coverDefault)
    }

    func testKeepsAColorSomeoneChangedBefore() throws {
        try saveEarlier(solo: .coverDefault, backdrop: blue, picker: green)
        XCTAssertEqual(CoverColor.load(from: defaults), blue)

        // The settings it came from no longer hold a color once they are saved again.
        BackdropSettings(opacity: 0.5).save(to: defaults)
        XCTAssertEqual(CoverColor.load(from: defaults), blue)
    }

    func testAPickerColorCountsToo() throws {
        try saveEarlier(solo: .coverDefault, backdrop: .coverDefault, picker: green)
        XCTAssertEqual(CoverColor.load(from: defaults), green)
    }

    func testASavedColorWinsOverEarlierOnes() throws {
        try saveEarlier(solo: blue, backdrop: blue, picker: blue)
        CoverColor.save(.coverDefault, to: defaults)
        XCTAssertEqual(CoverColor.load(from: defaults), .coverDefault)
    }

    func testEarlierSettingsStillLoadWithoutTheirColor() throws {
        defaults.set(Data(#"{"color":{"red":0,"green":0.2,"blue":0.6,"alpha":1},"opacity":0.95,"allDisplays":false,"peek":false,"followFocus":true}"#.utf8),
                     forKey: SoloWindowSettings.defaultsKey)
        XCTAssertEqual(SoloWindowSettings.load(from: defaults), SoloWindowSettings(opacity: 0.95, allDisplays: false, peek: false, followFocus: true))
    }

    private func saveEarlier(solo: OverlayAccentColor, backdrop: OverlayAccentColor, picker: OverlayAccentColor) throws {
        struct Earlier: Encodable { var color: OverlayAccentColor; var opacity = 1.0 }
        defaults.set(try JSONEncoder().encode(Earlier(color: solo)), forKey: SoloWindowSettings.defaultsKey)
        defaults.set(try JSONEncoder().encode(Earlier(color: backdrop)), forKey: BackdropSettings.defaultsKey)
        defaults.set(picker.userDefaultsArray, forKey: "TilePilot.recentWindowTiler.backdropColor")
    }
}
#endif
