import Foundation
import simd
import SnowCore

/// Trees, rocks and small buildings. Every tree is one unit tall; rocks are about one unit in radius.
enum Scenery {
    /// The models for one kind of object, from close up to far away.
    struct Levels { var near: MeshData, mid: MeshData, far: MeshData }

    static func levels(_ look: Obstacle.Look) -> Levels {
        switch look {
        case .fir: return Levels(near: conifer(tiers: 11, points: 12, seed: 21, width: 1, hue: 0), mid: conifer(tiers: 5, points: 6, seed: 22, width: 1, hue: 0), far: conifer(tiers: 3, points: 3, seed: 23, width: 1, hue: 0))
        case .spruce: return Levels(near: conifer(tiers: 14, points: 9, seed: 31, width: 0.66, hue: 1), mid: conifer(tiers: 7, points: 5, seed: 32, width: 0.66, hue: 1), far: conifer(tiers: 3, points: 3, seed: 33, width: 0.66, hue: 1))
        case .birch: return Levels(near: bare(limbs: 17, twigs: 5, sides: 5, seed: 41, dead: false), mid: bare(limbs: 11, twigs: 2, sides: 3, seed: 41, dead: false), far: bare(limbs: 7, twigs: 0, sides: 3, seed: 41, dead: false))
        case .snag: return Levels(near: bare(limbs: 15, twigs: 1, sides: 5, seed: 51, dead: true), mid: bare(limbs: 9, twigs: 0, sides: 3, seed: 51, dead: true), far: bare(limbs: 5, twigs: 0, sides: 3, seed: 51, dead: true))
        case .boulder, .block, .slab, .pillar: return Levels(near: rock(look, cell: 0.055), mid: rock(look, cell: 0.13), far: rock(look, cell: 0.26))
        case .cabin: let m = cabin(); return Levels(near: m, mid: m, far: m)
        case .snowman: let m = snowman(cell: 0.035); return Levels(near: m, mid: snowman(cell: 0.09), far: snowman(cell: 0.09))
        case .spire, .hidden: return Levels(near: MeshData(), mid: MeshData(), far: MeshData())
        }
    }

