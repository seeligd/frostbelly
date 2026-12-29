import Foundation
import simd
import SnowCore

/// Scenery for a city lost under jungle. Stands in for `Scenery` and most of `Structures` where the landscape is overgrown.
/// `color.a` says how readily moss settles, and `extra.x` picks a pattern drawn by the shader: 1 for masonry, 2 to 6 for tower facades.
enum Overgrown {
    private static let stone = V4(0.40, 0.37, 0.28, 0.75), pale = V4(0.40, 0.375, 0.295, 0.65), dark = V4(0.020, 0.030, 0.026, 0), brick = V4(0.36, 0.20, 0.13, 0.5), concrete = V4(0.33, 0.36, 0.34, 0.6)
    private static let bark = V4(0.20, 0.145, 0.090, 0.65), deep = V3(0.016, 0.050, 0.014), leafy = V3(0.070, 0.165, 0.042), lime = V3(0.165, 0.275, 0.070), rope = V4(0.40, 0.29, 0.15, 0.2)
    static func h(_ a: Int, _ b: Int, _ seed: Int32) -> Float { Noise.hash(Int32(truncatingIfNeeded: a), Int32(truncatingIfNeeded: b), seed) }

    // MARK: Parts

    static func quad(_ m: inout MeshData, _ p: [V3], _ n: V3, _ c: V4, material: UInt8 = 0, normals: [V3]? = nil, gloss: UInt8 = 10) {
        let i = UInt32(m.vertices.count)
        for k in 0..<4 { m.vertices.append(MeshVertex(p[k], normals?[k] ?? n, c, extra: SIMD4(material, 0, 0, gloss))) }
        let flip = simd_dot(simd_cross(p[1] - p[0], p[2] - p[0]), n) < 0
        m.indices += flip ? [i, i + 2, i + 1, i, i + 3, i + 2] : [i, i + 1, i + 2, i, i + 2, i + 3]
    }

    static func block(_ m: inout MeshData, _ lo: V3, _ hi: V3, _ c: V4, material: UInt8 = 0, gloss: UInt8 = 10) {
        let from = m.vertices.count; m.box(lo, hi, c)
        for i in from..<m.vertices.count { m.vertices[i].extra = SIMD4(material, 0, 0, gloss) }
    }

    /// A round limb through some points.
    static func tube(_ m: inout MeshData, _ p: [V3], _ r0: Float, _ r1: Float, sides: Int, _ c: V4, sway: Float = 0, gloss: UInt8 = 8, material: UInt8 = 0) {
        var last: [(V3, V3)] = []
        for i in p.indices {
            let along = simd_normalize(p[min(i + 1, p.count - 1)] - p[max(i - 1, 0)]), side = simd_normalize(simd_cross(along, abs(along.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0))), up = simd_cross(side, along)
            let t = Float(i) / Float(p.count - 1), r = lerp(r0, r1, t)
            let ring = (0..<sides).map { k -> (V3, V3) in let a = Float(k) / Float(sides) * 2 * .pi, n = side * cos(a) + up * sin(a); return (p[i] + n * r, n) }
            let s0 = UInt8(clamp(sway * Float(max(0, i - 1)) / Float(p.count - 1), 0, 1) * 255), s1 = UInt8(clamp(sway * t, 0, 1) * 255)
            if i > 0 { for k in 0..<sides {
                let j = (k + 1) % sides, a = last[k], b = last[j], d = ring[k], e = ring[j], x = SIMD4<UInt8>(material, s0, 0, gloss), y = SIMD4<UInt8>(material, s1, 0, gloss)
                let flip = simd_dot(simd_cross(b.0 - a.0, e.0 - a.0), a.1 + b.1) < 0
                if flip { m.triangle(a.0, e.0, b.0, c, c, c, normals: (a.1, e.1, b.1), extra: (x, y, x)); m.triangle(a.0, d.0, e.0, c, c, c, normals: (a.1, d.1, e.1), extra: (x, y, y)) }
                else { m.triangle(a.0, b.0, e.0, c, c, c, normals: (a.1, b.1, e.1), extra: (x, x, y)); m.triangle(a.0, e.0, d.0, c, c, c, normals: (a.1, e.1, d.1), extra: (x, y, y)) }
            } }
            last = ring
        }
    }

    /// A folded leaf facing `n`. `both` also draws its underside.
    static func leaf(_ m: inout MeshData, _ p: V3, _ dir: V3, _ n: V3, _ size: Float, _ c: V4, sway: Float = 0, wide: Float = 0.30, both: Bool = false) {
        let side = simd_normalize(simd_cross(dir, n) + V3(1e-4, 0, 0)) * size * wide, tip = p + dir * size, l = p + dir * size * 0.45 + side, r = p + dir * size * 0.45 - side, k = SIMD4<UInt8>(0, UInt8(clamp(sway, 0, 1) * 255), 0, 26)
        let c0 = V4(c.xyz * 0.62, c.w)
        func face(_ a: V3, _ b: V3, _ ca: V4, _ cb: V4, _ n: V3) {
            if simd_dot(simd_cross(a - p, b - p), n) > 0 { m.triangle(p, a, b, c0, ca, cb, normals: (n, n, n), extra: (k, k, k)) } else { m.triangle(p, b, a, c0, cb, ca, normals: (n, n, n), extra: (k, k, k)) }
        }
        face(l, tip, c, c, n); face(tip, r, c, c, n)
        if both { face(l, tip, c0, c0, -n); face(tip, r, c0, c0, -n) }
    }

    /// Leaves around a dark heart, lit as one soft shape.
    static func clump(_ m: inout MeshData, _ c: V3, _ r: V3, leaves: Int, size: Float, seed: Int32, sway: Float = 0, hue: Float = 0.5) {
        let rows = leaves > 40 ? 4 : 3, around = leaves > 40 ? 7 : 5, core = V4(deep, 0), k = SIMD4<UInt8>(0, UInt8(clamp(sway, 0, 1) * 255), 0, 0)
        func at(_ i: Int, _ j: Int) -> V3 { let a = Float(i % around) / Float(around) * 2 * .pi, b = Float(j) / Float(rows) * .pi; return V3(cos(a) * sin(b), cos(b), sin(a) * sin(b)) }
        for j in 0..<rows { for i in 0..<around {
            let q = [at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]
            for t in [[0, 1, 2], [0, 2, 3]] where !(j == 0 && t[1] == 1) && !(j == rows - 1 && t[1] == 2) {
                let a = q[t[0]], b = q[t[1]], d = q[t[2]], pa = c + a * r * 0.66, pb = c + b * r * 0.66, pd = c + d * r * 0.66
                if simd_dot(simd_cross(pb - pa, pd - pa), a + b + d) > 0 { m.triangle(pa, pb, pd, core, core, core, normals: (a, b, d), extra: (k, k, k)) } else { m.triangle(pa, pd, pb, core, core, core, normals: (a, d, b), extra: (k, k, k)) }
            }
        } }
        for i in 0..<leaves {
            let y = 1 - 2 * (Float(i) + 0.5) / Float(leaves), a = Float(i) * 2.39996 + h(i, 1, seed), s = sqrt(max(0, 1 - y * y)), d = V3(cos(a) * s, y, sin(a) * s), v = h(i, 2, seed)
            let twist = simd_normalize(V3(h(i, 3, seed) - 0.5, h(i, 4, seed) - 0.75, h(i, 5, seed) - 0.5)), n = simd_normalize(d + V3(0, 0.45, 0)), along = simd_normalize(twist - n * simd_dot(twist, n) * 0.75 + V3(0, 1e-3, 0))
            let bright = clamp(0.40 + 0.42 * d.y + 0.55 * (v - 0.5), 0, 1), tone = simd_mix(simd_mix(deep * 1.7, leafy, V3(repeating: min(1, bright * 1.5))), lime, V3(repeating: max(0, bright - 0.55) * 1.9 * hue))
            leaf(&m, c + d * r * (0.80 + 0.24 * v) - along * size * 0.4, along, n, size * (0.75 + 0.5 * h(i, 6, seed)), V4(tone, 0), sway: sway)
        }
    }

    /// A hanging strand with a few leaves.
    private static func vine(_ m: inout MeshData, _ top: V3, _ length: Float, leaves: Int, size: Float, seed: Int32, thick: Float, sway: Float = 0.8) {
        let n = 4, p = (0...n).map { i -> V3 in let t = Float(i) / Float(n); return top + V3(sin(t * 4 + Float(seed)) * 0.05 * length, -t * length, cos(t * 3.4 + Float(seed) * 2) * 0.05 * length) }
        tube(&m, p, thick, thick * 0.6, sides: 3, V4(0.10, 0.12, 0.045, 0), sway: sway)
        for i in 0..<leaves {
            let t = (Float(i) + 0.7) / Float(leaves) * Float(n), k = min(n - 1, Int(t)), at = simd_mix(p[k], p[k + 1], V3(repeating: t - Float(k))), a = Float(i) * 2.4 + Float(seed), out = V3(cos(a), 0.25, sin(a))
            leaf(&m, at, simd_normalize(V3(cos(a) * 0.7, -0.8, sin(a) * 0.7)), simd_normalize(out), size * (0.8 + 0.5 * h(i, 7, seed)), V4(simd_mix(leafy, lime, V3(repeating: h(i, 8, seed) * 0.7)), 0), sway: sway * t / Float(n), wide: 0.38, both: true)
        }
    }

