#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>

// Just enough maths for the game. Matrices are column-major, as shaders expect.

constexpr float PI = 3.14159265358979f;

struct V2 { float x = 0, y = 0; };
struct V3 {
    float x = 0, y = 0, z = 0;
    V3 operator+(V3 b) const { return {x + b.x, y + b.y, z + b.z}; }
    V3 operator-(V3 b) const { return {x - b.x, y - b.y, z - b.z}; }
    V3 operator*(float k) const { return {x * k, y * k, z * k}; }
    V3 operator/(float k) const { return {x / k, y / k, z / k}; }
    V3 operator-() const { return {-x, -y, -z}; }
    V3 &operator+=(V3 b) { return *this = *this + b; }
    V3 &operator-=(V3 b) { return *this = *this - b; }
    V3 &operator*=(float k) { return *this = *this * k; }
};
struct V4 {
    float x = 0, y = 0, z = 0, w = 0;
    V4() = default;
    V4(float x, float y, float z, float w) : x(x), y(y), z(z), w(w) {}
    V4(V3 v, float w) : x(v.x), y(v.y), z(v.z), w(w) {}
    V3 xyz() const { return {x, y, z}; }
    V4 operator+(V4 b) const { return {x + b.x, y + b.y, z + b.z, w + b.w}; }
    V4 operator-(V4 b) const { return {x - b.x, y - b.y, z - b.z, w - b.w}; }
    V4 operator*(float k) const { return {x * k, y * k, z * k, w * k}; }
};

inline float dot(V3 a, V3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline V3 cross(V3 a, V3 b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
inline float lengthSquared(V3 a) { return dot(a, a); }
inline float length(V3 a) { return std::sqrt(dot(a, a)); }
inline float length(float x, float y) { return std::sqrt(x * x + y * y); }
inline V3 normalize(V3 a) { return a * (1 / length(a)); }
inline V3 lerp(V3 a, V3 b, float t) { return a + (b - a) * t; }
inline float dot(V4 a, V4 b) { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w; }
inline float distance(V3 a, V3 b) { return length(a - b); }

inline float clamp(float v, float lo, float hi) { return std::min(std::max(v, lo), hi); }
inline float lerp(float a, float b, float t) { return a + (b - a) * t; }
inline V4 lerp(V4 a, V4 b, float t) { return a + (b - a) * t; }
inline float smoothstep(float a, float b, float v) { float t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); }
inline float wrapAngle(float a) {
    float r = std::fmod(a, 2 * PI);
    if (r > PI) r -= 2 * PI; else if (r < -PI) r += 2 * PI;
    return r;
}

struct M4 {
    V4 c[4] = {{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}};
    V4 operator*(V4 v) const { return c[0] * v.x + c[1] * v.y + c[2] * v.z + c[3] * v.w; }
    M4 operator*(const M4 &b) const { M4 r; for (int i = 0; i < 4; i++) r.c[i] = *this * b.c[i]; return r; }

    static M4 translate(V3 t) { M4 m; m.c[3] = V4(t, 1); return m; }
    static M4 scale(V3 s) { M4 m; m.c[0].x = s.x; m.c[1].y = s.y; m.c[2].z = s.z; return m; }
    static M4 rotate(float angle, V3 a) {      // `a` must be a unit vector
        float s = std::sin(angle), k = std::cos(angle), t = 1 - k; M4 m;
        m.c[0] = {t * a.x * a.x + k, t * a.x * a.y + s * a.z, t * a.x * a.z - s * a.y, 0};
        m.c[1] = {t * a.x * a.y - s * a.z, t * a.y * a.y + k, t * a.y * a.z + s * a.x, 0};
        m.c[2] = {t * a.x * a.z + s * a.y, t * a.y * a.z - s * a.x, t * a.z * a.z + k, 0};
        return m;
    }
    /// Rotation around a joint.
    static M4 pivot(V3 p, const M4 &r) { return translate(p) * r * translate(-p); }
    static M4 basis(V3 x, V3 y, V3 z, V3 o) { M4 m; m.c[0] = V4(x, 0); m.c[1] = V4(y, 0); m.c[2] = V4(z, 0); m.c[3] = V4(o, 1); return m; }
    /// Right-handed, reversed depth (near = 1, far = 0) for precision at distance.
    static M4 perspective(float fovY, float aspect, float near, float far) {
        float y = 1 / std::tan(fovY / 2), k = near / (far - near); M4 m;
        m.c[0] = {y / aspect, 0, 0, 0}; m.c[1] = {0, y, 0, 0}; m.c[2] = {0, 0, k, -1}; m.c[3] = {0, 0, far * k, 0};
        return m;
    }
    static M4 look(V3 eye, V3 f, V3 up = {0, 1, 0}) {
        V3 z = -normalize(f), x = normalize(cross(up, z)), y = cross(z, x); M4 m;
        m.c[0] = {x.x, y.x, z.x, 0}; m.c[1] = {x.y, y.y, z.y, 0}; m.c[2] = {x.z, y.z, z.z, 0};
        m.c[3] = {-dot(x, eye), -dot(y, eye), -dot(z, eye), 1};
        return m;
    }
    static M4 ortho(float r, float depth) {
        M4 m; m.c[0].x = 1 / r; m.c[1].y = 1 / r; m.c[2].z = -1 / (2 * depth); m.c[3].z = 0.5f; return m;
    }
    V4 row(int i) const { auto g = [&](const V4 &v) { return i == 0 ? v.x : i == 1 ? v.y : i == 2 ? v.z : v.w; }; return {g(c[0]), g(c[1]), g(c[2]), g(c[3])}; }
    M4 inverse() const {
        float m[16], o[16]; for (int i = 0; i < 4; i++) { m[i * 4] = c[i].x; m[i * 4 + 1] = c[i].y; m[i * 4 + 2] = c[i].z; m[i * 4 + 3] = c[i].w; }
        auto minor = [&](int col, int row) {
            float s[9]; int n = 0;
            for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) if (i != col && j != row) s[n++] = m[i * 4 + j];
            float d = s[0] * (s[4] * s[8] - s[5] * s[7]) - s[1] * (s[3] * s[8] - s[5] * s[6]) + s[2] * (s[3] * s[7] - s[4] * s[6]);
            return (col + row) % 2 ? -d : d;
        };
        float det = 0; for (int j = 0; j < 4; j++) det += m[j] * minor(0, j);
        for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) o[j * 4 + i] = minor(i, j) / det;
        M4 r; for (int i = 0; i < 4; i++) r.c[i] = {o[i * 4], o[i * 4 + 1], o[i * 4 + 2], o[i * 4 + 3]};
        return r;
    }
};

