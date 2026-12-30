{{VERSION}}
{{FRAGMENT_PRECISION}}

uniform vec4 stroke_color;
in vec3 line_coordinate_homogeneous;
in float line_length;
in float line_half_width;
centroid in vec3 world_position;
in float step_coverage;
flat in float stroke_instance;
flat in vec2 edge_faces;
flat in vec4 segment_start;
flat in vec4 segment_end;
uniform vec4 clip_planes[32];
uniform vec4 clip_plane_count;
layout(location=0) out vec4 fragment_color;
// Coverage of outlines alone, which the line layer keeps longest where lines crowd (lines_fragment.glsl).
layout(location=1) out vec4 outline_color;

// Visibility from the visible-surface buffer (app/plans/STROKE_VISIBILITY.md): the part id, the face and the
// distance along the view direction of the surface each pixel shows.
uniform sampler2D pick_ids_texture;
uniform sampler2D surface_distance_texture;
uniform sampler2D pick_faces_texture;
uniform mat4 surface_view_projection;
// Takes a pixel and the distance shown there to a world position (SurfaceSpace in gpu_executor.cpp).
uniform mat4 surface_unproject;
// Distance along the view direction, in world units: dot(xyz, point) + w.
uniform vec4 surface_axis;
// xy: buffer size in pixels; z: 1 for a part the buffer leaves out (blended or masked), whose edges take their
// visibility from depth; w: tolerance in world units.
uniform vec4 surface_viewport;

// The distance of an empty pixel is farther than any surface's.
const float NO_SURFACE = 1.0e29;

#if defined(SOKOL_HLSL)
// Pixel p is projected Y-up. Convert only texture addresses, not the NDC in surface_at.
// These targets have no mips. Explicit LOD avoids implicit derivatives in divergent
// visibility loops, which otherwise force FXC to unroll the nested neighbourhood scans.
vec2 surface_uv(ivec2 p) {
    vec2 uv = (vec2(p) + 0.5) / surface_viewport.xy;
    uv.y = 1.0 - uv.y;
    return uv;
}
#endif

float distance_at(ivec2 p) {
#if defined(SOKOL_HLSL)
    return textureLod(surface_distance_texture, surface_uv(p), 0.0).r;
#else
    return texture(surface_distance_texture, (vec2(p) + 0.5) / surface_viewport.xy).r;
#endif
}

// The world position of the surface shown at p; w is 0 where there is none.
vec4 surface_at(ivec2 p) {
    float shown = distance_at(p);
    if (shown > NO_SURFACE) return vec4(0.0);
    float w = (surface_unproject * vec4(0.0, 0.0, shown, 1.0)).w;
    vec2 ndc = (vec2(p) + 0.5) / surface_viewport.xy * 2.0 - 1.0;
    return vec4((surface_unproject * vec4(ndc * w, shown, 1.0)).xyz, 1.0);
}

float part_at(ivec2 p) {
#if defined(SOKOL_HLSL)
    vec4 c = textureLod(pick_ids_texture, surface_uv(p), 0.0);
#else
    vec4 c = texture(pick_ids_texture, (vec2(p) + 0.5) / surface_viewport.xy);
#endif
    return floor(c.r * 255.0 + 0.5) + 256.0 * floor(c.g * 255.0 + 0.5) + 65536.0 * floor(c.b * 255.0 + 0.5);
}

// The face shown at p: the subelement id its triangles carry (0 for a cap or an unknown face).
float face_at(ivec2 p) {
#if defined(SOKOL_HLSL)
    vec4 c = textureLod(pick_faces_texture, surface_uv(p), 0.0);
#else
    vec4 c = texture(pick_faces_texture, (vec2(p) + 0.5) / surface_viewport.xy);
#endif
    return floor(c.r * 255.0 + 0.5) + 256.0 * floor(c.g * 255.0 + 0.5) + 65536.0 * floor(c.b * 255.0 + 0.5);
}

float view_distance(vec3 point) {
    return dot(surface_axis.xyz, point) + surface_axis.w;
}

