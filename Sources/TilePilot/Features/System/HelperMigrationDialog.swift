import SwiftUI

extension View {
    /// Asks whether to keep or replace the yabai or shortcut tool this Mac already has.
    func helperMigrationDialog(_ model: AppModel) -> some View {
        confirmationDialog(
            model.helperMigrationPrompt?.title ?? "",
            isPresented: Binding(
                get: { model.helperMigrationPrompt != nil },
                set: { if !$0 { model.dismissHelperMigrationPrompt() } }
            ),
            titleVisibility: .visible
        ) {
            Button("Keep Mine") { model.keepExistingHelperInstall() }
            Button("Use TilePilot's", role: .destructive) { model.replaceWithManagedHelpers() }
            Button("Cancel", role: .cancel) { model.dismissHelperMigrationPrompt() }
        } message: {
            Text(model.helperMigrationPrompt?.message ?? "")
        }
    }
}
