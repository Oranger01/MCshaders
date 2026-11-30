#version 330
#extension GL_ARB_separate_shader_objects : require
#include <minecraft:globals.glsl>

// void_anchor / 扫描状态（6×1 persistent）
//
// 像素 0：扫描相机 X（24 bit）
// 像素 1：扫描相机 Y（24 bit）
// 像素 2：扫描相机 Z（24 bit）
// 像素 3：开始时间 fract(GameTime)（16 bit）
// 像素 4：扫描相机 yaw16 (RG) + pitch16 (BA)
// 像素 5：alpha = 1 表示有效；red = 1 表示本帧刚初始化
// 像素 6：扫描时 tanHalf16（FOV 分开存，冲刺/改 FOV 不影响已扫描区域）
//
// 周期结束时（elapsed >= Init.x）重新采样当前相机位姿，开始下一轮扫描。
// 位姿来自 carrier 顶行 6–8；没有 carrier 包时不重置，效果保持空白。

uniform sampler2D InSampler;
uniform sampler2D StateSampler;

layout(std140) uniform SamplerInfo {
    vec2 OutSize;
    vec2 InSize;
    vec2 StateSize;
};

layout(std140) uniform VoidAnchorInit {
    vec4 Init; // x 周期时长(s), y 淡出时长(s), z 淡出起点(s), w 扫描遮挡容差(格)
};

layout(location = 0) in vec2 texCoord;
layout(location = 0) out vec4 fragColor;

vec4 encode24(float v) {
    float s = clamp(v, 0.0, 1.0) * 16777215.0;
    float b0 = floor(s / 65536.0);
    float b1 = floor(s / 256.0) - b0 * 256.0;
    float b2 = s - b0 * 65536.0 - b1 * 256.0;
    return vec4(b0 / 255.0, b1 / 255.0, b2 / 255.0, 1.0);
}

vec4 encode16(float v) {
    float u = floor(clamp(v, 0.0, 1.0) * 65535.0 + 0.5);
    float hi = floor(u / 256.0);
    float lo = u - hi * 256.0;
    return vec4(hi / 255.0, lo / 255.0, 0.0, 1.0);
}

float decode16(vec4 c) {
    return (round(c.r * 255.0) * 256.0 + round(c.g * 255.0)) / 65535.0;
}

void main() {
    ivec2 px = ivec2(gl_FragCoord.xy);
    vec4 prev = texelFetch(StateSampler, px, 0);

    vec4 s3 = texelFetch(StateSampler, ivec2(3, 0), 0);
    vec4 s5 = texelFetch(StateSampler, ivec2(5, 0), 0);
    float oldStart = decode16(s3);
    float valid = s5.a;
    float newFlag = s5.r;
    float elapsed = fract(GameTime - oldStart + 1.0) * 1200.0;
    float cycleDur = max(Init.x, 1.0);
    bool needsInit = (valid <= 0.5) || (elapsed >= cycleDur);

    if (!needsInit) {
        // 清除上一帧的“刚初始化”标记：capture 只在初始化那一帧抓深度。
        if (px.x == 5 && newFlag > 0.5) {
            fragColor = vec4(0.0, 0.0, 0.0, 1.0);
        } else {
            fragColor = prev;
        }
        return;
    }

    // 读当前相机位姿（carrier 顶行 6–9）
    int topY = int(ScreenSize.y) - 1;
    bool hasPacket = false;
    float yaw = 0.0;
    float pitch = 0.0;
    float tanHalf = 0.7002;
    if (ScreenSize.x > 9.5 && topY >= 0) {
        vec4 p0 = texelFetch(InSampler, ivec2(6, topY), 0);
        vec4 p1 = texelFetch(InSampler, ivec2(7, topY), 0);
        vec4 p2 = texelFetch(InSampler, ivec2(8, topY), 0);
        vec4 p3 = texelFetch(InSampler, ivec2(9, topY), 0);
        uint magic = uint(round(p0.r * 255.0)) * 65536u
                   + uint(round(p0.g * 255.0)) * 256u
                   + uint(round(p0.b * 255.0));
        hasPacket = (magic == 0x534341u);
        yaw = decode16(p1) * 360.0;
        pitch = decode16(p2) * 180.0 - 90.0;
        tanHalf = clamp(decode16(p3) * 2.0, 0.05, 2.0);
    }

    if (!hasPacket) {
        // 没有包就保持原状态（若已过期，点阵会因 fade=0 自行消失）。
        fragColor = prev;
        return;
    }

    vec3 cam = vec3(CameraBlockPos) - CameraOffset;
    uint yaw16 = uint(round(mod(yaw + 360.0, 360.0) / 360.0 * 65535.0));
    uint pitch16 = uint(round(clamp((pitch + 90.0) / 180.0, 0.0, 1.0) * 65535.0));
    uint tan16 = uint(round(clamp(tanHalf / 2.0, 0.0, 1.0) * 65535.0));

    if (px.x == 0) {
        fragColor = encode24((cam.x + 32768.0) / 65536.0);
    } else if (px.x == 1) {
        fragColor = encode24((cam.y + 32768.0) / 65536.0);
    } else if (px.x == 2) {
        fragColor = encode24((cam.z + 32768.0) / 65536.0);
    } else if (px.x == 3) {
        fragColor = encode16(fract(GameTime));
    } else if (px.x == 4) {
        fragColor = vec4(
            float((yaw16 >> 8u) & 255u) / 255.0,
            float(yaw16 & 255u) / 255.0,
            float((pitch16 >> 8u) & 255u) / 255.0,
            float(pitch16 & 255u) / 255.0
        );
    } else if (px.x == 5) {
        // red = 1：告诉 capture 这一帧抓扫描深度；下一帧会被清 0。
        fragColor = vec4(1.0, 0.0, 0.0, 1.0);
    } else {
        fragColor = vec4(float((tan16 >> 8u) & 255u) / 255.0,
                         float(tan16 & 255u) / 255.0, 0.0, 1.0);
    }
}
