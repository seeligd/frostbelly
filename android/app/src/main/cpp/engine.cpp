#include <android/asset_manager_jni.h>
#include <android/native_window_jni.h>
#include <condition_variable>
#include <deque>
#include <functional>
#include <jni.h>
#include <pthread.h>
#include <sys/resource.h>
#include <thread>
#include "game.h"
#include "renderer.h"

// Runs the game on its own thread. The interface only posts commands here and reads a copy of what to show, so neither ever waits for the other.

using Clock = std::chrono::steady_clock;
static float since(Clock::time_point t) { return std::chrono::duration<float>(Clock::now() - t).count(); }

class Engine {
    struct Loaded { std::unique_ptr<Course> course; std::unique_ptr<World> world; };
    AAssetManager *assets; std::string folder; std::vector<CourseSpec> specs; std::unique_ptr<Gpu> gpu; std::unique_ptr<Renderer> renderer; Loaded now; std::unique_ptr<Game> game; Audio audio; Controls controls; Store store;
    std::mutex lock; std::condition_variable wake, finished; std::deque<std::function<void()>> jobs; uint64_t posted = 0, done = 0; bool active = false, loading = false, autopilot = false; float skip = 0; int who = 0; View view = View::behind; std::string wanted; float period = 1.f / 60, owed = 0, fps = 0;
    std::mutex shown; std::vector<float> hud = {-1}, outline, result; std::string message; int messages = 0, worlds = 0, paddleCue = 0; float haptic = 0;

    void loop() {
        pthread_setname_np(pthread_self(), "Game"); setpriority(PRIO_PROCESS, 0, -8); auto t = Clock::now(); gpu = std::make_unique<Gpu>(folder + "/.."); renderer = std::make_unique<Renderer>(*gpu, assets); gpu->saveCache(); note("Graphics ready in %.2f s", since(t));
        auto last = Clock::now(); bool resting = true;
        for (;;) {
            std::deque<std::function<void()>> todo; {
                std::unique_lock l(lock); bool idle = !active || !game || !renderer->ready(); if (idle) { resting = true; wake.wait(l, [&] { return !jobs.empty(); }); } todo.swap(jobs);
            }
            for (auto &j : todo) j(); if (!todo.empty()) { std::lock_guard l(lock); done += todo.size(); finished.notify_all(); }
            if (!active || !game || !renderer->ready()) continue;
            auto time = Clock::now(); float dt = std::chrono::duration<float>(time - last).count(); last = time; if (resting) { dt = period; owed = 0; resting = false; } else { fps += (1 / std::max(dt, 0.001f) - fps) * 0.05f; dt = steady(dt); }
            if (skip > 0) { game->warp(skip); skip = 0; }
            auto &scene = game->frame(dt); if (renderer->draw(*now.world, scene)) game->drawn(); audio.tend(); publish();
        }
    }
    /// Frames appear at whole refreshes, whatever moment this thread happened to wake up at, so motion is stepped the same way.
    float steady(float dt) {
        owed += dt; float n = std::round(owed / period); if (n < 1) n = 1; if (std::fabs(owed - n * period) > period * 1.5f || n > 6) { owed = 0; return dt; } owed -= n * period; return n * period;
    }
    void publish() {
        auto &g = *game; auto &h = g.hud; std::lock_guard l(shown);
        hud = {float(g.phase), h.time, float(h.fish), float(h.speed), float(h.count), h.canPaddle ? 1.f : 0.f, h.boost, h.superJump, h.magnet, h.place.x, h.place.y, h.ghost ? 1.f : 0.f, h.ghost ? h.ghost->x : 0, h.ghost ? h.ghost->y : 0,
               0, 0, loading ? 1.f : 0.f, h.progress, g.best, float(now.course->fish.size()), renderer->scale, renderer->gpuTime, fps, float(index(now.course->spec.id)), float(g.character), float(worlds)};
        hud.resize(32); hud.push_back(float(h.trail.size())); for (auto &p : h.trail) { hud.push_back(p.x); hud.push_back(p.y); }
        if (g.messages != messages || message != g.message) { messages = g.messages; message = g.message; } haptic = std::max(haptic, g.haptic); g.haptic = 0; if (g.paddleCue) { paddleCue = g.paddleCue; g.paddleCue = 0; }
        if (g.phase == Phase::finished) { auto &r = g.result; result = {r.time, float(r.fish), float(r.tricks), r.best, r.isBest ? 1.f : 0.f}; for (auto &row : r.board) for (float v : {float(row.rank), row.run.time, float(row.run.racer), row.isThis ? 1.f : 0.f}) result.push_back(v); }
    }
    int index(const std::string &id) const { for (size_t i = 0; i < specs.size(); i++) if (specs[i].id == id) return int(i); return 0; }
    /// The course seen from above, for the route map.
    static std::vector<float> plan(const Course &c) {
        auto f = c.lane(0, c.length()).value_or(Lane{0, 8}); std::vector<float> o{c.length(), f.x, f.half, float(c.spec.branches.size() + 1)};
        for (int i = 0; i <= int(c.spec.branches.size()); i++) { o.push_back(i ? float(c.spec.branches[size_t(i) - 1].style) : -1); size_t n = o.size(); o.push_back(0); for (float d = 0; d <= c.length(); d += 4) if (auto l = c.lane(i, d)) { for (float v : {d, l->x, l->half}) o.push_back(v); o[n]++; } }
        return o;
    }
    void swap(Loaded next) {
        renderer->idle(); game.reset(); now.world.reset(); now = std::move(next); renderer->remakeTrail(); renderer->scale = 1; game = std::make_unique<Game>(*now.course, renderer->models.rigs, controls, audio, store, who); game->autopilot = autopilot; game->view = view; loading = false;
        if (autopilot) game->start(false); { std::lock_guard l(shown); outline = plan(*now.course); worlds++; } if (wanted != now.course->spec.id) load(wanted);
    }
public:
    Engine(AAssetManager *a, std::string f) : assets(a), folder(std::move(f)) { store.folder = folder; auto file = asset(assets, "courses.bin"); Reader r(file.data(), file.size()); specs = CourseSpec::read(r); std::thread([this] { loop(); }).detach(); }
    const std::vector<CourseSpec> &courses() const { return specs; }
    void post(std::function<void()> job, bool wait = false) { std::unique_lock l(lock); jobs.push_back(std::move(job)); uint64_t mine = ++posted; wake.notify_all(); if (wait) finished.wait(l, [&] { return done >= mine; }); }

