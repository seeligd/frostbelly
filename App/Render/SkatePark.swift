import Foundation
import simd
import SnowCore

/// Tubes, ramps, trucks and city lights. `extra.x` picks a pattern drawn by the shader: 1 for a mural, 2 for lit offices, 3 for corrugated steel. Gloss 255 is a lamp.
enum SkatePark {
    private static let cyan = V3(0.05, 0.75, 0.95), pink = V3(0.98, 0.14, 0.52), orange = V3(1.0, 0.42, 0.06), violet = V3(0.45, 0.22, 0.95), lime = V3(0.55, 0.90, 0.15), glow = [cyan, pink, orange, violet, lime]
    private static let steel = V4(0.42, 0.44, 0.50, 0), concrete = V4(0.36, 0.37, 0.42, 0), dark = V4(0.045, 0.045, 0.065, 0), warm = V4(1.0, 0.72, 0.36, 0), cream = V4(0.84, 0.80, 0.72, 0)
    private static func h(_ a: Int, _ b: Int, _ seed: Int32) -> Float { Overgrown.h(a, b, seed) }
    private static let B = Overgrown.block
    private static func rod(_ m: inout MeshData, _ p: [V3], _ r: Float, _ c: V4, sides: Int = 5, gloss: UInt8 = 90) { Overgrown.tube(&m, p, r, r, sides: sides, c, gloss: gloss) }

    static func levels(_ look: Obstacle.Look) -> Scenery.Levels {
        func three(_ f: (Int) -> MeshData) -> Scenery.Levels { Scenery.Levels(near: f(0), mid: f(1), far: f(2)) }
        switch look {
        case .fir: return three { tree($0, tall: false) }
        case .spruce: return three { tree($0, tall: true) }
        case .birch, .snag: return three(lamp)
        case .boulder: return three(wheel)
        case .block: return three { _ in box(V3(0.95, 0.80, 0.80), V4(0.42, 0.28, 0.15, 0)) }
        case .slab: return three { _ in box(V3(1.05, 0.42, 0.62), concrete) }
        case .pillar: return three(can)
        case .cabin: let m = truck(); return Scenery.Levels(near: m, mid: m, far: m)
        case .snowman: let m = speakers(); return Scenery.Levels(near: m, mid: m, far: m)
        case .spire, .hidden: return Scenery.levels(look)
        }
    }

    // MARK: Things beside the run

    /// A park tree: round balls of leaves, or one tall flame.
    private static func tree(_ l: Int, tall: Bool) -> MeshData {
        var m = MeshData(); let rows = [8, 5, 3][l], around = [13, 8, 5][l], low = V4(tall ? V3(0.018, 0.075, 0.075) : V3(0.030, 0.105, 0.070), 0), top = tall ? V3(0.075, 0.250, 0.200) : V3(0.170, 0.360, 0.170)
        Overgrown.tube(&m, [V3(0, -0.06, 0), V3(0, tall ? 0.2 : 0.5, 0)], 0.028, 0.020, sides: [7, 4, 3][l], V4(0.17, 0.11, 0.09, 0))
        let puffs: [(V3, V3)] = tall ? [(V3(0, 0.55, 0), V3(0.15, 0.46, 0.15))] : [(V3(0, 0.74, 0), V3(0.25, 0.23, 0.25)), (V3(0.17, 0.58, 0.05), V3(0.17, 0.15, 0.17)), (V3(-0.14, 0.56, 0.12), V3(0.18, 0.15, 0.18)), (V3(-0.03, 0.58, -0.17), V3(0.17, 0.15, 0.17))]
        for (c, r) in l == 2 ? Array(puffs.prefix(1)) : puffs { Desert.ball(&m, c, r * (l == 2 ? 1.15 : 1), low, rows: rows, around: around, gloss: 8, sway: 90, top: top) }
        if l == 0, !tall { for i in 0..<26 { let y = 1 - 1.5 * Float(i) / 26, a = Float(i) * 2.4, s = sqrt(max(0, 1 - y * y)), d = V3(cos(a) * s, y, sin(a) * s); Overgrown.leaf(&m, V3(0, 0.74, 0) + d * 0.245, simd_normalize(V3(d.x, d.y - 0.6, d.z)), d, 0.055, V4(0.95, 0.42, 0.62, 0), sway: 0.35, wide: 0.45, both: true) } }       // blossom
        return m
    }

