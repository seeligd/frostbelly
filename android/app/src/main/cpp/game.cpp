#include "game.h"
#include <cstdio>
#include <unistd.h>

using std::sin; using std::cos; using std::max; using std::min; using std::fabs;

// MARK: Input

Input Controls::poll(bool airborne, float dt) {
    auto on = [&](int k) { return (held & k) != 0; }; Input o;
    o.brake = on(brake) || on(down); o.paddle = on(paddle) || on(up); if (looseHop && !airborne) hop = 0; looseHop = false; hop = max(0.f, hop - dt); o.jump = on(jump) || on(space) || hop > 0;
    if (tilting) { float v = (tilt - neutral) / 0.46f * sensitivity, m = clamp((fabs(v) - 0.05f) / 0.95f, 0, 1); o.steer = (v < 0 ? -1 : 1) * std::pow(m, 1.25f); }
    else o.steer = clamp(steer * sensitivity, -1, 1);
    // Ramp digital keys so short taps make small corrections.
    float want = float(on(right)) - float(on(left)), rate = dt * (want == 0 ? 9 : 5); keySteer += clamp(want - keySteer, -rate, rate); if (fabs(keySteer) > 0.01f) o.steer = keySteer;
    if (fabs(stick) > 0.08f) o.steer = clamp(stick, -1, 1);
    Flick key = on(spinLeft) ? Flick::left : on(spinRight) ? Flick::right : on(up) ? Flick::up : on(down) ? Flick::down : Flick::none;
    if (key != heldTrick) { heldTrick = key; if (key != Flick::none && airborne) flick = key; }
    o.flick = flick; flick = Flick::none; return o;
}

// MARK: Results

std::vector<Row> leaderboard(std::vector<Run> earlier, Run run) {
    std::stable_sort(earlier.begin(), earlier.end(), [](auto &a, auto &b) { return a.time < b.time; });
    size_t at = 0; while (at < earlier.size() && !(run.time < earlier[at].time)) at++;
    earlier.insert(earlier.begin() + long(at), run); std::vector<Row> rows;
    for (size_t i = 0; i < earlier.size(); i++) if (at < 5 ? i < 5 : i < 4 || i == at) rows.push_back({int(i) + 1, earlier[i], i == at});
    return rows;
}
/// Written beside the old file, then swapped in, so a crash can never leave half a file.
static void replace(const std::string &path, const void *data, size_t size) {
    std::string temp = path + ".new"; FILE *f = fopen(temp.c_str(), "wb"); if (!f) return;
    bool ok = fwrite(data, 1, size, f) == size && fflush(f) == 0 && fsync(fileno(f)) == 0; ok = fclose(f) == 0 && ok; if (ok) rename(temp.c_str(), path.c_str()); else remove(temp.c_str());
}
std::vector<Run> Store::runs(const std::string &c) const {
    std::vector<Run> o; if (FILE *f = fopen((folder + "/" + c + ".runs").c_str(), "r")) { Run r{}; while (fscanf(f, "%f %d", &r.time, &r.racer) == 2) if (r.time > 0 && std::isfinite(r.time)) o.push_back(r); fclose(f); }
    return o;
}
void Store::save(std::vector<Run> runs, const std::string &c) const {
    std::stable_sort(runs.begin(), runs.end(), [](auto &a, auto &b) { return a.time < b.time; }); std::string s; char line[64];
    for (size_t i = 0; i < runs.size() && i < 20; i++) { snprintf(line, sizeof line, "%.4f %d\n", runs[i].time, runs[i].racer); s += line; }
    replace(folder + "/" + c + ".runs", s.data(), s.size());
}
std::optional<GhostRun> Store::ghost(const std::string &c) const {
    FILE *f = fopen((folder + "/" + c + ".ghost").c_str(), "rb"); if (!f) return {};
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f); if (n <= 0 || n % 4 || n > 64 << 20) { fclose(f); return {}; }
    std::vector<uint32_t> w(size_t(n) / 4); size_t got = fread(w.data(), 4, w.size(), f); fclose(f); return got == w.size() ? GhostRun::read(w.data(), w.size()) : std::nullopt;
}
void Store::save(const GhostRun &g, const std::string &c) const { auto d = g.data(); replace(folder + "/" + c + ".ghost", d.data(), d.size() * 4); }

