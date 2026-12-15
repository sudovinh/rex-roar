import AppKit
import RexRoarCore

// A pixel-art Rex for the menu bar. The sprite is made at run time by sampling Rex's own
// glyph onto a small grid, so none of its artwork is stored here. The look (chunky pixels,
// 8 frames a second, a few loops per mood, badges) is adapted from Nudge Lamp's critter:
// https://github.com/yoshimoriryu/nudge-lamp (MIT, © yoshimoriryu).

struct Pose: Equatable {
    enum Eyes: Equatable { case open(dx: Int, dy: Int), closed, happy, wide }
    /// The mood is told by a small sign, never by the body's colour: a speech bubble while
    /// working, a check when done, a blinking dot when an agent needs you.
    enum Badge: Equatable { case bubble(dots: Int), check(up: Bool), signal(on: Bool) }
    /// `body` is one colour, the menu bar's own, like a system icon. `logo` takes each
    /// pixel's colour from Rex's own logo; only the app icon uses it.
    enum Color { case body, logo }

    var dx = 0, dy = 0
    var eyes = Eyes.open(dx: 0, dy: 0)
    var mouthOpen = false
    /// Sound waves coming out of an open mouth, 0 to 2.
    var waves = 0
    var color = Color.body
    var badge: Badge?
    var dimmed = false
    /// Standing on two legs, which lifts the body. One foot is up mid-step.
    enum Legs { case standing, leftUp, rightUp }
    var legs: Legs?
    /// Facing left. The sprite faces right as drawn.
    var flip = false
    /// Only a faint outline: the empty slot while the critter is out walking.
    var ghost = false
}

extension Pose {
    /// The critter out of its slot, as `Wander` describes it.
    static func walking(_ frame: Wander.Frame, mood: Mood) -> Pose {
        var p = Pose()
        p.dy = frame.dy
        p.flip = frame.facing < 0
        p.legs = .standing
        if frame.moving {
            // A run takes a step every frame, a stroll every other one.
            let step = frame.running ? frame.tick % 2 : (frame.tick / 2) % 2
            p.legs = step == 0 ? .leftUp : .rightUp
            p.dy += step == 0 ? -1 : 0
            p.eyes = frame.running ? .wide : .open(dx: 1, dy: 0)
        } else if frame.chomp {
            p.mouthOpen = (frame.tick / 2) % 2 == 0
            p.eyes = .happy
        } else if frame.away {
            // Stopped for a look around. Flipped, "ahead" is still dx 1.
            p.eyes = (frame.tick / 20) % 4 == 3 ? .closed : .open(dx: [1, 0, -1, 0][(frame.tick / 6) % 4], dy: 0)
        }
        return p
    }
}

/// The loops for each mood. `t` counts frames at `Critter.fps`.
enum Loop: CaseIterable {
    case walk, think, roar, jump, cheer, lookAround, sleep, blink

    static func loops(for mood: Mood) -> [Loop] {
        switch mood {
        case .working: [.walk, .think]
        case .blocked: [.roar, .jump]
        case .done: [.cheer, .lookAround]
        case .idle: [.sleep, .blink]
        }
    }

    func pose(at t: Int) -> Pose {
        var p = Pose()
        let blink = (t / 2) % 2 == 0
        switch self {
        case .walk:
            p.dy = (t / 2) % 2 == 0 ? -1 : 0
            p.eyes = t % 40 >= 38 ? .closed : .open(dx: 1, dy: 0)
            p.badge = .bubble(dots: (t / 4) % 4)
        case .think:
            p.eyes = .open(dx: 1, dy: -1)
            p.badge = .bubble(dots: (t / 4) % 4)
        case .roar:
            let cycle = t % 16
            p.mouthOpen = cycle < 12
            p.dx = cycle < 12 ? (cycle % 2 == 0 ? -1 : 1) : 0
            p.waves = cycle < 12 ? 1 + (cycle / 2) % 2 : 0
            p.eyes = .wide
            p.badge = .signal(on: blink)
        case .jump:
            let arc = [0, -1, -2, -2, -1, 0, 0, 0]
            p.dy = arc[t % arc.count]
            p.mouthOpen = p.dy < 0
            p.eyes = .wide
            p.badge = .signal(on: blink)
        case .cheer:
            let cycle = t % 12
            p.dy = cycle < 5 ? [0, -1, -2, -1, 0][cycle] : 0
            p.eyes = .happy
            p.badge = .check(up: p.dy < 0)
        case .lookAround:
            p.eyes = .open(dx: [-1, 0, 1, 0][(t / 6) % 4], dy: 0)
            p.badge = .check(up: (t / 6) % 2 == 0)
        case .sleep:
            // Asleep is just the dino, dimmed, eyes shut. No badge: nothing to tell.
            p.eyes = .closed
            p.dy = (t / 12) % 2
            p.dimmed = true
        case .blink:
            p.eyes = t % 32 >= 30 ? .closed : .open(dx: 0, dy: 0)
            p.dimmed = true
        }
        return p
    }
}

