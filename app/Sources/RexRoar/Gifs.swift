import AppKit
import ImageIO
import RexRoarCore

// `RexRoar --gifs DIR` draws the README's animations with the app's own renderer: one GIF
// per mood, all four side by side, and a hunt.

/// The same numbers every run, so the hunt GIF only changes when the code does.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension Critter {
    /// The GIFs show a dark menu bar, so the body is drawn light.
    private static let dark = NSAppearance(named: .darkAqua)
    private static let bar = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1)

    private func frame(_ width: CGFloat, _ height: CGFloat, _ draw: @escaping () -> Void) -> CGImage? {
        NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
            Self.bar.setFill()
            rect.fill()
            draw()
            return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func write(_ frames: [CGImage], to url: URL) throws {
        let gif = "com.compuserve.gif" as CFString
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, gif, frames.count, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let key = kCGImagePropertyGIFDictionary
        CGImageDestinationSetProperties(out, [key: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        // GIF delays are whole hundredths of a second: 0.12 is the nearest to 8 a second.
        let delay = [key: [kCGImagePropertyGIFUnclampedDelayTime: 0.12, kCGImagePropertyGIFDelayTime: 0.12]] as CFDictionary
        frames.forEach { CGImageDestinationAddImage(out, $0, delay) }
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// A mood plays each of its loops in turn, 6 seconds apiece.
    private func pose(_ mood: Mood, at t: Int) -> Pose {
        let loops = Loop.loops(for: mood)
        return loops[(t / 48) % loops.count].pose(at: t % 48)
    }

    func writeGifs(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let moods: [(Mood, String)] = [(.idle, "idle"), (.working, "working"), (.done, "finished"), (.blocked, "blocked")]
        let ticks = 96

        // One per mood, for the table.
        let scale: CGFloat = 5, w = CGFloat(Self.columns) * scale, h = CGFloat(Self.rows) * scale
        for (mood, name) in moods {
            let frames = (0..<ticks).compactMap { t in
                frame(w, h) { self.image(self.pose(mood, at: t), scale: scale, appearance: Self.dark).draw(in: NSRect(x: 0, y: 0, width: w, height: h)) }
            }
            try write(frames, to: folder.appendingPathComponent("\(name).gif"))
        }

        // All four side by side, named underneath.
        let big: CGFloat = 8, cell = CGFloat(Self.columns) * big + 40, tall = CGFloat(Self.rows) * big
        let label: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor(white: 0.75, alpha: 1),
        ]
        let showcase = (0..<ticks).compactMap { t in
            frame(cell * 4, tall + 64) {
                for (i, (mood, name)) in moods.enumerated() {
                    let x = cell * CGFloat(i)
                    self.image(self.pose(mood, at: t), scale: big, appearance: Self.dark)
                        .draw(in: NSRect(x: x + 20, y: 16, width: cell - 40, height: tall))
                    let text = NSAttributedString(string: name, attributes: label)
                    text.draw(at: NSPoint(x: x + (cell - text.size().width) / 2, y: tall + 28))
                }
            }
        }
        try write(showcase, to: folder.appendingPathComponent("showcase.gif"))

        // A hunt: out of the slot on the right, after the prey, and home again.
        let px: CGFloat = 3, width: CGFloat = 720, sprite = CGFloat(Self.columns) * px, height = CGFloat(Self.rows) * px + 12
        let home = Double(width - sprite - 12)
        var wander = Wander(firstRest: 12, rests: 16...16), rng = Seeded(state: 7), hunt: [CGImage] = [], left = false
        for t in 0..<700 {
            let step = wander.step(home: home, range: 12...home, stride: Double(3 * px), mayWalk: true, using: &rng)
            // Stop the first time it is back home, after a breath.
            if left, wander.isHome, hunt.count % 8 == 0 { break }
            left = left || !wander.isHome
            if let image = frame(width, height, {
                // draw(in:) keeps these the right way up in a flipped picture; draw(at:) doesn't.
                func put(_ picture: NSImage, x: Double, y: CGFloat) {
                    picture.draw(in: NSRect(origin: NSPoint(x: x, y: y), size: picture.size))
                }
                let slot = step.away ? Pose(ghost: true) : step.legs ? Pose.walking(step, mood: .working) : Loop.walk.pose(at: t)
                put(self.image(slot, scale: px, appearance: Self.dark), x: home, y: 6)
                if let prey = step.prey {
                    let picture = Prey.image(prey, tick: step.tick, scale: px)
                    put(picture, x: prey.x, y: height - 6 - picture.size.height)
                }
                if step.away { put(self.image(.walking(step, mood: .working), scale: px, appearance: Self.dark), x: step.x, y: 6) }
            }) { hunt.append(image) }
        }
        try write(hunt, to: folder.appendingPathComponent("hunt.gif"))
    }
}
