#include "gpu.h"
#include <algorithm>
#include <android/log.h>
#include <cstdarg>
#include <cstdlib>
#include <cstring>
#include <vulkan/vulkan_android.h>

void note(const char *format, ...) { va_list a; va_start(a, format); __android_log_vprint(ANDROID_LOG_INFO, "Snowbelly", format, a); va_end(a); }
void fail(const std::string &why) { __android_log_print(ANDROID_LOG_FATAL, "Snowbelly", "%s", why.c_str()); __android_log_assert(nullptr, "Snowbelly", "%s", why.c_str()); abort(); }
void check(VkResult r, const char *what) { if (r < 0) fail(std::string(what) + " failed: " + std::to_string(r)); }

Gpu::Gpu(const std::string &folder) {
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO}; app.pApplicationName = "Snowbelly"; app.apiVersion = VK_API_VERSION_1_1;
    std::vector<const char *> layers, extensions{VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_ANDROID_SURFACE_EXTENSION_NAME};
#ifdef CHECK_VULKAN
    uint32_t n = 0; vkEnumerateInstanceLayerProperties(&n, nullptr); std::vector<VkLayerProperties> found(n); vkEnumerateInstanceLayerProperties(&n, found.data());
    for (auto &l : found) if (!strcmp(l.layerName, "VK_LAYER_KHRONOS_validation")) layers.push_back("VK_LAYER_KHRONOS_validation");
    note("Vulkan validation: %s", layers.empty() ? "not available" : "on"); if (!layers.empty()) { extensions.push_back(VK_EXT_DEBUG_UTILS_EXTENSION_NAME); extensions.push_back(VK_EXT_VALIDATION_FEATURES_EXTENSION_NAME); }
#endif
    VkInstanceCreateInfo ci{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO}; ci.pApplicationInfo = &app; ci.enabledLayerCount = uint32_t(layers.size()); ci.ppEnabledLayerNames = layers.data(); ci.enabledExtensionCount = uint32_t(extensions.size()); ci.ppEnabledExtensionNames = extensions.data();
#ifdef CHECK_VULKAN
    VkDebugUtilsMessengerCreateInfoEXT log{VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT}; log.messageSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT; log.messageType = VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT;
    log.pfnUserCallback = [](VkDebugUtilsMessageSeverityFlagBitsEXT, VkDebugUtilsMessageTypeFlagsEXT, const VkDebugUtilsMessengerCallbackDataEXT *d, void *) -> VkBool32 { note("VULKAN %s", d->pMessage); return VK_FALSE; };
    VkValidationFeatureEnableEXT sync = VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT; VkValidationFeaturesEXT more{VK_STRUCTURE_TYPE_VALIDATION_FEATURES_EXT}; more.enabledValidationFeatureCount = 1; more.pEnabledValidationFeatures = &sync; more.pNext = &log; if (!layers.empty()) ci.pNext = &more;
#endif
    check(vkCreateInstance(&ci, nullptr, &instance), "vkCreateInstance");
#ifdef CHECK_VULKAN
    if (!layers.empty()) { VkDebugUtilsMessengerEXT m; auto make = reinterpret_cast<PFN_vkCreateDebugUtilsMessengerEXT>(vkGetInstanceProcAddr(instance, "vkCreateDebugUtilsMessengerEXT")); if (make) make(instance, &log, nullptr, &m); }
