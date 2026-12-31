{{VERSION}}
{{FRAGMENT_PRECISION}}

// Draws the line layer over the shaded scene, limiting how much of any small area lines may cover
// (app/plans/EDGE_DENSITY.md, L2). The layer is premultiplied, so its alpha is each pixel's line coverage.
uniform sampler2D line_layer;
// The coverage of outlines alone.
uniform sampler2D outline_layer;
// xy: one pixel in texture coordinates; z: the largest share of an area lines may cover.
uniform vec4 line_layer_params;
out vec4 fragment_color;

// The shares of the area around this pixel that lines (x) and outlines alone (y) cover: a Gaussian of standard deviation 3
// pixels. Taps lie two pixels apart on pixel corners, so linear filtering makes each the mean of four pixels and none is
// skipped.
vec2 local_ink(vec2 centre) {
    vec2 ink = vec2(0.0);
    float total = 0.0;
    for (int y = -3; y <= 3; ++y) for (int x = -3; x <= 3; ++x) {
        vec2 offset = 2.0 * vec2(float(x), float(y));
        // Average both corners about the centre so the kernel stays symmetric.
        float weight = exp(-dot(offset, offset) / 18.0);
        vec2 ahead = centre + (offset + 0.5) * line_layer_params.xy, behind = centre + (offset - 0.5) * line_layer_params.xy;
        ink += weight * 0.5 * vec2(textureLod(line_layer, ahead, 0.0).a + textureLod(line_layer, behind, 0.0).a,
                                   textureLod(outline_layer, ahead, 0.0).r + textureLod(outline_layer, behind, 0.0).r);
        total += weight;
    }
    return ink / total;
}

void main() {
    // Pixel centres: linear filtering returns the pixel itself.
    // gl_FragCoord and the layer's rows count from the same corner on every backend.
    vec2 uv = gl_FragCoord.xy * line_layer_params.xy;
    vec4 line = texture(line_layer, uv);
    if (line.a <= 0.0) discard;
    vec2 ink = local_ink(uv);
    // Outlines take the limit first; the other lines share what they leave.
    float limit = line_layer_params.z;
    float outline = min(1.0, limit / max(ink.y, 1e-4));
    float other = clamp((limit - outline * ink.y) / max(ink.x - ink.y, 1e-4), 0.0, 1.0);
    float share = min(texture(outline_layer, uv).r / line.a, 1.0);
    fragment_color = line * mix(other, outline, share);
}