    private static func lamp(_ l: Int) -> MeshData {
        var m = MeshData(); let sides = [6, 4, 3][l]
        Overgrown.tube(&m, [V3(0, -0.05, 0), V3(0, 0.88, 0), V3(0.05, 0.97, 0), V3(0.16, 0.985, 0)], 0.014, 0.008, sides: sides, dark, gloss: 90); B(&m, V3(-0.03, -0.05, -0.03), V3(0.03, 0.05, 0.03), dark, 0, 60)
        B(&m, V3(0.10, 0.975, -0.028), V3(0.23, 0.995, 0.028), dark, 0, 90); B(&m, V3(0.11, 0.962, -0.022), V3(0.22, 0.975, 0.022), warm, 0, 255)
        return m
    }

    /// Someone's lost skateboard wheel, as big as a boulder.
    private static func wheel(_ l: Int) -> MeshData {
        var m = MeshData(); let n = [28, 14, 8][l], ring: [(x: Float, r: Float, c: V4)] = [(-0.36, 0.30, cream), (-0.42, 0.36, cream), (-0.45, 0.68, V4(pink * 0.8, 0)), (-0.34, 0.90, V4(pink * 0.8, 0)), (0.34, 0.90, V4(pink * 0.8, 0)), (0.45, 0.68, V4(pink * 0.8, 0)), (0.42, 0.36, cream), (0.36, 0.30, cream), (0.36, 0.0, dark)]
        func p(_ i: Int, _ k: Int) -> V3 { let a = Float(k) / Float(n) * 2 * .pi; return V3(ring[i].x, 0.45 + cos(a) * ring[i].r, sin(a) * ring[i].r) }
        for i in 1..<ring.count { for k in 0..<n { let q = [p(i - 1, k), p(i - 1, k + 1), p(i, k + 1), p(i, k)], mid = (q[0] + q[1] + q[2] + q[3]) / 4, out = V3(mid.x * 1.2, (mid.y - 0.45) * (i == 1 || i == ring.count - 2 ? -1 : 1), mid.z), f = simd_normalize(simd_cross(q[1] - q[0], q[2] - q[0]) + V3(1e-6, 0, 0)); Overgrown.quad(&m, q, simd_dot(f, out) < 0 ? -f : f, i == ring.count - 1 ? dark : ring[i].c, gloss: 140) } }
        for k in 0..<n { m.triangle(V3(-0.36, 0.45, 0), p(0, k + 1), p(0, k), dark, dark, dark) }; m.orient()
        return m
    }

    /// A box to slide along, its edges capped with steel.
    private static func box(_ s: V3, _ c: V4) -> MeshData {
        var m = MeshData(); B(&m, V3(-s.x, -0.8, -s.z), V3(s.x, s.y, s.z), c, 1, 40); let e: Float = 0.055
        for z in [-s.z, s.z] { B(&m, V3(-s.x - e, s.y - e, z - e), V3(s.x + e, s.y + e, z + e), steel, 0, 200) }
        for x in [-s.x, s.x] { B(&m, V3(x - e, s.y - e, -s.z), V3(x + e, s.y + e, s.z), steel, 0, 200) }
        return m
    }

    /// A giant can of spray paint.
    private static func can(_ l: Int) -> MeshData {
        var m = MeshData(); let n = [22, 12, 7][l]
        func ring(_ r0: Float, _ r1: Float, _ y0: Float, _ y1: Float, _ c: V4, _ gloss: UInt8) { for k in 0..<n {
            func p(_ k: Int, _ r: Float, _ y: Float) -> V3 { let a = Float(k) / Float(n) * 2 * .pi; return V3(cos(a) * r, y, sin(a) * r) }
            let a = (Float(k) + 0.5) / Float(n) * 2 * .pi, flat: Float = y1 == y0 ? 1 : 0, up = V3(cos(a) * (1 - flat), flat + (r0 - r1) / max(0.001, y1 - y0) * (1 - flat), sin(a) * (1 - flat)), f = simd_normalize(up)
            Overgrown.quad(&m, [p(k, r0, y0), p(k + 1, r0, y0), p(k + 1, r1, y1), p(k, r1, y1)], f, c, normals: flat > 0 ? nil : [p(k, 1, f.y), p(k + 1, 1, f.y), p(k + 1, 1, f.y), p(k, 1, f.y)], gloss: gloss)
        } }
        ring(0.74, 0.74, -0.8, 0.10, steel, 170); ring(0.72, 0.72, 0.10, 0.75, V4(cyan * 0.75, 0), 130); ring(0.72, 0.72, 0.75, 0.95, cream, 130); ring(0.72, 0.72, 0.95, 1.60, V4(violet * 0.8, 0), 130); ring(0.76, 0.76, 1.60, 1.68, steel, 190); ring(0.74, 0.40, 1.68, 1.95, steel, 190)
        ring(0.40, 0.40, 1.95, 2.05, steel, 190); ring(0.40, 0.0, 2.05, 2.0501, steel, 160); ring(0.22, 0.20, 2.05, 2.42, V4(pink, 0), 120); ring(0.20, 0.0, 2.42, 2.4201, V4(pink, 0), 120); B(&m, V3(0.17, 2.25, -0.05), V3(0.23, 2.33, 0.05), dark, 0, 60)
        return m
    }

