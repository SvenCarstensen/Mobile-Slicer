#version 450

layout(location = 0) in vec4 vColor;
layout(location = 0) out vec4 fragmentColor;

void main() {
    fragmentColor = vec4(vColor.rgb, 1.0);
}
