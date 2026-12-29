#if DEBUG
import CoreGraphics
import ImageIO
import Metal
import simd
import SnowCore
import UniformTypeIdentifiers

/// Developer tool: `Snowbelly --capture 2,8,14 [--size 1600x740]` races on autopilot,
/// saves a PNG at each time and prints GPU timings.
enum Capture {
    @MainActor static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture"), i + 1 < args.count else { return }
        let times = args[i + 1].split(separator: ",").compactMap { Float($0) }
        var w = 1600, h = 740
        if let s = args.firstIndex(of: "--size"), s + 1 < args.count { let p = args[s + 1].split(separator: "x").compactMap { Int($0) }; if p.count == 2 { (w, h) = (p[0], p[1]) } }
        do { try run(times, w, h, title: args.contains("--title")) } catch { print("capture failed: \(error)"); exit(1) }
        exit(0)
    }

    @MainActor private static func run(_ times: [Float], _ w: Int, _ h: Int, title: Bool) throws {
        let args = CommandLine.arguments, clock = ContinuousClock(), begin = clock.now
        let course = Course(spec: args.firstIndex(of: "--course").flatMap { Courses.named(args[$0 + 1]) } ?? Courses.firstLight); print("course", clock.now - begin)
        let renderer = try Renderer(device: MTLCreateSystemDefaultDevice()!, course: course); print("loaded", clock.now - begin)
        renderer.dynamicResolution = false
        let game = Game(course: course, input: InputController(), audio: nil)
        game.forceAutopilot = true
        if let c = CommandLine.arguments.firstIndex(of: "--character"), let n = Int(CommandLine.arguments[c + 1]), let who = Character(rawValue: n) { game.preview(who) }
        if CommandLine.arguments.contains("--icon") {
            game.cameraOverride = { s in
                let f = RacerState.direction(s.heading), r = V3(cos(s.heading), 0, sin(s.heading)), eye = s.position + f * 2.35 + r * 1.35 + V3(0, 0.50, 0)
                return (eye, simd_normalize(s.position + f * 0.29 - r * 0.02 + V3(0, 0.40, 0) - eye), 0.46)
            }
        }
        // A close look at the racer: 0 is from the front, 180 from behind.
        if let k = args.firstIndex(of: "--portrait"), let degrees = Float(args[k + 1]) {
            if args.contains("--studio") { game.cameraOverride = { s in
                let f = RacerState.direction(s.heading), a = s.heading + degrees * .pi / 180, mid = s.position + f * 0.04 + V3(0, 0.36, 0), eye = mid + V3(sin(a), 0.36, -cos(a)) * 2.75
                return (eye, simd_normalize(mid - eye), 0.56)
            } } else { game.cameraOverride = { s in
                let a = s.heading + degrees * .pi / 180, eye = s.position + V3(sin(a), 0, -cos(a)) * 2.1 + V3(0, 0.95, 0)
                return (eye, simd_normalize(s.position + V3(0, 0.40, 0) - eye), 0.62)
            } }
        }
        if let k = args.firstIndex(of: "--power"), let n = Int(args[k + 1]) {
            let p = course.powerUps[n].position
            game.cameraOverride = { _ in (p + V3(0.8, 0.5, 3.4), simd_normalize(V3(-0.8, -0.4, -3.4)), 0.7) }
        }
        if CommandLine.arguments.contains("--slalom") {
            let pilot = Autopilot()
            game.script = { s in
                var i = pilot.input(for: s, on: course, collected: [Bool](repeating: true, count: course.fish.count))
                if s.elapsed > 2 { i.steer = clamp(i.steer * 0.6 + sin(s.elapsed * 2.4) * 1.1, -1, 1) }
                i.jump = s.elapsed.truncatingRemainder(dividingBy: 5) > 4.4
                return i
            }
        }
        // Race a recorded autopilot run by another character.
        if let g = args.firstIndex(of: "--ghost"), let n = Int(args[g + 1]), let who = Character(rawValue: n) {
            var r = Racer(course: course, handling: who.handling), run = GhostRun(character: n); let pilot = Autopilot()
            while !r.state.finished, r.state.elapsed < 180 { r.step(pilot.input(for: r.state, on: course, collected: r.collected)); run.record(r.state); r.events.removeAll() }
            run.time = r.state.elapsed; game.ghost = GhostRun(data: run.data)
        } else { game.ghost = nil }
        // Fly every jump with the signature move, up close.
        if args.contains("--tunnel") { let pilot = Autopilot(takesTunnel: true); game.script = { s in pilot.input(for: s, on: course, collected: [Bool](repeating: false, count: course.fish.count)) } }
        // Keep turning left inside every tube, up the wall and over.
        if args.contains("--loop") { let pilot = Autopilot(takesTunnel: true); game.script = { s in s.tubed ? RacerInput(steer: -1) : pilot.input(for: s, on: course, collected: [Bool](repeating: false, count: course.fish.count)) } }
        if args.contains("--magnet"), let goal = course.powerUps.first(where: { $0.kind == .magnet })?.position {
            let pilot = Autopilot()
            game.script = { s in
                var i = pilot.input(for: s, on: course, collected: [Bool](repeating: true, count: course.fish.count))
                if s.position.z > goal.z { i.steer = clamp((atan2(goal.x - s.position.x, s.position.z - goal.z) - atan2(s.velocity.x, -s.velocity.z)) * 3, -1, 1) }
                return i
            }
        }
        if let k = args.firstIndex(of: "--route"), let style = [Branch.Style.easy, .fish, .fast].first(where: { "\($0)" == args[k + 1] }) { let pilot = Autopilot(route: style); game.script = { s in pilot.input(for: s, on: course, collected: [Bool](repeating: false, count: course.fish.count)) } }
        // Look down the run from above a given distance.
        if let k = args.firstIndex(of: "--look"), let d = Float(args[k + 1]) {
            let eye = V3(course.center(d), course.surface(x: course.center(d), z: -d).height + 7, -d), at = V3(course.center(d + 26), course.surface(x: course.center(d + 26), z: -d - 26).height, -d - 26)
            game.cameraOverride = { _ in (eye, simd_normalize(at - eye), 1.0) }
        }
        // A close look at something beside the run: `--at distance,offset`.
        if let k = args.firstIndex(of: "--at") {
            let p = args[k + 1].split(separator: ",").compactMap { Float($0) }, x = course.center(p[0]) + p[1], at = V3(x, course.surface(x: x, z: -p[0]).height + 1.2, -p[0]), eye = at + V3(p[1] > 0 ? -5 : 5, 1.6, 6)
            game.cameraOverride = { _ in (eye, simd_normalize(at - eye), 0.8) }
        }
        if args.contains("--signature") {
            let pilot = Autopilot()
            game.script = { s in
                var i = pilot.input(for: s, on: course, collected: [Bool](repeating: false, count: course.fish.count))
                i.flick = !s.airborne && s.speed > 11 ? .up : s.airborne && s.trick == nil && s.combo == 0 && s.airTime < 0.3 ? .signature : nil
                return i
            }
            game.cameraOverride = { s in
                let eye = s.position + V3(2.6, 1.2, 1.9)
                return (eye, simd_normalize(s.position + V3(0, 0.6, 0) - eye), 0.8)
            }
        }
        if !title { game.start() }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget]; d.storageMode = .shared
        let target = renderer.device.makeTexture(descriptor: d)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(ProcessInfo.processInfo.processIdentifier)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Frees renderers whose last frames are still being drawn, as changing course does.
        if args.contains("--drop") {
            for _ in 0..<8 {
                let r = try Renderer(device: renderer.device, course: course), scene = game.frame(1 / 30)
                for _ in 0..<3 { r.draw(scene, size: CGSize(width: w, height: h), output: { (target, nil) }) }
            }
            Thread.sleep(forTimeInterval: 1); print("dropped 8 renderers safely"); return
        }
        var t: Float = title ? 0 : -3.2, pending = times.sorted(), cpu: [Double] = []
        while let next = pending.first {
            let start = clock.now
            let scene = game.frame(1 / 30); t += 1 / 30
            let shoot = t >= next
            renderer.draw(scene, size: CGSize(width: w, height: h), output: { (target, nil) }, wait: shoot)
            let c = (clock.now - start).components; if !shoot { cpu.append(Double(c.attoseconds) / 1e15) }
            guard shoot else { continue }
            pending.removeFirst()
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            target.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            let url = dir.appendingPathComponent(String(format: "%@%05.1f.png", CommandLine.arguments.contains("--slalom") ? "s" : CommandLine.arguments.contains("--icon") ? "i" : title ? "t" : "", next))
            let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(out, ctx.makeImage()!, nil); CGImageDestinationFinalize(out)
            print(url.path, String(format: "gpu %.2f ms  speed %d km/h", renderer.gpuMilliseconds, game.hud.speed))
        }
        cpu.sort(); if !cpu.isEmpty { print(String(format: "frame loop median %.2f ms, p95 %.2f ms (includes waiting for the GPU)", cpu[cpu.count / 2], cpu[cpu.count * 95 / 100])) }
    }
}
#endif