    /// Tiers of drooping boughs, each with its own load of snow. `hue` 0 is a green fir, 1 a blue spruce.
    static func conifer(tiers: Int, points: Int, seed: Int32, width: Float, hue: Float) -> MeshData {
        var m = MeshData()
        limb(&m, V3(0, -0.06, 0), V3(0, 0.62, 0), 0.024, 0.008, sides: 5, V4(0.16, 0.09, 0.06, 0.4))
        let detailed = tiers > 8
        func tint(_ a: V3, _ b: V3, _ snow: Float) -> V4 { V4(simd_mix(a, b, V3(repeating: hue)), snow) }
        let deep = tint(V3(0.025, 0.085, 0.070), V3(0.020, 0.070, 0.085), 0.6), tip = tint(V3(0.070, 0.205, 0.130), V3(0.060, 0.170, 0.175), 1), shade = V4(0.012, 0.040, 0.045, 0)
        func sway(_ y: Float) -> SIMD4<UInt8> { SIMD4(0, UInt8(clamp(y, 0, 1) * 255), 0, 10) }
        for t in 0..<tiers {
            let f = Float(t) / Float(tiers), y = 0.09 + 0.82 * f, n = points * 2
            let radius = (0.235 * pow(1 - f, 0.85) + 0.028) * width * (0.90 + 0.22 * Noise.hash(Int32(t), 7, seed))
            let rise = (detailed ? 0.21 : 0.30) * (1 - f * 0.45), top = V3(0, min(1, y + rise), 0), twist = Noise.hash(Int32(t), 3, seed) * 6.28
            var ring: [V3] = [], bend: [V3] = [], normals: [V3] = []
            for i in 0..<n {
                let out = i % 2 == 0, h = Noise.hash(Int32(i), Int32(t), seed)
                let r = radius * (out ? 0.90 + 0.30 * h : 0.58 + 0.10 * h), a = twist + (Float(i) + (h - 0.5) * 0.5) / Float(n) * 2 * .pi
                let droop = (out ? 0.050 + 0.030 * h : 0.004) * (1 + 0.5 * hue)
                ring.append(V3(cos(a) * r, y - droop, sin(a) * r))
                bend.append(V3(cos(a) * r * 0.55, y + rise * 0.30 + (out ? 0.012 : -0.004), sin(a) * r * 0.55))      // boughs arch over before they hang
                normals.append(simd_normalize(V3(cos(a), out ? 0.55 : 0.9, sin(a))))
            }
            for i in 0..<n {
                let j = (i + 1) % n, s = (sway(ring[i].y), sway(ring[j].y))
                if detailed {
                    let mid = simd_mix(deep, tip, V4(repeating: 0.45)), bi = simd_normalize(normals[i] + V3(0, 0.7, 0)), bj = simd_normalize(normals[j] + V3(0, 0.7, 0)), sb = sway(bend[i].y)
                    m.triangle(top, bend[i], bend[j], deep, mid, mid, normals: (V3(0, 1, 0), bi, bj), extra: (sway(top.y), sb, sb))
                    m.triangle(bend[i], ring[i], ring[j], mid, tip, tip, normals: (bi, normals[i], normals[j]), extra: (sb, s.0, s.1))
                    m.triangle(bend[i], ring[j], bend[j], mid, tip, mid, normals: (bi, normals[j], bj), extra: (sb, s.1, sb))
                } else {
                    m.triangle(top, ring[i], ring[j], deep, tip, tip, normals: (V3(0, 1, 0), normals[i], normals[j]), extra: (sway(top.y), s.0, s.1))
                }
                if tiers > 3 {
                    let d = V3(0, -1, 0)
                    m.triangle(V3(0, y + 0.05, 0), ring[j], ring[i], shade, shade, shade, normals: (d, d, d), extra: (sway(y), s.1, s.0))
                }
            }
        }
        m.orient()
        return m
    }

    /// A tapering branch.
    private static func limb(_ m: inout MeshData, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float, sides: Int, _ c: V4, _ c2: V4? = nil) {
        let along = simd_normalize(b - a), side = simd_normalize(simd_cross(along, abs(along.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0))), up = simd_cross(side, along)
        func sway(_ p: V3) -> SIMD4<UInt8> { SIMD4(0, UInt8(clamp(p.y, 0, 1) * 200), 0, 8) }
        for i in 0..<sides {
            func n(_ k: Int) -> V3 { let t = Float(k % sides) / Float(sides) * 2 * .pi; return side * cos(t) + up * sin(t) }
            let p = n(i), q = n(i + 1), e = c2 ?? c
            func tri(_ x: (V3, V3, V4), _ y: (V3, V3, V4), _ z: (V3, V3, V4)) {
                let flip = simd_dot(simd_cross(y.0 - x.0, z.0 - x.0), p + q) < 0, (y, z) = flip ? (z, y) : (y, z)
                m.triangle(x.0, y.0, z.0, x.2, y.2, z.2, normals: (x.1, y.1, z.1), extra: (sway(x.0), sway(y.0), sway(z.0)))
            }
            tri((a + p * ra, p, c), (a + q * ra, q, c), (b + q * rb, q, e))
            if rb > 0.0015 { tri((a + p * ra, p, c), (b + q * rb, q, e), (b + p * rb, p, e)) }
        }
    }

