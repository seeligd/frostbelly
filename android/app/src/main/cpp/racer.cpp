#include "racer.h"

using std::fabs; using std::max; using std::min;
static constexpr V3 gravity{0, -9.81f, 0};

Handling handlingOf(Who w) {
    Handling h;
    switch (w) {
        case Who::penguin: h.turn = 1.20f; h.grip = 1.30f; h.trickTime = 0.86f; h.drag = 0.99f; break;
        case Who::capybara: h.paddle = 1.6f; h.jump = 1.20f; h.powder = 0.55f; h.pull = 1.02f; h.drag = 0.98f; break;
        case Who::walrus: h.pull = 0.87f; h.drag = 0.73f; h.paddle = 0.65f; h.turn = 0.90f; h.grip = 0.92f; h.jump = 0.90f; h.trickTime = 1.08f; h.toughness = 0.5f; break;
    }
    return h;
}

Racer::Racer(const Course &c, Handling h) : course(c), handling(h), collected(c.fish.size()), taken(c.powerUps.size()) {
    float x = c.center(0); Surface s = c.surface(x, 0); state.position = {x, s.height, 0}; state.normal = s.normal;
}

void Racer::step(const Input &input) {
    if (!state.finished) state.elapsed += dt;
    if (state.falling > 0) { fall(); return; }
    state.stun = max(0.f, state.stun - dt);
    unsettled.time -= dt; if (unsettled.time <= 0) unsettled = {};
    state.boost = max(0.f, state.boost - dt); state.superJump = max(0.f, state.superJump - dt); state.magnet = max(0.f, state.magnet - dt);
    float wanted = state.finished ? 0 : clamp(input.steer, -1, 1) * (state.stun > 0 ? 0.35f : 1);
    state.steer += (wanted - state.steer) * min(1.f, dt * 11);
    state.braking = input.brake || state.finished; state.paddling = input.paddle && !state.airborne && !state.finished;

    if (state.airborne) air(); else ground(input);
    // A flick from the snow is one jump; only sideways and down flicks carry on into a trick.
    Flick flick = state.finished ? Flick::none : input.flick;
    if (flick != Flick::none && !state.airborne) { leap(max(state.charge, flick == Flick::up ? 0.75f : 0.4f)); if (flick == Flick::up) flick = Flick::none; }
    else updateJump(input);
    updateTricks(flick);
    state.position += state.velocity * dt;
    V3 p = state.position;
    if (auto rim = course.pitRim(p.x, p.z); rim && p.y < *rim - 1.3f && !course.ground(p.x, p.z, p.y).deck) {
        loseCombo(); state.falling = dt; state.airborne = true; events.push_back({Event::fell}); return;
    }
    enterOrLeaveTube(); if (state.tubed) tubeContact(); else { contact(); ride(); }
    collide(); collectFish(); collectPowers();

    if (!state.finished && state.distance() >= course.length()) { state.finished = true; events.push_back({Event::finished}); }
    bool lost = course.powder(state.position.x, state.position.z) > 0.8f;
    stuck = state.speed() < 1.2f && lost && !state.finished ? stuck + dt : 0;
    if (stuck > 3.5f) respawn();
}

void Racer::respawn() {
    float d = state.distance(); for (auto &p : course.pits) if (d > p.d - 12 && d < p.end() + 6) d = p.end() + 6;      // never back over a pit
    float x = course.nearestLane(state.position.x, d).x; Surface s = course.surface(x, -d);
    state.position = {x, s.height, -d}; state.normal = s.normal; state.velocity = {}; state.heading = 0; state.airborne = false; state.stun = 0; state.charge = 0; state.charging = false;
    state.trick = Flick::none; state.combo = 0; queued = Flick::none; reward = 0; unsettled = {}; state.falling = 0; state.boost = 0; state.airTime = 0; state.tubed = false; stuck = 0;
    events.push_back({Event::respawned});
}
void Racer::fall() {
    state.falling += dt; state.airTime += dt; state.velocity += gravity * dt;
    state.velocity.x *= 1 - 3 * dt; state.velocity.z *= 1 - 3 * dt;      // the far wall is not far away
    state.position += state.velocity * dt; if (state.falling > 0.75f) respawn();
}

// MARK: Inside a tube. See Racer.swift.

