// Everything drawn in the world. A port of App/Render/Shaders.metal; one entry point per build, chosen with -D.
#version 450
#extension GL_GOOGLE_include_directive : require

const float PI = 3.14159265;
precision highp float; precision highp int;
#define saturate(x) clamp(x, 0.0, 1.0)

layout(set = 0, binding = 0, std140) uniform Frame {
    mat4 viewProj, invViewProj, shadow[2];
    vec4 camera, sun, racer, camRight, camUp, field, trail, sunColor, ambient, horizon, glow, zenith, rock;
} u;
layout(set = 0, binding = 1, std140) uniform CharacterData { mat4 bones[8]; vec4 tint, eye, eyeSize, gaze, iris, coat, ghost; } c;
layout(set = 0, binding = 2) uniform highp sampler2D heightMap;
layout(set = 0, binding = 3) uniform sampler2D bakedMap;
layout(set = 0, binding = 4) uniform sampler2D maskMap;
layout(set = 0, binding = 5) uniform sampler2D noiseMap;
layout(set = 0, binding = 6) uniform sampler2D trailMap;
layout(set = 0, binding = 7) uniform highp sampler2DArrayShadow shadowMap;
layout(push_constant) uniform Push { vec4 value; } push;       // shadow: cascade; trail clear: z range
layout(constant_id = 0) const int shadowTaps = 8;

