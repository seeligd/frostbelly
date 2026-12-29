#include "renderer.h"
#include <vulkan/vulkan_android.h>
#include "parallel.h"

using std::max; using std::min; using std::sin; using std::cos;

struct FrameUniforms { M4 viewProj, invViewProj, shadow[2]; V4 camera, sun, racer, camRight, camUp, field, trail, sunColor, ambient, horizon, glow, zenith, rock; };
struct CharacterUniforms { M4 bones[8]; V4 tint, eye, eyeSize, gaze, iris, coat, ghost; };
struct PostUniforms { V2 uvScale, texel; float amount, speed, flash, time; V4 turn; int encode; };

std::vector<uint8_t> asset(AAssetManager *m, const std::string &name) {
    AAsset *a = AAssetManager_open(m, name.c_str(), AASSET_MODE_BUFFER); if (!a) fail("Missing " + name);
    std::vector<uint8_t> d(size_t(AAsset_getLength64(a))); if (AAsset_read(a, d.data(), d.size()) != int(d.size())) fail("Could not read " + name); AAsset_close(a); return d;
}

// MARK: Meshes

Mesh Geometry::place(const void *vs, size_t vn, const void *is, size_t in, bool wide) {
    Mesh m; size_t each = wide ? 4 : 2; if (wide && i.size() % 4) i.resize(i.size() + 2); m.base = int32_t(v.size() / sizeof(Vertex)); m.first = uint32_t(i.size() / each); m.count = uint32_t(in); m.wide = wide;
    auto a = static_cast<const uint8_t *>(vs), b = static_cast<const uint8_t *>(is); v.insert(v.end(), a, a + vn * sizeof(Vertex)); i.insert(i.end(), b, b + in * each); return m;
}
Mesh Geometry::read(Reader &r) {
    size_t vn = size_t(r.i()), in = size_t(r.i()); bool wide = vn >= 65536; auto vs = r.take(vn * sizeof(Vertex)); auto is = r.take(wide ? in * 4 : (in + in % 2) * 2); return place(vs, vn, is, in, wide);
}
Mesh Geometry::add(const MeshData &m) {
    if (m.vertices.size() >= 65536) return place(m.vertices.data(), m.vertices.size(), m.indices.data(), m.indices.size(), true);
    std::vector<uint16_t> s(m.indices.begin(), m.indices.end()); return place(m.vertices.data(), m.vertices.size(), s.data(), s.size(), false);
}
void Geometry::upload(Gpu &g) {
    vertices = g.buffer(v.size(), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT); memcpy(vertices.data, v.data(), v.size()); indices = g.buffer(i.size(), VK_BUFFER_USAGE_INDEX_BUFFER_BIT); memcpy(indices.data, i.data(), i.size()); v = {}; i = {};
}
Models::Models(Gpu &g, AAssetManager *m) {
    auto file = asset(m, "models.bin"); Reader r(file.data(), file.size()); geometry.v.reserve(file.size()); geometry.i.reserve(file.size() / 2);
    for (int c = 0; c < 3; c++) { rigs.push_back(Rig::read(r)); bodies[c] = geometry.read(r); pelts[c] = geometry.read(r); }
    for (Mesh *x : {&fish, &powers[0], &powers[1], &powers[2], &flags[0], &flags[1]}) *x = geometry.read(r);
    for (int s = 0; s < styleCount; s++) { for (auto &l : scenery[s]) for (auto &x : l) x = geometry.read(r); shrub[s] = geometry.read(r); spire[s] = geometry.read(r); }
    MeshData s; for (uint32_t k = 0; k < 8; k++) { uint32_t a = k * 2; for (uint32_t i : {a, a + 1, a + 2, a + 2, a + 1, a + 3, a, a + 2, a + 1, a + 2, a + 3, a + 1}) s.indices.push_back(i); }       // the scarf's two sides
    ribbon = geometry.add(s); geometry.upload(g);
}

// MARK: World

World::World(Renderer &r, AAssetManager *assets, const Course &c) : gpu(r.g), course(c), theme(c.spec.sky) {
    auto file = asset(assets, c.spec.id + ".bin"); Reader in(file.data(), file.size()); paint = geometry.read(in); gates[0] = geometry.read(in); gates[1] = geometry.read(in); Mesh far = geometry.read(in); peaks = c.spec.landscape.style ? far : geometry.add(mountains(c.spec.landscape));
    for (auto *l : {&structures, &details, &towers}) *l = in.list([&](Reader &r) { return geometry.read(r); }); geometry.upload(gpu);
    Loader load(gpu); uint32_t w = Course::columns, h = uint32_t(c.rows); constexpr auto S = VK_IMAGE_USAGE_SAMPLED_BIT, T = VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    height = gpu.image(VK_FORMAT_R32_SFLOAT, w, h, S | T); load.fill(height, c.heights.data(), c.heights.size() * 4); auto m = masks(); mask = gpu.image(VK_FORMAT_R8G8B8A8_UNORM, w, h, S | T); load.fill(mask, m.data(), m.size());
    baked = gpu.image(VK_FORMAT_R16G16B16A16_SFLOAT, w, h, S | VK_IMAGE_USAGE_STORAGE_BIT);

    VkDescriptorPoolSize sizes[] = {{VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC, 2}, {VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 7}, {VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 1}};
    VkDescriptorPoolCreateInfo pi{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO}; pi.maxSets = 2; pi.poolSizeCount = 3; pi.pPoolSizes = sizes; check(vkCreateDescriptorPool(gpu.device, &pi, nullptr, &pool), "vkCreateDescriptorPool");
    VkDescriptorSetLayout layouts[] = {r.sceneLayout, r.bakeLayout}; VkDescriptorSet sets[2]; VkDescriptorSetAllocateInfo ai{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO}; ai.descriptorPool = pool; ai.descriptorSetCount = 2; ai.pSetLayouts = layouts; check(vkAllocateDescriptorSets(gpu.device, &ai, sets), "vkAllocateDescriptorSets"); set = sets[0];
    constexpr auto R = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL; VkDescriptorBufferInfo buffers[] = {{r.arena.buffer, 0, sizeof(FrameUniforms)}, {r.arena.buffer, 0, sizeof(CharacterUniforms)}};
    VkDescriptorImageInfo images[] = {{r.nearest, height.view, R}, {r.smooth, baked.view, R}, {r.smooth, mask.view, R}, {r.noisy, r.noiseMap.view, R}, {r.repeating, r.trailMap.view, R}, {r.shadowed, r.shadowMap.view, VK_IMAGE_LAYOUT_DEPTH_STENCIL_READ_ONLY_OPTIMAL}, {r.nearest, height.view, R}, {0, baked.view, VK_IMAGE_LAYOUT_GENERAL}};
    std::vector<VkWriteDescriptorSet> writes; auto write = [&](VkDescriptorSet s, uint32_t b, VkDescriptorType t, const VkDescriptorImageInfo *i, const VkDescriptorBufferInfo *u) { VkWriteDescriptorSet x{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET}; x.dstSet = s; x.dstBinding = b; x.descriptorCount = 1; x.descriptorType = t; x.pImageInfo = i; x.pBufferInfo = u; writes.push_back(x); };
    for (uint32_t i = 0; i < 2; i++) write(set, i, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC, nullptr, &buffers[i]);
    for (uint32_t i = 0; i < 6; i++) write(set, i + 2, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, &images[i], nullptr);
    write(sets[1], 0, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, &images[6], nullptr); write(sets[1], 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &images[7], nullptr); vkUpdateDescriptorSets(gpu.device, uint32_t(writes.size()), writes.data(), 0, nullptr);

    struct { V4 sun; int32_t rows[4]; } push{V4(theme.sun, 0), {}}; constexpr uint32_t slice = 256;
    for (uint32_t row = 0; row < h; row += slice) load.run([&](VkCommandBuffer cb) {
        if (row == 0) Gpu::barrier(cb, baked, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT);
        push.rows[0] = int32_t(row); vkCmdBindPipeline(cb, VK_PIPELINE_BIND_POINT_COMPUTE, r.bake); vkCmdBindDescriptorSets(cb, VK_PIPELINE_BIND_POINT_COMPUTE, r.bakeShape, 0, 1, &sets[1], 0, nullptr);
        vkCmdPushConstants(cb, r.bakeShape, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof push, &push); vkCmdDispatch(cb, (w + 7) / 8, (min(slice, h - row) + 7) / 8, 1);
        if (row + slice >= h) Gpu::barrier(cb, baked, VK_IMAGE_LAYOUT_GENERAL, R, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_ACCESS_SHADER_READ_BIT);
    });
    for (float z = Course::startMargin; z > Course::startMargin - float(c.rows - 1) * 0.5f; z -= 128) { roots.push_back(addNode(-128, z, 128)); roots.push_back(addNode(0, z, 128)); }
    buildProps();
}
World::~World() { vkDestroyDescriptorPool(gpu.device, pool, nullptr); gpu.destroy(geometry.vertices); gpu.destroy(geometry.indices); gpu.destroy(height); gpu.destroy(baked); gpu.destroy(mask); }

