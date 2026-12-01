import AppKit
import ServiceManagement
import Testing
@testable import FanControl
@testable import MiiniiUI

@MainActor private final class FakeLogin: LoginItem {
    struct Refused: Error {}
    var reads = 0
    private var now = SMAppService.Status.notRegistered
    var status: SMAppService.Status {
        get { reads += 1; return now }
        set { now = newValue }
    }
    var next = SMAppService.Status.enabled
    var fails = false, opened = 0, registered = 0, unregistered = 0
    func register() throws {
        registered += 1
        status = next
        if fails { throw Refused() }
    }
    func unregister() throws {
        unregistered += 1
        if fails { throw Refused() }
        status = .notRegistered
    }
    func openSettings() { opened += 1 }
}

@MainActor private final class Rig {
    let login = FakeLogin()
    let defaults = UserDefaults(suiteName: "miinii-tests-\(UUID().uuidString)")!
    var alerts: [String] = []
    var answer = NSApplication.ModalResponse.alertFirstButtonReturn
    lazy var app: App = {
        let app = App(defaults: defaults, fans: FanClient(fans: nil, defaults: defaults) { _ in nil }, installer: HelperInstaller(), login: login)
        app.alert = { [unowned self] in self.alerts.append($0.messageText); return self.answer }
        return app
    }()
    var item: NSMenuItem? {
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        return menu.items.first { $0.title.hasPrefix("Open at Login") }
    }
}

@MainActor @Test func theMenuShowsWhatMacOSSays() {
    let r = Rig()
    for (status, state) in [(SMAppService.Status.notRegistered, NSControl.StateValue.off), (.enabled, .on), (.requiresApproval, .mixed), (.notFound, .off)] {
        r.login.status = status
        #expect(r.item?.state == state)
    }
}

@MainActor @Test func theMenuSwitchesItOnAndOff() {
    let r = Rig()
    r.app.toggleLogin()
    #expect(r.login.registered == 1 && r.item?.state == .on)
    r.app.toggleLogin()
    #expect(r.login.unregistered == 1 && r.item?.state == .off && r.alerts.isEmpty && r.login.opened == 0)
    r.login.status = .notFound  // what an app that was never registered may be
    r.app.toggleLogin()
    #expect(r.login.registered == 2 && r.item?.state == .on)
}

@MainActor @Test func whatWasSwitchedOffInSettingsIsSwitchedOnThere() {
    let r = Rig()
    r.login.status = .requiresApproval
    r.app.toggleLogin()
    #expect(r.login.opened == 1 && r.login.registered == 0 && r.login.unregistered == 0)
    r.login.status = .notRegistered
    r.login.next = .requiresApproval
    r.login.fails = true
    r.app.toggleLogin()
    #expect(r.login.opened == 2 && r.alerts.isEmpty)
}

@MainActor @Test func aFailureIsTold() {
    let r = Rig()
    r.login.fails = true
    r.login.next = .notRegistered
    r.app.toggleLogin()
    #expect(r.alerts == ["Open at Login could not be changed"] && r.item?.state == .off)
    r.login.status = .enabled
    r.app.toggleLogin()
    #expect(r.alerts.count == 2 && r.item?.state == .on)
}

@MainActor @Test func itAsksOnce() {
    let r = Rig()
    r.app.askAboutLogin()
    r.app.toggleLogin()
    r.app.askAboutLogin()
    #expect(r.alerts == ["Open miinii at login?"] && r.login.registered == 1 && r.login.unregistered == 1)
}

@MainActor @Test func notNowIsRemembered() {
    let r = Rig()
    r.answer = .alertSecondButtonReturn
    r.app.askAboutLogin()
    #expect(r.alerts.count == 1 && r.login.registered == 0 && !r.app.shouldAskAboutLogin)
    r.app.askAboutLogin()
    #expect(r.alerts.count == 1)
}

@MainActor @Test func itDoesNotAskWhatIsDecided() {
    for status in [SMAppService.Status.enabled, .requiresApproval] {
        let r = Rig()
        r.login.status = status
        r.app.askAboutLogin()
        #expect(r.alerts.isEmpty)
    }
    let r = Rig()
    r.app.toggleLogin()
    r.app.toggleLogin()
    #expect(!r.app.shouldAskAboutLogin)
}

@MainActor @Test func withoutABundleThereIsNothingToSwitch() {
    let d = UserDefaults(suiteName: "miinii-tests-\(UUID().uuidString)")!
    let app = App(defaults: d, fans: FanClient(fans: nil, defaults: d) { _ in nil }, installer: HelperInstaller())
    let menu = NSMenu()
    app.menuNeedsUpdate(menu)
    #expect(!menu.items.contains { $0.title.hasPrefix("Open at Login") } && !app.shouldAskAboutLogin && MainLoginItem.current() == nil)
}

@MainActor @Test func anUnansweredQuestionIsAskedAgain() {
    let r = Rig()
    var askedBefore: Bool?
    r.app.alert = { _ in
        askedBefore = r.defaults.bool(forKey: App.askedKey)
        return .alertSecondButtonReturn
    }
    r.app.askAboutLogin()
    #expect(askedBefore == false && r.defaults.bool(forKey: App.askedKey))
}

@MainActor @Test func notNowCanBeChangedWhereTheQuestionSays() {
    let r = Rig()
    var text = ""
    r.app.alert = { text = $0.informativeText; return .alertSecondButtonReturn }
    r.app.askAboutLogin()
    #expect(r.item.map { text.contains($0.title) } == true)
    r.app.toggleLogin()
    #expect(r.item?.state == .on)
}

@MainActor @Test func openingTheAppAgainLeadsToTheMenu() throws {
    let r = Rig()
    var windows: [NSWindow] = [], menus: [NSMenu] = []
    r.app.present = { windows.append($0) }
    r.app.popUp = { menu, _ in menus.append(menu) }
    for _ in 0..<2 { #expect(!r.app.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)) }
    try #require(windows.count == 2)
    #expect(windows[0] === windows[1] && menus.isEmpty)
    let button = try #require(windows[0].contentView?.subviews.compactMap { $0 as? NSButton }.first)
    button.performClick(nil)
    let menu = try #require(menus.first)
    menu.delegate?.menuNeedsUpdate?(menu)
    #expect(menu.items.contains { $0.title == "Open at Login" } && menu.items.last?.title == "Quit miinii")
}

@MainActor @Test func theStatusIsReadAtEveryLaunch() {
    let r = Rig()
    r.defaults.set(true, forKey: App.askedKey)
    #expect(!r.app.shouldAskAboutLogin && r.login.reads > 0)
}