const float POINT_HIDDEN = 0.0;
const float POINT_UNDECIDED = 1.0;
const float POINT_SHOWN = 2.0;

// What the four pixel centres around a point of an edge with known faces say about it.
// - Shown: one of them shows nothing (the point lies on an outline), or one of the edge's two faces of the stroke's own
//   part, at the point's distance within that face's change over one pixel there. Which face covers the point decides,
//   not how far away another surface is: a part in front, another part's thin wall, the part's own other faces, holes
//   and silhouettes all show a different face. The distance only rules out the same face's far side (a cylinder's side
//   face in front of its own bottom circle's back half).
// - Undecided: none does, but one shows the stroke's own part at the point's distance. The edge's faces may be narrower
//   than a pixel there, so no centre happened to land on them.
// - Hidden: every surface shown there is in front of the point, or the edge's face shows only as a sliver beside another
//   part in front: no wider than a pixel along `across`, the pixel axis that crosses the edge. That sliver is what the
//   other part leaves of the face, so the edge may lie under it, and whether a centre lands on the sliver changes from
//   pixel to pixel: the edge would show as ticks along the other part's outline, which is drawn there already.
// `outline` is set for a shown point beside an opening: a centre shows nothing, or a surface further behind the point than
// OUTLINE_GAP pixels. It is the edge of the object there, not a joint between two of its parts.
// `reach` is how much the distance of the surface shown there changes over one pixel. Below zero it is measured, and
// returned; the points beside the first one on an edge reuse its value, which costs them no neighbour reads.
const float OUTLINE_GAP = 8.0;

// Whether the stroke part's face at p is one pixel wide there, along the axis `across`.
bool is_sliver(ivec2 p, float face, ivec2 across) {
    ivec2 a = p + across, b = p - across;
    return (part_at(a) != stroke_instance || face_at(a) != face) && (part_at(b) != stroke_instance || face_at(b) != face);
}

float point_visibility(vec3 point, float pixel_size, ivec2 across, inout float reach, out bool outline) {
    outline = false;
    vec4 clip = surface_view_projection * vec4(point, 1.0);
    if (clip.w <= 0.0) return POINT_HIDDEN;
    float there = view_distance(point);
    vec2 position = (clip.xy / clip.w * 0.5 + 0.5) * surface_viewport.xy;
    ivec2 base = ivec2(floor(position - 0.5));
    bool measure = reach < 0.0;
    float result = POINT_HIDDEN;
    bool covered = false;
    ivec2 seen = ivec2(0);  // the pixel that showed the point
    for (int y = 0; y < 2; ++y) for (int x = 0; x < 2; ++x) {
        // At the frame's edge the nearest pixels that have neighbours on all sides stand for the missing ones.
        ivec2 q = clamp(base + ivec2(x, y), ivec2(1), ivec2(surface_viewport.xy) - 2);
        float here = distance_at(q);
        if (here > NO_SURFACE) {
            outline = true;
            return POINT_SHOWN;
        }
        bool behind = here > there + OUTLINE_GAP * pixel_size;
        bool before = here < there - pixel_size;
        if (result == POINT_SHOWN && !behind && !before) continue;
        bool same_part = part_at(q) == stroke_instance;
        if (before && !same_part) covered = true;
        float face = same_part ? face_at(q) : -1.0;
        bool own = same_part && (face == edge_faces.x || face == edge_faces.y);
        if (behind && !own) outline = true;
        if (!same_part || result == POINT_SHOWN || !own && result == POINT_UNDECIDED) continue;
        float change = reach;
        if (measure) {
            for (int axis = 0; axis < 4; ++axis) {
                ivec2 n = q + (axis == 0 ? ivec2(1, 0) : axis == 1 ? ivec2(-1, 0) : axis == 2 ? ivec2(0, 1) : ivec2(0, -1));
                float near = distance_at(n);
                if (near < NO_SURFACE && part_at(n) == stroke_instance && face_at(n) == face)
                    change = max(change, abs(near - here));
            }
            reach = max(reach, change);
        }
        // The point lies within that change (plus float noise) of the face shown. A sliver has no neighbour across the edge
        // to measure its change by, only along it, where the distance hardly changes: for one of the edge's faces the match
        // alone decides.
        if (there <= here + max(change, 0.0) + 1.0e-6 * abs(here) || own && is_sliver(q, face, across))
            result = own ? POINT_SHOWN : POINT_UNDECIDED;
        if (result == POINT_SHOWN) seen = q;
    }
    return result == POINT_SHOWN && covered && is_sliver(seen, face_at(seen), across) ? POINT_HIDDEN : result;
}