static float wallSpeed(V3 n) { return n.y > 0.25f ? 0 : 8 + 6 * clamp((0.25f - n.y) / 1.25f, 0, 1); }       // what it takes to stay on a wall that leans over
void Racer::faceForwards() { if (length(state.velocity.x, state.velocity.z) > 1) state.heading = std::atan2(state.velocity.x, -state.velocity.z); }
float Racer::wallRoom(float runs) const { float turned = wrapAngle(state.heading - runs); return state.steer * turned > 0 ? 1 - smoothstep(0.40f, 0.75f, fabs(turned)) : 1; }
void Racer::enterOrLeaveTube() {
    auto t = course.tunnelPath(state.distance());
    if (state.tubed) {
        if (t && t->covered && !state.finished) return;
        state.tubed = false; if (state.normal.y < 0.9f) faceForwards();
        if (state.airborne || state.normal.y >= 0.7f) return;
        // Shot out of the end from a wall or the roof: mostly forwards, to come down on the run.
        state.velocity.x = clamp(state.velocity.x, -5, 5); state.velocity.y = min(state.velocity.y, 3.f); state.airborne = true; state.airTime = 0.12f; state.normal = {0, 1, 0};
    } else if (t && t->covered && !state.finished) {
        float dx = fabs(state.position.x - t->x), up = state.position.y - t->floor; state.tubed = up < Tunnel::shell(dx) - 0.5f && dx < Tunnel::half + (t->onRun ? 0.25f : 0.6f);
    }
}
/// Slides round the inside of the tube, right over the top when fast enough. Nothing gets out through it.
void Racer::tubeContact() {
    auto w = course.tubeWall(state.position); if (!w) return;
    V3 n = w->normal; float vn = dot(state.velocity, n);
    if (state.airborne) {
        if (w->depth < 0) return;
        state.position += n * w->depth; if (vn >= 0) return;
        state.velocity -= n * vn; if (n.y < -0.25f) return;       // a jump that reaches the roof just drops back
        if (state.airTime > 0.3f) events.push_back({Event::landed, -vn});
        state.airborne = false; state.airTime = 0; state.normal = n;
        if (n.y < 0.9f && state.speed() > 1) {
            V3 along = normalize(w->axis - n * dot(w->axis, n)), right = cross(along, n);
            state.heading = wrapAngle(std::atan2(w->axis.x, -w->axis.z) + std::atan2(dot(state.velocity, right), dot(state.velocity, along)));
        }
        settleTricks();
    } else if (w->depth < -0.35f || state.speed() < wallSpeed(n)) {
        if (state.normal.y < 0.7f) faceForwards();
        state.velocity += n * 0.5f; state.airborne = true; state.airTime = 0;
    } else {
        float speed = length(state.velocity); V3 v = state.velocity - n * vn; float kept = length(v); if (fabs(vn) < 3 && kept > 0.1f) v *= speed / kept;
        state.velocity = v; state.position += n * w->depth; state.normal = n;
    }
}

/// The mouths of a tunnel pull you along too, and from outside its walls keep you out.
void Racer::ride() {
    auto t = course.tunnelPath(state.distance()); if (!t || state.finished) return;
    float dx = state.position.x - t->x, up = state.position.y - t->floor;
    if (t->covered && ((up > Tunnel::shell(dx) - 0.5f && (t->onRun || fabs(dx) < Tunnel::ridable)) || (t->onRun && fabs(dx) > Tunnel::half + 0.25f))) {      // outside: ride the roof, or slide off the wall
        if (!(fabs(dx) >= Tunnel::ridable && fabs(dx) < Tunnel::outside && up < Tunnel::headroom)) return;
        state.position.x += (dx > 0 ? 1.f : -1.f) * min(0.12f, Tunnel::outside - fabs(dx)); if (state.velocity.x * dx < 0) state.velocity.x *= -0.2f;
        return;
    }
    if (!(fabs(dx) < Tunnel::half + 0.6f && up < Tunnel::headroom + 0.8f)) return;
    if (t->open > 0.5f && !state.airborne && !state.braking) state.velocity += RacerState::direction(state.heading) * (17 * max(0.f, 1 - state.speed() / 50) * dt);
}

/// How much further steering may turn the racer: all the way downhill, nothing once side-on to the hill.
float Racer::turnRoom() const { return state.steer * state.heading > 0 ? 1 - smoothstep(1.05f, 1.6f, fabs(state.heading)) : 1; }

