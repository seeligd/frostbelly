import XCTest
import simd
@testable import SnowCore

final class SnowCoreTests: XCTestCase {
    static let course = Course(spec: Courses.firstLight)
    var course: Course { Self.course }

    private func run(_ racer: inout Racer, seconds: Float, _ input: (RacerState) -> RacerInput) {
        for _ in 0..<Int(seconds * 120) { racer.step(input(racer.state)) }
    }

    static let courses = Courses.all.map { Course(spec: $0) }

    func testAutopilotFinishesEveryCourse() {
        let pilot = Autopilot()
        for course in Self.courses {
            var racer = Racer(course: course), maxSpeed: Float = 0, longest: Float = 0, crashes = 0, resets = 0
            for _ in 0..<(180 * 120) where !racer.state.finished {
                racer.step(pilot.input(for: racer.state, on: course, collected: racer.collected))
                maxSpeed = max(maxSpeed, racer.state.speed); longest = max(longest, racer.state.airTime)
                for e in racer.events { switch e { case .hitTree, .hitRock: crashes += 1; case .respawned: resets += 1; print("  reset near", racer.state.distance); default: break } }
                racer.events.removeAll()
            }
            print("\(course.spec.name): time \(racer.state.elapsed) max \(maxSpeed) m/s, longest air \(longest)s, crashes \(crashes), resets \(resets), fish \(racer.state.fishCount)/\(course.fish.count)")
            XCTAssertTrue(racer.state.finished, course.spec.name)
            XCTAssertLessThan(racer.state.elapsed, 130, course.spec.name)
            XCTAssertLessThan(maxSpeed, 48, course.spec.name)
            XCTAssertGreaterThan(longest, 0.6, course.spec.name)
            XCTAssertGreaterThan(racer.state.fishCount, course.fish.count / 4, course.spec.name)
        }
    }

    func testSimulationIsDeterministic() {
        var a = Racer(course: course), b = Racer(course: Course(spec: Courses.firstLight))
        let input: (RacerState) -> RacerInput = { RacerInput(steer: sin($0.elapsed * 2), paddle: $0.elapsed < 3, jump: $0.elapsed.truncatingRemainder(dividingBy: 3) < 0.4) }
        run(&a, seconds: 30, input); run(&b, seconds: 30, input)
        XCTAssertEqual(a.state.position, b.state.position)
    }

    func testSteeringRightMovesRight() {
        var racer = Racer(course: course)
        run(&racer, seconds: 3) { _ in RacerInput(paddle: true) }
        let before = racer.state.heading
        run(&racer, seconds: 0.6) { _ in RacerInput(steer: 1) }
        XCTAssertGreaterThan(racer.state.heading, before + 0.2)
        XCTAssertGreaterThan(racer.state.velocity.x, 0)
    }

    private func moving() -> Racer { var r = Racer(course: course); run(&r, seconds: 4) { _ in RacerInput(paddle: true) }; r.events = []; return r }

    func testFlickUpJumpsAndAirFlickEarnsBoost() {
        var r = moving()
        r.step(RacerInput(flick: .up)); XCTAssertTrue(r.state.airborne)
        run(&r, seconds: 0.1) { _ in RacerInput() }
        r.step(RacerInput(flick: .down)); XCTAssertEqual(r.state.trick, .down)
        run(&r, seconds: 1.6) { _ in RacerInput() }
        XCTAssertEqual(r.state.tricks, 1); XCTAssertTrue(r.events.contains(.landedTricks(1)))
    }

    func testFlickUpAfterTouchingDownOnlyJumps() {
        var r = moving()
        run(&r, seconds: 0.05) { _ in RacerInput(jump: true) }      // the finger lands first
        r.step(RacerInput(flick: .up))
        run(&r, seconds: 0.5) { _ in RacerInput() }
        XCTAssertTrue(r.state.airborne); XCTAssertNil(r.state.trick); XCTAssertEqual(r.state.tricks, 0)
        XCTAssertEqual(r.events.filter { if case .jumped = $0 { true } else { false } }.count, 1)
    }

    func testSideFlickFromSnowHopsIntoSpin() {
        var r = moving()
        r.step(RacerInput(flick: .left)); run(&r, seconds: 1.8) { _ in RacerInput() }
        XCTAssertEqual(r.state.tricks, 1); XCTAssertFalse(r.events.contains(.tumbled))
    }