// Half the length, in pixels, of the stretch of edge that settles an edge whose faces are narrower than a pixel.
const int VISIBILITY_REACH = 6;

// The share of the edge around this point that is shown. Along an edge whose faces are narrower than a pixel the answer
// at one point changes from pixel to pixel, which would draw the line as dots; the share is steady, and near the faces'
// width in pixels. Hidden points do not count, so a line reaches full strength right up to what covers it, and a point
// that is itself hidden never draws. The stretch stays inside the segment: past its end the edge may turn.
// x: that share; y: the part of it that is outline.
vec2 edge_visibility(float along_px, float pixel_size, ivec2 across) {
    float reach = -1.0;
    bool outline;
    float own = point_visibility(world_position, pixel_size, across, reach, outline);
    if (own == POINT_HIDDEN) return vec2(0.0);
    vec2 shown = own == POINT_SHOWN ? vec2(1.0, outline ? 1.0 : 0.0) : vec2(0.0);
    float counted = 1.0;
    // Two pixels at a time: a point reads two pixels along the edge, so the stretch is read once.
    for (int side = -1; side <= 1; side += 2) for (int step = 2; step <= VISIBILITY_REACH; step += 2) {
        float at = along_px + float(side * step);
        if (at < 0.0 || at > line_length) break;
        // Screen-linear along the segment, so interpolate the reciprocal distance.
        float t = at / line_length;
        float a = (1.0 - t) * segment_end.w, b = t * segment_start.w;
        float visibility = point_visibility(mix(segment_start.xyz, segment_end.xyz, b / (a + b)), pixel_size, across, reach, outline);
        if (visibility == POINT_HIDDEN) break;
        // Nearer points count more, so the share changes gradually as a point enters or leaves the stretch.
        float weight = 1.0 - float(step) / float(VISIBILITY_REACH + 1);
        if (visibility == POINT_SHOWN) shown += weight * vec2(1.0, outline ? 1.0 : 0.0);
        counted += weight;
    }
    return shown / counted;
}

// One step along `axis` on the surface shown at p: the nearer neighbour showing the same part, or zero.
vec3 surface_step(ivec2 p, ivec2 axis, vec3 here, float part) {
    vec4 ahead = surface_at(p + axis), behind = surface_at(p - axis);
    bool forward = ahead.w > 0.5 && part_at(p + axis) == part;
    bool backward = behind.w > 0.5 && part_at(p - axis) == part;
    vec3 a = forward ? ahead.xyz - here : vec3(0.0), b = backward ? here - behind.xyz : vec3(0.0);
    if (forward && backward) return dot(a, a) <= dot(b, b) ? a : b;
    return forward ? a : b;
}

float depth_of(vec3 point) {
    vec4 clip = surface_view_projection * vec4(point, 1.0);
    return clip.z / clip.w;
}

// The visible surface's depth change across one pixel at p (the larger neighbour difference on each axis, so it
// holds across a crease), on the part shown there.
float depth_slope(ivec2 p, float depth, float part) {
    float slope = 0.0;
    for (int axis = 0; axis < 2; ++axis) {
        ivec2 step = axis == 0 ? ivec2(1, 0) : ivec2(0, 1);
        float change = 0.0;
        vec4 ahead = surface_at(p + step), behind = surface_at(p - step);
        if (ahead.w > 0.5 && part_at(p + step) == part) change = max(change, abs(depth_of(ahead.xyz) - depth));
        if (behind.w > 0.5 && part_at(p - step) == part) change = max(change, abs(depth - depth_of(behind.xyz)));
        slope += change;
    }
    return slope;
}

