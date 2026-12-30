import Foundation
import Observation
import simd
import SnowCore

@MainActor @Observable
final class Game {
    enum Phase: Equatable { case title, tutorial, countdown, racing, paused, finished }
    struct HUD: Equatable { var time: Float = 0, fish = 0, speed = 0, progress: Float = 0, count = 3, canPaddle = true, boost: Float = 0, superJump: Float = 0, magnet: Float = 0
        /// For the route map: across and down the course, and the line taken so far.
        var place = SIMD2<Float>.zero, ghost: SIMD2<Float>?, trail: [SIMD2<Float>] = [] }
    /// How the title screen looks at the demo run: from behind, down the track, as in a race. Dragging turns and lifts the view and
    /// pinching zooms; a few seconds after being let go it swings back. `follow` is 1 behind the racer and 0 while looking around.
    struct Orbit { var turn: Float = 0, lift: Float = 0.2, zoom: Float = 1, follow: Float = 1, held = false, moved = false, rest: Float = 0, spin: Float = 0 }
    /// Where a race is seen from. The camera button steps through them in this order.
    enum View: Int, CaseIterable {
        case behind, high, eyes
        var name: String { switch self { case .behind: "Behind"; case .high: "High and far"; case .eyes: "First person" } }
    }
    private(set) var view = View(rawValue: UserDefaults.standard.integer(forKey: "view")) ?? .behind
    func nextView() {
        let old = view; view = View(rawValue: view.rawValue + 1) ?? .behind; UserDefaults.standard.set(view.rawValue, forKey: "view")
        if old == .eyes || view == .eyes { cameraReady = false }        // cut, rather than fly through the racer
    }
    struct Result: Equatable { var time: Float, fish: Int, tricks: Int, best: Float?, isBest: Bool, board: Leaderboard }        // best is the time to beat, before this run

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
    @ObservationIgnored private(set) lazy var map = RouteMap(course)
    @ObservationIgnored private var orbit = Orbit()
    @ObservationIgnored private var ghostPlace: SIMD2<Float>?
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
    @ObservationIgnored private var cameraPos = V3.zero
    @ObservationIgnored private var cameraDir = V3(0, 0, -1)
    @ObservationIgnored private var cameraReady = false
    @ObservationIgnored private var wide: Float = 0         // 0 close behind, 1 high and far
    @ObservationIgnored private var shake: Float = 0
    @ObservationIgnored private var fov: Float = 1.05
    @ObservationIgnored private var puppet = Puppet()
    @ObservationIgnored private var ghostPuppet = Puppet()
    /// The run to race against, the one being recorded, and seconds since the start.
    @ObservationIgnored var ghost: GhostRun?
    @ObservationIgnored private var recording = GhostRun(character: 0)
    @ObservationIgnored private var runClock: Float = 0
    @ObservationIgnored private var lastTrick: Flick?
    @ObservationIgnored private var lastTrail: V3?
    @ObservationIgnored private var hudClock: Float = 0
    @ObservationIgnored private var messageClock: Float = 0
    @ObservationIgnored private var route = 0        // the branch we are on, 0 for the main run

    init(course: Course, input: InputController, audio: AudioEngine?) {
        self.course = course; self.input = input; self.audio = audio
        racer = Racer(course: course, handling: Character.selected.handling); previous = racer.state
        ghost = GhostStore.load(course.spec.recordKey)
    }

    private var bestKey: String { "best.\(course.spec.recordKey)" }
    var best: Float? { let v = UserDefaults.standard.float(forKey: bestKey); return v > 0 ? v : nil }

    // MARK: Flow

