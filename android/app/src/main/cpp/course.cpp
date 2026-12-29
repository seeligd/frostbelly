#include "course.h"
#include "parallel.h"

using std::fabs; using std::max; using std::min;

// MARK: Reading

static std::vector<Kicker> kickersOf(Reader &r) { return r.list([](Reader &r) { Kicker k; k.d = r.f(); k.u = r.f(); k.width = r.f(); k.length = r.f(); k.height = r.f(); return k; }); }
static std::vector<IcePatch> iceOf(Reader &r) { return r.list([](Reader &r) { IcePatch k; k.d = r.f(); k.u = r.f(); k.radiusD = r.f(); k.radiusU = r.f(); return k; }); }
static std::vector<FishLine> fishOf(Reader &r) { return r.list([](Reader &r) { FishLine k; k.d = r.f(); k.u = r.f(); k.count = r.i(); k.spacing = r.f(); k.drift = r.f(); k.lift = r.f(); k.tunnel = r.i(); return k; }); }
static std::vector<V3> pointsOf(Reader &r) { return r.list([](Reader &r) { return r.v3(); }); }
static std::vector<V2> pairsOf(Reader &r) { return r.list([](Reader &r) { V2 v; v.x = r.f(); v.y = r.f(); return v; }); }
static std::vector<Power> powersOf(Reader &r) { return r.list([](Reader &r) { Power k; k.kind = r.i(); k.d = r.f(); k.u = r.f(); return k; }); }
static std::vector<Pit> pitsOf(Reader &r) { return r.list([](Reader &r) { Pit k; k.d = r.f(); k.length = r.f(); k.u = r.f(); k.width = r.f(); k.bridged = r.i(); k.bridgeU = r.f(); k.bridgeHalf = r.f(); k.sag = r.f(); return k; }); }
static std::vector<IceRibbon> ribbonsOf(Reader &r) { return r.list([](Reader &r) { IceRibbon k; k.from = r.f(); k.to = r.f(); k.cover = r.f(); return k; }); }

std::vector<CourseSpec> CourseSpec::read(Reader &reader) {
    return reader.list([](Reader &r) {
        CourseSpec s; s.id = r.s(); s.name = r.s(); s.level = r.s(); s.recordKey = r.s(); s.sky = Sky(r.i()); s.length = r.f(); s.seed = r.i(); s.treeDensity = r.f(); s.sideSlope = r.f();
        s.sections = r.list([](Reader &r) { Section k; k.d = r.f(); k.slope = r.f(); k.center = r.f(); k.half = r.f(); k.wall = r.f(); k.moguls = r.f(); return k; });
        s.kickers = kickersOf(r); s.ice = iceOf(r); s.fish = fishOf(r); s.rocks = pointsOf(r); s.trees = pointsOf(r); s.powers = powersOf(r); s.pits = pitsOf(r);
        s.tunnels = r.list([](Reader &r) { Tunnel t; t.start = r.f(); t.end = r.f(); t.side = r.f(); t.offset = r.f(); t.onRun = r.i(); return t; });
        s.arches = r.list([](Reader &r) { return r.f(); }); s.spires = pointsOf(r); s.ribbons = ribbonsOf(r);
        s.ridges = r.list([](Reader &r) { Ridge k; k.start = r.f(); k.end = r.f(); k.half = r.f(); k.height = r.f(); k.ramp = r.f(); return k; });
        s.drops = r.list([](Reader &r) { Drop k; k.d = r.f(); k.height = r.f(); return k; });
        s.islands = r.list([](Reader &r) { Island k; k.d = r.f(); k.u = r.f(); k.radius = r.f(); k.height = r.f(); k.trees = r.i(); return k; });
        s.cabins = pairsOf(r); s.snowmen = pairsOf(r); s.ruins = r.list([](Reader &r) { Ruin k; k.d = r.f(); k.side = r.f(); k.away = r.f(); k.length = r.f(); k.floors = r.i(); return k; });
        auto &l = s.landscape; l.trees = r.v4(); l.rock = r.v3(); l.bare = r.f(); l.crags = r.f(); l.peaks = r.i(); l.peakHeight = r.f(); l.style = r.i();
        s.branches = r.list([](Reader &r) {
            Branch b; b.name = r.s(); b.style = Style(r.i()); b.start = r.f(); b.end = r.f(); b.join = r.f(); b.wall = r.f();
            b.path = r.list([](Reader &r) { PathNode n; n.d = r.f(); n.x = r.f(); n.width = r.f(); return n; });
            b.kickers = kickersOf(r); b.ice = iceOf(r); b.ribbons = ribbonsOf(r); b.fish = fishOf(r); b.rocks = pointsOf(r); b.trees = pointsOf(r); b.powers = powersOf(r); b.pits = pitsOf(r);
            return b;
        });
        return s;
    });
}

