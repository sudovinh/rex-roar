import Foundation

/// Sends the critter hunting along the menu bar when nothing needs you, and runs it home
/// when something does. A small creature appears, the critter chases it, the creature
/// bolts once or twice, and then it is caught and eaten. Advance it once per animation frame. It only decides where the
/// critter is and what it is doing; the app draws it. The idea is Nudge Lamp's.
public struct Wander {
    public enum Phase: Equatable {
        case home
        /// Still in its slot, legs out, about to leave.
        case standUp(Int)
        case hopOut(Int)
        /// Going after the prey.
        case chase
        /// Caught it.
        case chomp(Int)
        case pause(Int)
        case strollHome
        /// Something happened: it runs back at `speed` points per frame.
        case panicHome(speed: Double)
        case hopIn(Int)
    }

    /// The small creature being hunted.
    public struct Prey: Equatable {
        /// Its left edge, in screen points.
        public var x: Double
        /// Which creature, to pick a sprite.
        public var kind: Int
        /// 1 facing right, -1 facing left.
        public var facing = 1
        public var fleeing = false
        /// Where it is bolting to.
        var target: Double
        /// How many more times it will bolt before it gives up.
        var flees: Int

        public init(x: Double, kind: Int, facing: Int = 1, fleeing: Bool = false, target: Double? = nil, flees: Int = 0) {
            self.x = x
            self.kind = kind
            self.facing = facing
            self.fleeing = fleeing
            self.target = target ?? x
            self.flees = flees
        }
    }

    public struct Frame: Equatable {
        /// False while the critter is in its menu bar slot.
        public var away = false
        /// The sprite's left edge, in screen points.
        public var x = 0.0
        /// Rows above the ground, negative is up.
        public var dy = 0
        public var legs = false
        public var moving = false
        public var running = false
        /// 1 facing right, -1 facing left.
        public var facing = 1
        public var tick = 0
        public var prey: Prey?
        /// Mouth full: it just caught the prey.
        public var chomp = false

        public init() {}
    }

    static let hopArc = [-1, -2, -2, -1, 0]
    /// A run home takes at most this many frames, from anywhere.
    static let panicFrames = 24.0

    public private(set) var phase = Phase.home
    public private(set) var x = 0.0
    private var facing = -1
    private var tick = 0
    private var stops = 0
    private var prey: Prey?
    private var rest: Int
    /// Frames to wait at home between walks.
    private let rests: ClosedRange<Int>

    /// `firstRest` is how long things must stay quiet before the first walk, in frames.
    public init(firstRest: Int = 240, rests: ClosedRange<Int> = 480...1440) {
        rest = firstRest
        self.rests = rests
    }

    public var isHome: Bool { phase == .home }

