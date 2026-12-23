{{VERSION}}
{{VERTEX_PRECISION}}

layout(location=0) in vec3 position;
layout(location=1) in vec4 transform0;
layout(location=2) in vec4 transform1;
layout(location=3) in vec4 transform2;
layout(location=4) in vec4 transform3;
layout(location=5) in vec3 normal;
layout(location=6) in vec2 texcoord0;
layout(location=7) in vec4 color0;
layout(location=8) in vec4 highlight_tint;
uniform mat4 view_projection;
out vec3 world_position;
flat out float face_orientation;
out vec3 vertex_normal;
out vec2 vertex_texcoord;
out vec4 vertex_color;
out vec4 surface_highlight;

void main() {
#ifdef NKSCENE_SURFACE_TEST
    if (surface_hidden()) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }
#endif
    mat4 transform = mat4(transform0, transform1, transform2, transform3);
    face_orientation = sign(dot(transform0.xyz, cross(transform1.xyz, transform2.xyz)));
    world_position = (transform * vec4(position, 1.0)).xyz;
    vec3 c0 = transform0.xyz, c1 = transform1.xyz, c2 = transform2.xyz;
    vec3 corrected = normal.x * cross(c1, c2) + normal.y * cross(c2, c0) +
                     normal.z * cross(c0, c1);
    vertex_normal = normalize(corrected * sign(dot(c0, cross(c1, c2))));
    vertex_texcoord = texcoord0;
    vertex_color = color0;
    surface_highlight = highlight_tint;
    gl_Position = view_projection * vec4(world_position, 1.0);
}
