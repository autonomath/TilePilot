import AppKit
import Combine
import SwiftUI

private final class ShortcutChangePanel: NSPanel {
    var onClose: (() -> Void)?

    /// Esc closes the window even when the key capture isn't running.
    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    // Keys the capture leaves alone would otherwise beep here.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onClose?() }
    }
}

/// The Change a Shortcut window: press a shortcut to change it, without running it. It is a
/// non-activating panel because it opens from a shortcut, which can't activate TilePilot.
@MainActor
final class ShortcutChangeWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel
    private var cancellable: AnyCancellable?
    private var isClosingFromModel = false

    init(model: AppModel) {
        self.model = model
        let panel = ShortcutChangePanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 170),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Change a Shortcut"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.contentViewController = NSHostingController(rootView: ShortcutChangeView(model: model))
        panel.setContentSize(NSSize(width: 440, height: 170))
        super.init(window: panel)
        panel.delegate = self
        panel.onClose = { [weak model] in model?.dismissShortcutChange() }

        cancellable = model.$shortcutChangeState
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isOpen in self?.sync(isOpen: isOpen) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosingFromModel else { return }
        model.dismissShortcutChange()
    }

    private func sync(isOpen: Bool) {
        guard let window else { return }
        guard isOpen else {
            if window.isVisible {
                isClosingFromModel = true
                window.close()
                isClosingFromModel = false
            }
            return
        }
        if !window.isVisible { centerOnPointerScreen(window) }
        window.orderFrontRegardless()
        window.makeKey()
        model.beginShortcutChangeCapture(in: window)
    }

    /// By the pointer, like the key window, so it opens where you are looking on a large display.
    private func centerOnPointerScreen(_ window: NSWindow) {
        let pointer = NSEvent.mouseLocation
        guard let visible = (NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main)?.visibleFrame else {
            window.center()
            return
        }
        let size = window.frame.size
        let x = min(max(pointer.x - size.width / 2, visible.minX), visible.maxX - size.width)
        let y = min(max(pointer.y - size.height / 2, visible.minY), visible.maxY - size.height)
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

struct ShortcutChangeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let state = model.shortcutChangeState {
                content(state)
            }
            Spacer(minLength: 0)
            if model.shortcutChangeState?.isWaitingForKeys == true {
                HStack {
                    Text("Esc cancels")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("Cancel") { model.dismissShortcutChange() }
                        .controlSize(.small)
                }
            }
        }
        .padding(16)
        .frame(width: 440, height: 170, alignment: .topLeading)
    }

    @ViewBuilder
    private func content(_ state: ShortcutChangeState) -> some View {
        switch state.phase {
        case .choosing:
            VStack(alignment: .leading, spacing: 6) {
                Label("Press the shortcut you want to change", systemImage: "keyboard")
                    .font(.system(size: 14, weight: .semibold))
                Text(model.keyboardLayersWanted
                    ? "It won't run. For a layer key, hold its trigger and press the key."
                    : "It won't run.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            note(state)
        case .recording, .saving, .saved:
            Text(state.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(2)
            HStack(spacing: 10) {
                keycap(state.entry.map { model.displayShortcutComboSymbols(from: $0.combo) } ?? "", isNew: false)
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let newCombo = state.newCombo {
                    keycap(model.displayShortcutComboSymbols(from: newCombo), isNew: true)
                    if state.phase == .saved {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.green)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    Text("Press its new shortcut…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        )
                }
            }
            note(state)
        }
    }

    @ViewBuilder
    private func note(_ state: ShortcutChangeState) -> some View {
        if let note = state.note {
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func keycap(_ symbols: String, isNew: Bool) -> some View {
        Text(symbols)
            .font(.system(size: 13, weight: .semibold))
            .tracking(1.5)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isNew ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08))
            )
    }
}
