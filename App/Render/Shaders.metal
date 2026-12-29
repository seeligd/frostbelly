#include <metal_stdlib>
#include "ShaderTypes.h"
using namespace metal;

constant float PI = 3.14159265;
constexpr sampler linearRepeat(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
constexpr sampler shadowSampler(filter::linear, address::clamp_to_edge, compare_func::less_equal);

struct MeshVertex { packed_float3 position; packed_float3 normal; uchar4 color; uchar4 extra; };

static float hash21(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

// MARK: Sky

static float3 skyGradient(float3 dir, constant FrameUniforms &u) {
    float3 sun = u.sun.xyz;
    float up = max(dir.y, 0.0);
    float facing = 0.5 + 0.5 * dot(normalize(dir.xz + 1e-5), normalize(sun.xz));
    float3 horizon = mix(u.horizon.rgb, u.glow.rgb, pow(facing, 5.0));
    float3 zenith = u.zenith.rgb;
    float3 c = mix(horizon, zenith, pow(smoothstep(0.0, 0.75, up), 0.62));
    float s = max(dot(dir, sun), 0.0);
    c += u.sunColor.rgb * (0.45 * pow(s, 8.0) + 0.9 * pow(s, 90.0));
    return c;
}

static float3 fogColor(float3 dir, constant FrameUniforms &u) {
    float3 sun = u.sun.xyz;
    float s = max(dot(dir, sun), 0.0);
    float facing = 0.5 + 0.5 * dot(normalize(dir.xz + 1e-5), normalize(sun.xz));
    return mix(u.horizon.rgb * 0.94, u.glow.rgb * 0.87, pow(facing, 5.0) * 0.8) + u.sunColor.rgb * 0.30 * pow(s, 10.0);
}

static float3 applyFog(float3 c, float3 world, constant FrameUniforms &u) {
    float3 d = world - u.camera.xyz; float dist = length(d);
    float f = 1.0 - exp(-pow(dist / u.ambient.w, 1.35));
    return mix(c, fogColor(d / max(dist, 1e-3), u), f);
}

struct SkyOut { float4 position [[position]]; float2 ndc; };
vertex SkyOut skyVertex(uint id [[vertex_id]]) {
    float2 p = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
    return { float4(p, 0, 1), p };          // reversed depth: 0 is far away
}

fragment float4 skyFragment(SkyOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]],
                            texture2d<float> noise [[texture(0)]]) {
    float4 w = u.invViewProj * float4(in.ndc, 0.5, 1);
    float3 dir = normalize(w.xyz / w.w - u.camera.xyz), sun = u.sun.xyz;
    float3 c = skyGradient(dir, u);
    float s = dot(dir, sun);
    c += u.sunColor.rgb * 34.0 * smoothstep(0.99935, 0.9997, s);

    // High, thin clouds lit from behind.
    if (dir.y > 0.02) {
        float2 p = dir.xz / (dir.y + 0.18) * 0.16 + u.camera.w * 0.0006;
        float n = noise.sample(linearRepeat, p, level(0)).b * 0.6
                + noise.sample(linearRepeat, p * float2(2.3, 3.4) + 0.3, level(0)).b * 0.28
                + noise.sample(linearRepeat, p * float2(6.1, 9.0) + 0.7, level(0)).b * 0.12;
        float cloud = smoothstep(0.50, 0.78, n) * smoothstep(0.02, 0.22, dir.y);
        float3 lit = mix(float3(0.80, 0.84, 0.95) * u.horizon.w, u.sunColor.rgb * 1.7, pow(max(s, 0.0), 4.0));
        c = mix(c, lit, cloud * 0.62);
    }

    float el = dir.y / max(length(dir.xz), 1e-3), night = u.zenith.w, stars = min(night * 2.0, 1.0), aurora = saturate(night * 2.0 - 1.0);
    if (night > 0.0 && dir.y > 0.0) {
        // Stars, then two slow curtains of aurora.
        float2 sp = float2(atan2(dir.x, -dir.z) * 90.0, asin(dir.y) * 90.0), cell = floor(sp);
        float star = hash21(cell), size = length(fract(sp) - 0.5 - (float2(hash21(cell + 3.1), hash21(cell + 8.7)) - 0.5) * 0.7);
        c += stars * smoothstep(0.93, 1.0, star) * smoothstep(0.14, 0.0, size) * (0.8 + 0.4 * sin(u.camera.w * 2 + star * 900)) * 1.5;
        float az = atan2(dir.x, -dir.z) / (2 * PI), t = u.camera.w;
        for (int i = 0; i < 2 && aurora > 0.0; i++) {
            float a = az * 2 * PI, q = t * 0.05 + i * 2.1;       // whole multiples of the angle, so there is no seam behind
            float wave = 0.5 + 0.20 * sin(a * 3 + q) + 0.14 * sin(a * 7 - q * 1.7 + i) + 0.08 * sin(a * 13 + q * 2.3);
            float base = 0.10 + 0.13 * i + (wave - 0.5) * 0.55, h = (el - base) / (0.34 + 0.12 * i);
            float ripple = wave * 5 + q;
            float rays = 0.56 + 0.20 * sin(a * 23 + ripple * 2) + 0.14 * sin(a * 41 - ripple * 3) + 0.10 * sin(a * 89 + ripple * 5);
            float body = smoothstep(0.0, 0.07, h) * exp(-max(h, 0.0) * 2.9) * smoothstep(0.05, 1.0, rays) * smoothstep(0.15, 0.75, wave);
            c += aurora * body * mix(float3(0.10, 1.05, 0.52), float3(0.50, 0.18, 0.95), smoothstep(0.12, 0.85, h)) * (1.0 - 0.35 * i);
        }
    }
    c = mix(c, fogColor(dir, u), smoothstep(0.06, -0.10, el));
    return float4(c, 1);
}

/// Light reflected upwards from snow, leaves, sand or concrete.
static float3 bounce(float style) { return style > 2.5 ? float3(0.075, 0.070, 0.120) : style > 1.5 ? float3(0.260, 0.165, 0.090) : style > 0.5 ? float3(0.045, 0.070, 0.035) : float3(0.26, 0.29, 0.36); }

// MARK: Desert

static float3 sandColor(float n) { return mix(float3(0.400, 0.215, 0.115), float3(0.590, 0.365, 0.215), n); }

/// Beds of red, rust and cream sandstone, slightly warped.
static float3 strata(float3 world, float3 rock, texture2d<float> noise) {
    float warp = noise.sample(linearRepeat, world.xz * 0.012).b, y = world.y * 0.135 + warp * 0.45;
    float broad = noise.sample(linearRepeat, float2(0.13, y * 0.19)).b, thin = noise.sample(linearRepeat, float2(world.x * 0.004 + world.z * 0.003 + 0.6, y * 0.83)).b, grain = noise.sample(linearRepeat, float2(world.x + world.z, world.y) * 0.19).b;
    float3 c = mix(rock * float3(0.62, 0.52, 0.55), rock * float3(1.35, 1.30, 1.25), smoothstep(0.36, 0.64, broad));
    c = mix(c, float3(0.70, 0.50, 0.33), smoothstep(0.60, 0.68, thin) * 0.75);
    return c * (0.72 + 0.56 * grain) * (1 - 0.35 * smoothstep(0.40, 0.34, thin));
}

