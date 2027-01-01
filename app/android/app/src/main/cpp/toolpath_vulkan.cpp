#include "toolpath_pipeline.h"

#include <android/log.h>
#include <android/native_window_jni.h>
#include <jni.h>

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <memory>
#include <new>
#include <vector>

namespace {

constexpr char kTag[] = "ToolpathVulkan";
constexpr uint32_t kMaxSide = 4096;
constexpr uint64_t kMaxPixels = 8ull * 1024 * 1024;
constexpr uint64_t kMaxMeshBytes = 256ull * 1024 * 1024;
constexpr uint32_t kMaxSwapchainImages = 16;
constexpr uint64_t kFrameTimeout = 2'000'000'000ull;
constexpr uint32_t kVertexBytes = 16;
constexpr uint32_t kTravelFloats = 7;

bool succeeded(VkResult result, const char* operation) {
    if (result == VK_SUCCESS) return true;
    __android_log_print(ANDROID_LOG_WARN, kTag, "%s failed (%d)", operation, int(result));
    return false;
}

bool validExtent(VkExtent2D extent) {
    return extent.width > 0 && extent.height > 0 &&
           extent.width <= kMaxSide && extent.height <= kMaxSide &&
           uint64_t(extent.width) * extent.height <= kMaxPixels;
}

struct Buffer {
    VkBuffer buffer = VK_NULL_HANDLE;
    VkDeviceMemory memory = VK_NULL_HANDLE;

    void destroy(VkDevice device) {
        if (buffer) vkDestroyBuffer(device, buffer, nullptr);
        if (memory) vkFreeMemory(device, memory, nullptr);
        *this = {};
    }
};

struct SwapchainImage {
    VkImage image = VK_NULL_HANDLE;
    VkImageView view = VK_NULL_HANDLE;
    VkFramebuffer framebuffer = VK_NULL_HANDLE;
    // The presentation engine may still be consuming this semaphore after the
    // drawing fence signals. Reacquiring this image confirms it can be reused.
    VkSemaphore renderFinished = VK_NULL_HANDLE;
};

struct PushConstants {
    float transform[16];
    float width;
    float height;
    float travelScale;
    float travelMinWidth;
};
static_assert(sizeof(PushConstants) == 80, "Unexpected toolpath push constant layout");

class Renderer {
public:
    explicit Renderer(VkExtent2D size) : requestedExtent(size) {}
    ~Renderer() {
        releaseWindow();
        if (device) {
            vertices.destroy(device);
            indices.destroy(device);
            travels.destroy(device);
            if (frameFence) vkDestroyFence(device, frameFence, nullptr);
            if (commandPool) vkDestroyCommandPool(device, commandPool, nullptr);
            vkDestroyDevice(device, nullptr);
        }
        if (instance) vkDestroyInstance(instance, nullptr);
    }

    bool initialize(JNIEnv* env, jobject javaSurface) {
        const VkApplicationInfo application{
            VK_STRUCTURE_TYPE_APPLICATION_INFO, nullptr, "Mobile Slicer", 0,
            nullptr, 0, VK_API_VERSION_1_0,
        };
        const char* extensions[] = {VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_ANDROID_SURFACE_EXTENSION_NAME};
        VkInstanceCreateInfo info{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
        info.pApplicationInfo = &application;
        info.enabledExtensionCount = 2;
        info.ppEnabledExtensionNames = extensions;
        if (!succeeded(vkCreateInstance(&info, nullptr, &instance), "vkCreateInstance")) return false;

        window = ANativeWindow_fromSurface(env, javaSurface);
        if (!window) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "Could not obtain an Android native window");
            return false;
        }
        return createSurface() && createDevice() && createSwapchain();
    }

    bool upload(JNIEnv* env, jbyteArray vertexData, jintArray indexData, jfloatArray travelData) {
        if (!vertexData || !indexData) return false;
        const jsize vertexBytes = env->GetArrayLength(vertexData);
        const jsize indexSize = env->GetArrayLength(indexData);
        const jsize travelSize = travelData ? env->GetArrayLength(travelData) : 0;
        if (vertexBytes % kVertexBytes != 0 || indexSize % 3 != 0 ||
            travelSize % kTravelFloats != 0 ||
            uint64_t(vertexBytes) + uint64_t(indexSize) * sizeof(jint) +
                uint64_t(travelSize) * sizeof(jfloat) > kMaxMeshBytes ||
            (indexSize && !vertexBytes)) {
            return false;
        }

        if (!waitForFrame()) return false;
        meshUploaded = false;
        vertices.destroy(device);
        indices.destroy(device);
        travels.destroy(device);
        // Upload directly into mapped host-visible memory. Kotlin validates the
        // arrays before calling JNI; no second full-size staging copy is needed.
        if (!uploadBuffer(vertices, vertexBytes, VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, env,
                [&](void* destination) {
                    env->GetByteArrayRegion(vertexData, 0, vertexBytes, static_cast<jbyte*>(destination));
                }) ||
            !uploadBuffer(indices, uint64_t(indexSize) * sizeof(jint), VK_BUFFER_USAGE_INDEX_BUFFER_BIT, env,
                [&](void* destination) {
                    env->GetIntArrayRegion(indexData, 0, indexSize, static_cast<jint*>(destination));
                }) ||
            !uploadBuffer(travels, uint64_t(travelSize) * sizeof(jfloat), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, env,
                [&](void* destination) {
                    env->GetFloatArrayRegion(travelData, 0, travelSize, static_cast<jfloat*>(destination));
                })) {
            vertices.destroy(device);
            indices.destroy(device);
            travels.destroy(device);
            return false;
        }
        indexCount = indexSize;
        travelCount = travelSize / kTravelFloats;
        meshUploaded = true;
        return true;
    }

