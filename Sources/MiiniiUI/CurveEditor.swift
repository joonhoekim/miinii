import AppKit
import FanControl

/// The points of a preset: drag to move, double-click to add, Delete to remove.
@MainActor
final class CurveView: NSView {
    var preset = Preset.defaults[0] { didSet { needsDisplay = true } }
    var temperature: Double? { didSet { if temperature != oldValue { needsDisplay = true } } }
    var selected: Int? { didSet { needsDisplay = true; onSelect?() } }
    /// While dragging, and once something is decided.
    var onChange: ((_ final: Bool) -> Void)?
    var onSelect: (() -> Void)?
    private var dragging: Int?
    private let temperatures = 35.0...120.0

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    var area: NSRect { NSRect(x: 38, y: 24, width: bounds.width - 54, height: bounds.height - 36) }

    func place(_ t: Double, _ p: Double) -> NSPoint {
        let width = temperatures.upperBound - temperatures.lowerBound
        return NSPoint(x: area.minX + (t - temperatures.lowerBound) / width * area.width, y: area.minY + p / 100 * area.height)
    }

    func value(_ at: NSPoint) -> (t: Int, p: Int) {
        let width = temperatures.upperBound - temperatures.lowerBound
        let t = temperatures.lowerBound + (at.x - area.minX) / area.width * width
        return (Int(t.rounded()), Int(((at.y - area.minY) / area.height * 100).rounded()))
    }

    private func hit(_ at: NSPoint) -> Int? {
        preset.points.indices.first { i in
            let p = preset.points[i], c = place(Double(p.temperature), Double(p.percent))
            return hypot(c.x - at.x, c.y - at.y) < 10
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let at = convert(event.locationInWindow, from: nil)
        dragging = hit(at)
        if dragging == nil, event.clickCount == 2 {
            let v = value(at)
            if let i = preset.add(v.t, v.p) {
                dragging = i
                onChange?(false)
            } else { NSSound.beep() }
        }
        selected = dragging
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragging else { return }
        let v = value(convert(event.locationInWindow, from: nil))
        preset.move(dragging, to: v.t, v.p)
        onChange?(false)
        onSelect?()
    }

    override func mouseUp(with event: NSEvent) {
        if dragging != nil { onChange?(true) }
        dragging = nil
    }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 51 || event.keyCode == 117 else { return super.keyDown(with: event) }
        removeSelected()
    }

    func removeSelected() {
        guard let i = selected, preset.remove(i) else { return NSSound.beep() }
        selected = nil
        onChange?(true)
    }

