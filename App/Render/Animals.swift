import Foundation
import simd
import SnowCore

/// The three racers, sculpted after real animals: gentoo penguin, capybara and walrus.
/// Belly down, facing -z, metres, ground at y = 0. Vertex alpha is the length of the coat there.
extension Character {
    private struct Part { let field: (V3) -> Float, color: (V3, V3) -> V3, gloss: UInt8 }

    private static func headWeight(_ p: V3) -> UInt8 { UInt8(smoothstep(-0.18, -0.38, p.z + (0.5 - p.y) * 0.35) * 255) }

    /// Meshes a body from smooth skin plus hard-edged extras (scarf, nose, tusks...).
    private static func torso(_ cell: Float, min lo: V3, max hi: V3, gloss: UInt8, skin: @escaping (V3) -> Float, coat: @escaping (V3) -> Float, skinColor: @escaping (V3, V3) -> V3, extras: [Part]) -> MeshData {
        SDF.mesh(min: lo, max: hi, cell: cell) { p in extras.reduce(skin(p)) { min($0, $1.field(p)) } } shade: { p, n in
            let head = headWeight(p), base = skin(p), best = extras.min { $0.field(p) < $1.field(p) }
            if let best, best.field(p) < base { return (V4(best.color(p, n), 0), SIMD4(0, 1, head, best.gloss)) }
            return (V4(skinColor(p, n), coat(p)), SIMD4(0, 1, head, gloss))
        }
    }

    /// A limb modelled on the right and mirrored to the left. Alpha of `color` is the coat.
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

    private static func scarf(_ color: V3, center: V3, radius: Float, knot: V3) -> Part {
        Part(field: { p in
            let q = simd_quatf(angle: -0.86, axis: V3(1, 0, 0)).act(p - center)
            // Knitted ribs run round the wool.
            let around = atan2(q.x, q.y), ring = simd_length(SIMD2(simd_length(SIMD2(q.x, q.y * 1.02)) - radius, q.z * 0.66)) - 0.050 - 0.0035 * sin(around * 46)
            return SDF.blend(ring, SDF.ellipsoid(p - knot, V3(0.070, 0.060, 0.072)), 0.035)
        }, color: { p, _ in color * (0.85 + 0.3 * Noise.value(p.x * 60, p.z * 60 + p.y * 40, 12)) }, gloss: 6)
    }

    /// No fur over the eyes; it grows back around the lids.
    private static func bare(_ p: V3, _ eye: V3) -> Float { smoothstep(0.028, 0.060, simd_distance(mirrored(p), eye)) }

    private static func mirrored(_ p: V3) -> V3 { V3(abs(p.x), p.y, p.z) }

    /// A stiff, curved whisker on the head bone.
    private static func whisker(_ m: inout MeshData, _ a: V3, _ b: V3, _ c: V3, _ r: Float, _ color: V3) {
        let e = SIMD4<UInt8>(0, 1, 255, 90), v = V4(color, 0), steps = 4
        func point(_ t: Float) -> V3 { let u = 1 - t; let x = a * (u * u), y = b * (2 * u * t), z = c * (t * t); return x + y + z }
        for i in 0..<steps {
            let t0 = Float(i) / Float(steps), t1 = Float(i + 1) / Float(steps), p = point(t0), q = point(t1), along = simd_normalize(q - p)
            let s = simd_normalize(simd_cross(along, V3(0.1, 1, 0.2))), u = simd_cross(s, along)
            for k in 0..<3 {
                func n(_ j: Int) -> V3 { let w = Float(j) * 2 * .pi / 3; return s * cos(w) + u * sin(w) }
                let na = n(k), nb = n(k + 1), r0 = r * (1 - t0 * 0.85), r1 = r * (1 - t1 * 0.85)
                m.triangle(p + na * r0, p + nb * r0, q + nb * r1, v, v, v, normals: (na, nb, nb), extra: (e, e, e))
                m.triangle(p + na * r0, q + nb * r1, q + na * r1, v, v, v, normals: (na, nb, na), extra: (e, e, e))
            }
        }
    }

    // MARK: Gentoo penguin

