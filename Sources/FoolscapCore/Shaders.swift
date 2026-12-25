/// Compiled at launch, so the app builds without Xcode's offline Metal compiler.
let inkShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Batch {
    float4 color;      // premultiplied
    float4 rect;       // pixel bounds of the batch: x0, y0, x1, y1
    float2 offset;     // canvas units -> pixels
    float2 viewport;
    float scale;
    float thinnest;    // pixels
};

// ---- Coverage: one instance per capsule joining two neighbouring nodes ----

struct CapsuleVertex {
    float4 position [[position]];
    float2 p [[center_no_perspective]];          // along / across the capsule, in pixels
    float3 shape [[flat]];                       // length, start radius, end radius
};

vertex CapsuleVertex capsule_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                    const device float4 *nodes [[buffer(0)]],
                                    constant Batch &batch [[buffer(1)]]) {
    CapsuleVertex out;
    float4 n0 = nodes[iid];
    float4 n1 = nodes[iid + 1];
    if (n0.w < 0.5) {
        out.position = float4(-2, -2, 0, 1);
        out.p = 0;
        out.shape = 0;
        return out;
    }
    float2 a = n0.xy * batch.scale + batch.offset;
    float2 b = n1.xy * batch.scale + batch.offset;
    float ra = max(n0.z * batch.scale, batch.thinnest);
    float rb = max(n1.z * batch.scale, batch.thinnest);
    float2 d = b - a;
    float h = length(d);
    float2 u = h > 1e-4 ? d / h : float2(1, 0);
    float2 v = float2(-u.y, u.x);
    float pad = max(ra, rb) + 1.0;
    float2 corner = float2(vid & 1, vid >> 1);
    float2 p = float2(mix(-pad, h + pad, corner.x), mix(-pad, pad, corner.y));
    float2 pixel = a + u * p.x + v * p.y;
    out.position = float4(pixel / batch.viewport * float2(2, -2) + float2(-1, 1), 0, 1);
    out.p = p;
    out.shape = float3(h, ra, rb);
    return out;
}

struct CoverageOut { float coverage [[color(1)]]; };

// Exact distance to a tapered round-capped capsule. Blended with max(), overlapping capsules form a
// perfect union: no seams inside a stroke, no matter how it folds over itself.
fragment CoverageOut capsule_fragment(CapsuleVertex in [[stage_in]]) {
    float h = in.shape.x, ra = in.shape.y, rb = in.shape.z;
    float2 q = float2(abs(in.p.y), in.p.x);
    float slope = h > 1e-4 ? (ra - rb) / h : 2.0;
    float d;
    if (abs(slope) >= 1.0) {
        d = min(length(q) - ra, length(q - float2(0, h)) - rb);
    } else {
        float2 n = float2(sqrt(1.0 - slope * slope), slope);
        float k = dot(q, float2(-n.y, n.x));
        if (k < 0.0) d = length(q) - ra;
        else if (k > n.x * h) d = length(q - float2(0, h)) - rb;
        else d = dot(q, n) - ra;
    }
    return { saturate(0.5 - d) };
}

// ---- Resolve: tint the coverage and lay it onto the ink, then wipe it for the next batch ----

struct RectVertex { float4 position [[position]]; };

vertex RectVertex rect_vertex(uint vid [[vertex_id]], constant Batch &batch [[buffer(1)]]) {
    float2 corner = float2(vid & 1, vid >> 1);
    float2 pixel = mix(batch.rect.xy, batch.rect.zw, corner);
    return { float4(pixel / batch.viewport * float2(2, -2) + float2(-1, 1), 0, 1) };
}

struct ResolveOut {
    float4 ink [[color(0)]];
    float coverage [[color(1)]];
};

fragment ResolveOut resolve_fragment(float coverage [[color(1)]], constant Batch &batch [[buffer(1)]]) {
    return { batch.color * coverage, 0.0 };
}

// ---- Pictures and PDF pages, on a layer of their own below the ink ----

struct PictureQuad {
    float4 rect;     // pixels: left, top, right, bottom
    float4 part;     // the same in the texture, 0 to 1
    float4 tint;
    float2 viewport;
};

struct PictureVertex {
    float4 position [[position]];
    float2 at;
};

vertex PictureVertex picture_vertex(uint vid [[vertex_id]], constant PictureQuad &q [[buffer(0)]]) {
    float2 corner = float2(vid & 1, vid >> 1);
    float2 pixel = mix(q.rect.xy, q.rect.zw, corner);
    return { float4(pixel / q.viewport * float2(2, -2) + float2(-1, 1), 0, 1), mix(q.part.xy, q.part.zw, corner) };
}

