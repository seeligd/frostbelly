import simd

/// Integer-hash noise: identical on every device, so courses match between players.
public enum Noise {
    @inline(__always) public static func hash(_ x: Int32, _ y: Int32, _ seed: Int32 = 0) -> Float {
        var h = UInt32(bitPattern: x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 1_274_126_177)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFF_FFFF) / Float(0x100_0000)
    }

    @inline(__always) public static func value(_ x: Float, _ y: Float, _ seed: Int32 = 0) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let ix = Int32(fx), iy = Int32(fy)
        let tx = x - fx, ty = y - fy
        let ux = tx * tx * tx * (tx * (tx * 6 - 15) + 10)
        let uy = ty * ty * ty * (ty * (ty * 6 - 15) + 10)
        let a = hash(ix, iy, seed), b = hash(ix &+ 1, iy, seed)
        let c = hash(ix, iy &+ 1, seed), d = hash(ix &+ 1, iy &+ 1, seed)
        return (a + (b - a) * ux) * (1 - uy) + (c + (d - c) * ux) * uy
    }

    /// Roughly -1...1.
    public static func fbm(_ x: Float, _ y: Float, octaves: Int, seed: Int32 = 0) -> Float {
        var sum: Float = 0, amp: Float = 0.5, fx = x, fy = y
        for o in 0..<octaves {
            sum += amp * (value(fx, fy, seed &+ Int32(o)) * 2 - 1)
            amp *= 0.5; fx *= 2.03; fy *= 2.03
        }
        return sum
    }
}

@inline(__always) public func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(max(v, lo), hi) }
@inline(__always) public func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) public func smoothstep(_ a: Float, _ b: Float, _ v: Float) -> Float {
    let t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
}
/// Wraps an angle to -pi...pi.
@inline(__always) public func wrapAngle(_ a: Float) -> Float {
    var r = a.truncatingRemainder(dividingBy: 2 * .pi)
    if r > .pi { r -= 2 * .pi } else if r < -.pi { r += 2 * .pi }
    return r
}