    bool draw(JNIEnv* env, jobject javaSurface, VkExtent2D size, jfloatArray transform, jint first, jint count,
              jint travelFirst, jint travelInstances, float travelScale, float travelMinWidth) {
        if (!javaSurface || !validExtent(size) || !transform || env->GetArrayLength(transform) != 16 ||
            !meshUploaded || first < 0 || count < 0 || first > indexCount - count ||
            travelFirst < 0 || travelInstances < 0 || travelFirst > travelCount - travelInstances) {
            return false;
        }

        PushConstants constants{};
        env->GetFloatArrayRegion(transform, 0, 16, constants.transform);
        if (env->ExceptionCheck()) return false;
        constants.travelScale = travelScale;
        constants.travelMinWidth = travelMinWidth;

        if (requestedExtent.width != size.width || requestedExtent.height != size.height) {
            // A resized SurfaceTexture can retain the same native window. Retire only
            // the old window and swapchain, keeping the device and uploaded mesh.
            releaseWindow();
            requestedExtent = size;
        }
        if (!ensureWindow(env, javaSurface) || !waitForFrame()) return false;
        // A producer can be resized or replaced while rendering. Retry with a
        // fresh surface or swapchain once before reporting a failed frame.
        for (int attempt = 0; attempt < 2; ++attempt) {
            constants.width = static_cast<float>(extent.width);
            constants.height = static_cast<float>(extent.height);
            const VkResult result = drawFrame(constants, first, count, travelFirst, travelInstances);
            if (result == VK_SUCCESS) return true;
            if (attempt == 0 && result == VK_ERROR_OUT_OF_DATE_KHR) {
                if (recreateSwapchain()) continue;
            } else if (attempt == 0 && result == VK_ERROR_SURFACE_LOST_KHR) {
                releaseWindow();
                if (ensureWindow(env, javaSurface)) continue;
            } else {
                succeeded(result, "Draw toolpath");
            }
            releaseWindow();
            return false;
        }
        return false;
    }

    void releaseWindow() {
        destroySwapchain();
        if (surface) vkDestroySurfaceKHR(instance, surface, nullptr);
        surface = VK_NULL_HANDLE;
        if (window) ANativeWindow_release(window);
        window = nullptr;
    }

private:
    VkExtent2D requestedExtent;
    VkExtent2D extent{};
    VkInstance instance = VK_NULL_HANDLE;
    ANativeWindow* window = nullptr;
    VkSurfaceKHR surface = VK_NULL_HANDLE;
    VkPhysicalDevice physicalDevice = VK_NULL_HANDLE;
    VkPhysicalDeviceMemoryProperties memoryProperties{};
    VkPhysicalDeviceProperties deviceProperties{};
    VkDevice device = VK_NULL_HANDLE;
    uint32_t queueFamily = 0;
    VkQueue queue = VK_NULL_HANDLE;
    VkCommandPool commandPool = VK_NULL_HANDLE;
    VkCommandBuffer command = VK_NULL_HANDLE;
    VkFence frameFence = VK_NULL_HANDLE;
    bool frameInFlight = false;
    bool deviceLost = false;

    VkSwapchainKHR swapchain = VK_NULL_HANDLE;
    VkSemaphore imageAvailable = VK_NULL_HANDLE;
    std::vector<SwapchainImage> images;
    VkFormat depthFormat = VK_FORMAT_UNDEFINED;
    VkImage depth = VK_NULL_HANDLE;
    VkDeviceMemory depthMemory = VK_NULL_HANDLE;
    VkImageView depthView = VK_NULL_HANDLE;
    VkRenderPass renderPass = VK_NULL_HANDLE;
    ToolpathPipelines pipelines;
    bool needsRecreation = false;
    bool handledSuboptimal = false;

    Buffer vertices;
    Buffer indices;
    Buffer travels;
    bool meshUploaded = false;
    jsize indexCount = 0;
    jsize travelCount = 0;

    bool createSurface() {
        VkAndroidSurfaceCreateInfoKHR info{VK_STRUCTURE_TYPE_ANDROID_SURFACE_CREATE_INFO_KHR};
        info.window = window;
        return succeeded(vkCreateAndroidSurfaceKHR(instance, &info, nullptr, &surface), "vkCreateAndroidSurfaceKHR");
    }

