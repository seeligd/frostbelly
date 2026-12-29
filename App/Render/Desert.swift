import Foundation
import simd
import SnowCore

/// Cacti, red rock and oases. `color.a` says how readily sand settles, and `extra.x` picks a pattern drawn by the shader: 1 for adobe, 2 for bedded sandstone.
enum Desert {
    private static let adobe = V4(0.60, 0.36, 0.20, 0.35), stone = V4(0.45, 0.45, 0.45, 0.55), beam = V4(0.22, 0.13, 0.07, 0.2), turquoise = V4(0.05, 0.38, 0.40, 0), green = V3(0.085, 0.215, 0.085), pale = V3(0.235, 0.375, 0.165)
    private static func h(_ a: Int, _ b: Int, _ seed: Int32) -> Float { Overgrown.h(a, b, seed) }

    static func levels(_ look: Obstacle.Look) -> Scenery.Levels {
        func three(_ f: (Int) -> MeshData) -> Scenery.Levels { Scenery.Levels(near: f(0), mid: f(1), far: f(2)) }
        switch look {
        case .fir: return three(saguaro)
        case .spruce: return three(Overgrown.palm)
        case .birch: return three(joshua)
        case .snag: return Scenery.levels(.snag)
        case .boulder, .block, .slab: return Scenery.levels(look)
        case .pillar: return three { hoodoo(cell: [0.07, 0.15, 0.28][$0]) }
        case .cabin: let m = hut(); return Scenery.Levels(near: m, mid: m, far: m)
        case .snowman: return three { camel(cell: [0.036, 0.07, 0.10][$0]) }
        case .spire, .hidden: return Scenery.levels(look)
        }
    }

    // MARK: Plants

    /// A fluted column with a domed top, following some points.
    private static func fluted(_ m: inout MeshData, _ p: [V3], _ r: Float, ribs: Int, dome: Int) {
        let n = ribs * 2; var path = p.map { ($0, Float(1)) }; let end = p[p.count - 1], up = simd_normalize(end - p[p.count - 2])
        for i in 1...dome { let a = Float(i) / Float(dome) * .pi / 2 * 0.96; path.append((end + up * r * 1.15 * sin(a), cos(a))) }
        var last: [(V3, V3, V4)] = []
        for i in path.indices {
            let along = simd_normalize(path[min(i + 1, path.count - 1)].0 - path[max(i - 1, 0)].0), side = simd_normalize(simd_cross(along, abs(along.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0))), over = simd_cross(side, along)
            let cap = i >= p.count ? Float(i - p.count + 1) / Float(dome) : 0
            let ring = (0..<n).map { k -> (V3, V3, V4) in
                let a = Float(k) / Float(n) * 2 * .pi, ridge = k % 2 == 0, d = side * cos(a) + over * sin(a)
                return (path[i].0 + d * r * path[i].1 * (ridge ? 1 : 0.80), simd_normalize(d + along * cap), V4(ridge ? pale : green, 0.10))
            }
            if i > 0 { for k in 0..<n {
                let j = (k + 1) % n, q = [last[k], last[j], ring[j], ring[k]], e = SIMD4<UInt8>(0, 0, 0, 22)
                for t in [[0, 1, 2], [0, 2, 3]] {
                    let (a, b, c) = (q[t[0]], q[t[1]], q[t[2]])
                    if simd_dot(simd_cross(b.0 - a.0, c.0 - a.0), a.1 + b.1 + c.1) > 0 { m.triangle(a.0, b.0, c.0, a.2, b.2, c.2, normals: (a.1, b.1, c.1), extra: (e, e, e)) } else { m.triangle(a.0, c.0, b.0, a.2, c.2, b.2, normals: (a.1, c.1, b.1), extra: (e, e, e)) }
                }
            } }
            last = ring
        }
    }

