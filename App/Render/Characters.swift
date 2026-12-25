import Foundation
import simd
import SnowCore

/// Who is racing: looks, handling and a signature move.
enum Character: Int, CaseIterable, Identifiable {
    case penguin, capybara, walrus
    var id: Int { rawValue }
    var name: String { switch self { case .penguin: "Penguin"; case .capybara: "Capybara"; case .walrus: "Walrus" } }

    var handling: Handling { switch self { case .penguin: .penguin; case .capybara: .capybara; case .walrus: .walrus } }
    var style: String {
        switch self {
        case .penguin: "Agile: tightest turns and quickest tricks"
        case .capybara: "Springy: fast starts and the highest jumps"
        case .walrus: "Heavy: slow to get going, fastest flat out"
        }
    }
    var signature: String { switch self { case .penguin: "Barrel roll"; case .capybara: "Yuzu toss"; case .walrus: "Helicopter" } }
    func name(of trick: Flick) -> String {
        switch trick { case .up: "Front flip"; case .down: "Backflip"; case .left: "Left spin"; case .right: "Right spin"; case .signature: signature }
    }

    static var selected: Character {
        get { Character(rawValue: UserDefaults.standard.integer(forKey: "character")) ?? .penguin }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "character") }
    }

    /// Joints and trim, in the same space as the mesh: belly down, facing -z, ground at y = 0.
    struct Rig {
        var neck = PenguinModel.neck, shoulder = PenguinModel.shoulder, hip = PenguinModel.hip
        var knot = V3(0.13, 0.73, -0.06), scarf = V3(0.86, 0.08, 0.07), tip = V3(0.96, 0.86, 0.72)
        // Eyes are painted by the shader: centre + pupil size, radii, and gaze.
        var eye = V4(0.108, 0.675, -0.665, 0.62), eyeSize = V4(0.064, 0.080, 0.058, 0), gaze = V4(-0.04, 0.02, -1, 0)
    }
    var rig: Rig {
        switch self {
        case .penguin: Rig()
        case .capybara: Rig(shoulder: V3(0.22, 0.27, -0.22), hip: V3(0.17, 0.20, 0.46), scarf: V3(0.03, 0.42, 0.40), tip: V3(0.98, 0.78, 0.30),
                            eye: V4(0.168, 0.685, -0.575, 1.5), eyeSize: V4(0.040, 0.042, 0.042, 0), gaze: V4(0.72, 0.15, -0.68, 0))
        case .walrus: Rig(shoulder: V3(0.32, 0.32, -0.16), hip: V3(0.10, 0.22, 0.62), knot: V3(0.15, 0.77, -0.05), scarf: V3(0.06, 0.20, 0.72), tip: V3(0.95, 0.93, 0.88),
                          eye: V4(0.132, 0.700, -0.655, 1.5), eyeSize: V4(0.038, 0.042, 0.038, 0), gaze: V4(0.25, 0.1, -0.96, 0))
        }
    }

    func build() -> MeshData {
        switch self {
        case .penguin: PenguinModel.build()
        case .capybara: Self.capybara()
        case .walrus: Self.walrus()
        }
    }

    // MARK: Sculpting

    private struct Part { let field: (V3) -> Float, color: (V3, V3) -> V3, gloss: UInt8 }

    /// Meshes a body from smooth skin plus hard-edged extras (scarf, nose, tusks...).
    private static func torso(min lo: V3, max hi: V3, skin: @escaping (V3) -> Float, skinColor: @escaping (V3, V3) -> V3, extras: [Part]) -> MeshData {
        SDF.mesh(min: lo, max: hi, cell: 0.0145) { p in extras.reduce(skin(p)) { min($0, $1.field(p)) } } shade: { p, n in
            let head = UInt8(smoothstep(-0.18, -0.36, p.z + (0.5 - p.y) * 0.35) * 255)
            let base = skin(p), best = extras.min { $0.field(p) < $1.field(p) }
            if let best, best.field(p) < base { return (V4(best.color(p, n), 0), SIMD4(0, 1, head, best.gloss)) }
            return (V4(skinColor(p, n), 0), SIMD4(0, 1, head, 40))
        }
    }

    /// A limb modelled on the right and mirrored to the left.
    private static func limb(_ out: inout MeshData, bones: (left: UInt8, right: UInt8), min lo: V3, max hi: V3, blend: (Float, Float),
                             field: @escaping (V3) -> Float, color: @escaping (V3, V3) -> V3) {
        for side in [Float(1), -1] {
            var m = SDF.mesh(min: lo, max: hi, cell: 0.0165, field: field) { p, n in
                (V4(color(p, n), 0), SIMD4(0, side > 0 ? bones.right : bones.left, UInt8(smoothstep(blend.0, blend.1, p.x) * 255), 45))
            }
            if side < 0 { for i in m.vertices.indices { m.vertices[i].px *= -1; m.vertices[i].nx *= -1 }; m.orient() }
            out.append(m)
        }
    }

    private static func scarf(_ color: V3, center: V3 = V3(0, 0.485, -0.285), radius: Float, knot: V3) -> Part {
        Part(field: { p in
            let q = simd_quatf(angle: -0.86, axis: V3(1, 0, 0)).act(p - center)
            let ring = simd_length(SIMD2(simd_length(SIMD2(q.x, q.y * 1.02)) - radius, q.z * 0.72)) - 0.062
            return SDF.blend(ring, SDF.ellipsoid(p - knot, V3(0.085, 0.075, 0.085)), 0.04)
        }, color: { p, _ in color * (sin((p.x + p.y) * 60) > 0.55 ? 1.35 : 1) }, gloss: 8)
    }

    private static func mirrored(_ p: V3) -> V3 { V3(abs(p.x), p.y, p.z) }

    private static func capybara() -> MeshData {
        let fur = V3(0.36, 0.175, 0.070), light = V3(0.56, 0.32, 0.15), dark = V3(0.095, 0.048, 0.030), rig = Character.capybara.rig
        func skin(_ p: V3) -> Float {
            let q = mirrored(p)
            let body = SDF.ellipsoid(p - V3(0, 0.35, 0.10), V3(0.35, 0.335, 0.56))
            let skull = SDF.ellipsoid(p - V3(0, 0.61, -0.45), V3(0.205, 0.195, 0.25))
            // Capybaras are mostly nose: a deep, blunt muzzle.
            let m = (p - V3(0, 0.555, -0.68)) / V3(0.150, 0.150, 0.165)
            let muzzle = (pow(pow(abs(m.x), 3) + pow(abs(m.y), 3) + pow(abs(m.z), 3), 1 / 3) - 1) * 0.15
            let ears = SDF.ellipsoid(q - V3(0.150, 0.790, -0.35), V3(0.048, 0.062, 0.032))
            let eyes = SDF.ellipsoid(q - rig.eye.xyz, rig.eyeSize.xyz)
            return min(SDF.blend(SDF.blend(body, SDF.blend(skull, muzzle, 0.12), 0.14), ears, 0.04), eyes)
        }
        let orange = Part(field: { simd_length(($0 - V3(0, 0.875, -0.45)) / V3(1, 0.9, 1)) - 0.090 },
                          color: { p, _ in V3(1.0, 0.42, 0.03) * (0.92 + 0.16 * Noise.value(p.x * 90, p.z * 90 + p.y * 60, 3)) }, gloss: 90)
        let leaf = Part(field: { SDF.ellipsoid($0 - V3(0.045, 0.972, -0.45), V3(0.055, 0.012, 0.028)) }, color: { _, _ in V3(0.08, 0.36, 0.08) }, gloss: 60)
        let nostrils = Part(field: { SDF.ellipsoid(mirrored($0) - V3(0.052, 0.625, -0.832), V3(0.022, 0.017, 0.016)) }, color: { _, _ in V3(0.02, 0.012, 0.01) }, gloss: 90)
        var out = torso(min: V3(-0.42, -0.02, -0.92), max: V3(0.42, 1.02, 0.74), skin: skin, skinColor: { p, n in
            var c = simd_mix(fur, light, V3(repeating: smoothstep(0.22, 0.06, p.y) * 0.8))
            c = simd_mix(c, dark * 1.8, V3(repeating: smoothstep(-0.70, -0.82, p.z)))
            if p.y > 0.75, p.z < -0.30, p.z > -0.42 { c = simd_mix(c, dark, V3(repeating: 0.45)) }
            return c * (0.86 + 0.28 * Noise.value(p.x * 45, p.z * 14 + p.y * 24, 9))        // coarse, streaky coat
        }, extras: [scarf(rig.scarf, radius: 0.245, knot: V3(0.13, 0.70, -0.13)), nostrils])
        // The yuzu is its own piece on its own bone, so it can leave the head.
        out.append(SDF.mesh(min: V3(-0.14, 0.76, -0.58), max: V3(0.14, 1.02, -0.32), cell: 0.0145) { min(orange.field($0), leaf.field($0)) } shade: { p, n in
            let part = leaf.field(p) < orange.field(p) ? leaf : orange
            return (V4(part.color(p, n), 0), SIMD4(6, 6, 0, part.gloss))
        })
        limb(&out, bones: (2, 3), min: V3(0.10, 0.02, -0.56), max: V3(0.56, 0.42, -0.08), blend: (0.20, 0.30),
             field: { SDF.blend(SDF.capsule($0, V3(0.22, 0.27, -0.22), V3(0.38, 0.13, -0.37), 0.085, 0.060), SDF.ellipsoid($0 - V3(0.41, 0.115, -0.42), V3(0.062, 0.040, 0.080)), 0.05) },
             color: { p, _ in simd_mix(fur, dark, V3(repeating: smoothstep(0.30, 0.40, p.x))) })
        limb(&out, bones: (4, 5), min: V3(0.02, 0.01, 0.36), max: V3(0.46, 0.38, 0.92), blend: (0.10, 0.14),
             field: { SDF.blend(SDF.capsule($0, V3(0.17, 0.21, 0.48), V3(0.23, 0.13, 0.68), 0.095, 0.062), SDF.ellipsoid($0 - V3(0.245, 0.115, 0.755), V3(0.070, 0.042, 0.100)), 0.05) },
             color: { p, _ in simd_mix(fur, dark, V3(repeating: smoothstep(0.58, 0.70, p.z))) })
        return out
    }

    private static func walrus() -> MeshData {
        let hide = V3(0.40, 0.215, 0.165), light = V3(0.66, 0.43, 0.34), dark = V3(0.20, 0.095, 0.080), rig = Character.walrus.rig
        func skin(_ p: V3) -> Float {
            let body = SDF.ellipsoid(p - V3(0, 0.375, 0.05), V3(0.405, 0.36, 0.56))
            let rump = SDF.capsule(p, V3(0, 0.30, 0.45), V3(0, 0.21, 0.76), 0.20, 0.075)
            let skull = SDF.ellipsoid(p - V3(0, 0.63, -0.46), V3(0.262, 0.250, 0.250))
            let eyes = SDF.ellipsoid(mirrored(p) - rig.eye.xyz, rig.eyeSize.xyz)
            return min(SDF.blend(SDF.blend(body, rump, 0.16), skull, 0.15), eyes)
        }
        let pads = Part(field: { SDF.ellipsoid(mirrored($0) - V3(0.082, 0.545, -0.685), V3(0.108, 0.088, 0.090)) }, color: { p, _ in
            let q = mirrored(p), g = SIMD2(q.x, p.y) * 34, cell = g - SIMD2(g.x.rounded(), g.y.rounded())
            return simd_length(cell) < 0.24 ? dark : V3(0.74, 0.53, 0.42)          // whisker dots
        }, gloss: 40)
        let nose = Part(field: { SDF.ellipsoid($0 - V3(0, 0.622, -0.752), V3(0.058, 0.038, 0.036)) }, color: { _, _ in V3(0.05, 0.025, 0.025) }, gloss: 150)
        let tusks = Part(field: { SDF.capsule(mirrored($0), V3(0.078, 0.49, -0.715), V3(0.100, 0.235, -0.800), 0.034, 0.013) },
                         color: { _, _ in V3(0.98, 0.93, 0.80) }, gloss: 170)
        var out = torso(min: V3(-0.46, -0.02, -0.92), max: V3(0.46, 0.96, 0.90), skin: skin, skinColor: { p, _ in
            var c = simd_mix(hide, light, V3(repeating: smoothstep(0.24, 0.08, p.y) * 0.75))
            let folds = sin(p.z * 46 + Noise.value(p.x * 7, p.z * 7, 5) * 5) * smoothstep(-0.10, 0.25, p.z)
            c *= 0.95 + 0.07 * folds + 0.14 * (Noise.value(p.x * 16, p.z * 16 + p.y * 9, 6) - 0.5)
            return c
        }, extras: [scarf(rig.scarf, center: V3(0, 0.49, -0.27), radius: 0.292, knot: V3(0.15, 0.745, -0.12)), pads, nose, tusks])
        limb(&out, bones: (2, 3), min: V3(0.18, 0.16, -0.36), max: V3(0.92, 0.50, 0.40), blend: (0.26, 0.38),
             field: { SDF.ellipsoid(simd_quatf(angle: 0.55, axis: V3(0, 1, 0)).act($0 - V3(0.54, 0.315, 0.02)), V3(0.300, 0.045, 0.150)) },
             color: { p, _ in simd_mix(hide, dark, V3(repeating: smoothstep(0.45, 0.80, p.x))) })
        limb(&out, bones: (4, 5), min: V3(0.0, 0.08, 0.60), max: V3(0.42, 0.32, 1.10), blend: (0.02, 0.08),
             field: { SDF.ellipsoid(simd_quatf(angle: -0.42, axis: V3(0, 1, 0)).act($0 - V3(0.16, 0.20, 0.84)), V3(0.085, 0.034, 0.205)) },
             color: { p, _ in simd_mix(hide, dark, V3(repeating: smoothstep(0.75, 0.95, p.z))) })
        return out
    }
}