    override func draw(_ dirty: NSRect) {
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                                    .foregroundColor: NSColor.secondaryLabelColor]
        for t in stride(from: 40, through: 110, by: 10) {
            let x = place(Double(t), 0).x
            NSColor.separatorColor.setStroke()  // drawing text changes it
            NSBezierPath.strokeLine(from: NSPoint(x: x, y: area.minY), to: NSPoint(x: x, y: area.maxY))
            ("\(t)°" as NSString).draw(at: NSPoint(x: x - 9, y: area.minY - 18), withAttributes: small)
        }
        for p in stride(from: 0, through: 100, by: 25) {
            let y = place(0, Double(p)).y
            NSColor.separatorColor.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: area.minX, y: y), to: NSPoint(x: area.maxX, y: y))
            let text = "\(p)%" as NSString, size = text.size(withAttributes: small)
            text.draw(at: NSPoint(x: area.minX - size.width - 6, y: y - size.height / 2), withAttributes: small)
        }
        let points = preset.points
        let line = NSBezierPath()
        line.lineWidth = 2
        line.move(to: place(Double(points[0].temperature), Double(points[0].percent)))
        for (a, b) in zip(points, points.dropFirst()) {
            if preset.shape == .steps { line.line(to: place(Double(b.temperature), Double(a.percent))) }
            line.line(to: place(Double(b.temperature), Double(b.percent)))
        }
        // One that ends below full speed goes back to macOS once it is too hot.
        let end = preset.curve.full ? temperatures.upperBound : Controller.tooHot
        line.line(to: place(end, Double(points[points.count - 1].percent)))
        NSColor.controlAccentColor.setStroke()
        line.stroke()
        if !preset.curve.full {
            let back = NSBezierPath()
            back.setLineDash([4, 4], count: 2, phase: 0)
            back.move(to: place(end, 0))
            back.line(to: place(end, 100))
            NSColor.tertiaryLabelColor.setStroke()
            back.stroke()
            ("macOS" as NSString).draw(at: NSPoint(x: place(end, 0).x + 4, y: area.maxY - 16), withAttributes: small)
        }
        // Left of the first point macOS has the fans.
        let first = place(Double(points[0].temperature), 0)
        let dash = NSBezierPath()
        dash.setLineDash([4, 4], count: 2, phase: 0)
        dash.move(to: first)
        dash.line(to: place(Double(points[0].temperature), 100))
        NSColor.tertiaryLabelColor.setStroke()
        dash.stroke()
        ("macOS" as NSString).draw(at: NSPoint(x: max(area.minX + 4, first.x - 42), y: area.maxY - 16), withAttributes: small)
        for (i, p) in points.enumerated() {
            let c = place(Double(p.temperature), Double(p.percent)), r: CGFloat = i == selected ? 6 : 5
            let dot = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            (i == selected ? NSColor.controlAccentColor : NSColor.windowBackgroundColor).setFill()
            dot.fill()
            dot.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            dot.stroke()
        }
        if let t = temperature, temperatures.contains(t) {
            let x = place(t, 0).x
            NSColor.systemOrange.setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: x, y: area.minY), to: NSPoint(x: x, y: area.maxY))
        }
    }
}

