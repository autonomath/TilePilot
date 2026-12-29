import AppKit
import CoreGraphics
import Foundation

/// Displays, desktops, and windows as the window server has them. Reading them takes a few
/// milliseconds and involves no other app, so a window can't go missing because its app is slow.
///
/// These calls are private but long-lived: yabai and other window managers rely on the same ones.
/// Every function returns nil or nothing when macOS no longer offers them.
enum WindowServer {
    struct Display: Sendable, Equatable {
        /// Position in the window server's list, starting at 1.
        let index: Int
        let uuid: String
        /// Top-left origin, like every frame here.
        let frame: CGRect
        let isActive: Bool
    }

    struct Space: Sendable, Equatable {
        let id: UInt64
        /// Position in Mission Control, counted across all displays and including full-screen
        /// desktops. Saved Work Sets and desktop settings use this number.
        let index: Int
        let displayIndex: Int
        let isFullScreen: Bool
        let isVisible: Bool
        let isActive: Bool
        let uuid: String
    }

    struct Desktops: Sendable, Equatable {
        let displays: [Display]
        let spaces: [Space]

        var activeSpace: Space? { spaces.first(where: \.isActive) }
    }

    struct Window: Sendable, Equatable {
        let id: Int
        let pid: Int
        let ownerName: String
        /// Empty without Screen Recording.
        let title: String
        let bounds: CGRect
        let layer: Int
        let alpha: Double
        /// Front-to-back position among everything on screen, or nil when the window isn't.
        let orderIndex: Int?
        /// More than one when the window shows on several desktops.
        let spaceIDs: [UInt64]
        let marks: Marks
    }

    /// What the window server notes about a window, enough to tell a real one from the popups,
    /// helper windows, and closed windows that apps keep around.
    struct Marks: Sendable, Equatable {
        let tags: UInt64
        let attributes: UInt64
        let parentID: UInt32
        let level: Int32

        var isMinimized: Bool { tags & (1 << 60) != 0 }
        var isHiddenWithApp: Bool { tags & (1 << 39) != 0 }

        /// False for a closed window its app has kept.
        var isOpen: Bool {
            attributes & 0x2 != 0 || tags & (1 << 58) != 0 || isMinimized || isHiddenWithApp
        }

        /// A document window, or a dialog that blocks its app, at a normal window level.
        var isStandardOrDialog: Bool {
            parentID == 0 && [0, 3, 8].contains(level) && (tags & 0x1 != 0 || tags & 0x8000_0002 == 0x8000_0002)
        }
    }

    // MARK: - Reading

