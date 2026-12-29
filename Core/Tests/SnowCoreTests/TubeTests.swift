import XCTest
import simd
@testable import SnowCore

final class TubeTests: XCTestCase {
    private var park: Course { SnowCoreTests.named(Courses.neonBowl) }

    /// Dropped onto the roof, a racer rides it; steered to the side, they slide off and never end up inside.
    func testRoofsCarryAndLetGo() {
        for c in SnowCoreTests.courses { for t in c.spec.tunnels where t.onRun {
            let d = t.start + 14, p = c.tunnelPath(d)!
            var r = Racer(course: c); r.debugPlace(x: p.x, d: d, y: p.floor + 9, speed: 15)
            for _ in 0..<150 { r.step(RacerInput()); if let q = c.tunnelPath(r.state.distance), q.covered { XCTAssertGreaterThan(r.state.position.y, q.floor + 6, "\(c.spec.name) at \(r.state.distance)") } }
            for steer in [Float(-1), 1] {
                var s = Racer(course: c); s.debugPlace(x: p.x, d: d, y: p.floor + 7.1, speed: 14, toward: p.x + steer * 5, at: d + 10); var off = false
                for _ in 0..<240 {
                    s.step(RacerInput()); guard let q = c.tunnelPath(s.state.distance), q.covered else { break }
                    let dx = abs(s.state.position.x - q.x), up = s.state.position.y - q.floor
                    if up < 4 { off = true; XCTAssertGreaterThan(dx, Tunnel.half, "\(c.spec.name) fell through at \(s.state.distance)") }
                }
                XCTAssertTrue(off, c.spec.name)
            }
        } }
    }

    /// Head on from outside, a tube is a wall. From inside, too.
    func testTubeWallsHoldFromBothSides() {
        for t in park.spec.tunnels where t.onRun { for side in [Float(-1), 1] {
            let d = t.start + 14, p = park.tunnelPath(d)!
            for (from, to, inside) in [(p.x + side * 8, p.x, false), (p.x, p.x + side * 12, true)] {
                var r = Racer(course: park); r.debugPlace(x: from, d: d, y: park.surface(x: from, z: -d).height, speed: 18, toward: to, at: d + 12)
                for _ in 0..<150 {
                    r.step(RacerInput()); guard let q = park.tunnelPath(r.state.distance), q.covered else { break }
                    let dx = abs(r.state.position.x - q.x)
                    if inside { XCTAssertLessThan(dx, 4.85); XCTAssertTrue(r.state.tubed) } else { XCTAssertGreaterThan(dx, Tunnel.half) }
                }
            }
        } }
    }

    /// Steering one way and holding it leads up the wall, over the top and down the other side, on either side and with every racer.
    func testFastRacersGoRightRound() {
        for c in SnowCoreTests.courses { for t in c.spec.tunnels { for who in [Handling.penguin, .capybara, .walrus] { for side in [Float(-1), 1] {
            var d = t.start; while c.tunnelPath(d)?.covered != true { d += 0.5 }; d += 1
            let p = c.tunnelPath(d)!; var r = Racer(course: c, handling: who); r.debugPlace(x: p.x, d: d, y: p.floor + 0.05, speed: 24); var over = false
            while let q = c.tunnelPath(r.state.distance), q.covered, r.state.elapsed < 20 {
                r.step(RacerInput(steer: side)); guard r.state.tubed else { break }
                let e = simd_length(SIMD2((r.state.position.x - q.x) / 4.85, (r.state.position.y - q.floor - 2.5) / 4.3)); XCTAssertLessThan(e, 1.02, "\(c.spec.name) out through the wall at \(r.state.distance)")
                if r.state.normal.y < -0.9, !r.state.airborne { over = true }
                if !r.state.airborne { let k = Snapshot(r.state), ghost = k.state(toward: k, 0, on: c); XCTAssertTrue(ghost.tubed); XCTAssertGreaterThan(simd_dot(ghost.normal, r.state.normal), 0.98, "a ghost looks the same") }
            }
            XCTAssertTrue(over, "\(c.spec.name) \(t.start) \(side)")
        } } } }
    }

