import Testing
@testable import FanControl
@testable import SMCKit

@Test func readsAndWritesValues() {
    let fake = FakeSMC.machine(), smc = fake.smc()
    #expect(smc.bytes("FNum") == [2] && smc.float("F0Mx") == 8000)
    #expect(smc.write("F0Tg", float: 4521) && smc.float("F0Tg") == 4521)
    #expect(smc.bytes("none") == nil && smc.float("FNum") == nil)
}

@Test func aWriteOfAnotherSizeIsNotSent() {
    let fake = FakeSMC.machine(), smc = fake.smc()
    #expect(!smc.write("F0Md", [0, 0, 128, 63]) && !smc.write("none", [1]) && fake.writes.isEmpty)
}

@Test func onlyAMissingKeyIsMissing() {
    let fake = FakeSMC.machine(), smc = fake.smc()
    fake.unreadable = ["Ftst"]
    #expect(smc.has("Ftst") && !smc.has("none"))
    fake.gone = true
    #expect(smc.has("Ftst") && smc.bytes("Ftst") == nil && !smc.write("Ftst", [1]))
}

@Test func theHottestPointIsTheTemperature() {
    let fake = FakeSMC.machine()
    fake.set("Tp01", "flt ", FakeSMC.float(90))
    let smc = fake.smc()
    #expect(smc.cpuTemperature() == 50)
    for bad: Float in [-4, 0, 140, .nan] {
        fake.set("TCMz", "flt ", FakeSMC.float(bad))
        #expect(smc.cpuTemperature() == nil)
    }
}

@Test func withoutItTheSensorsOfCoresThatAreOnAre() {
    let fake = FakeSMC()
    for (name, t): (String, Float) in [("Tp01", -4), ("Tp02", 61), ("Te01", 55), ("Tp03", 0), ("Tg01", 99)] {
        fake.set(name, "flt ", FakeSMC.float(t))
    }
    fake.set("Tp04", "ui8 ", [120])
    #expect(fake.smc().cpuTemperature() == 61)
}

