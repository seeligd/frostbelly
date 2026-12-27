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
        let (shoulder, hip) = switch self {
        case .penguin: (V3(0.24, 0.385, -0.14), V3(0.125, 0.21, 0.50))
        case .capybara: (V3(0.20, 0.28, -0.18), V3(0.17, 0.22, 0.44))
        case .walrus: (V3(0.31, 0.32, -0.16), V3(0.10, 0.20, 0.64))
        }
        // The eyes are sculpted and nobody has fur, so the painted eyes are out of the way and the coat is empty.
        let color = Self.scarf(self)
        return Rig(shoulder: shoulder, hip: hip, knot: Self.knot(self) + V3(0, 0.035, 0.035), scarf: color, tip: color, eye: V4(9, 9, 9, 0), eyeSize: V4(0.02, 0.02, 0.02, 0), gaze: V4(0, 0, -1, 0), iris: V3(), coat: V4())
    }

    func build(cell: Float = 0.0162) -> MeshData {
        switch self { case .penguin: Self.penguin(cell); case .capybara: Self.capybara(cell); case .walrus: Self.walrus(cell) }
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