    /// A chunky saguaro, arms up, with a few flowers on top.
    private static func saguaro(_ l: Int) -> MeshData {
        var m = MeshData(); let ribs = [9, 5, 3][l], dome = [4, 2, 1][l], bend = [6, 3, 2][l]
        fluted(&m, [V3(0, -0.05, 0), V3(0.004, 0.45, 0), V3(0, 0.92, 0)], 0.062, ribs: ribs, dome: dome)
        for (y, a, out, tall, r) in [(Float(0.36), Float(0.3), Float(0.17), Float(0.40), Float(0.043)), (0.47, 3.3, 0.15, 0.27, 0.040), (0.30, 1.9, 0.14, 0.16, 0.036)] {
            let d = V3(cos(a), 0, sin(a)); var p = [V3(0, y, 0)]
            for i in 1...bend { let t = Float(i) / Float(bend) * .pi / 2; p.append(V3(0, y, 0) + d * (0.055 + (out - 0.055) * sin(t)) + V3(0, 0.075 * (1 - cos(t)), 0)) }
            p.append(p[p.count - 1] + V3(0, tall, 0)); fluted(&m, p, r, ribs: max(3, ribs - 2), dome: dome)
            if l == 0 { bloom(&m, p[p.count - 1] + V3(0, r * 1.15, 0), 0.030) }
        }
        if l == 0 { for k in 0..<4 { let a = Float(k) * 1.57; bloom(&m, V3(cos(a) * 0.035, 0.975, sin(a) * 0.035), 0.026) } }
        return m
    }

    private static func bloom(_ m: inout MeshData, _ p: V3, _ r: Float) {
        for k in 0..<6 { let a = Float(k) * 1.047, d = V3(cos(a), 0.7, sin(a)); Overgrown.leaf(&m, p, simd_normalize(d), V3(0, 1, 0), r * 1.3, V4(0.93, 0.32, 0.42, 0), wide: 0.42, both: true) }
        Overgrown.block(&m, p - V3(r, 0, r) * 0.25, p + V3(r * 0.25, r * 0.5, r * 0.25), V4(1, 0.72, 0.12, 0))
    }

    /// A Joshua tree: forked, shaggy limbs, each ending in a ball of spikes.
    private static func joshua(_ l: Int) -> MeshData {
        var m = MeshData(); let sides = [7, 4, 3][l], spikes = [46, 18, 9][l], bark = V4(0.27, 0.185, 0.115, 0.3)
        func tuft(_ c: V3, _ r: Float, _ seed: Int) {
            for i in 0..<spikes {
                let y = 1 - 1.75 * (Float(i) + 0.5) / Float(spikes), a = Float(i) * 2.39996 + Float(seed), s = sqrt(max(0, 1 - y * y)), d = V3(cos(a) * s, y, sin(a) * s), old = y < -0.3
                Overgrown.leaf(&m, c + d * r * 0.15, d, simd_normalize(V3(-d.y * cos(a), s + 0.2, -d.y * sin(a))), r * (0.85 + 0.35 * h(i, seed, 41)), V4(old ? V3(0.36, 0.27, 0.13) : simd_mix(green * 1.1, pale * 1.05, V3(repeating: h(i, seed, 42))), 0), wide: [0.075, 0.12, 0.20][l], both: true)
            }
        }
        let fork = V3(0.02, 0.42, 0); Overgrown.tube(&m, [V3(0, -0.06, 0), V3(-0.015, 0.2, 0.01), fork], 0.050, 0.036, sides: sides, bark)
        for i in 0..<4 {
            let a = Float(i) * 1.57 + 0.5 * h(i, 1, 43), out = 0.13 + 0.07 * h(i, 2, 43), top = 0.66 + 0.18 * h(i, 3, 43), d = V3(cos(a), 0, sin(a)), elbow = fork + d * out + V3(0, 0.08, 0), tip = V3(elbow.x, top, elbow.z) + d * 0.05
            Overgrown.tube(&m, [fork - V3(0, 0.03, 0), elbow, tip], 0.034, 0.024, sides: sides, bark); tuft(tip, 0.135, i)
            if l < 2, i % 2 == 0 { let side = elbow + V3(-d.z, 0.35, d.x) * 0.30; Overgrown.tube(&m, [simd_mix(elbow, tip, V3(repeating: 0.4)), side], 0.024, 0.018, sides: max(3, sides - 2), bark); tuft(side, 0.105, i + 7) }
        }
        return m
    }

