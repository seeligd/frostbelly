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
                for e in racer.events { switch e { case .hitTree, .hitRock: crashes += 1; case .respawned: resets += 1; default: break } }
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
                XCTAssertGreaterThan(simd_distance(SIMD2(f.x, f.z), SIMD2(o.position.x, o.position.z)), o.radius + 0.5, "\(course.spec.name) fish at d=\(-f.z)")
            }
        } }
    }
}
