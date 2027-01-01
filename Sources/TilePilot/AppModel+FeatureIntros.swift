import Foundation

@MainActor
extension AppModel {
    private static let openIntrosKey = "TilePilot.openFeatureIntros"

    /// Open until the feature is in use. After someone opens or closes it, it stays that way.
    func isIntroOpen(_ intro: FeatureIntro) -> Bool {
        savedIntros[intro.rawValue] ?? !isInUse(intro)
    }

    func setIntroOpen(_ intro: FeatureIntro, _ isOpen: Bool) {
        var saved = savedIntros
        saved[intro.rawValue] = isOpen
        UserDefaults.standard.set(saved, forKey: Self.openIntrosKey)
    }

    /// For a use that leaves nothing behind to tell it by, such as applying a starter template.
    func closeIntroAfterFirstUse(_ intro: FeatureIntro) {
        guard savedIntros[intro.rawValue] == nil else { return }
        setIntroOpen(intro, false)
    }

    /// Back to how a new install has them.
    func resetIntros() {
        UserDefaults.standard.removeObject(forKey: Self.openIntrosKey)
    }

    private var savedIntros: [String: Bool] {
        UserDefaults.standard.dictionary(forKey: Self.openIntrosKey) as? [String: Bool] ?? [:]
    }

    /// Whether someone has made one of their own. The starter templates come with TilePilot.
    private func isInUse(_ intro: FeatureIntro) -> Bool {
        switch intro {
        case .workArea:
            return !workAreas.isEmpty
        case .templates:
            let starters = Set(releaseDefaultsService.defaultWindowLayoutTemplates().map(\.id))
            return windowLayoutTemplates.contains { !starters.contains($0.id) }
        case .workSets:
            return !workSets.isEmpty
        case .keyboardLayers:
            return !keyboardLayers.isEmpty
        }
    }
}
