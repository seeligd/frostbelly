// Bloom, tone mapping and the terrain bake.
#version 450
precision highp float; precision highp int;
#define saturate(x) clamp(x, 0.0, 1.0)

#ifdef bakeTerrain
/// Normals, terrain self-shadowing and ambient occlusion for the whole course, worked out once while loading.
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform highp sampler2D height; layout(set = 0, binding = 1, rgba16f) uniform writeonly image2D result;
layout(push_constant) uniform Push { vec4 sun; ivec4 rows; };       // rows: first row of this slice, so no single dispatch runs too long
ivec2 size;
float H(ivec2 q) { return texelFetch(height, clamp(q, ivec2(0), size - 1), 0).r; }
float smoothH(vec2 q) { vec2 f = fract(q); ivec2 i = ivec2(floor(q)); return mix(mix(H(i), H(i + ivec2(1, 0)), f.x), mix(H(i + ivec2(0, 1)), H(i + ivec2(1, 1)), f.x), f.y); }
void main() {
    size = textureSize(height, 0); ivec2 p = ivec2(gl_GlobalInvocationID.xy) + ivec2(0, rows.x); if (p.x >= size.x || p.y >= size.y) return;
    float h = H(p); vec3 n = normalize(vec3(H(p - ivec2(1, 0)) - H(p + ivec2(1, 0)), 1.0, H(p + ivec2(0, 1)) - H(p - ivec2(0, 1))));
    vec2 flatSun = normalize(vec2(sun.x, -sun.z)); float rise = sun.y / length(sun.xz), vis = 1.0, t = 1.5;      // rows run downhill, so towards -z is +row
    for (int i = 0; i < 56 && t < 190.0; i++) { float clear = h + 0.15 + rise * t - smoothH(vec2(p) + flatSun * t * 2.0); vis = min(vis, 0.5 + 9.0 * clear / t); t *= 1.09; }
    float ao = 0.0;
    for (int i = 0; i < 12; i++) {
        float a = float(i) * 0.5235988, horizon = 0.0; vec2 d = vec2(cos(a), sin(a));
        for (int j = 1; j <= 5; j++) { float r = float(j * j) * 0.8; horizon = max(horizon, (smoothH(vec2(p) + d * r * 2.0) - h) / r); }
        ao += 1.0 - horizon / sqrt(1.0 + horizon * horizon);
    }
    imageStore(result, p, vec4(n.x, n.z, saturate(vis), ao / 12.0));
}
#else

layout(push_constant) uniform Post { vec2 uvScale, texel; float amount, speed, flash, time; vec4 turn; int encode; } p;

#ifdef postVertex
layout(location = 0) out vec2 uv;
void main() { vec2 q = vec2(gl_VertexIndex == 1 ? 3 : -1, gl_VertexIndex == 2 ? 3 : -1); uv = q * vec2(0.5, -0.5) + 0.5; gl_Position = vec4(q, 0, 1); }
#endif
#ifdef presentVertex
/// The display may be mounted sideways. Turning the picture here saves the phone an extra copy of every frame.
layout(location = 0) out vec2 uv;
void main() {
    vec2 q = vec2(gl_VertexIndex == 1 ? 3 : -1, gl_VertexIndex == 2 ? 3 : -1); uv = q * vec2(0.5, -0.5) + 0.5;
    gl_Position = vec4(q.x * p.turn.x + q.y * p.turn.y, q.x * p.turn.z + q.y * p.turn.w, 0, 1);
}
#endif

#ifdef FRAGMENT
layout(set = 0, binding = 0) uniform sampler2D src; layout(set = 0, binding = 1) uniform sampler2D bloom;
layout(location = 0) in vec2 uv; layout(location = 0) out vec4 color;
float hash21(vec2 p) { vec3 q = fract(p.xyx * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
#endif
#ifdef bloomDown
void main() {
    vec2 at = uv * p.uvScale, t = p.texel, hi = p.uvScale - t * 0.5; vec3 c = texture(src, min(at, hi)).rgb * 4.0;
    for (int i = 0; i < 4; i++) c += texture(src, min(at + vec2((i & 1) == 1 ? 1 : -1, (i & 2) == 2 ? 1 : -1) * t, hi)).rgb;
    c /= 8.0; if (p.amount > 0.0) c = min(c * smoothstep(p.amount, p.amount * 2.6, max(c.r, max(c.g, c.b))), 12.0);
    color = vec4(c, 1);
}
#endif
#ifdef bloomUp
void main() {
    vec2 t = p.texel; vec3 c = texture(src, uv).rgb * 4.0;
    c += (texture(src, uv + vec2(t.x, 0)).rgb + texture(src, uv - vec2(t.x, 0)).rgb + texture(src, uv + vec2(0, t.y)).rgb + texture(src, uv - vec2(0, t.y)).rgb) * 2.0;
    for (int i = 0; i < 4; i++) c += texture(src, uv + vec2((i & 1) == 1 ? 1 : -1, (i & 2) == 2 ? 1 : -1) * t).rgb;
    color = vec4(c / 16.0, 1);
}
#endif
#ifdef compositeFragment
/// Filmic curve that keeps snow bright and only rolls off highlights.
vec3 tonemap(vec3 x) { x *= 0.80; return saturate((x * (2.35 * x + 0.10)) / (x * (2.20 * x + 0.72) + 0.16)); }
void main() {
    vec2 q = uv - 0.5, hi = p.uvScale - p.texel; float r2 = dot(q, q), smear = p.speed * 0.034 * smoothstep(0.08, 0.5, r2); vec3 c = vec3(0);
    if (smear > 0.0004) {      // speed smears the edges of the frame, never the centre
        float j = hash21(gl_FragCoord.xy); for (int i = 0; i < 7; i++) c += textureLod(src, min((0.5 + q * (1.0 - smear * (float(i) + j) / 7.0)) * p.uvScale, hi), 0.0).rgb; c /= 7.0;
    } else c = textureLod(src, min(uv * p.uvScale, hi), 0.0).rgb;
    c = tonemap(c + textureLod(bloom, uv, 0.0).rgb * 0.16);
    c = max(mix(vec3(dot(c, vec3(0.2126, 0.7152, 0.0722))), c, 1.24), 0.0) * (1.0 - r2 * 0.42);
    c = mix(c, vec3(1), p.flash) + (hash21(gl_FragCoord.xy + p.time) - 0.5) / 255.0; c = saturate(c);
    if (p.encode == 1) c = mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
    color = vec4(c, 1);
}
#endif
#endif
