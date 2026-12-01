import AppKit

// One abstract pixel mark shared by the app, menu bar, and generated assets.
enum RimBrand {
    enum Status: CaseIterable { case active, paused, attention }

    // A broken orbit: a rim and the space it leaves open, rather than a display.
    // Rows run from top to bottom. Each cell stays square at native menu sizes.
    private static let active = [
        "..###..",
        ".#.....",
        "#......",
        "#.....#",
        "#.....#",
        ".#...#.",
        "..###..",
    ]

    private static func pattern(for status: Status) -> [String] {
        switch status {
        case .active: return active
        case .paused:
            return ["..#.#..", ".#.....", "#......", ".......", "#.....#", ".#...#.", "..#.#.."]
        case .attention:
            return ["..###.#", ".#.....", "#......", "#.....#", "#.....#", ".#...#.", "..###.."]
        }
    }

    private static func drawPixels(_ rows: [String], origin: NSPoint, cell: CGFloat,
                                   color: (Int, Int) -> NSColor) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.shouldAntialias = false
        NSGraphicsContext.current?.imageInterpolation = .none
        for (row, line) in rows.enumerated() {
            for (column, pixel) in line.enumerated() where pixel == "#" {
                color(row, column).setFill()
                NSRect(x: origin.x + CGFloat(column) * cell,
                       y: origin.y + CGFloat(rows.count - 1 - row) * cell,
                       width: cell, height: cell).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    static func statusImage(_ status: Status, tint: NSColor = .black) -> NSImage {
        let rows = pattern(for: status)
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            drawPixels(rows, origin: NSPoint(x: 2, y: 2), cell: 2) { _, _ in tint }
            return true
        }
        image.isTemplate = true
        return image
    }

    // Draw in a 1024 × 1024 coordinate space. Flat colors and hard pixel edges;
    // the rounded outer tile follows the macOS app-icon silhouette.
    static func drawAppIcon() {
        let ink = NSColor(srgbRed: 0.067, green: 0.098, blue: 0.106, alpha: 1)
        let ivory = NSColor(srgbRed: 0.91, green: 0.94, blue: 0.88, alpha: 1)
        let mint = NSColor(srgbRed: 0.55, green: 0.84, blue: 0.67, alpha: 1)
        ink.setFill()
        NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: 928, height: 928),
                     xRadius: 214, yRadius: 214).fill()
        drawPixels(active, origin: NSPoint(x: 176, y: 176), cell: 96) { row, _ in
            row == 0 ? mint : ivory
        }
    }
}
