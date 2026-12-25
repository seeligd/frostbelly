import Foundation
import Observation
import simd
import SnowCore

@MainActor @Observable
final class Game {
    enum Phase: Equatable { case title, tutorial, countdown, racing, paused, finished }
    struct HUD: Equatable { var time: Float = 0, fish = 0, speed = 0, progress: Float = 0, count = 3, canPaddle = true, boost: Float = 0, superJump: Float = 0, magnet: Float = 0 }
    struct Result: Equatable { var time: Float, fish: Int, tricks: Int, best: Float?, isBest: Bool }

    private(set) var character = Character.selected
    func choose(_ c: Character) { character = c; Character.selected = c }
    /// Shows a character without saving the choice.
    func preview(_ c: Character) { character = c }
    private(set) var phase = Phase.title
    private(set) var hud = HUD()
    private(set) var result: Result?
    private(set) var message: String?

    @ObservationIgnored let course: Course
    @ObservationIgnored let input: InputController
    @ObservationIgnored let audio: AudioEngine?
    @ObservationIgnored var forceAutopilot = false
    /// Developer captures: replaces the autopilot with scripted driving.
    @ObservationIgnored var cameraOverride: ((RacerState) -> (V3, V3, Float))?
    @ObservationIgnored var script: ((RacerState) -> RacerInput)?
    var totalFish: Int { course.fish.count }

    @ObservationIgnored private var racer: Racer
    @ObservationIgnored private var previous: RacerState
    @ObservationIgnored private let pilot = Autopilot()
    @ObservationIgnored private var accumulator: Float = 0
    @ObservationIgnored private var countdown: Float = 3
    @ObservationIgnored private var clock: Float = 0
    @ObservationIgnored private var finishClock: Float = 0
    @ObservationIgnored private var scene = SceneFrame()
    @ObservationIgnored private var particles = ParticleField()
    @ObservationIgnored private var scarf = Scarf()
    @ObservationIgnored private var cameraPos = V3.zero
    @ObservationIgnored private var cameraDir = V3(0, 0, -1)
    @ObservationIgnored private var cameraReady = false
    @ObservationIgnored private var shake: Float = 0
    @ObservationIgnored private var fov: Float = 1.05
    @ObservationIgnored private var bodyUp = V3(0, 1, 0)
    @ObservationIgnored private var bodyPitch: Float = 0
    @ObservationIgnored private var lean: Float = 0
    @ObservationIgnored private var squash: Float = 0
    @ObservationIgnored private var spin: Float = 0
    @ObservationIgnored private var airPose: Float = 0
    @ObservationIgnored private var lastTrick: Flick?
    @ObservationIgnored private var lastTrail: V3?
    @ObservationIgnored private var hudClock: Float = 0
    @ObservationIgnored private var messageClock: Float = 0

    init(course: Course, input: InputController, audio: AudioEngine?) {
        self.course = course; self.input = input; self.audio = audio
        racer = Racer(course: course); previous = racer.state
    }

    private var bestKey: String { "best.\(course.spec.id)" }
    var best: Float? { let v = UserDefaults.standard.float(forKey: bestKey); return v > 0 ? v : nil }

    // MARK: Flow

    /// The first race opens with the controls; after that they are in Settings.
    func start() {
        reset()
        if UserDefaults.standard.bool(forKey: "seenTutorial") || forceAutopilot { beginCountdown() } else { phase = .tutorial }
    }
    func finishTutorial() { UserDefaults.standard.set(true, forKey: "seenTutorial"); beginCountdown() }
    private func beginCountdown() { countdown = 3.2; phase = .countdown; input.recenter() }
    func pause() { if phase == .racing || phase == .countdown { phase = .paused } }
    func resume() { if phase == .paused { phase = racer.state.elapsed > 0 ? .racing : .countdown } }
    func quit() { reset(); phase = .title }
    func returnToRun() { racer.respawn(); lastTrail = nil; resume() }

