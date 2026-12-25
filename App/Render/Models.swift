import Foundation
import simd
import SnowCore

/// Matches `MeshVertex` in Shaders.metal (32 bytes).
struct MeshVertex {
    var px: Float, py: Float, pz: Float
    var nx: Float, ny: Float, nz: Float
    var color: SIMD4<UInt8>
    var extra: SIMD4<UInt8>       // boneA, boneB (or sway), weight of B, gloss
    init(_ p: V3, _ n: V3, _ c: V4, extra: SIMD4<UInt8> = .zero) {
        px = p.x; py = p.y; pz = p.z; nx = n.x; ny = n.y; nz = n.z
        color = SIMD4<UInt8>(clamping: SIMD4<Int32>((simd_clamp(c, V4(repeating: 0), V4(repeating: 1)) * 255).rounded(.toNearestOrEven)))
        self.extra = extra
    }
    var position: V3 { V3(px, py, pz) }
    var normal: V3 { V3(nx, ny, nz) }
}

struct MeshData {
    var vertices: [MeshVertex] = [], indices: [UInt32] = []

    mutating func append(_ m: MeshData) {
        let base = UInt32(vertices.count)
        vertices += m.vertices; indices += m.indices.map { $0 + base }
    }

    mutating func triangle(_ a: V3, _ b: V3, _ c: V3, _ ca: V4, _ cb: V4, _ cc: V4, normals: (V3, V3, V3)? = nil,
                           extra: (SIMD4<UInt8>, SIMD4<UInt8>, SIMD4<UInt8>) = (.zero, .zero, .zero)) {
        let n = simd_normalize(simd_cross(b - a, c - a)), i = UInt32(vertices.count)
        vertices += [MeshVertex(a, normals?.0 ?? n, ca, extra: extra.0), MeshVertex(b, normals?.1 ?? n, cb, extra: extra.1),
                     MeshVertex(c, normals?.2 ?? n, cc, extra: extra.2)]
        indices += [i, i + 1, i + 2]
    }

    mutating func box(_ lo: V3, _ hi: V3, _ color: V4) {
        for axis in 0..<3 {
            for s in [Float(-1), 1] {
                var n = V3.zero; n[axis] = s
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                func corner(_ a: Float, _ b: Float) -> V3 {
                    var p = V3.zero; p[axis] = s > 0 ? hi[axis] : lo[axis]
                    p[u] = a > 0 ? hi[u] : lo[u]; p[v] = b > 0 ? hi[v] : lo[v]; return p
                }
                let i = UInt32(vertices.count)
                for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] { vertices.append(MeshVertex(corner(a, b), n, color)) }
                indices += s > 0 ? [i, i + 1, i + 2, i, i + 2, i + 3] : [i, i + 2, i + 1, i, i + 3, i + 2]
            }
        }
    }

    /// Turns every triangle counter-clockwise as seen from outside, judged by its vertex normals.
    mutating func orient() {
        for t in stride(from: 0, to: indices.count, by: 3) {
            let a = vertices[Int(indices[t])], b = vertices[Int(indices[t + 1])], c = vertices[Int(indices[t + 2])]
            if simd_dot(simd_cross(b.position - a.position, c.position - a.position), a.normal + b.normal + c.normal) < 0 {
                indices.swapAt(t + 1, t + 2)
            }
        }
    }
}

// MARK: Sculpting with distance fields