/// r: tree sunlight, g: tree occlusion, b: ice, a: powder.
std::vector<uint8_t> World::masks() const {
    int cols = Course::columns, total = course.rows; std::vector<float> light(size_t(cols * total), 1), ao = light; float l = length(theme.sun.x, theme.sun.z), reach = l / theme.sun.y; V2 flat{-theme.sun.x / l, -theme.sun.z / l};
    auto splat = [&](std::vector<float> &a, float x, float z, float r, float k) {
        float cx = (x - Course::minX) * 2, cy = (Course::startMargin - z) * 2, rr = r * 2; int i0 = max(0, int(cx - rr)), i1 = min(cols - 1, int(cx + rr) + 1), j0 = max(0, int(cy - rr)), j1 = min(total - 1, int(cy + rr) + 1);
        for (int j = j0; j <= j1; j++) for (int i = i0; i <= i1; i++) { float &v = a[size_t(j * cols + i)]; v = min(v, 1 - k * (1 - smoothstep(0.45f, 1, length(float(i) - cx, float(j) - cy) / rr))); }
    };
    for (auto &o : course.obstacles) if (o.look != Look::hidden) {
        bool tree = o.kind == Kind::tree, bare = o.look == Look::birch || o.look == Look::snag; float width = tree ? o.height * (bare ? 0.10f : o.look == Look::spruce ? 0.15f : 0.21f) : o.radius, dim = bare ? 0.35f : 0.85f;
        splat(ao, o.position.x, o.position.z, width * 1.7f, dim * 0.88f);
        for (float t = 0; t < 1; t += 0.1f) { float s = o.height * reach * t; splat(light, o.position.x + flat.x * s, o.position.z + flat.y * s, max(0.6f, width * (1 - t) * 1.15f), dim); }
    }
    std::vector<uint8_t> out(size_t(cols * total) * 4);
    parallel(total, [&](int r) { for (int c = 0; c < cols; c++) {
        size_t i = size_t(r * cols + c); float powder = course.powder(Course::minX + float(c) * Course::spacing, Course::startMargin - float(r) * Course::spacing);
        out[i * 4] = uint8_t(light[i] * 255); out[i * 4 + 1] = uint8_t(ao[i] * 255); out[i * 4 + 2] = course.ice[i]; out[i * 4 + 3] = uint8_t(powder * 255);
    } });
    return out;
}
int World::addNode(float x, float z, float size) {
    Node n{}; n.x = x; n.z = z; n.size = size; float lo = INFINITY, hi = -INFINITY; int cols = Course::columns, total = course.rows;
    if (size > 16) {
        float h = size / 2;
        for (auto [a, b] : {V2{0, 0}, V2{h, 0}, V2{0, h}, V2{h, h}}) if (z - b > Course::startMargin - float(total - 1) * 0.5f) { int c = addNode(x + a, z - b, h); n.children[n.count++] = c; lo = min(lo, nodes[size_t(c)].lo.y); hi = max(hi, nodes[size_t(c)].hi.y); }
    } else {
        int c0 = int((x - Course::minX) * 2), r0 = int((Course::startMargin - z) * 2);
        for (int r = r0; r <= min(total - 1, r0 + 32); r++) for (int c = c0; c <= min(cols - 1, c0 + 32); c++) { float h = course.heights[size_t(r * cols + c)]; lo = min(lo, h); hi = max(hi, h); }
    }
    n.lo = {x, lo, z - size}; n.hi = {x + size, hi, z}; nodes.push_back(n); return int(nodes.size()) - 1;
}
void World::buildProps() {
    auto put = [&](int mesh, float x, float d) { props.push_back({mesh, {{x, course.surface(x, -d).height, -d, 0}, {1, 1, 0.5f, 0}}}); }; put(2, course.center(4), 4); put(3, course.center(course.length()), course.length()); int i = 0;
    for (float d = 30; d < course.length() - 10; d += 30, i++) {
        for (int l = 0; l <= int(course.spec.branches.size()); l++) if (auto lane = course.lane(l, d); lane && (l == 0 || course.apart(l, d) > 0.75f)) for (float s : {-1.f, 1.f}) { float x = lane->x + s * (lane->half + 0.8f); if (course.outside(x, d) > 0.5f) put(i % 2, x, d); }     // not where another route crosses
        for (auto &r : course.spec.ridges) if (d > r.start + r.ramp && d < r.end - 4) for (float s : {-1.f, 1.f}) put(i % 2, course.center(d) + s * (r.half + 0.3f), d);
    }
    int total = int((course.length() + Course::startMargin + Course::endMargin) / rowSize) + 1; auto row = [&](float z) { return size_t(min(total - 1, max(0, int((Course::startMargin - z) / rowSize)))); };
    rows.resize(size_t(total)); shrubs.resize(size_t(total)); for (auto &o : course.obstacles) if (o.look != Look::hidden) rows[row(o.position.z)].push_back(o);
    const int style = course.spec.landscape.style; const bool wild = style == 1; const float thin[] = {0.86f, 0.42f, 0.88f, 0.80f}, bald[] = {0.46f, 0.18f, 0.42f, 0.42f};
    for (int j = 0; j < int((course.length() + 100) / 2.4f); j++) for (int k = 0; k < 90; k++) if (noise::hash(k, j, 101) > thin[style]) {
        float x = -108 + (float(k) + noise::hash(k, j, 102)) * 2.4f, d = -20 + (float(j) + noise::hash(k, j, 103)) * 2.4f, away = course.outside(x, d);
        if (!(away > 1.2f && away < 26 && noise::value(x / 14, d / 14, 104) > bald[style] && course.iciness(x, -d) < 0.2f)) continue;
        if (auto t = course.tunnelPath(d); t && std::fabs(x - t->x) < 7) continue;
        float v = noise::hash(k, j, 105), size = (0.55f + 0.8f * v) * (wild ? 1.25f + 0.6f * smoothstep(3, 10, away) : 1); shrubs[row(-d)].push_back({{x, course.surface(x, -d).height - 0.05f, -d, v * 6.28f}, {size, size, v, 0}});
    }
}

// MARK: Setup

/// Tiling noise. rg: slope, b: soft cloud noise, a: fine grain.
static std::vector<uint8_t> noisePixels(int n) {
    std::vector<float> field(size_t(n * n)); std::vector<uint8_t> out(size_t(n * n) * 4);
    parallel(n, [&](int y) { for (int x = 0; x < n; x++) {
        float sum = 0, amp = 0.5f, fx0 = float(x) / float(n), fy0 = float(y) / float(n); int period = 8;
        for (int o = 0; o < 5; o++) {
            float px = fx0 * float(period), py = fy0 * float(period); int ix = int(px), iy = int(py); float fx = px - float(ix), fy = py - float(iy), u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy);
            auto h = [&](int a, int b) { return noise::hash((ix + a) % period, (iy + b) % period, 31 + o); }; sum += amp * lerp(lerp(h(0, 0), h(1, 0), u), lerp(h(0, 1), h(1, 1), u), v); amp *= 0.5f; period *= 2;
        }
        field[size_t(y * n + x)] = sum;
    } });
    auto f = [&](int a, int b) { return field[size_t(((b + n) % n) * n + (a + n) % n)]; }; auto byte = [](float v) { return uint8_t(clamp(v, 0, 1) * 255); };
    for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) { size_t i = size_t(y * n + x) * 4; out[i] = byte(0.5f + (f(x - 1, y) - f(x + 1, y)) * 5); out[i + 1] = byte(0.5f + (f(x, y - 1) - f(x, y + 1)) * 5); out[i + 2] = byte((f(x, y) - 0.484f) * 1.75f + 0.5f); out[i + 3] = byte(noise::hash(x, y, 77)); }
    return out;
}