    private func reset() {
        racer = Racer(course: course); previous = racer.state
        accumulator = 0; result = nil; message = nil; finishClock = 0
        scene.resetTrail = true; lastTrail = nil; cameraReady = false
        hud = HUD(); shake = 0; spin = 0
    }

    // MARK: Per-frame update

    func frame(_ rawDT: Float) -> SceneFrame {
        let dt = min(rawDT, 0.1)
        if input.consumePause() { phase == .paused ? resume() : pause() }
        if phase == .paused { scene.stamps = []; scene.resetTrail = false; audio?.update(speed: 0, slip: 0, ice: 0, airborne: true); return scene }
        clock += dt
        if phase != .racing { _ = input.takeFlick() }
        if phase == .countdown {
            countdown -= dt
            let n = Int(countdown.rounded(.up))
            if n != hud.count { hud.count = max(0, n); audio?.play(n > 0 ? .tick : .go) }
            if countdown <= 0 { phase = .racing }
        }
        if phase == .title, racer.state.finished, finishClock > 3 { reset() }

        if phase != .countdown, phase != .tutorial {
            accumulator += dt
            var control = script.map { $0(racer.state) } ?? (phase == .title || forceAutopilot
                ? pilot.input(for: racer.state, on: course, collected: racer.collected) : input.poll(airborne: racer.state.airborne))
            while accumulator >= Racer.dt {
                previous = racer.state
                racer.step(control)
                accumulator -= Racer.dt
                control.flick = nil
            }
        }
        handleEvents()
        if racer.state.finished { finishClock += dt }
        if phase == .racing, racer.state.finished, finishClock > 1.4 { finish() }

        let s = interpolated(accumulator / Racer.dt)
        pose(s, dt)
        effects(s, dt)
        moveCamera(s, dt)
        updateHUD(s, dt)
        audio?.update(speed: phase == .title ? s.speed * 0.4 : s.speed, slip: abs(s.slip), ice: s.ice, airborne: s.airborne)

        if let c = cameraOverride?(s) { (scene.camera, scene.forward, scene.fov) = c; scene.roll = 0 }
        scene.time = clock
        scene.racerPosition = s.position
        scene.collected = racer.collected
        scene.takenPowers = racer.takenPowers
        scene.speed = phase == .title ? 0 : min(1.4, smoothstep(15, 34, s.speed) + min(1, s.boost * 2) * 0.4)
        scene.flash = max(0, scene.flash - dt * 2)
        defer { scene.resetTrail = false }
        return scene
    }

    private func interpolated(_ t: Float) -> RacerState {
        var s = racer.state
        guard simd_distance(previous.position, s.position) < 3 else { return s }
        s.position = simd_mix(previous.position, s.position, V3(repeating: t))
        s.heading = previous.heading + wrapAngle(s.heading - previous.heading) * t
        return s
    }

    private func finish() {
        let time = racer.state.elapsed, old = best, isBest = old.map { time < $0 } ?? true
        if isBest, !forceAutopilot { UserDefaults.standard.set(time, forKey: bestKey) }
        result = Result(time: time, fish: racer.state.fishCount, tricks: racer.state.tricks, best: isBest ? time : old, isBest: isBest)
        phase = .finished
    }

    private func say(_ text: String) { message = text; messageClock = 1.3 }

