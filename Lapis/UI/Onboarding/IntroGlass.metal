#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Handwriting as round glass tubes, clear enough to see the screen through, as the "hello" of a new Mac.
//
// `pts` holds the pen's path as (x, y, radius) in the view's points; a negative radius starts a new stroke there
// (the dot of the i). `chunks` holds, for every `chunkSize` points, a circle (x, y, radius) round those points and
// their tubes, so most pixels skip the path at once. Each tube is a ball of the pen's radius swept along the path.
// The glass is drawn over whatever is behind the window: nearly clear in the middle, denser and darker where it
// turns away, a thin bright line inside each edge where the light bends, a hint of colour at the very edge, and
// three lights on it, one going round.

static float shine(float3 n, float3 light, float power) {
    float3 halfway = normalize(normalize(light) + float3(0, 0, 1));
    return pow(max(dot(n, halfway), 0.0), power);
}

[[ stitchable ]] half4 lapisGlass(float2 position, half4 color,
                                  device const float *pts, int count,
                                  device const float *chunks, int chunkFloats,
                                  float chunkSize, float time) {
    int n = count / 3;
    if (n == 0) return half4(0);

    // The nearest tube: its surface distance (negative inside), its radius and the point on its centre line.
    float best = 1e9, radius = 1;
    float2 centre = position;
    int size = int(chunkSize);
    for (int k = 0; k * 3 < chunkFloats; k++) {
        float2 cc = float2(chunks[k * 3], chunks[k * 3 + 1]);
        if (distance(position, cc) - chunks[k * 3 + 2] > best) continue;
        int end = min((k + 1) * size, n);
        for (int i = k * size; i < end; i++) {
            float3 b = float3(pts[i * 3], pts[i * 3 + 1], pts[i * 3 + 2]);
            bool lifted = i == 0 || b.z < 0;
            float3 a = lifted ? float3(b.xy, abs(b.z)) : float3(pts[i * 3 - 3], pts[i * 3 - 2], abs(pts[i * 3 - 1]));
            b.z = abs(b.z);
            float2 ab = b.xy - a.xy;
            float t = clamp(dot(position - a.xy, ab) / max(dot(ab, ab), 1e-4), 0.0, 1.0);
            float2 c = a.xy + ab * t;
            float r = mix(a.z, b.z, t);
            float s = distance(position, c) - r;
            if (s < best) { best = s; radius = r; centre = c; }
        }
    }

    // Outside: a faint shade round the glass, to lift it off a light screen.
    if (best > 0.5) {
        float shade = 0.24 * exp(-best / (radius * 0.4));
        return half4(0, 0, 0, half(shade));
    }

    float2 out = position - centre;
    float d = length(out);
    float h = sqrt(max(radius * radius - d * d, 0.0));
    float3 normal = normalize(float3(out / radius, h / radius));
    float edge = 1.0 - normal.z;               // 0 on top, 1 at the side

    // The glass itself: a little lapis, clear on top, dense and deep at the sides.
    float3 body = mix(float3(0.30, 0.45, 0.98), float3(0.04, 0.07, 0.30), smoothstep(0.15, 0.95, edge));
    float alpha = 0.34 + 0.6 * pow(edge, 1.8);

    // The light bent round inside: a bright line just within each edge, on the side away from the light.
    float2 away = normalize(float2(0.55, 0.75));
    float caustic = smoothstep(0.45, 0.62, edge) * (1.0 - smoothstep(0.7, 0.86, edge));
    caustic *= 0.35 + 0.65 * max(dot(normalize(out + 1e-4), away), 0.0);
    body = mix(body, float3(0.8, 0.88, 1.0), caustic * 0.7);
    alpha = max(alpha, caustic * 0.55);

    // A hint of colour where the glass splits the light, at the very edge.
    float rim = smoothstep(0.86, 0.98, edge);
    float angle = atan2(out.y, out.x);
    float3 split = 0.5 + 0.5 * cos(angle * 1.0 + time * 0.6 + float3(0.0, 2.1, 4.2));
    body = mix(body, mix(body, split, 0.6), rim * 0.5);

    // A light going round, one up on the left and a faint cool one low on the right (y runs down).
    float a = time * 0.8;
    float3 key = float3(cos(a), sin(a), 0.9);
    float light = shine(normal, key, 90.0) * 0.95 + shine(normal, key, 12.0) * 0.06;
    light += shine(normal, float3(-0.55, -0.75, 0.75), 50.0) * 0.7;
    float cool = shine(normal, float3(0.6, 0.65, 0.45), 22.0) * 0.25;

    // Together, over what's behind (premultiplied).
    float3 rgb = body * alpha + float3(0.55, 0.7, 1.0) * cool;
    float a2 = alpha + cool * (1.0 - alpha);
    rgb = rgb * (1.0 - light) + float3(light);
    a2 = a2 + light * (1.0 - a2);

    // A soft edge, half a point wide.
    float inside = clamp(-best * 1.6 + 0.8, 0.0, 1.0);
    float shade = 0.24 * (1.0 - inside);
    return half4(half3(rgb * inside), half(a2 * inside + shade));
}
