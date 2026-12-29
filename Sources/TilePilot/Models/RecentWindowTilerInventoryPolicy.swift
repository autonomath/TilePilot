import Foundation

enum RecentWindowTilerInventoryPolicy {
    static func supportsRole(role: String, subrole: String) -> Bool {
        let role = role.trimmingCharacters(in: .whitespacesAndNewlines)
        let subrole = subrole.trimmingCharacters(in: .whitespacesAndNewlines)
        // Missing AX metadata can still describe a controllable window. Known
        // tooltips, sheets and dialogs must not borrow another window's identity.
        return (role.isEmpty || role == "AXWindow") &&
            (subrole.isEmpty || subrole == "AXStandardWindow")
    }
}
