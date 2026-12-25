/// The canvas's Metal shaders, compiled once per device with
/// `makeLibrary(source:)`.
///
/// Kept as source rather than a `.metal` file because Xcode 26 and later
/// build a `.metal` file only with the separately downloaded Metal
/// Toolchain, and the app must build on a fresh Xcode and on CI. Compiling
/// them costs milliseconds, once.
///
/// Every position arrives in page points and leaves through `Viewport`:
/// a screen point is a page point times the zoom, less the scroll offset.
enum InkShaders {
    static let source = """
#include <metal_stdlib>
using namespace metal;

struct Viewport {
    float2 sizePoints;   // the view, in screen points
    float2 offset;       // the page's origin, in screen points from the view's
    float zoom;          // screen points per page point
    float pad;
};

struct InkOut {
    float4 position [[position]];
    float4 color;
};

static float4 clip(float2 page, constant Viewport &v) {
    float2 screen = page * v.zoom + v.offset;
    return float4(screen.x / v.sizePoints.x * 2.0 - 1.0, 1.0 - screen.y / v.sizePoints.y * 2.0, 0.0, 1.0);
}

// Where ink drawn apart from the page's has been carried to: the page's
// axes and origin under the move, all in page points, and how much wider
// its lines are drawn before it.
struct Move {
    float2 x, y, origin;
    float width;
    float pad;
};

static float2 moved(float2 page, constant Move &m) {
    return m.x * page.x + m.y * page.y + m.origin;
}

static float4 unpack(uint rgba) {
    float4 c = float4((rgba >> 24) & 255u, (rgba >> 16) & 255u, (rgba >> 8) & 255u, rgba & 255u) / 255.0;
    return float4(c.rgb * c.a, c.a);
}

// A live stroke's triangles, straight from the engine, in one colour.
vertex InkOut liveVertex(uint vid [[vertex_id]],
                         const device packed_float2 *vertices [[buffer(0)]],
                         constant Viewport &v [[buffer(1)]],
                         constant float4 &color [[buffer(2)]]) {
    InkOut out;
    out.position = clip(float2(vertices[vid]), v);
    out.color = color;
    return out;
}

fragment float4 inkFragment(InkOut in [[stage_in]]) {
    return in.color;
}

// A kept stroke's curve points: centre, half-width, colour, whether a quad
// joins the point to the next and a disc is drawn on it, and which of the
// set's capsules carve it.
struct CurvePoint {
    packed_float2 p;
    float r;
    uint rgba;
    uint flags;
    uint cutFirst;
};

constant uint LAST = 1u;   // the last point of its piece: no quad to the next
constant uint DISC = 2u;   // a disc is drawn here
constant uint CUT_SHIFT = 8u; // above it, how many capsules carve the point

// One move of a precise erase, on the page: the ink within r of the
// segment from a to b is cut away.
struct Capsule {
    float ax, ay, bx, by, r;
};

// A kept stroke's corner: its colour, where it is on the stroke's page
// before any drag, and the capsules that carve it.
struct KeptOut {
    float4 position [[position]];
    float4 color;
    float2 page;
    uint cutFirst [[flat]];
    uint cutCount [[flat]];
};

struct KeptFragment {
    float4 color [[color(0)]];
    uint mask [[sample_mask]];
};

// The stroke's colour on every sample a capsule does not hold: a precise
// cut, carved exactly along the eraser's outline at each of the pixel's
// samples, so its edge is as smooth as the stroke's own. A point no cut
// reaches is drawn whole and reads no capsule.
fragment KeptFragment keptFragment(KeptOut in [[stage_in]],
                                   const device Capsule *capsules [[buffer(0)]],
                                   constant float2 *samples [[buffer(1)]]) {
    KeptFragment out;
    out.color = in.color;
    out.mask = 0xFu;
    // Taken before any branch: derivatives need every fragment of the quad.
    float2 across = dfdx(in.page);
    float2 down = dfdy(in.page);
    if (in.cutCount == 0u) { return out; }
    uint mask = 0u;
    for (uint s = 0u; s < 4u; s++) {
        float2 o = samples[s] - 0.5;
        float2 p = in.page + across * o.x + down * o.y;
        bool cut = false;
        for (uint k = 0u; k < in.cutCount && !cut; k++) {
            Capsule c = capsules[in.cutFirst + k];
            float2 a = float2(c.ax, c.ay);
            float2 d = float2(c.bx, c.by) - a;
            float t = dot(d, d) < 1e-12 ? 0.0 : clamp(dot(p - a, d) / dot(d, d), 0.0, 1.0);
            cut = length(p - (a + d * t)) < c.r;
        }
        if (!cut) { mask |= (1u << s); }
    }
    if (mask == 0u) { discard_fragment(); }
    out.mask = mask;
    return out;
}

// One quad per instance, from point i to point i + 1, as the engine's
// emit_quad builds it.
vertex KeptOut quadVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                          const device CurvePoint *points [[buffer(0)]],
                          constant Viewport &v [[buffer(1)]],
                          constant Move &move [[buffer(2)]]) {
    CurvePoint a = points[iid];
    CurvePoint b = points[iid + 1];
    KeptOut out;
    out.color = unpack(a.rgba);
    out.cutFirst = a.cutFirst;
    out.cutCount = a.flags >> CUT_SHIFT;
    out.page = float2(a.p);
    float2 d = float2(b.p) - float2(a.p);
    float len = length(d);
    if ((a.flags & LAST) != 0u || len < 1e-6) {
        out.position = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }
    float2 n = float2(-d.y, d.x) / len;
    a.r *= move.width;
    b.r *= move.width;
    float2 corners[6] = {
        float2(a.p) + n * a.r, float2(a.p) - n * a.r, float2(b.p) + n * b.r,
        float2(b.p) + n * b.r, float2(a.p) - n * a.r, float2(b.p) - n * b.r,
    };
    out.page = corners[vid];
    out.position = clip(moved(corners[vid], move), v);
    return out;
}

// One disc per instance, at the point the index names, as the engine's
// emit_disc builds it: a fan with as many sides as its radius asks for,
// the triangles past that collapsed.
vertex KeptOut discVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                          const device CurvePoint *points [[buffer(0)]],
                          constant Viewport &v [[buffer(1)]],
                          constant Move &move [[buffer(2)]],
                          const device uint *discs [[buffer(3)]]) {
    CurvePoint a = points[discs[iid]];
    a.r *= move.width;
    KeptOut out;
    out.color = unpack(a.rgba);
    out.cutFirst = a.cutFirst;
    out.cutCount = a.flags >> CUT_SHIFT;
    out.page = float2(a.p);
    uint sides = clamp(uint(ceil(a.r * 6.0)), 10u, 32u);
    uint triangle = vid / 3u;
    uint corner = vid % 3u;
    if (triangle >= sides) {
        out.position = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }
    float2 p = float2(a.p);
    if (corner != 0u) {
        float angle = 6.28318530718 * float(triangle + corner - 1u) / float(sides);
        p += a.r * float2(cos(angle), sin(angle));
    }
    out.page = p;
    out.position = clip(moved(p, move), v);
    return out;
}

// A fill (`FillPainting.swift`): the triangles over its rings, which only
// flip the stencil.
vertex float4 fillVertex(uint vid [[vertex_id]],
                         const device float2 *points [[buffer(0)]],
                         constant Viewport &v [[buffer(1)]],
                         constant Move &move [[buffer(2)]]) {
    return clip(moved(points[vid], move), v);
}

// One capsule an eraser cut from a fill per instance: a box round it, and at
// each of the pixel's samples whether the capsule holds it.
struct FillCutOut {
    float4 position [[position]];
    float2 page;
    float2 a [[flat]];
    float2 b [[flat]];
    float r [[flat]];
};

vertex FillCutOut fillCutVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                const device Capsule *capsules [[buffer(0)]],
                                constant Viewport &v [[buffer(1)]],
                                constant Move &move [[buffer(2)]]) {
    Capsule c = capsules[iid];
    FillCutOut out;
    out.a = float2(c.ax, c.ay);
    out.b = float2(c.bx, c.by);
    out.r = c.r;
    float2 d = out.b - out.a;
    float len = length(d);
    d = len < 1e-6 ? float2(1.0, 0.0) : d / len;
    float2 n = float2(-d.y, d.x);
    // A pixel's margin, so no sample at the edge is missed.
    float reach = c.r + 1.0 / v.zoom;
    const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1) };
    float2 corner = corners[vid];
    out.page = (corner.x < 0.0 ? out.a : out.b) + (d * corner.x + n * corner.y) * reach;
    out.position = clip(moved(out.page, move), v);
    return out;
}

struct FillCutFragment {
    uint mask [[sample_mask]];
};

fragment FillCutFragment fillCutFragment(FillCutOut in [[stage_in]],
                                         constant float2 *samples [[buffer(1)]]) {
    float2 across = dfdx(in.page);
    float2 down = dfdy(in.page);
    float2 d = in.b - in.a;
    uint mask = 0u;
    for (uint s = 0u; s < 4u; s++) {
        float2 o = samples[s] - 0.5;
        float2 p = in.page + across * o.x + down * o.y;
        float t = dot(d, d) < 1e-12 ? 0.0 : clamp(dot(p - in.a, d) / dot(d, d), 0.0, 1.0);
        if (length(p - (in.a + d * t)) < in.r) { mask |= (1u << s); }
    }
    if (mask == 0u) { discard_fragment(); }
    FillCutFragment out;
    out.mask = mask;
    return out;
}

// A fill's color, over the box round it: the stencil keeps it to the fill.
struct Cover {
    float4 rect;     // x, y, width, height, in page points
    float4 color;    // premultiplied, like what is under it
    float4 under;
    float2 center;   // where a fill that is landing spreads from,
    float radius;    // how far it has come, or less than 0 for one that has landed,
    float softness;  // and how far its edge is spread
};

struct CoverOut {
    float4 position [[position]];
    float2 page;
};

vertex CoverOut fillCoverVertex(uint vid [[vertex_id]],
                                constant Cover &cover [[buffer(0)]],
                                constant Viewport &v [[buffer(1)]],
                                constant Move &move [[buffer(2)]]) {
    const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(0, 1), float2(1, 0), float2(1, 1) };
    // A pixel's margin, or the color would miss the samples its stencil set
    // along the edge of the box.
    float margin = 1.0 / v.zoom;
    CoverOut out;
    out.page = cover.rect.xy + corners[vid] * (cover.rect.zw + 2.0 * margin) - margin;
    out.position = clip(moved(out.page, move), v);
    return out;
}

fragment float4 fillCoverFragment(CoverOut in [[stage_in]], constant Cover &cover [[buffer(0)]]) {
    if (cover.radius < 0.0) { return cover.color; }
    float inside = clamp((cover.radius - distance(in.page, cover.center)) / cover.softness, 0.0, 1.0);
    return mix(cover.under, cover.color, inside);
}

// A texture laid over the whole view: a cached layer of ink.
struct LayerOut {
    float4 position [[position]];
    float2 uv;
};

vertex LayerOut layerVertex(uint vid [[vertex_id]]) {
    const float2 corners[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    float2 p = corners[vid];
    LayerOut out;
    out.position = float4(p, 0.0, 1.0);
    out.uv = float2((p.x + 1.0) * 0.5, 1.0 - (p.y + 1.0) * 0.5);
    return out;
}

fragment float4 layerFragment(LayerOut in [[stage_in]],
                              texture2d<float> layer [[texture(0)]],
                              constant float &opacity [[buffer(0)]]) {
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    return layer.sample(nearest, in.uv) * opacity;
}

// The page: its backdrop, or its paper colour until one lands, with
// rounded corners and an outline, measured on the glass so they look the
// same at every zoom.
struct Page {
    float2 sizePoints;    // the page, in page points
    float radius;         // the corners, in screen points
    float lineWidth;      // the outline, in screen points
    float4 paper;         // premultiplied
    float4 outline;       // premultiplied
    uint hasBackdrop;
    uint hasDetail;
    uint hasTransform, hasAbove;
    float4 detail;        // where the detail reaches: x, y, width, height, in page points
    float4 imageX, imageY; // page space onto the moving image's unit square
    float4 slice;         // its size as it is pulled and as it was drawn; imageX.w of its far ends keep theirs
    float4 mark;          // a board's marks, premultiplied
    float2 origin;        // the page's corner, in page points: a board's is not zero
    float2 groundPhase;   // the rest are in screen points: from the view's corner to a mark,
    float groundPitch;    // from one mark to the next,
    float groundRadius;   // half a mark's width,
    float groundPixel;    // and a pixel
    uint ground;          // 0 for no marks, 1 for dots, 2 for a grid
};

struct PageOut {
    float4 position [[position]];
    float2 page;          // page points
};

vertex PageOut pageVertex(uint vid [[vertex_id]],
                          constant Viewport &v [[buffer(1)]],
                          constant Page &page [[buffer(2)]]) {
    const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(0, 1), float2(1, 0), float2(1, 1) };
    // A pixel's margin, so the antialiased edge is not cut off.
    float margin = 1.0 / v.zoom;
    float2 p = page.origin + corners[vid] * (page.sizePoints + 2.0 * margin) - margin;
    PageOut out;
    out.position = clip(p, v);
    out.page = p;
    return out;
}

// How far `at`, in page points, is outside the page's rounded rectangle, on
// the glass; less than nothing inside.
static float outside(float2 at, constant Viewport &v, constant Page &page) {
    float2 half_size = page.sizePoints * v.zoom * 0.5;
    float2 q = abs((at - page.origin) * v.zoom - half_size) - (half_size - page.radius);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - page.radius;
}

// The image being moved over `fill`, and what is above it over both.
static float4 moved(float4 fill, float2 at, constant Page &page, sampler linear,
                    texture2d<float> image, texture2d<float> above) {
    float3 point = float3(at, 1.0);
    float2 uv = float2(dot(page.imageX.xyz, point), dot(page.imageY.xyz, point));
    if (all(uv >= 0.0) && all(uv <= 1.0)) {
        if (page.imageX.w > 0.0) {
            // Paper pulled longer or shorter: from where it was drawn, but for
            // its far edges, and between the two what is just short of them.
            float2 at = uv * page.slice.xy, from = page.slice.xy - at;
            uv = select(min(at, page.slice.zw - page.imageX.w), page.slice.zw - from, from < page.imageX.w) / page.slice.zw;
        }
        float4 moving = image.sample(linear, uv);
        fill = moving + fill * (1.0 - moving.a);
    }
    if (page.hasAbove != 0u) {
        float4 over = above.sample(linear, (at - page.origin) / page.sizePoints);
        fill = over + fill * (1.0 - over.a);
    }
    return fill;
}

// A board's marks over its fill, at a point of the glass: dots, or a grid's
// lines, wherever the board's own spacing puts them.
static float4 marked(float4 fill, float2 glass, constant Page &page) {
    float2 off = abs(glass - page.groundPhase - round((glass - page.groundPhase) / page.groundPitch) * page.groundPitch);
    float distance = page.ground == 1u ? length(off) : min(off.x, off.y);
    float cover = clamp((page.groundRadius - distance) / page.groundPixel + 0.5, 0.0, 1.0);
    return page.mark * cover + fill * (1.0 - page.mark.a * cover);
}

fragment float4 pageFragment(PageOut in [[stage_in]],
                             constant Viewport &v [[buffer(1)]],
                             constant Page &page [[buffer(2)]],
                             texture2d<float> backdrop [[texture(0)]],
                             texture2d<float> detail [[texture(1)]],
                             texture2d<float> image [[texture(2)]],
                             texture2d<float> below [[texture(3)]],
                             texture2d<float> above [[texture(4)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float distance = outside(in.page, v, page);
    float inside = clamp(0.5 - distance, 0.0, 1.0);
    if (inside <= 0.0) { discard_fragment(); }
    float4 fill = page.hasBackdrop != 0u ? backdrop.sample(linear, (in.page - page.origin) / page.sizePoints) : page.paper;
    if (page.ground != 0u) { fill = marked(fill, in.position.xy * page.groundPixel, page); }
    // Where the detail reaches, the same picture at the screen's pixels.
    if (page.hasDetail != 0u) {
        float2 uv = (in.page - page.detail.xy) / page.detail.zw;
        if (all(uv >= 0.0) && all(uv <= 1.0)) { fill = detail.sample(linear, uv); }
    }
    if (page.hasTransform != 0u) {
        fill = moved(below.sample(linear, (in.page - page.origin) / page.sizePoints), in.page, page, linear, image, above);
    }
    float edge = clamp(distance + page.lineWidth + 0.5, 0.0, 1.0);
    float4 color = fill * (1.0 - page.outline.a * edge) + page.outline * edge;
    return color * inside;
}

// Layers above some of the ink: their picture where it lies, clear
// everywhere else, within the page's corners and under its outline.
struct Sheet {
    float4 rect;          // where the picture lies: x, y, width, height, in page points
    float4 detail;        // the same for the one at the screen's pixels
    uint hasDetail;
    uint hasTransform, hasBelow;
    uint pad;
};

fragment float4 sheetFragment(PageOut in [[stage_in]],
                              constant Viewport &v [[buffer(1)]],
                              constant Page &page [[buffer(2)]],
                              constant Sheet &sheet [[buffer(3)]],
                              texture2d<float> picture [[texture(0)]],
                              texture2d<float> detail [[texture(1)]],
                              texture2d<float> image [[texture(2)]],
                              texture2d<float> below [[texture(3)]],
                              texture2d<float> above [[texture(4)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float distance = outside(in.page, v, page);
    float inside = clamp(0.5 - distance, 0.0, 1.0);
    float4 fill = float4(0.0);
    if (sheet.hasTransform != 0u) {
        if (sheet.hasBelow != 0u) { fill = below.sample(linear, (in.page - page.origin) / page.sizePoints); }
        fill = moved(fill, in.page, page, linear, image, above);
    } else {
        float2 uv = (in.page - sheet.rect.xy) / sheet.rect.zw;
        if (all(uv >= 0.0) && all(uv <= 1.0)) { fill = picture.sample(linear, uv); }
        if (sheet.hasDetail != 0u) {
            uv = (in.page - sheet.detail.xy) / sheet.detail.zw;
            if (all(uv >= 0.0) && all(uv <= 1.0)) { fill = detail.sample(linear, uv); }
        }
    }
    if (inside <= 0.0 || fill.a <= 0.0) { discard_fragment(); }
    float edge = clamp(distance + page.lineWidth + 0.5, 0.0, 1.0);
    float4 color = fill * (1.0 - page.outline.a * edge) + page.outline * edge * fill.a;
    return color * inside;
}

// Words being typed, for an audience: a picture between four corners of the
// page, each with where it is in the picture.
vertex LayerOut typedVertex(uint vid [[vertex_id]],
                            const device float4 *corners [[buffer(0)]],
                            constant Viewport &v [[buffer(1)]]) {
    LayerOut out;
    out.position = clip(corners[vid].xy, v);
    out.uv = corners[vid].zw;
    return out;
}

fragment float4 typedFragment(LayerOut in [[stage_in]], texture2d<float> words [[texture(0)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    return words.sample(linear, in.uv);
}

// The laser: a line of light, measured on the glass so it is one size at any
// zoom. Its ends are page points.
struct Laser {
    float2 from, to;
    float2 strength;      // at each end
    float radius;         // in screen points
    float softness;       // 1 for light that thins to nothing at its edge
};

struct LaserOut {
    float4 position [[position]];
    float2 at;            // screen points, from the line's first end
    float2 along [[flat]];
    float2 strength [[flat]];
    float2 shape [[flat]];
};

vertex LaserOut laserVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            const device Laser *lights [[buffer(0)]],
                            constant Viewport &v [[buffer(1)]]) {
    Laser light = lights[iid];
    float2 a = light.from * v.zoom + v.offset, b = light.to * v.zoom + v.offset;
    float2 d = b - a;
    float len = length(d);
    d = len < 1e-4 ? float2(1.0, 0.0) : d / len;
    float2 n = float2(-d.y, d.x);
    float reach = light.radius + 1.0;
    const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1) };
    float2 corner = corners[vid];
    float2 screen = (corner.x < 0.0 ? a : b) + (d * corner.x + n * corner.y) * reach;
    LaserOut out;
    out.position = float4(screen.x / v.sizePoints.x * 2.0 - 1.0, 1.0 - screen.y / v.sizePoints.y * 2.0, 0.0, 1.0);
    out.at = screen - a;
    out.along = b - a;
    out.strength = light.strength;
    out.shape = float2(light.radius, light.softness);
    return out;
}

fragment float4 laserFragment(LaserOut in [[stage_in]], constant float4 &color [[buffer(2)]]) {
    float t = dot(in.along, in.along) < 1e-8 ? 0.0 : clamp(dot(in.at, in.along) / dot(in.along, in.along), 0.0, 1.0);
    float distance = length(in.at - in.along * t);
    float pixel = max(fwidth(distance), 1e-3);
    float inside = clamp((in.shape.x - distance) / pixel + 0.5, 0.0, 1.0);
    if (in.shape.y > 0.5) {
        float left = clamp(1.0 - distance / in.shape.x, 0.0, 1.0);
        inside = left * left;
    }
    return color * (inside * mix(in.strength.x, in.strength.y, t));
}

// The hover dot and the eraser's ring: a disc in one translucent colour.
vertex InkOut spotVertex(uint vid [[vertex_id]],
                         const device packed_float2 *vertices [[buffer(0)]],
                         constant Viewport &v [[buffer(1)]],
                         constant float4 &color [[buffer(2)]]) {
    InkOut out;
    out.position = clip(float2(vertices[vid]), v);
    out.color = color;
    return out;
}
"""
}