float hash21(vec2 p) { vec3 q = fract(p.xyx * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
float hash31(vec3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }

#ifdef VERTEX
#define OUT(n) layout(location = n) out
#else
#define OUT(n) layout(location = n) in
#endif

// MARK: Shared shading

#ifdef FRAGMENT
vec3 skyGradient(vec3 dir) {
    vec3 sun = u.sun.xyz; float up = max(dir.y, 0.0), facing = 0.5 + 0.5 * dot(normalize(dir.xz + 1e-5), normalize(sun.xz));
    vec3 col = mix(mix(u.horizon.rgb, u.glow.rgb, pow(facing, 5.0)), u.zenith.rgb, pow(smoothstep(0.0, 0.75, up), 0.62));
    float s = max(dot(dir, sun), 0.0);
    return col + u.sunColor.rgb * (0.45 * pow(s, 8.0) + 0.9 * pow(s, 90.0));
}
vec3 fogColor(vec3 dir) {
    vec3 sun = u.sun.xyz; float s = max(dot(dir, sun), 0.0), facing = 0.5 + 0.5 * dot(normalize(dir.xz + 1e-5), normalize(sun.xz));
    return mix(u.horizon.rgb * 0.94, u.glow.rgb * 0.87, pow(facing, 5.0) * 0.8) + u.sunColor.rgb * 0.30 * pow(s, 10.0);
}
vec3 applyFog(vec3 col, vec3 world) {
    vec3 d = world - u.camera.xyz; float dist = length(d);
    return mix(col, fogColor(d / max(dist, 1e-3)), 1.0 - exp(-pow(dist / u.ambient.w, 1.35)));
}

float cascade(int slice, vec3 world, float radius, out float inside) {
    vec4 p = u.shadow[slice] * vec4(world, 1); vec2 uv = p.xy * vec2(0.5, -0.5) + 0.5; float e = max(abs(p.x), abs(p.y));
    inside = 1.0 - smoothstep(0.86, 0.97, e);
    if (e >= 1.0 || p.z >= 1.0) { inside = e >= 1.0 ? 0.0 : inside; return 1.0; }
    const vec2 taps[8] = vec2[8](vec2(-.33, .42), vec2(.81, -.15), vec2(.17, -.79), vec2(-.73, -.38), vec2(.44, .71), vec2(-.92, .21), vec2(.31, .05), vec2(-.18, -.27));
    float s = 0; for (int i = 0; i < shadowTaps; i++) s += texture(shadowMap, vec4(uv + taps[i] * radius, float(slice), p.z));
    return s / float(shadowTaps);
}
/// Sharp shadow maps nearby, fading into `baked` further away.
float sunShadow(vec3 world, float baked) {
    float in0, in1, s = baked, dist = distance(world, u.camera.xyz);
    float s0 = 1.0; in0 = 0.0; if (dist < 60.0) { s0 = cascade(0, world, 2.6 / 2048.0, in0); if (in0 >= 1.0) return s0; }      // the wider map would be covered up
    if (dist < 190.0) { float s1 = cascade(1, world, 1.1 / 2048.0, in1); s = mix(baked, s1, in1); }
    return mix(s, s0, in0);
}
/// Light reflected upwards from snow, leaves, sand or concrete.
vec3 bounce(float style) { return style > 2.5 ? vec3(0.075, 0.070, 0.120) : style > 1.5 ? vec3(0.260, 0.165, 0.090) : style > 0.5 ? vec3(0.045, 0.070, 0.035) : vec3(0.26, 0.29, 0.36); }
vec3 shadeObject(vec3 albedo, vec3 N, vec3 world, float gloss, float shadow, float wrapAmount, float rim) {
    vec3 V = normalize(u.camera.xyz - world), sun = u.sun.xyz, H = normalize(V + sun), direct = u.sunColor.rgb * u.sun.w * shadow;
    float wrap = saturate((dot(N, sun) + wrapAmount) / (1.0 + wrapAmount));
    vec3 ambient = u.ambient.rgb * (0.72 + 0.38 * N.y) + bounce(u.glow.w) * saturate(0.5 - 0.5 * N.y);       // light off the ground
    vec3 col = albedo * (direct * wrap + ambient);
    float fres = pow(1.0 - saturate(dot(N, V)), 4.0);
    col += direct * gloss * 0.9 * pow(saturate(dot(N, H)), mix(10.0, 160.0, gloss)) * (0.3 + 1.5 * gloss);
    return col + (skyGradient(reflect(-V, N)) * 0.35 * gloss + rim * (direct * 0.22 + u.ambient.rgb * 0.35)) * fres;
}

// Overgrown city

vec3 mossColor(float n) { return mix(vec3(0.018, 0.043, 0.015), vec3(0.088, 0.148, 0.040), n); }

/// Moss, earth and old paving where the snowy courses have snow, and running water where they have ice.
vec3 wildGround(vec3 world, vec3 V, float dist, vec3 N, float steep, float ice, float powder, float groove, float shadow, float ao) {
    float deepGreen = smoothstep(0.0, 0.40, powder);       // the undergrowth closes in at the edge of the road
    vec3 sun = u.sun.xyz, direct = u.sunColor.rgb * u.sun.w * shadow, ambient = (u.ambient.rgb * (0.75 + 0.35 * N.y) + 0.025) * ao;
    vec4 low = texture(noiseMap, world.xz * 0.031), mid = texture(noiseMap, world.xz * 0.21), fine = texture(noiseMap, world.xz * 0.83);
    float leaf = saturate(mid.b * 0.45 + fine.b * 0.75 - 0.10);
    N = normalize(N + vec3(fine.r - 0.5, 0.0, fine.g - 0.5) * 0.7 * (1.0 - smoothstep(30.0, 110.0, dist)));
    // The run is a trodden road: bright moss, bare earth, and what remains of the paving.
    vec3 earth = mix(vec3(0.055, 0.042, 0.028), vec3(0.150, 0.118, 0.076), leaf), road = mix(mossColor(leaf) * 1.25, earth, smoothstep(0.40, 0.62, low.b * 0.6 + mid.b * 0.4) * 0.85);
    vec2 q = world.xz * vec2(0.72, 0.52); q.x += 0.5 * mod(floor(abs(q.y)), 2.0); vec2 cell = floor(q), g = abs(fract(q) - 0.5);
    float r = hash21(cell), soft = clamp(fwidth(q.x) + fwidth(q.y), 0.02, 0.5), edge = 0.5 - max(g.x, g.y) + (fine.b - 0.5) * 0.07;
    float slab = smoothstep(0.035, 0.05 + soft, edge) * step(r, 0.25 + 0.85 * smoothstep(0.36, 0.62, low.b)) * (1.0 - smoothstep(0.52, 0.98, leaf + 0.25 * r));
    road = mix(road, vec3(0.255, 0.255, 0.215) * (0.65 + 0.55 * r) * (0.75 + 0.5 * mid.b), slab * 0.78);
    vec3 ground = mix(road, mossColor(leaf * 0.8) * vec3(0.66, 0.84, 0.92), deepGreen);
    ground *= 1.0 - groove * 0.55;
    vec3 color = ground * (direct * saturate(dot(N, sun) * 0.88 + 0.12) + ambient * 1.15);

    // Broken walls and rubble show where the ground is steep; ledges keep their moss.
    float bare = smoothstep(0.13, 0.25, steep + (mid.b - 0.5) * 0.14) * max(u.rock.w * smoothstep(0.5, 1.0, powder), smoothstep(0.25, 0.4, steep));
    if (bare > 0.002) {
        vec2 side = vec2(world.x + world.z, world.y); vec4 f = texture(noiseMap, side * vec2(0.17, 0.23)), w = texture(noiseMap, side * vec2(0.045, 0.02));
        float layer = world.y * 0.9, joint = smoothstep(0.0, 0.10, abs(fract(layer + f.b * 0.3) - 0.5)) * 0.3 + 0.7;
        vec3 Nr = normalize(N + vec3(f.r - 0.5, (f.b - 0.5) * 0.5, f.g - 0.5) * 1.0), wall = u.rock.rgb * (0.45 + 0.75 * f.b) * joint;
        wall = mix(wall, mossColor(leaf), max(smoothstep(0.70, 0.86, Nr.y + (f.b - 0.5) * 0.3), smoothstep(0.46, 0.60, w.b)));
        color = mix(color, wall * (direct * saturate(dot(Nr, sun) * 0.9 + 0.1) + ambient), bare);
    }
    float wet = ice * (1.0 - smoothstep(0.14, 0.24, steep));
    if (wet > 0.002) {
        float t = u.camera.w; vec4 a = texture(noiseMap, world.xz * vec2(0.34, 0.10) + vec2(0.0, t * 0.34)), b = texture(noiseMap, world.xz * vec2(0.62, 0.21) + vec2(0.3, t * 0.61));
        float calm = 1.0 - smoothstep(25.0, 120.0, dist); vec3 Nw = normalize(N + vec3(a.r + b.r - 1.0, 0.0, a.g + b.g - 1.0) * 0.42 * (0.35 + 0.65 * calm)), R = reflect(-V, Nw), H = normalize(V + sun); R.y = abs(R.y);
        vec3 body = mix(ground * 0.35, vec3(0.020, 0.085, 0.075), 0.65) * (direct * 0.7 + ambient * 1.3);
        body = mix(body, skyGradient(R) * mix(0.45, 0.85, shadow), saturate(0.07 + 0.93 * pow(1.0 - saturate(dot(Nw, V)), 4.0)));
        body += direct * 2.4 * pow(saturate(dot(Nw, H)), 220.0);
        body = mix(body, vec3(0.62, 0.72, 0.66) * (direct * 0.6 + ambient * 1.6), smoothstep(0.62, 0.92, a.b * 0.55 + b.b * 0.45 + steep * 0.7) * 0.42);       // white water
        color = mix(color, body, wet * 0.94);
    }
    return color;
}

/// The windows of a tower, one per unit of `q`: punched (2), ribbons (3), a glass wall (4), tall ones between piers (5), or balconies (6).
/// `lost` near 1 is where the panes have all gone, and `decay` is slow noise, quick noise, and noise drawn out downwards: they take away walls and bring in ivy.
vec3 facade(vec3 wall, float kind, vec2 q, float lost, vec3 decay) {
    if (kind > 4.5 && kind < 5.5) q.x *= 1.3;
    vec2 g = fract(q), cell = floor(q), lo = vec2(0.14, 0.20), hi = vec2(0.86, 0.82); float soft = fwidth(q.x) + fwidth(q.y), seen = 1.0 - smoothstep(0.6, 1.6, soft), r = hash21(cell), s = hash21(cell + 17.0), panes = 0.24;
    if (kind > 5.5) { lo = vec2(0.03, 0.22); hi = vec2(0.97, 0.90); panes = 0.12; }
    else if (kind > 4.5) { lo = vec2(0.27, 0.08); hi = vec2(0.73, 0.88); panes = 0.30; }
    else if (kind > 3.5) { lo = vec2(0.05, 0.06); hi = vec2(0.95, 0.95); panes = 0.80; }
    else if (kind > 2.5) { lo = vec2(-0.5, 0.32); hi = vec2(1.5, 0.80); panes = 0.55; }
    float hole = smoothstep(0.0, 0.04 + soft, min(min(g.x - lo.x, hi.x - g.x), min(g.y - lo.y, hi.y - g.y))) * seen;
    vec3 pane = r < panes * (1.0 - lost) ? mix(vec3(0.10, 0.21, 0.22), vec3(0.27, 0.42, 0.41), s) : vec3(0.018, 0.034, 0.034) * (0.5 + 1.4 * s);
    if (kind < 3.5 && r < 0.5 && s > 0.6 && g.y > 0.95 - 0.55 * s) pane = mix(vec3(0.30, 0.27, 0.19), vec3(0.26, 0.14, 0.09), step(0.8, s));       // a blind left half down
    if (kind > 5.5 && g.y < 0.46 && s < 0.7) pane = wall * (0.55 + 0.35 * step(0.40, g.y));       // the rail of a balcony
    float band = smoothstep(lo.y - 0.12, lo.y - 0.08, g.y) * (1.0 - smoothstep(lo.y - 0.02, lo.y, g.y));
    wall *= 1.0 + 0.30 * band * seen; if (kind > 4.5 && kind < 5.5) wall *= 1.0 - 0.28 * seen * step(abs(g.x - 0.5), 0.32);
    wall *= mix(1.0, 0.86 + 0.28 * hash21(cell * vec2(0.0, 1.0) + 5.0), seen);       // some storeys more weathered than others
    vec3 front = mix(wall, pane, hole) * (1.0 - 0.45 * smoothstep(0.50, 0.72, decay.z + (decay.y - 0.5) * 0.2)) * mix(0.66, 1.0, seen);       // streaks of dirt
    // Walls fallen away in ragged patches: bare floors, a few columns, and the dark behind.
    float gone = smoothstep(0.625, 0.640, decay.x + (decay.y - 0.5) * 0.16), rim = smoothstep(0.600, 0.625, decay.x + (decay.y - 0.5) * 0.16) - gone;
    float bones = max(1.0 - smoothstep(0.10, 0.13 + soft, g.y), 1.0 - smoothstep(0.07, 0.10 + soft, abs(fract(q.x * 0.5) - 0.5)));
    front = mix(front * (1.0 - 0.45 * rim), mix(vec3(0.016, 0.026, 0.024), wall * 0.62, bones * mix(0.5, 1.0, seen)), gone);
    // Ivy in hanging tongues, thickest at the holes, and tufts rooted on the sills.
    float ivy = smoothstep(0.545, 0.585, decay.z * 0.62 + decay.y * 0.26 + decay.x * 0.16 + 0.05 * rim), tuft = step(0.62, hash21(cell + 31.0)) * step(g.y, lo.y + 0.42 * decay.y) * step(abs(g.x - 0.5), 0.46) * seen;
    return mix(front, mix(vec3(0.022, 0.050, 0.016), vec3(0.115, 0.190, 0.050), saturate(decay.y * 1.5 - 0.25)), max(ivy, tuft));
}

/// Old stonework (1.0) or the front of a tower (2.0 to 6.0), with creepers climbing over both.
vec3 wildWall(vec3 albedo, float material, vec3 world, vec3 N, float moss) {
    float along = abs(N.x) > 0.5 ? world.z : world.x; vec2 p = vec2(along, world.y);
    float n = texture(noiseMap, p * 0.21).b, fine = texture(noiseMap, p * 0.9).b, creep = texture(noiseMap, p * (material < 1.5 ? vec2(0.060, 0.022) : vec2(0.017, 0.007))).b;
    if (material < 1.5) {
        vec2 q = p * vec2(1.05, 2.1); q.x += 0.5 * mod(floor(abs(q.y)), 2.0); vec2 g = abs(fract(q) - 0.5); float soft = fwidth(q.x) + fwidth(q.y), seen = 1.0 - smoothstep(0.5, 1.4, soft);
        float joint = smoothstep(0.03, 0.07 + soft, min(0.5 - g.x, (0.5 - g.y) * 0.6));
        albedo *= mix(1.0, mix(0.45, 0.78 + 0.45 * hash21(floor(q)), joint), seen) * (0.72 + 0.56 * n);
    } else {
        albedo = facade(albedo * (0.70 + 0.6 * n), material, p / vec2(2.6, 3.6), smoothstep(0.52, 0.60, texture(noiseMap, p * 0.013).b), vec3(texture(noiseMap, p * 0.019 + 0.37).b, fine, texture(noiseMap, p * vec2(0.062, 0.0085) + 0.71).b));
    }
    return mix(albedo, mossColor(saturate(fine * 1.1 - 0.05)), smoothstep(0.52, 0.60, creep + (fine - 0.5) * 0.22) * saturate(moss * 1.4));
}

// Desert

vec3 sandColor(float n) { return mix(vec3(0.400, 0.215, 0.115), vec3(0.590, 0.365, 0.215), n); }

/// Beds of red, rust and cream sandstone, slightly warped.
vec3 strata(vec3 world, vec3 rock) {
    float warp = texture(noiseMap, world.xz * 0.012).b, y = world.y * 0.135 + warp * 0.45;
    float broad = texture(noiseMap, vec2(0.13, y * 0.19)).b, thin = texture(noiseMap, vec2(world.x * 0.004 + world.z * 0.003 + 0.6, y * 0.83)).b, grain = texture(noiseMap, vec2(world.x + world.z, world.y) * 0.19).b;
    vec3 c = mix(rock * vec3(0.62, 0.52, 0.55), rock * vec3(1.35, 1.30, 1.25), smoothstep(0.36, 0.64, broad));
    c = mix(c, vec3(0.70, 0.50, 0.33), smoothstep(0.60, 0.68, thin) * 0.75);
    return c * (0.72 + 0.56 * grain) * (1 - 0.35 * smoothstep(0.40, 0.34, thin));
}

/// Wind-rippled sand, red rock where it is steep, and clear water where the snowy courses have ice.
vec3 desertGround(vec3 world, vec3 V, float dist, vec3 N, float steep, float ice, float powder, float groove, float shadow, float ao) {
    vec3 sun = u.sun.xyz, direct = u.sunColor.rgb * u.sun.w * shadow; float n = texture(noiseMap, world.xz * 0.021).b, mid = texture(noiseMap, world.xz * 0.17).b;
    float phase = (world.z * 0.92 + world.x * 0.39) * 5.6 + n * 26, ripple = cos(phase) * (1 - smoothstep(0.6, 2.4, fwidth(phase))) * smoothstep(0.30, 0.55, mid + 0.25 * powder) * (1 - ice);
    vec3 Ns = normalize(N + vec3(0.39, 0, 0.92) * ripple * mix(0.13, 0.26, powder));
    vec3 ambient = (u.ambient.rgb * (0.75 + 0.35 * Ns.y) + vec3(0.045, 0.030, 0.018)) * ao, sand = sandColor(saturate(n * 0.55 + mid * 0.45 + ripple * 0.06)) * mix(1.06, 0.94, powder) * (1 - 0.40 * groove);
    sand = mix(sand, vec3(0.300, 0.175, 0.085), smoothstep(0.0, 0.6, ice) * 0.8);       // damp at the water's edge
    vec3 H = normalize(V + sun), color = sand * (direct * saturate((dot(Ns, sun) + 0.10) / 1.10) + ambient) + direct * vec3(0.10, 0.07, 0.04) * pow(saturate(dot(Ns, H)), 18.0);
    float bare = smoothstep(0.15, 0.24, steep + (mid - 0.5) * 0.12) * max(u.rock.w * smoothstep(0.35, 0.9, powder), smoothstep(0.26, 0.40, steep));
    if (bare > 0.002) {
        vec4 f = texture(noiseMap, vec2(world.x + world.z, world.y) * vec2(0.13, 0.31)); vec3 Nr = normalize(N + vec3(f.r - 0.5, (f.b - 0.5) * 0.6, f.g - 0.5) * 0.9);
        vec3 rock = mix(strata(world, u.rock.rgb), sandColor(mid), smoothstep(0.80, 0.92, Nr.y + (f.b - 0.5) * 0.25));
        color = mix(color, rock * (direct * saturate(dot(Nr, sun) * 0.92 + 0.08) + ambient), bare);
    }
    float wet = smoothstep(0.45, 0.75, ice) * (1 - smoothstep(0.14, 0.24, steep));
    if (wet > 0.002) {
        float t = u.camera.w; vec4 a = texture(noiseMap, world.xz * 0.16 + vec2(t * 0.012, t * 0.05)), b = texture(noiseMap, world.xz * 0.43 + vec2(-t * 0.02, t * 0.09));
        vec3 Nw = normalize(N + vec3(a.r + b.r - 1, 0, a.g + b.g - 1) * 0.16), R = reflect(-V, Nw), Hw = normalize(V + sun); R.y = abs(R.y);
        vec3 body = mix(vec3(0.080, 0.330, 0.300), vec3(0.012, 0.130, 0.165), smoothstep(0.75, 1.0, ice)) * (direct * 0.55 + ambient * 1.4);
        body = mix(body, skyGradient(R) * mix(0.6, 0.95, shadow), saturate(0.06 + 0.94 * pow(1 - saturate(dot(Nw, V)), 4.0))) + direct * 3.0 * pow(saturate(dot(Nw, Hw)), 260.0);
        body += vec3(0.50, 0.60, 0.55) * (direct * 0.5 + ambient) * smoothstep(0.60, 0.74, a.b * 0.5 + b.b * 0.5) * 0.35;
        color = mix(color, body, wet * 0.95);
    }
    return color;
}

// Skate park

vec3 neonTone(float k) { k = fract(k) * 4; return k < 1 ? vec3(0.022, 0.290, 0.350) : k < 2 ? vec3(0.330, 0.040, 0.170) : k < 3 ? vec3(0.620, 0.220, 0.030) : vec3(0.130, 0.080, 0.360); }

/// Bold flat shapes, as if rolled on with house paint: islands of colour with an outline.
vec3 mural(vec3 wall, vec2 p, float amount) {
    float a = texture(noiseMap, p * 0.0125).b, b = texture(noiseMap, p * 0.0094 + 0.43).b, e = fwidth(a) + fwidth(b) + 0.002;
    float one = smoothstep(0.570 - e, 0.570 + e, a), two = smoothstep(0.585 - e, 0.585 + e, b), edge = max(1 - smoothstep(0.004, 0.006 + e, abs(a - 0.570)), 1 - smoothstep(0.004, 0.006 + e, abs(b - 0.585)));
    vec3 c = mix(wall, neonTone(floor(p.y * 0.0125) * 0.25 + 0.05), one * amount); c = mix(c, neonTone(floor(p.y * 0.0125) * 0.25 + 0.55), two * amount);
    return mix(c, vec3(0.86, 0.84, 0.80), edge * amount * 0.8);
}

/// Smooth concrete with murals on the run, neon along its edges, grass beyond, and a glowing slick surface where the snowy courses have ice.
vec3 parkGround(vec3 world, vec3 V, float dist, vec3 N, float steep, float ice, float powder, float groove, float shadow, float ao) {
    vec3 sun = u.sun.xyz, direct = u.sunColor.rgb * u.sun.w * shadow, ambient = (u.ambient.rgb * (0.80 + 0.35 * N.y) + 0.030) * ao; float low = texture(noiseMap, world.xz * 0.037).b, fine = texture(noiseMap, world.xz * 0.61).b;
    vec2 q = world.xz / vec2(4.0, 4.0), g = abs(fract(q) - 0.5); float soft = fwidth(q.x) + fwidth(q.y), joint = smoothstep(0.488 - soft, 0.496, max(g.x, g.y)) * (1 - smoothstep(0.25, 0.9, soft));
    vec3 concrete = vec3(0.300, 0.305, 0.345) * (0.78 + 0.28 * low + 0.18 * fine) * (0.94 + 0.12 * hash21(floor(q))), run = mural(concrete, world.xz, 0.86) * (1 - 0.45 * joint) * (1 + 0.35 * groove);
    float off = smoothstep(0.10, 0.16, powder); vec3 grass = mix(vec3(0.022, 0.095, 0.045), vec3(0.085, 0.235, 0.085), saturate(low * 0.5 + fine * 0.7 - 0.1));
    vec3 ground = mix(run, mix(grass, concrete * 0.8, smoothstep(0.24, 0.36, steep) * 0.7), off); float gloss = (1 - off) * 0.5;
    vec3 R = reflect(-V, N), H = normalize(V + sun); R.y = abs(R.y); float fres = pow(1 - saturate(dot(N, V)), 4.0);
    vec3 color = ground * (direct * saturate((dot(N, sun) + 0.12) / 1.12) + ambient * 1.25) + (skyGradient(R) * 0.40 * fres + direct * 0.30 * pow(saturate(dot(N, H)), 60.0)) * gloss;
    float line = smoothstep(0.012, 0.022, powder) * (1 - smoothstep(0.075, 0.095, powder)) * (1 - ice);
    color += line * mix(vec3(0.05, 0.85, 1.05), vec3(1.10, 0.16, 0.62), step(0.5, fract(world.z / 96))) * 0.95;       // neon along both edges
    float slick = ice * (1 - smoothstep(0.16, 0.30, steep));
    if (slick > 0.002) {
        float v = world.z * 0.22 + abs(fract(world.x / 4.4) - 0.5) * 1.6 + u.camera.w * 0.9, w = fwidth(v), arrow = mix(0.35, smoothstep(0.0, w + 0.02, abs(fract(v) - 0.5) - 0.32), saturate(1.4 - w * 2));
        vec3 body = vec3(0.020, 0.070, 0.200) * (direct + ambient * 2) + vec3(0.02, 0.42, 0.85) * arrow * 0.80; color = mix(color, body + skyGradient(R) * (0.10 + 0.8 * fres), slick * 0.92);
    }
    return color;
}

/// Offices after dark. `material` 0 is plain wall; `lamps` is the light the windows give.
vec3 litWindows(float material, vec2 q, out vec3 lamps) {
    lamps = vec3(0); if (material < 1.5) return vec3(1);
    vec2 g = fract(q), cell = floor(q); float soft = fwidth(q.x) + fwidth(q.y), seen = 1 - smoothstep(0.7, 1.8, soft), r = hash21(cell), s = hash21(cell + 17.0), hole = smoothstep(0.0, 0.05 + soft, min(min(g.x - 0.12, 0.88 - g.x), min(g.y - 0.22, 0.84 - g.y))), on = step(0.60, r);
    lamps = mix(0.40 * 0.42, hole * on, seen) * mix(mix(vec3(1.0, 0.62, 0.26), vec3(0.62, 0.80, 1.0), step(0.7, s)), vec3(1.0, 0.30, 0.70), step(0.94, s)) * (0.25 + 0.75 * s);
    return vec3(1 - 0.75 * hole * seen);
}

/// Painted walls (1), offices (2) and corrugated steel (3).
vec3 parkWall(vec3 albedo, float material, vec3 world, vec3 N, out vec3 shine) {
    float along = abs(N.x) > 0.5 ? world.z : world.x;
    if (material > 2.5) { float v = along * 3.2, w = fwidth(v); return albedo * mix(1.0, 0.72 + 0.40 * smoothstep(0.25, 0.45, abs(fract(v) - 0.5)), saturate(1.2 - w)) * (0.85 + 0.3 * texture(noiseMap, vec2(along, world.y) * 0.12).b); }
    if (material > 1.5) { vec3 lamps; albedo *= litWindows(material, vec2(along, world.y) / vec2(2.4, 3.4), lamps); shine = lamps * 0.8; return albedo; }
    return mural(albedo, vec2(along * 4.0, world.y * 6.0 + world.z * 0.2), 1.0);
}
#endif

// MARK: Sky

#ifdef skyVertex
OUT(0) vec2 ndc;
void main() { ndc = vec2(gl_VertexIndex == 1 ? 3 : -1, gl_VertexIndex == 2 ? 3 : -1); gl_Position = vec4(ndc, 0, 1); }      // reversed depth: 0 is far away
#endif
#ifdef skyFragment
OUT(0) vec2 ndc; layout(location = 0) out vec4 color;
float cloudNoise(vec2 p) { return textureLod(noiseMap, p, 0.0).b; }
void main() {
    vec4 w = u.invViewProj * vec4(ndc, 0.5, 1); vec3 dir = normalize(w.xyz / w.w - u.camera.xyz), sun = u.sun.xyz, col = skyGradient(dir); float s = dot(dir, sun), t = u.camera.w;
    col += u.sunColor.rgb * 34.0 * smoothstep(0.99935, 0.9997, s);
    if (dir.y > 0.02) {      // high, thin clouds lit from behind
        vec2 p = dir.xz / (dir.y + 0.18) * 0.16 + t * 0.0006;
        float n = cloudNoise(p) * 0.6 + cloudNoise(p * vec2(2.3, 3.4) + 0.3) * 0.28 + cloudNoise(p * vec2(6.1, 9.0) + 0.7) * 0.12;
        col = mix(col, mix(vec3(0.80, 0.84, 0.95) * u.horizon.w, u.sunColor.rgb * 1.7, pow(max(s, 0.0), 4.0)), smoothstep(0.50, 0.78, n) * smoothstep(0.02, 0.22, dir.y) * 0.62);
    }
    float el = dir.y / max(length(dir.xz), 1e-3), night = u.zenith.w, stars = min(night * 2.0, 1.0), aurora = clamp(night * 2.0 - 1.0, 0.0, 1.0);
    if (night > 0.0 && dir.y > 0.0) {      // stars, then two slow curtains of aurora
        float a = atan(dir.x, -dir.z); vec2 sp = vec2(a * 90.0, asin(dir.y) * 90.0), cell = floor(sp);
        float star = hash21(cell), size = length(fract(sp) - 0.5 - (vec2(hash21(cell + 3.1), hash21(cell + 8.7)) - 0.5) * 0.7);
        col += stars * smoothstep(0.93, 1.0, star) * (1.0 - smoothstep(0.0, 0.14, size)) * (0.8 + 0.4 * sin(t * 2.0 + star * 900.0)) * 1.5;
        for (int i = 0; i < 2 && aurora > 0.0; i++) {
            float k = float(i), q = t * 0.05 + k * 2.1;       // whole multiples of the angle, so there is no seam behind
            float wave = 0.5 + 0.20 * sin(a * 3.0 + q) + 0.14 * sin(a * 7.0 - q * 1.7 + k) + 0.08 * sin(a * 13.0 + q * 2.3), base = 0.10 + 0.13 * k + (wave - 0.5) * 0.55, h = (el - base) / (0.34 + 0.12 * k), ripple = wave * 5.0 + q;
            float rays = 0.56 + 0.20 * sin(a * 23.0 + ripple * 2.0) + 0.14 * sin(a * 41.0 - ripple * 3.0) + 0.10 * sin(a * 89.0 + ripple * 5.0);
            float body = smoothstep(0.0, 0.07, h) * exp(-max(h, 0.0) * 2.9) * smoothstep(0.05, 1.0, rays) * smoothstep(0.15, 0.75, wave);
            col += aurora * body * mix(vec3(0.10, 1.05, 0.52), vec3(0.50, 0.18, 0.95), smoothstep(0.12, 0.85, h)) * (1.0 - 0.35 * k);
        }
    }
    color = vec4(mix(col, fogColor(dir), 1.0 - smoothstep(-0.10, 0.06, el)), 1);
}
#endif

// MARK: Distant mountains (a real mesh that stays centred on the camera)

#ifdef mountainVertex
layout(location = 0) in vec3 position; layout(location = 1) in vec4 normal; layout(location = 2) in vec4 tone; layout(location = 3) in uvec4 extra; OUT(0) vec3 local; OUT(1) vec3 N0; OUT(2) vec3 tint; OUT(3) flat float material;
void main() { tint = tone.rgb; material = float(extra.x); local = position; N0 = normal.xyz; gl_Position = u.viewProj * vec4(position + u.camera.xyz, 1); }
#endif
#ifdef mountainFragment
OUT(0) vec3 local; OUT(1) vec3 N0; OUT(2) vec3 tint; OUT(3) flat float material; layout(location = 0) out vec4 color;
void main() {
    vec3 N = normalize(N0), dir = normalize(local); vec4 n = texture(noiseMap, local.xz * 0.0011 + local.y * 0.0004), f = texture(noiseMap, local.xz * 0.005 + local.y * 0.003);
    N = normalize(N + vec3(f.r - 0.5, 0, f.g - 0.5) * 0.9 + vec3(n.r - 0.5, 0, n.g - 0.5) * 0.6);
    float lit = smoothstep(-0.05, 0.55, dot(N, u.sun.xyz)), rock = 1.0 - smoothstep(0.50, 0.66, N.y + (f.b - 0.5) * 0.5 + (n.b - 0.5) * 0.3), away = length(local.xz);
    vec3 albedo = mix(vec3(0.92, 0.94, 1.0), mix(vec3(0.20, 0.21, 0.27), u.rock.rgb, 0.6) * (0.75 + 0.5 * texture(noiseMap, vec2(local.y * 0.006, 0.3)).b), rock);
    vec3 shine = vec3(0);
    if (u.glow.w > 2.5) {       // a city at night, its lights coming on
        N = normalize(N0); lit = saturate(dot(N, u.sun.xyz)); vec3 lamps; albedo = tint * litWindows(material, vec2(abs(N.x) > 0.5 ? local.z : local.x, local.y) / vec2(11, 15), lamps); shine = lamps * 1.3;
    } else if (u.glow.w > 1.5) {       // buttes and mesas
        N = normalize(N0); lit = saturate(dot(N, u.sun.xyz) * 1.1); albedo = mix(strata(local * vec3(0.06, 0.085, 0.06), u.rock.rgb), sandColor(f.b), smoothstep(0.5, 0.8, N.y));
    } else if (u.glow.w > 0.5) {       // the far towers of the lost city
        vec3 G = normalize(N0); vec2 q = vec2(abs(G.x) > 0.5 ? local.z : local.x, local.y) / vec2(11, 15);
        float green = smoothstep(0.50, 0.66, texture(noiseMap, q * vec2(0.045, 0.02)).b);
        lit = saturate(dot(G, u.sun.xyz)); vec3 front = facade(tint, material, q, smoothstep(0.52, 0.60, texture(noiseMap, q * 0.04 + 0.3).b), vec3(texture(noiseMap, q * 0.062 + 0.37).b, texture(noiseMap, q * 0.9).b, texture(noiseMap, q * vec2(0.16, 0.026) + 0.71).b));
        albedo = mix(material > 0.5 ? front : tint, vec3(0.07, 0.13, 0.05), green * 0.8 * step(0.5, material));
    }
    vec3 col = albedo * (u.sunColor.rgb * u.sun.w * 0.80 * lit + u.ambient.rgb * 1.15) + shine;
    float fog = 0.36 + 0.22 * smoothstep(1100.0, 2200.0, away) + 0.42 * (1.0 - smoothstep(-230.0, 40.0, local.y)) + 1.0 - smoothstep(960.0, 1080.0, away);
    if (u.glow.w > 0.5) fog += 0.4 * (1.0 - smoothstep(-310.0, -170.0, local.y));       // no tower shows its foot
    color = vec4(mix(col, fogColor(dir), saturate(fog)), 1);
}
#endif

// MARK: Terrain

#ifdef terrainVertex
layout(location = 0) in vec3 g; layout(location = 4) in vec4 chunk; OUT(0) vec3 world; OUT(1) vec2 uv;
void main() {
    vec2 xz = vec2(chunk.x + g.x * chunk.z, chunk.y - g.y * chunk.z), cell = clamp(vec2(xz.x - u.field.x, u.field.y - xz.y) * 2.0, vec2(0), u.field.zw - 1.0);
    float h = texelFetch(heightMap, ivec2(cell + 0.5), 0).r - g.z * chunk.w;
    world = vec3(u.field.x + cell.x * 0.5, h, u.field.y - cell.y * 0.5); uv = (cell + 0.5) / u.field.zw; gl_Position = u.viewProj * vec4(world, 1);
}
#endif
#ifdef terrainFragment
OUT(0) vec3 world; OUT(1) vec2 uv; layout(location = 0) out vec4 color;
float trailHeight(vec2 p) { vec2 t = textureLod(trailMap, p, 0.0).rg; return t.g * (1.0 - smoothstep(0.0, 0.05, t.r)) - t.r; }
void main() {
    vec3 sun = u.sun.xyz, toCam = u.camera.xyz - world; float dist = length(toCam); vec3 V = toCam / dist;
    vec4 b = texture(bakedMap, uv), m = texture(maskMap, uv); float level = sqrt(max(0.05, 1.0 - b.x * b.x - b.y * b.y));
    vec3 N = normalize(vec3(b.x, level, b.y)); float ice = smoothstep(0.35, 0.65, m.b), powder = m.a;

    // Wind ripples and grain, and groomer corduroy on the run.
    vec4 n1 = texture(noiseMap, world.xz * 0.055), n2 = texture(noiseMap, world.xz * vec2(0.31, 0.23));
    vec2 ripple = ((n1.rg - 0.5) * 0.34 + (n2.rg - 0.5) * 0.36 * (1.0 - smoothstep(20.0, 90.0, dist))) * mix(0.55, 1.25, powder) * (1.0 - ice * 0.86);
    float line = (world.x + world.z * 0.06) * 2.0 * PI / 0.30;
    ripple.x += cos(line) * 0.16 * (1.0 - smoothstep(0.5, 2.2, fwidth(line))) * (1.0 - powder) * (1.0 - ice) * smoothstep(0.35, 0.6, n1.b) * step(u.glow.w, 0.5);

    // Carved grooves.
    vec2 tuv = vec2(world.x / 128.0 + 0.5, world.z / 64.0); float groove = 0.0, behind = world.z - u.trail.x;
    if (behind > 0.0 && behind < 60.0 && abs(world.x) < 63.0 && dist < 60.0) {
        float fade = (1.0 - smoothstep(48.0, 60.0, behind)) * (1.0 - smoothstep(34.0, 60.0, dist)); vec2 e = vec2(1.0 / 2048.0, 1.0 / 1024.0);
        float l = trailHeight(tuv - vec2(e.x, 0)), r = trailHeight(tuv + vec2(e.x, 0)), d = trailHeight(tuv - vec2(0, e.y)), f = trailHeight(tuv + vec2(0, e.y));
        ripple = mix(ripple, ripple * 0.3, saturate(textureLod(trailMap, tuv, 0.0).r * 14.0) * fade);
        ripple += vec2(l - r, d - f) / 0.125 * fade * mix(1.0, 0.35, ice); groove = saturate(-(l + r) * 0.5 / 0.12) * fade * (1.0 - ice * 0.7);
    }
    N = normalize(N + vec3(ripple.x, 0, ripple.y));

    float shadow = min(b.z, sunShadow(world + N * 0.05, m.r)), ao = b.w * mix(0.55, 1.0, m.g) * (1.0 - groove * 0.35), NL = dot(N, sun); vec3 H = normalize(V + sun);
    if (u.glow.w > 0.5) {
        float steep = 1.0 - level; vec3 ground;
        if (u.glow.w > 2.5) ground = parkGround(world, V, dist, normalize(mix(N, normalize(vec3(b.x, level, b.y)), 0.85)), steep, ice, powder, groove, shadow, ao);
        else if (u.glow.w > 1.5) ground = desertGround(world, V, dist, N, steep, ice, powder, groove, shadow, ao);
        else ground = wildGround(world, V, dist, N, steep, ice, powder, groove, shadow, ao);
        color = vec4(applyFog(ground, world), 1); return;
    }

    // Snow: light scatters inside it, so shading wraps and shadows glow blue.
    float wrap = saturate((NL + 0.22) / 1.22);
    vec3 direct = u.sunColor.rgb * u.sun.w * shadow, ambient = u.ambient.rgb * ao * (0.75 + 0.35 * N.y) + vec3(0.05, 0.04, 0.035) * ao;
    vec3 snow = mix(vec3(0.90, 0.93, 0.98), vec3(0.95, 0.96, 0.99), powder) * (direct * wrap * mix(vec3(0.92, 0.97, 1.08), vec3(1), wrap) + ambient);
    snow *= mix(vec3(1), vec3(0.66, 0.80, 0.98), groove);
    snow += direct * (0.10 * pow(saturate(dot(V, -sun) * 0.5 + 0.5), 4.0) + 0.16 * pow(saturate(dot(N, H)), 30.0));

    // Glittering crystals that switch on and off as the camera moves.
    if (dist < 42.0) for (int i = 0; i < 2; i++) {
        float range = i == 0 ? 1.0 - smoothstep(5.0, 15.0, dist) : smoothstep(6.0, 15.0, dist) * (1.0 - smoothstep(26.0, 42.0, dist)); if (range <= 0.0) continue;
        vec2 at = world.xz * (i == 0 ? 26.0 : 11.0), cell = floor(at); vec3 facet = normalize(N + (vec3(hash21(cell), 0.5, hash21(cell + 71.3)) - 0.5) * 1.5);
        snow += direct * pow(saturate(dot(facet, H)), 420.0) * (1.0 - smoothstep(0.1, 0.42, length(fract(at) - 0.5))) * range * 9.0 * (1.0 - ice);
    }

    vec3 col = snow;
    if (ice > 0.001) {
        vec3 R = reflect(-V, N); R.y = abs(R.y); float fres = 0.05 + 0.95 * pow(1.0 - saturate(dot(N, V)), 5.0), tone = textureLod(noiseMap, world.xz * 0.045 + V.xz * 0.02, 0.0).b;
        float crackA = textureLod(noiseMap, world.xz * 0.075, dist * 0.02).b, crackB = textureLod(noiseMap, world.xz * 0.19 + 0.4, dist * 0.04).b;
        float cracks = (1.0 - smoothstep(0.0, 0.035, abs(crackA - 0.5))) * 0.55 + (1.0 - smoothstep(0.0, 0.03, abs(crackB - 0.5))) * 0.3;
        vec3 surface = mix(mix(vec3(0.05, 0.24, 0.38), vec3(0.22, 0.56, 0.68), tone), vec3(0.75, 0.90, 0.98), cracks) * (direct * saturate(NL) * 0.75 + ambient * 1.25);
        surface = mix(surface, skyGradient(R) * mix(0.7, 1.0, shadow), saturate(fres + 0.08)) + direct * 5.0 * pow(saturate(dot(N, H)), 380.0);
        col = mix(snow, surface, ice * (0.90 - 0.3 * smoothstep(0.55, 0.75, n2.b)));
    }
    // Steep ground sheds its snow and shows layered rock.
    float bare = smoothstep(0.17, 0.27, 1.0 - level + (n1.b - 0.5) * 0.16 + (n2.b - 0.5) * 0.07 * (1.0 - smoothstep(60.0, 200.0, dist))) * u.rock.w * smoothstep(0.5, 1.0, powder) * (1.0 - ice);
    if (bare > 0.002) {
        vec2 side = vec2(world.x + world.z, world.y); float lod = log2(1.0 + dist * 0.05);
        vec4 g = textureLod(noiseMap, side * vec2(0.05, 0.11), lod), f = textureLod(noiseMap, side * vec2(0.23, 0.31), lod + 1.0);
        float bands = textureLod(noiseMap, vec2(world.x * 0.006 + world.z * 0.004, world.y * 0.13 + g.b * 0.12), lod).b;
        vec3 Nr = normalize(N + vec3(g.r - 0.5, (f.b - 0.5) * 0.6, g.g - 0.5) * 1.1 + vec3(f.r - 0.5, 0, f.g - 0.5) * 0.7);
        vec3 albedo = mix(u.rock.rgb * (0.55 + 0.9 * bands) * (0.80 + 0.5 * f.b), vec3(0.92, 0.95, 1.0), smoothstep(0.80, 0.92, Nr.y + (f.b - 0.5) * 0.3));       // ledges hold snow
        col = mix(col, albedo * (direct * saturate(dot(Nr, sun) * 0.9 + 0.1) + ambient), bare);
    }
    color = vec4(applyFog(col, world), 1);
}
#endif

// MARK: Trees, rocks, fish, gates

#if defined(objectVertex) || defined(objectShadowVertex)
layout(location = 0) in vec3 position; layout(location = 1) in vec4 normal; layout(location = 2) in vec4 tone; layout(location = 3) in uvec4 extra;
layout(location = 4) in vec4 positionYaw; layout(location = 5) in vec4 size;
vec3 place(out vec3 n) {
    float k = cos(positionYaw.w), s = sin(positionYaw.w), sway = float(extra.y) / 255.0; vec3 p = position * size.xyx;
    p.xz += sway * sway * vec2(sin(u.camera.w * 1.3 + positionYaw.x), cos(u.camera.w * 1.1 + positionYaw.z)) * 0.16;
    n = vec3(k * normal.x + s * normal.z, normal.y, -s * normal.x + k * normal.z); return vec3(k * p.x + s * p.z, p.y, -s * p.x + k * p.z) + positionYaw.xyz;
}
#endif
#ifdef objectVertex
OUT(0) vec3 world; OUT(1) vec3 N0; OUT(2) vec4 tint; OUT(3) vec3 local; OUT(4) flat vec3 look;     // look: gloss, variant, glow
OUT(5) float gloss; OUT(6) flat float material;
void main() { material = float(extra.x); world = place(N0); tint = tone; local = position; look = vec3(0, size.z, size.w); gloss = float(extra.w) / 255.0; gl_Position = u.viewProj * vec4(world, 1); }
#endif
#ifdef objectShadowVertex
void main() { vec3 n; gl_Position = u.shadow[int(push.value.x)] * vec4(place(n), 1); gl_Position.z = max(gl_Position.z, 0.0); }      // things behind the light still cast
#endif
#ifdef objectFragment
OUT(0) vec3 world; OUT(1) vec3 N0; OUT(2) vec4 tint; OUT(3) vec3 local; OUT(4) flat vec3 look; OUT(5) float gloss; OUT(6) flat float material; layout(location = 0) out vec4 color;
void main() {
    vec3 N = normalize(N0); float shadow = sunShadow(world + N * 0.12, 1.0), glow = look.z; vec3 albedo = tint.rgb * (0.82 + 0.36 * look.y);
    vec3 shine = vec3(0);
    if (glow < 0.0 && u.glow.w < 2.5) albedo *= u.glow.w > 1.5 ? strata(world, u.rock.rgb) * 2.0 : u.rock.rgb * 2.0;       // rocks match the cliffs of their course
    float n = texture(noiseMap, world.xz * 0.21 + world.y * 0.13).b;
    if (glow > 0.0 && glow < 1.0) {        // a fish: scales, rayed fins, gill cover, spots and a crisp eye
        vec2 q = local.zy; float e = distance(q, vec2(-0.415, 0.040)), aa = fwidth(e) + 0.001, near = 1.0 - smoothstep(0.004, 0.02, fwidth(q.x) + fwidth(q.y));
        vec2 g = q * vec2(34, 40); g.x += 0.5 * mod(floor(abs(g.y)), 2.0); vec2 k = fract(g) - vec2(0.9, 0.5);
        float onBody = smoothstep(-0.29, -0.26, q.x) * (1.0 - smoothstep(0.36, 0.42, q.x)) * (1.0 - smoothstep(0.13, 0.15, abs(q.y)));
        albedo *= 1.0 - near * onBody * 0.38 * smoothstep(0.55, 0.95, length(k));
        albedo *= 1.0 - near * (1.0 - onBody) * step(0.36, q.x) * 0.25 * (0.5 + 0.5 * sin(atan(q.y, q.x - 0.30) * 60.0));
        albedo *= 1.0 - 0.65 * (1.0 - smoothstep(0.006, 0.012, abs(length((q - vec2(-0.40, 0.0)) * vec2(1, 0.85)) - 0.135))) * step(-0.36, q.x);
        vec2 sp = q * 15.0, cell = floor(sp), at = vec2(hash21(cell), hash21(cell + 9.0)) * 0.5 + 0.25;
        albedo *= 1.0 - 0.75 * onBody * smoothstep(0.02, 0.06, q.y) * (1.0 - smoothstep(0.13, 0.19, distance(fract(sp), at))) * step(0.35, hash21(cell + 3.0));
        albedo = mix(vec3(0.80, 0.55, 0.16), albedo, smoothstep(0.029 - aa, 0.029 + aa, e)); albedo = mix(vec3(0.01, 0.01, 0.015), albedo, smoothstep(0.018 - aa, 0.018 + aa, e));
    }
    float cover = smoothstep(0.56, 0.72, N.y * 0.60 + n * 0.42) * tint.a;       // tint.a says how readily snow settles here
    if (u.glow.w > 2.5) { cover = 0.0; if (material > 0.5) albedo = parkWall(albedo, material, world, N, shine); }
    else if (u.glow.w > 1.5) {
        if (material > 1.5) albedo = strata(world, u.rock.rgb) * (0.8 + 0.5 * tint.r); else if (material > 0.5) albedo *= 0.72 + 0.56 * texture(noiseMap, vec2(world.x + world.z, world.y * 1.4) * 0.35).b;
        cover *= 0.85; albedo = mix(albedo, sandColor(n), cover);
    } else if (u.glow.w > 0.5) {
        if (material > 0.5) albedo = wildWall(albedo, material, world, N, tint.a);
        cover = smoothstep(0.42, 0.62, N.y * 0.42 + n * 0.50) * tint.a; albedo = mix(albedo, mossColor(texture(noiseMap, world.xz * 0.8 + world.y * 0.5).b), cover);
    } else albedo = mix(albedo, vec3(0.92, 0.95, 1.0), cover);
    vec3 col = shadeObject(albedo, N, world, gloss * (1.0 - cover), shadow, mix(0.25, 0.4, cover), 0.5);
    col += shine; if (gloss > 0.98) col += tint.rgb * mix(0.9, 2.2, u.zenith.w);       // lamplight
    col += albedo * max(glow, 0.0) * (0.55 + 0.25 * sin(u.camera.w * 4.0 + world.z));
    color = vec4(applyFog(col, world), 1);
}
#endif

// MARK: Characters

#if defined(characterVertex) || defined(characterShadowVertex) || defined(furVertex)
layout(location = 0) in vec3 position; layout(location = 1) in vec4 normal; layout(location = 2) in vec4 tone; layout(location = 3) in uvec4 extra;
vec3 skin(vec3 p, out vec3 n) {
    float w = float(extra.z) / 255.0; mat4 a = c.bones[extra.x], b = c.bones[extra.y];
    n = normalize(mix(mat3(a) * normal.xyz, mat3(b) * normal.xyz, w)); return mix((a * vec4(p, 1)).xyz, (b * vec4(p, 1)).xyz, w);
}
#endif
#if defined(characterVertex) || defined(furVertex)
OUT(0) vec3 world; OUT(1) vec3 N0; OUT(2) vec4 tint; OUT(3) vec3 local; OUT(4) vec2 look;       // look: gloss (or fur amount), second bone
#endif
#ifdef characterVertex
void main() { world = skin(position, N0); tint = tone; local = position; look = vec2(float(extra.w) / 255.0, float(extra.y)); gl_Position = u.viewProj * vec4(world, 1); }
#endif
#ifdef characterShadowVertex
void main() { vec3 n; gl_Position = u.shadow[int(push.value.x)] * vec4(skin(position, n), 1); gl_Position.z = max(gl_Position.z, 0.0); }
#endif
#ifdef furVertex
/// Fur and feathers: the skin is drawn again in thin layers, each keeping only the hairs that reach it.
void main() {
    float t = float(gl_InstanceIndex + 1) / c.coat.z; vec3 lie = vec3(0, -0.25, 1); lie -= normal.xyz * dot(lie, normal.xyz);      // hair lies back towards the tail
    world = skin(position + (normal.xyz * t * 0.8 + lie * t * t * 0.9) * c.coat.x * tone.a, N0); tint = vec4(tone.rgb, t); local = position; look = vec2(tone.a, 9); gl_Position = u.viewProj * vec4(world, 1);
}
#endif
#if defined(characterFragment) || defined(furFragment) || defined(ghostFragment)
OUT(0) vec3 world; OUT(1) vec3 N0; OUT(2) vec4 tint; OUT(3) vec3 local; OUT(4) vec2 look; layout(location = 0) out vec4 color;
vec3 shadeCharacter(vec3 N, vec3 albedo, float gloss) {
    if (dot(N, u.camera.xyz - world) < 0.0) N = -N;     // the scarf ribbon is two-sided
    // Pores, barbs and wrinkles too fine to sculpt.
    vec2 g = texture(noiseMap, local.zy * 2.6 + local.x * 1.1).rg - 0.5, f = texture(noiseMap, local.xz * 5.2 + local.y * 1.7).rg - 0.5;
    N = normalize(N + (vec3(g.x, g.y, f.y) + vec3(f.x, 0, 0)) * c.coat.w * 1.6); float shadow = sunShadow(world + N * 0.06, 1.0);
    vec3 v = (vec3(abs(local.x), local.yz) - c.eye.xyz) / c.eyeSize.xyz; float reach = length(v), edge = fwidth(reach) + fwidth(v.y / reach) + 0.02;
    if (reach < 1.25 && look.y < 1.5) {        // eyes, drawn per pixel so they stay crisp: dark iris, darker pupil, one small highlight
        vec3 d = v / reach, gaze = normalize(c.gaze.xyz); float pupil = distance(d, gaze), glint = distance(d, normalize(gaze + vec3(0.10, 0.42, 0.10)));
        vec3 eye = mix(vec3(0.006), c.iris.rgb * (1.0 - 0.55 * smoothstep(0.7, 1.2, pupil)), smoothstep(c.eye.w - edge, c.eye.w + edge, pupil));
        eye = mix(vec3(1.3), eye, smoothstep(0.15 - edge, 0.15 + edge, glint));
        albedo = mix(albedo, vec3(0.85, 0.82, 0.78), c.eyeSize.w * (1.0 - smoothstep(1.20 - edge, 1.20 + edge, reach)));
        float inside = 1.0 - smoothstep(1.08 - edge, 1.08 + edge, reach); albedo = mix(albedo, eye, inside); gloss = mix(gloss, 0.85, inside);
    }
    return shadeObject(albedo, N, world, gloss, shadow, 0.22, 0.65);
}
#endif
#ifdef characterFragment
void main() {
    vec3 albedo = tint.rgb * (1.0 - 0.35 * step(0.05, tint.a) * step(0.02, c.coat.x));      // shade between the roots of long fur
    color = vec4(applyFog(mix(shadeCharacter(normalize(N0), albedo, look.x), c.tint.rgb, c.tint.a), world), 1);
}
#endif
#ifdef furFragment
void main() {
    float t = tint.a; vec3 q = local * c.coat.y, cell = floor(q); float reach = 0.25 + 0.75 * hash31(cell);
    if (look.x < 0.06 || t > reach || length(fract(q) - 0.5) > 0.80 * (1.0 - t / reach) + 0.22) discard;
    float r = hash31(cell + 17.0), r2 = hash31(cell + 41.0);
    vec3 albedo = tint.rgb * mix(vec3(1), vec3(mix(0.62, 1.28, t) * (0.82 + 0.36 * r2)), min(1.0, c.coat.x * 45.0));
    color = vec4(applyFog(shadeCharacter(normalize(normalize(N0) + (vec3(r, 0.5, r2) - 0.5) * min(0.7, c.coat.x * 28.0)), albedo, 0.04), world), 1);
}
#endif
#ifdef ghostFragment
/// Fills only some of each pixel's samples, which resolves to even transparency without any sorting.
void main() {
    vec3 N = normalize(N0), col = shadeCharacter(N, tint.rgb, look.x), V = normalize(u.camera.xyz - world); float rim = pow(1.0 - abs(dot(N, V)), 2.0), light = 0.35 + 0.65 * u.horizon.b;
    col = mix(col * 0.5, vec3(0.01, 0.17, 0.72) * light, 0.72) + vec3(0.0, 0.22, 0.42) * rim * light;      // deep blue glass: anything paler disappears against the snow
    color = vec4(applyFog(col, world), 1); gl_SampleMask[0] = c.ghost.x >= 4.0 ? 15 : c.ghost.x >= 3.0 ? 7 : 5;
}
#endif

// MARK: Particles

#ifdef particleVertex
layout(location = 4) in vec4 positionSize; layout(location = 5) in vec4 tone; OUT(0) vec2 uv; OUT(1) vec4 tint; OUT(2) vec3 world;
void main() {
    uv = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1) * 2.0 - 1.0; float near = smoothstep(0.7, 3.0, distance(positionSize.xyz, u.camera.xyz)); tint = vec4(tone.rgb, tone.a * near);       // never a blob in front of the eyes
    world = positionSize.xyz + (u.camRight.xyz * uv.x + u.camUp.xyz * uv.y) * positionSize.w * near; gl_Position = u.viewProj * vec4(world, 1);
}
#endif
#ifdef snowfallVertex
/// Falling snow: a box of flakes that wraps around the camera, with no CPU work at all.
OUT(0) vec2 uv; OUT(1) vec4 tint; OUT(2) vec3 world;
void main() {
    uv = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1) * 2.0 - 1.0; float f = float(gl_InstanceIndex), t = u.camera.w; const float box = 26.0;
    vec3 r = vec3(hash21(vec2(f, 1.7)), hash21(vec2(f, 5.1)), hash21(vec2(f, 9.3))), p = r * box + vec3(sin(t * 0.7 + f) * 0.5 + t * 0.8, -t * (1.1 + r.x) * (1.0 - 0.88 * min(u.glow.w, 1.0)), cos(t * 0.6 + f) * 0.5);
    p = u.camera.xyz + (fract((p - u.camera.xyz) / box) - 0.5) * box; float dist = distance(p, u.camera.xyz);
    world = p + (u.camRight.xyz * uv.x + u.camUp.xyz * uv.y) * (0.012 + 0.014 * r.y); tint = vec4(1, 1, 1, smoothstep(0.8, 3.0, dist) * (1.0 - smoothstep(9.0, 13.0, dist)) * 0.65);
    if (u.glow.w > 1.5) {       // blown dust, or motes catching the lights
        bool dust = u.glow.w < 2.5; float seen = tint.a / 0.65; world = p + (u.camRight.xyz * uv.x + u.camUp.xyz * uv.y) * (dust ? 0.008 + 0.012 * r.y : 0.012);
        tint = vec4(dust ? vec3(1.05, 0.72, 0.42) : mix(vec3(1.4, 0.5, 1.2), vec3(0.4, 1.3, 1.5), step(0.5, r.z)), seen * (dust ? 0.45 : max(0.0, 0.2 + 0.4 * sin(t * 1.1 + f))));
    } else if (u.glow.w > 0.5) tint = vec4(1.5, 1.5, 0.7, tint.a * max(0.0, 0.38 + 0.54 * sin(t * 1.3 + f)));       // pollen drifting in the light
    gl_Position = u.viewProj * vec4(world, 1);
}
#endif
#ifdef particleFragment
OUT(0) vec2 uv; OUT(1) vec4 tint; OUT(2) vec3 world; layout(location = 0) out vec4 color;
void main() {
    float r = length(uv); if (r > 1.0) discard;
    vec3 tone = u.glow.w > 0.5 && tint.r <= 1.0 ? tint.rgb * (u.glow.w > 2.5 ? vec3(0.55, 0.60, 0.80) : u.glow.w > 1.5 ? vec3(0.80, 0.52, 0.27) : vec3(0.34, 0.36, 0.17)) : tint.rgb;       // dust, sand or torn moss, not snow
    float a = 1.0 - r * r; a *= a * tint.a; vec3 V = normalize(world - u.camera.xyz);
    // Lit tops and blue undersides keep spray readable against white snow.
    vec3 light = u.ambient.rgb * 1.15 + mix(0.12, 1.0, smoothstep(-0.9, 0.7, uv.y)) * u.sunColor.rgb * u.sun.w * (0.46 + 0.6 * pow(saturate(dot(V, u.sun.xyz)), 5.0));
    color = vec4(applyFog(tone * light, world) * a, a);
}
#endif

