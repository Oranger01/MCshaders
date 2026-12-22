#version 330
#extension GL_ARB_separate_shader_objects : require
#include <minecraft:globals.glsl>

// 世界空间扫描点云
//
// 固定世界格子 + 屏幕点距抽稀（只丢点、不挪点）：点始终世界锚定，
// 扫描 / 遮挡 / 淡出逻辑不变。
//
// 参数（VoidAnchorThin.Thin）：
//   x = 目标屏幕点距(px)，0 = 关闭抽稀（全距离统一；近处受世界格子密度限制）
//   y = 模式：< 0.5 关闭；0.5..1.5 = hash；1.5..2.5 = Bayer4；
//       > 2.5 = blue-noise 贴图（按表面切向格子坐标采样，均匀且无规则点阵）
//   z = 抽稀亮度补偿（0 = 不补；越大远处稀疏点越亮）
//   w = 点的整体透明度/亮度倍率（1 = 原样，<1 更淡）
//   hash 自然但有随机团簇/空洞；Bayer 规则更均匀但点阵可见；blue-noise 最均匀。
//   blue-noise 用表面法向轴判定，块边/掠射处可能选错轴。
//
// 相机朝向来自 core shader carrier：顶行 6/7/8/9 = magic / yaw16 / pitch16 / tanHalf16。
// 扫描相机的位姿（位置 + yaw/pitch + tanHalf + 时间）由 void_anchor_scan 写进 persistent target。

uniform sampler2D InSampler;
uniform sampler2D DepthSampler;
uniform sampler2D StateSampler;
uniform sampler2D ScanDepthSampler;
uniform sampler2D NoiseSampler;

