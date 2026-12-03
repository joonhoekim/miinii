import AppKit
import Testing
@testable import FanControl
@testable import MiiniiUI

private func settings() -> UserDefaults {
    let name = "miinii-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor private final class Helper {
    var replies: [String: String] = [:]
    var running = true
    var asked: [String] = []
    let fake = FakeSMC.machine()
    let defaults = settings()
    lazy var client = FanClient(fans: SMCFans(fake.smc()), defaults: defaults) { [unowned self] line in
        MainActor.assumeIsolated {
            self.asked.append(line)
            guard self.running else { return nil }
            return (self.replies[String(line.split(separator: " ")[0])] ?? "auto").split(separator: " ").map(String.init)
        }
    }
}

// MARK: The client

@MainActor @Test func asksWithThePolicyAndRenews() {
    let h = Helper()
    h.replies = ["set": "taking 40", "renew": "holding 40", "status": "taking 40"]
    h.client.choose(.raised)
    #expect(h.asked == ["set 40 boost"] && h.client.level == .raised)
    #expect(h.client.refresh() == "Taking over the fans…" && h.client.available)
    h.client.renew()
    #expect(h.asked.last == "renew" && h.client.level == .raised)
    h.replies["status"] = "holding 40 boosted"
    #expect(h.client.refresh() == "Hot: full speed")
    h.client.choose(nil)
    #expect(h.asked.last == "auto" && h.client.level == nil)
}

@MainActor @Test func automaticWithNothingHeldAsksNothing() {
    let h = Helper()
    h.client.choose(nil)
    #expect(h.asked.isEmpty)
}

@MainActor @Test func aNewPolicyIsSentAtOnceAndKept() {
    let h = Helper()
    h.replies = ["set": "holding 70"]
    h.client.policy = .release
    #expect(h.asked.isEmpty)
    h.client.choose(.strong)
    h.client.policy = .boost
    #expect(h.asked == ["set 70 release", "set 70 boost"])
    #expect(FanClient(fans: nil, defaults: h.defaults).policy == .boost)
    h.defaults.set("nonsense", forKey: "fanHeat")
    #expect(h.client.policy == .boost)
}

@MainActor @Test(arguments: ["sleep", "lease"]) func afterSleepItAsksAgain(reason: String) {
    let h = Helper()
    h.replies = ["set": "holding 100", "renew": "auto \(reason)"]
    h.client.choose(.full)
    h.client.renew()
    #expect(h.asked == ["set 100 boost", "renew", "set 100 boost"] && h.client.level == .full)
}

@MainActor @Test(arguments: ["auto hot", "auto busy", "auto failed", "auto", "auto nonsense", "invalid"])
func itStopsAskingWhenTheFansAreGivenBack(reply: String) {
    let h = Helper()
    h.replies = ["set": "holding 100", "renew": reply]
    h.client.choose(.full)
    h.client.renew()
    #expect(h.client.level == nil && h.client.refresh() != nil)
    let asked = h.asked.count
    h.client.renew()
    #expect(h.asked.count == asked + 1 && h.client.level == nil)
}

@MainActor @Test func aHelperThatDiesIsNoticed() {
    let h = Helper()
    h.replies = ["set": "holding 100"]
    h.client.choose(.full)
    h.running = false
    h.client.renew()
    #expect(h.client.level == nil && h.client.refresh() == nil && !h.client.available)
}

@MainActor @Test func speedsAreTheFastestFans() {
    let h = Helper()
    #expect(h.client.speeds() == "off")
    h.fake.set("F1Ac", "flt ", FakeSMC.float(4521))
    #expect(h.client.speeds() == "4521 rpm")
    #expect(FanClient(fans: nil, defaults: h.defaults).speeds() == nil)
    #expect(FanClient(fans: SMCFans(FakeSMC().smc()), defaults: h.defaults).speeds() == nil)
}

// MARK: The menu

/// An app bundle, and where its helper would be installed.
private struct Place {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("miinii-\(UUID().uuidString)")
    var bundle: URL { root.appendingPathComponent("it's.app") }
    var helper: URL { bundle.appendingPathComponent("Contents/Helpers/miinii-fand") }
    var script: URL { bundle.appendingPathComponent("Contents/Resources/fand-root.sh") }
    var installed: URL { root.appendingPathComponent("installed") }
    var plist: URL { root.appendingPathComponent("plist") }
    var tool: URL { root.appendingPathComponent("tool") }