    /// Builds a course on another thread. The current one keeps running until it is ready.
    void load(const std::string &id) {
        wanted = id; if (loading || (now.course && now.course->spec.id == id)) return; loading = true; auto spec = specs[size_t(index(id))];
        std::thread([this, spec] {
            pthread_setname_np(pthread_self(), "Loader"); auto t = Clock::now(); auto l = std::make_shared<Loaded>(); l->course = std::make_unique<Course>(spec); float built = since(t); l->world = std::make_unique<World>(*renderer, assets, *l->course); note("%s ready in %.2f s, the slope took %.2f", spec.name.c_str(), since(t), built); post([this, l] { swap(std::move(*l)); });
        }).detach();
    }
    void window(ANativeWindow *w, float hz) { post([=, this] { if (!w) { renderer->detach(); return; } ANativeWindow_setFrameRate(w, hz, ANATIVEWINDOW_FRAME_RATE_COMPATIBILITY_DEFAULT); renderer->attach(w); ANativeWindow_release(w); }, w == nullptr); }
    enum Act { front, away, choose, start, countdown, pause, resume, quit, rejoin, look, zoom, letGo, flick, hop, demo, rate, see };
    void act(int op, float a, float b, float c) {
        post([=, this] {
            switch (op) {
                case rate: if (a > 1) { period = 1 / a; renderer->budget = 1000 / a; } return;
                case front: active = true; audio.start(); return; case away: active = false; audio.stop(); if (game) { game->pause(); publish(); } return;
                case see: view = View(int(clamp(a, 0, 2))); if (game) game->see(view); return;
                case choose: who = int(clamp(a, 0, 2)); if (game) game->character = who; return; case flick: controls.flick = Flick(int(a)); return; case hop: controls.hop = 0.05f; controls.looseHop = a > 0; return; case demo: autopilot = true; skip = a; if (game) { game->autopilot = true; game->start(false); } return; default: break;
            }
            if (!game) return;
            switch (op) {
                case start: game->start(a > 0); break; case countdown: game->beginCountdown(); break; case pause: game->pause(); break; case resume: game->resume(); break; case quit: game->quit(); break; case rejoin: game->returnToRun(); break;
                case look: game->look(a, b, c); break; case zoom: game->zoom(a); break; case letGo: game->endLook(); break; default: break;
            }
        });
    }
    void control(int held, float steer, float tilt, float stick, float sensitivity, bool tilting) { post([=, this] { controls.held = held; controls.steer = steer; controls.tilt = tilt; controls.stick = stick; controls.sensitivity = sensitivity; controls.tilting = tilting; }); }
    /// Copies the latest display values. 14 is the message number and 15 a buzz to play.
    void poll(JNIEnv *e, jfloatArray out) { std::lock_guard l(shown); if (hud.size() > 15) { hud[14] = message.empty() ? 0 : float(messages); hud[15] = haptic; haptic = 0; } if (hud.size() > 26) { hud[26] = float(paddleCue); paddleCue = 0; } e->SetFloatArrayRegion(out, 0, jsize(std::min<size_t>(hud.size(), size_t(e->GetArrayLength(out)))), hud.data()); }
    std::string text() { std::lock_guard l(shown); return message; }
    std::vector<float> copy(bool map) { std::lock_guard l(shown); return map ? outline : result; }
};