    static func placed(_ m: MeshData, at p: V3, yaw: Float, size: Float = 1) -> MeshData {
        var out = m; let c = cos(yaw), s = sin(yaw)
        for i in out.vertices.indices {
            let v = out.vertices[i], q = V3(c * v.px + s * v.pz, v.py, -s * v.px + c * v.pz) * size + p
            out.vertices[i].px = q.x; out.vertices[i].py = q.y; out.vertices[i].pz = q.z; out.vertices[i].nx = c * v.nx + s * v.nz; out.vertices[i].nz = -s * v.nx + c * v.nz
        }
        return out
    }

    // MARK: Things that stand beside the run, in place of the ones on the snowy courses

    static func levels(_ look: Obstacle.Look) -> Scenery.Levels {
        func three(_ f: (Int) -> MeshData) -> Scenery.Levels { Scenery.Levels(near: f(0), mid: f(1), far: f(2)) }
        switch look {
        case .fir: return three { giant($0, seed: 5, spread: 1, roots: 0) }
        case .spruce: return three(palm)
        case .birch: return three { giant($0, seed: 9, spread: 1.25, roots: $0 == 0 ? 9 : $0 == 1 ? 5 : 0) }
        case .snag: return three(gnarled)
        case .boulder: return Scenery.levels(.boulder)
        case .block, .slab: return three { l in masonry(look, cell: [0.06, 0.13, 0.26][l]) }
        case .pillar: return three { column(sides: [18, 10, 6][$0], tall: 3.0, from: -0.7, radius: 0.55, fallen: $0 < 2) }
        case .cabin: return three(bus)
        case .snowman: return three { beast(tiger: false, cell: [0.036, 0.07, 0.10][$0]) }
        case .spire, .hidden: return Scenery.levels(look)
        }
    }

    /// A broadleaf giant with buttress roots; with `roots`, a banyan that drops more trunks from its limbs.
    private static func giant(_ l: Int, seed: Int32, spread: Float, roots: Int) -> MeshData {
        var m = MeshData(); let sides = [7, 4, 3][l], clumps = [9, 7, 4][l], leaves = [54, 18, 8][l], size: Float = [0.092, 0.150, 0.23][l]
        let trunk = [V3(0, -0.08, 0), V3(0.012, 0.10, 0.006), V3(-0.014, 0.28, 0.016), V3(0.018, 0.46, -0.006), V3(0, 0.62, 0)]
        tube(&m, trunk, 0.050 * spread, 0.024, sides: sides, bark)
        if l < 2 { for i in 0..<6 {
            let a = Float(i) * 1.047 + h(i, 1, seed), d = V3(cos(a), 0, sin(a)), out = 0.13 + 0.07 * h(i, 2, seed)
            tube(&m, [V3(0, 0.19, 0), d * out * 0.38 + V3(0, 0.065, 0), d * out + V3(0, -0.035, 0)], 0.030, 0.012, sides: max(3, sides - 2), bark)
        } }
        for i in 0..<clumps {
            let a = Float(i) * 2.4 + h(i, 3, seed), top = i == 0, reach = top ? 0 : (0.20 + 0.13 * h(i, 4, seed)) * spread, c = V3(cos(a) * reach, top ? 0.90 : 0.60 + 0.24 * h(i, 5, seed), sin(a) * reach), r = 0.150 + 0.055 * h(i, 6, seed)
            if l < 2, !top { let from = simd_mix(trunk[2], trunk[4], V3(repeating: h(i, 7, seed) * 0.8)); tube(&m, [from, simd_mix(from, c, V3(repeating: 0.5)) - V3(0, 0.035, 0), c], 0.020, 0.008, sides: 3 + (l == 0 ? 1 : 0), bark) }
            clump(&m, c, V3(r, r * 0.66, r) * (l == 2 ? 1.3 : 1), leaves: leaves, size: size, seed: seed + Int32(i), sway: 0.55)
            if l == 0 { for k in 0..<2 { let b = a + Float(k) * 2.1; vine(&m, c + V3(cos(b) * r * 0.6, -r * 0.45, sin(b) * r * 0.6), 0.14 + 0.24 * h(i, 8 + k, seed), leaves: 5, size: 0.040, seed: seed + Int32(i * 3 + k), thick: 0.0032, sway: 0.7) } }
        }
        for i in 0..<roots {
            let a = Float(i) * 2.4 + 0.5, r = (0.10 + 0.16 * h(i, 11, seed)) * spread, top = V3(cos(a) * r, 0.60, sin(a) * r)
            tube(&m, [top, top + V3(0.012, -0.32, 0.01), V3(top.x * 1.06, -0.05, top.z * 1.06)], 0.007, 0.012, sides: 3, bark)
        }
        return m
    }

    /// Tall, with a crown of arching fronds.
    static func palm(_ l: Int) -> MeshData {
        var m = MeshData(); let top = V3(0.05, 0.80, 0.02), fronds = [12, 9, 6][l], parts = [9, 4, 2][l]
        tube(&m, [V3(0, -0.06, 0), V3(-0.02, 0.26, 0.01), V3(0.005, 0.55, 0.02), top], 0.024, 0.014, sides: [7, 4, 3][l], V4(0.27, 0.21, 0.13, 0.4))
        for i in 0..<fronds {
            let a = Float(i) * 2.4, long = 0.25 + 0.09 * h(i, 1, 81), lift = 0.10 + 0.12 * h(i, 2, 81), d = V3(cos(a), 0, sin(a)), c = V4(simd_mix(leafy * 0.8, lime, V3(repeating: 0.55 * h(i, 3, 81))), 0)
            func spine(_ t: Float) -> V3 { top + d * long * t + V3(0, lift * t * 2.0 - (lift * 2 + 0.17) * t * t, 0) }
            for k in 0..<parts {
                let t = (Float(k) + 0.5) / Float(parts), p = spine(t), q = spine(min(1, t + 0.1)), along = simd_normalize(q - spine(t - 0.1)), side = simd_normalize(simd_cross(along, V3(0, 1, 0))), n = simd_normalize(simd_cross(side, along)), size = 0.135 * sin(.pi * (0.18 + 0.78 * t)) + 0.02
                for s in [Float(-1), 1] { leaf(&m, p, simd_normalize(side * s + along * 0.75 - V3(0, 0.30, 0)), n.y > 0 ? n : -n, size, c, sway: 0.8, wide: [0.13, 0.27, 0.5][l], both: true) }
            }
        }
        return m
    }

    /// A dead, twisted trunk that the vines have taken over.
    private static func gnarled(_ l: Int) -> MeshData {
        var m = MeshData(); let sides = [7, 4, 3][l], c = V4(0.215, 0.165, 0.115, 0.9)
        let trunk = (0...6).map { i -> V3 in let t = Float(i) / 6; return V3(0.055 * sin(t * 5.2), -0.06 + t * 0.84, 0.05 * sin(t * 6.4 + 1) - 0.042) }
        tube(&m, trunk, 0.060, 0.018, sides: sides, c)
        for i in 0..<[8, 6, 4][l] {
            let a = Float(i) * 2.4, k = 2 + i % 4, from = trunk[k], reach = 0.32 - 0.03 * Float(k), d = V3(cos(a), 0, sin(a)), e = V3(cos(a + 0.9), 0, sin(a + 0.9))
            let p = [from, from + d * reach * 0.45 + V3(0, -0.02, 0), from + d * reach * 0.85 + V3(0, 0.05, 0), from + d * reach + e * reach * 0.35 + V3(0, 0.17, 0)]
            tube(&m, p, 0.023, 0.004, sides: max(3, sides - 2), c)
            if l < 2 { for q in 0..<(l == 0 ? 4 : 1) { let t = 0.3 + 0.2 * Float(q); vine(&m, simd_mix(p[1], p[2], V3(repeating: t)) - V3(0, 0.01, 0), 0.10 + 0.26 * h(i, q, 91), leaves: 6, size: 0.040, seed: Int32(i * 5 + q), thick: 0.0032) } }
            clump(&m, p[3], V3(0.06, 0.04, 0.06), leaves: [22, 10, 4][l], size: [0.05, 0.075, 0.13][l], seed: Int32(i) + 90, sway: 0.5)
        }
        return m
    }

    /// Cut stone from a fallen wall, or a cracked floor slab with its steel showing.
    private static func masonry(_ look: Obstacle.Look, cell: Float) -> MeshData {
        let slab = look == .slab, half = slab ? V3(0.98, 0.15, 0.80) : V3(0.66, 0.50, 0.58), turn = simd_quatf(angle: slab ? 0.42 : 0.20, axis: simd_normalize(V3(0.4, 0.2, 1)))
        var m = SDF.mesh(min: V3(-1.15, -0.8, -1.05), max: V3(1.15, 0.9, 1.05), cell: cell) { p in
            func box(_ q: V3, _ b: V3) -> Float { let d = abs(q) - b; return simd_length(simd_max(d, .zero)) + min(max(d.x, max(d.y, d.z)), 0) - 0.03 }
            let q = turn.act(p - V3(0, slab ? 0.12 : 0.02, 0)), chip = simd_length(q - half * V3(1, 1, 0.6)) - 0.34, chip2 = simd_length(q - half * V3(-1, 0.7, -1)) - 0.27
            var d = max(max(box(q, half), -chip), -chip2)
            if !slab { d = min(d, box(simd_quatf(angle: 0.7, axis: V3(0, 1, 0)).act(p - V3(0.55, -0.35, 0.50)), V3(0.30, 0.24, 0.24))) }
            return d + Noise.fbm(p.x * 4 + p.y, p.z * 4 - p.y, octaves: 2, seed: 17) * 0.035
        } shade: { p, _ in (V4(V3(repeating: 0.42 + 0.20 * Noise.value(p.x * 5, p.z * 5 + p.y * 7, 4)), 0.9), SIMD4(0, 0, 0, 12)) }
        if slab, cell < 0.2 { for i in 0..<5 { let q = turn.inverse.act(V3(-0.9, 0, -0.6 + Float(i) * 0.3)) + V3(0, 0.12, 0), o = turn.inverse.act(V3(-0.42, 0.14 * h(i, 1, 3), 0.1 * h(i, 2, 3))); tube(&m, [q, q + o * 0.6, q + o + V3(0, -0.08, 0)], 0.018, 0.018, sides: 3, V4(0.36, 0.13, 0.06, 0)) } }
        return m
    }

