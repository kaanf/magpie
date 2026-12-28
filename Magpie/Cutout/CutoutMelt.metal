#include <metal_stdlib>

using namespace metal;

// The old background melts into fog. It starts at the upper right and spreads unevenly towards the lower left, like the
// delete dust: shapes first bend and are drawn out while they can still be read, then they go soft, and a pale fog takes
// them away. Light is only a breath in the fog, never a line. The subject is a sharp layer above this one; while it is
// lifted, its shadow falls here.
// Positions are in points, y down; time is in seconds. The result is premultiplied.

namespace cutout {

struct Params {
    float2 size;
    float time;
    float isDark;
    // How far the subject is lifted, 0...1.
    float lift;
};

struct VertexOut {
    float4 position [[position]];
    float2 point;
};

vertex VertexOut meltVertex(uint id [[vertex_id]], constant Params &params [[buffer(0)]]) {
    float2 corner = float2(id & 1, id >> 1);
    VertexOut out;
    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
    out.point = corner * params.size;
    return out;
}

constexpr sampler smooth(coord::normalized, address::clamp_to_edge, filter::linear);

// The background alone, blurred by about `radius` points. The levels hold it with a hole where the subject is, so
// alpha says how much of a blurred pixel is background.
static float4 haze(array<texture2d<float>, 5> levels, float2 at, float radius) {
    constexpr float radii[5] = {0.0, 4.0, 12.0, 30.0, 70.0};
    int i = 0;
    while (i < 3 && radius > radii[i + 1]) { i++; }
    float part = saturate((radius - radii[i]) / (radii[i + 1] - radii[i]));
    return mix(levels[i].sample(smooth, at), levels[i + 1].sample(smooth, at), part);
}

// `under`: what to take deep under the subject, where no background is close by.
static float3 background(array<texture2d<float>, 5> levels, float2 at, float radius, float3 under) {
    float4 color = haze(levels, 1.0 - abs(fract(at * 0.5) * 2.0 - 1.0), radius);
    return mix(under, color.rgb / max(color.a, 0.004), smoothstep(0.02, 0.2, color.a));
}

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}

// Large soft folds that lie across the wind and move with it.
static float folds(float2 p, float time, float2 wind) {
    float2 r = float2(dot(p, wind), dot(p, float2(-wind.y, wind.x)));
    float bow = noise(r / float2(330, 260) + 3.0);
    r.x += 90.0 * sin(r.y / 210.0 + bow * 3.0) + 70.0 * bow - time * 95.0;
    float wide = sin(r.x / 31.0 + bow * 2.0) * (0.55 + 0.45 * noise(r / float2(150, 240) + 8.0));
    float narrow = sin(r.x / 17.3 + r.y / 190.0) * noise(r / float2(120, 200) + 1.0);
    return 0.5 + 0.36 * wide + 0.14 * narrow;
}

fragment float4 meltFragment(VertexOut in [[stage_in]], constant Params &params [[buffer(0)]],
                             texture2d<float> picture [[texture(0)]],
                             array<texture2d<float>, 5> levels [[texture(1)]]) {
    // Everything below is laid out for a picture 900 points wide.
    float unit = clamp(params.size.x / 900.0, 0.45, 1.4);
    float2 size = params.size / unit;
    float2 p = in.point / unit;
    float2 at = p / size;
    float t = params.time;
    float2 wind = normalize(float2(1.0, -0.62));

    // The subject's shadow, on whatever lies below it.
    float shadow = saturate(1.0 - haze(levels, (p - float2(0.0, 20.0 * params.lift)) / size, 26.0 * unit).a)
        * params.lift * mix(0.34, 0.55, params.isDark);

    // How far this spot is, 0...1: later to the lower left, and not in a straight line.
    float span = size.x * wind.x - size.y * wind.y;
    float along = 1.0 - saturate((dot(p, wind) - size.y * wind.y) / span);
    float uneven = 0.75 * noise(p / 250.0 + 4.3) + 0.25 * noise(p / 110.0 + 1.2);
    float age = saturate((t - (along * 0.60 + (uneven - 0.5) * 0.36 + 0.05)) / 0.95);
    if (age >= 1.0) { return float4(0.0, 0.0, 0.0, shadow); }
    float3 sharp = picture.sample(smooth, at).rgb;
    if (age <= 0.0) { return float4(sharp * (1.0 - shadow), 1.0); }

    float bent = smoothstep(0.0, 0.42, age);
    float2 lay = p * 0.72;
    float height = folds(lay, t, wind);
    float2 slope = (float2(folds(lay + float2(6, 0), t, wind), folds(lay + float2(0, 6), t, wind)) - height) * 12.0;

    // Shapes are drawn out along the way they go. The blur comes later, or nobody would see them melt.
    float2 way = normalize(wind + slope * 0.45);
    float reach = 105.0 * smoothstep(0.0, 0.80, age);
    float2 from = p - slope * bent * 46.0;
    float blur = mix(1.0, 62.0, pow(smoothstep(0.12, 0.92, age), 1.7)) * smoothstep(0.0, 0.25, age);
    blur = max(blur, reach * 0.035) * unit;

    float4 far = levels[4].sample(smooth, at);
    float4 sides = levels[4].sample(smooth, float2(0.03, at.y)) + levels[4].sample(smooth, float2(0.97, at.y));
    float3 under = mix(sides.rgb / max(sides.a, 0.004), far.rgb / max(far.a, 0.004), smoothstep(0.03, 0.25, far.a));

    float3 color = 0.0;
    float total = 0.0;
    constexpr int steps = 14;
    float shift = (hash(floor(in.position.xy)) - 0.5) / float(steps);
    for (int i = 0; i < steps; i++) {
        float x = (float(i) + 0.5) / float(steps) + shift;
        float weight = exp(-x * 1.6);
        color += background(levels, (from - way * reach * x) / size, blur, under) * weight;
        total += weight;
    }
    color = mix(sharp, color / total, smoothstep(0.0, 0.05, age));
    float grey = dot(color, float3(0.30, 0.59, 0.11));
    color = mix(float3(grey), color, 1.0 + 0.22 * bent);

    float lit = dot(slope, normalize(float2(-1.0, 0.62)));
    float shine = bent * (1.0 - 0.55 * age * age * (3.0 - 2.0 * age));
    color *= 1.0 - 0.13 * shine * smoothstep(0.0, 0.9, -lit);
    color += (1.0 - color) * smoothstep(-0.1, 1.0, lit) * shine * mix(0.30, 0.13, params.isDark);

    float mist = 0.6 * noise(p / 170.0 - wind * t * 0.9) + 0.4 * noise(p / 75.0 - wind * t * 1.4 + 5.0);
    color += (1.0 - color) * smoothstep(0.20, 0.75, age) * mix(0.34, 0.075, params.isDark) * (0.55 + 0.9 * mist);

    float left = 1.0 - smoothstep(0.50, 1.0, age + (mist - 0.5) * 0.26 * bent);
    return float4(saturate(color) * left * (1.0 - shadow), 1.0 - (1.0 - left) * (1.0 - shadow));
}

}