/// Picks a loop for the mood and plays it, changing loops every 8 to 16 seconds.
struct Animator {
    var mood = Mood.idle
    var loop = Loop.sleep
    var tick = 0
    var ticksLeft = 0

    mutating func next(_ mood: Mood) -> Pose {
        if mood != self.mood || ticksLeft <= 0 {
            let options = Loop.loops(for: mood)
            loop = (mood == self.mood ? options.filter { $0 != loop } : options).randomElement() ?? options[0]
            self.mood = mood
            tick = 0
            ticksLeft = Int.random(in: 64...128)
        }
        defer {
            tick += 1
            ticksLeft -= 1
        }
        return loop.pose(at: tick)
    }
}

/// The small creatures Rex hunts. Each is two frames of pixel art, drawn facing right:
/// `#` body, `o` dark, `-` light.
enum Prey {
    static let sprites: [(body: UInt32, frames: [[String]])] = [
        // A bug.
        (0xEF4444, [
            ["..o.o.", ".####o", "######", ".o..o."],
            ["..o.o.", ".####o", "######", "o..o.."],
        ]),
        // A mouse.
        (0x9CA3AF, [
            ["....--.", ".#####.", "-#####o", "..#..#."],
            ["....--.", ".#####.", "-#####o", ".#..#.."],
        ]),
        // A chick.
        (0xFACC15, [
            ["..###.", ".###o-", "####..", ".o.o.."],
            ["..###.", ".###o-", "####..", "..oo.."],
        ]),
    ]
    static let columns = 7, rows = 4