/// Wind-rippled sand, red rock where it is steep, and clear water where the snowy courses have ice.
static float3 desertGround(float3 world, float3 V, float dist, float3 N, float steep, float ice, float powder, float groove, float shadow, float ao, texture2d<float> noise, constant FrameUniforms &u) {
    float3 sun = u.sun.xyz, direct = u.sunColor.rgb * u.sun.w * shadow; float n = noise.sample(linearRepeat, world.xz * 0.021).b, mid = noise.sample(linearRepeat, world.xz * 0.17).b;
    float phase = (world.z * 0.92 + world.x * 0.39) * 5.6 + n * 26, ripple = cos(phase) * (1 - smoothstep(0.6, 2.4, fwidth(phase))) * smoothstep(0.30, 0.55, mid + 0.25 * powder) * (1 - ice);
    float3 Ns = normalize(N + float3(0.39, 0, 0.92) * ripple * mix(0.13, 0.26, powder));
    float3 ambient = (u.ambient.rgb * (0.75 + 0.35 * Ns.y) + float3(0.045, 0.030, 0.018)) * ao, sand = sandColor(saturate(n * 0.55 + mid * 0.45 + ripple * 0.06)) * mix(1.06, 0.94, powder) * (1 - 0.40 * groove);
    sand = mix(sand, float3(0.300, 0.175, 0.085), smoothstep(0.0, 0.6, ice) * 0.8);       // damp at the water's edge
    float3 H = normalize(V + sun), color = sand * (direct * saturate((dot(Ns, sun) + 0.10) / 1.10) + ambient) + direct * float3(0.10, 0.07, 0.04) * pow(saturate(dot(Ns, H)), 18.0);
    float bare = smoothstep(0.15, 0.24, steep + (mid - 0.5) * 0.12) * max(u.rock.w * smoothstep(0.35, 0.9, powder), smoothstep(0.26, 0.40, steep));
    if (bare > 0.002) {
        float4 f = noise.sample(linearRepeat, float2(world.x + world.z, world.y) * float2(0.13, 0.31)); float3 Nr = normalize(N + float3(f.r - 0.5, (f.b - 0.5) * 0.6, f.g - 0.5) * 0.9);
        float3 rock = mix(strata(world, u.rock.rgb, noise), sandColor(mid), smoothstep(0.80, 0.92, Nr.y + (f.b - 0.5) * 0.25));
        color = mix(color, rock * (direct * saturate(dot(Nr, sun) * 0.92 + 0.08) + ambient), bare);
    }
    float wet = smoothstep(0.45, 0.75, ice) * (1 - smoothstep(0.14, 0.24, steep));
    if (wet > 0.002) {
        float t = u.camera.w; float4 a = noise.sample(linearRepeat, world.xz * 0.16 + float2(t * 0.012, t * 0.05)), b = noise.sample(linearRepeat, world.xz * 0.43 + float2(-t * 0.02, t * 0.09));
        float3 Nw = normalize(N + float3(a.r + b.r - 1, 0, a.g + b.g - 1) * 0.16), R = reflect(-V, Nw), Hw = normalize(V + sun); R.y = abs(R.y);
        float3 body = mix(float3(0.080, 0.330, 0.300), float3(0.012, 0.130, 0.165), smoothstep(0.75, 1.0, ice)) * (direct * 0.55 + ambient * 1.4);
        body = mix(body, skyGradient(R, u) * mix(0.6, 0.95, shadow), saturate(0.06 + 0.94 * pow(1 - saturate(dot(Nw, V)), 4.0))) + direct * 3.0 * pow(saturate(dot(Nw, Hw)), 260.0);
        body += float3(0.50, 0.60, 0.55) * (direct * 0.5 + ambient) * smoothstep(0.60, 0.74, a.b * 0.5 + b.b * 0.5) * 0.35;
        color = mix(color, body, wet * 0.95);
    }
    return color;
}

// MARK: Skate park

static float3 neonTone(float k) { k = fract(k) * 4; return k < 1 ? float3(0.022, 0.290, 0.350) : k < 2 ? float3(0.330, 0.040, 0.170) : k < 3 ? float3(0.620, 0.220, 0.030) : float3(0.130, 0.080, 0.360); }

/// Bold flat shapes, as if rolled on with house paint: islands of colour with an outline.
static float3 mural(float3 wall, float2 p, float amount, texture2d<float> noise) {
    float a = noise.sample(linearRepeat, p * 0.0125).b, b = noise.sample(linearRepeat, p * 0.0094 + 0.43).b, e = fwidth(a) + fwidth(b) + 0.002;
    float one = smoothstep(0.570 - e, 0.570 + e, a), two = smoothstep(0.585 - e, 0.585 + e, b), edge = max(1 - smoothstep(0.004, 0.006 + e, abs(a - 0.570)), 1 - smoothstep(0.004, 0.006 + e, abs(b - 0.585)));
    float3 c = mix(wall, neonTone(floor(p.y * 0.0125) * 0.25 + 0.05), one * amount); c = mix(c, neonTone(floor(p.y * 0.0125) * 0.25 + 0.55), two * amount);
    return mix(c, float3(0.86, 0.84, 0.80), edge * amount * 0.8);
}

/// Smooth concrete with murals on the run, neon along its edges, grass beyond, and a glowing slick surface where the snowy courses have ice.
static float3 parkGround(float3 world, float3 V, float dist, float3 N, float steep, float ice, float powder, float groove, float shadow, float ao, texture2d<float> noise, constant FrameUniforms &u) {
    float3 sun = u.sun.xyz, direct = u.sunColor.rgb * u.sun.w * shadow, ambient = (u.ambient.rgb * (0.80 + 0.35 * N.y) + 0.030) * ao; float low = noise.sample(linearRepeat, world.xz * 0.037).b, fine = noise.sample(linearRepeat, world.xz * 0.61).b;
    float2 q = world.xz / float2(4.0, 4.0), g = abs(fract(q) - 0.5); float soft = fwidth(q.x) + fwidth(q.y), joint = smoothstep(0.488 - soft, 0.496, max(g.x, g.y)) * (1 - smoothstep(0.25, 0.9, soft));
    float3 concrete = float3(0.300, 0.305, 0.345) * (0.78 + 0.28 * low + 0.18 * fine) * (0.94 + 0.12 * hash21(floor(q))), run = mural(concrete, world.xz, 0.86, noise) * (1 - 0.45 * joint) * (1 + 0.35 * groove);
    float off = smoothstep(0.10, 0.16, powder); float3 grass = mix(float3(0.022, 0.095, 0.045), float3(0.085, 0.235, 0.085), saturate(low * 0.5 + fine * 0.7 - 0.1));
    float3 ground = mix(run, mix(grass, concrete * 0.8, smoothstep(0.24, 0.36, steep) * 0.7), off); float gloss = (1 - off) * 0.5;
    float3 R = reflect(-V, N), H = normalize(V + sun); R.y = abs(R.y); float fres = pow(1 - saturate(dot(N, V)), 4.0);
    float3 color = ground * (direct * saturate((dot(N, sun) + 0.12) / 1.12) + ambient * 1.25) + (skyGradient(R, u) * 0.40 * fres + direct * 0.30 * pow(saturate(dot(N, H)), 60.0)) * gloss;
    float line = smoothstep(0.012, 0.022, powder) * (1 - smoothstep(0.075, 0.095, powder)) * (1 - ice);
    color += line * mix(float3(0.05, 0.85, 1.05), float3(1.10, 0.16, 0.62), step(0.5, fract(world.z / 96))) * 0.95;       // neon along both edges
    float slick = ice * (1 - smoothstep(0.16, 0.30, steep));
    if (slick > 0.002) {
        float v = world.z * 0.22 + abs(fract(world.x / 4.4) - 0.5) * 1.6 + u.camera.w * 0.9, w = fwidth(v), arrow = mix(0.35, smoothstep(0.0, w + 0.02, abs(fract(v) - 0.5) - 0.32), saturate(1.4 - w * 2));
        float3 body = float3(0.020, 0.070, 0.200) * (direct + ambient * 2) + float3(0.02, 0.42, 0.85) * arrow * 0.80; color = mix(color, body + skyGradient(R, u) * (0.10 + 0.8 * fres), slick * 0.92);
    }
    return color;
}

/// Offices after dark. `material` 0 is plain wall; `lamps` is the light the windows give.
static float3 litWindows(float material, float2 q, thread float3 &lamps) {
    lamps = 0; if (material < 1.5) return 1;
    float2 g = fract(q), cell = floor(q); float soft = fwidth(q.x) + fwidth(q.y), seen = 1 - smoothstep(0.7, 1.8, soft), r = hash21(cell), s = hash21(cell + 17.0), hole = smoothstep(0.0, 0.05 + soft, min(min(g.x - 0.12, 0.88 - g.x), min(g.y - 0.22, 0.84 - g.y))), on = step(0.60, r);
    lamps = mix(0.40 * 0.42, hole * on, seen) * mix(mix(float3(1.0, 0.62, 0.26), float3(0.62, 0.80, 1.0), step(0.7, s)), float3(1.0, 0.30, 0.70), step(0.94, s)) * (0.25 + 0.75 * s);
    return 1 - 0.75 * hole * seen;
}

/// Painted walls (1), offices (2) and corrugated steel (3).
static float3 parkWall(float3 albedo, float material, float3 world, float3 N, texture2d<float> noise, thread float3 &shine) {
    float along = abs(N.x) > 0.5 ? world.z : world.x;
    if (material > 2.5) { float v = along * 3.2, w = fwidth(v); return albedo * mix(1.0, 0.72 + 0.40 * smoothstep(0.25, 0.45, abs(fract(v) - 0.5)), saturate(1.2 - w)) * (0.85 + 0.3 * noise.sample(linearRepeat, float2(along, world.y) * 0.12).b); }
    if (material > 1.5) { float3 lamps; albedo *= litWindows(material, float2(along, world.y) / float2(2.4, 3.4), lamps); shine = lamps * 0.8; return albedo; }
    return mural(albedo, float2(along * 4.0, world.y * 6.0 + world.z * 0.2), 1.0, noise);
}

// MARK: Distant mountains (a real mesh that stays centred on the camera)

