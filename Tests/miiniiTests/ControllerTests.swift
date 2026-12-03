import Testing
@testable import FanControl
@testable import MiiniiUI

private final class FakeFans: FanHardware {
    let fans = 2
    var modes = [3, 3], targets = [0.0, 0.0]
    var switchOn = false, readable = true, hasSwitch = true
    var unlocked: Bool? { get { hasSwitch && readable ? switchOn : nil } set { switchOn = newValue ?? false } }
    /// What is written reads back a little later, by the next tick, whose first read is this.
    private var shown = [0.0, 0.0], degrees: Double? = 50
    var temperature: Double? {
        get { shown = targets; return degrees }
        set { degrees = newValue }
    }
    /// Nil: the fans are always at their targets.
    var speeds: [Double?]?
    func actual(_ fan: Int) -> Double? { speeds.map { $0[fan] } ?? targets[fan] }
    var yields = 2, stuck = false, marker: FakeMarker?
    var unmarkedWrites = 0
    private func wrote() { if marker?.isSet != true { unmarkedWrites += 1 } }
    func mode(_ fan: Int) -> Int? { modes[fan] }
    func setMode(_ fan: Int, _ mode: Int) -> Bool {
        wrote()
        if mode == 1, hasSwitch, !switchOn { return false }
        if mode == 1, yields > 0 { yields -= 1; return false }
        if mode == 0, stuck { return true }  // says it did, and did not
        modes[fan] = mode
        return true
    }
    func range(_ fan: Int) -> ClosedRange<Double>? { 2000...8000 }
    func target(_ fan: Int) -> Double? { shown[fan] }
    func setTarget(_ fan: Int, _ rpm: Double) -> Bool { wrote(); targets[fan] = rpm; return true }
    func setUnlocked(_ on: Bool) -> Bool { wrote(); unlocked = on; return true }
}

private final class FakeMarker: Marker {
    var isSet = false
    func set() -> Bool { isSet = true; return true }
    func clear() { isSet = false }
}

private func rig() -> (FakeFans, FakeMarker, Controller) {
    let fans = FakeFans(), marker = FakeMarker()
    fans.marker = marker
    return (fans, marker, Controller(fans, marker))
}

private func held(_ level: Level = .raised) -> (FakeFans, FakeMarker, Controller) {
    let r = rig()
    r.2.set(level, at: 0)
    for i in 1...4 { r.2.tick(at: Double(i) / 2) }
    return r
}

private func given(_ f: FakeFans, _ m: FakeMarker, _ c: Controller) -> Bool {
    c.state == .auto && f.modes == [0, 0] && f.unlocked == false && !m.isSet
}

@Test func takesTheFansAfterUnlockingAndMarksFirst() {
    let (f, m, c) = held()
    #expect(c.state == .holding(.raised) && m.isSet)
    #expect(f.targets == [4400, 4400] && f.unlocked == true && f.unmarkedWrites == 0)
    c.set(.full, at: 3)
    #expect(f.targets == [8000, 8000])
}

@Test func leaseRunsOutUnlessRenewed() {
    let (f, m, c) = held()
    c.renew(at: 8)
    c.tick(at: 17)
    #expect(c.state == .holding(.raised))
    c.tick(at: 18.5)
    #expect(given(f, m, c) && c.reason == .lease)
}

@Test func heatGivesBackAndStaysOffUntilCooled() {
    let (f, m, c) = held()
    f.temperature = 115
    var now = run(c, 2, 5)
    #expect(c.state == .holding(.raised))  // not at once: it has to last
    now = run(c, now, 30)
    #expect(given(f, m, c) && c.reason == .hot)
    f.temperature = 100
    c.set(.full, at: now + 1)
    #expect(c.state == .auto)
    f.temperature = 90
    c.set(.full, at: now + 2)
    #expect(c.state == .taking(.full))
}

@Test func aHotSpotsSpikesDoNotGiveBack() {
    let (f, _, c) = held()
    f.temperature = 100
    var now = run(c, 2, 60)
    // Half a second in five, far above where it stays.
    for i in 0..<240 {
        f.temperature = i % 10 == 0 ? 116 : 100
        now = run(c, now, 0.5)
    }
    #expect(c.state == .holding(.raised) && c.reason == nil)
}

@Test func anUnreadableTemperatureGivesBack() {
    let (f, m, c) = held()
    f.temperature = nil
    c.tick(at: 3)
    #expect(given(f, m, c) && c.reason == .hot)
}

