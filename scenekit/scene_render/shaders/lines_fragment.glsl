{{VERSION}}
{{FRAGMENT_PRECISION}}

// Draws the line layer over the shaded scene, limiting how much of any small area lines may cover
// (app/plans/EDGE_DENSITY.md, L2). The layer is premultiplied, so its alpha is each pixel's line coverage.
uniform sampler2D line_layer;
// xy: one pixel in texture coordinates; z: the largest share of an area lines may cover.
uniform vec4 line_layer_params;
in vec2 vertex_uv;
out vec4 fragment_color;

// The share of the area around this pixel that lines cover: a Gaussian of standard deviation 3 pixels. Taps lie two
// pixels apart on pixel corners, so linear filtering makes each the mean of four pixels and none is skipped.
float local_ink() {
    float ink = 0.0, total = 0.0;
    for (int y = -3; y <= 3; ++y) for (int x = -3; x <= 3; ++x) {
        vec2 offset = 2.0 * vec2(float(x), float(y));
        // Average both corners about the centre so the kernel stays symmetric.
        float weight = exp(-dot(offset, offset) / 18.0);
        ink += weight * 0.5 * (texture(line_layer, vertex_uv + (offset + 0.5) * line_layer_params.xy).a +
                               texture(line_layer, vertex_uv + (offset - 0.5) * line_layer_params.xy).a);
        total += weight;
    }
    return ink / total;
}

void main() {
    // Pixel centres: linear filtering returns the pixel itself.
    vec4 line = texture(line_layer, vertex_uv);
    if (line.a <= 0.0) discard;
    fragment_color = line * min(1.0, line_layer_params.z / max(local_ink(), 1e-4));
}
