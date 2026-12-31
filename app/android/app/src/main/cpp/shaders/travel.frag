#version 450

layout(location = 0) in vec2 vLocal;
layout(location = 1) flat in float vLength;
layout(location = 2) flat in float vRadius;
layout(location = 0) out vec4 fragmentColor;

void main() {
    float outside = max(0.0, max(-vLocal.x, vLocal.x - vLength));
    float distanceToSegment = length(vec2(outside, vLocal.y));
    float coverage = 1.0 - smoothstep(-0.5, 0.5, distanceToSegment - vRadius);
    vec3 color = vec3(96.0, 101.0, 109.0) / 255.0;
    fragmentColor = vec4(color * coverage, coverage);
}
