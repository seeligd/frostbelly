import Foundation
import simd
import SnowCore

/// Matches `MeshVertex` in Shaders.metal (32 bytes).
struct MeshVertex: Hashable {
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

    /// Cuts a mesh in world space into stretches of `Course.stretch` metres down the hill, so that only those nearby are drawn.
    /// `small` picks the triangles too small to see from far away, or the rest. Shared corners are stored once.
    func stretches(_ count: Int, small: Bool?) -> [MeshData] {
        var out = [MeshData](repeating: MeshData(), count: count), seen = [[MeshVertex: UInt32]](repeating: [:], count: count)
        for t in stride(from: 0, to: indices.count, by: 3) {
            let v = (0..<3).map { vertices[Int(indices[t + $0])] }, p = v.map(\.position), size = max(simd_distance(p[0], p[1]), max(simd_distance(p[1], p[2]), simd_distance(p[2], p[0])))
            if let small, (size < 0.95) != small { continue }
            let k = min(count - 1, max(0, Int(-p[0].z / Course.stretch)))
            for x in v {
                if let i = seen[k][x] { out[k].indices.append(i) } else { let i = UInt32(out[k].vertices.count); seen[k][x] = i; out[k].vertices.append(x); out[k].indices.append(i) }
            }
        }
        return out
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

    /// A golden trout: thick shoulders, forked tail and thin, rayed fins. The shader adds scales and the eye.
    static func fish() -> MeshData {
        func fin(_ p: V3, _ a: V3, _ b: V3, _ r0: Float, _ r1: Float) -> Float { SDF.capsule(V3(p.x * 2.6, p.y, p.z), a, b, r0, r1) * 0.5 }
        return SDF.mesh(min: V3(-0.2, -0.32, -0.6), max: V3(0.2, 0.34, 0.66), cell: 0.0145) { p in
            let body = SDF.blend(SDF.ellipsoid(p - V3(0, 0, -0.14), V3(0.085, 0.150, 0.37)), SDF.capsule(p, V3(0, 0.005, 0.05), V3(0, 0.010, 0.40), 0.085, 0.034), 0.10)
            let mouth = SDF.ellipsoid(p - V3(0, -0.035, -0.53), V3(0.06, 0.007, 0.06))
            var d = SDF.blend(max(body, -mouth), min(fin(p, V3(0, 0.02, 0.40), V3(0, 0.185, 0.575), 0.045, 0.028), fin(p, V3(0, 0.0, 0.40), V3(0, -0.165, 0.575), 0.045, 0.028)), 0.05)
            d = SDF.blend(d, fin(p, V3(0, 0.12, -0.10), V3(0, 0.215, 0.03), 0.055, 0.030), 0.03)
            d = SDF.blend(d, fin(p, V3(0, 0.05, 0.27), V3(0, 0.085, 0.32), 0.022, 0.014), 0.02)
            d = SDF.blend(d, fin(p, V3(0, -0.07, 0.20), V3(0, -0.150, 0.28), 0.040, 0.022), 0.03)
            let q = V3(abs(p.x), p.y, p.z), side = SDF.ellipsoid(simd_quatf(angle: 0.6, axis: V3(0, 0, 1)).act(q - V3(0.105, -0.095, -0.24)), V3(0.012, 0.045, 0.085))
            return min(d, side)
        } shade: { p, _ in
            let back = smoothstep(0.03, 0.13, p.y), belly = smoothstep(-0.03, -0.11, p.y), onFin = max(smoothstep(0.40, 0.46, p.z), max(smoothstep(0.155, 0.175, p.y), smoothstep(-0.145, -0.165, p.y)))
            var c = simd_mix(simd_mix(V3(0.95, 0.52, 0.09), V3(0.52, 0.27, 0.05), V3(repeating: back)), V3(1.0, 0.82, 0.50), V3(repeating: belly))
            c = simd_mix(c, V3(0.88, 0.16, 0.05), V3(repeating: 0.55 * smoothstep(0.035, 0.012, abs(p.y - 0.005)) * smoothstep(-0.34, -0.2, p.z)))      // the red stripe
            return (V4(simd_mix(c, V3(0.85, 0.30, 0.07), V3(repeating: onFin * 0.8)), 0), SIMD4(0, 0, 0, 200))
        }
    }

    /// A ring of peaks 1-2.3 km away, relative to the camera.
    static func mountains(_ land: Landscape) -> MeshData {
        if let skyline = land.style.skyline { return skyline }
        let around = 640, out = 64, shift = Float(land.peaks) * 3.7
        func point(_ i: Int, _ j: Int) -> V3 {
            let a = Float(i % around) / Float(around) * 2 * .pi, t = Float(j) / Float(out - 1), r = 950 + 1350 * t
            let x = sin(a) * r, z = -cos(a) * r
            var h: Float = 0, amp: Float = 0.55, f: Float = 1 / 620, weight: Float = 1
            for o in 0..<7 {        // ridged noise: sharp crests, smooth bowls
                let n = 1 - abs(Noise.value(x * f + 40 + shift, z * f + 90 - shift, 60 + Int32(o)) * 2 - 1), s = n * n * weight
                h += s * amp; weight = clamp(s * 1.9, 0, 1); amp *= 0.5; f *= 2.07
            }
            return V3(x, -250 + 760 * land.peakHeight * h * smoothstep(0, 0.62, t), z)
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
        switch course.spec.landscape.style { case .snow: break; case .city: return Overgrown.ramps(course); case .desert: return Overgrown.ramps(course, wood: V3(0.27, 0.085, 0.045)); case .park: return SkatePark.ramps(course) }
        var m = MeshData(); let blue = rgb(0.03, 0.22, 0.75)
        for k in course.kickers {
            for (d, w) in [(k.d - 0.75, Float(0.42)), (k.d - k.length * 0.5, 0.16)] {
                let n = Int(k.width / 0.5)
                func p(_ i: Int, _ d: Float) -> V3 {
                    let x = course.lane(k.lane, k.d)!.x + k.u + (Float(i) / Float(n) - 0.5) * k.width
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
