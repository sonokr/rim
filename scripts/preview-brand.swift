import AppKit

@main
enum PreviewBrand {
    static func main() throws {
        let width = 740, height = 420, scale = 2
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform(); transform.scale(by: CGFloat(scale)); transform.concat()
        NSColor(srgbRed: 0.055, green: 0.065, blue: 0.085, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular) {
            (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
        }
        label("Rim", 42, 358, 25, .white, .semibold)
        NSGraphicsContext.saveGraphicsState()
        let iconTransform = NSAffineTransform(); iconTransform.translateX(by: 28, yBy: 48); iconTransform.scale(by: 280.0 / 1024); iconTransform.concat()
        RimBrand.drawAppIcon()
        NSGraphicsContext.restoreGraphicsState()
        label("APP ICON", 44, 34, 10, NSColor(white: 0.52, alpha: 1), .medium)

        let states: [RimBrand.Status] = [.active, .paused, .attention]
        for (isDark, y) in [(false, CGFloat(270)), (true, CGFloat(176))] {
            let rect = NSRect(x: 353, y: y, width: 343, height: 56)
            (isDark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.94, alpha: 1)).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).fill()
            label(isDark ? "MENU BAR / DARK" : "MENU BAR / LIGHT", 355, y + 64, 10, NSColor(white: 0.54, alpha: 1), .medium)
            for (index, state) in states.enumerated() {
                let x = 404 + CGFloat(index) * 102
                let image = RimBrand.statusImage(state, tint: isDark ? .white : NSColor(white: 0.12, alpha: 1))
                image.draw(in: NSRect(x: x, y: y + 29, width: 18, height: 18))
                let text = ["Active", "Paused", "Attention"][index]
                label(text, x - (index == 2 ? 12 : 8), y + 8, 10, isDark ? NSColor(white: 0.67, alpha: 1) : NSColor(white: 0.43, alpha: 1))
            }
        }

        // Enlarged view of the active mark (6x, nearest-neighbor); not the real menu bar size.
        let tile = NSRect(x: 353, y: 48, width: 116, height: 116)
        NSColor(white: 0.17, alpha: 1).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 12, yRadius: 12).fill()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        RimBrand.statusImage(.active, tint: .white).draw(in: NSRect(x: 357, y: 52, width: 108, height: 108))
        NSGraphicsContext.restoreGraphicsState()
        let dim = NSColor(white: 0.54, alpha: 1)
        label("ENLARGED VIEW", 489, 128, 10, dim, .medium)
        label("Active mark, shown at 6×", 489, 110, 10, NSColor(white: 0.67, alpha: 1))
        label("Actual menu bar size is 18 pt", 489, 94, 10, NSColor(white: 0.46, alpha: 1))
        label("Abstract pixel mark", 43, 333, 12, NSColor(white: 0.58, alpha: 1))
        label("18 pt · Native template icons", 355, 22, 10, NSColor(white: 0.46, alpha: 1))
        NSGraphicsContext.restoreGraphicsState()
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
