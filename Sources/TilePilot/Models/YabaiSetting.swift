import Foundation

/// What yabai says about its settings, in the words it accepts.
enum YabaiSetting {
    static func input(_ name: String, from output: String) -> String {
        let value = output.trimmingCharacters(in: .whitespacesAndNewlines)
        // Asked for auto_balance, yabai answers with words it turns down as a value.
        switch (name, value) {
        case ("auto_balance", "horizontal"): return "x-axis"
        case ("auto_balance", "vertical"): return "y-axis"
        default: return value
        }
    }
}
