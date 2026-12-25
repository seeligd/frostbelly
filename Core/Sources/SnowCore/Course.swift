import Foundation
import simd

// World axes: +x right, +y up, downhill is -z. `d` always means downhill distance (d = -z).

/// One authored slice of a course; values blend smoothly between slices.
public struct CourseSection: Sendable {
    public var d: Float, slope: Float, center: Float, halfWidth: Float
    /// How sharply the sides curve up. High values with a small width make a half-pipe.
    public var wall: Float
    /// Bump amplitude in metres.
    public var moguls: Float
    public init(_ d: Float, slope: Float, center: Float, width: Float, wall: Float = 0.02, moguls: Float = 0) {
        self.d = d; self.slope = slope; self.center = center; halfWidth = width; self.wall = wall; self.moguls = moguls
    }
}

public struct Kicker: Sendable {
    public var d: Float, u: Float, width: Float, length: Float, height: Float
    public init(d: Float, u: Float, width: Float, length: Float, height: Float) {
        self.d = d; self.u = u; self.width = width; self.length = length; self.height = height
    }
}

public struct IcePatch: Sendable {
    public var d: Float, u: Float, radiusD: Float, radiusU: Float
    public init(d: Float, u: Float, radiusD: Float, radiusU: Float) {
        self.d = d; self.u = u; self.radiusD = radiusD; self.radiusU = radiusU
    }
}

/// A line of fish. `lift` raises the middle of the line into an arc, for placing over jumps.
public struct FishLine: Sendable {
    public var d: Float, u: Float, count: Int, spacing: Float, drift: Float, lift: Float
    /// Follows the bobsled tunnel instead of the run.
    public var tunnel = false
    public init(d: Float, u: Float, count: Int = 5, spacing: Float = 5, drift: Float = 0, lift: Float = 0, tunnel: Bool = false) {
        self.tunnel = tunnel
        self.d = d; self.u = u; self.count = count; self.spacing = spacing; self.drift = drift; self.lift = lift
    }
}

public enum Sky: Sendable { case morning, midday, dusk, aurora }

public struct CourseSpec: Sendable {
    public var id: String, name: String, level: String, sky: Sky, length: Float, seed: Int32
    public var sections: [CourseSection]
    public var kickers: [Kicker], ice: [IcePatch], fish: [FishLine]
    /// Authored hazards: (distance, offset from the centre line, radius).
    public var rocks: [SIMD3<Float>]
    /// Authored on-piste trees: (distance, offset from the centre line, height).
    public var trees: [SIMD3<Float>]
    public var treeDensity: Float
    /// Power-ups as (kind, distance, offset from the centre line).
    public var powers: [(PowerKind, Float, Float)] = []
    /// How steep the valley sides get (rise over run).
    public var sideSlope: Float = 0.62
    public var pits: [Pit] = [], tunnel: Tunnel? = nil
    /// Ice arches over the run, by distance, and ice spires as (distance, offset, height).
    public var arches: [Float] = [], spires: [SIMD3<Float>] = []
    /// Raise when the layout changes, so old best times and ghosts are not compared with the new course.
    public var version = 2
    public var recordKey: String { "\(id).v\(version)" }
}

public enum PowerKind: Int, Sendable, CaseIterable { case speed, jump, magnet }

public struct PowerUp: Sendable {
    public var kind: PowerKind, position: SIMD3<Float>
}

public struct Obstacle: Sendable {
    public enum Kind: Sendable { case tree, rock, ice }
    public var kind: Kind
    public var position: SIMD3<Float>
    public var radius: Float     // collision radius
    public var height: Float
    public var yaw: Float
    public var variant: Float    // 0...1
}

public final class Course: @unchecked Sendable {
    public static let spacing: Float = 0.5
    public static let columns = 513                 // 256 m wide
    public static let minX: Float = -128
    public static let startMargin: Float = 40, endMargin: Float = 160

