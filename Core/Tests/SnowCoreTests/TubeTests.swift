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
                    if inside { XCTAssertLessThan(dx, Tunnel.half + 0.3) } else { XCTAssertGreaterThan(dx, Tunnel.half) }
                }
            }
        } }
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

    func testNoTwoTubesOverlap() {
        for c in Courses.all { for (a, b) in zip(c.tunnels, c.tunnels.dropFirst()) { XCTAssertLessThan(a.end, b.start, c.name) } }
    }
}