    /// The first race opens with the controls; after that they are in Settings.
    func start() {
        reset()
        if UserDefaults.standard.bool(forKey: "seenTutorial") || forceAutopilot { beginCountdown() } else { phase = .tutorial }
    }
    func finishTutorial() { UserDefaults.standard.set(true, forKey: "seenTutorial"); beginCountdown() }
    private func beginCountdown() { countdown = 3.2; phase = .countdown; input.recenter() }
    /// Turns the title view by a drag, in points.
    func look(dx: Float, dy: Float, dt: Float) {
        orbit.held = true; orbit.moved = true; orbit.rest = 0
        orbit.turn -= dx * 0.0075; orbit.lift = clamp(orbit.lift + dy * 0.005, 0.05, 1.10)
        if dt > 0 { orbit.spin = lerp(orbit.spin, clamp(-dx * 0.0075 / dt, -4, 4), 0.4) }
    }
    func zoom(by k: Float) { orbit.held = true; orbit.moved = true; orbit.rest = 0; orbit.spin = 0; orbit.zoom = clamp(orbit.zoom / max(0.2, k), 0.6, 5) }
    func endLook() { orbit.held = false }
    func pause() { if phase == .racing || phase == .countdown { phase = .paused } }
    func resume() { if phase == .paused { phase = racer.state.elapsed > 0 ? .racing : .countdown } }
    func quit() { reset(); phase = .title }
    func returnToRun() { racer.respawn(); lastTrail = nil; resume() }

    @ObservationIgnored private var paddleFeel = PaddleFeel()

    private func reset() {
        racer = Racer(course: course, handling: character.handling); previous = racer.state
        recording = GhostRun(character: character.rawValue); runClock = 0; puppet = Puppet(); ghostPuppet = Puppet()
        accumulator = 0; result = nil; message = nil; finishClock = 0; route = 0
        scene.resetTrail = true; lastTrail = nil; cameraReady = false
        hud = HUD(); shake = 0; paddleFeel = PaddleFeel()
    }

    // MARK: Per-frame update

    func frame(_ rawDT: Float) -> SceneFrame {
        let dt = min(rawDT, 0.1)
        if input.consumePause() { phase == .paused ? resume() : pause() }
        if input.consumeView(), phase == .racing || phase == .countdown { nextView() }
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
            let steered = script == nil && phase != .title && !forceAutopilot
            var control = script.map { $0(racer.state) } ?? (!steered
                ? pilot.input(for: racer.state, on: course, collected: racer.collected) : input.poll(airborne: racer.state.airborne))
            // A finger already down at the start feels it as the race begins.
            if let cue = paddleFeel.update(held: steered && control.paddle && phase == .racing && !racer.state.finished, speed: racer.state.speed, airborne: racer.state.airborne) { input.haptic(cue) }
            while accumulator >= Racer.dt {
                previous = racer.state
                racer.step(control)
                if phase == .racing { recording.record(racer.state); runClock += Racer.dt }
                accumulator -= Racer.dt
                control.flick = nil
            }
        }
        handleEvents()
        if racer.state.finished { finishClock += dt }
        if phase == .racing, racer.state.finished, finishClock > 1.4 { finish() }

        let s = interpolated(accumulator / Racer.dt)
        scene.player = puppet.pose(s, as: character, dt: dt, time: clock, course: course)
        scene.others = ghostVisual(s, dt).map { [$0] } ?? []
        effects(s, dt)
        moveCamera(s, dt)
        updateHUD(s, dt)
        #if DEBUG
        rehearse()
        #endif
        audio?.update(speed: phase == .title ? s.speed * 0.4 : s.speed, slip: abs(s.slip), ice: s.ice, airborne: s.airborne)