// Whether another part's surface shown at pixel q, carried to the exact point along its tangent plane, lies in front
// of the point by more than float noise (0.5 % of a pixel footprint; a thin wall over a hidden edge is a quarter of a
// pixel or more). Comparing depths would need a tolerance of a pixel's worth of slope, larger than such a wall.
bool hidden_by_other_part(ivec2 q, vec3 point) {
    if (q.x < 1 || q.y < 1 || q.x >= int(surface_viewport.x) - 1 || q.y >= int(surface_viewport.y) - 1) return false;
    vec4 shown = surface_at(q);
    if (shown.w < 0.5) return false;
    float part = part_at(q);
    if (part == stroke_instance) return false;
    // Even an edge-on surface can reach at most a tenth of its clip w.
    // Reject deeper points before fetching and reconstructing four neighbours.
    vec4 c0 = surface_view_projection * vec4(shown.xyz, 1.0);
    float max_reach = 0.1 * c0.w;
    float point_distance = view_distance(point), shown_distance = view_distance(shown.xyz);
    if (point_distance > shown_distance + max_reach + surface_viewport.w) return true;
    vec3 across = surface_step(q, ivec2(1, 0), shown.xyz, part), down = surface_step(q, ivec2(0, 1), shown.xyz, part);
    // A point deeper than that surface can reach across this 2x2 neighbourhood is hidden, whatever its plane says: twice
    // its one-pixel step, and never more than a tenth of its distance. Seen almost edge-on, near its silhouette, a
    // surface's plane nearly holds the line of sight and its step grows without bound, so edges half a metre behind a
    // part passed its plane test and drew as dashes along the part's outline.
    float step = max(length(across), length(down));
    if (step > 0.0 && point_distance > shown_distance + 2.0 * step + surface_viewport.w) return true;
    vec3 n = cross(across, down);
    float area = length(n);
    if (area <= 0.0) return false;
    n /= area;
    float footprint = sqrt(area);
    // Orient the normal toward the camera: a step along it must come nearer in depth.
    vec4 c1 = surface_view_projection * vec4(shown.xyz + n * footprint, 1.0);
    if (c1.z * c0.w > c0.z * c1.w) n = -n;
    return dot(n, point - shown.xyz) < -(surface_viewport.w + 0.005 * footprint);
}

// Whether the visible surfaces hide this stroke point. Every fragment of the ribbon asks about the same point on the
// edge, so a line is drawn whole or not at all.
// - the stroke's own part, at the point's pixel: the point lies on that surface up to the pixel centre's offset (under
//   a pixel), so it is hidden when it lies deeper than the surface's depth change over one pixel: a part's back edges,
//   the inner edges of its holes, however grazing the view;
// - other parts, at the four pixel centres around the point: two surfaces can cross inside one pixel (a sheet just in
//   front of the seam where two parts meet), so any of them in front of the point hides it. A part the edge touches
//   passes through the point and leaves it visible. Near another part's silhouette a line may end up to a pixel early.
// - background: visible.
bool hidden_by_surface(vec3 point) {
    vec4 clip = surface_view_projection * vec4(point, 1.0);
    if (clip.w <= 0.0) return false;
    vec2 position = (clip.xy / clip.w * 0.5 + 0.5) * surface_viewport.xy;
    ivec2 p = ivec2(floor(position));
    if (p.x >= 1 && p.y >= 1 && p.x < int(surface_viewport.x) - 1 && p.y < int(surface_viewport.y) - 1) {
        vec4 shown = surface_at(p);
        if (shown.w > 0.5 && part_at(p) == stroke_instance) {
            float surface_depth = depth_of(shown.xyz);
            if (clip.z / clip.w > surface_depth + depth_slope(p, surface_depth, stroke_instance) + 1.0e-6) return true;
        }
    }
    ivec2 base = ivec2(floor(position - 0.5));
    for (int y = 0; y < 2; ++y) for (int x = 0; x < 2; ++x)
        if (hidden_by_other_part(base + ivec2(x, y), point)) return true;
    return false;
}