    /// A food truck, lit up for the evening.
    private static func truck() -> MeshData {
        var m = MeshData(); let paint = V4(0.06, 0.42, 0.46, 0)
        B(&m, V3(-1.35, 0.25, -2.1), V3(1.35, 3.0, 2.9), paint, 0, 120); B(&m, V3(-1.2, -1.2, -2.9), V3(1.2, 0.25, 2.8), dark, 0, 30); B(&m, V3(-1.36, 1.0, -2.11), V3(1.36, 1.25, 2.91), cream, 0, 120); B(&m, V3(-1.25, 0.25, -3.2), V3(1.25, 1.7, -2.1), paint, 0, 120); B(&m, V3(-1.15, 1.7, -2.85), V3(1.15, 2.6, -2.1), V4(0.10, 0.18, 0.24, 0), 0, 220); B(&m, V3(-1.4, 3.0, -2.2), V3(1.4, 3.12, 3.0), cream, 0, 90)
        for s in [Float(-1), 1] {
            let x = s * 1.35; B(&m, V3(min(x, x + s * 0.03), 1.45, -1.2), V3(max(x, x + s * 0.03), 2.45, 1.8), V4(1.0, 0.70, 0.32, 0), 0, 255); B(&m, V3(min(x, x + s * 0.45), 1.33, -1.3), V3(max(x, x + s * 0.45), 1.43, 1.9), cream, 0, 60)
            for k in 0..<8 { let z = -1.4 + Float(k) * 0.425; Overgrown.quad(&m, [V3(x, 2.75, z), V3(x, 2.75, z + 0.425), V3(x + s * 1.0, 2.42, z + 0.425), V3(x + s * 1.0, 2.42, z)], V3(s * 0.3, 0.95, 0), k % 2 == 0 ? V4(pink * 0.85, 0) : cream); Overgrown.quad(&m, [V3(x, 2.74, z), V3(x, 2.74, z + 0.425), V3(x + s * 1.0, 2.41, z + 0.425), V3(x + s * 1.0, 2.41, z)], V3(-s * 0.3, -0.95, 0), k % 2 == 0 ? V4(pink * 0.5, 0) : cream * 0.6) }
            for z in [Float(-2.3), 1.7] { rod(&m, [V3(s * 1.05, 0.38, z), V3(s * 1.42, 0.38, z)], 0.46, dark, sides: 14, gloss: 40); rod(&m, [V3(s * 1.40, 0.38, z), V3(s * 1.45, 0.38, z)], 0.22, steel, sides: 10, gloss: 200) }
            for z in [Float(-3.22)] { B(&m, V3(s * 0.85 - 0.18, 0.75, z), V3(s * 0.85 + 0.18, 1.05, z + 0.04), V4(1, 0.9, 0.7, 0), 0, 255) }
        }
        // An ice lolly on the roof.
        Desert.ball(&m, V3(0, 4.2, 0.6), V3(0.42, 0.62, 0.30), V4(pink, 0), gloss: 160, top: orange); rod(&m, [V3(0, 3.1, 0.6), V3(0, 3.7, 0.6)], 0.09, V4(0.72, 0.52, 0.30, 0), gloss: 20)
        for k in 0..<12 { let t = Float(k) / 11; for x in [Float(-1.42), 1.42] { B(&m, V3(x - 0.05, 2.98, -2.1 + t * 5 - 0.05), V3(x + 0.05, 3.08, -2.1 + t * 5 + 0.05), V4(glow[k % 5], 0), 0, 255) } }
        return m
    }

