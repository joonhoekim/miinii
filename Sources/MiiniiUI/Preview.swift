import AppKit

/// For looking at what the app reads and draws without the menu bar.
public enum Preview {
    public static func read() -> String {
        let sampler = Sampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 1)
        return "\(sampler.sample())"
    }

    /// The frame with sample values, light on dark, as a PNG.
    @MainActor
    public static func png(style name: String?, bar: Double?, awake: Bool = false) -> (size: NSSize, data: Data)? {
        let sample = Sample(cpu: 12, temperature: 47, memoryUsed: 43, memoryTotal: 100, diskFree: 43, diskTotal: 100,
                            down: 5_900_000, up: 42_500)
        let style = name.flatMap(Style.init) ?? .grid
        let scale: CGFloat = 4
        let image = Drawing.image(cells(sample, showing: Set(Item.allCases)), style: style,
                                  height: Drawing.height(bar: bar ?? 38, style: style), scale: scale,
                                  awake: awake)
        let pixels = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let bounds = NSRect(origin: .zero, size: pixels)
        image.draw(in: bounds)
        NSColor.white.set()
        bounds.fill(using: .sourceIn)
        NSColor(white: 0.12, alpha: 1).set()
        bounds.fill(using: .destinationOver)
        return bitmap.representation(using: .png, properties: [:]).map { (image.size, $0) }
    }
}
