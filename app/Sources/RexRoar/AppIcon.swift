import AppKit
import RexRoarCore

/// The app's icon, `side` pixels square: our own pixel dinosaur (`IconArt`) roaring on a
/// dark tile. It uses nothing from Rex, so every build draws the same icon.
func appIcon(side: Int) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let full = CGFloat(side)
    // Apple's icon grid: an 824-point tile in a 1024-point canvas. Small sizes use the whole
    // canvas, so the dinosaur keeps one screen pixel per art pixel.
    let tile = side < 64
        ? NSRect(x: 0, y: 0, width: full, height: full)
        : NSRect(x: full * 100 / 1024, y: full * 100 / 1024, width: full * 824 / 1024, height: full * 824 / 1024)
    let radius = tile.width * 185 / 824
    NSGradient(starting: rgb(0x334155), ending: rgb(0x0F172A))?
        .draw(in: NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius), angle: -90)
    // Whole screen pixels per art pixel, so the edges stay sharp.
    let w = IconArt.width, h = IconArt.height
    let share: CGFloat = side < 64 ? 1 : 0.75
    let pixel = max(((tile.width * share) / CGFloat(max(w, h))).rounded(.down), 1)
    let left = (tile.midX - CGFloat(w) * pixel / 2).rounded(.down)
    let top = (tile.midY + CGFloat(h) * pixel / 2).rounded(.down)
    for y in 0..<h {
        for x in 0..<w {
            guard let hex = IconArt.color(x, y) else { continue }
            rgb(hex).setFill()
            NSRect(x: left + CGFloat(x) * pixel, y: top - CGFloat(y + 1) * pixel, width: pixel, height: pixel).fill()
        }
    }
    return rep
}
