import Foundation
import simd

/// A flick: up jumps when on the snow; in the air each direction is a trick.
public enum Flick: Int, Sendable, CaseIterable {
    case up, down, left, right
    /// Each character's own move, from a quick tap in the air.
    case signature
}

public struct RacerInput: Sendable, Equatable {
    /// Set for a single step.
    public var flick: Flick?
    public var steer: Float = 0          // -1 left ... 1 right
    public var brake = false, paddle = false, jump = false
    public init(steer: Float = 0, brake: Bool = false, paddle: Bool = false, jump: Bool = false, flick: Flick? = nil) {
        self.flick = flick
        self.steer = steer; self.brake = brake; self.paddle = paddle; self.jump = jump
    }
}

public enum RacerEvent: Sendable, Equatable {
    case jumped(Float), landed(Float), hitTree(Float), hitRock(Float), fish(Int), power(Int), tricked(Flick), landedTricks(Int), noRoom, tumbled, comboLost, fell, finished, respawned
}

/// Everything about a racer that a replay, ghost or remote player needs.
public struct RacerState: Sendable {
    public var position = SIMD3<Float>(0, 0, 0), velocity = SIMD3<Float>(0, 0, 0)
    /// Radians; 0 faces downhill, positive turns right.
    public var heading: Float = 0
    public var steer: Float = 0
    public var normal = SIMD3<Float>(0, 1, 0)
    public var airborne = false, airTime: Float = 0
    public var charge: Float = 0, charging = false
    public var braking = false, paddling = false
    public var stun: Float = 0, slip: Float = 0, ice: Float = 0
    public var elapsed: Float = 0, fishCount = 0, finished = false
    /// Seconds left on each effect.
    public var boost: Float = 0, superJump: Float = 0, magnet: Float = 0
    public var trick: Flick?
    /// 0...1 through the current trick.
    public var trickProgress: Float = 0
    /// Tricks finished during this flight, and over the whole race.
    public var combo = 0, tricks = 0
    /// Inside a tube, where the walls and the roof can be ridden too.
    public var tubed = false
    /// Seconds spent dropping into a pit; 0 when not.
    public var falling: Float = 0
    public var speed: Float { simd_length(velocity) }
    public var distance: Float { -position.z }
    public static func direction(_ h: Float) -> SIMD3<Float> { SIMD3(sin(h), 0, -cos(h)) }
}

/// Fixed-step, renderer-independent simulation of one racer.
public struct Racer: Sendable {
    public static let dt: Float = 1 / 120
    /// Paddling pushes hardest from a standstill and fades to nothing at this speed (m/s).
    public static let paddleLimit: Float = 12
    static let trickDuration: Float = 0.62, signatureDuration: Float = 0.85
    /// Low down, the signature move speeds up to fit the air that is left, but never beyond this.
    static let quickestSignature: Float = 0.5
    private var trickLength: Float?
    static let noseDrop: Float = 0.20
    static let gravity = SIMD3<Float>(0, -9.81, 0)

    public let course: Course, handling: Handling
    public internal(set) var state = RacerState()
    public private(set) var collected: [Bool]
    public var events: [RacerEvent] = []
    public private(set) var takenPowers: [Bool]
    /// Fish the magnet is reeling in.
    public struct Pulled: Sendable { public var fish: Int, progress: Float = 0 }
    public private(set) var pulled: [Pulled] = []
    static let magnetReach: Float = 12, pullTime: Float = 0.5
    private var stuck: Float = 0, queued: Flick?, queueTime: Float = 0, pressedInAir = false, reward: Float = 0
    /// A landed combo only counts for good after a clean moment on the snow.
    static let comboGrace: Float = 1.2
    /// What each trick in a landed combo is worth: metres per second at once, and seconds of boost after.
    static let trickKick: Float = 1.8, trickBoost: Float = 1.2, boostLimit: Float = 6, topSpeed: Float = 44
    private var unsettled: (time: Float, tricks: Int, boost: Float) = (0, 0, 0)