// MARK: Flow

static const char *trickName(int who, Flick f) {
    static const char *own[] = {"Barrel roll", "Yuzu toss", "Helicopter"};
    switch (f) { case Flick::up: return "Front flip"; case Flick::down: return "Backflip"; case Flick::left: return "Left spin"; case Flick::right: return "Right spin"; case Flick::signature: return own[who]; default: return "Trick"; }
}

Game::Game(const Course &c, const std::vector<Rig> &r, Controls &k, Audio &a, Store &s, int who) : course(c), character(who), rigs(r), controls(k), audio(a), store(s) {
    racer.emplace(course, handlingOf(Who(who))); previous = racer->state; ghost = store.ghost(c.spec.recordKey); for (auto &x : store.runs(c.spec.recordKey)) if (best < 0 || x.time < best) best = x.time;
}
void Game::start(bool tutorial) { reset(); if (tutorial && !autopilot) phase = Phase::tutorial; else beginCountdown(); }
void Game::beginCountdown() { countdown = 3.2f; phase = Phase::countdown; controls.recenter(); }
void Game::look(float dx, float dy, float dt) {
    orbit.held = orbit.moved = true; orbit.rest = 0; orbit.turn -= dx * 0.0075f; orbit.lift = clamp(orbit.lift + dy * 0.005f, 0.05f, 1.10f);
    if (dt > 0) orbit.spin = lerp(orbit.spin, clamp(-dx * 0.0075f / dt, -4, 4), 0.4f);
}
void Game::zoom(float k) { orbit.held = orbit.moved = true; orbit.rest = 0; orbit.spin = 0; orbit.zoom = clamp(orbit.zoom / max(0.2f, k), 0.6f, 5); }
/// Cuts to and from first person, rather than flying through the racer.
void Game::see(View v) { if (v != view && (v == View::eyes || view == View::eyes)) cameraReady = false; view = v; }
void Game::pause() { if (phase == Phase::racing || phase == Phase::countdown) phase = Phase::paused; }
void Game::resume() { if (phase == Phase::paused) phase = racer->state.elapsed > 0 ? Phase::racing : Phase::countdown; }
void Game::quit() { reset(); phase = Phase::title; }
void Game::returnToRun() { racer->respawn(); lastTrail.reset(); resume(); }
void Game::reset() {
    racer.emplace(course, handlingOf(Who(character))); previous = racer->state; recording = GhostRun(character); runClock = 0; puppet = {}; ghostPuppet = {};
    accumulator = 0; result = {}; message.clear(); finishClock = 0; route = 0; scene.resetTrail = true; lastTrail.reset(); cameraReady = false; hud = {}; shake = 0; paddleFeel = {}; paddleCue = 0;
}