    /// A tower of loudspeakers.
    private static func speakers() -> MeshData {
        var m = MeshData()
        for (y, s, k) in [(Float(-0.2), Float(0.62), 0), (1.02, 0.50, 1)] {
            B(&m, V3(-s, y, -s * 0.8), V3(s, y + s * 1.95, s * 0.8), dark, 0, 60); let c = V4(glow[k + 1], 0)
            for z in [Float(-1), 1] { for (cy, r) in [(y + s * 0.72, s * 0.56), (y + s * 1.58, s * 0.26)] {
                func ring(_ r0: Float, _ r1: Float, _ z0: Float, _ z1: Float, _ c: V4, _ gloss: UInt8) { for i in 0..<18 { func p(_ i: Int, _ r: Float, _ z: Float) -> V3 { let a = Float(i) / 18 * 2 * .pi; return V3(cos(a) * r, cy + sin(a) * r, z) }; Overgrown.quad(&m, [p(i, r0, z0), p(i + 1, r0, z0), p(i + 1, r1, z1), p(i, r1, z1)], V3(0, 0, z), c, gloss: gloss) } }
                let f = z * s * 0.8; ring(r, r * 0.88, f + z * 0.02, f + z * 0.03, c, 255); ring(r * 0.88, r * 0.35, f + z * 0.02, f + z * 0.012, V4(0.13, 0.13, 0.16, 0), 40); ring(r * 0.35, 0.001, f + z * 0.02, f + z * 0.05, steel, 200)
            } }
        }
        return m
    }

    /// A bush in bloom.
    static func flowers() -> MeshData {
        var m = MeshData()
        for (c, r) in [(V3(0, 0.22, 0), Float(0.34)), (V3(0.26, 0.14, 0.10), 0.24), (V3(-0.20, 0.14, 0.18), 0.25)] { Desert.ball(&m, c, V3(r, r * 0.8, r), V4(0.025, 0.085, 0.050, 0), rows: 4, around: 7, gloss: 6, sway: 40, top: V3(0.110, 0.270, 0.120)) }
        for i in 0..<12 { let a = Float(i) * 2.4, y = 0.25 + 0.65 * h(i, 1, 31), s = sqrt(1 - y * y), d = V3(cos(a) * s, y, sin(a) * s), p = V3(0, 0.22, 0) + d * V3(0.35, 0.29, 0.35), c = V4(simd_mix([pink, orange, V3(0.95, 0.90, 0.95)][i % 3], V3(repeating: 0.8), V3(repeating: 0.15)), 0); for k in 0..<4 { let b = Float(k) * 1.57; Overgrown.leaf(&m, p, simd_normalize(V3(cos(b), 0.3, sin(b)) + d * 0.4), simd_normalize(d + V3(0, 0.5, 0)), 0.085, c, wide: 0.5, both: true) } }
        return m
    }

    /// A traffic cone, one unit tall.
    static func cone() -> MeshData {
        var m = MeshData(); let n = 18, paint = V4(1.0, 0.27, 0.03, 0); B(&m, V3(-0.24, -0.1, -0.24), V3(0.24, 0.045, 0.24), paint, 0, 60)
        for (y0, y1, c) in [(Float(0.04), Float(0.34), paint), (0.34, 0.50, cream), (0.50, 0.68, paint), (0.68, 0.80, cream), (0.80, 1.0, paint)] { for k in 0..<n {
            func p(_ k: Int, _ y: Float) -> V3 { let a = Float(k) / Float(n) * 2 * .pi, r = 0.185 - 0.15 * y; return V3(cos(a) * r, y, sin(a) * r) }; func d(_ k: Int) -> V3 { let a = Float(k) / Float(n) * 2 * .pi; return V3(cos(a), 0.15, sin(a)) }
            Overgrown.quad(&m, [p(k, y0), p(k + 1, y0), p(k + 1, y1), p(k, y1)], d(k), c, normals: [d(k), d(k + 1), d(k + 1), d(k)], gloss: c == cream ? 150 : 70)
        } }
        return m
    }

    // MARK: On the run

