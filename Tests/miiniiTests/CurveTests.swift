import AppKit
import Testing
@testable import FanControl
@testable import MiiniiUI

private func curve(_ shape: Curve.Shape, _ points: (Int, Int)...) -> Curve? { Curve(shape, points.map { .init($0.0, $0.1) }) }

@Test func curvesThatMakeNoSenseAreRefused() {
    #expect(curve(.line, (40, 0), (110, 100))?.full == true)
    #expect(curve(.line, (65, 0), (90, 99))?.full == false && curve(.line, (65, 0), (90, 0)) != nil)
    #expect(curve(.line, (65, 100)) == nil && Curve(.line, []) == nil)
    #expect(curve(.line, (65, 0), (111, 100)) == nil)
    #expect(curve(.line, (39, 0), (90, 100)) == nil)
    #expect(curve(.line, (65, 50), (70, 40), (90, 100)) == nil)
    #expect(curve(.line, (65, 0), (65, 100)) == nil && curve(.line, (70, 0), (65, 100)) == nil)
    #expect(curve(.line, (65, -1), (90, 100)) == nil && curve(.line, (65, 101), (90, 100)) == nil)
    #expect(Curve(.line, (0..<9).map { .init(50 + $0, 100) }) == nil)
}

@Test func lineAndSteps() {
    let l = curve(.line, (65, 0), (80, 20), (90, 100))!
    #expect([20, 64.9, 65, 72.5, 80, 85, 90, 120].map(l.percent) == [0, 0, 0, 10, 20, 60, 100, 100])
    let s = curve(.steps, (80, 70), (90, 100))!
    #expect([79.9, 80, 89.9, 90, 120].map(s.percent) == [0, 70, 70, 100, 100])
}

