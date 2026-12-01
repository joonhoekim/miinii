/// The fans' side of the SMC, apart from the SMC so the controller can be tested without one.
public protocol FanHardware: AnyObject {
    var fans: Int { get }
    /// 0 and 3: the system has the fan; 1: it is held.
    func mode(_ fan: Int) -> Int?
    func setMode(_ fan: Int, _ mode: Int) -> Bool
    func range(_ fan: Int) -> ClosedRange<Double>?
    func target(_ fan: Int) -> Double?
    func setTarget(_ fan: Int, _ rpm: Double) -> Bool
    /// Whether the chip has the switch that makes macOS give up the fans, and with them managing the
    /// temperature.
    var hasSwitch: Bool { get }
    /// nil where it cannot be read, which is not the same as having none.
    var unlocked: Bool? { get }
    func setUnlocked(_ on: Bool) -> Bool
    var temperature: Double? { get }
}

/// That the fans may be held, kept on disk so a helper that was killed knows to release them.
public protocol Marker: AnyObject {
    var isSet: Bool { get }
    func set() -> Bool
    func clear()
}

/// The shares of the fans' range that may be asked for.
public enum Level: Int, CaseIterable, Sendable {
    case raised = 40, strong = 70, full = 100
}

/// What to do once it is hot all the same.
public enum HeatPolicy: String, CaseIterable, Sendable {
    /// Give the fans back to macOS.
    case release
    /// Turn them up all the way, and give them back only at a higher limit.
    case boost
}

public enum Reason: String, Sendable {
    /// Another program holds the fans.
    case busy
    /// The fans could not be taken, or were taken back.
    case failed
    /// Too hot, or the temperature cannot be read.
    case hot
    /// Nobody renewed the request.
    case lease
    case sleep
}

/// Holds the fans while asked to, and gives them back whenever anything is amiss.
/// Times are seconds on a clock that goes on while the machine sleeps.
public final class Controller {
    public enum State: Equatable, Sendable { case auto, taking(Level), holding(Level), releasing }

    static let lease = 10.0
    static let takeoverLimit = 20.0
    static let hot = 95.0
    /// Where boosting gives up.
    static let tooHot = 105.0
    static let cooled = 85.0
    /// How long it stays cooled before a boost ends.
    static let calm = 10.0
    /// A hot spot's reading jumps about; this many in a row count.
    static let hotReadings = 3

    public private(set) var state = State.auto
    public private(set) var reason: Reason?

    private let hardware: FanHardware
    private let marker: Marker
    private var renewed = 0.0
    private var began = 0.0
    private var hotCount = 0
    private var tooHotCount = 0
    private var missed = 0
    private var latched = false
    private var policy = HeatPolicy.release
    private var calmSince: Double?
    private var asleep = false
    /// The fans are all the way up for the heat, above the level asked for.
    public private(set) var boosted = false

    public init(_ hardware: FanHardware, _ marker: Marker) {
        self.hardware = hardware
        self.marker = marker
        // Left by a helper that was killed while it held them.
        if marker.isSet { state = .releasing }
    }

    /// Whether `tick` has anything to do.
    public var idle: Bool { state == .auto }

    public func set(_ level: Level, _ policy: HeatPolicy = .release, at now: Double) {
        renewed = now
        if state != .releasing { self.policy = policy }
        switch state {
        case .releasing: return
        case let .holding(old):
            let calmed = boosted && policy == .release
            if calmed { boosted = false }
            guard old != level || calmed else { return }
            state = .holding(level)
            missed = 0
            writeTargets(level)
        case .taking: state = .taking(level)
        case .auto:
            guard !asleep else { return reason = .sleep }
            if latched, let t = hardware.temperature, t < Self.cooled { latched = false }
            guard !latched else { return reason = .hot }
            guard hardware.temperature.map({ $0 < limit }) == true else { return reason = .hot }
            let held = (0..<hardware.fans).contains { hardware.mode($0) == 1 }
            guard !held, !hardware.hasSwitch || hardware.unlocked == false else { return reason = .busy }
            // On disk before anything is written to the SMC.
            guard hardware.fans > 0, marker.set() else { return reason = .failed }
            reason = nil
            boosted = false
            calmSince = nil
            began = now
            hotCount = 0
            tooHotCount = 0
            missed = 0
            state = .taking(level)
            tick(at: now)
        }
    }