    private func handleEvents() {
        let live = phase == .racing, v = racer.state.velocity, p = racer.state.position
        for e in racer.events {
            if case .tricked(let f) = e { lastTrick = f }
            switch e {
            case .jumped(let power):
                particles.burst(at: p, velocity: v, count: 14 + Int(power * 16), power: 1.6 + power)
                if live { audio?.play(.jump); input.haptic(0.35) }
            case .landed(let hit):
                squash = min(1, hit / 9); shake = max(shake, min(0.5, hit * 0.035))
                particles.burst(at: p, velocity: v, count: Int(min(90, 14 + hit * 9)), power: 1.2 + hit * 0.32)
                if live { audio?.play(.land, volume: min(1, 0.25 + hit / 10)); input.haptic(min(1, hit / 9)) }
            case .hitTree(let hit), .hitRock(let hit):
                shake = max(shake, min(1, hit * 0.08)); spin = 1
                particles.burst(at: p + V3(0, 0.6, 0), velocity: .zero, count: 70, power: 3.5)
                if live { audio?.play(.crash); input.haptic(1) }
            case .fish(let i):
                particles.sparkle(at: course.fish[i], velocity: v)
                if live { audio?.play(.fish); input.haptic(0.2) }
            case .power(let i):
                let kind = course.powerUps[i].kind
                particles.sparkle(at: course.powerUps[i].position, velocity: v); particles.sparkle(at: course.powerUps[i].position, velocity: v)
                if live { audio?.play(.power); input.haptic(0.5); say(kind == .speed ? "Speed boost!" : kind == .jump ? "Super jump!" : "Fish magnet!") }
            case .tricked: if live { audio?.play(.whoosh) }
            case .landedTricks(let n):
                particles.sparkle(at: p + V3(0, 0.5, 0), velocity: v)
                if live { audio?.play(.power); input.haptic(0.6); say(n > 1 ? "\(n)x combo!" : "\(lastTrick?.trickName ?? "Trick")!") }
            case .tumbled:
                shake = max(shake, 0.7); spin = 1
                particles.burst(at: p, velocity: v, count: 60, power: 3)
                if live { audio?.play(.crash); input.haptic(1); say("Oof!") }
            case .finished:
                if live { audio?.play(.finish); say("Finish!") }
            case .respawned: lastTrail = nil; cameraReady = false
            }
        }
        racer.events.removeAll(keepingCapacity: true)
    }

    private func pose(_ s: RacerState, _ dt: Float) {
        func ease(_ rate: Float) -> Float { 1 - exp(-rate * dt) }
        let flying: Float = s.airborne && s.airTime > 0.1 ? 1 : 0
        airPose += (flying - airPose) * ease(flying > 0 ? 7 : 14)
        bodyUp = simd_normalize(simd_mix(bodyUp, flying > 0 ? V3(0, 1, 0) : s.normal, V3(repeating: ease(flying > 0 ? 2.5 : 16))))
        let climb = atan2(s.velocity.y, max(2, simd_length(SIMD2(s.velocity.x, s.velocity.z))))
        bodyPitch += ((flying > 0 ? clamp(climb * 0.8 + 0.12, -0.7, 0.6) : 0) - bodyPitch) * ease(6)
        lean += (s.steer * (0.20 + 0.40 * smoothstep(4, 22, s.speed)) - lean) * ease(10)
        squash += ((s.charging ? s.charge * 0.75 : 0) - squash) * ease(s.charging ? 14 : 7)
        spin = max(0, spin - dt * 1.5)

        let heading = RacerState.direction(s.heading)
        let fwd = simd_normalize(heading - bodyUp * simd_dot(heading, bodyUp)), right = simd_cross(fwd, bodyUp)
        let whirl = spin * spin * 2 * Float.pi
        var flip = M4.identity
        if let trick = s.trick {
            let a = smoothstep(0, 1, s.trickTime / Racer.trickDuration) * 2 * Float.pi
            switch trick {
            case .up: flip = M4.rotate(-a, V3(1, 0, 0))
            case .down: flip = M4.rotate(a, V3(1, 0, 0))
            case .left: flip = M4.rotate(a, V3(0, 1, 0))
            case .right: flip = M4.rotate(-a, V3(0, 1, 0))
            }
        }
        let root = M4.basis(x: right, y: bodyUp, z: -fwd, origin: s.position + V3(0, -0.035, 0))
            * M4.pivot(V3(0, 0.38, 0), flip * M4.rotate(bodyPitch, V3(1, 0, 0)) * M4.rotate(-lean, V3(0, 0, 1)) * M4.rotate(whirl, V3(0, 1, 0)))
            * M4.scale(V3(1 + squash * 0.13, 1 - squash * 0.24, 1 + squash * 0.05))
        let rig = character.rig
        scene.character = character
        let t = clock, push: Float = s.paddling ? sin(t * 11) : 0
        let flutter = sin(t * 19) * 0.16 * airPose
        scene.bones[0] = root
        scene.bones[1] = root * M4.pivot(rig.neck, M4.rotate(-lean * 0.75, V3(0, 1, 0)) * M4.rotate(-0.10 * airPose + squash * 0.25 - bodyPitch * 0.4 + sin(t * 2.1) * 0.02, V3(1, 0, 0)))
        for side in [Float(-1), 1] {
            let inside = max(0, s.steer * side), brake: Float = s.braking && !s.airborne ? 1 : 0
            let lift = -0.10 + 0.55 * airPose + flutter + push * 0.35 - inside * 0.22 + brake * 0.1, sweep = -0.30 + airPose * 0.42 + inside * 0.42 + push * 0.55 + brake * 0.5
            let j = V3(rig.shoulder.x * side, rig.shoulder.y, rig.shoulder.z)
            scene.bones[side < 0 ? 2 : 3] = root * M4.pivot(j, M4.rotate(sweep * side, V3(0, 1, 0)) * M4.rotate(lift * side, V3(0, 0, 1)))
            let h = V3(rig.hip.x * side, rig.hip.y, rig.hip.z)
            let kick = push * side * 0.5 + airPose * 0.35 + brake * -0.35 + sin(t * 9 + side) * 0.05
            scene.bones[side < 0 ? 4 : 5] = root * M4.pivot(h, M4.rotate(kick, V3(1, 0, 0)) * M4.rotate(side * (0.12 + 0.25 * brake + airPose * 0.2), V3(0, 1, 0)))
        }
        let anchor = (root * V4(rig.knot, 1)).xyz
        let air = -s.velocity * 1.25 + V3(sin(t * 0.8), 0.6, 0.5)
        scene.scarf = scarf.update(dt, anchor: anchor, right: right, up: bodyUp, wind: air, time: t, color: rig.scarf, tip: rig.tip) { [course] in course.surface(x: $0.x, z: $0.z).height }
    }

