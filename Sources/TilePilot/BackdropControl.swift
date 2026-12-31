import AppKit
import SwiftUI

/// The backdrop's buttons, in a corner of its display that no window in front reaches. They float above
/// every window, so they are never out of reach.
@MainActor
final class BackdropControl {
    /// Each shortcut in parentheses, or empty.
    struct Keys: Equatable {
        var forward = ""
        var back = ""
        var hide = ""
    }

    @MainActor
    final class State: ObservableObject {
        @Published var place = BackdropPlace()
        @Published var keys = Keys()
        /// Bright and full-size, under the pointer and for a moment after a change.
        @Published var isAwake = false
        @Published var isDot = false
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// TilePilot is in the background, where buttons and tracking areas need to be told to work.
    private final class ButtonsView: NSHostingView<BackdropControlView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private final class HoverView: NSView {
        var onHover: ((Bool) -> Void)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
    }

    var onMove: ((BackdropStep) -> Void)?
    var onHide: (() -> Void)?
    var isHidden = false {
        didSet { if isHidden != oldValue { layOut() } }
    }

    private let state = State()
    private var screen: NSScreen?
    private var windows: [CGRect] = []
    private var corner: BackdropCorner?
    private var isHovering = false
    private var sleepTask: Task<Void, Never>?

    private lazy var panel: NSPanel = {
        let bounds = NSRect(origin: .zero, size: BackdropControlView.size)
        let panel = Panel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let hover = HoverView(frame: bounds)
        hover.onHover = { [weak self] in self?.hover($0) }
        let buttons = ButtonsView(rootView: BackdropControlView(
            state: state, move: { [weak self] in self?.onMove?($0) }, hide: { [weak self] in self?.onHide?() }
        ))
        buttons.frame = bounds
        buttons.autoresizingMask = [.width, .height]
        hover.addSubview(buttons)
        panel.contentView = hover
        return panel
    }()

    static func title(for place: BackdropPlace) -> String {
        place.inFront == 1 ? "1 window" : "\(place.inFront) windows"
    }

    /// `windows` are the frames of those in front, with a top-left origin. `keys` comes with a change someone
    /// just made, which wakes the buttons up.
    func show(_ place: BackdropPlace, on screen: NSScreen, windows: [CGRect], keys: Keys? = nil) {
        self.screen = screen
        self.windows = windows
        if state.place != place { state.place = place }
        if let keys {
            if state.keys != keys { state.keys = keys }
            wake()
        }
        layOut()
    }

    func close() {
        sleepTask?.cancel()
        screen = nil
        panel.close()
    }

    private func hover(_ isInside: Bool) {
        isHovering = isInside
        if isInside {
            state.isAwake = true
        } else if sleepTask == nil {
            state.isAwake = false
        }
        layOut()
    }

    private func wake() {
        state.isAwake = true
        sleepTask?.cancel()
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            sleepTask = nil
            state.isAwake = isHovering
            layOut()
        }
    }

    private func layOut() {
        guard let screen, !isHidden else { return panel.orderOut(nil) }
        let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let area = WorkAreaGeometry.topLeftRect(fromAppKit: screen.visibleFrame, primaryScreenMaxY: top)
        // A second click on + must land on the same button, even if the first uncovered a window here.
        if !isHovering {
            corner = BackdropCorner.free(for: BackdropControlView.size, in: area, margin: 12, windows: windows, current: corner)
        }
        // With a window in every corner, only a dot covers one of them until someone needs the buttons.
        let isDot = corner == nil && !state.isAwake
        if state.isDot != isDot { state.isDot = isDot }
        let frame = (corner ?? .bottomRight).frame(
            for: isDot ? BackdropControlView.dotSize : BackdropControlView.size, in: area, margin: corner == nil ? 4 : 12
        )
        let target = WorkAreaGeometry.appKitRect(fromTopLeft: frame, primaryScreenMaxY: top)
        if panel.frame != target { panel.setFrame(target, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

struct BackdropControlView: View {
    static let size = CGSize(width: 192, height: 34)
    static let dotSize = CGSize(width: 20, height: 20)

    @ObservedObject var state: BackdropControl.State
    let move: (BackdropStep) -> Void
    let hide: () -> Void

    var body: some View {
        let size = state.isDot ? Self.dotSize : Self.size
        Group {
            if state.isDot {
                Image(systemName: TilePilotTool.backdrop.systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityLabel("Backdrop buttons")
            } else {
                HStack(spacing: 0) {
                    button("minus", "One window fewer\(state.keys.forward)", isEnabled: state.place.canGoForward) { move(.forward) }
                    Text(BackdropControl.title(for: state.place))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .help("In front of the backdrop. \(state.place.total - state.place.inFront) more behind it.")
                    button("plus", "One more window\(state.keys.back)", isEnabled: state.place.canGoBack) { move(.back) }
                    Rectangle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 3)
                    button("xmark", "Hide the backdrop\(state.keys.hide)", action: hide)
                }
                .padding(.horizontal, 4)
            }
        }
        .foregroundStyle(.white)
        .frame(width: size.width, height: size.height)
        .background(.black.opacity(0.75), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
        .opacity(state.isAwake ? 1 : 0.7)
    }

    private func button(_ systemImage: String, _ help: String, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.3)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(help)
    }
}
