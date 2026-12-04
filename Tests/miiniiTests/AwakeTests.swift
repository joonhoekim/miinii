import AppKit
import IOKit.pwr_mgt
import Testing
@testable import FanControl
@testable import MiiniiUI

/// Assertions as macOS would hand them out, with a clock that moves only when told.
@MainActor private final class Power {
    var next: IOPMAssertionID = 1
    var refuse = false
    var held: [IOPMAssertionID: Int?] = [:]
    var released: [IOPMAssertionID] = []
    var log: [String] = []
    var clock = Date(timeIntervalSince1970: 1_000_000)
    let defaults: UserDefaults = {
        let name = "miinii-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }()

    lazy var awake = KeepAwake(defaults: defaults, take: { [unowned self] seconds in
        guard !refuse else { return nil }
        defer { next += 1 }
        held[next] = seconds
        log.append("take \(next)")
        return next
    }, release: { [unowned self] id in
        #expect(held.removeValue(forKey: id) != nil, "released once, and only what was taken")
        released.append(id)
        log.append("release \(id)")
    }, now: { [unowned self] in clock })
}

@MainActor @Test func everyChangeIsToldOnce() {
    let p = Power()
    var told = 0
    p.awake.changed = { told += 1 }
    p.awake.stop()
    #expect(told == 0, "nothing was held")
    p.awake.keep(minutes: 60)
    p.awake.keep(minutes: 180)
    #expect(told == 2 && p.awake.holding)
    p.clock += 3 * 3600
    p.awake.expire()
    #expect(told == 3 && !p.awake.holding)
    p.refuse = true
    p.awake.keep(minutes: 60)
    #expect(told == 3)
}

@MainActor @Test func forMinutesItEndsByItselfAlsoWhereTheAppDoesNot() {
    let p = Power()
    #expect(p.awake.keep(minutes: 60))
    #expect(p.held == [1: 3600] && p.awake.on)
    #expect(p.awake.until == p.clock.addingTimeInterval(3600))
    p.clock += 3599
    #expect(p.awake.on)
    p.clock += 1
    #expect(!p.awake.on && p.held.isEmpty && p.awake.until == nil)
}

@MainActor @Test func untilTurnedOffHasNoEnd() {
    let p = Power()
    p.awake.keep(minutes: nil)
    p.clock += 86400 * 30
    #expect(p.awake.on && p.held == [1: Int?.none] && p.awake.until == nil)
    p.awake.stop()
    #expect(!p.awake.on && p.released == [1])
}

@MainActor @Test func anotherChoiceTakesTheNewOneBeforeLettingGo() {
    let p = Power()
    p.awake.keep(minutes: 60)
    p.awake.keep(minutes: 180)
    #expect(p.held == [2: 10800] && p.log == ["take 1", "take 2", "release 1"])
}

@MainActor @Test func refusedItKeepsWhatWasHeld() {
    let p = Power()
    p.awake.keep(minutes: 60)
    p.refuse = true
    #expect(!p.awake.keep(minutes: nil))
    #expect(p.awake.on && p.held == [1: 3600] && p.awake.until != nil)
}

@MainActor @Test func minutesAreKeptInRange() {
    let p = Power()
    p.awake.keep(minutes: 0)
    #expect(p.held[1] == 60)
    p.awake.keep(minutes: 100_000)
    #expect(p.held[2] == KeepAwake.minutes.upperBound * 60)
}

@Test(arguments: [("30", 30), (" 90 ", 90), ("1", 1), ("1440", 1440), ("0", nil), ("1441", nil), ("-5", nil),
                  ("", nil), ("1.5", nil), ("abc", nil)] as [(String, Int?)])
@MainActor func typedMinutes(text: String, minutes: Int?) {
    #expect(KeepAwake.minutes(text) == minutes)
}

@MainActor @Test func theMenuChoosesAndTypes() throws {
    let p = Power()
    let app = App(defaults: p.defaults, fans: FanClient(fans: nil, defaults: p.defaults) { _ in nil },
                  installer: HelperInstaller(), awake: p.awake)
    func submenu() throws -> NSMenu {
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let item = try #require(menu.items.first { $0.title == "Keep Screen On" })
        return try #require(item.submenu)
    }
    func choose(_ title: String) throws {
        let entry = try #require(try submenu().items.first { $0.title == title })
        _ = (entry.target as? NSObject)?.perform(entry.action, with: entry)
    }
    #expect(try submenu().items.map(\.title) == ["Off", "1 Hour", "3 Hours", "For Minutes…", "Until Turned Off"])
    try choose("3 Hours")
    #expect(p.held.values.first == 10800)
    #expect(try submenu().items.first?.title.hasPrefix("Until ") == true)
    try choose("Until Turned Off")
    #expect(p.held.values.first == Int??.some(nil) && p.awake.until == nil)
    #expect(try submenu().items.first?.title == "Until turned off")
    try choose("Off")
    #expect(!p.awake.on)

    var shown: [String] = []
    app.alert = { alert in
        shown.append(alert.messageText)
        (alert.accessoryView as? NSTextField)?.stringValue = shown.count == 1 ? "45" : "nope"
        return .alertFirstButtonReturn
    }
    try choose("For Minutes…")
    #expect(p.held.values.first == 2700 && p.defaults.integer(forKey: KeepAwake.lastMinutesKey) == 45)
    #expect(p.awake.lastMinutes == 45)
    try choose("For Minutes…")
    #expect(shown == ["Keep the screen on", "Keep the screen on", "Not a number of minutes"])
    #expect(p.held.values.first == 2700, "nothing changes for what is not a number")
}