    private func hops(_ r: Racer) -> Int { r.events.filter { if case .jumped = $0 { true } else { false } }.count }
    private func fly(_ handling: Handling = Handling()) -> Racer {
        var r = Racer(course: course, handling: handling); run(&r, seconds: 5) { _ in RacerInput(paddle: true) }; r.events = []
        r.step(RacerInput(flick: .up)); run(&r, seconds: 0.1) { _ in RacerInput() }
        return r
    }

    func testTapInTheAirDoesTheSignatureMoveAndLands() {
        for h in [Handling.penguin, .capybara, .walrus] {
            var r = fly(h)
            run(&r, seconds: 0.08) { _ in RacerInput(jump: true) }; r.step(RacerInput())
            XCTAssertEqual(r.state.trick, .signature)
            run(&r, seconds: 2) { _ in RacerInput() }
            XCTAssertTrue(r.events.contains(.landedTricks(1))); XCTAssertFalse(r.events.contains(.tumbled)); XCTAssertEqual(hops(r), 1)
        }
    }

    func testTapJustBeforeLandingIsHarmless() {
        var r = fly()
        for _ in 0..<400 where r.state.airborne {
            let gap = r.state.position.y - course.surface(x: r.state.position.x, z: r.state.position.z).height
            r.step(RacerInput(jump: gap < 0.8 && gap > 0.3 && r.state.velocity.y < -3))
        }
        XCTAssertFalse(r.events.contains(.tumbled)); XCTAssertEqual(r.state.tricks, 0)
    }

    func testFlickInTheAirIsNotMistakenForATap() {
        var r = fly()
        run(&r, seconds: 0.08) { _ in RacerInput(jump: true) }      // the finger lands, then flicks away
        r.step(RacerInput(flick: .left)); XCTAssertEqual(r.state.trick, .left)
        run(&r, seconds: 0.5) { _ in RacerInput() }; XCTAssertNotEqual(r.state.trick, .signature)
    }

    /// Straight line on a slope, no steering: seconds to 10 m/s, and speed after a long run.
    func testCharactersFeelDifferentButFinishClose() {
        let all: [(String, Handling)] = [("penguin", .penguin), ("capybara", .capybara), ("walrus", .walrus)]
        var launch: [String: Float] = [:], turned: [String: Float] = [:], apex: [String: Float] = [:]
        for (name, h) in all {
            var r = Racer(course: course, handling: h)
            while r.state.speed < 10, r.state.elapsed < 20 { r.step(RacerInput(paddle: true)) }
            launch[name] = r.state.elapsed
            let from = r.state.heading; run(&r, seconds: 0.5) { _ in RacerInput(steer: 1) }; turned[name] = r.state.heading - from
            var j = fly(h), top: Float = 0
            while j.state.airborne { j.step(RacerInput()); top = max(top, j.state.position.y - course.surface(x: j.state.position.x, z: j.state.position.z).height) }
            apex[name] = top
        }
        XCTAssertGreaterThan(launch["walrus"]!, launch["penguin"]!); XCTAssertGreaterThan(launch["penguin"]!, launch["capybara"]!)
        XCTAssertGreaterThan(turned["penguin"]!, turned["capybara"]!); XCTAssertGreaterThan(turned["capybara"]!, turned["walrus"]!)
        XCTAssertGreaterThan(apex["capybara"]!, apex["penguin"]!); XCTAssertGreaterThan(apex["penguin"]!, apex["walrus"]!)
        print("launch", launch, "turn", turned, "apex", apex)
        let pilot = Autopilot(); var fastest: [Float] = [0, 0, 0], overall = fastest
        for c in Self.courses {
            var times: [Float] = [], tops: [Float] = []
            for (_, h) in all {
                // Average a few slightly different lines: one crash should not decide the comparison.
                var total: Float = 0, best: Float = 0
                for nudge in stride(from: Float(-0.075), through: 0.076, by: 0.01) {
                    var r = Racer(course: c, handling: h)
                    while !r.state.finished, r.state.elapsed < 180 {
                        var i = pilot.input(for: r.state, on: c, collected: r.collected); i.steer = clamp(i.steer + nudge, -1, 1)
                        r.step(i); best = max(best, r.state.speed); r.events.removeAll()
                    }
                    XCTAssertTrue(r.state.finished); total += r.state.elapsed
                }
                times.append(total / 16); tops.append(best)
            }
            print(c.spec.name, "times", times, "top", tops)
            XCTAssertLessThan(times.max()! / times.min()!, 1.11, c.spec.name)
            for i in 0..<3 { overall[i] += times[i] }
            for i in 0..<3 { fastest[i] += tops[i] / Float(Self.courses.count) }
        }
        // Courses may suit one racer, but nobody may be the best choice everywhere.
        XCTAssertLessThan(overall.max()! / overall.min()!, 1.03)
        // Averaged, because one lucky line can decide the top speed of a single course.
        XCTAssertGreaterThan(fastest[2], max(fastest[0], fastest[1]) + 0.5, "the walrus should be fastest flat out")
    }