Renderer::Renderer(Gpu &gpu, AAssetManager *a) : models(gpu, a), g(gpu), d(gpu.device) {
    constexpr auto clampTo = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE, repeat = VK_SAMPLER_ADDRESS_MODE_REPEAT; constexpr auto F = VK_SHADER_STAGE_FRAGMENT_BIT, V = VK_SHADER_STAGE_VERTEX_BIT, C = VK_SHADER_STAGE_COMPUTE_BIT;
    nearest = g.sampler(VK_FILTER_NEAREST, clampTo); smooth = g.sampler(VK_FILTER_LINEAR, clampTo); repeating = g.sampler(VK_FILTER_LINEAR, repeat); noisy = g.sampler(VK_FILTER_LINEAR, repeat, true); shadowed = g.sampler(VK_FILTER_LINEAR, clampTo, false, true);
    auto layout = [&](std::vector<VkDescriptorSetLayoutBinding> b) { VkDescriptorSetLayoutCreateInfo i{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO}; i.bindingCount = uint32_t(b.size()); i.pBindings = b.data(); VkDescriptorSetLayout l; check(vkCreateDescriptorSetLayout(d, &i, nullptr, &l), "vkCreateDescriptorSetLayout"); return l; };
    constexpr auto U = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC; constexpr auto T = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    sceneLayout = layout({{0, U, 1, V | F, nullptr}, {1, U, 1, V | F, nullptr}, {2, T, 1, V, nullptr}, {3, T, 1, F, nullptr}, {4, T, 1, F, nullptr}, {5, T, 1, F, nullptr}, {6, T, 1, F, nullptr}, {7, T, 1, F, nullptr}});
    postLayout = layout({{0, T, 1, F, nullptr}, {1, T, 1, F, nullptr}}); bakeLayout = layout({{0, T, 1, C, nullptr}, {1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 1, C, nullptr}});
    auto shape = [&](VkDescriptorSetLayout l, VkShaderStageFlags stages, uint32_t bytes) { VkPushConstantRange p{stages, 0, bytes}; VkPipelineLayoutCreateInfo i{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO}; i.setLayoutCount = 1; i.pSetLayouts = &l; i.pushConstantRangeCount = 1; i.pPushConstantRanges = &p; VkPipelineLayout o; check(vkCreatePipelineLayout(d, &i, nullptr, &o), "vkCreatePipelineLayout"); return o; };
    sceneShape = shape(sceneLayout, V, 16); postShape = shape(postLayout, V | F, sizeof(PostUniforms)); bakeShape = shape(bakeLayout, C, 32);

    constexpr auto R = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, N = VK_IMAGE_LAYOUT_UNDEFINED; constexpr auto skip = VK_ATTACHMENT_LOAD_OP_DONT_CARE, keep = VK_ATTACHMENT_LOAD_OP_LOAD, wipe = VK_ATTACHMENT_LOAD_OP_CLEAR; constexpr auto one = VK_SAMPLE_COUNT_1_BIT;
    scenePass = pass(g.hdr, VK_FORMAT_D32_SFLOAT, VK_SAMPLE_COUNT_4_BIT, skip, N, R); shadowPass = pass(VK_FORMAT_UNDEFINED, VK_FORMAT_D16_UNORM, one, wipe, N, VK_IMAGE_LAYOUT_DEPTH_STENCIL_READ_ONLY_OPTIMAL);
    trailPass = pass(VK_FORMAT_R16G16_SFLOAT, VK_FORMAT_UNDEFINED, one, keep, R, R); trailStart = pass(VK_FORMAT_R16G16_SFLOAT, VK_FORMAT_UNDEFINED, one, wipe, N, R); postPass = pass(g.hdr, VK_FORMAT_UNDEFINED, one, skip, N, R); postKeep = pass(g.hdr, VK_FORMAT_UNDEFINED, one, keep, R, R);

    noiseMap = g.image(VK_FORMAT_R8G8B8A8_UNORM, 512, 512, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT, 1, 10); { Loader load(g); auto p = noisePixels(512); load.fill(noiseMap, p.data(), p.size()); }
    trailMap = g.image(VK_FORMAT_R16G16_SFLOAT, 2048, 1024, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT); trailFrame = framebuffer(trailPass, {trailMap.view}, 2048, 1024);
    shadowMap = g.image(VK_FORMAT_D16_UNORM, shadowSize, shadowSize, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT, 2); for (uint32_t i = 0; i < 2; i++) { shadowViews[i] = g.view(shadowMap, i, 1, VK_IMAGE_VIEW_TYPE_2D); shadowFrames[i] = framebuffer(shadowPass, {shadowViews[i]}, shadowSize, shadowSize); }

    // One 32x32 patch with skirts, reused for every terrain chunk at every level of detail.
    std::vector<V3> gv; std::vector<uint16_t> gi; constexpr int n = 32, w = n + 3;
    for (int j = 0; j < w; j++) for (int i = 0; i < w; i++) gv.push_back({clamp(float(i - 1) / n, 0, 1), clamp(float(j - 1) / n, 0, 1), i == 0 || j == 0 || i == w - 1 || j == w - 1 ? 1.f : 0.f});
    for (int j = 0; j < w - 1; j++) for (int i = 0; i < w - 1; i++) { uint16_t a = uint16_t(j * w + i), b = a + 1, c = a + w, e = c + 1; for (uint16_t k : {a, c, b, b, c, e}) gi.push_back(k); }
    grid.count = uint32_t(gi.size()); gridVertices = g.buffer(gv.size() * 12, VK_BUFFER_USAGE_VERTEX_BUFFER_BIT); memcpy(gridVertices.data, gv.data(), gv.size() * 12); gridIndices = g.buffer(gi.size() * 2, VK_BUFFER_USAGE_INDEX_BUFFER_BIT); memcpy(gridIndices.data, gi.data(), gi.size() * 2);

    arena = g.buffer(arenaSize * frames, VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT);
    for (auto &f : ring) {
        VkCommandPoolCreateInfo p{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO}; p.queueFamilyIndex = g.family; check(vkCreateCommandPool(d, &p, nullptr, &f.pool), "vkCreateCommandPool"); VkCommandBufferAllocateInfo c{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO}; c.commandPool = f.pool; c.commandBufferCount = 1; check(vkAllocateCommandBuffers(d, &c, &f.commands), "vkAllocateCommandBuffers"); check(vkAllocateCommandBuffers(d, &c, &f.finish), "vkAllocateCommandBuffers");
        VkFenceCreateInfo fi{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO}; fi.flags = VK_FENCE_CREATE_SIGNALED_BIT; check(vkCreateFence(d, &fi, nullptr, &f.done), "vkCreateFence"); VkSemaphoreCreateInfo si{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO}; check(vkCreateSemaphore(d, &si, nullptr, &f.acquired), "vkCreateSemaphore");
    }
    if (g.tick > 0) { VkQueryPoolCreateInfo q{VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO}; q.queryType = VK_QUERY_TYPE_TIMESTAMP; q.queryCount = frames * 3; check(vkCreateQueryPool(d, &q, nullptr, &queries), "vkCreateQueryPool"); }
    buildPipelines();
}
Renderer::~Renderer() {
    idle(); detach(); for (auto &p : pipes) vkDestroyPipeline(d, p, nullptr); vkDestroyPipeline(d, bake, nullptr);
    for (auto &f : ring) { vkDestroyCommandPool(d, f.pool, nullptr); vkDestroyFence(d, f.done, nullptr); vkDestroySemaphore(d, f.acquired, nullptr); }
    if (queries) vkDestroyQueryPool(d, queries, nullptr); for (auto *b : {&arena, &gridVertices, &gridIndices, const_cast<Buffer *>(&models.geometry.vertices), const_cast<Buffer *>(&models.geometry.indices)}) g.destroy(*b);
    for (int i = 0; i < 2; i++) { vkDestroyFramebuffer(d, shadowFrames[i], nullptr); vkDestroyImageView(d, shadowViews[i], nullptr); } vkDestroyFramebuffer(d, trailFrame, nullptr); for (auto *m : {&noiseMap, &trailMap, &shadowMap}) g.destroy(*m);
    for (auto p : {scenePass, shadowPass, trailPass, trailStart, postPass, postKeep, presentPass}) vkDestroyRenderPass(d, p, nullptr); for (auto p : {sceneShape, postShape, bakeShape}) vkDestroyPipelineLayout(d, p, nullptr);
    for (auto l : {sceneLayout, postLayout, bakeLayout}) vkDestroyDescriptorSetLayout(d, l, nullptr); for (auto s : {nearest, smooth, repeating, noisy, shadowed}) vkDestroySampler(d, s, nullptr);
}
void Renderer::idle() { std::lock_guard l(g.queueLock); vkDeviceWaitIdle(d); }

