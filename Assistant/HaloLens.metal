#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A soft wavy distortion, standing in for HALO's turbulence filter (feTurbulence + feDisplacementMap).
static float wave(float2 p) {
    return sin(p.x * 0.035 + sin(p.y * 0.11) * 1.7) * 0.5 + sin(p.y * 0.09 + p.x * 0.012) * 0.5;
}

/// HALO-style glass lens over what is drawn behind a control: the middle is magnified, the light bends hard at the
/// rim, a gentle ripple runs through it, and the rim splits the colours a little, like real glass.
/// `size` is the layer's size in points; `strength` 0 turns it off.
[[ stitchable ]] half4 haloLens(float2 position, SwiftUI::Layer layer, float2 size, float strength) {
    float2 uv = position / size;
    float2 fromCenter = uv - 0.5;
    float2 toCenter = normalize(-fromCenter + 1e-5);

    float2 edges = min(uv, 1.0 - uv) * size;          // points to the nearest edge
    float rim = 1.0 - smoothstep(0.0, 18.0, min(edges.x, edges.y)); // 1 at the edge, 0 from 18 points in

    float2 zoom = fromCenter * size * 0.22 * strength; // sample closer to the middle: about 1.28 times bigger
    float2 bend = toCenter * rim * rim * 28.0 * strength;
    float2 ripple = float2(wave(position), wave(position.yx + 40.0)) * 3.0 * strength;
    float2 p = position - zoom + bend + ripple;

    float2 fringe = toCenter * rim * 3.0 * strength;
    half4 middle = layer.sample(p);
    return half4(layer.sample(p + fringe).r, middle.g, layer.sample(p - fringe).b, middle.a);
}

// ---- The light on the glass: the water-surface light of HALO's navbar (Nimbus "Waterline" by
// guglielmogiannattasio.it), ported from its WebGL shader with the same formulas and numbers. The glass is a dome;
// the cursor lifts a small bump (the meniscus), clicks send ripples, a gentle wave runs through it, and two lights,
// a bright rim and a rainbow sheen are worked out from the surface's slope, so they move with the cursor.

static float roundBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

static float dome(float d, float w) {
    float t = clamp(-d / w, 0.0, 1.0);
    return sqrt(1.0 - (1.0 - t) * (1.0 - t));
}

static float height(float2 p, float2 size, float radius, float3 mouse, float time,
                    device const float *ripples, int count, float ambient) {
    float d = roundBox(p - size * 0.5, size * 0.5, radius);
    float w = 0.0;
    for (int i = 0; i + 3 < count; i += 4) { // x, y, age in seconds, strength
        float4 r = float4(ripples[i], ripples[i + 1], ripples[i + 2], ripples[i + 3]);
        if (r.w > 0.0) {
            float x = length(p - r.xy) - r.z * 240.0;
            w += r.w * exp(-r.z * 1.7) * sin(x * 0.3) * exp(-x * x / 700.0);
        }
    }
    float2 m = p - mouse.xy;
    w += mouse.z * 3.6 * exp(-dot(m, m) / 1000.0);
    w += ambient * (sin(p.x * 0.05 + time * 1.2) * 0.45 + sin(p.x * 0.13 - time * 0.85 + p.y * 0.2) * 0.25);
    return dome(d, size.y * 0.36) * 2.4 + w * smoothstep(0.0, 7.0, -d);
}

/// The light layer over a glass control. `mouse` is x, y and how much the cursor is over it (0 to 1); `ripples` are
/// x, y, age, strength for each click; `ambient` 0 stops the gentle wave (Reduce Motion).
[[ stitchable ]] half4 haloLight(float2 p, float2 size, float radius, float3 mouse, float time,
                                 device const float *ripples, int count, float ambient) {
    float d = roundBox(p - size * 0.5, size * 0.5, radius);
    float h0 = height(p, size, radius, mouse, time, ripples, count, ambient);
    float3 n = normalize(float3(h0 - height(p + float2(1.0, 0.0), size, radius, mouse, time, ripples, count, ambient),
                                h0 - height(p + float2(0.0, 1.0), size, radius, mouse, time, ripples, count, ambient), 1.0));
    float3 v = float3(0.0, 0.0, 1.0);
    float spec = pow(max(dot(reflect(-normalize(float3(-0.45, -0.8, 0.85)), n), v), 0.0), 70.0);
    float spec2 = pow(max(dot(reflect(-normalize(float3(0.6, 0.75, 0.7)), n), v), 0.0), 22.0) * 0.3;
    float fresnel = clamp((1.0 - n.z) * 4.0, 0.0, 1.0);
    float3 sheen = 0.5 + 0.5 * cos(6.2831 * (float3(0.0, 0.33, 0.67) + fresnel * 0.85 + p.x * 0.0028 + time * 0.035));
    float inside = smoothstep(1.0, -1.0, d);
    float a = clamp(inside * (fresnel * 0.5 + spec * 0.9 + spec2), 0.0, 1.0);
    float3 c = mix(float3(1.0), sheen, 0.5 * fresnel) * a; // premultiplied, as in HALO
    return half4(half3(c), half(a));
}
