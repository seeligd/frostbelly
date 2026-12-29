import simd

/// A crevasse across the run. Fall in and you restart just past it, from a standstill.
public struct Pit: Sendable {
    /// Where it begins, how long the gap is, and its offset and width. `width` 0 spans the whole run.
    public var d: Float, length: Float, u: Float, width: Float
    /// Offset and half width of a bridge, if there is one.
    public var bridge: (u: Float, half: Float)?
    /// How far a hanging bridge dips in the middle, in metres. A plain bridge arches up a little instead.
    public var sag: Float
    /// Which lane it lies in: 0 is the main run, 1 the first branch.
    var lane = 0
    public init(d: Float, length: Float, u: Float = 0, width: Float = 0, bridge: (u: Float, half: Float)? = nil, sag: Float = -0.25) {
        self.sag = sag; self.d = d; self.length = length; self.u = u; self.width = width; self.bridge = bridge
    }
    public var end: Float { d + length }
    static let depth: Float = 15
}

/// A covered bobsled run that leaves one side of the piste and rejoins it further down, or a tube standing on the piste itself.
/// Its roof can be ridden too. No two may overlap along a course.
public struct Tunnel: Sendable {
    public var start: Float, end: Float, side: Float, offset: Float
    /// Stands on the run, `offset` metres right of its middle, instead of beside it.
    public var onRun = false
    public init(start: Float, end: Float, side: Float, offset: Float = 24) { self.start = start; self.end = end; self.side = side; self.offset = offset }
    public init(_ start: Float, _ end: Float, onRun offset: Float) { self.init(start: start, end: end, side: 1, offset: offset); onRun = true }
    /// Half width of the channel, and the headroom under the roof.
    public static let half: Float = 4.4, headroom: Float = 6.4
    /// How far each side of the middle the roof can be ridden, and how far out the walls push.
    static let ridable: Float = 4.2, outside: Float = 5.6
    /// Height of the outside of the roof above the floor, `dx` metres from the middle.
    public static func shell(_ dx: Float) -> Float { 2.5 + 4.52 * sqrt(max(0, 1 - dx * dx / 25.7)) }
}

/// A bridge deck: a second surface above the terrain.
public struct Deck: Sendable {
    public var from: SIMD3<Float>, to: SIMD3<Float>, half: Float
    /// Four times the height of the middle above a straight line.
    public var bow: Float = 1
    public func point(_ t: Float) -> SIMD3<Float> { simd_mix(from, to, SIMD3(repeating: t)) + SIMD3(0, bow * t * (1 - t), 0) }
    /// Height and normal, or nil off the deck.
    public func surface(x: Float, z: Float) -> (height: Float, normal: SIMD3<Float>)? {
        guard z <= from.z, z >= to.z else { return nil }
        let t = (from.z - z) / (from.z - to.z), p = point(t)
        guard abs(x - p.x) <= half else { return nil }
        let rise = (to.y - from.y) + bow * (1 - 2 * t)
        return (p.y, simd_normalize(SIMD3(0, from.z - to.z, rise)))
    }
}

/// Another way down: a second valley that leaves the run and rejoins it, with its own things in it.
/// Offsets inside a branch are measured from the branch's own centre line.
public struct Branch: Sendable {
    public enum Style: Int, Sendable { case easy, fish, fast }
    public struct Node: Sendable {
        /// Distance, position across the mountain, and half width.
        public var d: Float, x: Float, width: Float
        public init(_ d: Float, x: Float, width: Float) { self.d = d; self.x = x; self.width = width }
    }
    /// Shown when a racer picks this way; empty for a simple loop around an island.
    public var name: String, style: Style
    public var start: Float, end: Float, join: Float, wall: Float
    public var path: [Node]
    public var kickers: [Kicker], ice: [IcePatch], ribbons: [IceRibbon], fish: [FishLine], rocks: [SIMD3<Float>], trees: [SIMD3<Float>]
    public var powers: [(PowerKind, Float, Float)], pits: [Pit]
    public init(_ name: String = "", style: Style = .easy, start: Float, end: Float, join: Float = 100, wall: Float = 0.06, path: [Node], kickers: [Kicker] = [], ice: [IcePatch] = [],
                ribbons: [IceRibbon] = [], fish: [FishLine] = [], rocks: [SIMD3<Float>] = [], trees: [SIMD3<Float>] = [], powers: [(PowerKind, Float, Float)] = [], pits: [Pit] = []) {
        self.name = name; self.style = style; self.start = start; self.end = end; self.join = join; self.wall = wall; self.path = path
        self.kickers = kickers; self.ice = ice; self.ribbons = ribbons; self.fish = fish; self.rocks = rocks; self.trees = trees; self.powers = powers; self.pits = pits
    }
}

