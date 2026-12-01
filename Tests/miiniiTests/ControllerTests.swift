import Testing
@testable import FanControl

private final class FakeFans: FanHardware {
    let fans = 2
    var modes = [3, 3], targets = [0.0, 0.0]
    var switchOn = false, readable = true, hasSwitch = true
    var unlocked: Bool? { get { hasSwitch && readable ? switchOn : nil } set { switchOn = newValue ?? false } }
    var temperature: Double? = 50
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
    func target(_ fan: Int) -> Double? { targets[fan] }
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
    f.temperature = 96
    c.tick(at: 3); c.tick(at: 3.5)
    #expect(c.state == .holding(.raised))
    c.tick(at: 4)
    #expect(given(f, m, c) && c.reason == .hot)
    f.temperature = 90
    c.set(.full, at: 5)
    #expect(c.state == .auto)
    f.temperature = 80
    c.set(.full, at: 6)
    #expect(c.state == .taking(.full))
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
    #expect(Wire.parse("set 40 boost\n") == .set(.raised, .boost))
    for bad in ["set 0 boost", "set 41 boost", "set", "set 40", "set 40 1", "set 40 boost x", "", "auto x"] { #expect(Wire.parse(bad) == nil) }
}

@Test func boostTurnsUpForTheHeatAndDownOnceCalm() {
    let (f, m, c) = held()
    c.set(.raised, .boost, at: 2)
    f.temperature = 98
    for i in 0..<3 { c.tick(at: 3 + Double(i) / 2) }
    #expect(c.boosted && c.state == .holding(.raised) && f.targets == [8000, 8000] && m.isSet)
    #expect(Wire.reply(c) == "holding 40 boosted")
    f.temperature = 90
    c.tick(at: 5); c.renew(at: 12); c.tick(at: 20)
    #expect(c.boosted)
    f.temperature = 70
    c.renew(at: 21); c.tick(at: 21); c.tick(at: 30)
    #expect(c.boosted)
    c.tick(at: 31)
    #expect(!c.boosted && f.targets == [4400, 4400])
}

@Test func boostGivesBackWhenItDoesNotHelp() {
    let (f, m, c) = held()
    c.set(.full, .boost, at: 2)
    f.temperature = 106
    for i in 0..<3 { c.tick(at: 3 + Double(i) / 2) }
    #expect(given(f, m, c) && c.reason == .hot)
}

@Test func theFansCanBeTakenWhileHotOnlyToBoost() {
    let (f, _, c) = rig()
    f.temperature = 98
    c.set(.full, .release, at: 0)
    #expect(c.state == .auto && c.reason == .hot)
    c.set(.full, .boost, at: 1)
    #expect(c.state == .taking(.full))
}

@Test func thePolicyCanChangeWhileHeld() {
    let (f, m, c) = held()
    c.set(.raised, .boost, at: 2)
    f.temperature = 98
    for i in 0..<3 { c.tick(at: 3 + Double(i) / 2) }
    c.set(.raised, .release, at: 5)
    #expect(!c.boosted && f.targets == [4400, 4400])
    c.tick(at: 5.5)
    c.tick(at: 6); c.tick(at: 6.5)
    #expect(given(f, m, c) && c.reason == .hot)
}

@Test func aBoostThatEndedWritesNothingMore() {
    let (f, m, c) = held()
    c.set(.raised, .boost, at: 2)
    f.temperature = 98
    for i in 0..<3 { c.tick(at: 3 + Double(i) / 2) }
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
        switch Int.random(in: 0..<12, using: &random) {
        case 0, 1: c.set(Level.allCases.randomElement(using: &random)!, HeatPolicy.allCases.randomElement(using: &random)!, at: now)
        case 2: c.renew(at: now)
        case 3: c.release()
        case 4: f.temperature = [nil, 40, 90, 97, 110].randomElement(using: &random)!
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
