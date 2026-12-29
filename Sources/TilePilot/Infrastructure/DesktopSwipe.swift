import AppKit
import CoreGraphics

/// Switches desktops with the gesture a trackpad sends for a full swipe, for desktops that no
/// shortcut or window leads to.
@MainActor
enum DesktopSwipe {
    /// Posts one swipe per desktop between the one showing and the target, on the target's display.
    /// False when there is nothing to swipe or macOS can't build the gesture.
    static func post(toDesktop index: Int) -> Bool {
        guard let desktops = WindowServer.desktops(),
              let target = desktops.spaces.first(where: { $0.index == index }),
              let current = desktops.spaces.first(where: { $0.displayIndex == target.displayIndex && $0.isVisible }),
              let display = desktops.displays.first(where: { $0.index == target.displayIndex }),
              current.index != target.index else {
            return false
        }
        let direction: Double = target.index > current.index ? 1 : -1
        // A swipe this fast lands on the next desktop without playing the animation.
        func events(_ phase: Int64) -> [CGEvent]? {
            DockSwipeEventBuilder.makeEvents(
                originOffset: direction, phase: phase, exitSpeed: direction * 9999, type: 1, invertedFromDevice: false
            )
        }
        guard let began = events(1), let ended = events(4) else { return false }

        // The gesture goes to the display under the pointer.
        let pointer = CGEvent(source: nil)?.location
        let mustVisitDisplay = pointer.map { !display.frame.contains($0) } ?? false
        if mustVisitDisplay { CGWarpMouseCursorPosition(CGPoint(x: display.frame.midX, y: display.frame.midY)) }
        for _ in 0..<abs(target.index - current.index) {
            for event in began + ended { event.post(tap: .cgSessionEventTap) }
        }
        if mustVisitDisplay, let pointer { CGWarpMouseCursorPosition(pointer) }
        return true
    }
}
