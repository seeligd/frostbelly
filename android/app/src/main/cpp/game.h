#pragma once
#include <mutex>
#include "audio.h"
#include "scene.h"

/// Where a race is seen from. The camera button steps through them in this order.
enum class View { behind, high, eyes };
enum class Phase { title, tutorial, countdown, racing, paused, finished };

/// Tilt, touch, keys and game controllers. Written by the UI thread, merged here into one `Input`.
struct Controls {
    enum Held { jump = 1, brake = 2, paddle = 4, left = 8, right = 16, up = 32, down = 64, space = 128, spinLeft = 256, spinRight = 512 };
    float steer = 0, tilt = 0, stick = 0, sensitivity = 1; int held = 0; bool tilting = false;
    Flick flick = Flick::none; float hop = 0; bool looseHop = false;       // a tap that slid a little: only a trick, never a hop
    void recenter() { neutral = clamp(tilt, -0.25f, 0.25f); steer = 0; held = 0; }
    Input poll(bool airborne, float dt);
private:
    float neutral = 0, keySteer = 0; Flick heldTrick = Flick::none;
};

struct Run { float time; int racer; int hundredths() const { return int(std::lround(time * 100)); } };
struct Row { int rank; Run run; bool isThis; };
/// The fastest runs with the new one among them; when it is not among the first five it takes the last row, with its real rank.
std::vector<Row> leaderboard(std::vector<Run> earlier, Run run);

/// Best runs and ghosts, kept in the app's private folder.
struct Store {
    std::string folder;
    std::vector<Run> runs(const std::string &course) const; void save(std::vector<Run>, const std::string &course) const;
    std::optional<GhostRun> ghost(const std::string &course) const; void save(const GhostRun &, const std::string &course) const;
};

class Game {
public:
    struct HUD { float time = 0; int fish = 0, speed = 0; float progress = 0; int count = 3; bool canPaddle = true; float boost = 0, superJump = 0, magnet = 0; V2 place; std::optional<V2> ghost; std::vector<V2> trail; };
    struct Result { float time = 0; int fish = 0, tricks = 0; float best = -1; bool isBest = false; std::vector<Row> board; };

    const Course &course; Phase phase = Phase::title; HUD hud; Result result; std::string message; int messages = 0, character = 0; float haptic = 0; PaddleFeel paddleFeel; int paddleCue = 0; bool autopilot = false; View view = View::behind;
    float best = -1;

    Game(const Course &, const std::vector<Rig> &, Controls &, Audio &, Store &, int character);
    void start(bool tutorial); void beginCountdown(); void pause(); void resume(); void quit(); void returnToRun();
    void look(float dx, float dy, float dt); void zoom(float k); void see(View); void endLook() { orbit.held = false; }
    /// Developer captures: runs the race ahead without drawing it.
    void warp(float seconds) { for (float t = 0; t < seconds; t += 1.f / 60) frame(1.f / 60); }
    const SceneFrame &frame(float dt);
    void drawn() { scene.resetTrail = false; }
private:
    struct { float turn = 0, lift = 0.2f, zoom = 1, follow = 1, rest = 0, spin = 0; bool held = false, moved = false; } orbit;
    const std::vector<Rig> &rigs; Controls &controls; Audio &audio; Store &store; std::optional<Racer> racer; RacerState previous; SceneFrame scene; Particles particles;
    float accumulator = 0, countdown = 3, clock = 0, finishClock = 0, wide = 0, shake = 0, fov = 1.05f, runClock = 0, hudClock = 0, messageClock = 0;
    V3 cameraPos, cameraDir{0, 0, -1}; bool cameraReady = false; bool tubed = false; float roll = 0;       // whether the racer went into the last tube, or over it
    Puppet puppet, ghostPuppet; std::optional<GhostRun> ghost; GhostRun recording{0}; Flick lastTrick = Flick::none; std::optional<V3> lastTrail; int route = 0; std::optional<V2> ghostPlace;

    void reset(); void finish(); void say(std::string s) { message = std::move(s); messageClock = 0.75f; messages++; } void buzz(float k) { haptic = std::max(haptic, k); }
    RacerState interpolated(float t) const; void handleEvents(); void placeGhost(const RacerState &, float dt); void effects(const RacerState &, float dt); void moveCamera(const RacerState &, float dt); void updateHUD(const RacerState &, float dt);
};
