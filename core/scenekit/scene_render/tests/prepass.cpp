#include "../bench/prepass.hpp"

int main() {
    using namespace nkscene;
    bench::Prepass map;
    map.width = map.height = 64;
    map.pitch = map.rows = 8;
    map.depth.assign(64, 1);
    const auto identity = RenderPlan{}.view_projection();
    const Bounds box{{-.7f, -.7f, .5f}, {-.6f, -.6f, .55f}, true};
    const auto hidden = [&](const Bounds &b) { return map.hidden(identity, identity, b); };
    if (hidden(box)) return 1;

    // Reverse winding does not provide coverage.
    map.raster({0,0,0}, {0,64,0}, {64,0,0});
    if (map.covered) return 2;
    map.raster({0,0,0}, {64,0,0}, {0,64,0});
    if (!hidden(box)) return 3;

    auto tied = box;
    tied.minimum[2] = 0;
    if (hidden(tied)) return 4;
    auto crossing = box;
    crossing.maximum[2] = 1.01f;
    if (hidden(crossing)) return 5;

    // A tile straddling a diagonal needs one triangle covering it entirely.
    auto gap = box;
    gap.maximum[0] = gap.maximum[1] = 0;
    if (hidden(gap)) return 6;
    map.raster({64,64,0}, {0,64,0}, {64,0,0});
    if (hidden(gap)) return 7;
    map.depth[9] = 1;
    if (hidden(box)) return 8;
    return 0;
}
