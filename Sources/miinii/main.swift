import AppKit

let arguments = CommandLine.arguments
if arguments.contains("--print") {
    let sampler = Sampler()
    _ = sampler.sample()
    Thread.sleep(forTimeInterval: 1)
    print(sampler.sample())
} else if let flag = arguments.firstIndex(of: "--render"), arguments.count > flag + 1 {
    // A picture of the frame, for looking at the drawing without the menu bar: light on dark.
    let sample = Sample(cpu: 12, temperature: 47, memoryUsed: 43, memoryTotal: 100, diskFree: 43, diskTotal: 100,
                        down: 5_900_000, up: 42_500)
    func value(_ flag: String) -> String? {
        arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }
    let style = value("--style").flatMap(Style.init) ?? .grid
    let bar = value("--bar").flatMap(Double.init) ?? 38
    let scale: CGFloat = 4
    let image = Drawing.image(cells(sample, showing: Set(Item.allCases)), style: style,
                              height: Drawing.height(bar: bar, style: style), scale: scale)
    let pixels = NSSize(width: image.size.width * scale, height: image.size.height * scale)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let bounds = NSRect(origin: .zero, size: pixels)
    image.draw(in: bounds)
    NSColor.white.set()
    bounds.fill(using: .sourceIn)
    NSColor(white: 0.12, alpha: 1).set()
    bounds.fill(using: .destinationOver)
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[flag + 1]))
    print("\(Int(image.size.width)) x \(Int(image.size.height)) pt")
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