// MARK: Queries

std::optional<Surface> Deck::surface(float x, float z) const {
    if (z > from.z || z < to.z) return {};
    float t = (from.z - z) / (from.z - to.z); V3 p = point(t);
    if (fabs(x - p.x) > half) return {};
    float rise = (to.y - from.y) + bow * (1 - 2 * t);
    return Surface{p.y, normalize(V3{0, from.z - to.z, rise}), true};
}

Course::Course(CourseSpec s) : spec(std::move(s)) {
    kickers = spec.kickers; pits = spec.pits; icePatches = spec.ice;
    for (size_t i = 0; i < spec.branches.size(); i++) {
        auto add = [&](auto &to, const auto &from) { for (auto t : from) { t.lane = int(i) + 1; to.push_back(t); } };
        add(kickers, spec.branches[i].kickers); add(pits, spec.branches[i].pits); add(icePatches, spec.branches[i].ice);
    }
    float total = spec.length + startMargin + endMargin;
    rows = int(total / spacing) + 1;
    nodes.resize(size_t(rows) * columns); heights.resize(nodes.size()); ice.resize(nodes.size());
    buildProfile(int(total) + 2); buildLanes(); buildSurface(); buildDecks(); placeObjects();
}

std::optional<Lane> Course::lane(int i, float d) const {
    if (i == 0) { V4 f = frame(d); return Lane{f.x, f.y}; }
    if (auto b = branchFrame(i - 1, d)) return Lane{b->x, b->y};
    return {};
}
std::optional<V3> Course::branchFrame(int i, float d) const {
    auto &b = spec.branches[i]; if (d < b.start || d >= b.end - 1) return {};
    float t = d - b.start; int n = int(t);
    return lanes[i][n] + (lanes[i][n + 1] - lanes[i][n]) * (t - float(n));
}
NearLane Course::nearestLane(float x, float d) const {
    V4 f = frame(d); NearLane best{0, f.x, f.y}; float away = fabs(x - f.x) - f.y;
    for (size_t i = 0; i < spec.branches.size(); i++) if (auto l = lane(int(i) + 1, d); l && fabs(x - l->x) - l->half < away) { away = fabs(x - l->x) - l->half; best = {int(i) + 1, l->x, l->half}; }
    return best;
}
float Course::apart(int i, float d) const {
    auto l = i > 0 ? lane(i, d) : std::nullopt; if (!l) return 0;
    V4 f = frame(d); return smoothstep(0, 1, fabs(l->x - f.x) / (f.y + l->half));
}
std::vector<Fork> Course::forks() const {
    std::vector<Fork> out;
    for (size_t i = 0; i < spec.branches.size(); i++) {
        auto &b = spec.branches[i]; if (b.name.empty()) continue;
        for (float d = b.start; d < b.end - 2; d += 1) {
            V4 f = frame(d); Lane l = *lane(int(i) + 1, d);
            if (fabs(l.x - f.x) > f.y + l.half + 1.5f) { out.push_back({int(i), (f.x + l.x + (l.x > f.x ? f.y - l.half : l.half - f.y)) / 2, d}); break; }
        }
    }
    return out;
}

