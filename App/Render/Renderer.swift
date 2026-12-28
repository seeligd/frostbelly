import Metal
import QuartzCore
import simd
import SnowCore

/// Everything the renderer needs for one frame. Built by the game, consumed here.
struct SceneFrame {
    var time: Float = 0
    var camera = V3.zero, forward = V3(0, 0, -1), roll: Float = 0
    var fov: Float = 1.05
    var racerPosition = V3.zero
    var player = RacerVisual(), others: [RacerVisual] = []
    var hidesPlayer = false        // seen through the racer's eyes; the shadow stays
    var speed: Float = 0            // 0...1, drives edge blur
    var flash: Float = 0
    /// Fish in flight towards the racer: index to position and progress.
    var pulled: [Int: V4] = [:]
    var collected: [Bool] = [], takenPowers: [Bool] = []
    var stamps: [TrailStamp] = []
    var particles: [ParticleInstance] = []
    var resetTrail = false
}

final class Renderer {
    static let hdrFormat = MTLPixelFormat.rg11b10Float, outputFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let shadowSize = 2048, trailWindow: Float = 64, trailAhead: Float = 6
    private let theme: Theme

    let device: MTLDevice, queue: MTLCommandQueue, course: Course
    private struct Mesh { var vertices: MTLBuffer, indices: MTLBuffer, count: Int }
    private struct Pipelines {
        var sky, mountain, terrain, object, character, fur, ghost, particle, snowfall, objectShadow, characterShadow: MTLRenderPipelineState
        var trail, trailClear, bloomFirst, bloomDown, bloomUp, composite: MTLRenderPipelineState
    }
    private let pipe: Pipelines
    private let depthWrite: MTLDepthStencilState, depthRead: MTLDepthStencilState, depthShadow: MTLDepthStencilState
    private let fish, flagA, flagB, startGate, finishGate, mountains, paint, spire: Mesh
    /// Large things, fine detail on them, and far towers, for each stretch of the course.
    private let structures: [Mesh?], details: [Mesh?], towers: [Mesh?]
    /// Three levels of detail for each `Obstacle.Look`, and the shrubs beside the run.
    private let scenery: [[Mesh]], shrub: Mesh
    private var shrubs: [[ObjectInstance]] = [], obstacleRows: [[Obstacle]] = []
    private static let rowSize: Float = 32
    private let grid: Mesh, characters: [Mesh], pelts: [Mesh?], powers: [Mesh]
    private let heightTexture, bakedTexture, maskTexture, noiseTexture, trailTexture, shadowMap: MTLTexture

    private var hdr: MTLTexture?, msaa: MTLTexture?, depth: MTLTexture?, bloom: [MTLTexture] = []
    private var arenas: [MTLBuffer], arenaIndex = 0, arenaOffset = 0
    private let inFlight = DispatchSemaphore(value: 3)
    private var clearedTo: Float = .infinity
    private struct Node { var lo: V3, hi: V3, x: Float, z: Float, size: Float, children: [Int] }
    private var nodes: [Node] = [], roots: [Int] = []
    private struct Prop { var mesh: Int, instance: ObjectInstance }
    private var props: [Prop] = []

    /// Shrinks automatically when the GPU cannot hold the target frame rate.
    private(set) var renderScale: Float = 1
    private(set) var gpuMilliseconds: Float = 0
    var frameBudget: Float = 1000 / 60
    var dynamicResolution = true
    private let statsLock = NSLock()
    private var latestGPU: Float = 0

    // MARK: Setup