    public init(course: Course, handling: Handling = Handling()) {
        self.course = course; self.handling = handling
        collected = Array(repeating: false, count: course.fish.count)
        takenPowers = Array(repeating: false, count: course.powerUps.count)
        let x = course.center(0), s = course.surface(x: x, z: 0)
        state.position = SIMD3(x, s.height, 0)
        state.normal = s.normal
    }

    /// Carries on from a recorded moment. Lets the Android version be checked against this one.
    public init(course: Course, handling: Handling, from state: RacerState) { self.init(course: course, handling: handling); self.state = state }

    public mutating func step(_ input: RacerInput) {
        let dt = Self.dt
        if !state.finished { state.elapsed += dt }
        if state.falling > 0 { fall(dt); return }
        state.stun = max(0, state.stun - dt)
        unsettled.time -= dt
        if unsettled.time <= 0 { unsettled = (0, 0, 0) }
        state.boost = max(0, state.boost - dt); state.superJump = max(0, state.superJump - dt); state.magnet = max(0, state.magnet - dt)
        let control: Float = state.stun > 0 ? 0.35 : 1
        let wanted = state.finished ? 0 : clamp(input.steer, -1, 1) * control
        state.steer += (wanted - state.steer) * min(1, dt * 11)
        state.braking = input.brake || state.finished
        state.paddling = input.paddle && !state.airborne && !state.finished

        if state.airborne { air(dt) } else { ground(input, dt) }
        // A flick from the snow is one jump; only sideways and down flicks carry on into a trick.
        var flick = state.finished ? nil : input.flick
        if let f = flick, !state.airborne {
            leap(max(state.charge, f == .up ? 0.75 : 0.4))
            if f == .up { flick = nil }
        } else { updateJump(input, dt) }
        updateTricks(flick, dt)
        state.position += state.velocity * dt
        if let rim = course.pitRim(x: state.position.x, z: state.position.z), state.position.y < rim - 1.3,
           !course.ground(x: state.position.x, z: state.position.z, y: state.position.y).deck {
            loseCombo(); state.falling = dt; state.airborne = true; events.append(.fell); return
        }
        enterOrLeaveTube()
        if state.tubed { tubeContact() } else { contact(dt); ride(dt) }
        collide()
        collectFish()
        collectPowers()

        if !state.finished, state.distance >= course.length { state.finished = true; events.append(.finished) }
        let lost = course.powder(x: state.position.x, z: state.position.z) > 0.8
        stuck = state.speed < 1.2 && lost && !state.finished ? stuck + dt : 0
        if stuck > 3.5 { respawn() }
    }

    public mutating func respawn() {
        // Never put anyone back over a pit.
        var d = state.distance
        for p in course.pits where d > p.d - 12 && d < p.end + 6 { d = p.end + 6 }
        let z = -d, x = course.nearestLane(x: state.position.x, d: d).x, s = course.surface(x: x, z: z)
        state.position = SIMD3(x, s.height, z); state.normal = s.normal
        state.velocity = .zero; state.heading = 0; state.airborne = false; state.stun = 0
        state.charge = 0; state.charging = false
        state.trick = nil; state.combo = 0; queued = nil; reward = 0; unsettled = (0, 0, 0); state.falling = 0; state.boost = 0; state.airTime = 0; state.tubed = false
        stuck = 0
        events.append(.respawned)
    }

    private mutating func fall(_ dt: Float) {
        state.falling += dt; state.airTime += dt
        state.velocity += Self.gravity * dt
        state.velocity.x *= 1 - 3 * dt; state.velocity.z *= 1 - 3 * dt      // the far wall is not far away
        state.position += state.velocity * dt
        if state.falling > 0.75 { respawn() }
    }

    // MARK: Inside a tube