    /// A fluted column, snapped off at the top.
    static func column(sides: Int, tall: Float, from: Float, radius: Float, fallen: Bool) -> MeshData {
        var m = MeshData(); let steps = 6, grey = V4(0.50, 0.48, 0.42, 0.9)
        func ring(_ i: Int, _ k: Int) -> V3 {
            let a = Float(k % sides) / Float(sides) * 2 * .pi, t = Float(i) / Float(steps), r = radius * (1 - 0.14 * t) * (k % 2 == 0 || sides < 8 ? 1 : 0.86), broken = i == steps ? tall * (0.05 + 0.16 * h(k % sides, 2, 6) + 0.10 * sin(a)) : 0
            return V3(cos(a) * r, from + (tall - from) * t - broken, sin(a) * r)
        }
        for i in 0..<steps { for k in 0..<sides {
            let p = [ring(i, k), ring(i, k + 1), ring(i + 1, k + 1), ring(i + 1, k)], out = V3(p[0].x + p[1].x, 0, p[0].z + p[1].z); quad(&m, p, simd_normalize(out), V4(grey.xyz * (0.8 + 0.35 * h(i, 3, 6)), grey.w))
        } }
        let cap = V3(0, tall * 0.84, 0); for k in 0..<sides { m.triangle(cap, ring(steps, k + 1), ring(steps, k), pale, pale, pale, normals: (V3(0, 1, 0), V3(0, 1, 0), V3(0, 1, 0))) }
        block(&m, V3(-radius * 1.45, from - 0.1, -radius * 1.45), V3(radius * 1.45, from + tall * 0.10, radius * 1.45), stone)
        if fallen { for i in 0..<3 { let a = Float(i) * 2.1, y = tall * (0.75 - 0.15 * Float(i)); vine(&m, V3(cos(a) * radius, y, sin(a) * radius), y * 0.6, leaves: 7, size: tall * 0.045, seed: Int32(i) + 40, thick: tall * 0.005, sway: 0) } }
        return m
    }

    /// A bus that never reached its stop, with a garden on its roof.
    private static func bus(_ l: Int) -> MeshData {
        var m = MeshData(); let body = V4(0.46, 0.27, 0.08, 0.95), rust = V4(0.24, 0.11, 0.05, 0.8), w: Float = 1.35, z: Float = 3.4
        block(&m, V3(-w + 0.15, -2.6, -z + 0.3), V3(w - 0.15, 0.36, z - 0.3), V4(0.10, 0.085, 0.05, 1))      // the bank it has sunk into
        block(&m, V3(-w, 0.35, -z), V3(w, 1.35, z), body); block(&m, V3(-w + 0.06, 1.35, -z + 0.06), V3(w - 0.06, 2.30, z - 0.06), dark); block(&m, V3(-w, 2.30, -z), V3(w, 2.72, z), body); block(&m, V3(-w - 0.02, 0.95, -z - 0.02), V3(w + 0.02, 1.10, z + 0.02), rust)
        for i in 0..<7 { let p = -z + 0.10 + Float(i) * (2 * z - 0.2) / 6; for s in [Float(-1), 1] { block(&m, V3(s * w - 0.05, 1.3, p - 0.10), V3(s * w + 0.05, 2.35, p + 0.10), i % 3 == 0 ? rust : body) } }
        for s in [Float(-1), 1] { block(&m, V3(-0.07, 1.3, s * z - 0.05), V3(0.07, 2.35, s * z + 0.05), body); for p in [Float(-2.1), 2.0] { tube(&m, [V3(s * w - 0.18 * s, 0.32, p), V3(s * w + 0.06 * s, 0.32, p)], 0.52, 0.52, sides: 10, V4(0.05, 0.05, 0.045, 0.4)); tube(&m, [V3(s * w + 0.05 * s, 0.32, p), V3(s * w + 0.065 * s, 0.32, p)], 0.52, 0.01, sides: 10, rust) } }
        for i in 0..<[9, 7, 4][l] { let x = (h(i, 1, 33) - 0.5) * 2.1, q = (Float(i) + 0.5) / Float([9, 7, 4][l]) * 2 * z - z, r = 0.45 + 0.35 * h(i, 2, 33); clump(&m, V3(x, 2.78, q), V3(r, r * 0.55, r), leaves: [36, 14, 6][l], size: [0.24, 0.36, 0.55][l], seed: Int32(i) + 30) }
        if l == 0 { for i in 0..<12 { let s: Float = i % 2 == 0 ? -1 : 1; vine(&m, V3(s * (w + 0.05), 2.65, -z + 0.4 + Float(i) * 0.55), 0.8 + 1.3 * h(i, 3, 33), leaves: 7, size: 0.20, seed: Int32(i) + 60, thick: 0.018, sway: 0) } }
        return m
    }

    /// A deer that watches from the rubble, or a tiger.
    static func beast(tiger: Bool, cell: Float) -> MeshData {
        let long: Float = tiger ? 0.62 : 0.42, back: Float = tiger ? 0.78 : 1.02, girth: Float = tiger ? 0.27 : 0.23, head = tiger ? V3(0, 1.10, -1.00) : V3(0, 1.66, -0.80), leg: Float = tiger ? 0.088 : 0.046, stance: Float = tiger ? 0.17 : 0.12
        func body(_ p: V3) -> Float {
            let q = V3(abs(p.x), p.y, p.z)
            var d = SDF.capsule(p, V3(0, back, -long), V3(0, back + 0.02, long), girth, girth * 0.95)
            d = SDF.blend(d, SDF.capsule(p, V3(0, back + 0.05, -long - 0.03), head + V3(0, -0.06, 0.10), girth * 0.72, tiger ? 0.17 : 0.085), 0.14)
            d = SDF.blend(d, tiger ? SDF.ellipsoid(p - head, V3(0.205, 0.185, 0.20)) : SDF.capsule(p, head, head + V3(0, -0.07, -0.20), 0.108, 0.062), 0.05)
            if tiger { d = SDF.blend(d, SDF.ellipsoid(p - head - V3(0, -0.055, -0.17), V3(0.105, 0.085, 0.10)), 0.04) }
            d = SDF.blend(d, tiger ? simd_length(q - head - V3(0.14, 0.17, 0.03)) - 0.062 : SDF.capsule(q, head + V3(0.07, 0.07, 0.04), head + V3(0.21, 0.13, 0.07), 0.034, 0.016), 0.03)
            for z in [-long + 0.02, long - 0.02] {
                d = SDF.blend(d, SDF.capsule(q, V3(stance, back - 0.10, z), V3(stance, 0.42, z + (z > 0 ? 0.07 : 0)), leg * 1.75, leg * 1.05), 0.08)
                d = SDF.blend(d, SDF.capsule(q, V3(stance, 0.42, z + (z > 0 ? 0.07 : 0)), V3(stance, 0.02, z), leg, leg * 0.95), 0.03)
            }
            d = SDF.blend(d, tiger ? min(SDF.capsule(p, V3(0, back + 0.08, long + 0.15), V3(0, 0.50, long + 0.55), 0.052, 0.045), SDF.capsule(p, V3(0, 0.50, long + 0.55), V3(0.06, 0.62, long + 0.88), 0.045, 0.040)) : SDF.capsule(p, V3(0, back + 0.10, long + 0.16), V3(0, back - 0.02, long + 0.30), 0.055, 0.03), 0.05)
            return d
        }
        func antlers(_ p: V3) -> Float {
            if tiger { return .infinity }; let q = V3(abs(p.x), p.y, p.z), a = head + V3(0.05, 0.09, 0.02), b = head + V3(0.20, 0.34, 0.12), c = head + V3(0.17, 0.60, 0.02)
            return min(min(SDF.capsule(q, a, b, 0.022, 0.019), SDF.capsule(q, b, c, 0.019, 0.013)), min(SDF.capsule(q, b, head + V3(0.31, 0.50, 0.17), 0.017, 0.012), SDF.capsule(q, simd_mix(a, b, V3(repeating: 0.5)), head + V3(0.12, 0.33, -0.10), 0.017, 0.012)))
        }
        let coat = tiger ? V3(0.83, 0.37, 0.06) : V3(0.52, 0.27, 0.10), cream = V3(0.86, 0.80, 0.68), ink = V3(0.02, 0.016, 0.014)
        let lo = tiger ? V3(-0.42, -0.1, -1.32) : V3(-0.40, -0.1, -1.15), hi = tiger ? V3(0.42, 1.42, 1.60) : V3(0.40, 2.35, 0.80)
        return SDF.mesh(min: lo, max: hi, cell: cell) { min(body($0), antlers($0)) } shade: { p, n in
            if antlers(p) < body(p) { return (V4(0.62, 0.50, 0.34, 0), SIMD4(0, 0, 0, 20)) }
            let q = V3(abs(p.x), p.y, p.z), eye = head + (tiger ? V3(0.082, 0.045, -0.175) : V3(0.092, 0.025, -0.055)), nose = head + (tiger ? V3(0, -0.015, -0.27) : V3(0, -0.055, -0.26))
            if simd_length(q - eye) < (tiger ? 0.040 : 0.040) { return (V4(ink, 0), SIMD4(0, 0, 0, 220)) }
            if simd_length(p - nose) < 0.038 { return (V4(ink, 0), SIMD4(0, 0, 0, 90)) }
            var c = simd_mix(coat, cream, V3(repeating: smoothstep(0.10, -0.75, n.y) * smoothstep(0.35, 0.60, p.y)))
            if tiger {
                if simd_length(q - head - V3(0.06, -0.08, -0.18)) < 0.10 { c = cream }
                let stripe = sin((p.z + 0.10 * sin(p.y * 9) + 0.05 * sin(p.x * 14)) * 27), upper = smoothstep(0.30, 0.55, p.y); c = simd_mix(c, ink, V3(repeating: smoothstep(0.42, 0.62, stripe) * max(upper, 0.6) * (simd_length(p - nose) < 0.15 || p.z < -long - 0.12 && p.y < head.y - 0.12 ? 0 : 1)))
            } else {
                if p.y < 0.13 { c = ink * 2 }; let s = V3(p.z * 9, p.y * 9, 0), cell = V3(s.x.rounded(.down), s.y.rounded(.down), 0)
                if p.y > back - 0.02, abs(p.z) < long + 0.1, simd_length(s - cell - V3(0.5, 0.5, 0)) < 0.24, h(Int(cell.x), Int(cell.y), 3) > 0.35 { c = cream }
            }
            return (V4(c, 0), SIMD4(0, 0, 0, 14))
        }
    }