/// Quadratic B-spline height and normal: slopes are continuous, so sliding is smooth.
Surface Course::surface(float x, float z) const {
    float gx = clamp((x - minX) / spacing, 1, float(columns - 2)), gz = clamp((startMargin - z) / spacing, 1, float(rows - 2));
    float cx = std::round(gx), cz = std::round(gz), fx = gx - cx, fz = gz - cz;
    float wx[3] = {0.5f * (0.5f - fx) * (0.5f - fx), 0.75f - fx * fx, 0.5f * (0.5f + fx) * (0.5f + fx)};
    float wz[3] = {0.5f * (0.5f - fz) * (0.5f - fz), 0.75f - fz * fz, 0.5f * (0.5f + fz) * (0.5f + fz)};
    float dx[3] = {fx - 0.5f, -2 * fx, fx + 0.5f}, dz[3] = {fz - 0.5f, -2 * fz, fz + 0.5f};
    int ix = int(cx) - 1, iz = int(cz) - 1; float h = 0, hx = 0, hz = 0;
    for (int r = 0; r < 3; r++) {
        const float *p = &nodes[size_t(iz + r) * columns + ix]; float a = p[0] * wx[0] + p[1] * wx[1] + p[2] * wx[2];
        h += a * wz[r]; hx += (p[0] * dx[0] + p[1] * dx[1] + p[2] * dx[2]) * wz[r]; hz += a * dz[r];
    }
    return {h, normalize(V3{-hx / spacing, 1, hz / spacing})};
}
Surface Course::ground(float x, float z, float y) const {
    for (auto &k : decks) if (auto s = k.surface(x, z); s && y > s->height - 0.9f) return *s;
    if (auto s = roof(x, z); s && y > s->height - 0.5f) return *s;
    return surface(x, z);
}
std::optional<float> Course::pitRim(float x, float z) const {
    bool near = false; for (auto &p : pits) near |= -z > p.d - 2 && -z < p.end() + 2;
    if (!near || pitMask(x, -z) <= 0.5f) return {};
    return rawHeight(x, -z, false);
}
std::optional<TunnelPoint> Course::tunnelPath(float d) const {
    const Tunnel *at = nullptr; for (auto &t : spec.tunnels) if (d > t.start && d < t.end) { at = &t; break; }
    if (!at) return {};
    auto &t = *at; float k = (d - t.start) / (t.end - t.start); V4 f = frame(d); float mouth = lerp(halfWidth(t.start), halfWidth(t.end), k) * 0.55f;
    float i = clamp(d + startMargin, 0, float(profile.size() - 2)); int n = int(i); float floor = lerp(profile[n], profile[n + 1], i - float(n)) - 0.3f;
    if (t.onRun) return TunnelPoint{f.x + t.offset, floor, smoothstep(t.start, t.start + 9, d) * (1 - smoothstep(t.end - 9, t.end, d)), d > t.start + 9 && d < t.end - 9, true};
    float away = lerp(mouth, t.offset, smoothstep(0, 0.35f, k) * (1 - smoothstep(0.65f, 1, k)));
    return TunnelPoint{f.x + t.side * away, floor, smoothstep(0, 0.10f, k) * (1 - smoothstep(0.90f, 1, k)), away > f.y + 4.5f, false};
}
std::optional<Surface> Course::roof(float x, float z) const {
    auto t = tunnelPath(-z); if (!t || !t->covered || fabs(x - t->x) >= Tunnel::ridable) return {};
    auto next = tunnelPath(-z + 1); if (!next) return {};
    float dx = x - t->x, up = Tunnel::shell(dx); return Surface{t->floor + up, normalize(V3{0.795f * dx / (up - 2.5f), 1, next->floor - t->floor}), true};
}
std::optional<Course::Wall> Course::tubeWall(V3 p) const {
    auto t = tunnelPath(-p.z); if (!t || !t->covered) return {};
    auto next = tunnelPath(-p.z + 1); if (!next) return {};
    float dx = p.x - t->x, up = p.y - t->floor, bend = next->x - t->x, drop = next->floor - t->floor;
    // The floor. Past its edge it carries on as straight as it was there.
    float reach = clamp(dx, -4.2f, 4.2f); Surface s = surface(t->x + reach, p.z); float slope = -s.normal.x / s.normal.y, tilt = std::sqrt(1 + slope * slope);
    float low = (s.height + slope * (dx - reach) - p.y) / tilt; V2 lowOut{slope / tilt, -1 / tilt};
    // The shell, an ellipse just inside the one that is drawn.
    V2 q{dx / 4.75f, (up - 2.5f) / 4.2f}; float r = std::max(0.25f, ::length(q.x, q.y)); V2 g{q.x / 4.75f / r, q.y / 4.2f / r}; float steep = std::max(0.05f, ::length(g.x, g.y));
    float high = (r - 1) / steep; V2 highOut{g.x / steep, g.y / steep};
    float k = 1.2f, h = clamp(0.5f + 0.5f * (high - low) / k, 0, 1), depth = lerp(low, high, h) + k * h * (1 - h); V2 out{lowOut.x + (highOut.x - lowOut.x) * h, lowOut.y + (highOut.y - lowOut.y) * h};
    V3 n{out.x, out.y, out.x * bend + out.y * drop}; float len = std::max(0.001f, ::length(n));
    return Wall{depth / len, -n / len, normalize(V3{bend, drop, -1})};
}
V3 Course::facing(float heading, V3 up, V3 at, bool tubed) const {
    if (tubed) if (auto w = tubeWall(at)) {
        V3 along = normalize(w->axis - up * dot(w->axis, up)), right = cross(along, up); float turn = heading - std::atan2(w->axis.x, -w->axis.z);
        return along * std::cos(turn) + right * std::sin(turn);
    }
    V3 flat{std::sin(heading), 0, -std::cos(heading)}; return normalize(flat - up * dot(flat, up));
}
std::optional<bool> Course::inTube(V3 p) const {
    auto t = tunnelPath(-p.z); if (!t || !t->covered) return {};
    float dx = p.x - t->x; return fabs(dx) <= Tunnel::half + 0.3f && p.y - t->floor < Tunnel::shell(dx) - 0.5f;
}
float Course::iciness(float x, float z) const {
    int c = int(clamp((x - minX) / spacing + 0.5f, 0, float(columns - 1))), r = int(clamp((startMargin - z) / spacing + 0.5f, 0, float(rows - 1)));
    return float(ice[size_t(r) * columns + c]) / 255;
}
float Course::powder(float x, float z) const {
    V4 f = frame(-z);
    if (auto t = tunnelPath(-z); t && fabs(x - t->x) < Tunnel::half + 1) return 0;
    float p = smoothstep(3, 11, spec.branches.empty() ? fabs(x - f.x) - f.y : outside(x, -z));
    // Below a ridge the snow is soft and slow.
    for (auto &r : spec.ridges) if (-z > r.start && -z < r.end + 2) p = max(p, 0.75f * r.rise(-z) * smoothstep(r.half + 4, r.half + 9, fabs(x - f.x)));
    return p;
}