    /// A leafless tree: a pale birch with fine purple twigs, or a grey, broken dead pine.
    static func bare(limbs: Int, twigs: Int, sides: Int, seed: Int32, dead: Bool) -> MeshData {
        var m = MeshData()
        let trunk = dead ? V4(0.25, 0.21, 0.19, 0.25) : V4(0.74, 0.70, 0.66, 0.15), dark = dead ? V4(0.17, 0.14, 0.13, 0.4) : V4(0.10, 0.08, 0.09, 0.1)
        let branch = dead ? V4(0.20, 0.17, 0.16, 0.8) : V4(0.34, 0.24, 0.25, 0.7), twig = dead ? branch : V4(0.27, 0.15, 0.18, 0.55)
        func h(_ a: Int, _ b: Int32) -> Float { Noise.hash(Int32(a), b, seed) }
        let segments = sides > 3 ? 9 : 4
        func spine(_ t: Float) -> V3 { V3(0.035 * sin(t * 4.2), t * (dead ? 0.96 : 0.90), 0.028 * sin(t * 5.1 + 1)) }
        let base: Float = dead ? 0.030 : 0.021
        limb(&m, V3(0, -0.06, 0), spine(0), base * 1.35, base * 1.1, sides: sides, trunk)
        for i in 0..<segments {
            let a = Float(i) / Float(segments), b = Float(i + 1) / Float(segments)
            // Birch bark is broken by dark bands.
            limb(&m, spine(a), spine(b), base * (1.1 - a), base * (1.1 - b), sides: sides, trunk, !dead && i % 2 == 1 ? simd_mix(trunk, dark, V4(repeating: 0.55)) : trunk)
        }
        for i in 0..<limbs {
            let f = (Float(i) + 0.6 * h(i, 1)) / Float(limbs), t = lerp(dead ? 0.22 : 0.26, 0.97, f), a = Float(i) * 2.4 + h(i, 2) * 0.8
            let reach = (dead ? 0.17 * (1 - 0.8 * f) * (0.35 + 0.9 * h(i, 3)) : 0.25 * (1 - 0.62 * f) * (0.75 + 0.5 * h(i, 3))), climb: Float = dead ? -0.10 + 0.12 * h(i, 4) : 0.75 + 0.5 * h(i, 4)
            let from = spine(t), mid = from + V3(cos(a), climb * 0.8, sin(a)) * reach * 0.55, to = mid + V3(cos(a + 0.3), climb * (dead ? 1.6 : 0.75), sin(a + 0.3)) * reach * 0.5
            let r = base * (1.15 - t) * 0.55 + 0.002, thick: Float = sides > 3 ? 1 : 1.5
            limb(&m, from, mid, r * thick, r * 0.7 * thick, sides: 3, branch); limb(&m, mid, to, r * 0.7 * thick, 0.0014, sides: 3, branch)
            for k in 0..<twigs {
                let s = Float(k + 1) / Float(twigs + 1), p = s < 0.5 ? simd_mix(from, mid, V3(repeating: s * 2)) : simd_mix(mid, to, V3(repeating: s * 2 - 1)), b = a + (k % 2 == 0 ? 0.9 : -0.9) + h(i, Int32(k) + 9) * 0.5
                limb(&m, p, p + V3(cos(b), 0.55 + 0.4 * h(i, Int32(k) + 20), sin(b)) * reach * (0.34 + 0.25 * h(i, Int32(k) + 30)), 0.0036, 0.001, sides: 3, twig)
            }
        }
        return m
    }

