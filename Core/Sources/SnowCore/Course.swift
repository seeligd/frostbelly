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
    public internal(set) var lane = 0
    public init(d: Float, u: Float, width: Float, length: Float, height: Float) {
        self.d = d; self.u = u; self.width = width; self.length = length; self.height = height
    }
}

public struct IcePatch: Sendable {
    public var d: Float, u: Float, radiusD: Float, radiusU: Float
    var lane = 0
    public init(d: Float, u: Float, radiusD: Float, radiusU: Float) {
        self.d = d; self.u = u; self.radiusD = radiusD; self.radiusU = radiusU
    }
}

/// A line of fish. `lift` raises the middle of the line into an arc, for placing over jumps.
public struct FishLine: Sendable {
    public var d: Float, u: Float, count: Int, spacing: Float, drift: Float, lift: Float
    /// Follows the bobsled tunnel instead of the run.
    public var tunnel = false
    var lane = 0
    public init(d: Float, u: Float, count: Int = 5, spacing: Float = 5, drift: Float = 0, lift: Float = 0, tunnel: Bool = false) {
        self.tunnel = tunnel
        self.d = d; self.u = u; self.count = count; self.spacing = spacing; self.drift = drift; self.lift = lift
    }
}

public enum Sky: Sendable { case morning, midday, dusk, aurora, dawn, golden, overcast, moonlit, twilight, ember, jungle, desert, neon }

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
    public var pits: [Pit] = [], tunnels: [Tunnel] = []
    /// Ice arches over the run, by distance, and ice spires as (distance, offset, height).
    public var arches: [Float] = [], spires: [SIMD3<Float>] = []
    public var branches: [Branch] = [], ribbons: [IceRibbon] = [], ridges: [Ridge] = [], drops: [Drop] = [], islands: [Island] = []
    /// Cabins and snowmen as (distance, offset).
    public var cabins: [SIMD2<Float>] = [], snowmen: [SIMD2<Float>] = []
    public var ruins: [Ruin] = []
    public var landscape = Landscape()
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
    /// Which model stands here. `hidden` ones are drawn as part of something else.
    public enum Look: Int, Sendable, CaseIterable { case fir, spruce, birch, snag, boulder, block, slab, pillar, spire, cabin, snowman, hidden }
    public var kind: Kind, look: Look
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
    /// Large scenery is drawn in stretches this long.
    public static let stretch: Float = 64
    public var stretches: Int { Int((length + Self.endMargin) / Self.stretch) + 1 }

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
    /// Centre, half width and wall for each metre of each branch.
    private var lanes: [[SIMD3<Float>]] = []
    /// Everything on the main run and in the branches together.
    public let kickers: [Kicker], pits: [Pit]
    private let icePatches: [IcePatch]

    public var length: Float { spec.length }

    public init(spec: CourseSpec) {
        self.spec = spec
        func gather<T>(_ main: [T], _ branch: (Branch) -> [T], _ lane: WritableKeyPath<T, Int>) -> [T] {
            main + spec.branches.enumerated().flatMap { i, b in branch(b).map { var t = $0; t[keyPath: lane] = i + 1; return t } }
        }
        kickers = gather(spec.kickers, \.kickers, \.lane); pits = gather(spec.pits, \.pits, \.lane); icePatches = gather(spec.ice, \.ice, \.lane)
        let total = spec.length + Self.startMargin + Self.endMargin
        rows = Int(total / Self.spacing) + 1
        nodes = [Float](repeating: 0, count: rows * Self.columns)
        heights = nodes
        ice = [UInt8](repeating: 0, count: nodes.count)
        buildProfile(total: Int(total) + 2)
        buildLanes()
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

    /// Centre and half width of a lane, or nil where that branch does not exist. Lane 0 is the main run.
    public func lane(_ i: Int, _ d: Float) -> (x: Float, half: Float)? {
        if i == 0 { let f = frame(d); return (f.x, f.y) }
        return branchFrame(i - 1, d).map { ($0.x, $0.y) }
    }
    private func branchFrame(_ i: Int, _ d: Float) -> SIMD3<Float>? {
        let b = spec.branches[i]; guard d >= b.start, d < b.end - 1 else { return nil }
        let t = d - b.start, n = Int(t)
        return lanes[i][n] + (lanes[i][n + 1] - lanes[i][n]) * (t - Float(n))
    }
    /// The lane this point is in, or closest to.
    public func nearestLane(x: Float, d: Float) -> (index: Int, x: Float, half: Float) {
        let f = frame(d); var best = (index: 0, x: f.x, half: f.y), away = abs(x - f.x) - f.y
        for i in spec.branches.indices { if let l = lane(i + 1, d), abs(x - l.x) - l.half < away { away = abs(x - l.x) - l.half; best = (i + 1, l.x, l.half) } }
        return best
    }
    /// Metres outside the nearest lane; negative inside one.
    public func outside(x: Float, d: Float) -> Float { let l = nearestLane(x: x, d: d); return abs(x - l.x) - l.half }
    /// Where a named branch parts from the run, on the nose of snow between them: a place for a signpost.
    public var forks: [(branch: Int, x: Float, d: Float)] {
        spec.branches.enumerated().compactMap { i, b in
            guard !b.name.isEmpty else { return nil }
            var d = b.start
            while d < b.end - 2 {
                let f = frame(d), l = lane(i + 1, d)!
                if abs(l.x - f.x) > f.y + l.half + 1.5 { return (i, (f.x + l.x + (l.x > f.x ? f.y - l.half : l.half - f.y)) / 2, d) }
                d += 1
            }
            return nil
        }
    }

    /// Where the front wall of a ruin stands: straight, and clear of the run along its whole length.
    public func front(_ r: Ruin) -> Float {
        var x = -Float.infinity, d = r.d
        while d <= r.d + r.length { x = max(x, center(d) * r.side + halfWidth(d)); d += 2 }
        return (x + r.away) * r.side
    }
    private func inRuin(x: Float, d: Float) -> Bool {
        spec.ruins.contains { r in
            guard d > r.d - 3, d < r.d + r.length + 3 else { return false }
            let back = (x - front(r)) * r.side
            return back > -3 && back < Ruin.depth + 2
        }
    }

    /// How far a branch has separated from the main run: 0 while they still share the snow, 1 once apart.
    public func apart(_ i: Int, _ d: Float) -> Float {
        guard i > 0, let l = lane(i, d) else { return 0 }
        let f = frame(d); return smoothstep(0, 1, abs(l.x - f.x) / (f.y + l.half))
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

    /// What a racer at height `y` stands on: a bridge or the roof of a tube if it is above one, otherwise the snow.
    public func ground(x: Float, z: Float, y: Float) -> (height: Float, normal: SIMD3<Float>, deck: Bool) {
        for k in decks { if let s = k.surface(x: x, z: z), y > s.height - 0.9 { return (s.height, s.normal, true) } }
        if let s = roof(x: x, z: z), y > s.height - 0.5 { return (s.height, s.normal, true) }
        let s = surface(x: x, z: z)
        return (s.height, s.normal, false)
    }

    /// Height of the edge around a pit at this point, or nil when not over a pit.
    public func pitRim(x: Float, z: Float) -> Float? {
        guard pits.contains(where: { -z > $0.d - 2 && -z < $0.end + 2 }), pitMask(x: x, d: -z) > 0.5 else { return nil }
        return rawHeight(x: x, d: -z, pits: false)
    }

    /// Centre line and floor of the tunnel. `covered` is true once it has left the run and has a roof.
    public func tunnelPath(_ d: Float) -> (x: Float, floor: Float, open: Float, covered: Bool, onRun: Bool)? {
        guard let t = spec.tunnels.first(where: { d > $0.start && d < $0.end }) else { return nil }
        let k = (d - t.start) / (t.end - t.start), f = frame(d), mouth = lerp(halfWidth(t.start), halfWidth(t.end), k) * 0.55
        let i = clamp(d + Self.startMargin, 0, Float(profile.count - 2)), n = Int(i), floor = lerp(profile[n], profile[n + 1], i - Float(n)) - 0.3
        if t.onRun { return (f.x + t.offset, floor, smoothstep(t.start, t.start + 9, d) * (1 - smoothstep(t.end - 9, t.end, d)), d > t.start + 9 && d < t.end - 9, true) }
        let away = lerp(mouth, t.offset, smoothstep(0, 0.35, k) * (1 - smoothstep(0.65, 1, k)))
        return (f.x + t.side * away, floor,
                smoothstep(0, 0.10, k) * (1 - smoothstep(0.90, 1, k)), away > f.y + 4.5, false)
    }

    /// The top of a tube, where there is one overhead.
    func roof(x: Float, z: Float) -> (height: Float, normal: SIMD3<Float>)? {
        guard let t = tunnelPath(-z), t.covered, abs(x - t.x) < Tunnel.ridable, let next = tunnelPath(-z + 1) else { return nil }
        let dx = x - t.x, up = Tunnel.shell(dx)
        return (t.floor + up, simd_normalize(SIMD3(0.795 * dx / (up - 2.5), 1, next.floor - t.floor)))
    }

    /// The inside of a covered tube as one smooth, closed surface: the icy floor, rounded into the walls and over the top.
    /// `depth` is how far the point is beyond it (negative inside), `normal` points into the tube and `axis` along it, downhill.
    public func tubeWall(_ p: SIMD3<Float>) -> (depth: Float, normal: SIMD3<Float>, axis: SIMD3<Float>)? {
        guard let t = tunnelPath(-p.z), t.covered, let next = tunnelPath(-p.z + 1) else { return nil }
        let dx = p.x - t.x, up = p.y - t.floor, bend = next.x - t.x, drop = next.floor - t.floor
        // The floor. Past its edge it carries on as straight as it was there.
        let reach = clamp(dx, -4.2, 4.2), s = surface(x: t.x + reach, z: p.z), slope = -s.normal.x / s.normal.y, tilt = sqrt(1 + slope * slope)
        let low = (s.height + slope * (dx - reach) - p.y) / tilt, lowOut = SIMD2(slope, -1) / tilt
        // The shell, an ellipse just inside the one that is drawn.
        let q = SIMD2(dx / 4.75, (up - 2.5) / 4.2), r = max(0.25, simd_length(q)), g = SIMD2(q.x / 4.75, q.y / 4.2) / r, steep = max(0.05, simd_length(g))
        let high = (r - 1) / steep, highOut = g / steep
        let k: Float = 1.2, h = clamp(0.5 + 0.5 * (high - low) / k, 0, 1)
        let depth = lerp(low, high, h) + k * h * (1 - h), out = lowOut + (highOut - lowOut) * h
        let n = SIMD3(out.x, out.y, out.x * bend + out.y * drop), long = max(0.001, simd_length(n))
        return (depth / long, -n / long, simd_normalize(SIMD3(bend, drop, -1)))
    }

    /// Which way a racer faces. In a tube, headings are measured across its wall, so left stays left all the way round.
    public func facing(_ heading: Float, up: SIMD3<Float>, at p: SIMD3<Float>, tubed: Bool) -> SIMD3<Float> {
        if tubed, let w = tubeWall(p) {
            let along = simd_normalize(w.axis - up * simd_dot(w.axis, up)), right = simd_cross(along, up), turn = heading - atan2(w.axis.x, -w.axis.z)
            return along * cos(turn) + right * sin(turn)
        }
        let flat = RacerState.direction(heading); return simd_normalize(flat - up * simd_dot(flat, up))
    }

    /// Whether a racer is inside a tube, rather than on its roof or beside it. Nil where there is none.
    public func inTube(_ p: SIMD3<Float>) -> Bool? {
        guard let t = tunnelPath(-p.z), t.covered else { return nil }
        let dx = p.x - t.x; return abs(dx) <= Tunnel.half + 0.3 && p.y - t.floor < Tunnel.shell(dx) - 0.5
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
        var p = smoothstep(3, 11, spec.branches.isEmpty ? abs(x - f.x) - f.y : outside(x: x, d: -z))
        // Below a ridge the snow is soft and slow.
        for r in spec.ridges where -z > r.start && -z < r.end + 2 { p = max(p, 0.75 * r.rise(-z) * smoothstep(r.half + 4, r.half + 9, abs(x - f.x))) }
        return p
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
            let d = Float(i) - Self.startMargin
            for f in spec.drops { y -= f.height * (smoothstep(f.d, f.d + 3, d + 1) - smoothstep(f.d, f.d + 3, d)) }
            frames.append(SIMD4(s.center, s.halfWidth, s.wall, s.moguls))
        }
        for i in 0..<total {      // bank into the turns
            let a = frames[max(0, i - 12)].x, b = frames[min(total - 1, i + 12)].x
            let curve = (a + b - 2 * frames[i].x) / 144
            banks.append(clamp(-curve * 11, -0.22, 0.22))
        }
    }

    private func buildLanes() {
        for b in spec.branches {
            lanes.append((0...Int(b.end - b.start)).map { i in
                let d = b.start + Float(i), f = frame(d), p = b.path
                var n = p[p.count - 1]
                if d <= p[0].d { n = p[0] } else if let k = p.firstIndex(where: { $0.d > d }) {
                    let t = smoothstep(p[k - 1].d, p[k].d, d)
                    n = Branch.Node(d, x: lerp(p[k - 1].x, p[k].x, t), width: lerp(p[k - 1].width, p[k].width, t))
                }
                let away = smoothstep(b.start, b.start + b.join, d) * (1 - smoothstep(b.end - b.join, b.end, d))
                return SIMD3(lerp(f.x, n.x, away), min(n.width, lerp(f.y, n.width, away)), lerp(f.z, b.wall, away))
            })
        }
    }

    /// 1 inside a pit, 0 outside, with ragged edges.
    private func pitMask(x: Float, d: Float) -> Float {
        var m: Float = 0
        for p in pits where d > p.d - 2 && d < p.end + 2 {
            guard let f = lane(p.lane, d) else { continue }
            let rough = (Noise.fbm(x / 3, d / 3, octaves: 2, seed: 77)) * 1.1
            let half = p.width > 0 ? p.width / 2 : f.half + 7, u = x - f.x - (p.width > 0 ? p.u : 0)
            m = max(m, smoothstep(-0.5, 0.5, min(d - p.d, p.end - d) + rough) * smoothstep(-0.5, 0.5, half - abs(u) + rough))
        }
        return m
    }

    private func buildDecks() {
        for p in pits {
            guard let b = p.bridge else { continue }
            func end(_ d: Float) -> SIMD3<Float> { let x = lane(p.lane, d)!.x + b.u; return SIMD3(x, surface(x: x, z: -d).height + 0.06, -d) }
            decks.append(Deck(from: end(p.d - 2.5), to: end(p.end + 2.5), half: b.half, bow: -4 * p.sag))
        }
    }

    /// Height for things that float over the run: bridges and the roofs of tubes count, holes do not.
    private func rideHeight(x: Float, d: Float) -> Float {
        for k in decks { if let s = k.surface(x: x, z: -d) { return s.height } }
        if let r = roof(x: x, z: -d) { return r.height }
        return pitRim(x: x, z: -d) ?? surface(x: x, z: -d).height
    }

    private func rawHeight(x: Float, d: Float, pits: Bool = true) -> Float {
        let t = clamp(d + Self.startMargin, 0, Float(profile.count - 2)), i = Int(t), f = t - Float(i)
        let fr = frames[i] + (frames[i + 1] - frames[i]) * f
        let u = x - fr.x, au = abs(u)
        var h = lerp(profile[i], profile[i + 1], f)
        h += clamp(u, -fr.y, fr.y) * lerp(banks[i], banks[i + 1], f)
        var side = side(au, half: fr.y, wall: fr.z), away = au - fr.y
        // The ground is the lowest of the valleys, so a ridge rises by itself between two of them.
        for i in spec.branches.indices {
            guard let b = branchFrame(i, d) else { continue }
            let bu = abs(x - b.x), k = 2.2 * smoothstep(0.2, 1, abs(b.x - fr.x) / fr.y), other = self.side(bu, half: b.y, wall: b.z)
            let mix = k > 0.01 ? max(0, k - abs(side - other)) / k : 0
            side = min(side, other) - mix * mix * k * 0.25
            away = min(away, bu - b.y)
        }
        h += side
        let off = smoothstep(0, 26, away)
        h += Noise.fbm(x / 34, d / 34, octaves: 4, seed: spec.seed) * (0.25 + 7 * off)
        h += Noise.fbm(x / 95, d / 95, octaves: 2, seed: spec.seed &+ 40) * 16 * smoothstep(14, 70, away)
        if away > 24, spec.landscape.crags > 0 {      // terraces: ledges with steep, rocky faces between them
            let n = (Noise.fbm(x / 46, d / 46, octaves: 3, seed: spec.seed &+ 80) + 0.5) * 4, f = n - n.rounded(.down)
            h += spec.landscape.crags * (n.rounded(.down) + smoothstep(0.30, 0.62, f)) * 0.5 * smoothstep(24, 58, away)
        }
        for r in spec.ridges where d > r.start && d < r.end + 3 { h += r.height * r.rise(d) * (1 - smoothstep(r.half, r.half + Ridge.shoulder, au)) }
        for s in spec.islands where abs(d - s.d) < s.radius { h += s.height * (1 - smoothstep(0.35, 1, simd_length(SIMD2(d - s.d, u - s.u)) / s.radius)) }
        if fr.w > 0.01 {
            h += fr.w * sin(u * 0.85) * sin(d * 0.62 + u * 0.2) * (1 - smoothstep(fr.y * 0.6, fr.y, au))
        }
        for k in kickers where d > k.d - k.length - 1 && d < k.d + 3 {
            guard let l = lane(k.lane, d) else { continue }
            let u = x - l.x
            let side = 1 - smoothstep(k.width * 0.5, k.width * 0.5 + 1.6, abs(u - k.u))
            let ramp = clamp((d - k.d + k.length) / k.length, 0, 1)
            let face = 1 - smoothstep(k.d, k.d + 1.6, d)
            h += k.height * ramp * ramp * face * side
        }
        if let t = tunnelPath(d) {
            let dx = abs(x - t.x)
            h = lerp(h, t.floor + 0.10 * dx * dx, (1 - smoothstep(Tunnel.half + 0.2, Tunnel.half + (t.onRun ? 1.3 : 2), dx)) * t.open)
        }
        if pits { h -= Pit.depth * pitMask(x: x, d: d) }
        return h
    }

    /// How high a valley side is at `au` from its centre: parabolic, then straight once steep enough.
    @inline(__always) private func side(_ au: Float, half: Float, wall: Float) -> Float {
        let over = max(0, au - half * 0.62), limit = spec.sideSlope / (2 * wall), beyond = over - limit
        return over < limit ? wall * over * over : wall * limit * limit + spec.sideSlope * min(beyond, 14) + min(0.5, spec.sideSlope) * max(0, beyond - 14)
    }

    private func buildSurface() {
        let cols = Self.columns, rows = self.rows
        nodes.withUnsafeMutableBufferPointer { n in
            ice.withUnsafeMutableBufferPointer { ic in
                nonisolated(unsafe) let n = n, ic = ic
                DispatchQueue.concurrentPerform(iterations: rows) { r in
                    let d = Float(r) * Self.spacing - Self.startMargin
                    for c in 0..<cols {
                        let x = Self.minX + Float(c) * Self.spacing
                        n[r * cols + c] = self.rawHeight(x: x, d: d)
                        var w: Float = 0
                        for p in self.icePatches where abs(d - p.d) < p.radiusD * 1.5 {
                            guard let c0 = self.lane(p.lane, d)?.x else { continue }
                            let e = SIMD2((d - p.d) / p.radiusD, (x - c0 - p.u) / p.radiusU)
                            let wobble = Noise.fbm(x / 5, d / 5, octaves: 3, seed: 91) * 0.45
                            w = max(w, 1 - smoothstep(0.78, 1, simd_length(e) + wobble))
                        }
                        for i in 0...self.spec.branches.count {
                            for r in (i == 0 ? self.spec.ribbons : self.spec.branches[i - 1].ribbons) where d > r.from && d < r.to {
                                guard let l = self.lane(i, d) else { continue }
                                let edge = l.half * r.cover + Noise.fbm(x / 7, d / 7, octaves: 2, seed: 92) * 3
                                w = max(w, (1 - smoothstep(edge - 0.7, edge + 0.7, abs(x - l.x))) * smoothstep(0, 5, min(d - r.from, r.to - d)))
                            }
                        }
                        for s in self.spec.islands where abs(d - s.d) < s.radius { w *= smoothstep(0.72, 0.95, simd_length(SIMD2(d - s.d, x - self.frame(d).x - s.u)) / s.radius) }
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

    /// Whether there is water within a few steps, in the desert.
    private func oasis(x: Float, d: Float) -> Bool {
        spec.landscape.style == .desert && [SIMD2<Float>(0, 0), SIMD2(5, 0), SIMD2(-5, 0), SIMD2(0, 5), SIMD2(0, -5)].contains { iciness(x: x + $0.x, z: -d - $0.y) > 0.4 }
    }

    private func place(_ wanted: Obstacle.Look, x: Float, d: Float, size: Float, variant: Float) {
        // Palms grow by the water.
        let look = wanted.rawValue <= Obstacle.Look.snag.rawValue && oasis(x: x, d: d) ? .spruce : wanted
        let kind: Obstacle.Kind = look.rawValue <= Obstacle.Look.snag.rawValue ? .tree : look == .spire ? .ice : .rock
        let radius: Float, height: Float
        switch look {
        case .fir, .spruce, .birch, .snag: radius = 0.28 + size * 0.035; height = size
        case .spire: radius = size * 0.24; height = size
        case .slab: radius = size * 0.85; height = size * 0.6
        case .pillar: radius = size * 0.85; height = size * 2.6
        case .cabin: radius = 2.9; height = 4.4
        case .snowman: radius = 0.6; height = 1.9
        case .hidden: radius = size; height = 4
        default: radius = size * 0.85; height = size * 0.9
        }
        obstacles.append(Obstacle(kind: kind, look: look, position: SIMD3(x, surface(x: x, z: -d).height, -d), radius: radius, height: height, yaw: variant * 6.283, variant: variant))
    }

    private func species(_ roll: Float) -> Obstacle.Look {
        let w = spec.landscape.trees, r = clamp((roll - 0.5) * 1.35 + 0.5, 0, 0.999) * w.sum()
        return r < w.x ? .fir : r < w.x + w.y ? .spruce : r < w.x + w.y + w.z ? .birch : .snag
    }

    private func placeObjects() {
        for i in 0...spec.branches.count {
            let b = i > 0 ? spec.branches[i - 1] : nil
            for t in b?.trees ?? spec.trees { place(species(Noise.hash(Int32(t.x), Int32(t.y), 8)), x: lane(i, t.x)!.x + t.y, d: t.x, size: t.z, variant: Noise.hash(Int32(t.x), Int32(t.y), 5)) }
            for r in b?.rocks ?? spec.rocks { let v = Noise.hash(Int32(r.x), Int32(r.y), 6); place(v < 0.5 ? .boulder : .block, x: lane(i, r.x)!.x + r.y, d: r.x, size: r.z, variant: v) }
        }
        for s in spec.spires { place(.spire, x: center(s.x) + s.y, d: s.x, size: s.z, variant: Noise.hash(Int32(s.x), Int32(s.y), 7)) }
        for a in spec.arches { for s in [Float(-1), 1] { place(.spire, x: center(a) + s * halfWidth(a) * 0.88, d: a, size: 3.6, variant: s > 0 ? 0.2 : 0.7) } }
        for c in spec.cabins { place(.cabin, x: center(c.x) + c.y, d: c.x, size: 1, variant: 0.25 * Noise.hash(Int32(c.x), Int32(c.y), 9) + (c.y < 0 ? 0 : 0.5)) }
        for c in spec.snowmen { place(.snowman, x: center(c.x) + c.y, d: c.x, size: 1, variant: 0.42 + 0.16 * Noise.hash(Int32(c.x), Int32(c.y), 9)) }
        for r in spec.ruins { let x = front(r) + r.side * 1.3; for k in 0...Int(r.length / 2) { place(.hidden, x: x, d: r.d + Float(k) * 2, size: 1.3, variant: 0) } }
        for s in spec.islands {
            for k in 0..<Int32(s.trees) {
                let a = Float(k) / Float(s.trees) * 6.283 + s.d, v = Noise.hash(k, Int32(s.d), 16), r = s.radius * (0.12 + 0.36 * Noise.hash(k, Int32(s.d), 17))
                if k % 4 == 3 { place(.boulder, x: center(s.d) + s.u + cos(a) * r, d: s.d + sin(a) * r, size: 0.7 + 0.7 * v, variant: v) }
                else { place(species(v), x: center(s.d) + s.u + cos(a) * r, d: s.d + sin(a) * r, size: 4.5 + 4 * v, variant: v) }
            }
        }
        for f in forks { place(.hidden, x: f.x, d: f.d, size: 0.5, variant: 0) }

        let cell: Float = 4.6
        for j in 0..<Int32((spec.length + Self.startMargin + Self.endMargin) / cell) {
            for i in 0..<Int32(256 / cell) {
                let x = Self.minX + (Float(i) + 0.15 + 0.7 * Noise.hash(i, j, 11)) * cell
                let d = -Self.startMargin + (Float(j) + 0.15 + 0.7 * Noise.hash(i, j, 12)) * cell
                let away = outside(x: x, d: d)
                guard away > 3.5, abs(x) < 125 else { continue }
                if let t = tunnelPath(d), abs(x - t.x) < 8 { continue }
                if inRuin(x: x, d: d) { continue }
                if pits.contains(where: { d > $0.d - 4 && d < $0.end + 4 }), away < 10 { continue }
                if away < 12, (spec.cabins + spec.snowmen).contains(where: { simd_length(SIMD2(d - $0.x, x - center($0.x) - $0.y)) < 7 }) || forks.contains(where: { simd_length(SIMD2(d - $0.d, x - $0.x)) < 6 }) { continue }
                let grove = Noise.value(x / 26, d / 26, 13)
                // The woods thicken away from the run, where nobody has to dodge them.
                let density = spec.treeDensity * smoothstep(3, 22, away) * smoothstep(0.22 - 0.12 * smoothstep(12, 30, away), 0.62 - 0.2 * smoothstep(12, 30, away), grove) + 0.05 + (oasis(x: x, d: d) ? 0.35 : 0)
                let roll = Noise.hash(i, j, 14), v = Noise.hash(i, j, 15)
                if roll < density { place(species(Noise.value(x / 38, d / 38, spec.seed &+ 60) * 0.55 + Noise.hash(i, j, 18) * 0.45), x: x, d: d, size: 5 + 7.5 * v * lerp(0.6, 1, smoothstep(4, 25, away)), variant: v) }
                else if roll > 0.982 - 0.02 * smoothstep(10, 24, away) {
                    let pick = Noise.hash(i, j, 19), far = smoothstep(8, 24, away)
                    place(pick < 0.35 ? .boulder : pick < 0.62 ? .block : pick < 0.86 ? .slab : far > 0.5 ? .pillar : .boulder, x: x, d: d, size: (0.8 + 1.8 * v) * (1 + 0.7 * far), variant: v)
                }
            }
        }

        let lines = spec.fish + spec.branches.enumerated().flatMap { i, b in b.fish.map { var f = $0; f.lane = i + 1; return f } }
        for l in lines {
            for i in 0..<l.count {
                let t = l.count > 1 ? Float(i) / Float(l.count - 1) : 0.5
                let d = l.d + Float(i) * l.spacing, x = (l.tunnel ? tunnelPath(d)?.x ?? center(d) : lane(l.lane, d)?.x ?? center(d)) + l.u + l.drift * t
                let arc = l.lift * 4 * t * (1 - t)
                fish.append(SIMD3(x, rideHeight(x: x, d: d) + 0.75 + arc, -d))
            }
        }

        for i in 0...spec.branches.count {
            for (kind, d, u) in i == 0 ? spec.powers : spec.branches[i - 1].powers {
                let x = lane(i, d)!.x + u
                powerUps.append(PowerUp(kind: kind, position: SIMD3(x, rideHeight(x: x, d: d) + 0.95, -d)))
            }
        }

        let count = Int((spec.length + Self.startMargin + Self.endMargin) / bucketSize) + 1
        buckets = Array(repeating: [], count: count); fishBuckets = buckets
        for (i, o) in obstacles.enumerated() { buckets[bucket(o.position.z)].append(Int32(i)) }
        for (i, f) in fish.enumerated() { fishBuckets[bucket(f.z)].append(Int32(i)) }
    }
}