void Racer::ground(const Input &) {
    V3 n = state.normal; float ice = course.iciness(state.position.x, state.position.z), powder = course.powder(state.position.x, state.position.z); state.ice = ice;
    V3 along = gravity - n * dot(gravity, n);
    // In a tube, directions are measured across the wall, from the way the tube runs.
    std::optional<Course::Wall> wall; if (state.tubed) wall = course.tubeWall(state.position);
    V3 axis = wall ? normalize(wall->axis - n * dot(wall->axis, n)) : V3{0, 0, -1}, across = cross(axis, n); float runs = wall ? std::atan2(wall->axis.x, -wall->axis.z) : 0;
    auto way = [&](V3 v) { return wall ? runs + std::atan2(dot(v, across), dot(v, axis)) : std::atan2(v.x, -v.z); };
    // Speed presses the racer to the wall, so steering can carry them up and over.
    float carve = wall ? smoothstep(9, 18, state.speed()) * fabs(state.steer) : 0; if (wall) along -= across * (dot(along, across) * 0.6f * carve);
    float cliff = wall ? 0 : smoothstep(0.27f, 0.40f, 1 - n.y);       // too steep for edges to hold: slid down, whichever way the racer steers
    V3 v = state.velocity + along * (dot(along, state.velocity) > 0 ? handling.pull : 1) * dt;

    // Steering turns the body; the edges then pull the velocity round to match.
    float speed = length(v), yaw = state.steer * lerp(2.1f, 1.25f, clamp(speed / 30, 0, 1)) * handling.turn;
    if (state.braking) yaw *= 1.45f;
    yaw *= wall ? wallRoom(runs) : turnRoom();
    // On a slope the nose drops towards the fall line, so banks lead back into the valley.
    float fallLine = way(along), steepness = wall ? length(along) : length(along.x, along.z);
    yaw += std::sin(clamp(wrapAngle(fallLine - state.heading), -PI / 2, PI / 2)) * steepness * 0.20f * (1 - 0.5f * fabs(state.steer) * (1 - cliff)) * (1 - 0.85f * carve);
    state.heading += yaw * dt;
    if (speed > 1.5f) state.heading += wrapAngle(way(v) - state.heading) * min(1.f, dt * lerp(2.6f, 0.7f, fabs(state.steer)));
    state.heading = wrapAngle(state.heading);

    V3 flat = RacerState::direction(state.heading), fwd = wall ? axis * std::cos(state.heading - runs) + across * std::sin(state.heading - runs) : normalize(flat - n * dot(flat, n)), side = cross(fwd, n);
    float vf = dot(v, fwd), vs = dot(v, side), before = vs; state.slip = vs;
    // Edges hold a carve, not your weight: on a steep bank, or barely moving, you slip down sideways.
    float hold = lerp(1, 0.25f, smoothstep(1.2f, 4, fabs(dot(along, side))) * (1 - 0.6f * fabs(state.steer))) * lerp(0.15f, 1, smoothstep(0, 7, speed)) * (1 - 0.9f * cliff);
    vs *= std::exp(-lerp(4.6f, wall ? 2.6f : 0.85f, ice) * handling.grip * hold * dt);
    if (vf > 0) vf = std::sqrt(vf * vf + 0.8f * (before * before - vs * vs));       // a clean carve keeps most of its speed
    v = fwd * vf + side * vs;

    float now = length(v);
    if (now > 0.01f) {
        float decel = 9.81f * fabs(n.y) * (lerp(0.035f, 0.012f, ice) + 0.16f * powder * handling.powder * smoothstep(1, 11, now));     // deep snow slows you, but never strands you
        decel += (state.charging ? 0.0030f : 0.0037f) * handling.drag * now * now;
        if (state.braking) decel += lerp(7.5f, 2.2f, ice);
        v *= max(0.f, now - decel * dt) / now;
    }
    if (state.boost > 0 && !state.braking) v += fwd * (10 * max(0.f, 1 - now / 44)) * dt;
    if (state.paddling && now < paddleLimit) v += fwd * (6.5f * handling.paddle * (1 - now / paddleLimit)) * dt;
    if (cliff > 0) { V3 up = normalize(V3{0, 1, 0} - n * n.y); float climb = dot(v, up); if (climb > 0) v -= up * (climb * min(1.f, 6 * cliff * dt)); }      // and it cannot be climbed
    if (wall) {
        if (!state.braking) v += fwd * (19 * max(0.f, 1 - length(v) / 50) * dt);      // the tube pulls you along
        // Without steering the swing from side to side dies down, and the last stretch straightens everyone out for the way out.
        auto soon = course.tunnelPath(state.distance() + 14); bool ending = !soon || !soon->covered; float settle = ending ? 5 : 1.4f * (1 - fabs(state.steer)), pace = length(v);
        v -= across * (dot(v, across) * min(1.f, settle * dt)); float kept = length(v); if (kept > 0.1f) v *= pace / kept;
        if (ending) state.heading = wrapAngle(state.heading - wrapAngle(state.heading - runs) * min(1.f, 5 * dt));
    }
    state.velocity = v;
}
void Racer::air() {
    state.airTime += dt; state.slip = 0; state.heading = wrapAngle(state.heading + state.steer * turnRoom() * dt);
    V3 v = state.velocity + gravity * dt;
    v += V3{std::cos(state.heading), 0, std::sin(state.heading)} * (state.steer * 4.5f * dt);
    v *= 1 - 0.0015f * length(v) * dt; state.velocity = v;
}