VkRenderPass Renderer::pass(VkFormat color, VkFormat depthFormat, VkSampleCountFlagBits samples, VkAttachmentLoadOp load, VkImageLayout from, VkImageLayout to) {
    std::vector<VkAttachmentDescription> a; VkAttachmentReference cr{}, dr{}, rr{}; bool ms = samples != VK_SAMPLE_COUNT_1_BIT, hasColor = color != VK_FORMAT_UNDEFINED, hasDepth = depthFormat != VK_FORMAT_UNDEFINED; VkSubpassDescription s{}; s.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    constexpr auto none = VK_ATTACHMENT_LOAD_OP_DONT_CARE; constexpr auto drop = VK_ATTACHMENT_STORE_OP_DONT_CARE, store = VK_ATTACHMENT_STORE_OP_STORE; constexpr auto CA = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, DA = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
    if (hasColor) { cr = {uint32_t(a.size()), CA}; a.push_back({0, color, samples, load, ms ? drop : store, none, drop, ms ? VK_IMAGE_LAYOUT_UNDEFINED : from, ms ? CA : to}); s.colorAttachmentCount = 1; s.pColorAttachments = &cr; }
    if (hasDepth) { dr = {uint32_t(a.size()), DA}; a.push_back({0, depthFormat, samples, VK_ATTACHMENT_LOAD_OP_CLEAR, ms ? drop : store, none, drop, VK_IMAGE_LAYOUT_UNDEFINED, ms ? DA : to}); s.pDepthStencilAttachment = &dr; }
    if (ms) { rr = {uint32_t(a.size()), CA}; a.push_back({0, color, VK_SAMPLE_COUNT_1_BIT, none, store, none, drop, from, to}); s.pResolveAttachments = &rr; }
    // Before: whatever read or wrote these images last. After: whoever samples the result.
    constexpr VkPipelineStageFlags attach = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT; constexpr VkAccessFlags wrote = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT, touch = wrote | VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT;
    VkSubpassDependency dep[] = {{VK_SUBPASS_EXTERNAL, 0, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | attach, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | attach, wrote, touch | VK_ACCESS_SHADER_READ_BIT, 0}, {0, VK_SUBPASS_EXTERNAL, attach, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, wrote, VK_ACCESS_SHADER_READ_BIT, 0}};
    VkRenderPassCreateInfo i{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO}; i.attachmentCount = uint32_t(a.size()); i.pAttachments = a.data(); i.subpassCount = 1; i.pSubpasses = &s; i.dependencyCount = to == VK_IMAGE_LAYOUT_PRESENT_SRC_KHR ? 1 : 2; i.pDependencies = dep; VkRenderPass p; check(vkCreateRenderPass(d, &i, nullptr, &p), "vkCreateRenderPass"); return p;
}
VkFramebuffer Renderer::framebuffer(VkRenderPass p, std::initializer_list<VkImageView> views, uint32_t w, uint32_t h) {
    VkFramebufferCreateInfo i{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO}; i.renderPass = p; i.attachmentCount = uint32_t(views.size()); i.pAttachments = views.begin(); i.width = w; i.height = h; i.layers = 1; VkFramebuffer f; check(vkCreateFramebuffer(d, &i, nullptr, &f), "vkCreateFramebuffer"); return f;
}
VkShaderModule Renderer::shader(const char *name) {
    auto code = shaderCode(name); VkShaderModuleCreateInfo i{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO}; i.codeSize = code.size() * 4; i.pCode = code.data(); VkShaderModule m; check(vkCreateShaderModule(d, &i, nullptr, &m), name); return m;
}

enum Input3 { noInput, meshInput, meshInstanced, instanced, gridInput };
enum Blend { opaque, premultiplied, additive, maximum };
enum Depth { noDepth, writes, tests, shadowDepth };

VkPipeline Renderer::pipeline(const char *v, const char *f, VkRenderPass rp, int input, bool strip, VkCullModeFlags cull, int blend, int depthMode, bool ms, VkPipelineLayout l) {
    VkShaderModule vm = shader(v), fm = f ? shader(f) : 0; VkPipelineShaderStageCreateInfo stages[2] = {{VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO}, {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO}}; stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT; stages[0].module = vm; stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT; stages[1].module = fm; stages[0].pName = stages[1].pName = "main";
    std::vector<VkVertexInputBindingDescription> b; std::vector<VkVertexInputAttributeDescription> a;
    if (input == meshInput || input == meshInstanced) { b.push_back({0, sizeof(Vertex), VK_VERTEX_INPUT_RATE_VERTEX}); a = {{0, 0, VK_FORMAT_R32G32B32_SFLOAT, 0}, {1, 0, VK_FORMAT_R16G16B16A16_SNORM, 12}, {2, 0, VK_FORMAT_R8G8B8A8_UNORM, 20}, {3, 0, VK_FORMAT_R8G8B8A8_UINT, 24}}; }
    if (input == gridInput) { b = {{0, 12, VK_VERTEX_INPUT_RATE_VERTEX}, {1, 16, VK_VERTEX_INPUT_RATE_INSTANCE}}; a = {{0, 0, VK_FORMAT_R32G32B32_SFLOAT, 0}, {4, 1, VK_FORMAT_R32G32B32A32_SFLOAT, 0}}; }
    if (input == meshInstanced || input == instanced) { b.push_back({1, sizeof(Instance), VK_VERTEX_INPUT_RATE_INSTANCE}); a.push_back({4, 1, VK_FORMAT_R32G32B32A32_SFLOAT, 0}); a.push_back({5, 1, VK_FORMAT_R32G32B32A32_SFLOAT, 16}); }
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO}; vi.vertexBindingDescriptionCount = uint32_t(b.size()); vi.pVertexBindingDescriptions = b.data(); vi.vertexAttributeDescriptionCount = uint32_t(a.size()); vi.pVertexAttributeDescriptions = a.data();
    VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO}; ia.topology = strip ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST; VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO}; vp.viewportCount = vp.scissorCount = 1;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO}; rs.cullMode = cull; rs.frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE; rs.lineWidth = 1; if (depthMode == shadowDepth) { rs.depthBiasEnable = VK_TRUE; rs.depthBiasConstantFactor = 2; rs.depthBiasSlopeFactor = 2.5f; rs.depthBiasClamp = g.biasClamp ? 0.02f : 0; }
    VkPipelineMultisampleStateCreateInfo mi{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO}; mi.rasterizationSamples = ms ? VK_SAMPLE_COUNT_4_BIT : VK_SAMPLE_COUNT_1_BIT;
    VkPipelineDepthStencilStateCreateInfo ds{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO}; ds.depthTestEnable = depthMode != noDepth; ds.depthWriteEnable = depthMode == writes || depthMode == shadowDepth; ds.depthCompareOp = depthMode == shadowDepth ? VK_COMPARE_OP_LESS_OR_EQUAL : VK_COMPARE_OP_GREATER_OR_EQUAL;
    VkPipelineColorBlendAttachmentState at{}; at.colorWriteMask = 15; at.blendEnable = blend != opaque; at.srcColorBlendFactor = at.srcAlphaBlendFactor = at.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE; at.dstColorBlendFactor = blend == premultiplied ? VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA : VK_BLEND_FACTOR_ONE; at.colorBlendOp = at.alphaBlendOp = blend == maximum ? VK_BLEND_OP_MAX : VK_BLEND_OP_ADD;
    VkPipelineColorBlendStateCreateInfo cb{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO}; cb.attachmentCount = f ? 1 : 0; cb.pAttachments = &at; VkDynamicState dy[] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR}; VkPipelineDynamicStateCreateInfo di{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO}; di.dynamicStateCount = 2; di.pDynamicStates = dy;
    VkGraphicsPipelineCreateInfo i{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO}; i.stageCount = f ? 2 : 1; i.pStages = stages; i.pVertexInputState = &vi; i.pInputAssemblyState = &ia; i.pViewportState = &vp; i.pRasterizationState = &rs; i.pMultisampleState = &mi; i.pDepthStencilState = &ds; i.pColorBlendState = &cb; i.pDynamicState = &di; i.layout = l; i.renderPass = rp;
    VkPipeline p; check(vkCreateGraphicsPipelines(d, g.cache, 1, &i, nullptr, &p), v); vkDestroyShaderModule(d, vm, nullptr); vkDestroyShaderModule(d, fm, nullptr); return p;
}
void Renderer::buildPipelines() {
    struct Spec { Pipe id; const char *v, *f; VkRenderPass pass; int input; bool strip; VkCullModeFlags cull; int blend, depth; bool ms; VkPipelineLayout shape; }; constexpr auto back = VK_CULL_MODE_BACK_BIT; constexpr auto both = VK_CULL_MODE_NONE;
    const Spec specs[] = {
        {sky, "skyVertex", "skyFragment", scenePass, noInput, false, both, opaque, tests, true, sceneShape}, {mountain, "mountainVertex", "mountainFragment", scenePass, meshInput, false, both, opaque, writes, true, sceneShape},
        {terrain, "terrainVertex", "terrainFragment", scenePass, gridInput, false, both, opaque, writes, true, sceneShape}, {object, "objectVertex", "objectFragment", scenePass, meshInstanced, false, back, opaque, writes, true, sceneShape},
        {character, "characterVertex", "characterFragment", scenePass, meshInput, false, back, opaque, writes, true, sceneShape}, {fur, "furVertex", "furFragment", scenePass, meshInput, false, back, opaque, writes, true, sceneShape},
        {ghost, "characterVertex", "ghostFragment", scenePass, meshInput, false, back, opaque, writes, true, sceneShape}, {particle, "particleVertex", "particleFragment", scenePass, instanced, true, both, premultiplied, tests, true, sceneShape},
        {snowfall, "snowfallVertex", "particleFragment", scenePass, noInput, true, both, premultiplied, tests, true, sceneShape}, {objectShadow, "objectShadowVertex", nullptr, shadowPass, meshInstanced, false, both, opaque, shadowDepth, false, sceneShape},
        {characterShadow, "characterShadowVertex", nullptr, shadowPass, meshInput, false, both, opaque, shadowDepth, false, sceneShape}, {trail, "trailVertex", "trailFragment", trailPass, instanced, true, both, maximum, noDepth, false, sceneShape},
        {trailClear, "trailClearVertex", "trailClearFragment", trailPass, noInput, true, both, opaque, noDepth, false, sceneShape}, {bloomFirst, "postVertex", "bloomDown", postPass, noInput, false, both, opaque, noDepth, false, postShape}, {bloomUp, "postVertex", "bloomUp", postKeep, noInput, false, both, additive, noDepth, false, postShape}};
    parallel(int(std::size(specs)) + 1, [&](int k) {
        if (k < int(std::size(specs))) { auto &s = specs[k]; pipes[s.id] = pipeline(s.v, s.f, s.pass, s.input, s.strip, s.cull, s.blend, s.depth, s.ms, s.shape); return; }
        VkComputePipelineCreateInfo c{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO}; c.stage = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO}; c.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT; c.stage.module = shader("bakeTerrain"); c.stage.pName = "main"; c.layout = bakeShape;
        check(vkCreateComputePipelines(d, g.cache, 1, &c, nullptr, &bake), "bakeTerrain"); vkDestroyShaderModule(d, c.stage.module, nullptr);
    });
}