    /// The speed it takes to stay on a wall that leans over, up to upside down on the roof.
    static func wallSpeed(_ n: SIMD3<Float>) -> Float { n.y > 0.25 ? 0 : 8 + 6 * clamp((0.25 - n.y) / 1.25, 0, 1) }

    private mutating func enterOrLeaveTube() {
        let t = course.tunnelPath(state.distance)
        if state.tubed {
            guard t?.covered != true || state.finished else { return }
            state.tubed = false
            if state.normal.y < 0.9 { faceForwards() }
            guard !state.airborne, state.normal.y < 0.7 else { return }
            // Shot out of the end from a wall or the roof: mostly forwards, to come down on the run.
            state.velocity.x = clamp(state.velocity.x, -5, 5); state.velocity.y = min(state.velocity.y, 3)
            state.airborne = true; state.airTime = 0.12; state.normal = SIMD3(0, 1, 0)
        } else if let t, t.covered, !state.finished {
            let dx = abs(state.position.x - t.x), up = state.position.y - t.floor
            state.tubed = up < Tunnel.shell(dx) - 0.5 && dx < Tunnel.half + (t.onRun ? 0.25 : 0.6)
        }
    }

    /// Turns the heading, which on a wall is measured across it, back into one on the ground.
    private mutating func faceForwards() {
        if simd_length(SIMD2(state.velocity.x, state.velocity.z)) > 1 { state.heading = atan2(state.velocity.x, -state.velocity.z) }
    }

    /// Slides round the inside of the tube, right over the top when fast enough. Nothing gets out through it.
    private mutating func tubeContact() {
        guard let w = course.tubeWall(state.position) else { return }
        let n = w.normal, vn = simd_dot(state.velocity, n)
        if state.airborne {
            guard w.depth >= 0 else { return }
            state.position += n * w.depth
            guard vn < 0 else { return }
            state.velocity -= n * vn
            if n.y < -0.25 { return }       // a jump that reaches the roof just drops back
            if state.airTime > 0.3 { events.append(.landed(-vn)) }
            state.airborne = false; state.airTime = 0; state.normal = n
            if n.y < 0.9 {
                let along = simd_normalize(w.axis - n * simd_dot(w.axis, n)), right = simd_cross(along, n)
                if state.speed > 1 { state.heading = wrapAngle(atan2(w.axis.x, -w.axis.z) + atan2(simd_dot(state.velocity, right), simd_dot(state.velocity, along))) }
            }
            settleTricks()
        } else if w.depth < -0.35 || state.speed < Self.wallSpeed(n) {
            if state.normal.y < 0.7 { faceForwards() }
            state.velocity += n * 0.5
            state.airborne = true; state.airTime = 0
        } else {
            let speed = simd_length(state.velocity); var v = state.velocity - n * vn; let kept = simd_length(v)
            if abs(vn) < 3, kept > 0.1 { v *= speed / kept }
            state.velocity = v; state.position += n * w.depth; state.normal = n
        }
    }

    /// Towards the racer's own up: away from the wall in a tube, otherwise straight up.
    private var overhead: SIMD3<Float> { state.tubed && !state.airborne ? state.normal : SIMD3(0, 1, 0) }

    /// The mouths of a tunnel pull you along too, and from outside its walls keep you out.
    private mutating func ride(_ dt: Float) {
        guard let t = course.tunnelPath(state.distance), !state.finished else { return }
        let dx = state.position.x - t.x, up = state.position.y - t.floor
        if t.covered, up > Tunnel.shell(dx) - 0.5 && (t.onRun || abs(dx) < Tunnel.ridable) || t.onRun && abs(dx) > Tunnel.half + 0.25 {      // outside: ride the roof, or slide off the wall
            guard abs(dx) >= Tunnel.ridable, abs(dx) < Tunnel.outside, up < Tunnel.headroom else { return }
            state.position.x += (dx > 0 ? 1 : -1) * min(0.12, Tunnel.outside - abs(dx))
            if state.velocity.x * dx < 0 { state.velocity.x *= -0.2 }
            return
        }
        guard abs(dx) < Tunnel.half + 0.6, up < Tunnel.headroom + 0.8 else { return }
        if t.open > 0.5, !state.airborne, !state.braking {
            state.velocity += RacerState.direction(state.heading) * (17 * max(0, 1 - state.speed / 50) * dt)
        }
    }

