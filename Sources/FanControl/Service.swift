import Darwin

/// What the helper does with a request and with the machine going to sleep, apart from the sockets,
/// timers and notifications that bring them.
public final class Service {
    public enum Power { case canSleep, willSleep, awake, other }

    public let controller: Controller

    public init(_ controller: Controller) { self.controller = controller }

    public func handle(_ line: String, at now: Double) -> String {
        switch Wire.parse(line) {
        case let .set(level, policy, stay): controller.set(level, policy, stay: stay, at: now)
        case let .curve(curve, stay): controller.follow(curve, stay: stay, at: now)
        case .renew: controller.renew(at: now)
        case .auto: controller.release()
        case .status: break
        case nil: return "invalid"
        }
        return Wire.reply(controller)
    }

    /// The messages of IOKit's power notifications: macros Swift does not import.
    public static func power(_ message: UInt32) -> Power {
        switch message {
        case 0xE000_0270: .canSleep
        case 0xE000_0280: .willSleep
        case 0xE000_0290, 0xE000_0300: .awake  // will not sleep after all, has powered on
        default: .other
        }
    }

    /// Up to `seconds`, for when the process or the machine is about to stop.
    public func releaseNow(_ reason: Reason?, seconds: Double, clock: () -> Double, wait: () -> Void) {
        let end = clock() + seconds
        controller.release(reason)
        while !controller.idle && clock() < end {
            wait()
            controller.tick(at: clock())
        }
    }

    /// Root, and whoever is at the console.
    public static func allows(user: uid_t, console: uid_t?) -> Bool { user == 0 || user == console }
}

public final class FileMarker: Marker {
    private let path: String
    public init(_ path: String = "/var/db/miinii-fand.held") { self.path = path }
    // lstat, so a link counts even where it leads nowhere.
    public var isSet: Bool {
        var s = stat()
        return lstat(path, &s) == 0
    }
    public func set() -> Bool {
        let fd = open(path, O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        let synced = fsync(fd) == 0
        return close(fd) == 0 && synced
    }
    public func clear() { unlink(path) }
}
