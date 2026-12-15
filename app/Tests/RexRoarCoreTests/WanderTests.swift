import XCTest
@testable import RexRoarCore

final class WanderTests: XCTestCase {
    let home = 900.0, range = 400.0...1000.0, stride = 3.0
    var rng = SystemRandomNumberGenerator()

    func step(_ w: inout Wander, mayWalk: Bool = true) -> Wander.Frame {
        w.step(home: home, range: range, stride: stride, mayWalk: mayWalk, using: &rng)
    }

    func testStaysHomeWhenWalkingIsOff() {
        var w = Wander(firstRest: 2)
        for _ in 0..<100 {
            let f = step(&w, mayWalk: false)
            XCTAssertFalse(f.away)
            XCTAssertEqual(f.x, home)
        }
    }

    func testWaitsThenStandsUpBeforeLeaving() {
        var w = Wander(firstRest: 3)
        XCTAssertFalse(step(&w).legs)
        XCTAssertFalse(step(&w).legs)
        _ = step(&w)
        let standing = step(&w)
        XCTAssertTrue(standing.legs)
        XCTAssertFalse(standing.away, "legs pop out while it is still in its slot")
    }

    func testGoesOutStaysInRangeAndComesHome() {
        var w = Wander(firstRest: 1, rests: 5...5)
        var wentOut = false, cameBack = false
        for _ in 0..<5000 {
            let f = step(&w)
            if f.away {
                wentOut = true
                XCTAssertTrue(range.contains(f.x) || f.x == home)
                XCTAssertTrue(f.legs)
            } else if wentOut, w.isHome {
                cameBack = true
                break
            }
        }
        XCTAssertTrue(wentOut)
        XCTAssertTrue(cameBack)
    }

    func testHuntsPreyThatStaysOnTheBarAndCatchesIt() {
        var w = Wander(firstRest: 1, rests: 5...5)
        var sawPrey = false, sawItBolt = false, caught = false
        for _ in 0..<5000 where !caught {
            let f = step(&w)
            if let prey = f.prey {
                sawPrey = true
                sawItBolt = sawItBolt || prey.fleeing
                XCTAssertTrue(range.contains(prey.x))
            }
            if f.chomp {
                caught = true
                XCTAssertNil(f.prey, "eaten prey is gone")
            }
        }
        XCTAssertTrue(sawPrey)
        XCTAssertTrue(sawItBolt)
        XCTAssertTrue(caught)
    }

    func testNothingStopsBehindTheNotch() {
        let tunnel = 600.0...760.0
        var w = Wander(firstRest: 1, rests: 5...5)
        var hunts = 0
        for _ in 0..<20000 where hunts < 12 {
            let f = w.step(home: home, range: range, tunnel: tunnel, stride: stride, mayWalk: true, using: &rng)
            if let prey = f.prey, !prey.fleeing { XCTAssertFalse(tunnel.contains(prey.x)) }
            if f.chomp {
                XCTAssertFalse(tunnel.contains(f.x), "it eats where you can see it")
                hunts += 1
            }
        }
        XCTAssertGreaterThan(hunts, 0)
    }

    func testPreyVanishesWhenItRunsHome() {
        var w = Wander(firstRest: 1)
        var f = step(&w)
        for _ in 0..<2000 where f.prey == nil { f = step(&w) }
        XCTAssertNotNil(f.prey)
        XCTAssertNil(step(&w, mayWalk: false).prey)
    }

    func testRunsHomeQuicklyWhenSomethingNeedsYou() {
        var w = Wander(firstRest: 1)
        var f = step(&w)
        // Walk until it is well away from home.
        for _ in 0..<2000 where !(f.away && abs(f.x - home) > 100) { f = step(&w) }
        XCTAssertTrue(f.away)
        var frames = 0
        while !w.isHome, frames < 200 {
            f = step(&w, mayWalk: false)
            frames += 1
        }
        XCTAssertTrue(w.isHome)
        XCTAssertFalse(f.away, "the frame that gets home is drawn in the slot")
        XCTAssertNil(f.prey)
        XCTAssertLessThanOrEqual(frames, 24 + 5 + 1, "a run home plus the hop in")
    }
}
