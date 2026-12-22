#version 330
#extension GL_ARB_separate_shader_objects : require

// 正五边形径向映射 / PentagonRoom
// 独立资源包：只覆盖 minecraft:core/terrain.vsh，单独启用即可生效
// 把现有方形房间的平面径向拉成正五边形：
//   θ 不变；r_sq(θ) 是方形边界半径；r_pent(θ) 是正五边形边界半径；
//   s = r / r_sq；新半径 = s * r_pent。
// 结果：视觉上是五个 108° 角的五边形房间；方形原来的四个角变成五边形边上的
// 平滑点，五个新角落在原方形墙上的位置；墙是直的；纹理径向拉伸；
// 碰撞仍是原方形。五边形按“包住原方形”缩放，玩家不会走出视觉房间。
// ⚠️ 方块没有 Normal 输入；盒内默认用原版光图，`ROOM_FULLBRIGHT` 可切回固定全亮。
// ⚠️ Sodium 不兼容（Sodium 有自己的一套地形 shader）；测试时禁用 Sodium/Iris。

#include <minecraft:fog.glsl>
#include <minecraft:globals.glsl>
#include <minecraft:projection.glsl>
#include <minecraft:sample_lightmap.glsl>
#include <minecraft:terrainglobals.glsl>
#ifndef MULTIDRAW_TERRAIN
    #include <minecraft:chunksection.glsl>
#endif

layout(location = 0) in vec3 Position;
layout(location = 1) in vec4 Color;
layout(location = 2) in vec2 UV0;
layout(location = 3) in ivec2 UV2;
#ifdef MULTIDRAW_TERRAIN
layout(location = 4) in ivec3 ChunkPosition;
layout(location = 5) in float ChunkVisibility;
#endif

#ifndef OIT_ALPHA_ONLY
uniform sampler2D Sampler2;
#endif

layout(location = 0) out float sphericalVertexDistance;
layout(location = 1) out float cylindricalVertexDistance;
layout(location = 2) out vec4 vertexColor;
layout(location = 3) out vec2 texCoord0;
layout(location = 4) out float chunkVisibility;

// ---- 房间 ----
// 内部 30x30x5，中心 (0, 202, 0)；方块跨度 -16..16，内墙面在 ±15。
const float ROOM_CX = 0.0;
const float ROOM_CY = 202.0;
const float ROOM_CZ = 0.0;
const float ROOM_HX = 16.1;
const float ROOM_HY = 3.6;
const float ROOM_HZ = 16.1;

// 源方形半宽：取方块外沿 16，覆盖地板/天花板和墙。
const float PENT_SOURCE_HALF = 16.0;

// 目标正五边形：
//   PENT_ROT_DEG 是一个顶点所在的方位角（90 = +Z，玩家面朝 +Z 时正对顶点）。
//   PENT_RADIUS 是外接圆半径；28 时五边形刚好包住源方形（方形角 22.63，五边形边界 22.93）。
//   边长 ≈ 2*R*sin36° ≈ 32.9，房间比原方形大一些。
const float PENT_ROT_DEG = 90.0;
const float PENT_RADIUS = 28.0;
const float PENT_SIDE_NORMAL0 = PENT_ROT_DEG + 36.0;
const float PENT_APOTHEM = PENT_RADIUS * 0.8090169943749475; // R * cos36°

// 房间内是否强制全亮：
//   true  = 用固定全亮光图（浮空测试房间不会全黑）
//   false = 原版光图（方块光 / 天光；封闭浮空房间会很暗，需要自己加光源）
const bool ROOM_FULLBRIGHT = false;

// 房间内是否忽略 Color 的 AO / 面明暗：
//   false = Color * lightmap（保留原版角落 AO 和顶/侧面明暗）
//   true  = 只用 lightmap（消除墙角 AO，但墙面也会变平；光源方块现在能完全控制亮度）
// ⚠️ Color 里的 AO 是烘焙在方块顶点上的，和光源无关；加光源不会消掉它。
const bool ROOM_FLAT_LIGHT = true;

// 诊断开关：true 时变洋红。
const bool DEBUG_TINT_ALL = false;
const bool DEBUG_TINT_ROOM = false;

void main() {
    vec3 pos = Position + (ChunkPosition - CameraBlockPos) + CameraOffset;
    vec3 camPos = vec3(CameraBlockPos) - CameraOffset;
    vec3 world = camPos + pos;

    bool inRoom = abs(world.x - ROOM_CX) <= ROOM_HX &&
                  abs(world.z - ROOM_CZ) <= ROOM_HZ &&
                  abs(world.y - ROOM_CY) <= ROOM_HY;

    vec3 drawPos = pos;
    if (inRoom) {
        vec3 centerRel = vec3(ROOM_CX, ROOM_CY, ROOM_CZ) - camPos;
        vec3 d = pos - centerRel;

        float a = PENT_SOURCE_HALF;
        float r = length(d.xz);
        float theta = (r > 0.0001) ? atan(d.z, d.x) : 0.0;

        // 方形边界半径
        float rsq = a / max(abs(cos(theta)), abs(sin(theta)));

        // 正五边形边界半径：到最近一条边的法线角差 Δ，r = apothem / cos(Δ)。
        float thetaDeg = degrees(theta);
        float delta = mod(thetaDeg - PENT_SIDE_NORMAL0 + 36.0, 72.0) - 36.0;
        float rp = PENT_APOTHEM / max(cos(radians(delta)), 0.0001);

        // 归一化径向距离 -> 保持 θ，把半径拉到五边形边界。
        float s = clamp(r / max(rsq, 0.0001), 0.0, 1.0);
        float rNew = s * rp;
        vec2 plan = vec2(rNew * cos(theta), rNew * sin(theta));

        drawPos = centerRel + vec3(plan.x, d.y, plan.y);
    }

    gl_Position = ProjMat * ModelViewMat * vec4(drawPos, 1.0);

    sphericalVertexDistance = fog_spherical_distance(drawPos);
    cylindricalVertexDistance = fog_cylindrical_distance(drawPos);
#ifndef OIT_ALPHA_ONLY
    if (DEBUG_TINT_ALL || (DEBUG_TINT_ROOM && inRoom)) {
        vertexColor = vec4(8.0, 0.0, 8.0, 1.0);
    } else if (inRoom && ROOM_FLAT_LIGHT) {
        // 丢掉 Color：没有 AO、没有面明暗，亮度完全由光图/光源决定。
        vertexColor = sample_lightmap(Sampler2, UV2);
    } else if (inRoom && ROOM_FULLBRIGHT) {
        vertexColor = Color * texture(Sampler2, vec2(0.96875));
    } else {
        vertexColor = Color * sample_lightmap(Sampler2, UV2);
    }
#else
    vertexColor = Color;
#endif
    texCoord0 = UV0;

    const float chunkFullyVisibleRange = 16.0;
    float dist = length(drawPos);
    chunkVisibility = mix(1.0, ChunkVisibility, clamp((dist - chunkFullyVisibleRange) / chunkFullyVisibleRange, 0.0, 1.0));
}