    /// Arching ferns that crowd the edge of the run.
    static func fern() -> MeshData {
        var m = MeshData()
        for i in 0..<7 {
            let a = Float(i) * 2.4, long = 0.80 + 0.45 * h(i, 1, 71), lift = 0.80 + 0.45 * h(i, 2, 71), d = V3(cos(a), 0, sin(a)), c = simd_mix(leafy * 0.85, lime * 1.05, V3(repeating: h(i, 3, 71)))
            func spine(_ t: Float) -> V3 { V3(0, 0.02, 0) + d * long * t + V3(0, lift * (2.0 * t - 1.75 * t * t), 0) }
            for k in 0..<4 {
                let t = (Float(k) + 0.6) / 4.2, p = spine(t), along = simd_normalize(spine(t + 0.1) - p), side = simd_normalize(simd_cross(along, V3(0, 1, 0))), up = simd_cross(side, along), n = simd_normalize((up.y > 0 ? up : -up) + V3(0, 0.5, 0))
                for s in [Float(-1), 1] { leaf(&m, p, simd_normalize(side * s + along * 0.6 - V3(0, 0.12, 0)), n, 0.50 * sin(.pi * (0.22 + 0.72 * t)), V4(c * (0.55 + 0.55 * t), 0), sway: 0.5 * t, wide: 0.24, both: true) }
            }
        }
        return m
    }

    // MARK: Ruins

    /// One bay of a wall: an arched opening with real depth. `a` runs along the wall and `n` faces out. `half` 0 leaves it blank.
    private static func panel(_ m: inout MeshData, _ o: V3, _ a: V3, _ n: V3, width: Float, height: Float, half: Float, sill: Float = 0, spring: Float, rise: Float, thick: Float, _ c: V4, trim: Bool = true, steps: Int = 8) {
        let up = V3(0, 1, 0); func p(_ x: Float, _ y: Float, _ z: Float = 0) -> V3 { o + a * x + up * y - n * z }
        func face(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float) { for (z, d) in [(Float(0), n), (thick, -n)] { quad(&m, [p(x0, y0, z), p(x1, y0, z), p(x1, y1, z), p(x0, y1, z)], d, c, material: 1) } }
        guard half > 0 else { face(-width / 2, width / 2, 0, height); quad(&m, [p(-width / 2, height), p(width / 2, height), p(width / 2, height, thick), p(-width / 2, height, thick)], up, c); return }
        face(-width / 2, -half, 0, height); face(half, width / 2, 0, height); if sill > 0 { face(-half, half, 0, sill); quad(&m, [p(-half, sill, -0.12), p(half, sill, -0.12), p(half, sill, thick), p(-half, sill, thick)], up, pale) }
        for s in [Float(-1), 1] { quad(&m, [p(s * half, sill), p(s * half, sill, thick), p(s * half, spring, thick), p(s * half, spring)], a * -s, c, material: 1) }
        func arc(_ k: Int, _ grow: Float = 0) -> SIMD2<Float> { let t = .pi * (1 - Float(k) / Float(steps)); return SIMD2(cos(t) * (half + grow), spring + sin(t) * (rise + grow)) }
        for k in 0..<steps {
            let u = arc(k), v = arc(k + 1), mid = -a * ((u.x + v.x) / 2 / half) - up * 0.8
            for (z, d) in [(Float(0), n), (thick, -n)] { quad(&m, [p(u.x, u.y, z), p(v.x, v.y, z), p(v.x, height, z), p(u.x, height, z)], d, c, material: 1) }
            quad(&m, [p(u.x, u.y), p(v.x, v.y), p(v.x, v.y, thick), p(u.x, u.y, thick)], simd_normalize(mid), V4(c.xyz * 0.8, c.w))
            if trim { let g = min(0.42, half * 0.22), w = arc(k, g), q = arc(k + 1, g), tone = V4(pale.xyz * (0.8 + 0.35 * h(k, 3, 8)), 0.3); quad(&m, [p(u.x, u.y, -0.07), p(v.x, v.y, -0.07), p(q.x, q.y, -0.07), p(w.x, w.y, -0.07)], n, tone); quad(&m, [p(w.x, w.y, -0.07), p(q.x, q.y, -0.07), p(q.x, q.y), p(w.x, w.y)], simd_normalize(a * w.x + up * (w.y - spring + 0.1)), tone) }
        }
        quad(&m, [p(-width / 2, height), p(width / 2, height), p(width / 2, height, thick), p(-width / 2, height, thick)], up, c)
    }

