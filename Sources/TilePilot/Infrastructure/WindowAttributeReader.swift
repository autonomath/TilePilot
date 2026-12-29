import ApplicationServices
import Foundation

/// Asks apps about their own windows: titles, roles, and whether they can move or resize.
///
/// An app answers on its main thread, so a busy one can take seconds. Every app is asked separately
/// and briefly, and its last answers stand in when it doesn't reply. A slow app can't hold up the
/// window list for long, and its windows can't drop out of it.
final class WindowAttributeReader: @unchecked Sendable {
    struct Attributes: Sendable, Equatable {
        var title = ""
        var role = ""
        var subrole = ""
        var canMove = false
        var canResize = false
        var isMinimized = false
        var isFullScreen = false
        /// Where the app says the window is, or nil when it didn't answer this time.
        var frame: CGRect?
    }

    struct Request: Sendable {
        let pid: pid_t
        let windowIDs: Set<Int>
        /// Windows worth searching for when the app doesn't list them.
        let expectedWindowIDs: Set<Int>
    }

    struct Answers: Sendable {
        var attributes: [Int: Attributes] = [:]
        var focusedWindowIDs: [pid_t: Int] = [:]
    }

    private struct KnownWindow {
        let element: AXUIElement
        var attributes: Attributes
        var limitsReadAt: ContinuousClock.Instant
    }

    private struct App {
        var windows: [Int: KnownWindow] = [:]
        var focusedWindowID: Int?
        var search = Search()
        var failures = 0
        var retryAt: ContinuousClock.Instant?
    }

    /// A look for windows on desktops out of view. It takes a little of each pass until done.
    private struct Search {
        var windowIDs: Set<Int> = []
        var nextNumber: UInt64 = 0
    }

    private static let timeout: Float = 0.2
    /// How long one app may take in total, for all its windows.
    private static let appBudget: Duration = .milliseconds(300)
    private static let limitsLifetime: Duration = .seconds(8)
    private static let windowAttributes = [
        kAXTitleAttribute, kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute,
        "AXFullScreen", kAXPositionAttribute, kAXSizeAttribute,
    ]

    static let shared = WindowAttributeReader()

    private let lock = NSLock()
    private var apps: [pid_t: App] = [:]

    /// A window to act on: the one already known, which also reaches windows on other desktops,
    /// or else a fresh look at its app.
    func element(windowID: Int, pid: pid_t) -> AXUIElement? {
        lock.withLock { apps[pid]?.windows[windowID]?.element } ?? AccessibilityWindowFrames.window(id: windowID, pid: pid)
    }

