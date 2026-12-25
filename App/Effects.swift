import Foundation
import simd
import SnowCore

/// Snow spray and sparkles. A fixed pool, so no allocation while racing.
struct ParticleField {
    private struct Particle { var p = V3.zero, v = V3.zero, life: Float = 0, span: Float = 1, size: Float = 0, color = V4.zero, drag: Float = 1 }
    private var pool = [Particle](repeating: Particle(), count: 1600)
    private var next = 0, rng = SystemRandomNumberGenerator()

    mutating func random(_ r: ClosedRange<Float>) -> Float { Float.random(in: r, using: &rng) }

    mutating func emit(_ p: V3, _ v: V3, size: Float, life: Float, color: V4 = V4(1, 1, 1, 0.5), drag: Float = 1.6) {
        pool[next] = Particle(p: p, v: v, life: life, span: life, size: size, color: color, drag: drag)
        next = (next + 1) % pool.count
    }

    mutating func burst(at p: V3, velocity: V3, count: Int, power: Float) {
        for _ in 0..<count {
            let a = random(0...(2 * .pi)), r = random(0.3...1) * power
            emit(p + V3(cos(a) * 0.3, 0.05, sin(a) * 0.3), velocity * 0.55 + V3(cos(a) * r, random(0.3...1) * power * 0.8, sin(a) * r),
                 size: random(0.05...0.2), life: random(0.4...1.0), color: V4(1, 1, 1, random(0.2...0.55)))
        }
    }

    mutating func sparkle(at p: V3, velocity: V3) {
        for _ in 0..<22 {
            let d = simd_normalize(V3(random(-1...1), random(-0.5...1), random(-1...1)) + V3(0, 0.01, 0))
            emit(p, velocity * 0.8 + d * random(1.5...4.5), size: random(0.025...0.06), life: random(0.3...0.65), color: V4(5, 2.6, 0.7, 1), drag: 3)
        }
    }

    mutating func update(_ dt: Float, into out: inout [ParticleInstance], course: Course) {
        out.removeAll(keepingCapacity: true)
        for i in pool.indices where pool[i].life > 0 {
            var q = pool[i]
            q.life -= dt
            q.v.y -= 6.5 * dt
            q.v *= max(0, 1 - q.drag * dt)
            q.p += q.v * dt
            pool[i] = q
            guard q.life > 0 else { continue }
            let t = q.life / q.span
            out.append(ParticleInstance(positionSize: V4(q.p, q.size * (1.9 - t)), color: V4(q.color.xyz, q.color.w * min(1, t * 1.8))))
        }
    }
}

/// Two short tails of cloth, simulated as a rope.
struct Scarf {
    private var points = [V3](), previous = [V3]()
    private static let count = 9, link: Float = 0.095

    mutating func reset(at p: V3) {
        points = (0..<Self.count).map { p + V3(0, 0, Float($0) * Self.link) }; previous = points
    }

    mutating func update(_ dt: Float, anchor: V3, right: V3, up: V3, wind: V3, time: Float, color: V3, tip: V3, ground: (V3) -> Float) -> [MeshVertex] {
        if points.isEmpty || simd_distance(points[0], anchor) > 4 { reset(at: anchor) }
        let h = min(dt, 1 / 30)
        // Carry the cloth with the racer, then let air push it back.
        let carry = (anchor - points[0]) * 0.93
        for i in points.indices { points[i] += carry; previous[i] += carry }
        for i in 1..<Self.count {
            let v = (points[i] - previous[i]) * 0.955, f = Float(i) / Float(Self.count)
            let flutter = (right * sin(time * 17 - f * 7) * 0.55 + up * sin(time * 13 - f * 6 + 1) * 0.75) * simd_length(wind) * f
            previous[i] = points[i]
            points[i] += v + (V3(0, -7, 0) + wind * 2.1 + flutter) * h * h
        }
        points[0] = anchor
        for _ in 0..<5 {
            for i in 1..<Self.count {
                let d = points[i] - points[i - 1], l = max(simd_length(d), 1e-5), fix = d * ((l - Self.link) / l)
                if i == 1 { points[i] -= fix } else { points[i] -= fix * 0.5; points[i - 1] += fix * 0.5 }
            }
            points[0] = anchor
        }
        for i in 1..<Self.count { points[i].y = max(points[i].y, ground(points[i]) + 0.05) }
        var out: [MeshVertex] = []
        for i in 0..<Self.count {
            let along = simd_normalize(points[min(i + 1, Self.count - 1)] - points[max(i - 1, 0)] + V3(0, 1e-5, 0))
            let side = simd_normalize(right - along * simd_dot(right, along) + V3(1e-5, 0, 0)), n = simd_cross(along, side)
            let w: Float = 0.062 + 0.02 * Float(i) / Float(Self.count)
            let c = i >= Self.count - 2 ? V4(tip, 0) : V4(color, 0)
            for s in [Float(-1), 1] { out.append(MeshVertex(points[i] + side * (w * s), n, c, extra: SIMD4(7, 7, 0, 8))) }
        }
        return out
    }
}
