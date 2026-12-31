import AppKit
import Combine
import CoreGraphics

@MainActor
final class BackdropPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private final class BackdropPanelView: NSView {
        var onClick: (() -> Void)?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(fillColor: NSColor) {
            wantsLayer = true
            layer?.backgroundColor = fillColor.cgColor
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // An adjustable backdrop stays between its windows even if someone clicks an empty spot.
        override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { onClick == nil }

        override func mouseDown(with event: NSEvent) {
            if let onClick { onClick() } else { NSApp.preventWindowOrdering() }
        }
    }

    init(onClick: (() -> Void)? = nil) {
        let frame = NSRect(origin: .zero, size: NSSize(width: 600, height: 400))
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        level = .normal
        collectionBehavior = [
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient,
            .stationary,
        ]
        animationBehavior = .none
        isMovable = false
        isMovableByWindowBackground = false

        let view = BackdropPanelView(frame: frame)
        view.onClick = onClick
        contentView = view
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(frame: CGRect, color: NSColor) {
        backgroundColor = color
        (contentView as? BackdropPanelView)?.update(fillColor: color)
        setFrame(frame, display: true)
    }
}

@MainActor
final class WorkSetBackdropController {
    private let model: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var panelsByScope: [WorkSetScopeKey: BackdropPanel] = [:]

    init(model: AppModel) {
        self.model = model
        bind()
    }

    private func bind() {
        Publishers.CombineLatest(
            model.$workSetBackdropPresentations,
            model.$recentWindowTilerBackdropPresentations
        )
            .sink { [weak self] workSetPresentations, pickerPresentations in
                self?.applyBackdropPresentations(
                    self?.combinedPresentations(
                        workSet: workSetPresentations,
                        picker: pickerPresentations
                    ) ?? [:]
                )
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.fitToScreens()
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.fitToScreens()
            }
            .store(in: &cancellables)
    }

    /// Leaves the order alone. Windows have moved up and down since a backdrop was placed, and it
    /// must not end up on top of the ones it's for.
    private func fitToScreens() {
        let presentations = combinedPresentations(
            workSet: model.workSetBackdropPresentations,
            picker: model.recentWindowTilerBackdropPresentations
        )
        for (scopeKey, panel) in panelsByScope {
            if let presentation = presentations[scopeKey] { fit(panel, to: presentation) }
        }
    }

    private func combinedPresentations(
        workSet: [WorkSetScopeKey: WorkSetBackdropPresentation],
        picker: [WorkSetScopeKey: WorkSetBackdropPresentation]
    ) -> [WorkSetScopeKey: WorkSetBackdropPresentation] {
        workSet.merging(picker) { _, pickerPresentation in pickerPresentation }
    }

    private func applyBackdropPresentations(_ presentations: [WorkSetScopeKey: WorkSetBackdropPresentation]) {
        let activeScopes = Set(presentations.keys)

        for (scopeKey, panel) in panelsByScope where !activeScopes.contains(scopeKey) {
            dispose(panel)
            panelsByScope.removeValue(forKey: scopeKey)
        }

        for (scopeKey, presentation) in presentations {
            let panel = panelsByScope[scopeKey] ?? createPanel(scopeKey: scopeKey)
            panelsByScope[scopeKey] = panel
            update(panel: panel, with: presentation)
        }
        model.backdropWindowNumbers = panelsByScope.mapValues(\.windowNumber)
    }

    private func createPanel(scopeKey: WorkSetScopeKey) -> BackdropPanel {
        BackdropPanel { [weak self] in
            self?.model.dismissActiveBackdrop(for: scopeKey)
        }
    }

    private func update(panel: BackdropPanel, with presentation: WorkSetBackdropPresentation) {
        fit(panel, to: presentation)
        if let anchorWindow = presentation.anchorWindow, isOnScreen(anchorWindow.id) {
            panel.order(.above, relativeTo: anchorWindow.id)
        } else {
            panel.orderFront(nil)
        }
    }

    private func fit(_ panel: BackdropPanel, to presentation: WorkSetBackdropPresentation) {
        let displayRect = convertTopOriginRectToAppKit(
            CGRect(
                x: presentation.display.frameX,
                y: presentation.display.frameY,
                width: presentation.display.frameW,
                height: presentation.display.frameH
            )
        )
        let targetScreen = bestScreen(for: displayRect)
        let targetFrame = (targetScreen?.visibleFrame ?? displayRect).integral
        panel.configure(frame: targetFrame, color: presentation.color.nsColor)
    }

    private func dispose(_ panel: BackdropPanel) {
        panel.contentView = nil
        panel.orderOut(nil)
        panel.close()
    }

    private func bestScreen(for rect: CGRect) -> NSScreen? {
        var best: NSScreen?
        var bestArea: CGFloat = 0
        for screen in NSScreen.screens {
            let intersection = rect.intersection(screen.frame)
            if intersection.isNull || intersection.isEmpty { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                best = screen
            }
        }
        return best
    }

    private func convertTopOriginRectToAppKit(_ rect: CGRect) -> CGRect {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect }

        let referenceMaxY = screens.first(where: { screen in
            abs(screen.frame.minX) < 0.5 && abs(screen.frame.minY) < 0.5
        })?.frame.maxY
            ?? NSScreen.main?.frame.maxY
            ?? screens.map(\.frame.maxY).min()
            ?? rect.maxY

        return CGRect(
            x: rect.origin.x,
            y: referenceMaxY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    private func isOnScreen(_ windowID: Int) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == windowID }
    }
}