    public let spec: CourseSpec
    public let rows: Int
    /// Raw nodes, used by physics through a smooth spline.
    public private(set) var nodes: [Float]
    /// Spline-smoothed nodes, used by the renderer so it matches the physics surface.
    public private(set) var heights: [Float]
    public private(set) var ice: [UInt8]
    public private(set) var obstacles: [Obstacle] = []
    public private(set) var fish: [SIMD3<Float>] = []
    public private(set) var decks: [Deck] = []
    public private(set) var powerUps: [PowerUp] = []
    private var buckets: [[Int32]] = []
    private var fishBuckets: [[Int32]] = []
    private let bucketSize: Float = 8
    private var profile: [Float] = []               // base height for each metre
    private var frames: [SIMD4<Float>] = []         // center, halfWidth, wall, moguls for each metre
    private var banks: [Float] = []

    public var length: Float { spec.length }

    public init(spec: CourseSpec) {
        self.spec = spec
        let total = spec.length + Self.startMargin + Self.endMargin
        rows = Int(total / Self.spacing) + 1
        nodes = [Float](repeating: 0, count: rows * Self.columns)
        heights = nodes
        ice = [UInt8](repeating: 0, count: nodes.count)
        buildProfile(total: Int(total) + 2)
        buildSurface()
        buildDecks()
        placeObjects()
    }

    // MARK: Queries

    public func center(_ d: Float) -> Float { frame(d).x }
    public func halfWidth(_ d: Float) -> Float { frame(d).y }

    private func frame(_ d: Float) -> SIMD4<Float> {
        let t = clamp(d + Self.startMargin, 0, Float(frames.count - 2))
        let i = Int(t)
        return frames[i] + (frames[i + 1] - frames[i]) * (t - Float(i))
    }

    /// Quadratic B-spline height and normal: slopes are continuous, so sliding is smooth.
    public func surface(x: Float, z: Float) -> (height: Float, normal: SIMD3<Float>) {
        let gx = clamp((x - Self.minX) / Self.spacing, 1, Float(Self.columns - 2))
        let gz = clamp((Self.startMargin - z) / Self.spacing, 1, Float(rows - 2))
        let cx = gx.rounded(), cz = gz.rounded()
        let fx = gx - cx, fz = gz - cz
        let wx = SIMD3<Float>(0.5 * (0.5 - fx) * (0.5 - fx), 0.75 - fx * fx, 0.5 * (0.5 + fx) * (0.5 + fx))
        let wz = SIMD3<Float>(0.5 * (0.5 - fz) * (0.5 - fz), 0.75 - fz * fz, 0.5 * (0.5 + fz) * (0.5 + fz))
        let dx = SIMD3<Float>(fx - 0.5, -2 * fx, fx + 0.5)
        let dz = SIMD3<Float>(fz - 0.5, -2 * fz, fz + 0.5)
        let ix = Int(cx) - 1, iz = Int(cz) - 1
        var h: Float = 0, hx: Float = 0, hz: Float = 0
        nodes.withUnsafeBufferPointer { p in
            for r in 0..<3 {
                let o = (iz + r) * Self.columns + ix
                let row = SIMD3<Float>(p[o], p[o + 1], p[o + 2])
                let a = simd_dot(row, wx)
                h += a * wz[r]
                hx += simd_dot(row, dx) * wz[r]
                hz += a * dz[r]
            }
        }
        // Rows run downhill (-z), so dh/dz = -hz.
        return (h, simd_normalize(SIMD3(-hx / Self.spacing, 1, hz / Self.spacing)))
    }

    /// What a racer at height `y` stands on: a bridge if it is above one, otherwise the snow.
    public func ground(x: Float, z: Float, y: Float) -> (height: Float, normal: SIMD3<Float>, deck: Bool) {
        for k in decks { if let s = k.surface(x: x, z: z), y > s.height - 0.9 { return (s.height, s.normal, true) } }
        let s = surface(x: x, z: z)
        return (s.height, s.normal, false)
    }

    /// Height of the edge around a pit at this point, or nil when not over a pit.
    public func pitRim(x: Float, z: Float) -> Float? {
        guard spec.pits.contains(where: { -z > $0.d - 2 && -z < $0.end + 2 }), pitMask(x: x, d: -z) > 0.5 else { return nil }
        return rawHeight(x: x, d: -z, pits: false)
    }

