import AppKit
import Combine

/// One solid background per display, independent of the smaller window placement rectangle.
/// AppKit owns the display frames so this also works while yabai is unavailable.
@MainActor
final class WorkAreaBackgroundController {
    private final class BackgroundPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
            frameRect
        }
    }

    private var panels: [CGDirectDisplayID: BackgroundPanel] = [:]
    private var subscriptions: Set<AnyCancellable> = []

    init(model: AppModel) {
        let screenChanges = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification))
            .receive(on: RunLoop.main)
            .map { _ in () }
            .prepend(())

        model.$workAreas.removeDuplicates()
            .combineLatest(screenChanges)
            .sink { [weak self] areas, _ in self?.update(areas) }
            .store(in: &subscriptions)
    }

    private func update(_ areas: [WorkAreaConfiguration]) {
        var active: Set<CGDirectDisplayID> = []
        if areas.contains(where: { $0.activeBackgroundColor != nil }) {
            let screens = NSScreen.screens.map { ($0, AppModel.workAreaScreenUUID($0)) }
            let connected = Set(screens.compactMap { $0.1 })
            for (screen, uuid) in screens {
                guard let id = screen.displayID,
                      let index = WorkAreaConfiguration.matchIndex(
                        displayUUID: uuid, displayName: screen.localizedName,
                        width: screen.frame.width, height: screen.frame.height,
                        connectedUUIDs: connected, in: areas
                      ),
                      let color = areas[index].activeBackgroundColor else { continue }
                active.insert(id)
                let panel = panels[id] ?? makePanel(frame: screen.frame)
                panels[id] = panel
                if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
                panel.backgroundColor = color.nsColor.withAlphaComponent(1)
                if !panel.isVisible { panel.orderFront(nil) }
            }
        }
        for id in panels.keys where !active.contains(id) {
            panels.removeValue(forKey: id)?.close()
        }
    }

    private func makePanel(frame: CGRect) -> BackgroundPanel {
        let panel = BackgroundPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        // Desktop widgets sit two levels above Finder icons. Stay below even lowered app windows.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = true
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isExcludedFromWindowsMenu = true
        panel.isMovable = false
        panel.animationBehavior = .none
        // Don't let a click on the solid background open a hidden file or widget.
        panel.ignoresMouseEvents = false
        return panel
    }
}
