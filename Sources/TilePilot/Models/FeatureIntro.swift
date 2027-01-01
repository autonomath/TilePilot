/// A feature most people haven't met in another app. Its page starts with what the feature is for, and
/// keeps only a line of that once it is in use.
enum FeatureIntro: String, CaseIterable, Sendable {
    case workArea
    case templates
    case workSets
    case keyboardLayers

    init?(_ page: TilePilotPage) {
        switch page {
        case .workArea: self = .workArea
        case .templates: self = .templates
        case .workSets: self = .workSets
        case .keyboardLayers: self = .keyboardLayers
        case .tiling, .focus, .mouse, .actions, .general, .configFiles: return nil
        }
    }

    /// The line that is left when it's closed.
    var question: String {
        switch self {
        case .workArea: return "What is a Work Area?"
        case .templates: return "What is a template?"
        case .workSets: return "What is a Work Set?"
        case .keyboardLayers: return "What is a keyboard layer?"
        }
    }

    var explanation: String {
        switch self {
        case .workArea:
            return "Use only part of a big screen. Windows stay inside the rectangle you draw."
        case .templates:
            return "Save where windows go, then send windows back to those spots."
        case .workSets:
            return "Save which windows belong together, then bring them all forward at once."
        case .keyboardLayers:
            return "Hold a key such as Tab and press another to run an action, like Tab + C to open Chrome."
        }
    }

    /// The button that starts using it.
    var startTitle: String {
        switch self {
        case .workArea: return "Draw a Work Area"
        case .templates: return "Save This Desktop"
        case .workSets: return "Save These Windows"
        case .keyboardLayers: return "Add a Layer"
        }
    }

    var helpTopic: ContextHelpTopic {
        switch self {
        case .workArea: return .workArea
        case .templates: return .templates
        case .workSets: return .workSets
        case .keyboardLayers: return .keyboardLayers
        }
    }
}
