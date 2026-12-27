import Foundation
import simd
import SnowCore

private func turn(_ a: Float, _ axis: V3, _ p: V3) -> V3 { simd_quatf(angle: a, axis: axis).act(p) }
private func mixed(_ a: V3, _ b: V3, _ t: Float) -> V3 { simd_mix(a, b, V3(repeating: clamp(t, 0, 1))) }

/// The three racers, simple and rounded like the app icon: penguin, capybara and walrus.
/// Belly down, facing -z, metres, ground at y = 0.
extension Character {
    /// A piece meshed on its own, inside a box and with its own detail, so its outline stays crisp.
    private struct Part { let field: (V3) -> Float, color: V3, gloss: UInt8, box: (V3, V3); var cell: Float = 0.0030 }

    private static func headWeight(_ p: V3) -> UInt8 { UInt8(smoothstep(-0.18, -0.38, p.z + (0.5 - p.y) * 0.35) * 255) }

    /// A limb modelled on the right and mirrored to the left.
    private static func limb(_ cell: Float, _ out: inout MeshData, bones: (left: UInt8, right: UInt8), min lo: V3, max hi: V3, blend: (Float, Float), gloss: UInt8,
                             field: @escaping (V3) -> Float, color: @escaping (V3, V3) -> V4) {
        for side in [Float(1), -1] {
            var m = SDF.mesh(min: lo, max: hi, cell: cell, field: field) { p, n in
                (color(p, n), SIMD4(0, side > 0 ? bones.right : bones.left, UInt8(smoothstep(blend.0, blend.1, p.x) * 255), gloss))
            }
            if side < 0 { for i in m.vertices.indices { m.vertices[i].px *= -1; m.vertices[i].nx *= -1 }; m.orient() }
            out.append(m)
        }
    }

    private static func mirrored(_ p: V3) -> V3 { V3(abs(p.x), p.y, p.z) }

    private static func dot(_ at: V3, _ r: V3, _ color: V3, _ gloss: UInt8 = 60) -> Part { Part(field: { SDF.ellipsoid(mirrored($0) - at, r) }, color: color, gloss: gloss, box: (V3(-at.x, at.y, at.z) - r - 0.015, at + r + 0.015)) }
    private static func yuzu(_ out: inout MeshData, _ c: V3, _ r: Float) {
        let leafAt = c + V3(0.045, r + 0.004, 0)
        func leaf(_ p: V3) -> Float { min(SDF.ellipsoid(turn(0.3, V3(0, 0, 1), p - leafAt), V3(0.050, 0.010, 0.026)), SDF.capsule(p, c + V3(0, r - 0.02, 0), c + V3(0.005, r + 0.015, 0), 0.008, 0.007)) }
        func peel(_ p: V3) -> Float { simd_length((p - c) / V3(1, 0.9, 1)) - r }
        out.append(SDF.mesh(min: c - V3(0.12, 0.11, 0.12), max: c + V3(0.13, 0.14, 0.12), cell: 0.0085) { min(peel($0), leaf($0)) } shade: { p, _ in
            leaf(p) < peel(p) ? (V4(0.06, 0.26, 0.07, 0), SIMD4(6, 6, 0, 70)) : (V4(0.95, 0.52, 0.035, 0), SIMD4(6, 6, 0, 80))
        })
    }

    private static func edge(_ d: Float) -> Float { smoothstep(0.006, -0.006, d) }

    // MARK: What each racer is made of