    static func gentoo(_ cell: Float) -> MeshData {
        let slate = V3(0.016, 0.021, 0.030), sheen = V3(0.036, 0.050, 0.068), white = V3(0.93, 0.93, 0.92), orange = V3(0.90, 0.22, 0.035), black = V3(0.012, 0.012, 0.016), rig = Character.penguin.rig
        func skin(_ p: V3) -> Float {
            let body = SDF.ellipsoid(p - V3(0, 0.325, 0.14), V3(0.285, 0.290, 0.62))
            let chest = SDF.ellipsoid(p - V3(0, 0.345, -0.12), V3(0.262, 0.265, 0.34))
            let neck = SDF.capsule(p, V3(0, 0.42, -0.28), V3(0, 0.585, -0.53), 0.190, 0.138)
            let skull = SDF.ellipsoid(p - V3(0, 0.625, -0.585), V3(0.142, 0.138, 0.178))
            let eyes = SDF.ellipsoid(mirrored(p) - rig.eye.xyz, rig.eyeSize.xyz)
            return min(SDF.blend(SDF.blend(SDF.blend(body, chest, 0.10), neck, 0.14), skull, 0.09), eyes)
        }
        // The bill is slim, deeper than wide, with a gentle hook; the top edge is black.
        let bill = Part(field: { p in
            let upper = SDF.blend(SDF.capsule(p, V3(0, 0.618, -0.725), V3(0, 0.600, -0.885), 0.040, 0.017), SDF.capsule(p, V3(0, 0.600, -0.885), V3(0, 0.583, -0.915), 0.017, 0.008), 0.02)
            let lower = SDF.capsule(p, V3(0, 0.585, -0.725), V3(0, 0.578, -0.870), 0.030, 0.009)
            return min(upper, lower) + max(0, abs(p.x) - 0.018) * 0.25
        }, color: { p, _ in simd_mix(orange, black, V3(repeating: max(smoothstep(0.622, 0.640, p.y + (p.z + 0.74) * -0.10), smoothstep(-0.880, -0.905, p.z) * 0.8))) * (abs(p.y - 0.594 - (p.z + 0.72) * 0.02) < 0.005 ? 0.35 : 1) }, gloss: 130)
        // A long, stiff brush of a tail.
        let tail = Part(field: { p in
            (0..<7).reduce(Float(10)) { d, i in let a = (Float(i) - 3) * 0.13; return min(d, SDF.ellipsoid(simd_quatf(angle: -a, axis: V3(0, 1, 0)).act(simd_quatf(angle: -0.10, axis: V3(1, 0, 0)).act(p - V3(0, 0.300, 0.70))) - V3(0, abs(a) * -0.02, 0.15), V3(0.022, 0.012, 0.215))) }
        }, color: { p, _ in slate * (0.8 + 0.6 * Noise.value(p.x * 120, p.z * 12, 5)) }, gloss: 60)
        var out = torso(cell, min: V3(-0.36, -0.02, -0.96), max: V3(0.36, 0.86, 1.10), gloss: 58, skin: skin, coat: { p in (p.z > 0.70 || p.z < -0.70 ? 0.35 : 1 - 0.4 * smoothstep(-0.45, -0.6, p.z)) * bare(p, rig.eye.xyz) }, skinColor: { p, n in
            // Overlapping rows of small feathers catch the light on the back.
            let row = p.z * 26 + 0.5 * sin(p.x * 60), scale = Noise.value(p.x * 34 + (row.rounded(.down)) * 0.5, row, 9)
            let back = simd_mix(slate, sheen, V3(repeating: smoothstep(0.2, 1, n.y) * (0.25 + 0.55 * scale)))
            // White belly with a clean, slightly wavy edge that climbs towards the flanks.
            let edge = 0.225 + 0.035 * smoothstep(-0.2, 0.5, p.z) - 0.05 * smoothstep(0.45, 0.75, p.z) + 0.006 * Noise.value(p.z * 50, 0, 3)
            var c = simd_mix(back, white, V3(repeating: smoothstep(edge + 0.012, edge - 0.012, p.y - 0.30 * max(0, -p.z - 0.18)) * smoothstep(-0.50, -0.44, p.z)))
            if p.z < -0.42 {
                // The gentoo's mark: a white bonnet from eye to eye across the crown.
                let up = smoothstep(0.655, 0.755, p.y), width = lerp(0.050, 0.020, up), middle = lerp(-0.618, -0.575, up)
                c = simd_mix(c, white, V3(repeating: smoothstep(width + 0.012, width - 0.006, abs(p.z - middle)) * smoothstep(0.655, 0.680, p.y)))
                // White flecks scattered over the dark head.
                if Noise.value(p.x * 90, p.z * 90 + p.y * 70, 14) > 0.86 { c = simd_mix(c, white, V3(repeating: 0.35 * smoothstep(0.62, 0.72, p.y))) }
            }
            return c
        }, extras: [scarf(rig.scarf, center: V3(0, 0.485, -0.375), radius: 0.192, knot: V3(0.105, 0.640, -0.265)), bill, tail])
        limb(cell, &out, bones: (2, 3), min: V3(0.14, 0.18, -0.36), max: V3(0.90, 0.50, 0.44), blend: (0.20, 0.32), gloss: 62,
             field: { p in
                // A stiff paddle: thick leading edge, thin trailing edge, tapered tip.
                let q = simd_quatf(angle: 0.55, axis: V3(0, 1, 0)).act(p - V3(0.50, 0.365, 0.04)), t = clamp((q.x + 0.33) / 0.68, 0, 1), chord = 0.098 * (1 - 0.55 * t * t) + 0.012, thick = 0.030 * (1 - 0.5 * t) * (1 - 0.45 * smoothstep(-0.05, 0.10, q.z))
                return SDF.ellipsoid(V3(q.x, q.y / max(thick / 0.03, 0.2), q.z + 0.03 * t * t), V3(0.350, 0.036, chord)) * 0.6 - 0.004
             }, color: { p, n in
                let q = simd_quatf(angle: 0.55, axis: V3(0, 1, 0)).act(p - V3(0.50, 0.365, 0.04)), under = smoothstep(0.1, -0.35, n.y), trailing = smoothstep(0.035, 0.062, q.z + 0.05 * q.x)
                let top = simd_mix(slate, sheen, V3(repeating: 0.5 * Noise.value(q.x * 30, q.z * 60, 4)))
                return V4(simd_mix(top, white, V3(repeating: max(under, trailing))), 0.4)
             })
        limb(cell, &out, bones: (4, 5), min: V3(0, 0.05, 0.42), max: V3(0.34, 0.34, 0.98), blend: (0, 0.02), gloss: 80,
             field: { p in
                var d = SDF.capsule(p, V3(0.125, 0.23, 0.50), V3(0.140, 0.175, 0.68), 0.062, 0.036)
                for t in [Float(-0.075), 0, 0.075] {
                    d = SDF.blend(d, SDF.capsule(p, V3(0.140, 0.170, 0.68), V3(0.150 + t, 0.155, 0.855), 0.026, 0.017), 0.022)
                    d = min(d, SDF.capsule(p, V3(0.150 + t, 0.156, 0.862), V3(0.152 + t * 1.1, 0.140, 0.905), 0.011, 0.003))
                }
                let web = max(SDF.ellipsoid(p - V3(0.146, 0.160, 0.755), V3(0.078, 0.013, 0.105)), p.z - 0.84); return SDF.blend(d, web, 0.012)
             }, color: { p, _ in
                p.z > 0.872 ? V4(black, 0) : V4(orange * (0.72 + 0.45 * Noise.value(p.x * 110, p.z * 110, 6)), p.z < 0.60 ? 0.5 : 0)
             })
        return out
    }

