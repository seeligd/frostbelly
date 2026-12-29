// Checks the C++ simulation against races recorded by the Swift one (see App/Export.swift). Runs on the Mac: scripts/android.sh test
#include <cstdio>
#include <future>
#include "../app/src/main/cpp/racer.h"

static std::vector<uint8_t> load(const std::string &path) {
    FILE *f = fopen(path.c_str(), "rb"); if (!f) { printf("missing %s\n", path.c_str()); exit(1); }
    std::vector<uint8_t> d; uint8_t b[65536]; for (size_t n; (n = fread(b, 1, sizeof b, f)) > 0;) d.insert(d.end(), b, b + n); fclose(f); return d;
}

static RacerState stateOf(Reader &r) {
    RacerState s; s.position = r.v3(); s.velocity = r.v3(); s.normal = r.v3();
    for (float *f : {&s.heading, &s.steer, &s.airTime, &s.charge, &s.stun, &s.slip, &s.ice, &s.elapsed, &s.boost, &s.superJump, &s.magnet, &s.trickProgress, &s.falling}) *f = r.f();
    s.airborne = r.i(); s.charging = r.i(); s.fishCount = r.i(); s.finished = r.i(); s.trick = Flick(r.i()); s.combo = r.i(); s.tricks = r.i(); s.tubed = r.i(); return s;
}

