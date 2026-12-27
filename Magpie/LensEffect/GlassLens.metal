#include <metal_stdlib>

using namespace metal;

// Saves go into a new collection: they lift off the page, a pane of frosted glass above the bottom menu bends them in
// one after another, clears to show them as the collection's cover with its name, and drops into the menu. What is
// where at which moment is worked out in GlassLens.swift; this draws one moment. The page is a blurred picture only
// while it is out of focus, clear otherwise. Positions are in points, y down; the output is premultiplied.

namespace lens {

struct Params {
    float2 viewSize;
    // The pane.
    float2 middle;
    float2 size;
    float cornerRadius;
    float opacity;
    // How milky it is: 1 when the saves go in, 0 when the cover shows.
    float frost;
    // Its size as a part of the full one.
    float scale;
    // The name under the cover, in the pane.
    float captionOpacity;
    float captionHeight;
    // The page: blur in points, and how much of it is drawn.
    float defocus;
    float pageOpacity;
    // Light from within as the saves arrive.
    float glow;
    // Where it drops into the menu, and the light there.
    float2 target;
    float targetGlow;
    float isDark;
    float pixelsPerPoint;
    int cardCount;
};

struct Card {
    float2 middle;
    float2 size;
    // Its picture's, in pixels.
    float2 pixels;
    float opacity;
    // Off the page: its shadow.
    float lift;
};

struct VertexOut {
    float4 position [[position]];
    float2 point;
};

constexpr sampler mirrored(coord::normalized, address::mirrored_repeat, filter::linear);
constexpr sampler clamped(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);

static float roundedBox(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vertex VertexOut lensVertex(uint id [[vertex_id]], constant Params &params [[buffer(0)]]) {
    float2 corner = float2(id & 1, id >> 1);
    VertexOut out;
    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
    out.point = corner * params.viewSize;
    return out;
}

// Sharp, then 4, 12, 30 and 70 points (`BlurLevels`): mixed for what lies between.
static float3 look(array<texture2d<float>, 5> page, float2 uv, float blur) {
    float place = blur < 4.0 ? blur / 4.0 : blur < 12.0 ? 1.0 + (blur - 4.0) / 8.0
                : blur < 30.0 ? 2.0 + (blur - 12.0) / 18.0 : 3.0 + min((blur - 30.0) / 40.0, 1.0);
    int i = min(int(place), 3);
    return mix(page[i].sample(mirrored, uv).rgb, page[i + 1].sample(mirrored, uv).rgb, place - float(i));
}

static float4 over(float4 top, float4 below) {
    return top + below * (1.0 - top.a);
}

// All cards at a point, premultiplied.
static float4 cardsAt(float2 p, float blur, constant Params &params, constant Card *cards,
                      array<texture2d<float>, 8> pictures) {
    float4 result = 0.0;
    for (int i = 0; i < params.cardCount; i++) {
        Card card = cards[i];
        if (card.opacity <= 0.0) {
            continue;
        }
        float2 local = p - card.middle;
        float edge = roundedBox(local, card.size * 0.5, min(4.0, card.size.x * 0.1));
        if (edge > max(blur * 1.5, 40.0)) {
            continue;
        }
        float drop = roundedBox(local - float2(0.0, 10.0 * card.lift), card.size * 0.5, 4.0);
        float shadow = 0.30 * card.lift * exp(-max(drop, 0.0) / 12.0) * step(0.0, edge) * card.opacity;
        result = over(float4(float3(0.0), shadow), result);

        float soft = max(0.5, blur * 0.75);
        float covered = smoothstep(soft, -soft, edge) * card.opacity;
        // The picture fills the card, whatever its shape.
        float fill = max(card.size.x / card.pixels.x, card.size.y / card.pixels.y);
        float2 uv = 0.5 + local / (card.pixels * fill);
        float3 color = 0.0;
        if (blur < 0.5) {
            color = pictures[i].sample(clamped, uv, level(log2(max(1.0 / (params.pixelsPerPoint * fill), 1.0)))).rgb;
        } else {
            // One small mip level alone shows its squares: a disc of samples from a sharper one.
            float lod = log2(max(blur * 0.42 / fill, 1.0));
            for (int k = 0; k < 13; k++) {
                float angle = float(k) * 2.39996;
                float2 offset = float2(cos(angle), sin(angle)) * sqrt(float(k) / 12.0) * blur;
                color += pictures[i].sample(clamped, uv + offset / (card.pixels * fill), level(lod)).rgb / 13.0;
            }
        }
        result = over(float4(color * covered, covered), result);
    }
    return result;
}

fragment float4 lensFragment(VertexOut in [[stage_in]], constant Params &params [[buffer(0)]],
                             constant Card *cards [[buffer(1)]],
                             array<texture2d<float>, 5> page [[texture(0)]],
                             array<texture2d<float>, 8> pictures [[texture(5)]],
                             texture2d<float> caption [[texture(13)]]) {
    float2 p = in.point;
    float2 view = params.viewSize;

    float4 result = 0.0;
    if (params.pageOpacity > 0.0) {
        result = float4(look(page, p / view, params.defocus) * params.pageOpacity, params.pageOpacity);
    }
    result = over(cardsAt(p, 0.0, params, cards, pictures), result);

    // The menu lights up from below when the pane gets there.
    float2 there = p - params.target;
    float beam = params.targetGlow * exp(-dot(there, there) / (34.0 * 34.0));
    result = over(float4(float3(1.0, 0.80, 0.58) * beam, beam), result);

    if (params.opacity <= 0.0) {
        return result;
    }
    float2 local = p - params.middle;
    float2 halfSize = params.size * 0.5;
    float radius = params.cornerRadius;
    float distance = roundedBox(local, halfSize, radius);
    float scale = params.scale;
    float drop = roundedBox(local - float2(0.0, 14.0 * scale), halfSize, radius);
    float shadow = mix(0.22, 0.50, params.isDark) * params.opacity * exp(-max(drop, 0.0) / (24.0 * scale + 1.0));
    result = over(float4(float3(0.0), shadow * smoothstep(-1.0, 1.0, distance)), result);

    float covered = saturate(0.5 - distance * params.pixelsPerPoint * 0.5) * params.opacity;
    if (covered <= 0.0) {
        return result;
    }

    // Which way the edge faces, and how close it is.
    float2 e = float2(1.0, 0.0);
    float2 facing = float2(roundedBox(local + e.xy, halfSize, radius) - roundedBox(local - e.xy, halfSize, radius),
                           roundedBox(local + e.yx, halfSize, radius) - roundedBox(local - e.yx, halfSize, radius));
    facing /= max(length(facing), 0.001);
    float rim = mix(9.0, 34.0, params.frost) * scale;
    float curve = 1.0 - saturate(-distance / max(rim, 1.0));
    float bend = mix(18.0, 84.0, params.frost) * scale * curve * curve * curve;

    float blur = 26.0 * params.frost * scale * (1.0 - 0.75 * curve * curve);
    float3 body;
    for (int i = 0; i < 3; i++) {
        // The curved edge looks outwards: a card on its way in shows there first, bent.
        float2 from = p + facing * bend * (1.0 + 0.10 * float(i - 1));
        float3 ground = look(page, from / view, 34.0);
        ground = mix(ground, float3(mix(1.0, 0.15, params.isDark)), mix(0.62, 0.55, params.isDark));
        float4 card = cardsAt(from, blur, params, cards, pictures);
        body[i] = card[i] + ground[i] * (1.0 - card.a);
    }

    // The name, on the glass under the cover.
    float strip = params.captionHeight * scale;
    float2 below = local + float2(halfSize.x, -halfSize.y + strip);
    if (below.y > 0.0 && params.captionOpacity > 0.0) {
        float4 text = caption.sample(clamped, below / float2(params.size.x, strip), level(max(-log2(scale), 0.0)));
        body = text.rgb * params.captionOpacity + body * (1.0 - text.a * params.captionOpacity);
    }

    // Milky, lit from within, and a bright edge towards the light.
    float grey = dot(body, float3(0.30, 0.59, 0.11));
    body = saturate(mix(float3(grey), body, 1.0 + 0.35 * params.frost));
    float2 q = local / halfSize;
    float light = params.glow * exp(-dot(q, q) * 1.1);
    body += (1.0 - body) * light * mix(0.42, 0.24, params.isDark);
    float towards = dot(facing, normalize(float2(-0.6, -0.8)));
    float line = exp(-pow((distance + 1.0) / 0.8, 2.0));
    float sheen = line * 0.85 + curve * curve * curve * 0.20 * params.frost;
    body += (1.0 - body) * sheen * (pow(max(towards, 0.0), 1.5) + 0.35 * pow(max(-towards, 0.0), 2.0) + 0.14);

    return over(float4(saturate(body) * covered, covered), result);
}

}