// MARK: Trail stamping. Each stamp is drawn twice so it can straddle the wrap-around seam.

#ifdef trailVertex
layout(location = 4) in vec4 ends; layout(location = 5) in vec4 shape; OUT(0) vec2 p; OUT(1) flat vec4 line; OUT(2) flat vec3 cut;
void main() {
    vec2 lo = min(ends.xy, ends.zw) - shape.x * 1.9, hi = max(ends.xy, ends.zw) + shape.x * 1.9; p = mix(lo, hi, vec2(gl_VertexIndex & 1, (gl_VertexIndex >> 1) & 1));
    float v = p.y / 64.0 - floor(lo.y / 64.0) - push.value.x; line = ends; cut = shape.xyz; gl_Position = vec4(p.x / 64.0, 1.0 - v * 2.0, 0, 1);
}
#endif
#ifdef trailFragment
OUT(0) vec2 p; OUT(1) flat vec4 line; OUT(2) flat vec3 cut; layout(location = 0) out vec4 color;
void main() {
    vec2 ab = line.zw - line.xy; float t = saturate(dot(p - line.xy, ab) / max(dot(ab, ab), 1e-6)), d = distance(p, line.xy + ab * t) / cut.x;
    color = vec4(cut.y * (1.0 - smoothstep(0.55, 1.05, d)), cut.z * smoothstep(0.8, 1.15, d) * (1.0 - smoothstep(1.15, 1.85, d)), 0, 0);
}
#endif
#ifdef trailClearVertex
/// Wipes the rows the window is about to reuse. push.x to push.y is a world z range.
void main() {
    float z = mix(push.value.x, push.value.y, float(gl_VertexIndex >> 1)), v = z / 64.0 - floor(push.value.x / 64.0) - float(gl_InstanceIndex);
    gl_Position = vec4((gl_VertexIndex & 1) == 1 ? 1 : -1, 1.0 - v * 2.0, 0, 1);
}
#endif
#ifdef trailClearFragment
layout(location = 0) out vec4 color; void main() { color = vec4(0); }
#endif
