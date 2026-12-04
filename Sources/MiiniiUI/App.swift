import AppKit
import FanControl
import SMCKit

@MainActor
public final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let periods = [1, 2, 5, 10]

    private let sampler = Sampler()
    let defaults: UserDefaults
    let login: (any LoginItem)?
    /// These are replaced in tests, where nothing may open.
    var popUp: @MainActor (NSMenu, NSView) -> Void = { _ = $0.popUp(positioning: nil, at: NSPoint(x: 0, y: $1.bounds.maxY + 4), in: $1) }
    var present: @MainActor (NSWindow) -> Void = { NSApp.activate(); $0.makeKeyAndOrderFront(nil); $0.orderFrontRegardless() }
    private var window: NSWindow?
    var alert: @MainActor (NSAlert) -> NSApplication.ModalResponse = { NSApp.activate(); return $0.runModal() }
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var shown: (cells: [Cell], style: Style, height: CGFloat, scale: CGFloat, awake: Bool)?
    private var sample = Sample()
    private var asleep = false
    private let fans: FanClient
    private let installer: HelperInstaller
    private lazy var editor = CurveEditor(fans.presets, fans)
    let awake: KeepAwake

    public override convenience init() {
        self.init(defaults: .standard, fans: FanClient(), installer: HelperInstaller(), login: MainLoginItem.current())
    }

    init(defaults: UserDefaults, fans: FanClient, installer: HelperInstaller, login: (any LoginItem)? = nil,
         awake: KeepAwake? = nil) {
        self.login = login
        self.defaults = defaults
        self.fans = fans
        self.installer = installer
        self.awake = awake ?? KeepAwake(defaults: defaults)
        super.init()
        self.awake.changed = { [weak self] in self?.render() }
    }

    private var period: Int {
        let saved = defaults.integer(forKey: "period")
        return Self.periods.contains(saved) ? saved : 5
    }

    private var style: Style { defaults.string(forKey: "style").flatMap(Style.init) ?? .grid }

    private var hidden: Set<Item> {
        get { Set((defaults.stringArray(forKey: "hidden") ?? []).compactMap(Item.init)) }
        set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: "hidden") }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        statusItem.autosaveName = "miinii"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        tick()
        schedule()
        fans.resume()
        // Not before the app has finished launching, as it waits for the answer.
        if shouldAskAboutLogin { DispatchQueue.main.async { self.askAboutLogin() } }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard !asleep else { return }
        let timer = Timer(timeInterval: TimeInterval(period), target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = TimeInterval(period) / 5
        // Common modes, so the values keep moving while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick() {
        sample = sampler.sample()
        render()
    }

    private func render() {
        // One image serves every display, so it fits the lowest menu bar.
        guard let statusItem else { return }
        let bar = NSScreen.screens.map { max($0.safeAreaInsets.top, NSStatusBar.system.thickness) }.min() ?? 22
        let style = self.style
        let now = (cells: cells(sample, showing: Set(Item.allCases).subtracting(hidden)), style: style,
                   height: Drawing.height(bar: bar, style: style),
                   scale: NSScreen.screens.map(\.backingScaleFactor).max() ?? 2, awake: awake.holding)
        if let shown, shown == now { return }
        shown = now
        let image = Drawing.image(now.cells, style: style, height: now.height, scale: now.scale, awake: now.awake)
        statusItem.button?.setAccessibilityLabel(now.awake ? "miinii, keeping the screen on" : "miinii")
        statusItem.button?.imageScaling = .scaleNone
        statusItem.button?.image = image
        if statusItem.length != image.size.width { statusItem.length = image.size.width }
    }

    @objc private func screensChanged() { render() }
    @objc private func screensSlept() { asleep = true; schedule() }
    @objc private func screensWoke() { asleep = false; awake.expire(); schedule() }

    // MARK: Menu

    /// Opened again while it runs: the way to the menu where macOS hides the item for lack of room. A
    /// window, as a menu that opens by itself closes as soon as another app comes to the front.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard sender.modalWindow == nil else { return true }
        let window = self.window ?? reopenWindow()
        self.window = window
        present(window)
        return false
    }

    func reopenWindow() -> NSWindow {
        let text = NSTextField(wrappingLabelWithString:
            "miinii is running in the menu bar. Where there is no room for it, macOS hides it: remove other items, "
            + "or show fewer values or a narrower layout from its menu.")
        text.preferredMaxLayoutWidth = 320
        let button = NSButton(title: "Show Menu", target: self, action: #selector(showMenu(_:)))
        button.keyEquivalent = "\r"
        let stack = NSStackView(views: [text, button])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "miinii"
        window.isReleasedWhenClosed = false
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        window.center()
        return window
    }

    @objc func showMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.delegate = self
        popUp(menu, sender)
    }

    private func details() -> [String] {
        func size(_ bytes: UInt64, _ style: ByteCountFormatter.CountStyle) -> String {
            ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: style)
        }
        let cpu = [sample.cpu.map { String(format: "%.0f%%", $0) }, sample.temperature.map { String(format: "%.1f °C", $0) }]
        return [
            "CPU  " + cpu.compactMap { $0 }.joined(separator: "  "),
            "Memory  \(size(sample.memoryUsed, .memory)) of \(size(sample.memoryTotal, .memory))",
            "SSD  \(size(sample.diskFree, .file)) free of \(size(sample.diskTotal, .file))",
            "Network  ↑ \(longRate(sample.up ?? 0))  ↓ \(longRate(sample.down ?? 0))",
        ]
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for line in details() {
            let item = menu.addItem(withTitle: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
        }
        menu.addItem(.separator())
        add(to: menu, "Open Activity Monitor", #selector(openMonitor))
        menu.addItem(.separator())
        let hidden = self.hidden
        for item in Item.allCases {
            let entry = add(to: menu, "Show \(item.title)", #selector(toggle(_:)))
            entry.representedObject = item.rawValue
            entry.state = hidden.contains(item) ? .off : .on
        }
        let layout = menu.addItem(withTitle: "Layout", action: nil, keyEquivalent: "")
        let styles = NSMenu()
        for style in Style.allCases {
            let entry = add(to: styles, style.title, #selector(chooseStyle(_:)))
            entry.representedObject = style.rawValue
            entry.state = style == self.style ? .on : .off
        }
        layout.submenu = styles
        let interval = menu.addItem(withTitle: "Update Every", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for seconds in Self.periods {
            let entry = add(to: choices, "\(seconds) s", #selector(choosePeriod(_:)))
            entry.tag = seconds
            entry.state = seconds == period ? .on : .off
        }
        interval.submenu = choices
        menu.addItem(.separator())
        addFans(to: menu)
        addAwake(to: menu)
        addLogin(to: menu)
        menu.addItem(withTitle: "Quit miinii", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult
    func add(to menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let item = (sender.representedObject as? String).flatMap(Item.init) else { return }
        let next = hidden.symmetricDifference([item])
        // With every item hidden there would be nothing to click.
        guard next.count < Item.allCases.count else { return NSSound.beep() }
        hidden = next
        render()
    }

    @objc private func chooseStyle(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject, forKey: "style")
        render()
    }

    @objc private func choosePeriod(_ sender: NSMenuItem) {
        defaults.set(sender.tag, forKey: "period")
        schedule()
    }

    /// Nothing where the machine has no fans.
    private func addFans(to menu: NSMenu) {
        guard let speeds = fans.speeds() else { return }
        let item = menu.addItem(withTitle: "Fans  \(speeds)", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        let note = fans.refresh()
        let state = installer.state
        if let note = installer.note(state, running: fans.available) ?? note {
            choices.addItem(withTitle: note, action: nil, keyEquivalent: "").isEnabled = false
        }
        if fans.available {
            let entry = add(to: choices, "Automatic", #selector(chooseFans(_:)))
            entry.state = fans.level == nil && fans.curve == nil ? .on : .off
            choices.addItem(.separator())
            for preset in fans.presets.all {
                let entry = add(to: choices, preset.name, #selector(chooseCurve(_:)))
                entry.representedObject = preset.name
                entry.state = fans.curve == preset.name ? .on : .off
            }
            add(to: choices, "Edit Curves…", #selector(editCurves))
            choices.addItem(.separator())
            for level in Level.presets {
                let entry = add(to: choices, "\(level.title)  \(level.rawValue)%", #selector(chooseFans(_:)))
                entry.tag = level.rawValue
                entry.state = fans.level == level ? .on : .off
            }
            let own = fans.level.flatMap { Level.presets.contains($0) ? nil : $0 }
            let other = add(to: choices, own.map { "Other  \($0.rawValue)%…" } ?? "Other…", #selector(chooseOther))
            other.state = own == nil ? .off : .on
        }
        if fans.available {
            choices.addItem(.separator())
            for policy in HeatPolicy.allCases.reversed() {
                let entry = add(to: choices, policy.title, #selector(chooseHeatPolicy(_:)))
                entry.representedObject = policy.rawValue
                entry.state = fans.policy == policy ? .on : .off
            }
            add(to: choices, "Give Back to macOS When Too Hot", #selector(toggleGiveBack)).state = fans.stays ? .off : .on
        }
        if let state, !installer.busy {
            if choices.numberOfItems > 0 { choices.addItem(.separator()) }
            switch state {
            case .missing: add(to: choices, "Install Fan Helper…", #selector(installHelper))
            case .outdated: add(to: choices, "Update Fan Helper…", #selector(installHelper))
            case .current where !fans.available: add(to: choices, "Reinstall Fan Helper…", #selector(installHelper))
            case .current: break
            }
            if state != .missing { add(to: choices, "Uninstall Fan Helper…", #selector(uninstallHelper)) }
        }
        item.submenu = choices
        menu.addItem(.separator())
    }

    @objc private func chooseFans(_ sender: NSMenuItem) { fans.choose(Level(rawValue: sender.tag)) }

    @objc private func chooseCurve(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { fans.follow(name) }
    }

    @objc private func editCurves() { editor.open() }

    @objc private func chooseOther() {
        let alert = NSAlert()
        alert.messageText = "Fan speed"
        alert.informativeText = "\(Level.fixed.lowerBound)–\(Level.fixed.upperBound) percent of the fans' range."
        let input = PercentInput(fans.level?.rawValue ?? 50)
        alert.accessoryView = input
        alert.addButton(withTitle: "Set")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { fans.choose(Level(rawValue: input.value)) }
    }

    @objc private func chooseHeatPolicy(_ sender: NSMenuItem) {
        if let policy = (sender.representedObject as? String).flatMap(HeatPolicy.init) { fans.policy = policy }
    }

    @objc private func toggleGiveBack() {
        if fans.stays { return fans.stays = false }
        guard ask("Keep the fans even when too hot?", """
            Curves that end below full speed, Keep the Speed and Full Speed then hold the fans however hot the chip \
            gets, and macOS does not manage the temperature. Only When Hot: Give Back to macOS still gives them back.
            """, button: "Keep the Fans") else { return }
        fans.stays = true
    }

    @objc private func installHelper() {
        guard ask("Install the fan helper?", """
            Setting the fans needs a small background program that runs as root. It is installed in \
            \(HelperInstaller.directory) and started by launchd, and can be removed from this menu.

            While it holds the fans, macOS does not manage the temperature. The helper gives them back when \
            miinii quits, before sleep and when it gets too hot. Do not use it with another fan control program.
            """, button: "Install") else { return }
        run { self.installer.install($0) }
    }

    @objc private func uninstallHelper() {
        guard ask("Remove the fan helper?", "The fans go back to macOS and can no longer be set from miinii.",
                  button: "Remove") else { return }
        run { self.installer.uninstall($0) }
    }

    private func run(_ work: (@escaping @MainActor (String?) -> Void) -> Void) {
        fans.pause()
        work { failure in
            self.fans.resume()
            guard let failure else { return }
            self.warn("The fan helper could not be changed", failure)
        }
    }

    func warn(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        _ = self.alert(alert)
    }

    func ask(_ title: String, _ text: String, button: String, cancel: String = "Cancel") -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: cancel)
        return self.alert(alert) == .alertFirstButtonReturn
    }

    public func applicationWillTerminate(_ notification: Notification) { fans.pause(); awake.stop() }

    @objc private func openMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}

/// A slider and a number that say the same.
@MainActor
final class PercentInput: NSView {
    let slider = NSSlider(), field = NSTextField()

    init(_ percent: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        slider.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        slider.minValue = Double(Level.fixed.lowerBound)
        slider.maxValue = Double(Level.fixed.upperBound)
        slider.integerValue = percent
        slider.target = self
        slider.action = #selector(slid)
        field.frame = NSRect(x: 208, y: 0, width: 52, height: 24)
        field.alignment = .right
        field.integerValue = percent
        field.target = self
        field.action = #selector(typed)
        addSubview(slider)
        addSubview(field)
    }

    required init?(coder: NSCoder) { nil }

    /// The number, also where it is still being typed.
    var value: Int { min(max(Int(field.stringValue) ?? slider.integerValue, Level.fixed.lowerBound), Level.fixed.upperBound) }

    @objc private func slid() { field.integerValue = slider.integerValue }
    @objc private func typed() { slider.integerValue = value; field.integerValue = value }
}