void Racer::updateJump(const Input &input) {
    if (input.jump && !state.finished) {
        if (!state.charging) pressedInAir = state.airborne && state.airTime > 0.12f;
        state.charging = true; state.charge = min(1.f, state.charge + dt / 0.65f);
    } else if (state.charging) {
        // A quick tap in the air has nothing to push off, so it is the signature move.
        if (pressedInAir && state.airborne && state.charge < 0.35f) { queued = Flick::signature; queueTime = 0.35f; }
        leap(state.charge);
    }
}
void Racer::leap(float charge) {
    if (!state.airborne || state.airTime < 0.12f) {
        float power = (3.4f + 3.4f * charge) * handling.jump * (state.superJump > 0 ? 1.55f : 1), vn = min(0.f, dot(state.velocity, state.normal));
        state.velocity += -state.normal * vn + normalize(state.normal + V3{0, state.tubed ? max(0.f, state.normal.y) : 1, 0}) * power; if (state.tubed && state.normal.y < 0.7f) faceForwards();
        state.airborne = true; state.airTime = 0.12f; events.push_back({Event::jumped, charge});
    }
    state.charging = false; state.charge = 0;
}
float Racer::trickLength(Flick f) const { return (f == Flick::signature ? 0.85f : 0.62f) * handling.trickTime; }
/// Seconds until touchdown, looking no further ahead than `limit`.
float Racer::airLeft(float limit) const {
    float t = 0, y = state.position.y;
    while (t < limit) {
        float next = min(limit, t + 0.05f); V3 p = state.position + state.velocity * next + gravity * (next * next / 2);
        if (p.y < course.ground(p.x, p.z, max(y, p.y)).height + 0.1f) return t;
        t = next; y = p.y;
    }
    return limit;
}

void Racer::updateTricks(Flick flick) {
    if (flick != Flick::none) { queued = flick; queueTime = 0.35f; }
    queueTime -= dt; if (queueTime <= 0) queued = Flick::none;
    if (!state.airborne) return;
    if (state.trick != Flick::none) { state.trickProgress += dt / (trickTime > 0 ? trickTime : trickLength(state.trick)); if (state.trickProgress >= 1) complete(state.trick); }
    if (state.trick == Flick::none && queued != Flick::none && state.airTime > 0.05f) {
        Flick f = queued; queued = Flick::none;
        trickTime = trickLength(f);
        if (f == Flick::signature) {        // easy to tap by accident, so only with room to finish it; low down it speeds up to fit
            float room = airLeft(trickTime); if (room <= 0.5f * 0.95f) { events.push_back({Event::noRoom}); return; }
            trickTime = max(0.5f, room);
        }
        state.trick = f; state.trickProgress = 0; events.push_back({Event::tricked, 0, int(f)});
    }
}
/// Crashing out of a combo, in the air or just after landing, takes its tricks and its boost back.
void Racer::loseCombo() {
    int lost = state.combo + unsettled.tricks; bool had = lost > 0 || state.trick != Flick::none;
    state.tricks = max(0, state.tricks - lost); state.boost = max(0.f, state.boost - unsettled.boost);
    state.trick = Flick::none; state.combo = 0; queued = Flick::none; reward = 0; unsettled = {};
    if (had) events.push_back({Event::comboLost});
}
void Racer::complete(Flick f) { state.trick = Flick::none; state.combo++; state.tricks++; reward += f == Flick::signature ? 1.4f : 1.f; }