    /// Prickly pear with red fruit, in a tuft of dry grass.
    static func pear() -> MeshData {
        var m = MeshData()
        func pad(_ c: V3, _ yaw: Float, _ r: Float, _ lean: Float) {
            let side = V3(cos(yaw), 0, sin(yaw)), up = simd_normalize(V3(-sin(yaw) * lean, 1, cos(yaw) * lean)), n = simd_cross(side, up), k = 9, e = SIMD4<UInt8>(0, 0, 0, 20)
            for s in [Float(-1), 1] { for i in 0..<k {
                func p(_ i: Int) -> V3 { let a = Float(i) / Float(k) * 2 * .pi; return c + (side * cos(a) * 0.78 + up * sin(a)) * r }
                let a = p(i), b = p(i + 1), mid = c + n * s * r * 0.17, na = simd_normalize((a - c) + n * s * r * 0.5), nb = simd_normalize((b - c) + n * s * r * 0.5), rim = V4(pale * 1.05, 0.1), mild = V4(green * 1.35, 0.1)
                if simd_dot(simd_cross(a - mid, b - mid), n * s) > 0 { m.triangle(mid, a, b, mild, rim, rim, normals: (n * s, na, nb), extra: (e, e, e)) } else { m.triangle(mid, b, a, mild, rim, rim, normals: (n * s, nb, na), extra: (e, e, e)) }
            } }
            for i in 0..<3 where r > 0.14 { let a = 0.9 + Float(i) * 0.65, q = c + (side * cos(a) * 0.78 + up * sin(a)) * r; Overgrown.block(&m, q - V3(0.022, 0.01, 0.022), q + V3(0.022, 0.065, 0.022), V4(0.72, 0.07, 0.16, 0), gloss: 60) }
        }
        pad(V3(0, 0.20, 0), 0.2, 0.23, 0.1); pad(V3(0.17, 0.50, 0.03), 0.6, 0.18, -0.25); pad(V3(-0.17, 0.48, -0.02), -0.3, 0.19, 0.3); pad(V3(0.02, 0.62, 0), 0.1, 0.16, 0.1); pad(V3(0.20, 0.15, 0.22), 1.2, 0.17, 0.3); pad(V3(0.28, 0.40, 0.26), 0.9, 0.13, 0.1)
        for i in 0..<9 { let a = Float(i) * 2.4, r = 0.30 + 0.12 * h(i, 1, 44), d = V3(cos(a), 0, sin(a)); Overgrown.leaf(&m, d * r, simd_normalize(d * 0.5 + V3(0, 1, 0)), d, 0.28 + 0.20 * h(i, 2, 44), V4(0.58, 0.42, 0.18, 0), sway: 0.4, wide: 0.07, both: true) }
        return m
    }

    // MARK: Rocks

    /// A mushroom of soft rock under a harder cap. The course's colours and beds come from the shader.
    private static func hoodoo(cell: Float) -> MeshData {
        SDF.mesh(min: V3(-1.15, -0.8, -1.15), max: V3(1.15, 2.75, 1.15), cell: cell) { p in
            let y = p.y, bulge = 0.09 * sin(y * 7.5) + 0.05 * sin(y * 15 + 1), r = y > 1.75 ? 0.92 - 0.55 * pow(max(0, y - 1.95) / 0.65, 2) : 0.86 - 0.42 * smoothstep(-0.2, 1.45, y) + 0.30 * smoothstep(1.52, 1.75, y) + bulge
            let a = simd_length(SIMD2(p.x * 1.04, p.z * 0.94)) - r; return max(a * 0.7, y - 2.55) + Noise.fbm(p.x * 2.2 + y, p.z * 2.2 - y, octaves: 3, seed: 47) * 0.22
        } shade: { p, _ in (V4(V3(repeating: 0.5 * (0.8 + 0.4 * Noise.value(p.x * 5, p.y * 8 + p.z * 5, 4))), 0.7), SIMD4(0, 0, 0, 30)) }
    }

    /// Balanced stones, one unit tall, for the feet of arches and places where the snowy courses have ice spires.
    static func cairn() -> MeshData {
        let stones: [(V3, V3)] = [(V3(0, 0.08, 0), V3(0.25, 0.17, 0.24)), (V3(0.02, 0.33, -0.01), V3(0.20, 0.12, 0.19)), (V3(-0.02, 0.53, 0.01), V3(0.165, 0.115, 0.15)), (V3(0.02, 0.72, 0), V3(0.125, 0.09, 0.12)), (V3(0, 0.88, 0), V3(0.085, 0.085, 0.08))]
        return SDF.mesh(min: V3(-0.32, -0.12, -0.32), max: V3(0.32, 1.02, 0.32), cell: 0.03) { p in
            stones.map { SDF.ellipsoid(p - $0.0, $0.1) }.min()! + Noise.fbm(p.x * 9 + p.y * 3, p.z * 9, octaves: 2, seed: 48) * 0.03
        } shade: { _, _ in (stone, SIMD4(2, 0, 0, 20)) }
    }

