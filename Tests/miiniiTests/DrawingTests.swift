import AppKit
import Testing
@testable import MiiniiUI

private func sample(_ percent: Double, rate: Double? = 5_900_000) -> Sample {
    Sample(cpu: percent, temperature: max(11, percent), memoryUsed: UInt64(percent), memoryTotal: 100,
           diskFree: 100 - UInt64(percent), diskTotal: 100, down: rate, up: rate)
}

/// Every choice of items but none.
private let choices: [Set<Item>] = (1..<(1 << Item.allCases.count)).map { bits in
    Set(Item.allCases.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
}

private func boxes(_ elements: [Drawing.Element], _ height: CGFloat) -> [NSRect] {
    elements.map { element in
        switch element {
        case let .mark(_, x, middle, side): NSRect(x: x, y: middle - side / 2, width: side, height: side)
        case let .text(text, font, right, middle):
            NSRect(x: right - Drawing.measure(text, font), y: middle - font.capHeight / 2,
                   width: Drawing.measure(text, font), height: font.capHeight)
        case let .meter(_, x, middle, height): NSRect(x: x, y: middle - height / 2, width: 3, height: height)
        case let .rule(x): NSRect(x: x, y: height * 0.2, width: 1, height: height * 0.6)
        }
    }
}

@Test(arguments: Style.allCases, [22.0, 24, 25, 28]) func nothingOverlapsOrLeavesTheFrame(style: Style, height: CGFloat) {
    for items in choices { for awake in [false, true] {
        for percent in [0.0, 7, 99, 100] {
            for rate in [nil, 0, 5_900_000, 124_000_000_000] as [Double?] {
                let (elements, width) = Drawing.layout(columns(cells(sample(percent, rate: rate), showing: items), style), style, height,
                                                       awake: awake)
                let all = boxes(elements, height)
                let frame = NSRect(x: 1, y: 1, width: width - 2, height: height - 2)
                for (i, box) in all.enumerated() {
                    #expect(frame.contains(box), "\(style) \(height) \(items) \(elements[i])")
                    for other in all[(i + 1)...] {
                        // A rule keeps clear of what is on either side of it.
                        let room: CGFloat = box.width == 1 || other.width == 1 ? 1.5 : 0
                        #expect(!box.insetBy(dx: -room, dy: 0).intersects(other),
                                "\(style) \(height) \(items) \(elements[i])")
                    }
                }
            }
        }
    } }
}

@Test(arguments: Style.allCases, [22.0, 28]) func theCupComesLastAndOnlyWhenAwake(style: Style, height: CGFloat) {
    let all = columns(cells(sample(42), showing: Set(Item.allCases)), style)
    let (plain, narrow) = Drawing.layout(all, style, height)
    let (elements, wide) = Drawing.layout(all, style, height, awake: true)
    #expect(!plain.contains { if case .mark(.awake, _, _, _) = $0 { true } else { false } })
    guard case let .mark(.awake, x, middle, side) = elements.last, case .rule = elements[elements.count - 2] else {
        Issue.record("\(elements.suffix(2))")
        return
    }
    #expect(middle == height / 2 && side >= 11 && side <= height - 8)
    #expect(wide - narrow < 22 && x + side < wide)
}

@Test(arguments: Style.allCases) func theFrameKeepsItsWidthAsValuesChange(style: Style) {
    for items in choices {
        let widths = [1.0, 9, 42, 88, 99].map { percent in
            Drawing.layout(columns(cells(sample(percent, rate: percent * 1_000_000), showing: items), style), style, 22).1
        }
        #expect(Set(widths).count == 1, "\(items)")
    }
}

@Test func twoRowsAreNarrower() {
    let all = cells(sample(42), showing: Set(Item.allCases))
    func width(_ style: Style) -> CGFloat { Drawing.layout(columns(all, style), style, 22).1 }
    #expect(width(.meters) < width(.grid) && width(.grid) < width(.captions) && width(.captions) < width(.row))
}

@Test(arguments: Style.allCases, [1.0, 2]) func theImageIsATemplateWithEveryPixel(style: Style, scale: CGFloat) throws {
    let image = Drawing.image(cells(sample(42), showing: Set(Item.allCases)), style: style, height: 24, scale: scale)
    let rep = try #require(image.representations.first)
    #expect(image.isTemplate && image.size.height == 24)
    #expect(CGFloat(rep.pixelsWide) == image.size.width * scale && CGFloat(rep.pixelsHigh) == 24 * scale)
    let bitmap = try #require(rep as? NSBitmapImageRep)
    let inked = (0..<bitmap.pixelsWide).contains { x in
        (4..<bitmap.pixelsHigh - 4).contains { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.9 }
    }
    #expect(inked)
}

@Test func aFullerMeterIsDrawnFuller() {
    func ink(_ level: Double) -> CGFloat {
        let cell = Cell(mark: .cpu, text: "", widest: "", level: level)
        let bitmap = Drawing.image([cell], style: .meters, height: 28, scale: 2).representations[0] as! NSBitmapImageRep
        return (8..<18).reduce(0) { sum, x in
            (8..<48).reduce(sum) { $0 + (bitmap.colorAt(x: x, y: $1)?.alphaComponent ?? 0) }
        }
    }
    #expect(ink(0) < ink(0.5) && ink(0.5) < ink(1))
}

@Test @MainActor func previews() throws {
    for style in Style.allCases {
        let png = try #require(Preview.png(style: style.rawValue, bar: 24))
        let rep = try #require(NSBitmapImageRep(data: png.data))
        #expect(CGFloat(rep.pixelsWide) == png.size.width * 4 && png.size.height == 22)
    }
    #expect(Preview.png(style: "nonsense", bar: nil)?.size == Preview.png(style: "grid", bar: 38)?.size)
}
