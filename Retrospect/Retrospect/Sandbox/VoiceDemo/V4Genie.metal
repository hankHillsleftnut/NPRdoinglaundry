//
//  V4Genie.metal
//  N47 (founder, 7 Dec: "the effect should be a genie effect"): the journal page pours into its tile and pours
//  back out of it. A layer effect over a still of the page (a shader can't draw the live page: it holds UIKit views).
//
//  Worked in a space where the tile is below the page's far edge (the Swift side mirrors y when the tile is in the
//  top half). For progress g (0 open, 1 in the tile):
//    pinch  p = smootherstep(g / 0.5)              the sides bend in first
//    bottom   = mix(H, tile bottom, ease((g - 0.08) / 0.62))
//    top      = mix(0, tile top, ease((g - 0.22) / 0.78))   the far edge follows, so the page slides down the funnel
//  A row at screen height y spans [left(y), right(y)], left = mix(0, tile left, p * s(y)), s the smootherstep of
//  y from the far edge (0) to the tile's top (1), so the sides are one smooth S into the mouth. Rows are spread
//  evenly between top and bottom. The inverse is closed form: v = (y - top) / (bottom - top), u likewise across
//  the row. Edges are anti-aliased over a point.
//
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace genie {
inline float ease(float t) {
    t = clamp(t, 0.0, 1.0);
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}
}

[[ stitchable ]] half4 v4Genie(float2 position, SwiftUI::Layer layer, float2 size, float4 tile, float g, float flip) {
    float W = size.x;
    float H = size.y;
    float y = flip > 0.5 ? H - position.y : position.y;
    float x = position.x;
    // tile: left, top, right, bottom, already in the worked (mirrored) space
    float p = genie::ease(g / 0.5);
    float bottom = mix(H, tile.w, genie::ease((g - 0.08) / 0.62));
    float top = mix(0.0, tile.y, genie::ease((g - 0.22) / 0.78));
    float mouth = max(tile.y, 1.0);
    float s = genie::ease(y / mouth) * p;
    float left = mix(0.0, tile.x, s);
    float right = mix(W, tile.z, s);
    float span = max(bottom - top, 0.001);
    float width = max(right - left, 0.001);
    float v = (y - top) / span;
    float u = (x - left) / width;
    // a point of soft edge all round (the screen is 3x: three pixels)
    float cover = clamp(x - left + 0.5, 0.0, 1.0) * clamp(right - x + 0.5, 0.0, 1.0)
        * clamp(y - top + 0.5, 0.0, 1.0) * clamp(bottom - y + 0.5, 0.0, 1.0);
    if (cover <= 0.0) { return half4(0.0); }
    float2 source = float2(clamp(u, 0.0, 1.0) * W, clamp(v, 0.0, 1.0) * H);
    if (flip > 0.5) { source.y = H - source.y; }
    return layer.sample(source) * half(cover);
}
