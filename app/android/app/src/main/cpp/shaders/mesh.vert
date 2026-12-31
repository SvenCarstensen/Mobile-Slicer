#version 450

layout(location = 0) in vec3 aPosition;
layout(location = 1) in vec4 aColor;
layout(location = 0) out vec4 vColor;

layout(push_constant) uniform Frame {
    mat4 transform;
    vec2 viewport;
    float travelScale;
    float travelMinWidth;
} frame;

void main() {
    vec4 clip = frame.transform * vec4(aPosition, 1.0);
    // The shared transform uses [0,1] clip depth and an upward Y axis.
    gl_Position = vec4(clip.x, -clip.y, clip.z, clip.w);
    vColor = aColor;
}