// MARK: Screen

void Renderer::attach(ANativeWindow *w) { detach(); window = w; ANativeWindow_acquire(w); VkAndroidSurfaceCreateInfoKHR i{VK_STRUCTURE_TYPE_ANDROID_SURFACE_CREATE_INFO_KHR}; i.window = w; check(vkCreateAndroidSurfaceKHR(g.instance, &i, nullptr, &surface), "vkCreateAndroidSurfaceKHR"); makeSwapchain(); }
void Renderer::detach() { if (!window) return; idle(); dropSwapchain(); vkDestroySwapchainKHR(d, swapchain, nullptr); swapchain = 0; vkDestroySurfaceKHR(g.instance, surface, nullptr); surface = 0; ANativeWindow_release(window); window = nullptr; }
void Renderer::dropSwapchain() { for (auto f : swapFrames) vkDestroyFramebuffer(d, f, nullptr); for (auto v : swapViews) vkDestroyImageView(d, v, nullptr); for (auto s : rendered) vkDestroySemaphore(d, s, nullptr); swapFrames.clear(); swapViews.clear(); rendered.clear(); }

bool Renderer::makeSwapchain() {
    idle(); dropSwapchain(); VkSurfaceCapabilitiesKHR caps; if (vkGetPhysicalDeviceSurfaceCapabilitiesKHR(g.physical, surface, &caps) != VK_SUCCESS || caps.currentExtent.width == 0 || caps.currentExtent.width == UINT32_MAX) return false;
    uint32_t n = 0; vkGetPhysicalDeviceSurfaceFormatsKHR(g.physical, surface, &n, nullptr); std::vector<VkSurfaceFormatKHR> formats(n); vkGetPhysicalDeviceSurfaceFormatsKHR(g.physical, surface, &n, formats.data()); if (!n) return false;
    VkSurfaceFormatKHR best = formats[0]; for (auto want : {VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_R8G8B8A8_SRGB}) for (auto &f : formats) if (f.format == want && f.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) best = f;
    extent = caps.currentExtent; turn = caps.currentTransform; bool sideways = turn & (VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR | VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR); if (sideways) std::swap(extent.width, extent.height);      // the panel's own way up
    VkSwapchainCreateInfoKHR i{VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR}; i.surface = surface; i.minImageCount = max(3u, caps.minImageCount); if (caps.maxImageCount) i.minImageCount = min(i.minImageCount, caps.maxImageCount); i.imageFormat = best.format; i.imageColorSpace = best.colorSpace; i.imageExtent = extent; i.imageArrayLayers = 1; i.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    i.preTransform = turn; i.compositeAlpha = caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR ? VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR : VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR; i.presentMode = VK_PRESENT_MODE_FIFO_KHR; i.clipped = VK_TRUE; i.oldSwapchain = swapchain;
    VkSwapchainKHR made = 0; VkResult r = vkCreateSwapchainKHR(d, &i, nullptr, &made); vkDestroySwapchainKHR(d, swapchain, nullptr); swapchain = 0; if (r != VK_SUCCESS) return false; swapchain = made;
    if (best.format != swapFormat) { swapFormat = best.format; vkDestroyRenderPass(d, presentPass, nullptr); vkDestroyPipeline(d, pipes[present], nullptr); presentPass = pass(swapFormat, VK_FORMAT_UNDEFINED, VK_SAMPLE_COUNT_1_BIT, VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR); pipes[present] = pipeline("presentVertex", "compositeFragment", presentPass, noInput, false, VK_CULL_MODE_NONE, opaque, noDepth, false, postShape); }
    vkGetSwapchainImagesKHR(d, swapchain, &n, nullptr); std::vector<VkImage> images(n); vkGetSwapchainImagesKHR(d, swapchain, &n, images.data());
    for (auto im : images) { Image m; m.image = im; m.format = swapFormat; swapViews.push_back(g.view(m, 0, 1, VK_IMAGE_VIEW_TYPE_2D)); swapFrames.push_back(framebuffer(presentPass, {swapViews.back()}, extent.width, extent.height)); VkSemaphoreCreateInfo s{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO}; VkSemaphore x; check(vkCreateSemaphore(d, &s, nullptr, &x), "vkCreateSemaphore"); rendered.push_back(x); }
    uint32_t w = sideways ? extent.height : extent.width, h = sideways ? extent.width : extent.height; float cap = std::sqrt(min(1.f, 4200000.f / (float(w) * float(h)))); makeTargets(uint32_t(float(w) * cap), uint32_t(float(h) * cap));
    note("Screen %ux%u, turned %d, %u images, drawing at %ux%u", w, h, int(turn), n, full.width, full.height); return true;
}
void Renderer::dropTargets() {
    if (!hdr.image) return; vkDestroyFramebuffer(d, sceneFrame, nullptr); vkDestroyDescriptorPool(d, postPool, nullptr); for (auto &b : bloom) { vkDestroyFramebuffer(d, b.frame, nullptr); vkDestroyFramebuffer(d, b.keep, nullptr); g.destroy(b.image); } for (auto *m : {&hdr, &msaa, &depth}) g.destroy(*m);
}
void Renderer::makeTargets(uint32_t w, uint32_t h) {
    if (full.width == w && full.height == h) return; dropTargets(); full = {w, h}; constexpr auto C = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT, Z = VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT, S = VK_IMAGE_USAGE_SAMPLED_BIT, T = VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT;
    hdr = g.image(g.hdr, w, h, C | S); msaa = g.image(g.hdr, w, h, C | T, 1, 1, VK_SAMPLE_COUNT_4_BIT); depth = g.image(VK_FORMAT_D32_SFLOAT, w, h, Z | T, 1, 1, VK_SAMPLE_COUNT_4_BIT); sceneFrame = framebuffer(scenePass, {msaa.view, depth.view, hdr.view}, w, h);
    VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 2 * (bloomLevels + 1)}; VkDescriptorPoolCreateInfo pi{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO}; pi.maxSets = bloomLevels + 1; pi.poolSizeCount = 1; pi.pPoolSizes = &size; check(vkCreateDescriptorPool(d, &pi, nullptr, &postPool), "vkCreateDescriptorPool");
    for (int i = 0; i < bloomLevels; i++) { uint32_t bw = max(1u, w >> (i + 1)), bh = max(1u, h >> (i + 1)); bloom[i].image = g.image(g.hdr, bw, bh, C | S); bloom[i].frame = framebuffer(postPass, {bloom[i].image.view}, bw, bh); bloom[i].keep = framebuffer(postKeep, {bloom[i].image.view}, bw, bh); }
    auto make = [&](const Image &a, const Image &b) {
        VkDescriptorSet s; VkDescriptorSetAllocateInfo ai{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO}; ai.descriptorPool = postPool; ai.descriptorSetCount = 1; ai.pSetLayouts = &postLayout; check(vkAllocateDescriptorSets(d, &ai, &s), "vkAllocateDescriptorSets");
        VkDescriptorImageInfo in[] = {{smooth, a.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL}, {smooth, b.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL}}; VkWriteDescriptorSet x{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET}; x.dstSet = s; x.descriptorCount = 1; x.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        for (uint32_t k = 0; k < 2; k++) { x.dstBinding = k; x.pImageInfo = &in[k]; vkUpdateDescriptorSets(d, 1, &x, 0, nullptr); } return s; };
    hdrSet = make(hdr, bloom[0].image); for (auto &b : bloom) b.set = make(b.image, b.image);
}