layout(std140) uniform SamplerInfo {
    vec2 OutSize;
    vec2 InSize;
    vec2 DepthSize;
    vec2 StateSize;
    vec2 ScanDepthSize;
    vec2 NoiseSize;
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

layout(std140) uniform VoidAnchorThin {
    vec4 Thin;   // x 目标屏幕点距(px, 0=关), y 模式(<0.5 关 / >=0.5 hash), z 亮度补偿, w 点透明度倍率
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

// 世界格子的稳定随机数 0..1；用于随机抽稀，格子位置不变。
float hash31(vec3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

// 有序抖动（Bayer 4×4）：规则点阵，比白噪声 hash 更均匀。
float bayer2(vec2 a) {
    a = floor(a);
    return fract(a.x * 0.5 + a.y * a.y * 0.75);
}
float bayer4(vec2 a) { return bayer2(a * 0.5) * 0.25 + bayer2(a); }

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

                // ---- 屏幕密度抽稀 ----
                // 固定格子的屏幕点距 ≈ cellSize * (ScreenSize.y / (2*tanHalf)) / zc。
                // 点距 < target 时，按 (spacing/target)^2 的概率随机保留该世界格子；
                // 只丢点、不挪点，所以仍然是世界锚定，也不会引入旧 LOD 的网格接缝。
                float focalPx = ScreenSize.y / (2.0 * max(tanHalf, 0.0001));
                // 用表面深度 z（连续）而不是格子中心 zc（离散）算间距，避免深度阶梯。
                // 目标全距离统一（不再做近远过渡）：屏幕密度恒为 1/target²。
                float spacingPx = cellSize * focalPx / max(z, nearPlane);
                float thinTarget = max(Thin.x, 0.5);

                // 表面法线用深度邻域求，不再用 fract(wp/cellSize) 猜轴：
                // 格子边界上沿表面坐标的 fract 也会是 0，会抢走法向轴，导致一条线上的
                // tanCell/抽稀概率翻转、点连成线（全距离、特定角度都会出现）。
                ivec2 curPix = ivec2(gl_FragCoord.xy);
                ivec2 maxDepthPix = max(ivec2(DepthSize) - ivec2(1), ivec2(0));
                float dL = texelFetch(DepthSampler, clamp(curPix + ivec2(-1, 0), ivec2(0), maxDepthPix), 0).r;
                float dR = texelFetch(DepthSampler, clamp(curPix + ivec2( 1, 0), ivec2(0), maxDepthPix), 0).r;
                float dD = texelFetch(DepthSampler, clamp(curPix + ivec2(0, -1), ivec2(0), maxDepthPix), 0).r;
                float dU = texelFetch(DepthSampler, clamp(curPix + ivec2(0,  1), ivec2(0), maxDepthPix), 0).r;
                vec2 texel = 1.0 / ScreenSize;
                vec2 uvL = uv - vec2(texel.x, 0.0);
                vec2 uvR = uv + vec2(texel.x, 0.0);
                vec2 uvD = uv - vec2(0.0, texel.y);
                vec2 uvU = uv + vec2(0.0, texel.y);
                float zL = dL > 0.0 ? nearPlane / dL : z;
                float zR = dR > 0.0 ? nearPlane / dR : z;
                float zD = dD > 0.0 ? nearPlane / dD : z;
                float zU = dU > 0.0 ? nearPlane / dU : z;
                vec3 wL = cam + fwd * zL + right * ((uvL.x * 2.0 - 1.0) * tanHalf * aspect * zL) + up * ((uvL.y * 2.0 - 1.0) * tanHalf * zL);
                vec3 wR = cam + fwd * zR + right * ((uvR.x * 2.0 - 1.0) * tanHalf * aspect * zR) + up * ((uvR.y * 2.0 - 1.0) * tanHalf * zR);
                vec3 wD = cam + fwd * zD + right * ((uvD.x * 2.0 - 1.0) * tanHalf * aspect * zD) + up * ((uvD.y * 2.0 - 1.0) * tanHalf * zD);
                vec3 wU = cam + fwd * zU + right * ((uvU.x * 2.0 - 1.0) * tanHalf * aspect * zU) + up * ((uvU.y * 2.0 - 1.0) * tanHalf * zU);
                vec3 nc = cross(wR - wL, wU - wD);
                vec3 n = length(nc) > 1.0e-9 ? normalize(nc) : vec3(1.0, 0.0, 0.0);
                vec3 an = abs(n);
                vec3 viewDir = normalize(delta);
                vec2 tanCell;
                if (an.x >= an.y && an.x >= an.z) {
                    tanCell = cell.yz;
                } else if (an.y >= an.z) {
                    tanCell = cell.xz;
                } else {
                    tanCell = cell.xy;
                }
                float cosInc = abs(dot(n, viewDir));
                // 单个世界格子在屏幕上的面积（px²）：s² * cosInc（掠射压缩按面积算）。
                float cosFloor = max(cosInc, 0.0009);
                float footprint = spacingPx * spacingPx * cosFloor;

                bool thinOn = (Thin.x > 0.0) && (Thin.y >= 0.5) && (Config.w <= 5.5);
                float thinKeepProb = 1.0;
                bool keepPoint = true;
                if (thinOn) {
                    float t2 = thinTarget * thinTarget;
                    if (footprint < t2) {
                        // 格子屏幕面积 ≥ 1px² 时 p = footprint/target²（每 target² 像素一个点）。
                        // 格子 < 1px（远处/掠射）时，每个像素只能采样到「自己所在的格子」，
                        // 若仍用 footprint/target²，可见点密度会再乘一个 footprint。把面积项下限钳到 1px²：
                        // p = max(footprint, 1) / target² → 每 target² 像素恰好一个点。
                        thinKeepProb = clamp(max(footprint, 1.0) / t2, 0.0, 1.0);
                    }
                    if (Thin.y > 2.5) {
                        // blue-noise：按表面切向格子坐标 texelFetch 256x256 噪声贴图。
                        // RG 存 16 bit 排序值（R 高字节 / G 低字节）；再用格子的 hash
                        // 做亚级抖动。不能用 texture()：bilinear/mip 会抬高最低阈值。
                        ivec2 ncell = ivec2(mod(tanCell, 256.0));
                        vec4 nv = texelFetch(NoiseSampler, ncell, 0);
                        float nrank = round(nv.r * 255.0) * 256.0 + round(nv.g * 255.0);
                        float blueDither = (nrank + hash31(cell)) / 65536.0;
                        // 掠射面（cosInc 小）不用世界空间 blue-noise：世界各向同性的
                        // 点阵投影到掠射面会被压成沿视线的密集条带/射线。改为逐格 hash
                        // 随机抽稀（屏幕上是各向同性的随机点），按 cosInc 平滑混合过渡。
                        // 另外 cell 在屏幕上太小（footprint 小，远处/高空俯视）也不能用
                        // blue-noise：p 很小时最低 rank 的 texel 会退化成规则的世界格点阵，
                        // 像素采样会与这个格点阵混叠，产生弧形/扇形成片空缺。
                        // footprint 小于 ~4px² 时用逐格 hash 随机；4→16 平滑过渡回 blue-noise。
                        float hashDither = hash31(cell + vec3(19.19, 7.31, 43.7));
                        float wBlue = smoothstep(0.15, 0.4, cosInc) * smoothstep(4.0, 16.0, footprint);
                        bool useBlue = hash31(cell + vec3(3.7, 11.3, 29.1)) < wBlue;
                        float dither = useBlue ? blueDither : hashDither;
                        keepPoint = (dither < thinKeepProb);
                    } else {
                        float dither;
                        if (Thin.y > 1.5) {
                            // Bayer：用格子的 3D 坐标拼一个 2D 平面；规则点阵，更均匀。
                            dither = bayer4(vec2(cell.x + cell.z, cell.y + cell.z));
                        } else {
                            dither = hash31(cell);
                        }
                        keepPoint = (dither < thinKeepProb);
                    }
                }
                float thinGain = 1.0 + max(Thin.z, 0.0) * (1.0 - thinKeepProb);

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
                //   R = inScan，G = linePassed，B = visibleAtScan（各 0.5 表示通过）
                if (Config.w > 4.5 && Config.w < 5.5) {
                    col = vec3(inScan ? 0.5 : 0.0, linePassed ? 0.5 : 0.0, visibleAtScan ? 0.5 : 0.0);
                    fragColor = vec4(col, 1.0);
                    return;
                }
                // 调试 7：扫描深度灰度（sz/128，远亮近暗）——看表面是平面还是起伏地形
                if (Config.w > 6.5 && Config.w < 7.5) {
                    fragColor = vec4(vec3(clamp(sz / maxDepth, 0.0, 1.0)), 1.0);
                    return;
                }
                // 调试 8：掠射 cosInc 灰度（1=正对，0=掠射）
                if (Config.w > 7.5 && Config.w < 8.5) {
                    fragColor = vec4(vec3(cosInc), 1.0);
                    return;
                }

                if (dotMask > 0.0 && inScan && visibleAtScan && linePassed && fade > 0.0 && keepPoint) {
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
                    } else {
                        // 颜色映射关闭（Color.w <= 0.5）：亮度映射拉满 —— 保持色相/饱和度，
                        // 把最大通道归一化到 1（暗场景像素也会变成满亮度彩色点；纯黑用 Color.rgb）。
                        float mx = max(max(src.r, src.g), src.b);
                        pointColor = mx > 0.0001 ? src / mx : Color.rgb;
                    }

                    float edgeStart = maxDepth * clamp(Config.z, 0.01, 0.99);
                    float edge = 1.0 - smoothstep(edgeStart, maxDepth + 0.001, sz);
                    float thinOpacity = clamp(Thin.w, 0.0, 2.0);
                    col += pointColor * thinOpacity * thinGain * dotMask * clamp(edge, 0.0, 1.0) * fade;
                }
            }
        }
    }

    fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