    /// A natural arch, thick at the feet and thin at the top.
    private static func arch(_ course: Course, _ d: Float, _ m: inout MeshData) {
        let w = course.halfWidth(d) * 0.88 + 1.4, cx = course.center(d), l = course.surface(x: cx - w, z: -d).height, r = course.surface(x: cx + w, z: -d).height, steps = 20, sides = 12, tall = 10.5 + 2 * h(Int(d), 1, 49)
        func middle(_ i: Int) -> V3 { let t = Float(i) / Float(steps), a = t * .pi; return V3(cx - cos(a) * w * (1 + 0.05 * sin(a * 3 + d)), lerp(l, r, t) - 1.5 + pow(sin(a), 0.8) * tall, -d + 0.9 * sin(a * 2 + d)) }
        var last: [V3] = []
        for i in 0...steps {
            let c = middle(i), t = simd_normalize(middle(min(steps, i + 1)) - middle(max(0, i - 1))), b = V3(0, 0, 1), n = simd_normalize(simd_cross(t, b)), foot = pow(abs(Float(i) / Float(steps) * 2 - 1), 2.2)
            let ring = (0..<sides).map { k -> V3 in let a = Float(k) / Float(sides) * 2 * .pi, rough = 0.84 + 0.38 * Noise.value(Float(i) * 0.55, Float(k % sides) * 0.9 + d, 50); return c + (n * cos(a) * (0.85 + 1.0 * foot) + b * sin(a) * (1.25 + 1.5 * foot)) * rough }
            if i > 0 { let mid = (c + middle(i - 1)) / 2; for k in 0..<sides {
                let p = [last[k], last[(k + 1) % sides], ring[(k + 1) % sides], ring[k]]; Overgrown.quad(&m, p, simd_normalize((p[0] + p[1] + p[2] + p[3]) / 4 - mid), V4(stone.xyz * (0.85 + 0.3 * h(i, k, 51)), 0.7), material: 2)
            } }
            last = ring
        }
    }

    /// A flat-topped tower of rock with a skirt of rubble. `size` is the half width of its top.
    private static func butte(_ m: inout MeshData, _ at: V3, _ size: V3, seed: Int32, sides: Int = 14) {
        let profile: [(y: Float, r: Float)] = [(0, 1.85), (0.22, 1.42), (0.34, 1.16), (0.36, 1.05), (0.60, 1.0), (0.62, 0.93), (0.80, 0.95), (0.82, 0.88), (0.985, 0.86), (1, 0.80)]
        func p(_ i: Int, _ k: Int) -> V3 {
            let a = Float(k % sides) / Float(sides) * 2 * .pi, rough = 0.80 + 0.42 * Noise.value(Float(k % sides) * 0.83, Float(seed) * 0.7, 52) + 0.10 * h(k % sides, i / 2, seed); return at + V3(cos(a) * size.x * profile[i].r * rough, profile[i].y * size.y, sin(a) * size.z * profile[i].r * rough)
        }
        for i in 1..<profile.count { for k in 0..<sides {
            let q = [p(i - 1, k), p(i - 1, k + 1), p(i, k + 1), p(i, k)], a = (Float(k) + 0.5) / Float(sides) * 2 * .pi, n = simd_normalize(simd_cross(q[1] - q[0], q[3] - q[0])), out = V3(cos(a), 0.2, sin(a)), v = 0.88 + 0.24 * h(k, i, seed + 3)
            Overgrown.quad(&m, q, simd_dot(n, out) < 0 ? -n : n, V4(stone.xyz * v, 0.8), material: 2)
        } }
        let top = at + V3(0, size.y, 0); for k in 0..<sides { m.triangle(top, p(profile.count - 1, k + 1), p(profile.count - 1, k), V4(stone.xyz, 1), V4(stone.xyz, 1), V4(stone.xyz, 1)) }
    }

