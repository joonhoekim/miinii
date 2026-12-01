import Testing
@testable import FanControl

private final class FakeFans: FanHardware {
    let fans = 2
    var modes = [3, 3], targets = [0.0, 0.0]
    var unlocked: Bool? = false
    var temperature: Double? = 50
    var yields = 2, stuck = false, marker: FakeMarker?
    var unmarkedWrites = 0
    private func wrote() { if marker?.isSet != true { unmarkedWrites += 1 } }
    func mode(_ fan: Int) -> Int? { modes[fan] }
    func setMode(_ fan: Int, _ mode: Int) -> Bool {
        wrote()
        if mode == 1, unlocked != true { return false }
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