// MARK: Frame helpers

uint32_t Renderer::upload(const void *data, size_t bytes) {
    VkDeviceSize start = arenaAt; if (start + bytes > arenaSize) fail("Frame arena exhausted"); memcpy(arena.data + VkDeviceSize(now) * arenaSize + start, data, bytes); arenaAt = (start + bytes + 255) & ~VkDeviceSize(255); return uint32_t(VkDeviceSize(now) * arenaSize + start);
}
void Renderer::bind(VkCommandBuffer c, const Geometry &m, bool w) {
    if (boundGeometry == &m && wide == w) return; if (boundGeometry != &m) { VkDeviceSize zero = 0; vkCmdBindVertexBuffers(c, 0, 1, &m.vertices.buffer, &zero); }
    vkCmdBindIndexBuffer(c, m.indices.buffer, 0, w ? VK_INDEX_TYPE_UINT32 : VK_INDEX_TYPE_UINT16); boundGeometry = &m; wide = w;
}
void Renderer::drawMesh(VkCommandBuffer c, const Geometry &geometry, const Mesh &m, uint32_t instances) { if (!m.count || !instances) return; bind(c, geometry, m.wide); vkCmdDrawIndexed(c, m.count, instances, m.first, m.base, 0); }
void Renderer::drawList(VkCommandBuffer c, const Geometry &geometry, const Mesh &m, const std::vector<Instance> &list) { if (!m.count || list.empty()) return; VkDeviceSize at = upload(list); vkCmdBindVertexBuffers(c, 1, 1, &arena.buffer, &at); drawMesh(c, geometry, m, uint32_t(list.size())); }

/// Shrinks the picture when the GPU cannot hold the frame rate, and grows it back when it can.
/// With the display setting the pace, time spent on a frame includes waiting, and looks nearly full however light the work is. So only frames that
/// really finish late shrink the picture. Growing back is a careful try, repeated less often each time it fails.
void Renderer::adapt() {
    if (!queries || !ring[now].timed) return; uint64_t t[3]; if (vkGetQueryPoolResults(d, queries, uint32_t(now * 3), 3, sizeof t, t, 8, VK_QUERY_RESULT_64_BIT) != VK_SUCCESS) return;
    double start = double(t[0]) * g.tick, end = double(t[1]) * g.tick, shown = double(t[2]) * g.tick; float ms = float(end - max(start, lastEnd)), gap = float(shown - lastEnd); lastEnd = shown; if (!(ms > 0 && ms < 200 && gap > 0)) return;
    gpuTime += (ms - gpuTime) * 0.06f; pace += (min(gap / budget, 1.5f) - pace) * 0.06f; if (!dynamic) { scale = 1; return; }      // one long hiccup is not a slow GPU
    if (pace > 1.03f && gpuTime > budget * 0.85f) { if (calm > 0) patience = min(patience * 2, 7200); calm = 0; scale = max(0.55f, scale - 0.004f); }
    else if (scale < 1 && ++calm > patience) { calm = 1; scale = min(1.f, scale + 0.03f); }
}
Renderer::Drawn Renderer::prepare(const Visual &v) {
    auto &rig = models.rigs[size_t(v.character)]; CharacterUniforms u{}; for (int i = 0; i < 8; i++) u.bones[i] = v.bones[i]; u.eye = rig.eye; u.eyeSize = rig.eyeSize; u.gaze = rig.gaze; u.iris = rig.iris; u.coat = rig.coat; u.ghost = {float(v.ghost), 0, 0, 0};
    Drawn o; o.mesh = models.bodies[v.character]; o.pelt = models.pelts[v.character]; o.uniforms = upload(&u, sizeof u); o.layers = v.ghost ? 0 : int(rig.coat.z); o.hasScarf = v.scarf.size() == 18; if (o.hasScarf) o.scarf = upload(v.scarf); return o;
}
void Renderer::visit(World &w, int i, const Frustum &f, V3 eye) {
    auto &n = w.nodes[size_t(i)]; if (!f.contains(n.lo, n.hi)) return; V3 near{clamp(eye.x, n.lo.x, n.hi.x), clamp(eye.y, n.lo.y, n.hi.y), clamp(eye.z, n.lo.z, n.hi.z)};
    if (n.count && distance(near, eye) < n.size * 2) for (int k = 0; k < n.count; k++) visit(w, n.children[k], f, eye); else chunks.push_back({n.x, n.z, n.size, n.size * 0.05f});
}