    private mutating func ground(_ input: RacerInput, _ dt: Float) {
        let n = state.normal
        let ice = course.iciness(x: state.position.x, z: state.position.z)
        let powder = course.powder(x: state.position.x, z: state.position.z)
        state.ice = ice
        var along = Self.gravity - n * simd_dot(Self.gravity, n)
        // In a tube, directions are measured across the wall, from the way the tube runs.
        let wall = state.tubed ? course.tubeWall(state.position) : nil
        let axis = wall.map { simd_normalize($0.axis - n * simd_dot($0.axis, n)) } ?? SIMD3(0, 0, -1), across = simd_cross(axis, n), runs = wall.map { atan2($0.axis.x, -$0.axis.z) } ?? 0
        func way(_ v: SIMD3<Float>) -> Float { wall == nil ? atan2(v.x, -v.z) : runs + atan2(simd_dot(v, across), simd_dot(v, axis)) }
        // Speed presses the racer to the wall, so steering can carry them up and over.
        let carve = wall == nil ? 0 : smoothstep(9, 18, state.speed) * abs(state.steer)
        if wall != nil { along -= across * (simd_dot(along, across) * 0.6 * carve) }
        // Too steep for edges to hold: a bank like that is slid down, whichever way the racer steers.
        let cliff = wall == nil ? smoothstep(0.27, 0.40, 1 - n.y) : 0
        var v = state.velocity + along * (simd_dot(along, state.velocity) > 0 ? handling.pull : 1) * dt

        // Steering turns the body; the edges then pull the velocity round to match.
        let speed = simd_length(v)
        var yaw = state.steer * lerp(2.1, 1.25, clamp(speed / 30, 0, 1)) * handling.turn
        if state.braking { yaw *= 1.45 }
        // You can carve across the hill, but steering alone never turns you round to face back up it.
        yaw *= wall == nil ? turnRoom : wallRoom(runs)
        // On a slope the nose drops towards the fall line, so banks lead back into the valley.
        let fallLine = way(along), steepness = wall == nil ? simd_length(SIMD2(along.x, along.z)) : simd_length(along)
        yaw += sin(clamp(wrapAngle(fallLine - state.heading), -.pi / 2, .pi / 2)) * steepness * Self.noseDrop * (1 - 0.5 * abs(state.steer) * (1 - cliff)) * (1 - 0.85 * carve)
        state.heading += yaw * dt
        if speed > 1.5 {
            state.heading += wrapAngle(way(v) - state.heading) * min(1, dt * lerp(2.6, 0.7, abs(state.steer)))
        }
        state.heading = wrapAngle(state.heading)

        let flat = RacerState.direction(state.heading), turn = state.heading - runs
        let fwd = wall == nil ? simd_normalize(flat - n * simd_dot(flat, n)) : axis * cos(turn) + across * sin(turn), side = simd_cross(fwd, n)
        var vf = simd_dot(v, fwd), vs = simd_dot(v, side)
        state.slip = vs
        let before = vs
        // Edges hold a carve, not your weight: on a steep bank, or barely moving, you slip down sideways.
        let sideways = abs(simd_dot(along, side))
        let hold = lerp(1, 0.25, smoothstep(1.2, 4, sideways) * (1 - 0.6 * abs(state.steer))) * lerp(0.15, 1, smoothstep(0, 7, speed)) * (1 - 0.9 * cliff)
        vs *= exp(-lerp(4.6, wall == nil ? 0.85 : 2.6, ice) * handling.grip * hold * dt)
        // A clean carve keeps most of its speed.
        if vf > 0 { vf = sqrt(vf * vf + 0.8 * (before * before - vs * vs)) }
        v = fwd * vf + side * vs

        let now = simd_length(v)
        if now > 0.01 {
            var decel = 9.81 * abs(n.y) * (lerp(0.035, 0.012, ice) + 0.16 * powder * handling.powder * smoothstep(1, 11, now))     // deep snow slows you, but never strands you
            decel += (state.charging ? 0.0030 : 0.0037) * handling.drag * now * now
            if state.braking { decel += lerp(7.5, 2.2, ice) }
            v *= max(0, now - decel * dt) / now
        }
        if state.boost > 0, !state.braking { v += fwd * (10 * max(0, 1 - now / Self.topSpeed)) * dt }
        if state.paddling, now < Self.paddleLimit { v += fwd * (6.5 * handling.paddle * (1 - now / Self.paddleLimit)) * dt }
        if cliff > 0 {      // and it cannot be climbed
            let up = simd_normalize(SIMD3(0, 1, 0) - n * n.y), climb = simd_dot(v, up)
            if climb > 0 { v -= up * (climb * min(1, 6 * cliff * dt)) }
        }
        if wall != nil {
            if !state.braking { v += fwd * (19 * max(0, 1 - simd_length(v) / 50) * dt) }      // the tube pulls you along
            // Without steering the swing from side to side dies down, and the last stretch straightens everyone out for the way out.
            let ending = course.tunnelPath(state.distance + 14)?.covered != true, settle = ending ? 5 : 1.4 * (1 - abs(state.steer)), speed = simd_length(v)
            v -= across * (simd_dot(v, across) * min(1, settle * dt)); let kept = simd_length(v); if kept > 0.1 { v *= speed / kept }
            if ending { state.heading = wrapAngle(state.heading - wrapAngle(state.heading - runs) * min(1, 5 * dt)) }
        }
        state.velocity = v
    }