    bool supportsSwapchain(VkPhysicalDevice candidate) {
        uint32_t count = 0;
        if (!succeeded(vkEnumerateDeviceExtensionProperties(candidate, nullptr, &count, nullptr),
                       "Query device extensions")) return false;
        std::vector<VkExtensionProperties> extensions(count);
        if (!succeeded(vkEnumerateDeviceExtensionProperties(candidate, nullptr, &count, extensions.data()),
                       "Read device extensions")) return false;
        return std::any_of(extensions.begin(), extensions.begin() + count, [](const auto& extension) {
            return std::strcmp(extension.extensionName, VK_KHR_SWAPCHAIN_EXTENSION_NAME) == 0;
        });
    }

    VkFormat findDepthFormat(VkPhysicalDevice candidate) {
        constexpr VkFormat formats[] = {
            VK_FORMAT_X8_D24_UNORM_PACK32, VK_FORMAT_D24_UNORM_S8_UINT,
            VK_FORMAT_D32_SFLOAT, VK_FORMAT_D32_SFLOAT_S8_UINT,
        };
        for (VkFormat format : formats) {
            VkFormatProperties properties{};
            vkGetPhysicalDeviceFormatProperties(candidate, format, &properties);
            if (properties.optimalTilingFeatures & VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT) {
                return format;
            }
        }
        return VK_FORMAT_UNDEFINED;
    }

