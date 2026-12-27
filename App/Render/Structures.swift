import Foundation
import simd
import SnowCore

/// Bridges, ice arches and the bobsled tube, built in world space for one course.
enum Structures {
    private static let ice = V3(0.50, 0.74, 0.90), deep = V3(0.16, 0.42, 0.66), frost = V3(0.84, 0.93, 0.99)

    static func build(_ course: Course) -> MeshData {
        if course.spec.landscape.overgrown { return Overgrown.build(course) }
        var m = MeshData()
        for d in course.decks { bridge(d, &m) }
        for p in course.spec.pits where p.bridge == nil { warn(course, p, &m) }
        for a in course.spec.arches { arch(course, a, &m) }
        if let t = course.spec.tunnel { tube(course, t, &m) }
        for f in course.forks { sign(course, f.branch, V3(f.x, course.surface(x: f.x, z: -f.d).height, -f.d), &m) }
        return m
    }

    private static func quad(_ m: inout MeshData, _ p: [V3], _ n: [V3], _ c: [V4], gloss: UInt8) {
        let i = UInt32(m.vertices.count)
        for k in 0..<4 { m.vertices.append(MeshVertex(p[k], n[k], c[k], extra: SIMD4(0, 0, 0, gloss))) }
        let flip = simd_dot(simd_cross(p[1] - p[0], p[2] - p[0]), n[0]) < 0
        m.indices += flip ? [i, i + 2, i + 1, i, i + 3, i + 2] : [i, i + 1, i + 2, i, i + 2, i + 3]
    }

    /// A box along `a` to `b`: `half` wide to each side, `thick` down from the top.
    static func beam(_ m: inout MeshData, _ a: V3, _ b: V3, half: Float, thick: Float, _ color: V4, gloss: UInt8 = 25) {
        let along = simd_normalize(b - a), side = simd_normalize(simd_cross(along, abs(along.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0))), up = simd_cross(side, along)
        let s = side * half, t = up * thick
        func face(_ p: [V3], _ n: V3) { quad(&m, p, [n, n, n, n], [color, color, color, color], gloss: gloss) }
        face([a - s, a + s, b + s, b - s], up); face([a - s - t, a + s - t, b + s - t, b - s - t], -up)
        face([a + s, b + s, b + s - t, a + s - t], side); face([a - s, b - s, b - s - t, a - s - t], -side)
        face([a - s, a + s, a + s - t, a - s - t], -along); face([b - s, b + s, b + s - t, b - s - t], along)
    }

    private static func bridge(_ d: Deck, _ m: inout MeshData) {
        let n = max(6, Int((d.from.z - d.to.z) / 0.55))
        for i in 0..<n {
            let a = d.point((Float(i) + 0.04) / Float(n)), b = d.point((Float(i) + 0.96) / Float(n)), v = 0.75 + 0.5 * Noise.hash(Int32(i), Int32(d.from.z), 3)
            beam(&m, a, b, half: d.half, thick: 0.14, V4(V3(0.36, 0.19, 0.09) * v, 0.45))
        }
        for s in [Float(-1), 1] {
            for i in 0..<6 {        // kerb logs, then stringers underneath
                let o = V3(s * (d.half - 0.05), 0.16, 0), a = d.point(Float(i) / 6), b = d.point(Float(i + 1) / 6)
                beam(&m, a + o, b + o, half: 0.13, thick: 0.26, V4(0.30, 0.15, 0.07, 0.9))
                beam(&m, a + V3(s * d.half * 0.6, -0.14, 0), b + V3(s * d.half * 0.6, -0.14, 0), half: 0.16, thick: 0.45, V4(0.20, 0.10, 0.05, 0))
            }
            for t in [Float(0.02), 0.98] {       // marker posts, so the bridge reads from far away
                post(&m, d.point(t) + V3(s * (d.half + 0.2), 0, 0))
            }
        }
    }

    private static func post(_ m: inout MeshData, _ p: V3) {
        for k in 0..<4 { beam(&m, p + V3(0, Float(k) * 0.55 - 0.3, 0), p + V3(0, Float(k + 1) * 0.55 - 0.3, 0), half: 0.13, thick: 0.26, k % 2 == 0 ? V4(0.92, 0.20, 0.13, 0) : V4(0.95, 0.92, 0.86, 0)) }
    }

    /// Colours for each kind of route: green is easy, gold has the fish, red is fast.
    static func color(_ s: Branch.Style) -> V3 { switch s { case .easy: V3(0.10, 0.62, 0.30); case .fish: V3(1.0, 0.62, 0.06); case .fast: V3(0.92, 0.12, 0.10) } }