    /// A closed tube of coloured panels with windows down its sides, bands of light inside, and a roof to ride on.
    private static func tube(_ course: Course, _ t: Tunnel, _ m: inout MeshData, hue: Int) {
        var ds: [Float] = []; var d = t.start; while d < t.end { if course.tunnelPath(d)?.covered == true { ds.append(d) }; d += 1.5 }
        guard ds.count > 3 else { return }; let segments = 24, lo: Float = -0.42, hi = Float.pi + 0.42, a = glow[hue % 5], b = glow[(hue + 2) % 5]
        func point(_ d: Float, _ k: Int, _ grow: Float) -> (V3, V3) { let p = course.tunnelPath(d)!, w = lerp(lo, hi, Float(k) / Float(segments)), n = V3(cos(w), sin(w), 0); return (V3(p.x + n.x * (Tunnel.half + 0.45 + grow), p.floor + 2.5 + n.y * (4.3 + grow), -d), n) }
        func strip(_ d0: Float, _ d1: Float, _ k: Int, _ grow: Float, _ c: V4, _ gloss: UInt8, inside: Bool) {
            let s: Float = inside ? -1 : 1, q = [point(d0, k, grow), point(d0, k + 1, grow), point(d1, k + 1, grow), point(d1, k, grow)]; Overgrown.quad(&m, q.map(\.0), (q[0].1 + q[1].1) * 0.5 * s, c, normals: q.map { $0.1 * s }, gloss: gloss)
        }
        func band(_ d0: Float, _ d1: Float, _ inner: Float, _ outer: Float, _ c: V4, _ gloss: UInt8) {
            for k in 0..<segments { strip(d0, d1, k, inner, c, gloss, inside: true); strip(d0, d1, k, outer, c, gloss, inside: false); for (d, s) in [(d0, Float(1)), (d1, -1)] { Overgrown.quad(&m, [point(d, k, inner).0, point(d, k + 1, inner).0, point(d, k + 1, outer).0, point(d, k, outer).0], V3(0, 0, s), c, gloss: gloss) } }
        }
        for i in 0..<(ds.count - 1) {
            for k in 0..<segments {
                let window = (4...6).contains(min(k, segments - 1 - k)) && i % 4 != 0
                if window { continue }
                let stripe = (i / 2 + k / 3) % 4, c = stripe == 0 ? b * 0.55 : stripe == 2 ? a * 0.75 : a * 0.55, roof = k > 7 && k < segments - 8
                strip(ds[i], ds[i + 1], k, 0, V4(c * 0.8, 0), 110, inside: true); strip(ds[i], ds[i + 1], k, 0.22, V4(roof ? (k % 2 == 0 ? a * 0.45 : a * 0.62) : c, 0), 130, inside: false)
            }
            if i % 6 == 3 { band(ds[i], ds[i] + 0.22, -0.10, 0.30, V4(i % 12 == 3 ? a : b, 0), 255) }
        }
        for d in [ds[0], ds[ds.count - 1] - 0.9] { band(d, d + 0.9, -0.12, 0.55, cream, 120); band(d + 0.3, d + 0.6, -0.16, 0.62, V4(a, 0), 255) }
    }

    /// Bright boards with chevrons over each jump, and a lit lip. The tall ones, which reach the roof of a tube, are pink.
    static func ramps(_ course: Course) -> MeshData {
        var m = MeshData()
        for (i, k) in course.kickers.enumerated() {
            let across = max(4, Int(k.width / 0.6)) / 2 * 2, lane = course.lane(k.lane, k.d)!.x + k.u, hue = k.height > 4 ? pink : [cyan, orange, violet][i % 3], top = k.d - 0.75, foot = k.d - k.length, step: Float = 0.6
            func p(_ j: Int, _ d: Float) -> V3 { let x = lane + (Float(j) / Float(across) - 0.5) * k.width; return V3(x, course.surface(x: x, z: -d).height + 0.08, -d) }
            // Each row bends back towards the sides, which makes the chevrons.
            func back(_ j: Int, _ d: Float) -> Float { clamp(d - abs(Float(j) - Float(across) / 2) * k.width / Float(across) * 0.8, foot, top) }
            func tile(_ j: Int, _ a: Float, _ b: Float, _ c: Float, _ e: Float, _ tone: V3, _ gloss: UInt8) { let q = [p(j, a), p(j + 1, b), p(j + 1, c), p(j, e)]; if max(a, b) - min(c, e) > 0.02 { Overgrown.quad(&m, q, course.surface(x: q[0].x, z: q[0].z).normal, V4(tone, 0), gloss: gloss) } }
            for j in 0..<across {
                tile(j, k.d - 0.25, k.d - 0.25, top, top, hue, 255)
                for r in 0..<Int((k.length + k.width * 0.4) / step) + 1 { let d0 = top - Float(r) * step, d1 = d0 - step; if d0 < foot { break }; tile(j, back(j, d0), back(j + 1, d0), back(j + 1, d1), back(j, d1), r % 5 < 2 ? hue * 0.62 : V3(0.12, 0.12, 0.17), 110) }
                // The corners that the first bent row leaves open.
                tile(j, top, top, back(j + 1, top), back(j, top), V3(0.12, 0.12, 0.17), 110)
            }
        }
        return m
    }

