#include "scene.h"
#include "parallel.h"

using std::sin; using std::cos; using std::max; using std::min;

Vertex Vertex::make(V3 p, V3 n, V4 c, std::array<uint8_t, 4> e) {
    Vertex v; v.position = p; auto s = [](float k) { return int16_t(std::lround(clamp(k, -1, 1) * 32767)); }; auto u = [](float k) { return uint8_t(clamp(k, 0, 1) * 255 + 0.5f); };
    v.normal[0] = s(n.x); v.normal[1] = s(n.y); v.normal[2] = s(n.z); v.normal[3] = 0;
    v.color[0] = u(c.x); v.color[1] = u(c.y); v.color[2] = u(c.z); v.color[3] = u(c.w); memcpy(v.extra, e.data(), 4); return v;
}

Rig Rig::read(Reader &r) {
    Rig g; for (V3 *v : {&g.neck, &g.shoulder, &g.hip, &g.knot, &g.scarf, &g.tip}) *v = r.v3();
    for (V4 *v : {&g.eye, &g.eyeSize, &g.gaze, &g.iris, &g.coat}) *v = r.v4();
    return g;
}

/// A ring of peaks around the whole course.
MeshData mountains(const Landscape &land) {
    constexpr int around = 640, out = 64; float shift = float(land.peaks) * 3.7f; std::vector<V3> pts(around * out);
    parallel(out, [&](int j) { for (int i = 0; i < around; i++) {
        float a = float(i) / around * 2 * PI, t = float(j) / float(out - 1), r = 950 + 1350 * t, x = sin(a) * r, z = -cos(a) * r, h = 0, amp = 0.55f, f = 1.f / 620, weight = 1;
        for (int o = 0; o < 7; o++) {       // ridged noise: sharp crests, smooth bowls
            float n = 1 - std::fabs(noise::value(x * f + 40 + shift, z * f + 90 - shift, 60 + o) * 2 - 1), s = n * n * weight;
            h += s * amp; weight = clamp(s * 1.9f, 0, 1); amp *= 0.5f; f *= 2.07f;
        }
        pts[j * around + i] = {x, -250 + 760 * land.peakHeight * h * smoothstep(0, 0.62f, t), z};
    } });
    MeshData m; m.vertices.reserve(pts.size()); m.indices.reserve(pts.size() * 6);
    auto p = [&](int a, int b) { return pts[min(max(b, 0), out - 1) * around + (a + around) % around]; };
    for (int j = 0; j < out; j++) for (int i = 0; i < around; i++) {
        V3 n = normalize(cross(p(i + 1, j) - p(i - 1, j), p(i, j + 1) - p(i, j - 1))); if (n.y < 0) n = -n;
        m.vertices.push_back(Vertex::make(p(i, j), n, {1, 1, 1, 1}));
        if (j < out - 1) { uint32_t a = j * around + i, b = j * around + (i + 1) % around, c = a + around, d = b + around; for (uint32_t k : {a, b, c, b, d, c}) m.indices.push_back(k); }
    }
    return m;
}