    /// A tall post with an arrow each way, standing where a route leaves the run.
    static func sign(_ course: Course, _ branch: Int, _ foot: V3, _ m: inout MeshData) {
        let b = course.spec.branches[branch], side: Float = course.lane(branch + 1, -foot.z)!.x > course.center(-foot.z) ? 1 : -1
        beam(&m, foot - V3(0, 0.6, 0), foot + V3(0, 4.3, 0), half: 0.12, thick: 0.24, V4(0.30, 0.16, 0.08, 0.6))
        for (dir, y, c) in [(side, Float(3.9), color(b.style)), (-side, 2.7, color(.easy))] {
            let at = foot + V3(0, y, 0.2), v = V4(c, 0), rim = V4(0.96, 0.94, 0.90, 0)
            for (grow, z, paint) in [(Float(0.10), Float(0), rim), (0, 0.05, v)] {       // cream border behind, colour in front
                let a = V3(-0.5 * dir, 0, z), h = 0.42 + grow, e = 1.5 * dir, g = grow * dir, n = V3(0, 0, 1)
                quad(&m, [at + a + V3(-g, -h, 0), at + V3(e, -h, z), at + V3(e, h, z), at + a + V3(-g, h, 0)], [n, n, n, n], [paint, paint, paint, paint], gloss: 60)
                let p = at + V3(e, -h - 0.22, z), q = at + V3(e + 0.75 * dir + g, 0, z), r = at + V3(e, h + 0.22, z)
                if dir > 0 { m.triangle(p, q, r, paint, paint, paint) } else { m.triangle(q, p, r, paint, paint, paint) }
            }
            beam(&m, at + V3(-0.6 * dir, 0.52, -0.05), at + V3(1.5 * dir, 0.52, -0.05), half: 0.13, thick: 0.10, V4(0.94, 0.96, 1, 0))
        }
    }

    /// Striped posts and a rope uphill of an open pit, which is otherwise hidden by the slope.
    static func warn(_ course: Course, _ p: Pit, _ m: inout MeshData) {
        let d = p.d - 2.6, n = 4, feet = (0..<n).map { i -> V3 in
            let x = course.center(d) + p.u + (Float(i) / Float(n - 1) - 0.5) * p.width
            return V3(x, course.surface(x: x, z: -d).height, -d)
        }
        for f in feet { post(&m, f) }
        for i in 0..<(n - 1) { beam(&m, feet[i] + V3(0, 1.45, 0), feet[i + 1] + V3(0, 1.45, 0), half: 0.05, thick: 0.10, V4(0.95, 0.24, 0.12, 0)) }
    }

    private static func arch(_ course: Course, _ d: Float, _ m: inout MeshData) {
        let w = course.halfWidth(d) * 0.88, cx = course.center(d), sides = 7, steps = 18
        let l = course.surface(x: cx - w, z: -d).height, r = course.surface(x: cx + w, z: -d).height
        func centre(_ i: Int) -> V3 {
            let a = Float(i) / Float(steps) * .pi, t = Float(i) / Float(steps)
            return V3(cx - cos(a) * w, lerp(l, r, t) - 0.6 + sin(a) * 7.4, -d + 0.8 * sin(a * 2 + d))
        }
        func ring(_ i: Int) -> [V3] {
            let c = centre(i), t = simd_normalize(centre(min(steps, i + 1)) - centre(max(0, i - 1))), b = V3(0, 0, 1), n = simd_normalize(simd_cross(t, b))
            let size = 0.62 + 0.75 * pow(abs(Float(i) / Float(steps) * 2 - 1), 2)
            return (0..<sides).map { k in
                let a = Float(k) / Float(sides) * 2 * .pi, rough = 0.78 + 0.5 * Noise.hash(Int32(i), Int32(k), Int32(d))
                return c + (n * cos(a) + b * sin(a)) * size * rough
            }
        }
        var last = ring(0)
        for i in 1...steps {
            let next = ring(i), mid = (centre(i) + centre(i - 1)) / 2
            for k in 0..<sides {
                let p = [last[k], last[(k + 1) % sides], next[(k + 1) % sides], next[k]], face = (p[0] + p[1] + p[2] + p[3]) / 4
                let n = simd_normalize(face - mid), c = V4(simd_mix(deep, ice, V3(repeating: 0.35 + 0.65 * Noise.hash(Int32(i), Int32(k), 5))), 0.7)
                quad(&m, p, [n, n, n, n], [c, c, c, c], gloss: 210)
            }
            last = next
            if i > 3, i < steps - 3 {        // icicles
                let len = 0.7 + 1.5 * Noise.hash(Int32(i), 9, Int32(d)), top = centre(i) - V3(0, 0.35, 0)
                cone(&m, top, top - V3(0, len, 0), 0.17)
            }
        }
    }

    private static func cone(_ m: inout MeshData, _ base: V3, _ tip: V3, _ r: Float) {
        let c = V4(frost, 0)
        for k in 0..<5 {
            func p(_ j: Int) -> V3 { let a = Float(j) / 5 * 2 * .pi; return base + V3(cos(a) * r, 0, sin(a) * r) }
            let a = p(k), b = p(k + 1), n = simd_normalize((a + b) / 2 - base)
            let g = SIMD4<UInt8>(0, 0, 0, 220)
            if simd_dot(simd_cross(b - a, tip - a), n) > 0 { m.triangle(a, b, tip, c, c, c, extra: (g, g, g)) } else { m.triangle(b, a, tip, c, c, c, extra: (g, g, g)) }
        }
    }