    /// Buttes standing about beside the valley.
    static func buttes(_ course: Course) -> MeshData {
        var m = MeshData()
        for i in 0..<Int((course.length + 130) / 62) { for s in [Float(-1), 1] {
            let k = i * 2 + (s > 0 ? 1 : 0), d = Float(i) * 62 + 40 * h(k, 1, 57), x = course.center(d) + s * (78 + 34 * h(k, 2, 57)), w = 9 + 13 * h(k, 3, 57), l = 9 + 14 * h(k, 4, 57)
            guard h(k, 5, 57) < 0.72, abs(x) < 122, course.outside(x: x - s * w * 1.4, d: d) > 12 else { continue }
            butte(&m, V3(x, course.surface(x: x, z: -d).height - 12, -d), V3(w, 34 + 46 * pow(h(k, 6, 57), 1.5), l), seed: Int32(k) + 60)
        } }
        return m
    }

    /// Mesas on the horizon.
    static func skyline() -> MeshData {
        var m = MeshData()
        for i in 0..<46 {
            let a = Float(i) * 2.39996 + 0.3, r = 1000 + 900 * h(i, 1, 58), wide = 60 + 230 * pow(h(i, 2, 58), 2), tall = 360 + 230 * h(i, 3, 58)
            butte(&m, V3(sin(a) * r, -330, -cos(a) * r), V3(wide, tall, wide * (0.6 + 0.6 * h(i, 4, 58))), seed: Int32(i) + 200, sides: wide > 120 ? 26 : 16)
        }
        // Low hills behind them, so the horizon is never empty.
        for i in 0..<30 { let a = Float(i) / 30 * 2 * .pi + 0.1 * h(i, 5, 58); butte(&m, V3(sin(a) * 2050, -330, -cos(a) * 2050), V3(300, 340 + 90 * h(i, 6, 58), 160), seed: Int32(i) + 300, sides: 18) }
        return m
    }

    // MARK: People and animals

    /// Two storeys of adobe with log beams, a ladder and a blue door.
    private static func hut() -> MeshData {
        var m = MeshData(); let B = Overgrown.block
        B(&m, V3(-2.4, -1.3, -2.8), V3(2.4, 2.4, 2.8), adobe, 1, 6); B(&m, V3(-2.5, 2.4, -2.9), V3(2.5, 2.75, -2.6), adobe, 1, 6); B(&m, V3(-2.5, 2.4, 2.6), V3(2.5, 2.75, 2.9), adobe, 1, 6); B(&m, V3(-2.5, 2.4, -2.9), V3(-2.2, 2.75, 2.9), adobe, 1, 6); B(&m, V3(2.2, 2.4, -2.9), V3(2.5, 2.75, 2.9), adobe, 1, 6)
        B(&m, V3(-2.2, 2.4, -2.6), V3(0.9, 4.3, 0.9), adobe, 1, 6); B(&m, V3(-2.3, 4.3, -2.7), V3(1.0, 4.6, 1.0), adobe, 1, 6)
        for i in 0..<6 { let z = -2.3 + Float(i) * 0.92; for s in [Float(-1), 1] { Overgrown.tube(&m, [V3(s * 2.3, 2.05, z), V3(s * 2.95, 2.05, z)], 0.10, 0.10, sides: 6, beam) } }
        for i in 0..<4 { let x = -1.8 + Float(i) * 0.8; Overgrown.tube(&m, [V3(x, 3.95, 0.8), V3(x, 3.95, 1.45)], 0.09, 0.09, sides: 6, beam) }
        for s in [Float(-1), 1] {
            let z = s * 2.8, o = s * 0.06; B(&m, V3(-0.6, -0.4, min(z, z + o)), V3(0.6, 1.75, max(z, z + o)), turquoise, 0, 20); B(&m, V3(-0.8, 1.75, min(z, z + o * 2)), V3(0.8, 1.95, max(z, z + o * 2)), beam, 0, 8)
            for x in [Float(-1.6), 1.6] { B(&m, V3(x - 0.32, 0.9, min(z, z + o)), V3(x + 0.32, 1.55, max(z, z + o)), V4(1, 0.60, 0.22, 0), 0, 255); B(&m, V3(x - 0.42, 0.78, min(z, z + o * 2)), V3(x + 0.42, 0.9, max(z, z + o * 2)), beam, 0, 8) }
            let q = s * 2.4, e = s * 0.06; for z in [Float(-1.4), 1.2] { B(&m, V3(min(q, q + e), 0.9, z - 0.32), V3(max(q, q + e), 1.55, z + 0.32), V4(1, 0.60, 0.22, 0), 0, 255) }
        }
        for s in [Float(-0.28), 0.28] { Overgrown.tube(&m, [V3(1.7 + s, -0.6, 3.7), V3(1.7 + s, 3.4, 2.7)], 0.05, 0.05, sides: 5, beam) }
        for i in 0..<8 { let t = Float(i) / 8 + 0.06, p = simd_mix(V3(1.7, -0.6, 3.7), V3(1.7, 3.4, 2.7), V3(repeating: t)); Overgrown.tube(&m, [p - V3(0.32, 0, 0), p + V3(0.32, 0, 0)], 0.035, 0.035, sides: 4, beam) }
        for (x, z, r) in [(Float(-1.9), Float(3.4), Float(0.34)), (-1.2, 3.6, 0.24)] { ball(&m, V3(x, r * 0.8 - 0.1, z), V3(r, r * 1.05, r), V4(0.52, 0.20, 0.10, 0.1)); Overgrown.tube(&m, [V3(x, r * 1.6 - 0.1, z), V3(x, r * 2.1 - 0.1, z)], r * 0.45, r * 0.6, sides: 9, V4(0.52, 0.20, 0.10, 0.1)) }
        return m
    }