    init() throws {
        for (file, text) in [(helper, "helper"), (script, "echo root")] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }
    func install(_ text: String = "helper") throws {
        try text.write(to: installed, atomically: true, encoding: .utf8)
        try "plist".write(to: plist, atomically: true, encoding: .utf8)
    }
    /// Stands in for osascript.
    func tool(_ body: String) throws {
        try "#!/bin/sh\n\(body)\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    }
    @MainActor func installer() -> HelperInstaller {
        HelperInstaller(bundle: bundle, installed: installed.path, plist: plist.path, tool: tool)
    }
}

@MainActor private func titles(_ h: Helper, _ place: Place) -> (menu: [NSMenuItem], fans: [String]) {
    let app = App(defaults: h.defaults, fans: h.client, installer: place.installer())
    let menu = NSMenu()
    app.menuNeedsUpdate(menu)
    let fans = menu.items.first { $0.title.hasPrefix("Fans") }?.submenu
    return (menu.items, fans?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? [])
}

@MainActor @Test func theFansMenuFollowsTheHelper() throws {
    let h = Helper(), place = try Place()
    let levels = ["Automatic", "Gentle", "Linear", "Steps", "Edit Curves…", "Raised  40%", "Strong  70%", "Full  100%", "Other…", "When Hot: Full Speed", "When Hot: Give Back to macOS", "When Hot: Keep the Speed", "Give Back to macOS When Too Hot"]
    h.running = false
    #expect(titles(h, place).fans == ["The fan helper is not installed", "Install Fan Helper…"])
    try place.install()
    #expect(titles(h, place).fans == ["The fan helper is not running", "Reinstall Fan Helper…", "Uninstall Fan Helper…"])
    h.running = true
    #expect(titles(h, place).fans == levels + ["Uninstall Fan Helper…"])
    try place.install("an older helper")
    #expect(titles(h, place).fans == ["The fan helper is another version"] + levels + ["Update Fan Helper…", "Uninstall Fan Helper…"])
    try FileManager.default.removeItem(at: place.plist)
    h.running = false
    #expect(titles(h, place).fans == ["The fan helper is not installed", "Install Fan Helper…"])
    try FileManager.default.removeItem(at: place.helper)
    #expect(titles(h, place).fans == ["The fan helper is not running"])
}

@MainActor @Test func aMachineWithoutFansHasNoFansMenu() throws {
    let h = Helper(), place = try Place()
    h.client = FanClient(fans: SMCFans(FakeSMC().smc()), defaults: h.defaults) { _ in nil }
    #expect(!titles(h, place).menu.contains { $0.title.hasPrefix("Fans") })
}

@MainActor @Test func choosingInTheMenu() throws {
    let h = Helper(), place = try Place()
    h.replies = ["set": "holding 70", "status": "holding 70"]
    let app = App(defaults: h.defaults, fans: h.client, installer: place.installer())
    let menu = NSMenu()
    func pick(_ title: String) throws {
        app.menuNeedsUpdate(menu)
        let all = menu.items.flatMap { [$0] + ($0.submenu?.items ?? []) }
        let item = try #require(all.first { $0.title == title })
        _ = try #require(item.target as? NSObject).perform(item.action!, with: item)
    }
    func state(_ title: String) -> NSControl.StateValue? {
        app.menuNeedsUpdate(menu)
        return menu.items.flatMap { [$0] + ($0.submenu?.items ?? []) }.first { $0.title == title }?.state
    }
    #expect(state("Two Rows, Icons") == .on && state("5 s") == .on && state("Automatic") == .on)
    try pick("One Row"); try pick("10 s"); try pick("Show Network"); try pick("Strong  70%")
    try pick("When Hot: Give Back to macOS")
    #expect(state("One Row") == .on && state("10 s") == .on && state("Show Network") == .off && state("Strong  70%") == .on)
    #expect(h.asked.contains("set 70 release") && state("When Hot: Full Speed") == .off)
    func lastSet() -> String? { h.asked.last { $0.hasPrefix("set") } }
    var asked = 0, answer = NSApplication.ModalResponse.alertSecondButtonReturn
    app.alert = { _ in asked += 1; return answer }
    try pick("Give Back to macOS When Too Hot")
    #expect(asked == 1 && state("Give Back to macOS When Too Hot") == .on && lastSet() == "set 70 release")
    answer = .alertFirstButtonReturn
    try pick("Give Back to macOS When Too Hot")
    #expect(asked == 2 && state("Give Back to macOS When Too Hot") == .off && lastSet() == "set 70 release stay")
    try pick("Give Back to macOS When Too Hot")
    #expect(asked == 2 && state("Give Back to macOS When Too Hot") == .on && lastSet() == "set 70 release")
    try pick("Show Network")
    #expect(state("Show Network") == .on)
    for item in Item.allCases.dropLast() { try pick("Show \(item.title)") }
    try pick("Show Network")
    #expect(state("Show Network") == .on)  // the last one stays
    app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    #expect(h.asked.last == "auto")
}

@MainActor @Test func settingsThatMakeNoSenseAreTheDefaults() throws {
    let h = Helper(), place = try Place()
    h.defaults.set("nonsense", forKey: "style")
    h.defaults.set(-3, forKey: "period")
    h.defaults.set(["nonsense"], forKey: "hidden")
    let items = titles(h, place).menu.flatMap { [$0] + ($0.submenu?.items ?? []) }
    for title in ["Two Rows, Icons", "5 s", "Show CPU"] { #expect(items.first { $0.title == title }?.state == .on) }
}

// MARK: The installer

@MainActor private func run(_ installer: HelperInstaller, _ work: @MainActor (@escaping @MainActor (String?) -> Void) -> Void) async -> String? {
    await withCheckedContinuation { done in work { done.resume(returning: $0) } }
}

@MainActor @Test func theInstallerHandsOverTextNotAPath() async throws {
    let place = try Place(), out = place.root.appendingPathComponent("out")
    // What osascript would run as root, run here as it is.
    try place.tool("for a; do last2=$last; last=$a; done; printf '%s' \"$last\" > '\(place.root.path)/prompt'; eval \"$last2\"")
    try "printf '%s|' \"$@\" > '\(out.path)'".write(to: place.script, atomically: true, encoding: .utf8)
    let installer = place.installer()
    #expect(await run(installer, installer.install) == nil)
    #expect(try String(contentsOf: out, encoding: .utf8) == "install|\(place.helper.path)|\(HelperInstaller.sha256(Data("helper".utf8)))|")
    #expect(try String(contentsOf: place.root.appendingPathComponent("prompt"), encoding: .utf8).contains("install"))
    #expect(await run(installer, installer.uninstall) == nil)
    #expect(try String(contentsOf: out, encoding: .utf8) == "uninstall|" && !installer.busy)
}

@MainActor @Test func theInstallerTellsWhyItFailed() async throws {
    let place = try Place(), installer = place.installer()
    #expect(await run(installer, installer.install) != nil && !installer.busy)  // no osascript
    try place.tool("echo '0:72: execution error: The fan helper changed. (1)' >&2; exit 1")
    #expect(await run(installer, installer.install) == "The fan helper changed.")
    try place.tool("echo '0:72: execution error: User canceled. (-128)' >&2; exit 1")
    #expect(await run(installer, installer.install) == nil)
    try FileManager.default.removeItem(at: place.script)
    #expect(await run(installer, installer.uninstall) != nil && installer.state == nil)
    try FileManager.default.removeItem(at: place.helper)
    #expect(await run(installer, installer.install) != nil)
}

@MainActor @Test func oneChangeAtATime() async throws {
    let place = try Place(), installer = place.installer()
    let runs = place.root.appendingPathComponent("runs")
    try place.tool("echo run >> '\(runs.path)'; sleep 1")
    async let first = run(installer, installer.install)
    while !installer.busy { try await Task.sleep(for: .milliseconds(10)) }
    installer.uninstall { _ in Issue.record("a second change ran") }
    #expect(installer.note(.missing, running: false) == "Changing the fan helper…")
    #expect(await first == nil)
    try await Task.sleep(for: .milliseconds(200))
    #expect(try String(contentsOf: runs, encoding: .utf8) == "run\n")
}