    static func rock(_ look: Obstacle.Look, cell: Float) -> MeshData {
        let seed: Int32 = look == .boulder ? 3 : look == .block ? 14 : look == .slab ? 25 : 36
        let stretch: V3 = look == .slab ? V3(1.05, 0.42, 0.95) : look == .pillar ? V3(0.72, 2.0, 0.66) : look == .block ? V3(0.95, 0.88, 0.85) : V3(1, 0.95, 1)
        let planes = (0..<(look == .block ? 9 : 17)).map { i -> (V3, Float) in
            let a = Noise.hash(Int32(i), 1, seed) * 6.283, z = Noise.hash(Int32(i), 2, seed) * 1.7 - 0.7, r = sqrt(max(0, 1 - z * z))
            return (simd_normalize(V3(cos(a) * r, z, sin(a) * r)), (look == .block ? 0.56 : 0.64) + 0.26 * Noise.hash(Int32(i), 4, seed))
        }
        let hi = stretch * 1.15 + V3(0.1, 0.1, 0.1), layered = look == .slab || look == .pillar
        return SDF.mesh(min: V3(-hi.x, -0.8, -hi.z), max: hi, cell: cell * (look == .pillar ? 1.35 : 1)) { p in
            let q = p / stretch
            var d = simd_length(q) - 1
            for (n, o) in planes { d = -SDF.blend(-d, -(simd_dot(q, n) - o), 0.045) }
            // Bedding planes step in and out; everything else is lumpy.
            if layered { let s = q.y * (look == .pillar ? 5.5 : 3.2) + 0.5 * Noise.value(p.x * 1.4, p.z * 1.4, seed), f = s - s.rounded(.down); d += 0.075 * smoothstep(0.62, 0.92, f) + 0.05 * Noise.hash(Int32(s.rounded(.down)), 5, seed) }
            return d * min(stretch.y, 0.9) + Noise.fbm(p.x * 3 + p.y, p.z * 3 - p.y, octaves: 3, seed: seed) * 0.06
        } shade: { p, _ in
            var v = 0.78 + 0.5 * Noise.value(p.x * 5, p.y * 9 + p.z * 5, 4)
            if layered { v *= 0.80 + 0.4 * Noise.value(0.5, p.y * 7 + p.x * 0.8, seed) }
            return (V4(V3(repeating: v * 0.5), 0.95), SIMD4(0, 0, 0, 45))       // tinted per course in the shader
        }
    }