enum SDF {
    @inline(__always) static func ellipsoid(_ p: V3, _ r: V3) -> Float {
        let k0 = simd_length(p / r), k1 = simd_length(p / (r * r))
        return k1 < 1e-6 ? -min(r.x, min(r.y, r.z)) : k0 * (k0 - 1) / k1
    }
    @inline(__always) static func capsule(_ p: V3, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> Float {
        let ab = b - a, t = clamp(simd_dot(p - a, ab) / simd_dot(ab, ab), 0, 1)
        return simd_length(p - a - ab * t) - lerp(ra, rb, t)
    }
    @inline(__always) static func blend(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    /// Surface-nets mesher: smooth, organic models from a formula.
    static func mesh(min lo: V3, max hi: V3, cell: Float, field: @escaping (V3) -> Float,
                     shade: (V3, V3) -> (V4, SIMD4<UInt8>)) -> MeshData {
        let n = SIMD3<Int>(Int((hi.x - lo.x) / cell) + 2, Int((hi.y - lo.y) / cell) + 2, Int((hi.z - lo.z) / cell) + 2)
        var values = [Float](repeating: 0, count: n.x * n.y * n.z)
        values.withUnsafeMutableBufferPointer { v in
            nonisolated(unsafe) let v = v, field = field
            DispatchQueue.concurrentPerform(iterations: n.z) { z in
                for y in 0..<n.y { for x in 0..<n.x {
                    v[(z * n.y + y) * n.x + x] = field(lo + V3(Float(x), Float(y), Float(z)) * cell)
                } }
            }
        }
        func at(_ x: Int, _ y: Int, _ z: Int) -> Float { values[(z * n.y + y) * n.x + x] }
        var ids = [Int32](repeating: -1, count: values.count)
        var out = MeshData()
        let corners = (0..<8).map { SIMD3<Int>($0 & 1, ($0 >> 1) & 1, $0 >> 2) }
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        for z in 0..<(n.z - 1) { for y in 0..<(n.y - 1) { for x in 0..<(n.x - 1) {
            let v = corners.map { at(x + $0.x, y + $0.y, z + $0.z) }
            let inside = v.reduce(0) { $0 + ($1 < 0 ? 1 : 0) }
            if inside == 0 || inside == 8 { continue }
            var sum = V3.zero, count: Float = 0
            for (a, b) in edges where (v[a] < 0) != (v[b] < 0) {
                let t = v[a] / (v[a] - v[b])
                sum += V3(corners[a]) + (V3(corners[b]) - V3(corners[a])) * t; count += 1
            }
            let p = lo + (V3(Float(x), Float(y), Float(z)) + sum / count) * cell, e = cell * 0.5
            let g = V3(field(p + V3(e, 0, 0)) - field(p - V3(e, 0, 0)), field(p + V3(0, e, 0)) - field(p - V3(0, e, 0)),
                       field(p + V3(0, 0, e)) - field(p - V3(0, 0, e)))
            let normal = simd_length(g) > 1e-7 ? simd_normalize(g) : V3(0, 1, 0), s = shade(p, normal)
            ids[(z * n.y + y) * n.x + x] = Int32(out.vertices.count)
            out.vertices.append(MeshVertex(p, normal, s.0, extra: s.1))
        } } }
        func id(_ x: Int, _ y: Int, _ z: Int) -> Int32 { ids[(z * n.y + y) * n.x + x] }
        for z in 1..<(n.z - 1) { for y in 1..<(n.y - 1) { for x in 1..<(n.x - 1) {
            let s = at(x, y, z) < 0
            for (other, q) in [
                (at(x + 1, y, z), [id(x, y, z), id(x, y - 1, z), id(x, y - 1, z - 1), id(x, y, z - 1)]),
                (at(x, y + 1, z), [id(x, y, z), id(x - 1, y, z), id(x - 1, y, z - 1), id(x, y, z - 1)]),
                (at(x, y, z + 1), [id(x, y, z), id(x - 1, y, z), id(x - 1, y - 1, z), id(x, y - 1, z)]),
            ] where (other < 0) != s && !q.contains(-1) {
                out.indices += [0, 1, 2, 0, 2, 3].map { UInt32(q[$0]) }
            }
        } } }
        out.orient()
        return out
    }
}

private extension V3 { init(_ i: SIMD3<Int>) { self.init(Float(i.x), Float(i.y), Float(i.z)) } }

enum Models {
    static func rgb(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 0) -> V4 { V4(r, g, b, a) }

    /// Unit-height pine with snow-laden, drooping boughs.
    static func pine(tiers: Int, points: Int, seed: Int32) -> MeshData {
        var m = MeshData()
        let bark = rgb(0.16, 0.09, 0.06, 0.4)
        for i in 0..<5 {
            let a = Float(i) / 5 * 2 * .pi, b = Float(i + 1) / 5 * 2 * .pi, r: Float = 0.022
            let p = V3(cos(a) * r, -0.06, sin(a) * r), q = V3(cos(b) * r, -0.06, sin(b) * r), t = V3(0, 0.55, 0)
            m.triangle(p, t, q, bark, bark, bark, normals: (simd_normalize(V3(p.x, 0, p.z)), V3(0, 1, 0), simd_normalize(V3(q.x, 0, q.z))))
        }
        for t in 0..<tiers {
            let f = Float(t) / Float(tiers), y = 0.10 + 0.80 * f
            let radius = 0.235 * pow(1 - f, 0.85) + 0.03
            let top = V3(0, min(1, y + 0.30 * (1 - f * 0.45)), 0), n = points * 2
            let twist = Noise.hash(Int32(t), 3, seed) * 6.28
            var ring: [V3] = [], normals: [V3] = []
            for i in 0..<n {
                let tip = i % 2 == 0, h = Noise.hash(Int32(i), Int32(t), seed)
                let r = radius * (tip ? 0.92 + 0.26 * h : 0.60 + 0.08 * h), a = twist + (Float(i) + (h - 0.5) * 0.5) / Float(n) * 2 * .pi
                ring.append(V3(cos(a) * r, y - (tip ? 0.050 + 0.025 * h : 0.005), sin(a) * r))
                normals.append(simd_normalize(V3(cos(a), tip ? 0.55 : 0.9, sin(a))))
            }
            let deep = rgb(0.025, 0.085, 0.075, 0.6), tipColor = rgb(0.065, 0.200, 0.140, 1), shade = rgb(0.012, 0.040, 0.045, 0)
            func sway(_ y: Float) -> SIMD4<UInt8> { SIMD4(0, UInt8(clamp(y, 0, 1) * 255), 0, 10) }
            let under = V3(0, y + 0.05, 0)
            for i in 0..<n {
                let j = (i + 1) % n
                m.triangle(top, ring[i], ring[j], deep, tipColor, tipColor, normals: (V3(0, 1, 0), normals[i], normals[j]),
                           extra: (sway(top.y), sway(ring[i].y), sway(ring[j].y)))
                if tiers > 3 {
                    let d = V3(0, -1, 0)
                    m.triangle(under, ring[j], ring[i], shade, shade, shade, normals: (d, d, d), extra: (sway(y), sway(y), sway(y)))
                }
            }
        }
        m.orient()
        return m
    }

    static func rock(cell: Float) -> MeshData {
        let planes = (0..<16).map { i -> (V3, Float) in
            let a = Noise.hash(Int32(i), 1, 3) * 6.283, z = Noise.hash(Int32(i), 2, 3) * 1.7 - 0.7, r = sqrt(max(0, 1 - z * z))
            return (simd_normalize(V3(cos(a) * r, z, sin(a) * r)), 0.66 + 0.26 * Noise.hash(Int32(i), 4, 3))
        }
        return SDF.mesh(min: V3(-1.15, -0.8, -1.15), max: V3(1.15, 1.15, 1.15), cell: cell) { p in
            var d = simd_length(p) - 1
            for (n, o) in planes { d = -SDF.blend(-d, -(simd_dot(p, n) - o), 0.05) }
            return d + Noise.fbm(p.x * 3 + p.y, p.z * 3 - p.y, octaves: 3, seed: 8) * 0.05
        } shade: { p, _ in
            let v = 0.8 + 0.5 * Noise.value(p.x * 5, p.y * 9 + p.z * 5, 4)
            return (V4(0.23 * v, 0.24 * v, 0.29 * v, 0.95), SIMD4(0, 0, 0, 45))
        }
    }

    static func fish() -> MeshData {
        SDF.mesh(min: V3(-0.2, -0.4, -0.6), max: V3(0.2, 0.4, 0.62), cell: 0.019) { p in
            let body = SDF.ellipsoid(p - V3(0, 0, -0.08), V3(0.11, 0.21, 0.40))
            let up = SDF.capsule(p, V3(0, 0.02, 0.26), V3(0, 0.24, 0.50), 0.05, 0.035)
            let down = SDF.capsule(p, V3(0, -0.02, 0.26), V3(0, -0.24, 0.50), 0.05, 0.035)
            let fin = SDF.capsule(p, V3(0, 0.16, -0.10), V3(0, 0.29, 0.08), 0.05, 0.028)
            return SDF.blend(SDF.blend(body, SDF.blend(up, down, 0.08), 0.12), fin, 0.06)
        } shade: { p, _ in
            let belly = smoothstep(0.05, -0.12, p.y), tail = smoothstep(0.2, 0.4, p.z)
            let c = simd_mix(V3(1.0, 0.45, 0.10), V3(1.0, 0.78, 0.36), V3(repeating: belly))
            return (V4(simd_mix(c, V3(1.0, 0.26, 0.10), V3(repeating: tail)), 0), SIMD4(0, 0, 0, 190))
        }
    }

    /// A ring of peaks 1-2.3 km away, relative to the camera.
    static func mountains() -> MeshData {
        let around = 420, out = 46
        func point(_ i: Int, _ j: Int) -> V3 {
            let a = Float(i % around) / Float(around) * 2 * .pi, t = Float(j) / Float(out - 1), r = 950 + 1350 * t
            let x = sin(a) * r, z = -cos(a) * r
            var h: Float = 0, amp: Float = 0.55, f: Float = 1 / 620, weight: Float = 1
            for o in 0..<6 {        // ridged noise: sharp crests, smooth bowls
                let n = 1 - abs(Noise.value(x * f + 40, z * f + 90, 60 + Int32(o)) * 2 - 1), s = n * n * weight
                h += s * amp; weight = clamp(s * 1.9, 0, 1); amp *= 0.5; f *= 2.07
            }
            return V3(x, -250 + 760 * h * smoothstep(0, 0.62, t), z)
        }
        var pts = [V3](repeating: .zero, count: around * out)
        for j in 0..<out { for i in 0..<around { pts[j * around + i] = point(i, j) } }
        var m = MeshData()
        for j in 0..<out { for i in 0..<around {
            func p(_ a: Int, _ b: Int) -> V3 { pts[min(max(b, 0), out - 1) * around + (a + around) % around] }
            var n = simd_normalize(simd_cross(p(i + 1, j) - p(i - 1, j), p(i, j + 1) - p(i, j - 1)))
            if n.y < 0 { n = -n }
            m.vertices.append(MeshVertex(p(i, j), n, V4(1, 1, 1, 1)))
            if j < out - 1 {
                let a = UInt32(j * around + i), b = UInt32(j * around + (i + 1) % around), c = a + UInt32(around), d = b + UInt32(around)
                m.indices += [a, b, c, b, d, c]
            }
        } }
        return m
    }

    /// Blue dye across each jump, so the lip reads against white snow. Built in world space.
    static func kickerPaint(_ course: Course) -> MeshData {
        var m = MeshData(); let blue = rgb(0.03, 0.22, 0.75)
        for k in course.spec.kickers {
            for (d, w) in [(k.d - 0.75, Float(0.42)), (k.d - k.length * 0.5, 0.16)] {
                let n = Int(k.width / 0.5)
                func p(_ i: Int, _ d: Float) -> V3 {
                    let x = course.center(k.d) + k.u + (Float(i) / Float(n) - 0.5) * k.width
                    return V3(x, course.surface(x: x, z: -d).height + 0.035, -d)
                }
                for i in 0..<n {
                    let up = course.surface(x: p(i, d).x, z: -d).normal, a = p(i, d), b = p(i + 1, d), c = p(i, d + w), e = p(i + 1, d + w)
                    m.triangle(a, b, c, blue, blue, blue, normals: (up, up, up)); m.triangle(b, e, c, blue, blue, blue, normals: (up, up, up))
                }
            }
        }
        m.orient()
        return m
    }

    /// Chunky floating icons: lightning bolt, up arrow and horseshoe magnet.
    static func power(_ kind: PowerKind) -> MeshData {
        let gold = V3(1.0, 0.62, 0.05), green = V3(0.10, 0.80, 0.32), red = V3(0.95, 0.10, 0.12), steel = V3(0.92, 0.94, 1.0)
        func bar(_ p: V3, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ r: Float) -> Float { SDF.capsule(p, V3(a.x, a.y, 0), V3(b.x, b.y, 0), r, r) }
        return SDF.mesh(min: V3(-0.62, -0.68, -0.2), max: V3(0.62, 0.68, 0.2), cell: 0.03) { p in
            switch kind {
            case .speed: return min(bar(p, SIMD2(0.16, 0.50), SIMD2(-0.20, 0.02), 0.11), min(bar(p, SIMD2(-0.20, 0.02), SIMD2(0.20, 0.02), 0.10), bar(p, SIMD2(0.20, 0.02), SIMD2(-0.14, -0.50), 0.10)))
            case .jump: return min(bar(p, SIMD2(0, 0.48), SIMD2(0, -0.48), 0.12), min(bar(p, SIMD2(0, 0.48), SIMD2(-0.36, 0.10), 0.12), bar(p, SIMD2(0, 0.48), SIMD2(0.36, 0.10), 0.12)))
            case .magnet:
                let q = SIMD2(p.x, p.y + 0.10), arc = abs(simd_length(q) - 0.33), legs = max(abs(abs(q.x) - 0.33), 0)
                let d = q.y < 0 ? SIMD2(arc, p.z) : SIMD2(legs, p.z)
                return max(simd_length(d) - 0.125, p.y - 0.48)
            }
        } shade: { p, _ in
            let c = kind == .speed ? gold : kind == .jump ? green : p.y > 0.24 ? steel : red
            return (V4(c, 0), SIMD4(0, 0, 0, 170))
        }
    }

    static func flag(_ color: V4) -> MeshData {
        var m = MeshData()
        m.box(V3(-0.035, -0.5, -0.035), V3(0.035, 2.1, 0.035), rgb(0.86, 0.86, 0.9))
        m.box(V3(0.035, 1.35, -0.015), V3(0.75, 2.02, 0.015), color)
        return m
    }

    static func gate(halfWidth w: Float, finish: Bool) -> MeshData {
        var m = MeshData()
        let coral = rgb(0.92, 0.20, 0.13), cream = rgb(0.95, 0.92, 0.86), navy = rgb(0.03, 0.10, 0.20)
        for s in [Float(-1), 1] {
            for i in 0..<8 {
                let y = Float(i) * 0.8 - 1.2
                m.box(V3(s * w - 0.28, y, -0.28), V3(s * w + 0.28, y + 0.8, 0.28), i % 2 == 0 ? coral : cream)
            }
        }
        m.box(V3(-w - 0.5, 5.2, -0.16), V3(w + 0.5, 6.6, 0.16), finish ? cream : coral)
        if finish {
            let size: Float = 0.7, n = Int((2 * w + 1) / size)
            for i in 0..<n { for j in 0..<2 where (i + j) % 2 == 0 {
                let x = -w - 0.5 + Float(i) * size, y = 5.2 + Float(j) * size
                m.box(V3(x, y, -0.18), V3(x + size, y + size, 0.18), navy)
            } }
        } else {
            m.box(V3(-w - 0.5, 5.75, -0.18), V3(w + 0.5, 6.05, 0.18), cream)
        }
        return m
    }
}

/// The penguin, lying on its belly and facing -z. Metres; the ground is y = 0.
enum PenguinModel {
    static let neck = V3(0, 0.46, -0.28)
    static let shoulder = V3(0.29, 0.40, -0.16)
    static let hip = V3(0.15, 0.20, 0.50)

    static func build() -> MeshData {
        let teal = V3(0.020, 0.105, 0.155), tealLight = V3(0.055, 0.260, 0.320), cream = V3(0.96, 0.90, 0.80)
        let orange = V3(1.0, 0.40, 0.07), scarf = V3(0.86, 0.08, 0.07), blush = V3(1.0, 0.50, 0.40)

        func trunk(_ p: V3) -> Float {
            let body = SDF.ellipsoid(p - V3(0, 0.34, 0.08), V3(0.34, 0.325, 0.53))
            // A broad, flat fan that droops slightly.
            let q = simd_quatf(angle: -0.30, axis: V3(1, 0, 0)).act(p - V3(0, 0.37, 0.63))
            let tail = SDF.ellipsoid(q, V3(0.13, 0.034, 0.19))
            return SDF.blend(body, tail, 0.13)
        }
        func head(_ p: V3) -> Float {
            let skull = SDF.ellipsoid(p - V3(0, 0.63, -0.47), V3(0.265, 0.255, 0.265))
            let tuft = min(SDF.capsule(p, V3(0, 0.85, -0.45), V3(0, 1.00, -0.33), 0.045, 0.012),
                           min(SDF.capsule(p, V3(0.02, 0.84, -0.42), V3(0.07, 0.96, -0.26), 0.04, 0.012),
                               SDF.capsule(p, V3(-0.02, 0.84, -0.42), V3(-0.06, 0.94, -0.24), 0.04, 0.012)))
            return SDF.blend(skull, tuft, 0.05)
        }
        func beak(_ p: V3) -> Float { SDF.ellipsoid(p - V3(0, 0.575, -0.75), V3(0.085, 0.048, 0.125)) }
        func eye(_ p: V3) -> Float { SDF.ellipsoid(V3(abs(p.x), p.y, p.z) - V3(0.108, 0.675, -0.665), V3(0.064, 0.080, 0.058)) }
        func scarfRing(_ p: V3) -> Float {
            let q = simd_quatf(angle: -0.86, axis: V3(1, 0, 0)).act(p - V3(0, 0.485, -0.285))
            let ring = simd_length(SIMD2(simd_length(SIMD2(q.x, q.y * 1.02)) - 0.245, q.z * 0.72)) - 0.062
            let knot = SDF.ellipsoid(p - V3(0.13, 0.70, -0.13), V3(0.085, 0.075, 0.085))
            return SDF.blend(ring, knot, 0.04)
        }
        var out = SDF.mesh(min: V3(-0.42, -0.02, -0.92), max: V3(0.42, 1.06, 0.84), cell: 0.0145) { p in
            min(min(SDF.blend(trunk(p), head(p), 0.13), scarfRing(p)), min(beak(p), eye(p)))
        } shade: { p, n in
            let hw = smoothstep(-0.18, -0.36, p.z + (0.5 - p.y) * 0.35)
            let bones = SIMD4<UInt8>(0, 1, UInt8(hw * 255), 0)
            func out(_ c: V3, _ gloss: UInt8) -> (V4, SIMD4<UInt8>) { (V4(c, 0), SIMD4(bones.x, bones.y, bones.z, gloss)) }
            let skin = SDF.blend(trunk(p), head(p), 0.13), e: Float = 0.006
            if eye(p) < skin && eye(p) < e {
                return out(cream, 62)       // the shader draws the eye itself
            }
            if beak(p) < skin && beak(p) < e { return out(p.y < 0.565 ? orange * 0.8 : orange, 150) }
            if scarfRing(p) < skin { return out(scarf * (sin((p.x + p.y) * 60) > 0.55 ? 1.35 : 1), 8) }
            // Back to belly, with a soft-edged heart-shaped face.
            var c = simd_mix(teal, tealLight, V3(repeating: smoothstep(0.1, 0.95, n.y) * 0.55))
            let belly = smoothstep(0.235, 0.165, p.y - 0.05 * p.z) * smoothstep(0.62, 0.45, p.z)
            c = simd_mix(c, cream, V3(repeating: belly))
            if p.z < -0.42 {
                let q = SIMD2(abs(p.x), p.y)
                let lobe = simd_length((q - SIMD2(0.098, 0.665)) / SIMD2(0.128, 0.150)), chin = simd_length((q - SIMD2(0, 0.52)) / SIMD2(0.19, 0.16))
                let face = smoothstep(1.06, 0.96, min(lobe, chin)) * smoothstep(-0.46, -0.52, p.z)
                c = simd_mix(c, cream, V3(repeating: face))
                c = simd_mix(c, blush, V3(repeating: smoothstep(0.075, 0.02, simd_distance(q, SIMD2(0.178, 0.565))) * 0.6 * face))
            }
            return out(c, 62)
        }

        for side in [Float(1), -1] {
            let bone: UInt8 = side > 0 ? 3 : 2
            var wing = SDF.mesh(min: V3(0.16, 0.24, -0.34), max: V3(0.92, 0.56, 0.40), cell: 0.0165) { p in
                let q = simd_quatf(angle: 0.52, axis: V3(0, 1, 0)).act(p - V3(0.52, 0.385, 0.03))
                return SDF.ellipsoid(q, V3(0.315, 0.036, 0.125))
            } shade: { p, n in
                (V4(simd_mix(simd_mix(teal, tealLight, V3(repeating: smoothstep(0.3, 0.8, p.x) * 0.5)), cream, V3(repeating: smoothstep(-0.80, -0.97, n.y))), 0), SIMD4(0, bone, UInt8(smoothstep(0.22, 0.34, p.x) * 255), 62))
            }
            var foot = SDF.mesh(min: V3(0, 0.04, 0.42), max: V3(0.38, 0.34, 0.94), cell: 0.0165) { p in
                var d = SDF.capsule(p, V3(0.15, 0.21, 0.50), V3(0.16, 0.18, 0.64), 0.05, 0.055)
                for t in [Float(-0.085), 0, 0.085] { d = SDF.blend(d, SDF.capsule(p, V3(0.16, 0.18, 0.64), V3(0.165 + t, 0.165, 0.80), 0.045, 0.036), 0.05) }
                return d
            } shade: { _, n in (V4(orange * (n.y > 0 ? 1 : 0.8), 0), SIMD4(0, side > 0 ? 5 : 4, 255, 110)) }
            if side < 0 {
                for i in wing.vertices.indices { wing.vertices[i].px *= -1; wing.vertices[i].nx *= -1 }
                for i in foot.vertices.indices { foot.vertices[i].px *= -1; foot.vertices[i].nx *= -1 }
                wing.orient(); foot.orient()
            }
            for part in [wing, foot] {
                let base = UInt32(out.vertices.count)
                out.vertices += part.vertices; out.indices += part.indices.map { $0 + base }
            }
        }
        return out
    }
}
