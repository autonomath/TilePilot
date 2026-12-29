import AppKit
import SwiftUI

/// A small message at the top of the screen, for a key press that would otherwise seem to do nothing:
/// while yabai starts, which can take ten seconds, or while a shortcut waits for its next press.
@MainActor
final class ScreenNotice {
    private var text: String?
    private var hideTask: Task<Void, Never>?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }()

    /// Without "systemImage" it shows that something is going on. Without "seconds" it stays until it's hidden.
    func show(_ text: String, systemImage: String? = nil, seconds: Double? = nil) {
        guard text != self.text else { return }
        self.text = text
        hideTask?.cancel()
        hideTask = seconds.map { seconds in
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled { hide() }
            }
        }
        let content = NSHostingController(rootView: ScreenNoticeView(text: text, systemImage: systemImage))
        let size = content.sizeThatFits(in: CGSize(width: 440, height: 300))
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        panel.contentViewController = content
        panel.setFrame(
            CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 16, width: size.width, height: size.height),
            display: true
        )
        panel.orderFrontRegardless()
    }

    func hide() {
        guard text != nil else { return }
        panel.orderOut(nil)
        text = nil
    }
}

private struct ScreenNoticeView: View {
    let text: String
    let systemImage: String?

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(systemImage.hasPrefix("exclamationmark") ? Color.orange : Color.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
    }
}