/// Sorts everything in view into detail levels, and everything that casts a shadow into cascades.
void Renderer::cull(World &w, const SceneFrame &s, const M4 &vp, const V3 centers[2], const float radii[2]) {
    for (auto &l : visible) for (auto &x : l) x.clear(); for (auto &l : casting) for (auto &x : l) x.clear(); for (auto &l : powerLists) l.clear(); for (auto &l : propLists) l.clear(); spires.clear(); bushes.clear(); fishes.clear(); chunks.clear();
    Frustum f(vp); const Course &course = w.course; const bool wild = course.spec.landscape.style == 1; V3 sun = w.theme.sun; int first = max(0, int((Course::startMargin - s.camera.z - 60) / World::rowSize)), last = min(int(w.rows.size()) - 1, int((Course::startMargin - s.camera.z + (wild ? 600 : 900)) / World::rowSize));
    for (int row = first; row <= last; row++) for (auto &o : w.rows[size_t(row)]) {
        V3 p = o.position, mid = p + V3{0, o.height * 0.5f, 0}; float away = distance(mid, s.camera); bool tree = o.kind == Kind::tree, iced = o.kind == Kind::ice, built = o.look == Look::cabin || o.look == Look::snowman; float grown = tree && wild ? 1.3f : 1, size = tree || iced ? o.height * grown : built ? 1 : o.radius * 1.12f;
        Instance inst{V4(p, o.yaw), {size, size, built ? 0.5f : o.variant, tree || built || iced ? 0.f : -1.f}};
        if (away < 200 && !iced) for (int c = 0; c < 2; c++) { V3 off = mid - centers[c]; if (length(off - sun * dot(off, sun)) < radii[c] * 1.42f + o.height * 0.5f) casting[c][int(o.look)].push_back(inst); }
        if (!f.contains(mid, max(o.height * 0.62f * grown * grown, o.radius * 1.3f))) continue;
        // Never let something between the camera and the racer fill the screen.
        if (p.z > s.racer.z + 0.8f && length(p.x - s.camera.x, p.z - s.camera.z) < (tree ? o.height * 0.24f * grown * grown : o.radius * 1.2f) + 1.2f) continue;
        if (iced) spires.push_back(inst); else visible[int(o.look)][away < (tree ? 36 / grown : 45) ? 0 : away < 130 / (grown * grown) ? 1 : 2].push_back(inst);
    }
    for (int row = first; row < min(int(w.shrubs.size()), first + 6); row++) for (auto &i : w.shrubs[size_t(row)]) if (distance(i.a.xyz(), s.camera) < (wild ? 90 : 75) && f.contains(i.a.xyz(), 1)) bushes.push_back(i);
    for (size_t i = 0; i < course.fish.size(); i++) if (!(i < s.collected.size() && s.collected[i])) {
        V3 at = course.fish[i]; const Flying *fly = nullptr; for (auto &q : s.pulled) if (q.fish == int(i)) fly = &q;
        if (fly) {      // nose first, wriggling, and shrinking as it is swallowed
            V3 p = fly->place.xyz(), to = s.racer - p; float k = fly->place.w, size = 1.15f * (1 - 0.55f * smoothstep(0.7f, 1, k)), facing = std::atan2(-to.x, -to.z) + sin(s.time * 34 + at.z) * 0.35f, idle = s.time * 2.2f + at.z * 0.3f;
            fishes.push_back({V4(p, idle + wrapAngle(facing - idle) * smoothstep(0, 0.3f, k)), {size, size, 0.5f, 0.95f}});
        } else if (std::fabs(at.z - s.camera.z) < 260 && f.contains(at, 0.7f)) fishes.push_back({V4(at + V3{0, sin(s.time * 2.4f + at.z) * 0.1f, 0}, s.time * 2.2f + at.z * 0.3f), {1.15f, 1.15f, 0.5f, 0.75f}});
    }
    for (size_t i = 0; i < course.powerUps.size(); i++) if (auto &p = course.powerUps[i]; !(i < s.taken.size() && s.taken[i]) && f.contains(p.position, 1)) powerLists[p.kind].push_back({V4(p.position + V3{0, 0.12f * sin(s.time * 3 + p.position.z), 0}, sin(s.time * 1.8f) * 0.9f), {1.15f, 1.15f, 0.5f, 1.15f}});
    for (auto &p : w.props) if (f.contains(p.at.a.xyz() + V3{0, 2, 0}, p.mesh > 1 ? 24 : 3)) propLists[p.mesh].push_back(p.at);
    for (int r : w.roots) visit(w, r, f, s.camera);
}

// MARK: Drawing