/// The windows of a tower, one per unit of `q`: punched (2), ribbons (3), a glass wall (4), tall ones between piers (5), or balconies (6).
/// `lost` near 1 is where the panes have all gone, and `decay` is slow noise, quick noise, and noise drawn out downwards: they take away walls and bring in ivy.
static float3 facade(float3 wall, float kind, float2 q, float lost, float3 decay) {
    if (kind > 4.5 && kind < 5.5) q.x *= 1.3;
    float2 g = fract(q), cell = floor(q), lo = float2(0.14, 0.20), hi = float2(0.86, 0.82); float soft = fwidth(q.x) + fwidth(q.y), seen = 1.0 - smoothstep(0.6, 1.6, soft), r = hash21(cell), s = hash21(cell + 17.0), panes = 0.24;
    if (kind > 5.5) { lo = float2(0.03, 0.22); hi = float2(0.97, 0.90); panes = 0.12; }
    else if (kind > 4.5) { lo = float2(0.27, 0.08); hi = float2(0.73, 0.88); panes = 0.30; }
    else if (kind > 3.5) { lo = float2(0.05, 0.06); hi = float2(0.95, 0.95); panes = 0.80; }
    else if (kind > 2.5) { lo = float2(-0.5, 0.32); hi = float2(1.5, 0.80); panes = 0.55; }
    float hole = smoothstep(0.0, 0.04 + soft, min(min(g.x - lo.x, hi.x - g.x), min(g.y - lo.y, hi.y - g.y))) * seen;
    float3 pane = r < panes * (1.0 - lost) ? mix(float3(0.10, 0.21, 0.22), float3(0.27, 0.42, 0.41), s) : float3(0.018, 0.034, 0.034) * (0.5 + 1.4 * s);
    if (kind < 3.5 && r < 0.5 && s > 0.6 && g.y > 0.95 - 0.55 * s) pane = mix(float3(0.30, 0.27, 0.19), float3(0.26, 0.14, 0.09), step(0.8, s));       // a blind left half down
    if (kind > 5.5 && g.y < 0.46 && s < 0.7) pane = wall * (0.55 + 0.35 * step(0.40, g.y));       // the rail of a balcony
    float band = smoothstep(lo.y - 0.12, lo.y - 0.08, g.y) * (1.0 - smoothstep(lo.y - 0.02, lo.y, g.y));
    wall *= 1.0 + 0.30 * band * seen; if (kind > 4.5 && kind < 5.5) wall *= 1.0 - 0.28 * seen * step(abs(g.x - 0.5), 0.32);
    wall *= mix(1.0, 0.86 + 0.28 * hash21(cell * float2(0.0, 1.0) + 5.0), seen);       // some storeys more weathered than others
    float3 front = mix(wall, pane, hole) * (1.0 - 0.45 * smoothstep(0.50, 0.72, decay.z + (decay.y - 0.5) * 0.2)) * mix(0.66, 1.0, seen);       // streaks of dirt
    // Walls fallen away in ragged patches: bare floors, a few columns, and the dark behind.
    float gone = smoothstep(0.625, 0.640, decay.x + (decay.y - 0.5) * 0.16), rim = smoothstep(0.600, 0.625, decay.x + (decay.y - 0.5) * 0.16) - gone;
    float bones = max(1.0 - smoothstep(0.10, 0.13 + soft, g.y), 1.0 - smoothstep(0.07, 0.10 + soft, abs(fract(q.x * 0.5) - 0.5)));
    front = mix(front * (1.0 - 0.45 * rim), mix(float3(0.016, 0.026, 0.024), wall * 0.62, bones * mix(0.5, 1.0, seen)), gone);
    // Ivy in hanging tongues, thickest at the holes, and tufts rooted on the sills.
    float ivy = smoothstep(0.545, 0.585, decay.z * 0.62 + decay.y * 0.26 + decay.x * 0.16 + 0.05 * rim), tuft = step(0.62, hash21(cell + 31.0)) * step(g.y, lo.y + 0.42 * decay.y) * step(abs(g.x - 0.5), 0.46) * seen;
    return mix(front, mix(float3(0.022, 0.050, 0.016), float3(0.115, 0.190, 0.050), saturate(decay.y * 1.5 - 0.25)), max(ivy, tuft));
}

struct MountainOut { float4 position [[position]]; float3 local; float3 normal; float3 color; float material [[flat]]; };
vertex MountainOut mountainVertex(const device MeshVertex *verts [[buffer(1)]], constant FrameUniforms &u [[buffer(0)]], uint vid [[vertex_id]]) {
    float3 p = float3(verts[vid].position);
    return { u.viewProj * float4(p + u.camera.xyz, 1), p, float3(verts[vid].normal), float3(verts[vid].color.rgb) / 255.0, float(verts[vid].extra.x) };
}
fragment float4 mountainFragment(MountainOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]], texture2d<float> noise [[texture(2)]]) {
    float3 N = normalize(in.normal), sun = u.sun.xyz, dir = normalize(in.local);
    float4 n = noise.sample(linearRepeat, in.local.xz * 0.0011 + in.local.y * 0.0004), f = noise.sample(linearRepeat, in.local.xz * 0.005 + in.local.y * 0.003);
    N = normalize(N + float3(f.r - 0.5, 0, f.g - 0.5) * 0.9 + float3(n.r - 0.5, 0, n.g - 0.5) * 0.6);
    float lit = smoothstep(-0.05, 0.55, dot(N, sun));
    float3 shine = 0;
    float rock = smoothstep(0.66, 0.50, N.y + (f.b - 0.5) * 0.5 + (n.b - 0.5) * 0.3);
    float3 albedo = mix(float3(0.92, 0.94, 1.0), mix(float3(0.20, 0.21, 0.27), u.rock.rgb, 0.6) * (0.75 + 0.5 * noise.sample(linearRepeat, float2(in.local.y * 0.006, 0.3)).b), rock);
    if (u.glow.w > 2.5) {       // a city at night, its lights coming on
        N = normalize(in.normal); lit = saturate(dot(N, sun)); float3 lamps; albedo = in.color * litWindows(in.material, float2(abs(N.x) > 0.5 ? in.local.z : in.local.x, in.local.y) / float2(11, 15), lamps); shine = lamps * 1.3;
    } else if (u.glow.w > 1.5) {       // buttes and mesas
        N = normalize(in.normal); lit = saturate(dot(N, sun) * 1.1); albedo = mix(strata(in.local * float3(0.06, 0.085, 0.06), u.rock.rgb, noise), sandColor(f.b), smoothstep(0.5, 0.8, N.y));
    } else if (u.glow.w > 0.5) {       // the far towers of the lost city
        float3 G = normalize(in.normal); float2 q = float2(abs(G.x) > 0.5 ? in.local.z : in.local.x, in.local.y) / float2(11, 15);
        float green = smoothstep(0.50, 0.66, noise.sample(linearRepeat, q * float2(0.045, 0.02)).b);
        float3 front = facade(in.color, in.material, q, smoothstep(0.52, 0.60, noise.sample(linearRepeat, q * 0.04 + 0.3).b), float3(noise.sample(linearRepeat, q * 0.062 + 0.37).b, noise.sample(linearRepeat, q * 0.9).b, noise.sample(linearRepeat, q * float2(0.16, 0.026) + 0.71).b));
        N = G; lit = saturate(dot(G, sun)); albedo = mix(in.material > 0.5 ? front : in.color, float3(0.07, 0.13, 0.05), green * 0.8 * step(0.5, in.material));
    }
    float3 c = albedo * (u.sunColor.rgb * u.sun.w * 0.80 * lit + u.ambient.rgb * 1.15) + shine;
    float fog = 0.36 + 0.22 * smoothstep(1100, 2200, length(in.local.xz)) + 0.42 * smoothstep(40, -230, in.local.y) + smoothstep(1080, 960, length(in.local.xz));
    if (u.glow.w > 0.5) fog += 0.4 * (1 - smoothstep(-310.0, -170.0, in.local.y));       // no tower shows its foot
    return float4(mix(c, fogColor(dir, u), saturate(fog)), 1);
}

// MARK: Baking