    /// In a tube steering leads round the wall, never back up it.
    private func wallRoom(_ runs: Float) -> Float {
        let turned = wrapAngle(state.heading - runs); return state.steer * turned > 0 ? 1 - smoothstep(0.40, 0.75, abs(turned)) : 1
    }

    /// How much further steering may turn the racer: all the way downhill, nothing once side-on to the hill.
    private var turnRoom: Float {
        state.steer * state.heading > 0 ? 1 - smoothstep(1.05, 1.6, abs(state.heading)) : 1
    }

    private mutating func air(_ dt: Float) {
        state.airTime += dt
        state.slip = 0
        state.heading = wrapAngle(state.heading + state.steer * turnRoom * dt)
        var v = state.velocity + Self.gravity * dt
        v += SIMD3(cos(state.heading), 0, sin(state.heading)) * (state.steer * 4.5 * dt)
        v *= 1 - 0.0015 * simd_length(v) * dt
        state.velocity = v
    }

    private mutating func updateJump(_ input: RacerInput, _ dt: Float) {
        if input.jump && !state.finished {
            if !state.charging { pressedInAir = state.airborne && state.airTime > 0.12 }
            state.charging = true
            state.charge = min(1, state.charge + dt / 0.65)
        } else if state.charging {
            // A quick tap in the air has nothing to push off, so it is the signature move.
            if pressedInAir, state.airborne, state.charge < 0.35 { queued = .signature; queueTime = 0.35 }
            leap(state.charge)
        }
    }

    private mutating func leap(_ charge: Float) {
        if !state.airborne || state.airTime < 0.12 {
            let power = (3.4 + 3.4 * charge) * handling.jump * (state.superJump > 0 ? 1.55 : 1)
            let vn = min(0, simd_dot(state.velocity, state.normal))
            state.velocity += -state.normal * vn + simd_normalize(state.normal + SIMD3(0, state.tubed ? max(0, state.normal.y) : 1, 0)) * power
            if state.tubed, state.normal.y < 0.7 { faceForwards() }
            state.airborne = true
            state.airTime = 0.12
            events.append(.jumped(charge))
        }
        state.charging = false; state.charge = 0
    }

