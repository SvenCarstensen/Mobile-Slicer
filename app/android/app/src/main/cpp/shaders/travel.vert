#version 450

layout(location = 0) in vec3 aStart;
layout(location = 1) in vec3 aEnd;
layout(location = 2) in float aWidth;
layout(location = 0) out vec2 vLocal;
layout(location = 1) flat out float vLength;
layout(location = 2) flat out float vRadius;

layout(push_constant) uniform Frame {
    mat4 transform;
    vec2 viewport;
    float travelScale;
    float travelMinWidth;
} frame;

void main() {
    vec4 clipStart = frame.transform * vec4(aStart, 1.0);
    vec4 clipEnd = frame.transform * vec4(aEnd, 1.0);
    vec2 halfViewport = frame.viewport * 0.5;
    vec2 start = (clipStart.xy / clipStart.w) * halfViewport;
    vec2 end = (clipEnd.xy / clipEnd.w) * halfViewport;
    vec2 delta = end - start;
    float segmentLength = length(delta);
    vec2 tangent = segmentLength > 0.0 ? delta / segmentLength : vec2(1.0, 0.0);
    vec2 perpendicular = vec2(-tangent.y, tangent.x);
    float radius = 0.5 * max(frame.travelMinWidth, frame.travelScale * aWidth);
    float extent = radius + 0.5;
    bool atEnd = (gl_VertexIndex & 1) != 0;
    float along = atEnd ? extent : -extent;
    float y = gl_VertexIndex < 2 ? -extent : extent;
    vLocal = vec2(atEnd ? segmentLength + extent : -extent, y);
    vLength = segmentLength;
    vRadius = radius;
    vec2 position = ((atEnd ? end : start) + along * tangent + y * perpendicular) / halfViewport;
    gl_Position = vec4(position.x, -position.y, 0.0, 1.0);
}