/// Normals, terrain self-shadowing and ambient occlusion for the whole course.
kernel void bakeTerrain(texture2d<float, access::read> height [[texture(0)]],
                        texture2d<float, access::write> out [[texture(1)]],
                        constant float4 &sun [[buffer(0)]],
                        uint2 id [[thread_position_in_grid]]) {
    int2 size = int2(out.get_width(), out.get_height()), p = int2(id);
    auto H = [&](int2 q) { return height.read(uint2(clamp(q, int2(0), size - 1))).r; };
    auto smoothH = [&](float2 q) {
        float2 f = fract(q); int2 i = int2(floor(q));
        return mix(mix(H(i), H(i + int2(1, 0)), f.x), mix(H(i + int2(0, 1)), H(i + int2(1, 1)), f.x), f.y);
    };
    float h = H(p);
    float3 n = normalize(float3(H(p - int2(1, 0)) - H(p + int2(1, 0)), 1.0, H(p + int2(0, 1)) - H(p - int2(0, 1))));
    // Rows run downhill, so a step towards -z is +row.
    float2 flat = normalize(float2(sun.x, -sun.z)); float rise = sun.y / length(sun.xz);
    float vis = 1.0, t = 1.5;
    for (int i = 0; i < 56 && t < 190; i++) {
        float clear = h + 0.15 + rise * t - smoothH(float2(p) + flat * t * 2.0);
        vis = min(vis, 0.5 + 9.0 * clear / t);
        t *= 1.09;
    }
    float ao = 0.0;
    for (int i = 0; i < 12; i++) {
        float a = i * (2 * PI / 12); float2 d = float2(cos(a), sin(a)); float horizon = 0.0;
        for (int j = 1; j <= 5; j++) { float r = j * j * 0.8; horizon = max(horizon, (smoothH(float2(p) + d * r * 2.0) - h) / r); }
        ao += 1.0 - horizon / sqrt(1.0 + horizon * horizon);
    }
    out.write(float4(n.x, n.z, saturate(vis), ao / 12.0), id);
}

// MARK: Shadows

static float cascade(depth2d_array<float> map, float4x4 m, float3 world, uint slice, float radius, thread float &inside) {
    float4 p = m * float4(world, 1);
    float2 uv = p.xy * float2(0.5, -0.5) + 0.5;
    float2 e = max(abs(p.xy).x, abs(p.xy).y);
    inside = 1.0 - smoothstep(0.86, 0.97, e.x);
    if (e.x >= 1.0 || p.z >= 1.0) { inside = e.x >= 1.0 ? 0.0 : inside; return 1.0; }
    float s = 0;
    const float2 taps[8] = { {-.33,.42}, {.81,-.15}, {.17,-.79}, {-.73,-.38}, {.44,.71}, {-.92,.21}, {.31,.05}, {-.18,-.27} };
    for (int i = 0; i < 8; i++) s += map.sample_compare(shadowSampler, uv + taps[i] * radius, slice, p.z);
    return s / 8;
}

/// Sharp shadow maps nearby, fading into `baked` further away.
static float sunShadow(depth2d_array<float> map, constant FrameUniforms &u, float3 world, float baked) {
    float in0 = 0, in1, s0 = 1;
    if (distance(world, u.camera.xyz) < 60) {
        s0 = cascade(map, u.shadow[0], world, 0, 2.6 / 2048, in0);
        if (in0 >= 1) return s0;       // the wider map would be covered up
    }
    float s1 = cascade(map, u.shadow[1], world, 1, 1.1 / 2048, in1);
    return mix(mix(baked, s1, in1), s0, in0);
}

// MARK: Overgrown city

static float3 mossColor(float n) { return mix(float3(0.018, 0.043, 0.015), float3(0.088, 0.148, 0.040), n); }

/// Moss, earth and old paving where the snowy courses have snow, and running water where they have ice.
static float3 wildGround(float3 world, float3 V, float dist, float3 N, float steep, float ice, float powder, float groove, float shadow, float ao, texture2d<float> noise, constant FrameUniforms &u) {
    float deepGreen = smoothstep(0.0, 0.40, powder);       // the undergrowth closes in at the edge of the road
    float3 sun = u.sun.xyz, direct = u.sunColor.rgb * u.sun.w * shadow, ambient = (u.ambient.rgb * (0.75 + 0.35 * N.y) + 0.025) * ao;
    float4 low = noise.sample(linearRepeat, world.xz * 0.031), mid = noise.sample(linearRepeat, world.xz * 0.21), fine = noise.sample(linearRepeat, world.xz * 0.83);
    float leaf = saturate(mid.b * 0.45 + fine.b * 0.75 - 0.10);
    N = normalize(N + float3(fine.r - 0.5, 0, fine.g - 0.5) * 0.7 * (1 - smoothstep(30, 110, dist)));
    // The run is a trodden road: bright moss, bare earth, and what remains of the paving.
    float3 earth = mix(float3(0.055, 0.042, 0.028), float3(0.150, 0.118, 0.076), leaf), road = mix(mossColor(leaf) * 1.25, earth, smoothstep(0.40, 0.62, low.b * 0.6 + mid.b * 0.4) * 0.85);
    float2 q = world.xz * float2(0.72, 0.52); q.x += 0.5 * fmod(floor(abs(q.y)), 2.0); float2 cell = floor(q), g = abs(fract(q) - 0.5);
    float r = hash21(cell), soft = clamp(fwidth(q.x) + fwidth(q.y), 0.02, 0.5), edge = 0.5 - max(g.x, g.y) + (fine.b - 0.5) * 0.07;
    float slab = smoothstep(0.035, 0.05 + soft, edge) * step(r, 0.25 + 0.85 * smoothstep(0.36, 0.62, low.b)) * (1 - smoothstep(0.52, 0.98, leaf + 0.25 * r));
    road = mix(road, float3(0.255, 0.255, 0.215) * (0.65 + 0.55 * r) * (0.75 + 0.5 * mid.b), slab * 0.78);
    float3 ground = mix(road, mossColor(leaf * 0.8) * float3(0.66, 0.84, 0.92), deepGreen);
    ground *= 1 - groove * 0.55;
    float3 color = ground * (direct * saturate(dot(N, sun) * 0.88 + 0.12) + ambient * 1.15);

    // Broken walls and rubble show where the ground is steep; ledges keep their moss.
    float bare = smoothstep(0.13, 0.25, steep + (mid.b - 0.5) * 0.14) * max(u.rock.w * smoothstep(0.5, 1.0, powder), smoothstep(0.25, 0.4, steep));
    if (bare > 0.002) {
        float2 side = float2(world.x + world.z, world.y); float4 f = noise.sample(linearRepeat, side * float2(0.17, 0.23)), w = noise.sample(linearRepeat, side * float2(0.045, 0.02));
        float course = world.y * 0.9, joint = smoothstep(0.0, 0.10, abs(fract(course + f.b * 0.3) - 0.5)) * 0.3 + 0.7;
        float3 Nr = normalize(N + float3(f.r - 0.5, (f.b - 0.5) * 0.5, f.g - 0.5) * 1.0), wall = u.rock.rgb * (0.45 + 0.75 * f.b) * joint;
        wall = mix(wall, mossColor(leaf), max(smoothstep(0.70, 0.86, Nr.y + (f.b - 0.5) * 0.3), smoothstep(0.46, 0.60, w.b)));
        color = mix(color, wall * (direct * saturate(dot(Nr, sun) * 0.9 + 0.1) + ambient), bare);
    }
    float wet = ice * (1 - smoothstep(0.14, 0.24, steep));
    if (wet > 0.002) {
        float t = u.camera.w; float4 a = noise.sample(linearRepeat, world.xz * float2(0.34, 0.10) + float2(0, t * 0.34)), b = noise.sample(linearRepeat, world.xz * float2(0.62, 0.21) + float2(0.3, t * 0.61));
        float calm = 1 - smoothstep(25, 120, dist); float3 Nw = normalize(N + float3(a.r + b.r - 1, 0, a.g + b.g - 1) * 0.42 * (0.35 + 0.65 * calm)), R = reflect(-V, Nw), H = normalize(V + sun); R.y = abs(R.y);
        float3 body = mix(ground * 0.35, float3(0.020, 0.085, 0.075), 0.65) * (direct * 0.7 + ambient * 1.3);
        body = mix(body, skyGradient(R, u) * mix(0.45, 0.85, shadow), saturate(0.07 + 0.93 * pow(1 - saturate(dot(Nw, V)), 4.0)));
        body += direct * 2.4 * pow(saturate(dot(Nw, H)), 220.0);
        body = mix(body, float3(0.62, 0.72, 0.66) * (direct * 0.6 + ambient * 1.6), smoothstep(0.62, 0.92, a.b * 0.55 + b.b * 0.45 + steep * 0.7) * 0.42);       // white water
        color = mix(color, body, wet * 0.94);
    }
    return color;
}

