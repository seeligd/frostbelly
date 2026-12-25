import simd

/// A crevasse across the run. Fall in and you restart just past it, from a standstill.
public struct Pit: Sendable {
    /// Where it begins, how long the gap is, and its offset and width. `width` 0 spans the whole run.
    public var d: Float, length: Float, u: Float, width: Float
    /// Offset and half width of a bridge, if there is one.
    public var bridge: (u: Float, half: Float)?
    public init(d: Float, length: Float, u: Float = 0, width: Float = 0, bridge: (u: Float, half: Float)? = nil) {
        self.d = d; self.length = length; self.u = u; self.width = width; self.bridge = bridge
    }
    public var end: Float { d + length }
    static let depth: Float = 15
}

/// A covered bobsled run that leaves one side of the piste and rejoins it further down.
public struct Tunnel: Sendable {
    public var start: Float, end: Float, side: Float, offset: Float
    public init(start: Float, end: Float, side: Float, offset: Float = 24) { self.start = start; self.end = end; self.side = side; self.offset = offset }
    /// Half width of the channel, and the headroom under the roof.
    public static let half: Float = 4.4, headroom: Float = 6.4
}

/// A bridge deck: a second surface above the terrain.
public struct Deck: Sendable {
    public var from: SIMD3<Float>, to: SIMD3<Float>, half: Float
    public func point(_ t: Float) -> SIMD3<Float> { simd_mix(from, to, SIMD3(repeating: t)) + SIMD3(0, 1.0 * t * (1 - t), 0) }
    /// Height and normal, or nil off the deck.
    public func surface(x: Float, z: Float) -> (height: Float, normal: SIMD3<Float>)? {
        guard z <= from.z, z >= to.z else { return nil }
        let t = (from.z - z) / (from.z - to.z), p = point(t)
        guard abs(x - p.x) <= half else { return nil }
        let rise = (to.y - from.y) + 1.0 * (1 - 2 * t)
        return (p.y, simd_normalize(SIMD3(0, from.z - to.z, rise)))
    }
}