    public func renew(at now: Double) { renewed = now }

    public func release(_ why: Reason? = nil) {
        guard state != .auto else { return }
        if state != .releasing { reason = why }
        state = .releasing
        stepRelease()
    }

    /// Until `woke`, as a request could otherwise take the fans again before the machine sleeps.
    public func willSleep() { asleep = true }

    public func woke() { asleep = false }

    public func tick(at now: Double) {
        if state == .auto { return }
        if state == .releasing { return stepRelease() }
        if now - renewed > Self.lease { return release(.lease) }
        guard let t = hardware.temperature else { return heat() }
        hotCount = t >= Self.hot ? hotCount + 1 : 0
        tooHotCount = t >= limit ? tooHotCount + 1 : 0
        if tooHotCount >= Self.hotReadings { return heat() }
        if hotCount >= Self.hotReadings, policy == .boost, !boosted {
            boosted = true
            if case let .holding(level) = state { writeTargets(level) }
        }
        calmSince = t < Self.cooled ? calmSince ?? now : nil
        if boosted, let since = calmSince, now - since >= Self.calm {
            boosted = false
            if case let .holding(level) = state { writeTargets(level) }
        }
        switch state {
        case let .taking(level): stepTake(level, now)
        case let .holding(level): stepHold(level)
        case .auto, .releasing: break
        }
    }

    private var limit: Double { policy == .boost ? Self.tooHot : Self.hot }

    private func heat() {
        latched = true
        release(.hot)
    }

    private func stepTake(_ level: Level, _ now: Double) {
        if now - began > Self.takeoverLimit { return release(.failed) }
        for fan in 0..<hardware.fans where hardware.mode(fan) != 1 {
            guard hardware.setMode(fan, 1), hardware.mode(fan) == 1 else {
                // macOS lets go some seconds after the switch is on.
                if hardware.hasSwitch, hardware.unlocked == false { _ = hardware.setUnlocked(true) }
                return
            }
        }
        state = .holding(level)
        writeTargets(level)
    }

    private func stepHold(_ level: Level) {
        for fan in 0..<hardware.fans {
            guard hardware.mode(fan) == 1 else { return release(.failed) }
        }
        let off = (0..<hardware.fans).contains { fan in
            guard let want = rpm(fan, level), let is_ = hardware.target(fan) else { return true }
            return abs(want - is_) > 50
        }
        missed = off ? missed + 1 : 0
        if missed > 3 { return release(.failed) }
        if off { writeTargets(level) }
    }

    private func writeTargets(_ level: Level) {
        for fan in 0..<hardware.fans {
            if let rpm = rpm(fan, level) { _ = hardware.setTarget(fan, rpm) }
        }
    }

    private func rpm(_ fan: Int, _ level: Level) -> Double? {
        guard let range = hardware.range(fan) else { return nil }
        return range.lowerBound + (range.upperBound - range.lowerBound) * Double((boosted ? .full : level).rawValue) / 100
    }

    /// Until what was written reads back as released, the marker and the state stay.
    private func stepRelease() {
        var done = true
        for fan in 0..<hardware.fans {
            if hardware.mode(fan) == 1 { _ = hardware.setMode(fan, 0) }
            let mode = hardware.mode(fan)
            if mode == nil || mode == 1 { done = false }
        }
        if hardware.hasSwitch, hardware.unlocked != false {
            _ = hardware.setUnlocked(false)
            if hardware.unlocked != false { done = false }
        }
        if done {
            marker.clear()
            boosted = false
            state = .auto
        }
    }
}
