#version 330
#extension GL_ARB_separate_shader_objects : require
#include <minecraft:globals.glsl>

// void_anchor / 世界空间扫描点云（v2，2026-11-23）
//
// v2 变化：
//   · 「已扫描」= 扫描瞬间相机的视锥（屏幕空间的面 + 深度），不再是以起点为中心的球；
//   · 点按世界坐标网格渲染，转动视角时点跟着表面走；
//   · 周期：扫描 → 保持 → 淡出 → 自动重扫。
//
// 相机朝向来自 core shader carrier：顶行 6/7/8 = magic / yaw16 / pitch16。
// 扫描相机的位姿（位置 + yaw/pitch + 时间）由 void_anchor_scan 写进 persistent target。

uniform sampler2D InSampler;
uniform sampler2D DepthSampler;
uniform sampler2D StateSampler;
uniform sampler2D ScanDepthSampler;

layout(std140) uniform SamplerInfo {
    vec2 OutSize;
    vec2 InSize;
    vec2 DepthSize;
    vec2 StateSize;
    vec2 ScanDepthSize;
};

layout(std140) uniform VoidAnchorScan {
    vec4 Scan;   // x 扫描时长(s), y 最大扫描深度(格), z 近平面, w 扫描线强度
};

layout(std140) uniform VoidAnchorConfig {
    vec4 Config; // x 基础格子大小(格), y 点半径(px), z 深度淡出起点比例, w 调试档
};

layout(std140) uniform VoidAnchorInit {
    vec4 Init;   // x 周期时长(s), y 淡出时长(s), z 淡出起点(s), w 扫描遮挡容差(格)
};

layout(std140) uniform VoidColor {
    vec4 Color;  // rgb 白色点 / 扫描线；w >0.5 四色量化，0 = 原图像素色
};

layout(std140) uniform VoidElement {
    vec4 LavaColor;  // 橙
    vec4 WaterColor; // 蓝
    vec4 GreenColor; // 绿
};

layout(std140) uniform VoidPalette {
    vec4 Palette; // x 色相容差, y 最低饱和度, z 最低亮度, w 保留
};

layout(location = 0) in vec2 texCoord;
layout(location = 0) out vec4 fragColor;

float decode16rg(vec4 c) {
    return (round(c.r * 255.0) * 256.0 + round(c.g * 255.0)) / 65535.0;
}

float decode16ba(vec4 c) {
    return (round(c.b * 255.0) * 256.0 + round(c.a * 255.0)) / 65535.0;
}

float decode24(vec4 c) {
    return (round(c.r * 255.0) * 65536.0 + round(c.g * 255.0) * 256.0 + round(c.b * 255.0)) / 16777215.0;
}

vec3 basisForward(float yawDeg, float pitchDeg) {
    float yr = radians(yawDeg);
    float pr = radians(pitchDeg);
    return vec3(-sin(yr) * cos(pr), sin(pr), cos(yr) * cos(pr));
}

vec3 basisRight(float yawDeg) {
    float yr = radians(yawDeg);
    return vec3(-cos(yr), 0.0, -sin(yr));
}