const SceneFrame &Game::frame(float raw) {
    float dt = min(raw, 0.1f);
    if (phase == Phase::paused) { scene.stamps.clear(); audio.update(0, 0, 0, true); return scene; }
    clock += dt; if (phase != Phase::racing) controls.flick = Flick::none;
    if (phase == Phase::countdown) {
        countdown -= dt; int n = int(std::ceil(countdown));
        if (n != hud.count) { hud.count = max(0, n); audio.play(n > 0 ? Audio::tick : Audio::go); }
        if (countdown <= 0) phase = Phase::racing;
    }
    if (phase == Phase::title && racer->state.finished && finishClock > 3) reset();
    if (phase != Phase::countdown && phase != Phase::tutorial) {
        accumulator += dt; Autopilot pilot;
        Input control = phase == Phase::title || autopilot ? pilot.input(racer->state, course, racer->collected) : controls.poll(racer->state.airborne, dt);
        // A finger already down at the start feels it as the race begins.
        bool held = phase == Phase::racing && !autopilot && control.paddle && !racer->state.finished; if (int cue = paddleFeel.update(held, racer->state.speed(), racer->state.airborne)) paddleCue = cue;
        while (accumulator >= Racer::dt) {
            previous = racer->state; racer->step(control); if (phase == Phase::racing) { recording.record(racer->state); runClock += Racer::dt; }
            accumulator -= Racer::dt; control.flick = Flick::none;
        }
    }
    handleEvents();
    if (racer->state.finished) finishClock += dt;
    if (phase == Phase::racing && racer->state.finished && finishClock > 1.4f) finish();

    RacerState s = interpolated(accumulator / Racer::dt);
    puppet.pose(scene.player, s, character, rigs[size_t(character)], dt, clock, course);
    placeGhost(s, dt); effects(s, dt); moveCamera(s, dt); updateHUD(s, dt);
    audio.update(phase == Phase::title ? s.speed() * 0.4f : s.speed(), fabs(s.slip), s.ice, s.airborne);
    scene.time = clock; scene.racer = s.position; scene.collected = racer->collected; scene.taken = racer->taken; scene.pulled.clear();
    for (auto &q : racer->pulled) scene.pulled.push_back({q.fish, V4(racer->position(q), q.progress)});
    scene.speed = phase == Phase::title ? 0 : min(1.4f, smoothstep(15, 34, s.speed()) + min(1.f, s.boost * 2) * 0.4f); scene.flash = max(0.f, scene.flash - dt * 2);
    return scene;
}
RacerState Game::interpolated(float t) const {
    RacerState s = racer->state; if (distance(previous.position, s.position) >= 3) return s;
    s.position = lerp(previous.position, s.position, t); s.heading = previous.heading + wrapAngle(s.heading - previous.heading) * t; return s;
}
void Game::finish() {
    float time = racer->state.elapsed; auto runs = store.runs(course.spec.recordKey); Run run{time, character}; bool first = best < 0, isBest = first || time < best;
    result = {time, racer->state.fishCount, racer->state.tricks, best, isBest, leaderboard(runs, run)};
    if (!autopilot) {
        runs.push_back(run); store.save(runs, course.spec.recordKey); if (isBest) best = time;
        if (!ghost || time < ghost->time) { recording.time = time; ghost = recording; store.save(recording, course.spec.recordKey); }
    }
    phase = Phase::finished;
}

// MARK: Reactions

void Game::handleEvents() {
    bool live = phase == Phase::racing; V3 v = racer->state.velocity, p = racer->state.position; auto sound = [&](Audio::Effect e, float volume = 1) { if (live) audio.play(e, volume); };
    for (auto &e : racer->events) switch (e.type) {
        case Event::jumped: particles.burst(p, v, 14 + int(e.amount * 16), 1.6f + e.amount); sound(Audio::jump); if (live) buzz(0.35f); break;
        case Event::landed:
            puppet.squash = min(1.f, e.amount / 9); shake = max(shake, min(0.5f, e.amount * 0.035f)); particles.burst(p, v, int(min(90.f, 14 + e.amount * 9)), 1.2f + e.amount * 0.32f);
            sound(Audio::land, min(1.f, 0.25f + e.amount / 10)); if (live) buzz(min(1.f, e.amount / 9)); break;
        case Event::hitTree: case Event::hitRock:
            shake = max(shake, min(1.f, e.amount * 0.08f)); puppet.spin = 1; particles.burst(p + V3{0, 0.6f, 0}, {}, 70, 3.5f); sound(Audio::crash); if (live) buzz(1); break;
        case Event::fish: { V3 f = course.fish[size_t(e.index)]; particles.sparkle(distance(f, p) < 2.5f ? f : p + V3{0, 0.5f, 0}, v); sound(Audio::fish); if (live) buzz(0.2f); break; }
        case Event::power: {
            auto &u = course.powerUps[size_t(e.index)]; particles.sparkle(u.position, v); particles.sparkle(u.position, v); sound(Audio::power);
            if (live) { buzz(0.5f); say(u.kind == 0 ? "Speed boost!" : u.kind == 1 ? "Super jump!" : "Fish magnet!"); } break;
        }
        case Event::tricked: lastTrick = Flick(e.index); sound(Audio::whoosh); break;
        case Event::landedTricks:
            particles.sparkle(p + V3{0, 0.5f, 0}, v); sound(Audio::power); if (live) { buzz(0.6f); say(e.index > 1 ? std::to_string(e.index) + "x combo boost!" : std::string(trickName(character, lastTrick)) + " boost!"); } break;
        case Event::noRoom: puppet.wobble = 1; if (live) buzz(0.2f); break;
        case Event::tumbled: shake = max(shake, 0.7f); puppet.spin = 1; particles.burst(p, v, 60, 3); sound(Audio::crash); if (live) { buzz(1); say("Oof!"); } break;
        case Event::comboLost: if (live) say("Combo lost!"); break;
        case Event::fell: particles.burst(p, v * 0.3f, 40, 2); sound(Audio::whoosh); if (live) { buzz(1); say("Whoops!"); } break;
        case Event::finished: sound(Audio::finish); if (live) say("Finish!"); break;
        case Event::respawned: lastTrail.reset(); cameraReady = false; break;
    }
    racer->events.clear();
}

