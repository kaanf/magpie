#include <metal_stdlib>

using namespace metal;

// Saves went into a new collection: a wave of light leaves the bottom menu and bends the page as it passes, like the
// edge of a thick glass. The chosen cards light up when it reaches them, each in its own colours, and a faint echo
// carries their light back into the menu. Drawn over the live page from a picture of it: where nothing happens the
// result is clear. Positions are in points, y down; time is in seconds; the output is premultiplied.

namespace wave {

struct Params {
    float2 viewSize;
    // The middle of the bottom menu.
    float2 origin;
    // From there to the farthest corner.
    float reach;
    float time;
    float isDark;
    float cornerRadius;
    // Of the whole effect: fades when the page moves.
    float strength;
    // 1 or 0: whether it comes back.
    float echoes;
    int cardCount;
};

struct Card {
    float2 origin;
    float2 size;
    // When the wave gets to it.
    float hit;
};

struct VertexOut {
    float4 position [[position]];
    float2 point;
};

static float glide(float time, float start, float end) {
    float t = saturate((time - start) / (end - start));
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

static float roundedBox(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vertex VertexOut waveVertex(uint id [[vertex_id]], constant Params &params [[buffer(0)]]) {
    float2 corner = float2(id & 1, id >> 1);
    VertexOut out;
    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
    out.point = corner * params.viewSize;
    return out;
}

// Light over a colour: never past white.
static float3 lit(float3 color, float3 light) {
    return 1.0 - (1.0 - color) * (1.0 - saturate(light));
}

fragment float4 waveFragment(VertexOut in [[stage_in]], constant Params &params [[buffer(0)]],
                             constant Card *cards [[buffer(1)]], texture2d<float> page [[texture(0)]]) {
    constexpr sampler smooth(coord::normalized, address::mirrored_repeat, filter::linear, mip_filter::linear);
    float2 p = in.point;
    float t = params.time;
    float2 view = params.viewSize;
    float2 out = p - params.origin;
    float distance = length(out);
    float2 direction = out / max(distance, 1.0);

    // The wave: quick at first, wider and weaker the farther it gets (`LightWave.hit` has the same curve).
    float travelled = 1.0 - pow(1.0 - saturate(t / 1.15), 1.7);
    float front = travelled * (params.reach + 160.0);
    float width = mix(64.0, 120.0, travelled);
    float s = (distance - front) / width;
    float power = glide(t, 0.0, 0.10) * (1.0 - 0.55 * travelled) * (1.0 - glide(t, 0.85, 1.15));
    float height = exp(-s * s) * power;
    float slope = -2.0 * s * height;
    // The echo runs back into the menu.
    float back = (1.0 - glide(t, 0.62, 1.30)) * params.reach * 0.62;
    float echoPower = glide(t, 0.62, 0.78) * (1.0 - glide(t, 1.22, 1.36)) * params.echoes;
    float e = (distance - back) / 60.0;
    float echo = exp(-e * e) * echoPower;
    float echoSlope = 2.0 * e * echo;

    float2 bend = direction * (slope * 15.0 + echoSlope * 4.0);
    float2 seen = p - bend;
    float cover = smoothstep(0.004, 0.06, height + echo * 0.6);

    // The chosen cards: up a little towards the viewer, then back.
    float3 halo = float3(0.0);
    float haloCover = 0.0;
    float inside = 0.0;
    float3 light = float3(0.0);
    float rim = 0.0;
    for (int i = 0; i < params.cardCount; i++) {
        Card card = cards[i];
        float since = t - card.hit;
        float up = glide(since, -0.06, 0.16) * (1.0 - glide(since, 0.26, 0.80));
        if (up <= 0.001) {
            continue;
        }
        float2 middle = card.origin + card.size * 0.5;
        float edge = roundedBox(p - middle, card.size * 0.5 * (1.0 + 0.035 * up), params.cornerRadius);
        if (edge > 90.0) {
            continue;
        }
        float in01 = saturate(0.5 - edge);
        // Its own colours, taken from its nearest part, very blurred.
        float2 nearest = clamp(p, card.origin + card.size * 0.2, card.origin + card.size * 0.8);
        float3 own = page.sample(smooth, nearest / view, level(7.5)).rgb;
        // Only the hue, as light: a dark card would cast a shadow. Grey ones get the light of a low sun.
        float brightest = max(max(own.r, own.g), max(own.b, 0.02));
        float darkest = min(min(own.r, own.g), own.b);
        float hue = smoothstep(0.10, 0.45, (brightest - darkest) / brightest);
        float3 pure = saturate(1.0 - (1.0 - own / brightest) * 1.7);
        own = mix(float3(1.0, 0.70, 0.42), pure, hue);
        float around = exp(-max(edge, 0.0) / 26.0) * (1.0 - in01) * up;
        light = max(light, own * (up * in01));
        halo += own * around;
        haloCover += around;
        if (in01 > 0.0) {
            seen = mix(seen, middle + (p - middle) / (1.0 + 0.035 * up) - bend * 0.6, in01);
            inside = max(inside, in01);
        }
        // A thin bright edge.
        rim += up * exp(-pow((edge + 0.8) / 1.1, 2.0));
    }

    // Seen through the wave: each colour bends a little differently, and the crest is slightly out of focus.
    float blur = min(height * 1.8, 1.5) * (1.0 - 0.6 * inside);
    float3 color;
    for (int i = 0; i < 3; i++) {
        color[i] = page.sample(smooth, (seen - bend * 0.07 * float(i - 1)) / view, level(blur))[i];
    }

    // Light on the side it runs to, a little shade behind: on a white page only the shade shows.
    float glint = pow(saturate(height), 2.0) * mix(0.16, 0.12, params.isDark) + max(slope, 0.0) * mix(0.10, 0.07, params.isDark);
    color = lit(color, float3(glint));
    color *= 1.0 - max(-slope, 0.0) * mix(0.09, 0.14, params.isDark);
    color = lit(color, float3(echo * 0.05));
    // The halo colours a white page and lights up a dark one.
    float glow = saturate(haloCover);
    float3 tint = halo / max(haloCover, 0.001);
    float3 onLight = mix(color, tint, glow * 0.48);
    float3 onDark = lit(color, tint * glow * 0.52);
    color = mix(onLight, onDark, params.isDark);
    color = lit(color * (1.0 + 0.10 * inside * max(light.r, max(light.g, light.b))), light * 0.13);
    color = lit(color, float3(min(rim, 1.0) * mix(0.70, 0.50, params.isDark)));

    float alpha = max(cover, saturate(max(glow * 6.0, max(rim, max(light.r, max(light.g, light.b))) * 8.0))) * params.strength;
    return float4(saturate(color) * alpha, alpha);
}

}