    static func image(_ prey: Wander.Prey, tick: Int, scale: CGFloat) -> NSImage {
        let sprite = sprites[prey.kind % sprites.count]
        // A bolting creature takes a step every frame.
        let frame = sprite.frames[(prey.fleeing ? tick : tick / 3) % sprite.frames.count]
        let body = NSColor(
            srgbRed: CGFloat((sprite.body >> 16) & 0xFF) / 255, green: CGFloat((sprite.body >> 8) & 0xFF) / 255,
            blue: CGFloat(sprite.body & 0xFF) / 255, alpha: 1)
        let image = NSImage(size: NSSize(width: CGFloat(columns) * scale, height: CGFloat(rows) * scale), flipped: true) { rect in
            if prey.facing < 0, let context = NSGraphicsContext.current?.cgContext {
                context.translateBy(x: rect.width, y: 0)
                context.scaleBy(x: -1, y: 1)
            }
            for (y, row) in frame.enumerated() {
                for (x, cell) in row.enumerated() where cell != "." {
                    (cell == "#" ? body : cell == "o" ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
                    NSRect(x: CGFloat(x) * scale, y: CGFloat(y) * scale, width: scale, height: scale).fill()
                }
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct Critter {
    static let fps = 8.0
    /// The body is `size` sprite pixels square.
    static let size = 13
    static let lift = 2
    static let columns = size + 9
    /// One spare row at the bottom for the jaw to drop into.
    static let rows = lift + size + 1

    /// True where the body is, row by row from the top.
    let body: [[Bool]]
    /// The cells of the eye: the hole in the body.
    let eye: [(x: Int, y: Int)]
    /// The first row of the jaw. It and the rows below drop when the mouth opens.
    let jaw: Int
    /// Each sprite pixel's colour in Rex's full-colour logo, where known.
    let logo: [[NSColor?]]

    /// `image` sampled on a grid four times finer than the sprite, cropped to its drawn
    /// part. Nil where it is transparent.
    private static func sample(_ image: NSImage) -> [[NSColor?]] {
        let fine = size * 4, canvas = 72
        var out = [[NSColor?]](repeating: [NSColor?](repeating: nil, count: fine), count: fine)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return out }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: canvas, height: canvas))
        NSGraphicsContext.restoreGraphicsState()
        func solid(_ x: Int, _ y: Int) -> NSColor? {
            guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.5 else { return nil }
            return color
        }
        var minX = canvas, maxX = -1, minY = canvas, maxY = -1
        for y in 0..<canvas { for x in 0..<canvas where solid(x, y) != nil {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard minX <= maxX else { return out }
        let side = Double(max(maxX - minX, maxY - minY) + 1)
        for y in 0..<fine { for x in 0..<fine {
            let sx = minX + Int(Double(x) * side / Double(fine)), sy = minY + Int(Double(y) * side / Double(fine))
            if sx < canvas, sy < canvas { out[y][x] = solid(sx, sy) }
        } }
        return out
    }

    /// `colors` is the full-colour logo. Each sprite pixel takes its colour from the same
    /// spot there, for `Pose.Color.logo`.
    init(glyph: NSImage, colors: NSImage? = nil) {
        let n = Self.size
        /// The fine samples that fall in one sprite pixel.
        func samples(_ grid: [[NSColor?]], _ x: Int, _ y: Int) -> [NSColor] {
            (0..<16).compactMap { grid[y * 4 + $0 / 4][x * 4 + $0 % 4] }
        }
        let shape = Self.sample(glyph)
        var cells = (0..<n).map { y in (0..<n).map { x in samples(shape, x, y).count >= 8 } }
        let paint = colors.map(Self.sample)
        logo = (0..<n).map { y in (0..<n).map { x -> NSColor? in
            guard let found = paint.map({ samples($0, x, y) }), !found.isEmpty else { return nil }
            let count = CGFloat(found.count)
            return NSColor(
                deviceRed: found.map(\.redComponent).reduce(0, +) / count,
                green: found.map(\.greenComponent).reduce(0, +) / count,
                blue: found.map(\.blueComponent).reduce(0, +) / count, alpha: 1)
        } }

        // The eye is whatever empty cells can't be reached from the edge.
        var outside = [[Bool]](repeating: [Bool](repeating: false, count: n), count: n)
        var queue: [(Int, Int)] = []
        for i in 0..<n { queue += [(i, 0), (i, n - 1), (0, i), (n - 1, i)] }
        while let (x, y) = queue.popLast() {
            guard x >= 0, y >= 0, x < n, y < n, !cells[y][x], !outside[y][x] else { continue }
            outside[y][x] = true
            queue += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
        }
        var eye: [(x: Int, y: Int)] = []
        for y in 0..<n { for x in 0..<n where !cells[y][x] && !outside[y][x] {
            eye.append((x, y))
            cells[y][x] = true
        } }

        // The mouth is the notch on the right of the lower half: the jaw starts where the
        // right edge comes back out.
        func right(_ y: Int) -> Int { cells[y].lastIndex(of: true) ?? -1 }
        let jaw = ((n / 2 + 1)..<n).first { right($0) > right($0 - 1) } ?? n - 2
        body = cells
        self.eye = eye
        self.jaw = jaw
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static let ink = rgb(0x1F2328)

    /// Fill and outline. The body is the menu bar's text colour, so it is dark on a light
    /// bar and light on a dark one, like the system's own icons.
    private static func paint(_ color: Pose.Color) -> (fill: NSColor, rim: NSColor) {
        switch color {
        case .body: (.labelColor, .labelColor)
        // Only for pixels the logo has no colour for.
        case .logo: (rgb(0xE879F9), rgb(0x86198F))
        }
    }

    /// `scale` is points per sprite pixel. `appearance` is the one to draw in, such as the
    /// menu bar's; nil uses the current one.
    func image(_ pose: Pose, scale: CGFloat, appearance: NSAppearance? = nil) -> NSImage {
        let size = NSSize(width: CGFloat(Self.columns) * scale, height: CGFloat(Self.rows) * scale)
        let image = NSImage(size: size, flipped: true) { _ in
            if let appearance {
                appearance.performAsCurrentDrawingAppearance { self.draw(pose, scale: scale) }
            } else {
                self.draw(pose, scale: scale)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private func draw(_ pose: Pose, scale: CGFloat) {
        let context = NSGraphicsContext.current?.cgContext
        if pose.dimmed { context?.setAlpha(0.5) }
        func px(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ color: NSColor) {
            color.setFill()
            NSRect(x: CGFloat(x) * scale, y: CGFloat(y) * scale, width: CGFloat(w) * scale, height: CGFloat(h) * scale).fill()
        }
        let n = Self.size
        let ox = 2 + pose.dx
        // On legs the body stands two rows off the ground, which is the bottom of the canvas.
        let rest = pose.legs == nil ? Self.lift : Self.rows - n - 2
        let oy = max(rest + pose.dy, 0)
        if pose.flip {
            let middle = (CGFloat(ox) + CGFloat(n) / 2) * scale
            context?.translateBy(x: 2 * middle, y: 0)
            context?.scaleBy(x: -1, y: 1)
        }
        let (fill, rim) = Self.paint(pose.color)
        // An open mouth drops the jaw one row.
        func drop(_ y: Int) -> Int { pose.mouthOpen && y >= jaw ? 1 : 0 }
        func filled(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < n && y < n && body[y][x] }

        // In the one-colour body the eye is a hole, as in a system icon.
        let branded = pose.color == .logo
        let socket = Set(eye.map { $0.y * n + $0.x })
        for y in 0..<n { for x in 0..<n where body[y][x] && (branded || pose.ghost || !socket.contains(y * n + x)) {
            let edge = !filled(x - 1, y) || !filled(x + 1, y) || !filled(x, y - 1) || !filled(x, y + 1)
            if pose.ghost {
                if edge { px(ox + x, oy + y, 1, 1, NSColor.secondaryLabelColor.withAlphaComponent(0.35)) }
            } else {
                var color = edge ? rim : fill
                if pose.color == .logo, let own = logo[y][x] {
                    color = edge ? own.blended(withFraction: 0.3, of: .black) ?? own : own
                }
                px(ox + x, oy + y + drop(y), 1, 1, color)
            }
        } }
        if pose.ghost { return }
        if let legs = pose.legs, let left = body[n - 1].firstIndex(of: true), let right = body[n - 1].lastIndex(of: true) {
            px(ox + left, oy + n, 1, legs == .leftUp ? 1 : 2, rim)
            px(ox + right, oy + n, 1, legs == .rightUp ? 1 : 2, rim)
        }
        if pose.mouthOpen, let hinge = body[jaw].firstIndex(of: true) {
            // Keep the back of the head joined to the dropped jaw.
            px(ox + hinge, oy + jaw, 2, 1, rim)
            if branded { px(ox + hinge + 2, oy + jaw, 2, 1, Self.ink) }
        }

        let xs = eye.map(\.x), ys = eye.map(\.y)
        if !branded, let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() {
            // The eye is a hole. A pupil is a dot of body inside it; shut, the hole is a slit.
            switch pose.eyes {
            case .open(let dx, let dy):
                let x = min(max((x0 + x1 + 1) / 2 + dx, x0), x1), y = min(max((y0 + y1 + 1) / 2 + dy, y0), y1)
                px(ox + x, oy + y, 1, 1, fill)
            case .closed:
                for cell in eye where cell.y != y1 { px(ox + cell.x, oy + cell.y, 1, 1, fill) }
            case .happy:
                for cell in eye where cell.y != y0 { px(ox + cell.x, oy + cell.y, 1, 1, fill) }
            case .wide:
                break
            }
        } else if let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() {
            // The app icon's eye: a white socket with a pupil.
            for cell in eye { px(ox + cell.x, oy + cell.y, 1, 1, .white) }
            switch pose.eyes {
            case .open(let dx, let dy):
                let x = min(max((x0 + x1 + 1) / 2 + dx, x0), x1), y = min(max((y0 + y1 + 1) / 2 + dy, y0), y1)
                px(ox + x, oy + y, 1, 1, Self.ink)
            case .closed:
                for cell in eye { px(ox + cell.x, oy + cell.y, 1, 1, cell.y == y1 ? Self.ink : fill) }
            case .happy:
                for cell in eye { px(ox + cell.x, oy + cell.y, 1, 1, cell.y == y0 ? Self.ink : fill) }
            case .wide:
                for cell in eye { px(ox + cell.x, oy + cell.y, 1, 1, Self.ink) }
            }
        }

        // Sound waves in the gap the open mouth leaves under the head.
        let mouthX = ox + (body[jaw].lastIndex(of: true) ?? n / 2) + 2
        let wave = branded ? NSColor(white: 1, alpha: 0.9) : NSColor.systemOrange
        if pose.waves > 0 { px(mouthX, oy + jaw, 1, 2, wave) }
        if pose.waves > 1 { px(mouthX + 2, oy + jaw - 1, 1, 4, wave) }

        // Badges sit in the top-right corner and stay put while the body moves.
        let bx = n + 4
        // Blue, green and orange also differ in lightness, so they read apart without hue.
        switch pose.badge {
        case .bubble(let dots):
            // A speech bubble with a tail, and dots typing in it.
            px(bx - 2, 1, 7, 3, .systemBlue)
            px(bx - 1, 4, 1, 1, .systemBlue)
            for i in 0..<min(3, dots) { px(bx - 1 + i * 2, 2, 1, 1, .white) }
        case .check(let up):
            let y = up ? 1 : 2
            for (dx, dy) in [(4, 0), (3, 1), (0, 2), (2, 2), (1, 3)] { px(bx - 1 + dx, y + dy, 1, 1, .systemGreen) }
        case .signal(let on):
            if on { px(bx + 1, 1, 3, 3, .systemOrange) }
        case nil:
            break
        }
    }

    /// The app's icon: Rex mid-roar in its own logo colours on a dark tile, with a bell,
    /// `side` pixels square. Drawn from the
    /// sprite, so it is made on the machine that builds the app and no artwork is stored.
    func appIcon(side: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .none
        let unit = CGFloat(side) / 1024
        // Apple's icon grid: an 824-point tile in a 1024-point canvas.
        let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
        let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit)
        NSGradient(starting: Self.rgb(0x343B4A), ending: Self.rgb(0x12151B))?.draw(in: shape, angle: -90)
        var pose = Pose()
        pose.color = .logo
        pose.eyes = .wide
        pose.mouthOpen = true
        pose.waves = 2
        // The roar, waves included, is 19 sprite pixels wide and 14 tall, starting at column 2.
        let pixel = (36 * unit).rounded(.down)
        let picture = image(pose, scale: max(pixel, 1))
        picture.draw(at: NSPoint(
            x: tile.midX - (2 + 19.0 / 2) * max(pixel, 1),
            y: tile.midY - picture.size.height + (CGFloat(Self.lift) + 7) * max(pixel, 1)),
            from: .zero, operation: .sourceOver, fraction: 1)
        // A bell in the corner: this app is the one that tells you an agent needs you.
        let bell = ["...#...", "..###..", ".#####.", ".#####.", ".#####.", "#######", "...o..."]
        let dot = max((30 * unit).rounded(.down), 1)
        let corner = NSPoint(x: tile.maxX - 95 * unit - 7 * dot, y: tile.maxY - 95 * unit)
        for (y, row) in bell.enumerated() {
            for (x, cell) in row.enumerated() where cell != "." {
                (cell == "#" ? Self.rgb(0xFACC15) : Self.rgb(0xF59E0B)).setFill()
                NSRect(x: corner.x + CGFloat(x) * dot, y: corner.y - CGFloat(y + 1) * dot, width: dot, height: dot).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Every loop as a strip of frames, one loop per row, for checking the drawing by eye:
    /// on a dark menu bar, then again on a light one.
    func filmstrip(frames: Int = 16, scale: CGFloat = 6) -> NSImage {
        let w = CGFloat(Self.columns) * scale, h = CGFloat(Self.rows) * scale
        let bands = CGFloat(Loop.allCases.count + 1)
        let looks: [(NSAppearance.Name, CGFloat)] = [(.darkAqua, 0.16), (.aqua, 0.93)]
        return NSImage(size: NSSize(width: w * CGFloat(frames), height: h * bands * 2), flipped: true) { rect in
            for (band, look) in looks.enumerated() {
                let top = h * bands * CGFloat(band)
                let appearance = NSAppearance(named: look.0)
                NSColor(white: look.1, alpha: 1).setFill()
                NSRect(x: 0, y: top, width: rect.width, height: h * bands).fill()
                for (row, loop) in Loop.allCases.enumerated() {
                    for t in 0..<frames {
                        self.image(loop.pose(at: t), scale: scale, appearance: appearance)
                            .draw(in: NSRect(x: w * CGFloat(t), y: top + h * CGFloat(row), width: w, height: h))
                    }
                }
                // The walk: stand up, stroll right, stroll left, run, and the empty slot.
                for t in 0..<frames {
                    var frame = Wander.Frame()
                    frame.tick = t
                    frame.legs = t > 0
                    frame.away = t > 2
                    frame.moving = t > 2 && t < frames - 1
                    frame.running = t >= frames - 5
                    frame.facing = t < frames / 2 ? 1 : -1
                    var pose = Pose.walking(frame, mood: .working)
                    if t == frames - 1 { pose = Pose(ghost: true) }
                    if t == 2 { pose = .walking({ var f = frame; f.chomp = true; return f }(), mood: .working) }
                    let y = top + h * CGFloat(Loop.allCases.count)
                    self.image(pose, scale: scale, appearance: appearance).draw(in: NSRect(x: w * CGFloat(t), y: y, width: w, height: h))
                    if t >= 3, t < 9 {
                        let prey = Wander.Prey(x: 0, kind: (t - 3) / 2, facing: t < 6 ? 1 : -1, fleeing: true)
                        let picture = Prey.image(prey, tick: t, scale: scale)
                        picture.draw(in: NSRect(origin: NSPoint(x: w * CGFloat(t + 1) - picture.size.width, y: y), size: picture.size))
                    }
                }
            }
            return true
        }
    }
}