    private func effects(_ s: RacerState, _ dt: Float) {
        scene.stamps.removeAll(keepingCapacity: true)
        let slide = abs(s.slip), fwd = RacerState.direction(s.heading), side = V3(cos(s.heading), 0, sin(s.heading))
        let gap = s.position.y - course.surface(x: s.position.x, z: s.position.z).height
        if !s.airborne || gap < 0.09 {
            if let l = lastTrail, simd_distance(l, s.position) < 4, simd_distance(l, s.position) > 0.0005 {
                let deep = lerp(0.105, 0.018, s.ice), w = 0.27 + min(0.22, slide * 0.03)
                scene.stamps.append(TrailStamp(a: V4(l.x, l.z, s.position.x, s.position.z), b: V4(w, deep, deep * 0.55, 0)))
            }
            lastTrail = s.position
            let edge = abs(s.steer) * smoothstep(6, 20, s.speed)
            let amount = (min(slide, 9) * 0.14 + edge * 0.75 + (s.braking ? 0.7 : 0.05)) * min(1, s.speed / 11) * lerp(1, 0.3, s.ice)
            var n = amount * 340 * dt + particles.random(0...1)
            let dir: Float = s.steer > 0 ? -1 : 1      // snow flies to the outside of the turn
            while n > 1 {
                n -= 1
                let out = side * dir * particles.random(0.6...3.6) * (0.4 + slide * 0.16 + edge * 0.35) + V3(0, particles.random(0.9...4.4) * (0.5 + slide * 0.09 + edge * 0.35), 0)
                let from = s.position + side * dir * particles.random(0.1...0.38) - fwd * particles.random(-0.3...0.5) + V3(0, 0.05, 0)
                particles.emit(from, s.velocity * particles.random(0.4...0.75) + out, size: particles.random(0.04...0.23), life: particles.random(0.4...1.05),
                               color: V4(1, 1, 1, particles.random(0.25...0.75)))
            }
        } else { lastTrail = nil }
        if s.boost > 0 {        // a warm slipstream
            for side in [Float(-1), 1] {
                particles.emit(s.position + V3(cos(s.heading), 0, sin(s.heading)) * (side * 0.34) - fwd * 0.6 + V3(0, 0.35, 0), s.velocity * 0.25 + V3(particles.random(-0.4...0.4), particles.random(-0.1...0.6), 0),
                               size: particles.random(0.05...0.10), life: 0.35, color: V4(4.5, 1.9, 0.4, 0.8))
            }
        }
        particles.update(dt, into: &scene.particles, course: course)
    }