    /// Steel over a gap, with a rail each side.
    private static func bridge(_ d: Deck, _ m: inout MeshData) {
        for i in 0..<12 { let a = d.point(Float(i) / 12), b = d.point(Float(i + 1) / 12); Structures.beam(&m, a, b, half: d.half, thick: 0.18, V4(i % 2 == 0 ? V3(0.30, 0.31, 0.36) : V3(0.24, 0.25, 0.30), 0), gloss: 120) }
        for s in [Float(-1), 1] {
            let o = V3(s * (d.half + 0.08), 0, 0); rod(&m, (0...12).map { d.point(Float($0) / 12) + o + V3(0, 0.75, 0) }, 0.06, V4(orange, 0), gloss: 255); rod(&m, (0...12).map { d.point(Float($0) / 12) + o }, 0.09, steel, gloss: 190)
            for i in 0...6 { let p = d.point(Float(i) / 6) + o; rod(&m, [p, p + V3(0, 0.75, 0)], 0.045, steel, sides: 4, gloss: 190) }
        }
    }

    /// A hoop of light on two legs, for the snowy courses' arches of ice.
    private static func hoop(_ course: Course, _ d: Float, _ m: inout MeshData, hue: Int) {
        let w = course.halfWidth(d) * 0.88, cx = course.center(d), l = course.surface(x: cx - w, z: -d).height, r = course.surface(x: cx + w, z: -d).height
        func path(_ grow: Float, _ z: Float) -> [V3] { (0...28).map { i in let t = Float(i) / 28, a = t * .pi, e = pow(abs(cos(a)), 0.6) * (cos(a) < 0 ? -1 : 1), f = pow(max(0, sin(a)), 0.6); return V3(cx - e * (w + grow), lerp(l, r, t) - 0.6 + f * (8.6 + grow), -d + z) } }
        for z in [Float(-0.45), 0.45] { rod(&m, path(0.5, z), 0.11, steel, gloss: 180) }; rod(&m, path(0, 0), 0.11, steel, gloss: 180)
        let i = path(0, 0), o = path(0.5, 0.45), q = path(0.5, -0.45); for k in 0...28 { rod(&m, [i[k], o[k]], 0.05, steel, sides: 3); rod(&m, [i[k], q[k]], 0.05, steel, sides: 3); if k < 28 { rod(&m, [o[k], q[k + 1]], 0.05, steel, sides: 3) } }
        rod(&m, path(-0.28, 0.1), 0.10, V4(glow[hue % 5], 0), sides: 6, gloss: 255); rod(&m, path(0.80, 0.1), 0.08, V4(glow[(hue + 1) % 5], 0), sides: 6, gloss: 255)
    }