/// Finishing a trick before touchdown pays out in speed; landing halfway through hurts.
void Racer::settleTricks() {
    if (state.trick != Flick::none) {
        if (state.trickProgress > 0.80f) complete(state.trick);
        else { state.velocity *= 0.62f; state.stun = 0.6f; state.trick = Flick::none; loseCombo(); events.push_back({Event::tumbled}); }
    }
    if (state.combo > 0) {
        // Each trick in the combo is worth 1.8 m/s at once and 1.2 s of boost after.
        float speed = length(state.velocity), seconds = 1.2f * reward;
        if (speed > 1) state.velocity *= 1 + min(1.8f * reward, max(0.f, 44 - speed)) / speed;
        state.boost = min(6.f, state.boost + seconds); events.push_back({Event::landedTricks, 0, state.combo});
        unsettled = {1.2f, unsettled.tricks + state.combo, unsettled.boost + seconds};
    }
    state.combo = 0; reward = 0;
}
void Racer::collectPowers() {
    V3 p = mouth();
    for (size_t i = 0; i < course.powerUps.size(); i++) if (!taken[i] && lengthSquared(p - course.powerUps[i].position) < 1.9f * 1.9f) {
        taken[i] = 1; int k = course.powerUps[i].kind; if (k == 0) state.boost = max(state.boost, 3.f); else if (k == 1) state.superJump = 9; else state.magnet = 9;
        events.push_back({Event::power, 0, int(i)});
    }
}
void Racer::contact() {
    V3 p = state.position; Surface s = course.ground(p.x, p.z, p.y); float gap = p.y - s.height, vn = dot(state.velocity, s.normal);
    // Off the groomed run, deep snow swallows bumps that would otherwise keep you hopping and unable to steer.
    float soft = s.deck ? 0 : course.powder(p.x, p.z);
    if (state.airborne) {
        if (gap <= 0 && vn < 0) {
            if (state.airTime > 0.3f) events.push_back({Event::landed, -vn});
            state.velocity -= s.normal * vn; state.position.y = s.height; state.airborne = false; state.airTime = 0; state.normal = s.normal; settleTricks();
        }
    } else if (gap <= 0 || (gap < 0.08f && vn < lerp(0.055f, 1.8f, soft))) {
        // Small dips and bumps redirect speed instead of eating it.
        float speed = length(state.velocity); V3 v = state.velocity - s.normal * vn; float kept = length(v);
        if (fabs(vn) < 3 && kept > 0.1f) v *= speed / kept;
        state.velocity = v; state.position.y = s.height; state.normal = s.normal;
    } else { state.airborne = true; state.airTime = 0; }
}
void Racer::collide() {
    V3 p = state.position, n; const Obstacle *hit = nullptr; float depth = 0;
    course.forObstacles(p.z, [&](const Obstacle &o) {
        V3 away = p - o.position; if (!(away.y < o.height * 0.85f && away.y > -2)) return;
        away.y = 0; float r = o.radius + 0.42f, d2 = lengthSquared(away);
        if (d2 < r * r && d2 > 1e-6f) { hit = &o; n = away / std::sqrt(d2); depth = r - std::sqrt(d2); }
    });
    if (!hit) return;
    state.position += n * depth; float vn = dot(state.velocity, n); if (vn >= 0) return;
    state.velocity -= n * (vn * 1.45f); state.velocity *= lerp(lerp(0.92f, 0.5f, clamp(-vn / 12, 0, 1)), 1, handling.toughness);
    if (vn < -2) { state.stun = 0.6f * (1 - handling.toughness * 0.5f); events.push_back({hit->kind == Kind::tree ? Event::hitTree : Event::hitRock, -vn}); loseCombo(); }
}
void Racer::collectFish() {
    V3 p = mouth(); std::vector<int> got; auto has = [](const std::vector<int> &a, int i) { return std::find(a.begin(), a.end(), i) != a.end(); };
    course.forFish(p.z, [&](int i, V3 f) { if (!collected[i] && lengthSquared(p - f) < 2.25f) got.push_back(i); });
    // The magnet lifts fish off the snow; each one then flies in, even if the magnet runs out first.
    if (state.magnet > 0) for (float ahead : {0.f, 8.f}) course.forFish(p.z - ahead, [&](int i, V3 f) {
        if (!collected[i] && lengthSquared(p - f) < 144 && std::none_of(pulled.begin(), pulled.end(), [&](auto &q) { return q.fish == i; })) pulled.push_back({i});
    });
    for (auto &q : pulled) q.progress += dt / 0.5f;
    for (auto &q : pulled) if (q.progress >= 1 && !has(got, q.fish)) got.push_back(q.fish);
    for (int i : got) if (!collected[i]) { collected[i] = 1; state.fishCount++; events.push_back({Event::fish, 0, i}); }
    pulled.erase(std::remove_if(pulled.begin(), pulled.end(), [&](auto &q) { return collected[q.fish]; }), pulled.end());
}
/// Where a fish on its way to the racer is now: slow to lift off, then faster and faster.
V3 Racer::position(const Pulled &q) const { float k = clamp(q.progress, 0, 1); return lerp(course.fish[q.fish], mouth(), k * k) + V3{0, 2.2f * k * (1 - k), 0}; }