    /// Lands a combo, then meets a tree: nothing may be left of it.
    func testCrashingAfterACombosTakesItAway() {
        func crash(after seconds: Float) -> (Racer, tricks: Int) {
            var r = Racer(course: course)
            // Drive the autopilot until it lands a trick, wait, then steer for the nearest obstacle.
            let pilot = Autopilot()
            while !r.events.contains(where: { if case .landedTricks = $0 { true } else { false } }), r.state.elapsed < 90 { r.events = []; r.step(pilot.input(for: r.state, on: course, collected: r.collected)) }
            r.events = []
            run(&r, seconds: seconds) { _ in RacerInput() }
            let before = r.state.tricks
            let tree = course.obstacles.first { $0.kind == .tree && abs($0.position.x - course.center(-$0.position.z)) < 30 && -$0.position.z > 100 }!, d = -tree.position.z - 1.5
            r.debugPlace(x: tree.position.x, d: d, y: course.surface(x: tree.position.x, z: -d).height, speed: 12)
            run(&r, seconds: 0.15) { _ in RacerInput() }
            XCTAssertTrue(r.events.contains { if case .hitTree = $0 { true } else { false } })
            return (r, before)
        }
        let (soon, had) = crash(after: 0.4)
        XCTAssertGreaterThan(had, 0); XCTAssertLessThan(soon.state.tricks, had); XCTAssertEqual(soon.state.boost, 0, accuracy: 0.01); XCTAssertTrue(soon.events.contains(.comboLost))
        let (late, kept) = crash(after: 1.5)
        XCTAssertEqual(late.state.tricks, kept); XCTAssertFalse(late.events.contains(.comboLost))
    }

    func testPitsSwallowAndBridgesCarry() {
        for c in Self.courses { for p in c.spec.pits {
            let middle = p.d + p.length / 2, hole = c.center(middle) + (p.width > 0 ? p.u : (p.bridge!.u > 0 ? -6 : 6))
            let rim = c.pitRim(x: hole, z: -middle)
            XCTAssertNotNil(rim, c.spec.name)
            XCTAssertGreaterThan(rim! - c.surface(x: hole, z: -middle).height, 8, c.spec.name)
            var r = Racer(course: c); r.debugPlace(x: hole, d: middle, y: rim!, speed: 3)
            for _ in 0..<400 where !r.events.contains(.respawned) { r.step(RacerInput()) }
            XCTAssertTrue(r.events.contains(.fell), c.spec.name); XCTAssertGreaterThan(r.state.distance, p.end, c.spec.name)
            XCTAssertNil(c.pitRim(x: r.state.position.x, z: r.state.position.z))
            if let b = p.bridge {
                var s = Racer(course: c); let x = c.center(p.d - 6) + b.u
                s.debugPlace(x: x, d: p.d - 6, y: c.surface(x: x, z: -(p.d - 6)).height, speed: 14, toward: c.center(p.end + 4) + b.u, at: p.end + 4)
                while s.state.distance < p.end + 3, s.state.elapsed < 5, !s.events.contains(.fell) { s.step(RacerInput()) }
                XCTAssertFalse(s.events.contains(.fell), "\(c.spec.name) bridge at \(p.d)"); XCTAssertGreaterThan(s.state.distance, p.end)
            }
        } }
    }

    func testTunnelIsARealShortcut() {
        for c in Self.courses {
            guard let t = c.spec.tunnel else { continue }
            func section(_ pilot: Autopilot) -> (time: Float, covered: Int) {
                var r = Racer(course: c), start: Float = 0, covered = 0
                while r.state.distance < t.end + 20, r.state.elapsed < 150 {
                    r.step(pilot.input(for: r.state, on: c, collected: [Bool](repeating: false, count: c.fish.count))); r.events = []
                    if r.state.distance < t.start - 20 { start = r.state.elapsed }
                    if let p = c.tunnelPath(r.state.distance), p.covered, abs(r.state.position.x - p.x) < 5 { covered += 1 }
                }
                return (r.state.elapsed - start, covered)
            }
            let run = section(Autopilot()), sled = section(Autopilot(takesTunnel: true))
            print("\(c.spec.name) tunnel: run \(run.time)s, tunnel \(sled.time)s, inside \(sled.covered) steps")
            XCTAssertGreaterThan(sled.covered, 200, c.spec.name); XCTAssertLessThan(sled.time, run.time - 0.5, c.spec.name)
        }
    }

