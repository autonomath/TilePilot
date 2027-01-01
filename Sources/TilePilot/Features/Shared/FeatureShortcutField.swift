import SwiftUI

/// The shortcut of one action, to record or clear in place.
struct FeatureShortcutField: View {
    @EnvironmentObject private var model: AppModel
    let featureID: FeatureControlID
    var width: CGFloat = 196

    var body: some View {
        let row = model.featureControlRow(forID: featureID)
        let combo = row?.shortcutEntry?.combo ?? row?.assignedCombo
        ShortcutRecorderField(
            symbols: combo.map { model.displayShortcutComboSymbols(from: $0) } ?? "",
            spelledOut: combo.map { model.displayShortcutComboWords(from: $0) },
            isRecording: model.recordingFeatureID == featureID,
            onRecord: { model.beginShortcutRecording(for: featureID) },
            onCancelRecording: { model.stopShortcutRecording() },
            onClear: row?.shortcutEntry == nil ? nil : { model.removeShortcut(for: featureID) },
            width: width
        )
    }
}

/// How recording or running a shortcut went.
struct ShortcutFeedback: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let error = model.lastErrorMessage {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .textSelection(.enabled)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if let message = model.lastActionMessage {
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