/// Old stonework (1) or the front of a tower (2 to 6), with creepers climbing over both.
static float3 wildWall(float3 albedo, float material, float3 world, float3 N, float moss, texture2d<float> noise) {
    float along = abs(N.x) > 0.5 ? world.z : world.x; float2 p = float2(along, world.y);
    float n = noise.sample(linearRepeat, p * 0.21).b, fine = noise.sample(linearRepeat, p * 0.9).b, creep = noise.sample(linearRepeat, p * (material < 1.5 ? float2(0.060, 0.022) : float2(0.017, 0.007))).b;
    if (material < 1.5) {
        float2 q = p * float2(1.05, 2.1); q.x += 0.5 * fmod(floor(abs(q.y)), 2.0); float2 g = abs(fract(q) - 0.5); float soft = fwidth(q.x) + fwidth(q.y), seen = 1 - smoothstep(0.5, 1.4, soft);
        float joint = smoothstep(0.03, 0.07 + soft, min(0.5 - g.x, (0.5 - g.y) * 0.6));
        albedo *= mix(1.0, mix(0.45, 0.78 + 0.45 * hash21(floor(q)), joint), seen) * (0.72 + 0.56 * n);
    } else {
        albedo = facade(albedo * (0.70 + 0.6 * n), material, p / float2(2.6, 3.6), smoothstep(0.52, 0.60, noise.sample(linearRepeat, p * 0.013).b), float3(noise.sample(linearRepeat, p * 0.019 + 0.37).b, fine, noise.sample(linearRepeat, p * float2(0.062, 0.0085) + 0.71).b));
    }
    return mix(albedo, mossColor(saturate(fine * 1.1 - 0.05)), smoothstep(0.52, 0.60, creep + (fine - 0.5) * 0.22) * saturate(moss * 1.4));
}

// MARK: Terrain

struct TerrainOut { float4 position [[position]]; float3 world; float2 uv; };

vertex TerrainOut terrainVertex(const device float *grid [[buffer(1)]], uint vid [[vertex_id]], uint iid [[instance_id]],
                                constant FrameUniforms &u [[buffer(0)]], const device ChunkInstance *chunks [[buffer(2)]],
                                texture2d<float, access::read> height [[texture(0)]]) {
    float3 g = float3(grid[vid * 3], grid[vid * 3 + 1], grid[vid * 3 + 2]);
    float4 c = chunks[iid].originSize;
    float2 xz = float2(c.x + g.x * c.z, c.y - g.y * c.z);
    float2 cell = float2(xz.x - u.field.x, u.field.y - xz.y) * 2.0;
    cell = clamp(cell, float2(0), u.field.zw - 1.0);
    float h = height.read(uint2(cell + 0.5)).r - g.z * c.w;
    float3 world = float3(u.field.x + cell.x * 0.5, h, u.field.y - cell.y * 0.5);
    return { u.viewProj * float4(world, 1), world, (cell + 0.5) / u.field.zw };
}

static float trailHeight(texture2d<float> trail, float2 uv) {
    float2 t = trail.sample(linearRepeat, uv, level(0)).rg;
    return t.g * (1.0 - smoothstep(0.0, 0.05, t.r)) - t.r;
}

fragment float4 terrainFragment(TerrainOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]],
                                texture2d<float> baked [[texture(0)]], texture2d<float> masks [[texture(1)]],
                                texture2d<float> noise [[texture(2)]], texture2d<float> trail [[texture(3)]],
                                depth2d_array<float> shadowMap [[texture(4)]]) {
    float3 world = in.world, sun = u.sun.xyz;
    float3 toCam = u.camera.xyz - world; float dist = length(toCam); float3 V = toCam / dist;
    float4 b = baked.sample(linearClamp, in.uv), m = masks.sample(linearClamp, in.uv);
    float3 N = normalize(float3(b.x, sqrt(max(0.05, 1 - b.x * b.x - b.y * b.y)), b.y));
    float ice = smoothstep(0.35, 0.65, m.b), powder = m.a;

    // Wind ripples and grain.
    float4 n1 = noise.sample(linearRepeat, world.xz * 0.055), n2 = noise.sample(linearRepeat, world.xz * float2(0.31, 0.23));
    float2 ripple = (n1.rg - 0.5) * 0.34 + (n2.rg - 0.5) * 0.36 * (1 - smoothstep(20, 90, dist));
    ripple *= mix(0.55, 1.25, powder) * (1 - ice * 0.86);
    // Groomer corduroy on the run.
    float2 cord = world.xz * float2(1, 0.06);
    float line = (cord.x + cord.y) * 2 * PI / 0.30;
    float cordFade = (1 - smoothstep(0.5, 2.2, fwidth(line))) * (1 - powder) * (1 - ice) * smoothstep(0.35, 0.6, n1.b) * step(u.glow.w, 0.5);
    ripple.x += cos(line) * 0.16 * cordFade;

    // Carved grooves.
    float2 tuv = float2(world.x / 128 + 0.5, world.z / 64); float groove = 0;
    float behind = world.z - u.trail.x;
    if (behind > 0.0 && behind < 60 && abs(world.x) < 63) {
        float fade = (1 - smoothstep(48, 60, behind)) * (1 - smoothstep(34, 60, dist));
        if (fade > 0) {
            float2 e = float2(1.0 / 2048, 1.0 / 1024);
            float l = trailHeight(trail, tuv - float2(e.x, 0)), r = trailHeight(trail, tuv + float2(e.x, 0));
            float d = trailHeight(trail, tuv - float2(0, e.y)), f = trailHeight(trail, tuv + float2(0, e.y));
            ripple = mix(ripple, ripple * 0.3, saturate(trail.sample(linearRepeat, tuv, level(0)).r * 14) * fade);
            ripple += float2(l - r, d - f) / 0.125 * fade * mix(1.0, 0.35, ice);
            groove = saturate(-(l + r) * 0.5 / 0.12) * fade * (1 - ice * 0.7);
        }
    }
    N = normalize(N + float3(ripple.x, 0, ripple.y));

    float shadow = min(b.z, sunShadow(shadowMap, u, world + N * 0.05, m.r));
    float ao = b.w * mix(0.55, 1.0, m.g) * (1 - groove * 0.35);
    float NL = dot(N, sun);
    float3 H = normalize(V + sun);

    if (u.glow.w > 0.5) {
        float level = sqrt(max(0.05, 1 - b.x * b.x - b.y * b.y));
        float steep = 1 - level; float3 ground;
        if (u.glow.w > 2.5) ground = parkGround(world, V, dist, normalize(mix(N, normalize(float3(b.x, level, b.y)), 0.85)), steep, ice, powder, groove, shadow, ao, noise, u);
        else if (u.glow.w > 1.5) ground = desertGround(world, V, dist, N, steep, ice, powder, groove, shadow, ao, noise, u);
        else ground = wildGround(world, V, dist, N, steep, ice, powder, groove, shadow, ao, noise, u);
        return float4(applyFog(ground, world, u), 1);
    }

    // Snow: light scatters inside it, so shading wraps and shadows glow blue.
    float wrap = saturate((NL + 0.22) / 1.22);
    float3 snowAlbedo = mix(float3(0.90, 0.93, 0.98), float3(0.95, 0.96, 0.99), powder);
    float3 direct = u.sunColor.rgb * u.sun.w * shadow;
    float3 ambient = u.ambient.rgb * ao * (0.75 + 0.35 * N.y) + float3(0.05, 0.04, 0.035) * ao;
    float3 snow = snowAlbedo * (direct * wrap * mix(float3(0.92, 0.97, 1.08), float3(1), wrap) + ambient);
    snow *= mix(float3(1), float3(0.66, 0.80, 0.98), groove);
    snow += direct * 0.10 * pow(saturate(dot(V, -sun) * 0.5 + 0.5), 4.0);
    snow += direct * 0.16 * pow(saturate(dot(N, H)), 30.0);

    // Glittering crystals that switch on and off as the camera moves.
    if (dist < 42) {
        for (int i = 0; i < 2; i++) {
            float scale = i == 0 ? 26.0 : 11.0; float2 cell = floor(world.xz * scale);
            float r = hash21(cell), r2 = hash21(cell + 71.3);
            float2 inCell = fract(world.xz * scale) - 0.5;
            float3 facet = normalize(N + (float3(r, 0.5, r2) - 0.5) * 1.5);
            float g = pow(saturate(dot(facet, H)), 420.0) * smoothstep(0.42, 0.1, length(inCell));
            float range = i == 0 ? 1 - smoothstep(5, 15, dist) : smoothstep(6, 15, dist) * (1 - smoothstep(26, 42, dist));
            snow += direct * g * range * 9.0 * (1 - ice);
        }
    }

    float3 color = snow;
    if (ice > 0.001) {
        float3 R = reflect(-V, N); R.y = abs(R.y);
        float fres = 0.05 + 0.95 * pow(1 - saturate(dot(N, V)), 5.0);
        float depthTone = noise.sample(linearRepeat, world.xz * 0.045 + V.xz * 0.02).b;
        float crackA = noise.sample(linearRepeat, world.xz * 0.075).b, crackB = noise.sample(linearRepeat, world.xz * 0.19 + 0.4).b;
        float cracks = smoothstep(0.035, 0.0, abs(crackA - 0.5)) * 0.55 + smoothstep(0.03, 0.0, abs(crackB - 0.5)) * 0.3;
        float3 body = mix(float3(0.05, 0.24, 0.38), float3(0.22, 0.56, 0.68), depthTone);
        body = mix(body, float3(0.75, 0.90, 0.98), cracks);
        float3 surface = body * (direct * saturate(NL) * 0.75 + ambient * 1.25);
        surface = mix(surface, skyGradient(R, u) * mix(0.7, 1.0, shadow), saturate(fres + 0.08));
        surface += direct * 5.0 * pow(saturate(dot(N, H)), 380.0);
        color = mix(snow, surface, ice * (0.90 - 0.3 * smoothstep(0.55, 0.75, n2.b)));
    }
    // Steep ground sheds its snow and shows layered rock.
    float steep = 1 - sqrt(max(0.05, 1 - b.x * b.x - b.y * b.y));
    float bare = smoothstep(0.17, 0.27, steep + (n1.b - 0.5) * 0.16 + (n2.b - 0.5) * 0.07 * (1 - smoothstep(60, 200, dist))) * u.rock.w * smoothstep(0.5, 1.0, powder) * (1 - ice);
    if (bare > 0.002) {
        float2 side = float2(world.x + world.z, world.y);
        float4 g = noise.sample(linearRepeat, side * float2(0.05, 0.11)), f = noise.sample(linearRepeat, side * float2(0.23, 0.31));
        float bands = noise.sample(linearRepeat, float2(world.x * 0.006 + world.z * 0.004, world.y * 0.13 + g.b * 0.12)).b;
        float3 Nr = normalize(N + float3(g.r - 0.5, (f.b - 0.5) * 0.6, g.g - 0.5) * 1.1 + float3(f.r - 0.5, 0, f.g - 0.5) * 0.7);
        float3 albedo = u.rock.rgb * (0.55 + 0.9 * bands) * (0.80 + 0.5 * f.b);
        albedo = mix(albedo, float3(0.92, 0.95, 1.0), smoothstep(0.80, 0.92, Nr.y + (f.b - 0.5) * 0.3));       // ledges hold snow
        float3 stone = albedo * (direct * saturate(dot(Nr, sun) * 0.9 + 0.1) + ambient);
        color = mix(color, stone, bare);
    }
    return float4(applyFog(color, world, u), 1);
}

