#pragma once
#include <android/asset_manager.h>
#include <android/native_window.h>
#include <memory>
#include <span>
#include "gpu.h"
#include "scene.h"

std::vector<uint8_t> asset(AAssetManager *, const std::string &name);
std::span<const uint32_t> shaderCode(const char *name);       // built into the library by CMakeLists.txt

struct Mesh { uint32_t first = 0, count = 0; int32_t base = 0; bool wide = false; };
/// Many meshes in one pair of buffers, so drawing never has to rebind them.
struct Geometry {
    Buffer vertices, indices; std::vector<uint8_t> v, i;
    Mesh add(const MeshData &); Mesh read(Reader &); void upload(Gpu &);
private:
    Mesh place(const void *vertices, size_t vertexCount, const void *indices, size_t indexCount, bool wide);
};

/// Models shared by every course.
struct Models {
    Geometry geometry; std::vector<Rig> rigs; Mesh bodies[3], pelts[3], scenery[styleCount][lookCount][3], shrub[styleCount], fish, powers[3], flags[2], spire[styleCount], ribbon;      // one set for each style of landscape
    Models(Gpu &, AAssetManager *);
};

/// One course as the GPU sees it. Built on a loading thread while the previous one keeps running.
class World {
    struct Node { V3 lo, hi; float x, z, size; int children[4], count; };
    struct Prop { int mesh; Instance at; };
    friend class Renderer; static constexpr float rowSize = 32;
    Gpu &gpu; const Course &course; Theme theme; Geometry geometry; Mesh paint, gates[2], peaks; std::vector<Mesh> structures, details, towers; Image height, baked, mask; VkDescriptorPool pool = 0; VkDescriptorSet set = 0;
    std::vector<Node> nodes; std::vector<int> roots; std::vector<Prop> props; std::vector<std::vector<Obstacle>> rows; std::vector<std::vector<Instance>> shrubs;
    int addNode(float x, float z, float size); void buildProps(); std::vector<uint8_t> masks() const;
public:
    World(class Renderer &, AAssetManager *, const Course &); ~World(); World(const World &) = delete;
};

class Renderer {
public:
    Renderer(Gpu &, AAssetManager *); ~Renderer(); Renderer(const Renderer &) = delete;
    const Models models; float scale = 1, gpuTime = 0, budget = 1000.f / 60; bool dynamic = true;
    void attach(ANativeWindow *); void detach(); bool ready() const { return swapchain != 0; }
    /// False when there was nothing to draw on.
    bool draw(World &, const SceneFrame &);
    void idle();
    void remakeTrail() { clearedTo = INFINITY; }
private:
    friend class World; static constexpr int frames = 2, bloomLevels = 6; static constexpr uint32_t shadowSize = 2048; static constexpr VkDeviceSize arenaSize = 4 << 20;
    struct Target { Image image; VkFramebuffer frame = 0, keep = 0; VkDescriptorSet set = 0; };
    struct Frame { VkCommandPool pool; VkCommandBuffer commands, finish; VkFence done; VkSemaphore acquired; bool timed = false; };
    struct Drawn { Mesh mesh, pelt; uint32_t uniforms = 0, scarf = 0; int layers = 0; bool hasScarf = false; };
    enum Pipe { sky, mountain, terrain, object, character, fur, ghost, particle, snowfall, objectShadow, characterShadow, trail, trailClear, bloomFirst, bloomUp, present, pipeCount };

    Gpu &g; VkDevice d; VkSampler nearest, smooth, repeating, noisy, shadowed; VkDescriptorSetLayout sceneLayout, postLayout, bakeLayout; VkPipelineLayout sceneShape, postShape, bakeShape;
    VkRenderPass scenePass, shadowPass, trailPass, trailStart, postPass, postKeep, presentPass = 0; VkPipeline pipes[pipeCount]{}, bake = 0; VkFormat swapFormat = VK_FORMAT_UNDEFINED;
    Image noiseMap, trailMap, shadowMap, msaa, depth, hdr; VkImageView shadowViews[2]; VkFramebuffer shadowFrames[2], trailFrame, sceneFrame = 0, hdrFrame = 0; Target bloom[bloomLevels]; VkDescriptorPool postPool = 0; VkDescriptorSet hdrSet = 0;
    Frame ring[frames]; int now = 0; Buffer arena; VkDeviceSize arenaAt = 0; VkQueryPool queries = 0; double lastEnd = 0; float pace = 1; int calm = 0, patience = 60;
    ANativeWindow *window = nullptr; VkSurfaceKHR surface = 0; VkSwapchainKHR swapchain = 0; VkExtent2D extent{}, full{}; VkSurfaceTransformFlagBitsKHR turn = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR; std::vector<VkImageView> swapViews; std::vector<VkFramebuffer> swapFrames; std::vector<VkSemaphore> rendered;
    float clearedTo = INFINITY; bool wide = false, bound = false;
    std::vector<Instance> visible[lookCount][3], casting[2][lookCount], spires, bushes, fishes, powerLists[3], propLists[4]; std::vector<V4> chunks; Mesh grid; Buffer gridVertices, gridIndices;

    VkRenderPass pass(VkFormat color, VkFormat depth, VkSampleCountFlagBits, VkAttachmentLoadOp, VkImageLayout from, VkImageLayout to); VkFramebuffer framebuffer(VkRenderPass, std::initializer_list<VkImageView>, uint32_t w, uint32_t h);
    VkShaderModule shader(const char *); VkPipeline pipeline(const char *v, const char *f, VkRenderPass, int input, bool strip, VkCullModeFlags, int blend, int depth, bool msaa, VkPipelineLayout); void buildPipelines(); void makePresent();
    bool makeSwapchain(); void dropSwapchain(); void makeTargets(uint32_t w, uint32_t h); void dropTargets();
    uint32_t upload(const void *, size_t bytes); template <class T> uint32_t upload(const std::vector<T> &v) { return upload(v.data(), v.size() * sizeof(T)); }
    void bind(VkCommandBuffer, const Geometry &, bool wide); void drawMesh(VkCommandBuffer, const Geometry &, const Mesh &, uint32_t instances); void drawList(VkCommandBuffer, const Geometry &, const Mesh &, const std::vector<Instance> &);
    const Geometry *boundGeometry = nullptr; void adapt(); void cull(World &, const SceneFrame &, const M4 &vp, const V3 centers[2], const float radii[2]);
    Drawn prepare(const Visual &); void visit(World &, int node, const Frustum &, V3 camera);
};