    func testMagnetReelsFishIn() {
        let c = Self.courses[0], magnet = c.powerUps.first { $0.kind == .magnet }!
        var r = Racer(course: c), farthest: Float = 0, arrived = 0, last: [Int: Float] = [:]
        r.debugPlace(x: magnet.position.x, d: -magnet.position.z - 1, y: magnet.position.y - 0.95, speed: 14)
        for _ in 0..<(4 * 120) {
            r.step(RacerInput())
            for p in r.pulled {
                let gap = simd_distance(r.position(of: p), r.state.position)
                if last[p.fish] == nil { farthest = max(farthest, gap) }
                last[p.fish] = gap
            }
            for e in r.events { if case .fish(let i) = e, let gap = last[i] { arrived += 1; XCTAssertLessThan(gap, 2.5, "fish \(i) vanished before reaching the racer") } }
            r.events = []
        }
        XCTAssertGreaterThan(arrived, 3); XCTAssertGreaterThan(farthest, 6)
        XCTAssertEqual(r.state.fishCount, r.collected.filter { $0 }.count)
    }

    /// Seconds for a racer left on the bank, hands off, to slide back onto the run; nil if it never does.
    private func slideBack(_ c: Course, d: Float, side: Float, speed: Float, handling: Handling = Handling(), heading: Float = 0) -> Float? {
        let x = c.center(d) + side * (c.halfWidth(d) + 5)
        var r = Racer(course: c, handling: handling)
        r.debugPlace(x: x, d: d, y: c.surface(x: x, z: -d).height, speed: speed, toward: x + sin(heading) * 10, at: d + cos(heading) * 10)
        for i in 0..<(8 * 120) {
            r.step(RacerInput())
            if r.events.contains(.respawned) { return nil }
            if abs(r.state.position.x - c.center(r.state.distance)) < c.halfWidth(r.state.distance) * 0.7 { return Float(i) / 120 }
        }
        return nil
    }

    func testBanksSlideYouBackIntoTheValley() {
        var slow: [String] = [], total = 0
        for (n, places) in [(0, [Float(300), 620]), (1, [200, 560]), (2, [300, 560]), (3, [280, 850])] {
            let c = Self.courses[n]
            for d in places { for side in [Float(-1), 1] { for speed in [Float(0), 6, 15, 25] { for h in [Handling.penguin, .walrus] {
                let t = slideBack(c, d: d, side: side, speed: speed, handling: h); total += 1
                if t == nil || t! > 5 { slow.append("\(c.spec.name) d \(d) side \(side) speed \(speed): \(t.map { "\($0) s" } ?? "never")") }
            } } } }
        }
        print("BANK slow \(slow.count) of \(total)", slow)
        // A few starts run straight into the trees; everything else must come back by itself.
        XCTAssertLessThan(slow.count, total / 12)
    }

    func testSteeringNeverTurnsYouBackUpTheHill() {
        for c in Self.courses { for side in [Float(-1), 1] { for steer in [Float(-1), 1] {
            let d: Float = 300, x = c.center(d) + side * (c.halfWidth(d) + 4)
            var r = Racer(course: c, handling: .penguin); r.debugPlace(x: x, d: d, y: c.surface(x: x, z: -d).height, speed: 15)
            var most: Float = 0
            for _ in 0..<360 { r.step(RacerInput(steer: steer)); if r.events.contains(where: { if case .hitTree = $0 { true } else { false } }) { break }; most = max(most, abs(r.state.heading)) }
            XCTAssertLessThan(most, 1.8, c.spec.name)
        } } }
    }

    /// Both ways on the open run should feel the same.
    func testSteeringIsEven() {
        func turned(_ steer: Float) -> Float { var r = moving(); let from = r.state.heading; run(&r, seconds: 0.5) { _ in RacerInput(steer: steer) }; return abs(r.state.heading - from) }
        XCTAssertEqual(turned(1), turned(-1), accuracy: 0.15)
    }

