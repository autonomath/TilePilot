import AppKit

/// Watches WindowServer ordering changes, including raises that leave AX focus unchanged.
@MainActor
final class WindowOrderObserver {
    static let shared = WindowOrderObserver()

    var onWindowReordered: ((Int) -> Void)?

    private typealias Callback = @convention(c) (UInt32, UnsafeRawPointer?, Int, UnsafeMutableRawPointer?) -> Void
    private typealias Register = @convention(c) (Callback, UInt32, UnsafeMutableRawPointer?) -> Int32
    private typealias GetConnection = @convention(c) () -> Int32
    private typealias Request = @convention(c) (Int32, UnsafePointer<UInt32>?, Int32) -> Int32

    // https://github.com/FelixKratz/JankyBorders/blob/main/src/events.h
    private static let windowReorderedEvent: UInt32 = 808
    private var watchedWindowIDs: Set<Int> = []
    private lazy var requestNotifications = Self.makeNotificationRequest()

    private init() {}

    func watch(windowIDs: Set<Int>) {
        guard windowIDs != watchedWindowIDs, let requestNotifications else { return }
        if requestNotifications(windowIDs.compactMap(UInt32.init(exactly:))) == 0 {
            watchedWindowIDs = windowIDs
        }
    }

    private static let callback: Callback = { _, data, length, _ in
        guard let data, length >= MemoryLayout<UInt32>.size else { return }
        let id = Int(data.loadUnaligned(as: UInt32.self))
        if Thread.isMainThread {
            MainActor.assumeIsolated { shared.deliver(id) }
        } else {
            DispatchQueue.main.async { shared.deliver(id) }
        }
    }

    private func deliver(_ id: Int) {
        guard watchedWindowIDs.contains(id) else { return }
        onWindowReordered?(id)
    }

    private static func makeNotificationRequest() -> (([UInt32]) -> Int32)? {
        // SkyLight is optional. The usual AX notifications and live-state poll still repair stacking.
        guard let framework = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL) else {
            return nil
        }
        guard let registerSymbol = dlsym(framework, "SLSRegisterNotifyProc"),
              let connectionSymbol = dlsym(framework, "SLSMainConnectionID"),
              let requestSymbol = dlsym(framework, "SLSRequestNotificationsForWindows") else {
            dlclose(framework)
            return nil
        }
        let register = unsafeBitCast(registerSymbol, to: Register.self)
        let getConnection = unsafeBitCast(connectionSymbol, to: GetConnection.self)
        let request = unsafeBitCast(requestSymbol, to: Request.self)
        let connection = getConnection()
        guard register(callback, windowReorderedEvent, nil) == 0 else {
            dlclose(framework)
            return nil
        }
        return { ids in
            request(connection, ids, Int32(ids.count))
        }
    }
}