/// The best run, faint when it would get in the way.
void Game::placeGhost(const RacerState &s, float dt) {
    ghostPlace.reset(); auto g = (phase == Phase::countdown || phase == Phase::racing) && ghost ? ghost->at(runClock, course) : std::nullopt; if (!g) { scene.ghost.reset(); return; }
    if (!scene.ghost) scene.ghost.emplace();
    ghostPuppet.pose(*scene.ghost, *g, ghost->character, rigs[size_t(ghost->character)], dt, clock + 1.7f, course); ghostPlace = V2{g->position.x, g->distance()};
    float gap = distance(g->position, s.position); if (gap <= 0.7f || distance(g->position + V3{0, 0.4f, 0}, cameraPos) <= 1.8f) { scene.ghost.reset(); return; }
    scene.ghost->ghost = gap < 2.5f ? 2 : gap < 4.5f ? 3 : 4;
}

void Game::effects(const RacerState &s, float dt) {
    auto &r = particles.random; scene.stamps.clear(); float slide = fabs(s.slip); V3 fwd = RacerState::direction(s.heading), up = s.tubed && !s.airborne ? s.normal : V3{0, 1, 0}; bool onWall = up.y < 0.7f; V3 side = onWall ? normalize(cross(V3{0, 0, -1}, up)) : V3{cos(s.heading), 0, sin(s.heading)};
    Surface under = course.ground(s.position.x, s.position.z, s.position.y); float gap = s.position.y - under.height;
    if (s.falling == 0 && (!s.airborne || gap < 0.09f)) {
        if (under.deck || onWall) lastTrail.reset();
        else {
            float step = lastTrail ? distance(*lastTrail, s.position) : 0;
            if (lastTrail && step < 4 && step > 0.0005f) { float deep = lerp(0.105f, 0.018f, s.ice), w = 0.27f + min(0.22f, slide * 0.03f); scene.stamps.push_back({{lastTrail->x, lastTrail->z, s.position.x, s.position.z}, {w, deep, deep * 0.55f, 0}}); }
            lastTrail = s.position;
        }
        float edge = fabs(s.steer) * smoothstep(6, 20, s.speed()), amount = (min(slide, 9.f) * 0.14f + edge * 0.75f + (s.braking ? 0.7f : 0.05f)) * min(1.f, s.speed() / 11) * lerp(1, 0.3f, s.ice);
        float n = amount * 340 * dt + r(0, 1), dir = s.steer > 0 ? -1 : 1;      // snow flies to the outside of the turn
        for (; n > 1; n -= 1) {
            float away = r(0.6f, 3.6f) * (0.4f + slide * 0.16f + edge * 0.35f), lift = r(0.9f, 4.4f) * (0.5f + slide * 0.09f + edge * 0.35f), off = r(0.1f, 0.38f), back = r(-0.3f, 0.5f), keep = r(0.4f, 0.75f), size = r(0.04f, 0.23f), life = r(0.4f, 1.05f);
            particles.emit(s.position + side * (dir * off) - fwd * back + up * 0.05f, s.velocity * keep + side * (dir * away) + up * lift, size, life, {1, 1, 1, r(0.25f, 0.75f)});
        }
    } else lastTrail.reset();
    if (s.boost > 0) for (float k : {-1.f, 1.f}) {      // a warm slipstream
        float x = r(-0.4f, 0.4f), y = r(-0.1f, 0.6f); particles.emit(s.position + cross(normalize(s.velocity + V3{0, 0, -0.01f}), up) * (k * 0.34f) - fwd * 0.6f + up * 0.35f, s.velocity * 0.25f + V3{x, y, 0}, r(0.05f, 0.10f), 0.35f, {4.5f, 1.9f, 0.4f, 0.8f});
    }
    particles.update(dt, scene.particles);
}