static Engine *engine;
static std::string text(JNIEnv *e, jstring s) { const char *c = e->GetStringUTFChars(s, nullptr); std::string o = c; e->ReleaseStringUTFChars(s, c); return o; }
static jfloatArray floats(JNIEnv *e, const std::vector<float> &v) { auto a = e->NewFloatArray(jsize(v.size())); e->SetFloatArrayRegion(a, 0, jsize(v.size()), v.data()); return a; }
#define NATIVE(type, name) extern "C" JNIEXPORT type JNICALL Java_net_dseelig_snowbelly_Native_##name

NATIVE(void, open)(JNIEnv *e, jobject, jobject assets, jstring folder) { if (!engine) engine = new Engine(AAssetManager_fromJava(e, e->NewGlobalRef(assets)), text(e, folder)); }
NATIVE(void, window)(JNIEnv *e, jobject, jobject surface, jfloat hz) { engine->window(surface ? ANativeWindow_fromSurface(e, surface) : nullptr, hz); }
NATIVE(void, load)(JNIEnv *e, jobject, jstring id) { auto s = text(e, id); engine->post([s] { engine->load(s); }); }
NATIVE(void, act)(JNIEnv *, jobject, jint op, jfloat a, jfloat b, jfloat c) { engine->act(op, a, b, c); }
NATIVE(void, control)(JNIEnv *, jobject, jint held, jfloat steer, jfloat tilt, jfloat stick, jfloat sensitivity, jboolean tilting) { engine->control(held, steer, tilt, stick, sensitivity, tilting); }
NATIVE(void, poll)(JNIEnv *e, jobject, jfloatArray out) { engine->poll(e, out); }
NATIVE(jstring, message)(JNIEnv *e, jobject) { return e->NewStringUTF(engine->text().c_str()); }
NATIVE(jfloatArray, map)(JNIEnv *e, jobject) { return floats(e, engine->copy(true)); }
NATIVE(jfloatArray, result)(JNIEnv *e, jobject) { return floats(e, engine->copy(false)); }
NATIVE(jobjectArray, courses)(JNIEnv *e, jobject) {
    auto &c = engine->courses(); auto a = e->NewObjectArray(jsize(c.size() * 3), e->FindClass("java/lang/String"), nullptr); int i = 0; for (auto &s : c) for (auto *t : {&s.id, &s.name, &s.level}) e->SetObjectArrayElement(a, i++, e->NewStringUTF(t->c_str())); return a;
}
