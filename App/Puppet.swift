import Foundation
import simd
import SnowCore

/// One racer as the renderer sees it.
struct RacerVisual {
    var character = Character.penguin
    var bones = [M4](repeating: .identity, count: 8)
    var scarf: [MeshVertex] = []    // triangle strip in world space
    /// 0 solid; otherwise how many of the four samples in each pixel are filled.
    var ghost: UInt32 = 0
}

/// Turns simulation states into a lively character. Works the same for the player, a ghost or a remote racer.
struct Puppet {
    var squash: Float = 0, spin: Float = 0
    /// Set to 1 for a quick rock from side to side: a tap that came too late for a trick.
    var wobble: Float = 0
    private(set) var lean: Float = 0
    private var bodyUp = V3(0, 1, 0), bodyPitch: Float = 0, airPose: Float = 0
    private var scarf = Scarf()

    mutating func pose(_ s: RacerState, as character: Character, dt: Float, time t: Float, course: Course) -> RacerVisual {
        func ease(_ rate: Float) -> Float { 1 - exp(-rate * dt) }
        let flying: Float = s.airborne && s.airTime > 0.1 ? 1 : 0
        airPose += (flying - airPose) * ease(flying > 0 ? 7 : 14)
        // Upside down out of a tube, the body rolls over quickly enough to land on its belly.
        let goal = flying > 0 ? V3(0, 1, 0) : s.normal, off = acos(clamp(simd_dot(bodyUp, goal), -1, 1))
        if off > 0.001 {
            let turn = simd_cross(bodyUp, goal), axis = simd_length(turn) > 0.02 ? simd_normalize(turn) : RacerState.direction(s.heading)
            bodyUp = simd_normalize(simd_quatf(angle: off * ease(flying > 0 ? 2.5 + 3 * smoothstep(0.5, 1.6, off) : 16), axis: axis).act(bodyUp))
        }
        let climb = atan2(s.velocity.y, max(2, simd_length(SIMD2(s.velocity.x, s.velocity.z))))
        bodyPitch += ((flying > 0 ? clamp(climb * 0.8 + 0.12, -0.7, 0.6) : 0) - bodyPitch) * ease(6)
        lean += (s.steer * (0.20 + 0.40 * smoothstep(4, 22, s.speed)) - lean) * ease(10)
        squash += ((s.charging ? s.charge * 0.75 : 0) - squash) * ease(s.charging ? 14 : 7)
        spin = max(0, spin - dt * 1.5); wobble = max(0, wobble - dt * 2.4)

        let fwd = course.facing(s.heading, up: bodyUp, at: s.position, tubed: s.tubed && !s.airborne), right = simd_cross(fwd, bodyUp)
        let whirl = spin * spin * 2 * Float.pi
        // `show` rises and falls through a signature move; it drives the limbs and the yuzu.
        var flip = M4.identity, show: Float = 0
        if let trick = s.trick {
            let p = clamp(s.trickProgress, 0, 1), a = smoothstep(0, 1, p) * 2 * Float.pi
            switch trick {
            case .up: flip = M4.rotate(-a, V3(1, 0, 0))
            case .down: flip = M4.rotate(a, V3(1, 0, 0))
            case .left: flip = M4.rotate(a, V3(0, 1, 0))
            case .right: flip = M4.rotate(-a, V3(0, 1, 0))
            case .signature:
                show = smoothstep(0, 0.18, p) * (1 - smoothstep(0.82, 1, p))
                switch character {
                case .penguin: flip = M4.rotate(-a * 2, V3(0, 0, 1))
                case .capybara: flip = M4.rotate(a, V3(1, 0, 0))
                case .walrus: flip = M4.rotate(a * 3, V3(0, 1, 0))
                }
            }
        }
        let frame = M4.basis(x: right, y: bodyUp, z: -fwd, origin: s.position - bodyUp * 0.035)
        let still = M4.rotate(bodyPitch * (character == .walrus ? 1 - show : 1), V3(1, 0, 0)) * M4.rotate(sin((1 - wobble) * 4 * .pi) * wobble * 0.45 - lean, V3(0, 0, 1)) * M4.rotate(whirl, V3(0, 1, 0))
        let stretch = M4.scale(V3(1 + squash * 0.13, 1 - squash * 0.24, 1 + squash * 0.05)), centre = V3(0, 0.38, 0)
        let root = frame * M4.pivot(centre, flip * still) * stretch
        let rig = character.rig
        var out = RacerVisual(character: character)
        let push: Float = s.paddling ? sin(t * 11) : 0, flutter = sin(t * 19) * 0.16 * airPose * (1 - show)
        let nod = M4.pivot(rig.neck, M4.rotate(-lean * 0.75, V3(0, 1, 0)) * M4.rotate(-0.10 * airPose + squash * 0.25 - bodyPitch * 0.4 + sin(t * 2.1) * 0.02, V3(1, 0, 0)))
        out.bones[0] = root
        out.bones[1] = root * nod
        // The yuzu normally rides on the head. In the toss it stays level and pops up while the capybara flips beneath it.
        out.bones[6] = out.bones[1]
        if show > 0, character == .capybara, let k = Optional(clamp(s.trickProgress, 0, 1)) {
            out.bones[6] = frame * M4.translate(V3(0, 4 * k * (1 - k) * 1.15, 0)) * M4.pivot(centre, still) * stretch * nod * M4.pivot(V3(0, 0.842, -0.48), M4.rotate(k * 2 * .pi, V3(0, 1, 0)))
        }
        for side in [Float(-1), 1] {
            let inside = max(0, s.steer * side), brake: Float = s.braking && !s.airborne ? 1 : 0
            var lift = -0.10 + 0.55 * airPose + flutter + push * 0.35 - inside * 0.22 + brake * 0.1
            var sweep = -0.30 + airPose * 0.42 + inside * 0.42 + push * 0.55 + brake * 0.5
            // Penguin tucks into a torpedo, walrus spreads into rotor blades.
            if show > 0 {
                let (l, w): (Float, Float) = switch character { case .penguin: (-0.35, -1.05); case .capybara: (0.5, 0.5); case .walrus: (0.12, 0.10) }
                lift = lerp(lift, l, show); sweep = lerp(sweep, w, show)
            }
            let j = V3(rig.shoulder.x * side, rig.shoulder.y, rig.shoulder.z)
            out.bones[side < 0 ? 2 : 3] = root * M4.pivot(j, M4.rotate(sweep * side, V3(0, 1, 0)) * M4.rotate(lift * side, V3(0, 0, 1)))
            let h = V3(rig.hip.x * side, rig.hip.y, rig.hip.z)
            let kick = push * side * 0.5 + airPose * 0.35 + brake * -0.35 + sin(t * 9 + side) * 0.05
            out.bones[side < 0 ? 4 : 5] = root * M4.pivot(h, M4.rotate(kick, V3(1, 0, 0)) * M4.rotate(side * (0.12 + 0.25 * brake + airPose * 0.2), V3(0, 1, 0)))
        }
        let anchor = (root * V4(rig.knot, 1)).xyz, air = -s.velocity * 1.25 + V3(sin(t * 0.8), 0.6, 0.5)
        out.scarf = scarf.update(dt, anchor: anchor, right: right, up: bodyUp, wind: air, time: t, color: rig.scarf, tip: rig.tip) { course.surface(x: $0.x, z: $0.z).height }
        return out
    }
}