    func testNothingStandsInAPitOrTheTunnel() {
        for c in Self.courses { for o in c.obstacles {
            XCTAssertNil(c.pitRim(x: o.position.x, z: o.position.z), "\(c.spec.name) obstacle at \(-o.position.z)")
            if let t = c.tunnelPath(-o.position.z), t.open > 0.05 { XCTAssertGreaterThan(abs(o.position.x - t.x), 3.5 + o.radius, "\(c.spec.name) obstacle in the tunnel at \(-o.position.z)") }
        } }
    }

    func testGhostSurvivesSavingAndFollowsTheRun() {
        var r = Racer(course: course, handling: .walrus), g = GhostRun(character: 2), path: [SIMD3<Float>] = []
        let pilot = Autopilot()
        for _ in 0..<(20 * 120) { r.step(pilot.input(for: r.state, on: course, collected: r.collected)); g.record(r.state); path.append(r.state.position) }
        g.time = r.state.elapsed
        let back = GhostRun(data: g.data)
        XCTAssertEqual(back?.samples, g.samples); XCTAssertEqual(back?.character, 2); XCTAssertEqual(back?.time, g.time)
        for i in stride(from: 0, to: path.count - 8, by: 37) {
            XCTAssertLessThan(simd_distance(back!.state(at: Float(i) / 120, on: course)!.position, path[i]), 0.12)
        }
        XCTAssertNil(g.state(at: 60, on: course))
        XCTAssertNil(GhostRun(data: g.data.dropLast(4))); XCTAssertNil(GhostRun(data: Data(repeating: 255, count: 64))); XCTAssertNil(GhostRun(data: Data()))
    }

    func testLandingMidTrickTumbles() {
        var r = moving()
        r.step(RacerInput(flick: .up))
        for _ in 0..<400 where r.state.airborne {       // start the trick just above the snow
            let gap = r.state.position.y - course.surface(x: r.state.position.x, z: r.state.position.z).height
            r.step(RacerInput(flick: gap < 0.6 && r.state.velocity.y < -3 && r.state.trick == nil ? .left : nil))
        }
        XCTAssertTrue(r.events.contains(.tumbled)); XCTAssertEqual(r.state.tricks, 0)
    }

    func testPowerUpsAreReachableAndWork() {
        for c in Self.courses {
            XCTAssertEqual(Set(c.powerUps.map(\.kind)).count, 3, c.spec.name)
            for p in c.powerUps {
                XCTAssertLessThan(abs(p.position.x - c.center(-p.position.z)), c.halfWidth(-p.position.z), c.spec.name)
                c.forObstacles(nearZ: p.position.z) { o in
                    XCTAssertGreaterThan(simd_distance(SIMD2(p.position.x, p.position.z), SIMD2(o.position.x, o.position.z)), o.radius + 1, "\(c.spec.name) power at \(-p.position.z)")
                }
            }
        }
    }

    func testLongerHoldJumpsHigher() {
        func apex(_ hold: Float) -> Float {
            var r = Racer(course: course), top: Float = 0
            run(&r, seconds: hold) { _ in RacerInput(jump: true) }
            for _ in 0..<240 { r.step(RacerInput()); top = max(top, r.state.position.y - course.surface(x: r.state.position.x, z: r.state.position.z).height) }
            return top
        }
        let tap = apex(0.05), hold = apex(0.7)
        XCTAssertGreaterThan(tap, 0.4); XCTAssertGreaterThan(hold, tap * 1.8)
    }

    func testBrakingSlowsAndRacerStaysOnSurface() {
        var a = Racer(course: course)
        run(&a, seconds: 6) { _ in RacerInput(paddle: true) }
        var b = a
        run(&a, seconds: 1) { _ in RacerInput() }; run(&b, seconds: 1) { _ in RacerInput(brake: true) }
        XCTAssertLessThan(b.state.speed, a.state.speed - 3)
        XCTAssertGreaterThan(b.state.position.y - course.surface(x: b.state.position.x, z: b.state.position.z).height, -0.01)
    }

    func testAuthoredLinesAreClearOfObstacles() {
        for course in Self.courses { for f in course.fish {
            course.forObstacles(nearZ: f.z) { o in
                XCTAssertGreaterThan(simd_distance(SIMD2(f.x, f.z), SIMD2(o.position.x, o.position.z)), o.radius + 0.5, "\(course.spec.name) fish at d=\(-f.z) u=\(f.x - course.center(-f.z)) \(o.kind)")
            }
        } }
    }
}