@Test func anotherProgramsFansAreLeftAlone() {
    let (f, m, c) = rig()
    f.modes = [1, 1]
    c.set(.raised, at: 0)
    c.release()
    #expect(c.state == .auto && c.reason == .busy && f.modes == [1, 1] && !m.isSet)
}

@Test func aKilledHelpersFansAreGivenBackAtTheNextStart() {
    let (f, m, _) = held()
    let next = Controller(f, m)
    #expect(next.state == .releasing)
    next.tick(at: 0)
    #expect(given(f, m, next))
}

@Test func releaseGoesOnUntilItReadsBack() {
    let (f, m, c) = held()
    f.stuck = true
    c.release()
    #expect(c.state == .releasing && m.isSet)
    f.stuck = false
    c.tick(at: 3)
    #expect(given(f, m, c))
}

@Test func takeoverGivesUp() {
    let (f, m, c) = rig()
    f.yields = 1000
    c.set(.raised, at: 0)
    for i in 1...41 { c.renew(at: Double(i) / 2); c.tick(at: Double(i) / 2) }
    #expect(c.state == .auto && c.reason == .failed && f.unlocked == false && !m.isSet)
}

@Test func fansTakenBackByTheSystemAreNotFoughtOver() {
    let (f, m, c) = held()
    f.modes[1] = 3
    c.tick(at: 3)
    #expect(c.state == .auto && c.reason == .failed && f.unlocked == false && !m.isSet)
}

