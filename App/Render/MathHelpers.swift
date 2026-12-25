import simd

typealias V3 = SIMD3<Float>
typealias V4 = SIMD4<Float>
typealias M4 = simd_float4x4

extension SIMD4 where Scalar == Float { var xyz: V3 { V3(x, y, z) } }

extension M4 {
    static let identity = matrix_identity_float4x4
    static func translate(_ t: V3) -> M4 { M4(columns: (V4(1, 0, 0, 0), V4(0, 1, 0, 0), V4(0, 0, 1, 0), V4(t, 1))) }
    static func scale(_ s: V3) -> M4 { M4(diagonal: V4(s, 1)) }
    static func rotate(_ angle: Float, _ axis: V3) -> M4 { M4(simd_quatf(angle: angle, axis: simd_normalize(axis))) }
    /// Rotation around a joint.
    static func pivot(_ p: V3, _ r: M4) -> M4 { translate(p) * r * translate(-p) }
    static func basis(x: V3, y: V3, z: V3, origin: V3) -> M4 { M4(columns: (V4(x, 0), V4(y, 0), V4(z, 0), V4(origin, 1))) }

    /// Right-handed, reversed depth (near = 1, far = 0) for precision at distance.
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> M4 {
        let y = 1 / tan(fovY / 2), k = near / (far - near)
        return M4(columns: (V4(y / aspect, 0, 0, 0), V4(0, y, 0, 0), V4(0, 0, k, -1), V4(0, 0, far * k, 0)))
    }
    static func look(from eye: V3, forward f: V3, up: V3 = V3(0, 1, 0)) -> M4 {
        let z = -simd_normalize(f), x = simd_normalize(simd_cross(up, z)), y = simd_cross(z, x)
        return M4(columns: (V4(x.x, y.x, z.x, 0), V4(x.y, y.y, z.y, 0), V4(x.z, y.z, z.z, 0),
                            V4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
    }
    static func ortho(radius r: Float, depth: Float) -> M4 {
        M4(columns: (V4(1 / r, 0, 0, 0), V4(0, 1 / r, 0, 0), V4(0, 0, -1 / (2 * depth), 0), V4(0, 0, 0.5, 1)))
    }
}

struct Frustum {
    var planes: [V4]
    init(_ m: M4) {
        let t = m.transpose
        planes = [t[3] + t[0], t[3] - t[0], t[3] + t[1], t[3] - t[1]].map { $0 / simd_length($0.xyz) }
        planes.append(t[3] / simd_length(t[3].xyz))
    }
    @inline(__always) func contains(_ c: V3, radius: Float) -> Bool {
        for p in planes where simd_dot(p.xyz, c) + p.w < -radius { return false }
        return true
    }
    func contains(min lo: V3, max hi: V3) -> Bool {
        for p in planes {
            let far = V3(p.x > 0 ? hi.x : lo.x, p.y > 0 ? hi.y : lo.y, p.z > 0 ? hi.z : lo.z)
            if simd_dot(p.xyz, far) + p.w < 0 { return false }
        }
        return true
    }
}