    /// A log cabin, or a fishing hut on the ice, with lamplight in the windows.
    static func cabin() -> MeshData {
        var m = MeshData()
        let snow = V4(0.93, 0.95, 1, 0), w: Float = 2.3, l: Float = 2.8, tall: Float = 2.2, dark = V4(0.13, 0.07, 0.04, 0.1), glow = V4(1, 0.66, 0.24, 0), sides = 7
        func log(_ a: V3, _ b: V3, _ r: Float, _ c: V4) {
            let along = simd_normalize(b - a), s = simd_normalize(simd_cross(along, V3(0, 1, 0))), u = simd_cross(s, along)
            for i in 0..<sides {
                func n(_ k: Int) -> V3 { let t = Float(k % sides) / Float(sides) * 2 * .pi; return s * cos(t) + u * sin(t) }
                let p = n(i), q = n(i + 1), e = SIMD4<UInt8>(0, 0, 0, 12)
                m.triangle(a + p * r, a + q * r, b + q * r, c, c, c, normals: (p, q, q), extra: (e, e, e)); m.triangle(a + p * r, b + q * r, b + p * r, c, c, c, normals: (p, q, p), extra: (e, e, e))
                let end = V4(0.52, 0.34, 0.18, 0); m.triangle(a, a + q * r, a + p * r, end, end, end); m.triangle(b, b + p * r, b + q * r, end, end, end)
            }
        }
        m.box(V3(-w, -1.2, -l), V3(w, tall, l), dark)
        for i in 0..<9 {
            let y = Float(i) * 0.27 + 0.02, v = 0.8 + 0.4 * Noise.hash(Int32(i), 2, 61), c = V4(V3(0.34, 0.19, 0.10) * v, 0.5)
            for s in [Float(-1), 1] { log(V3(s * w, y, -l - 0.35), V3(s * w, y, l + 0.35), 0.17, c); log(V3(-w - 0.35, y + 0.12, s * l), V3(w + 0.35, y + 0.12, s * l), 0.17, c) }
        }
        // Gable ends, then the roof with a thick, rounded quilt of snow.
        let ridge: Float = 3.9, eave: Float = 0.75
        for s in [Float(-1), 1] { m.triangle(V3(-w, tall, s * l), V3(w, tall, s * l), V3(0, ridge - 0.1, s * l), dark, dark, dark) }
        func roof(_ lift: Float, _ over: Float, _ c: V4, _ round: Float) {
            let steps = 6
            func p(_ k: Int, _ z: Float) -> V3 {
                let t = Float(k) / Float(steps) * 2 - 1, x = t * (w + eave + over), y = lerp(ridge, tall - 0.35, abs(t)) - round * pow(1 - abs(t), 4)
                return V3(x, y + lift * (1 - 0.35 * pow(abs(t), 6)), z)
            }
            let z = l + eave + over
            for k in 0..<steps {
                let a = p(k, -z), b = p(k + 1, -z), q = p(k, z), r = p(k + 1, z), drop = V3(0, -lift - 0.06, 0)
                m.triangle(a, q, b, c, c, c); m.triangle(b, q, r, c, c, c)
                for (u, v) in [(b, a), (q, r)] { m.triangle(u, v, u + drop, c, c, c); m.triangle(v, v + drop, u + drop, c, c, c) }
                m.triangle(a + drop, b + drop, q + drop, dark, dark, dark); m.triangle(b + drop, r + drop, q + drop, dark, dark, dark)
            }
            for (k, s) in [(0, Float(-1)), (steps, 1)] { let a = p(k, -z), q = p(k, z), d = V3(0, -lift, 0); if s < 0 { m.triangle(a, a + d, q, c, c, c); m.triangle(q, a + d, q + d, c, c, c) } else { m.triangle(a, q, a + d, c, c, c); m.triangle(q, q + d, a + d, c, c, c) } }
        }
        roof(0.10, 0, V4(0.20, 0.11, 0.06, 0), 0); roof(0.48, 0.06, snow, 0.12)
        m.box(V3(0.8, 2.8, -1.5), V3(1.5, 4.7, -0.8), V4(0.36, 0.33, 0.33, 0.3)); m.box(V3(0.72, 4.7, -1.58), V3(1.58, 4.95, -0.72), snow)
        func pane(_ lo: V3, _ hi: V3) { let from = m.vertices.count; m.box(lo, hi, glow); for i in from..<m.vertices.count { m.vertices[i].extra.w = 255 } }
        for s in [Float(-1), 1] {
            for z in [Float(-1.3), 1.3] {
                pane(V3(s > 0 ? w + 0.17 : -w - 0.21, 0.85, z - 0.45), V3(s > 0 ? w + 0.21 : -w - 0.17, 1.65, z + 0.45))
                m.box(V3(s > 0 ? w + 0.12 : -w - 0.27, 0.72, z - 0.58), V3(s > 0 ? w + 0.27 : -w - 0.12, 0.84, z + 0.58), snow)
                m.box(V3(s > 0 ? w + 0.18 : -w - 0.25, 0.85, z - 0.04), V3(s > 0 ? w + 0.25 : -w - 0.18, 1.65, z + 0.04), dark)
            }
            pane(V3(s > 0 ? -1.6 : 0.7, 0.85, s > 0 ? l + 0.17 : -l - 0.21), V3(s > 0 ? -0.7 : 1.6, 1.65, s > 0 ? l + 0.21 : -l - 0.17))
        }
        for s in [Float(-1), 1] { m.box(V3(-0.5, -0.4, s > 0 ? l + 0.12 : -l - 0.24), V3(0.5, 1.75, s > 0 ? l + 0.24 : -l - 0.12), V4(0.62, 0.13, 0.09, 0)) }
        return m
    }

