#version 330
#extension GL_ARB_separate_shader_objects : require

// void_anchor / 扫描深度快照。
//
// scanState 像素 5 的 red = 1 表示「scan pass 这一帧刚初始化」。
// 只在那一帧把主深度缓冲（near/d）写到 scanDepth；其余帧原样复制。
// 点云用它判断「这个表面在扫描时是不是真的可见」——
// 只有 sz ≈ 快照深度才算扫到，背面 / 被遮挡的面不会出点。
//
// 深度编码：z / maxDepth 的 16 bit，存在 RG。

uniform sampler2D DepthSampler;
uniform sampler2D StateSampler;
uniform sampler2D PrevSampler;

layout(std140) uniform SamplerInfo {
    vec2 OutSize;
    vec2 DepthSize;
    vec2 StateSize;
    vec2 PrevSize;
};

layout(std140) uniform VoidAnchorScan {
    vec4 Scan; // x 扫描时长, y 最大扫描深度, z 近平面, w 扫描线强度
};

layout(location = 0) in vec2 texCoord;
layout(location = 0) out vec4 fragColor;

vec4 encode16(float v) {
    float u = floor(clamp(v, 0.0, 1.0) * 65535.0 + 0.5);
    float hi = floor(u / 256.0);
    float lo = u - hi * 256.0;
    return vec4(hi / 255.0, lo / 255.0, 0.0, 1.0);
}

void main() {
    vec4 s5 = texelFetch(StateSampler, ivec2(5, 0), 0);

    // scan pass 刚初始化的那一帧 → 抓深度；下一帧 red 会被清 0。
    if (s5.r > 0.5) {
        // 顶行是 carrier 的颜色数据，深度不可信；用下一行的场景深度代替。
        ivec2 sp = ivec2(gl_FragCoord.xy);
        sp.y = min(sp.y, max(int(OutSize.y) - 2, 0));
        float d = texelFetch(DepthSampler, sp, 0).r;
        float nearPlane = max(Scan.z, 0.001);
        float maxDepth = max(Scan.y, 1.0);
        float z = d > 0.0 ? nearPlane / d : maxDepth;
        fragColor = encode16(clamp(z / maxDepth, 0.0, 1.0));
    } else {
        fragColor = texelFetch(PrevSampler, ivec2(gl_FragCoord.xy), 0);
    }
}