#endif
    uint32_t count = 1; vkEnumeratePhysicalDevices(instance, &count, &physical); if (!physical) fail("No Vulkan GPU");
    vkGetPhysicalDeviceProperties(physical, &properties); vkGetPhysicalDeviceMemoryProperties(physical, &memory);

    uint32_t families = 0; vkGetPhysicalDeviceQueueFamilyProperties(physical, &families, nullptr); std::vector<VkQueueFamilyProperties> q(families); vkGetPhysicalDeviceQueueFamilyProperties(physical, &families, q.data());
    VkQueueFlags need = VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT; family = families; for (uint32_t i = 0; i < families; i++) if ((q[i].queueFlags & need) == need) { family = i; break; }
    if (family == families) fail("No usable Vulkan queue");
    tick = q[family].timestampValidBits ? properties.limits.timestampPeriod * 1e-6f : 0;
    VkPhysicalDeviceFeatures has{}, use{}; vkGetPhysicalDeviceFeatures(physical, &has); use.depthBiasClamp = has.depthBiasClamp; biasClamp = has.depthBiasClamp;
    float priority = 1; VkDeviceQueueCreateInfo qi{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO}; qi.queueFamilyIndex = family; qi.queueCount = 1; qi.pQueuePriorities = &priority;
    const char *swap = VK_KHR_SWAPCHAIN_EXTENSION_NAME; VkDeviceCreateInfo di{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO}; di.queueCreateInfoCount = 1; di.pQueueCreateInfos = &qi; di.enabledExtensionCount = 1; di.ppEnabledExtensionNames = &swap; di.pEnabledFeatures = &use;
    check(vkCreateDevice(physical, &di, nullptr, &device), "vkCreateDevice"); vkGetDeviceQueue(device, family, 0, &queue);

    VkFormatFeatureFlags want = VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND_BIT | VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT; VkFormatProperties f; vkGetPhysicalDeviceFormatProperties(physical, hdr, &f);
    VkImageFormatProperties ip; bool msaa = vkGetPhysicalDeviceImageFormatProperties(physical, hdr, VK_IMAGE_TYPE_2D, VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT, 0, &ip) == VK_SUCCESS && ip.sampleCounts & VK_SAMPLE_COUNT_4_BIT;
    if ((f.optimalTilingFeatures & want) != want || !msaa) hdr = VK_FORMAT_R16G16B16A16_SFLOAT;
    note("GPU %s, driver %x, Vulkan %u.%u, colour %s", properties.deviceName, properties.driverVersion, VK_VERSION_MAJOR(properties.apiVersion), VK_VERSION_MINOR(properties.apiVersion), hdr == VK_FORMAT_R16G16B16A16_SFLOAT ? "16-bit" : "packed");

    // Drivers check that a saved cache is theirs, and ignore it otherwise.
    cacheFile = folder + "/pipelines"; std::vector<uint8_t> saved; if (FILE *in = fopen(cacheFile.c_str(), "rb")) { uint8_t b[8192]; for (size_t n; (n = fread(b, 1, sizeof b, in)) > 0;) saved.insert(saved.end(), b, b + n); fclose(in); }
    VkPipelineCacheCreateInfo pc{VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO}; pc.initialDataSize = saved.size(); pc.pInitialData = saved.data();
    if (vkCreatePipelineCache(device, &pc, nullptr, &cache) != VK_SUCCESS) { pc.initialDataSize = 0; check(vkCreatePipelineCache(device, &pc, nullptr, &cache), "vkCreatePipelineCache"); }
}
Gpu::~Gpu() { vkDestroyPipelineCache(device, cache, nullptr); vkDestroyDevice(device, nullptr); vkDestroyInstance(instance, nullptr); }
void Gpu::saveCache() {
    size_t n = 0; vkGetPipelineCacheData(device, cache, &n, nullptr); std::vector<uint8_t> d(n); if (vkGetPipelineCacheData(device, cache, &n, d.data()) != VK_SUCCESS) return;
    std::string temp = cacheFile + ".new"; if (FILE *f = fopen(temp.c_str(), "wb")) { bool ok = fwrite(d.data(), 1, n, f) == n; ok = fclose(f) == 0 && ok; if (ok) rename(temp.c_str(), cacheFile.c_str()); }
}

