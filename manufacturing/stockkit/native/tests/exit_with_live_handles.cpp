// Regression test: exiting with live StockKit tool, stock (with active worker pool),
// snapshot, preview mesh, rake tool, ring stock (with active worker pool), and ring
// snapshot handles must not crash during static-destruction teardown.
#include "stockkit.h"

#include <cassert>
#include <cstdint>

int main() {
    assert(sk_api_version() == SK_API_VERSION);

    // 1. Live cylindrical tool handle.
    sk_profile_segment segments[2]{};
    segments[0].struct_size = sizeof(sk_profile_segment);
    segments[0].kind = SK_SEGMENT_LINE;
    segments[0].r0 = 0.0;
    segments[0].z0 = 0.0;
    segments[0].r1 = 3.0;
    segments[0].z1 = 0.0;
    segments[1].struct_size = sizeof(sk_profile_segment);
    segments[1].kind = SK_SEGMENT_LINE;
    segments[1].r0 = 3.0;
    segments[1].z0 = 0.0;
    segments[1].r1 = 3.0;
    segments[1].z1 = 15.0;
    sk_tool_handle tool{};
    assert(sk_tool_create(segments, 2, &tool) == SK_OK && tool.id != 0);

    // 2. Live box stock with worker pool + snapshot + preview mesh.
    sk_lattice lattice{};
    lattice.struct_size = sizeof(lattice);
    lattice.axes = SK_AXES_Z;
    lattice.spacing = 1.0;
    lattice.count[0] = 16;
    lattice.count[1] = 16;
    lattice.count[2] = 16;
    lattice.tile_size = 8;

    sk_box box{};
    box.struct_size = sizeof(box);
    box.max[0] = 15.0;
    box.max[1] = 15.0;
    box.max[2] = 10.0;

    sk_stock_handle stock{};
    assert(sk_stock_create_box(&lattice, &box, &stock) == SK_OK && stock.id != 0);
    assert(sk_stock_set_threads(stock, 2) == SK_OK);

    sk_move move{};
    move.struct_size = sizeof(move);
    move.kind = SK_MOVE_LINE;
    move.source = 1;
    move.start[0] = 2.0;
    move.start[1] = 8.0;
    move.start[2] = 7.0;
    move.end[0] = 13.0;
    move.end[1] = 8.0;
    move.end[2] = 7.0;
    sk_move_result move_result{};
    sk_cut_summary summary{};
    summary.struct_size = sizeof(summary);
    assert(sk_stock_cut(stock, tool, &move, 1, &move_result, &summary) == SK_OK && summary.removed > 0.0);

    sk_snapshot_handle snapshot{};
    assert(sk_stock_snapshot(stock, &snapshot) == SK_OK && snapshot.id != 0);

    sk_mesh_handle mesh{};
    assert(sk_stock_mesh(stock, 0, 0, 2, 2, 0, &mesh) == SK_OK && mesh.id != 0);

    // 3. Live rake tool + ring stock with worker pool + ring snapshot.
    const double rake_vertices[12] = {
        0.0, 0.0, 0.0,
        2.0, 0.0, 0.0,
        2.0, 1.0, 0.0,
        0.0, 1.0, 0.0,
    };
    sk_rake_region rake_regions[2]{};
    rake_regions[0].struct_size = sizeof(sk_rake_region);
    rake_regions[0].first = 0;
    rake_regions[0].count = 4;
    rake_regions[0].gash = 0;
    rake_regions[1].struct_size = sizeof(sk_rake_region);
    rake_regions[1].first = 0;
    rake_regions[1].count = 4;
    rake_regions[1].gash = 1;
    sk_rake_tool_handle rake{};
    assert(sk_rake_tool_create(rake_vertices, 12, rake_regions, 2, 2, &rake) == SK_OK && rake.id != 0);

    sk_ring_grid ring_grid{};
    ring_grid.struct_size = sizeof(ring_grid);
    ring_grid.radial_count = 8;
    ring_grid.axial_count = 4;
    ring_grid.radius_min = 1.0;
    ring_grid.radius_max = 3.0;
    ring_grid.z_min = -1.0;
    ring_grid.z_max = 1.0;

    sk_ring_stock_handle ring_stock{};
    assert(sk_ring_stock_create(&ring_grid, &ring_stock) == SK_OK && ring_stock.id != 0);
    assert(sk_ring_stock_set_threads(ring_stock, 2) == SK_OK);

    sk_ring_cut ring_cut{};
    ring_cut.struct_size = sizeof(ring_cut);
    ring_cut.radial_index = 0;
    ring_cut.axial_first = 0;
    ring_cut.axial_count = 4;
    ring_cut.start = 0.25;
    ring_cut.sweep = 0.5;
    ring_cut.gash = 1;
    ring_cut.pass = 1;
    assert(sk_ring_stock_cut_region(ring_stock, &ring_cut, 1) == SK_OK);

    sk_ring_snapshot_handle ring_snapshot{};
    assert(sk_ring_stock_snapshot(ring_stock, &ring_snapshot) == SK_OK && ring_snapshot.id != 0);

    // Intentionally leave all seven handle kinds alive at process exit.
    return 0;
}