    /// The front of a ruin steps down the hill bay by bay, and ends in a broken skyline.
    private static func ruin(_ course: Course, _ r: Ruin, _ m: inout MeshData) {
        let x = course.front(r), bay: Float = 4, tall: Float = 4.1, n = V3(-r.side, 0, 0), bays = Int(r.length / bay), seed = Int32(r.d), hue = h(Int(r.d), 1, 12), wall = hue < 0.24 ? brick : hue < 0.40 ? V4(0.47, 0.32, 0.15, 0.7) : hue < 0.54 ? V4(0.27, 0.32, 0.25, 0.75) : hue < 0.66 ? V4(0.44, 0.24, 0.18, 0.7) : V4(stone.xyz * (0.85 + 0.3 * h(Int(r.d), 2, 12)), stone.w), square = h(Int(r.d), 4, 12) < 0.45
        for b in 0..<bays {
            func count(_ b: Int) -> Int { b < 0 || b >= bays ? 0 : max(1, r.floors - Int(h(b, 3, seed) * 2.6)) }
            let d = r.d + (Float(b) + 0.5) * bay, base = course.surface(x: x, z: -d - bay / 2).height - 0.4, floors = count(b), o = V3(x, base, -d)
            block(&m, V3(min(x, x + r.side * 0.7), base - 5, -d - bay / 2), V3(max(x, x + r.side * 0.7), base, -d + bay / 2), wall, material: 1)
            for f in 0..<floors {
                let at = o + V3(0, Float(f) * tall, 0); panel(&m, at, V3(0, 0, -1), n, width: bay, height: tall, half: f == 0 ? (square ? 1.6 : 1.35) : square ? 0.75 : 0.95, sill: f == 0 ? 0 : square ? 0.6 : 0.9, spring: f == 0 ? (square ? 3.1 : 2.2) : square ? 3.0 : 2.35, rise: square ? 0.12 : f == 0 ? 1.25 : 0.95, thick: 0.7, wall, trim: !square, steps: square ? 2 : 6)
                if square { let half: Float = f == 0 ? 1.8 : 0.95, y = at.y + (f == 0 ? 3.22 : 3.12); block(&m, V3(x - 0.10, y, -d - half), V3(x + 0.10, y + 0.32, -d + half), pale) }       // a stone lintel
                if square, f > 0, h(b, 40 + f, seed) < 0.6 {        // an iron balcony, some of its rails gone
                    let iron = V4(0.10, 0.09, 0.07, 0.2), out = x - r.side * 1.0; block(&m, V3(min(x, out), at.y + 0.42, -d - 1.35), V3(max(x, out), at.y + 0.56, -d + 1.35), pale); block(&m, V3(out - 0.04, at.y + 1.4, -d - 1.35), V3(out + 0.04, at.y + 1.48, -d + 1.35), iron)
                    for k in 0..<8 where h(b * 8 + k, 50 + f, seed) < 0.8 { let z = -d - 1.31 + Float(k) * 0.374; block(&m, V3(out - 0.025, at.y + 0.56, z - 0.025), V3(out + 0.025, at.y + 1.4, z + 0.025), iron) }
                }
                block(&m, V3(x - 0.22, at.y + tall - 0.16, -d - bay / 2), V3(x + 0.22, at.y + tall + 0.10, -d + bay / 2), pale)       // a ledge at every storey
                if f < floors - 1, f < count(b - 1), f < count(b + 1) { let back = x + r.side * 3.2; quad(&m, [V3(back, at.y - 0.3, -d - bay / 2), V3(back, at.y - 0.3, -d + bay / 2), V3(back, at.y + tall, -d + bay / 2), V3(back, at.y + tall, -d - bay / 2)], n, dark) }
                if h(b, 5 + f, seed) < 0.62 { for k in 0..<3 { vine(&m, V3(x - r.side * 0.26, at.y + tall - 0.05, -d + (h(b * 7 + k, f, seed) - 0.5) * bay), 1.2 + 3.2 * h(b * 5 + k, f + 9, seed), leaves: 9, size: 0.34, seed: Int32(b * 9 + f * 3 + k), thick: 0.025, sway: 0.7) } }
            }
            let top = base + Float(floors) * tall
            for k in 0..<3 { let q = h(b * 3 + k, 21, seed), z = -d - bay / 2 + Float(k) * bay / 3; block(&m, V3(min(x, x + r.side * 0.7), top, z), V3(max(x, x + r.side * 0.7), top + 0.2 + 1.7 * q * q, z + bay / 3), wall, material: 1) }
            if h(b, 6, seed) < 0.8 { let s = 0.7 + 0.9 * h(b, 7, seed); clump(&m, V3(x + r.side * 0.4, top + 0.5, -d + (h(b, 8, seed) - 0.5) * 2), V3(s, s * 0.6, s * 1.2), leaves: 90, size: 0.40, seed: seed + Int32(b), sway: 0.3) }
            // Side walls where the building begins, and wherever it stands taller than its neighbour uphill.
            if b == 0 || b == bays - 1 {
                let z = b == 0 ? -d + bay / 2 : -d - bay / 2, face = V3(0, 0, b == 0 ? 1 : -1)
                for f in 0..<floors { panel(&m, V3(x + r.side * Ruin.depth / 2, base + Float(f) * tall, z), V3(1, 0, 0), face, width: Ruin.depth, height: tall, half: f == 0 ? 0 : 1.1, sill: 0.9, spring: 2.2, rise: 1.1, thick: 0.6, wall, steps: 6) }
            }
        }
    }

    /// A wall of arches striding across the valley, with the run through the biggest one.
    private static func aqueduct(_ course: Course, _ d: Float, _ m: inout MeshData) {
        let half = course.halfWidth(d) * 0.88 - 0.3, cx = course.center(d), ground = min(course.surface(x: cx - half, z: -d).height, course.surface(x: cx + half, z: -d).height) - 0.8, n = V3(0, 0, 1), a = V3(1, 0, 0), leg: Float = 2.4, tall: Float = 11.5
        panel(&m, V3(cx, ground, -d + 0.8), a, n, width: 2 * (half + leg), height: tall, half: half, spring: 3.4, rise: 6.6, thick: 1.8, stone, steps: 18)
        for s in [Float(-1), 1] { for k in 0..<3 {
            let w: Float = 8, x = cx + s * (half + leg + w * (Float(k) + 0.5)); panel(&m, V3(x, ground, -d + 0.8), a, n, width: w, height: tall - Float(k) * 0.9 * h(Int(d), k, 4), half: 2.7, spring: 6.4, rise: 2.7, thick: 1.8, stone, steps: 10)
            block(&m, V3(x - w / 2, ground - 8, -d - 1), V3(x + w / 2, ground, -d + 0.8), stone, material: 1)
        } }
        let wide = half + leg + 20
        for k in 0..<Int(wide / 1.5) {      // what is left of the parapet
            let x = cx - wide + Float(k) * 3, q = h(k, 5, Int32(d)); if q < 0.75 { block(&m, V3(x, ground + tall - 0.3, -d - 0.9), V3(x + 2.6, ground + tall + 0.3 + 1.2 * q, -d + 0.7), stone, material: 1) }
            if k % 2 == 0 { let s = 0.8 + q; clump(&m, V3(x, ground + tall + 0.4, -d + 0.4), V3(s * 1.3, s * 0.6, s), leaves: 90, size: 0.42, seed: Int32(k), sway: 0.3) }
            for j in 0..<2 { let l = 1.0 + 3.6 * h(k, 6 + j, Int32(d)), px = x + 1.5 * Float(j), clear = abs(px - cx) < half * 0.75; vine(&m, V3(px, ground + tall - 0.4, -d + 0.95), clear ? min(l, 2.6) : l, leaves: 10, size: 0.36, seed: Int32(k * 2 + j), thick: 0.03) }
        }
    }

    /// A giant root grown into an arch.
    private static func root(_ course: Course, _ d: Float, _ m: inout MeshData) {
        let w = course.halfWidth(d) * 0.88, cx = course.center(d), l = course.surface(x: cx - w, z: -d).height, r = course.surface(x: cx + w, z: -d).height
        func path(_ phase: Float, _ off: Float) -> [V3] { (0...16).map { i in
            let t = Float(i) / 16, a = t * .pi, wild = sin(a * 5 + phase) * 0.55 * sin(a); return V3(cx - cos(a) * (w + off), lerp(l, r, t) - 1.2 + sin(a) * (10.4 + off * 0.5) + wild, -d + 1.0 * sin(a * 2.6 + phase) + off * 0.4)
        } }
        let main = path(d, 0); tube(&m, main, 1.15, 0.75, sides: 9, bark); tube(&m, path(d + 2, 0.9), 0.45, 0.35, sides: 6, bark); tube(&m, path(d + 4, -0.5), 0.34, 0.42, sides: 6, bark)
        for i in 2..<15 {
            let p = main[i], v = h(i, 1, Int32(d)); if i % 2 == 0 { clump(&m, p + V3(0, 0.9, 0), V3(1.5 + v, 0.8, 1.2), leaves: 100, size: 0.44, seed: Int32(i), sway: 0.3) }
            for k in 0..<2 { vine(&m, p + V3((h(i, 2 + k, 5) - 0.5) * 1.4, -0.7, (h(i, 4 + k, 5) - 0.5)), 0.9 + (abs(Float(i) - 8) > 4 ? 2.6 : 1.7) * h(i, 6 + k, 5), leaves: 9, size: 0.36, seed: Int32(i * 2 + k), thick: 0.03) }
        }
    }

    /// Creepers slung from one side of the street to the other, well above the racers.
    private static func garland(_ course: Course, _ d: Float, _ m: inout MeshData) {
        let cx = course.center(d), w = course.halfWidth(d) + 9, skew = (h(Int(d), 1, 44) - 0.5) * 9
        func end(_ s: Float) -> V3 { let x = cx + s * w, z = -d + s * skew; return V3(x, max(course.surface(x: x, z: z).height + 6, course.surface(x: cx, z: z).height + 11), z) }
        let a = end(-1), b = end(1), low = course.surface(x: cx, z: -d).height + 8.2, sag = max(0, (a.y + b.y) / 2 - low)
        let p = (0...14).map { i -> V3 in let t = Float(i) / 14; return simd_mix(a, b, V3(repeating: t)) - V3(0, sag * 4 * t * (1 - t), 0) }
        tube(&m, p, 0.10, 0.08, sides: 4, V4(0.13, 0.12, 0.05, 0.7))
        for i in 1..<14 { for k in 0..<2 where h(i, k, Int32(d)) < 0.8 { vine(&m, p[i] + (p[i + 1] - p[i]) * 0.5 * Float(k), 0.7 + 2.3 * h(i, k + 3, Int32(d)), leaves: 8, size: 0.34, seed: Int32(i * 2 + k), thick: 0.022, sway: 0.9) } }
        for i in [3, 7, 11] { clump(&m, p[i], V3(1.0, 0.42, 0.6), leaves: 64, size: 0.32, seed: Int32(i), sway: 0.4) }
    }