    static func scarf(_ who: Character) -> V3 { switch who { case .penguin: V3(1.0, 0.115, 0.045); case .capybara: V3(0.015, 0.34, 0.32); case .walrus: V3(0.030, 0.17, 0.66) } }
    private static func skin(_ who: Character) -> (V3) -> Float {
        switch who {
        case .penguin: { p in
            let body = SDF.ellipsoid(p - V3(0, 0.335, 0.12), V3(0.325, 0.315, 0.54)), head = SDF.ellipsoid(p - V3(0, 0.615, -0.430), V3(0.262, 0.250, 0.255)), tail = SDF.capsule(p, V3(0, 0.33, 0.60), V3(0, 0.420, 0.76), 0.095, 0.036)
            return SDF.blend(SDF.blend(body, head, 0.13), tail, 0.08)
        }
        case .capybara: { p in
            let q = mirrored(p), body = SDF.ellipsoid(p - V3(0, 0.360, 0.16), V3(0.330, 0.325, 0.52)), head = SDF.ellipsoid(p - V3(0, 0.635, -0.430), V3(0.225, 0.212, 0.250))
            let m = (p - V3(0, 0.595, -0.610)) / V3(0.172, 0.152, 0.195), snout = (pow(pow(abs(m.x), 2.8) + pow(abs(m.y), 2.8) + pow(abs(m.z), 2.8), 1 / 2.8) - 1) * 0.155
            return SDF.blend(SDF.blend(body, SDF.blend(head, snout, 0.09), 0.12), SDF.ellipsoid(q - V3(0.142, 0.822, -0.360), V3(0.048, 0.054, 0.034)), 0.025)
        }
        case .walrus: { p in
            let body = SDF.ellipsoid(p - V3(0, 0.385, 0.10), V3(0.410, 0.365, 0.54)), tail = SDF.capsule(p, V3(0, 0.29, 0.46), V3(0, 0.20, 0.78), 0.21, 0.080), head = SDF.ellipsoid(p - V3(0, 0.630, -0.410), V3(0.285, 0.255, 0.255))
            // Three soft rolls so the back isn't a plain egg.
            let roll = 0.013 * abs(sin((p.z + 0.25 * (0.45 - p.y)) * 13 + 0.9)) * smoothstep(-0.16, -0.02, p.z) * (1 - smoothstep(0.35, 0.60, p.z))
            return SDF.blend(SDF.blend(body, tail, 0.16), head, 0.13) - roll
        }
        }
    }
    private static func scarfCenter(_ who: Character) -> V3 { switch who { case .penguin: V3(0, 0.455, -0.215); case .capybara: V3(0, 0.470, -0.200); case .walrus: V3(0, 0.480, -0.190) } }
    /// Where the knot sits: out from the middle of the neck until it meets the surface.
    private static let knots: [V3] = Character.allCases.map { who in
        let skin = skin(who), out = turn(0.86, V3(1, 0, 0), V3(0.42, 0.91, 0)); var p = scarfCenter(who); while skin(p) < 0.030 { p += out * 0.004 }; return p
    }
    static func knot(_ who: Character) -> V3 { knots[who.rawValue] }
    /// A soft roll of cloth that follows the neck exactly.
    private static func roll(_ who: Character) -> Part {
        let skin = skin(who), c = scarfCenter(who), knot = knot(who)
        return Part(field: { p in let d = simd_length(SIMD2(skin(p) / 0.050, turn(-0.86, V3(1, 0, 0), p - c).z / 0.052)) - 1; return SDF.blend(d * 0.050, SDF.ellipsoid(p - knot, V3(0.066, 0.058, 0.066)), 0.02) }, color: scarf(who), gloss: 10, box: (V3(-0.48, 0.02, -0.62), V3(0.48, 0.96, 0.28)), cell: 0.011)
    }
    /// Another colour laid over part of the skin as its own thin piece, so the edge between them is clean.
    private static func patch(_ who: Character, _ color: V3, lift: Float = 0.0035, _ box: (V3, V3), _ cell: Float, _ region: @escaping (V3) -> Float) -> Part { let skin = skin(who); return Part(field: { max(skin($0) - lift, region($0)) }, color: color, gloss: 22, box: box, cell: cell) }
    /// The body in one colour, then every extra. A plain body needs few triangles; the extras set their own finer cell.
    private static func body(_ who: Character, _ cell: Float, _ color: V3, _ extras: [Part]) -> MeshData {
        var out = SDF.mesh(min: V3(-0.48, -0.02, -0.88), max: V3(0.48, 0.96, 0.92), cell: cell, field: skin(who)) { p, _ in (V4(color, 0), SIMD4(0, 1, headWeight(p), 22)) }
        for e in extras + [roll(who)] { out.append(SDF.mesh(min: e.box.0, max: e.box.1, cell: e.cell, field: e.field) { p, _ in (V4(e.color, 0), SIMD4(0, 1, headWeight(p), e.gloss)) }) }
        return out
    }