    private mutating func updateTricks(_ flick: Flick?, _ dt: Float) {
        if let flick { queued = flick; queueTime = 0.35 }
        queueTime -= dt
        if queueTime <= 0 { queued = nil }
        guard state.airborne else { return }
        if let trick = state.trick {
            state.trickProgress += dt / (trickLength ?? length(of: trick))
            if state.trickProgress >= 1 { complete(trick) }
        }
        if state.trick == nil, let f = queued, state.airTime > 0.05 {
            queued = nil
            trickLength = length(of: f)
            if f == .signature {
                // Taps are easy to make by accident, so this one only starts with room to finish it.
                let room = airLeft(upTo: length(of: f)); guard room > Self.quickestSignature * 0.95 else { events.append(.noRoom); return }
                trickLength = max(Self.quickestSignature, room)
            }
            state.trick = f; state.trickProgress = 0
            events.append(.tricked(f))
        }
    }

    /// Crashing out of a combo, in the air or just after landing, takes its tricks and its boost back.
    private mutating func loseCombo() {
        let lost = state.combo + unsettled.tricks, had = lost > 0 || state.trick != nil
        state.tricks = max(0, state.tricks - lost); state.boost = max(0, state.boost - unsettled.boost)
        state.trick = nil; state.combo = 0; queued = nil; reward = 0; unsettled = (0, 0, 0)
        if had { events.append(.comboLost) }
    }

    private func length(of trick: Flick) -> Float { (trick == .signature ? Self.signatureDuration : Self.trickDuration) * handling.trickTime }

    /// Seconds until touchdown, looking no further ahead than `limit`.
    private func airLeft(upTo limit: Float) -> Float {
        var t: Float = 0, y = state.position.y
        while t < limit {
            let next = min(limit, t + 0.05), p = state.position + state.velocity * next + Self.gravity * (next * next / 2)
            if p.y < course.ground(x: p.x, z: p.z, y: max(y, p.y)).height + 0.1 { return t }
            t = next; y = p.y
        }
        return limit
    }

    private mutating func complete(_ trick: Flick) {
        state.trick = nil; state.combo += 1; state.tricks += 1
        reward += trick == .signature ? 1.4 : 1        // the longer move pays a little more
    }

    /// Finishing a trick before touchdown pays out in speed; landing halfway through hurts.
    private mutating func settleTricks() {
        if let trick = state.trick {
            if state.trickProgress > 0.80 { complete(trick) }
            else {
                state.velocity *= 0.62; state.stun = 0.6; state.trick = nil
                loseCombo(); events.append(.tumbled)
            }
        }
        if state.combo > 0 {
            let speed = simd_length(state.velocity), seconds = Self.trickBoost * reward
            if speed > 1 { state.velocity *= 1 + min(Self.trickKick * reward, max(0, Self.topSpeed - speed)) / speed }
            state.boost = min(Self.boostLimit, state.boost + seconds); events.append(.landedTricks(state.combo))
            unsettled = (Self.comboGrace, unsettled.tricks + state.combo, unsettled.boost + seconds)
        }
        state.combo = 0; reward = 0
    }

    private mutating func collectPowers() {
        let p = mouth
        for (i, item) in course.powerUps.enumerated() where !takenPowers[i] && simd_distance_squared(p, item.position) < 1.9 * 1.9 {
            takenPowers[i] = true
            switch item.kind { case .speed: state.boost = max(state.boost, 3); case .jump: state.superJump = 9; case .magnet: state.magnet = 9 }
            events.append(.power(i))
        }
    }