bool Renderer::draw(World &w, const SceneFrame &s) {
    if (!surface || (!swapchain && !makeSwapchain())) return false; Frame &fr = ring[now]; check(vkWaitForFences(d, 1, &fr.done, VK_TRUE, UINT64_MAX), "vkWaitForFences");
    uint32_t image = 0; VkResult got = vkAcquireNextImageKHR(d, swapchain, UINT64_MAX, fr.acquired, 0, &image);
    if (got == VK_ERROR_OUT_OF_DATE_KHR) { makeSwapchain(); return false; } if (got == VK_ERROR_SURFACE_LOST_KHR) return false; check(got, "vkAcquireNextImageKHR");
    adapt(); vkResetFences(d, 1, &fr.done); vkResetCommandPool(d, fr.pool, 0); arenaAt = 0; const Theme &t = w.theme; const Course &course = w.course;

    uint32_t vw = uint32_t(float(full.width) * scale), vh = uint32_t(float(full.height) * scale); V2 uvScale{float(vw) / float(full.width), float(vh) / float(full.height)}; float aspect = float(full.width) / float(full.height);
    V3 fwd = normalize(s.forward), right = normalize(cross(fwd, {0, 1, 0})), up = (M4::rotate(s.roll, fwd) * V4(cross(right, fwd), 0)).xyz(); M4 vp = M4::perspective(s.fov, aspect, 0.12f, 2400) * M4::look(s.camera, fwd, up); float front = s.racer.z - 6;

    // Shadow cascades, snapped to whole texels so edges do not crawl.
    const V3 centers[2] = {s.camera + fwd * 15, s.camera + fwd * 82}; const float radii[2] = {20, 95}; FrameUniforms u; u.viewProj = vp; u.invViewProj = vp.inverse();
    for (int i = 0; i < 2; i++) { M4 v = M4::look({}, -t.sun); V3 c = (v * V4(centers[i], 1)).xyz(); float texel = 2 * radii[i] / float(shadowSize); c.x = std::round(c.x / texel) * texel; c.y = std::round(c.y / texel) * texel; u.shadow[i] = M4::ortho(radii[i], radii[i] * 1.6f + 30) * M4::translate(-c) * v; }
    auto &land = course.spec.landscape; u.camera = V4(s.camera, s.time); u.sun = V4(t.sun, t.power); u.racer = V4(s.racer, s.speed); u.camRight = V4(normalize(cross(fwd, up)), aspect); u.camUp = V4(up, course.length()); u.field = {Course::minX, Course::startMargin, float(Course::columns), float(course.rows)}; u.trail = {front, 0, 0, 0};
    u.sunColor = V4(t.sunColor, 0); u.ambient = V4(t.ambient, t.haze); u.horizon = V4(t.horizon, t.clouds); u.glow = V4(t.glow, float(land.style)); u.zenith = V4(t.zenith, t.night); u.rock = V4(land.rock, land.bare);
    uint32_t frameAt = upload(&u, sizeof u); Drawn player = prepare(s.player), other; if (s.ghost) other = prepare(*s.ghost); cull(w, s, vp, centers, radii); const std::vector<Instance> still{{{0, 0, 0, 0}, {1, 1, 0.5f, 0}}};

    VkCommandBuffer c = fr.commands; VkCommandBufferBeginInfo bi{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}; bi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT; vkBeginCommandBuffer(c, &bi); if (queries) { vkCmdResetQueryPool(c, queries, uint32_t(now * 3), 3); vkCmdWriteTimestamp(c, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, queries, uint32_t(now * 3)); }
    auto begin = [&](VkRenderPass p, VkFramebuffer f, uint32_t fw, uint32_t fh, uint32_t clears, const VkClearValue *values) {
        VkRenderPassBeginInfo i{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO}; i.renderPass = p; i.framebuffer = f; i.renderArea.extent = {fw, fh}; i.clearValueCount = clears; i.pClearValues = values; vkCmdBeginRenderPass(c, &i, VK_SUBPASS_CONTENTS_INLINE);
        VkViewport v{0, float(fh), float(fw), -float(fh), 0, 1}; vkCmdSetViewport(c, 0, 1, &v); VkRect2D r{{0, 0}, {fw, fh}}; vkCmdSetScissor(c, 0, 1, &r); boundGeometry = nullptr;      // y points up, as in the shaders this is ported from
    };
    auto use = [&](Pipe p) { vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_GRAPHICS, pipes[p]); }; auto scene = [&](uint32_t who) { uint32_t at[] = {frameAt, who}; vkCmdBindDescriptorSets(c, VK_PIPELINE_BIND_POINT_GRAPHICS, sceneShape, 0, 1, &w.set, 2, at); }; auto push = [&](V4 v) { vkCmdPushConstants(c, sceneShape, VK_SHADER_STAGE_VERTEX_BIT, 0, 16, &v); };
    auto instances = [&](uint32_t offset) { VkDeviceSize at = offset; vkCmdBindVertexBuffers(c, 1, 1, &arena.buffer, &at); }; const Geometry &M = models.geometry, &W = w.geometry; const int art = land.style;
    // Stretches that begin less than `reach` metres ahead and are not yet behind the camera.
    auto large = [&](const std::vector<Mesh> &list, float reach) { for (size_t i = 0; i < list.size(); i++) if (float(i) * Course::stretch < reach - s.camera.z && float(i + 1) * Course::stretch > -s.camera.z - 45) drawList(c, W, list[i], still); };
    auto drawCharacter = [&](const Drawn &r) {
        drawMesh(c, M, r.mesh, 1); if (!r.hasScarf) return; bind(c, M, false); VkDeviceSize at = r.scarf; vkCmdBindVertexBuffers(c, 0, 1, &arena.buffer, &at); vkCmdDrawIndexed(c, models.ribbon.count, 1, models.ribbon.first, 0, 0); boundGeometry = nullptr;
    };

    for (int k = 0; k < 2; k++) {
        VkClearValue far{}; far.depthStencil.depth = 1; begin(shadowPass, shadowFrames[k], shadowSize, shadowSize, 1, &far); scene(player.uniforms); push({float(k), 0, 0, 0}); use(objectShadow);
        for (int i = 0; i < lookCount; i++) drawList(c, M, models.scenery[art][i][k == 1 && art == 1 ? 2 : 1], casting[k][i]); drawList(c, M, models.spire[art], spires); large(w.structures, 200); large(w.details, k == 0 ? 45 : 110);
        if (k == 0) { for (int i = 0; i < 2; i++) { drawList(c, M, models.flags[i], propLists[i]); drawList(c, W, w.gates[i], propLists[i + 2]); } drawList(c, M, models.fish, fishes); for (int i = 0; i < 3; i++) drawList(c, M, models.powers[i], powerLists[i]); }
        use(characterShadow); drawCharacter(player); vkCmdEndRenderPass(c);
    }

    // Press the new trail into the snow and wipe the strip about to be reused.
    bool restart = s.resetTrail || clearedTo == INFINITY || std::fabs(front - clearedTo) > 50, moved = !restart && front < clearedTo;
    if (restart || moved || !s.stamps.empty()) {
        VkClearValue flat{}; begin(restart ? trailStart : trailPass, trailFrame, 2048, 1024, 1, &flat); scene(player.uniforms); if (moved) { use(trailClear); push({front, clearedTo, 0, 0}); vkCmdDraw(c, 4, 2, 0, 0); }
        if (!s.stamps.empty()) { use(trail); instances(upload(s.stamps)); for (float k : {0.f, 1.f}) { push({k, 0, 0, 0}); vkCmdDraw(c, 4, uint32_t(s.stamps.size()), 0, 0); } } vkCmdEndRenderPass(c);
    }
    clearedTo = restart ? front : min(clearedTo, front);

    VkClearValue clears[3]{}; begin(scenePass, sceneFrame, full.width, full.height, 2, clears); VkViewport view{0, float(vh), float(vw), -float(vh), 0, 1}; vkCmdSetViewport(c, 0, 1, &view); VkRect2D cut{{0, 0}, {vw, vh}}; vkCmdSetScissor(c, 0, 1, &cut);
    // Roughly front to back, so hidden pixels are never shaded.
    scene(player.uniforms); if (!s.hidesPlayer) { use(character); drawCharacter(player); if (player.layers) { use(fur); drawMesh(c, M, player.pelt, uint32_t(player.layers)); } } if (s.ghost) { scene(other.uniforms); use(ghost); drawCharacter(other); }
    use(object); for (int i = 0; i < lookCount; i++) drawList(c, M, models.scenery[art][i][0], visible[i][0]); drawList(c, M, models.fish, fishes); for (int i = 0; i < 3; i++) drawList(c, M, models.powers[i], powerLists[i]);
    for (int i = 0; i < 2; i++) drawList(c, M, models.flags[i], propLists[i]); drawList(c, M, models.spire[art], spires); for (int l = 1; l < 3; l++) for (int i = 0; i < lookCount; i++) drawList(c, M, models.scenery[art][i][l], visible[i][l]); drawList(c, M, models.shrub[art], bushes);
    for (int i = 0; i < 2; i++) drawList(c, W, w.gates[i], propLists[i + 2]); large(w.structures, 900); large(w.details, 120); large(w.towers, 650); drawList(c, W, w.paint, still);
    if (!chunks.empty()) { use(terrain); VkDeviceSize zero = 0; vkCmdBindVertexBuffers(c, 0, 1, &gridVertices.buffer, &zero); vkCmdBindIndexBuffer(c, gridIndices.buffer, 0, VK_INDEX_TYPE_UINT16); instances(upload(chunks)); vkCmdDrawIndexed(c, grid.count, uint32_t(chunks.size()), 0, 0, 0); boundGeometry = nullptr; }
    use(mountain); drawMesh(c, W, w.peaks, 1); use(sky); vkCmdDraw(c, 3, 1, 0, 0); if (!s.particles.empty()) { use(particle); instances(upload(s.particles)); vkCmdDraw(c, 4, uint32_t(s.particles.size()), 0, 0); } use(snowfall); vkCmdDraw(c, 4, uint32_t(t.flakes), 0, 0); vkCmdEndRenderPass(c);

    auto post = [&](Pipe p, VkRenderPass rp, VkFramebuffer f, uint32_t fw, uint32_t fh, VkDescriptorSet set, const Image &from, V2 k, float amount) {
        PostUniforms q{k, {1 / float(from.width), 1 / float(from.height)}, amount, s.speed, s.flash, s.time, {1, 0, 0, 1}, swapFormat == VK_FORMAT_R8G8B8A8_SRGB ? 0 : 1};
        if (p == present) q.turn = turn == VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR ? V4{0, 1, -1, 0} : turn == VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR ? V4{0, -1, 1, 0} : turn == VK_SURFACE_TRANSFORM_ROTATE_180_BIT_KHR ? V4{-1, 0, 0, -1} : V4{1, 0, 0, 1};
        begin(rp, f, fw, fh, 0, nullptr); use(p); vkCmdBindDescriptorSets(c, VK_PIPELINE_BIND_POINT_GRAPHICS, postShape, 0, 1, &set, 0, nullptr); vkCmdPushConstants(c, postShape, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof q, &q); vkCmdDraw(c, 3, 1, 0, 0); vkCmdEndRenderPass(c);
    };
    for (int i = 0; i < bloomLevels; i++) { auto &b = bloom[i]; if (i == 0) post(bloomFirst, postPass, b.frame, b.image.width, b.image.height, hdrSet, hdr, uvScale, 1.9f); else post(bloomFirst, postPass, b.frame, b.image.width, b.image.height, bloom[i - 1].set, bloom[i - 1].image, {1, 1}, 0); }
    for (int i = bloomLevels - 1; i > 0; i--) { auto &b = bloom[i - 1]; post(bloomUp, postKeep, b.keep, b.image.width, b.image.height, bloom[i].set, bloom[i].image, {1, 1}, 0); }
    // The scene goes to the GPU on its own, so that it never waits for the display to hand back an image.
    if (queries) vkCmdWriteTimestamp(c, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, queries, uint32_t(now * 3 + 1)); check(vkEndCommandBuffer(c), "vkEndCommandBuffer");
    VkSubmitInfo first{VK_STRUCTURE_TYPE_SUBMIT_INFO}; first.commandBufferCount = 1; first.pCommandBuffers = &fr.commands; g.submit(first, VK_NULL_HANDLE); c = fr.finish; vkBeginCommandBuffer(c, &bi);
    post(present, presentPass, swapFrames[image], extent.width, extent.height, hdrSet, hdr, uvScale, 0);
    if (queries) vkCmdWriteTimestamp(c, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, queries, uint32_t(now * 3 + 2)); fr.timed = queries != 0; check(vkEndCommandBuffer(c), "vkEndCommandBuffer");

    VkPipelineStageFlags at = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT; VkSubmitInfo si{VK_STRUCTURE_TYPE_SUBMIT_INFO}; si.waitSemaphoreCount = 1; si.pWaitSemaphores = &fr.acquired; si.pWaitDstStageMask = &at; si.commandBufferCount = 1; si.pCommandBuffers = &c; si.signalSemaphoreCount = 1; si.pSignalSemaphores = &rendered[image]; g.submit(si, fr.done); now = (now + 1) % frames;
    VkPresentInfoKHR pi{VK_STRUCTURE_TYPE_PRESENT_INFO_KHR}; pi.waitSemaphoreCount = 1; pi.pWaitSemaphores = &rendered[image]; pi.swapchainCount = 1; pi.pSwapchains = &swapchain; pi.pImageIndices = &image; VkResult r; { std::lock_guard l(g.queueLock); r = vkQueuePresentKHR(g.queue, &pi); }
    if (r == VK_ERROR_OUT_OF_DATE_KHR || r == VK_SUBOPTIMAL_KHR) makeSwapchain(); return true;
}
