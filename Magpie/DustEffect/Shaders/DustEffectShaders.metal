#include <metal_stdlib>

using namespace metal;

// The dust of a deleted card. One grain per point of the card.
//
// A ragged front crosses the card from its top right corner to its bottom left one. Ahead of it the picture stays
// intact and sharp; behind it the grains are taken by a wind blowing up and to the right, into the space the card has
// already left. Neighbouring grains get nearly the same wind, so they travel as veils and strands, not as noise.
// Times are in seconds, positions in points with the origin at the bottom left.

struct Rectangle {
    float2 origin;
    float2 size;
};

constant static float2 quadVertices[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

// How long the front takes to cross the card. DustFluidSimulation.sweepDuration follows it.
constant static float sweepDuration = 0.9;

struct QuadVertexOut {
    float4 position [[position]];
    float2 uv;
    float alpha;
    // Position inside the quad, from -1 to 1 on each axis.
    float2 local;
    // 0 draws the grain as a square, 1 as a soft disc.
    float roundness;
    float glint;
};

static float4 dustClipPosition(const device Rectangle &rect, float2 size, float2 position) {
    float2 result = rect.origin + position / size * rect.size;
    return float4(result * 2.0 - 1.0, 0.0, 1.0);
}

struct Particle {
    packed_float2 offset;
    packed_float2 velocity;
    // Seconds the grain lives once it is loose.
    float lifetime;
    // Seconds since it came loose; negative while it is still part of the picture.
    float age;
};

static inline uint dustHash(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

// A random value in [0, 1) for a grain; `salt` picks independent values for the same grain.
static inline float dustRandom(uint particleId, uint salt) {
    return float(dustHash(particleId * 0x9e3779b9u + salt) >> 8) * (1.0 / 16777216.0);
}

static float2 dustGradient(float2 cell) {
    uint n = dustHash(uint(int(cell.x)) * 0x8da6b343u ^ uint(int(cell.y)) * 0xd8163841u);
    float angle = float(n >> 8) * (6.2831853 / 16777216.0);
    return float2(cos(angle), sin(angle));
}

// Smooth gradient noise, about -0.7 to 0.7.
static float dustNoise(float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(mix(dot(dustGradient(i), f),
                   dot(dustGradient(i + float2(1, 0)), f - float2(1, 0)), u.x),
               mix(dot(dustGradient(i + float2(0, 1)), f - float2(0, 1)),
                   dot(dustGradient(i + float2(1, 1)), f - float2(1, 1)), u.x), u.y);
}

// Swirls with no sources or sinks, so the dust folds into strands without piling up.
static float2 dustCurl(float2 p) {
    constexpr float e = 0.05;
    float dx = dustNoise(p + float2(e, 0)) - dustNoise(p - float2(e, 0));
    float dy = dustNoise(p + float2(0, e)) - dustNoise(p - float2(0, e));
    return float2(dy, -dx) / (2.0 * e);
}

// When the front reaches a grain, in seconds.
static float dustReleaseTime(uint2 size, float2 position, uint gid) {
    float2 fraction = position / float2(size);
    float along = 0.68 * (1.0 - fraction.x) + 0.32 * (1.0 - fraction.y);
    float edge = clamp(0.5 + 0.75 * dustNoise(position / 64.0) + 0.38 * dustNoise(position / 23.0 + 31.0)
                       + 0.16 * dustNoise(position / 8.0 + 77.0), 0.0, 1.0);
    // A few strays leave ahead of the edge; most of it is clean.
    float stray = dustRandom(gid, 6);
    float time = 0.74 * along + 0.34 * edge - 0.12 + 0.04 * (1.0 - stray * stray * stray);
    return sweepDuration * max(time, 0.0);
}

kernel void dustEffectInitializeParticle(
    device Particle *particles [[ buffer(0) ]],
    const device uint2 &size [[ buffer(1) ]],
    uint gid [[ thread_position_in_grid ]]
) {
    if (gid >= size.x * size.y) {
        return;
    }
    float2 position = float2(gid % size.x, gid / size.x);

    Particle particle;
    particle.offset = packed_float2(0.0, 0.0);
    float angle = dustRandom(gid, 1) * 6.2831853;
    particle.velocity = packed_float2(float2(cos(angle), sin(angle)) * 5.0 * dustRandom(gid, 2));
    // Patches live and fade together, which thins the cloud into wisps; a grain's own luck softens their outlines.
    float patch = smoothstep(-0.4, 0.45, dustNoise(position / 34.0 + 11.0) + 0.5 * dustNoise(position / 13.0 + 5.0));
    float luck = dustRandom(gid, 3);
    particle.lifetime = 0.4 + 0.5 * patch + 0.75 * luck * luck * luck;
    particle.age = -10.0;
    particles[gid] = particle;
}

struct ParticleFluidParams {
    float2 itemOrigin;
    float2 itemSize;
    float cellSize;
    float isEnabled;
};

static float dustStreamFunctionAt(texture2d<float, access::read> streamFunction, int2 position) {
    int2 maxPosition = int2(streamFunction.get_width(), streamFunction.get_height()) - 1;
    if (any(position < 0) || any(position > maxPosition)) {
        return 0.0;
    }
    return streamFunction.read(uint2(position)).x;
}

// The velocity of the simulated air at `position`: the curl of the bilinearly interpolated stream function. Such a
// field carries no divergence at all, so the dust neither bunches up nor thins out.
static float2 dustFlowVelocity(texture2d<float, access::read> streamFunction, float cellSize, float2 position) {
    float2 gridPosition = position / cellSize - 0.5;
    float2 cell = floor(gridPosition);
    float2 fraction = gridPosition - cell;
    int2 origin = int2(cell);

    float s00 = dustStreamFunctionAt(streamFunction, origin);
    float s10 = dustStreamFunctionAt(streamFunction, origin + int2(1, 0));
    float s01 = dustStreamFunctionAt(streamFunction, origin + int2(0, 1));
    float s11 = dustStreamFunctionAt(streamFunction, origin + int2(1, 1));

    float dx = mix(s10 - s00, s11 - s01, fraction.y);
    float dy = mix(s01 - s00, s11 - s10, fraction.x);
    return float2(dy, -dx) * cellSize;
}

kernel void dustEffectUpdateParticle(
    device Particle *particles [[ buffer(0) ]],
    const device uint2 &size [[ buffer(1) ]],
    const device float &phase [[ buffer(2) ]],
    const device float &timeStep [[ buffer(3) ]],
    const device ParticleFluidParams &fluid [[ buffer(4) ]],
    texture2d<float, access::read> streamFunction [[ texture(0) ]],
    uint gid [[ thread_position_in_grid ]]
) {
    if (gid >= size.x * size.y) {
        return;
    }
    Particle particle = particles[gid];
    if (particle.age >= particle.lifetime) {
        return;
    }
    float2 cell = float2(gid % size.x, gid / size.x);
    float age = phase - dustReleaseTime(size, cell, gid);
    if (age <= 0.0) {
        particles[gid].age = age;
        return;
    }

    float2 base = (cell + 0.5) * fluid.itemSize / float2(size);
    float2 local = base + float2(particle.offset);

    // The wind picks a grain up gently, then carries it faster and faster.
    float carried = smoothstep(0.0, 0.6, age);
    float2 wind = float2(125.0, 88.0) * (0.3 + 1.4 * carried);
    // The swirls drift with the wind, so a strand keeps its shape while it travels.
    float2 drift = float2(26.0, 20.0) * phase;
    wind += dustCurl((local - drift) / 74.0) * 58.0 * (0.35 + 0.65 * carried);
    wind += dustCurl((local - drift * 1.6) / 27.0 + 40.0) * 20.0 * carried;
    if (fluid.isEnabled != 0.0) {
        wind += dustFlowVelocity(streamFunction, fluid.cellSize, fluid.itemOrigin + local) * 0.9;
    }
    // Lighter grains follow the air more closely.
    wind *= 1.0 + (0.5 * dustRandom(gid, 7) - 0.2) * carried;

    float2 velocity = float2(particle.velocity);
    velocity += (wind - velocity) * (1.0 - exp(-6.0 * timeStep));
    particle.velocity = packed_float2(velocity);
    particle.offset += velocity * timeStep;
    particle.age = age;
    particles[gid] = particle;
}

vertex QuadVertexOut dustEffectVertex(
    const device Rectangle &rect [[ buffer(0) ]],
    const device float2 &size [[ buffer(1) ]],
    const device uint2 &particleResolution [[ buffer(2) ]],
    const device Particle *particles [[ buffer(3) ]],
    unsigned int vid [[ vertex_id ]],
    unsigned int particleId [[ instance_id ]]
) {
    QuadVertexOut out;
    Particle particle = particles[particleId];
    if (particle.age >= particle.lifetime) {
        // A faded grain collapses to a point outside the viewport, so it is not rasterized.
        out = {};
        out.position = float4(-2.0, -2.0, 0.0, 1.0);
        return out;
    }

    float2 quadVertex = quadVertices[vid];
    float2 particleSize = size / float2(particleResolution);
    float2 corner = float2(particleId % particleResolution.x, particleId / particleResolution.x) * particleSize;
    out.uv = (corner + quadVertex * particleSize) / size;

    // In place, a grain is exactly its square of the picture. Loose, it first swells, which hides the gaps that open
    // between grains, then dwindles to a speck: the picture turns to powder without a stage of static in between.
    float loose = smoothstep(0.0, 0.1, particle.age);
    float life = max(particle.age, 0.0) / particle.lifetime;
    float luck = dustRandom(particleId, 4);
    float grain = 2.3 + 0.7 * luck * luck * luck;
    float dwindle = mix(1.0, 0.36, smoothstep(0.1, 0.8, life));
    float points = mix(1.0, grain * dwindle, loose);

    // One grain in forty catches the light once on its way.
    float glint = 0.0;
    if (dustRandom(particleId, 5) > 0.975) {
        float moment = 0.35 + 0.4 * dustRandom(particleId, 8);
        glint = exp(-pow((life - moment) / 0.09, 2.0));
        points += 1.6 * glint;
    }

    float2 center = corner + 0.5 * particleSize + float2(particle.offset);
    float2 position = center + (quadVertex - 0.5) * particleSize * points;
    out.position = dustClipPosition(rect, size, position);
    out.local = quadVertex * 2.0 - 1.0;
    out.roundness = loose;
    out.alpha = 1.0 - smoothstep(0.12, 1.0, life);
    out.glint = glint;
    return out;
}

fragment half4 dustEffectFragment(
    QuadVertexOut in [[stage_in]],
    texture2d<half, access::sample> inTexture [[ texture(0) ]]
) {
    constexpr sampler sampler(coord::normalized, address::clamp_to_edge, filter::linear);
    half4 color = inTexture.sample(sampler, float2(in.uv.x, 1.0 - in.uv.y));

    // A grain in place fills its whole quad, so the intact picture shows no seams.
    float disc = 1.0 - smoothstep(0.5, 1.0, length(in.local));
    color *= half(in.alpha * mix(1.0, disc, in.roundness));

    // Towards a warm white; the colour is premultiplied.
    color.rgb = mix(color.rgb, half3(1.0h, 0.98h, 0.94h) * color.a, half(0.85 * in.glint));
    return color;
}