Theme::Theme(Sky sky) {
    switch (sky) {
        case Sky::morning: sun = {-0.56f, 0.44f, -0.72f}; power = 1.9f; sunColor = {1, 0.80f, 0.58f}; ambient = {0.17f, 0.30f, 0.58f}; horizon = {0.42f, 0.62f, 0.95f}; clouds = 1; glow = {1.02f, 0.74f, 0.55f}; zenith = {0.045f, 0.17f, 0.52f}; break;
        case Sky::midday: sun = {0.48f, 0.70f, -0.62f}; power = 1.62f; sunColor = {1, 0.93f, 0.82f}; ambient = {0.17f, 0.31f, 0.58f}; horizon = {0.44f, 0.68f, 0.98f}; clouds = 1.15f; glow = {0.80f, 0.84f, 0.95f}; zenith = {0.030f, 0.19f, 0.62f}; break;
        case Sky::dusk: sun = {0.60f, 0.36f, -0.74f}; power = 1.15f; sunColor = {1, 0.56f, 0.36f}; ambient = {0.135f, 0.158f, 0.370f}; horizon = {0.320f, 0.290f, 0.560f}; clouds = 0.48f; glow = {0.90f, 0.40f, 0.27f}; zenith = {0.035f, 0.050f, 0.230f}; break;
        case Sky::dawn: sun = {0.50f, 0.33f, -0.80f}; power = 1.75f; sunColor = {1, 0.66f, 0.58f}; ambient = {0.24f, 0.29f, 0.56f}; horizon = {0.66f, 0.58f, 0.86f}; clouds = 0.95f; glow = {1.12f, 0.66f, 0.58f}; zenith = {0.10f, 0.20f, 0.50f}; haze = 520; break;
        case Sky::golden: sun = {-0.62f, 0.40f, -0.67f}; power = 2.05f; sunColor = {1, 0.72f, 0.40f}; ambient = {0.18f, 0.27f, 0.52f}; horizon = {0.60f, 0.62f, 0.80f}; clouds = 0.95f; glow = {1.18f, 0.74f, 0.40f}; zenith = {0.06f, 0.18f, 0.46f}; break;
        case Sky::overcast: sun = {0.40f, 0.74f, -0.54f}; power = 0.36f; sunColor = {0.80f, 0.90f, 1}; ambient = {0.088f, 0.135f, 0.215f}; horizon = {0.150f, 0.200f, 0.275f}; clouds = 0.22f; glow = {0.20f, 0.25f, 0.32f}; zenith = {0.045f, 0.075f, 0.130f}; haze = 330; flakes = 3600; break;
        case Sky::moonlit: sun = {0.34f, 0.50f, -0.80f}; power = 0.44f; sunColor = {0.66f, 0.80f, 1}; ambient = {0.034f, 0.066f, 0.165f}; horizon = {0.050f, 0.090f, 0.215f}; clouds = 0.08f; glow = {0.12f, 0.17f, 0.32f}; zenith = {0.008f, 0.018f, 0.070f}; night = 0.5f; break;
        case Sky::twilight: sun = {0.60f, 0.34f, -0.74f}; power = 0.46f; sunColor = {0.95f, 0.56f, 0.66f}; ambient = {0.092f, 0.135f, 0.315f}; horizon = {0.115f, 0.135f, 0.350f}; clouds = 0.18f; glow = {0.46f, 0.20f, 0.30f}; zenith = {0.012f, 0.024f, 0.115f}; night = 0.2f; break;
        case Sky::ember: sun = {-0.50f, 0.32f, -0.80f}; power = 0.82f; sunColor = {1, 0.45f, 0.24f}; ambient = {0.080f, 0.082f, 0.215f}; horizon = {0.220f, 0.130f, 0.280f}; clouds = 0.26f; glow = {0.82f, 0.25f, 0.11f}; zenith = {0.040f, 0.040f, 0.170f}; night = 0.08f; break;
        case Sky::jungle: sun = {-0.50f, 0.60f, -0.62f}; power = 1.40f; sunColor = {1, 0.91f, 0.72f}; ambient = {0.125f, 0.225f, 0.215f}; horizon = {0.215f, 0.430f, 0.425f}; clouds = 0.90f; glow = {0.52f, 0.64f, 0.50f}; zenith = {0.075f, 0.300f, 0.350f}; haze = 270; flakes = 420; break;
        case Sky::desert: sun = {-0.60f, 0.46f, -0.66f}; power = 1.60f; sunColor = {1.0f, 0.78f, 0.56f}; ambient = {0.200f, 0.210f, 0.330f}; horizon = {0.50f, 0.46f, 0.47f}; clouds = 0.80f; glow = {0.98f, 0.58f, 0.32f}; zenith = {0.060f, 0.200f, 0.420f}; haze = 520; flakes = 420; break;
        case Sky::neon: sun = {0.55f, 0.32f, -0.78f}; power = 0.80f; sunColor = {1.0f, 0.48f, 0.50f}; ambient = {0.130f, 0.125f, 0.300f}; horizon = {0.190f, 0.130f, 0.360f}; clouds = 0.26f; glow = {0.78f, 0.27f, 0.32f}; zenith = {0.030f, 0.030f, 0.170f}; night = 0.30f; haze = 560; flakes = 240; break;
        case Sky::aurora: sun = {-0.42f, 0.62f, -0.66f}; power = 0.52f; sunColor = {0.62f, 0.80f, 1}; ambient = {0.045f, 0.120f, 0.200f}; horizon = {0.055f, 0.135f, 0.230f}; clouds = 0.10f; glow = {0.10f, 0.20f, 0.30f}; zenith = {0.006f, 0.014f, 0.050f}; night = 1; break;
    }
    sun = normalize(sun);
}

// MARK: Particles