void Game::moveCamera(const RacerState &s, float dt) {
    V3 target, look, facing = RacerState::direction(s.heading), moving = s.speed() > 2 ? normalize(V3{s.velocity.x, 0, s.velocity.z} + facing * (s.tubed && s.normal.y < 0.7f ? 0 : 2)) : facing, above = s.tubed && !s.airborne ? s.normal : V3{0, 1, 0};
    // In a tube the camera tips a little with the racer. A sine, so that it never jumps on the way round.
    roll += ((s.tubed && !s.airborne ? s.normal.x * 0.30f : 0) - roll) * (1 - std::exp(-5 * dt));
    float stiffness = 7; bool title = phase == Phase::title, eyes = view == View::eyes && !title && !racer->state.finished, roofed = false;
    // Under a roof the high view comes down behind the racer.
    if (course.inTube(s.position)) tubed = s.tubed;
    for (float ahead : {-10.f, 0.f, 12.f}) if (ahead > 0 || tubed) if (auto t = course.tunnelPath(s.distance() + ahead)) roofed |= t->covered && fabs(s.position.x - t->x) < Tunnel::half + 6 && s.position.y < t->floor + Tunnel::headroom;
    float wantWide = view == View::high && !roofed ? 1 : 0; wide = cameraReady ? wide + (wantWide - wide) * (1 - std::exp(-3 * dt)) : wantWide;
    if (title) {
        // From behind, down the track, as in a race. Swings back there a few seconds after a look around.
        float slope = clamp(s.velocity.y / max(6.f, s.speed()), -0.65f, 0.2f);
        if (!orbit.held) { orbit.rest += dt; orbit.turn += orbit.spin * dt; orbit.spin *= std::exp(-3.5f * dt); if (orbit.rest > 4) orbit.moved = false; }
        float ease = cameraReady ? 1 - std::exp(-(orbit.moved ? 8 : 2.5f) * dt) : 1; orbit.follow += ((orbit.moved ? 0 : 1) - orbit.follow) * ease;
        if (!orbit.moved) { orbit.turn += wrapAngle(std::atan2(-moving.x, -moving.z) - orbit.turn) * ease; orbit.lift += (0.30f - slope * 0.75f - orbit.lift) * ease; orbit.zoom += (1 - orbit.zoom) * ease; }
        float a = orbit.turn, e = orbit.lift, r = lerp(5.2f, 7.2f, orbit.follow) * orbit.zoom * (1 + 3.2f * (1 - orbit.follow) * smoothstep(0.30f, 1.15f, e));
        target = s.position + V3{sin(a) * cos(e) * r, 0.75f + sin(e) * r, cos(a) * cos(e) * r};
        V3 round = s.position + V3{0, 0.42f, 0} + V3{sin(a) * sin(e), -cos(e), cos(a) * sin(e)} * (0.09f * r), ahead = s.position + moving * 7.5f + V3{0, slope * 6.2f - 2.5f, 0};
        look = lerp(round, ahead, orbit.follow); stiffness = orbit.held ? 22 : 9;      // aims low, so the racer sits above the buttons
    } else if (racer->state.finished) {
        float a = finishClock * 0.35f + 0.5f; target = s.position + V3{sin(a) * 4.6f, 1.5f, cos(a) * 4.6f}; look = s.position + V3{0, 0.55f, 0}; stiffness = 2.5f;
    } else if (eyes) {
        float slope = clamp(s.velocity.y / max(6.f, s.speed()), -0.65f, 0.35f); target = s.position + moving * 0.35f + above * 0.80f; look = target + moving * 10 + V3{0, slope * 8.5f - 0.6f, 0}; stiffness = 30;
    } else {
        float back = lerp(3.9f, 7.6f, wide) + lerp(1.2f, 2, wide) * smoothstep(8, 32, s.speed()), slope = clamp(s.velocity.y / max(6.f, s.speed()), -0.65f, 0.2f);
        target = s.position - moving * back + above * lerp(1.85f, 4.2f, wide) - V3{0, slope * back * 0.80f, 0}; look = s.position + moving * 7.5f + above * 0.65f + V3{0, slope * 6.2f, 0};
    }
    float want = title ? 0.86f : (eyes ? 1.08f : 0.98f) + 0.30f * smoothstep(8, 34, s.speed());
    if (!cameraReady) { cameraPos = target; cameraDir = normalize(look - target); fov = want; cameraReady = true; }
    else {
        // Follow in the racer's frame so the camera never lags behind at speed.
        cameraPos += s.velocity * (dt * (racer->state.finished && !title ? 0.6f : 1)); float k = 1 - std::exp(-stiffness * dt), ky = 1 - std::exp(-stiffness * 0.8f * dt);
        V3 d = target - cameraPos; cameraPos += V3{d.x * k, d.y * ky, d.z * k};
        cameraDir = normalize(lerp(cameraDir, normalize(look - cameraPos), 1 - std::exp(-10 * dt))); fov += (want - fov) * (1 - std::exp(-2.5f * dt));
    }
    // Inside the bobsled run the camera stays under the roof with the racer.
    if (auto t = course.tunnelPath(-cameraPos.z); (!title || orbit.follow > 0.5f) && t && t->covered && fabs(cameraPos.x - t->x) < 7) {
        float dx = cameraPos.x - t->x, side = s.position.x - t->x;
        if (tubed) { if (fabs(side) < Tunnel::half + 6) { cameraPos.x = clamp(cameraPos.x, t->x - 3, t->x + 3); cameraPos.y = min(cameraPos.y, t->floor + 4.2f); } }
        else if (t->onRun && fabs(dx) < 5.6f && cameraPos.y < t->floor + Tunnel::shell(dx) + 0.8f) {      // over it, or beside it, the camera stays out
            if (fabs(side) < Tunnel::half + 0.3f) cameraPos.y = t->floor + Tunnel::shell(dx) + 0.8f; else cameraPos.x = t->x + (side > 0 ? 5.6f : -5.6f);
        }
    }
    cameraPos.y = max(cameraPos.y, course.surface(cameraPos.x, cameraPos.z).height + (eyes ? 0.5f : 0.75f)); scene.hidesPlayer = view == View::eyes && !title && (eyes || distance(cameraPos, s.position + V3{0, 0.4f, 0}) < 1.8f); shake = max(0.f, shake - dt * 1.7f);
    scene.camera = cameraPos + V3{sin(clock * 71), sin(clock * 83 + 1), sin(clock * 67 + 2)} * (shake * shake * 0.35f);
    scene.forward = cameraDir; scene.roll = title ? 0 : puppet.lean * 0.16f + roll; scene.fov = fov;
}

