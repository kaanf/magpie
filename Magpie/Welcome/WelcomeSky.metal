#include <metal_stdlib>

using namespace metal;

// The sky of the welcome screen: path-traced clouds lit anew for each hour, NASA's stars, and the app's name written
// by a plane. Three passes: the puffs of the writing, the sky, and the sky on its way out through the top of the window.
// Made in the browser first (design/onboarding/shaders.js); the numbers are the same. Positions in `uv` are 0...1, y down.

namespace welcome {

struct Params {
    float2 viewSize;
    // The picture covers the window: which part of it is seen, and what stays in place.
    float2 cover;
    float2 anchor;
    float2 look;
    float2 sunAt;
    float time;
    float day;
    float night;
    float fog;
    float rise;
    // 0...1: how far the sky has left.
    float gone;
    float travel;
    // Of the writing: made smaller where the window is narrow.
    float penScale;
    float isDark;
};

struct Pen {
    // Since the sky appeared; when the writing starts and how long it takes; when the wind takes it.
    float time;
    float start;
    float length;
    float leaves;
};

struct Puff { packed_float2 position; float birth; float size; float phase; };

struct Screen { float4 position [[position]]; float2 uv; };
struct Dot { float4 position [[position]]; float2 from; float alpha; };

constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);

// MARK: Noise

static float hash(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }

static float value(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * f * (f * (f * 6. - 15.) + 10.);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}

static float fbm(float2 p) {
    float a = .5, s = 0.;
    for (int i = 0; i < 5; i++) { s += a * value(p); p = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6)) * p + 7.3; a *= .5; }
    return s;
}

static float three(float2 p) { return .5 * value(p) + .25 * value(p * 2.03 + 7.3) + .125 * value(p * 4.1 + 3.1) + .06; }

static float3 linear(float3 c) { return pow(c, float3(2.2)); }

// MARK: The clouds

struct Plate { float3 sun; float2 sky; float alpha; };

struct Hour {
    float time, day, night, rise;
    float2 look;

    // Noon, golden hour, night. Night has a fader of its own: light and dark never pass through a sunset.
    float3 at(float3 noon, float3 gold, float3 dark) const { return mix(mix(noon, gold, day), dark, night); }

    float3 shade(float3 light, float2 around) const {
        float3 c = light.x * (1. - day) * (1. - night) * float3(.80, .69, .545) + light.y * day * (1. - night) * float3(.98, .43, .165)
            + light.z * night * float3(.088, .128, .222);
        c += around.x * at(float3(.165, .27, .335), float3(.20, .20, .33), float3(.030, .048, .104))
            + around.y * at(float3(.10, .135, .14), float3(.46, .22, .13), float3(.020, .028, .058));
        return 1. - exp(-c * 1.12);
    }

    // Nearer clouds drift, follow the pointer and rise more.
    float2 move(float2 uv, float depth, float phase) const {
        float2 q = (uv - .5) / (1.05 + .03 * depth) + .5;
        q += look * depth * .012;
        q.x += sin(time * .05 + phase) * .012 * depth;
        q.y -= (1. - rise) * (.10 + .34 * depth);
        float2 n = float2(value(uv * float2(13., 9.) + phase + time * .05), value(uv * float2(13., 9.) + phase + 9. - time * .045)) - .5;
        return q + n * .0042 * depth;
    }
};

// Upper half: how the noon sun, the low sun and the night light it. Lower half: how much is cloud, light from the sky, glow from below.
static Plate plate(texture2d<float> picture, float2 q) {
    float up = smoothstep(-.002, .02, q.y);
    q = clamp(q, float2(.002, .003), float2(.998, .997));
    float3 e = picture.sample(smooth, float2(q.x, q.y * .5)).rgb, f = picture.sample(smooth, float2(q.x, .5 + q.y * .5)).rgb;
    return { e * e * float3(3.2, 3., 3.), f.gb * f.gb * 1.5, max(0., f.r - .02) / .98 * up };
}

vertex Screen screenVertex(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv.x * 2. - 1., 1. - uv.y * 2., 0., 1.), uv };
}