    /// - Parameters:
    ///   - home: the slot's left edge, in screen points.
    ///   - range: how far the sprite's left edge may go.
    ///   - stride: points per frame at a stroll.
    ///   - tunnel: sprite positions hidden behind the camera notch. The critter hurries
    ///     through and nothing stops in there.
    ///   - mayWalk: false when walking is off or an agent needs you.
    public mutating func step(
        home: Double, range: ClosedRange<Double>, tunnel: ClosedRange<Double>? = nil, stride: Double, mayWalk: Bool,
        using rng: inout some RandomNumberGenerator
    ) -> Frame {
        tick += 1
        if !mayWalk {
            switch phase {
            case .home, .panicHome, .hopIn: break
            case .standUp: phase = .home
            default:
                prey = nil
                phase = .panicHome(speed: max(3 * stride, abs(x - home) / Self.panicFrames))
            }
        }
        /// Keeps a spot on the bar and out from behind the notch, with room for the critter
        /// to stand beside it.
        func clamp(_ x: Double) -> Double {
            var x = min(max(x, range.lowerBound), range.upperBound)
            if let tunnel, x > tunnel.lowerBound - 9 * stride, x < tunnel.upperBound + 9 * stride {
                let before = tunnel.lowerBound - 9 * stride, after = tunnel.upperBound + 9 * stride
                x = (x - before < after - x && before >= range.lowerBound) || after > range.upperBound ? before : after
            }
            return x
        }
        func hidden(_ x: Double) -> Bool { tunnel?.contains(x) ?? false }
        /// A new creature, a short chase away from the critter on whichever side has room.
        func spawn(_ rng: inout some RandomNumberGenerator) -> Prey {
            var spot = clamp(x - 35 * stride)
            for _ in 0..<8 {
                let side = Bool.random(using: &rng) ? 1.0 : -1.0
                let far = x + side * Double.random(in: 35...90, using: &rng) * stride
                if range.contains(far) {
                    spot = clamp(far)
                    break
                }
            }
            return Prey(
                x: spot, kind: Int.random(in: 0..<3, using: &rng), target: spot,
                flees: Int.random(in: 1...2, using: &rng))
        }
        /// Moves toward `target` and says whether it got there.
        func move(_ x: inout Double, _ facing: inout Int, to target: Double, by step: Double) -> Bool {
            let step = hidden(x) ? 4 * step : step
            if abs(target - x) <= step {
                x = target
                return true
            }
            facing = target > x ? 1 : -1
            x += Double(facing) * step
            return false
        }

        var frame = Frame()
        switch phase {
        case .home:
            x = home
            if !mayWalk {
                rest = max(rest, rests.lowerBound / 2)
            } else {
                rest -= 1
                if rest <= 0 { phase = .standUp(0) }
            }
        case .standUp(let i):
            x = home
            frame.legs = true
            phase = i >= 5 ? .hopOut(0) : .standUp(i + 1)
        case .hopOut(let i):
            frame.away = true
            x = home
            frame.dy = Self.hopArc[i]
            if i + 1 < Self.hopArc.count {
                phase = .hopOut(i + 1)
            } else {
                stops = Int.random(in: 2...4, using: &rng)
                prey = spawn(&rng)
                phase = .chase
            }
        case .chase:
            frame.away = true
            frame.moving = true
            guard var quarry = prey else {
                phase = .strollHome
                break
            }
            // The critter's mouth is at its front, so it stops short of the prey on either side.
            let reach = min(max(quarry.x > x ? quarry.x - 7 * stride : quarry.x + 2 * stride, range.lowerBound), range.upperBound)
            if quarry.fleeing {
                let dash = (hidden(quarry.x) ? 10 : 2.5) * stride
                if abs(quarry.target - quarry.x) <= dash {
                    quarry.x = quarry.target
                    quarry.fleeing = false
                } else {
                    quarry.x += Double(quarry.facing) * dash
                }
            } else if quarry.flees > 0, abs(reach - x) < 12 * stride {
                // Spotted: it bolts away from the critter, or back past it when cornered.
                quarry.flees -= 1
                var away = quarry.x >= x ? 1.0 : -1.0
                let dash = Double.random(in: 25...45, using: &rng) * stride
                if abs(clamp(quarry.x + away * dash) - quarry.x) < 10 * stride { away = -away }
                quarry.target = clamp(quarry.x + away * dash)
                quarry.facing = quarry.target >= quarry.x ? 1 : -1
                quarry.fleeing = true
            }
            frame.running = quarry.fleeing
            prey = quarry
            if move(&x, &facing, to: reach, by: quarry.fleeing ? 1.5 * stride : stride), !quarry.fleeing {
                prey = nil
                phase = .chomp(0)
            }
        case .chomp(let i):
            frame.away = true
            frame.chomp = true
            if i >= 9 {
                stops -= 1
                phase = stops <= 0 ? .strollHome : .pause(Int.random(in: 16...40, using: &rng))
            } else {
                phase = .chomp(i + 1)
            }
        case .pause(let left):
            frame.away = true
            if left <= 1 {
                prey = spawn(&rng)
                phase = .chase
            } else {
                phase = .pause(left - 1)
            }
        case .strollHome:
            frame.away = true
            frame.moving = true
            if move(&x, &facing, to: home, by: stride) { phase = .hopIn(0) }
        case .panicHome(let speed):
            frame.away = true
            frame.moving = true
            frame.running = true
            if move(&x, &facing, to: home, by: speed) { phase = .hopIn(0) }
        case .hopIn(let i):
            frame.away = true
            x = home
            frame.dy = Self.hopArc[i]
            if i + 1 < Self.hopArc.count {
                phase = .hopIn(i + 1)
            } else {
                // Back in the slot: the frame that reaches home is no longer away, so
                // nothing is left drawn outside it.
                frame.away = false
                phase = .home
                rest = Int.random(in: rests, using: &rng)
            }
        }
        frame.x = x
        frame.legs = frame.legs || frame.away
        frame.facing = facing
        frame.tick = tick
        frame.prey = prey
        return frame
    }
}
