/// The fans' side of the SMC, apart from the SMC so the controller can be tested without one.
public protocol FanHardware: AnyObject {
    var fans: Int { get }
    /// 0 and 3: the system has the fan; 1: it is held.
    func mode(_ fan: Int) -> Int?
    func setMode(_ fan: Int, _ mode: Int) -> Bool
    func range(_ fan: Int) -> ClosedRange<Double>?
    func target(_ fan: Int) -> Double?
    func actual(_ fan: Int) -> Double?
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

/// A share of the fans' range.
public struct Level: Equatable, Sendable {
    public static let raised = Level(40), strong = Level(70), full = Level(100)
    public static let presets = [raised, strong, full]
    /// What may be asked for as a fixed speed.
    public static let fixed = 10...100
    public let rawValue: Int

    init(_ percent: Int) { rawValue = min(max(percent, 0), 100) }
    public init?(rawValue: Int) {
        guard Self.fixed.contains(rawValue) else { return nil }
        self.init(rawValue)
    }
}

/// What to do once it is hot all the same.
public enum HeatPolicy: String, CaseIterable, Sendable {
    /// Stay at the speed asked for, and give the fans back only at a higher limit.
    case keep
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
    /// While following a curve: the temperature cannot be read.
    case blind
    /// While following a curve: the fans do not reach the speed they were set to.
    case stalled
}

/// Holds the fans while asked to, and gives them back whenever anything is amiss.
/// Times are seconds on a clock that goes on while the machine sleeps.
public final class Controller {
    public enum State: Equatable, Sendable {
        case auto
        /// A curve is followed and it is too cool for it: the fans are macOS's.
        case watching
        case taking(Level), holding(Level), releasing
    }

    static let lease = 10.0
    static let takeoverLimit = 20.0
    /// Of the smoothed hottest point. macOS turns the fans up only a little below `hot`.
    static let hot = 108.0
    /// Where the fans go back to macOS unless they are all the way up for a curve.
    public static let tooHot = 112.0
    static let cooled = 95.0
    /// How long it stays cooled before a boost ends.
    static let calm = 10.0
    /// Degrees below a curve's start, and for how long, before the fans go back to macOS.
    static let margin = 5.0
    static let coolFor = 30.0
    /// How far behind a fan may stay, as a share of its range, and for how long.
    static let behind = 0.25
    static let stallLimit = 20.0

    public private(set) var state = State.auto
    public private(set) var reason: Reason?

    private let hardware: FanHardware
    private let marker: Marker
    private var renewed = 0.0
    private var began = 0.0
    /// While at a fixed speed.
    private var warmth = Smoothed()
    private var missed = 0
    private var latched = false
    private var policy = HeatPolicy.release
    /// Not given back at `tooHot`: asked for, at the user's risk.
    private var stay = false
    private var calmSince: Double?
    private var asleep = false
    private var curve: Curve?
    private var follower = Follower()
    private var coolSince: Double?
    private var behindSince: Double?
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

    public func set(_ level: Level, _ policy: HeatPolicy = .release, stay: Bool = false, at now: Double) {
        renewed = now
        // Nothing is held while watching.
        if state == .watching { state = .auto }
        // A curve's smoothed temperature goes on for the fixed speed's limits.
        if curve != nil { warmth = Smoothed(follower.smooth, at: now) }
        curve = nil
        if state != .releasing {
            self.policy = policy
            self.stay = stay
        }
        switch state {
        case .releasing: return
        case let .holding(old):
            let calmed = boosted && policy != .boost
            if calmed { boosted = false }
            guard old != level || calmed else { return }
            state = .holding(level)
            missed = 0
            writeTargets(level)
        case .taking: state = .taking(level)
        case .watching: return
        case .auto:
            guard !asleep else { return reason = .sleep }
            if latched, limit == .infinity || hardware.temperature.map({ $0 < Self.cooled }) == true { latched = false }
            guard !latched else { return reason = .hot }
            guard let t = hardware.temperature, t < limit else { return reason = .hot }
            guard take(level, at: now) else { return }
            warmth = Smoothed(t, at: now)
            tick(at: now)
        }
    }