void Game::updateHUD(const RacerState &s, float dt) {
    messageClock -= dt; if (!message.empty() && messageClock <= 0) message.clear();
    hudClock += dt; if (hudClock <= 1.f / 15 || phase == Phase::title) return; hudClock = 0;        // text does not need 120 updates a second
    V2 place{s.position.x, s.distance()}; auto &trail = hud.trail; while (!trail.empty() && trail.back().y > place.y) trail.pop_back();     // put back on the run after a fall
    if (trail.empty() || place.y - trail.back().y > 5) trail.push_back(place); if (trail.size() > 40) trail.erase(trail.begin(), trail.end() - 40);
    hud.time = s.elapsed; hud.fish = s.fishCount; hud.speed = int(s.speed() * 3.6f); hud.progress = clamp(s.distance() / course.length(), 0, 1); hud.canPaddle = !s.airborne && s.speed() < PaddleFeel::enough;
    hud.boost = s.boost; hud.superJump = s.superJump; hud.magnet = s.magnet; hud.place = place; hud.ghost = ghostPlace;
    // Name a side route once clearly on it, without talking over a trick or pickup.
    auto lane = course.nearestLane(s.position.x, s.distance()); auto main = course.lane(0, s.distance());
    if (lane.index == 0) route = 0;
    else if (lane.index != route && message.empty() && phase == Phase::racing && main && fabs(s.position.x - main->x) > main->half) { route = lane.index; auto &name = course.spec.branches[size_t(lane.index) - 1].name; if (!name.empty()) say(name); }
}