@Test func aMachineWithoutSensorsHasNoTemperature() { #expect(FakeSMC().smc().cpuTemperature() == nil) }

@Test func fansAreFoundInEitherSpelling() {
    for mode in ["Md", "md"] {
        let fans = SMCFans(FakeSMC.machine(mode: mode).smc())
        #expect(fans.fans == 2 && fans.mode(1) == 3 && fans.hasSwitch && fans.range(0) == 2000...8000)
    }
    #expect(SMCFans(FakeSMC().smc()).fans == 0)
    #expect(!SMCFans(FakeSMC.machine(ftst: false).smc()).hasSwitch)
}

@Test func targetsStayWithinTheRange() {
    let fake = FakeSMC.machine(), fans = SMCFans(fake.smc())
    #expect(fans.setTarget(0, 99999) && fans.target(0) == 8000)
    #expect(fans.setTarget(0, 0) && fans.target(0) == 2000)
    fake.set("F0Mx", "flt ", FakeSMC.float(0))
    #expect(fans.range(0) == nil && !fans.setTarget(0, 4000))
}

// MARK: The helper, from the request to the SMC

private func helper(_ fake: FakeSMC) -> (Service, MemoryMarker) {
    let marker = MemoryMarker()
    return (Service(Controller(SMCFans(fake.smc()), marker)), marker)
}

@Test func aRequestReachesTheFansAndComesBack() {
    let fake = FakeSMC.machine(), (service, marker) = helper(fake)
    #expect(service.handle("status\n", at: 0) == "auto")
    #expect(service.handle("set 40 boost\n", at: 0) == "taking 40" && fake.value("Ftst") == [1])
    service.controller.tick(at: 1)
    #expect(service.handle("renew", at: 2) == "holding 40" && marker.isSet)
    #expect(fake.value("F0Tg") == FakeSMC.float(4400) && fake.value("F1Md") == [1])
    #expect(service.handle("auto", at: 3) == "auto" && !marker.isSet)
    #expect(fake.value("Ftst") == [0] && fake.value("F0Md") == [0] && fake.value("F1Md") == [0])
}

@Test func aChipWithoutFtstNeedsNone() {
    let fake = FakeSMC.machine(ftst: false, mode: "md"), (service, _) = helper(fake)
    #expect(service.handle("set 100 release", at: 0) == "holding 100")
    #expect(fake.value("F0Tg") == FakeSMC.float(8000) && !fake.writes.contains("Ftst"))
}

@Test func badRequestsWriteNothing() {
    let fake = FakeSMC.machine(), (service, _) = helper(fake)
    for line in ["", "set", "set 9 boost", "curve line 65:50,90:40", "curve line 65:0,111:100", "set 100", "F0Tg 0", "auto now", "renew 1"] {
        #expect(service.handle(line, at: 0) == "invalid")
    }
    #expect(fake.writes.isEmpty)
}

@Test func writesThatAreIgnoredDoNotCountAsReleased() {
    let fake = FakeSMC.machine(), (service, marker) = helper(fake)
    _ = service.handle("set 40 boost", at: 0)
    service.controller.tick(at: 1)
    fake.ignored = ["Ftst"]
    #expect(service.handle("auto", at: 2) == "releasing" && marker.isSet)
    fake.ignored = []
    service.controller.tick(at: 3)
    #expect(service.handle("status", at: 3) == "auto" && !marker.isSet && fake.value("Ftst") == [0])
}

@Test func anSMCThatStopsAnsweringKeepsTheMarker() {
    let fake = FakeSMC.machine(), (service, marker) = helper(fake)
    _ = service.handle("set 40 boost", at: 0)
    service.controller.tick(at: 1)
    fake.gone = true
    service.controller.tick(at: 2)
    #expect(service.handle("status", at: 2) == "releasing" && marker.isSet)
    fake.gone = false
    service.controller.tick(at: 3)
    #expect(service.handle("status", at: 3) == "auto hot" && !marker.isSet && fake.value("Ftst") == [0])
}

@Test func aHelperThatWasKilledReleasesAtItsNextStart() {
    let fake = FakeSMC.machine(), (service, marker) = helper(fake)
    _ = service.handle("set 40 boost", at: 0)
    service.controller.tick(at: 1)
    let next = Service(Controller(SMCFans(fake.smc()), marker))
    #expect(!next.controller.idle)
    next.controller.tick(at: 0)
    #expect(next.controller.idle && fake.value("Ftst") == [0] && fake.value("F0Md") == [0])
}

@Test func stoppingTriesUntilItWorksOrTheTimeIsUp() {
    let fake = FakeSMC.machine(), (service, marker) = helper(fake)
    _ = service.handle("set 40 boost", at: 0)
    service.controller.tick(at: 1)
    fake.ignored = ["F0Md"]
    var now = 2.0, waits = 0
    service.releaseNow(.sleep, seconds: 5, clock: { now }) { now += 0.1; waits += 1; if waits == 3 { fake.ignored = [] } }
    #expect(service.controller.idle && service.controller.reason == .sleep && waits == 3)
    #expect(service.handle("set 40 boost", at: now) == "taking 40")
    service.controller.tick(at: now)
    fake.ignored = ["F0Md"]
    service.releaseNow(nil, seconds: 5, clock: { now }) { now += 0.1 }
    #expect(!service.controller.idle && marker.isSet)
}

@Test func powerMessages() {
    let wanted: [(UInt32, Service.Power)] = [
        (0xE000_0270, .canSleep), (0xE000_0280, .willSleep), (0xE000_0290, .awake), (0xE000_0300, .awake), (0, .other),
    ]
    for (message, power) in wanted { #expect(Service.power(message) == power) }
}

@Test func onlyRootAndTheConsoleUserMayAsk() {
    #expect(Service.allows(user: 0, console: nil) && Service.allows(user: 501, console: 501))
    #expect(!Service.allows(user: 502, console: 501) && !Service.allows(user: 501, console: nil))
}

@Test func aModeThatCannotBeReadIsNotTakenForReleased() {
    let fake = FakeSMC.machine(), (service, marker) = helper(fake)
    _ = service.handle("set 40 boost", at: 0)
    service.controller.tick(at: 1)
    fake.unreadable = ["F1Md"]
    #expect(service.handle("auto", at: 2) == "releasing" && marker.isSet)
    fake.unreadable = []
    service.controller.tick(at: 3)
    #expect(service.handle("status", at: 3) == "auto" && fake.value("F1Md") == [0])
}