    private mutating func contact(_ dt: Float) {
        let s = course.ground(x: state.position.x, z: state.position.z, y: state.position.y)
        let gap = state.position.y - s.height
        let vn = simd_dot(state.velocity, s.normal)
        // Off the groomed run, deep snow swallows bumps that would otherwise keep you hopping and unable to steer.
        let soft = s.deck ? 0 : course.powder(x: state.position.x, z: state.position.z)
        if state.airborne {
            if gap <= 0 && vn < 0 {
                if state.airTime > 0.3 { events.append(.landed(-vn)) }
                state.velocity -= s.normal * vn
                state.position.y = s.height
                state.airborne = false; state.airTime = 0
                state.normal = s.normal
                settleTricks()
            }
        } else if gap <= 0 || (gap < 0.08 && vn < lerp(0.055, 1.8, soft)) {
            // Small dips and bumps redirect speed instead of eating it.
            let speed = simd_length(state.velocity)
            var v = state.velocity - s.normal * vn
            let kept = simd_length(v)
            if abs(vn) < 3, kept > 0.1 { v *= speed / kept }
            state.velocity = v
            state.position.y = s.height
            state.normal = s.normal
        } else {
            state.airborne = true; state.airTime = 0
        }
    }

    private mutating func collide() {
        let p = state.position
        var hit: (Obstacle, SIMD3<Float>, Float)?
        course.forObstacles(nearZ: p.z) { o in
            var away = p - o.position
            guard away.y < o.height * 0.85, away.y > -2 else { return }
            away.y = 0
            let r = o.radius + 0.42, d2 = simd_length_squared(away)
            if d2 < r * r, d2 > 1e-6 { hit = (o, away / sqrt(d2), r - sqrt(d2)) }
        }
        guard let (o, n, depth) = hit else { return }
        state.position += n * depth
        let vn = simd_dot(state.velocity, n)
        guard vn < 0 else { return }
        state.velocity -= n * (vn * 1.45)
        let kept = lerp(0.92, 0.5, clamp(-vn / 12, 0, 1))
        state.velocity *= lerp(kept, 1, handling.toughness)
        if vn < -2 {
            state.stun = 0.6 * (1 - handling.toughness * 0.5)
            events.append(o.kind == .tree ? .hitTree(-vn) : .hitRock(-vn))
            loseCombo()
        }
    }

    private mutating func collectFish() {
        let p = mouth
        var got: [Int] = []
        course.forFish(nearZ: p.z) { i, f in
            if !collected[i], simd_distance_squared(p, f) < 2.25 { got.append(i) }
        }
        // The magnet lifts fish off the snow; each one then flies in, even if the magnet runs out first.
        if state.magnet > 0 {
            var caught: [Int] = []
            for ahead in [Float(0), 8] {
                course.forFish(nearZ: p.z - ahead) { i, f in
                    if !collected[i], !caught.contains(i), !pulled.contains(where: { $0.fish == i }), simd_distance_squared(p, f) < Self.magnetReach * Self.magnetReach { caught.append(i) }
                }
            }
            pulled += caught.map { Pulled(fish: $0) }
        }
        for k in pulled.indices { pulled[k].progress += Self.dt / Self.pullTime }
        got += pulled.filter { $0.progress >= 1 && !got.contains($0.fish) }.map(\.fish)
        for i in got where !collected[i] { collected[i] = true; state.fishCount += 1; events.append(.fish(i)) }
        pulled.removeAll { collected[$0.fish] }
    }

    private var mouth: SIMD3<Float> { state.position + overhead * 0.45 }

    /// Where a fish on its way to the racer is now: slow to lift off, then faster and faster.
    public func position(of p: Pulled) -> SIMD3<Float> {
        let k = clamp(p.progress, 0, 1)
        return simd_mix(course.fish[p.fish], mouth, SIMD3(repeating: k * k)) + SIMD3(0, 2.2 * k * (1 - k), 0)
    }
}