    static func desktops() -> Desktops? {
        guard let api = API.shared else { return nil }
        let connection = api.mainConnection()
        guard let rows = api.copyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]],
              !rows.isEmpty else {
            return nil
        }
        let order = api.copyManagedDisplays(connection)?.takeRetainedValue() as? [String] ?? []
        let active = api.copyActiveMenuBarDisplay(connection)?.takeRetainedValue() as String?
        return desktops(displaySpaces: rows, displayOrder: order, activeDisplay: active, frame: displayFrame(uuid:))
    }

    /// One pass over every open window of every app: those on screen front to back, then the rest
    /// front to back per desktop.
    static func windows(on desktops: Desktops) -> [Window] {
        guard let api = API.shared else { return [] }
        let connection = api.mainConnection()
        var ids: [UInt32] = []
        var spaceIDs: [UInt32: [UInt64]] = [:]
        var marks: [UInt32: Marks] = [:]
        for space in desktops.spaces {
            for (id, windowMarks) in windowMarks(on: space.id, api: api, connection: connection) where windowMarks.isOpen {
                if marks[id] == nil { ids.append(id) }
                spaceIDs[id, default: []].append(space.id)
                marks[id] = windowMarks
            }
        }

        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var result: [Window] = []
        for (orderIndex, info) in onScreen.enumerated() {
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value, let windowMarks = marks.removeValue(forKey: id),
                  let window = window(id: id, info: info, orderIndex: orderIndex, spaceIDs: spaceIDs[id] ?? [], marks: windowMarks) else {
                continue
            }
            result.append(window)
        }
        for info in descriptions(of: ids.filter { marks[$0] != nil }) {
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value, let windowMarks = marks[id],
                  let window = window(id: id, info: info, orderIndex: nil, spaceIDs: spaceIDs[id] ?? [], marks: windowMarks) else {
                continue
            }
            result.append(window)
        }
        return result
    }

    /// The app receiving keystrokes. NSWorkspace answers too, but only as fresh as the main run loop.
    static func frontmostPID() -> pid_t? {
        guard let api = API.shared, let frontProcess = api.getFrontProcess else { return nil }
        var process = ProcessSerialNumber()
        var owner: Int32 = 0
        var pid: pid_t = 0
        guard frontProcess(&process) == 0,
              api.connectionForProcess(api.mainConnection(), &process, &owner) == 0,
              api.pidForConnection(owner, &pid) == 0, pid > 0 else {
            return nil
        }
        return pid
    }

    static func spaceIDs(ofWindow windowID: Int) -> [UInt64] {
        guard let api = API.shared, let id = UInt32(exactly: windowID) else { return [] }
        let list = api.copySpacesForWindows(api.mainConnection(), 0x7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue()
        return (list as? [NSNumber] ?? []).map(\.uint64Value)
    }

    static func ownerPID(ofWindow windowID: Int) -> Int? {
        guard let id = UInt32(exactly: windowID), id > 0 else { return nil }
        return (descriptions(of: [id]).first?[kCGWindowOwnerPID as String] as? NSNumber)?.intValue
    }

    // MARK: - Acting

    /// Brings one window of an app forward and gives it the keyboard, leaving the app's other
    /// windows where they are. macOS lets an app activate itself, but refuses most requests from
    /// apps in the background, so this goes the way yabai does.
    static func focus(windowID: Int, pid: pid_t) -> Bool {
        guard let api = API.shared, let setFront = api.setFrontProcess, let post = api.postEventRecord,
              let processForPID = api.processForPID, var id = UInt32(exactly: windowID) else {
            return false
        }
        var process = ProcessSerialNumber()
        guard processForPID(pid, &process) == 0 else { return false }
        let userGenerated: UInt32 = 0x200
        guard setFront(&process, id, userGenerated) == 0 else { return false }

        // A press and release on the window, addressed to it directly, makes it the key window.
        var record = [UInt8](repeating: 0, count: 0xf8)
        record[0x04] = 0xf8
        record[0x3a] = 0x10
        withUnsafeBytes(of: &id) { record.replaceSubrange(0x3c..<0x40, with: $0) }
        // Coordinates far off screen, so nothing in the window reacts to the press.
        for offset in [0x14, 0x1c, 0x24, 0x2c] {
            record.replaceSubrange(offset..<(offset + 4), with: [0x80, 0x84, 0x2e, 0xc1])
        }
        for phase: UInt8 in [1, 2] {
            record[0x08] = phase
            _ = post(&process, &record)
        }
        return true
    }

    /// Gives the keyboard to an empty desktop, the way a click on the wallpaper does, though without
    /// macOS moving all windows aside.
    static func focusEmptyDesktop(on display: Display) -> Bool {
        guard let desktop = finderDesktop(on: display) else { return false }
        if frontmostPID() == desktop.pid, let api = API.shared, let setFront = api.setFrontProcess, let processForPID = api.processForPID {
            // Finder keeps the window it has while it is in front. Coming back to it, it takes this one.
            var own = ProcessSerialNumber()
            let withoutWindows: UInt32 = 0x400
            if processForPID(getpid(), &own) == 0 { _ = setFront(&own, 0, withoutWindows) }
        }
        return focus(windowID: desktop.windowID, pid: desktop.pid)
    }

    /// Finder's desktop on a display, behind every window. It is there even when no window is.
    private static func finderDesktop(on display: Display) -> (windowID: Int, pid: pid_t)? {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else { return nil }
        let level = Int(CGWindowLevelForKey(.desktopIconWindow))
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in onScreen where (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == finder && (info[kCGWindowLayer as String] as? NSNumber)?.intValue == level {
            if let id = (info[kCGWindowNumber as String] as? NSNumber)?.intValue,
               let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap(CGRect.init(dictionaryRepresentation:)),
               bounds.contains(CGPoint(x: display.frame.midX, y: display.frame.midY)) {
                return (id, finder)
            }
        }
        return nil
    }

    /// Asks for a window to move to another desktop. It happens a moment later, if at all, so
    /// check `spaceIDs(ofWindow:)`. Works with System Integrity Protection on.
    @MainActor
    static func requestMove(windowID: Int, toSpace spaceID: UInt64) -> Bool {
        guard let api = API.shared, let id = UInt32(exactly: windowID) else { return false }
        let windows = [NSNumber(value: id)] as NSArray
        // Since macOS 26 the window manager takes these requests from any app.
        let initializer = NSSelectorFromString("initWithWindows:spaceID:")
        let perform = NSSelectorFromString("performWithWMBridgeDelegate")
        if let operationClass = NSClassFromString("SLSBridgedMoveWindowsToManagedSpaceOperation") as? NSObject.Type,
           operationClass.instancesRespond(to: perform),
           let method = class_getInstanceMethod(operationClass, initializer),
           let allocated = (operationClass as AnyObject).perform(NSSelectorFromString("alloc")) {
            typealias Initialize = @convention(c) (Unmanaged<AnyObject>, Selector, NSArray, UInt64) -> Unmanaged<NSObject>?
            let initialize = unsafeBitCast(method_getImplementation(method), to: Initialize.self)
            guard let operation = initialize(allocated, initializer, windows, spaceID)?.takeRetainedValue() else { return false }
            operation.perform(perform)
            return true
        }
        guard let moveWindows = api.moveWindows else { return false }
        let connection = api.mainConnection()
        moveWindows(connection, windows, spaceID)
        // Late versions of macOS 13 to 15 ignore that for other apps' windows, but still send a window
        // to the desktop that carries its number. yabai lends the desktop one the same way.
        if spaceIDs(ofWindow: windowID) != [spaceID], let setSpaceNumber = api.setSpaceNumber, let setWindowNumber = api.setWindowNumber {
            var id = id
            let number: Int32 = 0x7469_6c65
            _ = setSpaceNumber(connection, spaceID, number)
            _ = setWindowNumber(connection, &id, 1, number)
            _ = setSpaceNumber(connection, spaceID, 0)
        }
        return true
    }

    // MARK: - Interpreting

    static func desktops(
        displaySpaces: [[String: Any]],
        displayOrder: [String],
        activeDisplay: String?,
        frame: (String) -> CGRect
    ) -> Desktops {
        // With "Displays have separate Spaces" off, one entry called "Main" covers every display.
        let uuids = displayOrder.isEmpty ? displaySpaces.compactMap { $0["Display Identifier"] as? String } : displayOrder
        let displays = uuids.enumerated().map { offset, uuid in
            Display(
                index: offset + 1,
                uuid: uuid.uppercased(),
                frame: frame(uuid),
                isActive: uuids.count == 1 || uuid.caseInsensitiveCompare(activeDisplay ?? "") == .orderedSame
            )
        }
        var spaces: [Space] = []
        for row in displaySpaces {
            let identifier = (row["Display Identifier"] as? String ?? "").uppercased()
            let display = displays.first(where: { $0.uuid == identifier }) ?? displays.first
            let current = (row["Current Space"] as? [String: Any]).flatMap(spaceID)
            for space in row["Spaces"] as? [[String: Any]] ?? [] {
                guard let id = spaceID(space) else { continue }
                spaces.append(Space(
                    id: id,
                    index: spaces.count + 1,
                    displayIndex: display?.index ?? 1,
                    isFullScreen: (space["type"] as? NSNumber)?.intValue == 4,
                    isVisible: id == current,
                    isActive: id == current && display?.isActive == true,
                    uuid: space["uuid"] as? String ?? ""
                ))
            }
        }
        return Desktops(displays: displays, spaces: spaces)
    }

    private static func spaceID(_ row: [String: Any]) -> UInt64? {
        ((row["id64"] ?? row["ManagedSpaceID"]) as? NSNumber)?.uint64Value
    }

    private static func displayFrame(uuid: String) -> CGRect {
        guard let cfUUID = CFUUIDCreateFromString(nil, uuid as CFString) else { return CGDisplayBounds(CGMainDisplayID()) }
        let displayID = CGDisplayGetDisplayIDFromUUID(cfUUID)
        return CGDisplayBounds(displayID == kCGNullDirectDisplay ? CGMainDisplayID() : displayID)
    }

    private static func window(id: UInt32, info: [String: Any], orderIndex: Int?, spaceIDs: [UInt64], marks: Marks) -> Window? {
        guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.intValue, pid > 0,
              let boundsValue = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsValue) else {
            return nil
        }
        return Window(
            id: Int(id),
            pid: pid,
            ownerName: info[kCGWindowOwnerName as String] as? String ?? "",
            title: info[kCGWindowName as String] as? String ?? "",
            bounds: bounds,
            layer: (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
            alpha: (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
            orderIndex: orderIndex,
            spaceIDs: spaceIDs,
            marks: marks
        )
    }

    private static func windowMarks(on spaceID: UInt64, api: API, connection: Int32) -> [(UInt32, Marks)] {
        var requiredTags: UInt64 = 0
        var excludedTags: UInt64 = 0
        // 0x7 also returns minimized windows and windows of hidden apps.
        guard let list = api.copyWindows(connection, 0, [NSNumber(value: spaceID)] as CFArray, 0x7, &requiredTags, &excludedTags)?.takeRetainedValue() else {
            return []
        }
        let count = CFArrayGetCount(list)
        guard count > 0,
              let query = api.queryWindows(connection, list, Int32(count))?.takeRetainedValue(),
              let iterator = api.copyQueryWindows(query)?.takeRetainedValue() else {
            return []
        }
        var result: [(UInt32, Marks)] = []
        while api.advance(iterator) {
            result.append((api.windowID(iterator), Marks(
                tags: api.tags(iterator),
                attributes: api.attributes(iterator),
                parentID: api.parentID(iterator),
                level: api.level(iterator)
            )))
        }
        return result
    }

    private static func descriptions(of ids: [UInt32]) -> [[String: Any]] {
        guard !ids.isEmpty else { return [] }
        // This call wants the bare numbers in place of the array's object pointers.
        var values = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &values, values.count, nil) else { return [] }
        return CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []
    }

    // MARK: - Private calls

    private struct API: @unchecked Sendable {
        typealias CopyArray = @convention(c) (Int32) -> Unmanaged<CFArray>?
        typealias Tags = UnsafeMutablePointer<UInt64>
        typealias Process = UnsafeMutablePointer<ProcessSerialNumber>

        let mainConnection: @convention(c) () -> Int32
        let copyManagedDisplaySpaces: CopyArray
        let copyManagedDisplays: CopyArray
        let copyActiveMenuBarDisplay: @convention(c) (Int32) -> Unmanaged<CFString>?
        let copyWindows: @convention(c) (Int32, Int32, CFArray, Int32, Tags, Tags) -> Unmanaged<CFArray>?
        let queryWindows: @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
        let copyQueryWindows: @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
        let advance: @convention(c) (CFTypeRef) -> Bool
        let windowID: @convention(c) (CFTypeRef) -> UInt32
        let parentID: @convention(c) (CFTypeRef) -> UInt32
        let tags: @convention(c) (CFTypeRef) -> UInt64
        let attributes: @convention(c) (CFTypeRef) -> UInt64
        let level: @convention(c) (CFTypeRef) -> Int32
        let connectionForProcess: @convention(c) (Int32, Process, UnsafeMutablePointer<Int32>) -> Int32
        let pidForConnection: @convention(c) (Int32, UnsafeMutablePointer<pid_t>) -> Int32
        let copySpacesForWindows: @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
        // Reading the list works without these.
        let getFrontProcess: (@convention(c) (Process) -> Int32)?
        let setFrontProcess: (@convention(c) (Process, UInt32, UInt32) -> Int32)?
        let postEventRecord: (@convention(c) (Process, UnsafeMutablePointer<UInt8>) -> Int32)?
        let processForPID: (@convention(c) (pid_t, Process) -> Int32)?
        let moveWindows: (@convention(c) (Int32, CFArray, UInt64) -> Void)?
        let setSpaceNumber: (@convention(c) (Int32, UInt64, Int32) -> Int32)?
        let setWindowNumber: (@convention(c) (Int32, UnsafeMutablePointer<UInt32>, Int32, Int32) -> Int32)?

        static let shared = API()

        private init?() {
            guard let framework = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL) else {
                return nil
            }
            func symbol<Function>(_ name: String, as type: Function.Type = Function.self) -> Function? {
                dlsym(framework, name).map { unsafeBitCast($0, to: type) }
            }
            guard let mainConnection: @convention(c) () -> Int32 = symbol("SLSMainConnectionID"),
                  let copyManagedDisplaySpaces: CopyArray = symbol("SLSCopyManagedDisplaySpaces"),
                  let copyManagedDisplays: CopyArray = symbol("SLSCopyManagedDisplays"),
                  let copyActiveMenuBarDisplay = symbol("SLSCopyActiveMenuBarDisplayIdentifier", as: (@convention(c) (Int32) -> Unmanaged<CFString>?).self),
                  let copyWindows = symbol("SLSCopyWindowsWithOptionsAndTags", as: (@convention(c) (Int32, Int32, CFArray, Int32, Tags, Tags) -> Unmanaged<CFArray>?).self),
                  let queryWindows = symbol("SLSWindowQueryWindows", as: (@convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self),
                  let copyQueryWindows = symbol("SLSWindowQueryResultCopyWindows", as: (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self),
                  let advance = symbol("SLSWindowIteratorAdvance", as: (@convention(c) (CFTypeRef) -> Bool).self),
                  let windowID = symbol("SLSWindowIteratorGetWindowID", as: (@convention(c) (CFTypeRef) -> UInt32).self),
                  let parentID = symbol("SLSWindowIteratorGetParentID", as: (@convention(c) (CFTypeRef) -> UInt32).self),
                  let tags = symbol("SLSWindowIteratorGetTags", as: (@convention(c) (CFTypeRef) -> UInt64).self),
                  let attributes = symbol("SLSWindowIteratorGetAttributes", as: (@convention(c) (CFTypeRef) -> UInt64).self),
                  let level = symbol("SLSWindowIteratorGetLevel", as: (@convention(c) (CFTypeRef) -> Int32).self),
                  let connectionForProcess = symbol("SLSGetConnectionIDForPSN", as: (@convention(c) (Int32, Process, UnsafeMutablePointer<Int32>) -> Int32).self),
                  let pidForConnection = symbol("SLSConnectionGetPID", as: (@convention(c) (Int32, UnsafeMutablePointer<pid_t>) -> Int32).self),
                  let copySpacesForWindows = symbol("SLSCopySpacesForWindows", as: (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self) else {
                return nil
            }
            self.mainConnection = mainConnection
            self.copyManagedDisplaySpaces = copyManagedDisplaySpaces
            self.copyManagedDisplays = copyManagedDisplays
            self.copyActiveMenuBarDisplay = copyActiveMenuBarDisplay
            self.copyWindows = copyWindows
            self.queryWindows = queryWindows
            self.copyQueryWindows = copyQueryWindows
            self.advance = advance
            self.windowID = windowID
            self.parentID = parentID
            self.tags = tags
            self.attributes = attributes
            self.level = level
            self.connectionForProcess = connectionForProcess
            self.pidForConnection = pidForConnection
            self.copySpacesForWindows = copySpacesForWindows
            getFrontProcess = symbol("_SLPSGetFrontProcess")
            setFrontProcess = symbol("_SLPSSetFrontProcessWithOptions")
            postEventRecord = symbol("SLPSPostEventRecordTo")
            moveWindows = symbol("SLSMoveWindowsToManagedSpace")
            setSpaceNumber = symbol("SLSSpaceSetCompatID")
            setWindowNumber = symbol("SLSSetWindowListWorkspace")
            processForPID = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY | RTLD_LOCAL)
                .flatMap { dlsym($0, "GetProcessForPID") }
                .map { unsafeBitCast($0, to: (@convention(c) (pid_t, Process) -> Int32).self) }
        }
    }
}
