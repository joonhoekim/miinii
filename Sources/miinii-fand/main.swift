// Runs as root and does only what Controller allows: everything on the main queue, so nothing
// overlaps a release.
import CoreFoundation
import Darwin
import Dispatch
import FanControl
import IOKit
import IOKit.pwr_mgt
import SMCKit

func log(_ text: String) { fputs("miinii-fand: \(text)\n", stderr) }

func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

final class FileMarker: Marker {
    private let path = "/var/db/miinii-fand.held"
    var isSet: Bool { access(path, F_OK) == 0 }
    func set() -> Bool {
        let fd = open(path, O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        fsync(fd)
        return close(fd) == 0
    }
    func clear() { unlink(path) }
}

guard geteuid() == 0 else { log("needs root"); exit(1) }
guard let smc = SMC() else { log("no SMC"); exit(1) }
let hardware = SMCFans(smc)
guard hardware.fans > 0 else { log("no fans"); exit(0) }

// One helper at a time: the second would release what the first holds.
let lock = open("/var/run/miinii-fand.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { log("already running"); exit(1) }

let controller = Controller(hardware, FileMarker())
var ticking = false
let timer = DispatchSource.makeTimerSource(queue: .main)
var logged = Wire.reply(controller)
log("started, \(logged)")

/// The timer runs only while the fans are not the system's.
@MainActor func settle() {
    let reply = Wire.reply(controller)
    if reply != logged { log(reply); logged = reply }
    let wanted = !controller.idle
    guard wanted != ticking else { return }
    ticking = wanted
    timer.schedule(deadline: wanted ? .now() + 0.5 : .distantFuture, repeating: wanted ? 0.5 : .infinity, leeway: .milliseconds(50))
}

/// Up to `seconds`, for when the process or the machine is about to stop.
@MainActor func releaseNow(_ reason: Reason?, seconds: Double) {
    let end = now() + seconds
    controller.release(reason)
    while !controller.idle && now() < end {
        usleep(100_000)
        controller.tick(at: now())
    }
    settle()
}

timer.setEventHandler { controller.tick(at: now()); settle() }
timer.schedule(deadline: .distantFuture)
timer.activate()
settle()

var signals: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT, SIGHUP] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        releaseNow(nil, seconds: 5)
        unlink(Wire.path)
        // Where the release did not finish, the marker is still there for the next start.
        exit(controller.idle ? 0 : 1)
    }
    source.activate()
    signals.append(source)
}

var power: io_connect_t = 0
var port: IONotificationPortRef?
var notifier: io_object_t = 0
power = IORegisterForSystemPower(nil, &port, { _, _, message, argument in
    // kIOMessageCanSystemSleep, kIOMessageSystemWillSleep: macros Swift does not import.
    if message == 0xE000_0280 { MainActor.assumeIsolated { releaseNow(.sleep, seconds: 5) } }
    if message == 0xE000_0280 || message == 0xE000_0270 { IOAllowPowerChange(MainActor.assumeIsolated { power }, Int(bitPattern: argument)) }
}, &notifier)
guard power != 0, let port else { log("cannot watch for sleep"); exit(1) }
IONotificationPortSetDispatchQueue(port, .main)

let listener = socket(AF_UNIX, SOCK_STREAM, 0)
unlink(Wire.path)
guard listener >= 0, Wire.withAddress({ bind(listener, $0, $1) }) == 0, chmod(Wire.path, 0o666) == 0, listen(listener, 8) == 0 else {
    log("cannot listen on \(Wire.path)")
    exit(1)
}
_ = fcntl(listener, F_SETFD, FD_CLOEXEC)
_ = fcntl(listener, F_SETFL, O_NONBLOCK)

/// Root, and whoever is at the console.
func allowed(_ fd: Int32) -> Bool {
    var user: uid_t = 0, group: gid_t = 0
    var console = stat()
    guard getpeereid(fd, &user, &group) == 0 else { return false }
    return user == 0 || (stat("/dev/console", &console) == 0 && user == console.st_uid)
}

let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .main)
source.setEventHandler {
    let fd = accept(listener, nil, nil)
    guard fd >= 0 else { return }
    defer { close(fd) }
    guard allowed(fd) else { return }
    _ = fcntl(fd, F_SETFL, 0)
    Wire.limit(fd, milliseconds: 100)
    guard let line = Wire.receive(fd) else { return }
    switch Wire.parse(line) {
    case let .set(level, policy): controller.set(level, policy, at: now())
    case .renew: controller.renew(at: now())
    case .auto: controller.release()
    case .status: break
    case nil: return Wire.send(fd, "invalid")
    }
    settle()
    Wire.send(fd, Wire.reply(controller))
}
source.activate()
// Not dispatchMain(), which would leave the main thread and with it the main actor.
CFRunLoopRun()