    /// Too slow for the roof, a racer drops off it and lands the right way up. Letting go leads back to the floor.
    func testSlowRacersComeDown() {
        let t = park.spec.tunnels[0], d = t.start + 20, p = park.tunnelPath(d)!
        var r = Racer(course: park); r.debugPlace(x: p.x, d: d, y: p.floor + 6.69, speed: 9); r.debugRide(park)
        for _ in 0..<40 { r.step(RacerInput(brake: true)) }
        XCTAssertLessThan(r.state.position.y, park.tunnelPath(r.state.distance)!.floor + 6)
        for _ in 0..<130 { r.step(RacerInput()) }; XCTAssertFalse(r.state.airborne); XCTAssertGreaterThan(r.state.normal.y, 0.6)
        var s = Racer(course: park); s.debugPlace(x: p.x + 4.7, d: d, y: p.floor + 2.5, speed: 20); s.debugRide(park)
        for _ in 0..<270 { s.step(RacerInput()); XCTAssertTrue(s.state.tubed) }
        XCTAssertGreaterThan(s.state.normal.y, 0.6, "settles towards the floor")
    }

    /// Upside down at the end, a racer flies out, stays over the run and lands on their belly.
    func testTheEndOfATubeLandsOnTheBelly() {
        for t in park.spec.tunnels where t.onRun { for side in [Float(-1), 0, 1] {
            let d = t.end - 24, p = park.tunnelPath(d)!
            var r = Racer(course: park); r.debugPlace(x: p.x, d: d, y: p.floor + 6.69, speed: 28); r.debugRide(park); var flew = false
            while r.state.distance < t.end + 60 {
                r.step(RacerInput(steer: r.state.tubed ? side : 0))
                if !r.state.tubed { flew = flew || r.state.airborne; XCTAssertGreaterThan(r.state.normal.y, 0.3) }
            }
            XCTAssertTrue(flew); XCTAssertGreaterThan(r.state.normal.y, 0.7); XCTAssertLessThan(park.outside(x: r.state.position.x, d: r.state.distance), 3, "\(t.start) \(side)")
        } }
    }

    /// Hard against the outside of a tube, or the side of a big ramp, a racer still slides down to the ground, even steering into it.
    func testWallsOutsideDoNotHoldAnyone() {
        for t in park.spec.tunnels where t.onRun { for side in [Float(-1), 1] { for speed in [Float(4), 12, 22] { for steer in [Float(0), 1] {
            let d = t.start + 14, x = park.tunnelPath(d)!.x + side * 5.3
            var r = Racer(course: park); r.debugPlace(x: x, d: d, y: park.surface(x: x, z: -d).height, speed: speed)
            for _ in 0..<150 { r.step(RacerInput(steer: -side * steer)) }
            guard let q = park.tunnelPath(r.state.distance), q.covered else { continue }
            XCTAssertLessThan(r.state.position.y - q.floor, 0.95, "\(t.start) at \(speed), steering \(steer)")
        } } } }
    }

    /// The big ramps in front of some tubes throw a racer at a normal pace onto the roof.
    func testBigRampsReachTheRoof() {
        for k in park.kickers where k.height > 4 {
            let t = park.spec.tunnels.first { $0.onRun && $0.start > k.d - 5 }!, x = park.center(k.d - 45)
            var r = Racer(course: park), top = false; r.debugPlace(x: x, d: k.d - 45, y: park.surface(x: x, z: 45 - k.d).height, speed: 19)
            while r.state.distance < t.end - 20, r.state.elapsed < 9 { r.step(RacerInput()); if let q = park.tunnelPath(r.state.distance), q.covered, !r.state.airborne, r.state.position.y > q.floor + 6 { top = true } }
            XCTAssertTrue(top, "ramp at \(k.d)")
        }
    }

    /// Nothing to run into stands in a tube, on its roof or against its walls.
    func testTubesAreClear() {
        for c in SnowCoreTests.courses { for o in c.obstacles {
            guard let t = c.tunnelPath(-o.position.z), t.open > 0.3 else { continue }
            XCTAssertGreaterThan(abs(o.position.x - t.x) - o.radius, Tunnel.half + 0.4, "\(c.spec.name) \(o.look) at \(-o.position.z)")
        } }
    }

    func testNoTwoTubesOverlap() {
        for c in Courses.all { for (a, b) in zip(c.tunnels, c.tunnels.dropFirst()) { XCTAssertLessThan(a.end, b.start, c.name) } }
    }
}

extension Racer {
    /// Carries on along the wall of a tube from where it is.
    mutating func debugRide(_ c: Course) { let w = c.tubeWall(state.position)!; state.tubed = true; state.normal = w.normal; state.position += w.normal * w.depth; state.velocity = c.facing(state.heading, up: w.normal, at: state.position, tubed: true) * state.speed }
}
