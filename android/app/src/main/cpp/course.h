#pragma once
#include <functional>
#include <optional>
#include "reader.h"

// World axes: +x right, +y up, downhill is -z. `d` always means downhill distance (d = -z).
// A port of Core/Sources/SnowCore; tests/parity.cpp checks that both give the same course and the same race.

struct Section { float d, slope, center, half, wall, moguls; };
struct Kicker { float d, u, width, length, height; int lane = 0; };
struct IcePatch { float d, u, radiusD, radiusU; int lane = 0; };
struct FishLine { float d, u; int count; float spacing, drift, lift; bool tunnel; int lane = 0; };
struct Pit { float d, length, u, width; bool bridged; float bridgeU, bridgeHalf, sag; int lane = 0; float end() const { return d + length; } };
struct IceRibbon { float from, to, cover; };
struct Power { int kind; float d, u; };
struct Ridge {
    float start, end, half, height, ramp;
    float rise(float d) const { return smoothstep(start, start + ramp, d) * (1 - smoothstep(end, end + 2.5f, d)); }
};
struct Drop { float d, height; };
struct Island { float d, u, radius, height; int trees; };
struct Tunnel {
    float start, end, side, offset; bool onRun; static constexpr float half = 4.4f, headroom = 6.4f, ridable = 4.2f, outside = 5.6f;
    static float shell(float dx) { return 2.5f + 4.52f * std::sqrt(std::max(0.f, 1 - dx * dx / 25.7f)); }
};
struct Landscape { V4 trees; V3 rock; float bare, crags; int peaks; float peakHeight; int style; };      // style: 0 snow, 1 overgrown city, 2 desert, 3 skate park
constexpr int styleCount = 4;
struct Ruin { float d, side, away, length; int floors; static constexpr float depth = 7; };
struct PathNode { float d, x, width; };
enum class Style { easy, fish, fast };
struct Branch {
    std::string name; Style style; float start, end, join, wall;
    std::vector<PathNode> path; std::vector<Kicker> kickers; std::vector<IcePatch> ice; std::vector<IceRibbon> ribbons; std::vector<FishLine> fish;
    std::vector<V3> rocks, trees; std::vector<Power> powers; std::vector<Pit> pits;
};
enum class Sky { morning, midday, dusk, aurora, dawn, golden, overcast, moonlit, twilight, ember, jungle, desert, neon };

struct CourseSpec {
    std::string id, name, level, recordKey; Sky sky; float length; int32_t seed; float treeDensity, sideSlope;
    std::vector<Section> sections; std::vector<Kicker> kickers; std::vector<IcePatch> ice; std::vector<FishLine> fish;
    std::vector<V3> rocks, trees; std::vector<Power> powers; std::vector<Pit> pits; std::vector<Tunnel> tunnels;
    std::vector<float> arches; std::vector<V3> spires; std::vector<IceRibbon> ribbons; std::vector<Ridge> ridges; std::vector<Drop> drops;
    std::vector<Island> islands; std::vector<V2> cabins, snowmen; std::vector<Ruin> ruins; Landscape landscape; std::vector<Branch> branches;
    static std::vector<CourseSpec> read(Reader &);
};

enum class Look { fir, spruce, birch, snag, boulder, block, slab, pillar, spire, cabin, snowman, hidden };
constexpr int lookCount = 12;
enum class Kind { tree, rock, ice };
struct Obstacle { Kind kind; Look look; V3 position; float radius, height, yaw, variant; };
struct PowerUp { int kind; V3 position; };
struct Surface { float height; V3 normal; bool deck = false; };
struct Lane { float x, half; };
struct NearLane { int index; float x, half; };
struct TunnelPoint { float x, floor, open; bool covered, onRun; };
struct Fork { int branch; float x, d; };