    /// A smooth ball or egg.
    static func ball(_ into: inout MeshData, _ c: V3, _ r: V3, _ color: V4, rows: Int = 6, around: Int = 10, gloss: UInt8 = 12, sway: UInt8 = 0, top: V3? = nil) {
        func n(_ i: Int, _ j: Int) -> V3 { let a = Float(i % around) / Float(around) * 2 * .pi, b = Float(j) / Float(rows) * .pi; return V3(cos(a) * sin(b), cos(b), sin(a) * sin(b)) }
        func tone(_ d: V3) -> V4 { top.map { V4(simd_mix(color.xyz, $0, V3(repeating: smoothstep(-0.4, 0.9, d.y))), color.w) } ?? color }
        let e = SIMD4<UInt8>(0, sway, 0, gloss); var m = MeshData()
        for j in 0..<rows { for i in 0..<around {
            let q = [n(i, j), n(i + 1, j), n(i + 1, j + 1), n(i, j + 1)]
            for t in [[0, 2, 1], [0, 3, 2]] where !(j == 0 && t[2] == 1) && !(j == rows - 1 && t[1] == 3) { let (a, b, d) = (q[t[0]], q[t[1]], q[t[2]]); m.triangle(c + a * r, c + b * r, c + d * r, tone(a), tone(b), tone(d), normals: (a, b, d), extra: (e, e, e)) }
        } }
        m.orient(); into.append(m)
    }