    private func moveCamera(_ s: RacerState, _ dt: Float) {
        let target: V3, look: V3
        let moving = s.speed > 2 ? simd_normalize(V3(s.velocity.x, 0, s.velocity.z) + RacerState.direction(s.heading) * 2) : RacerState.direction(s.heading)
        var stiffness: Float = 7
        if phase == .title {
            let a = clock * 0.16 + 2.5, r: Float = 5.2
            target = s.position + V3(sin(a) * r, 1.7 + 0.5 * sin(clock * 0.23), cos(a) * r); look = s.position + V3(-cos(a), 0, sin(a)) * 1.5 + V3(0, 0.75, 0); stiffness = 9    // racer sits right of the title
        } else if racer.state.finished {
            let a = finishClock * 0.35 + 0.5
            target = s.position + V3(sin(a) * 4.6, 1.5, cos(a) * 4.6); look = s.position + V3(0, 0.55, 0); stiffness = 2.5
        } else {
            let back = 3.9 + 1.2 * smoothstep(8, 32, s.speed)
            let slope = clamp(s.velocity.y / max(6, s.speed), -0.65, 0.2)
            target = s.position - moving * back + V3(0, 1.85 - slope * back * 0.80, 0)
            look = s.position + moving * 7.5 + V3(0, 0.65 + slope * 6.2, 0)
        }
        let wantFOV: Float = phase == .title ? 0.86 : 0.98 + 0.30 * smoothstep(8, 34, s.speed)
        if !cameraReady { cameraPos = target; cameraDir = simd_normalize(look - target); fov = wantFOV; cameraReady = true }
        else {
            // Follow in the racer's frame so the camera never lags behind at speed.
            if phase != .paused { cameraPos += s.velocity * dt * (racer.state.finished && phase != .title ? 0.6 : 1) }
            let k = 1 - exp(-stiffness * dt)
            cameraPos += (target - cameraPos) * V3(k, 1 - exp(-stiffness * 0.8 * dt), k)
            cameraDir = simd_normalize(simd_mix(cameraDir, simd_normalize(look - cameraPos), V3(repeating: 1 - exp(-10 * dt))))
            fov += (wantFOV - fov) * (1 - exp(-2.5 * dt))
        }
        cameraPos.y = max(cameraPos.y, course.surface(x: cameraPos.x, z: cameraPos.z).height + 0.75)
        shake = max(0, shake - dt * 1.7)
        let j = shake * shake * 0.35
        scene.camera = cameraPos + V3(sin(clock * 71), sin(clock * 83 + 1), sin(clock * 67 + 2)) * j
        scene.forward = cameraDir
        scene.roll = phase == .title ? 0 : lean * 0.16
        scene.fov = fov
    }

    private func updateHUD(_ s: RacerState, _ dt: Float) {
        messageClock -= dt
        if message != nil, messageClock <= 0 { message = nil }
        hudClock += dt
        guard hudClock > 1 / 15, phase != .title else { return }     // text does not need 120 updates a second
        hudClock = 0
        let new = HUD(time: s.elapsed, fish: s.fishCount, speed: Int(s.speed * 3.6), progress: clamp(s.distance / course.length, 0, 1), count: hud.count,
                      canPaddle: !s.airborne && s.speed < Racer.paddleLimit * 0.92,
                      boost: (s.boost * 5).rounded() / 5, superJump: (s.superJump * 5).rounded() / 5, magnet: (s.magnet * 5).rounded() / 5)
        if new != hud { hud = new }
    }
}