    /// Ice shell with a skylight along the top and a thick rib every few metres.
    static func tube(_ course: Course, _ t: Tunnel, _ m: inout MeshData, colors: (V3, V3, V3) = (deep, ice, frost), gloss: UInt8 = 200) {
        let (deep, ice, frost) = colors
        var ds: [Float] = []; var d = t.start
        while d < t.end { if course.tunnelPath(d)?.covered == true { ds.append(d) }; d += 1.6 }
        guard ds.count > 3 else { return }
        let segments = 22, lo: Float = -0.42, hi = Float.pi + 0.42
        func point(_ d: Float, _ k: Int, _ grow: Float) -> (V3, V3) {
            let p = course.tunnelPath(d)!, a = lerp(lo, hi, Float(k) / Float(segments)), n = V3(cos(a), sin(a), 0)
            return (V3(p.x, p.floor + 2.5, -d) + V3(n.x * (Tunnel.half + 0.45 + grow), n.y * (4.3 + grow), 0), n)
        }
        func strip(_ a: Float, _ b: Float, _ k: Int, _ inner: Float, _ outer: Float, _ c: V3, _ c2: V3) {
            for (g, s, col) in [(inner, Float(-1), c), (outer, 1, c2)] {
                let p = [point(a, k, g), point(a, k + 1, g), point(b, k + 1, g), point(b, k, g)]
                quad(&m, p.map(\.0), p.map { $0.1 * s }, Array(repeating: V4(col, s > 0 ? 0.8 : 0), count: 4), gloss: gloss)
            }
        }
        func rim(_ d: Float, _ inner: Float, _ outer: Float, _ facing: Float, _ c: V3) {
            for k in 0..<segments {
                let p = [point(d, k, inner).0, point(d, k + 1, inner).0, point(d, k + 1, outer).0, point(d, k, outer).0], n = V3(0, 0, facing)
                quad(&m, p, [n, n, n, n], Array(repeating: V4(c, 0), count: 4), gloss: min(gloss, 160))
            }
        }
        for i in 0..<(ds.count - 1) {
            for k in 0..<segments where !(9...12).contains(k) {
                let v = 0.6 + 0.4 * Noise.hash(Int32(i / 2), Int32(k / 2), 21)
                strip(ds[i], ds[i + 1], k, 0, 0.22, simd_mix(deep, frost, V3(repeating: v * 0.75)), simd_mix(ice, frost, V3(repeating: v)))
            }
            let mouth = i == 0 || i == ds.count - 2
            if mouth || i % 5 == 0 {
                let a = ds[i], b = a + (mouth ? 1.1 : 0.6), c = mouth ? V3(0.95, 0.24, 0.12) : frost
                for k in 0..<segments { strip(a, b, k, -0.16, mouth ? 0.7 : 0.42, c, c) }
                rim(a, -0.16, mouth ? 0.7 : 0.42, 1, c); rim(b, -0.16, mouth ? 0.7 : 0.42, -1, c)
            }
        }
    }
}

extension Models {
    /// Stands in for the spire in the overgrown city.
    static func brokenColumn() -> MeshData { Overgrown.column(sides: 18, tall: 1, from: -0.05, radius: 0.17, fallen: true) }

    /// A cluster of leaning ice crystals, one unit tall.
    static func spire() -> MeshData {
        var m = MeshData(), g = SIMD4<UInt8>(0, 0, 0, 225); g.w = 225
        for i in 0..<7 {
            let a = Float(i) * 2.4, main = i == 0, out = main ? 0 : 0.10 + 0.09 * Noise.hash(Int32(i), 1, 9)
            let foot = V3(cos(a) * out, -0.12, sin(a) * out), h = main ? 1.0 : 0.38 + 0.36 * Noise.hash(Int32(i), 2, 9), r: Float = main ? 0.15 : 0.085
            let top = foot + V3(cos(a) * out * 1.5, h, sin(a) * out * 1.5) + V3(main ? 0.05 : 0, 0.12, 0)
            for k in 0..<6 {
                func ring(_ j: Int, _ t: Float, _ s: Float) -> V3 { let b = Float(j) / 6 * 2 * .pi + a; return simd_mix(foot, top, V3(repeating: t)) + V3(cos(b), 0, sin(b)) * (r * s) }
                let shade = V4(simd_mix(V3(0.14, 0.42, 0.68), V3(0.66, 0.86, 0.97), V3(repeating: Noise.hash(Int32(i), Int32(k), 4))), 0.35)
                let p = ring(k, 0, 1.15), q = ring(k + 1, 0, 1.15), u = ring(k, 0.72, 0.85), v = ring(k + 1, 0.72, 0.85)
                m.triangle(p, u, q, shade, shade, shade, extra: (g, g, g)); m.triangle(q, u, v, shade, shade, shade, extra: (g, g, g)); m.triangle(u, top, v, shade, shade, shade, extra: (g, g, g))
            }
        }
        return m
    }
}