    func read(_ requests: [Request]) async -> Answers {
        guard AXIsProcessTrusted() else { return Answers() }
        let now = ContinuousClock.now
        let due = lock.withLock {
            let pids = Set(requests.map(\.pid))
            apps = apps.filter { pids.contains($0.key) }
            return requests.filter { (apps[$0.pid]?.retryAt).map { $0 <= now } ?? true }
        }
        if !due.isEmpty {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    DispatchQueue.concurrentPerform(iterations: due.count) { self.ask(due[$0]) }
                    done.resume()
                }
            }
        }
        return lock.withLock {
            var answers = Answers()
            let asked = Set(due.map(\.pid))
            for request in requests {
                guard let app = apps[request.pid] else { continue }
                answers.focusedWindowIDs[request.pid] = app.focusedWindowID
                for (id, window) in app.windows where request.windowIDs.contains(id) {
                    var attributes = window.attributes
                    if !asked.contains(request.pid) { attributes.frame = nil }
                    answers.attributes[id] = attributes
                }
            }
            return answers
        }
    }

    private func ask(_ request: Request) {
        let started = ContinuousClock.now
        var app = lock.withLock { apps[request.pid] } ?? App()
        app.windows = app.windows.filter { request.windowIDs.contains($0.key) }
        for id in app.windows.keys { app.windows[id]?.attributes.frame = nil }
        defer { lock.withLock { apps[request.pid] = app } }

        let element = AXUIElementCreateApplication(request.pid)
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        guard let values = Self.values(of: [kAXWindowsAttribute, kAXFocusedWindowAttribute], from: element) else {
            app.failures += 1
            app.retryAt = .now + .seconds(min(5, app.failures))
            return
        }
        app.failures = 0
        app.retryAt = nil

        var elements = app.windows.mapValues(\.element)
        func id(of window: AXUIElement) -> Int? {
            elements.first(where: { CFEqual($0.value, window) })?.key ?? AccessibilityWindowFrames.windowID(of: window)
        }
        for window in values[0] as? [AXUIElement] ?? [] {
            AXUIElementSetMessagingTimeout(window, Self.timeout)
            if let id = id(of: window), request.windowIDs.contains(id) { elements[id] = window }
        }
        app.focusedWindowID = nil
        if CFGetTypeID(values[1]) == AXUIElementGetTypeID() {
            var focused = values[1] as! AXUIElement
            AXUIElementSetMessagingTimeout(focused, Self.timeout)
            // A sheet, such as a save dialog, has the keyboard on behalf of the window it hangs from.
            if let id = id(of: focused), !request.expectedWindowIDs.contains(id), let parent = Self.parentWindow(of: focused) {
                focused = parent
            }
            if let id = id(of: focused), id > 0 {
                app.focusedWindowID = id
                if request.windowIDs.contains(id) { elements[id] = focused }
            }
        }

        let missing = request.expectedWindowIDs.subtracting(elements.keys)
        if !missing.isSubset(of: app.search.windowIDs) { app.search.nextNumber = 0 }
        app.search.windowIDs = missing
        if !missing.isEmpty {
            elements.merge(Self.continueSearch(&app.search, pid: request.pid)) { known, _ in known }
        }

        for (id, window) in elements {
            guard ContinuousClock.now - started < Self.appBudget else { break }
            guard let values = Self.values(of: Self.windowAttributes, from: window) else { continue }
            var attributes = Attributes(
                title: values[0] as? String ?? "",
                role: values[1] as? String ?? "",
                subrole: values[2] as? String ?? "",
                isMinimized: values[3] as? Bool ?? false,
                isFullScreen: values[4] as? Bool ?? false,
                frame: Self.frame(position: values[5], size: values[6])
            )
            let known = app.windows[id]
            var limitsReadAt = ContinuousClock.now
            if let known, known.attributes.isFullScreen == attributes.isFullScreen, limitsReadAt - known.limitsReadAt < Self.limitsLifetime {
                attributes.canMove = known.attributes.canMove
                attributes.canResize = known.attributes.canResize
                limitsReadAt = known.limitsReadAt
            } else {
                attributes.canMove = Self.canSet(kAXPositionAttribute, on: window)
                attributes.canResize = Self.canSet(kAXSizeAttribute, on: window)
            }
            app.windows[id] = KnownWindow(element: window, attributes: attributes, limitsReadAt: limitsReadAt)
        }
    }

    // MARK: - Accessibility

    /// One message to the app for all attributes. Those it doesn't have come back as error values.
    private static func values(of attributes: [String], from element: AXUIElement) -> [CFTypeRef]? {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(), &result) == .success,
              let values = result as [CFTypeRef]?, values.count == attributes.count else {
            return nil
        }
        return values
    }

    static func parentWindow(of element: AXUIElement) -> AXUIElement? {
        guard let parent = values(of: [kAXParentAttribute], from: element)?[0], CFGetTypeID(parent) == AXUIElementGetTypeID() else {
            return nil
        }
        let window = parent as! AXUIElement
        AXUIElementSetMessagingTimeout(window, timeout)
        return values(of: [kAXRoleAttribute], from: window)?[0] as? String == kAXWindowRole ? window : nil
    }

    private static func canSet(_ attribute: String, on element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func frame(position: CFTypeRef, size: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size),
              frame.width > 0, frame.height > 0 else {
            return nil
        }
        return frame
    }

    private typealias CreateWithToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let createWithToken: CreateWithToken? = {
        guard let framework = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY | RTLD_LOCAL),
              let address = dlsym(framework, "_AXUIElementCreateWithRemoteToken") else {
            return nil
        }
        return unsafeBitCast(address, to: CreateWithToken.self)
    }()

    /// Apps list only the windows on visible desktops. The others can still be reached by number,
    /// which apps hand out counting up from zero. yabai finds them the same way.
    private static func continueSearch(_ search: inout Search, pid: pid_t) -> [Int: AXUIElement] {
        guard let createWithToken else { return [:] }
        let deadline = ContinuousClock.now + .milliseconds(80)
        var token = Data(count: 20)
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f_636f)) { Data($0) })
        var found: [Int: AXUIElement] = [:]
        while search.nextNumber < 0x7fff, found.count < search.windowIDs.count, ContinuousClock.now < deadline {
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: search.nextNumber) { Data($0) })
            search.nextNumber += 1
            guard let element = createWithToken(token as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(element, timeout)
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
                  role as? String == kAXWindowRole,
                  let id = AccessibilityWindowFrames.windowID(of: element), search.windowIDs.contains(id) else {
                continue
            }
            found[id] = element
        }
        return found
    }
}