/// The window the presets are edited in. Changes are kept and, where the curve is in use, take effect at once.
@MainActor
final class CurveEditor: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let presets: Presets
    private let fans: FanClient
    private var window: NSWindow?
    private var timer: Timer?
    private(set) var name: String
    let view = CurveView()
    private let choice = NSPopUpButton()
    private let field = NSTextField()
    private let shape = NSSegmentedControl(labels: ["Line", "Steps"], trackingMode: .selectOne, target: nil, action: nil)
    private let temperature = NSTextField(), percent = NSTextField()
    private let status = NSTextField(labelWithString: "")
    private let use = NSButton()

    init(_ presets: Presets, _ fans: FanClient) {
        self.presets = presets
        self.fans = fans
        name = presets.all[0].name
        super.init()
        view.onChange = { [weak self] in self?.changed($0) }
        view.onSelect = { [weak self] in self?.showPoint() }
        choice.target = self
        choice.action = #selector(choose)
        shape.target = self
        shape.action = #selector(reshape)
        for f in [field, temperature, percent] { f.delegate = self }
        for f in [temperature, percent] { f.alignment = .right }
        show(name)
    }

    func open() {
        if window == nil { build() }
        show(fans.curve ?? (presets[name] == nil ? presets.all[0].name : name))
        tick()
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)  // ends what is being typed
        timer?.invalidate()
        timer = nil
    }

    func content() -> NSView {
        func button(_ title: String, _ action: Selector) -> NSButton { NSButton(title: title, target: self, action: action) }
        func row(_ views: [NSView]) -> NSStackView {
            let row = NSStackView(views: views)
            row.spacing = 8
            return row
        }
        use.title = "Use"
        use.bezelStyle = .rounded
        use.target = self
        use.action = #selector(useIt)
        for (f, w) in [(field, 150.0), (temperature, 44), (percent, 44)] { f.widthAnchor.constraint(equalToConstant: w).isActive = true }
        choice.widthAnchor.constraint(equalToConstant: 170).isActive = true
        view.heightAnchor.constraint(equalToConstant: 260).isActive = true
        view.widthAnchor.constraint(equalToConstant: 520).isActive = true
        status.textColor = .secondaryLabelColor
        let hint = NSTextField(wrappingLabelWithString:
            "Drag a point, double-click to add one, press Delete to remove it. The last point is always full speed. "
            + "Below the first point the fans are left to macOS.")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.preferredMaxLayoutWidth = 520
        let stack = NSStackView(views: [
            row([choice, button("Duplicate", #selector(duplicate)), button("Delete", #selector(remove)), button("Restore Defaults…", #selector(restore))]),
            row([NSTextField(labelWithString: "Name"), field, shape]),
            view,
            row([NSTextField(labelWithString: "Point"), temperature, NSTextField(labelWithString: "°C"), percent,
                 NSTextField(labelWithString: "%"), button("Remove Point", #selector(removePoint))]),
            hint,
            row([use, status]),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        return stack
    }

    private func build() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Fan Curves"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = content()
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
        self.window = window
    }

    private func show(_ new: String) {
        guard let preset = presets[new] else { return }
        name = new
        view.preset = preset
        view.selected = nil
        refresh()
    }

    private func refresh() {
        choice.removeAllItems()
        // Not addItems(withTitles:), which drops titles the menu has already.
        for p in presets.all { choice.menu?.addItem(withTitle: p.name, action: nil, keyEquivalent: "") }
        choice.selectItem(at: presets.all.firstIndex { $0.name == name } ?? 0)
        field.stringValue = name
        shape.selectedSegment = view.preset.shape == .line ? 0 : 1
        use.isEnabled = fans.curve != name
        showPoint()
    }

    private func showPoint() {
        let i = view.selected
        for f in [temperature, percent] { f.isEnabled = i != nil }
        temperature.stringValue = i.map { "\(view.preset.points[$0].temperature)" } ?? ""
        percent.stringValue = i.map { "\(view.preset.points[$0].percent)" } ?? ""
        percent.isEnabled = i != nil && i != view.preset.points.count - 1
    }

    /// Kept while dragging too, sent to the helper only at the end.
    private func changed(_ final: Bool) {
        guard final else { return }
        presets.replace(name, view.preset)
        fans.curveChanged(name)
        showPoint()
    }

    @objc private func tick() {
        let t = fans.temperature
        view.temperature = t
        let now = t.map { String(format: "%.0f °C now", $0) } ?? "No temperature"
        status.stringValue = [now, fans.speeds(), fans.refresh()].compactMap { $0 }.joined(separator: "  ·  ")
        use.isEnabled = fans.available && fans.curve != name
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        switch notification.object as? NSTextField {
        case field:
            let new = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if new != name {
                if presets.rename(name, new) {
                    fans.curveRenamed(name, new)
                    name = new
                    view.preset.name = new
                } else { NSSound.beep() }
            }
            refresh()
        case temperature, percent:
            guard let i = view.selected, let t = Int(temperature.stringValue), let p = Int(percent.stringValue) else { return showPoint() }
            let before = view.preset
            view.preset.move(i, to: t, p)
            if view.preset != before { changed(true) }
            showPoint()
        default: break
        }
    }

    @objc private func choose() {
        guard presets.all.indices.contains(choice.indexOfSelectedItem) else { return }
        show(presets.all[choice.indexOfSelectedItem].name)
    }

    @objc private func reshape() {
        view.preset.setShape(shape.selectedSegment == 0 ? .line : .steps)
        changed(true)
    }

    @objc func duplicate() { if let copy = presets.duplicate(name) { show(copy) } }

    @objc func remove() {
        guard presets.remove(name) else { return NSSound.beep() }
        if fans.curve == name { fans.choose(nil as Level?) }
        show(presets.all[0].name)
    }

    @objc private func restore() {
        let alert = NSAlert()
        alert.messageText = "Restore the original curves?"
        alert.informativeText = Preset.defaults.map(\.name).joined(separator: ", ") + " become as they were. Other curves are kept."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        presets.restore()
        show(presets[name] == nil ? presets.all[0].name : name)
        fans.curveChanged(fans.curve ?? "")
    }

    @objc private func removePoint() { view.removeSelected() }

    @objc private func useIt() {
        fans.follow(name)
        tick()
    }
}