    /// A soft paddle that narrows towards its tip.
    private static func paddle(_ cell: Float, _ out: inout MeshData, _ at: V3, _ size: V3, _ angle: Float, _ color: V3) {
        limb(cell, &out, bones: (2, 3), min: V3(0.12, at.y - 0.16, -0.42), max: V3(0.95, at.y + 0.16, 0.52), blend: (0.20, 0.32), gloss: 22, field: {
            let q = turn(angle, V3(0, 1, 0), $0 - at), t = clamp(q.x / size.x, -1, 1); return SDF.ellipsoid(V3(q.x, q.y + 0.018 * t * t, (q.z + 0.03 * t * t) / (1 - 0.22 * t)), size) * 0.8
        }, color: { _, _ in V4(color, 0) })
    }
    private static func foot(_ cell: Float, _ out: inout MeshData, _ at: V3, _ size: V3, _ angle: Float, _ color: V3) {
        limb(cell, &out, bones: (4, 5), min: V3(0, 0.02, 0.30), max: V3(0.48, 0.40, 1.16), blend: (0, 0.03), gloss: 22, field: {
            let q = turn(angle, V3(0, 1, 0), $0 - at), t = clamp(q.z / size.z, -1, 1); return SDF.ellipsoid(V3(q.x / (1 + 0.30 * t), q.y, q.z), size) * 0.8          // wider at the toes
        }, color: { _, _ in V4(color, 0) })
    }

    /// Domed eyes seated on the head, found by walking out from its middle. Whites with large pupils looking down at the trail; the capybara's are dark all over.
    private static func eyes(_ who: Character, _ dark: V3) -> [Part] {
        let white = who != .capybara, r = white ? SIMD2<Float>(0.068, 0.075) : SIMD2(0.046, 0.054), pupil: Float = 0.044
        let dir: V3 = switch who { case .penguin: V3(0.47, 0.34, -0.85); case .capybara: V3(0.66, 0.50, -0.62); case .walrus: V3(0.50, 0.42, -0.80) }
        let skin = skin(who), middle: V3 = switch who { case .penguin: V3(0, 0.615, -0.430); case .capybara: V3(0, 0.635, -0.430); case .walrus: V3(0, 0.630, -0.410) }
        let d = simd_normalize(dir); var at = middle; while skin(at) < 0 { at += d * 0.001 }
        let e: Float = 0.004, slope = V3(skin(at + V3(e, 0, 0)) - skin(at - V3(e, 0, 0)), skin(at + V3(0, e, 0)) - skin(at - V3(0, e, 0)), skin(at + V3(0, 0, e)) - skin(at - V3(0, 0, e)))
        let n = simd_normalize(slope), x = simd_normalize(simd_cross(V3(0, 1, 0), n)) * (simd_cross(V3(0, 1, 0), n).x < 0 ? -1 : 1), up = simd_normalize(V3(0, 1, 0) - n * n.y), c = at - n * 0.006
        func local(_ p: V3) -> V3 { let q = p - c; return V3(simd_dot(q, x), simd_dot(q, up), simd_dot(q, n)) }
        func ball(_ q: V3) -> Float { SDF.ellipsoid(q, V3(r.x, r.y, 0.036)) }
        let look = SIMD2(-0.10 * r.x, -(r.y - pupil) * 0.72), glint = white ? look + SIMD2(0.30, 0.38) * pupil : SIMD2(0.26 * r.x, 0.36 * r.y), spark = white ? pupil * 0.27 : r.x * 0.24
        return [Float(1), -1].flatMap { side -> [Part] in
            // The glint sits on the same side of both eyes, as light would.
            func to(_ p: V3) -> V3 { local(V3(p.x * side, p.y, p.z)) }
            let mid = V3(c.x * side, c.y, c.z), box = (mid - V3(repeating: r.y + 0.02), mid + V3(repeating: r.y + 0.02)), shine = SIMD2(glint.x * side + (white ? look.x * (1 - side) : 0), glint.y)
            var parts = [Part(field: { ball(to($0)) }, color: white ? V3(0.95, 0.96, 0.98) : dark, gloss: white ? 60 : 110, box: box, cell: 0.004)]
            if white { parts.append(Part(field: { let q = to($0); return max(max(ball(q) - 0.0025, simd_length(SIMD2(q.x, q.y) - look) - pupil), -q.z) }, color: dark, gloss: 120, box: box)) }
            parts.append(Part(field: { let q = to($0); return max(max(ball(q) - 0.0050, simd_length(SIMD2(q.x, q.y) - shine) - spark), -q.z) }, color: V3(1, 1, 1), gloss: 60, box: box))
            return parts
        }
    }