    // MARK: Capybara

    static func capybara(_ cell: Float) -> MeshData {
        let fur = V3(0.165, 0.088, 0.045), light = V3(0.31, 0.190, 0.105), dark = V3(0.070, 0.042, 0.030), rig = Character.capybara.rig
        func skin(_ p: V3) -> Float {
            let q = mirrored(p)
            let body = SDF.ellipsoid(p - V3(0, 0.355, 0.17), V3(0.305, 0.315, 0.58)), rump = SDF.ellipsoid(p - V3(0, 0.36, 0.42), V3(0.285, 0.300, 0.36))
            let neck = SDF.capsule(p, V3(0, 0.42, -0.18), V3(0, 0.560, -0.46), 0.225, 0.158)
            let skull = SDF.ellipsoid(p - V3(0, 0.625, -0.500), V3(0.136, 0.142, 0.225))
            // Mostly nose: a long, deep muzzle that ends almost flat.
            let m = (p - V3(0, 0.572, -0.710)) / V3(0.104, 0.118, 0.175)
            var muzzle = (pow(pow(abs(m.x), 2.7) + pow(abs(m.y), 2.7) + pow(abs(m.z), 3.4), 1 / 3) - 1) * 0.11
            muzzle += 0.010 * smoothstep(0.014, 0, abs(p.x)) * smoothstep(-0.80, -0.86, p.z) * smoothstep(0.60, 0.56, p.y)       // split lip
            let jaw = SDF.ellipsoid(q - V3(0.050, 0.520, -0.590), V3(0.085, 0.080, 0.150))
            let ear = SDF.ellipsoid(q - V3(0.112, 0.762, -0.375), V3(0.034, 0.046, 0.024)), cup = SDF.ellipsoid(q - V3(0.120, 0.770, -0.396), V3(0.022, 0.034, 0.016))
            let brow = SDF.ellipsoid(q - V3(0.098, 0.700, -0.545), V3(0.040, 0.028, 0.055)), eyes = SDF.ellipsoid(q - rig.eye.xyz, rig.eyeSize.xyz)
            let head = SDF.blend(SDF.blend(SDF.blend(skull, muzzle, 0.09), jaw, 0.06), brow, 0.04)
            return min(SDF.blend(SDF.blend(SDF.blend(SDF.blend(body, rump, 0.08), neck, 0.14), head, 0.09), max(ear, -cup), 0.018), eyes)
        }
        let peel = Part(field: { p in let q = p - V3(0, 0.842, -0.480), r = simd_length(q / V3(1, 0.88, 1)); return r - 0.080 + 0.010 * smoothstep(0.03, 0, simd_length(SIMD2(q.x, q.z))) * (q.y > 0 ? 1 : 0) + 0.0016 * Noise.value(p.x * 170, p.z * 170 + p.y * 130, 3) },
                        color: { p, _ in V3(0.93, 0.50, 0.035) * (0.82 + 0.3 * Noise.value(p.x * 120, p.z * 120 + p.y * 90, 3)) }, gloss: 95)
        let leaf = Part(field: { min(SDF.ellipsoid(simd_quatf(angle: 0.3, axis: V3(0, 0, 1)).act($0 - V3(0.048, 0.922, -0.480)), V3(0.050, 0.007, 0.024)), SDF.capsule($0, V3(0, 0.900, -0.48), V3(0.006, 0.932, -0.48), 0.006, 0.005)) }, color: { p, _ in V3(0.06, 0.24, 0.06) * (abs(p.z + 0.48) < 0.004 ? 1.7 : 1) }, gloss: 80)
        let nostrils = Part(field: { p in let q = mirrored(p) - V3(0.043, 0.628, -0.868); return SDF.ellipsoid(simd_quatf(angle: 0.6, axis: V3(0, 0, 1)).act(q), V3(0.020, 0.010, 0.014)) }, color: { _, _ in V3(0.010, 0.007, 0.006) }, gloss: 80)
        var out = torso(cell, min: V3(-0.38, -0.02, -0.92), max: V3(0.38, 0.84, 0.84), gloss: 26, skin: skin, coat: { p in
            lerp(1, 0.22, smoothstep(-0.56, -0.76, p.z)) * (p.y > 0.735 && p.z < -0.34 && p.z > -0.42 ? 0.2 : 1) * bare(p, rig.eye.xyz)
        }, skinColor: { p, n in
            // Coarse agouti coat: every hair banded, paler underneath, nearly black on the nose.
            let streak = Noise.value(p.x * 70, p.z * 15 + p.y * 30, 9), patch = Noise.fbm(p.x * 7, p.z * 5 + p.y * 6, octaves: 3, seed: 15)
            var c = simd_mix(fur, light, V3(repeating: clamp(0.18 + 0.40 * streak + 0.35 * patch, 0, 1)))
            c = simd_mix(c, light * 1.08, V3(repeating: smoothstep(0.24, 0.08, p.y) * 0.7))
            c = simd_mix(c, dark * 1.5, V3(repeating: smoothstep(-0.74, -0.86, p.z) * 0.85))
            if p.y > 0.735, p.z < -0.34, p.z > -0.42 { c = simd_mix(c, dark, V3(repeating: 0.75)) }
            let q = mirrored(p); c = simd_mix(c, dark, V3(repeating: smoothstep(0.050, 0.030, simd_distance(q, rig.eye.xyz)) * 0.7))
            let mouth = abs(p.y - 0.520 - 0.10 * abs(p.x)) < 0.007 && p.z < -0.72 || abs(p.x) < 0.006 && p.z < -0.84 && p.y < 0.605 && p.y > 0.52
            return mouth ? dark * 0.35 : c
        }, extras: [scarf(rig.scarf, center: V3(0, 0.478, -0.310), radius: 0.222, knot: V3(0.115, 0.668, -0.185)), nostrils])
        // The yuzu is its own piece on its own bone, so it can leave the head.
        out.append(SDF.mesh(min: V3(-0.12, 0.74, -0.59), max: V3(0.13, 0.96, -0.37), cell: 0.0085) { min(peel.field($0), leaf.field($0)) } shade: { p, n in
            let part = leaf.field(p) < peel.field(p) ? leaf : peel
            return (V4(part.color(p, n), 0), SIMD4(6, 6, 0, part.gloss))
        })
        for s in [Float(-1), 1] { for i in 0..<9 {
            let h = Noise.hash(Int32(i), 1, 81), k = Noise.hash(Int32(i), 2, 81), a = V3(s * (0.085 + 0.012 * h), 0.545 + 0.055 * k, -0.79 - 0.05 * h)
            whisker(&out, a, a + V3(s * 0.08, 0.012, 0.01), a + V3(s * (0.13 + 0.05 * h), -0.03 + 0.03 * k, 0.07), 0.0016, V3(0.06, 0.045, 0.04))
        } }
        func paw(_ p: V3, _ wrist: V3, _ toes: Int, _ spread: Float, _ reach: V3) -> Float {
            var d = SDF.ellipsoid(p - wrist, V3(0.044, 0.030, 0.050))
            for i in 0..<toes {
                let t = (Float(i) / Float(toes - 1) - 0.5) * spread, a = wrist + V3(t * 0.5, -0.006, 0) + reach * 0.35, b = wrist + V3(t, -0.014, 0) + reach
                d = SDF.blend(d, SDF.capsule(p, a, b, 0.017, 0.012), 0.012); d = min(d, SDF.capsule(p, b, b + simd_normalize(reach) * 0.026 - V3(0, 0.006, 0), 0.009, 0.004))
            }
            return d
        }
        limb(cell, &out, bones: (2, 3), min: V3(0.08, 0.02, -0.60), max: V3(0.52, 0.44, -0.04), blend: (0.18, 0.28), gloss: 24,
             field: { p in SDF.blend(SDF.blend(SDF.capsule(p, V3(0.200, 0.29, -0.18), V3(0.300, 0.190, -0.265), 0.100, 0.056), SDF.capsule(p, V3(0.300, 0.190, -0.265), V3(0.350, 0.125, -0.390), 0.054, 0.036), 0.03), paw(p, V3(0.362, 0.110, -0.425), 4, 0.105, V3(0.022, -0.004, -0.085)), 0.025) },
             color: { p, _ in let far = smoothstep(-0.30, -0.42, p.z); return V4(simd_mix(simd_mix(fur, light, V3(repeating: 0.45 * Noise.value(p.x * 60, p.z * 40 + p.y * 30, 9))), dark, V3(repeating: far)), lerp(0.8, 0.08, far)) })
        limb(cell, &out, bones: (4, 5), min: V3(0.02, 0.01, 0.30), max: V3(0.44, 0.44, 1.02), blend: (0.10, 0.14), gloss: 24,
             field: { p in SDF.blend(SDF.blend(SDF.ellipsoid(p - V3(0.185, 0.250, 0.47), V3(0.110, 0.130, 0.170)), SDF.capsule(p, V3(0.205, 0.190, 0.56), V3(0.232, 0.125, 0.76), 0.062, 0.035), 0.05), paw(p, V3(0.236, 0.115, 0.800), 3, 0.085, V3(0.010, -0.004, 0.100)), 0.025) },
             color: { p, _ in let far = smoothstep(0.62, 0.76, p.z); return V4(simd_mix(simd_mix(fur, light, V3(repeating: 0.45 * Noise.value(p.x * 60, p.z * 20 + p.y * 30, 9))), dark, V3(repeating: far)), lerp(0.9, 0.08, far)) })
        return out
    }

