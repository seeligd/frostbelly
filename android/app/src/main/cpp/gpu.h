#pragma once
#include <mutex>
#include <string>
#include <vector>
#include <vulkan/vulkan.h>

// A thin layer over Vulkan 1.1: device, memory, uploads and pipelines. No helper libraries.

void check(VkResult, const char *what);
[[noreturn]] void fail(const std::string &);
void note(const char *format, ...) __attribute__((format(printf, 1, 2)));

struct Buffer { VkBuffer buffer = 0; VkDeviceMemory memory = 0; uint8_t *data = nullptr; VkDeviceSize size = 0; };
struct Image { VkImage image = 0; VkDeviceMemory memory = 0; VkImageView view = 0; uint32_t width = 0, height = 0, layers = 1, mips = 1; VkFormat format = VK_FORMAT_UNDEFINED; };

struct Gpu {
    VkInstance instance = 0; VkPhysicalDevice physical = 0; VkDevice device = 0; VkQueue queue = 0; uint32_t family = 0; std::mutex queueLock;       // one queue, shared by drawing and loading
    VkPhysicalDeviceProperties properties{}; VkPhysicalDeviceMemoryProperties memory{}; bool biasClamp = false; float tick = 0; VkFormat hdr = VK_FORMAT_B10G11R11_UFLOAT_PACK32; VkPipelineCache cache = 0; std::string cacheFile;

    explicit Gpu(const std::string &cacheFolder); ~Gpu(); Gpu(const Gpu &) = delete;
    void saveCache();
    Buffer buffer(VkDeviceSize, VkBufferUsageFlags);       // always visible to the CPU, and on the GPU's own memory where the phone has it (nearly all do)
    Image image(VkFormat, uint32_t w, uint32_t h, VkImageUsageFlags, uint32_t layers = 1, uint32_t mips = 1, VkSampleCountFlagBits = VK_SAMPLE_COUNT_1_BIT);
    VkImageView view(const Image &, uint32_t layer, uint32_t layers, VkImageViewType);
    void destroy(Buffer &); void destroy(Image &);
    uint32_t pick(uint32_t bits, VkMemoryPropertyFlags want, VkMemoryPropertyFlags wish) const;
    VkSampler sampler(VkFilter, VkSamplerAddressMode, bool mips = false, bool compare = false);
    void submit(const VkSubmitInfo &, VkFence);
    static VkImageAspectFlags aspect(VkFormat f) { return f == VK_FORMAT_D16_UNORM || f == VK_FORMAT_D32_SFLOAT ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT; }
    static void barrier(VkCommandBuffer, const Image &, VkImageLayout from, VkImageLayout to, VkPipelineStageFlags a, VkAccessFlags aa, VkPipelineStageFlags b, VkAccessFlags ba, uint32_t mip = 0, uint32_t mips = VK_REMAINING_MIP_LEVELS);
};

/// Commands run while loading, each finished before the next starts so that drawing can carry on in between.
struct Loader {
    Gpu &g; VkCommandPool pool = 0; VkFence fence = 0;
    explicit Loader(Gpu &); ~Loader();
    template <class F> void run(F record) { VkCommandBuffer c = begin(); record(c); end(c); }
    /// Fills an image and leaves it ready to sample, with its smaller copies if it has room for them.
    void fill(Image &, const void *data, size_t bytes);
private:
    VkCommandBuffer begin(); void end(VkCommandBuffer);
};