@Test func curvesGoOverTheWire() {
    for preset in Preset.defaults { #expect(Wire.parse("curve \(preset.curve.text)\n") == .curve(preset.curve)) }
    let longest = Curve(.steps, (0..<8).map { .init(88 + $0, 100) })!
    #expect(Wire.parse("curve \(longest.text)") == .curve(longest) && longest.text.utf8.count < 200)
    for bad in ["curve", "curve line", "curve line 65:0", "curve bend 65:0,90:100", "curve line 65:0,90:100,", "curve line 65:0,,90:100",
                "curve line 65:0:1,90:100", "curve line 65,90", "curve line a:0,90:100", "curve line 65:0,90:100 x", "curve line 65:0,111:50",
                "curve line 65:0,99999999999999999999:100", "curve line 65.5:0,90:100"] { #expect(Wire.parse(bad) == nil, "\(bad)") }
}

@Test func theShapesAskedFor() {
    let (gentle, linear, steps) = (Preset.defaults[0].curve, Preset.defaults[1].curve, Preset.defaults[2].curve)
    #expect(gentle.start == 80 && linear.start == 80 && gentle.percent(at: 95) < linear.percent(at: 95) && gentle.percent(at: 105) == 100)
    #expect(steps.start == 95 && steps.percent(at: 100) == 70 && steps.percent(at: 105) == 100)
    #expect(Preset.defaults.allSatisfy { $0.curve.full })
}

/// Whatever is dragged, typed, added or removed, it stays a curve the helper takes.
@Test(arguments: 0..<50) func editsStayValid(seed: Int) {
    var preset = Preset.defaults[seed % 3]
    for _ in 0..<300 {
        let i = Int.random(in: -1...8), t = Int.random(in: -20...150), p = Int.random(in: -20...150)
        switch Int.random(in: 0..<4) {
        case 0: _ = preset.add(t, p)
        case 1: _ = preset.remove(i)
        case 2: preset.setShape(.allCases.randomElement()!)
        default: preset.move(i, to: t, p)
        }
        #expect(Curve(preset.shape, preset.points) != nil)
    }
}

@Test func addingAndRemoving() {
    var preset = Preset.defaults[1]
    #expect(preset.add(90, 40) == 1 && preset.points[1] == .init(90, 40) && preset.add(90, 50) == nil && preset.add(105, 100) == nil)
    #expect(preset.add(108, 50) == 3 && preset.points[3] == .init(108, 100))  // never slower than the point before
    #expect(!preset.remove(4) && preset.remove(3) && preset.remove(1) && !preset.remove(0) && preset.points.count == 2)
    #expect(preset.add(50, 30) == 0 && preset.points[0] == .init(50, 0))
    // The last point may be below full speed.
    preset.move(2, to: 120, 60)
    #expect(preset.points[2] == .init(110, 60) && !preset.curve.full)
    #expect(preset.add(111, 70) == nil && preset.add(109, 10) == 2 && preset.points[2] == .init(109, 10))
}

private func settings() -> UserDefaults { UserDefaults(suiteName: "miinii-tests-\(UUID().uuidString)")! }

@MainActor @Test func presetsAreKept() {
    let d = settings(), presets = Presets(d)
    #expect(presets.all == Preset.defaults && presets.duplicate("Gentle") == "Gentle 2" && presets.duplicate("Gentle") == "Gentle 3")
    #expect(presets.rename("Gentle 2", " Mine ") && !presets.rename("Mine", "Steps") && !presets.rename("Mine", "  "))
    var mine = presets["Mine"]!
    mine.move(0, to: 50, 0)
    presets.replace("Mine", mine)
    #expect(presets.remove("Linear") && Presets(d).all == presets.all && Presets(d)["Mine"]?.curve.start == 50)
    presets.restore()
    #expect(presets["Linear"] == Preset.defaults[1] && presets["Mine"]?.curve.start == 50)
    while presets.all.count > 1 { #expect(presets.remove(presets.all[0].name)) }
    #expect(!presets.remove(presets.all[0].name))
}

@MainActor @Test(arguments: ["x", "[]", #"[{"name":"a","shape":"line","points":[{"temperature":65,"percent":50},{"temperature":90,"percent":40}]}]"#])
func presetsThatMakeNoSenseAreTheDefaults(saved: String) {
    let d = settings()
    d.set(Data(saved.utf8), forKey: "fanCurves")
    #expect(Presets(d).all == Preset.defaults)
}

@MainActor private final class Helper {
    var replies: [String: String] = ["curve": "watching", "renew": "watching", "status": "watching", "set": "holding 70"]
    var asked: [String] = []
    var running = true
    let defaults = settings()
    lazy var client = launch()
    /// As the app does when it starts: another client, the same settings.
    func launch() -> FanClient { FanClient(fans: SMCFans(FakeSMC.machine().smc()), defaults: defaults) { [unowned self] line in
        MainActor.assumeIsolated {
            self.asked.append(line)
            guard self.running else { return nil }
            return (self.replies[String(line.split(separator: " ")[0])] ?? "auto").split(separator: " ").map(String.init)
        }
    } }
    func relaunch() { client.pause(); asked = []; client = launch(); client.resume() }
}

@MainActor @Test func theClientFollowsACurve() {
    let h = Helper()
    h.client.follow("no such")
    #expect(h.asked.isEmpty && h.client.curve == nil)
    h.client.follow("Gentle")
    #expect(h.asked == ["curve line 80:0,95:20,105:100"] && h.client.curve == "Gentle" && h.client.refresh() != nil)
    h.client.renew()
    #expect(h.asked.last == "renew" && h.client.curve == "Gentle")
    h.replies["renew"] = "auto sleep"
    h.client.renew()
    #expect(h.asked.last == "curve line 80:0,95:20,105:100" && h.client.curve == "Gentle")
    h.replies["status"] = "holding 37"
    #expect(h.client.refresh()?.contains("37%") == true)
    h.client.choose(.strong)
    #expect(h.asked.last == "set 70 boost" && h.client.curve == nil && h.client.level == .strong)
    h.client.follow("Steps")
    h.client.choose(nil)
    #expect(h.asked.last == "auto" && h.client.curve == nil)
}

@MainActor @Test(arguments: ["auto blind", "auto stalled", "auto busy", "invalid"]) func theClientStopsFollowing(reply: String) {
    let h = Helper()
    h.client.follow("Gentle")
    h.replies["renew"] = reply
    h.client.renew()
    #expect(h.client.curve == nil && h.client.refresh() != nil)
}

@MainActor @Test func theHeatPolicyDoesNotDisturbACurve() {
    let h = Helper()
    h.client.follow("Gentle")
    h.client.policy = .release
    #expect(h.client.curve == "Gentle" && h.asked.count == 1)
}

@MainActor private func event(_ type: NSEvent.EventType, _ at: NSPoint, _ clicks: Int = 1) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                       eventNumber: 0, clickCount: clicks, pressure: 1)!
}

@MainActor @Test func theEditorChangesWhatIsFollowed() {
    let h = Helper(), editor = CurveEditor(h.client.presets, h.client), view = editor.view
    view.frame = NSRect(x: 0, y: 0, width: 520, height: 260)
    h.client.follow("Gentle")
    view.mouseDown(with: event(.leftMouseDown, view.place(95, 20)))
    #expect(view.selected == 1)
    view.mouseDragged(with: event(.leftMouseDragged, view.place(90, 35)))
    #expect(h.asked.count == 1 && h.client.presets["Gentle"] == Preset.defaults[0])
    view.mouseUp(with: event(.leftMouseUp, view.place(90, 35)))
    #expect(h.asked.last == "curve line 80:0,90:35,105:100" && h.client.presets["Gentle"]?.points[1] == .init(90, 35))
    view.mouseDown(with: event(.leftMouseDown, view.place(85, 10), 2))
    view.mouseUp(with: event(.leftMouseUp, view.place(85, 10), 2))
    #expect(h.asked.last == "curve line 80:0,85:10,90:35,105:100")
    view.removeSelected()
    #expect(h.asked.last == "curve line 80:0,90:35,105:100")
    editor.duplicate()
    #expect(editor.name == "Gentle 2" && h.client.curve == "Gentle")
    editor.remove()
    #expect(h.client.curve == "Gentle" && h.client.presets["Gentle 2"] == nil)
}

@MainActor @Test func deletingTheCurveInUseGivesTheFansBack() {
    let h = Helper(), editor = CurveEditor(h.client.presets, h.client)
    h.client.follow("Gentle")
    editor.remove()
    #expect(h.asked.last == "auto" && h.client.curve == nil)
}

@MainActor @Test func anyPercentInRange() {
    let input = PercentInput(50)
    for (typed, value) in [("55", 55), ("5", 10), ("500", 100), ("x", 50)] {
        input.field.stringValue = typed
        #expect(input.value == value)
    }
    #expect(Level(rawValue: 9) == nil && Level(rawValue: 101) == nil && Level(rawValue: 55)?.rawValue == 55)
}

// MARK: Across launches

@MainActor @Test func theChoiceIsKeptAcrossLaunches() {
    let h = Helper()
    h.client.follow("Steps")
    h.client.pause()
    #expect(h.asked.last == "auto" && h.client.curve == nil)
    h.relaunch()
    #expect(h.client.curve == "Steps" && h.asked.contains("curve steps 95:70,105:100"))
    h.client.stays = true
    #expect(h.asked.last == "curve steps 95:70,105:100 stay")
    h.relaunch()
    #expect(h.asked.contains("curve steps 95:70,105:100 stay"))
    h.client.choose(Level(rawValue: 55))
    h.relaunch()
    #expect(h.client.level?.rawValue == 55 && h.client.curve == nil && h.asked.contains("set 55 boost stay"))
    h.client.choose(nil)
    h.relaunch()
    #expect(h.client.level == nil && h.client.curve == nil && h.asked.isEmpty)
}

@MainActor @Test func fansGivenBackAreTakenAgainAtTheNextLaunch() {
    let h = Helper()
    h.client.follow("Gentle")
    h.replies["renew"] = "auto busy"
    h.client.renew()
    #expect(h.client.curve == nil)
    h.relaunch()
    #expect(h.client.curve == "Gentle")
}

@MainActor @Test func itWaitsForAHelperThatStartsLater() {
    let h = Helper()
    h.client.follow("Gentle")
    h.running = false
    h.relaunch()
    #expect(h.client.curve == nil && h.asked == ["status"])
    h.client.retry()
    h.running = true
    h.replies["status"] = "releasing"
    h.client.retry()
    #expect(h.client.curve == nil && !h.asked.contains { $0.hasPrefix("curve") })
    h.replies["status"] = "auto"
    h.client.retry()
    #expect(h.client.curve == "Gentle" && h.asked.last?.hasPrefix("curve") == true)
    let asked = h.asked.count
    h.client.retry()
    #expect(h.asked.count == asked)
}

@MainActor @Test func itDoesNotWaitForever() {
    let h = Helper()
    h.client.follow("Gentle")
    h.running = false
    h.relaunch()
    for _ in 0..<100 { h.client.retry() }
    #expect(h.asked.count < 50)
    h.running = true
    h.client.retry()
    #expect(h.client.curve == nil)
    h.relaunch()
    #expect(h.client.curve == "Gentle")
}

@MainActor @Test func choosingEndsTheWaiting() {
    for way in 0..<3 {
        let h = Helper()
        h.client.follow("Gentle")
        h.running = false
        h.relaunch()
        switch way {
        case 0: h.client.choose(nil)
        case 1: h.client.choose(.strong)
        default: h.client.pause()
        }
        h.running = true
        h.asked = []
        h.client.retry()
        #expect(h.asked.isEmpty && h.client.curve == nil)
    }
}

@MainActor @Test func aRenamedCurveIsStillTheChoice() {
    let h = Helper()
    h.client.follow("Gentle")
    h.running = false
    h.relaunch()
    #expect(h.client.presets.rename("Gentle", "a:b"))
    h.client.curveRenamed("Gentle", "a:b")
    h.running = true
    h.client.retry()
    #expect(h.client.curve == "a:b")
    h.relaunch()
    #expect(h.client.curve == "a:b")
}

@MainActor @Test(arguments: ["", "curve", "curve:", "curve:gone", "fixed:", "fixed:5", "fixed:x", "other:40"])
func aChoiceThatMakesNoSenseIsAutomatic(saved: String) {
    let h = Helper()
    h.defaults.set(saved, forKey: "fanChoice")
    h.client.resume()
    #expect(h.asked.isEmpty && h.client.curve == nil && h.client.level == nil && h.defaults.string(forKey: "fanChoice") == nil)
}