    static func snowman(cell: Float) -> MeshData {
        let coal = V3(0.03, 0.03, 0.04), carrot = V3(1, 0.38, 0.06), scarf = V3(0.08, 0.45, 0.62), wood = V3(0.20, 0.11, 0.06)
        func snow(_ p: V3) -> Float { SDF.blend(SDF.blend(simd_length(p - V3(0, 0.42, 0)) - 0.56, simd_length(p - V3(0, 1.10, 0)) - 0.40, 0.08), simd_length(p - V3(0, 1.60, 0)) - 0.28, 0.06) }
        func nose(_ p: V3) -> Float { SDF.capsule(p, V3(0, 1.60, -0.24), V3(0, 1.57, -0.56), 0.055, 0.012) }
        func wrap(_ p: V3) -> Float { simd_length(SIMD2(simd_length(SIMD2(p.x, p.z)) - 0.27, (p.y - 1.37) * 0.9)) - 0.075 }
        func arms(_ p: V3) -> Float { SDF.capsule(V3(abs(p.x), p.y, p.z), V3(0.32, 1.16, 0), V3(0.86, 1.48, -0.05), 0.035, 0.022) }
        func hat(_ p: V3) -> Float {
            let r = simd_length(SIMD2(p.x, p.z)), top = max(r - 0.21, abs(p.y - 2.0) - 0.17), brim = max(r - 0.36, abs(p.y - 1.83) - 0.03); return min(top, brim)
        }
        func dots(_ p: V3) -> Float {
            var d = min(simd_length(V3(abs(p.x), p.y, p.z) - V3(0.10, 1.68, -0.245)) - 0.042, simd_length(p - V3(0, 1.20, -0.395)) - 0.042); d = min(d, simd_length(p - V3(0, 1.02, -0.395)) - 0.042); return d
        }
        return SDF.mesh(min: V3(-0.95, -0.2, -0.65), max: V3(0.95, 2.25, 0.62), cell: cell) { p in min(min(min(snow(p), nose(p)), min(wrap(p), arms(p))), min(hat(p), dots(p))) } shade: { p, _ in
            let s = snow(p), e = cell * 0.4
            if hat(p) < min(s, e) { return (V4(abs(p.y - 1.90) < 0.035 ? scarf : coal, 0.5), SIMD4(0, 0, 0, 20)) }
            if nose(p) < min(s, e) { return (V4(carrot, 0), SIMD4(0, 0, 0, 40)) }
            if dots(p) < min(s, e) { return (V4(coal, 0), SIMD4(0, 0, 0, 120)) }
            if wrap(p) < min(s, e) { return (V4(scarf * (sin(atan2(p.x, p.z) * 14) > 0.4 ? 1.6 : 1), 0), SIMD4(0, 0, 0, 8)) }
            if arms(p) < min(s, e) { return (V4(wood, 0.3), SIMD4(0, 0, 0, 8)) }
            return (V4(0.90, 0.93, 0.99, 0), SIMD4(0, 0, 0, 8))
        }
    }

    /// Dry stems poking through the snow beside the run.
    static func shrub() -> MeshData {
        var m = MeshData()
        for i in 0..<11 {
            let a = Float(i) * 2.4, h = Noise.hash(Int32(i), 1, 71), lean = 0.15 + 0.5 * h, foot = V3(cos(a), 0, sin(a)) * 0.05, top = V3(cos(a) * lean, 0.55 + 0.45 * Noise.hash(Int32(i), 2, 71), sin(a) * lean), mid = simd_mix(foot, top, V3(repeating: 0.55)) + V3(0, 0.05, 0)
            let c = V4(simd_mix(V3(0.34, 0.20, 0.12), V3(0.52, 0.37, 0.20), V3(repeating: h)), 0.25)
            limb(&m, foot - V3(0, 0.1, 0), mid, 0.014, 0.010, sides: 3, c); limb(&m, mid, top, 0.010, 0.002, sides: 3, c)
            limb(&m, mid, mid + V3(cos(a + 1), 0.8, sin(a + 1)) * 0.22, 0.007, 0.002, sides: 3, c)
            if i % 2 == 0 { let r: Float = 0.032, red = V4(0.78, 0.06, 0.05, 0.3), up = V3(0, r, 0); for k in 0..<4 { let t = Float(k) * .pi / 2, p = V3(cos(t), 0, sin(t)) * r, q = V3(cos(t + .pi / 2), 0, sin(t + .pi / 2)) * r; m.triangle(top + up, top + q, top + p, red, red, red); m.triangle(top - up, top + p, top + q, red, red, red) } }
        }
        return m
    }
}