    /// Centre line and floor of the tunnel. `covered` is true once it has left the run and has a roof.
    public func tunnelPath(_ d: Float) -> (x: Float, floor: Float, open: Float, covered: Bool)? {
        guard let t = spec.tunnel, d > t.start, d < t.end else { return nil }
        let k = (d - t.start) / (t.end - t.start), f = frame(d), mouth = lerp(halfWidth(t.start), halfWidth(t.end), k) * 0.55
        let away = lerp(mouth, t.offset, smoothstep(0, 0.35, k) * (1 - smoothstep(0.65, 1, k)))
        let i = clamp(d + Self.startMargin, 0, Float(profile.count - 2)), n = Int(i)
        return (f.x + t.side * away, lerp(profile[n], profile[n + 1], i - Float(n)) - 0.3,
                smoothstep(0, 0.10, k) * (1 - smoothstep(0.90, 1, k)), away > f.y + 4.5)
    }

    public func iciness(x: Float, z: Float) -> Float {
        let c = Int(clamp((x - Self.minX) / Self.spacing + 0.5, 0, Float(Self.columns - 1)))
        let r = Int(clamp((Self.startMargin - z) / Self.spacing + 0.5, 0, Float(rows - 1)))
        return Float(ice[r * Self.columns + c]) / 255
    }

    /// 0 on the groomed run, 1 in deep off-piste powder.
    public func powder(x: Float, z: Float) -> Float {
        let f = frame(-z)
        if let t = tunnelPath(-z), abs(x - t.x) < Tunnel.half + 1 { return 0 }
        return smoothstep(f.y + 3, f.y + 11, abs(x - f.x))
    }

    public func forObstacles(nearZ z: Float, _ body: (Obstacle) -> Void) {
        visit(buckets, z) { body(obstacles[Int($0)]) }
    }
    public func forFish(nearZ z: Float, _ body: (Int, SIMD3<Float>) -> Void) {
        visit(fishBuckets, z) { body(Int($0), fish[Int($0)]) }
    }
    private func bucket(_ z: Float) -> Int {
        Int(clamp((Self.startMargin - z) / bucketSize, 0, Float(max(buckets.count, 1) - 1)))
    }
    private func visit(_ b: [[Int32]], _ z: Float, _ body: (Int32) -> Void) {
        let c = bucket(z)
        for i in max(0, c - 1)...min(b.count - 1, c + 1) { for o in b[i] { body(o) } }
    }

    // MARK: Building

    private func section(_ d: Float) -> CourseSection {
        let s = spec.sections
        if d <= s[0].d { return s[0] }
        guard let i = s.firstIndex(where: { $0.d > d }) else { return s[s.count - 1] }
        let a = s[i - 1], b = s[i], t = smoothstep(a.d, b.d, d)
        return CourseSection(d, slope: lerp(a.slope, b.slope, t), center: lerp(a.center, b.center, t),
                             width: lerp(a.halfWidth, b.halfWidth, t), wall: lerp(a.wall, b.wall, t),
                             moguls: lerp(a.moguls, b.moguls, t))
    }

    private func buildProfile(total: Int) {
        var y: Float = 0
        for i in 0..<total {
            let s = section(Float(i) - Self.startMargin)
            profile.append(y)
            y -= s.slope
            frames.append(SIMD4(s.center, s.halfWidth, s.wall, s.moguls))
        }
        for i in 0..<total {      // bank into the turns
            let a = frames[max(0, i - 12)].x, b = frames[min(total - 1, i + 12)].x
            let curve = (a + b - 2 * frames[i].x) / 144
            banks.append(clamp(-curve * 11, -0.22, 0.22))
        }
    }

    /// 1 inside a pit, 0 outside, with ragged edges.
    private func pitMask(x: Float, d: Float) -> Float {
        var m: Float = 0
        for p in spec.pits where d > p.d - 2 && d < p.end + 2 {
            let f = frame(d), rough = (Noise.fbm(x / 3, d / 3, octaves: 2, seed: 77)) * 1.1
            let half = p.width > 0 ? p.width / 2 : f.y + 7, u = x - f.x - (p.width > 0 ? p.u : 0)
            m = max(m, smoothstep(-0.5, 0.5, min(d - p.d, p.end - d) + rough) * smoothstep(-0.5, 0.5, half - abs(u) + rough))
        }
        return m
    }

