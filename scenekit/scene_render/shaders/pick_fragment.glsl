{{VERSION}}
{{FRAGMENT_PRECISION}}

in vec4 vertex_pick_color;
in vec3 world_position;
flat in float face_orientation;
flat in float vertex_face_id;
flat in float vertex_subelement;
uniform vec4 clip_planes[32];
uniform vec4 clip_plane_count;
out vec4 fragment_color;
layout(location=1) out vec4 fragment_subelement;
layout(location=2) out vec4 fragment_depth;
uniform vec4 pick_output;
// Distance along the view direction: dot(xyz, point) + w.
uniform vec4 surface_axis;

void main() {
    // Honour material sidedness, including mirrored instances in the same batch.
    if (pick_output.z < 0.5 && pick_output.y < 0.5 && (gl_FrontFacing ? 1.0 : -1.0) * face_orientation < 0.0) discard;
    for (int index = 0; index < 32; ++index) {
        if (index >= int(clip_plane_count.x))
            break;
        if (dot(clip_planes[index].xyz, world_position) + clip_planes[index].w < 0.0)
            discard;
    }
    bool cap_surface = pick_output.z > 1.5;
    // Picking reads the triangle back and maps it to a subelement; the visible-surface buffer (pick_output.x set) holds
    // the subelement itself, so a stroke can ask which face a pixel shows.
    uint id = cap_surface ? 0u : uint(pick_output.x > 0.0 ? vertex_subelement : vertex_face_id);
    fragment_color = vertex_pick_color;
    fragment_subelement = vec4(float(id & 0xffu) / 255.0,
                               float((id >> 8u) & 0xffu) / 255.0,
                               float((id >> 16u) & 0xffu) / 255.0,
                               cap_surface ? (pick_output.w + 1.0) / 255.0 : 1.0);
    // Picking retains device depth. Ambient occlusion and stroke visibility read the distance along the view direction, in
    // world units, which keeps its precision when a close camera needs a very small near plane.
    fragment_depth = vec4(pick_output.x > 0.0 ? dot(surface_axis.xyz, world_position) + surface_axis.w : gl_FragCoord.z,
                          0.0, 0.0, 0.0);
}