fragment float4 skyFragment(Screen in [[stage_in]], constant Params &p [[buffer(0)]],
                            texture2d<float> far [[texture(0)]], texture2d<float> big [[texture(1)]], texture2d<float> sea [[texture(2)]],
                            texture2d<float> near [[texture(3)]], texture2d<float> stars [[texture(4)]], texture2d<float> vapor [[texture(5)]]) {
    float2 uv = (in.uv - p.anchor) * p.cover + p.anchor;
    float t = p.time, day = p.day, night = p.night;
    Hour hour = { t, day, night, p.rise, p.look };

    float y = uv.y + .02 * (fbm(uv * 3.) - .5);
    float3 top = hour.at(linear(float3(.165, .42, .52)), linear(float3(.17, .25, .47)), linear(float3(.030, .050, .125)));
    float3 mid = hour.at(linear(float3(.36, .61, .645)), linear(float3(.74, .55, .60)), linear(float3(.085, .13, .27)));
    float3 low = hour.at(linear(float3(.71, .81, .745)), linear(float3(.98, .76, .50)), linear(float3(.17, .23, .40)));
    float3 c = mix(mix(top, mid, smoothstep(-.05, .52, y)), low, smoothstep(.40, .86, y));
    float g = smoothstep(.45, 1., night), gold = day * (1. - night), glow = gold * gold * (3. - 2. * gold);

    // Stars, once the sky has gone dark, fewer near the horizon.
    float3 st = linear(stars.sample(smooth, uv + p.look * .002).rgb);
    float twinkle = .72 + .5 * value(uv * float2(420., 270.) + t * 1.7);
    c += g * st * mix(1., twinkle, smoothstep(.05, .3, st.g)) * float3(.86, .93, 1.1) * .95 * smoothstep(.72, .25, uv.y);

    // The low sun: light first, then a core without an edge, as if through thin haze.
    float2 a = float2(1.544, 1.), sq = (uv - p.sunAt) * a;
    float ds = length(sq);
    c += glow * (float3(1., .47, .16) * .50 * exp(-length(sq * float2(.55, 1.15)) * 3.0) + float3(1., .64, .32) * .62 * exp(-ds * 6.5)
                 + float3(1., .80, .52) * .95 * exp(-ds * ds * 210.)) + glow * glow * float3(1., .90, .70) * 1.7 * exp(-ds * ds * 1250.);
    c += (1. - day) * (1. - night) * float3(.55, .66, .62) * .26 * exp(-length((uv - float2(.02, -.05)) * a) * 1.6);

    Plate k = plate(far, hour.move(uv, .35, 0.));
    float haze = hour.at(float3(.24), float3(.26), float3(.30)).x;
    c = mix(c, mix(hour.shade(k.sun, k.sky), low * .95 + .02, haze), k.alpha * .96);

    // The writing: puffs, eaten by noise and lit from the upper left.
    float2 w = (uv - float2(.5, .37)) * p.penScale + float2(.5, .37);
    if (vapor.sample(smooth, w).r + vapor.sample(smooth, w + .012).r + vapor.sample(smooth, w - .012).r > .004) {
        float2 q = w + (float2(three(w * float2(46., 30.) + t * .10), three(w * float2(46., 30.) + 8. - t * .08)) - .5) * .0105
            + (float2(three(w * float2(14., 9.) + t * .05), three(w * float2(14., 9.) + 5. - t * .04)) - .5) * .010;
        float d = vapor.sample(smooth, q).r, n = three(w * float2(80., 52.) - t * .12), n2 = three(w * float2(21., 14.) + t * .06);
        float va = smoothstep(.03 + .22 * n, .60 + .55 * n, d) * mix(.80, 1., smoothstep(.25, .6, n2));
        va = max(va, .22 * smoothstep(.0, .35, d));
        float e = vapor.sample(smooth, q + float2(-.0036, -.0062)).r;
        float light = clamp(.80 + .55 * (d - e) + .45 * (n - .5), 0., 1.2);
        c = mix(c, hour.shade(float3(1.9, 1.8, 1.9) * light, float2(.72, .30)), va * .97);
        c += d * d * .05 * low;
    }

    k = plate(big, hour.move(uv, .7, 2.));
    c = mix(c, mix(hour.shade(k.sun, k.sky), low, .05), k.alpha);
    // Fog that rolls between the clouds.
    float f1 = fbm(float2(uv.x * 2.6 - t * .035, uv.y * 6. + t * .01) + 2. * fbm(uv * 3. + t * .02));
    f1 = smoothstep(.42, .95, f1) * smoothstep(.48, .80, uv.y);
    float3 mist = mix(low, hour.shade(float3(1.1), float2(.6, .4)), .5);
    c = mix(c, mist, f1 * .13);
    k = plate(sea, hour.move(uv, 1.05, 4.));
    c = mix(c, hour.shade(k.sun, k.sky), k.alpha);
    float f2 = fbm(float2(uv.x * 1.8 + t * .05, uv.y * 4.) + 3.);
    c = mix(c, mist, smoothstep(.45, 1., f2) * smoothstep(.72, 1.02, uv.y) * .12);
    k = plate(near, hour.move(uv, 1.7, 6.));
    c = mix(c, hour.shade(k.sun, k.sky), k.alpha);

    // Glare in the lens: only as strong as the part of the sun the clouds leave open.
    float open = 0.;
    for (int i = 0; i < 5; i++) {
        float2 z = p.sunAt + float2(i == 1 ? .018 : i == 2 ? -.018 : 0., i == 3 ? .026 : i == 4 ? -.026 : 0.);
        z.y = .5 + z.y * .5;
        open += (1. - far.sample(smooth, z).r) * (1. - big.sample(smooth, z).r) * .2;
    }
    c += glow * open * (float3(1., .55, .24) * .20 * exp(-ds * 4.2) + float3(1., .72, .42) * .22 * exp(-ds * 13.));

    // The window's page clears into the sky on the way in.
    float white = p.fog * 1.75 - .35 - .55 * (fbm(uv * float2(3., 4.) + t * .06) - .5) * 2.;
    float3 page = linear(mix(float3(.975, .98, 1.02), float3(.12, .125, .135), g));
    c = mix(c, mix(mist * .9 + .1, page, smoothstep(.12, .62, p.fog)),
            smoothstep(-.35, .45, white + (uv.y - .5) * .5) * smoothstep(0., .12, p.fog));

    c = pow(clamp(c, 0., 1.), float3(1. / 2.2));
    c = (.035 + c * .955) * float3(1.02, 1., .955);
    return float4(c, 1.);
}