/// A bridge deck: a second surface above the terrain.
struct Deck {
    V3 from, to; float half, bow;       // bow: four times the height of the middle above a straight line
    V3 point(float t) const { return lerp(from, to, t) + V3{0, bow * t * (1 - t), 0}; }
    std::optional<Surface> surface(float x, float z) const;
};

class Course {
public:
    static constexpr float spacing = 0.5f, minX = -128, startMargin = 40, endMargin = 160, stretch = 64;       // large scenery is drawn in stretches this long
    static constexpr int columns = 513;       // 256 m wide

    const CourseSpec spec; int rows;
    std::vector<float> nodes, heights;        // raw, and smoothed to match the physics surface
    std::vector<uint8_t> ice;
    std::vector<Obstacle> obstacles; std::vector<V3> fish; std::vector<Deck> decks; std::vector<PowerUp> powerUps;
    std::vector<Kicker> kickers; std::vector<Pit> pits;

    explicit Course(CourseSpec);
    float length() const { return spec.length; }
    float center(float d) const { return frame(d).x; }
    float halfWidth(float d) const { return frame(d).y; }
    /// Lane 0 is the main run, i + 1 is branch i, which only exists along part of the course.
    std::optional<Lane> lane(int i, float d) const;
    NearLane nearestLane(float x, float d) const;
    float outside(float x, float d) const { auto l = nearestLane(x, d); return std::fabs(x - l.x) - l.half; }
    float apart(int i, float d) const;
    float front(const Ruin &) const;
    std::vector<Fork> forks() const;
    Surface surface(float x, float z) const;
    Surface ground(float x, float z, float y) const;
    std::optional<float> pitRim(float x, float z) const;
    std::optional<TunnelPoint> tunnelPath(float d) const;
    std::optional<Surface> roof(float x, float z) const;
    std::optional<bool> inTube(V3 p) const;       // inside a tube, rather than on its roof or beside it; nothing where there is none
    /// The inside of a covered tube as one smooth, closed surface; see Course.swift. `depth` is how far a point is beyond it.
    struct Wall { float depth; V3 normal, axis; };
    std::optional<Wall> tubeWall(V3 p) const;
    /// Which way a racer faces. In a tube, headings are measured across its wall, so left stays left all the way round.
    V3 facing(float heading, V3 up, V3 at, bool tubed) const;
    float iciness(float x, float z) const;
    float powder(float x, float z) const;

    template <class F> void forObstacles(float z, F body) const { visit(buckets, z, [&](int i) { body(obstacles[i]); }); }
    template <class F> void forFish(float z, F body) const { visit(fishBuckets, z, [&](int i) { body(i, fish[i]); }); }

private:
    std::vector<std::vector<int>> buckets, fishBuckets;
    std::vector<float> profile, banks; std::vector<V4> frames; std::vector<std::vector<V3>> lanes; std::vector<IcePatch> icePatches;

    V4 frame(float d) const { float t = clamp(d + startMargin, 0, float(frames.size() - 2)); int i = int(t); return frames[i] + (frames[i + 1] - frames[i]) * (t - float(i)); }
    std::optional<V3> branchFrame(int i, float d) const;
    int bucket(float z) const { return int(clamp((startMargin - z) / 8, 0, float(std::max<int>(int(buckets.size()), 1) - 1))); }
    template <class F> void visit(const std::vector<std::vector<int>> &b, float z, F body) const {
        int c = bucket(z); for (int i = std::max(0, c - 1); i <= std::min(int(b.size()) - 1, c + 1); i++) for (int o : b[i]) body(o);
    }
    Section section(float d) const;
    bool inRuin(float x, float d) const; bool oasis(float x, float d) const;
    float pitMask(float x, float d) const;
    float rideHeight(float x, float d) const;
    float rawHeight(float x, float d, bool withPits = true) const;
    float side(float au, float half, float wall) const;
    void buildProfile(int total); void buildLanes(); void buildSurface(); void buildDecks(); void placeObjects();
    void place(Look, float x, float d, float size, float variant);
    Look species(float roll) const;
};
