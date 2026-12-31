#pragma once

#include <vulkan/vulkan.h>

struct ToolpathPipelines {
    VkPipelineLayout layout = VK_NULL_HANDLE;
    VkPipeline mesh = VK_NULL_HANDLE;
    VkPipeline travel = VK_NULL_HANDLE;
};

bool createToolpathPipelines(VkDevice device, VkRenderPass renderPass, ToolpathPipelines& pipelines);
void destroyToolpathPipelines(VkDevice device, ToolpathPipelines& pipelines);