// MARK: The writing

vertex Dot puffVertex(uint id [[vertex_id]], uint index [[instance_id]], constant Puff *puffs [[buffer(0)]], constant Pen &pen [[buffer(1)]]) {
    Puff puff = puffs[index];
    float2 p = puff.position;
    float born = pen.start + puff.birth * pen.length, age = pen.time - born;
    float rel = max(0., pen.time - pen.leaves - (1. - (p.x - 250.) / 900.) * .35), w = rel * rel;
    float r = 7. + 5.2 * sqrt(max(age, 0.)) + 7. * puff.size * puff.size + rel * 52.;
    // Not written yet when it was skipped: never written.
    float a = age < 0. || born > pen.leaves ? 0. : .21 * smoothstep(0., .10, age) * (1. - .12 * smoothstep(.5, 3., age)) * exp(-rel * 3.6);
    float2 at = float2(p.x + sin(age * .7 + puff.phase * 6.) * age * .45 + w * (150. + 120. * puff.phase) + rel * 18. * sin(p.y * .03 + puff.size * 2.),
                       p.y - w * (28. + 46. * puff.size) + rel * 16. * cos(p.x * .021 + puff.phase * 2.));
    float2 corner = float2(id & 1, id >> 1) * 2. - 1.;
    if (a < .004) { return { float4(2., 2., 0., 1.), corner, 0. }; }
    float2 q = (at + corner * r) / float2(1328., 860.);
    return { float4(q.x * 2. - 1., 1. - q.y * 2., 0., 1.), corner, a };
}

fragment float4 puffFragment(Dot in [[stage_in]]) {
    float d = length(in.from), v = d < .45 ? mix(1., .55, d / .45) : max(0., .55 * (1. - (d - .45) / .55));
    return float4(v * in.alpha);
}

// MARK: The way out

// One long page: the sky, an empty stretch, then the live library, which shows where this is clear.
fragment float4 pageFragment(Screen in [[stage_in]], constant Params &p [[buffer(0)]], texture2d<float> sky [[texture(0)]]) {
    float2 at = in.uv * p.viewSize;
    float grain = (hash(at * 1.7 + fract(p.time) * 91.) - .5) * .030;
    if (p.gone <= 0.) { return float4(sky.sample(smooth, in.uv, level(0.)).rgb + grain, 1.); }

    float y = at.y + p.gone * p.travel, below = y - p.viewSize.y;
    float n = fbm(float2(at.x * .0042, y * .0060) + 3.);
    float clear = smoothstep(-120., 150., below + (n - .5) * 190.) * smoothstep(0., .10, p.gone);
    if (clear >= 1.) { return float4(0.); }
    // Under the last clouds a second bank of them, turned around and standing lower, thins into mist.
    float3 c = sky.sample(smooth, float2(in.uv.x, min(y / p.viewSize.y, .999)), level(0.)).rgb;
    float lower = smoothstep(-34., 34., below + 42. + (fbm(float2(at.x * .011 + 9., y * .013)) - .5) * 150.) * smoothstep(0., .06, p.gone);
    if (lower > 0.) {
        float2 q = float2(1. - in.uv.x, clamp((y - 235.) / p.viewSize.y, .001, .999));
        c = mix(c, sky.sample(smooth, q, level(smoothstep(20., 170., below) * 3.)).rgb, lower);
    }
    return float4(saturate(c + grain) * (1. - clear), 1. - clear);
}

}