    /// Follows the curve, holding the fans only while it is warm enough for it.
    public func follow(_ new: Curve, stay: Bool = false, at now: Double) {
        renewed = now
        guard state != .releasing else { return }
        self.stay = stay
        if state == .auto, asleep { return reason = .sleep }
        guard let t = hardware.temperature else {
            if state == .auto { reason = .blind } else { release(.blind) }
            return
        }
        if curve == nil {
            follower = Follower()
            coolSince = nil
            behindSince = nil
            // Only fans that are held: what macOS does counts once they are taken.
            if state != .auto { follower.start(from: share) }
        }
        curve = new
        boosted = false
        if state == .auto {
            reason = nil
            state = .watching
            follower.feed(t, new, at: now)
        }
        tick(at: now)
    }

    private func take(_ level: Level, at now: Double) -> Bool {
        let held = (0..<hardware.fans).contains { hardware.mode($0) == 1 }
        guard !held, !hardware.hasSwitch || hardware.unlocked == false else { reason = .busy; return false }
        // On disk before anything is written to the SMC.
        guard hardware.fans > 0, marker.set() else { reason = .failed; return false }
        reason = nil
        boosted = false
        calmSince = nil
        coolSince = nil
        behindSince = nil
        began = now
        warmth = Smoothed()
        missed = 0
        state = .taking(level)
        return true
    }

    public func renew(at now: Double) { renewed = now }

    public func release(_ why: Reason? = nil) {
        curve = nil
        guard state != .auto else { return }
        // Not through a release: there is nothing of ours to undo, only another program's.
        if state == .watching {
            reason = why
            state = .auto
            return
        }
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
        if let curve { return tick(curve, at: now) }
        guard let reading = hardware.temperature else { return heat() }
        let t = warmth.feed(reading, at: now)
        if t >= limit { return heat() }
        if t >= Self.hot, policy == .boost, !boosted {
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
        case .auto, .watching, .releasing: break
        }
    }

    /// A curve that is at full speed by the time it is too hot is not given back for heat, which would only slow
    /// the fans. One that ends below is, as a fixed speed is.
    private func tick(_ curve: Curve, at now: Double) {
        guard let t = hardware.temperature else { return release(.blind) }
        follower.feed(t, curve, at: now)
        let smooth = follower.smooth ?? t
        let level = Level(Int(follower.percent.rounded()))
        let givesBack = !curve.full && !stay
        if givesBack {
            if latched, smooth < Self.cooled { latched = false }
            if smooth >= Self.tooHot, state != .watching { return heat() }
        }
        switch state {
        case .auto, .releasing: break
        case .watching:
            guard !asleep, smooth >= curve.start, !givesBack || !latched && smooth < Self.tooHot else { return }
            guard take(level, at: now) else {
                self.curve = nil
                state = .auto
                return
            }
            // Where macOS has them turning faster, they do not drop.
            follower.start(from: share)
            stepTake(Level(Int(follower.percent.rounded())), now)
        case .taking:
            state = .taking(level)
            stepTake(level, now)
        case let .holding(old):
            coolSince = smooth < curve.start - Self.margin ? coolSince ?? now : nil
            if let since = coolSince, now - since >= Self.coolFor {
                // Still followed: watched again once the release is confirmed.
                state = .releasing
                return stepRelease()
            }
            // What was written a tick ago, as a target takes a moment to read back.
            stepHold(old)
            guard case .holding = state else { return }
            if old != level {
                state = .holding(level)
                writeTargets(level)
            }
            behindSince = lags(level) ? behindSince ?? now : nil
            if let since = behindSince, now - since >= Self.stallLimit { release(.stalled) }
        }
    }

    /// How fast the fans are set to turn now, as a share of their range.
    private var share: Double {
        (0..<hardware.fans).compactMap { fan in
            guard let range = hardware.range(fan), let target = hardware.target(fan) else { return nil }
            return (target - range.lowerBound) / (range.upperBound - range.lowerBound) * 100
        }.max() ?? 0
    }

    private func lags(_ level: Level) -> Bool {
        (0..<hardware.fans).contains { fan in
            guard let range = hardware.range(fan), let want = rpm(fan, level), let is_ = hardware.actual(fan) else { return true }
            return want - is_ > (range.upperBound - range.lowerBound) * Self.behind
        }
    }

    private var limit: Double { policy == .release ? Self.hot : stay ? .infinity : Self.tooHot }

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
            state = curve == nil ? .auto : .watching
        }
    }
}