    init(device: MTLDevice, course: Course) throws {
        self.device = device; self.course = course; theme = Theme(course.spec.sky)
        queue = device.makeCommandQueue()!
        arenas = (0..<3).map { _ in device.makeBuffer(length: 6 << 20, options: .storageModeShared)! }

        func mesh(_ m: MeshData) -> Mesh {
            Mesh(vertices: device.makeBuffer(bytes: m.vertices, length: m.vertices.count * MemoryLayout<MeshVertex>.stride, options: .storageModeShared)!,
                 indices: device.makeBuffer(bytes: m.indices, length: m.indices.count * 4, options: .storageModeShared)!, count: m.indices.count)
        }
        let wild = course.spec.landscape.overgrown, used = Set(course.obstacles.map(\.look)), looks = Obstacle.Look.allCases
        var models = [Scenery.Levels?](repeating: nil, count: looks.count)
        models.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let b = b
            DispatchQueue.concurrentPerform(iterations: b.count) { i in if used.contains(looks[i]) { b[i] = wild ? Overgrown.levels(looks[i]) : Scenery.levels(looks[i]) } }
        }
        scenery = models.map { l in l.map { $0.near.indices.isEmpty ? [] : [mesh($0.near), mesh($0.mid), mesh($0.far)] } ?? [] }
        shrub = mesh(wild ? Overgrown.fern() : Scenery.shrub())
        fish = mesh(Models.fish())
        var built = [MeshData](repeating: MeshData(), count: Character.allCases.count * 2)
        built.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let b = b
            DispatchQueue.concurrentPerform(iterations: b.count) { i in let who = Character(rawValue: i / 2)!; b[i] = i % 2 == 0 ? who.build() : who.pelt() }
        }
        characters = Character.allCases.map { mesh(built[$0.rawValue * 2]) }; pelts = Character.allCases.map { c in let m = built[c.rawValue * 2 + 1]; return m.indices.isEmpty ? nil : mesh(m) }; powers = PowerKind.allCases.map { mesh(Models.power($0)) }
        mountains = mesh(Models.mountains(course.spec.landscape)); paint = mesh(Models.kickerPaint(course))
        flagA = mesh(Models.flag(Models.rgb(0.95, 0.22, 0.10))); flagB = mesh(Models.flag(Models.rgb(0.05, 0.45, 0.60)))
        spire = mesh(wild ? Models.brokenColumn() : Models.spire())
        let cut = Renderer.stretches(course)
        func some(_ a: [MeshData]) -> [Mesh?] { a.map { $0.indices.isEmpty ? nil : mesh($0) } }
        structures = some(cut[0]); details = some(cut[1]); towers = some(cut[2])
        startGate = mesh(Models.gate(halfWidth: course.halfWidth(4) * 0.8, finish: false))
        finishGate = mesh(Models.gate(halfWidth: course.halfWidth(course.length) * 0.8, finish: true))

        // One 32x32 patch with skirts, reused for every terrain chunk at every level of detail.
        var gv: [Float] = [], gi: [UInt32] = []; let n = 32, w = n + 3
        for j in 0..<w { for i in 0..<w {
            let edge = i == 0 || j == 0 || i == w - 1 || j == w - 1
            gv += [clamp(Float(i - 1) / Float(n), 0, 1), clamp(Float(j - 1) / Float(n), 0, 1), edge ? 1 : 0]
        } }
        for j in 0..<(w - 1) { for i in 0..<(w - 1) {
            let a = UInt32(j * w + i), b = a + 1, c = a + UInt32(w), d = c + 1
            gi += [a, c, b, b, c, d]
        } }
        grid = Mesh(vertices: device.makeBuffer(bytes: gv, length: gv.count * 4, options: .storageModeShared)!,
                    indices: device.makeBuffer(bytes: gi, length: gi.count * 4, options: .storageModeShared)!, count: gi.count)

        func texture(_ f: MTLPixelFormat, _ w: Int, _ h: Int, mips: Bool = false, usage: MTLTextureUsage = .shaderRead,
                     storage: MTLStorageMode = .shared) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips)
            d.usage = usage; d.storageMode = storage
            return device.makeTexture(descriptor: d)!
        }
        func fill<T>(_ t: MTLTexture, _ data: [T], bytesPerRow: Int) {
            data.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: bytesPerRow) }
        }
        let cols = Course.columns, rows = course.rows
        heightTexture = texture(.r32Float, cols, rows)
        fill(heightTexture, course.heights, bytesPerRow: cols * 4)
        maskTexture = texture(.rgba8Unorm, cols, rows)
        fill(maskTexture, Self.masks(course, sun: theme.sun), bytesPerRow: cols * 4)
        bakedTexture = texture(.rgba16Float, cols, rows, usage: [.shaderRead, .shaderWrite], storage: .private)
        noiseTexture = texture(.rgba8Unorm, 512, 512, mips: true, usage: [.shaderRead])
        fill(noiseTexture, Self.noise(512), bytesPerRow: 2048)
        trailTexture = texture(.rg16Float, 2048, 1024, usage: [.shaderRead, .renderTarget], storage: .private)
        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth16Unorm, width: Self.shadowSize, height: Self.shadowSize, mipmapped: false)
        sd.textureType = .type2DArray; sd.arrayLength = 2; sd.usage = [.shaderRead, .renderTarget]; sd.storageMode = .private
        shadowMap = device.makeTexture(descriptor: sd)!

        guard let library = device.makeDefaultLibrary() else { throw NSError(domain: "Snowbelly", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing shaders"]) }
        enum Blend { case none, premultiplied, additive, maximum }
        func pipeline(_ v: String, _ f: String?, _ color: MTLPixelFormat?, samples: Int = 1, depth: MTLPixelFormat = .invalid, blend: Blend = .none) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.label = v; d.vertexFunction = library.makeFunction(name: v); d.fragmentFunction = f.flatMap { library.makeFunction(name: $0) }
            d.rasterSampleCount = samples; d.depthAttachmentPixelFormat = depth
            if let color {
                let c = d.colorAttachments[0]!; c.pixelFormat = color
                if blend != .none {
                    c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                    c.destinationRGBBlendFactor = blend == .premultiplied ? .oneMinusSourceAlpha : .one
                    c.destinationAlphaBlendFactor = .one
                    if blend == .maximum { c.rgbBlendOperation = .max; c.alphaBlendOperation = .max }
                }
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        func main(_ v: String, _ f: String, _ b: Blend = .none) throws -> MTLRenderPipelineState {
            try pipeline(v, f, Self.hdrFormat, samples: 4, depth: .depth32Float, blend: b)
        }
        pipe = Pipelines(
            sky: try main("skyVertex", "skyFragment"), mountain: try main("mountainVertex", "mountainFragment"), terrain: try main("terrainVertex", "terrainFragment"),
            object: try main("objectVertex", "objectFragment"), character: try main("characterVertex", "characterFragment"), fur: try main("furVertex", "furFragment"), ghost: try main("characterVertex", "ghostFragment"),
            particle: try main("particleVertex", "particleFragment", .premultiplied), snowfall: try main("snowfallVertex", "particleFragment", .premultiplied),
            objectShadow: try pipeline("objectShadowVertex", nil, nil, depth: .depth16Unorm),
            characterShadow: try pipeline("characterShadowVertex", nil, nil, depth: .depth16Unorm),
            trail: try pipeline("trailVertex", "trailFragment", .rg16Float, blend: .maximum),
            trailClear: try pipeline("trailClearVertex", "trailClearFragment", .rg16Float),
            bloomFirst: try pipeline("postVertex", "bloomDown", Self.hdrFormat), bloomDown: try pipeline("postVertex", "bloomDown", Self.hdrFormat),
            bloomUp: try pipeline("postVertex", "bloomUp", Self.hdrFormat, blend: .additive),
            composite: try pipeline("postVertex", "compositeFragment", Self.outputFormat))
        func depthState(_ c: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = c; d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)!
        }
        depthWrite = depthState(.greaterEqual, true); depthRead = depthState(.greaterEqual, false); depthShadow = depthState(.lessEqual, true)

        let bake = try device.makeComputePipelineState(function: library.makeFunction(name: "bakeTerrain")!)
        let cb = queue.makeCommandBuffer()!, ce = cb.makeComputeCommandEncoder()!
        ce.setComputePipelineState(bake); ce.setTexture(heightTexture, index: 0); ce.setTexture(bakedTexture, index: 1)
        var sun = V4(theme.sun, 0); ce.setBytes(&sun, length: 16, index: 0)
        ce.dispatchThreads(MTLSize(width: cols, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        ce.endEncoding()
        let blit = cb.makeBlitCommandEncoder()!; blit.generateMipmaps(for: noiseTexture); blit.endEncoding()
        cb.commit(); cb.waitUntilCompleted()

        buildNodes(); buildProps()
    }

    static func stretches(_ course: Course) -> [[MeshData]] {
        let built = Structures.build(course), n = course.stretches
        return [built.stretches(n, small: false), built.stretches(n, small: true), Overgrown.towers(course).stretches(n, small: nil)]
    }

    /// r: tree sunlight, g: tree occlusion, b: ice, a: powder.
    private static func masks(_ course: Course, sun: V3) -> [UInt8] {
        let cols = Course.columns, rows = course.rows
        var light = [Float](repeating: 1, count: cols * rows), ao = light
        let flat = simd_normalize(SIMD2(-sun.x, -sun.z)), reach = simd_length(SIMD2(sun.x, sun.z)) / sun.y
        func splat(_ a: inout [Float], _ x: Float, _ z: Float, _ r: Float, _ k: Float) {
            let cx = (x - Course.minX) * 2, cy = (Course.startMargin - z) * 2, rr = r * 2
            let i0 = max(0, Int(cx - rr)), i1 = min(cols - 1, Int(cx + rr) + 1), j0 = max(0, Int(cy - rr)), j1 = min(rows - 1, Int(cy + rr) + 1)
            guard i0 <= i1, j0 <= j1 else { return }
            for j in j0...j1 {
                for i in i0...i1 {
                    let d = simd_length(SIMD2(Float(i) - cx, Float(j) - cy)) / rr
                    a[j * cols + i] = min(a[j * cols + i], 1 - k * (1 - smoothstep(0.45, 1, d)))
                }
            }
        }
        for o in course.obstacles {
            guard o.look != .hidden else { continue }
            let tree = o.kind == .tree, bare = o.look == .birch || o.look == .snag, width = tree ? o.height * (bare ? 0.10 : o.look == .spruce ? 0.15 : 0.21) : o.radius, dim: Float = bare ? 0.35 : 0.85
            splat(&ao, o.position.x, o.position.z, width * 1.7, dim * 0.88)
            var t: Float = 0
            while t < 1 {
                let c = o.position + V3(flat.x, 0, flat.y) * (o.height * reach * t)
                splat(&light, c.x, c.z, max(0.6, width * (1 - t) * 1.15), dim)
                t += 0.1
            }
        }
        var out = [UInt8](repeating: 0, count: cols * rows * 4)
        out.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            let light = light, ao = ao
            DispatchQueue.concurrentPerform(iterations: rows) { r in
                for c in 0..<cols {
                    let i = r * cols + c, powder = course.powder(x: Course.minX + Float(c) * Course.spacing, z: Course.startMargin - Float(r) * Course.spacing)
                    p[i * 4] = UInt8(light[i] * 255); p[i * 4 + 1] = UInt8(ao[i] * 255); p[i * 4 + 2] = course.ice[i]; p[i * 4 + 3] = UInt8(powder * 255)
                }
            }
        }
        return out
    }

    /// Tiling noise. rg: slope, b: soft cloud noise, a: fine grain.
    private static func noise(_ n: Int) -> [UInt8] {
        func tiled(_ x: Float, _ y: Float, _ base: Int32, _ octaves: Int, _ seed: Int32) -> Float {
            var sum: Float = 0, amp: Float = 0.5, period = base
            for o in 0..<octaves {
                let px = x * Float(period), py = y * Float(period), ix = Int32(px.rounded(.down)), iy = Int32(py.rounded(.down))
                let fx = px - Float(ix), fy = py - Float(iy), u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy)
                func h(_ a: Int32, _ b: Int32) -> Float { Noise.hash(((ix + a) % period + period) % period, ((iy + b) % period + period) % period, seed + Int32(o)) }
                sum += amp * lerp(lerp(h(0, 0), h(1, 0), u), lerp(h(0, 1), h(1, 1), u), v)
                amp *= 0.5; period *= 2
            }
            return sum
        }
        var field = [Float](repeating: 0, count: n * n)
        var out = [UInt8](repeating: 0, count: n * n * 4)
        field.withUnsafeMutableBufferPointer { f in
            nonisolated(unsafe) let f = f
            DispatchQueue.concurrentPerform(iterations: n) { y in for x in 0..<n { f[y * n + x] = tiled(Float(x) / Float(n), Float(y) / Float(n), 8, 5, 31) } }
        }
        for y in 0..<n { for x in 0..<n {
            func f(_ a: Int, _ b: Int) -> Float { field[((b + n) % n) * n + (a + n) % n] }
            let i = (y * n + x) * 4
            out[i] = UInt8(clamp(0.5 + (f(x - 1, y) - f(x + 1, y)) * 5, 0, 1) * 255)
            out[i + 1] = UInt8(clamp(0.5 + (f(x, y - 1) - f(x, y + 1)) * 5, 0, 1) * 255)
            out[i + 2] = UInt8(clamp((f(x, y) - 0.484) * 1.75 + 0.5, 0, 1) * 255)
            out[i + 3] = UInt8(Noise.hash(Int32(x), Int32(y), 77) * 255)
        } }
        return out
    }

    private func buildNodes() {
        let cols = Course.columns, rows = course.rows
        func add(_ x: Float, _ z: Float, _ size: Float) -> Int {
            var children: [Int] = [], lo: Float = .infinity, hi: Float = -.infinity
            if size > 16 {
                let h = size / 2
                for (a, b) in [(0, 0), (h, 0), (0, h), (h, h)] as [(Float, Float)] where z - b > Course.startMargin - Float(rows - 1) * 0.5 {
                    let c = add(x + a, z - b, h); children.append(c); lo = min(lo, nodes[c].lo.y); hi = max(hi, nodes[c].hi.y)
                }
            } else {
                let c0 = Int((x - Course.minX) * 2), r0 = Int((Course.startMargin - z) * 2)
                for r in r0...min(rows - 1, r0 + 32) { for c in c0...min(cols - 1, c0 + 32) { let h = course.heights[r * cols + c]; lo = min(lo, h); hi = max(hi, h) } }
            }
            nodes.append(Node(lo: V3(x, lo, z - size), hi: V3(x + size, hi, z), x: x, z: z, size: size, children: children))
            return nodes.count - 1
        }
        var z = Course.startMargin
        while z > Course.startMargin - Float(rows - 1) * 0.5 { roots.append(add(-128, z, 128)); roots.append(add(0, z, 128)); z -= 128 }
    }

    private func buildProps() {
        func put(_ mesh: Int, _ x: Float, _ d: Float) {
            props.append(Prop(mesh: mesh, instance: ObjectInstance(positionYaw: V4(x, course.surface(x: x, z: -d).height, -d, 0), scale: V4(1, 1, 0.5, 0))))
        }
        put(2, course.center(4), 4); put(3, course.center(course.length), course.length)
        var d: Float = 30, i = 0
        while d < course.length - 10 {
            for l in 0...course.spec.branches.count {
                guard let lane = course.lane(l, d), l == 0 || course.apart(l, d) > 0.75 else { continue }
                for s in [Float(-1), 1] {
                    let x = lane.x + s * (lane.half + 0.8)
                    if course.outside(x: x, d: d) > 0.5 { put(i % 2, x, d) }       // not where another route crosses
                }
            }
            for r in course.spec.ridges where d > r.start + r.ramp && d < r.end - 4 { for s in [Float(-1), 1] { put(i % 2, course.center(d) + s * (r.half + 0.3), d) } }
            d += 30; i += 1
        }
        let rows = Int((course.length + Course.startMargin + Course.endMargin) / Self.rowSize) + 1
        func row(_ z: Float) -> Int { min(rows - 1, max(0, Int((Course.startMargin - z) / Self.rowSize))) }
        obstacleRows = Array(repeating: [], count: rows); shrubs = Array(repeating: [], count: rows)
        for o in course.obstacles where o.look != .hidden { obstacleRows[row(o.position.z)].append(o) }
        for j in 0..<Int32((course.length + 100) / 2.4) { for i in 0..<Int32(90) where Noise.hash(i, j, 101) > (course.spec.landscape.overgrown ? 0.42 : 0.86) {
            let x = -108 + (Float(i) + Noise.hash(i, j, 102)) * 2.4, d = -20 + (Float(j) + Noise.hash(i, j, 103)) * 2.4, away = course.outside(x: x, d: d)
            guard away > 1.2, away < 26, Noise.value(x / 14, d / 14, 104) > (course.spec.landscape.overgrown ? 0.18 : 0.46), course.iciness(x: x, z: -d) < 0.2 else { continue }
            if let t = course.tunnelPath(d), abs(x - t.x) < 7 { continue }
            let v = Noise.hash(i, j, 105), size = (0.55 + 0.8 * v) * (course.spec.landscape.overgrown ? 1.25 + 0.6 * smoothstep(3, 10, away) : 1)
            shrubs[row(-d)].append(ObjectInstance(positionYaw: V4(x, course.surface(x: x, z: -d).height - 0.05, -d, v * 6.28), scale: V4(size, size, v, 0)))
        } }
    }

    // MARK: Frame allocation

    private func upload<T>(_ items: [T]) -> Int {
        let start = arenaOffset, bytes = items.count * MemoryLayout<T>.stride
        precondition(start + bytes <= arenas[arenaIndex].length, "Frame arena exhausted")
        items.withUnsafeBytes { if let b = $0.baseAddress { memcpy(arenas[arenaIndex].contents() + start, b, bytes) } }
        arenaOffset = (start + bytes + 255) & ~255
        return start
    }

    private func resize(_ w: Int, _ h: Int) {
        guard hdr?.width != w || hdr?.height != h else { return }
        func target(_ f: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int = 1) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(1, w), height: max(1, h), mipmapped: false)
            d.storageMode = .private; d.usage = [.renderTarget, .shaderRead]
            if samples > 1 {
                d.textureType = .type2DMultisample; d.sampleCount = samples; d.usage = .renderTarget
                #if !targetEnvironment(simulator)
                d.storageMode = .memoryless      // lives only in tile memory: no bandwidth, no RAM
                #endif
            }
            return device.makeTexture(descriptor: d)!
        }
        hdr = target(Self.hdrFormat, w, h); msaa = target(Self.hdrFormat, w, h, samples: 4); depth = target(.depth32Float, w, h, samples: 4)
        bloom = (1...6).map { target(Self.hdrFormat, w >> $0, h >> $0) }
    }

    // MARK: Drawing

    func resetScale() { renderScale = 1 }

    private func adaptResolution() {
        statsLock.lock(); let ms = latestGPU; statsLock.unlock()
        guard ms > 0 else { return }
        gpuMilliseconds += (ms - gpuMilliseconds) * 0.06
        guard dynamicResolution else { renderScale = 1; return }
        if gpuMilliseconds > frameBudget * 0.86 { renderScale = max(0.55, renderScale - 0.004) }
        else if gpuMilliseconds < frameBudget * 0.66 { renderScale = min(1, renderScale + 0.002) }
    }

    /// `drawable` is fetched as late as possible so the game never sits waiting on it.
    func draw(_ s: SceneFrame, size: CGSize, output: () -> (MTLTexture, MTLDrawable?)?, wait: Bool = false) {
        guard size.width > 8, size.height > 8 else { return }
        inFlight.wait()
        arenaIndex = (arenaIndex + 1) % 3; arenaOffset = 0
        adaptResolution()

        let cap = sqrt(min(1, 4_200_000 / Float(size.width * size.height)))
        let full = SIMD2(Int(Float(size.width) * cap), Int(Float(size.height) * cap))
        resize(full.x, full.y)
        let vw = Int(Float(full.x) * renderScale), vh = Int(Float(full.y) * renderScale)
        let uvScale = SIMD2(Float(vw) / Float(full.x), Float(vh) / Float(full.y))

        let aspect = Float(size.width / size.height)
        let right = simd_normalize(simd_cross(s.forward, V3(0, 1, 0)))
        let up = simd_quatf(angle: s.roll, axis: simd_normalize(s.forward)).act(simd_cross(right, simd_normalize(s.forward)))
        let view = M4.look(from: s.camera, forward: s.forward, up: up)
        let vp = M4.perspective(fovY: s.fov, aspect: aspect, near: 0.12, far: 2400) * view
        let front = s.racerPosition.z - Self.trailAhead

        // Shadow cascades, snapped to whole texels so edges do not crawl.
        let flat = simd_normalize(V3(s.forward.x, s.forward.y, s.forward.z))
        func cascade(_ radius: Float, _ center: V3) -> M4 {
            let v = M4.look(from: .zero, forward: -theme.sun)
            var c = (v * V4(center, 1)).xyz; let texel = 2 * radius / Float(Self.shadowSize)
            c.x = (c.x / texel).rounded() * texel; c.y = (c.y / texel).rounded() * texel
            return M4.ortho(radius: radius, depth: radius * 1.6 + 30) * M4.translate(-c) * v
        }
        let centers = [s.camera + flat * 15, s.camera + flat * 82], radii: [Float] = [20, 95]
        let shadows = [cascade(radii[0], centers[0]), cascade(radii[1], centers[1])]

        let uniforms = FrameUniforms(
            viewProj: vp, invViewProj: vp.inverse, shadow: (shadows[0], shadows[1]), camera: V4(s.camera, s.time), sun: V4(theme.sun, theme.power),
            racer: V4(s.racerPosition, s.speed), camRight: V4(simd_normalize(simd_cross(s.forward, up)), aspect), camUp: V4(up, course.length),
            field: V4(Course.minX, Course.startMargin, Float(Course.columns), Float(course.rows)), trail: V4(front, 0, 0, 0),
            sunColor: V4(theme.sunColor, 0), ambient: V4(theme.ambient, theme.haze), horizon: V4(theme.horizon, theme.clouds), glow: V4(theme.glow, course.spec.landscape.overgrown ? 1 : 0), zenith: V4(theme.zenith, theme.night), rock: V4(course.spec.landscape.rock, course.spec.landscape.bare))
        let uniformOffset = upload([uniforms])
        let arena = arenas[arenaIndex]
        struct Drawn { let mesh: Mesh, pelt: Mesh?, uniforms: Int, scarf: Int, scarfCount: Int, layers: Int }
        func prepare(_ r: RacerVisual) -> Drawn {
            let rig = r.character.rig
            var c = CharacterUniforms(); c.eye = rig.eye; c.eyeSize = rig.eyeSize; c.gaze = rig.gaze; c.iris = V4(rig.iris, 0); c.coat = rig.coat; c.ghost = r.ghost
            withUnsafeMutableBytes(of: &c.bones) { b in r.bones.withUnsafeBytes { b.copyMemory(from: $0) } }
            return Drawn(mesh: characters[r.character.rawValue], pelt: pelts[r.character.rawValue], uniforms: upload([c]), scarf: r.scarf.isEmpty ? 0 : upload(r.scarf), scarfCount: r.scarf.count, layers: r.ghost > 0 ? 0 : Int(rig.coat.z))
        }
        let player = prepare(s.player), others = s.others.map(prepare)

        // Cull and sort objects into detail levels.
        let frustum = Frustum(vp)
        var visible = [[[ObjectInstance]]](repeating: [[], [], []], count: scenery.count), spires: [ObjectInstance] = [], bushes: [ObjectInstance] = []
        var cast = [[[ObjectInstance]]](repeating: [[ObjectInstance]](repeating: [], count: scenery.count), count: 2)
        let firstRow = max(0, Int((Course.startMargin - s.camera.z - 60) / Self.rowSize)), lastRow = min(obstacleRows.count - 1, Int((Course.startMargin - s.camera.z + (course.spec.landscape.overgrown ? 600 : 900)) / Self.rowSize))
        if firstRow <= lastRow { for row in firstRow...lastRow { for o in obstacleRows[row] {
            let p = o.position, mid3 = p + V3(0, o.height * 0.5, 0), d = simd_distance(mid3, s.camera), tree = o.kind == .tree, look = o.look.rawValue
            let built = o.look == .cabin || o.look == .snowman, grown: Float = tree && course.spec.landscape.overgrown ? 1.3 : 1, size = tree || o.kind == .ice ? o.height * grown : built ? 1 : o.radius * 1.12
            let inst = ObjectInstance(positionYaw: V4(p, o.yaw), scale: V4(size, size, built ? 0.5 : o.variant, tree || built || o.kind == .ice ? 0 : -1))
            if d < 200, o.kind != .ice {
                for c in 0..<2 {
                    let off = mid3 - centers[c], across = off - theme.sun * simd_dot(off, theme.sun)
                    if simd_length(across) < radii[c] * 1.42 + o.height * 0.5 { cast[c][look].append(inst) }
                }
            }
            guard frustum.contains(mid3, radius: max(o.height * 0.62 * grown * grown, o.radius * 1.3)) else { continue }
            // Never let something between the camera and the racer fill the screen.
            if p.z > s.racerPosition.z + 0.8, simd_length(SIMD2(p.x - s.camera.x, p.z - s.camera.z)) < (tree ? o.height * 0.24 * grown * grown : o.radius * 1.2) + 1.2 { continue }
            if o.kind == .ice { spires.append(inst) } else { visible[look][d < (tree ? 36 / grown : 45) ? 0 : d < 130 / (grown * grown) ? 1 : 2].append(inst) }
        } } }
        for row in max(0, firstRow)..<min(shrubs.count, firstRow + 6) { bushes += shrubs[row].filter { simd_distance($0.positionYaw.xyz, s.camera) < (course.spec.landscape.overgrown ? 90 : 75) && frustum.contains($0.positionYaw.xyz, radius: 1) } }
        let still = [ObjectInstance(positionYaw: .zero, scale: V4(1, 1, 0.5, 0))]
        var fishes: [ObjectInstance] = []
        for (i, f) in course.fish.enumerated() where !(i < s.collected.count && s.collected[i]) {
            if let p = s.pulled[i] {      // nose first, wriggling, and shrinking as it is swallowed
                let to = s.racerPosition - p.xyz, k = p.w, size = 1.15 * (1 - 0.55 * smoothstep(0.7, 1, k))
                let facing = atan2(-to.x, -to.z) + sin(s.time * 34 + f.z) * 0.35, idle = s.time * 2.2 + f.z * 0.3
                fishes.append(ObjectInstance(positionYaw: V4(p.xyz, idle + wrapAngle(facing - idle) * smoothstep(0, 0.3, k)), scale: V4(size, size, 0.5, 0.95)))
                continue
            }
            guard abs(f.z - s.camera.z) < 260, frustum.contains(f, radius: 0.7) else { continue }
            fishes.append(ObjectInstance(positionYaw: V4(f + V3(0, sin(s.time * 2.4 + f.z) * 0.1, 0), s.time * 2.2 + f.z * 0.3), scale: V4(1.15, 1.15, 0.5, 0.75)))
        }
        var powerLists: [[ObjectInstance]] = [[], [], []]
        for (i, p) in course.powerUps.enumerated() where !(i < s.takenPowers.count && s.takenPowers[i]) && frustum.contains(p.position, radius: 1) {
            powerLists[p.kind.rawValue].append(ObjectInstance(positionYaw: V4(p.position + V3(0, 0.12 * sin(s.time * 3 + p.position.z), 0), sin(s.time * 1.8) * 0.9), scale: V4(1.15, 1.15, 0.5, 1.15)))
        }
        var propLists: [[ObjectInstance]] = [[], [], [], []]
        for p in props where frustum.contains(p.instance.positionYaw.xyz + V3(0, 2, 0), radius: p.mesh > 1 ? 24 : 3) { propLists[p.mesh].append(p.instance) }

        var chunks: [ChunkInstance] = []
        func visit(_ i: Int) {
            let n = nodes[i]; guard frustum.contains(min: n.lo, max: n.hi) else { return }
            let closest = simd_clamp(s.camera, n.lo, n.hi)
            if !n.children.isEmpty, simd_distance(closest, s.camera) < n.size * 2.0 { n.children.forEach(visit) }
            else { chunks.append(ChunkInstance(originSize: V4(n.x, n.z, n.size, n.size * 0.05))) }
        }
        roots.forEach(visit)

        let cb = queue.makeCommandBuffer()!
        func render(_ d: MTLRenderPassDescriptor, _ label: String, _ body: (MTLRenderCommandEncoder) -> Void) {
            let e = cb.makeRenderCommandEncoder(descriptor: d)!; e.label = label; body(e); e.endEncoding()
        }
        func objects(_ e: MTLRenderCommandEncoder, _ m: Mesh, _ list: [ObjectInstance]) {
            guard !list.isEmpty else { return }
            e.setVertexBuffer(m.vertices, offset: 0, index: 1); e.setVertexBuffer(arena, offset: upload(list), index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: m.count, indexType: .uint32, indexBuffer: m.indices, indexBufferOffset: 0, instanceCount: list.count)
        }
        /// Stretches that begin less than `reach` metres ahead and are not yet behind the camera.
        func large(_ e: MTLRenderCommandEncoder, _ list: [Mesh?], _ reach: Float) {
            for (i, m) in list.enumerated() { if let m, Float(i) * Course.stretch < reach - s.camera.z, Float(i + 1) * Course.stretch > -s.camera.z - 45 { objects(e, m, still) } }
        }
        func drawCharacter(_ e: MTLRenderCommandEncoder, _ r: Drawn) {
            e.setVertexBuffer(r.mesh.vertices, offset: 0, index: 1); e.setVertexBuffer(arena, offset: r.uniforms, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: r.mesh.count, indexType: .uint32, indexBuffer: r.mesh.indices, indexBufferOffset: 0)
            if r.scarfCount > 3 {
                e.setCullMode(.none); e.setVertexBuffer(arena, offset: r.scarf, index: 1)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: r.scarfCount)
            }
        }

        func drawFur(_ e: MTLRenderCommandEncoder, _ r: Drawn) {
            guard r.layers > 0, let pelt = r.pelt else { return }
            e.setCullMode(.back); e.setRenderPipelineState(pipe.fur); e.setVertexBuffer(pelt.vertices, offset: 0, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: pelt.count, indexType: .uint32, indexBuffer: pelt.indices, indexBufferOffset: 0, instanceCount: r.layers)
        }

        for c in 0..<2 {
            let d = MTLRenderPassDescriptor()
            d.depthAttachment.texture = shadowMap; d.depthAttachment.slice = c; d.depthAttachment.loadAction = .clear; d.depthAttachment.clearDepth = 1; d.depthAttachment.storeAction = .store
            render(d, "Shadow \(c)") { e in
                e.setDepthStencilState(depthShadow); e.setDepthClipMode(.clamp); e.setDepthBias(2, slopeScale: 2.5, clamp: 0.02)
                e.setFrontFacing(.counterClockwise); e.setCullMode(.none)
                e.setVertexBuffer(arena, offset: uniformOffset, index: 0); var slice = UInt32(c); e.setVertexBytes(&slice, length: 4, index: 3)
                e.setRenderPipelineState(pipe.objectShadow)
                for (i, m) in scenery.enumerated() where !m.isEmpty { objects(e, m[c == 1 && course.spec.landscape.overgrown ? 2 : 1], cast[c][i]) }; objects(e, spire, spires)
                large(e, structures, 200); large(e, details, c == 0 ? 45 : 110)
                if c == 0 { for (i, m) in [flagA, flagB, startGate, finishGate].enumerated() { objects(e, m, propLists[i]) }; objects(e, fish, fishes); for (i, m) in powers.enumerated() { objects(e, m, powerLists[i]) } }
                e.setRenderPipelineState(pipe.characterShadow); drawCharacter(e, player)
            }
        }

        // Press the new trail into the snow and wipe the strip about to be reused.
        let td = MTLRenderPassDescriptor(); td.colorAttachments[0].texture = trailTexture; td.colorAttachments[0].storeAction = .store
        let restart = s.resetTrail || clearedTo == .infinity || abs(front - clearedTo) > 50
        td.colorAttachments[0].loadAction = restart ? .clear : .load
        render(td, "Trail") { e in
            if !restart, front < clearedTo {
                var range = SIMD2(front, clearedTo)
                e.setRenderPipelineState(pipe.trailClear); e.setVertexBytes(&range, length: 8, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 2)
            }
            if !s.stamps.isEmpty {
                e.setRenderPipelineState(pipe.trail); e.setVertexBuffer(arena, offset: upload(s.stamps), index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: s.stamps.count * 2)
            }
        }
        clearedTo = restart ? front : min(clearedTo, front)

        let md = MTLRenderPassDescriptor()
        md.colorAttachments[0].texture = msaa; md.colorAttachments[0].resolveTexture = hdr
        md.colorAttachments[0].loadAction = .dontCare; md.colorAttachments[0].storeAction = .multisampleResolve
        md.depthAttachment.texture = depth; md.depthAttachment.loadAction = .clear; md.depthAttachment.clearDepth = 0; md.depthAttachment.storeAction = .dontCare
        render(md, "Scene") { e in
            e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(vw), height: Double(vh), znear: 0, zfar: 1))
            e.setScissorRect(MTLScissorRect(x: 0, y: 0, width: vw, height: vh))
            e.setVertexBuffer(arena, offset: uniformOffset, index: 0); e.setFragmentBuffer(arena, offset: uniformOffset, index: 0)
            e.setFragmentTexture(noiseTexture, index: 2); e.setFragmentTexture(trailTexture, index: 3); e.setFragmentTexture(shadowMap, index: 4)
            e.setFrontFacing(.counterClockwise); e.setCullMode(.back); e.setDepthStencilState(depthWrite)
            if !s.hidesPlayer { e.setRenderPipelineState(pipe.character); e.setFragmentBuffer(arena, offset: player.uniforms, index: 2); drawCharacter(e, player); drawFur(e, player) }
            for (i, r) in others.enumerated() {
                e.setCullMode(.back); e.setRenderPipelineState(s.others[i].ghost > 0 ? pipe.ghost : pipe.character)
                e.setFragmentBuffer(arena, offset: r.uniforms, index: 2); drawCharacter(e, r); drawFur(e, r)
            }
            e.setCullMode(.back); e.setRenderPipelineState(pipe.object)
            for (i, m) in scenery.enumerated() where !m.isEmpty { objects(e, m[0], visible[i][0]) }
            objects(e, fish, fishes)
            for (i, m) in powers.enumerated() { objects(e, m, powerLists[i]) }
            for (i, m) in [flagA, flagB, startGate, finishGate].enumerated() { objects(e, m, propLists[i]) }
            objects(e, spire, spires)
            large(e, structures, 900); large(e, details, 150); large(e, towers, 650)
            objects(e, paint, [ObjectInstance(positionYaw: .zero, scale: V4(1, 1, 0.5, 0))])
            for l in 1...2 { for (i, m) in scenery.enumerated() where !m.isEmpty { objects(e, m[l], visible[i][l]) } }; objects(e, shrub, bushes)

            e.setCullMode(.none); e.setRenderPipelineState(pipe.terrain)
            e.setVertexBuffer(grid.vertices, offset: 0, index: 1); e.setVertexBuffer(arena, offset: upload(chunks), index: 2); e.setVertexTexture(heightTexture, index: 0)
            e.setFragmentTexture(bakedTexture, index: 0); e.setFragmentTexture(maskTexture, index: 1)
            if !chunks.isEmpty {
                e.drawIndexedPrimitives(type: .triangle, indexCount: grid.count, indexType: .uint32, indexBuffer: grid.indices, indexBufferOffset: 0, instanceCount: chunks.count)
            }
            e.setRenderPipelineState(pipe.mountain); e.setVertexBuffer(mountains.vertices, offset: 0, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: mountains.count, indexType: .uint32, indexBuffer: mountains.indices, indexBufferOffset: 0)
            e.setDepthStencilState(depthRead); e.setRenderPipelineState(pipe.sky); e.setFragmentTexture(noiseTexture, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if !s.particles.isEmpty {
                e.setRenderPipelineState(pipe.particle); e.setVertexBuffer(arena, offset: upload(s.particles), index: 1)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: s.particles.count)
            }
            e.setRenderPipelineState(pipe.snowfall)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: theme.flakes)
        }

        func post(_ target: MTLTexture, _ p: MTLRenderPipelineState, _ inputs: [MTLTexture], _ u: PostUniforms, load: MTLLoadAction = .dontCare) {
            let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = target; d.colorAttachments[0].loadAction = load; d.colorAttachments[0].storeAction = .store
            render(d, "Post") { e in
                e.setRenderPipelineState(p); var u = u; e.setFragmentBytes(&u, length: MemoryLayout<PostUniforms>.stride, index: 0)
                for (i, t) in inputs.enumerated() { e.setFragmentTexture(t, index: i) }
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        }
        func params(_ t: MTLTexture, _ scale: SIMD2<Float> = SIMD2(1, 1), amount: Float = 0) -> PostUniforms {
            PostUniforms(uvScale: scale, texel: SIMD2(1 / Float(t.width), 1 / Float(t.height)), amount: amount, speed: s.speed, flash: s.flash, time: s.time)
        }
        post(bloom[0], pipe.bloomFirst, [hdr!], params(hdr!, uvScale, amount: 1.9))
        for i in 1..<bloom.count { post(bloom[i], pipe.bloomDown, [bloom[i - 1]], params(bloom[i - 1])) }
        for i in stride(from: bloom.count - 1, to: 0, by: -1) { post(bloom[i - 1], pipe.bloomUp, [bloom[i]], params(bloom[i]), load: .load) }

        // Signals even when this renderer is gone, as after changing course: freeing a semaphore that is still owed a signal stops the app.
        cb.addCompletedHandler { [weak self, inFlight] b in
            if let self { self.statsLock.lock(); self.latestGPU = Float((b.gpuEndTime - b.gpuStartTime) * 1000); self.statsLock.unlock() }
            inFlight.signal()
        }
        if let (target, drawable) = output() {
            post(target, pipe.composite, [hdr!, bloom[0]], params(hdr!, uvScale))
            if let drawable { cb.present(drawable) }
        }
        cb.commit()
        if wait { cb.waitUntilCompleted() }
    }
}
