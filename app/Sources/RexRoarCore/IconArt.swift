/// The app icon's pixel art: our own roaring dinosaur, drawn here and not taken from Rex,
/// so the icon is the same on every machine. Each character is one pixel, `.` is empty,
/// and the others are colours in `palette`. Faces right, as the menu bar sprite does.
public enum IconArt {
    public static let rows = [
        "......s.s.......",
        ".....gggggggg...",
        "....ggggggggggg.",
        "...sggwwggggggg.",
        "...gggwkgggggggg",
        "..sggggggggwmwmw",
        "..ggggggggmmmmm.",
        ".sgggggggggmwmw.",
        ".ggggggggggggg..",
        "....gbbbbbgggg..",
        "g...gbbbbbbg.g..",
        "gg.ggbbbbbbg....",
        "ggggggbbbbgg....",
        ".gggggggggg.....",
        ".....gg..gg.....",
        "....ggg.ggg.....",
    ]

    /// Colours as 0xRRGGBB.
    public static let palette: [Character: UInt32] = [
        "g": 0x4ADE80,  // body
        "b": 0xD9F99D,  // belly
        "s": 0xFB923C,  // back spikes
        "w": 0xFFFFFF,  // eye, teeth
        "k": 0x111827,  // pupil
        "m": 0xB91C1C,  // inside the mouth
    ]

    public static var width: Int { rows.map(\.count).max() ?? 0 }
    public static var height: Int { rows.count }

    /// The colour at column `x`, row `y` from the top, or nil where it's empty.
    public static func color(_ x: Int, _ y: Int) -> UInt32? {
        guard y >= 0, y < rows.count, x >= 0 else { return nil }
        let row = Array(rows[y])
        guard x < row.count else { return nil }
        return palette[row[x]]
    }
}