    /// Planks slung on ropes between four posts.
    static func bridge(_ d: Deck, _ m: inout MeshData, vines: Bool = true) {
        let long = d.from.z - d.to.z, n = max(6, Int(long / 0.62)), wood = V4(0.33, 0.215, 0.115, 0.35)
        for i in 0..<n {
            let a = d.point((Float(i) + 0.06) / Float(n)), b = d.point((Float(i) + 0.94) / Float(n)), v = 0.7 + 0.6 * h(i, Int(d.from.z), 3), c = V4(wood.xyz * v, wood.w), over = 0.18 * h(i, 5, 3)
            Structures.beam(&m, a, b, half: d.half + over, thick: 0.12, c, gloss: 12)
        }
        for s in [Float(-1), 1] {
            let side = V3(s * (d.half + 0.12), 0, 0)
            for t in [Float(0), 1] { let p = d.point(t) + side; tube(&m, [p - V3(0, 1.2, 0), p + V3(s * 0.05, 1.2, 0), p + V3(0, 2.7, 0)], 0.17, 0.13, sides: 6, bark); if vines { clump(&m, p + V3(0, 2.7, 0), V3(0.42, 0.28, 0.42), leaves: 44, size: 0.20, seed: Int32(t * 5 + s), sway: 0.2) } }
            func hand(_ t: Float) -> V3 { d.point(t) + side + V3(0, 0.85 + 1.6 * pow(2 * t - 1, 2), 0) }
            tube(&m, (0...12).map { hand(Float($0) / 12) }, 0.045, 0.045, sides: 4, rope); tube(&m, (0...12).map { d.point(Float($0) / 12) + side - V3(0, 0.05, 0) }, 0.06, 0.06, sides: 4, rope)
            for i in 1..<Int(long / 1.4) { let t = Float(i) / Float(Int(long / 1.4)); tube(&m, [hand(t), d.point(t) + side], 0.022, 0.022, sides: 3, rope) }
            for i in 0..<(vines ? Int(long / 0.8) : 0) { let t = (Float(i) + 0.5) / Float(Int(long / 0.8)), q = h(i, 9, Int32(s) + 5); vine(&m, (q < 0.4 ? hand(t) : d.point(t) + side) - V3(0, 0.06, 0), 0.5 + 2.6 * q, leaves: 7, size: 0.26, seed: Int32(i), thick: 0.018) }
        }
    }

    /// Weathered timber over each jump, with a bright lip.
    static func ramps(_ course: Course, wood: V3 = V3(0.40, 0.27, 0.15)) -> MeshData {
        var m = MeshData()
        for k in course.kickers {
            let n = Int(k.length / 0.42), lane = course.lane(k.lane, k.d)!.x + k.u
            // Bends as often as the ground does, so no board cuts through the rounded shoulders.
            func board(_ x0: Float, _ x1: Float, _ d0: Float, _ d1: Float, lift: Float, _ c: V4) {
                let across = max(2, Int(((x1 - x0) / 0.5).rounded(.up)))
                func p(_ j: Int, _ d: Float) -> V3 { let x = lerp(x0, x1, Float(j) / Float(across)); return V3(x, course.surface(x: x, z: -d).height + lift, -d) }
                for j in 0..<across { let a = p(j, d0), b = p(j + 1, d0); quad(&m, [a, b, p(j + 1, d1), p(j, d1)], course.surface(x: (a.x + b.x) / 2, z: -(d0 + d1) / 2).normal, c) }
            }
            for i in 0..<n {
                let d0 = k.d - 0.25 - k.length * Float(i) / Float(n), step = k.length / Float(n), lip = i < 2, v = 0.65 + 0.6 * h(i, Int(k.d), 6), jog = (h(i, Int(k.d), 7) - 0.5) * 0.5
                board(lane + jog - k.width / 2, lane + jog + k.width / 2, d0, d0 - step * 0.90, lift: 0.075, lip ? V4(0.95, 0.36, 0.05, 0) : V4(wood * v, 0.25))
                // Dark timber underneath, so the ground doesn't show between the boards.
                board(lane - k.width / 2 + 0.3, lane + k.width / 2 - 0.3, d0, d0 - step, lift: 0.04, V4(wood * 0.22, 0))
            }
        }
        return m
    }

    static func build(_ course: Course) -> MeshData {
        var m = MeshData(); let spec = course.spec
        for d in course.decks { bridge(d, &m) }
        for p in spec.pits where p.bridge == nil { Structures.warn(course, p, &m) }
        for (i, a) in spec.arches.enumerated() { if i % 2 == 0 { aqueduct(course, a, &m) } else { root(course, a, &m) } }
        for r in spec.ruins { ruin(course, r, &m) }
        for t in spec.tunnels { Structures.tube(course, t, &m, colors: (V3(0.10, 0.06, 0.045), brick.xyz * 0.8, V3(0.30, 0.25, 0.18)), gloss: 14) }
        for f in course.forks { Structures.sign(course, f.branch, V3(f.x, course.surface(x: f.x, z: -f.d).height, -f.d), &m) }
        var d: Float = 100
        while d < spec.length - 40 { if !spec.arches.contains(where: { abs($0 - d) < 22 }) { garland(course, d, &m) }; d += 47 }
        // Two tigers keep an eye on the road.
        let tiger = beast(tiger: true, cell: 0.036)
        for (at, u, yaw) in [(Float(210), Float(-15.5), Float(-2.2)), (905, 17, 2.3)] { let x = course.center(at) + u; m.append(placed(tiger, at: V3(x, course.surface(x: x, z: -at).height - 0.03, -at), yaw: yaw, size: 1.25)) }
        return m
    }

    // MARK: Skyline

    /// Facades drawn by the shaders: punched windows, ribbons, a glass wall, tall windows between piers, and balconies.
    private enum Face { static let punched: UInt8 = 2, ribbon: UInt8 = 3, glass: UInt8 = 4, piers: UInt8 = 5, balcony: UInt8 = 6 }
    private static let tones: [V4] = [concrete, V4(0.42, 0.35, 0.23, 0.6), V4(0.35, 0.18, 0.12, 0.6), V4(0.47, 0.46, 0.40, 0.6), V4(0.19, 0.24, 0.27, 0.5), V4(0.40, 0.25, 0.15, 0.6), V4(0.20, 0.33, 0.32, 0.6)]

    /// An upright drum, or a mast when `r1` is small.
    static func drum(_ m: inout MeshData, _ at: V3, _ r0: Float, _ r1: Float, _ tall: Float, sides: Int, _ c: V4, material: UInt8 = 0, cap: Bool = true) {
        func p(_ k: Int, _ r: Float, _ y: Float) -> V3 { let a = (Float(k) + 0.5) / Float(sides) * 2 * .pi; return at + V3(cos(a) * r, y, sin(a) * r) }
        for k in 0..<sides {
            let a = (Float(k) + 1) / Float(sides) * 2 * .pi
            quad(&m, [p(k, r0, 0), p(k + 1, r0, 0), p(k + 1, r1, tall), p(k, r1, tall)], V3(cos(a), 0, sin(a)), c, material: material)
            if cap, k % 2 == 0 { quad(&m, [at + V3(0, tall, 0), p(k, r1, tall), p(k + 1, r1, tall), p(k + 2, r1, tall)], V3(0, 1, 0), c) }
        }
    }

    /// Bare floors and columns where the walls have gone.
    private static func frame(_ m: inout MeshData, _ at: V3, _ w: Float, _ l: Float, floors: Int, floor: Float, _ tone: V4, seed: Int32) {
        for f in 0..<floors {
            let y = Float(f) * floor, keep = 1 - Float(f) / Float(floors) * 0.75 * h(f, 2, seed), shift = (1 - keep) * w * (h(3, 1, seed) < 0.5 ? -0.5 : 0.5)
            block(&m, at + V3(shift - w * keep / 2, y - floor * 0.14, -l / 2), at + V3(shift + w * keep / 2, y, l / 2), tone)
            for i in 0..<4 { for z in [-l * 0.45, l * 0.45] where h(f * 4 + i, 3, seed) < 0.86 { let x = shift + (Float(i) / 3 - 0.5) * w * keep * 0.94, s = floor * 0.10; block(&m, at + V3(x - s, y, z - s), at + V3(x + s, y + floor * 0.86, z + s), tone) } }
        }
    }

    /// Things left on a roof: a water tank, a mast, a crane, or a garden gone wild.
    private static func roof(_ m: inout MeshData, _ at: V3, _ w: Float, _ l: Float, floor u: Float, seed: Int32) {
        let r = h(1, 31, seed), rust = V4(0.33, 0.17, 0.09, 0.2), side: Float = h(2, 31, seed) < 0.5 ? -1 : 1
        if r < 0.30 {
            let c = at + V3(side * w * 0.2, 0, 0); for x in [Float(-1), 1] { for z in [Float(-1), 1] { block(&m, c + V3(x * u * 0.8 - u * 0.08, 0, z * u * 0.8 - u * 0.08), c + V3(x * u * 0.8 + u * 0.08, u * 1.2, z * u * 0.8 + u * 0.08), rust) } }
            drum(&m, c + V3(0, u * 1.2, 0), u * 1.15, u * 1.1, u * 1.7, sides: 8, rust, cap: false); drum(&m, c + V3(0, u * 2.9, 0), u * 1.25, u * 0.05, u * 0.7, sides: 8, rust, cap: false)
        } else if r < 0.55 {
            let c = at + V3(side * w * 0.15, 0, 0); drum(&m, c, u * 0.22, u * 0.05, u * 6, sides: 4, rust, cap: false)
            for k in 1..<4 { let y = u * Float(k) * 1.4, s = u * (1.3 - 0.3 * Float(k)); block(&m, c + V3(-s, y, -u * 0.06), c + V3(s, y + u * 0.12, u * 0.06), rust) }
        } else if r < 0.68 {        // a tower crane, its arm out over the street
            let c = at + V3(side * w * 0.3, 0, 0), top = u * 5; block(&m, c + V3(-u * 0.2, 0, -u * 0.2), c + V3(u * 0.2, top + u, u * 0.2), rust)
            tube(&m, [c + V3(-side * u * 2.4, top, 0), c + V3(side * u * 7, top + u * 0.3, 0)], u * 0.2, u * 0.12, sides: 4, rust); block(&m, c + V3(-side * u * 2.4 - u * 0.4, top - u * 0.9, -u * 0.4), c + V3(-side * u * 2.4 + u * 0.4, top, u * 0.4), concrete)
            tube(&m, [c + V3(0, top + u, 0), c + V3(side * u * 5, top + u * 0.3, 0)], u * 0.05, u * 0.05, sides: 3, rust); tube(&m, [c + V3(side * u * 6, top + u * 0.2, 0), c + V3(side * u * 6, top - u * 2.6, 0)], u * 0.05, u * 0.05, sides: 3, rust)
        }
        if r > 0.60 || h(3, 31, seed) < 0.4 { for k in 0..<3 { garden(&m, at + V3((h(k, 32, seed) - 0.5) * w * 0.8, 0, (h(k, 33, seed) - 0.5) * l * 0.8), u * (0.7 + 0.8 * h(k, 34, seed)), seed: seed + Int32(k)) } }
    }