void main() {
    // 顶行是 carrier 数据，输出黑色盖掉。
    if (gl_FragCoord.y > ScreenSize.y - 1.0) {
        fragColor = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    vec2 uv = texCoord;
    float nearPlane = max(Scan.z, 0.001);
    float tanHalf = tan(radians(35.0));   // 默认 70°；下面用 carrier 的 tanHalf 覆盖
    float aspect = ScreenSize.x / max(ScreenSize.y, 1.0);
    float maxDepth = max(Scan.y, 1.0);

    // ---- 扫描状态 ----
    vec4 s0 = texelFetch(StateSampler, ivec2(0, 0), 0);
    vec4 s1 = texelFetch(StateSampler, ivec2(1, 0), 0);
    vec4 s2 = texelFetch(StateSampler, ivec2(2, 0), 0);
    vec4 s3 = texelFetch(StateSampler, ivec2(3, 0), 0);
    vec4 s4 = texelFetch(StateSampler, ivec2(4, 0), 0);
    vec4 s5 = texelFetch(StateSampler, ivec2(5, 0), 0);
    vec4 s6 = texelFetch(StateSampler, ivec2(6, 0), 0);

    bool stateInit = s5.a > 0.5;
    vec3 scanCam = vec3(decode24(s0), decode24(s1), decode24(s2)) * 65536.0 - 32768.0;
    float startTime = decode16rg(s3);
    float scanYaw = decode16rg(s4) * 360.0;
    float scanPitch = decode16ba(s4) * 180.0 - 90.0;
    float scanTanHalf = clamp(decode16rg(s6) * 2.0, 0.05, 2.0);

    vec3 scanFwd = basisForward(scanYaw, scanPitch);
    vec3 scanRight = basisRight(scanYaw);
    vec3 scanUp = cross(scanRight, scanFwd);

    float cycleDur = max(Init.x, 1.0);
    float sweepDur = max(Scan.x, 0.1);
    float fadeStart = clamp(Init.z, sweepDur, max(cycleDur - 0.001, sweepDur));
    float fadeEnd = min(cycleDur, fadeStart + max(Init.y, 0.001));
    float elapsed = fract(GameTime - startTime + 1.0) * 1200.0;
    float progress = clamp(elapsed / sweepDur, 0.0, 1.0);
    float fade = 1.0 - smoothstep(fadeStart, fadeEnd, elapsed);

    // ---- 扫描线（屏幕空间；只在扫描阶段出现） ----
    float line = 0.0;
    if (stateInit && progress < 1.0) {
        line = 1.0 - smoothstep(0.0, 0.0035, abs(uv.y - (1.0 - progress)));
    }
    vec3 col = Color.rgb * line * max(Scan.w, 0.0);

    // ---- 当前相机 packet ----
    int topY = int(ScreenSize.y) - 1;
    bool hasPacket = false;
    float yaw = 0.0;
    float pitch = 0.0;
    if (ScreenSize.x > 9.5 && topY >= 0) {
        vec4 p0 = texelFetch(InSampler, ivec2(6, topY), 0);
        vec4 p1 = texelFetch(InSampler, ivec2(7, topY), 0);
        vec4 p2 = texelFetch(InSampler, ivec2(8, topY), 0);
        vec4 p3 = texelFetch(InSampler, ivec2(9, topY), 0);
        uint magic = uint(round(p0.r * 255.0)) * 65536u
                   + uint(round(p0.g * 255.0)) * 256u
                   + uint(round(p0.b * 255.0));
        hasPacket = (magic == 0x534341u);
        yaw = decode16rg(p1) * 360.0;
        pitch = decode16rg(p2) * 180.0 - 90.0;
        tanHalf = clamp(decode16rg(p3) * 2.0, 0.05, 2.0);
    }

    // 调试档（Config.w）：1 包状态 / 2 yaw-pitch / 3 原始深度 / 4 进度+线+淡出
    if (Config.w > 0.5 && Config.w < 4.5) {
        if (Config.w < 1.5) {
            col = hasPacket ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
        } else if (Config.w < 2.5) {
            col = vec3(yaw / 360.0, (pitch + 90.0) / 180.0, stateInit ? 0.5 : 0.0);
        } else if (Config.w < 3.5) {
            float debugDepth = texelFetch(DepthSampler, ivec2(gl_FragCoord.xy), 0).r;
            col = vec3(debugDepth, stateInit ? 0.5 : 0.0, hasPacket ? 0.5 : 0.0);
        } else {
            col = vec3(progress, line, fade);
        }
        fragColor = vec4(col, 1.0);
        return;
    }

    if (hasPacket && stateInit) {
        float d = texelFetch(DepthSampler, ivec2(gl_FragCoord.xy), 0).r;
        if (d > 0.0) {
            float z = nearPlane / d;
            vec3 cam = vec3(CameraBlockPos) - CameraOffset;
            vec3 fwd = basisForward(yaw, pitch);
            vec3 right = basisRight(yaw);
            vec3 up = cross(right, fwd);

            vec2 ndc = uv * 2.0 - 1.0;
            vec3 wp = cam + fwd * z
                    + right * (ndc.x * tanHalf * aspect * z)
                    + up * (ndc.y * tanHalf * z);

            // 固定世界格子：不随距离缩放（缩放版已删除；任何随深度变化的
            // 格子尺寸都会在斜面/掠射处留下网格接缝和条状缺洞）。
            float cellSize = max(Config.x, 0.005);
            vec3 cell = floor(wp / cellSize);
            vec3 cc = (cell + 0.5) * cellSize;

            // 当前视角投影（决定点的屏幕位置）
            vec3 delta = cc - cam;
            float zc = dot(delta, fwd);
            if (zc > nearPlane) {
                float xc = dot(delta, right);
                float yc = dot(delta, up);
                vec2 uvC = vec2(0.5 + xc / (2.0 * tanHalf * aspect * zc),
                                0.5 + yc / (2.0 * tanHalf * zc));
                float dpx = length((uv - uvC) * ScreenSize);
                float dotMask = 1.0 - smoothstep(max(Config.y, 0.5), max(Config.y, 0.5) + 1.0, dpx);

                // 扫描时相机的视锥 + 扫描深度快照（遮挡测试）。
                // 用当前像素的实际表面点 wp，而不是格子中心 cc：
                // 背面 / 被遮挡的面在扫描方向上深度大于快照深度，直接淘汰。
                vec3 sd = wp - scanCam;
                float sz = dot(sd, scanFwd);
                bool inScan = false;
                bool visibleAtScan = false;
                float scanRow = 0.0;
                if (sz > nearPlane && sz < maxDepth) {
                    float sx = dot(sd, scanRight);
                    float sy = dot(sd, scanUp);
                    // 扫描投影必须用“扫描时”的 tanHalf；当前 FOV 只用于当前 wp / 点的屏幕位置。
                    vec2 uvScan = vec2(0.5 + sx / (2.0 * scanTanHalf * aspect * sz),
                                       0.5 + sy / (2.0 * scanTanHalf * sz));
                    // 1–2px 边缘余量：扫描屏幕边缘刚出界的表面点也能取到深度。
                    inScan = uvScan.x >= -0.002 && uvScan.x <= 1.002 &&
                             uvScan.y >= -0.002 && uvScan.y <= 1.002;
                    scanRow = uvScan.y;
                    // 调试 6：跳过遮挡测试，用来区分“遮挡判定丢点”和“视锥/位姿丢点”。
                    if (Config.w > 5.5) {
                        visibleAtScan = true;
                    } else if (inScan && (dotMask > 0.0 || Config.w > 4.5)) {
                        // 5×5 取最小绝对深度差；容差用中心 3×3 的深度跨度放大。
                        // 掠射/斜面时 3×3 跨度大 → 容忍大；平坦正面的背面仍会超出容差。
                        // RG 里的 16 bit 深度不能插值，所以用 texelFetch 逐个采。
                        ivec2 basePix = ivec2(clamp(uvScan, vec2(0.0), vec2(1.0)) * ScanDepthSize);
                        ivec2 maxPix = max(ivec2(ScanDepthSize) - ivec2(1), ivec2(0));
                        float bestDiff = 1.0e9;
                        float zMin3 = 1.0e9;
                        float zMax3 = -1.0e9;
                        for (int dy = -2; dy <= 2; ++dy) {
                            for (int dx = -2; dx <= 2; ++dx) {
                                ivec2 sp = clamp(basePix + ivec2(dx, dy), ivec2(0), maxPix);
                                float zs = decode16rg(texelFetch(ScanDepthSampler, sp, 0)) * maxDepth;
                                bestDiff = min(bestDiff, abs(sz - zs));
                                if (dx >= -1 && dx <= 1 && dy >= -1 && dy <= 1) {
                                    zMin3 = min(zMin3, zs);
                                    zMax3 = max(zMax3, zs);
                                }
                            }
                        }
                        float range3 = max(zMax3 - zMin3, 0.0);
                        float tol = max(Init.w, range3 * 0.75);
                        visibleAtScan = bestDiff <= tol;
                    }
                }
                bool linePassed = progress >= 1.0 - scanRow;

                // 调试 5：扫描面 / 扫描线 / 扫描时遮挡
                if (Config.w > 4.5 && Config.w < 5.5) {
                    col = vec3(inScan ? 0.5 : 0.0, linePassed ? 0.5 : 0.0, visibleAtScan ? 0.5 : 0.0);
                    fragColor = vec4(col, 1.0);
                    return;
                }

                if (dotMask > 0.0 && inScan && visibleAtScan && linePassed && fade > 0.0) {
                    vec3 src = texelFetch(InSampler, ivec2(gl_FragCoord.xy), 0).rgb;
                    vec3 pointColor = src;

                    if (Color.w > 0.5) {
                        float mx = max(max(src.r, src.g), src.b);
                        float mn = min(min(src.r, src.g), src.b);
                        float chroma = mx - mn;
                        float sat = mx > 0.0001 ? chroma / mx : 0.0;
                        float hue = 0.0;
                        if (chroma > 0.0001) {
                            if (mx == src.r)      hue = fract((src.g - src.b) / chroma / 6.0);
                            else if (mx == src.g) hue = ((src.b - src.r) / chroma + 2.0) / 6.0;
                            else                  hue = ((src.r - src.g) / chroma + 4.0) / 6.0;
                        }
                        float dOrange = abs(fract(hue - 0.0833 + 0.5) - 0.5);
                        float dGreen  = abs(fract(hue - 0.2650 + 0.5) - 0.5);
                        float dBlue   = abs(fract(hue - 0.6111 + 0.5) - 0.5);
                        float dMin = min(min(dOrange, dGreen), dBlue);
                        vec3 mapped = Color.rgb;
                        if (dMin == dGreen)       mapped = GreenColor.rgb;
                        else if (dMin == dBlue)   mapped = WaterColor.rgb;
                        else if (dMin == dOrange) mapped = LavaColor.rgb;
                        float valueFloor = (dMin == dOrange) ? LavaColor.w : Palette.z;
                        pointColor = (sat >= Palette.y && mx >= valueFloor && dMin <= Palette.x)
                            ? mapped : Color.rgb;
                    }

                    float edgeStart = maxDepth * clamp(Config.z, 0.01, 0.99);
                    float edge = 1.0 - smoothstep(edgeStart, maxDepth + 0.001, sz);
                    col += pointColor * dotMask * clamp(edge, 0.0, 1.0) * fade;
                }
            }
        }
    }

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
