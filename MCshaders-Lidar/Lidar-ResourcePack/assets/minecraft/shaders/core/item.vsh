#version 330
#extension GL_ARB_separate_shader_objects : require

#include <minecraft:light.glsl>
#include <minecraft:fog.glsl>
#include <minecraft:dynamictransforms.glsl>
#include <minecraft:projection.glsl>
#include <minecraft:sample_lightmap.glsl>

layout(location = 0) in vec3 Position;
layout(location = 1) in vec4 Color;
layout(location = 2) in vec2 UV0;
layout(location = 3) in ivec2 UV1;
layout(location = 4) in ivec2 UV2;
#ifdef GLINT_SPECIAL
layout(location = 5) in vec2 UV3;
#endif
layout(location = 6) in vec3 Normal;

#ifndef OIT_ALPHA_ONLY
uniform sampler2D Sampler1;
uniform sampler2D Sampler2;

layout(location = 0) out float sphericalVertexDistance;
layout(location = 1) out float cylindricalVertexDistance;
#endif
layout(location = 2) out vec4 vertexColor;
#ifndef OIT_ALPHA_ONLY
layout(location = 3) out vec4 lightMapColor;
layout(location = 4) out vec4 overlayColor;
#endif

layout(location = 5) out vec2 texCoord0;
#ifdef GLINT
layout(location = 6) out vec2 texCoordGlint;
#endif

#include <minecraft:globals.glsl>
uniform sampler2D Sampler0;
layout(location = 10) flat out int EscherCarrier;
layout(location = 11) flat out vec3 EscherWord;
vec3 escherWordRgb(uint word) {
    return vec3(float((word >> 16u) & 255u), float((word >> 8u) & 255u), float(word & 255u)) / 255.0;
}
void main() {
    vec4 escherMarker = texelFetch(Sampler0, ivec2(UV0 * vec2(textureSize(Sampler0, 0))), 0);
    int escherIndex = int(round(escherMarker.r * 255.0)) + 256 * int(round(escherMarker.g * 255.0));

    // LR hitdir_v2 carrier: marker B=239 A=247, top-row pixels 0..5.
    bool isHitdirCarrier = abs(escherMarker.b * 255.0 - 239.0) < 0.1 &&
                           abs(escherMarker.a * 255.0 - 247.0) < 0.1 && escherIndex < 6;
    // ShaderPack scan carrier: marker B=240 A=248, top-row pixels 6..9.
    bool isScanCarrier = abs(escherMarker.b * 255.0 - 240.0) < 0.1 &&
                         abs(escherMarker.a * 255.0 - 248.0) < 0.1 && escherIndex < 4;

    EscherCarrier = int(isHitdirCarrier || isScanCarrier);
    EscherWord = Color.rgb;
    if (EscherCarrier != 0) {
        mat3 escherView = mat3(ModelViewMat);
        vec3 escherForward = transpose(escherView) * vec3(0.0, 0.0, -1.0);

        if (isHitdirCarrier) {
            if (escherIndex == 0) {
                EscherWord = escherWordRgb(0x485244u);
            } else if (escherIndex == 1) {
                float escherYaw = mod(degrees(atan(-escherForward.x, escherForward.z)) + 360.0, 360.0);
                uint escherYaw16 = uint(round(escherYaw / 360.0 * 65535.0));
                EscherWord = vec3(float((escherYaw16 >> 8u) & 255u), float(escherYaw16 & 255u), 0.0) / 255.0;
            }
        } else {
            if (escherIndex == 0) {
                EscherWord = escherWordRgb(0x534341u);   // "SCA"
            } else if (escherIndex == 1) {
                float scanYaw = mod(degrees(atan(-escherForward.x, escherForward.z)) + 360.0, 360.0);
                uint scanYaw16 = uint(round(scanYaw / 360.0 * 65535.0));
                EscherWord = vec3(float((scanYaw16 >> 8u) & 255u), float(scanYaw16 & 255u), 0.0) / 255.0;
            } else if (escherIndex == 2) {
                float scanPitch = degrees(asin(clamp(escherForward.y, -1.0, 1.0)));
                uint scanPitch16 = uint(round((scanPitch + 90.0) / 180.0 * 65535.0));
                EscherWord = vec3(float((scanPitch16 >> 8u) & 255u), float(scanPitch16 & 255u), 0.0) / 255.0;
            } else {
                // 像素 9：tanHalf（投影矩阵的 1/ProjMat[1][1]），编码 0..2。
                float scanTanHalf = 1.0 / max(ProjMat[1][1], 0.0001);
                uint scanTan16 = uint(round(clamp(scanTanHalf / 2.0, 0.0, 1.0) * 65535.0));
                EscherWord = vec3(float((scanTan16 >> 8u) & 255u), float(scanTan16 & 255u), 0.0) / 255.0;
            }
        }

        const vec2 escherCorners[4] = vec2[](vec2(0.0, 1.0), vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(1.0, 1.0));
        float escherPixelX = isHitdirCarrier ? float(escherIndex) : 6.0 + float(escherIndex);
        vec2 escherPixel = vec2(escherPixelX, ScreenSize.y - 1.0);
        gl_Position = vec4((escherPixel + escherCorners[gl_VertexIndex % 4]) * 2.0 / ScreenSize - 1.0, 1.0, 1.0);
        return;
    }

    gl_Position = ProjMat * ModelViewMat * vec4(Position, 1.0);

    #ifndef OIT_ALPHA_ONLY
    sphericalVertexDistance = fog_spherical_distance(Position);
    cylindricalVertexDistance = fog_cylindrical_distance(Position);
    #endif
    vertexColor = minecraft_mix_light(Light0_Direction, Light1_Direction, Normal, Color);
    #ifndef OIT_ALPHA_ONLY
    lightMapColor = sample_lightmap(Sampler2, UV2);
    overlayColor = texelFetch(Sampler1, UV1, 0);
    #endif

    texCoord0 = UV0;
    #ifdef GLINT
    #ifdef GLINT_SPECIAL
    texCoordGlint = (TextureMat * vec4(UV3, 0.0, 1.0)).xy;
    #else
    texCoordGlint = (TextureMat * vec4(UV0, 0.0, 1.0)).xy;
    #endif
    #endif
}