float Course::front(const Ruin &r) const {
    float x = -INFINITY; for (float d = r.d; d <= r.d + r.length; d += 2) x = max(x, center(d) * r.side + halfWidth(d));
    return (x + r.away) * r.side;
}
bool Course::inRuin(float x, float d) const {
    for (auto &r : spec.ruins) if (d > r.d - 3 && d < r.d + r.length + 3) { float back = (x - front(r)) * r.side; if (back > -3 && back < Ruin::depth + 2) return true; }
    return false;
}

// MARK: Building

Section Course::section(float d) const {
    auto &s = spec.sections; if (d <= s[0].d) return s[0];
    size_t i = 0; while (i < s.size() && s[i].d <= d) i++;
    if (i == s.size()) return s.back();
    auto &a = s[i - 1], &b = s[i]; float t = smoothstep(a.d, b.d, d);
    return {d, lerp(a.slope, b.slope, t), lerp(a.center, b.center, t), lerp(a.half, b.half, t), lerp(a.wall, b.wall, t), lerp(a.moguls, b.moguls, t)};
}
void Course::buildProfile(int total) {
    float y = 0;
    for (int i = 0; i < total; i++) {
        Section s = section(float(i) - startMargin); profile.push_back(y); y -= s.slope;
        float d = float(i) - startMargin; for (auto &f : spec.drops) y -= f.height * (smoothstep(f.d, f.d + 3, d + 1) - smoothstep(f.d, f.d + 3, d));
        frames.push_back({s.center, s.half, s.wall, s.moguls});
    }
    for (int i = 0; i < total; i++) {      // bank into the turns
        float a = frames[max(0, i - 12)].x, b = frames[min(total - 1, i + 12)].x, curve = (a + b - 2 * frames[i].x) / 144;
        banks.push_back(clamp(-curve * 11, -0.22f, 0.22f));
    }
}
void Course::buildLanes() {
    for (auto &b : spec.branches) {
        std::vector<V3> out;
        for (int i = 0; i <= int(b.end - b.start); i++) {
            float d = b.start + float(i); V4 f = frame(d); auto &p = b.path; PathNode n = p.back();
            if (d <= p[0].d) n = p[0];
            else { size_t k = 0; while (k < p.size() && p[k].d <= d) k++; if (k < p.size()) { float t = smoothstep(p[k - 1].d, p[k].d, d); n = {d, lerp(p[k - 1].x, p[k].x, t), lerp(p[k - 1].width, p[k].width, t)}; } }
            float away = smoothstep(b.start, b.start + b.join, d) * (1 - smoothstep(b.end - b.join, b.end, d));
            out.push_back({lerp(f.x, n.x, away), min(n.width, lerp(f.y, n.width, away)), lerp(f.z, b.wall, away)});
        }
        lanes.push_back(std::move(out));
    }
}
float Course::pitMask(float x, float d) const {
    float m = 0;
    for (auto &p : pits) {
        if (!(d > p.d - 2 && d < p.end() + 2)) continue;
        auto f = lane(p.lane, d); if (!f) continue;
        float rough = noise::fbm(x / 3, d / 3, 2, 77) * 1.1f, half = p.width > 0 ? p.width / 2 : f->half + 7, u = x - f->x - (p.width > 0 ? p.u : 0);
        m = max(m, smoothstep(-0.5f, 0.5f, min(d - p.d, p.end() - d) + rough) * smoothstep(-0.5f, 0.5f, half - fabs(u) + rough));
    }
    return m;
}
void Course::buildDecks() {
    for (auto &p : pits) if (p.bridged) {
        auto end = [&](float d) { float x = lane(p.lane, d)->x + p.bridgeU; return V3{x, surface(x, -d).height + 0.06f, -d}; };
        decks.push_back({end(p.d - 2.5f), end(p.end() + 2.5f), p.bridgeHalf, -4 * p.sag});
    }
}
float Course::rideHeight(float x, float d) const {
    for (auto &k : decks) if (auto s = k.surface(x, -d)) return s->height;
    if (auto r = roof(x, -d)) return r->height;
    if (auto rim = pitRim(x, -d)) return *rim;
    return surface(x, -d).height;
}
float Course::rawHeight(float x, float d, bool withPits) const {
    float t = clamp(d + startMargin, 0, float(profile.size() - 2)); int i = int(t); float f = t - float(i);
    V4 fr = frames[i] + (frames[i + 1] - frames[i]) * f; float u = x - fr.x, au = fabs(u);
    float h = lerp(profile[i], profile[i + 1], f);
    h += clamp(u, -fr.y, fr.y) * lerp(banks[i], banks[i + 1], f);
    float mine = side(au, fr.y, fr.z), away = au - fr.y;
    // The ground is the lowest of the valleys, so a ridge rises by itself between two of them.
    for (size_t k = 0; k < spec.branches.size(); k++) if (auto b = branchFrame(int(k), d)) {
        float bu = fabs(x - b->x), soft = 2.2f * smoothstep(0.2f, 1, fabs(b->x - fr.x) / fr.y), other = side(bu, b->y, b->z);
        float mix = soft > 0.01f ? max(0.f, soft - fabs(mine - other)) / soft : 0;
        mine = min(mine, other) - mix * mix * soft * 0.25f; away = min(away, bu - b->y);
    }
    h += mine;
    float off = smoothstep(0, 26, away);
    h += noise::fbm(x / 34, d / 34, 4, spec.seed) * (0.25f + 7 * off);
    h += noise::fbm(x / 95, d / 95, 2, spec.seed + 40) * 16 * smoothstep(14, 70, away);
    if (away > 24 && spec.landscape.crags > 0) {      // terraces: ledges with steep, rocky faces between them
        float n = (noise::fbm(x / 46, d / 46, 3, spec.seed + 80) + 0.5f) * 4, fl = std::floor(n);
        h += spec.landscape.crags * (fl + smoothstep(0.30f, 0.62f, n - fl)) * 0.5f * smoothstep(24, 58, away);
    }
    for (auto &r : spec.ridges) if (d > r.start && d < r.end + 3) h += r.height * r.rise(d) * (1 - smoothstep(r.half, r.half + 7, au));
    for (auto &s : spec.islands) if (fabs(d - s.d) < s.radius) h += s.height * (1 - smoothstep(0.35f, 1, ::length(d - s.d, u - s.u) / s.radius));
    if (fr.w > 0.01f) h += fr.w * std::sin(u * 0.85f) * std::sin(d * 0.62f + u * 0.2f) * (1 - smoothstep(fr.y * 0.6f, fr.y, au));
    for (auto &k : kickers) if (d > k.d - k.length - 1 && d < k.d + 3) if (auto l = lane(k.lane, d)) {
        float edge = 1 - smoothstep(k.width * 0.5f, k.width * 0.5f + 1.6f, fabs(x - l->x - k.u)), ramp = clamp((d - k.d + k.length) / k.length, 0, 1), face = 1 - smoothstep(k.d, k.d + 1.6f, d);
        h += k.height * ramp * ramp * face * edge;
    }
    if (auto p = tunnelPath(d)) { float dx = fabs(x - p->x); h = lerp(h, p->floor + 0.10f * dx * dx, (1 - smoothstep(Tunnel::half + 0.2f, Tunnel::half + (p->onRun ? 1.3f : 2), dx)) * p->open); }
    if (withPits) h -= 15 * pitMask(x, d);
    return h;
}
/// How high a valley side is at `au` from its centre: parabolic, then straight once steep enough.
float Course::side(float au, float half, float wall) const {
    float over = max(0.f, au - half * 0.62f), limit = spec.sideSlope / (2 * wall), beyond = over - limit;
    return over < limit ? wall * over * over : wall * limit * limit + spec.sideSlope * min(beyond, 14.f) + min(0.5f, spec.sideSlope) * max(0.f, beyond - 14);
}
void Course::buildSurface() {
    parallel(rows, [&](int r) {
        float d = float(r) * spacing - startMargin;
        for (int c = 0; c < columns; c++) {
            float x = minX + float(c) * spacing; size_t at = size_t(r) * columns + c; nodes[at] = rawHeight(x, d);
            float w = 0;
            for (auto &p : icePatches) if (fabs(d - p.d) < p.radiusD * 1.5f) if (auto l = lane(p.lane, d))
                w = max(w, 1 - smoothstep(0.78f, 1, ::length((d - p.d) / p.radiusD, (x - l->x - p.u) / p.radiusU) + noise::fbm(x / 5, d / 5, 3, 91) * 0.45f));
            for (size_t i = 0; i <= spec.branches.size(); i++) for (auto &b : i == 0 ? spec.ribbons : spec.branches[i - 1].ribbons) if (d > b.from && d < b.to) if (auto l = lane(int(i), d)) {
                float edge = l->half * b.cover + noise::fbm(x / 7, d / 7, 2, 92) * 3;
                w = max(w, (1 - smoothstep(edge - 0.7f, edge + 0.7f, fabs(x - l->x))) * smoothstep(0, 5, min(d - b.from, b.to - d)));
            }
            for (auto &s : spec.islands) if (fabs(d - s.d) < s.radius) w *= smoothstep(0.72f, 0.95f, ::length(d - s.d, x - frame(d).x - s.u) / s.radius);
            if (auto t = tunnelPath(d)) w = max(w, (1 - smoothstep(3.4f, 4.6f, fabs(x - t->x))) * t->open);
            if (pitMask(x, d) > 0.3f) w = 1;        // blue ice walls
            ice[at] = uint8_t(w * 255);
        }
    });
    parallel(rows, [&](int r) { for (int c = 0; c < columns; c++) heights[size_t(r) * columns + c] = surface(minX + float(c) * spacing, startMargin - float(r) * spacing).height; });
}