    /// A far-off bush, sometimes with creepers spilling down the wall below.
    private static func garden(_ m: inout MeshData, _ at: V3, _ r: Float, seed: Int32) { clump(&m, at + V3(0, r * 0.4, 0), V3(r * 1.3, r, r * 1.3), leaves: 12, size: r * 0.8, seed: seed) }

    /// What years of weather do to a roof edge: broken parapets, bushes, and creepers down the walls. `c` is the middle of the roof.
    private static func fringe(_ m: inout MeshData, _ c: V3, _ w: Float, _ l: Float, floor u: Float, _ tone: V4, seed: Int32) {
        for k in 0..<6 {
            let t = (Float(k) + 0.5) / 6 - 0.5, tall = u * 1.9 * pow(h(k, 41, seed), 2.2), x = t * w; guard tall > u * 0.12 else { continue }
            block(&m, c + V3(x - w / 12, -u * 0.1, l / 2 - u * 0.35), c + V3(x + w / 12 * (0.3 + 0.7 * h(k, 42, seed)), tall, l / 2), tone)
        }
        for s in [Float(-1), 1] { for k in 0..<2 { let tall = u * 1.6 * pow(h(k + (s > 0 ? 2 : 0), 43, seed), 2), z = (Float(k) - 0.5) * l * 0.5; block(&m, c + V3(s * w / 2 - u * 0.17, -u * 0.1, z - l * 0.2), c + V3(s * w / 2 + u * 0.02, tall, z + l * 0.2), tone) } }
        for k in 0..<5 where h(k, 44, seed) < 0.75 {
            let front = k < 3, s: Float = k == 3 ? -1 : 1, at = front ? V3((h(k, 45, seed) - 0.5) * w * 0.95, 0, l / 2 + u * 0.08) : V3(s * (w / 2 + u * 0.08), 0, (h(k, 45, seed) - 0.3) * l * 0.7)
            vine(&m, c + at, u * (1.5 + 7 * pow(h(k, 46, seed), 2)), leaves: 10, size: u * 0.46, seed: seed + Int32(k), thick: u * 0.035, sway: 0.4)
            if h(k, 47, seed) < 0.6 { garden(&m, c + at - V3(0, u * 0.1, 0), u * (0.5 + 0.8 * h(k, 48, seed)), seed: seed + Int32(k) + 7) }
        }
    }

    /// One of the city's towers. `floor` is the height of a storey, so that near and far towers share one set of shapes.
    private static func tower(_ m: inout MeshData, _ at: V3, _ w: Float, _ l: Float, _ tall: Float, seed: Int32, floor u: Float) {
        let pick = h(5, 1, seed), base = tones[min(tones.count - 1, Int(h(4, 1, seed) * Float(tones.count)))], tone = V4(base.xyz * (0.8 + 0.4 * h(1, 1, seed)), base.w), from = m.vertices.count
        func body(_ y0: Float, _ y1: Float, _ kw: Float, _ kl: Float, x: Float = 0, _ face: UInt8, _ c: V4? = nil) { block(&m, at + V3(x - w * kw / 2, y0, -l * kl / 2), at + V3(x + w * kw / 2, y1, l * kl / 2), c ?? tone, material: face) }
        func worn(_ y: Float, _ kw: Float, _ kl: Float, x: Float = 0) { fringe(&m, at + V3(x, y, 0), w * kw, l * kl, floor: u, V4(tone.xyz * 0.9, 0.9), seed: seed + Int32(y)) }
        func ledge(_ y: Float, _ kw: Float, _ kl: Float, x: Float = 0) { let e = u * 0.22; block(&m, at + V3(x - w * kw / 2 - e, y - u * 0.3, -l * kl / 2 - e), at + V3(x + w * kw / 2 + e, y + u * 0.12, l * kl / 2 + e), V4(tone.xyz * 1.15, tone.w)) }
        if pick < 0.20 {        // torn open at the top
            let open = Int(3 + 4 * h(2, 1, seed)), solid = tall - Float(open) * u; body(0, solid, 1, 1, h(6, 1, seed) < 0.5 ? Face.punched : Face.ribbon); worn(solid, 1, 1); frame(&m, at + V3(0, solid, 0), w, l, floors: open, floor: u, tone, seed: seed)
        } else if pick < 0.40 {     // stepped back towards a spire
            var y: Float = 0, k: Float = 1
            for i in 0..<4 { let top = tall * [0.52, 0.74, 0.88, 0.96][i]; body(y, top, k, k, Face.piers); ledge(top, k, k); if i < 3 { worn(top, k, k) }; if i < 3, h(i, 7, seed) < 0.6 { garden(&m, at + V3(w * k * 0.42 * (h(i, 8, seed) < 0.5 ? -1 : 1), top, l * k * 0.40), u * 0.9, seed: seed + Int32(i)) }; y = top; k *= 0.74 }
            if h(9, 1, seed) < 0.7 { drum(&m, at + V3(0, y, 0), w * 0.10, u * 0.06, tall * 0.16, sides: 6, V4(0.24, 0.30, 0.27, 0.2), cap: false) }
        } else if pick < 0.56 {     // a glass slab, sheared off at a slant
            let cut = w * (0.35 + 0.5 * h(7, 1, seed)), y = tall - cut, s: Float = h(8, 1, seed) < 0.5 ? -1 : 1, a = -s * w / 2, b = s * w / 2, z = l / 2; body(0, y, 1, 1, Face.glass)
            for q in [Float(-1), 1] { quad(&m, [at + V3(a, y, q * z), at + V3(b, y, q * z), at + V3(b, tall, q * z), at + V3(a, y + 0.01, q * z)], V3(0, 0, q), tone, material: Face.glass) }
            quad(&m, [at + V3(b, y, -z), at + V3(b, y, z), at + V3(b, tall, z), at + V3(b, tall, -z)], V3(s, 0, 0), tone, material: Face.glass)
            quad(&m, [at + V3(a, y, -z), at + V3(a, y, z), at + V3(b, tall, z), at + V3(b, tall, -z)], simd_normalize(V3(-s * cut, w, 0)), V4(tone.xyz * 0.6, 0.6))
            for i in 0..<4 { let t = (Float(i) + 0.5) / 4; block(&m, at + V3(lerp(a, b, t) - u * 0.1, y + cut * t - u * 0.3, -z), at + V3(lerp(a, b, t) + u * 0.1, y + cut * t + u * (0.5 + 1.8 * h(i, 9, seed)), -z + u * 0.2), tone); if i > 0 { vine(&m, at + V3(lerp(a, b, t), y + cut * t, z + u * 0.08), u * (2 + 8 * h(i, 10, seed)), leaves: 10, size: u * 0.46, seed: seed + Int32(i), thick: u * 0.035, sway: 0.4); garden(&m, at + V3(lerp(a, b, t), y + cut * t, z * (h(i, 14, seed) - 0.2)), u * 0.9, seed: seed + Int32(i)) } }       // broken mullions
        } else if pick < 0.70 {     // round
            let r = min(w, l) * 0.56, open = 3, solid = tall - Float(open) * u * 1.2; drum(&m, at, r, r, solid, sides: 12, tone, material: h(6, 1, seed) < 0.5 ? Face.ribbon : Face.balcony)
            for f in 1...open { drum(&m, at + V3(0, solid + (Float(f) - 0.2) * u * 1.2, 0), r * (1.04 - 0.14 * Float(f)), r * (1.04 - 0.14 * Float(f)), u * 0.2, sides: 12, tone) }
            fringe(&m, at + V3(0, solid, 0), r * 1.4, r * 1.7, floor: u, tone, seed: seed)
            drum(&m, at + V3(0, solid, 0), r * 0.30, r * 0.30, Float(open) * u * 1.2 + u, sides: 6, V4(tone.xyz * 0.7, 0.6)); roof(&m, at + V3(0, tall, 0), r, r, floor: u, seed: seed)
        } else if pick < 0.86 {     // a great bite out of one side, floors hanging
            let y0 = tall * (0.45 + 0.2 * h(7, 1, seed)), floors = 4 + Int(3 * h(8, 1, seed)), y1 = min(tall - u, y0 + Float(floors) * u), s: Float = h(9, 1, seed) < 0.5 ? -1 : 1, face = h(6, 1, seed) < 0.5 ? Face.punched : Face.balcony
            body(0, y0, 1, 1, face); body(y0, y1, 0.46, 1, x: -s * w * 0.27, face); body(y1, tall, 0.80, 1, x: -s * w * 0.10, face); ledge(tall, 0.80, 1, x: -s * w * 0.10); worn(tall, 0.80, 1, x: -s * w * 0.10); worn(y0, 1, 1)
            for f in 0..<floors { let y = y0 + Float(f) * u, reach = w * (0.12 + 0.42 * h(f, 11, seed)); block(&m, at + V3(min(0, s * reach) - w * 0.05, y, -l * 0.48), at + V3(max(0, s * reach) + w * 0.05, y + u * 0.15, l * 0.48), V4(tone.xyz * 0.8, 0.8)); if h(f, 12, seed) < 0.5 { garden(&m, at + V3(s * reach * 0.8, y, l * 0.44), u * 0.6, seed: seed + Int32(f)) } }
            roof(&m, at + V3(-s * w * 0.10, tall, 0), w * 0.8, l, floor: u, seed: seed)
        } else {        // terraces, now hanging gardens
            var y: Float = 0; let s: Float = h(9, 1, seed) < 0.5 ? -1 : 1
            for i in 0..<4 { let k = 1 - 0.2 * Float(i), top = tall * (0.40 + 0.2 * Float(i)), x = -s * w * (1 - k) / 2; body(y, top, k, 1, x: x, Face.balcony); ledge(top, k, 1, x: x); worn(top, k, 1, x: x); for g in 0..<2 { garden(&m, at + V3(x + s * w * (k / 2 - 0.08), top, l * (Float(g) - 0.5) * 0.8), u * (0.8 + 0.6 * h(i * 2 + g, 13, seed)), seed: seed + Int32(i * 2 + g)) }; y = top }
            roof(&m, at + V3(-s * w * 0.3, tall, 0), w * 0.4, l, floor: u, seed: seed)
        }
        // Some no longer stand straight.
        if h(10, 1, seed) < 0.16 { let lean = (h(11, 1, seed) < 0.5 ? -1 : 1) * (0.06 + 0.08 * h(12, 1, seed)); for i in from..<m.vertices.count { m.vertices[i].px += (m.vertices[i].py - at.y) * lean } }
    }

