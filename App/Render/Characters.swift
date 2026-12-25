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
        var neck = V3(0, 0.44, -0.30), shoulder: V3, hip: V3
        var knot: V3, scarf: V3, tip: V3
        // Eyes are painted by the shader: centre + pupil size, radii + pale ring, and gaze.
        var eye: V4, eyeSize: V4, gaze: V4, iris: V3
        /// Length of the coat in metres, hairs per metre, number of layers, and roughness of the skin.
        var coat: V4
    }
    var rig: Rig {
        switch self {
        case .penguin: Rig(shoulder: V3(0.24, 0.385, -0.14), hip: V3(0.125, 0.21, 0.50), knot: V3(0.105, 0.668, -0.215), scarf: V3(0.48, 0.035, 0.035), tip: V3(0.86, 0.80, 0.70),
                           eye: V4(0.1330, 0.652, -0.622, 0.55), eyeSize: V4(0.022, 0.024, 0.024, 0.85), gaze: V4(0.90, 0.10, -0.42, 0), iris: V3(0.13, 0.045, 0.018), coat: V4(0.0050, 330, 4, 0.05))
        case .capybara: Rig(shoulder: V3(0.20, 0.28, -0.18), hip: V3(0.17, 0.22, 0.44), knot: V3(0.115, 0.695, -0.135), scarf: V3(0.025, 0.17, 0.18), tip: V3(0.80, 0.62, 0.26),
                            eye: V4(0.1360, 0.690, -0.560, 0.72), eyeSize: V4(0.021, 0.022, 0.026, 0), gaze: V4(0.93, 0.18, -0.32, 0), iris: V3(0.07, 0.028, 0.012), coat: V4(0.024, 170, 9, 0.10))
        case .walrus: Rig(shoulder: V3(0.31, 0.32, -0.16), hip: V3(0.10, 0.20, 0.64), knot: V3(0.150, 0.775, -0.120), scarf: V3(0.030, 0.075, 0.25), tip: V3(0.82, 0.80, 0.74),
                          eye: V4(0.1440, 0.655, -0.612, 0.78), eyeSize: V4(0.021, 0.021, 0.023, 0), gaze: V4(0.80, 0.08, -0.58, 0), iris: V3(0.06, 0.024, 0.014), coat: V4(0, 0, 0, 0.30))
        }
    }

    func build(cell: Float = 0.0108) -> MeshData {
        switch self {
        case .penguin: Self.gentoo(cell)
        case .capybara: Self.capybara(cell)
        case .walrus: Self.walrus(cell)
        }
    }

    /// A lighter copy of just the furred skin, since it is drawn once per layer.
    func pelt() -> MeshData {
        guard rig.coat.z > 0 else { return MeshData() }
        var m = build(cell: self == .capybara ? 0.0175 : 0.0125)
        let all = m.indices; m.indices = []
        for i in stride(from: 0, to: all.count, by: 3) where (0..<3).contains(where: { m.vertices[Int(all[i + $0])].color.w > 12 }) { m.indices += all[i..<i + 3] }
        return m
    }
}