    /// A placid camel under a striped blanket.
    private static func camel(cell: Float) -> MeshData {
        let head = V3(0, 1.88, -1.02), fur = V3(0.62, 0.39, 0.19), dark = V3(0.36, 0.20, 0.09), cream = V3(0.84, 0.70, 0.50), ink = V3(0.02, 0.016, 0.014)
        func body(_ p: V3) -> Float {
            let q = V3(abs(p.x), p.y, p.z); var d = SDF.ellipsoid(p - V3(0, 1.14, 0), V3(0.31, 0.33, 0.62))
            d = SDF.blend(d, SDF.ellipsoid(p - V3(0, 1.52, 0.05), V3(0.19, 0.27, 0.28)), 0.12)
            d = SDF.blend(d, SDF.capsule(p, V3(0, 1.08, -0.50), V3(0, 1.10, -0.82), 0.17, 0.125), 0.10); d = SDF.blend(d, SDF.capsule(p, V3(0, 1.10, -0.82), head + V3(0, 0, 0.08), 0.125, 0.095), 0.06)
            d = SDF.blend(d, SDF.capsule(p, head, head + V3(0, -0.07, -0.27), 0.135, 0.100), 0.05); d = SDF.blend(d, SDF.capsule(q, head + V3(0.09, 0.10, 0.05), head + V3(0.15, 0.20, 0.07), 0.034, 0.024), 0.02)
            for z in [Float(-0.42), 0.42] {
                d = SDF.blend(d, SDF.capsule(q, V3(0.17, 0.98, z), V3(0.18, 0.50, z), 0.115, 0.060), 0.07); d = SDF.blend(d, SDF.capsule(q, V3(0.18, 0.50, z), V3(0.18, 0.07, z), 0.066, 0.056), 0.03); d = SDF.blend(d, SDF.ellipsoid(q - V3(0.18, 0.03, z - 0.03), V3(0.095, 0.06, 0.115)), 0.03)
            }
            return SDF.blend(d, SDF.capsule(p, V3(0, 1.20, 0.60), V3(0, 0.72, 0.74), 0.035, 0.028), 0.04)
        }
        return SDF.mesh(min: V3(-0.45, -0.1, -1.50), max: V3(0.45, 2.20, 0.85), cell: cell, field: body) { p, n in
            let q = V3(abs(p.x), p.y, p.z), eye = head + V3(0.115, 0.055, -0.07)
            if simd_length(q - eye - V3(0.02, 0.018, -0.022)) < 0.018 { return (V4(1, 1, 1, 0), SIMD4(0, 0, 0, 200)) }
            if simd_length(q - eye) < 0.050 { return (V4(ink, 0), SIMD4(0, 0, 0, 220)) }; if simd_length(q - eye) < 0.066 { return (V4(cream, 0), SIMD4(0, 0, 0, 40)) }
            if simd_length(q - head - V3(0.04, -0.02, -0.355)) < 0.024 { return (V4(ink, 0), SIMD4(0, 0, 0, 40)) }
            if abs(p.z - 0.05) < 0.36, p.y > 1.02, simd_length(SIMD2(p.x, (p.y - 1.14) * 0.9)) > 0.20 {      // the blanket
                if p.y < 1.07 || abs(abs(p.z - 0.05) - 0.33) < 0.03 { return (V4(0.95, 0.68, 0.16, 0), SIMD4(0, 0, 0, 10)) }
                let s = Int(((p.z - 0.05) * 9 + 20).rounded(.down)) % 3; return (V4(s == 0 ? V3(0.62, 0.06, 0.07) : s == 1 ? turquoise.xyz : V3(0.70, 0.12, 0.09), 0), SIMD4(0, 0, 0, 10))
            }
            var c = simd_mix(fur, cream, V3(repeating: smoothstep(0.1, -0.8, n.y) * 0.5)); c = simd_mix(c, dark, V3(repeating: max(smoothstep(0.12, 0.04, p.y), max(smoothstep(1.62, 1.78, p.y) * (p.z > -0.4 ? 0.8 : 0), p.z > 0.70 && p.y < 0.85 ? 0.8 : 0))))
            return (V4(c, 0), SIMD4(0, 0, 0, 12))
        }
    }