void main() {
    vec2 line_coordinate = line_coordinate_homogeneous.xy / line_coordinate_homogeneous.z;
    vec2 nearest = vec2(clamp(line_coordinate.x, 0.0, line_length), 0.0);
    float signed_distance = length(line_coordinate - nearest) - line_half_width;
    float coverage = clamp(0.5 - signed_distance / max(fwidth(signed_distance), 1e-4), 0.0, 1.0) * step_coverage;
    // A pixel's world size at this point: 2 w / (P00 * width), P00 the view-projection's horizontal scale.
    vec4 point_clip = surface_view_projection * vec4(world_position, 1.0);
    float horizontal = length(vec3(surface_view_projection[0][0], surface_view_projection[1][0], surface_view_projection[2][0]));
    float pixel_size = 2.0 * abs(point_clip.w) / max(horizontal * surface_viewport.x, 1e-12);
    for (int index = 0; index < 32; ++index) {
        if (index >= int(clip_plane_count.x)) break;
        float distance_to_plane = dot(clip_planes[index].xyz, world_position) + clip_planes[index].w;
        // Expanded ribbons carry centerline position. Near a cut their lateral
        // coverage can lie over a neighbour's cap. Cut back by the ribbon + AA
        // footprint in screen pixels, in plane units, plus a hundredth of a
        // pixel's world size for edges parallel to the cut (whose plane distance
        // has no screen derivative). This removes clipped surface-edge remnants,
        // not a synthetic cap outline.
        float footprint = (line_half_width + 1.0) * fwidth(distance_to_plane) + 0.01 * pixel_size;
        if (clip_plane_count.y > 0.5) {
            // Contours omit their source plane and clip exactly to the others.
            if (distance_to_plane < 0.0) discard;
        } else if (distance_to_plane <= footprint) discard;
    }
    // The pixel axis that crosses the line: x for a steep line, y for a shallow one.
    ivec2 across = abs(dFdx(line_coordinate.x)) < abs(dFdy(line_coordinate.x)) ? ivec2(1, 0) : ivec2(0, 1);
    // Visibility reads the surface buffer many times, so it comes last, for the pixels the line reaches.
    if (coverage <= 0.0) discard;
    bool by_faces = edge_faces.x >= 0.0 && surface_viewport.z < 0.5;
    vec2 visibility;
    if (by_faces) {
        // point_visibility cannot show a point if all four neighbours belong
        // to other parts. Keep background (id zero) and silhouette samples.
        if (surface_viewport.z >= 0.0 && point_clip.w > 0.0) {
            vec2 position = (point_clip.xy / point_clip.w * 0.5 + 0.5) * surface_viewport.xy;
            ivec2 base = ivec2(floor(position - 0.5));
            // Clamp the two coordinates per axis once and issue all four
            // independent reads before testing any ID.
            ivec2 limit = ivec2(surface_viewport.xy) - 2;
            ivec2 lo = clamp(base, ivec2(1), limit);
            ivec2 hi = clamp(base + 1, ivec2(1), limit);
            vec4 parts = vec4(part_at(lo), part_at(ivec2(hi.x, lo.y)),
                              part_at(ivec2(lo.x, hi.y)), part_at(hi));
            if (!any(equal(parts, vec4(0.0))) && !any(equal(parts, vec4(stroke_instance)))) discard;
        }
        visibility = edge_visibility(nearest.x, pixel_size, across);
    }
    // The outline of a cut is an outline; the edges of a transparent part, whose surroundings are unknown, are not.
    else visibility = hidden_by_surface(world_position) ? vec2(0.0) : vec2(1.0, clip_plane_count.y > 0.5 ? 1.0 : 0.0);
    if (visibility.x <= 0.0) discard;
    fragment_color = stroke_color.a * coverage * visibility.x * vec4(stroke_color.rgb / max(stroke_color.a, 1e-6), 1.0);
    outline_color = vec4(stroke_color.a * coverage * visibility.y);
}