struct Frustum {
    V4 planes[5];
    explicit Frustum(const M4 &m) {
        V4 x = m.row(0), y = m.row(1), w = m.row(3), p[5] = {w + x, w - x, w + y, w - y, w};
        for (int i = 0; i < 5; i++) planes[i] = p[i] * (1 / length(p[i].xyz()));
    }
    bool contains(V3 c, float radius) const { for (auto &p : planes) if (dot(p.xyz(), c) + p.w < -radius) return false; return true; }
    bool contains(V3 lo, V3 hi) const {
        for (auto &p : planes) if (dot(p.xyz(), V3{p.x > 0 ? hi.x : lo.x, p.y > 0 ? hi.y : lo.y, p.z > 0 ? hi.z : lo.z}) + p.w < 0) return false;
        return true;
    }
};

/// Integer-hash noise: identical on every device, so courses match between players and platforms.
namespace noise {
inline float hash(int32_t x, int32_t y, int32_t seed = 0) {
    uint32_t h = uint32_t(x) * 374761393u + uint32_t(y) * 668265263u + uint32_t(seed) * 1274126177u;
    h = (h ^ (h >> 13)) * 1274126177u; h ^= h >> 16;
    return float(h & 0xFFFFFF) / float(0x1000000);
}
inline float value(float x, float y, int32_t seed = 0) {
    float fx = std::floor(x), fy = std::floor(y); int32_t ix = int32_t(fx), iy = int32_t(fy);
    float tx = x - fx, ty = y - fy, ux = tx * tx * tx * (tx * (tx * 6 - 15) + 10), uy = ty * ty * ty * (ty * (ty * 6 - 15) + 10);
    float a = hash(ix, iy, seed), b = hash(ix + 1, iy, seed), c = hash(ix, iy + 1, seed), d = hash(ix + 1, iy + 1, seed);
    return (a + (b - a) * ux) * (1 - uy) + (c + (d - c) * ux) * uy;
}
/// Roughly -1...1.
inline float fbm(float x, float y, int octaves, int32_t seed = 0) {
    float sum = 0, amp = 0.5f, fx = x, fy = y;
    for (int o = 0; o < octaves; o++) { sum += amp * (value(fx, fy, seed + o) * 2 - 1); amp *= 0.5f; fx *= 2.03f; fy *= 2.03f; }
    return sum;
}
}