// MARK: Autopilot

int Autopilot::laneAt(float d, const Course &c) const {
    for (size_t i = 0; i < c.spec.branches.size(); i++) { auto &b = c.spec.branches[i]; if (int(b.style) == route && d > b.start && d < b.end - 1) return int(i) + 1; }
    return 0;
}
Input Autopilot::input(const RacerState &s, const Course &c, const std::vector<uint8_t> &collected) const {
    float speed = s.speed(), look = max(9.f, speed * 0.85f), d = s.distance() + look, target = c.lane(laneAt(d, c), d)->x + offset, best = INFINITY;
    for (float off = 8; off <= look + 8; off += 8) c.forFish(s.position.z - off, [&](int i, V3 f) {
        float ahead = s.position.z - f.z;
        if (offset == 0 && !collected[i] && ahead > 5 && ahead < best && fabs(f.x - s.position.x) < ahead * 0.7f && (c.spec.branches.empty() || c.nearestLane(f.x, -f.z).index == laneAt(-f.z, c))) { best = ahead; target = f.x; }
    });
    float reach = min(best, look);
    if (takesTunnel) for (auto &t : c.spec.tunnels) if (s.distance() > t.start - 60 && s.distance() < t.end) {
        if (auto p = c.tunnelPath(max(d, t.start + 1))) { target = p->x; reach = max(look, t.start + 1 - s.distance()); }
        break;
    }
    // Pits come first: line up with the bridge, or pass on the roomier side.
    for (auto &p : c.pits) if (p.lane == laneAt(p.d, c) && s.distance() < p.end() + 2 && s.distance() > p.d - 75) {
        float along = clamp(d, p.d - 2, p.end() + 2), u = p.bridged ? p.bridgeU : (p.u > 0 ? -1 : 1) * (c.lane(p.lane, p.d)->half * 0.5f + max(0.f, p.width / 2 - fabs(p.u)) * 0.5f);
        target = c.lane(p.lane, along)->x + u; reach = max(4.f, along - s.distance()); break;
    }
    float steerTo = std::atan2(target - s.position.x, reach);
    for (float off = 0; off <= look + 8; off += 8) c.forObstacles(s.position.z - off, [&](const Obstacle &o) {
        float ahead = s.position.z - o.position.z; if (!(ahead > 0 && ahead < look + 6)) return;
        float miss = o.position.x - (s.position.x + std::tan(clamp(steerTo, -1, 1)) * ahead), need = o.radius + 1.7f;
        if (fabs(miss) < need) steerTo = std::atan2(o.position.x + (miss > 0 ? -need : need) * 1.25f - s.position.x, ahead);
    });
    float moving = speed > 2 ? std::atan2(s.velocity.x, -s.velocity.z) : s.heading;
    Input out; out.steer = clamp(wrapAngle(steerTo - moving) * 2.8f, -1, 1); out.paddle = speed < 9;
    // Show off on the big jumps.
    if (s.airborne && s.trick == Flick::none && s.combo == 0 && s.airTime > 0.15f && s.airTime < 0.3f && s.velocity.y > -1.5f && speed > 17) out.flick = Flick(int(s.distance()) % 5);
    return out;
}