/// Returns a one-line report; `bad` counts anything a player could notice.
static std::string check(const CourseSpec &spec, const std::string &dir, int &bad) {
    auto file = load(dir + "/" + spec.id + ".ref"); Reader r(file.data(), file.size()); Course c(spec); char line[400]; std::string out;
    float height = 0, normal = 0, ice = 0, placed = 0; bad = 0;
    for (int n = r.i(); n > 0; n--) {
        float x = r.f(), z = r.f(), h = r.f(); V3 nn = r.v3(); float i = r.f(), p = r.f(); auto s = c.surface(x, z);
        height = std::max(height, std::fabs(s.height - h)); normal = std::max(normal, distance(s.normal, nn)); ice = std::max({ice, std::fabs(c.iciness(x, z) - i), std::fabs(c.powder(x, z) - p)});
    }
    int count = r.i(); if (count != int(c.obstacles.size())) { bad++; out += "obstacle count differs; "; }
    for (int i = 0; i < count; i++) {
        int look = r.i(); V3 p = r.v3(); r.f(); r.f(); r.f(); if (i >= int(c.obstacles.size())) continue;
        placed = std::max(placed, distance(p, c.obstacles[i].position)); if (look != int(c.obstacles[i].look)) { bad++; out += "look differs; "; break; }
    }
    if (!out.empty()) return spec.name + ": " + out;
    auto points = [&](size_t n, auto at) { if (r.i() != int(n)) { bad++; out += "item count differs; "; return; } for (size_t i = 0; i < n; i++) at(i); };
    points(c.fish.size(), [&](size_t i) { placed = std::max(placed, distance(r.v3(), c.fish[i])); });
    points(c.powerUps.size(), [&](size_t i) { if (r.i() != c.powerUps[i].kind) bad++; placed = std::max(placed, distance(r.v3(), c.powerUps[i].position)); });
    if (!out.empty()) return spec.name + ": " + out;
    if (height > 0.002f || normal > 0.002f || ice > 0.01f || placed > 0.003f) bad++;
    snprintf(line, sizeof line, "%-18s height %.5f  normal %.5f  ice %.4f  placed %.5f", spec.name.c_str(), height, normal, ice, placed); out = line;
    int racers = r.i(), routes[] = {-1, 1, 2};
    for (int k = 0; k < racers; k++) {
        r.i(); int events = r.i(), fish = r.i(), tricks = r.i(); float time = r.f(); r.list([](Reader &r) { return r.v3(); });
        Autopilot pilot{k == 2, routes[k]}; Racer racer(c, handlingOf(Who(k))); int seen = 0;
        while (!racer.state.finished && racer.state.elapsed < 240) {
            racer.step(pilot.input(racer.state, c, racer.collected)); seen += int(racer.events.size()); racer.events.clear();
        }
        // Rounding differs a little between compilers and a whole race amplifies it, so races only have to be alike.
        bool ok = racer.state.finished && std::fabs(racer.state.elapsed - time) < time * 0.15f; if (!ok) bad++;
        snprintf(line, sizeof line, "\n    racer %d: %.2f s (Swift %.2f)  events %d/%d  fish %d/%d  tricks %d/%d%s", k, racer.state.elapsed, time, seen, events, racer.state.fishCount, fish, racer.state.tricks, tricks, ok ? "" : "  <-- DIFFERENT"); out += line;
        // Half a second from the same moment leaves no room for that, so these have to agree.
        int moments = r.i(), same = 0; float away = 0;
        for (int m = 0; m < moments; m++) {
            Racer a(c, handlingOf(Who(k))); a.state = stateOf(r); RacerState from = a.state; int hold = r.i(); Flick flick = Flick(r.i()); float steer = r.f(); bool brake = r.i(), paddle = r.i(), jump = r.i();
            for (int i = 0; i < 60; i++) a.step({steer, brake, paddle, jump && i < hold, i == 3 ? flick : Flick::none});
            RacerState b = stateOf(r); int count = r.i(); auto &s = a.state; float gap = distance(s.position, b.position), turn = std::fabs(wrapAngle(s.heading - b.heading));
            bool match = gap < 0.02f && distance(s.velocity, b.velocity) < 0.08f && turn < 0.02f && std::fabs(s.boost - b.boost) < 0.01f && std::fabs(s.charge - b.charge) < 0.01f && s.trick == b.trick && s.combo == b.combo && s.tricks == b.tricks
                && s.fishCount == b.fishCount && s.airborne == b.airborne && int(a.events.size()) == count;
            if (match) { same++; away = std::max(away, gap); }
            else if (getenv("SHOW")) printf("  %s racer %d moment %d d=%.1f: apart %.3f m, speed %.2f/%.2f, heading %.3f/%.3f, boost %.2f/%.2f, trick %d/%d, combo %d/%d, tricks %d/%d, air %d/%d, events %d/%d, from air %d flick %d hold %d jump %d\n", spec.id.c_str(), k, m, from.distance(), gap, s.speed(), b.speed(), s.heading, b.heading, s.boost, b.boost,
                int(s.trick), int(b.trick), s.combo, b.combo, s.tricks, b.tricks, s.airborne, b.airborne, int(a.events.size()), count, from.airborne, int(flick), hold, jump);
        }
        if (same < moments * 0.985f) bad++;
        snprintf(line, sizeof line, "  moments alike %d/%d (within %.4f m)", same, moments, away); out += line;
    }
    return out;
}

int main(int, char **argv) {
    auto file = load(std::string(argv[1]) + "/courses.bin"); Reader r(file.data(), file.size()); auto specs = CourseSpec::read(r); int failed = 0;
    for (auto &s : specs) { int bad = 0; auto line = check(s, argv[2], bad); printf("%s %s\n", bad ? "FAIL" : "ok  ", line.c_str()); failed += bad; }

    // Ghost files survive a round trip, and damaged ones are refused.
    Course c(specs[0]); Racer racer(c, handlingOf(Who::walrus)); GhostRun g(2); Autopilot pilot;
    for (int i = 0; i < 2400; i++) { racer.step(pilot.input(racer.state, c, racer.collected)); g.record(racer.state); }
    g.time = racer.state.elapsed; auto d = g.data(); auto back = GhostRun::read(d.data(), d.size());
    bool good = back && back->data() == d && !GhostRun::read(d.data(), d.size() - 1) && !GhostRun::read(d.data(), 2); d[1] = 9; good = good && !GhostRun::read(d.data(), d.size());
    printf("%s ghosts\n", good ? "ok  " : "FAIL"); if (!good) failed++;
    printf(failed ? "%d problems\n" : "all good\n", failed); return failed ? 1 : 0;
}