fragment float4 picture_fragment(PictureVertex in [[stage_in]], texture2d<float> picture [[texture(0)]],
                                 constant PictureQuad &q [[buffer(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    return picture.sample(smooth, in.at) * q.tint;
}

// ---- Final passes ----

vertex RectVertex screen_vertex(uint vid [[vertex_id]]) {
    float2 corner = float2((vid << 1) & 2, vid & 2);
    return { float4(corner * 2.0 - 1.0, 0, 1) };
}

struct Backdrop {
    float4 surround;
    float4 paper;
    float4 guide;      // rgb + strength
    float4 rows;       // pages: top and bottom of the paper, and spare paper below it
    float4 ring;       // around the eraser, in pixels: centre, radius and thickness (0 for none)
    float4 ringColor;
    float2 offset;
    float2 frame;      // canvas units: the video frame, or one page
    float scale;
    float spacing;     // canvas units
    float style;       // 0 none, 1 dots, 2 lines, 3 grid, 4 graph, 5 isometric
    float layout;      // 0 one frame, 1 endless sheet, 2 pages below one another
};

static float line_mark(float distance) { return saturate(1.0 - distance); }

constant bool has_pictures [[function_constant(0)]];

fragment float4 backdrop_fragment(RectVertex in [[stage_in]], texture2d<float> ink [[texture(0)]],
                                  texture2d<float> pictures [[texture(1), function_constant(has_pictures)]],
                                  constant Backdrop &b [[buffer(0)]]) {
    float2 canvas = (in.position.xy - b.offset) / b.scale;
    float inside = 1;
    if (b.layout < 0.5) {
        float2 toEdge = min(canvas, b.frame - canvas) * b.scale;
        inside = saturate(min(toEdge.x, toEdge.y) + 0.5);
    } else if (b.layout > 1.5) {
        float across = min(canvas.x, b.frame.x - canvas.x);
        float down = min(canvas.y - b.rows.x, b.rows.y + b.rows.z - canvas.y);
        inside = saturate(min(across, down) * b.scale + 0.5);
    }
    // The page that you would start next is there, but not quite.
    float spare = b.layout > 1.5 && b.rows.z > 0.0 ? saturate((canvas.y - b.rows.y) * b.scale + 0.5) : 0.0;
    float3 color = mix(b.surround.rgb, mix(b.paper.rgb, b.surround.rgb, spare * 0.35), inside);

    if (b.style > 0.5) {
        // In a frame, measured from its centre so guides stay symmetric. Pages each start afresh.
        float2 g = canvas;
        if (b.layout < 0.5) g = canvas - b.frame * 0.5;
        else if (b.layout > 1.5) g.y = canvas.y - floor(canvas.y / b.frame.y) * b.frame.y;
        float2 d = abs(g - round(g / b.spacing) * b.spacing) * b.scale;
        float mark = 0;
        if (b.style < 1.5) mark = saturate(1.6 - length(d)) ;
        else if (b.style < 2.5) mark = saturate(1.0 - d.y);
        else if (b.style < 3.5) mark = saturate(1.0 - min(d.x, d.y));
        else if (b.style < 4.5) {
            float fine = b.spacing * 0.2;
            float2 f = abs(g - round(g / fine) * fine) * b.scale;
            float visible = saturate((fine * b.scale - 5.0) / 8.0);
            mark = max(line_mark(min(d.x, d.y)), line_mark(min(f.x, f.y)) * 0.4 * visible);
        } else {
            float gap = b.spacing * 0.8660254;
            float3 along = float3(g.x, dot(g, float2(0.5, 0.8660254)), dot(g, float2(-0.5, 0.8660254)));
            float3 off = abs(along - round(along / gap) * gap) * b.scale;
            mark = line_mark(min(off.x, min(off.y, off.z)));
        }
        // On an endless sheet you can zoom out until guides would merge into a haze.
        if (b.layout > 0.5) mark *= saturate((b.spacing * b.scale - 6.0) / 10.0);
        float strength = saturate(b.guide.a * (b.style < 1.5 ? 2.2 : 1.0));
        color = mix(color, b.guide.rgb, mark * inside * strength * (1.0 - spare * 0.35));
    }
    if (has_pictures) {
        float4 p = pictures.read(uint2(in.position.xy)) * mix(0.25, 1.0, inside);
        color = color * (1.0 - p.a) + p.rgb;
    }
    if (b.layout > 1.5) {
        // The line between two pages.
        float fold = round(canvas.y / b.frame.y);
        float distance = abs(canvas.y - fold * b.frame.y) * b.scale;
        if (fold > 0.5) color = mix(color, b.surround.rgb, saturate(2.5 - distance) * inside);
    }
    float4 i = ink.read(uint2(in.position.xy));
    // Ink that runs past the frame is not exported, so show it as faint.
    i *= mix(0.25, 1.0, inside);
    color = color * (1.0 - i.a) + i.rgb;
    if (b.ring.w > 0.0) {
        float away = abs(length(in.position.xy - b.ring.xy) - b.ring.z);
        color = mix(color, b.ringColor.rgb, saturate(b.ring.w * 0.5 + 0.5 - away) * b.ringColor.a);
    }
    return float4(color, 1);
}

fragment float4 flatten_fragment(RectVertex in [[stage_in]], texture2d<float> ink [[texture(0)]],
                                 constant float4 &background [[buffer(0)]]) {
    float4 i = ink.read(uint2(in.position.xy));
    return float4(background.rgb * (1.0 - i.a) + i.rgb, 1);
}

fragment float4 straighten_fragment(RectVertex in [[stage_in]], texture2d<float> ink [[texture(0)]]) {
    float4 i = ink.read(uint2(in.position.xy));
    return i.a > 0.0 ? float4(saturate(i.rgb / i.a), i.a) : float4(0);
}
"""