bool Course::oasis(float x, float d) const {
    if (spec.landscape.style != 2) return false;
    for (V2 o : {V2{0, 0}, V2{5, 0}, V2{-5, 0}, V2{0, 5}, V2{0, -5}}) if (iciness(x + o.x, -d - o.y) > 0.4f) return true;
    return false;
}
void Course::place(Look look, float x, float d, float size, float variant) {
    if (look <= Look::snag && oasis(x, d)) look = Look::spruce;       // palms grow by the water
    Kind kind = look <= Look::snag ? Kind::tree : look == Look::spire ? Kind::ice : Kind::rock; float radius, height;
    switch (look) {
        case Look::fir: case Look::spruce: case Look::birch: case Look::snag: radius = 0.28f + size * 0.035f; height = size; break;
        case Look::spire: radius = size * 0.24f; height = size; break;
        case Look::slab: radius = size * 0.85f; height = size * 0.6f; break;
        case Look::pillar: radius = size * 0.85f; height = size * 2.6f; break;
        case Look::cabin: radius = 2.9f; height = 4.4f; break;
        case Look::snowman: radius = 0.6f; height = 1.9f; break;
        case Look::hidden: radius = size; height = 4; break;
        default: radius = size * 0.85f; height = size * 0.9f;
    }
    obstacles.push_back({kind, look, {x, surface(x, -d).height, -d}, radius, height, variant * 6.283f, variant});
}
Look Course::species(float roll) const {
    V4 w = spec.landscape.trees; float r = clamp((roll - 0.5f) * 1.35f + 0.5f, 0, 0.999f) * (w.x + w.y + w.z + w.w);
    return r < w.x ? Look::fir : r < w.x + w.y ? Look::spruce : r < w.x + w.y + w.z ? Look::birch : Look::snag;
}
void Course::placeObjects() {
    using noise::hash; auto n = [](float v) { return int32_t(v); }; const auto marks = forks();
    for (size_t i = 0; i <= spec.branches.size(); i++) {
        const Branch *b = i ? &spec.branches[i - 1] : nullptr;
        for (V3 t : b ? b->trees : spec.trees) place(species(hash(n(t.x), n(t.y), 8)), lane(int(i), t.x)->x + t.y, t.x, t.z, hash(n(t.x), n(t.y), 5));
        for (V3 r : b ? b->rocks : spec.rocks) { float v = hash(n(r.x), n(r.y), 6); place(v < 0.5f ? Look::boulder : Look::block, lane(int(i), r.x)->x + r.y, r.x, r.z, v); }
    }
    for (V3 s : spec.spires) place(Look::spire, center(s.x) + s.y, s.x, s.z, hash(n(s.x), n(s.y), 7));
    for (float a : spec.arches) for (float s : {-1.f, 1.f}) place(Look::spire, center(a) + s * halfWidth(a) * 0.88f, a, 3.6f, s > 0 ? 0.2f : 0.7f);
    for (V2 c : spec.cabins) place(Look::cabin, center(c.x) + c.y, c.x, 1, 0.25f * hash(n(c.x), n(c.y), 9) + (c.y < 0 ? 0 : 0.5f));
    for (V2 c : spec.snowmen) place(Look::snowman, center(c.x) + c.y, c.x, 1, 0.42f + 0.16f * hash(n(c.x), n(c.y), 9));
    for (auto &r : spec.ruins) { float x = front(r) + r.side * 1.3f; for (int k = 0; k <= int(r.length / 2); k++) place(Look::hidden, x, r.d + float(k) * 2, 1.3f, 0); }
    for (auto &s : spec.islands) for (int k = 0; k < s.trees; k++) {
        float a = float(k) / float(s.trees) * 6.283f + s.d, v = hash(k, n(s.d), 16), r = s.radius * (0.12f + 0.36f * hash(k, n(s.d), 17)), x = center(s.d) + s.u + std::cos(a) * r, d = s.d + std::sin(a) * r;
        if (k % 4 == 3) place(Look::boulder, x, d, 0.7f + 0.7f * v, v); else place(species(v), x, d, 4.5f + 4 * v, v);
    }
    for (auto &f : marks) place(Look::hidden, f.x, f.d, 0.5f, 0);

    const float cell = 4.6f;
    for (int j = 0; j < int((spec.length + startMargin + endMargin) / cell); j++) for (int i = 0; i < int(256 / cell); i++) {
        float x = minX + (float(i) + 0.15f + 0.7f * hash(i, j, 11)) * cell, d = -startMargin + (float(j) + 0.15f + 0.7f * hash(i, j, 12)) * cell, away = outside(x, d);
        if (!(away > 3.5f && fabs(x) < 125)) continue;
        if (auto t = tunnelPath(d); t && fabs(x - t->x) < 8) continue;
        bool skip = inRuin(x, d);
        if (away < 10) for (auto &p : pits) skip |= d > p.d - 4 && d < p.end() + 4;
        if (away < 12) { for (V2 c : spec.cabins) skip |= ::length(d - c.x, x - center(c.x) - c.y) < 7; for (V2 c : spec.snowmen) skip |= ::length(d - c.x, x - center(c.x) - c.y) < 7; }
        for (auto &f : marks) skip |= ::length(d - f.d, x - f.x) < 6;
        if (skip) continue;
        float grove = noise::value(x / 26, d / 26, 13);
        // The woods thicken away from the run, where nobody has to dodge them.
        float density = spec.treeDensity * smoothstep(3, 22, away) * smoothstep(0.22f - 0.12f * smoothstep(12, 30, away), 0.62f - 0.2f * smoothstep(12, 30, away), grove) + 0.05f + (oasis(x, d) ? 0.35f : 0);
        float roll = hash(i, j, 14), v = hash(i, j, 15);
        if (roll < density) place(species(noise::value(x / 38, d / 38, spec.seed + 60) * 0.55f + hash(i, j, 18) * 0.45f), x, d, 5 + 7.5f * v * lerp(0.6f, 1, smoothstep(4, 25, away)), v);
        else if (roll > 0.982f - 0.02f * smoothstep(10, 24, away)) {
            float pick = hash(i, j, 19), far = smoothstep(8, 24, away);
            place(pick < 0.35f ? Look::boulder : pick < 0.62f ? Look::block : pick < 0.86f ? Look::slab : far > 0.5f ? Look::pillar : Look::boulder, x, d, (0.8f + 1.8f * v) * (1 + 0.7f * far), v);
        }
    }

    auto lines = spec.fish; for (size_t i = 0; i < spec.branches.size(); i++) for (auto f : spec.branches[i].fish) { f.lane = int(i) + 1; lines.push_back(f); }
    for (auto &l : lines) for (int i = 0; i < l.count; i++) {
        float t = l.count > 1 ? float(i) / float(l.count - 1) : 0.5f, d = l.d + float(i) * l.spacing, base = center(d);
        if (l.tunnel) { if (auto p = tunnelPath(d)) base = p->x; } else if (auto p = lane(l.lane, d)) base = p->x;
        float x = base + l.u + l.drift * t; fish.push_back({x, rideHeight(x, d) + 0.75f + l.lift * 4 * t * (1 - t), -d});
    }
    for (size_t i = 0; i <= spec.branches.size(); i++) for (auto &p : i == 0 ? spec.powers : spec.branches[i - 1].powers) {
        float x = lane(int(i), p.d)->x + p.u; powerUps.push_back({p.kind, {x, rideHeight(x, p.d) + 0.95f, -p.d}});
    }
    buckets.resize(int((spec.length + startMargin + endMargin) / 8) + 1); fishBuckets.resize(buckets.size());
    for (size_t i = 0; i < obstacles.size(); i++) buckets[bucket(obstacles[i].position.z)].push_back(int(i));
    for (size_t i = 0; i < fish.size(); i++) fishBuckets[bucket(fish[i].z)].push_back(int(i));
}