void Particles::emit(V3 p, V3 v, float size, float life, V4 color, float drag) { pool[next] = {p, v, life, life, size, color, drag}; next = (next + 1) % pool.size(); }
void Particles::burst(V3 p, V3 velocity, int count, float power) {
    for (int i = 0; i < count; i++) {
        float a = random(0, 2 * PI), r = random(0.3f, 1) * power, up = random(0.3f, 1) * power * 0.8f, size = random(0.05f, 0.2f), life = random(0.4f, 1);
        emit(p + V3{cos(a) * 0.3f, 0.05f, sin(a) * 0.3f}, velocity * 0.55f + V3{cos(a) * r, up, sin(a) * r}, size, life, {1, 1, 1, random(0.2f, 0.55f)});
    }
}
void Particles::sparkle(V3 p, V3 velocity) {
    for (int i = 0; i < 22; i++) {
        float x = random(-1, 1), y = random(-0.5f, 1), z = random(-1, 1); V3 d = normalize(V3{x, y + 0.01f, z}); float push = random(1.5f, 4.5f), size = random(0.025f, 0.06f);
        emit(p, velocity * 0.8f + d * push, size, random(0.3f, 0.65f), {5, 2.6f, 0.7f, 1}, 3);
    }
}
void Particles::update(float dt, std::vector<Instance> &out) {
    out.clear();
    for (auto &q : pool) if (q.life > 0) {
        q.life -= dt; q.v.y -= 6.5f * dt; q.v *= max(0.f, 1 - q.drag * dt); q.p += q.v * dt; if (q.life <= 0) continue;
        float t = q.life / q.span; out.push_back({V4(q.p, q.size * (1.9f - t)), V4(q.color.xyz(), q.color.w * min(1.f, t * 1.8f))});
    }
}

// MARK: Scarf

void Scarf::update(float dt, V3 anchor, V3 right, V3 up, V3 wind, float time, V3 color, V3 tip, const Course &course, std::vector<Vertex> &out) {
    if (!ready || distance(points[0], anchor) > 4) { for (int i = 0; i < count; i++) points[i] = previous[i] = anchor + V3{0, 0, float(i) * link}; ready = true; }
    float h = min(dt, 1.f / 30), force = length(wind);
    V3 carry = (anchor - points[0]) * 0.93f;        // carry the cloth with the racer, then let air push it back
    for (int i = 0; i < count; i++) { points[i] += carry; previous[i] += carry; }
    for (int i = 1; i < count; i++) {
        V3 v = (points[i] - previous[i]) * 0.955f; float f = float(i) / count;
        V3 flutter = (right * (sin(time * 17 - f * 7) * 0.55f) + up * (sin(time * 13 - f * 6 + 1) * 0.75f)) * (force * f);
        previous[i] = points[i]; points[i] += v + (V3{0, -7, 0} + wind * 2.1f + flutter) * (h * h);
    }
    points[0] = anchor;
    for (int k = 0; k < 5; k++) {
        for (int i = 1; i < count; i++) {
            V3 d = points[i] - points[i - 1]; float l = max(length(d), 1e-5f); V3 fix = d * ((l - link) / l);
            if (i == 1) points[i] -= fix; else { points[i] -= fix * 0.5f; points[i - 1] += fix * 0.5f; }
        }
        points[0] = anchor;
    }
    for (int i = 1; i < count; i++) points[i].y = max(points[i].y, course.surface(points[i].x, points[i].z).height + 0.05f);
    out.clear();
    for (int i = 0; i < count; i++) {
        V3 along = normalize(points[min(i + 1, count - 1)] - points[max(i - 1, 0)] + V3{0, 1e-5f, 0}), side = normalize(right - along * dot(right, along) + V3{1e-5f, 0, 0}), n = cross(along, side);
        float w = 0.062f + 0.02f * float(i) / count; V4 c(i >= count - 2 ? tip : color, 0);
        for (float s : {-1.f, 1.f}) out.push_back(Vertex::make(points[i] + side * (w * s), n, c, {7, 7, 0, 8}));
    }
}

// MARK: Puppet