    // MARK: Walrus

    static func walrus(_ cell: Float) -> MeshData {
        let hide = V3(0.235, 0.128, 0.092), pink = V3(0.42, 0.250, 0.195), dark = V3(0.125, 0.068, 0.055), ivory = V3(0.86, 0.79, 0.62), rig = Character.walrus.rig
        /// Deep creases round the neck and shoulders, fading to fine wrinkles towards the tail.
        func folds(_ p: V3) -> Float {
            let along = p.z + 0.30 * (0.45 - p.y), warp = 5.5 * Noise.value(p.x * 4 + 20, p.y * 5 + p.z * 4, 5) + 2 * Noise.value(p.x * 11 + 9, p.y * 11 + p.z * 9, 25), deep = smoothstep(-0.52, -0.30, along) * (1 - smoothstep(0.05, 0.45, along))
            return pow(abs(sin(along * 17 + warp)), 0.55) * 0.018 * deep + pow(abs(sin(along * 48 + warp * 2.6)), 0.7) * 0.0035 * smoothstep(-0.45, -0.1, along)
        }
        func smooth(_ p: V3) -> Float {
            let body = SDF.ellipsoid(p - V3(0, 0.375, 0.08), V3(0.400, 0.355, 0.56)), rump = SDF.capsule(p, V3(0, 0.30, 0.42), V3(0, 0.185, 0.84), 0.215, 0.065)
            let neck = SDF.capsule(p, V3(0, 0.420, -0.12), V3(0, 0.555, -0.42), 0.320, 0.212), skull = SDF.ellipsoid(p - V3(0, 0.600, -0.500), V3(0.188, 0.178, 0.205))
            return SDF.blend(SDF.blend(SDF.blend(body, rump, 0.16), neck, 0.12), skull, 0.08)
        }
        func skin(_ p: V3) -> Float {
            let q = mirrored(p), brow = SDF.ellipsoid(q - V3(0.110, 0.688, -0.605), V3(0.050, 0.026, 0.050))
            return min(SDF.blend(smooth(p) - folds(p) + 0.008, brow, 0.04), SDF.ellipsoid(q - rig.eye.xyz, rig.eyeSize.xyz))
        }
        let pads = Part(field: { p in let q = mirrored(p); return SDF.blend(SDF.ellipsoid(q - V3(0.070, 0.520, -0.672), V3(0.094, 0.084, 0.088)), SDF.ellipsoid(p - V3(0, 0.455, -0.640), V3(0.085, 0.048, 0.075)), 0.03) }, color: { p, _ in
            let q = mirrored(p), g = SIMD2(q.x + (p.y * 48).rounded() * 0.010, p.y) * 48, cell = g - SIMD2(g.x.rounded(), g.y.rounded())
            return simd_length(cell) < 0.24 && p.y > 0.47 ? dark * 0.7 : simd_mix(pink, V3(0.56, 0.40, 0.30), V3(repeating: Noise.value(p.x * 40, p.y * 40, 2)))          // whisker roots
        }, gloss: 46)
        let nose = Part(field: { p in max(SDF.ellipsoid(p - V3(0, 0.610, -0.718), V3(0.064, 0.040, 0.040)), -SDF.ellipsoid(mirrored(p) - V3(0.026, 0.616, -0.760), V3(0.011, 0.019, 0.022))) }, color: { p, _ in abs(p.x) > 0.012 && abs(p.x) < 0.040 && p.z < -0.735 && p.y > 0.602 ? V3(0.012, 0.008, 0.008) : dark }, gloss: 100)
        // A long shallow curve, swept a little back at the tip.
        func tusk(_ q: V3) -> Float {
            let t = clamp((0.47 - q.y) / 0.35, 0, 1), c = V3(0.064 + 0.030 * t * (1.2 - t), clamp(q.y, 0.12, 0.47), -0.710 - 0.125 * t * (1.25 - t))
            return (simd_length(q - c) - lerp(0.030, 0.008, t * t * 0.7 + t * 0.3)) * 0.85
        }
        let tusks = Part(field: { p in let q = mirrored(p); return tusk(q) },
                         color: { p, _ in simd_mix(ivory, V3(0.52, 0.38, 0.22), V3(repeating: smoothstep(0.36, 0.46, p.y) * 0.8 + 0.25 * Noise.value(p.x * 160, p.y * 9, 7))) }, gloss: 140)
        var out = torso(cell, min: V3(-0.46, -0.02, -0.86), max: V3(0.46, 0.86, 0.94), gloss: 62, skin: skin, coat: { _ in 0 }, skinColor: { p, _ in
            var c = simd_mix(hide, pink, V3(repeating: smoothstep(0.26, 0.08, p.y) * 0.65 + 0.35 * clamp(Noise.fbm(p.x * 6, p.z * 6 + p.y * 5, octaves: 4, seed: 6), 0, 1)))
            c = simd_mix(dark, c, V3(repeating: 0.35 + 0.65 * smoothstep(0, 0.013, folds(p))) )             // dirt and shadow in the creases
            if p.z < -0.36 { c = simd_mix(c, hide, V3(repeating: 0.4)) }
            return c * (0.86 + 0.28 * Noise.value(p.x * 60, p.z * 60 + p.y * 50, 8))
        }, extras: [scarf(rig.scarf, center: V3(0, 0.485, -0.310), radius: 0.312, knot: V3(0.150, 0.745, -0.180)), pads, nose, tusks])
        // The famous moustache: hundreds of quills in life, a few dozen here.
        for s in [Float(-1), 1] { for i in 0..<34 {
            let row = Float(i % 5) / 4, col = Float(i / 5) / 6, h = Noise.hash(Int32(i), 3, 82), dir = simd_normalize(V3((0.10 + 0.95 * col), 0.30 - 0.85 * row, -1 + 0.72 * col))
            let root = V3(0.070, 0.520, -0.672) + dir * V3(0.090, 0.080, 0.084), len = 0.085 + 0.06 * h, tip = root + dir * len + V3(0.02, -0.055 - 0.02 * h, 0)
            whisker(&out, root * V3(s, 1, 1), (root + dir * len * 0.6) * V3(s, 1, 1), tip * V3(s, 1, 1), 0.0034, V3(0.74, 0.64, 0.46) * (0.8 + 0.4 * h))
        } }
        limb(cell, &out, bones: (2, 3), min: V3(0.16, 0.14, -0.40), max: V3(0.92, 0.50, 0.46), blend: (0.26, 0.38), gloss: 56,
             field: { p in
                let q = simd_quatf(angle: 0.55, axis: V3(0, 1, 0)).act(p - V3(0.53, 0.310, 0.02)), t = smoothstep(-0.05, 0.28, q.x)
                return SDF.ellipsoid(q, V3(0.310, 0.050, 0.150)) - 0.007 * t * cos(q.z * 88) + 0.003 * sin(q.x * 70 + q.z * 10) * (1 - t)       // five long fingers under the skin
             }, color: { p, _ in V4(simd_mix(hide, dark, V3(repeating: smoothstep(0.42, 0.80, p.x) * 0.8)) * (0.8 + 0.4 * Noise.value(p.x * 50, p.z * 50, 8)), 0) })
        limb(cell, &out, bones: (4, 5), min: V3(-0.02, 0.06, 0.60), max: V3(0.44, 0.34, 1.16), blend: (0.02, 0.08), gloss: 56,
             field: { p in
                let q = simd_quatf(angle: -0.42, axis: V3(0, 1, 0)).act(p - V3(0.165, 0.190, 0.87)), t = smoothstep(-0.05, 0.20, q.z)
                return SDF.ellipsoid(V3(q.x / (1 + 0.45 * t), q.y, q.z), V3(0.082, 0.036, 0.225)) * 0.8 - 0.006 * t * cos(q.x * 105)
             }, color: { p, _ in V4(simd_mix(hide, dark, V3(repeating: smoothstep(0.75, 1.0, p.z) * 0.8)) * (0.8 + 0.4 * Noise.value(p.x * 50, p.z * 50, 8)), 0) })
        return out
    }
}
