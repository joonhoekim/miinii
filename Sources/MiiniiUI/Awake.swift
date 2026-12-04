import AppKit
import IOKit.pwr_mgt

/// Holds a power assertion that keeps the display, and with it the Mac, from sleeping while idle. With the display
/// on, the screen saver does not start and the screen is not locked. Sleeping by hand or closing the lid still sleeps.
@MainActor
final class KeepAwake {
    static let minutes = 1...1440
    static let lastMinutesKey = "awakeMinutes"

    /// Takes an assertion that ends by itself after the seconds given, if any. Nil where it was not taken.
    typealias Take = @MainActor (_ seconds: Int?) -> IOPMAssertionID?

    private let take: Take
    private let release: @MainActor (IOPMAssertionID) -> Void
    private let now: @MainActor () -> Date
    private let defaults: UserDefaults
    private var held: IOPMAssertionID?
    private var timer: Timer?
    /// When it ends; nil while it is held until turned off.
    private(set) var until: Date?
    /// After it is taken or let go, also by itself.
    var changed: @MainActor () -> Void = {}

    init(defaults: UserDefaults, take: @escaping Take = KeepAwake.assert,
         release: @escaping @MainActor (IOPMAssertionID) -> Void = { IOPMAssertionRelease($0) }, now: @escaping @MainActor () -> Date = Date.init) {
        self.defaults = defaults
        self.take = take
        self.release = release
        self.now = now
    }

    var on: Bool {
        expire()
        return holding
    }

    /// Without looking at the clock, for drawing: what ends is let go by the timer, or on waking.
    var holding: Bool { held != nil }

    /// The minutes last typed, for the next time.
    var lastMinutes: Int {
        let saved = defaults.integer(forKey: Self.lastMinutesKey)
        return Self.minutes.contains(saved) ? saved : 30
    }

    /// For nil minutes, until turned off. False where macOS did not take it, and what was held before is kept.
    @discardableResult
    func keep(minutes: Int?) -> Bool {
        let minutes = minutes.map { min(max($0, Self.minutes.lowerBound), Self.minutes.upperBound) }
        // The new one first, so that the display may not sleep in between.
        guard let next = take(minutes.map { $0 * 60 }) else { return false }
        letGo()
        held = next
        until = minutes.map { now().addingTimeInterval(TimeInterval($0 * 60)) }
        defer { changed() }
        if let until {
            let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.expire() }
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return true
    }

    func stop() {
        if letGo() { changed() }
    }

    /// Whether anything was held.
    @discardableResult
    private func letGo() -> Bool {
        timer?.invalidate()
        timer = nil
        guard let held else { return false }
        release(held)
        self.held = nil
        until = nil
        return true
    }

    /// Also on waking: neither the timer nor the assertion's own timeout may count the time asleep.
    func expire() {
        if let until, now() >= until { stop() }
    }

    /// Minutes from what was typed, or nil where it is not a number in range.
    static func minutes(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces)).flatMap { minutes.contains($0) ? $0 : nil }
    }

    /// Released by macOS also when the app ends, however it ends.
    nonisolated static func assert(seconds: Int?) -> IOPMAssertionID? {
        var properties: [String: Any] = [
            kIOPMAssertionTypeKey: kIOPMAssertionTypePreventUserIdleDisplaySleep,
            kIOPMAssertionNameKey: "miinii: Keep Screen On",
            kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
        ]
        if let seconds {
            properties[kIOPMAssertionTimeoutKey] = seconds
            properties[kIOPMAssertionTimeoutActionKey] = kIOPMAssertionTimeoutActionRelease
        }
        var id = IOPMAssertionID(0)
        return IOPMAssertionCreateWithProperties(properties as CFDictionary, &id) == kIOReturnSuccess ? id : nil
    }
}

extension App {
    private static let awakeChoices = [60, 180]

    func addAwake(to menu: NSMenu) {
        let on = awake.on
        let until = awake.until
        let item = menu.addItem(withTitle: "Keep Screen On", action: nil, keyEquivalent: "")
        item.state = on ? .on : .off
        let choices = NSMenu()
        if on {
            let note = until.map { "Until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Until turned off"
            choices.addItem(withTitle: note, action: nil, keyEquivalent: "").isEnabled = false
            choices.addItem(.separator())
        }
        add(to: choices, "Off", #selector(chooseAwake(_:))).state = on ? .off : .on
        for minutes in Self.awakeChoices {
            let entry = add(to: choices, Self.span(minutes), #selector(chooseAwake(_:)))
            entry.tag = minutes
        }
        add(to: choices, "For Minutes…", #selector(chooseAwakeMinutes))
        add(to: choices, "Until Turned Off", #selector(chooseAwake(_:))).tag = -1
        item.submenu = choices
        menu.addItem(.separator())
    }

    static func span(_ minutes: Int) -> String {
        minutes % 60 == 0 ? (minutes == 60 ? "1 Hour" : "\(minutes / 60) Hours") : "\(minutes) Minutes"
    }

    /// The tag is minutes, 0 for off and -1 for until turned off.
    @objc func chooseAwake(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: awake.stop()
        case let minutes: keepAwake(minutes: minutes < 0 ? nil : minutes)
        }
    }

    @objc func chooseAwakeMinutes() {
        let alert = NSAlert()
        alert.messageText = "Keep the screen on"
        alert.informativeText = "For how many minutes, \(KeepAwake.minutes.lowerBound)–\(KeepAwake.minutes.upperBound)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 24))
        field.alignment = .right
        field.integerValue = awake.lastMinutes
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Keep On")
        alert.addButton(withTitle: "Cancel")
        guard self.alert(alert) == .alertFirstButtonReturn else { return }
        guard let minutes = KeepAwake.minutes(field.stringValue) else {
            return warn("Not a number of minutes", "Type a whole number from \(KeepAwake.minutes.lowerBound) to \(KeepAwake.minutes.upperBound).")
        }
        defaults.set(minutes, forKey: KeepAwake.lastMinutesKey)
        keepAwake(minutes: minutes)
    }

    private func keepAwake(minutes: Int?) {
        if !awake.keep(minutes: minutes) { warn("The screen could not be kept on", "macOS did not allow it.") }
    }
}
