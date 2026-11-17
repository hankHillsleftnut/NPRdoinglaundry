//
//  RInk.metal
//  The ink icons (F133, PLAN.md §3): the ink engine's field as a SwiftUI colour effect. It draws an icon
//  only while it changes; at rest RIcon draws the still outline as a plain path. Ported from the engine's
//  WebGL shader and proved on the phone in the batch 0 spike (SPIKE.md): capsules, arcs, rounded boxes,
//  polygons and fillet sectors in a hard union; group -1 smooth-mins in (liquid necks); group -2 is a melt
//  target; group -3 cuts holes. One device pixel of antialiasing from the exact distance, no blur.
//  12 floats per primitive: [type, group, k, flags | 4 | 4]. Polygon edges are 4 floats each.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace rink {

float prim(device const float *P, device const float *E, int i, float2 p) {
    int j = i * 12;
    int ty = int(P[j] + 0.5);
    int fl = int(P[j + 3] + 0.5) & 7;
    if (ty == 0) {
        float2 a = float2(P[j + 4], P[j + 5]);
        float2 e = float2(P[j + 6], P[j + 7]);
        float r = P[j + 8];
        float rnd = P[j + 9];
        float2 u = e - a;
        float L = length(u);
        u = L > 1e-6 ? u / L : float2(1.0, 0.0);
        float2 n = float2(-u.y, u.x);
        float2 q = p - a;
        float al = dot(q, u);
        float pe = dot(q, n);
        if (al < 0.0 || al > L) {
            bool st = al < 0.0;
            float ee = st ? -al : al - L;
            bool capOn = st ? ((fl & 1) != 0) : ((fl & 2) != 0);
            if (capOn && rnd < 0.999) {
                float pw = 2.0 + (1.0 - rnd) * 14.0;
                return pow(pow(abs(ee) + 1e-9, pw) + pow(abs(pe) + 1e-9, pw), 1.0 / pw) - r;
            }
            return length(p - (st ? a : e)) - r;
        }
        return abs(pe) - r;
    }
    if (ty == 1 || ty == 4) {
        float2 c = float2(P[j + 4], P[j + 5]);
        float R = P[j + 6];
        float r = P[j + 7];
        float cs = P[j + 8];
        float sn = P[j + 9];
        float sa = P[j + 10];
        float ca = P[j + 11];
        float2 q = p - c;
        float2 l = float2(abs(q.x * cs - q.y * sn), q.x * sn + q.y * cs);
        float m = length(l);
        if (ty == 1) {
            if (ca * l.x > sa * l.y) {
                return length(l - float2(sa, ca) * R) - r;
            }
            return abs(m - R) - r;
        }
        return max(abs(m - R) - r, ca * l.x - sa * l.y);
    }
    if (ty == 2) {
        float2 c = float2(P[j + 4], P[j + 5]);
        float2 hb = float2(P[j + 6], P[j + 7]);
        float rad = P[j + 8];
        float an = P[j + 9];
        float co = cos(an);
        float si = sin(an);
        float2 q = p - c;
        float2 l = float2(q.x * co + q.y * si, -q.x * si + q.y * co);
        float2 w = abs(l) - (hb - float2(rad));
        return length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - rad;
    }
    int n = int(P[j + 4] + 0.5);
    int s0 = int(P[j + 5] + 0.5);
    float md = 1e9;
    bool ins = false;
    for (int e = 0; e < n; e++) {
        int k = (s0 + e) * 4;
        float2 a = float2(E[k], E[k + 1]);
        float2 b = float2(E[k + 2], E[k + 3]);
        float2 ab = b - a;
        float t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-12), 0.0, 1.0);
        md = min(md, length(p - (a + ab * t)));
        if (((a.y > p.y) != (b.y > p.y)) && (p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x)) {
            ins = !ins;
        }
    }
    return (ins ? -md : md) - P[j + 6];
}

float field(device const float *P, int count, device const float *E, float2 p, float morph, float neckP) {
    float td = 1e9;
    float mo = 1e9;
    float ho = 1e9;
    for (int i = 0; i < count; i++) {
        float d = prim(P, E, i, p);
        float grp = P[i * 12 + 1];
        float k = P[i * 12 + 2];
        if (grp < -2.5) {
            ho = min(ho, d);
        } else if (grp < -1.5) {
            mo = min(mo, d);
        } else if (grp < -0.5 && k > 1e-5) {
            float h = max(k - abs(td - d), 0.0) / k;
            td = min(td, d) - (h > 0.0 ? k * 0.25 * pow(h, 2.0 * neckP) : 0.0);
        } else {
            td = min(td, d);
        }
    }
    if (morph > 0.0) {
        td = mix(td, mo, morph);
    }
    return max(td, -ho);
}

} // namespace rink

/// `origin` is where the icon's 24-grid square starts inside the drawn rectangle (the rectangle is larger
/// so a motion can reach past the frame); `size` is the icon's frame in points; `unitPx` is how many grid
/// units one device pixel covers; `grow` thickens every stroke by that many units on each side.
[[ stitchable ]] half4 rInk(
    float2 position, half4 current, float2 origin, float2 size, float unitPx, half4 ink,
    float morph, float neckP, float grow,
    device const float *prims, int primFloats,
    device const float *edges, int edgeFloats
) {
    float2 p = (position - origin) / size * 24.0;
    float d = rink::field(prims, primFloats / 12, edges, p, morph, neckP) - grow;
    float a = clamp(0.5 - d / unitPx, 0.0, 1.0);
    return ink * half(a);
}
