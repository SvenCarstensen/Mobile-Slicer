#include "toolpath_pipeline.h"

#include <android/log.h>
#include <cstddef>
#include <cstdint>

namespace {

constexpr uint32_t meshVertexShader[] =
#include "mesh_vert_spv.inc"
;
constexpr uint32_t meshFragmentShader[] =
#include "mesh_frag_spv.inc"
;
constexpr uint32_t travelVertexShader[] =
#include "travel_vert_spv.inc"
;
constexpr uint32_t travelFragmentShader[] =
#include "travel_frag_spv.inc"
;

bool succeeded(VkResult result, const char* operation) {
    if (result == VK_SUCCESS) return true;
    __android_log_print(ANDROID_LOG_WARN, "ToolpathGpu", "%s failed: %d", operation,
                        static_cast<int>(result));
    return false;
}

VkShaderModule createShader(VkDevice device, const uint32_t* code, size_t byteCount) {
    VkShaderModuleCreateInfo info{};
    info.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    info.codeSize = byteCount;
    info.pCode = code;
    VkShaderModule shader = VK_NULL_HANDLE;
    if (!succeeded(vkCreateShaderModule(device, &info, nullptr, &shader), "vkCreateShaderModule")) {
        return VK_NULL_HANDLE;
    }
    return shader;
}

bool createPipeline(VkDevice device, VkRenderPass renderPass, VkPipelineLayout layout,
                    bool travel, VkPipeline& pipeline) {
    const VkShaderModule vertex = createShader(
        device, travel ? travelVertexShader : meshVertexShader,
        travel ? sizeof(travelVertexShader) : sizeof(meshVertexShader));
    if (vertex == VK_NULL_HANDLE) return false;
    const VkShaderModule fragment = createShader(
        device, travel ? travelFragmentShader : meshFragmentShader,
        travel ? sizeof(travelFragmentShader) : sizeof(meshFragmentShader));
    if (fragment == VK_NULL_HANDLE) {
        vkDestroyShaderModule(device, vertex, nullptr);
        return false;
    }

    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = vertex;
    stages[0].pName = "main";
    stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = fragment;
    stages[1].pName = "main";

    const VkVertexInputBindingDescription binding{
        0, travel ? 28u : 16u, travel ? VK_VERTEX_INPUT_RATE_INSTANCE : VK_VERTEX_INPUT_RATE_VERTEX
    };
    const VkVertexInputAttributeDescription meshAttributes[] = {
        {0, 0, VK_FORMAT_R32G32B32_SFLOAT, 0},
        {1, 0, VK_FORMAT_R8G8B8A8_UNORM, 12},
    };
    const VkVertexInputAttributeDescription travelAttributes[] = {
        {0, 0, VK_FORMAT_R32G32B32_SFLOAT, 0},
        {1, 0, VK_FORMAT_R32G32B32_SFLOAT, 12},
        {2, 0, VK_FORMAT_R32_SFLOAT, 24},
    };
    VkPipelineVertexInputStateCreateInfo input{};
    input.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
    input.vertexBindingDescriptionCount = 1;
    input.pVertexBindingDescriptions = &binding;
    input.vertexAttributeDescriptionCount = travel ? 3 : 2;
    input.pVertexAttributeDescriptions = travel ? travelAttributes : meshAttributes;

    VkPipelineInputAssemblyStateCreateInfo assembly{};
    assembly.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    assembly.topology = travel ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;

    VkPipelineViewportStateCreateInfo viewport{};
    viewport.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    viewport.viewportCount = 1;
    viewport.scissorCount = 1;

    VkPipelineRasterizationStateCreateInfo rasterization{};
    rasterization.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    rasterization.polygonMode = VK_POLYGON_MODE_FILL;
    rasterization.cullMode = VK_CULL_MODE_NONE;
    rasterization.frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE;
    rasterization.lineWidth = 1.0f;

    VkPipelineMultisampleStateCreateInfo multisample{};
    multisample.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    multisample.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;

    VkPipelineDepthStencilStateCreateInfo depth{};
    depth.sType = VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO;
    depth.depthTestEnable = !travel;
    depth.depthWriteEnable = !travel;
    depth.depthCompareOp = VK_COMPARE_OP_LESS_OR_EQUAL;

    // Match the existing premultiplied travel overlay, including its alpha channel.
    VkPipelineColorBlendAttachmentState color{};
    color.blendEnable = travel;
    color.srcColorBlendFactor = VK_BLEND_FACTOR_ONE;
    color.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    color.colorBlendOp = VK_BLEND_OP_ADD;
    color.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
    color.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    color.alphaBlendOp = VK_BLEND_OP_ADD;
    color.colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT |
                           VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT;
    VkPipelineColorBlendStateCreateInfo blend{};
    blend.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    blend.attachmentCount = 1;
    blend.pAttachments = &color;

    const VkDynamicState states[] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR};
    VkPipelineDynamicStateCreateInfo dynamic{};
    dynamic.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dynamic.dynamicStateCount = 2;
    dynamic.pDynamicStates = states;

    VkGraphicsPipelineCreateInfo info{};
    info.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    info.stageCount = 2;
    info.pStages = stages;
    info.pVertexInputState = &input;
    info.pInputAssemblyState = &assembly;
    info.pViewportState = &viewport;
    info.pRasterizationState = &rasterization;
    info.pMultisampleState = &multisample;
    info.pDepthStencilState = &depth;
    info.pColorBlendState = &blend;
    info.pDynamicState = &dynamic;
    info.layout = layout;
    info.renderPass = renderPass;

    const VkResult result = vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &info, nullptr, &pipeline);
    vkDestroyShaderModule(device, fragment, nullptr);
    vkDestroyShaderModule(device, vertex, nullptr);
    return succeeded(result, travel ? "Create travel pipeline" : "Create toolpath mesh pipeline");
}

} // namespace

bool createToolpathPipelines(VkDevice device, VkRenderPass renderPass, ToolpathPipelines& pipelines) {
    ToolpathPipelines candidate{};
    const VkPushConstantRange range{VK_SHADER_STAGE_VERTEX_BIT, 0, 20 * sizeof(float)};
    VkPipelineLayoutCreateInfo info{};
    info.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    info.pushConstantRangeCount = 1;
    info.pPushConstantRanges = &range;
    if (!succeeded(vkCreatePipelineLayout(device, &info, nullptr, &candidate.layout),
                   "vkCreatePipelineLayout")) {
        return false;
    }
    if (!createPipeline(device, renderPass, candidate.layout, false, candidate.mesh) ||
        !createPipeline(device, renderPass, candidate.layout, true, candidate.travel)) {
        destroyToolpathPipelines(device, candidate);
        return false;
    }
    destroyToolpathPipelines(device, pipelines);
    pipelines = candidate;
    return true;
}

void destroyToolpathPipelines(VkDevice device, ToolpathPipelines& pipelines) {
    if (pipelines.travel != VK_NULL_HANDLE) vkDestroyPipeline(device, pipelines.travel, nullptr);
    if (pipelines.mesh != VK_NULL_HANDLE) vkDestroyPipeline(device, pipelines.mesh, nullptr);
    if (pipelines.layout != VK_NULL_HANDLE) vkDestroyPipelineLayout(device, pipelines.layout, nullptr);
    pipelines = {};
}