// Test hooks.
extension Racer {
    mutating func debugPlace(x: Float, d: Float, y: Float, speed: Float, toward tx: Float? = nil, at td: Float = 0) {
        state.position = SIMD3(x, y, -d); state.heading = tx.map { atan2($0 - x, td - d) } ?? 0
        state.velocity = RacerState.direction(state.heading) * speed
    }
}

/// Drives the title-screen demo and proves in tests that courses can be finished.
public struct Autopilot: Sendable {
    public var takesTunnel = false
    /// The kind of branch to follow where there is one, and how far to one side of the middle to ride.
    public var route: Branch.Style?, offset: Float = 0
    public init(takesTunnel: Bool = false, route: Branch.Style? = nil, offset: Float = 0) { self.takesTunnel = takesTunnel; self.route = route; self.offset = offset }
    private func lane(_ d: Float, _ course: Course) -> Int {
        course.spec.branches.firstIndex { $0.style == route && d > $0.start && d < $0.end - 1 }.map { $0 + 1 } ?? 0
    }
    public func input(for s: RacerState, on course: Course, collected: [Bool]) -> RacerInput {
        let look = max(9, s.speed * 0.85), d = s.distance + look
        let ahead = lane(d, course)
        var target = course.lane(ahead, d)!.x + offset
        var best = Float.infinity
        for off in stride(from: Float(8), through: look + 8, by: 8) {
            course.forFish(nearZ: s.position.z - off) { i, f in
                let ahead = s.position.z - f.z
                if offset == 0, !collected[i], ahead > 5, ahead < best, abs(f.x - s.position.x) < ahead * 0.7, course.spec.branches.isEmpty || course.nearestLane(x: f.x, d: -f.z).index == lane(-f.z, course) { best = ahead; target = f.x }
            }
        }
        var reach = min(best, look)
        if takesTunnel, let t = course.spec.tunnels.first(where: { s.distance > $0.start - 60 && s.distance < $0.end }), let p = course.tunnelPath(max(d, t.start + 1)) { target = p.x; reach = max(look, t.start + 1 - s.distance) }
        // Pits come first: line up with the bridge, or pass on the roomier side.
        if let p = course.pits.first(where: { $0.lane == lane($0.d, course) && s.distance < $0.end + 2 && s.distance > $0.d - 75 }) {
            let along = clamp(d, p.d - 2, p.end + 2)
            let u = p.bridge?.u ?? (p.u > 0 ? -1 : 1) * (course.lane(p.lane, p.d)!.half * 0.5 + max(0, p.width / 2 - abs(p.u)) * 0.5)
            target = course.lane(p.lane, along)!.x + u; reach = max(4, along - s.distance)
        }
        var steerTo = atan2(target - s.position.x, reach)
        for off in stride(from: Float(0), through: look + 8, by: 8) {
            course.forObstacles(nearZ: s.position.z - off) { o in
                let ahead = s.position.z - o.position.z
                guard ahead > 0, ahead < look + 6 else { return }
                let miss = o.position.x - (s.position.x + tan(clamp(steerTo, -1, 1)) * ahead)
                let need = o.radius + 1.7
                if abs(miss) < need { steerTo = atan2(o.position.x + (miss > 0 ? -need : need) * 1.25 - s.position.x, ahead) }
            }
        }
        let moving = s.speed > 2 ? atan2(s.velocity.x, -s.velocity.z) : s.heading
        var out = RacerInput(steer: clamp(wrapAngle(steerTo - moving) * 2.8, -1, 1), paddle: s.speed < 9)
        // Show off on the big jumps.
        if s.airborne, s.trick == nil, s.combo == 0, s.airTime > 0.15, s.airTime < 0.3, s.velocity.y > -1.5, s.speed > 17 { out.flick = Flick(rawValue: Int(s.distance) % 5) }
        return out
    }
}
