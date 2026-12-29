import AppKit
import Combine
import SwiftUI

private final class KeyboardLayerEditorPanel: NSPanel {
    var onClose: (() -> Void)?

    /// Esc closes the window, even while a text field has focus.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            onClose?()
            return true
        }
        if event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "f",
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           let field = initialFirstResponder as? NSSearchField {
            makeFirstResponder(field)
            field.selectText(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }
}

/// The key window: what one layer key does. Opens from the Keyboard Layers card, or with the
/// right button and a key its layer doesn't list yet.
@MainActor
final class KeyboardLayerEditorWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var isClosingFromModel = false
    private var shownTarget: KeyboardLayerEditorTarget?

    init(model: AppModel) {
        self.model = model
        let panel = KeyboardLayerEditorPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
            // Non-activating: macOS won't activate TilePilot for a key press its event tap took,
            // so the panel takes keyboard focus without it, in front of the app you were using.
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.contentMinSize = NSSize(width: 640, height: 440)
        super.init(window: panel)
        panel.delegate = self
        panel.onClose = { [weak model] in model?.closeKeyboardLayerEditor() }

        model.$keyboardLayerEditorTarget
            .receive(on: RunLoop.main)
            .sink { [weak self] target in self?.sync(target) }
            .store(in: &cancellables)
        model.$keyboardLayers
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTitle() }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosingFromModel else { return }
        model.closeKeyboardLayerEditor()
    }

    private func sync(_ target: KeyboardLayerEditorTarget?) {
        guard let window else { return }
        guard let target else {
            shownTarget = nil
            if window.isVisible {
                isClosingFromModel = true
                window.close()
                isClosingFromModel = false
            }
            return
        }
        guard target != shownTarget else { return }
        shownTarget = target
        let wasVisible = window.isVisible
        let frame = window.frame
        // A fresh view for each key, so its search and category start over.
        window.contentViewController = NSHostingController(rootView: KeyboardLayerEditorView(model: model, target: target))
        if wasVisible {
            window.setFrame(frame, display: true)
        } else {
            placeAtPointer(window, size: frame.size)
        }
        updateTitle()
        window.makeKeyAndOrderFront(nil)
        if target.recordsKey {
            model.beginKeyboardLayerRecording(.key(layerID: target.layerID, bindingID: target.bindingID))
        }
    }

    /// Opens with its top-left corner by the pointer, kept on the pointer's screen.
    private func placeAtPointer(_ window: NSWindow, size: NSSize) {
        let pointer = NSEvent.mouseLocation
        guard let visible = (NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame else {
            window.center()
            return
        }
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        let x = min(max(pointer.x - 24, visible.minX), visible.maxX - width)
        let y = min(max(pointer.y + 24 - height, visible.minY), visible.maxY - height)
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    /// "Right Click + K", or "Right Click + New Key" before the key is recorded.
    private func updateTitle() {
        guard let target = shownTarget,
              let layer = model.keyboardLayers.first(where: { $0.id == target.layerID }) else { return }
        let key = layer.bindings.first { $0.id == target.bindingID }?.key?.symbols ?? "New Key"
        window?.title = "\(layer.trigger.title) + \(key)"
    }
}

/// An action's icon: a symbol, or the app's own icon.
struct KeyboardLayerActionIcon: View {
    let icon: KeyboardLayerPickerItem.Icon

    var body: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name)
                .foregroundStyle(.secondary)
        case .placement(let slot):
            Canvas { context, size in
                let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: size.height * 0.15)
                let outline = Path(roundedRect: bounds, cornerRadius: 2)
                context.stroke(outline, with: .foreground, lineWidth: 1)
                let inside = bounds.insetBy(dx: 2, dy: 2)
                let fill = CGRect(x: inside.minX + slot.minX * inside.width, y: inside.minY + slot.minY * inside.height,
                                  width: slot.width * inside.width, height: slot.height * inside.height)
                context.fill(Path(roundedRect: fill, cornerRadius: 1), with: .color(.accentColor))
            }
        case .app(let path):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
    }
}

struct KeyboardLayerEditorView: View {
    @ObservedObject var model: AppModel
    let target: KeyboardLayerEditorTarget

    @State private var category: KeyboardLayerActionCategory = .windows
    @State private var query = ""
    @State private var items: [KeyboardLayerPickerItem] = []
    @State private var installedApps: [KeyboardLayerApp] = []
    @State private var appleShortcuts: [String] = []
    @State private var loadingShortcuts = true
    @State private var results: [KeyboardLayerPickerItem] = []
    @State private var highlightedID: String?
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    @FocusState private var draftFocused: Bool