    private func buildDecks() {
        for p in spec.pits {
            guard let b = p.bridge else { continue }
            func end(_ d: Float) -> SIMD3<Float> { let x = center(d) + b.u; return SIMD3(x, surface(x: x, z: -d).height + 0.06, -d) }
            decks.append(Deck(from: end(p.d - 2.5), to: end(p.end + 2.5), half: b.half))
        }
    }

    /// Height for things that float over the run: bridges count, holes do not.
    private func rideHeight(x: Float, d: Float) -> Float {
        for k in decks { if let s = k.surface(x: x, z: -d) { return s.height } }
        return pitRim(x: x, z: -d) ?? surface(x: x, z: -d).height
    }

    private func rawHeight(x: Float, d: Float, pits: Bool = true) -> Float {
        let t = clamp(d + Self.startMargin, 0, Float(profile.count - 2)), i = Int(t), f = t - Float(i)
        let fr = frames[i] + (frames[i + 1] - frames[i]) * f
        let u = x - fr.x, au = abs(u)
        var h = lerp(profile[i], profile[i + 1], f)
        h += clamp(u, -fr.y, fr.y) * lerp(banks[i], banks[i + 1], f)
        // Sides: parabolic, then straight once steep enough.
        let over = max(0, au - fr.y * 0.62), limit = spec.sideSlope / (2 * fr.z), beyond = over - limit
        h += over < limit ? fr.z * over * over : fr.z * limit * limit + spec.sideSlope * min(beyond, 14) + min(0.5, spec.sideSlope) * max(0, beyond - 14)
        let off = smoothstep(fr.y, fr.y + 26, au)
        h += Noise.fbm(x / 34, d / 34, octaves: 4, seed: spec.seed) * (0.25 + 7 * off)
        h += Noise.fbm(x / 95, d / 95, octaves: 2, seed: spec.seed &+ 40) * 16 * smoothstep(fr.y + 14, fr.y + 70, au)
        if fr.w > 0.01 {
            h += fr.w * sin(u * 0.85) * sin(d * 0.62 + u * 0.2) * (1 - smoothstep(fr.y * 0.6, fr.y, au))
        }
        for k in spec.kickers where d > k.d - k.length - 1 && d < k.d + 3 {
            let side = 1 - smoothstep(k.width * 0.5, k.width * 0.5 + 1.6, abs(u - k.u))
            let ramp = clamp((d - k.d + k.length) / k.length, 0, 1)
            let face = 1 - smoothstep(k.d, k.d + 1.6, d)
            h += k.height * ramp * ramp * face * side
        }
        if let t = tunnelPath(d) {
            let dx = abs(x - t.x)
            h = lerp(h, t.floor + 0.10 * dx * dx, (1 - smoothstep(Tunnel.half + 0.2, Tunnel.half + 2, dx)) * t.open)
        }
        if pits { h -= Pit.depth * pitMask(x: x, d: d) }
        return h
    }

