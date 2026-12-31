import AppKit

/// The word "kip". The dot of the i is the light that says something is waiting.
enum Logo {
    /// The drawing fills this area, with y going down.
    private static let area = CGRect(x: 6, y: 13, width: 92, height: 82)

    private static func draw(in box: CGRect, ink: NSColor, dot: NSColor) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let scale = min(box.width / area.width, box.height / area.height)
        c.saveGState()
        c.translateBy(x: box.midX - area.midX * scale, y: box.midY + area.midY * scale)
        c.scaleBy(x: scale, y: -scale)
        c.setLineWidth(10); c.setLineCap(.round); c.setLineJoin(.round)
        c.setStrokeColor(ink.cgColor)
        for line in [[(11, 20), (11, 72)], [(33, 41), (14, 57), (34, 72)], [(50, 42), (50, 72)], [(68, 42), (68, 90)]] {
            c.addLines(between: line.map { CGPoint(x: $0.0, y: $0.1) })
            c.strokePath()
        }
        c.strokeEllipse(in: CGRect(x: 68, y: 42, width: 25, height: 30))
        c.setFillColor(dot.cgColor)
        c.fillEllipse(in: CGRect(x: 41.5, y: 13.5, width: 17, height: 17))
        c.restoreGState()
    }

    /// One colour, so macOS can match it to the menu bar.
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 17), flipped: false) { draw(in: $0, ink: .black, dot: .black); return true }
        image.isTemplate = true
        image.accessibilityDescription = "Kip"
        return image
    }()

    /// Writes the 1024 pixel app icon, which scripts/build.sh turns into an .icns file.
    static func writeIcon(to path: String) throws {
        let side = 1024
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let tile = NSRect(x: 100, y: 100, width: 824, height: 824)  // Apple's grid leaves room around the tile.
        let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
        NSGradient(starting: NSColor(red: 1, green: 0.96, blue: 0.87, alpha: 1), ending: NSColor(red: 1, green: 0.87, blue: 0.67, alpha: 1))?.draw(in: shape, angle: -90)
        draw(in: tile.insetBy(dx: 140, dy: 140), ink: NSColor(red: 0.17, green: 0.13, blue: 0.09, alpha: 1), dot: NSColor(red: 0.94, green: 0.32, blue: 0.17, alpha: 1))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