    // MARK: The racers

    static func penguin(_ cell: Float) -> MeshData {
        let navy = V3(0.011, 0.026, 0.078), slate = V3(0.026, 0.060, 0.160), white = V3(0.95, 0.96, 0.98), gold = V3(1.0, 0.33, 0.020), amber = V3(0.86, 0.19, 0.012)
        let beak = Part(field: { let q = $0 - V3(0, 0.592, -0.690); return SDF.ellipsoid(V3(q.x, q.y + 0.10 * abs(q.x) + 0.9 * max(0, -q.z - 0.02) * 0.25, q.z), V3(0.090, 0.044, 0.112)) }, color: gold, gloss: 40, box: (V3(-0.11, 0.52, -0.83), V3(0.11, 0.66, -0.56)), cell: 0.006)
        let lower = Part(field: { SDF.ellipsoid($0 - V3(0, 0.558, -0.675), V3(0.062, 0.030, 0.085)) }, color: amber, gloss: 40, box: (V3(-0.08, 0.51, -0.78), V3(0.08, 0.60, -0.57)), cell: 0.006)
        var out = body(.penguin, cell, navy, [beak, lower,
            patch(.penguin, white, (V3(-0.36, -0.01, -0.46), V3(0.36, 0.44, 0.74)), 0.0065) { p in max(p.y - 0.250 - 0.42 * max(0, -p.z - 0.05), -0.44 - p.z) }] + eyes(.penguin, navy))
        paddle(cell, &out, V3(0.490, 0.355, 0.03), V3(0.280, 0.044, 0.125), 0.55, slate); foot(cell, &out, V3(0.165, 0.140, 0.600), V3(0.085, 0.040, 0.160), -0.2, gold)
        return out
    }
    private static let ink = V3(0.030, 0.013, 0.010)