    /// A fairground wheel that stopped turning long ago.
    private static func wheel(_ m: inout MeshData, _ hub: V3, _ r: Float) {
        let steel = V4(0.40, 0.42, 0.38, 0.35), rust = V4(0.33, 0.17, 0.09, 0.3), n = 20; func p(_ k: Float, _ s: Float, _ z: Float) -> V3 { let a = k / Float(n) * 2 * .pi; return hub + V3(cos(a) * r * s, sin(a) * r * s, z) }
        for z in [Float(-1.1), 1.1] {
            tube(&m, (0...n).map { p(Float($0), 1, z) }, 0.22, 0.22, sides: 4, steel); tube(&m, (0...n).map { p(Float($0), 0.86, z) }, 0.12, 0.12, sides: 3, rust)
            for k in 0..<n where k % 2 == 0 { tube(&m, [hub + V3(0, 0, z), p(Float(k), 1, z)], 0.10, 0.10, sides: 3, steel) }
            for x in [Float(-1), 1] { tube(&m, [hub + V3(0, 0, z * 1.8), hub + V3(x * r * 0.55, -r * 1.7, z * 3)], 0.42, 0.5, sides: 5, rust) }
        }
        for k in 0..<n {
            tube(&m, [p(Float(k), 1, -1.1), p(Float(k), 1, 1.1)], 0.08, 0.08, sides: 3, rust); guard k % 2 == 1, h(k, 1, 91) < 0.8 else { continue }
            let c = p(Float(k), 1, 0), tone = V4([V3(0.42, 0.10, 0.07), V3(0.46, 0.33, 0.08), V3(0.10, 0.27, 0.32)][k / 2 % 3], 0.5)
            block(&m, c + V3(-1.0, -2.3, -0.9), c + V3(1.0, -1.4, 0.9), tone); block(&m, c + V3(-1.1, -0.5, -1.0), c + V3(1.1, -0.3, 1.0), tone); for x in [Float(-0.95), 0.95] { block(&m, c + V3(x - 0.06, -1.4, -0.06), c + V3(x + 0.06, -0.5, 0.06), steel) }
        }
        for k in 0..<7 { let q = p(Float(k) * 1.5 + 0.5, 0.98, 1.2); vine(&m, q, 2 + 4 * h(k, 2, 91), leaves: 9, size: 0.6, seed: Int32(k) + 90, thick: 0.05) }
    }

    /// Towers on both sides of the valley. They are too far away to need shadows.
    static func towers(_ course: Course) -> MeshData {
        var m = MeshData()
        let wheels = [SIMD2<Float>(350, 1), SIMD2(1110, -1)]
        for w in wheels { let x = course.center(w.x) + w.y * 58, r: Float = 17; wheel(&m, V3(x, course.surface(x: x, z: -w.x).height + r * 1.45, -w.x), r) }
        for i in 0..<Int((course.length + 130) / 34) { for s in [Float(-1), 1] {
            let k = i * 2 + (s > 0 ? 1 : 0), d = Float(i) * 34 + 22 * h(k, 1, 55), x = s * (66 + 46 * h(k, 2, 55)), w = 13 + 9 * h(k, 3, 55), l = 13 + 9 * h(k, 4, 55)
            guard h(k, 5, 55) < 0.85, course.outside(x: x - s * w / 2, d: d) > 14, !wheels.contains(where: { $0.y == s && abs(d - $0.x) < 60 }) else { continue }
            let low = min(course.surface(x: x - w / 2, z: -d).height, course.surface(x: x + w / 2, z: -d).height) - 12, tall = 44 + 62 * pow(h(k, 6, 55), 1.6)
            tower(&m, V3(x, low, -d), w, l, tall, seed: Int32(k) + 100, floor: 3.6)
        } }
        return m
    }

    /// The rest of the city, fading into the mist. Takes the place of the distant mountains, so it stays centred on the camera.
    static func skyline() -> MeshData {
        var m = MeshData()
        for i in 0..<120 {
            let a = Float(i) * 2.39996, r = 1000 + 700 * h(i, 1, 66), w = 60 + 70 * h(i, 2, 66), tall = 300 + 330 * pow(h(i, 3, 66), 1.8), side = atan2(sin(a), cos(a))
            if side > -0.40, side < 0.16, r < 1450 { continue }        // room for the bridge
            tower(&m, V3(sin(a) * r, -330, -cos(a) * r), w, w * (0.7 + 0.5 * h(i, 4, 66)), tall, seed: Int32(i) + 300, floor: 15)
        }
        // A great suspension bridge, its middle fallen away.
        let red = V4(0.36, 0.13, 0.08, 0.4), left = V3(-400, 0, -1160), right = V3(130, 0, -1330), deck: Float = -40, top: Float = 190, way = simd_normalize(right - left)
        func on(_ t: Float, _ y: Float) -> V3 { var p = left + (right - left) * t; p.y = y; return p }
        for p in [left, right] {
            for s in [Float(-1), 1] { let c = p + V3(0, 0, s * 16); tube(&m, [V3(c.x, -330, c.z), V3(c.x, top, c.z)], 11, 8, sides: 4, red) }
            for y in [Float(30), 100, 170] { block(&m, V3(p.x - 6, y, p.z - 16), V3(p.x + 6, y + 12, p.z + 16), red) }
        }
        for (a, b, end) in [(Float(-0.75), Float(0.36), deck - 26), (0.60, 1.8, deck - 40)] { let mid = b > 1 ? Float(0.72) : Float(0.24); tube(&m, b > 1 ? [on(a, end), on(mid, deck), on(b, deck)] : [on(a, deck), on(mid, deck), on(b, end)], 7, 7, sides: 4, V4(red.xyz * 0.7, 0.8)) }
        func cable(_ t: Float) -> Float { t < 0 ? lerp(top, deck, -t / 0.75) : t > 1 ? lerp(top, deck, (t - 1) / 0.8) : deck + 14 + (top - deck - 14) * pow(2 * t - 1, 2) }
        for (a, b) in [(Float(-0.75), Float(0)), (0, 0.42), (0.55, 1), (1, 1.8)] {
            tube(&m, (0...8).map { let t = lerp(a, b, Float($0) / 8); return on(t, cable(t)) }, 3, 3, sides: 4, red)
            var t = a + 0.06; while t < b - 0.03 { if h(Int(t * 100), 1, 67) < 0.8, !(t > 0.36 && t < 0.60) { tube(&m, [on(t, cable(t)), on(t, deck)], 1.1, 1.1, sides: 3, red) }; t += 0.06 }
        }
        for (t, drop) in [(Float(0.42), Float(70)), (0.55, 95)] { let p = on(t, cable(t)); tube(&m, [p, p + way * 6 - V3(0, drop * 0.5, 0), p - V3(0, drop, 0)], 2.4, 2, sides: 4, red) }
        // And a needle with a lookout near its top.
        let foot = V3(520, -330, -1120); drum(&m, foot, 26, 9, 560, sides: 8, tones[3], cap: false); drum(&m, foot + V3(0, 520, 0), 20, 52, 22, sides: 12, tones[3]); drum(&m, foot + V3(0, 542, 0), 50, 44, 26, sides: 12, tones[4], material: Face.ribbon); drum(&m, foot + V3(0, 568, 0), 34, 3, 130, sides: 8, tones[3], cap: false)
        return m
    }
}
