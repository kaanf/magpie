#include <metal_stdlib>

using namespace metal;

// A new collection comes into focus. The page softens while its cards glide over to make room; a slab of glass
// condenses where the new card goes and gathers the light of the cards around it; then the glass flattens, its bending
// and blur run down to nothing, and what it shows is the card.
// Each frame has two passes: the page with its cards on the way (cardVertex, cardFragment), which BirthEffect.swift
// then blurs to a few fixed radii, and the window with the glass (birthVertex, birthFragment), which mixes the radii in
// between. Positions are in points, y down; time is in seconds.

namespace birth {

struct Params {
    float2 viewSize;
    // The card's top left corner and size.
    float2 cardOrigin;
    float2 cardSize;
    float cornerRadius;
    float time;
    float isDark;
};

struct VertexOut {
    float4 position [[position]];
    float2 point;
};

static float progress(float time, float start, float end) {
    return saturate((time - start) / (end - start));
}

static float glide(float time, float start, float end) {
    float t = progress(time, start, end);
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

static float roundedBox(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

struct Card {
    float2 position;
    float2 size;
    // Where it is in the pictures of the page before and after the change; either may be outside.
    float2 before;
    float2 after;
    float alpha;
};

struct CardOut {
    float4 position [[position]];
    float2 before;
    float2 after;
    float alpha [[flat]];
};

vertex CardOut cardVertex(uint id [[vertex_id]], uint card [[instance_id]],
                          constant Card *cards [[buffer(0)]], constant float2 &viewSize [[buffer(1)]]) {
    Card c = cards[card];
    float2 corner = float2(id & 1, id >> 1) * c.size;
    float2 place = (c.position + corner) / viewSize;
    CardOut out;
    out.position = float4(place.x * 2.0 - 1.0, 1.0 - place.y * 2.0, 0.0, 1.0);
    out.before = (c.before + corner) / viewSize;
    out.after = (c.after + corner) / viewSize;
    out.alpha = c.alpha;
    return out;
}

fragment float4 cardFragment(CardOut in [[stage_in]], texture2d<float> before [[texture(0)]],
                             texture2d<float> after [[texture(1)]]) {
    constexpr sampler smooth(coord::normalized, address::clamp_to_edge, filter::linear);
    // A card on its way in or out of view is only partly in either picture.
    if (all(in.after >= 0.0) && all(in.after <= 1.0)) {
        return float4(after.sample(smooth, in.after).rgb, in.alpha);
    }
    if (all(in.before >= 0.0) && all(in.before <= 1.0)) {
        return float4(before.sample(smooth, in.before).rgb, in.alpha);
    }
    discard_fragment();
    return 0.0;
}

vertex VertexOut birthVertex(uint id [[vertex_id]], constant Params &params [[buffer(0)]]) {
    float2 corner = float2(id & 1, id >> 1);
    VertexOut out;
    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
    out.point = corner * params.viewSize;
    return out;
}

static float3 look(array<texture2d<float>, 5> page, float2 uv, float blur) {
    constexpr sampler smooth(coord::normalized, address::mirrored_repeat, filter::linear);
    // 0, 4, 12, 30 and 70 points: the place between two of them.
    float place = blur < 4.0 ? blur / 4.0 : blur < 12.0 ? 1.0 + (blur - 4.0) / 8.0
                : blur < 30.0 ? 2.0 + (blur - 12.0) / 18.0 : 3.0 + min((blur - 30.0) / 40.0, 1.0);
    int i = min(int(place), 3);
    return mix(page[i].sample(smooth, uv).rgb, page[i + 1].sample(smooth, uv).rgb, place - float(i));
}

fragment float4 birthFragment(VertexOut in [[stage_in]], constant Params &params [[buffer(0)]],
                              array<texture2d<float>, 5> page [[texture(0)]]) {
    float2 p = in.point;
    float t = params.time;
    float2 view = params.viewSize;
    float2 middle = params.cardOrigin + params.cardSize * 0.5;
    float2 halfCard = params.cardSize * 0.5;

    // The page: softer while its cards change places, most of all near the new one.
    float defocus = glide(t, 0.0, 0.26) * (1.0 - glide(t, 0.46, 1.08));
    float away = max(roundedBox(p - middle, halfCard, params.cornerRadius), 0.0);
    float blur = defocus * (3.0 + 7.0 * exp(-away / 150.0));
    float3 color = look(page, p / view, blur);

    // The slab: condenses a little small, floats up towards the viewer, settles down flat.
    float presence = glide(t, 0.14, 0.40);
    if (presence <= 0.0) {
        return float4(color, 1.0);
    }
    float thick = presence * (1.0 - glide(t, 0.52, 1.14));
    float size = mix(0.80, 1.0, glide(t, 0.12, 0.62)) + 0.035 * thick;
    float2 halfSize = halfCard * size;
    float radius = mix(params.cornerRadius, 30.0, thick);
    float2 local = p - middle;
    float distance = roundedBox(local, halfSize, radius);

    // It lies above the page as long as it is thick.
    float drop = roundedBox(local - float2(0.0, 16.0 * thick), halfSize, radius);
    float shadow = mix(0.20, 0.50, params.isDark) * thick * exp(-max(drop, 0.0) / 26.0);
    color *= 1.0 - shadow * smoothstep(-1.0, 1.0, distance);

    float glass = saturate(0.5 - distance) * smoothstep(0.0, 0.7, presence);
    if (glass <= 0.0) {
        return float4(color, 1.0);
    }

    // Which way the edge faces.
    float2 e = float2(1.0, 0.0);
    float2 facing = float2(roundedBox(local + e.xy, halfSize, radius) - roundedBox(local - e.xy, halfSize, radius),
                           roundedBox(local + e.yx, halfSize, radius) - roundedBox(local - e.yx, halfSize, radius));
    facing /= max(length(facing), 0.001);
    float rim = 34.0;
    float curve = 1.0 - saturate(-distance / rim);

    // The body looks far around the card and gathers what lies there; the curved rim bends light the most, and each
    // colour a little differently.
    float2 gathered = local / size * mix(2.4, 1.0, glide(t, 0.44, 0.84));
    float bend = thick * 120.0 * curve * curve * curve;
    // Frosted from the first moment, and the wide view is over before it clears: it would show a small page. Near the
    // edge it stays clearer.
    float focus = 1.0 - glide(t, 0.62, 1.16);
    float frost = 70.0 * focus * sqrt(focus) * (1.0 - 0.72 * curve * curve);
    float3 body;
    for (int i = 0; i < 3; i++) {
        float2 from = (middle + gathered - facing * bend * (1.0 + 0.10 * float(i - 1))) / view;
        body[i] = look(page, from, frost)[i];
    }
    // Light concentrates in glass: richer colours, and a glow that spreads from its middle.
    float grey = dot(body, float3(0.30, 0.59, 0.11));
    body = mix(float3(grey), body, 1.0 + 0.9 * thick);
    // On a light page dark neighbours would only make it look dirty.
    body = mix(body, float3(1.0), 0.30 * thick * (1.0 - params.isDark));
    float glow = glide(t, 0.24, 0.58) * thick * exp(-dot(local / halfCard, local / halfCard) * 1.3);
    body += (1.0 - body) * glow * mix(0.34, 0.16, params.isDark);
    // Lit from the upper left, and faintly from the opposite side.
    float light = dot(facing, normalize(float2(-0.6, -0.8)));
    float line = exp(-pow((distance + 1.1) / 0.9, 2.0));
    float sheen = curve * curve * curve * 0.22 + line * 0.85;
    body += (1.0 - body) * thick * sheen * (pow(max(light, 0.0), 1.5) + 0.35 * pow(max(-light, 0.0), 2.0) + 0.10);

    return float4(mix(color, saturate(body), glass), 1.0);
}

}