// MARK: Trees, rocks, fish, gates

struct ObjectOut { float4 position [[position]]; float3 world; float3 normal; float4 color; float gloss; float variant; float glow; float3 local; float material; };

static float3 place(MeshVertex v, ObjectInstance o, float time, thread float3 &n) {
    float c = cos(o.positionYaw.w), s = sin(o.positionYaw.w);
    float3 p = float3(v.position) * float3(o.scale.x, o.scale.y, o.scale.x);
    float sway = v.extra.y / 255.0;
    p.xz += sway * sway * float2(sin(time * 1.3 + o.positionYaw.x), cos(time * 1.1 + o.positionYaw.z)) * 0.16;
    n = float3(v.normal); n = float3(c * n.x + s * n.z, n.y, -s * n.x + c * n.z);
    return float3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z) + o.positionYaw.xyz;
}

vertex ObjectOut objectVertex(const device MeshVertex *verts [[buffer(1)]], const device ObjectInstance *inst [[buffer(2)]],
                              constant FrameUniforms &u [[buffer(0)]], uint vid [[vertex_id]], uint iid [[instance_id]]) {
    MeshVertex v = verts[vid]; ObjectInstance o = inst[iid]; float3 n;
    float3 w = place(v, o, u.camera.w, n);
    return { u.viewProj * float4(w, 1), w, n, float4(v.color) / 255.0, v.extra.w / 255.0f, o.scale.z, o.scale.w, float3(v.position), float(v.extra.x) };
}

vertex float4 objectShadowVertex(const device MeshVertex *verts [[buffer(1)]], const device ObjectInstance *inst [[buffer(2)]],
                                 constant FrameUniforms &u [[buffer(0)]], constant uint &slice [[buffer(3)]],
                                 uint vid [[vertex_id]], uint iid [[instance_id]]) {
    float3 n; return u.shadow[slice] * float4(place(verts[vid], inst[iid], u.camera.w, n), 1);
}

static float3 shadeObject(float3 albedo, float3 N, float3 world, float gloss, float shadow, float wrapAmount, float rim, constant FrameUniforms &u) {
    float3 V = normalize(u.camera.xyz - world), sun = u.sun.xyz, H = normalize(V + sun);
    float3 direct = u.sunColor.rgb * u.sun.w * shadow;
    float wrap = saturate((dot(N, sun) + wrapAmount) / (1 + wrapAmount));
    float3 ambient = u.ambient.rgb * (0.72 + 0.38 * N.y) + bounce(u.glow.w) * saturate(0.5 - 0.5 * N.y);       // light off the ground
    float3 c = albedo * (direct * wrap + ambient);
    float fres = pow(1 - saturate(dot(N, V)), 4.0);
    c += direct * gloss * 0.9 * pow(saturate(dot(N, H)), mix(10.0, 160.0, gloss)) * (0.3 + 1.5 * gloss);
    c += (skyGradient(reflect(-V, N), u) * 0.35 * gloss + rim * (direct * 0.22 + u.ambient.rgb * 0.35)) * fres;
    return c;
}

fragment float4 objectFragment(ObjectOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]],
                               texture2d<float> noise [[texture(2)]], depth2d_array<float> shadowMap [[texture(4)]]) {
    float3 N = normalize(in.normal);
    float shadow = sunShadow(shadowMap, u, in.world + N * 0.12, 1.0);
    float3 albedo = in.color.rgb * (0.82 + 0.36 * in.variant);
    float3 shine = 0;
    if (in.glow < 0.0 && u.glow.w < 2.5) albedo *= u.glow.w > 1.5 ? strata(in.world, u.rock.rgb, noise) * 2.0 : u.rock.rgb * 2.0;       // rocks match the cliffs of their course
    if (in.glow > 0.0 && in.glow < 1.0) {        // a fish: crisp eye
        float2 q = in.local.zy; float e = distance(q, float2(-0.415, 0.040)), aa = fwidth(e) + 0.001, near = 1 - smoothstep(0.004, 0.02, fwidth(q.x) + fwidth(q.y));
        // Rows of overlapping scales behind the gill cover, rays in the fins, and spots along the back.
        float2 g = q * float2(34, 40); g.x += 0.5 * fmod(floor(abs(g.y)), 2.0); float2 k = fract(g) - float2(0.9, 0.5);
        float onBody = smoothstep(-0.29, -0.26, q.x) * (1 - smoothstep(0.36, 0.42, q.x)) * (1 - smoothstep(0.13, 0.15, abs(q.y)));
        albedo *= 1 - near * onBody * 0.38 * smoothstep(0.55, 0.95, length(k));
        albedo *= 1 - near * (1 - onBody) * step(0.36, q.x) * 0.25 * (0.5 + 0.5 * sin(atan2(q.y, q.x - 0.30) * 60));
        albedo *= 1 - 0.65 * smoothstep(0.012, 0.006, abs(length((q - float2(-0.40, 0.0)) * float2(1, 0.85)) - 0.135)) * step(-0.36, q.x);       // gill cover
        float2 sp = q * 15, cell = floor(sp); float2 at = float2(hash21(cell), hash21(cell + 9)) * 0.5 + 0.25;
        albedo *= 1 - 0.75 * onBody * smoothstep(0.02, 0.06, q.y) * (1 - smoothstep(0.13, 0.19, distance(fract(sp), at))) * step(0.35, hash21(cell + 3));
        albedo = mix(float3(0.80, 0.55, 0.16), albedo, smoothstep(0.029 - aa, 0.029 + aa, e));
        albedo = mix(float3(0.01, 0.01, 0.015), albedo, smoothstep(0.018 - aa, 0.018 + aa, e));
    }
    // color.a says how readily snow settles on this surface.
    float n = noise.sample(linearRepeat, in.world.xz * 0.21 + in.world.y * 0.13).b;
    float cover = smoothstep(0.56, 0.72, N.y * 0.60 + n * 0.42) * in.color.a;
    if (u.glow.w > 2.5) { cover = 0; if (in.material > 0.5) albedo = parkWall(albedo, in.material, in.world, N, noise, shine); }
    else if (u.glow.w > 1.5) {
        if (in.material > 1.5) albedo = strata(in.world, u.rock.rgb, noise) * (0.8 + 0.5 * in.color.r); else if (in.material > 0.5) albedo *= 0.72 + 0.56 * noise.sample(linearRepeat, float2(in.world.x + in.world.z, in.world.y * 1.4) * 0.35).b;
        cover *= 0.85; albedo = mix(albedo, sandColor(n), cover);
    } else if (u.glow.w > 0.5) {
        if (in.material > 0.5) albedo = wildWall(albedo, in.material, in.world, N, in.color.a, noise);
        cover = smoothstep(0.42, 0.62, N.y * 0.42 + n * 0.50) * in.color.a;
        albedo = mix(albedo, mossColor(noise.sample(linearRepeat, in.world.xz * 0.8 + in.world.y * 0.5).b), cover);
    } else albedo = mix(albedo, float3(0.92, 0.95, 1.0), cover);
    float3 c = shadeObject(albedo, N, in.world, in.gloss * (1 - cover), shadow, mix(0.25, 0.4, cover), 0.5, u);
    c += shine; if (in.gloss > 0.98) c += in.color.rgb * mix(0.9, 2.2, u.zenith.w);       // lamplight
    c += albedo * max(in.glow, 0.0) * (0.55 + 0.25 * sin(u.camera.w * 4 + in.world.z));
    return float4(applyFog(c, in.world, u), 1);
}