    bool selectDevice() {
        uint32_t count = 0;
        if (!succeeded(vkEnumeratePhysicalDevices(instance, &count, nullptr), "Enumerate Vulkan devices")) return false;
        if (count == 0) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "No Vulkan physical devices");
            return false;
        }
        std::vector<VkPhysicalDevice> devices(count);
        if (!succeeded(vkEnumeratePhysicalDevices(instance, &count, devices.data()), "Read Vulkan devices")) return false;
        devices.resize(count);
        for (VkPhysicalDevice candidate : devices) {
            VkPhysicalDeviceProperties candidateProperties{};
            vkGetPhysicalDeviceProperties(candidate, &candidateProperties);
            if (candidateProperties.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU) {
                __android_log_print(ANDROID_LOG_INFO, kTag, "Skipping CPU Vulkan device %s", candidateProperties.deviceName);
                continue;
            }
            if (!supportsSwapchain(candidate)) {
                __android_log_print(ANDROID_LOG_WARN, kTag, "No swapchain support on %s", candidateProperties.deviceName);
                continue;
            }
            const VkFormat format = findDepthFormat(candidate);
            if (format == VK_FORMAT_UNDEFINED) {
                __android_log_print(ANDROID_LOG_WARN, kTag, "No depth format with at least 24 bits on %s", candidateProperties.deviceName);
                continue;
            }
            uint32_t familyCount = 0;
            vkGetPhysicalDeviceQueueFamilyProperties(candidate, &familyCount, nullptr);
            std::vector<VkQueueFamilyProperties> families(familyCount);
            vkGetPhysicalDeviceQueueFamilyProperties(candidate, &familyCount, families.data());
            for (uint32_t family = 0; family < familyCount; ++family) {
                if (!(families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT) || !families[family].queueCount) continue;
                VkBool32 supported = VK_FALSE;
                if (vkGetPhysicalDeviceSurfaceSupportKHR(candidate, family, surface, &supported) != VK_SUCCESS ||
                    !supported) continue;
                physicalDevice = candidate;
                queueFamily = family;
                depthFormat = format;
                vkGetPhysicalDeviceMemoryProperties(physicalDevice, &memoryProperties);
                deviceProperties = candidateProperties;
                __android_log_print(ANDROID_LOG_INFO, kTag, "Selected Vulkan device %s (depth format %d)",
                                    deviceProperties.deviceName, int(depthFormat));
                return true;
            }
        }
        __android_log_print(ANDROID_LOG_WARN, kTag, "No Vulkan graphics/presentation queue with a depth buffer");
        return false;
    }

    bool createDevice() {
        if (!selectDevice()) return false;
        const float priority = 1.0f;
        VkDeviceQueueCreateInfo queueInfo{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
        queueInfo.queueFamilyIndex = queueFamily;
        queueInfo.queueCount = 1;
        queueInfo.pQueuePriorities = &priority;
        const char* extension = VK_KHR_SWAPCHAIN_EXTENSION_NAME;
        VkDeviceCreateInfo info{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
        info.queueCreateInfoCount = 1;
        info.pQueueCreateInfos = &queueInfo;
        info.enabledExtensionCount = 1;
        info.ppEnabledExtensionNames = &extension;
        if (!succeeded(vkCreateDevice(physicalDevice, &info, nullptr, &device), "vkCreateDevice")) return false;
        vkGetDeviceQueue(device, queueFamily, 0, &queue);

        VkCommandPoolCreateInfo poolInfo{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        poolInfo.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        poolInfo.queueFamilyIndex = queueFamily;
        if (!succeeded(vkCreateCommandPool(device, &poolInfo, nullptr, &commandPool), "vkCreateCommandPool")) return false;
        VkCommandBufferAllocateInfo commandInfo{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        commandInfo.commandPool = commandPool;
        commandInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        commandInfo.commandBufferCount = 1;
        if (!succeeded(vkAllocateCommandBuffers(device, &commandInfo, &command), "vkAllocateCommandBuffers")) return false;
        const VkFenceCreateInfo fenceInfo{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
        return succeeded(vkCreateFence(device, &fenceInfo, nullptr, &frameFence), "vkCreateFence");
    }

    bool findMemoryType(uint32_t bits, VkMemoryPropertyFlags required, VkMemoryPropertyFlags preferred,
                        uint32_t& result) const {
        for (uint32_t i = 0; i < memoryProperties.memoryTypeCount; ++i) {
            const VkMemoryPropertyFlags flags = memoryProperties.memoryTypes[i].propertyFlags;
            if ((bits & (1u << i)) && (flags & required) == required && (flags & preferred) == preferred) {
                result = i;
                return true;
            }
        }
        return false;
    }

    template<typename Copy>
    bool uploadBuffer(Buffer& buffer, VkDeviceSize size, VkBufferUsageFlags usage, JNIEnv* env, Copy copy) {
        if (size == 0) return true;
        VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
        info.size = size;
        info.usage = usage;
        info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        if (!succeeded(vkCreateBuffer(device, &info, nullptr, &buffer.buffer), "vkCreateBuffer")) return false;
        VkMemoryRequirements requirements{};
        vkGetBufferMemoryRequirements(device, buffer.buffer, &requirements);

        const VkMemoryPropertyFlags visible = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT;
        const VkMemoryPropertyFlags local = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
        const VkMemoryPropertyFlags coherent = VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        uint32_t memoryType;
        if (!findMemoryType(requirements.memoryTypeBits, visible, local | coherent, memoryType) &&
            !findMemoryType(requirements.memoryTypeBits, visible, local, memoryType) &&
            !findMemoryType(requirements.memoryTypeBits, visible, coherent, memoryType) &&
            !findMemoryType(requirements.memoryTypeBits, visible, 0, memoryType)) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "No host-visible memory for mesh buffer (types %#x)",
                                requirements.memoryTypeBits);
            return false;
        }

        VkMemoryAllocateInfo allocation{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        allocation.allocationSize = requirements.size;
        allocation.memoryTypeIndex = memoryType;
        if (!succeeded(vkAllocateMemory(device, &allocation, nullptr, &buffer.memory), "Allocate mesh memory") ||
            !succeeded(vkBindBufferMemory(device, buffer.buffer, buffer.memory, 0), "vkBindBufferMemory")) return false;

        void* mapped = nullptr;
        if (!succeeded(vkMapMemory(device, buffer.memory, 0, VK_WHOLE_SIZE, 0, &mapped), "vkMapMemory")) return false;
        copy(mapped);
        bool successful = !env->ExceptionCheck();
        if (successful && !(memoryProperties.memoryTypes[memoryType].propertyFlags & coherent)) {
            VkMappedMemoryRange range{VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE};
            range.memory = buffer.memory;
            range.size = VK_WHOLE_SIZE;
            successful = succeeded(vkFlushMappedMemoryRanges(device, 1, &range), "vkFlushMappedMemoryRanges");
        }
        vkUnmapMemory(device, buffer.memory);
        return successful;
    }

    bool createView(VkImage image, VkFormat format, VkImageAspectFlags aspect, VkImageView& view) {
        VkImageViewCreateInfo info{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        info.image = image;
        info.viewType = VK_IMAGE_VIEW_TYPE_2D;
        info.format = format;
        info.subresourceRange.aspectMask = aspect;
        info.subresourceRange.levelCount = 1;
        info.subresourceRange.layerCount = 1;
        return succeeded(vkCreateImageView(device, &info, nullptr, &view), "vkCreateImageView");
    }

    bool createDepth() {
        VkImageCreateInfo info{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
        info.imageType = VK_IMAGE_TYPE_2D;
        info.format = depthFormat;
        info.extent = {extent.width, extent.height, 1};
        info.mipLevels = 1;
        info.arrayLayers = 1;
        info.samples = VK_SAMPLE_COUNT_1_BIT;
        info.tiling = VK_IMAGE_TILING_OPTIMAL;
        info.usage = VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT;
        info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        if (!succeeded(vkCreateImage(device, &info, nullptr, &depth), "Create depth buffer")) return false;
        VkMemoryRequirements requirements{};
        vkGetImageMemoryRequirements(device, depth, &requirements);
        uint32_t memoryType;
        if (!findMemoryType(requirements.memoryTypeBits, 0, VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT, memoryType) &&
            !findMemoryType(requirements.memoryTypeBits, 0, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, memoryType) &&
            !findMemoryType(requirements.memoryTypeBits, 0, 0, memoryType)) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "No memory for depth buffer (types %#x)", requirements.memoryTypeBits);
            return false;
        }
        VkMemoryAllocateInfo allocation{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        allocation.allocationSize = requirements.size;
        allocation.memoryTypeIndex = memoryType;
        if (!succeeded(vkAllocateMemory(device, &allocation, nullptr, &depthMemory), "Allocate depth memory") ||
            !succeeded(vkBindImageMemory(device, depth, depthMemory, 0), "vkBindImageMemory")) return false;
        VkImageAspectFlags aspect = VK_IMAGE_ASPECT_DEPTH_BIT;
        if (depthFormat == VK_FORMAT_D24_UNORM_S8_UINT || depthFormat == VK_FORMAT_D32_SFLOAT_S8_UINT) {
            aspect |= VK_IMAGE_ASPECT_STENCIL_BIT;
        }
        return createView(depth, depthFormat, aspect, depthView);
    }

    bool createRenderPass(VkFormat colorFormat) {
        VkAttachmentDescription color{};
        color.format = colorFormat;
        color.samples = VK_SAMPLE_COUNT_1_BIT;
        color.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
        color.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
        color.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
        color.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
        color.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        color.finalLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;

        VkAttachmentDescription depthAttachment = color;
        depthAttachment.format = depthFormat;
        depthAttachment.storeOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
        depthAttachment.finalLayout = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
        const VkAttachmentDescription attachments[] = {color, depthAttachment};

        const VkAttachmentReference colorReference{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
        const VkAttachmentReference depthReference{1, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL};
        VkSubpassDescription subpass{};
        subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
        subpass.colorAttachmentCount = 1;
        subpass.pColorAttachments = &colorReference;
        subpass.pDepthStencilAttachment = &depthReference;

        VkSubpassDependency dependency{};
        dependency.srcSubpass = VK_SUBPASS_EXTERNAL;
        dependency.dstSubpass = 0;
        dependency.srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
                                  VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
                                  VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
        dependency.dstStageMask = dependency.srcStageMask;
        dependency.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_READ_BIT |
                                   VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT |
                                   VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT |
                                   VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
        dependency.dependencyFlags = VK_DEPENDENCY_BY_REGION_BIT;

        VkRenderPassCreateInfo info{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
        info.attachmentCount = 2;
        info.pAttachments = attachments;
        info.subpassCount = 1;
        info.pSubpasses = &subpass;
        info.dependencyCount = 1;
        info.pDependencies = &dependency;
        return succeeded(vkCreateRenderPass(device, &info, nullptr, &renderPass), "vkCreateRenderPass");
    }

    bool chooseSurfaceFormat(VkSurfaceFormatKHR& chosen) {
        uint32_t count = 0;
        if (!succeeded(vkGetPhysicalDeviceSurfaceFormatsKHR(physicalDevice, surface, &count, nullptr),
                       "Query surface formats")) return false;
        if (count == 0) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "Android surface has no Vulkan formats");
            return false;
        }
        std::vector<VkSurfaceFormatKHR> formats(count);
        if (!succeeded(vkGetPhysicalDeviceSurfaceFormatsKHR(physicalDevice, surface, &count, formats.data()),
                       "Read surface formats")) return false;
        formats.resize(count);
        if (count == 1 && formats[0].format == VK_FORMAT_UNDEFINED &&
            formats[0].colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) {
            chosen = {VK_FORMAT_R8G8B8A8_UNORM, formats[0].colorSpace};
            return true;
        }
        for (VkFormat format : {VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_B8G8R8A8_UNORM}) {
            for (const auto& available : formats) {
                if (available.format == format && available.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) {
                    chosen = available;
                    return true;
                }
            }
        }
        for (const auto& available : formats) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "Unsupported surface format %d, color space %d",
                                int(available.format), int(available.colorSpace));
        }
        return false;
    }

    bool createSwapchain() {
        if (deviceLost) return false;
        VkBool32 presentationSupported = VK_FALSE;
        if (!succeeded(vkGetPhysicalDeviceSurfaceSupportKHR(physicalDevice, queueFamily, surface, &presentationSupported),
                       "Query presentation support")) return false;
        if (!presentationSupported) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "Android surface does not support presentation on the graphics queue");
            return false;
        }
        VkSurfaceCapabilitiesKHR caps{};
        if (!succeeded(vkGetPhysicalDeviceSurfaceCapabilitiesKHR(physicalDevice, surface, &caps),
                       "Query surface capabilities")) return false;
        if (caps.currentExtent.width == UINT32_MAX) {
            extent = {std::clamp(requestedExtent.width, caps.minImageExtent.width, caps.maxImageExtent.width),
                      std::clamp(requestedExtent.height, caps.minImageExtent.height, caps.maxImageExtent.height)};
        } else {
            extent = caps.currentExtent;
        }
        if (!validExtent(extent) ||
            extent.width != requestedExtent.width || extent.height != requestedExtent.height ||
            extent.width > deviceProperties.limits.maxFramebufferWidth ||
            extent.height > deviceProperties.limits.maxFramebufferHeight ||
            extent.width > deviceProperties.limits.maxImageDimension2D ||
            extent.height > deviceProperties.limits.maxImageDimension2D ||
            !(caps.supportedUsageFlags & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) ||
            !(caps.supportedTransforms & VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR)) {
            __android_log_print(ANDROID_LOG_WARN, kTag,
                                "Unsupported surface: extent %ux%u (requested %ux%u), framebuffer limit %ux%u, image limit %u, usage %#x, transforms %#x",
                                extent.width, extent.height, requestedExtent.width, requestedExtent.height,
                                deviceProperties.limits.maxFramebufferWidth, deviceProperties.limits.maxFramebufferHeight,
                                deviceProperties.limits.maxImageDimension2D, caps.supportedUsageFlags, caps.supportedTransforms);
            return false;
        }

        __android_log_print(ANDROID_LOG_INFO, kTag,
                            "Android surface %ux%u: image count %u..%u, alpha %#x, usage %#x, transforms %#x",
                            extent.width, extent.height, caps.minImageCount, caps.maxImageCount,
                            caps.supportedCompositeAlpha, caps.supportedUsageFlags, caps.supportedTransforms);
        // Android's inherited alpha mode preserves the consumer's alpha contract.
        VkCompositeAlphaFlagBitsKHR alpha;
        if (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR) {
            alpha = VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR;
        } else if (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR) {
            alpha = VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
        } else {
            __android_log_print(ANDROID_LOG_WARN, kTag, "No premultiplied or inherited surface alpha (mask %#x)",
                                caps.supportedCompositeAlpha);
            return false;
        }
        VkSurfaceFormatKHR format{};
        if (!chooseSurfaceFormat(format)) return false;
        if (caps.minImageCount > kMaxSwapchainImages) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "Surface needs %u swapchain images (limit %u)",
                                caps.minImageCount, kMaxSwapchainImages);
            return false;
        }
        // ImageReader may require many undequeued images. Keep the driver's
        // required count for these surfaces to avoid an extra full-size image.
        uint32_t imageCount = caps.minImageCount >= 3 ? caps.minImageCount : caps.minImageCount + 1;
        if (caps.maxImageCount != 0) imageCount = std::min(imageCount, caps.maxImageCount);

        VkSwapchainCreateInfoKHR info{VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR};
        info.surface = surface;
        info.minImageCount = imageCount;
        info.imageFormat = format.format;
        info.imageColorSpace = format.colorSpace;
        info.imageExtent = extent;
        info.imageArrayLayers = 1;
        info.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        info.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
        info.preTransform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR;
        info.compositeAlpha = alpha;
        info.presentMode = VK_PRESENT_MODE_FIFO_KHR;
        info.clipped = VK_TRUE;
        if (!succeeded(vkCreateSwapchainKHR(device, &info, nullptr, &swapchain), "vkCreateSwapchainKHR") ||
            !succeeded(vkGetSwapchainImagesKHR(device, swapchain, &imageCount, nullptr), "Query swapchain images")) return false;
        if (imageCount == 0 || imageCount > kMaxSwapchainImages) {
            __android_log_print(ANDROID_LOG_WARN, kTag, "Unexpected swapchain image count %u (limit %u)",
                                imageCount, kMaxSwapchainImages);
            return false;
        }

        std::vector<VkImage> swapchainImages(imageCount);
        if (!succeeded(vkGetSwapchainImagesKHR(device, swapchain, &imageCount, swapchainImages.data()),
                       "Read swapchain images")) return false;
        images.resize(imageCount);
        if (!createDepth() || !createRenderPass(format.format) ||
            !createToolpathPipelines(device, renderPass, pipelines)) return false;

        const VkSemaphoreCreateInfo semaphoreInfo{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
        if (!succeeded(vkCreateSemaphore(device, &semaphoreInfo, nullptr, &imageAvailable),
                       "Create acquire semaphore")) return false;
        for (uint32_t i = 0; i < imageCount; ++i) {
            auto& target = images[i];
            target.image = swapchainImages[i];
            if (!createView(target.image, format.format, VK_IMAGE_ASPECT_COLOR_BIT, target.view) ||
                !succeeded(vkCreateSemaphore(device, &semaphoreInfo, nullptr, &target.renderFinished),
                           "Create presentation semaphore")) return false;
            const VkImageView attachments[] = {target.view, depthView};
            VkFramebufferCreateInfo framebufferInfo{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
            framebufferInfo.renderPass = renderPass;
            framebufferInfo.attachmentCount = 2;
            framebufferInfo.pAttachments = attachments;
            framebufferInfo.width = extent.width;
            framebufferInfo.height = extent.height;
            framebufferInfo.layers = 1;
            if (!succeeded(vkCreateFramebuffer(device, &framebufferInfo, nullptr, &target.framebuffer),
                           "vkCreateFramebuffer")) return false;
        }
        needsRecreation = false;
        __android_log_print(ANDROID_LOG_INFO, kTag, "Created Vulkan swapchain with %u images (format %d, alpha %#x)",
                            imageCount, int(format.format), static_cast<unsigned>(alpha));
        return true;
    }

    void destroySwapchain() {
        if (!swapchain) return;
        // Vulkan 1.0 has no presentation-completion fence. Wait for device idle
        // only at window/swapchain teardown, including a failed submission.
        const VkResult idle = vkDeviceWaitIdle(device);
        if (!succeeded(idle, "vkDeviceWaitIdle")) deviceLost = true;
        frameInFlight = false;
        if (commandPool) vkResetCommandPool(device, commandPool, 0);
        for (auto& target : images) {
            if (target.framebuffer) vkDestroyFramebuffer(device, target.framebuffer, nullptr);
            if (target.view) vkDestroyImageView(device, target.view, nullptr);
            if (target.renderFinished) vkDestroySemaphore(device, target.renderFinished, nullptr);
        }
        images.clear();
        if (imageAvailable) vkDestroySemaphore(device, imageAvailable, nullptr);
        imageAvailable = VK_NULL_HANDLE;
        destroyToolpathPipelines(device, pipelines);
        pipelines = {};
        if (renderPass) vkDestroyRenderPass(device, renderPass, nullptr);
        renderPass = VK_NULL_HANDLE;
        if (depthView) vkDestroyImageView(device, depthView, nullptr);
        depthView = VK_NULL_HANDLE;
        if (depth) vkDestroyImage(device, depth, nullptr);
        depth = VK_NULL_HANDLE;
        if (depthMemory) vkFreeMemory(device, depthMemory, nullptr);
        depthMemory = VK_NULL_HANDLE;
        vkDestroySwapchainKHR(device, swapchain, nullptr);
        swapchain = VK_NULL_HANDLE;
        needsRecreation = false;
    }

    bool recreateSwapchain() {
        destroySwapchain();
        if (createSwapchain()) return true;
        destroySwapchain();
        return false;
    }

    bool ensureWindow(JNIEnv* env, jobject javaSurface) {
        if (deviceLost) return false;
        ANativeWindow* next = ANativeWindow_fromSurface(env, javaSurface);
        if (!next) return false;
        if (window == next && swapchain) {
            ANativeWindow_release(next);
            return !needsRecreation || recreateSwapchain();
        }
        releaseWindow();
        if (deviceLost) {
            ANativeWindow_release(next);
            return false;
        }
        window = next;
        handledSuboptimal = false;
        if (createSurface() && createSwapchain()) return true;
        releaseWindow();
        return false;
    }

    bool waitForFrame() {
        if (deviceLost) return false;
        if (!frameInFlight) return true;
        const VkResult result = vkWaitForFences(device, 1, &frameFence, VK_TRUE, kFrameTimeout);
        if (!succeeded(result, "Wait for toolpath frame")) {
            if (result == VK_ERROR_DEVICE_LOST) deviceLost = true;
            return false;
        }
        frameInFlight = false;
        return true;
    }

    VkResult drawFrame(const PushConstants& constants, uint32_t first, uint32_t count,
                       uint32_t travelFirst, uint32_t travelInstances) {
        uint32_t imageIndex = 0;
        const VkResult acquire = vkAcquireNextImageKHR(device, swapchain, kFrameTimeout, imageAvailable,
                                                       VK_NULL_HANDLE, &imageIndex);
        if (acquire != VK_SUCCESS && acquire != VK_SUBOPTIMAL_KHR) return acquire;
        const auto& target = images[imageIndex];

        VkResult result = vkResetCommandBuffer(command, 0);
        if (result != VK_SUCCESS) return result;
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        result = vkBeginCommandBuffer(command, &begin);
        if (result != VK_SUCCESS) return result;

        VkClearValue clears[2]{};
        clears[1].depthStencil.depth = 1.0f;
        VkRenderPassBeginInfo pass{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
        pass.renderPass = renderPass;
        pass.framebuffer = target.framebuffer;
        pass.renderArea.extent = extent;
        pass.clearValueCount = 2;
        pass.pClearValues = clears;
        vkCmdBeginRenderPass(command, &pass, VK_SUBPASS_CONTENTS_INLINE);
        const VkViewport viewport{0.0f, 0.0f, constants.width, constants.height, 0.0f, 1.0f};
        const VkRect2D scissor{{0, 0}, extent};
        vkCmdSetViewport(command, 0, 1, &viewport);
        vkCmdSetScissor(command, 0, 1, &scissor);
        vkCmdPushConstants(command, pipelines.layout, VK_SHADER_STAGE_VERTEX_BIT, 0, sizeof(constants), &constants);
        if (count > 0) {
            vkCmdBindPipeline(command, VK_PIPELINE_BIND_POINT_GRAPHICS, pipelines.mesh);
            constexpr VkDeviceSize offset = 0;
            vkCmdBindVertexBuffers(command, 0, 1, &vertices.buffer, &offset);
            vkCmdBindIndexBuffer(command, indices.buffer, 0, VK_INDEX_TYPE_UINT32);
            vkCmdDrawIndexed(command, count, 1, first, 0, 0);
        }
        if (travelInstances > 0) {
            vkCmdBindPipeline(command, VK_PIPELINE_BIND_POINT_GRAPHICS, pipelines.travel);
            const VkDeviceSize offset = VkDeviceSize(travelFirst) * kTravelFloats * sizeof(float);
            vkCmdBindVertexBuffers(command, 0, 1, &travels.buffer, &offset);
            vkCmdDraw(command, 4, travelInstances, 0, 0);
        }
        vkCmdEndRenderPass(command);
        result = vkEndCommandBuffer(command);
        if (result != VK_SUCCESS) return result;

        result = vkResetFences(device, 1, &frameFence);
        if (result != VK_SUCCESS) return result;
        const VkPipelineStageFlags waitStage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
        submit.waitSemaphoreCount = 1;
        submit.pWaitSemaphores = &imageAvailable;
        submit.pWaitDstStageMask = &waitStage;
        submit.commandBufferCount = 1;
        submit.pCommandBuffers = &command;
        submit.signalSemaphoreCount = 1;
        submit.pSignalSemaphores = &target.renderFinished;
        result = vkQueueSubmit(queue, 1, &submit, frameFence);
        if (result != VK_SUCCESS) return result;
        frameInFlight = true;

        VkPresentInfoKHR present{VK_STRUCTURE_TYPE_PRESENT_INFO_KHR};
        present.waitSemaphoreCount = 1;
        present.pWaitSemaphores = &target.renderFinished;
        present.swapchainCount = 1;
        present.pSwapchains = &swapchain;
        present.pImageIndices = &imageIndex;
        result = vkQueuePresentKHR(queue, &present);
        if (result != VK_SUCCESS && result != VK_SUBOPTIMAL_KHR) return result;
        const bool suboptimal = result == VK_SUBOPTIMAL_KHR || acquire == VK_SUBOPTIMAL_KHR;
        // Rebuild once for a suboptimal configuration. Some Android producers
        // keep reporting suboptimal even after rebuilding, so avoid a rebuild
        // on every frame until an optimal frame has been presented.
        if (suboptimal && !handledSuboptimal) needsRecreation = true;
        handledSuboptimal = suboptimal;
        return VK_SUCCESS;
    }
};

Renderer* rendererFor(jlong handle) {
    return reinterpret_cast<Renderer*>(static_cast<uintptr_t>(handle));
}

} // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_de_appcreation_mobileslicer_ToolpathVulkan_nativeCreate(JNIEnv* env, jobject, jobject surface,
                                                             jint width, jint height) {
    const VkExtent2D size{static_cast<uint32_t>(width), static_cast<uint32_t>(height)};
    if (!surface || !validExtent(size)) {
        __android_log_print(ANDROID_LOG_WARN, kTag, "Invalid Vulkan surface or extent %dx%d", width, height);
        return 0;
    }
    try {
        auto renderer = std::make_unique<Renderer>(size);
        if (!renderer->initialize(env, surface)) return 0;
        return static_cast<jlong>(reinterpret_cast<uintptr_t>(renderer.release()));
    } catch (const std::bad_alloc&) {
        __android_log_print(ANDROID_LOG_WARN, kTag, "Could not allocate Vulkan renderer");
        return 0;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_de_appcreation_mobileslicer_ToolpathVulkan_nativeUpload(JNIEnv* env, jobject, jlong handle,
                                                             jbyteArray vertices, jintArray indices,
                                                             jfloatArray travels) {
    auto* renderer = rendererFor(handle);
    return renderer && renderer->upload(env, vertices, indices, travels) ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_de_appcreation_mobileslicer_ToolpathVulkan_nativeDraw(JNIEnv* env, jobject, jlong handle, jobject surface,
                                                           jint width, jint height, jfloatArray transform,
                                                           jint first, jint count, jint travelFirst, jint travelCount,
                                                           jfloat travelScale, jfloat travelMinWidth) {
    auto* renderer = rendererFor(handle);
    if (!renderer) return JNI_FALSE;
    try {
        const VkExtent2D size{static_cast<uint32_t>(width), static_cast<uint32_t>(height)};
        return renderer->draw(env, surface, size, transform, first, count, travelFirst, travelCount,
                              travelScale, travelMinWidth) ? JNI_TRUE : JNI_FALSE;
    } catch (const std::bad_alloc&) {
        renderer->releaseWindow();
        __android_log_print(ANDROID_LOG_WARN, kTag, "Could not allocate Vulkan frame resources");
        return JNI_FALSE;
    }
}

extern "C" JNIEXPORT void JNICALL
Java_de_appcreation_mobileslicer_ToolpathVulkan_nativeReleaseWindow(JNIEnv*, jobject, jlong handle) {
    auto* renderer = rendererFor(handle);
    if (renderer) renderer->releaseWindow();
}

extern "C" JNIEXPORT void JNICALL
Java_de_appcreation_mobileslicer_ToolpathVulkan_nativeDestroy(JNIEnv*, jobject, jlong handle) {
    delete rendererFor(handle);
}
