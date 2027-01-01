import Foundation

/// What Solo Window, Backdrop, and the Window Picker cover the other windows with. Each keeps an opacity
/// of its own where it has one, and a new Work Set starts with this color.
enum CoverColor {
    static let defaultsKey = "TilePilot.coverColor"

    static func load(from defaults: UserDefaults = .standard) -> OverlayAccentColor {
        if let saved = OverlayAccentColor.from(userDefaultsArray: defaults.array(forKey: defaultsKey) as? [Double]) { return saved }
        // Up to 0.7.0, each had a color of its own. One that someone changed becomes the color of all three.
        guard let changed = earlierColors(in: defaults).first(where: { $0 != .coverDefault }) else { return .coverDefault }
        save(changed, to: defaults)
        return changed
    }

    static func save(_ color: OverlayAccentColor, to defaults: UserDefaults = .standard) {
        defaults.set(color.userDefaultsArray, forKey: defaultsKey)
    }

    private static func earlierColors(in defaults: UserDefaults) -> [OverlayAccentColor] {
        struct Earlier: Decodable { var color: OverlayAccentColor }
        let modes = [SoloWindowSettings.defaultsKey, BackdropSettings.defaultsKey].compactMap { key in
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Earlier.self, from: $0) }?.color
        }
        let picker = OverlayAccentColor.from(userDefaultsArray: defaults.array(forKey: "TilePilot.recentWindowTiler.backdropColor") as? [Double])
        return modes + [picker].compactMap { $0 }
    }
}
