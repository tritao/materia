// The stroke shader uses the four pixels around each projected centre-line
// point. Expand both ends before converting to tiles. Keep longer segments.
struct Tile { uint mask; };
layout(std430, binding=3) readonly buffer Coverage { Tile tiles[]; };

bool tile_hidden(vec4 a, vec4 b, vec2 size, float instance) {
    if (min(a.w, b.w) <= 0.0001) return false;
    vec2 pa = (a.xy / a.w * 0.5 + 0.5) * size;
    vec2 pb = (b.xy / b.w * 0.5 + 0.5) * size;
    ivec2 lo = ivec2(clamp(min(pa, pb) - 2.0, vec2(0), size - 1.0)) / 8;
    ivec2 hi = ivec2(clamp(max(pa, pb) + 2.0, vec2(0), size - 1.0)) / 8;
    if (any(greaterThan(hi - lo, ivec2(1)))) return false;
    int pitch = (int(size.x) + 7) / 8;
    uint mask = tiles[lo.y * pitch + lo.x].mask | tiles[lo.y * pitch + hi.x].mask |
                tiles[hi.y * pitch + lo.x].mask | tiles[hi.y * pitch + hi.x].mask;
    return (mask & (1u << (uint(instance) & 31u))) == 0u;
}
