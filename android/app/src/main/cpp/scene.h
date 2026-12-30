#pragma once
#include <array>
#include "racer.h"

// What the game hands to the renderer each frame. A port of the types in App/Render and App/Puppet.swift.

struct Vertex {
    V3 position; int16_t normal[4]; uint8_t color[4], extra[4];
    static Vertex make(V3 p, V3 n, V4 c, std::array<uint8_t, 4> e = {});
};
static_assert(sizeof(Vertex) == 28);

struct MeshData { std::vector<Vertex> vertices; std::vector<uint32_t> indices; };
MeshData mountains(const Landscape &);

/// Joints and trim, in the same space as the mesh: belly down, facing -z, ground at y = 0.
struct Rig { V3 neck, shoulder, hip, knot, scarf, tip; V4 eye, eyeSize, gaze, iris, coat; static Rig read(Reader &); };

/// Light and colour for each kind of sky.
struct Theme {
    V3 sun; float power; V3 sunColor, ambient, horizon; float clouds; V3 glow, zenith; float night = 0, haze = 620; int flakes = 1400;
    explicit Theme(Sky);
};

/// One racer as the renderer sees it.
struct Visual {
    int character = 0; M4 bones[8]; std::vector<Vertex> scarf;      // pairs of vertices along the ribbon, in world space
    int ghost = 0;      // 0 solid; otherwise how many of the four samples in each pixel are filled
};
struct Stamp { V4 ends, shape; };
struct Instance { V4 a, b; };
struct Flying { int fish; V4 place; };      // position and progress

struct SceneFrame {
    float time = 0, roll = 0, fov = 1.05f, speed = 0, flash = 0;
    V3 camera, forward{0, 0, -1}, racer; Visual player; bool hidesPlayer = false; std::optional<Visual> ghost; std::vector<Flying> pulled;
    std::vector<uint8_t> collected, taken; std::vector<Stamp> stamps; std::vector<Instance> particles; bool resetTrail = false;
};

struct Random {
    uint32_t s = 2463534242u;
    float operator()(float lo, float hi) { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return lo + (hi - lo) * float(s >> 8) / 16777216.f; }
};

/// Snow spray and sparkles. A fixed pool, so no allocation while racing.
class Particles {
    struct P { V3 p, v; float life = 0, span = 1, size = 0; V4 color; float drag = 1; };
    std::vector<P> pool{1600}; size_t next = 0;
public:
    Random random;
    void emit(V3 p, V3 v, float size, float life, V4 color = {1, 1, 1, 0.5f}, float drag = 1.6f);
    void burst(V3 p, V3 velocity, int count, float power);
    void sparkle(V3 p, V3 velocity);
    void update(float dt, std::vector<Instance> &out);
};

/// Two short tails of cloth, simulated as a rope.
class Scarf {
    static constexpr int count = 9; static constexpr float link = 0.095f; V3 points[count], previous[count]; bool ready = false;
public:
    void update(float dt, V3 anchor, V3 right, V3 up, V3 wind, float time, V3 color, V3 tip, const Course &, std::vector<Vertex> &out);
};

/// Turns simulation states into a lively character. Works the same for the player, a ghost or a remote racer.
class Puppet {
    V3 bodyUp{0, 1, 0}; float bodyPitch = 0, airPose = 0; Scarf scarf;
public:
    float squash = 0, spin = 0, wobble = 0, lean = 0;
    void pose(Visual &out, const RacerState &, int character, const Rig &, float dt, float t, const Course &);
};