    static func capybara(_ cell: Float) -> MeshData {
        let fur = V3(0.40, 0.165, 0.055), deep = V3(0.175, 0.064, 0.024), tan = V3(0.66, 0.340, 0.130), blush = V3(0.70, 0.150, 0.070)
        var out = body(.capybara, cell, fur, [
            patch(.capybara, tan, (V3(-0.27, 0.36, -0.87), V3(0.27, 0.76, -0.58)), 0.0055) { p in SDF.ellipsoid(p - V3(0, 0.560, -0.790), V3(0.260, 0.175, 0.190)) },
            patch(.capybara, deep, (V3(-0.19, 0.79, -0.43), V3(0.19, 0.89, -0.34)), 0.004) { p in SDF.ellipsoid(mirrored(p) - V3(0.146, 0.835, -0.385), V3(0.032, 0.036, 0.030)) },
            patch(.capybara, blush, lift: 0.0045, (V3(-0.27, 0.575, -0.59), V3(0.27, 0.645, -0.50)), 0.004) { p in SDF.ellipsoid(mirrored(p) - V3(0.200, 0.610, -0.545), V3(0.060, 0.026, 0.034)) },
            // A contented little smile under the nose.
            patch(.capybara, deep, lift: 0.0060, (V3(-0.09, 0.515, -0.84), V3(0.09, 0.575, -0.68)), 0.004) { p in max(max(abs(p.y - 0.535 - 3.2 * p.x * p.x) - 0.0065, abs(p.x) - 0.075), p.z + 0.70) },
            dot(V3(0.050, 0.655, -0.780), V3(0.021, 0.015, 0.016), ink)] + eyes(.capybara, ink))
        yuzu(&out, V3(0, 0.905, -0.430), 0.088)
        limb(cell, &out, bones: (2, 3), min: V3(0.06, 0.02, -0.62), max: V3(0.54, 0.46, 0.02), blend: (0.18, 0.28), gloss: 22, field: { SDF.blend(SDF.capsule($0, V3(0.20, 0.28, -0.14), V3(0.330, 0.150, -0.330), 0.100, 0.070), SDF.ellipsoid($0 - V3(0.350, 0.110, -0.385), V3(0.078, 0.050, 0.098)), 0.03) }, color: { p, _ in V4(mixed(fur, deep, edge(p.z + 0.325)), 0) })
        foot(cell, &out, V3(0.205, 0.145, 0.600), V3(0.085, 0.066, 0.165), -0.1, deep)
        return out
    }
    static func walrus(_ cell: Float) -> MeshData {
        let hide = V3(0.270, 0.105, 0.062), deep = V3(0.150, 0.052, 0.034), pale = V3(0.72, 0.430, 0.270), ivory = V3(0.97, 0.91, 0.75), blush = V3(0.60, 0.120, 0.075)
        let pads = Part(field: { SDF.ellipsoid(mirrored($0) - V3(0.084, 0.548, -0.640), V3(0.120, 0.098, 0.096)) }, color: pale, gloss: 24, box: (V3(-0.22, 0.43, -0.76), V3(0.22, 0.66, -0.52)), cell: 0.0065)
        let tusks = Part(field: { SDF.capsule(mirrored($0), V3(0.080, 0.49, -0.685), V3(0.094, 0.300, -0.725), 0.038, 0.018) }, color: ivory, gloss: 50, box: (V3(-0.14, 0.26, -0.77), V3(0.14, 0.55, -0.62)), cell: 0.006)
        let freckles = [V3(0.105, 0.580, -0.735), V3(0.150, 0.560, -0.718), V3(0.115, 0.535, -0.734)].map { dot($0, V3(0.009, 0.009, 0.009), deep) }
        var out = body(.walrus, cell, hide, [pads, tusks, dot(V3(0, 0.632, -0.712), V3(0.058, 0.040, 0.036), ink, 90),
            patch(.walrus, pale, (V3(-0.45, -0.02, -0.60), V3(0.45, 0.18, 0.92)), 0.0065) { p in p.y - 0.150 }, patch(.walrus, blush, lift: 0.0045, (V3(-0.31, 0.585, -0.60), V3(0.31, 0.655, -0.50)), 0.004) { p in SDF.ellipsoid(mirrored(p) - V3(0.235, 0.620, -0.555), V3(0.060, 0.026, 0.036)) }] + freckles + eyes(.walrus, ink))
        paddle(cell, &out, V3(0.530, 0.320, 0.02), V3(0.285, 0.056, 0.150), 0.55, deep); foot(cell, &out, V3(0.145, 0.185, 0.820), V3(0.095, 0.044, 0.200), -0.42, deep)
        return out
    }
}
