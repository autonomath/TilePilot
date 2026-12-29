import ApplicationServices
import Foundation

/// Position writes only. In particular, restoring a session must not undo a manual resize.
enum SoloWindowPosition {
    enum Placement: Equatable {
        case center(CGRect)
        case inPlace
    }

    static func focusedWindowID(pid: pid_t) -> Int? {
        guard let focused = focusedElement(pid: pid), let id = AccessibilityWindowFrames.windowID(of: focused),
              id > 0 else { return nil }
        return id
    }

    static func focusedElement(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID(), !CFEqual(value, app) else { return nil }
        return (value as! AXUIElement)
    }

    static func placement(for target: WindowState) -> Placement? {
        let element = element(for: target)
        if let element, isFullScreen(element) { return nil }
        let frame = element.flatMap(AccessibilityWindowFrames.frame(of:))
        guard let visible = AppModel.windowServerBounds(windowID: target.id) else { return nil }
        return placement(for: target, accessibilityFrame: frame, visible: visible)
    }

    static func placement(for target: WindowState, accessibilityFrame: CGRect?, visible: CGRect) -> Placement? {
        guard SoloWindowPlanner.eligible(target) else { return nil }
        // A visible window can anchor a backdrop. Only AX can supply a position to restore.
        guard let frame = accessibilityFrame else { return target.hasAXReference ? nil : .inPlace }
        guard !WorkAreaGeometry.windowServerLooksTransformed([(visible, frame)]) else { return nil }
        return .center(frame)
    }

    static func move(_ target: WindowState, to point: CGPoint, on display: CGRect, expected: CGRect? = nil) -> Bool {
        guard let element = element(for: target), !isFullScreen(element), let before = AccessibilityWindowFrames.frame(of: element),
              display.contains(CGPoint(x: before.midX, y: before.midY)) else { return false }
        if let expected {
            guard SoloWindowPlanner.sameTile(before, expected),
                  let visible = AppModel.windowServerBounds(windowID: target.id),
                  !WorkAreaGeometry.windowServerLooksTransformed([(visible, before)]) else { return false }
        }
        var origin = point
        guard let value = AXValueCreate(.cgPoint, &origin),
              AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success,
              let after = AccessibilityWindowFrames.frame(of: element) else { return false }
        return abs(after.minX - point.x) <= 2 && abs(after.minY - point.y) <= 2
            && SoloWindowPlanner.sameSize(before.size, after.size)
    }

    private static func element(for target: WindowState) -> AXUIElement? {
        let pid = pid_t(target.pid)
        if let window = AccessibilityWindowFrames.window(id: target.id, pid: pid) { return window }
        guard let window = focusedElement(pid: pid), AccessibilityWindowFrames.windowID(of: window) == target.id else { return nil }
        return window
    }

    private static func isFullScreen(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value) == .success
            && value as? Bool == true
    }
}