/// Ice that follows the run, covering a fraction of its width.
public struct IceRibbon: Sendable {
    public var from: Float, to: Float, cover: Float
    public init(_ from: Float, _ to: Float, cover: Float = 0.6) { self.from = from; self.to = to; self.cover = cover }
}

/// A raised path down the middle of the run: a long ramp up, a flat top, and a cliff at the end.
public struct Ridge: Sendable {
    public var start: Float, end: Float, half: Float, height: Float, ramp: Float
    public init(_ start: Float, _ end: Float, half: Float, height: Float, ramp: Float = 48) { self.start = start; self.end = end; self.half = half; self.height = height; self.ramp = ramp }
    static let shoulder: Float = 7
    /// 0...1 of the full height.
    func rise(_ d: Float) -> Float { smoothstep(start, start + ramp, d) * (1 - smoothstep(end, end + 2.5, d)) }
}

/// A step in the whole mountainside, like a frozen waterfall.
public struct Drop: Sendable {
    public var d: Float, height: Float
    public init(_ d: Float, _ height: Float) { self.d = d; self.height = height }
}

/// A snowy island in a lake.
public struct Island: Sendable {
    public var d: Float, u: Float, radius: Float, height: Float, trees: Int
    public init(_ d: Float, u: Float, radius: Float, height: Float = 1.8, trees: Int = 3) { self.d = d; self.u = u; self.radius = radius; self.height = height; self.trees = trees }
}

/// The front of a ruined building beside the run: solid, and as long as several bays of arches.
public struct Ruin: Sendable {
    /// Where it begins, which side it stands on (-1 or 1), its distance from the edge of the run, length and number of storeys.
    public var d: Float, side: Float, away: Float, length: Float, floors: Int
    public init(_ d: Float, side: Float, away: Float = 3, length: Float = 16, floors: Int = 3) { self.d = d; self.side = side; self.away = away; self.length = length; self.floors = floors }
    /// How far back the building reaches.
    public static let depth: Float = 7
}

/// What the mountain is made of. Changes the scenery, never the run itself.
public struct Landscape: Sendable {
    /// Snowy mountains; a ruined city under jungle, with moss for snow and streams for ice; a desert, with sand and oases; or a skate park of painted concrete.
    public enum Style: Int, Sendable, CaseIterable { case snow, city, desert, park }
    public var style = Style.snow
    /// How common fir, spruce, birch and dead trees are.
    public var trees = SIMD4<Float>(0.6, 0.3, 0.1, 0)
    public var rock = SIMD3<Float>(0.24, 0.25, 0.30)
    /// Bare rock on steep ground (0...1), and how high the crags beside the run stand, in metres.
    public var bare: Float = 0.6, crags: Float = 6
    public var peaks: Int32 = 0, peakHeight: Float = 1
    public init(trees: SIMD4<Float> = SIMD4(0.6, 0.3, 0.1, 0), rock: SIMD3<Float> = SIMD3(0.24, 0.25, 0.30), bare: Float = 0.6, crags: Float = 6, peaks: Int32 = 0, peakHeight: Float = 1, style: Style = .snow) {
        self.style = style
        self.trees = trees; self.rock = rock; self.bare = bare; self.crags = crags; self.peaks = peaks; self.peakHeight = peakHeight
    }
}
