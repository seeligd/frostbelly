#if DEBUG
import Foundation
import simd
import SnowCore

/// Developer tool: `Snowbelly --export <assets folder> <reference folder>` writes everything the Android version shares with this one.
/// Courses and models have one source, here, and the reference runs prove that the C++ simulation behaves the same.
enum Export {
    /// Little-endian, no padding. Read by `Reader` in android/app/src/main/cpp/reader.h.
    private struct Writer {
        var data = Data()
        mutating func i(_ v: Int) { withUnsafeBytes(of: Int32(v).littleEndian) { data.append(contentsOf: $0) } }
        mutating func f(_ v: Float...) { for x in v { withUnsafeBytes(of: x.bitPattern.littleEndian) { data.append(contentsOf: $0) } } }
        mutating func v(_ p: V3) { f(p.x, p.y, p.z) }
        mutating func s(_ t: String) { let u = Array(t.utf8); i(u.count); data.append(contentsOf: u) }
        mutating func list<T>(_ a: [T], _ each: (inout Writer, T) -> Void) { i(a.count); for x in a { each(&self, x) } }
        /// 28 bytes a vertex: position, normal as four 16-bit fractions, colour, extra. Indices are 16-bit when they fit.
        mutating func mesh(_ m: MeshData) {
            i(m.vertices.count); i(m.indices.count)
            for x in m.vertices {
                f(x.px, x.py, x.pz)
                let n = simd_length(x.normal) > 0 ? simd_normalize(x.normal) : V3(0, 1, 0)
                for k in [n.x, n.y, n.z, 0] { withUnsafeBytes(of: Int16((k * 32767).rounded()).littleEndian) { data.append(contentsOf: $0) } }
                for c in [x.color, x.extra] { data.append(contentsOf: [c.x, c.y, c.z, c.w]) }
            }
            if m.vertices.count < 65536 { for k in m.indices { withUnsafeBytes(of: UInt16(k).littleEndian) { data.append(contentsOf: $0) } }; if m.indices.count % 2 == 1 { data.append(contentsOf: [0, 0]) } }
            else { for k in m.indices { i(Int(k)) } }
        }
        func write(_ dir: URL, _ name: String) throws {
            try data.write(to: dir.appendingPathComponent(name)); print(name, data.count / 1024, "KB")
        }
    }

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let k = args.firstIndex(of: "--export"), k + 2 < args.count else { return }
        do { try run(URL(fileURLWithPath: args[k + 1]), URL(fileURLWithPath: args[k + 2])) } catch { print("export failed: \(error)"); exit(1) }
        exit(0)
    }

    private static func run(_ assets: URL, _ reference: URL) throws {
        for d in [assets, reference] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        var w = Writer(); w.list(Courses.all) { spec(&$0, $1) }; try w.write(assets, "courses.bin")
        try models(assets)
        for s in Courses.all {
            let c = Course(spec: s); var m = Writer()
            for x in [Models.kickerPaint(c), Models.gate(halfWidth: c.halfWidth(4) * 0.8, finish: false), Models.gate(halfWidth: c.halfWidth(c.length) * 0.8, finish: true), c.spec.landscape.overgrown ? Overgrown.skyline() : MeshData()] { m.mesh(x) }
            for list in Renderer.stretches(c) { m.list(list) { $0.mesh($1) } }
            try m.write(assets, "\(s.id).bin")
            try runs(c).write(reference, "\(s.id).ref")
        }
    }

    private static func spec(_ w: inout Writer, _ s: CourseSpec) {
        func kickers(_ w: inout Writer, _ a: [Kicker]) { w.list(a) { $0.f($1.d, $1.u, $1.width, $1.length, $1.height) } }
        func ice(_ w: inout Writer, _ a: [IcePatch]) { w.list(a) { $0.f($1.d, $1.u, $1.radiusD, $1.radiusU) } }
        func fish(_ w: inout Writer, _ a: [FishLine]) { w.list(a) { $0.f($1.d, $1.u); $0.i($1.count); $0.f($1.spacing, $1.drift, $1.lift); $0.i($1.tunnel ? 1 : 0) } }
        func points(_ w: inout Writer, _ a: [V3]) { w.list(a) { $0.v($1) } }
        func pairs(_ w: inout Writer, _ a: [SIMD2<Float>]) { w.list(a) { $0.f($1.x, $1.y) } }
        func powers(_ w: inout Writer, _ a: [(PowerKind, Float, Float)]) { w.list(a) { $0.i($1.0.rawValue); $0.f($1.1, $1.2) } }
        func pits(_ w: inout Writer, _ a: [Pit]) { w.list(a) { $0.f($1.d, $1.length, $1.u, $1.width); $0.i($1.bridge == nil ? 0 : 1); $0.f($1.bridge?.u ?? 0, $1.bridge?.half ?? 0, $1.sag) } }
        func ribbons(_ w: inout Writer, _ a: [IceRibbon]) { w.list(a) { $0.f($1.from, $1.to, $1.cover) } }
        let sky = switch s.sky { case .morning: 0; case .midday: 1; case .dusk: 2; case .aurora: 3; case .dawn: 4; case .golden: 5; case .overcast: 6; case .moonlit: 7; case .twilight: 8; case .ember: 9; case .jungle: 10 }
        w.s(s.id); w.s(s.name); w.s(s.level); w.s(s.recordKey); w.i(sky); w.f(s.length); w.i(Int(s.seed)); w.f(s.treeDensity, s.sideSlope)
        w.list(s.sections) { $0.f($1.d, $1.slope, $1.center, $1.halfWidth, $1.wall, $1.moguls) }
        kickers(&w, s.kickers); ice(&w, s.ice); fish(&w, s.fish); points(&w, s.rocks); points(&w, s.trees); powers(&w, s.powers); pits(&w, s.pits)
        w.i(s.tunnel == nil ? 0 : 1); w.f(s.tunnel?.start ?? 0, s.tunnel?.end ?? 0, s.tunnel?.side ?? 0, s.tunnel?.offset ?? 0)
        w.list(s.arches) { $0.f($1) }; points(&w, s.spires); ribbons(&w, s.ribbons)
        w.list(s.ridges) { $0.f($1.start, $1.end, $1.half, $1.height, $1.ramp) }; w.list(s.drops) { $0.f($1.d, $1.height) }
        w.list(s.islands) { $0.f($1.d, $1.u, $1.radius, $1.height); $0.i($1.trees) }; pairs(&w, s.cabins); pairs(&w, s.snowmen); w.list(s.ruins) { $0.f($1.d, $1.side, $1.away, $1.length); $0.i($1.floors) }
        w.f(s.landscape.trees.x, s.landscape.trees.y, s.landscape.trees.z, s.landscape.trees.w); w.v(s.landscape.rock); w.f(s.landscape.bare, s.landscape.crags); w.i(Int(s.landscape.peaks)); w.f(s.landscape.peakHeight); w.i(s.landscape.overgrown ? 1 : 0)
        w.list(s.branches) { w, b in
            w.s(b.name); w.i(b.style.rawValue); w.f(b.start, b.end, b.join, b.wall); w.list(b.path) { $0.f($1.d, $1.x, $1.width) }
            kickers(&w, b.kickers); ice(&w, b.ice); ribbons(&w, b.ribbons); fish(&w, b.fish); points(&w, b.rocks); points(&w, b.trees); powers(&w, b.powers); pits(&w, b.pits)
        }
    }

    private static func models(_ dir: URL) throws {
        var w = Writer()
        for c in Character.allCases {
            let r = c.rig
            for v in [r.neck, r.shoulder, r.hip, r.knot, r.scarf, r.tip] { w.v(v) }
            for v in [r.eye, r.eyeSize, r.gaze, V4(r.iris, 0), r.coat] { w.f(v.x, v.y, v.z, v.w) }
            // A little coarser than on Apple devices, for phones with much slower GPUs.
            w.mesh(c.build(cell: 0.0188)); w.mesh(c.pelt())
        }
        for l in Obstacle.Look.allCases { let m = Scenery.levels(l); w.mesh(m.near); w.mesh(m.mid); w.mesh(m.far) }
        for m in [Scenery.shrub(), Models.fish(), Models.power(.speed), Models.power(.jump), Models.power(.magnet), Models.flag(Models.rgb(0.95, 0.22, 0.10)), Models.flag(Models.rgb(0.05, 0.45, 0.60)), Models.spire()] { w.mesh(m) }
        // The same again for the overgrown city.
        for l in Obstacle.Look.allCases { let m = Overgrown.levels(l); w.mesh(m.near); w.mesh(m.mid); w.mesh(m.far) }
        for m in [Overgrown.fern(), Models.brokenColumn()] { w.mesh(m) }
        try w.write(dir, "models.bin")
    }

    /// Terrain samples, everything placed on the course, then one autopilot race per racer.
    private static func runs(_ c: Course) -> Writer {
        var w = Writer()
        w.i(600)
        for k in 0..<Int32(600) {
            let x = Noise.hash(k, 1) * 240 - 120, z = 30 - Noise.hash(k, 2) * (c.length + 150), s = c.surface(x: x, z: z)
            w.f(x, z, s.height); w.v(s.normal); w.f(c.iciness(x: x, z: z), c.powder(x: x, z: z))
        }
        w.list(c.obstacles) { $0.i($1.look.rawValue); $0.v($1.position); $0.f($1.radius, $1.height, $1.variant) }
        w.list(c.fish) { $0.v($1) }; w.list(c.powerUps) { $0.i($1.kind.rawValue); $0.v($1.position) }
        let routes: [Branch.Style?] = [nil, .fish, .fast]
        w.i(3)
        for who in Character.allCases {
            let pilot = Autopilot(takesTunnel: who == .walrus, route: routes[who.rawValue])
            var r = Racer(course: c, handling: who.handling), points: [V3] = [], events = 0, step = 0, moments: [RacerState] = []
            while !r.state.finished, r.state.elapsed < 240 {
                r.step(pilot.input(for: r.state, on: c, collected: r.collected)); events += r.events.count; r.events.removeAll()
                if step % 60 == 0 { points.append(r.state.position) }
                if step % 45 == 0, !r.state.finished { moments.append(r.state) }
                step += 1
            }
            w.i(step); w.i(events); w.i(r.state.fishCount); w.i(r.state.tricks); w.f(r.state.elapsed); w.list(points) { $0.v($1) }
            w.i(moments.count); for (k, m) in moments.enumerated() { moment(&w, c, who, m, Int32(k)) }
        }
        return w
    }

    /// One moment of a race with random controls and effects added, and where it leads. Short, so rounding has no time to grow.
    private static func moment(_ w: inout Writer, _ c: Course, _ who: Character, _ from: RacerState, _ k: Int32) {
        func h(_ n: Int32) -> Float { Noise.hash(k, n, Int32(who.rawValue) + 500) }
        var s = from
        s.charge = 0; s.charging = false; s.combo = 0; s.tricks = 0; s.trick = nil; s.trickProgress = 0; s.falling = 0; s.elapsed = 0; s.fishCount = 0; s.stun = h(1) < 0.1 ? 0.3 : 0
        s.boost = h(2) < 0.2 ? 1 : 0; s.superJump = h(3) < 0.2 ? 1 : 0; s.magnet = h(4) < 0.2 ? 1 : 0
        if h(5) < 0.3 { s.position.x += (h(6) - 0.5) * 50; s.position.y = c.ground(x: s.position.x, z: s.position.z, y: s.position.y + 30).height }
        if h(7) < 0.3 { s.airborne = true; s.airTime = 0.2; s.position.y += 0.5 + 2 * h(8); if h(9) < 0.6 { s.trick = Flick(rawValue: Int(h(10) * 5)); s.trickProgress = h(11) } }
        let hold = Int(h(12) * 50), flick = h(13) < 0.4 ? Flick(rawValue: Int(h(14) * 5)) : nil, steer = h(15) * 2 - 1
        func input(_ i: Int) -> RacerInput { RacerInput(steer: steer, brake: h(16) < 0.15, paddle: h(17) < 0.3, jump: h(18) < 0.4 && i < hold, flick: i == 3 ? flick : nil) }
        func put(_ w: inout Writer, _ s: RacerState) {
            w.v(s.position); w.v(s.velocity); w.v(s.normal); w.f(s.heading, s.steer, s.airTime, s.charge, s.stun, s.slip, s.ice, s.elapsed, s.boost, s.superJump, s.magnet, s.trickProgress, s.falling)
            for v in [s.airborne ? 1 : 0, s.charging ? 1 : 0, s.fishCount, s.finished ? 1 : 0, s.trick?.rawValue ?? -1, s.combo, s.tricks] { w.i(v) }
        }
        put(&w, s); w.i(hold); w.i(flick?.rawValue ?? -1); w.f(steer); w.i(h(16) < 0.15 ? 1 : 0); w.i(h(17) < 0.3 ? 1 : 0); w.i(h(18) < 0.4 ? 1 : 0)
        var r = Racer(course: c, handling: who.handling, from: s); for i in 0..<60 { r.step(input(i)) }
        put(&w, r.state); w.i(r.events.count)
    }
}
#endif
