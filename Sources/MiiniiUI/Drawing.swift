import AppKit

/// The frame with its readings, as a template image: the menu bar gives it its color.
enum Drawing {
    private static let pad: CGFloat = 5
    /// Between two columns, the rule in the middle.
    private static let between: CGFloat = 7
    private static let gap: CGFloat = 2
    private static let meterWidth: CGFloat = 3

    enum Element {
        case mark(Mark, x: CGFloat, middle: CGFloat, side: CGFloat)
        case text(String, NSFont, right: CGFloat, middle: CGFloat)
        case meter(Double, x: CGFloat, middle: CGFloat, height: CGFloat)
        case rule(x: CGFloat)
    }

    /// Drawn once into a bitmap: the menu bar draws the image more than once for each change.
    /// Awake, a cup at the end says that the screen is kept on.
    static func image(_ cells: [Cell], style: Style, height: CGFloat, scale: CGFloat, awake: Bool = false) -> NSImage {
        let (elements, width) = layout(columns(cells, style), style, height, awake: awake)
        let size = NSSize(width: ceil(width), height: height)
        let image = NSImage(size: size)
        image.isTemplate = true
        guard let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: 0, y: -height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(elements, in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        if let bitmap = context.makeImage() {
            let rep = NSBitmapImageRep(cgImage: bitmap)
            rep.size = size
            image.addRepresentation(rep)
        }
        return image
    }

    /// How high the frame is in a menu bar `bar` high: more than the usual 22 beside a notch.
    static func height(bar: CGFloat, style: Style) -> CGFloat {
        style == .row ? 22 : min(28, max(22, (bar - 8).rounded(.down)))
    }

    static func layout(_ columns: [[Cell]], _ style: Style, _ height: CGFloat, awake: Bool = false) -> ([Element], CGFloat) {
        // 8.5 pt in a 22 pt frame, 10 pt in a 28 pt one.
        let small = font(8.5 + (height - 22) / 4)
        let pitch = (height - 4) / 2
        let rows = [height / 2 - pitch / 2 + 0.25, height / 2 + pitch / 2 - 0.25]
        let icon = min(small.pointSize + 0.5, pitch - 1)
        var elements: [Element] = []
        var x = pad
        func room(_ cell: Cell, _ font: NSFont) -> CGFloat {
            max(measure(cell.text, font), measure(cell.widest, font))
        }
        for (i, column) in columns.enumerated() {
            if i > 0 {
                elements.append(.rule(x: x + (between - 1) / 2))
                x += between
            }
            let rates = column.contains { $0.mark == .up }
            if style == .captions, !rates {
                let value = font(small.pointSize + 1)
                let name = font(small.pointSize - 2)
                for cell in column {
                    let caption = caption(cell.mark)
                    let width = max(room(cell, value), measure(caption, name))
                    for (text, font, middle) in [(caption, name, rows[0] - 0.5), (cell.text, value, rows[1] - 0.5)] {
                        elements.append(.text(text, font, right: x + (width + measure(text, font)) / 2, middle: middle))
                    }
                    x += width
                }
            } else if style == .row, !rates {
                let big = font(11)
                elements.append(.mark(column[0].mark, x: x, middle: height / 2, side: 11))
                x += 11
                for cell in column {
                    x += (cell.mark == column[0].mark ? gap : 3) + room(cell, big)
                    elements.append(.text(cell.text, big, right: x, middle: height / 2))
                }
            } else {
                let meters = style == .meters && !rates
                let lead = meters ? meterWidth : rates ? small.pointSize - 2 : icon
                let width = lead + gap + column.map { room($0, small) }.max()!
                for (cell, middle) in zip(column, column.count == 1 ? [height / 2] : rows) {
                    if meters {
                        elements.append(.meter(cell.level ?? 0, x: x, middle: middle, height: small.capHeight + 1))
                    } else {
                        elements.append(.mark(cell.mark, x: x, middle: middle, side: lead))
                    }
                    elements.append(.text(cell.text, small, right: x + width, middle: middle))
                }
                x += width
            }
        }
        if awake {
            let side = style == .row ? 11 : min(13, height - 9)
            elements.append(.rule(x: x + (between - 1) / 2))
            x += between
            elements.append(.mark(.awake, x: x, middle: height / 2, side: side))
            x += side
        }
        return (elements, x + pad)
    }

    private static func draw(_ elements: [Element], in bounds: NSRect) {
        NSColor.black.withAlphaComponent(0.65).setStroke()
        let radius = (bounds.height * 0.28).rounded()
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        frame.lineWidth = 1
        frame.stroke()
        for element in elements {
            switch element {
            case let .mark(mark, x, middle, side):
                stroke(mark, at: NSPoint(x: x, y: middle - side / 2), side: side)
            case let .text(text, font, right, middle):
                put(text, font, right: right, middle: middle)
            case let .rule(x):
                NSColor.black.withAlphaComponent(0.45).setFill()
                NSRect(x: x, y: bounds.height * 0.2, width: 1, height: bounds.height * 0.6).fill()
            case let .meter(level, x, middle, height):
                let track = NSRect(x: x, y: middle - height / 2, width: meterWidth, height: height)
                NSColor.black.withAlphaComponent(0.3).setFill()
                NSBezierPath(roundedRect: track, xRadius: 1, yRadius: 1).fill()
                let full = height * level
                NSColor.black.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: track.maxY - full, width: meterWidth, height: full),
                             xRadius: 1, yRadius: 1).fill()
            }
        }
    }

    private static func font(_ size: CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: .medium) }

    private static func caption(_ mark: Mark) -> String {
        switch mark {
        case .cpu: "CPU"
        case .temperature: "TMP"
        case .memory: "RAM"
        case .disk: "SSD"
        case .up, .down, .awake: ""
        }
    }

    static func measure(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Centered on the capitals, which digits are as high as.
    private static func put(_ text: String, _ font: NSFont, right: CGFloat, middle: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let y = middle + font.capHeight / 2 - font.ascender
        (text as NSString).draw(at: NSPoint(x: right - measure(text, font), y: y), withAttributes: attributes)
    }

    /// subline's glyphs, each on a 14 by 14 grid.
    private static func stroke(_ mark: Mark, at origin: NSPoint, side: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let move = NSAffineTransform()
        move.translateX(by: origin.x, yBy: origin.y)
        move.scale(by: side / 14)
        move.concat()
        NSColor.black.withAlphaComponent(0.9).set()

        let path = NSBezierPath()
        // Never thinner than a pixel and a half on a Retina display.
        path.lineWidth = max(1.3, 0.8 * 14 / side)
        path.lineCapStyle = .round
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            path.move(to: NSPoint(x: x1, y: y1))
            path.line(to: NSPoint(x: x2, y: y2))
        }
        switch mark {
        case .cpu:
            path.appendRoundedRect(NSRect(x: 3, y: 3, width: 8, height: 8), xRadius: 1.6, yRadius: 1.6)
            for at: CGFloat in [5, 9] {
                line(at, 0.8, at, 3)
                line(at, 11, at, 13.2)
                line(0.8, at, 3, at)
                line(11, at, 13.2, at)
            }
            NSBezierPath(roundedRect: NSRect(x: 5.6, y: 5.6, width: 2.8, height: 2.8), xRadius: 0.5, yRadius: 0.5).fill()
        case .memory:
            path.appendRoundedRect(NSRect(x: 0.9, y: 3.2, width: 12.2, height: 6.2), xRadius: 1.2, yRadius: 1.2)
            for at: CGFloat in [4, 7, 10] { line(at, 5.3, at, 7.3) }
            for at: CGFloat in [3, 5.7, 8.3, 11] { line(at, 9.6, at, 11.8) }
        case .disk:
            path.appendOval(in: NSRect(x: 2, y: 1.5, width: 10, height: 4.2))
            for (from, to): (CGFloat, CGFloat) in [(3.6, 10.4), (7, 7)] {
                path.move(to: NSPoint(x: 2, y: from))
                path.line(to: NSPoint(x: 2, y: to))
                path.curve(to: NSPoint(x: 12, y: to), controlPoint1: NSPoint(x: 2, y: to + 2.8),
                           controlPoint2: NSPoint(x: 12, y: to + 2.8))
                path.line(to: NSPoint(x: 12, y: from))
            }
        case .temperature:
            path.move(to: NSPoint(x: 5.2, y: 8.2))
            path.line(to: NSPoint(x: 5.2, y: 2.8))
            path.appendArc(withCenter: NSPoint(x: 7, y: 2.8), radius: 1.8, startAngle: 180, endAngle: 0)
            path.line(to: NSPoint(x: 8.8, y: 8.2))
            path.appendArc(withCenter: NSPoint(x: 7, y: 10.3), radius: 2.8, startAngle: -50, endAngle: 230)
            path.close()
            NSBezierPath(ovalIn: NSRect(x: 5.7, y: 9, width: 2.6, height: 2.6)).fill()
        case .awake:
            path.move(to: NSPoint(x: 1.6, y: 5.4))
            path.line(to: NSPoint(x: 1.6, y: 9.2))
            path.curve(to: NSPoint(x: 5.2, y: 12.8), controlPoint1: NSPoint(x: 1.6, y: 11.4), controlPoint2: NSPoint(x: 3.2, y: 12.8))
            path.line(to: NSPoint(x: 6, y: 12.8))
            path.curve(to: NSPoint(x: 9.6, y: 9.2), controlPoint1: NSPoint(x: 8, y: 12.8), controlPoint2: NSPoint(x: 9.6, y: 11.4))
            path.line(to: NSPoint(x: 9.6, y: 5.4))
            path.close()
            path.move(to: NSPoint(x: 9.6, y: 6.2))
            path.curve(to: NSPoint(x: 9.6, y: 10), controlPoint1: NSPoint(x: 13.4, y: 6.2), controlPoint2: NSPoint(x: 13.4, y: 10))
            for at: CGFloat in [4, 7.2] {
                path.move(to: NSPoint(x: at, y: 3.4))
                path.curve(to: NSPoint(x: at, y: 0.8), controlPoint1: NSPoint(x: at - 1, y: 2.5), controlPoint2: NSPoint(x: at + 1, y: 1.7))
            }
        case .up, .down:
            let (tip, tail): (CGFloat, CGFloat) = mark == .up ? (2, 12) : (12, 2)
            let wing: CGFloat = mark == .up ? 6 : 8
            line(7, tail, 7, tip)
            path.move(to: NSPoint(x: 3, y: wing))
            path.line(to: NSPoint(x: 7, y: tip))
            path.line(to: NSPoint(x: 11, y: wing))
        }
        path.stroke()
    }
}
