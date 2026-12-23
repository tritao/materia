// Lookup the exact 24-bit ID written by the current visible-surface pass.
// Bit zero in the first leaf is reserved for background coverage.
struct VisibilityWord { uint bits; };
#ifdef NKSCENE_TILE_TEST
layout(std430,binding=3) readonly buffer Visibility { VisibilityWord words[]; };
#else
layout(std430,binding=6) readonly buffer Visibility { VisibilityWord words[]; };
layout(location=9) in vec4 pick_color;
layout(binding=4) uniform visibility_params { vec4 visibility_config; };
#endif

bool absent(uint id, uint tiles) {
    if (tiles == 0u || id == 0u) return false;
    uint root = tiles + 33u * (id >> 10u);
    uint leaf = (id >> 5u) & 31u;
    return (words[root].bits & (1u << leaf)) == 0u ||
           (words[root+1u+leaf].bits & (1u << (id & 31u))) == 0u;
}

#ifdef NKSCENE_TILE_TEST
bool tile_hidden(vec4 a, vec4 b, vec2 size, float instance) {
    uint pitch = (uint(size.x)+7u)/8u;
    uint tiles = pitch * ((uint(size.y)+7u)/8u);
    if (!absent(uint(instance), tiles)) return false;
    if ((words[tiles+1u].bits & 1u) == 0u) return true;
    if (min(a.w,b.w) <= 0.0001) return false;
    vec2 p = (a.xy/a.w*.5+.5)*size, q = (b.xy/b.w*.5+.5)*size;
    uvec2 lo = uvec2(clamp(min(p,q)-4.0,vec2(0),size-1.0))/8u;
    uvec2 hi = uvec2(clamp(max(p,q)+4.0,vec2(0),size-1.0))/8u;
    if (any(greaterThan(hi-lo,uvec2(3)))) return false;
    for (uint y=lo.y; y<=hi.y; ++y)
        for (uint x=lo.x; x<=hi.x; ++x)
            if (words[y*pitch+x].bits != 0u) return false;
    return true;
}
#else
bool surface_hidden() {
    uvec3 rgb = uvec3(pick_color.rgb*255.0+0.5);
    return absent(rgb.r | (rgb.g<<8u) | (rgb.b<<16u), uint(visibility_config.x));
}
#endif