    /// A pueblo beside the run: rooms stacked in steps down the hill, with beams, ladders and small blue windows.
    private static func pueblo(_ course: Course, _ r: Ruin, _ m: inout MeshData) {
        let x = course.front(r), bay: Float = 4, s = r.side, B = Overgrown.block, seed = Int32(r.d)
        func wall(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, _ c: V4, _ mat: UInt8 = 1, _ gloss: UInt8 = 6) { B(&m, V3(min(x0, x1), y0, min(z0, z1)), V3(max(x0, x1), y1, max(z0, z1)), c, mat, gloss) }
        for b in 0..<Int(r.length / bay) {
            let d = r.d + (Float(b) + 0.5) * bay, base = course.surface(x: x, z: -d - bay / 2).height - 0.4, floors = max(1, r.floors - Int(h(b, 3, seed) * 2.2)), tone = V4(adobe.xyz * (0.84 + 0.34 * h(b, 4, seed)), adobe.w)
            wall(x, x + s * Ruin.depth, base - 6, base, -d - bay / 2, -d + bay / 2, tone)
            for f in 0..<floors {
                let tall: Float = 3.0, back = Float(f) * 1.5, y = base + Float(f) * tall, x0 = x + s * back, tight = Float(f) * 0.12, z0 = -d - bay / 2 + tight, z1 = -d + bay / 2 - tight
                wall(x0, x + s * Ruin.depth, y, y + tall, z0, z1, tone); wall(x0 - s * 0.10, x0 + s * 0.32, y + tall, y + tall + 0.38, z0 - 0.05, z1 + 0.05, tone)       // rooms, each with a low parapet
                for k in 0..<4 { let z = z0 + 0.5 + Float(k) * (z1 - z0 - 1) / 3; Overgrown.tube(&m, [V3(x0 + s * 0.2, y + tall - 0.42, z), V3(x0 - s * 0.62, y + tall - 0.42, z)], 0.10, 0.10, sides: 5, beam) }
                let lit = h(b, 10 + f, seed) < 0.45, o = -s * 0.05
                if f == 0, b % 2 == 0 { wall(x0, x0 + o, y + 0.2, y + 2.05, -d - 0.55, -d + 0.55, turquoise, 0, 20); wall(x0, x0 + o * 2, y + 2.05, y + 2.25, -d - 0.75, -d + 0.75, beam, 0, 8) }
                else { wall(x0, x0 + o, y + 1.0, y + 1.75, -d - 0.38, -d + 0.38, lit ? V4(1, 0.60, 0.22, 0) : V4(0.03, 0.02, 0.02, 0), 0, lit ? 255 : 20); wall(x0, x0 + o * 2, y + 0.86, y + 1.0, -d - 0.5, -d + 0.5, beam, 0, 8) }
                if f + 1 < floors, h(b, 20 + f, seed) < 0.6 {
                    let z = -d + 1.2, foot = V3(x0 + s * 0.3, y + tall - 0.1, z), top = V3(x0 + s * 1.45, y + tall * 2 + 0.7, z)
                    for q in [Float(-0.26), 0.26] { Overgrown.tube(&m, [foot + V3(0, 0, q), top + V3(0, 0, q)], 0.045, 0.045, sides: 4, beam) }
                    for i in 1..<8 { let p = simd_mix(foot, top, V3(repeating: Float(i) / 8)); Overgrown.tube(&m, [p - V3(0, 0, 0.3), p + V3(0, 0, 0.3)], 0.032, 0.032, sides: 3, beam) }
                }
            }
        }
    }

    /// Reeds and grass around each pool, thickest where the bank is gentle.
    private static func reeds(_ course: Course, _ m: inout MeshData) {
        let fern = Overgrown.fern(), pools = course.spec.ice.map { ($0, 0) } + course.spec.branches.enumerated().flatMap { i, b in b.ice.map { ($0, i + 1) } }
        for (n, (p, lane)) in pools.enumerated() { let count = Int((p.radiusD + p.radiusU) * 1.5); for i in 0..<count {
            let a = Float(i) / Float(count) * 2 * .pi, d = p.d + cos(a) * p.radiusD, x0 = (course.lane(lane, d)?.x ?? course.center(d)) + p.u; var out: Float = 0.5
            while out < 1.6, course.iciness(x: x0 + sin(a) * p.radiusU * out, z: -(p.d + cos(a) * p.radiusD * out)) > 0.15 { out += 0.05 }        // walk out to the bank
            guard h(i, n, 53) < 0.72 else { continue }; let at = V3(x0 + sin(a) * (p.radiusU * out + 0.3), 0, -(p.d + cos(a) * (p.radiusD * out + 0.3))), size = 0.75 + 0.7 * h(i, n, 54)
            m.append(Overgrown.placed(fern, at: at + V3(0, course.surface(x: at.x, z: at.z).height - 0.05, 0), yaw: a * 5, size: size))
        } }
    }

    static func build(_ course: Course) -> MeshData {
        var m = MeshData(); let spec = course.spec
        for d in course.decks { Overgrown.bridge(d, &m, vines: false) }
        for p in course.pits where p.bridge == nil { Structures.warn(course, p, &m) }
        for a in spec.arches { arch(course, a, &m) }
        for r in spec.ruins { pueblo(course, r, &m) }
        for t in spec.tunnels { Structures.tube(course, t, &m, colors: (V3(0.24, 0.105, 0.050), V3(0.50, 0.25, 0.12), V3(0.66, 0.42, 0.24)), gloss: 14) }
        for f in course.forks { Structures.sign(course, f.branch, V3(f.x, course.surface(x: f.x, z: -f.d).height, -f.d), &m) }
        reeds(course, &m)
        return m
    }
}