// MARK: Character

struct CharacterOut { float4 position [[position]]; float3 world; float3 normal; float4 color; float gloss; float3 local; float bone; };

static float4 skin(MeshVertex v, constant CharacterUniforms &c, thread float3 &n) {
    float w = v.extra.z / 255.0;
    float4x4 a = c.bones[v.extra.x], b = c.bones[v.extra.y];
    float4 p = float4(float3(v.position), 1); float4 q = float4(float3(v.normal), 0);
    n = normalize(mix(a * q, b * q, w).xyz);
    return mix(a * p, b * p, w);
}

vertex CharacterOut characterVertex(const device MeshVertex *verts [[buffer(1)]], constant CharacterUniforms &c [[buffer(2)]],
                                    constant FrameUniforms &u [[buffer(0)]], uint vid [[vertex_id]]) {
    float3 n; float4 w = skin(verts[vid], c, n);
    return { u.viewProj * w, w.xyz, n, float4(verts[vid].color) / 255.0, verts[vid].extra.w / 255.0f, float3(verts[vid].position), float(verts[vid].extra.y) };
}
vertex float4 characterShadowVertex(const device MeshVertex *verts [[buffer(1)]], constant CharacterUniforms &c [[buffer(2)]],
                                    constant FrameUniforms &u [[buffer(0)]], constant uint &slice [[buffer(3)]], uint vid [[vertex_id]]) {
    float3 n; return u.shadow[slice] * skin(verts[vid], c, n);
}
static float3 shadeCharacter(CharacterOut in, constant FrameUniforms &u, constant CharacterUniforms &c, depth2d_array<float> shadowMap, texture2d<float> noise) {
    float3 N = normalize(in.normal);
    if (dot(N, u.camera.xyz - in.world) < 0) N = -N;     // the scarf ribbon is two-sided
    // Pores, barbs and wrinkles too fine to sculpt.
    float2 g = noise.sample(linearRepeat, in.local.zy * 2.6 + in.local.x * 1.1).rg - 0.5, f = noise.sample(linearRepeat, in.local.xz * 5.2 + in.local.y * 1.7).rg - 0.5;
    N = normalize(N + (float3(g.x, g.y, f.y) + float3(f.x, 0, 0)) * c.coat.w * 1.6);
    float shadow = sunShadow(shadowMap, u, in.world + N * 0.06, 1.0);
    float3 albedo = in.color.rgb;
    float gloss = in.gloss;
    float3 q = float3(abs(in.local.x), in.local.yz);
    float3 v = (q - c.eye.xyz) / c.eyeSize.xyz; float reach = length(v);
    if (reach < 1.25 && in.bone < 1.5) {        // eyes, drawn per pixel so they stay crisp
        float3 d = v / reach, gaze = normalize(c.gaze.xyz); float aa = fwidth(reach) + fwidth(d.y) + 0.02;
        float pupil = distance(d, gaze), glint = distance(d, normalize(gaze + float3(0.10, 0.42, 0.10)));
        // Dark iris, darker pupil, darkest at the rim, with one small highlight.
        float3 eye = mix(float3(0.006), c.iris.rgb * (1.0 - 0.55 * smoothstep(0.7, 1.2, pupil)), smoothstep(c.eye.w - aa, c.eye.w + aa, pupil));
        eye = mix(float3(1.3), eye, smoothstep(0.15 - aa, 0.15 + aa, glint));
        albedo = mix(albedo, float3(0.85, 0.82, 0.78), c.eyeSize.w * (1 - smoothstep(1.20 - aa, 1.20 + aa, reach)));
        float inside = 1 - smoothstep(1.08 - aa, 1.08 + aa, reach);
        albedo = mix(albedo, eye, inside); gloss = mix(gloss, 0.85, inside);
    }
    float3 col = shadeObject(albedo, N, in.world, gloss, shadow, 0.22, 0.65, u);
    return col;
}

fragment float4 characterFragment(CharacterOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]],
                                  constant CharacterUniforms &c [[buffer(2)]], texture2d<float> noise [[texture(2)]], depth2d_array<float> shadowMap [[texture(4)]]) {
    in.color.rgb *= 1 - 0.35 * step(0.05, in.color.a) * step(0.02, c.coat.x);      // shade between the roots of long fur
    float3 col = shadeCharacter(in, u, c, shadowMap, noise);
    return float4(applyFog(mix(col, c.tint.rgb, c.tint.a), in.world, u), 1);
}

/// Fur and feathers: the skin is drawn again in thin layers, each keeping only the hairs that reach it.
vertex CharacterOut furVertex(const device MeshVertex *verts [[buffer(1)]], constant CharacterUniforms &c [[buffer(2)]],
                              constant FrameUniforms &u [[buffer(0)]], uint vid [[vertex_id]], uint layer [[instance_id]]) {
    MeshVertex v = verts[vid]; float t = (layer + 1) / c.coat.z, amount = v.color.a / 255.0, len = c.coat.x * amount;
    float3 local = float3(v.position), up = float3(v.normal), lie = float3(0, -0.25, 1);       // hair lies back towards the tail
    lie -= up * dot(lie, up);
    v.position = packed_float3(local + (up * t * 0.8 + lie * t * t * 0.9) * len);
    float3 n; float4 w = skin(v, c, n);
    return { u.viewProj * w, w.xyz, n, float4(float3(v.color.rgb) / 255.0, t), amount, local, 9 };
}
static float hash31(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
fragment float4 furFragment(CharacterOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]],
                            constant CharacterUniforms &c [[buffer(2)]], texture2d<float> noise [[texture(2)]], depth2d_array<float> shadowMap [[texture(4)]]) {
    if (in.gloss < 0.06) discard_fragment();
    float t = in.color.a; float3 q = in.local * c.coat.y, cell = floor(q);
    float reach = 0.25 + 0.75 * hash31(cell);
    if (t > reach || length(fract(q) - 0.5) > 0.80 * (1 - t / reach) + 0.22) discard_fragment();
    float r = hash31(cell + 17.0), r2 = hash31(cell + 41.0);
    in.normal = normalize(in.normal) + (float3(r, 0.5, r2) - 0.5) * min(0.7, c.coat.x * 28);
    in.color.rgb *= mix(float3(1), float3(mix(0.62, 1.28, t) * (0.82 + 0.36 * r2)), min(1.0, c.coat.x * 45)); in.gloss = 0.04;
    return float4(applyFog(shadeCharacter(in, u, c, shadowMap, noise), in.world, u), 1);
}

struct GhostOut { float4 color [[color(0)]]; uint mask [[sample_mask]]; };

/// Fills only some of each pixel's samples, which resolves to even transparency without any sorting.
fragment GhostOut ghostFragment(CharacterOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]],
                                constant CharacterUniforms &c [[buffer(2)]], texture2d<float> noise [[texture(2)]], depth2d_array<float> shadowMap [[texture(4)]]) {
    float3 col = shadeCharacter(in, u, c, shadowMap, noise), V = normalize(u.camera.xyz - in.world);
    float rim = pow(1 - abs(dot(normalize(in.normal), V)), 2.0);
    // Deep blue glass: anything paler disappears against the snow.
    float light = 0.35 + 0.65 * u.horizon.b;
    col = mix(col * 0.5, float3(0.01, 0.17, 0.72) * light, 0.72) + float3(0.0, 0.22, 0.42) * rim * light;
    return { float4(applyFog(col, in.world, u), 1), c.ghost >= 4 ? 15u : c.ghost == 3 ? 7u : 5u };
}

// MARK: Particles

struct ParticleOut { float4 position [[position]]; float2 uv; float4 color; float3 world; };

vertex ParticleOut particleVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant FrameUniforms &u [[buffer(0)]],
                                  const device ParticleInstance *p [[buffer(1)]]) {
    float2 q = float2(vid & 1, vid >> 1) * 2 - 1; ParticleInstance i = p[iid];
    float near = smoothstep(0.7, 3.0, distance(i.positionSize.xyz, u.camera.xyz));        // never a blob in front of the eyes
    float3 w = i.positionSize.xyz + (u.camRight.xyz * q.x + u.camUp.xyz * q.y) * i.positionSize.w * near;
    return { u.viewProj * float4(w, 1), q, float4(i.color.rgb, i.color.a * near), w };
}

