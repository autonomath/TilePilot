import SwiftUI

/// What applies to every shortcut: apps where they are off, ⌘Q twice, and keys that press others.
struct ShortcutSettingsCard: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isExpanded: Bool
    /// A remapped key that isn't complete yet.
    @State private var draft: Draft?
    /// Where the ⌘Q switch was just set, until that is saved.
    @State private var quitTwice: Bool?

    private struct Draft: Equatable {
        var keys: String?
        var target: String?
    }

    var body: some View {
        let senders = model.keySenders
        CatalogCard(
            title: "Shortcut Settings",
            summary: "Apps without shortcuts, ⌘Q twice, remapped keys",
            systemImage: "slider.horizontal.3",
            helpTopic: .shortcutSettings,
            count: model.appsWithoutShortcuts.count + (model.quitTwiceShortcut == nil ? 0 : 1) + senders.count,
            isExpanded: $isExpanded
        ) {
            EmptyView()
        } rows: {
            appsRow
            quitRow
            CatalogRow(title: "Remapped Keys", description: "Keys that press others, such as ⌃H for ←.") {
                if let first = senders.first {
                    senderFields(first)
                } else if draft == nil {
                    addButton
                } else {
                    draftFields
                }
            }
            if let first = senders.first {
                ForEach(senders.dropFirst(), id: \.line) { sender in
                    CatalogRow(title: "", description: nil) { senderFields(sender) }
                }
                CatalogRow(title: "", description: nil) {
                    if draft == nil { addButton } else { draftFields }
                }
                .id("add-after-\(first.line)")
            }
        }
        .onDisappear { draft = nil }
    }

    // MARK: Apps

    private var appsRow: some View {
        CatalogRow(title: "Off in These Apps", description: nil) {
            WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 4) {
                ForEach(model.appsWithoutShortcuts, id: \.self) { app in
                    if model.canTurnShortcutsBackOn(in: app) {
                        AppChip(name: app.name) { model.turnShortcutsBackOn(in: app.name) }
                    } else {
                        AppChip(name: app.name, note: "Line \(app.line) of skhdrc turns shortcuts off here")
                    }
                }
                AddAppMenu(message: "Choose an app that should get your shortcuts itself.", excluded: model.appsWithoutShortcuts.map(\.name)) {
                    model.turnShortcutsOff(in: $0)
                }
                if model.appsWithoutShortcuts.isEmpty {
                    Text("The app gets them instead, so AnyDesk can pass them to the other Mac.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(height: 24)
                }
            }
            .padding(.vertical, 3)
        }
    }

    // MARK: Quitting

    private var quitRow: some View {
        CatalogRow(title: "Press ⌘Q Twice to Quit", description: "The first press only shows a reminder.") {
            Toggle("Press ⌘Q twice to quit", isOn: Binding(
                get: { quitTwice ?? (model.quitTwiceShortcut != nil) },
                set: {
                    quitTwice = $0
                    model.setQuitTwice($0)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(!model.canChangeQuitTwice)
            .help(model.canChangeQuitTwice ? "" : "Line \(model.quitTwiceShortcut?.line ?? 0) of skhdrc does this")
            .onChange(of: model.isSavingConfig) { isSaving in
                if !isSaving { quitTwice = nil }
            }
        }
    }

    // MARK: Remapped keys

    private func senderFields(_ sender: ShortcutFile.Statement) -> some View {
        let id = "remap.\(sender.line)"
        return HStack(spacing: CatalogMetrics.spacing) {
            field(sender.shortcut?.keys, id: id) { model.changeKeySender(sender, keys: $0) }
            arrow
            field(sender.shortcut?.pressedInstead, id: id + ".target", anyKey: true) { model.changeKeySender(sender, pressing: $0) }
            if model.isManaged(sender) {
                CatalogIconButton(systemImage: "minus.circle", help: "Take this remap out") { model.removeKeySender(sender) }
            } else {
                Text("Line \(sender.line) of skhdrc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let reach = sender.shortcut.flatMap(model.shortcutReachText) {
                CatalogTag(text: reach)
            }
        }
    }

    private var addButton: some View {
        Button {
            draft = Draft()
            recordDraftKeys()
        } label: {
            Label("Add", systemImage: "plus")
        }
        .controlSize(.small)
    }

    private var draftFields: some View {
        HStack(spacing: CatalogMetrics.spacing) {
            field(draft?.keys, id: Self.draftKeysID, placeholder: "Press This") { _ in }
            arrow
            field(draft?.target, id: Self.draftTargetID, placeholder: "To Press This", anyKey: true) { _ in }
            CatalogIconButton(systemImage: "minus.circle", help: "Cancel") {
                model.stopShortcutRecording()
                draft = nil
            }
        }
    }

    private static let draftKeysID = "remap.draft"
    private static let draftTargetID = "remap.draft.target"

    /// One key after the other, then it is saved.
    private func recordDraftKeys() {
        model.recordKeys(for: Self.draftKeysID) { keys in
            draft?.keys = keys
            if draft?.target == nil { recordDraftTarget() } else { saveDraft() }
        }
    }

    private func recordDraftTarget() {
        model.recordKeys(for: Self.draftTargetID, anyKey: true) { target in
            draft?.target = target
            if draft?.keys == nil { recordDraftKeys() } else { saveDraft() }
        }
    }

    private func saveDraft() {
        guard let keys = draft?.keys, let target = draft?.target else { return }
        draft = nil
        model.addKeySender(keys: keys, pressing: target)
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .accessibilityLabel("presses")
    }

    private func field(
        _ keys: String?, id: String, placeholder: String = "Record", anyKey: Bool = false, assign: @escaping (String) -> Void
    ) -> some View {
        ShortcutRecorderField(
            symbols: keys.map { model.displayShortcutComboSymbols(from: $0) } ?? "",
            spelledOut: keys.map { model.displayShortcutComboWords(from: $0) },
            isRecording: model.recordingShortcutStableKey == id,
            onRecord: {
                switch id {
                case Self.draftKeysID: recordDraftKeys()
                case Self.draftTargetID: recordDraftTarget()
                default: model.recordKeys(for: id, anyKey: anyKey, assign: assign)
                }
            },
            onCancelRecording: { model.stopShortcutRecording() },
            width: 120,
            placeholder: placeholder
        )
    }
}

/// An app by icon and name, with a button to take it off the list.
struct AppChip: View {
    let name: String
    var note: String?
    var onRemove: (() -> Void)?

    init(name: String, note: String? = nil, onRemove: (() -> Void)? = nil) {
        self.name = name
        self.note = note
        self.onRemove = onRemove
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon = AppIconResolver.shared.icon(forAppNamed: name, size: 16) {
                Image(nsImage: icon)
            }
            Text(name)
                .lineLimit(1)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Take \(name) off the list")
                .accessibilityLabel("Take \(name) off the list")
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, onRemove == nil ? 8 : 3)
        .frame(height: 24)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        .help(note ?? name)
    }
}

/// Picks a running app, or any other from the Applications folder.
struct AddAppMenu: View {
    @EnvironmentObject private var model: AppModel
    let message: String
    let excluded: [String]
    let add: (String) -> Void

    var body: some View {
        Menu {
            let taken = Set(excluded.map { $0.lowercased() })
            ForEach(model.keyboardLayerRunningApps.filter { !taken.contains($0.name.lowercased()) }, id: \.path) { app in
                Button {
                    add(app.name)
                } label: {
                    if let icon = AppIconResolver.shared.icon(forAppNamed: app.name, size: 16) {
                        Image(nsImage: icon)
                    }
                    Text(app.name)
                }
            }
            Divider()
            Button("Other App…") {
                if let app = AppModel.chooseApp(message: message) { add(app.name) }
            }
        } label: {
            Label("Add App", systemImage: "plus")
        }
        .controlSize(.small)
        .fixedSize()
        .frame(height: 24)
    }
}