    private func buildSurface() {
        let cols = Self.columns, rows = self.rows
        nodes.withUnsafeMutableBufferPointer { n in
            ice.withUnsafeMutableBufferPointer { ic in
                nonisolated(unsafe) let n = n, ic = ic
                DispatchQueue.concurrentPerform(iterations: rows) { r in
                    let d = Float(r) * Self.spacing - Self.startMargin
                    let c0 = self.frame(d).x
                    for c in 0..<cols {
                        let x = Self.minX + Float(c) * Self.spacing
                        n[r * cols + c] = self.rawHeight(x: x, d: d)
                        var w: Float = 0
                        for p in self.spec.ice where abs(d - p.d) < p.radiusD * 1.5 {
                            let e = SIMD2((d - p.d) / p.radiusD, (x - c0 - p.u) / p.radiusU)
                            let wobble = Noise.fbm(x / 5, d / 5, octaves: 3, seed: 91) * 0.45
                            w = max(w, 1 - smoothstep(0.78, 1, simd_length(e) + wobble))
                        }
                        if let t = self.tunnelPath(d) { w = max(w, (1 - smoothstep(3.4, 4.6, abs(x - t.x))) * t.open) }
                        if self.pitMask(x: x, d: d) > 0.3 { w = 1 }        // blue ice walls
                        ic[r * cols + c] = UInt8(w * 255)
                    }
                }
            }
        }
        heights.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: rows) { r in
                for c in 0..<cols {
                    out[r * cols + c] = self.surface(x: Self.minX + Float(c) * Self.spacing,
                                                     z: Self.startMargin - Float(r) * Self.spacing).height
                }
            }
        }
    }

    private func place(_ kind: Obstacle.Kind, x: Float, d: Float, size: Float, variant: Float) {
        let y = surface(x: x, z: -d).height
        obstacles.append(Obstacle(kind: kind, position: SIMD3(x, y, -d),
                                  radius: kind == .tree ? 0.28 + size * 0.035 : kind == .ice ? size * 0.24 : size * 0.85,
                                  height: kind == .rock ? size * 0.9 : size,
                                  yaw: variant * 6.283, variant: variant))
    }

    private func placeObjects() {
        for t in spec.trees { place(.tree, x: center(t.x) + t.y, d: t.x, size: t.z, variant: Noise.hash(Int32(t.x), Int32(t.y), 5)) }
        for r in spec.rocks { place(.rock, x: center(r.x) + r.y, d: r.x, size: r.z, variant: Noise.hash(Int32(r.x), Int32(r.y), 6)) }

        for s in spec.spires { place(.ice, x: center(s.x) + s.y, d: s.x, size: s.z, variant: Noise.hash(Int32(s.x), Int32(s.y), 7)) }
        for a in spec.arches { for s in [Float(-1), 1] { place(.ice, x: center(a) + s * halfWidth(a) * 0.88, d: a, size: 3.6, variant: s > 0 ? 0.2 : 0.7) } }

        let cell: Float = 4.6
        for j in 0..<Int32((spec.length + Self.startMargin + Self.endMargin) / cell) {
            for i in 0..<Int32(256 / cell) {
                let x = Self.minX + (Float(i) + 0.15 + 0.7 * Noise.hash(i, j, 11)) * cell
                let d = -Self.startMargin + (Float(j) + 0.15 + 0.7 * Noise.hash(i, j, 12)) * cell
                let f = frame(d), away = abs(x - f.x) - f.y
                guard away > 3.5, abs(x) < 125 else { continue }
                if let t = tunnelPath(d), abs(x - t.x) < 8 { continue }
                if spec.pits.contains(where: { d > $0.d - 4 && d < $0.end + 4 }), away < 10 { continue }
                let grove = Noise.value(x / 26, d / 26, 13)
                let density = spec.treeDensity * smoothstep(3, 22, away) * smoothstep(0.22, 0.62, grove) + 0.05
                let roll = Noise.hash(i, j, 14), v = Noise.hash(i, j, 15)
                if roll < density { place(.tree, x: x, d: d, size: 5 + 7.5 * v * lerp(0.6, 1, smoothstep(4, 25, away)), variant: v) }
                else if roll > 0.982 { place(.rock, x: x, d: d, size: 0.8 + 1.8 * v, variant: v) }
            }
        }

        for l in spec.fish {
            for i in 0..<l.count {
                let t = l.count > 1 ? Float(i) / Float(l.count - 1) : 0.5
                let d = l.d + Float(i) * l.spacing, x = (l.tunnel ? tunnelPath(d)?.x ?? center(d) : center(d)) + l.u + l.drift * t
                let arc = l.lift * 4 * t * (1 - t)
                fish.append(SIMD3(x, rideHeight(x: x, d: d) + 0.75 + arc, -d))
            }
        }

        powerUps = spec.powers.map { kind, d, u in
            let x = center(d) + u
            return PowerUp(kind: kind, position: SIMD3(x, rideHeight(x: x, d: d) + 0.95, -d))
        }

        let count = Int((spec.length + Self.startMargin + Self.endMargin) / bucketSize) + 1
        buckets = Array(repeating: [], count: count); fishBuckets = buckets
        for (i, o) in obstacles.enumerated() { buckets[bucket(o.position.z)].append(Int32(i)) }
        for (i, f) in fish.enumerated() { fishBuckets[bucket(f.z)].append(Int32(i)) }
    }
}
