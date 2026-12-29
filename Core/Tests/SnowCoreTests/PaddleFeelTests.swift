import XCTest
@testable import SnowCore

final class PaddleFeelTests: XCTestCase {
    func testStartsOnceAndEndsOnce() {
        var feel = PaddleFeel(); var cues: [PaddleFeel.Cue] = []
        for i in 0..<200 { if let c = feel.update(held: true, speed: Float(i) * 0.1, airborne: (40..<60).contains(i)) { cues.append(c) } }
        XCTAssertEqual(cues, [.start, .done], "a hop on the way is not felt")
    }
    func testNothingWhenAlreadyFast() {
        var feel = PaddleFeel(); XCTAssertNil(feel.update(held: true, speed: 20, airborne: false)); XCTAssertNil(feel.update(held: false, speed: 2, airborne: false))
    }
    func testHoveringAroundTheLimitIsQuiet() {
        var feel = PaddleFeel(); var count = 0
        for i in 0..<100 where feel.update(held: true, speed: i % 2 == 0 ? 10.5 : 11.5, airborne: false) != nil { count += 1 }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(feel.update(held: true, speed: 3, airborne: false), .start, "slowed right down, after a crash")
        XCTAssertNil(feel.update(held: false, speed: 10, airborne: false)); XCTAssertEqual(feel.update(held: true, speed: 10, airborne: false), .start, "a new press")
    }
    func testWaitsForTheGround() {
        var feel = PaddleFeel(); XCTAssertNil(feel.update(held: true, speed: 3, airborne: true)); XCTAssertEqual(feel.update(held: true, speed: 3, airborne: false), .start)
    }
}