    /// Something to look at beside the run: a painted wall with a floodlight, or shipping containers in a stack.
    private static func stand(_ course: Course, _ r: Ruin, _ m: inout MeshData) {
        let x = course.front(r), s = r.side, seed = Int32(r.d), bay: Float = 4
        func slab(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, _ c: V4, _ mat: UInt8 = 0, _ gloss: UInt8 = 40) { B(&m, V3(min(x0, x1), y0, min(z0, z1)), V3(max(x0, x1), y1, max(z0, z1)), c, mat, gloss) }
        if h(Int(r.d), 1, 71) < 0.5 {
            for b in 0..<Int(r.length / 8) { let d0 = r.d + Float(b) * 8, base = course.surface(x: x, z: -d0 - 8).height - 0.3; slab(x + s * 0.2, x + s * 2.6, base - 5, base, -d0 - 7.7, -d0 - 0.2, concrete)
                for f in 0..<max(1, r.floors - Int(h(b, 2, seed) * 1.8)) {
                    let y = base + Float(f) * 2.7, jog = (h(b, 5 + f, seed) - 0.5) * 0.7 + 0.35, c = V4([V3(0.60, 0.10, 0.12), V3(0.06, 0.32, 0.46), V3(0.72, 0.34, 0.05), V3(0.10, 0.36, 0.26), V3(0.32, 0.18, 0.50)][Int(h(b, 9 + f, seed) * 4.99)] * 0.85, 0), x0 = x + s * jog, x1 = x + s * (jog + 2.5)
                    slab(x0, x1, y + 0.08, y + 2.62, -d0 - 7.75, -d0 - 0.25, c, 3); for z in [-d0 - 7.75, -d0 - 0.25] { for q in [x0, x1] { slab(q - 0.07, q + 0.07, y, y + 2.7, z - 0.07, z + 0.07, c * 0.6) } }; for yy in [y, y + 2.6] { slab(x0 - s * 0.06, x0 + s * 0.05, yy, yy + 0.12, -d0 - 7.8, -d0 - 0.2, c * 0.6) }
                } }
        } else {
            for b in 0..<Int(r.length / bay) { let d = r.d + (Float(b) + 0.5) * bay, base = course.surface(x: x, z: -d - bay / 2).height - 0.4, top = base + 2.2 + Float(r.floors) * 1.3
                slab(x, x + s * 0.5, base - 5, top, -d - bay / 2, -d + bay / 2, V4(0.50, 0.50, 0.55, 0), 1); slab(x - s * 0.08, x + s * 0.58, top, top + 0.16, -d - bay / 2, -d + bay / 2, steel, 0, 190); rod(&m, [V3(x - s * 0.1, top + 0.2, -d - bay / 2), V3(x - s * 0.1, top + 0.2, -d + bay / 2)], 0.05, V4(glow[Int(r.d) % 5], 0), gloss: 255)
            }
        }
        // A floodlight at the uphill end.
        let foot = V3(x + s * 3.4, course.surface(x: x + s * 3.4, z: -r.d).height - 0.5, -r.d), tall: Float = 15; rod(&m, [foot, foot + V3(0, tall, 0)], 0.16, dark); let head = foot + V3(-s * 0.3, tall, 0); B(&m, head - V3(0.15, 0.2, 1.7), head + V3(0.15, 1.6, 1.7), dark, 0, 60)
        for j in 0..<2 { for k in 0..<4 { let c = head + V3(-s * 0.17, 0.15 + Float(j) * 0.72, -1.25 + Float(k) * 0.83); B(&m, c - V3(0.03, 0.26, 0.32), c + V3(0.03, 0.26, 0.32), V4(1.0, 0.86, 0.66, 0), 0, 255) } }
    }

    /// Bulbs on a wire from one side to the other.
    private static func lights(_ course: Course, _ d: Float, _ m: inout MeshData) {
        let cx = course.center(d), w = course.halfWidth(d) + 5, skew = (h(Int(d), 1, 72) - 0.5) * 12
        // No post through a tube.
        for s in [Float(-1), 1] { if let t = course.tunnelPath(d - s * skew), abs(cx + s * w - t.x) < 7 { return } }
        func end(_ s: Float) -> V3 { let x = cx + s * w, z = -d + s * skew, foot = V3(x, course.surface(x: x, z: z).height, z), top = foot + V3(0, max(5, course.surface(x: cx, z: z).height + 12.5 - foot.y), 0); rod(&m, [foot - V3(0, 0.6, 0), top], 0.11, dark); return top }
        let a = end(-1), b = end(1), p = (0...18).map { i -> V3 in let t = Float(i) / 18; return simd_mix(a, b, V3(repeating: t)) - V3(0, 2.6 * 4 * t * (1 - t), 0) }
        rod(&m, p, 0.025, dark, sides: 3); for i in 1..<18 { let c = V4(i % 2 == 0 ? warm.xyz : glow[i / 2 % 5], 0); rod(&m, [p[i], p[i] - V3(0, 0.12, 0)], 0.05, dark, sides: 4); Desert.ball(&m, p[i] - V3(0, 0.27, 0), V3(0.15, 0.19, 0.15), c, rows: 4, around: 6, gloss: 255) }
    }