uint32_t Gpu::pick(uint32_t bits, VkMemoryPropertyFlags want, VkMemoryPropertyFlags wish) const {
    for (VkMemoryPropertyFlags f : {want | wish, want}) for (uint32_t i = 0; i < memory.memoryTypeCount; i++) if (bits & 1u << i && (memory.memoryTypes[i].propertyFlags & f) == f) return i;
    fail("No suitable memory");
}
Buffer Gpu::buffer(VkDeviceSize size, VkBufferUsageFlags usage) {
    Buffer b; b.size = std::max<VkDeviceSize>(size, 4); VkBufferCreateInfo ci{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO}; ci.size = b.size; ci.usage = usage; check(vkCreateBuffer(device, &ci, nullptr, &b.buffer), "vkCreateBuffer");
    VkMemoryRequirements r; vkGetBufferMemoryRequirements(device, b.buffer, &r); VkMemoryAllocateInfo a{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO}; a.allocationSize = r.size;
    a.memoryTypeIndex = pick(r.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    check(vkAllocateMemory(device, &a, nullptr, &b.memory), "vkAllocateMemory"); check(vkBindBufferMemory(device, b.buffer, b.memory, 0), "vkBindBufferMemory"); void *p; check(vkMapMemory(device, b.memory, 0, VK_WHOLE_SIZE, 0, &p), "vkMapMemory"); b.data = static_cast<uint8_t *>(p); return b;
}
Image Gpu::image(VkFormat format, uint32_t w, uint32_t h, VkImageUsageFlags usage, uint32_t layers, uint32_t mips, VkSampleCountFlagBits samples) {
    Image m; m.width = w; m.height = h; m.layers = layers; m.mips = mips; m.format = format; VkImageCreateInfo ci{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO}; ci.imageType = VK_IMAGE_TYPE_2D; ci.format = format; ci.extent = {w, h, 1}; ci.mipLevels = mips; ci.arrayLayers = layers; ci.samples = samples; ci.usage = usage;
    check(vkCreateImage(device, &ci, nullptr, &m.image), "vkCreateImage"); VkMemoryRequirements r; vkGetImageMemoryRequirements(device, m.image, &r); VkMemoryAllocateInfo a{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO}; a.allocationSize = r.size;
    // Transient images live only in the GPU's tile memory where it can manage that: no bandwidth, no RAM.
    a.memoryTypeIndex = pick(r.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, usage & VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT ? VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT : 0);
    check(vkAllocateMemory(device, &a, nullptr, &m.memory), "vkAllocateMemory"); check(vkBindImageMemory(device, m.image, m.memory, 0), "vkBindImageMemory"); m.view = view(m, 0, layers, layers > 1 ? VK_IMAGE_VIEW_TYPE_2D_ARRAY : VK_IMAGE_VIEW_TYPE_2D); return m;
}
VkImageView Gpu::view(const Image &m, uint32_t layer, uint32_t layers, VkImageViewType type) {
    VkImageViewCreateInfo ci{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO}; ci.image = m.image; ci.viewType = type; ci.format = m.format; ci.subresourceRange = {aspect(m.format), 0, m.mips, layer, layers}; VkImageView v; check(vkCreateImageView(device, &ci, nullptr, &v), "vkCreateImageView"); return v;
}
void Gpu::destroy(Buffer &b) { vkDestroyBuffer(device, b.buffer, nullptr); vkFreeMemory(device, b.memory, nullptr); b = {}; }
void Gpu::destroy(Image &m) { vkDestroyImageView(device, m.view, nullptr); vkDestroyImage(device, m.image, nullptr); vkFreeMemory(device, m.memory, nullptr); m = {}; }
VkSampler Gpu::sampler(VkFilter filter, VkSamplerAddressMode mode, bool mips, bool compare) {
    VkSamplerCreateInfo ci{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO}; ci.magFilter = ci.minFilter = filter; ci.addressModeU = ci.addressModeV = ci.addressModeW = mode; ci.mipmapMode = mips ? VK_SAMPLER_MIPMAP_MODE_LINEAR : VK_SAMPLER_MIPMAP_MODE_NEAREST; ci.maxLod = mips ? VK_LOD_CLAMP_NONE : 0;
    ci.compareEnable = compare; ci.compareOp = VK_COMPARE_OP_LESS_OR_EQUAL; VkSampler s; check(vkCreateSampler(device, &ci, nullptr, &s), "vkCreateSampler"); return s;
}
void Gpu::submit(const VkSubmitInfo &s, VkFence fence) { std::lock_guard g(queueLock); check(vkQueueSubmit(queue, 1, &s, fence), "vkQueueSubmit"); }
void Gpu::barrier(VkCommandBuffer c, const Image &m, VkImageLayout from, VkImageLayout to, VkPipelineStageFlags a, VkAccessFlags aa, VkPipelineStageFlags b, VkAccessFlags ba, uint32_t mip, uint32_t mips) {
    VkImageMemoryBarrier i{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER}; i.srcAccessMask = aa; i.dstAccessMask = ba; i.oldLayout = from; i.newLayout = to; i.srcQueueFamilyIndex = i.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED; i.image = m.image; i.subresourceRange = {aspect(m.format), mip, mips, 0, VK_REMAINING_ARRAY_LAYERS};
    vkCmdPipelineBarrier(c, a, b, 0, 0, nullptr, 0, nullptr, 1, &i);
}

Loader::Loader(Gpu &gpu) : g(gpu) {
    VkCommandPoolCreateInfo p{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO}; p.flags = VK_COMMAND_POOL_CREATE_TRANSIENT_BIT; p.queueFamilyIndex = g.family; check(vkCreateCommandPool(g.device, &p, nullptr, &pool), "vkCreateCommandPool");
    VkFenceCreateInfo f{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO}; check(vkCreateFence(g.device, &f, nullptr, &fence), "vkCreateFence");
}
Loader::~Loader() { vkDestroyFence(g.device, fence, nullptr); vkDestroyCommandPool(g.device, pool, nullptr); }
VkCommandBuffer Loader::begin() {
    VkCommandBufferAllocateInfo a{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO}; a.commandPool = pool; a.commandBufferCount = 1; VkCommandBuffer c; check(vkAllocateCommandBuffers(g.device, &a, &c), "vkAllocateCommandBuffers");
    VkCommandBufferBeginInfo b{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}; b.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT; vkBeginCommandBuffer(c, &b); return c;
}
void Loader::end(VkCommandBuffer c) {
    check(vkEndCommandBuffer(c), "vkEndCommandBuffer"); VkSubmitInfo s{VK_STRUCTURE_TYPE_SUBMIT_INFO}; s.commandBufferCount = 1; s.pCommandBuffers = &c; g.submit(s, fence);
    check(vkWaitForFences(g.device, 1, &fence, VK_TRUE, UINT64_MAX), "vkWaitForFences"); vkResetFences(g.device, 1, &fence); vkFreeCommandBuffers(g.device, pool, 1, &c);
}
void Loader::fill(Image &m, const void *data, size_t bytes) {
    Buffer b = g.buffer(bytes, VK_BUFFER_USAGE_TRANSFER_SRC_BIT); memcpy(b.data, data, bytes);
    run([&](VkCommandBuffer c) {
        constexpr auto T = VK_PIPELINE_STAGE_TRANSFER_BIT; auto D = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, S = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, R = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL; auto ALL = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
        Gpu::barrier(c, m, VK_IMAGE_LAYOUT_UNDEFINED, D, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0, T, VK_ACCESS_TRANSFER_WRITE_BIT);
        VkBufferImageCopy r{}; r.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}; r.imageExtent = {m.width, m.height, 1}; vkCmdCopyBufferToImage(c, b.buffer, m.image, D, 1, &r);
        for (uint32_t i = 1; i < m.mips; i++) {
            Gpu::barrier(c, m, D, S, T, VK_ACCESS_TRANSFER_WRITE_BIT, T, VK_ACCESS_TRANSFER_READ_BIT, i - 1, 1); auto side = [&](uint32_t v, uint32_t l) { return int32_t(std::max(1u, v >> l)); };
            VkImageBlit k{}; k.srcSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, i - 1, 0, 1}; k.dstSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, i, 0, 1}; k.srcOffsets[1] = {side(m.width, i - 1), side(m.height, i - 1), 1}; k.dstOffsets[1] = {side(m.width, i), side(m.height, i), 1};
            vkCmdBlitImage(c, m.image, S, m.image, D, 1, &k, VK_FILTER_LINEAR); Gpu::barrier(c, m, S, R, T, VK_ACCESS_TRANSFER_READ_BIT, ALL, VK_ACCESS_SHADER_READ_BIT, i - 1, 1);
        }
        Gpu::barrier(c, m, D, R, T, VK_ACCESS_TRANSFER_WRITE_BIT, ALL, VK_ACCESS_SHADER_READ_BIT, m.mips - 1, 1);
    });
    g.destroy(b);
}