@Test func onlyTheKnownRequestsAreTaken() {
    #expect(Wire.parse("set 40 boost\n") == .set(.raised, .boost) && Wire.parse("set 40 keep") == .set(.raised, .keep))
    #expect(Wire.parse("set 40 keep stay") == .set(.raised, .keep, stay: true))
    #expect(Wire.parse("curve line 65:0,90:40 stay") == .curve(slow, stay: true) && Wire.parse("curve line 65:0,90:40") == .curve(slow))
    for bad in ["set 40 keep never", "set 40 keep stay stay", "curve line 65:0,90:40 stay x", "curve line 65:0,90:40 never", "set 9 boost", "set 101 boost", "set -40 boost", "set 40.5 boost", "set", "set 40", "set 40 1", "set 40 boost x", "", "auto x"] { #expect(Wire.parse(bad) == nil) }
}

@Test func boostTurnsUpForTheHeatAndDownOnceCalm() {
    let (f, m, c) = held()
    c.set(.raised, .boost, at: 2)
    f.temperature = 110
    var now = run(c, 2, 40)
    #expect(c.boosted && c.state == .holding(.raised) && f.targets == [8000, 8000] && m.isSet)
    #expect(Wire.reply(c) == "holding 40 boosted")
    f.temperature = 100
    now = run(c, now, 30)
    #expect(c.boosted)
    f.temperature = 70
    now = run(c, now, 6)
    #expect(c.boosted)  // cooled, and not yet for long
    now = run(c, now, 20)
    #expect(!c.boosted && f.targets == [4400, 4400])
}

@Test func boostGivesBackWhenItDoesNotHelp() {
    let (f, m, c) = held()
    c.set(.full, .boost, at: 2)
    f.temperature = 115
    _ = run(c, 2, 40)
    #expect(given(f, m, c) && c.reason == .hot)
}

@Test func keepingTheSpeedGivesBackOnlyAtTheHigherLimit() {
    let (f, m, c) = held()
    c.set(.raised, .keep, at: 2)
    f.temperature = 110
    var now = run(c, 2, 60)
    #expect(c.state == .holding(.raised) && !c.boosted && f.targets == [4400, 4400])
    f.temperature = 115
    now = run(c, now, 40)
    #expect(given(f, m, c) && c.reason == .hot)
}

@Test func stayingKeepsTheFansHoweverHot() {
    for policy in [HeatPolicy.keep, .boost] {
        let (f, m, c) = held()
        c.set(.raised, policy, stay: true, at: 2)
        f.temperature = 125
        _ = run(c, 2, 120)
        #expect(c.state == .holding(.raised) && m.isSet && c.boosted == (policy == .boost))
    }
    let (f, m, c) = held()
    c.set(.raised, .release, stay: true, at: 2)
    f.temperature = 115
    _ = run(c, 2, 40)
    #expect(given(f, m, c) && c.reason == .hot)  // asked to give back all the same
}

@Test func stayingTakesTheFansAgainAtOnce() {
    let (f, m, c) = held()
    c.set(.raised, .keep, at: 2)
    f.temperature = 115
    let now = run(c, 2, 40)
    #expect(given(f, m, c) && c.reason == .hot)
    c.set(.raised, .keep, at: now)
    #expect(c.state == .auto)
    c.set(.raised, .keep, stay: true, at: now)
    #expect(c.state == .taking(.raised))
    f.temperature = nil
    _ = run(c, now, 1)
    #expect(given(f, m, c) && c.reason == .hot)  // what cannot be read is still given back
}

@Test func theFansCanBeTakenWhileHotOnlyAtTheHigherLimit() {
    let (f, _, c) = rig()
    f.temperature = 110
    c.set(.full, .release, at: 0)
    #expect(c.state == .auto && c.reason == .hot)
    c.set(.full, .boost, at: 1)
    #expect(c.state == .taking(.full))
    c.release()
    c.set(.full, .keep, at: 2)
    #expect(c.state == .taking(.full))
}

@Test func thePolicyCanChangeWhileHeld() {
    let (f, m, c) = held()
    c.set(.raised, .boost, at: 2)
    f.temperature = 110
    let now = run(c, 2, 40)
    #expect(c.boosted)
    c.set(.raised, .keep, at: now)
    #expect(!c.boosted && f.targets == [4400, 4400])
    var later = run(c, now, 1)
    #expect(c.state == .holding(.raised) && !c.boosted)
    c.set(.raised, .boost, at: later)
    later = run(c, later, 1)
    #expect(c.boosted)
    c.set(.raised, .release, at: later)
    #expect(!c.boosted && f.targets == [4400, 4400])
    _ = run(c, later, 1)
    #expect(given(f, m, c) && c.reason == .hot)
}

@Test func aBoostThatEndedWritesNothingMore() {
    let (f, m, c) = held()
    c.set(.raised, .boost, at: 2)
    f.temperature = 110
    _ = run(c, 2, 40)
    #expect(c.boosted)
    c.release()
    #expect(given(f, m, c) && !c.boosted)
    f.targets = [0, 0]
    c.set(.raised, .release, at: 6)
    #expect(c.state == .auto && f.targets == [0, 0] && f.unmarkedWrites == 0)
}

@Test func anUnreadableSwitchIsNotTakenForReleased() {
    let (f, m, c) = held()
    f.readable = false
    c.release()
    #expect(c.state == .releasing && m.isSet)
    f.readable = true
    c.tick(at: 3)
    #expect(given(f, m, c))
}

@Test func anUnreadableSwitchIsNoLeaveToTakeTheFans() {
    let (f, m, c) = rig()
    f.readable = false
    c.set(.raised, at: 0)
    #expect(c.state == .auto && c.reason == .busy && !m.isSet)
}

@Test func aChipWithoutTheSwitchIsTakenDirectly() {
    let (f, m, c) = rig()
    f.hasSwitch = false
    f.yields = 0
    c.set(.strong, at: 0)
    #expect(c.state == .holding(.strong) && f.targets == [6200, 6200])
    c.release()
    #expect(c.state == .auto && f.modes == [0, 0] && !m.isSet)
}

@Test func nothingIsTakenBetweenReleasingForSleepAndSleeping() {
    let (f, m, c) = held()
    c.willSleep()
    c.release(.sleep)
    #expect(given(f, m, c))
    c.set(.raised, at: 3)
    #expect(given(f, m, c) && c.reason == .sleep)
    c.woke()
    c.set(.raised, at: 100)
    #expect(c.state == .taking(.raised))
}

@Test func theMarkerIsNeededToTakeTheFans() {
    final class NoMarker: Marker { var isSet: Bool { false }; func set() -> Bool { false }; func clear() {} }
    let f = FakeFans(), c = Controller(f, NoMarker())
    c.set(.full, at: 0)
    #expect(c.state == .auto && c.reason == .failed && f.modes == [3, 3] && !f.switchOn)
}

@Test func targetsThatDoNotTakeGiveBack() {
    let (f, m, c) = held()
    for i in 0..<5 {
        f.targets = [0, 0]
        c.renew(at: 3 + Double(i)); c.tick(at: 3 + Double(i))
    }
    #expect(given(f, m, c) && c.reason == .failed)
}

@Test func leaseRunsOutWhileTaking() {
    let (f, m, c) = rig()
    f.yields = 1000
    c.set(.raised, at: 0)
    c.tick(at: 11)
    #expect(c.state == .auto && c.reason == .lease && !f.switchOn && !m.isSet)
}

/// Whatever is asked and whatever happens, in any order.
@Test(arguments: 0..<200) func whateverHappensTheFansAreGivenBack(seed: UInt64) {
    var random = SystemLike(seed: seed)
    let (f, m, c) = rig()
    f.yields = Int.random(in: 0...6, using: &random)
    var now = 0.0
    for _ in 0..<300 {
        now += Double.random(in: 0...3, using: &random)
        switch Int.random(in: 0..<14, using: &random) {
        case 0: c.follow((curves + [slow]).randomElement(using: &random)!, stay: Bool.random(using: &random), at: now)
        case 12: f.speeds = [nil, [0, 0], [nil, 8000]].randomElement(using: &random)!
        case 13 where !f.modes.contains(1) && !f.switchOn:
            // Another program for a moment: none of its fans may be touched.
            f.modes = [1, 1]
            let wrote = f.unmarkedWrites, state = c.state
            if state == .auto || state == .watching { c.tick(at: now); c.release(); #expect(f.modes == [1, 1] && f.unmarkedWrites == wrote) }
            f.modes = [3, 3]
        case 1: c.set(Level.presets.randomElement(using: &random)!, HeatPolicy.allCases.randomElement(using: &random)!,
                      stay: Bool.random(using: &random), at: now)
        case 2: c.renew(at: now)
        case 3: c.release()
        case 4: f.temperature = [nil, 40, 90, 97, 110, 116].randomElement(using: &random)!
        case 5: f.stuck.toggle()
        case 6: f.readable.toggle()
        case 7: c.willSleep(); c.release(.sleep)
        case 8: c.woke()
        case 9: f.yields = Int.random(in: 0...4, using: &random)
        default: c.tick(at: now)
        }
        // Held fans and the switch are always on record, and there is nothing to do only once all is back.
        if f.modes.contains(1) || f.switchOn { #expect(m.isSet) }
        if c.idle { #expect(!f.modes.contains(1) && !f.switchOn && !m.isSet) }
        #expect(f.targets.allSatisfy { $0 == 0 || (2000...8000).contains($0) })
    }
    #expect(f.unmarkedWrites == 0)
    f.stuck = false
    f.readable = true
    for i in 0..<3 { c.tick(at: now + 100 + Double(i)) }
    #expect(c.idle && !f.switchOn && !f.modes.contains(1) && !m.isSet)
}

private struct SystemLike: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let curves = Preset.defaults.map(\.curve)
private let line = Curve(.line, [.init(65, 0), .init(80, 20), .init(90, 100)])!
private let slow = Curve(.line, [.init(65, 0), .init(90, 40)])!

/// Half a second at a time, as the helper ticks, with the request kept up.
private func run(_ c: Controller, _ from: Double, _ seconds: Double) -> Double {
    var now = from
    while now < from + seconds { now += 0.5; c.renew(at: now); c.tick(at: now) }
    return now
}

private func following(_ curve: Curve = line, _ temperature: Double) -> (FakeFans, FakeMarker, Controller, Double) {
    let (f, m, c) = rig()
    f.temperature = temperature
    c.follow(curve, at: 0)
    return (f, m, c, run(c, 0, 5))
}

@Test func belowTheCurveTheFansAreTheSystems() {
    let (f, m, c, now) = following(line, 60)
    #expect(c.state == .watching && !c.idle && f.modes == [3, 3] && !f.switchOn && !m.isSet && f.unmarkedWrites == 0)
    #expect(Wire.reply(c) == "watching")
    f.temperature = 85
    _ = run(c, now, 60)
    #expect(c.state == .holding(Level(60)) && f.targets == [5600, 5600] && m.isSet && f.unmarkedWrites == 0)
}

@Test func aCooledCurveGivesTheFansBackAndTakesThemAgain() {
    let (f, m, c, start) = following(line, 85)
    var now = run(c, start, 30)
    f.temperature = 62
    now = run(c, now, 200)
    #expect(m.isSet)  // within the margin
    f.temperature = 40
    now = run(c, now, 25)
    #expect(m.isSet)
    now = run(c, now, 100)
    #expect(c.state == .watching && f.modes == [0, 0] && !f.switchOn && !m.isSet)
    f.temperature = 95
    f.yields = 0
    _ = run(c, now, 60)
    #expect(c.state == .holding(.full) && f.targets == [8000, 8000])
}

@Test func aCurvesReleaseGoesOnUntilItReadsBack() {
    let (f, m, c, start) = following(line, 85)
    f.stuck = true
    f.temperature = 40
    var now = run(c, start, 200)
    #expect(c.state == .releasing && m.isSet)
    f.stuck = false
    now = run(c, now, 1)
    #expect(c.state == .watching && !m.isSet && !f.switchOn)
}

@Test func heatDoesNotEndACurveAtFullSpeed() {
    let (f, _, c, start) = following(line, 85)
    f.temperature = 115
    _ = run(c, start, 120)
    #expect(c.state == .holding(.full) && f.targets == [8000, 8000])
}

@Test func aCurveBelowFullSpeedIsGivenBackWhenTooHot() {
    let (f, m, c, start) = following(slow, 85)
    f.temperature = 110
    var now = run(c, start, 60)
    #expect(c.state == .holding(Level(40)) && f.targets == [4400, 4400])
    f.temperature = 115
    now = run(c, now, 40)
    #expect(given(f, m, c) && c.reason == .hot)
    // Asked again: nothing is taken until it has cooled.
    c.follow(slow, at: now)
    now = run(c, now, 30)
    #expect(c.state == .watching && f.modes == [0, 0] && !m.isSet)
    f.temperature = 90
    now = run(c, now, 120)
    #expect(c.state == .holding(Level(40)))
}

@Test func aCurveBelowFullSpeedStaysWhenAsked() {
    let (f, m, c, start) = following(slow, 85)
    c.follow(slow, stay: true, at: start)
    f.temperature = 125
    var now = run(c, start, 120)
    #expect(c.state == .holding(Level(40)) && m.isSet)
    c.follow(slow, at: now)
    now = run(c, now, 1)
    #expect(given(f, m, c) && c.reason == .hot)
    c.follow(slow, stay: true, at: now)
    _ = run(c, now, 10)
    #expect(c.state == .holding(Level(40)))
}

@Test func aSpikeHardlyMovesTheFans() {
    let (f, _, c, start) = following(line, 70)
    let before = f.targets[0]
    f.temperature = 100
    let now = run(c, start, 0.5)
    f.temperature = 70
    _ = run(c, now, 0.5)
    #expect(f.targets[0] - before < 600)
}

@Test func theFansSlowDownGradually() {
    let (f, _, c, start) = following(line, 95)
    var now = run(c, start, 30)
    #expect(f.targets[0] == 8000)
    f.temperature = 50
    var last = f.targets[0]
    for _ in 0..<40 {
        now = run(c, now, 1)
        #expect(last - f.targets[0] <= 6000 * 0.035 && f.targets[0] <= last)
        last = f.targets[0]
    }
    #expect(last < 6000)
}

@Test func stepsDoNotFlutterAtTheirEdge() {
    let (f, _, c, start) = following(Curve(.steps, [.init(80, 70), .init(90, 100)])!, 90)
    var now = run(c, start, 60)
    for i in 0..<20 {
        f.temperature = i % 2 == 0 ? 88 : 91
        now = run(c, now, 10)
        #expect(f.targets[0] == 8000)
    }
}

@Test func anUnreadableTemperatureEndsACurve() {
    for t in [60.0, 85] {
        let (f, m, c, start) = following(line, t)
        f.temperature = nil
        c.tick(at: start + 0.5)
        #expect(c.state == .auto && c.reason == .blind && !f.modes.contains(1) && !f.switchOn && !m.isSet)
        c.follow(line, at: start + 1)
        #expect(c.state == .auto && c.reason == .blind)
    }
}

@Test func fansThatDoNotFollowEndACurve() {
    for speeds: [Double?] in [[0, 8000], [nil, 8000]] {
        let (f, m, c, start) = following(line, 95)
        var now = run(c, start, 30)
        f.speeds = speeds
        now = run(c, now, 15)
        #expect(c.state == .holding(.full))
        now = run(c, now, 10)
        #expect(given(f, m, c) && c.reason == .stalled)
    }
}

@Test func fansThatCatchUpDoNotEndACurve() {
    let (f, _, c, start) = following(line, 95)
    var now = run(c, start, 10)
    for _ in 0..<4 {
        f.speeds = [0, 0]
        now = run(c, now, 15)
        f.speeds = nil
        now = run(c, now, 2)
    }
    #expect(c.state == .holding(.full))
}

@Test func aCurveNeedsRenewing() {
    for t in [60.0, 85] {
        let (f, m, c, start) = following(line, t)
        c.tick(at: start + 11)
        #expect(c.state == .auto && c.reason == .lease && !f.modes.contains(1) && !f.switchOn && !m.isSet)
    }
}

@Test func watchingLeavesAnotherProgramAlone() {
    let (f, m, c, start) = following(line, 60)
    f.modes = [1, 1]
    f.switchOn = true
    c.release()
    #expect(c.state == .auto && f.modes == [1, 1] && f.switchOn && f.unmarkedWrites == 0)
    c.follow(line, at: start)
    f.temperature = 85
    _ = run(c, start, 60)
    #expect(c.state == .auto && c.reason == .busy && f.modes == [1, 1] && f.switchOn && f.unmarkedWrites == 0 && !m.isSet)
}

@Test func aCurveTakesNothingWhileGoingToSleep() {
    let (f, m, c, start) = following(line, 60)
    c.willSleep()
    f.temperature = 95
    var now = run(c, start, 60)
    #expect(c.state == .watching && !m.isSet)
    c.release(.sleep)
    c.follow(line, at: now)
    #expect(c.state == .auto && c.reason == .sleep && f.modes == [3, 3])
    c.woke()
    c.follow(line, at: now)
    now = run(c, now, 10)
    #expect(c.state == .holding(.full))
}

@Test func sleepEndsACurvesOwnReleaseToo() {
    let (f, m, c, start) = following(line, 85)
    f.stuck = true
    f.temperature = 40
    let now = run(c, start, 200)
    c.willSleep()
    c.release(.sleep)
    f.stuck = false
    c.tick(at: now + 1)
    #expect(given(f, m, c))
}

@Test func curvesAndFixedSpeedsReplaceEachOther() {
    let (f, m, c, start) = following(line, 85)
    c.set(.full, at: start)
    var now = run(c, start, 2)
    #expect(c.state == .holding(.full))
    f.temperature = 70
    c.follow(line, at: now)
    now = run(c, now, 90)
    #expect(c.state == .holding(Level(12)))  // the curve at 74, for the slack
    c.set(.raised, .release, at: now)
    f.temperature = 115
    _ = run(c, now, 40)
    #expect(given(f, m, c) && c.reason == .hot)  // a fixed speed's limits are back
}

@Test func aFixedSpeedReplacesAWatchedCurve() {
    let (f, m, c, start) = following(line, 50)
    c.set(.raised, at: start)
    _ = run(c, start, 3)
    #expect(c.state == .holding(.raised) && m.isSet && f.targets == [4400, 4400])
}

@Test func aNewCurveTakesEffectWhileHeld() {
    let (f, _, c, start) = following(line, 85)
    var now = run(c, start, 30)
    c.follow(Curve(.steps, [.init(50, 90), .init(95, 100)])!, at: now)
    now = run(c, now, 1)
    #expect(f.targets == [7400, 7400])
}

@Test func aCurveStartsFromWhatTheFansDoAlready() {
    let (f, _, c) = rig()
    f.temperature = 70
    c.set(Level(85), at: 0)
    var now = run(c, 0, 5)
    #expect(f.targets[0] == 7100)
    c.follow(line, at: now)
    #expect(f.targets[0] >= 6900)
    now = run(c, now, 10)
    #expect((5700...6000).contains(f.targets[0]))
    now = run(c, now, 60)
    #expect(f.targets[0] == 2720)
}

@Test func aCurveDoesNotDropFansThatMacOSHasTurningFaster() {
    let (f, _, c) = rig()
    f.yields = 0
    f.temperature = 60
    c.follow(line, at: 0)
    f.targets = [7000, 7400]
    f.temperature = 70
    var now = 0.0
    while !f.modes.contains(1) || c.state == .watching { now += 0.5; c.renew(at: now); c.tick(at: now) }
    #expect(f.modes == [1, 1] && f.targets[0] >= 7000 && f.unmarkedWrites == 0)
    now = run(c, now, 2)
    #expect(f.targets[0] >= 7000)
    _ = run(c, now, 100)
    #expect(f.targets[0] < 3000)
}