/// Falling snow: a box of flakes that wraps around the camera, with no CPU work at all.
vertex ParticleOut snowfallVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant FrameUniforms &u [[buffer(0)]]) {
    float2 q = float2(vid & 1, vid >> 1) * 2 - 1;
    float f = float(iid), t = u.camera.w; const float box = 26;
    float3 r = float3(hash21(float2(f, 1.7)), hash21(float2(f, 5.1)), hash21(float2(f, 9.3)));
    float3 p = r * box + float3(sin(t * 0.7 + f) * 0.5 + t * 0.8, -t * (1.1 + r.x) * (1 - 0.88 * min(u.glow.w, 1.0)), cos(t * 0.6 + f) * 0.5);
    p = u.camera.xyz + (fract((p - u.camera.xyz) / box) - 0.5) * box;
    float dist = distance(p, u.camera.xyz);
    if (u.glow.w > 1.5) {       // blown dust, or motes catching the lights
        bool dust = u.glow.w < 2.5; float3 w = p + (u.camRight.xyz * q.x + u.camUp.xyz * q.y) * (dust ? 0.008 + 0.012 * r.y : 0.012);
        float seen = smoothstep(0.8, 3.0, dist) * (1 - smoothstep(9, 13, dist));
        return { u.viewProj * float4(w, 1), q, float4(dust ? float3(1.05, 0.72, 0.42) : mix(float3(1.4, 0.5, 1.2), float3(0.4, 1.3, 1.5), step(0.5, r.z)), seen * (dust ? 0.45 : max(0.0, 0.2 + 0.4 * sin(t * 1.1 + f)))), w };
    }
    if (u.glow.w > 0.5) {       // pollen drifting in the light
        float3 w = p + (u.camRight.xyz * q.x + u.camUp.xyz * q.y) * (0.010 + 0.012 * r.y);
        return { u.viewProj * float4(w, 1), q, float4(1.5, 1.5, 0.7, smoothstep(0.8, 3.0, dist) * (1 - smoothstep(9, 13, dist)) * max(0.0, 0.25 + 0.35 * sin(t * 1.3 + f))), w };
    }
    float alpha = smoothstep(0.8, 3.0, dist) * (1 - smoothstep(9, 13, dist)) * 0.65;
    float3 w = p + (u.camRight.xyz * q.x + u.camUp.xyz * q.y) * (0.012 + 0.014 * r.y);
    return { u.viewProj * float4(w, 1), q, float4(1, 1, 1, alpha), w };
}

fragment float4 particleFragment(ParticleOut in [[stage_in]], constant FrameUniforms &u [[buffer(0)]]) {
    float r = length(in.uv); if (r > 1) discard_fragment();
    float a = (1 - r * r); a *= a * in.color.a;
    float3 V = normalize(in.world - u.camera.xyz);
    // Lit tops and blue undersides keep spray readable against white snow.
    float top = smoothstep(-0.9, 0.7, in.uv.y);
    float3 light = u.ambient.rgb * 1.15 + mix(0.12, 1.0, top) * u.sunColor.rgb * u.sun.w * (0.46 + 0.6 * pow(saturate(dot(V, u.sun.xyz)), 5.0));
    if (u.glow.w > 0.5 && in.color.r <= 1.0) in.color.rgb *= u.glow.w > 2.5 ? float3(0.55, 0.60, 0.80) : u.glow.w > 1.5 ? float3(0.80, 0.52, 0.27) : float3(0.34, 0.36, 0.17);       // dust, sand or torn moss, not snow
    return float4(applyFog(in.color.rgb * light, in.world, u) * a, a);
}

// MARK: Trail stamping

struct StampOut { float4 position [[position]]; float2 p; float2 a; float2 b; float3 shape; };

/// Each stamp is drawn twice so it can straddle the wrap-around seam.
vertex StampOut trailVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device TrailStamp *stamps [[buffer(0)]]) {
    TrailStamp s = stamps[iid / 2]; float2 a = s.a.xy, b = s.a.zw; float r = s.b.x * 1.9;
    float2 lo = min(a, b) - r, hi = max(a, b) + r;
    float2 p = mix(lo, hi, float2(vid & 1, vid >> 1));
    float base = floor(lo.y / 64.0), v = p.y / 64.0 - base - float(iid & 1);
    return { float4(p.x / 64.0, 1 - v * 2, 0, 1), p, a, b, s.b.xyz };
}
fragment float4 trailFragment(StampOut in [[stage_in]]) {
    float2 ab = in.b - in.a; float t = saturate(dot(in.p - in.a, ab) / max(dot(ab, ab), 1e-6));
    float d = distance(in.p, in.a + ab * t) / in.shape.x;
    float groove = in.shape.y * (1 - smoothstep(0.55, 1.05, d));
    float ridge = in.shape.z * smoothstep(0.8, 1.15, d) * (1 - smoothstep(1.15, 1.85, d));
    return float4(groove, ridge, 0, 0);
}
/// Wipes the rows the window is about to reuse. a.x...a.y is a world z range.
vertex float4 trailClearVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant float2 &range [[buffer(0)]]) {
    float z = mix(range.x, range.y, float(vid >> 1));
    float v = z / 64.0 - floor(range.x / 64.0) - float(iid);
    return float4((vid & 1) ? 1 : -1, 1 - v * 2, 0, 1);
}
fragment float4 trailClearFragment() { return 0; }

// MARK: Post

struct PostOut { float4 position [[position]]; float2 uv; };
vertex PostOut postVertex(uint id [[vertex_id]]) {
    float2 p = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
    return { float4(p, 0, 1), p * float2(0.5, -0.5) + 0.5 };
}
fragment float4 bloomDown(PostOut in [[stage_in]], texture2d<float> src [[texture(0)]], constant PostUniforms &p [[buffer(0)]]) {
    float2 uv = in.uv * p.uvScale, t = p.texel, hi = p.uvScale - t * 0.5;
    float3 c = src.sample(linearClamp, min(uv, hi)).rgb * 4;
    for (int i = 0; i < 4; i++) { float2 o = float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1); c += src.sample(linearClamp, min(uv + o * t, hi)).rgb; }
    c /= 8;
    if (p.amount > 0) { float l = max(c.r, max(c.g, c.b)); c *= smoothstep(p.amount, p.amount * 2.6, l); c = min(c, 12.0); }
    return float4(c, 1);
}
fragment float4 bloomUp(PostOut in [[stage_in]], texture2d<float> src [[texture(0)]], constant PostUniforms &p [[buffer(0)]]) {
    float2 t = p.texel; float3 c = src.sample(linearClamp, in.uv).rgb * 4;
    c += (src.sample(linearClamp, in.uv + float2(t.x, 0)).rgb + src.sample(linearClamp, in.uv - float2(t.x, 0)).rgb
        + src.sample(linearClamp, in.uv + float2(0, t.y)).rgb + src.sample(linearClamp, in.uv - float2(0, t.y)).rgb) * 2;
    for (int i = 0; i < 4; i++) { float2 o = float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1); c += src.sample(linearClamp, in.uv + o * t).rgb; }
    return float4(c / 16, 1);
}

/// Filmic curve that keeps snow bright and only rolls off highlights.
static float3 tonemap(float3 x) {
    x *= 0.80;
    float3 c = (x * (2.35 * x + 0.10)) / (x * (2.20 * x + 0.72) + 0.16);
    return saturate(c);
}

fragment float4 compositeFragment(PostOut in [[stage_in]], texture2d<float> scene [[texture(0)]], texture2d<float> bloom [[texture(1)]],
                                  constant PostUniforms &p [[buffer(0)]]) {
    float2 q = in.uv - 0.5; float r2 = dot(q, q);
    float2 hi = p.uvScale - p.texel; float3 c = 0;
    // Speed smears the edges of the frame, never the centre.
    float smear = p.speed * 0.034 * smoothstep(0.08, 0.5, r2);
    if (smear > 0.0004) {
        float j = hash21(in.position.xy);
        for (int i = 0; i < 7; i++) c += scene.sample(linearClamp, min((0.5 + q * (1 - smear * (i + j) / 7)) * p.uvScale, hi)).rgb;
        c /= 7;
    } else c = scene.sample(linearClamp, min(in.uv * p.uvScale, hi)).rgb;
    c += bloom.sample(linearClamp, in.uv).rgb * 0.16;
    c = tonemap(c);
    float l = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = max(mix(float3(l), c, 1.24), 0.0);
    c *= 1 - r2 * 0.42;
    c = mix(c, float3(1), p.flash);
    c += (hash21(in.position.xy + p.time) - 0.5) / 255.0;
    return float4(saturate(c), 1);
}