        if let c = cameraOverride?(s) { (scene.camera, scene.forward, scene.fov) = c; scene.roll = 0 }
        scene.time = clock
        scene.racerPosition = s.position
        scene.collected = racer.collected
        scene.takenPowers = racer.takenPowers
        scene.pulled = Dictionary(uniqueKeysWithValues: racer.pulled.map { ($0.fish, V4(racer.position(of: $0), $0.progress)) })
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
        var runs = Leaderboard.load(course.spec.recordKey)
        if runs.isEmpty, let old { runs = [BestRun(time: old, racer: ghost.flatMap { abs($0.time - old) < 0.01 ? $0.character : nil })] }      // set before runs were listed
        let run = BestRun(time: time, racer: character.rawValue), board = Leaderboard(runs, adding: run)
        if !forceAutopilot { Leaderboard.save(runs + [run], course: course.spec.recordKey) }
        if isBest, !forceAutopilot { UserDefaults.standard.set(time, forKey: bestKey) }
        // Best times from before ghosts existed have no recording, so compare with the ghost itself.
        if !forceAutopilot, ghost.map({ time < $0.time }) ?? true { recording.time = time; ghost = recording; GhostStore.save(recording, course: course.spec.recordKey) }
        result = Result(time: time, fish: racer.state.fishCount, tricks: racer.state.tricks, best: old, isBest: isBest, board: board)
        phase = .finished
    }

    private func say(_ text: String) { message = text; messageClock = 0.75 }

    private func handleEvents() {
        let live = phase == .racing, v = racer.state.velocity, p = racer.state.position
        for e in racer.events {
            if case .tricked(let f) = e { lastTrick = f }
            switch e {
            case .jumped(let power):
                particles.burst(at: p, velocity: v, count: 14 + Int(power * 16), power: 1.6 + power)
                if live { audio?.play(.jump); input.haptic(0.35) }
            case .landed(let hit):
                puppet.squash = min(1, hit / 9); shake = max(shake, min(0.5, hit * 0.035))
                particles.burst(at: p, velocity: v, count: Int(min(90, 14 + hit * 9)), power: 1.2 + hit * 0.32)
                if live { audio?.play(.land, volume: min(1, 0.25 + hit / 10)); input.haptic(min(1, hit / 9)) }
            case .hitTree(let hit), .hitRock(let hit):
                shake = max(shake, min(1, hit * 0.08)); puppet.spin = 1
                particles.burst(at: p + V3(0, 0.6, 0), velocity: .zero, count: 70, power: 3.5)
                if live { audio?.play(.crash); input.haptic(1) }
            case .fish(let i):
                particles.sparkle(at: simd_distance(course.fish[i], p) < 2.5 ? course.fish[i] : p + V3(0, 0.5, 0), velocity: v)
                if live { audio?.play(.fish); input.haptic(0.2) }
            case .power(let i):
                let kind = course.powerUps[i].kind
                particles.sparkle(at: course.powerUps[i].position, velocity: v); particles.sparkle(at: course.powerUps[i].position, velocity: v)
                if live { audio?.play(.power); input.haptic(0.5); say(kind == .speed ? "Speed boost!" : kind == .jump ? "Super jump!" : "Fish magnet!") }
            case .tricked: if live { audio?.play(.whoosh) }
            case .landedTricks(let n):
                particles.sparkle(at: p + V3(0, 0.5, 0), velocity: v)
                if live { audio?.play(.power); input.haptic(0.6); say(n > 1 ? "\(n)x combo boost!" : "\(lastTrick.map(character.name(of:)) ?? "Trick") boost!") }
            case .noRoom: puppet.wobble = 1; if live { input.haptic(0.2) }
            case .tumbled:
                shake = max(shake, 0.7); puppet.spin = 1
                particles.burst(at: p, velocity: v, count: 60, power: 3)
                if live { audio?.play(.crash); input.haptic(1); say("Oof!") }
            case .comboLost: if live { say("Combo lost!") }
            case .fell:
                particles.burst(at: p, velocity: v * 0.3, count: 40, power: 2)
                if live { audio?.play(.whoosh); input.haptic(1); say("Whoops!") }
            case .finished:
                if live { audio?.play(.finish); say("Finish!") }
            case .respawned: lastTrail = nil; cameraReady = false
            }
        }
        racer.events.removeAll(keepingCapacity: true)
    }

    /// The best run, faint when it would get in the way.
    private func ghostVisual(_ s: RacerState, _ dt: Float) -> RacerVisual? {
        ghostPlace = nil
        guard phase == .countdown || phase == .racing, let ghost, let who = Character(rawValue: ghost.character),
              let g = ghost.state(at: runClock, on: course) else { return nil }
        var v = ghostPuppet.pose(g, as: who, dt: dt, time: clock + 1.7, course: course)
        ghostPlace = SIMD2(g.position.x, g.distance)
        let gap = simd_distance(g.position, s.position)
        guard gap > 0.7, simd_distance(g.position + V3(0, 0.4, 0), cameraPos) > 1.8 else { return nil }
        v.ghost = gap < 2.5 ? 2 : gap < 4.5 ? 3 : 4
        return v
    }

    private func effects(_ s: RacerState, _ dt: Float) {
        scene.stamps.removeAll(keepingCapacity: true)
        let slide = abs(s.slip), fwd = RacerState.direction(s.heading), up = s.tubed && !s.airborne ? s.normal : V3(0, 1, 0), onWall = up.y < 0.7
        let side = onWall ? simd_normalize(simd_cross(V3(0, 0, -1), up)) : V3(cos(s.heading), 0, sin(s.heading))
        let under = course.ground(x: s.position.x, z: s.position.z, y: s.position.y), gap = s.position.y - under.height
        if s.falling == 0, !s.airborne || gap < 0.09 {
            if under.deck || onWall { lastTrail = nil } else if let l = lastTrail, simd_distance(l, s.position) < 4, simd_distance(l, s.position) > 0.0005 {
                let deep = lerp(0.105, 0.018, s.ice), w = 0.27 + min(0.22, slide * 0.03)
                scene.stamps.append(TrailStamp(a: V4(l.x, l.z, s.position.x, s.position.z), b: V4(w, deep, deep * 0.55, 0)))
            }
            if !under.deck, !onWall { lastTrail = s.position }
            let edge = abs(s.steer) * smoothstep(6, 20, s.speed)
            let amount = (min(slide, 9) * 0.14 + edge * 0.75 + (s.braking ? 0.7 : 0.05)) * min(1, s.speed / 11) * lerp(1, 0.3, s.ice)
            var n = amount * 340 * dt + particles.random(0...1)
            let dir: Float = s.steer > 0 ? -1 : 1      // snow flies to the outside of the turn
            while n > 1 {
                n -= 1
                let out = side * dir * particles.random(0.6...3.6) * (0.4 + slide * 0.16 + edge * 0.35) + up * (particles.random(0.9...4.4) * (0.5 + slide * 0.09 + edge * 0.35))
                let from = s.position + side * dir * particles.random(0.1...0.38) - fwd * particles.random(-0.3...0.5) + up * 0.05
                particles.emit(from, s.velocity * particles.random(0.4...0.75) + out, size: particles.random(0.04...0.23), life: particles.random(0.4...1.05),
                               color: V4(1, 1, 1, particles.random(0.25...0.75)))
            }
        } else { lastTrail = nil }
        if s.boost > 0 {        // a warm slipstream
            for side in [Float(-1), 1] {
                particles.emit(s.position + simd_cross(simd_normalize(s.velocity + V3(0, 0, -0.01)), up) * (side * 0.34) - fwd * 0.6 + up * 0.35, s.velocity * 0.25 + V3(particles.random(-0.4...0.4), particles.random(-0.1...0.6), 0),
                               size: particles.random(0.05...0.10), life: 0.35, color: V4(4.5, 1.9, 0.4, 0.8))
            }
        }
        particles.update(dt, into: &scene.particles, course: course)
    }

    /// Whether the racer went into the last tube, or over it.
    @ObservationIgnored private var tubed = false
    @ObservationIgnored private var roll: Float = 0

    private func moveCamera(_ s: RacerState, _ dt: Float) {
        let target: V3, look: V3
        let onWall = s.tubed && s.normal.y < 0.7      // where the heading is measured across the wall
        let moving = s.speed > 2 ? simd_normalize(V3(s.velocity.x, 0, s.velocity.z) + (onWall ? .zero : RacerState.direction(s.heading) * 2)) : RacerState.direction(s.heading)
        // In a tube the camera tips a little with the racer. A sine, so that it never jumps on the way round.
        roll += ((s.tubed && !s.airborne ? s.normal.x * 0.30 : 0) - roll) * (1 - exp(-5 * dt))
        let above = s.tubed && !s.airborne ? s.normal : V3(0, 1, 0)
        var stiffness: Float = 7
        let eyes = view == .eyes && phase != .title && !racer.state.finished
        // Under a roof the high view comes down behind the racer.
        if course.inTube(s.position) != nil { tubed = s.tubed }
        let roofed = [-10, 0, 12].contains { ahead in (ahead > 0 || tubed) && course.tunnelPath(s.distance + ahead).map { $0.covered && abs(s.position.x - $0.x) < Tunnel.half + 6 && s.position.y < $0.floor + Tunnel.headroom } ?? false }
        let wantWide: Float = view == .high && !roofed ? 1 : 0
        wide = cameraReady ? wide + (wantWide - wide) * (1 - exp(-3 * dt)) : wantWide
        if phase == .title {
            let slope = clamp(s.velocity.y / max(6, s.speed), -0.65, 0.2)
            if !orbit.held { orbit.rest += dt; orbit.turn += orbit.spin * dt; orbit.spin *= exp(-3.5 * dt); if orbit.rest > 4 { orbit.moved = false } }
            let ease = cameraReady ? 1 - exp(-(orbit.moved ? 8 : 2.5) * dt) : 1
            orbit.follow += ((orbit.moved ? 0 : 1) - orbit.follow) * ease
            if !orbit.moved {
                orbit.turn += wrapAngle(atan2(-moving.x, -moving.z) - orbit.turn) * ease; orbit.lift += (0.30 - slope * 0.75 - orbit.lift) * ease; orbit.zoom += (1 - orbit.zoom) * ease
            }
            let a = orbit.turn, e = orbit.lift, r = lerp(5.2, 7.2, orbit.follow) * orbit.zoom * (1 + 3.2 * (1 - orbit.follow) * smoothstep(0.30, 1.15, e))      // from higher up, from farther back
            target = s.position + V3(sin(a) * cos(e) * r, 0.75 + sin(e) * r, cos(a) * cos(e) * r)
            let round = s.position + V3(0, 0.42, 0) + V3(sin(a) * sin(e), -cos(e), cos(a) * sin(e)) * (0.09 * r), ahead = s.position + moving * 7.5 + V3(0, slope * 6.2 - 2.5, 0)
            look = simd_mix(round, ahead, V3(repeating: orbit.follow)); stiffness = orbit.held ? 22 : 9      // aims low, so the racer sits above the buttons
        } else if racer.state.finished {
            let a = finishClock * 0.35 + 0.5
            target = s.position + V3(sin(a) * 4.6, 1.5, cos(a) * 4.6); look = s.position + V3(0, 0.55, 0); stiffness = 2.5
        } else if eyes {
            let slope = clamp(s.velocity.y / max(6, s.speed), -0.65, 0.35)
            target = s.position + moving * 0.35 + above * 0.80; look = target + moving * 10 + V3(0, slope * 8.5 - 0.6, 0); stiffness = 30
        } else {
            let back = lerp(3.9, 7.6, wide) + lerp(1.2, 2.0, wide) * smoothstep(8, 32, s.speed)
            let slope = clamp(s.velocity.y / max(6, s.speed), -0.65, 0.2)
            target = s.position - moving * back + above * lerp(1.85, 4.2, wide) - V3(0, slope * back * 0.80, 0)
            look = s.position + moving * 7.5 + above * 0.65 + V3(0, slope * 6.2, 0)
        }
        let wantFOV: Float = phase == .title ? 0.86 : (eyes ? 1.08 : 0.98) + 0.30 * smoothstep(8, 34, s.speed)
        if !cameraReady { cameraPos = target; cameraDir = simd_normalize(look - target); fov = wantFOV; cameraReady = true }
        else {
            // Follow in the racer's frame so the camera never lags behind at speed.
            if phase != .paused { cameraPos += s.velocity * dt * (racer.state.finished && phase != .title ? 0.6 : 1) }
            let k = 1 - exp(-stiffness * dt)
            cameraPos += (target - cameraPos) * V3(k, 1 - exp(-stiffness * 0.8 * dt), k)
            cameraDir = simd_normalize(simd_mix(cameraDir, simd_normalize(look - cameraPos), V3(repeating: 1 - exp(-10 * dt))))
            fov += (wantFOV - fov) * (1 - exp(-2.5 * dt))
        }
        // Inside the bobsled run the camera stays under the roof with the racer.
        if phase != .title || orbit.follow > 0.5, let t = course.tunnelPath(-cameraPos.z), t.covered, abs(cameraPos.x - t.x) < 7 {
            let dx = cameraPos.x - t.x, side = s.position.x - t.x
            if tubed { if abs(side) < Tunnel.half + 6 { cameraPos.x = clamp(cameraPos.x, t.x - 3, t.x + 3); cameraPos.y = min(cameraPos.y, t.floor + 4.2) } }
            else if t.onRun, abs(dx) < 5.6, cameraPos.y < t.floor + Tunnel.shell(dx) + 0.8 {      // over it, or beside it, the camera stays out
                if abs(side) < Tunnel.half + 0.3 { cameraPos.y = t.floor + Tunnel.shell(dx) + 0.8 } else { cameraPos.x = t.x + (side > 0 ? 5.6 : -5.6) }
            }
        }
        cameraPos.y = max(cameraPos.y, course.surface(x: cameraPos.x, z: cameraPos.z).height + (eyes ? 0.5 : 0.75))
        scene.hidesPlayer = view == .eyes && phase != .title && (eyes || simd_distance(cameraPos, s.position + V3(0, 0.4, 0)) < 1.8)
        shake = max(0, shake - dt * 1.7)
        let j = shake * shake * 0.35
        scene.camera = cameraPos + V3(sin(clock * 71), sin(clock * 83 + 1), sin(clock * 67 + 2)) * j
        scene.forward = cameraDir
        scene.roll = phase == .title ? 0 : puppet.lean * 0.16 + roll
        scene.fov = fov
    }

    #if DEBUG
    /// `--messages` swaps through every message, short to long, so tests can check that none is cut off.
    @ObservationIgnored private var rehearsal: Int? = CommandLine.arguments.contains("--messages") ? 0 : nil
    private func rehearse() {
        guard phase == .racing, let n = rehearsal, Int(runClock / 0.9) > n else { return }
        let tricks = Character.allCases.map { "\($0.signature) boost!" } + [Flick.up, .down, .left, .right].map { "\(character.name(of: $0)) boost!" }
        let routes = Courses.all.flatMap { $0.branches.map(\.name) }.filter { !$0.isEmpty }
        let all = (routes + tricks + ["Speed boost!", "Super jump!", "Fish magnet!", "12x combo boost!", "Finish!"]).flatMap { ["Oof!", $0] }
        say(all[n % all.count]); rehearsal = n + 1
    }
    #endif

    private func updateHUD(_ s: RacerState, _ dt: Float) {
        messageClock -= dt
        if message != nil, messageClock <= 0 { message = nil }
        hudClock += dt
        guard hudClock > 1 / 15, phase != .title else { return }     // text does not need 120 updates a second
        hudClock = 0
        var trail = hud.trail; let place = SIMD2(s.position.x, s.distance)
        while let l = trail.last, l.y > place.y { trail.removeLast() }      // put back on the run after a fall
        if place.y - (trail.last?.y ?? -.infinity) > 5 { trail.append(place) }
        if trail.count > 40 { trail.removeFirst(trail.count - 40) }        // the map only shows the last 100 m or so
        let new = HUD(time: s.elapsed, fish: s.fishCount, speed: Int(s.speed * 3.6), progress: clamp(s.distance / course.length, 0, 1), count: hud.count,
                      canPaddle: !s.airborne && s.speed < PaddleFeel.enough,
                      boost: (s.boost * 5).rounded() / 5, superJump: (s.superJump * 5).rounded() / 5, magnet: (s.magnet * 5).rounded() / 5,
                      place: place, ghost: ghostPlace, trail: trail)
        if new != hud { hud = new }
        // Name a side route once clearly on it, without talking over a trick or pickup.
        let lane = course.nearestLane(x: s.position.x, d: s.distance), main = course.lane(0, s.distance)
        if lane.index == 0 { route = 0 }
        else if lane.index != route, message == nil, phase == .racing, let main, abs(s.position.x - main.x) > main.half {
            route = lane.index
            let name = course.spec.branches[lane.index - 1].name
            if !name.isEmpty { say(name) }
        }
    }
}