    private var layer: KeyboardLayer? { model.keyboardLayers.first { $0.id == target.layerID } }
    private var binding: KeyboardLayerBinding? { layer?.bindings.first { $0.id == target.bindingID } }
    private var keyTarget: KeyboardLayerRecordingTarget { .key(layerID: target.layerID, bindingID: target.bindingID) }
    private var outputTarget: KeyboardLayerRecordingTarget { .output(layerID: target.layerID, bindingID: target.bindingID) }

    var body: some View {
        Group {
            if let layer, let binding {
                VStack(spacing: 0) {
                    header(layer, binding)
                    Divider()
                    HStack(spacing: 0) {
                        sidebar
                        Divider()
                        VStack(spacing: 0) {
                            searchField
                            Divider()
                            actionList(binding)
                            settingsArea(binding)
                        }
                    }
                    Divider()
                    footer(layer, binding)
                }
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 640, idealWidth: 760, maxWidth: .infinity, minHeight: 440, idealHeight: 520, maxHeight: .infinity)
        .task { await load() }
    }

    // MARK: Top: the key

    private func header(_ layer: KeyboardLayer, _ binding: KeyboardLayerBinding) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Hold \(layer.trigger == .rightClick ? Text(Image(systemName: "computermouse")) : Text(layer.trigger.symbol)) +")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .help("Hold \(layer.trigger.title), then press this key")

                ShortcutRecorderField(
                    symbols: binding.key?.symbols ?? "",
                    spelledOut: binding.key?.spelledOut,
                    isRecording: model.keyboardLayerRecordingTarget == keyTarget,
                    onRecord: { model.beginKeyboardLayerRecording(keyTarget) },
                    onCancelRecording: { model.stopShortcutRecording() },
                    width: 120,
                    placeholder: "Record Key"
                )

                TextField("Description", text: Binding(
                    get: { binding.note ?? "" },
                    set: { model.setKeyboardLayerBindingNote($0, layerID: layer.id, bindingID: binding.id) }
                ))
                .textFieldStyle(.roundedBorder)
                .help("What this key is for")

                Button("Remove Key", role: .destructive) {
                    model.removeKeyboardLayerBinding(layer.id, binding.id)
                }
            }
            if let issue = model.keyboardLayerBindingIssue(binding, in: layer, featureTitles: model.keyboardLayerFeatureTitles) {
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let message = model.keyboardLayerMessage {
                Label(message, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    // MARK: Left: categories

    private var sidebar: some View {
        List(selection: Binding<KeyboardLayerActionCategory?>(
            get: { isSearching ? nil : category },
            set: { picked in
                guard let picked else { return }
                category = picked
                updateSearch("")
            }
        )) {
            ForEach(KeyboardLayerActionCategory.allCases) { category in
                Label(category.title, systemImage: category.systemImage)
                    .tag(category)
            }
        }
        .listStyle(.sidebar)
        .frame(width: 170)
    }

    // MARK: Right: search, actions, settings

    private var searchField: some View {
        KeyboardLayerActionSearchField(
            query: Binding(get: { query }, set: { updateSearch($0) }),
            focusOnOpen: model.keyboardLayerEditorDraft == nil,
            move: { moveHighlight($0) },
            choose: {
                guard let item = results.first(where: { $0.id == highlightedID }) else { return isSearching }
                choose(item)
                return true
            }
        )
        .frame(height: 30)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func updateSearch(_ text: String) {
        query = text
        updateResults(keepingHighlight: false)
    }

    private func updateResults(keepingHighlight: Bool) {
        results = isSearching ? KeyboardLayerActionCatalog.search(items, query: query) : []
        if !keepingHighlight || !results.contains(where: { $0.id == highlightedID }) {
            highlightedID = results.first?.id
        }
    }

    private func moveHighlight(_ distance: Int) -> Bool {
        guard let index = results.firstIndex(where: { $0.id == highlightedID }) else { return false }
        highlightedID = results[min(max(index + distance, 0), results.count - 1)].id
        return true
    }

    @ViewBuilder
    private func actionList(_ binding: KeyboardLayerBinding) -> some View {
        if isSearching {
            ScrollViewReader { proxy in
                List {
                    if results.isEmpty {
                        Text("No actions match “\(query)”.")
                            .foregroundStyle(.secondary)
                    } else {
                        Section {
                            ForEach(results) { item in
                                row(item, binding)
                                    .listRowBackground(item.id == highlightedID ? Color.accentColor.opacity(0.15) : Color.clear)
                                    .id(item.id)
                            }
                        } header: {
                            HStack {
                                Text("\(results.count) \(results.count == 1 ? "result" : "results")")
                                Spacer()
                                Text("↑ ↓ to browse   ↩ to choose")
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .onChange(of: highlightedID) { id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        } else {
            let rows = items.filter { $0.category == category }
            List {
                ForEach(category.sections, id: \.self) { section in
                    let entries = rows.filter { $0.section == section }
                    if !entries.isEmpty || section == "Apple Shortcuts" {
                        Section {
                            if entries.isEmpty {
                                Text(loadingShortcuts ? "Loading…" : "No shortcuts found.")
                                    .foregroundStyle(.secondary)
                            } else if category == .windows, ["Tools", "Focus", "Snap"].contains(section) {
                                actionGrid(entries, binding)
                            } else {
                                ForEach(entries) { item in row(item, binding) }
                            }
                        } header: {
                            HStack {
                                Text(section)
                                Spacer()
                                if section == "Apple Shortcuts" {
                                    Button("Refresh", action: reloadAppleShortcuts)
                                        .buttonStyle(.borderless)
                                        .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .id(category)
        }
    }

    private func actionGrid(_ entries: [KeyboardLayerPickerItem], _ binding: KeyboardLayerBinding) -> some View {
        let columns = entries.first?.section == "Focus"
            ? Array(repeating: GridItem(.flexible(), spacing: 6), count: entries.count)
            : [GridItem(.adaptive(minimum: 100), spacing: 6)]
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(entries) { item in
                let current = isCurrent(item, binding)
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                Button {
                    choose(item)
                } label: {
                    VStack(spacing: 4) {
                        KeyboardLayerActionIcon(icon: item.icon)
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 31, height: 21)
                        Text(item.gridTitle)
                            .font(.callout)
                        if let note = item.note {
                            Text(note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(current ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06), in: shape)
                    .overlay(shape.strokeBorder(current ? Color.accentColor : Color.secondary.opacity(0.2)))
                    .overlay(alignment: .topTrailing) {
                        if current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).padding(4)
                        }
                    }
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityValue(item.note ?? "")
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .listRowSeparator(.hidden)
    }

    private func row(_ item: KeyboardLayerPickerItem, _ binding: KeyboardLayerBinding) -> some View {
        let current = isCurrent(item, binding)
        return Button {
            if isSearching { highlightedID = item.id }
            choose(item)
        } label: {
            HStack(spacing: 9) {
                KeyboardLayerActionIcon(icon: item.icon)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).lineLimit(1)
                    if isSearching {
                        Text(item.category.title == item.section ? item.section : "\(item.category.title) › \(item.section)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if let note = item.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if current {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    @ViewBuilder
    private func settingsArea(_ binding: KeyboardLayerBinding) -> some View {
        if let draft = model.keyboardLayerEditorDraft {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                switch draft.setting {
                case .url:
                    settingLabel("Address")
                    TextField("example.com", text: draftText)
                        .textFieldStyle(.roundedBorder)
                        .focused($draftFocused)
                case .file, .folder:
                    settingLabel(draft.setting == .folder ? "Folder" : "File")
                    HStack {
                        TextField("Path", text: draftText)
                            .textFieldStyle(.roundedBorder)
                            .focused($draftFocused)
                        Button("Choose…") {
                            model.chooseKeyboardLayerEditorPath(folder: draft.setting == .folder)
                        }
                    }
                case .text, .command:
                    settingLabel(draft.setting == .text ? "Text to type" : "Shell command")
                    TextEditor(text: draftText)
                        .font(draft.setting == .command ? .system(.body, design: .monospaced) : .body)
                        .frame(height: 96)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor)))
                        .focused($draftFocused)
                    Text(draft.setting == .text ? "Pastes the text, then puts your clipboard back." : "Runs in zsh.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .shortcut:
                    EmptyView()
                }
            }
            .padding([.horizontal, .bottom], 10)
            .id(draft.setting)
            .task {
                // The field must be in the panel's responder chain before requesting focus.
                await Task.yield()
                draftFocused = true
            }
        } else if model.keyboardLayerRecordingTarget == outputTarget || outputKey(binding) != nil {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                HStack(spacing: 8) {
                    settingLabel("Shortcut to send")
                    ShortcutRecorderField(
                        symbols: outputKey(binding)?.symbols ?? "",
                        spelledOut: outputKey(binding)?.spelledOut,
                        isRecording: model.keyboardLayerRecordingTarget == outputTarget,
                        onRecord: { model.beginKeyboardLayerRecording(outputTarget) },
                        onCancelRecording: { model.stopShortcutRecording() },
                        width: 160
                    )
                }
            }
            .padding([.horizontal, .bottom], 10)
        }
    }

    private func settingLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    // MARK: Bottom: summary

    private func footer(_ layer: KeyboardLayer, _ binding: KeyboardLayerBinding) -> some View {
        HStack(spacing: 10) {
            Text("\(layer.trigger.title) + \(binding.key?.symbols ?? "New Key") → \(actionSummary(binding))")
                .lineLimit(1)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if layer.trigger == .rightClick, binding.key != nil {
                Button("Click as Usual") {
                    model.keepKeyboardLayerKeyClickingAsUsual()
                }
                .help("Right button + \(binding.key?.symbols ?? "this key") works as if TilePilot weren't there, as games need")
            }
            Button("Done") {
                model.closeKeyboardLayerEditor()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            .help("Done (⌘↩)")
        }
        .padding(12)
    }

    // MARK: Helpers

    private var draftText: Binding<String> {
        Binding(
            get: { model.keyboardLayerEditorDraft?.text ?? "" },
            set: { model.keyboardLayerEditorDraft?.text = $0 }
        )
    }

    private func outputKey(_ binding: KeyboardLayerBinding) -> KeyboardLayerKey? {
        if case .sendShortcut(let key)? = binding.action { return key }
        return nil
    }

    private func actionSummary(_ binding: KeyboardLayerBinding) -> String {
        if let draft = model.keyboardLayerEditorDraft {
            return draft.action.map { model.keyboardLayerActionTitle($0, featureTitles: [:]) } ?? String(draft.setting.title.dropLast())
        }
        if model.keyboardLayerRecordingTarget == outputTarget { return "Send Shortcut" }
        return model.keyboardLayerActionTitle(binding.action, featureTitles: model.keyboardLayerFeatureTitles)
    }

    private func isCurrent(_ item: KeyboardLayerPickerItem, _ binding: KeyboardLayerBinding) -> Bool {
        if let draft = model.keyboardLayerEditorDraft { return item.choice == .setting(draft.setting) }
        if model.keyboardLayerRecordingTarget == outputTarget { return item.choice == .setting(.shortcut) }
        return item.matches(binding.action)
    }

    private func choose(_ item: KeyboardLayerPickerItem) {
        switch item.choice {
        case .action(let action):
            model.setKeyboardLayerAction(action, layerID: target.layerID, bindingID: target.bindingID)
        case .chooseApp:
            model.chooseKeyboardLayerApp(layerID: target.layerID, bindingID: target.bindingID)
        case .setting(let setting):
            if model.keyboardLayerEditorDraft?.setting == setting {
                draftFocused = true
            } else {
                model.selectKeyboardLayerEditorSetting(setting)
            }
        }
    }

    /// Built each time the window opens: installed apps and Apple Shortcuts load in the background.
    private func load() async {
        items = model.keyboardLayerPickerItems(installedApps: [], appleShortcuts: [])
        category = KeyboardLayerActionCatalog.category(for: binding?.action, in: items)
        async let apps = Task.detached(priority: .userInitiated) {
            KeyboardLayerAppScanner.installedApps(in: KeyboardLayerAppScanner.standardRoots)
        }.value
        async let shortcuts = model.loadAppleShortcutNames()
        installedApps = await apps
        rebuildItems()
        appleShortcuts = await shortcuts
        loadingShortcuts = false
        rebuildItems()
    }

    private func rebuildItems() {
        items = model.keyboardLayerPickerItems(installedApps: installedApps, appleShortcuts: appleShortcuts)
        updateResults(keepingHighlight: true)
    }

    private func reloadAppleShortcuts() {
        loadingShortcuts = true
        Task {
            appleShortcuts = await model.loadAppleShortcutNames()
            loadingShortcuts = false
            rebuildItems()
        }
    }
}
