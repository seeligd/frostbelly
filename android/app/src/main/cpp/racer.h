#pragma once
#include "course.h"

/// How a character rides. 1 is neutral; every value multiplies the shared physics.
struct Handling { float pull = 1, drag = 1, paddle = 1, turn = 1, grip = 1, jump = 1, trickTime = 1, powder = 1, toughness = 0; };
enum class Who { penguin, capybara, walrus };
Handling handlingOf(Who);

/// A flick: up jumps when on the snow; in the air each direction is a trick. `signature` is each character's own move.
enum class Flick : int8_t { none = -1, up, down, left, right, signature };

/// When a held paddle button should be felt; see PaddleFeel.swift.
struct PaddleFeel {
    enum Cue { none, start, done }; bool working = false, spent = false;
    static constexpr float enough = 12 * 0.92f, again = 12 * 0.7f;
    Cue update(bool held, float speed, bool airborne) {
        if (!held) { working = spent = false; return none; }
        if (working) { if (speed < enough) return none; working = false; spent = true; return done; }
        if (airborne || speed >= (spent ? again : enough)) return none; working = true; return start;
    }
};
struct Input { float steer = 0; bool brake = false, paddle = false, jump = false; Flick flick = Flick::none; };

struct Event {
    enum Type { jumped, landed, hitTree, hitRock, fish, power, tricked, landedTricks, noRoom, tumbled, comboLost, fell, finished, respawned } type;
    float amount = 0; int index = 0;
};

/// Everything about a racer that a replay, ghost or remote player needs.
struct RacerState {
    V3 position, velocity; float heading = 0, steer = 0; V3 normal{0, 1, 0};
    bool airborne = false; float airTime = 0, charge = 0; bool charging = false, braking = false, paddling = false;
    float stun = 0, slip = 0, ice = 0, elapsed = 0; int fishCount = 0; bool finished = false;
    float boost = 0, superJump = 0, magnet = 0; Flick trick = Flick::none; float trickProgress = 0; int combo = 0, tricks = 0; float falling = 0; bool tubed = false;
    float speed() const { return length(velocity); }
    float distance() const { return -position.z; }
    static V3 direction(float h) { return {std::sin(h), 0, -std::cos(h)}; }
};

/// Fixed-step, renderer-independent simulation of one racer.
class Racer {
public:
    static constexpr float dt = 1.f / 120, paddleLimit = 12;
    struct Pulled { int fish; float progress = 0; };
    const Course &course; Handling handling; RacerState state;
    std::vector<uint8_t> collected, taken; std::vector<Event> events; std::vector<Pulled> pulled;

    Racer(const Course &, Handling);
    void step(const Input &);
    void respawn();
    V3 position(const Pulled &) const;
private:
    float stuck = 0, queueTime = 0, reward = 0, trickTime = 0; Flick queued = Flick::none; bool pressedInAir = false;
    struct { float time = 0; int tricks = 0; float boost = 0; } unsettled;
    void fall(); void ride(); void ground(const Input &); void air(); void updateJump(const Input &); void leap(float); void updateTricks(Flick);
    void loseCombo(); void complete(Flick); void settleTricks(); void collectPowers(); void contact(); void enterOrLeaveTube(); void tubeContact(); void faceForwards(); float wallRoom(float runs) const; void collide(); void collectFish();
    float turnRoom() const; float trickLength(Flick) const; float airLeft(float limit) const; V3 mouth() const { return state.position + (state.tubed && !state.airborne ? state.normal : V3{0, 1, 0}) * 0.45f; }
};

/// Drives the title-screen demo and proves in tests that courses can be finished. `route` is a Branch style, or -1.
struct Autopilot {
    bool takesTunnel = false; int route = -1; float offset = 0;
    Input input(const RacerState &, const Course &, const std::vector<uint8_t> &collected) const;
private:
    int laneAt(float d, const Course &) const;
};

/// The visible part of a racer at one instant. The file format matches the Apple version.
struct Snapshot {
    static constexpr int words = 13;
    V3 position, velocity; float heading, steer, charge, slip, airTime, trickProgress; Flick trick; bool airborne, braking, paddling, charging, boosting;
    explicit Snapshot(const RacerState &);
    explicit Snapshot(const uint32_t *);
    void pack(std::vector<uint32_t> &) const;
    RacerState state(const Snapshot &next, float t, const Course &) const;
};
struct GhostRun {
    static constexpr float rate = 30;
    int character = 0; float time = 0; std::vector<Snapshot> samples;
    explicit GhostRun(int c) : character(c) {}
    void record(const RacerState &s) { if (steps++ % 4 == 0) samples.emplace_back(s); }
    std::optional<RacerState> at(float t, const Course &) const;
    std::vector<uint32_t> data() const;
    static std::optional<GhostRun> read(const uint32_t *, size_t words);
private:
    int steps = 0;
};