void Puppet::pose(Visual &out, const RacerState &s, int character, const Rig &rig, float dt, float t, const Course &course) {
    constexpr V3 X{1, 0, 0}, Y{0, 1, 0}, Z{0, 0, 1}; auto ease = [&](float rate) { return 1 - std::exp(-rate * dt); };
    Who who = Who(character); float flying = s.airborne && s.airTime > 0.1f ? 1 : 0;
    airPose += (flying - airPose) * ease(flying > 0 ? 7 : 14);
    // Upside down out of a tube, the body rolls over quickly enough to land on its belly.
    V3 goal = flying > 0 ? Y : s.normal; float off = std::acos(clamp(dot(bodyUp, goal), -1, 1));
    if (off > 0.001f) {
        V3 turn = cross(bodyUp, goal), axis = length(turn) > 0.02f ? normalize(turn) : RacerState::direction(s.heading); float a = off * ease(flying > 0 ? 2.5f + 3 * smoothstep(0.5f, 1.6f, off) : 16);
        bodyUp = normalize(bodyUp * std::cos(a) + cross(axis, bodyUp) * std::sin(a) + axis * (dot(axis, bodyUp) * (1 - std::cos(a))));
    }
    float climb = std::atan2(s.velocity.y, max(2.f, length(s.velocity.x, s.velocity.z)));
    bodyPitch += ((flying > 0 ? clamp(climb * 0.8f + 0.12f, -0.7f, 0.6f) : 0) - bodyPitch) * ease(6);
    lean += (s.steer * (0.20f + 0.40f * smoothstep(4, 22, s.speed())) - lean) * ease(10);
    squash += ((s.charging ? s.charge * 0.75f : 0) - squash) * ease(s.charging ? 14 : 7);
    spin = max(0.f, spin - dt * 1.5f); wobble = max(0.f, wobble - dt * 2.4f);

    V3 fwd = course.facing(s.heading, bodyUp, s.position, s.tubed && !s.airborne), right = cross(fwd, bodyUp);
    // `show` rises and falls through a signature move; it drives the limbs and the yuzu.
    M4 flip; float show = 0;
    if (s.trick != Flick::none) {
        float p = clamp(s.trickProgress, 0, 1), a = smoothstep(0, 1, p) * 2 * PI;
        switch (s.trick) {
            case Flick::up: flip = M4::rotate(-a, X); break;
            case Flick::down: flip = M4::rotate(a, X); break;
            case Flick::left: flip = M4::rotate(a, Y); break;
            case Flick::right: flip = M4::rotate(-a, Y); break;
            default:
                show = smoothstep(0, 0.18f, p) * (1 - smoothstep(0.82f, 1, p));
                flip = who == Who::penguin ? M4::rotate(-a * 2, Z) : who == Who::capybara ? M4::rotate(a, X) : M4::rotate(a * 3, Y);
        }
    }
    M4 frame = M4::basis(right, bodyUp, -fwd, s.position - bodyUp * 0.035f);
    M4 still = M4::rotate(bodyPitch * (who == Who::walrus ? 1 - show : 1), X) * M4::rotate(sin((1 - wobble) * 4 * PI) * wobble * 0.45f - lean, Z) * M4::rotate(spin * spin * 2 * PI, Y);
    M4 stretch = M4::scale({1 + squash * 0.13f, 1 - squash * 0.24f, 1 + squash * 0.05f}); V3 centre{0, 0.38f, 0};
    M4 root = frame * M4::pivot(centre, flip * still) * stretch;
    out.character = character; for (auto &b : out.bones) b = M4();
    float push = s.paddling ? sin(t * 11) : 0, flutter = sin(t * 19) * 0.16f * airPose * (1 - show);
    M4 nod = M4::pivot(rig.neck, M4::rotate(-lean * 0.75f, Y) * M4::rotate(-0.10f * airPose + squash * 0.25f - bodyPitch * 0.4f + sin(t * 2.1f) * 0.02f, X));
    out.bones[0] = root; out.bones[1] = root * nod;
    // The yuzu normally rides on the head. In the toss it stays level and pops up while the capybara flips beneath it.
    out.bones[6] = out.bones[1];
    if (show > 0 && who == Who::capybara) {
        float k = clamp(s.trickProgress, 0, 1);
        out.bones[6] = frame * M4::translate({0, 4 * k * (1 - k) * 1.15f, 0}) * M4::pivot(centre, still) * stretch * nod * M4::pivot({0, 0.842f, -0.48f}, M4::rotate(k * 2 * PI, Y));
    }
    for (float side : {-1.f, 1.f}) {
        float inside = max(0.f, s.steer * side), brake = s.braking && !s.airborne ? 1 : 0;
        float lift = -0.10f + 0.55f * airPose + flutter + push * 0.35f - inside * 0.22f + brake * 0.1f, sweep = -0.30f + airPose * 0.42f + inside * 0.42f + push * 0.55f + brake * 0.5f;
        if (show > 0) {     // penguin tucks into a torpedo, walrus spreads into rotor blades
            V2 to = who == Who::penguin ? V2{-0.35f, -1.05f} : who == Who::capybara ? V2{0.5f, 0.5f} : V2{0.12f, 0.10f}; lift = lerp(lift, to.x, show); sweep = lerp(sweep, to.y, show);
        }
        out.bones[side < 0 ? 2 : 3] = root * M4::pivot({rig.shoulder.x * side, rig.shoulder.y, rig.shoulder.z}, M4::rotate(sweep * side, Y) * M4::rotate(lift * side, Z));
        float kick = push * side * 0.5f + airPose * 0.35f + brake * -0.35f + sin(t * 9 + side) * 0.05f;
        out.bones[side < 0 ? 4 : 5] = root * M4::pivot({rig.hip.x * side, rig.hip.y, rig.hip.z}, M4::rotate(kick, X) * M4::rotate(side * (0.12f + 0.25f * brake + airPose * 0.2f), Y));
    }
    V3 anchor = (root * V4(rig.knot, 1)).xyz(), air = s.velocity * -1.25f + V3{sin(t * 0.8f), 0.6f, 0.5f};
    scarf.update(dt, anchor, right, bodyUp, air, t, rig.scarf, rig.tip, course, out.scarf);
}