    static func build(_ course: Course) -> MeshData {
        var m = MeshData(); let spec = course.spec
        for d in course.decks { bridge(d, &m) }
        for p in course.pits where p.bridge == nil { Structures.warn(course, p, &m) }
        for (i, a) in spec.arches.enumerated() { hoop(course, a, &m, hue: i) }
        for r in spec.ruins { stand(course, r, &m) }
        for (i, t) in spec.tunnels.enumerated() { tube(course, t, &m, hue: i) }
        for f in course.forks { Structures.sign(course, f.branch, V3(f.x, course.surface(x: f.x, z: -f.d).height, -f.d), &m) }
        var d: Float = 62; while d < spec.length - 40 { if !spec.arches.contains(where: { abs($0 - d) < 18 }), !spec.tunnels.contains(where: { d > $0.start - 8 && d < $0.end + 8 && $0.onRun }), !course.forks.contains(where: { abs($0.d - d) < 25 }) { lights(course, d, &m) }; d += 53 }
        return m
    }

    // MARK: The city around it

    /// An office block: one or two setbacks, lit windows, and sometimes a neon edge or a mast.
    private static func block(_ m: inout MeshData, _ at: V3, _ w: Float, _ l: Float, _ tall: Float, seed: Int32, unit u: Float) {
        let tone = V4([V3(0.16, 0.17, 0.24), V3(0.22, 0.19, 0.25), V3(0.12, 0.15, 0.20), V3(0.25, 0.20, 0.20)][Int(h(1, 1, seed) * 3.99)], 0), steps = 1 + Int(h(2, 1, seed) * 2.6); var y: Float = 0, k: Float = 1
        for i in 0..<steps {
            let top = i == steps - 1 ? tall : tall * (0.55 + 0.22 * Float(i)); B(&m, at + V3(-w * k / 2, y, -l * k / 2), at + V3(w * k / 2, top, l * k / 2), tone, 2, 60); B(&m, at + V3(-w * k / 2 - u * 0.15, top, -l * k / 2 - u * 0.15), at + V3(w * k / 2 + u * 0.15, top + u * 0.25, l * k / 2 + u * 0.15), tone * 0.7, 0, 30)
            if h(i, 3, seed) < 0.45 { let c = V4(glow[Int(h(i, 4, seed) * 4.99)], 0), e = u * 0.12; for sx in [Float(-1), 1] { for sz in [Float(-1), 1] { let p = at + V3(sx * w * k / 2, 0, sz * l * k / 2); B(&m, p + V3(-e, y, -e), p + V3(e, top, e), c, 0, 255) } } }
            y = top; k *= 0.68
        }
        if h(5, 1, seed) < 0.4 { B(&m, at + V3(-u * 0.12, tall, -u * 0.12), at + V3(u * 0.12, tall + u * 5, u * 0.12), dark, 0, 30); B(&m, at + V3(-u * 0.25, tall + u * 5, -u * 0.25), at + V3(u * 0.25, tall + u * 5.5, u * 0.25), V4(1, 0.12, 0.08, 0), 0, 255) }
    }

    static func towers(_ course: Course) -> MeshData {
        var m = MeshData()
        for i in 0..<Int((course.length + 130) / 40) { for s in [Float(-1), 1] {
            let k = i * 2 + (s > 0 ? 1 : 0), d = Float(i) * 40 + 24 * h(k, 1, 75), x = s * (74 + 40 * h(k, 2, 75)), w = 12 + 9 * h(k, 3, 75), l = 12 + 9 * h(k, 4, 75)
            guard h(k, 5, 75) < 0.70, course.outside(x: x - s * w / 2, d: d) > 14 else { continue }
            block(&m, V3(x, min(course.surface(x: x - w / 2, z: -d).height, course.surface(x: x + w / 2, z: -d).height) - 12, -d), w, l, 40 + 50 * pow(h(k, 6, 75), 1.5), seed: Int32(k) + 400, unit: 3.4)
        } }
        return m
    }

    static func skyline() -> MeshData {
        var m = MeshData()
        for i in 0..<150 { let a = Float(i) * 2.39996, r = 1000 + 800 * h(i, 1, 76), w = 55 + 65 * h(i, 2, 76); block(&m, V3(sin(a) * r, -330, -cos(a) * r), w, w * (0.7 + 0.5 * h(i, 4, 76)), 300 + 330 * pow(h(i, 3, 76), 2), seed: Int32(i) + 600, unit: 15) }
        return m
    }
}