// MARK: Ghosts

static uint32_t bits(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }
static float value(uint32_t u) { float f; memcpy(&f, &u, 4); return f; }

Snapshot::Snapshot(const RacerState &s) : position(s.position), velocity(s.velocity), heading(s.heading), steer(s.steer), charge(s.charge), slip(s.slip), airTime(s.airTime), trickProgress(s.trickProgress),
    trick(s.trick), airborne(s.airborne), braking(s.braking), paddling(s.paddling), charging(s.charging), boosting(s.boost > 0) {}
Snapshot::Snapshot(const uint32_t *w) {
    float f[12]; for (int i = 0; i < 12; i++) f[i] = value(w[i]);
    position = {f[0], f[1], f[2]}; velocity = {f[3], f[4], f[5]}; heading = f[6]; steer = f[7]; charge = f[8]; slip = f[9]; airTime = f[10]; trickProgress = f[11];
    airborne = w[12] & 1; braking = w[12] & 2; paddling = w[12] & 4; charging = w[12] & 8; boosting = w[12] & 16; int t = int(w[12] >> 8 & 0xff) - 1; trick = t <= 4 ? Flick(t) : Flick::none;
}
void Snapshot::pack(std::vector<uint32_t> &o) const {
    for (float f : {position.x, position.y, position.z, velocity.x, velocity.y, velocity.z, heading, steer, charge, slip, airTime, trickProgress}) o.push_back(bits(f));
    o.push_back(uint32_t(airborne) | braking << 1 | paddling << 2 | charging << 3 | boosting << 4 | uint32_t(int(trick) + 1) << 8);
}
RacerState Snapshot::state(const Snapshot &b, float t, const Course &c) const {
    RacerState s; float k = distance(position, b.position) < 5 ? t : 0;      // a jump that big is a respawn, not movement
    s.position = lerp(position, b.position, k); s.velocity = lerp(velocity, b.velocity, k); s.heading = wrapAngle(heading + wrapAngle(b.heading - heading) * k);
    s.steer = lerp(steer, b.steer, k); s.charge = lerp(charge, b.charge, k); s.slip = lerp(slip, b.slip, k);
    s.airborne = airborne; s.airTime = airTime; s.braking = braking; s.paddling = paddling; s.charging = charging; s.boost = boosting ? 1 : 0;
    s.trick = trick; s.trickProgress = trick == b.trick && b.trickProgress > trickProgress ? lerp(trickProgress, b.trickProgress, k) : trickProgress;
    if (auto w = c.tubeWall(s.position); w && w->depth < 0.16f && (w->depth > -0.35f || airborne)) { s.tubed = true; s.normal = w->normal; }
    else s.normal = c.ground(s.position.x, s.position.z, s.position.y).normal;
    return s;
}
std::optional<RacerState> GhostRun::at(float t, const Course &c) const {
    float f = max(0.f, t) * rate; size_t i = size_t(f); if (i + 1 >= samples.size()) return {};
    return samples[i].state(samples[i + 1], f - float(i), c);
}
std::vector<uint32_t> GhostRun::data() const {
    std::vector<uint32_t> o{0x31474253, uint32_t(character), bits(time), uint32_t(samples.size())}; for (auto &s : samples) s.pack(o); return o;
}
std::optional<GhostRun> GhostRun::read(const uint32_t *w, size_t n) {
    if (n < 4 || w[0] != 0x31474253 || w[1] > 2 || w[3] < 2 || w[3] > 1u << 20 || n != 4 + size_t(w[3]) * Snapshot::words) return {};
    GhostRun g{int(w[1])}; g.time = value(w[2]); if (!(std::isfinite(g.time) && g.time > 0)) return {};
    for (uint32_t i = 0; i < w[3]; i++) {
        const uint32_t *s = w + 4 + i * Snapshot::words; for (int k = 0; k < 12; k++) if (!(fabs(value(s[k])) < 100000)) return {};
        g.samples.emplace_back(s);
    }
    return g;
}
