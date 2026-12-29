import SwiftUI

/// How one shortcut is pressed, and the apps it works in.
struct ShortcutOptionsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let entry: ShortcutEntry
    let title: String

    private enum Press: Hashable { case once, twice, thenAnother }
    private enum Scope: Hashable { case everywhere, except, only }

    @State private var press: Press
    @State private var next: String?
    @State private var scope: Scope
    @State private var apps: [String]
    @State private var error: String?
    @State private var isSaving = false

    private static let nextKeyID = "options.next"

    init(entry: ShortcutEntry, title: String) {
        self.entry = entry
        self.title = title
        let presses = entry.statement?.presses ?? []
        _press = State(initialValue: entry.statement?.isPressedTwice == true ? .twice : presses.count > 1 ? .thenAnother : .once)
        _next = State(initialValue: entry.statement?.isPressedTwice == true ? nil : presses.dropFirst().first)
        switch entry.statement?.reach {
        case .except(let names): (_scope, _apps) = (State(initialValue: .except), State(initialValue: names))
        case .only(let names): (_scope, _apps) = (State(initialValue: .only), State(initialValue: names))
        default: (_scope, _apps) = (State(initialValue: .everywhere), State(initialValue: []))
        }
    }

    /// Three or more presses in a row can only be written in skhdrc.
    private var canChangePresses: Bool { (entry.statement?.presses.count ?? 1) <= 2 }

    /// What Save writes. Nil until everything is filled in.
    private var result: ShortcutStatement? {
        guard var statement = entry.statement, let first = statement.presses.first else { return nil }
        if canChangePresses {
            switch press {
            case .once: statement.presses = [first]
            case .twice: statement.presses = [first, first]
            case .thenAnother:
                guard let next else { return nil }
                statement.presses = [first, next]
            }
        }
        switch scope {
        case .everywhere: statement.setReach(.everyApp)
        case .except, .only:
            guard !apps.isEmpty else { return nil }
            statement.setReach(scope == .except ? .except(apps) : .only(apps))
        }
        return statement
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(model.displayShortcutComboSymbols(from: result?.keys ?? entry.combo))
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(1.5)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }

            if entry.statement?.reach == .mixed {
                Text("This shortcut does different things in different apps. You can change that on line \(entry.sourceLine) of skhdrc.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                options
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Open skhdrc") {
                    dismiss()
                    model.openShortcutSource(entry)
                }
                .help("Line \(entry.sourceLine)")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(result == nil || result == entry.statement || isSaving)
            }
        }
        .padding(18)
        .frame(width: 470)
        .onDisappear { model.stopShortcutRecording() }
    }

    private var options: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 16) {
            if canChangePresses {
                GridRow {
                    Text("Press").gridColumnAlignment(.trailing)
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Press", selection: $press) {
                            Text("Once").tag(Press.once)
                            Text("Twice in a row").tag(Press.twice)
                            Text("Then another key").tag(Press.thenAnother)
                        }
                        if press == .thenAnother {
                            ShortcutRecorderField(
                                symbols: next.map { model.displayShortcutComboSymbols(from: $0) } ?? "",
                                spelledOut: next.map { model.displayShortcutComboWords(from: $0) },
                                isRecording: model.recordingShortcutStableKey == Self.nextKeyID,
                                onRecord: recordNext,
                                onCancelRecording: { model.stopShortcutRecording() },
                                width: 150,
                                placeholder: "Record Key"
                            )
                            .padding(.leading, 20)
                        }
                    }
                }
            }
            GridRow {
                Text("Works in").gridColumnAlignment(.trailing)
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Works in", selection: $scope) {
                        Text("Every app").tag(Scope.everywhere)
                        Text("Every app except these").tag(Scope.except)
                        Text("Only these apps").tag(Scope.only)
                    }
                    if scope != .everywhere {
                        WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(apps, id: \.self) { name in
                                AppChip(name: name) { apps.removeAll { $0 == name } }
                            }
                            AddAppMenu(message: "Choose an app.", excluded: apps) { apps.append($0) }
                        }
                        .padding(.leading, 20)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .onChange(of: press) { value in
            if value == .thenAnother, next == nil { recordNext() } else if value != .thenAnother { model.stopShortcutRecording() }
        }
    }

    private func recordNext() {
        model.recordKeys(for: Self.nextKeyID, anyKey: true) { next = $0 }
    }

    private func save() {
        guard let result else { return }
        isSaving = true
        Task {
            if await model.saveShortcutOptions(result, for: entry) {
                dismiss()
            } else {
                error = model.lastErrorMessage
                isSaving = false
            }
        }
    }
}
