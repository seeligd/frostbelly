import Foundation
import simd

/// The visible part of a racer at one instant, small enough to store or send many times a second.
public struct Snapshot: Sendable, Equatable {
    static let words = 13
    public var position = SIMD3<Float>.zero, velocity = SIMD3<Float>.zero
    public var heading: Float = 0, steer: Float = 0, charge: Float = 0, slip: Float = 0, airTime: Float = 0
    public var trick: Flick?, trickProgress: Float = 0
    public var airborne = false, braking = false, paddling = false, charging = false, boosting = false

    public init(_ s: RacerState) {
        position = s.position; velocity = s.velocity; heading = s.heading; steer = s.steer; charge = s.charge; slip = s.slip; airTime = s.airTime
        trick = s.trick; trickProgress = s.trickProgress
        airborne = s.airborne; braking = s.braking; paddling = s.paddling; charging = s.charging; boosting = s.boost > 0
    }

    var packed: [UInt32] {
        var flags: UInt32 = 0
        for (i, on) in [airborne, braking, paddling, charging, boosting].enumerated() where on { flags |= 1 << UInt32(i) }
        if let trick { flags |= UInt32(trick.rawValue + 1) << 8 }
        return [position.x, position.y, position.z, velocity.x, velocity.y, velocity.z, heading, steer, charge, slip, airTime, trickProgress].map(\.bitPattern) + [flags]
    }
    init?(_ w: ArraySlice<UInt32>) {
        guard w.count == Self.words else { return nil }
        let f = w.prefix(12).map { Float(bitPattern: $0) }, flags = w.last!
        guard f.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { return nil }
        position = SIMD3(f[0], f[1], f[2]); velocity = SIMD3(f[3], f[4], f[5])
        heading = f[6]; steer = f[7]; charge = f[8]; slip = f[9]; airTime = f[10]; trickProgress = f[11]
        airborne = flags & 1 != 0; braking = flags & 2 != 0; paddling = flags & 4 != 0; charging = flags & 8 != 0; boosting = flags & 16 != 0
        trick = Flick(rawValue: Int(flags >> 8 & 0xff) - 1)
    }

    /// A racer state good enough to draw, part way from this snapshot to the next.
    public func state(toward b: Snapshot, _ t: Float, on course: Course) -> RacerState {
        var s = RacerState()
        let near = simd_distance(position, b.position) < 5      // a jump that big is a respawn, not movement
        let k = near ? t : 0
        s.position = simd_mix(position, b.position, SIMD3(repeating: k)); s.velocity = simd_mix(velocity, b.velocity, SIMD3(repeating: k))
        s.heading = wrapAngle(heading + wrapAngle(b.heading - heading) * k)
        s.steer = lerp(steer, b.steer, k); s.charge = lerp(charge, b.charge, k); s.slip = lerp(slip, b.slip, k)
        s.airborne = airborne; s.airTime = airTime; s.braking = braking; s.paddling = paddling; s.charging = charging; s.boost = boosting ? 1 : 0
        s.trick = trick; s.trickProgress = trick == b.trick && b.trickProgress > trickProgress ? lerp(trickProgress, b.trickProgress, k) : trickProgress
        if let w = course.tubeWall(s.position), w.depth < 0.16, w.depth > -0.35 || airborne { s.tubed = true; s.normal = w.normal }
        else { s.normal = course.ground(x: s.position.x, z: s.position.z, y: s.position.y).normal }
        return s
    }
}

/// A recorded run. Stores where the racer was rather than what was pressed, so it still plays after physics changes.
public struct GhostRun: Sendable, Equatable {
    public static let rate: Float = 30
    private static let magic: UInt32 = 0x31474253      // "SBG1"
    static let stepsPerSample = 4
    public var character: Int, time: Float = 0
    public private(set) var samples: [Snapshot] = []
    private var steps = 0

    public init(character: Int) { self.character = character }

    /// Call after every simulation step.
    public mutating func record(_ s: RacerState) {
        if steps % Self.stepsPerSample == 0 { samples.append(Snapshot(s)) }
        steps += 1
    }

    public func state(at t: Float, on course: Course) -> RacerState? {
        let f = max(0, t) * Self.rate, i = Int(f)
        guard i + 1 < samples.count else { return nil }
        return samples[i].state(toward: samples[i + 1], f - Float(i), on: course)
    }

    public var data: Data {
        let words = [Self.magic, UInt32(character), time.bitPattern, UInt32(samples.count)] + samples.flatMap(\.packed)
        return words.map(\.littleEndian).withUnsafeBytes { Data($0) }
    }
    public init?(data: Data) {
        guard data.count >= 16, data.count % 4 == 0 else { return nil }
        var w = [UInt32](repeating: 0, count: data.count / 4)
        _ = w.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        w = w.map { UInt32(littleEndian: $0) }
        let time = Float(bitPattern: w[2]), count = Int(w[3])
        guard w[0] == Self.magic, w[1] < 256, time.isFinite, time > 0, count > 1, w.count == 4 + count * Snapshot.words else { return nil }
        character = Int(w[1]); self.time = time
        for i in 0..<count {
            guard let s = Snapshot(w[(4 + i * Snapshot.words)..<(4 + (i + 1) * Snapshot.words)]) else { return nil }
            samples.append(s)
        }
    }
}
