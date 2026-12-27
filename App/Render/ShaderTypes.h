#ifndef ShaderTypes_h
#define ShaderTypes_h
#include <simd/simd.h>

// Shared by Swift and Metal.

typedef struct {
    matrix_float4x4 viewProj;
    matrix_float4x4 invViewProj;
    matrix_float4x4 shadow[2];
    vector_float4 camera;       // xyz, time
    vector_float4 sun;          // direction to the sun, intensity
    vector_float4 racer;        // xyz, speed 0...1
    vector_float4 camRight;     // xyz, aspect
    vector_float4 camUp;        // xyz, finish distance
    vector_float4 field;        // minX, start z, columns, rows
    vector_float4 trail;        // front z of the trail window, unused...
    vector_float4 sunColor;     // rgb
    vector_float4 ambient;      // rgb, haze distance
    vector_float4 horizon;      // rgb away from the sun, cloud brightness
    vector_float4 glow;         // rgb of the horizon towards the sun, 1 in the overgrown city
    vector_float4 zenith;       // rgb, night 0...1
    vector_float4 rock;         // rgb, how much bare rock shows on steep ground
} FrameUniforms;

typedef struct { vector_float4 originSize; } ChunkInstance;     // x, z, size, skirt depth
typedef struct { vector_float4 positionYaw; vector_float4 scale; } ObjectInstance; // scale: xz, y, variant, glow
typedef struct { vector_float4 positionSize; vector_float4 color; } ParticleInstance;
typedef struct { vector_float4 a; vector_float4 b; } TrailStamp; // a: x0 z0 x1 z1; b: half width, depth, ridge, unused
typedef struct { matrix_float4x4 bones[8]; vector_float4 tint; vector_float4 eye; vector_float4 eyeSize; vector_float4 gaze; vector_float4 iris; vector_float4 coat; unsigned int ghost; } CharacterUniforms;
typedef struct { vector_float2 uvScale; vector_float2 texel; float amount; float speed; float flash; float time; } PostUniforms;

#endif
