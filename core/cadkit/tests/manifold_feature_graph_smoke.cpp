#include "cadkit.h"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <limits>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;

bool near(double actual, double expected, double tol) {
    return std::abs(actual - expected) <= tol;
}

bool rel_near(double actual, double expected, double rel_tol) {
    const double scale = std::max(1.0, std::abs(expected));
    return std::abs(actual - expected) <= rel_tol * scale;
}

cad_feature_op make_op(std::uint32_t opcode) {
    cad_feature_op op{};
    op.opcode = opcode;
    op.target = CAD_FEATURE_OP_NO_INPUT;
    op.tool = CAD_FEATURE_OP_NO_INPUT;
    return op;
}

std::vector<cad_feature_profile_loop> make_loops(
    const std::vector<std::uint32_t>& counts,
    const std::vector<double>& z = {}) {
    std::vector<cad_feature_profile_loop> out;
    out.reserve(counts.size());
    for (std::size_t i = 0; i < counts.size(); ++i) {
        out.push_back({counts[i], 0u, i < z.size() ? z[i] : 0.0});
    }
    return out;
}

void assert_zero_handles() {
    cad_resource_counts counts{};
    assert(cad_resource_counts_get(&counts) == CAD_OK);
    assert(counts.shape_count == 0);
    assert(counts.mesh_count == 0);
    assert(counts.operation_count == 0);
    assert(counts.manifold_cache_count == 0);
}

void validate_mesh_buffers(cad_mesh mesh, const cad_feature_mesh_summary& summary) {
    assert(mesh != 0);
    assert(summary.watertight == 1u);
    assert(summary.triangle_count > 0u);
    assert(std::isfinite(summary.volume) && summary.volume > 0.0);

    std::uint32_t vcount = 0;
    std::uint32_t icount = 0;
    assert(cad_mesh_vertex_count(mesh, &vcount) == CAD_OK);
    assert(cad_mesh_index_count(mesh, &icount) == CAD_OK);
    assert(vcount > 0u);
    assert(icount == summary.triangle_count * 3u);

    std::vector<cad_vec3> verts(vcount);
    std::vector<cad_vec3> norms(vcount);
    std::vector<std::uint32_t> indices(icount);
    assert(cad_mesh_copy_vertices(mesh, verts.data(), vcount) == CAD_OK);
    assert(cad_mesh_copy_normals(mesh, norms.data(), vcount) == CAD_OK);
    assert(cad_mesh_copy_indices(mesh, indices.data(), icount) == CAD_OK);

    // Also validate bulk byte-copy ABI used by Haxeon bindings.
    std::uint32_t vbytes = 0;
    assert(cad_mesh_copy_vertices_bytes(mesh, nullptr, &vbytes) == CAD_ERROR_BUFFER_TOO_SMALL);
    assert(vbytes == vcount * sizeof(cad_vec3));
    std::uint32_t ibytes = 0;
    assert(cad_mesh_copy_indices_bytes(mesh, nullptr, &ibytes) == CAD_ERROR_BUFFER_TOO_SMALL);
    assert(ibytes == icount * sizeof(std::uint32_t));

    for (std::uint32_t i = 0; i < vcount; ++i) {
        const auto& v = verts[i];
        const auto& n = norms[i];
        assert(std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z));
        assert(v.x >= summary.bounds.min.x - 1e-4 && v.x <= summary.bounds.max.x + 1e-4);
        assert(v.y >= summary.bounds.min.y - 1e-4 && v.y <= summary.bounds.max.y + 1e-4);
        assert(v.z >= summary.bounds.min.z - 1e-4 && v.z <= summary.bounds.max.z + 1e-4);

        const double nlen = std::sqrt(n.x * n.x + n.y * n.y + n.z * n.z);
        assert(std::isfinite(nlen) && near(nlen, 1.0, 1e-4));
    }
    for (std::uint32_t i = 0; i < icount; ++i) {
        assert(indices[i] < vcount);
    }
}

void assert_parity_with_occt_profiles(
    const std::vector<cad_feature_op>& ops,
    const std::vector<double>& profile_xy,
    const std::vector<std::uint32_t>& profile_loop_counts,
    std::int32_t output_op_index,
    double bounds_tol,
    double vol_rel_tol,
    std::uint32_t circular_segments = 0u,
    const std::vector<double>& profile_loop_z = {},
    const std::vector<double>& path_xyz = {}) {
    assert_zero_handles();
    const auto profile_loops = make_loops(profile_loop_counts, profile_loop_z);

    // 1. Run Manifold backend first and confirm zero OCCT shapes allocated.
    cad_mesh mesh = 0;
    cad_feature_mesh_summary summary{};
    assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        profile_xy.empty() ? nullptr : profile_xy.data(),
        static_cast<std::uint32_t>(profile_xy.size()),
        profile_loops.empty() ? nullptr : profile_loops.data(),
        static_cast<std::uint32_t>(profile_loops.size()),
        path_xyz.empty() ? nullptr : path_xyz.data(),
        static_cast<std::uint32_t>(path_xyz.size()),
        output_op_index,
        CAD_FEATURE_GRAPH_FLAG_NONE,
        circular_segments,
        &mesh,
        &summary) == CAD_OK);

    cad_resource_counts during{};
    assert(cad_resource_counts_get(&during) == CAD_OK);
    assert(during.shape_count == 0);
    assert(during.mesh_count == 1);
    assert(during.operation_count == 0);

    validate_mesh_buffers(mesh, summary);
    cad_mesh_destroy(mesh);

    // 2. Run OCCT backend on the exact same op & profile buffers.
    cad_shape shape = 0;
    assert(cad_feature_graph_execute_with_profiles(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        profile_xy.empty() ? nullptr : profile_xy.data(),
        static_cast<std::uint32_t>(profile_xy.size()),
        profile_loops.empty() ? nullptr : profile_loops.data(),
        static_cast<std::uint32_t>(profile_loops.size()),
        path_xyz.empty() ? nullptr : path_xyz.data(),
        static_cast<std::uint32_t>(path_xyz.size()),
        "",
        output_op_index,
        CAD_FEATURE_GRAPH_FLAG_UNNAMED,
        &shape) == CAD_OK);

    cad_bounds occt_bounds{};
    double occt_vol = 0.0;
    assert(cad_shape_bounds(shape, &occt_bounds) == CAD_OK);
    assert(cad_shape_volume(shape, &occt_vol) == CAD_OK);
    cad_shape_destroy(shape);

    assert(near(summary.bounds.min.x, occt_bounds.min.x, bounds_tol));
    assert(near(summary.bounds.min.y, occt_bounds.min.y, bounds_tol));
    assert(near(summary.bounds.min.z, occt_bounds.min.z, bounds_tol));
    assert(near(summary.bounds.max.x, occt_bounds.max.x, bounds_tol));
    assert(near(summary.bounds.max.y, occt_bounds.max.y, bounds_tol));
    assert(near(summary.bounds.max.z, occt_bounds.max.z, bounds_tol));
    if (!rel_near(summary.volume, occt_vol, vol_rel_tol)) {
        std::cerr << "Volume mismatch: manifold=" << summary.volume
                  << " occt=" << occt_vol
                  << " rel_err=" << (std::abs(summary.volume - occt_vol) / std::max(1.0, std::abs(occt_vol)))
                  << " tol=" << vol_rel_tol << "\n";
    }
    assert(rel_near(summary.volume, occt_vol, vol_rel_tol));

    assert_zero_handles();
}

void assert_parity_with_occt(
    const std::vector<cad_feature_op>& ops,
    std::int32_t output_op_index,
    double bounds_tol,
    double vol_rel_tol,
    std::uint32_t circular_segments = 0u) {
    assert_parity_with_occt_profiles(ops, {}, {}, output_op_index, bounds_tol, vol_rel_tol, circular_segments);
}

void test_box_csg_exact_parity() {
    // Box + Fuse + Cut + Common + Translate + Transform: exact planar geometry (< 1e-4 mm & < 1e-4 vol).
    {
        std::vector<cad_feature_op> ops;
        auto b0 = make_op(CAD_FEATURE_OP_BOX);
        b0.a = {-20.0, -10.0, 0.0};
        b0.b = {40.0, 20.0, 12.0};
        ops.push_back(b0);

        auto b1 = make_op(CAD_FEATURE_OP_BOX);
        b1.a = {10.0, -5.0, 0.0};
        b1.b = {20.0, 10.0, 20.0};
        ops.push_back(b1);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        ops.push_back(fused);

        auto pocket = make_op(CAD_FEATURE_OP_BOX);
        pocket.a = {-10.0, -5.0, 4.0};
        pocket.b = {16.0, 10.0, 12.0};
        ops.push_back(pocket);

        auto cut = make_op(CAD_FEATURE_OP_CUT);
        cut.target = 2;
        cut.tool = 3;
        ops.push_back(cut);

        auto moved = make_op(CAD_FEATURE_OP_TRANSLATE);
        moved.target = 4;
        moved.a = {15.0, -7.5, 3.25};
        ops.push_back(moved);

        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);
    }

    // Common + rigid 90-degree Transform
    {
        std::vector<cad_feature_op> ops;
        auto a = make_op(CAD_FEATURE_OP_BOX);
        a.a = {0.0, 0.0, 0.0};
        a.b = {20.0, 30.0, 10.0};
        ops.push_back(a);

        auto b = make_op(CAD_FEATURE_OP_BOX);
        b.a = {10.0, 5.0, 0.0};
        b.b = {20.0, 20.0, 15.0};
        ops.push_back(b);

        auto common = make_op(CAD_FEATURE_OP_COMMON);
        common.target = 0;
        common.tool = 1;
        ops.push_back(common);

        auto xform = make_op(CAD_FEATURE_OP_TRANSFORM);
        xform.target = 2;
        xform.a = {100.0, -25.0, 10.0};
        xform.b = {0.0, 1.0, 0.0};
        xform.c = {0.0, 0.0, 1.0};
        ops.push_back(xform);

        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);
    }

    // Arbitrary non-cardinal rigid Transform (45-deg around Z)
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {-5.0, -10.0, 0.0};
        box.b = {10.0, 20.0, 8.0};
        ops.push_back(box);

        auto xform = make_op(CAD_FEATURE_OP_TRANSFORM);
        xform.target = 0;
        xform.a = {12.0, 34.0, -5.0};
        xform.b = {1.0, 1.0, 0.0};
        xform.c = {0.0, 0.0, 1.0};
        ops.push_back(xform);

        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);
    }
}

void test_curved_ops_parity() {
    // Box + Cylinder boss + Fuse + Hole + Box notch + Cut
    {
        std::vector<cad_feature_op> ops;
        auto body = make_op(CAD_FEATURE_OP_BOX);
        body.a = {-20.0, -20.0, 0.0};
        body.b = {40.0, 40.0, 10.0};
        ops.push_back(body);

        auto boss = make_op(CAD_FEATURE_OP_CYLINDER);
        boss.a = {0.0, 0.0, 0.0};
        boss.b = {0.0, 0.0, 1.0};
        boss.p0 = 10.0;
        boss.p1 = 22.0;
        boss.p2 = 12.0;
        ops.push_back(boss);

        auto joined = make_op(CAD_FEATURE_OP_FUSE);
        joined.target = 0;
        joined.tool = 1;
        ops.push_back(joined);

        auto bore = make_op(CAD_FEATURE_OP_HOLE);
        bore.target = 2;
        bore.a = {0.0, 0.0, 0.0};
        bore.b = {0.0, 0.0, 1.0};
        bore.p0 = -100.0;
        bore.p1 = 100.0;
        bore.p2 = 5.0;
        ops.push_back(bore);

        auto notch = make_op(CAD_FEATURE_OP_BOX);
        notch.a = {15.0, -5.0, 0.0};
        notch.b = {10.0, 10.0, 10.0};
        ops.push_back(notch);

        auto final_cut = make_op(CAD_FEATURE_OP_CUT);
        final_cut.target = 3;
        final_cut.tool = 4;
        ops.push_back(final_cut);

        assert_parity_with_occt(ops, -1, 0.1, 0.01);
    }

    // Horizontal & angled cylinders + horizontal hole
    {
        std::vector<cad_feature_op> ops;
        auto block = make_op(CAD_FEATURE_OP_BOX);
        block.a = {-15.0, -15.0, -15.0};
        block.b = {30.0, 30.0, 30.0};
        ops.push_back(block);

        auto x_hole = make_op(CAD_FEATURE_OP_HOLE);
        x_hole.target = 0;
        x_hole.a = {0.0, 0.0, 0.0};
        x_hole.b = {1.0, 0.0, 0.0};
        x_hole.p0 = -20.0;
        x_hole.p1 = 20.0;
        x_hole.p2 = 6.0;
        ops.push_back(x_hole);

        auto y_pin = make_op(CAD_FEATURE_OP_CYLINDER);
        y_pin.a = {0.0, 0.0, 0.0};
        y_pin.b = {0.0, 1.0, 0.0};
        y_pin.p0 = 15.0;
        y_pin.p1 = 35.0;
        y_pin.p2 = 5.0;
        ops.push_back(y_pin);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 1;
        fused.tool = 2;
        ops.push_back(fused);

        assert_parity_with_occt(ops, -1, 0.1, 0.01);
    }

    // Sphere & explicit output_op_index + multi-unconsumed compound/union
    {
        std::vector<cad_feature_op> ops;
        auto sph = make_op(CAD_FEATURE_OP_SPHERE);
        sph.a = {4.0, -3.0, 8.0};
        sph.p0 = 10.0;
        ops.push_back(sph);
        assert_parity_with_occt(ops, -1, 0.1, 0.01);

        // Multi-unconsumed solids (like a motor flange + body + shaft)
        std::vector<cad_feature_op> motor;
        auto flange = make_op(CAD_FEATURE_OP_BOX);
        flange.a = {-30.0, -30.0, -6.0};
        flange.b = {60.0, 60.0, 6.0};
        motor.push_back(flange);

        auto body = make_op(CAD_FEATURE_OP_BOX);
        body.a = {-30.0, -30.0, -86.0};
        body.b = {60.0, 60.0, 80.0};
        motor.push_back(body);

        auto shaft = make_op(CAD_FEATURE_OP_CYLINDER);
        shaft.a = {0.0, 0.0, 0.0};
        shaft.b = {0.0, 0.0, 1.0};
        shaft.p0 = 0.0;
        shaft.p1 = 30.0;
        shaft.p2 = 7.0;
        motor.push_back(shaft);

        assert_parity_with_occt(motor, -1, 0.1, 0.01);
        // Also test explicit output_op_index = 0 (only flange)
        assert_parity_with_occt(motor, 0, 1e-4, 1e-4);
    }
}

void test_brep_ops_skipped_and_strict_mode() {
    std::vector<cad_feature_op> ops;
    auto box = make_op(CAD_FEATURE_OP_BOX);
    box.a = {0.0, 0.0, 0.0};
    box.b = {20.0, 30.0, 10.0};
    ops.push_back(box);

    auto fillet = make_op(CAD_FEATURE_OP_FILLET);
    fillet.target = 0;
    fillet.p0 = 1.5;
    ops.push_back(fillet);

    auto chamfer = make_op(CAD_FEATURE_OP_CHAMFER);
    chamfer.target = 1;
    chamfer.p0 = 0.5;
    ops.push_back(chamfer);

    // 1. The fillet rounds every edge, which leaves the chamfer nothing to work on: it is counted as skipped.
    cad_mesh mesh = 0;
    cad_feature_mesh_summary summary{};
    assert(cad_feature_graph_execute_manifold_mesh(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        -1,
        CAD_FEATURE_GRAPH_FLAG_NONE,
        0u,
        &mesh,
        &summary) == CAD_OK);
    validate_mesh_buffers(mesh, summary);
    assert(summary.skipped_brep_ops == 1u);
    // Rounded box: core, 6 slabs, 12 quarter cylinders, 8 sphere octants.
    const double r = 1.5;
    const double x = 20.0 - 2.0 * r;
    const double y = 30.0 - 2.0 * r;
    const double z = 10.0 - 2.0 * r;
    const double rounded = x * y * z + 2.0 * r * (x * y + y * z + z * x) + kPi * r * r * (x + y + z) +
        4.0 / 3.0 * kPi * r * r * r;
    assert(rel_near(summary.volume, rounded, 5e-4));
    cad_mesh_destroy(mesh);

    // 2. Strict mode: fails cleanly with CAD_ERROR_UNSUPPORTED.
    mesh = 0;
    summary = {};
    const cad_result strict_res = cad_feature_graph_execute_manifold_mesh(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        -1,
        CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS,
        0u,
        &mesh,
        &summary);
    assert(strict_res == CAD_ERROR_UNSUPPORTED);
    assert(mesh == 0);
    assert(std::string(cad_last_error()).find("chamfer") != std::string::npos);

    assert_zero_handles();
}

void test_error_paths_and_concurrency() {
    cad_mesh mesh = 0;
    cad_feature_mesh_summary summary{};

    // Empty op list
    assert(cad_feature_graph_execute_manifold_mesh(
        nullptr, 0, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
    assert(mesh == 0);

    // Invalid circular_segments
    auto box = make_op(CAD_FEATURE_OP_BOX);
    box.b = {10.0, 10.0, 10.0};
    assert(cad_feature_graph_execute_manifold_mesh(
        &box, 1, -1, 0, 2u, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
    assert(mesh == 0);
    assert(cad_feature_graph_execute_manifold_mesh(
        &box, 1, -1, 0, 5000u, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
    assert(mesh == 0);

    // Empty solid cut
    std::vector<cad_feature_op> empty_cut;
    auto small = make_op(CAD_FEATURE_OP_BOX);
    small.b = {10.0, 10.0, 10.0};
    empty_cut.push_back(small);
    auto big = make_op(CAD_FEATURE_OP_BOX);
    big.a = {-5.0, -5.0, -5.0};
    big.b = {20.0, 20.0, 20.0};
    empty_cut.push_back(big);
    auto cut = make_op(CAD_FEATURE_OP_CUT);
    cut.target = 0;
    cut.tool = 1;
    empty_cut.push_back(cut);
    assert(cad_feature_graph_execute_manifold_mesh(
        empty_cut.data(), static_cast<std::uint32_t>(empty_cut.size()), -1, 0, 0, &mesh, &summary) ==
        CAD_ERROR_OPERATION_FAILED);
    assert(mesh == 0);

    // Null out_summary is allowed
    assert(cad_feature_graph_execute_manifold_mesh(
        &box, 1, -1, 0, 0, &mesh, nullptr) == CAD_OK);
    assert(mesh != 0);
    cad_mesh_destroy(mesh);

    // Unused target/tool fields on primitive or unary ops must be ignored (no OOB ref_count write).
    {
        std::vector<cad_feature_op> unused_fields_ops;
        cad_feature_op b{};
        b.opcode = CAD_FEATURE_OP_BOX;
        b.target = 9999;
        b.tool = 9999;
        b.b = {20.0, 20.0, 10.0};
        unused_fields_ops.push_back(b);

        cad_feature_op h{};
        h.opcode = CAD_FEATURE_OP_HOLE;
        h.target = 0;
        h.tool = 9999;
        h.a = {10.0, 10.0, 0.0};
        h.b = {0.0, 0.0, 1.0};
        h.p0 = -5.0;
        h.p1 = 15.0;
        h.p2 = 3.0;
        unused_fields_ops.push_back(h);

        mesh = 0;
        summary = {};
        assert(cad_feature_graph_execute_manifold_mesh(
            unused_fields_ops.data(),
            static_cast<std::uint32_t>(unused_fields_ops.size()),
            -1,
            0,
            32u,
            &mesh,
            &summary) == CAD_OK);
        validate_mesh_buffers(mesh, summary);
        cad_mesh_destroy(mesh);
    }

    // Concurrent multi-threaded execution
    constexpr int kThreads = 4;
    constexpr int kIterations = 4;
    std::vector<std::thread> workers;
    workers.reserve(kThreads);
    for (int t = 0; t < kThreads; ++t) {
        workers.emplace_back([t]() {
            for (int iter = 0; iter < kIterations; ++iter) {
                std::vector<cad_feature_op> ops;
                auto base = make_op(CAD_FEATURE_OP_BOX);
                base.a = {static_cast<double>(t * 10), 0.0, 0.0};
                base.b = {20.0, 20.0, 10.0};
                ops.push_back(base);

                auto hole = make_op(CAD_FEATURE_OP_HOLE);
                hole.target = 0;
                hole.a = {static_cast<double>(t * 10) + 10.0, 10.0, 0.0};
                hole.b = {0.0, 0.0, 1.0};
                hole.p0 = -10.0;
                hole.p1 = 20.0;
                hole.p2 = 3.0;
                ops.push_back(hole);

                cad_mesh m = 0;
                cad_feature_mesh_summary s{};
                assert(cad_feature_graph_execute_manifold_mesh(
                    ops.data(), static_cast<std::uint32_t>(ops.size()), -1, 0, 32u, &m, &s) == CAD_OK);
                validate_mesh_buffers(m, s);
                assert(rel_near(s.volume, 4000.0 - kPi * 9.0 * 10.0, 0.01));
                cad_mesh_destroy(m);
            }
        });
    }
    for (auto& w : workers) {
        w.join();
    }

    assert_zero_handles();
}

std::vector<cad_feature_op> build_multi_hole_plate_fixture() {
    // 200x140x15mm adapter plate with central bore, 16 perimeter mounting holes,
    // 4 counterbored holes, a raised cylindrical boss, and 2 edge relief notches.
    std::vector<cad_feature_op> ops;
    auto plate = make_op(CAD_FEATURE_OP_BOX);
    plate.a = {-100.0, -70.0, 0.0};
    plate.b = {200.0, 140.0, 15.0};
    ops.push_back(plate);

    auto boss = make_op(CAD_FEATURE_OP_CYLINDER);
    boss.a = {0.0, 0.0, 0.0};
    boss.b = {0.0, 0.0, 1.0};
    boss.p0 = 15.0;
    boss.p1 = 27.0;
    boss.p2 = 28.0;
    ops.push_back(boss);

    auto joined = make_op(CAD_FEATURE_OP_FUSE);
    joined.target = 0;
    joined.tool = 1;
    ops.push_back(joined);

    std::int32_t cur = 2;

    // Central through bore
    auto center_bore = make_op(CAD_FEATURE_OP_HOLE);
    center_bore.target = cur;
    center_bore.a = {0.0, 0.0, 0.0};
    center_bore.b = {0.0, 0.0, 1.0};
    center_bore.p0 = -10.0;
    center_bore.p1 = 40.0;
    center_bore.p2 = 16.0;
    ops.push_back(center_bore);
    cur = static_cast<std::int32_t>(ops.size()) - 1;

    // 4x4 grid of mounting holes (16 holes)
    const double xs[4] = {-80.0, -45.0, 45.0, 80.0};
    const double ys[4] = {-52.0, -22.0, 22.0, 52.0};
    for (double x : xs) {
        for (double y : ys) {
            auto h = make_op(CAD_FEATURE_OP_HOLE);
            h.target = cur;
            h.a = {x, y, 0.0};
            h.b = {0.0, 0.0, 1.0};
            h.p0 = -5.0;
            h.p1 = 25.0;
            h.p2 = 3.2;
            ops.push_back(h);
            cur = static_cast<std::int32_t>(ops.size()) - 1;
        }
    }

    // 4 counterbored dowel holes
    const double cxs[2] = {-62.0, 62.0};
    const double cys[2] = {-36.0, 36.0};
    for (double x : cxs) {
        for (double y : cys) {
            auto thru = make_op(CAD_FEATURE_OP_HOLE);
            thru.target = cur;
            thru.a = {x, y, 0.0};
            thru.b = {0.0, 0.0, 1.0};
            thru.p0 = -5.0;
            thru.p1 = 25.0;
            thru.p2 = 4.0;
            ops.push_back(thru);
            cur = static_cast<std::int32_t>(ops.size()) - 1;

            auto cb = make_op(CAD_FEATURE_OP_HOLE);
            cb.target = cur;
            cb.a = {x, y, 0.0};
            cb.b = {0.0, 0.0, 1.0};
            cb.p0 = 9.0;
            cb.p1 = 20.0;
            cb.p2 = 7.0;
            ops.push_back(cb);
            cur = static_cast<std::int32_t>(ops.size()) - 1;
        }
    }

    // 2 side relief notches
    for (double sx : {-105.0, 90.0}) {
        auto notch = make_op(CAD_FEATURE_OP_BOX);
        notch.a = {sx, -12.0, -2.0};
        notch.b = {15.0, 24.0, 19.0};
        const std::int32_t notch_idx = static_cast<std::int32_t>(ops.size());
        ops.push_back(notch);

        auto cut = make_op(CAD_FEATURE_OP_CUT);
        cut.target = cur;
        cut.tool = notch_idx;
        ops.push_back(cut);
        cur = static_cast<std::int32_t>(ops.size()) - 1;
    }

    return ops;
}

void benchmark_occt_vs_manifold() {
    const auto ops = build_multi_hole_plate_fixture();
    const auto op_count = static_cast<std::uint32_t>(ops.size());

    // Parity check on the full multi-hole fixture first
    assert_parity_with_occt(ops, -1, 0.1, 0.01, 48u);

    using Clock = std::chrono::steady_clock;
    const cad_mesh_options mesh_opts{0.2, 0.5};

    // Time OCCT (execute + tessellate)
    const auto t0 = Clock::now();
    cad_shape occt_shape = 0;
    assert(cad_feature_graph_execute(
        ops.data(), op_count, "", -1, CAD_FEATURE_GRAPH_FLAG_UNNAMED, &occt_shape) == CAD_OK);
    cad_mesh occt_mesh = 0;
    assert(cad_shape_tessellate(occt_shape, &mesh_opts, &occt_mesh) == CAD_OK);
    std::uint32_t occt_indices = 0;
    assert(cad_mesh_index_count(occt_mesh, &occt_indices) == CAD_OK);
    cad_mesh_destroy(occt_mesh);
    cad_shape_destroy(occt_shape);
    const auto t1 = Clock::now();

    // Time Manifold (execute + shaded mesh extraction)
    const auto t2 = Clock::now();
    cad_mesh manifold_mesh = 0;
    cad_feature_mesh_summary summary{};
    assert(cad_feature_graph_execute_manifold_mesh(
        ops.data(), op_count, -1, CAD_FEATURE_GRAPH_FLAG_NONE, 48u, &manifold_mesh, &summary) == CAD_OK);
    cad_mesh_destroy(manifold_mesh);
    const auto t3 = Clock::now();

    const double occt_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
    const double manifold_ms = std::chrono::duration<double, std::milli>(t3 - t2).count();
    const double speedup = (manifold_ms > 1e-6) ? (occt_ms / manifold_ms) : 0.0;

    std::cout << std::fixed << std::setprecision(2)
              << "FeatureGraph multi-hole plate (" << op_count << " ops): "
              << "OCCT=" << occt_ms << " ms (" << (occt_indices / 3u) << " tris) vs "
              << "Manifold=" << manifold_ms << " ms (" << summary.triangle_count << " tris), "
              << "speedup=" << speedup << "x\n";

    assert_zero_handles();
}

void test_extrude_and_revolve_parity() {
    // 1. Extruded L-bracket gusset with rectangular & octagonal cutout holes (exact < 1e-4 mm & < 1e-4 vol!)
    {
        std::vector<double> xy = {
            // Outer L-bracket CCW (6 verts)
            0.0, 0.0,
            80.0, 0.0,
            80.0, 30.0,
            35.0, 30.0,
            35.0, 70.0,
            0.0, 70.0,
            // Hole 1: rectangular cutout CW
            6.0, 6.0,
            6.0, 22.0,
            26.0, 22.0,
            26.0, 6.0
        };
        // Hole 2: 16-sided circular weight-relief hole centered at (17.5, 48) with r=8
        const int hole_segs = 16;
        for (int k = 0; k < hole_segs; ++k) {
            const double ang = -2.0 * kPi * static_cast<double>(k) / static_cast<double>(hole_segs);
            xy.push_back(17.5 + 8.0 * std::cos(ang));
            xy.push_back(48.0 + 8.0 * std::sin(ang));
        }
        std::vector<std::uint32_t> loop_counts = {6u, 4u, static_cast<std::uint32_t>(hole_segs)};

        std::vector<cad_feature_op> ops;
        auto gusset = make_op(CAD_FEATURE_OP_EXTRUDE);
        gusset.a = {-10.0, 5.0, 12.0};
        gusset.b = {1.0, 0.0, 0.0};
        gusset.c = {0.0, 0.0, 1.0};
        gusset.p0 = 12.0;
        gusset.profile_loop_offset = 0u;
        gusset.profile_loop_count = 3u;
        ops.push_back(gusset);

        // Exact polygonal parity on pure extrude with 2 holes: < 1e-4 mm and < 1e-4 volume!
        assert_parity_with_occt_profiles(ops, xy, loop_counts, -1, 1e-4, 1e-4);

        // Also test negative height & rotated 3D frame (45 deg around Z, extruded along tilted frame)
        gusset.b = {0.0, 1.0, 0.0};
        gusset.c = {1.0, 0.0, 0.0};
        gusset.p0 = -12.0;
        ops[0] = gusset;
        assert_parity_with_occt_profiles(ops, xy, loop_counts, -1, 1e-4, 1e-4);

        // Add cylindrical bolt hole subtraction on top of extruded gusset
        gusset.a = {0.0, 0.0, 0.0};
        gusset.b = {1.0, 0.0, 0.0};
        gusset.c = {0.0, 0.0, 1.0};
        gusset.p0 = 12.0;
        ops[0] = gusset;
        auto bolt = make_op(CAD_FEATURE_OP_HOLE);
        bolt.target = 0;
        bolt.a = {60.0, 15.0, 0.0};
        bolt.b = {0.0, 0.0, 1.0};
        bolt.p0 = -5.0;
        bolt.p1 = 20.0;
        bolt.p2 = 4.0;
        ops.push_back(bolt);
        assert_parity_with_occt_profiles(ops, xy, loop_counts, -1, 0.1, 0.01);
    }

    // 2. Revolved stepped shaft (touching r == 0 axis) + axial bore cut (360 deg)
    {
        std::vector<double> xy = {
            0.0, 0.0,
            24.0, 0.0,
            24.0, 8.0,
            15.0, 8.0,
            15.0, 26.0,
            10.0, 26.0,
            10.0, 48.0,
            0.0, 48.0
        };
        std::vector<std::uint32_t> counts = {8u};

        std::vector<cad_feature_op> ops;
        auto shaft = make_op(CAD_FEATURE_OP_REVOLVE);
        shaft.a = {5.0, -3.0, 2.0};
        shaft.b = {0.0, 0.0, 1.0};
        shaft.p0 = 360.0;
        shaft.profile_loop_offset = 0u;
        shaft.profile_loop_count = 1u;
        ops.push_back(shaft);

        auto bore = make_op(CAD_FEATURE_OP_HOLE);
        bore.target = 0;
        bore.a = {5.0, -3.0, 2.0};
        bore.b = {0.0, 0.0, 1.0};
        bore.p0 = -5.0;
        bore.p1 = 55.0;
        bore.p2 = 4.0;
        ops.push_back(bore);

        assert_parity_with_occt_profiles(ops, xy, counts, -1, 0.1, 0.01, 64u);
    }

    // 3. Revolved flanged motor pulley (hollow r > 0) at 360 deg, 180 deg, and 270 deg + X-axis revolve!
    {
        std::vector<double> pulley_xy = {
            6.0, 0.0,
            22.0, 0.0,
            22.0, 3.0,
            17.0, 3.0,
            17.0, 15.0,
            22.0, 15.0,
            22.0, 18.0,
            6.0, 18.0
        };
        std::vector<std::uint32_t> counts = {8u};

        for (double deg : {360.0, 180.0, 270.0}) {
            auto rev = make_op(CAD_FEATURE_OP_REVOLVE);
            rev.a = {0.0, 0.0, 0.0};
            rev.b = {0.0, 0.0, 1.0};
            rev.c = {1.0, 0.0, 0.0};
            rev.p0 = deg;
            rev.profile_loop_offset = 0u;
            rev.profile_loop_count = 1u;
            assert_parity_with_occt_profiles({rev}, pulley_xy, counts, -1, 0.15, 0.01, 64u);
        }

        // Non-Z axis (revolve around +X axis, meridian radial direction +Z, 180 deg)
        auto x_rev = make_op(CAD_FEATURE_OP_REVOLVE);
        x_rev.a = {10.0, 20.0, -5.0};
        x_rev.b = {1.0, 0.0, 0.0};
        x_rev.c = {0.0, 0.0, 1.0};
        x_rev.p0 = 180.0;
        x_rev.profile_loop_offset = 0u;
        x_rev.profile_loop_count = 1u;
        assert_parity_with_occt_profiles({x_rev}, pulley_xy, counts, -1, 0.15, 0.01, 64u);
    }

    // 4. Invalid profile diagnostics on Manifold path -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary{};
        std::vector<double> bad_xy = {-2.0, 0.0, 10.0, 0.0, 10.0, 10.0, -2.0, 10.0};
        const auto counts = make_loops({4u});
        auto rev = make_op(CAD_FEATURE_OP_REVOLVE);
        rev.b = {0.0, 0.0, 1.0};
        rev.p0 = 360.0;
        rev.profile_loop_offset = 0u;
        rev.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
            &rev, 1u, bad_xy.data(), 8u, counts.data(), 1u, nullptr, 0u, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);
        assert(std::strlen(cad_last_error()) > 0);
    }

    assert_zero_handles();
}

void test_linear_and_circular_patterns_parity() {
    // 1. Linear pattern of 5 mounting ribs fused onto a 140x60x8 base plate (exact planar parity < 1e-4!)
    {
        std::vector<cad_feature_op> ops;
        auto plate = make_op(CAD_FEATURE_OP_BOX);
        plate.a = {-70.0, -30.0, 0.0};
        plate.b = {140.0, 60.0, 8.0};
        ops.push_back(plate);

        auto rib = make_op(CAD_FEATURE_OP_BOX);
        rib.a = {-52.5, -22.0, 8.0};
        rib.b = {5.0, 44.0, 12.0};
        ops.push_back(rib);

        auto ribs = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        ribs.target = 1;
        ribs.a = {25.0, 0.0, 0.0};
        ribs.p0 = 5.0;
        ribs.p1 = 1.0;
        ops.push_back(ribs);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 2;
        ops.push_back(fused);

        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);
    }

    // 2. 2D linear grid pattern (3x2 standoffs) + overlapping linear pattern
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.a = {-50.0, -35.0, 0.0};
        base.b = {100.0, 70.0, 6.0};
        ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_BOX);
        boss.a = {-4.0, -4.0, 6.0};
        boss.b = {8.0, 8.0, 10.0};
        ops.push_back(boss);

        auto grid = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        grid.target = 1;
        grid.a = {32.0, 0.0, 0.0};
        grid.b = {0.0, 36.0, 0.0};
        grid.c = {-32.0, -18.0, 0.0};
        grid.p0 = 3.0;
        grid.p1 = 2.0;
        ops.push_back(grid);

        auto joined = make_op(CAD_FEATURE_OP_FUSE);
        joined.target = 0;
        joined.tool = 2;
        ops.push_back(joined);

        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);

        // Overlapping copies: 3 boxes of width 10 stepped by 6mm -> exact merged volume parity
        std::vector<cad_feature_op> overlap;
        auto b0 = make_op(CAD_FEATURE_OP_BOX);
        b0.a = {0.0, 0.0, 0.0};
        b0.b = {10.0, 10.0, 5.0};
        overlap.push_back(b0);
        auto lp = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        lp.target = 0;
        lp.a = {6.0, 0.0, 0.0};
        lp.p0 = 3.0;
        overlap.push_back(lp);
        assert_parity_with_occt(overlap, -1, 1e-4, 1e-4);
    }

    // 3. Circular pattern of 6 bolt holes cut out of a circular motor flange (0 OCCT allocs in Manifold!)
    {
        std::vector<cad_feature_op> ops;
        auto flange = make_op(CAD_FEATURE_OP_CYLINDER);
        flange.a = {0.0, 0.0, 0.0};
        flange.b = {0.0, 0.0, 1.0};
        flange.p0 = 0.0;
        flange.p1 = 8.0;
        flange.p2 = 36.0;
        ops.push_back(flange);

        auto bolt = make_op(CAD_FEATURE_OP_CYLINDER);
        bolt.a = {25.0, 0.0, 0.0};
        bolt.b = {0.0, 0.0, 1.0};
        bolt.p0 = -2.0;
        bolt.p1 = 10.0;
        bolt.p2 = 3.0;
        ops.push_back(bolt);

        auto bolts = make_op(CAD_FEATURE_OP_CIRCULAR_PATTERN);
        bolts.target = 1;
        bolts.a = {0.0, 0.0, 0.0};
        bolts.b = {0.0, 0.0, 1.0};
        bolts.p0 = 6.0;
        bolts.p1 = 360.0;
        ops.push_back(bolts);

        auto drilled = make_op(CAD_FEATURE_OP_CUT);
        drilled.target = 0;
        drilled.tool = 2;
        ops.push_back(drilled);

        assert_parity_with_occt(ops, -1, 0.15, 0.01, 64u);
    }

    // 4. Partial 180-deg circular pattern (4 lugs at 0, 60, 120, 180 deg) + orbital radius + non-oriented mode
    {
        std::vector<cad_feature_op> ops;
        auto lug = make_op(CAD_FEATURE_OP_BOX);
        lug.a = {-3.0, -5.0, 0.0};
        lug.b = {6.0, 10.0, 8.0};
        ops.push_back(lug);

        auto arc = make_op(CAD_FEATURE_OP_CIRCULAR_PATTERN);
        arc.target = 0;
        arc.a = {0.0, 0.0, 0.0};
        arc.b = {0.0, 0.0, 1.0};
        arc.c = {1.0, 0.0, 0.0};
        arc.p0 = 4.0;
        arc.p1 = 180.0;
        arc.p2 = 0.0;
        arc.p3 = 30.0;
        ops.push_back(arc);
        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);

        // Non-oriented (translate-only orbital copies)
        ops[1].flags = CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT;
        assert_parity_with_occt(ops, -1, 1e-4, 1e-4);
    }

    // 5. Invalid pattern inputs rejected cleanly on Manifold path + 0 leaks
    {
        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary{};
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {10.0, 10.0, 10.0};

        auto bad_cp = make_op(CAD_FEATURE_OP_CIRCULAR_PATTERN);
        bad_cp.target = 0;
        bad_cp.b = {0.0, 0.0, 0.0};
        bad_cp.p0 = 6.0;
        bad_cp.p1 = 360.0;
        std::vector<cad_feature_op> bad = {box, bad_cp};
        assert(cad_feature_graph_execute_manifold_mesh(
            bad.data(), 2u, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);
        assert(std::strlen(cad_last_error()) > 0);
    }

    assert_zero_handles();
}

void test_presolved_sketch_pad_pocket_and_hardening() {
    // 1. Pre-solved constrained lug (60x40 + R=20 semicircle arc + R=8 bore hole) +
    //    face-attached pad (+8mm with 0.01mm nudge) + pocket (-4mm with 0.02mm nudge)
    //    verified for OCCT <-> Manifold parity at final output AND mid-history output_op_index!
    {
        std::vector<double> xy;
        std::vector<std::uint32_t> loop_counts;

        const std::uint32_t arc_steps = 24u;
        xy.push_back(0.0); xy.push_back(0.0);
        for (std::uint32_t s = 0; s <= arc_steps; ++s) {
            const double ang = -0.5 * kPi + kPi * (static_cast<double>(s) / static_cast<double>(arc_steps));
            xy.push_back(60.0 + 20.0 * std::cos(ang));
            xy.push_back(20.0 + 20.0 * std::sin(ang));
        }
        xy.push_back(0.0); xy.push_back(40.0);
        loop_counts.push_back(arc_steps + 3u);

        const std::uint32_t hole_steps = 24u;
        for (std::uint32_t s = 0; s < hole_steps; ++s) {
            const double ang = -2.0 * kPi * (static_cast<double>(s) / static_cast<double>(hole_steps));
            xy.push_back(60.0 + 8.0 * std::cos(ang));
            xy.push_back(20.0 + 8.0 * std::sin(ang));
        }
        loop_counts.push_back(hole_steps);

        const double pad_pts[] = {8.0, 8.0, 38.0, 8.0, 38.0, 32.0, 8.0, 32.0};
        xy.insert(xy.end(), std::begin(pad_pts), std::end(pad_pts));
        loop_counts.push_back(4u);

        const double pocket_pts[] = {13.0, 13.0, 33.0, 13.0, 33.0, 27.0, 13.0, 27.0};
        xy.insert(xy.end(), std::begin(pocket_pts), std::end(pocket_pts));
        loop_counts.push_back(4u);

        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_EXTRUDE);
        base.a = {0.0, 0.0, 0.0};
        base.b = {1.0, 0.0, 0.0};
        base.c = {0.0, 0.0, 1.0};
        base.p0 = 12.0;
        base.profile_loop_offset = 0u;
        base.profile_loop_count = 2u;
        ops.push_back(base);

        auto pad_tool = make_op(CAD_FEATURE_OP_EXTRUDE);
        pad_tool.a = {0.0, 0.0, 12.0 - 0.01};
        pad_tool.b = {1.0, 0.0, 0.0};
        pad_tool.c = {0.0, 0.0, 1.0};
        pad_tool.p0 = 8.0 + 0.01;
        pad_tool.profile_loop_offset = 2u;
        pad_tool.profile_loop_count = 1u;
        ops.push_back(pad_tool);

        auto pad_fuse = make_op(CAD_FEATURE_OP_FUSE);
        pad_fuse.target = 0;
        pad_fuse.tool = 1;
        ops.push_back(pad_fuse);

        auto pocket_tool = make_op(CAD_FEATURE_OP_EXTRUDE);
        pocket_tool.a = {0.0, 0.0, 20.0 + 0.02};
        pocket_tool.b = {1.0, 0.0, 0.0};
        pocket_tool.c = {0.0, 0.0, 1.0};
        pocket_tool.p0 = -(4.0 + 0.02);
        pocket_tool.profile_loop_offset = 3u;
        pocket_tool.profile_loop_count = 1u;
        ops.push_back(pocket_tool);

        auto pocket_cut = make_op(CAD_FEATURE_OP_CUT);
        pocket_cut.target = 2;
        pocket_cut.tool = 3;
        ops.push_back(pocket_cut);

        // Exact polygonal parity on final pad+pocket and mid-history targets (op 0 and op 2)!
        assert_parity_with_occt_profiles(ops, xy, loop_counts, -1, 1e-4, 1e-4);
        assert_parity_with_occt_profiles(ops, xy, loop_counts, 0, 1e-4, 1e-4);
        assert_parity_with_occt_profiles(ops, xy, loop_counts, 2, 1e-4, 1e-4);

        // Mid-history target inside a coalesced cut chain (verifies ref_count preserves shared intermediate)
        auto second_pocket = make_op(CAD_FEATURE_OP_HOLE);
        second_pocket.target = 4;
        second_pocket.a = {23.0, 20.0, 0.0};
        second_pocket.b = {0.0, 0.0, 1.0};
        second_pocket.p0 = -5.0;
        second_pocket.p1 = 25.0;
        second_pocket.p2 = 3.0;
        ops.push_back(second_pocket);
        assert_parity_with_occt_profiles(ops, xy, loop_counts, 4, 1e-4, 1e-4);
    }

    // 2. Malformed profiles & overflow checks on Manifold path -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary{};
        std::vector<double> rect_xy = {0.0, 0.0, 20.0, 0.0, 20.0, 20.0, 0.0, 20.0};
        const auto one_loop = make_loops({4u});

        auto ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        ext.b = {1.0, 0.0, 0.0};
        ext.c = {0.0, 0.0, 1.0};
        ext.p0 = 10.0;
        ext.profile_loop_offset = 0u;
        ext.profile_loop_count = 1u;

        // Huge profile_loop_count OOM guard
        assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
            &ext, 1u, rect_xy.data(), 8u, one_loop.data(), 0x40000000u, nullptr, 0u,
            -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);

        // Hole crossing concave outer L-profile
        std::vector<double> concave_cross_xy = {
            0.0, 0.0,  40.0, 0.0,  40.0, 20.0,  20.0, 20.0,  20.0, 40.0,  0.0, 40.0,
            10.0, 30.0,  30.0, 10.0,  32.0, 12.0,  12.0, 32.0
        };
        const auto l_counts = make_loops({6u, 4u});
        ext.profile_loop_count = 2u;
        assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
            &ext, 1u, concave_cross_xy.data(), static_cast<std::uint32_t>(concave_cross_xy.size()),
            l_counts.data(), 2u, nullptr, 0u, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);

        // Overlapping holes & nested holes
        std::vector<double> overlap_holes_xy = {
            0.0, 0.0,  40.0, 0.0,  40.0, 40.0,  0.0, 40.0,
            5.0, 5.0,  20.0, 5.0,  20.0, 20.0,  5.0, 20.0,
            15.0, 15.0,  30.0, 15.0,  30.0, 30.0,  15.0, 30.0
        };
        const auto three_counts = make_loops({4u, 4u, 4u});
        ext.profile_loop_count = 3u;
        assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
            &ext, 1u, overlap_holes_xy.data(), static_cast<std::uint32_t>(overlap_holes_xy.size()),
            three_counts.data(), 3u, nullptr, 0u, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);

        std::vector<double> nested_holes_xy = {
            0.0, 0.0,  50.0, 0.0,  50.0, 50.0,  0.0, 50.0,
            5.0, 5.0,  45.0, 5.0,  45.0, 45.0,  5.0, 45.0,
            15.0, 15.0,  35.0, 15.0,  35.0, 35.0,  15.0, 35.0
        };
        assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
            &ext, 1u, nested_holes_xy.data(), static_cast<std::uint32_t>(nested_holes_xy.size()),
            three_counts.data(), 3u, nullptr, 0u, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);

        // Overflowing 1e308 linear pattern
        auto unit_box = make_op(CAD_FEATURE_OP_BOX);
        unit_box.b = {10.0, 10.0, 10.0};
        auto big_lp = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        big_lp.target = 0;
        big_lp.a = {1e308, 0.0, 0.0};
        big_lp.p0 = 3.0;
        std::vector<cad_feature_op> lp_ops = {unit_box, big_lp};
        assert(cad_feature_graph_execute_manifold_mesh(
            lp_ops.data(), 2u, -1, 0, 0, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);
    }

    assert_zero_handles();
}

void test_loft_parity_and_tagged_fillet() {
    // 1. 2-section square-to-circle transition loft (bounds < 0.2mm, volume < 1%, 0 OCCT allocs in Manifold!)
    {
        std::vector<double> xy = {
            -20.0, -20.0,  20.0, -20.0,  20.0, 20.0,  -20.0, 20.0
        };
        const std::uint32_t circle_n = 64u;
        for (std::uint32_t k = 0; k < circle_n; ++k) {
            const double ang = 2.0 * kPi * static_cast<double>(k) / static_cast<double>(circle_n);
            xy.push_back(15.0 * std::cos(ang));
            xy.push_back(15.0 * std::sin(ang));
        }
        std::vector<std::uint32_t> counts = {4u, circle_n};
        std::vector<double> loop_z = {0.0, 50.0};

        auto loft = make_op(CAD_FEATURE_OP_LOFT);
        loft.a = {5.0, -3.0, 2.0};
        loft.b = {1.0, 0.0, 0.0};
        loft.c = {0.0, 0.0, 1.0};
        loft.flags = CAD_FEATURE_OP_FLAG_LOFT_RULED;
        loft.profile_loop_offset = 0u;
        loft.profile_loop_count = 2u;

        assert_parity_with_occt_profiles({loft}, xy, counts, -1, 0.2, 0.01, 64u, loop_z);
    }

    // 2. 3-section non-uniform tapered loft (ruled & decreasing stations)
    {
        std::vector<double> xy;
        std::vector<std::uint32_t> counts;
        const std::vector<double> stations = {0.0, 14.0, 50.0};
        const std::vector<double> radii = {25.0, 21.0, 12.0};
        const std::uint32_t segs = 64u;
        for (std::size_t k = 0; k < stations.size(); ++k) {
            for (std::uint32_t s = 0; s < segs; ++s) {
                const double ang = 2.0 * kPi * static_cast<double>(s) / static_cast<double>(segs);
                xy.push_back(radii[k] * std::cos(ang));
                xy.push_back(radii[k] * std::sin(ang));
            }
            counts.push_back(segs);
        }

        auto loft = make_op(CAD_FEATURE_OP_LOFT);
        loft.b = {1.0, 0.0, 0.0};
        loft.c = {0.0, 0.0, 1.0};
        loft.flags = CAD_FEATURE_OP_FLAG_LOFT_RULED;
        loft.profile_loop_offset = 0u;
        loft.profile_loop_count = 3u;

        assert_parity_with_occt_profiles({loft}, xy, counts, -1, 0.2, 0.01, 64u, stations);

        // Decreasing stations (50 -> 14 -> 0) produce identical watertight positive-volume solid!
        std::vector<double> dec_z = {50.0, 14.0, 0.0};
        assert_parity_with_occt_profiles({loft}, xy, counts, -1, 0.2, 0.01, 64u, dec_z);
    }

    // 3. 5-section non-uniform square-frustum loft (exact planar parity < 1e-4!)
    {
        std::vector<double> xy;
        std::vector<std::uint32_t> counts;
        const std::vector<double> stations = {0.0, 6.0, 15.0, 32.0, 50.0};
        const std::vector<double> halves = {20.0, 18.0, 14.0, 16.0, 10.0};
        for (std::size_t k = 0; k < stations.size(); ++k) {
            const double h = halves[k];
            xy.push_back(-h); xy.push_back(-h);
            xy.push_back(h);  xy.push_back(-h);
            xy.push_back(h);  xy.push_back(h);
            xy.push_back(-h); xy.push_back(h);
            counts.push_back(4u);
        }
        auto loft = make_op(CAD_FEATURE_OP_LOFT);
        loft.b = {1.0, 0.0, 0.0};
        loft.c = {0.0, 0.0, 1.0};
        loft.flags = CAD_FEATURE_OP_FLAG_LOFT_RULED;
        loft.profile_loop_offset = 0u;
        loft.profile_loop_count = 5u;

        assert_parity_with_occt_profiles({loft}, xy, counts, -1, 1e-3, 1e-4, 64u, stations);
    }

    // 4. Selective FEATURE_TAG fillet in Manifold: op.tool MUST NOT be consumed!
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.a = {-20.0, -20.0, 0.0};
        base.b = {40.0, 40.0, 10.0};
        ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_CYLINDER);
        boss.a = {0.0, 0.0, 10.0};
        boss.b = {0.0, 0.0, 1.0};
        boss.p0 = 0.0;
        boss.p1 = 10.0;
        boss.p2 = 8.0;
        ops.push_back(boss);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        ops.push_back(fused);

        auto fil = make_op(CAD_FEATURE_OP_FILLET);
        fil.target = 2;
        fil.tool = 1;
        fil.flags = CAD_FEATURE_EDGE_SELECT_FEATURE_TAG;
        fil.p0 = 1.0;
        ops.push_back(fil);

        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary{};
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), static_cast<std::uint32_t>(ops.size()), -1, 0, 64u, &mesh, &summary) == CAD_OK);
        assert(summary.watertight == 1u);
        assert(summary.skipped_brep_ops == 0u);
        // The rim loses about as much as the foot gains.
        const double expected = 40.0 * 40.0 * 10.0 + kPi * 64.0 * 10.0;
        assert(rel_near(summary.volume, expected, 0.01));
        cad_mesh_destroy(mesh);
    }

    assert_zero_handles();
}

void test_sweep_parity_and_tagged_shell() {
    // 1. Straight & 90-deg L-bend square tube Sweep (OCCT vs Manifold exact planar parity < 1e-4!)
    {
        std::vector<double> sq_xy = {-5.0, -5.0, 5.0, -5.0, 5.0, 5.0, -5.0, 5.0};
        std::vector<std::uint32_t> sq_counts = {4u};

        std::vector<double> straight_path = {0.0, 0.0, 0.0, 60.0, 0.0, 0.0};
        auto sw = make_op(CAD_FEATURE_OP_SWEEP);
        sw.profile_loop_offset = 0u;
        sw.profile_loop_count = 1u;
        sw.p0 = 0.0;
        sw.p1 = 2.0;
        assert_parity_with_occt_profiles({sw}, sq_xy, sq_counts, -1, 1e-3, 1e-4, 64u, {}, straight_path);

        std::vector<double> lbend_path = {0.0, 0.0, 0.0, 50.0, 0.0, 0.0, 50.0, 40.0, 0.0};
        sw.p1 = 3.0;
        assert_parity_with_occt_profiles({sw}, sq_xy, sq_counts, -1, 1e-3, 1e-4, 64u, {}, lbend_path);
    }

    // 2. Hollow circular pipe Sweep (outer R=10 + inner hole R=7 along 90-deg bend AND tessellated arc elbow)
    {
        const std::uint32_t segs = 48u;
        std::vector<double> pipe_xy;
        for (std::uint32_t k = 0; k < segs; ++k) {
            const double ang = 2.0 * kPi * static_cast<double>(k) / static_cast<double>(segs);
            pipe_xy.push_back(10.0 * std::cos(ang));
            pipe_xy.push_back(10.0 * std::sin(ang));
        }
        for (std::uint32_t k = 0; k < segs; ++k) {
            const double ang = -2.0 * kPi * static_cast<double>(k) / static_cast<double>(segs);
            pipe_xy.push_back(7.0 * std::cos(ang));
            pipe_xy.push_back(7.0 * std::sin(ang));
        }
        std::vector<std::uint32_t> pipe_counts = {segs, segs};

        // Sharp 90-deg mitered hollow pipe bend
        std::vector<double> miter_path = {0.0, 0.0, 0.0, 60.0, 0.0, 0.0, 60.0, 50.0, 0.0};
        auto sw = make_op(CAD_FEATURE_OP_SWEEP);
        sw.profile_loop_offset = 0u;
        sw.profile_loop_count = 2u;
        sw.p0 = 0.0;
        sw.p1 = 3.0;
        assert_parity_with_occt_profiles({sw}, pipe_xy, pipe_counts, -1, 0.05, 0.005, 64u, {}, miter_path);

        // Smooth tessellated 90-deg arc elbow (straight 30 + R=25 quarter arc + straight 30)
        std::vector<double> arc_path = {0.0, 0.0, 0.0};
        const std::uint32_t arc_segs = 16u;
        for (std::uint32_t k = 0; k <= arc_segs; ++k) {
            const double ang = -0.5 * kPi + 0.5 * kPi * static_cast<double>(k) / static_cast<double>(arc_segs);
            arc_path.push_back(30.0 + 25.0 * std::cos(ang));
            arc_path.push_back(25.0 + 25.0 * std::sin(ang));
            arc_path.push_back(0.0);
        }
        arc_path.push_back(55.0);
        arc_path.push_back(55.0);
        arc_path.push_back(0.0);
        sw.p1 = static_cast<double>(arc_path.size() / 3u);
        assert_parity_with_occt_profiles({sw}, pipe_xy, pipe_counts, -1, 0.05, 0.005, 64u, {}, arc_path);
    }

    // 3. 3D non-planar dogleg Sweep & Closed rectangular frame Sweep (FLAG_SWEEP_CLOSED)
    {
        std::vector<double> sq_xy = {-4.0, -4.0, 4.0, -4.0, 4.0, 4.0, -4.0, 4.0};
        std::vector<std::uint32_t> sq_counts = {4u};

        std::vector<double> dogleg_path = {
            0.0, 0.0, 0.0,
            40.0, 0.0, 0.0,
            40.0, 35.0, 0.0,
            40.0, 35.0, 30.0
        };
        auto sw = make_op(CAD_FEATURE_OP_SWEEP);
        sw.profile_loop_offset = 0u;
        sw.profile_loop_count = 1u;
        sw.p0 = 0.0;
        sw.p1 = 4.0;
        assert_parity_with_occt_profiles({sw}, sq_xy, sq_counts, -1, 1e-3, 1e-4, 64u, {}, dogleg_path);

        // Closed rectangular frame 80x60 in XY
        std::vector<double> frame_path = {
            0.0, 0.0, 0.0,
            80.0, 0.0, 0.0,
            80.0, 60.0, 0.0,
            0.0, 60.0, 0.0
        };
        sw.flags = CAD_FEATURE_OP_FLAG_SWEEP_CLOSED;
        sw.p1 = 4.0;
        assert_parity_with_occt_profiles({sw}, sq_xy, sq_counts, -1, 1e-3, 1e-4, 64u, {}, frame_path);
    }

    // 4. Shell in Manifold (including non-consuming FEATURE_TAG tool + strict mode error)
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.b = {60.0, 40.0, 30.0};
        ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_BOX);
        boss.a = {15.0, 10.0, 30.0};
        boss.b = {30.0, 20.0, 10.0};
        ops.push_back(boss);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        ops.push_back(fused);

        auto sh = make_op(CAD_FEATURE_OP_SHELL);
        sh.target = 2;
        sh.tool = 1; // non-consuming metadata reference
        sh.flags = CAD_FEATURE_FACE_SELECT_TOP | CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
        sh.p0 = 3.0;
        ops.push_back(sh);

        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary{};
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), 4u, -1, 0, 64u, &mesh, &summary) == CAD_OK);
        assert(summary.watertight == 1u);
        assert(summary.skipped_brep_ops == 0u);
        // Cavity: 54 x 34 x 27 in the base (rounded where it wraps the boss foot), 24 x 14 up through the boss.
        const double solid = 60.0 * 40.0 * 30.0 + 30.0 * 20.0 * 10.0;
        const double cavity = 54.0 * 34.0 * 24.0 + 24.0 * 14.0 * 13.0;
        const double wrap = (1.0 - kPi / 4.0) * 9.0 * 2.0 * (24.0 + 14.0);
        assert(rel_near(summary.volume, solid - cavity - wrap, 2e-3));
        cad_mesh_destroy(mesh);
        mesh = 0;

        // Strict mode takes the same shell, and rejects one with no room for its walls.
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), 4u, -1, CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, &mesh, &summary) == CAD_OK);
        cad_mesh_destroy(mesh);
        mesh = 0;
        ops[3].p0 = 12.0;
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), 4u, -1, CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, &mesh, &summary) ==
            CAD_ERROR_UNSUPPORTED);
        assert(mesh == 0);
    }

    assert_zero_handles();
}

void test_mirror_drafted_extrude_and_draft() {
    constexpr double kPi = 3.14159265358979323846;

    // 1. Mirror of asymmetric L-bracket across YZ plane (copy & KEEP_ORIGINAL) + 45-deg tilted plane:
    //    OCCT vs Manifold < 1e-4 rel vol & < 1e-3 mm bounds, watertight, 0 OCCT allocations in Manifold!
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.a = {0.0, 0.0, 0.0};
        base.b = {30.0, 12.0, 10.0};
        ops.push_back(base);

        auto riser = make_op(CAD_FEATURE_OP_BOX);
        riser.a = {18.0, 0.0, 10.0};
        riser.b = {12.0, 12.0, 20.0};
        ops.push_back(riser);

        auto l_bracket = make_op(CAD_FEATURE_OP_FUSE);
        l_bracket.target = 0;
        l_bracket.tool = 1;
        ops.push_back(l_bracket);

        auto mir = make_op(CAD_FEATURE_OP_MIRROR);
        mir.target = 2;
        mir.a = {0.0, 0.0, 0.0};
        mir.b = {1.0, 0.0, 0.0};
        mir.flags = 0u;
        ops.push_back(mir);

        // 1a. Mirror copy across YZ
        assert_parity_with_occt(ops, -1, 1e-3, 1e-4, 64u);

        // 1b. Mirror + KEEP_ORIGINAL (welded symmetric U-bracket)
        ops[3].flags = CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL;
        assert_parity_with_occt(ops, -1, 1e-3, 1e-4, 64u);

        // 1c. Mirror + KEEP_ORIGINAL across offset plane (disjoint two halves!)
        ops[3].a = {-5.0, 0.0, 0.0};
        assert_parity_with_occt(ops, -1, 1e-3, 1e-4, 64u);

        // 1d. Mirror across 45-deg tilted plane (normal = (1, 1, 0))
        ops[3].a = {0.0, 0.0, 0.0};
        ops[3].b = {1.0, 1.0, 0.0};
        ops[3].flags = 0u;
        assert_parity_with_occt(ops, -1, 1e-3, 1e-4, 64u);
    }

    // 2. Drafted Extrude (40x40 base, h=20, draft=10 deg, with square hole, with circular hole, and -5 deg flare):
    //    OCCT vs Manifold < 1e-4 rel vol & < 1e-3 mm bounds!
    {
        auto ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        ext.a = {0.0, 0.0, 0.0};
        ext.b = {1.0, 0.0, 0.0};
        ext.c = {0.0, 0.0, 1.0};
        ext.p0 = 20.0;
        ext.p1 = 10.0;
        ext.profile_loop_offset = 0u;
        ext.profile_loop_count = 1u;

        // 2a. Solid 40x40 tapered frustum
        std::vector<double> sq_xy = {-20.0, -20.0, 20.0, -20.0, 20.0, 20.0, -20.0, 20.0};
        assert_parity_with_occt_profiles({ext}, sq_xy, {4u}, -1, 1e-3, 1e-4, 64u);

        // 2b. Tapered frustum with 10x10 inner square hole
        std::vector<double> sq_hole_xy = {
            -20.0, -20.0, 20.0, -20.0, 20.0, 20.0, -20.0, 20.0,
            -5.0, -5.0, -5.0, 5.0, 5.0, 5.0, 5.0, -5.0
        };
        ext.profile_loop_count = 2u;
        assert_parity_with_occt_profiles({ext}, sq_hole_xy, {4u, 4u}, -1, 1e-3, 1e-4, 64u);

        // 2c. Tapered frustum with 32-seg circular inner hole (r = 6)
        std::vector<double> circ_hole_xy = {-20.0, -20.0, 20.0, -20.0, 20.0, 20.0, -20.0, 20.0};
        constexpr std::uint32_t kHoleSegs = 32u;
        for (std::uint32_t k = 0; k < kHoleSegs; ++k) {
            const double ang = -2.0 * kPi * static_cast<double>(k) / static_cast<double>(kHoleSegs);
            circ_hole_xy.push_back(6.0 * std::cos(ang));
            circ_hole_xy.push_back(6.0 * std::sin(ang));
        }
        assert_parity_with_occt_profiles({ext}, circ_hole_xy, {4u, kHoleSegs}, -1, 1e-3, 1e-4, 64u);

        // 2d. Negative draft (-5 deg outward flare) & negative height (-20)
        ext.profile_loop_count = 1u;
        ext.p0 = -20.0;
        ext.p1 = -5.0;
        assert_parity_with_occt_profiles({ext}, sq_xy, {4u}, -1, 1e-3, 1e-4, 64u);
    }

    // 3. CAD_FEATURE_OP_DRAFT in Manifold (boss walls only, by FEATURE_TAG) + strict error
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.b = {60.0, 40.0, 20.0};
        ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_BOX);
        boss.a = {20.0, 10.0, 20.0};
        boss.b = {20.0, 20.0, 15.0};
        ops.push_back(boss);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        ops.push_back(fused);

        auto dr = make_op(CAD_FEATURE_OP_DRAFT);
        dr.target = 2;
        dr.tool = 1; // non-consuming metadata reference
        dr.flags = CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
        dr.a = {0.0, 0.0, 20.0};
        dr.b = {0.0, 0.0, 1.0};
        dr.p0 = 5.0;
        ops.push_back(dr);

        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary{};
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), 4u, -1, 0, 64u, &mesh, &summary) == CAD_OK);
        assert(summary.watertight == 1u);
        assert(summary.skipped_brep_ops == 0u);
        // The boss becomes a frustum on its 20 x 20 foot.
        const double top = 20.0 - 2.0 * 15.0 * std::tan(5.0 * kPi / 180.0);
        const double frustum = 15.0 / 3.0 * (400.0 + top * top + 20.0 * top);
        assert(rel_near(summary.volume, 60.0 * 40.0 * 20.0 + frustum, 1e-6));
        cad_mesh_destroy(mesh);
        mesh = 0;

        // Strict mode takes the same draft, and rejects one that meets before the top.
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), 4u, -1, CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, &mesh, &summary) == CAD_OK);
        cad_mesh_destroy(mesh);
        mesh = 0;
        ops[3].p0 = 40.0;
        assert(cad_feature_graph_execute_manifold_mesh(
            ops.data(), 4u, -1, CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, &mesh, &summary) ==
            CAD_ERROR_UNSUPPORTED);
        assert(mesh == 0);
    }

    assert_zero_handles();
}

void test_helix_and_rib_parity() {
    constexpr double kPi = 3.14159265358979323846;

    // 1. Helical Sweep parity (coil spring, tapered conical helix, subtracted helical groove)
    {
        auto build_helix_path = [&](double r0, double r1, double height, double turns, int segs_per_turn,
                                    bool left_handed) {
            const int total_steps = static_cast<int>(std::ceil(turns * static_cast<double>(segs_per_turn)));
            std::vector<double> path;
            path.reserve(static_cast<std::size_t>(total_steps + 1) * 3u);
            const double sign = left_handed ? -1.0 : 1.0;
            for (int k = 0; k <= total_steps; ++k) {
                const double u = static_cast<double>(k) / static_cast<double>(total_steps);
                const double theta = sign * 2.0 * kPi * turns * u;
                const double r = r0 + (r1 - r0) * u;
                const double z = height * u;
                path.push_back(r * std::cos(theta));
                path.push_back(r * std::sin(theta));
                path.push_back(z);
            }
            return path;
        };

        // 1a. 3-turn circular-section coil spring
        const std::vector<double> spring_path = build_helix_path(15.0, 15.0, 30.0, 3.0, 24, false);
        const std::uint32_t spring_pts = static_cast<std::uint32_t>(spring_path.size() / 3u);
        std::vector<double> wire_xy;
        constexpr std::uint32_t kWireSegs = 16u;
        for (std::uint32_t k = 0; k < kWireSegs; ++k) {
            const double ang = 2.0 * kPi * static_cast<double>(k) / static_cast<double>(kWireSegs);
            wire_xy.push_back(2.0 * std::cos(ang));
            wire_xy.push_back(2.0 * std::sin(ang));
        }
        auto spring = make_op(CAD_FEATURE_OP_SWEEP);
        spring.a = {1.0, 0.0, 0.0};
        spring.p0 = 0.0;
        spring.p1 = static_cast<double>(spring_pts);
        spring.profile_loop_offset = 0u;
        spring.profile_loop_count = 1u;
        assert_parity_with_occt_profiles({spring}, wire_xy, {kWireSegs}, -1, 1e-2, 0.1, 64u, {}, spring_path);

        // 1b. 2-turn tapered conical helix (left-handed, square 3x3 cross-section)
        const std::vector<double> cone_path = build_helix_path(18.0, 8.0, 24.0, 2.0, 24, true);
        const std::uint32_t cone_pts = static_cast<std::uint32_t>(cone_path.size() / 3u);
        std::vector<double> sq3_xy = {-1.5, -1.5, 1.5, -1.5, 1.5, 1.5, -1.5, 1.5};
        auto cone = make_op(CAD_FEATURE_OP_SWEEP);
        cone.a = {1.0, 0.0, 0.0};
        cone.p0 = 0.0;
        cone.p1 = static_cast<double>(cone_pts);
        cone.profile_loop_offset = 0u;
        cone.profile_loop_count = 1u;
        assert_parity_with_occt_profiles({cone}, sq3_xy, {4u}, -1, 1.5e-2, 0.25, 64u, {}, cone_path);

        // 1c. Cylinder with subtracted helical thread-like groove
        const std::vector<double> groove_path = build_helix_path(12.0, 12.0, 20.0, 2.0, 24, false);
        const std::uint32_t groove_pts = static_cast<std::uint32_t>(groove_path.size() / 3u);
        std::vector<cad_feature_op> thread_ops;
        auto shaft = make_op(CAD_FEATURE_OP_CYLINDER);
        shaft.a = {0.0, 0.0, 0.0};
        shaft.b = {0.0, 0.0, 1.0};
        shaft.p0 = -3.0;
        shaft.p1 = 23.0;
        shaft.p2 = 12.0;
        thread_ops.push_back(shaft);

        auto groove = make_op(CAD_FEATURE_OP_SWEEP);
        groove.a = {1.0, 0.0, 0.0};
        groove.p0 = 0.0;
        groove.p1 = static_cast<double>(groove_pts);
        groove.profile_loop_offset = 0u;
        groove.profile_loop_count = 1u;
        thread_ops.push_back(groove);

        auto cut = make_op(CAD_FEATURE_OP_CUT);
        cut.target = 0;
        cut.tool = 1;
        thread_ops.push_back(cut);
        assert_parity_with_occt_profiles(thread_ops, sq3_xy, {4u}, -1, 1.5e-2, 0.1, 64u, {}, groove_path);
    }

    // 2. Structural Rib (CAD_FEATURE_OP_RIB = 22) exact OCCT vs Manifold parity
    {
        // 2a. Closed triangular gusset fused into L-bracket (midplane)
        std::vector<double> tri_xy = {0.0, 0.0, 30.0, 0.0, 0.0, 30.0};
        std::vector<cad_feature_op> bracket_ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.a = {0.0, -15.0, -5.0};
        base.b = {40.0, 30.0, 5.0};
        bracket_ops.push_back(base);

        auto wall = make_op(CAD_FEATURE_OP_BOX);
        wall.a = {-5.0, -15.0, -5.0};
        wall.b = {5.0, 30.0, 45.0};
        bracket_ops.push_back(wall);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        bracket_ops.push_back(fused);

        auto gusset = make_op(CAD_FEATURE_OP_RIB);
        gusset.target = 2;
        gusset.a = {0.0, 0.0, 0.0};
        gusset.b = {1.0, 0.0, 0.0};
        gusset.c = {0.0, -1.0, 0.0};
        gusset.p0 = 6.0;
        gusset.profile_loop_offset = 0u;
        gusset.profile_loop_count = 1u;
        bracket_ops.push_back(gusset);
        assert_parity_with_occt_profiles(bracket_ops, tri_xy, {3u}, -1, 1e-4, 1e-4, 64u);

        // 2b. One-sided closed gusset (SIDE_POSITIVE & SIDE_NEGATIVE)
        bracket_ops[3].flags = CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE;
        assert_parity_with_occt_profiles(bracket_ops, tri_xy, {3u}, -1, 1e-4, 1e-4, 64u);
        bracket_ops[3].flags = CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE;
        assert_parity_with_occt_profiles(bracket_ops, tri_xy, {3u}, -1, 1e-4, 1e-4, 64u);

        // 2c. Open-path straight web rib (2 vertices)
        std::vector<double> straight_xy = {0.0, 0.0, 40.0, 0.0};
        auto web = make_op(CAD_FEATURE_OP_RIB);
        web.flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB;
        web.a = {0.0, 0.0, 0.0};
        web.b = {1.0, 0.0, 0.0};
        web.c = {0.0, 0.0, 1.0};
        web.p0 = 4.0;
        web.p1 = 15.0;
        web.profile_loop_offset = 0u;
        web.profile_loop_count = 1u;
        assert_parity_with_occt_profiles({web}, straight_xy, {2u}, -1, 1e-4, 1e-4, 64u);

        // 2d. Open-path L-shaped web rib (midplane, SIDE_POSITIVE, SIDE_NEGATIVE, and drafted) fused onto base plate
        std::vector<double> lweb_xy = {0.0, 0.0, 30.0, 0.0, 30.0, 25.0};
        std::vector<cad_feature_op> tray_ops;
        auto floor_box = make_op(CAD_FEATURE_OP_BOX);
        floor_box.a = {-10.0, -10.0, -5.0};
        floor_box.b = {60.0, 50.0, 5.0};
        tray_ops.push_back(floor_box);

        auto lweb = make_op(CAD_FEATURE_OP_RIB);
        lweb.target = 0;
        lweb.flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB;
        lweb.a = {0.0, 0.0, 0.0};
        lweb.b = {1.0, 0.0, 0.0};
        lweb.c = {0.0, 0.0, 1.0};
        lweb.p0 = 4.0;
        lweb.p1 = 12.0;
        lweb.p2 = 0.0;
        lweb.profile_loop_offset = 0u;
        lweb.profile_loop_count = 1u;
        tray_ops.push_back(lweb);

        assert_parity_with_occt_profiles(tray_ops, lweb_xy, {3u}, -1, 1e-4, 1e-4, 64u);

        tray_ops[1].flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB | CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE;
        assert_parity_with_occt_profiles(tray_ops, lweb_xy, {3u}, -1, 1e-4, 1e-4, 64u);

        tray_ops[1].flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB | CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE;
        assert_parity_with_occt_profiles(tray_ops, lweb_xy, {3u}, -1, 1e-4, 1e-4, 64u);

        // Drafted open-path L-web rib (3 deg taper) + verify STRICT_BREP_OPS succeeds with 0 skipped ops!
        tray_ops[1].flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB;
        tray_ops[1].p2 = 3.0;
        assert_parity_with_occt_profiles(tray_ops, lweb_xy, {3u}, -1, 1e-3, 1e-4, 64u);

        const auto loops_3 = make_loops({3u});
        cad_mesh strict_mesh = 0;
        cad_feature_mesh_summary strict_summary{};
        assert(cad_feature_graph_execute_manifold_mesh_with_profiles(
            tray_ops.data(), 2u, lweb_xy.data(), 6u, loops_3.data(), 1u, nullptr, 0u,
            -1, CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, &strict_mesh, &strict_summary) == CAD_OK);
        assert(strict_summary.watertight == 1u && strict_summary.skipped_brep_ops == 0u);
        cad_mesh_destroy(strict_mesh);
    }

    assert_zero_handles();
}

void test_counterbore_countersink_and_thread_parity() {
    // 1. Native Counterbore Hole (through & blind) OCCT vs Manifold strict parity (< 0.5% volume, < 0.02mm bounds)
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {40.0, 40.0, 20.0};
        ops.push_back(box);

        auto cbore = make_op(CAD_FEATURE_OP_HOLE);
        cbore.target = 0;
        cbore.flags = CAD_FEATURE_HOLE_FLAG_COUNTERBORE;
        cbore.a = {20.0, 20.0, 20.0};
        cbore.b = {0.0, 0.0, -1.0};
        cbore.p0 = -0.5;
        cbore.p1 = 20.5;
        cbore.p2 = 4.0;
        cbore.p3 = 8.0;
        cbore.c = {6.0, 0.5, 0.0};
        ops.push_back(cbore);

        assert_parity_with_occt(ops, -1, 5e-3, 1e-3, 64u);

        // Blind counterbore on -X face
        ops[1].a = {0.0, 20.0, 10.0};
        ops[1].b = {1.0, 0.0, 0.0};
        ops[1].p0 = -0.25;
        ops[1].p1 = 15.0;
        ops[1].c = {5.0, 0.25, 0.0};
        assert_parity_with_occt(ops, -1, 5e-3, 1e-3, 64u);
    }

    // 2. Native Countersink Hole (90-deg & 82-deg) OCCT vs Manifold strict parity
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {40.0, 40.0, 20.0};
        ops.push_back(box);

        auto csink = make_op(CAD_FEATURE_OP_HOLE);
        csink.target = 0;
        csink.flags = CAD_FEATURE_HOLE_FLAG_COUNTERSINK;
        csink.a = {20.0, 20.0, 20.0};
        csink.b = {0.0, 0.0, -1.0};
        csink.p0 = -0.5;
        csink.p1 = 20.5;
        csink.p2 = 3.0;
        csink.p3 = 7.0;
        csink.c = {90.0, 0.5, 0.0};
        ops.push_back(csink);

        assert_parity_with_occt(ops, -1, 5e-3, 1e-3, 64u);

        // 82-deg blind countersink on +X face
        ops[1].a = {40.0, 20.0, 10.0};
        ops[1].b = {-1.0, 0.0, 0.0};
        ops[1].p0 = -0.5;
        ops[1].p1 = 15.0;
        ops[1].c = {82.0, 0.5, 0.0};
        assert_parity_with_occt(ops, -1, 5e-3, 1e-3, 64u);
    }

    // 3. Physical M8x1.25 External, Left-Handed External, and Internal Threads: OCCT vs Manifold strict parity!
    {
        const double pitch = 1.25;
        const double r_major = 4.0;
        const double r_minor = 0.5 * (8.0 - 1.0825317547305482 * pitch);
        const double h_th = r_major - r_minor;
        const double w_root = 0.25 * pitch;
        const double w_surf = 0.875 * pitch;
        const double clr = std::max(0.05, 0.15 * h_th);
        const double length = 7.5; // 6 turns
        const double turns = length / pitch;
        const int segs_per_turn = 24;
        const int steps = static_cast<int>(std::ceil(turns * segs_per_turn));

        auto build_helix_path = [&](double r, double handed) {
            std::vector<double> path;
            path.reserve(static_cast<std::size_t>(steps + 1) * 3u);
            for (int k = 0; k <= steps; ++k) {
                const double u = static_cast<double>(k) / static_cast<double>(steps);
                const double th = handed * 2.0 * kPi * turns * u;
                path.push_back(r * std::cos(th));
                path.push_back(r * std::sin(th));
                path.push_back(length * u);
            }
            return path;
        };

        std::vector<double> ext_groove = {
            -h_th, -0.5 * w_root,
             0.0,  -0.5 * w_surf,
             clr,  -0.5 * w_surf,
             clr,   0.5 * w_surf,
             0.0,   0.5 * w_surf,
            -h_th,  0.5 * w_root
        };

        // 3a. Right-handed external M8x1.25 bolt
        {
            const auto path_rh = build_helix_path(r_major, 1.0);
            std::vector<cad_feature_op> ops;
            auto shaft = make_op(CAD_FEATURE_OP_CYLINDER);
            shaft.a = {0.0, 0.0, 0.0};
            shaft.b = {0.0, 0.0, 1.0};
            shaft.p0 = 0.0;
            shaft.p1 = length;
            shaft.p2 = r_major;
            ops.push_back(shaft);

            auto groove = make_op(CAD_FEATURE_OP_SWEEP);
            groove.flags = CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS;
            groove.b = {0.0, 0.0, 1.0};
            groove.c = {0.0, 0.0, 0.0};
            groove.p0 = 0.0;
            groove.p1 = static_cast<double>(steps + 1);
            groove.profile_loop_offset = 0u;
            groove.profile_loop_count = 1u;
            ops.push_back(groove);

            auto cut = make_op(CAD_FEATURE_OP_CUT);
            cut.target = 0;
            cut.tool = 1;
            ops.push_back(cut);

            assert_parity_with_occt_profiles(ops, ext_groove, {6u}, -1, 1e-2, 5e-2, 64u, {}, path_rh);
        }

        // 3b. Left-handed external M8x1.25 bolt
        {
            const auto path_lh = build_helix_path(r_major, -1.0);
            std::vector<cad_feature_op> ops;
            auto shaft = make_op(CAD_FEATURE_OP_CYLINDER);
            shaft.a = {0.0, 0.0, 0.0};
            shaft.b = {0.0, 0.0, 1.0};
            shaft.p0 = 0.0;
            shaft.p1 = length;
            shaft.p2 = r_major;
            ops.push_back(shaft);

            auto groove = make_op(CAD_FEATURE_OP_SWEEP);
            groove.flags = CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS;
            groove.b = {0.0, 0.0, 1.0};
            groove.c = {0.0, 0.0, 0.0};
            groove.p0 = 0.0;
            groove.p1 = static_cast<double>(steps + 1);
            groove.profile_loop_offset = 0u;
            groove.profile_loop_count = 1u;
            ops.push_back(groove);

            auto cut = make_op(CAD_FEATURE_OP_CUT);
            cut.target = 0;
            cut.tool = 1;
            ops.push_back(cut);

            assert_parity_with_occt_profiles(ops, ext_groove, {6u}, -1, 1e-2, 5e-2, 64u, {}, path_lh);
        }

        // 3c. Internal M8x1.25 tapped nut block
        {
            const auto path_int = build_helix_path(r_minor, 1.0);
            std::vector<double> int_groove = {
                -clr,  -0.5 * w_surf,
                 0.0,  -0.5 * w_surf,
                 h_th, -0.5 * w_root,
                 h_th,  0.5 * w_root,
                 0.0,   0.5 * w_surf,
                -clr,   0.5 * w_surf
            };
            std::vector<cad_feature_op> ops;
            auto nut = make_op(CAD_FEATURE_OP_BOX);
            nut.a = {-10.0, -10.0, 0.0};
            nut.b = {20.0, 20.0, length};
            ops.push_back(nut);

            auto bore = make_op(CAD_FEATURE_OP_HOLE);
            bore.target = 0;
            bore.a = {0.0, 0.0, 0.0};
            bore.b = {0.0, 0.0, 1.0};
            bore.p0 = -0.5;
            bore.p1 = length + 0.5;
            bore.p2 = r_minor;
            ops.push_back(bore);

            auto groove = make_op(CAD_FEATURE_OP_SWEEP);
            groove.flags = CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS;
            groove.b = {0.0, 0.0, 1.0};
            groove.c = {0.0, 0.0, 0.0};
            groove.p0 = 0.0;
            groove.p1 = static_cast<double>(steps + 1);
            groove.profile_loop_offset = 0u;
            groove.profile_loop_count = 1u;
            ops.push_back(groove);

            auto cut = make_op(CAD_FEATURE_OP_CUT);
            cut.target = 1;
            cut.tool = 2;
            ops.push_back(cut);

            assert_parity_with_occt_profiles(ops, int_groove, {6u}, -1, 1e-2, 5e-2, 64u, {}, path_int);
        }
    }

    assert_zero_handles();
}

void test_split_and_bolt_circle_parity() {
    // 1. Axis-aligned and oblique 3D Splits: OCCT vs Manifold strict parity (< 0.5% volume, exact bbox)
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {-20.0, -15.0, 0.0};
        box.b = {40.0, 30.0, 20.0};
        ops.push_back(box);

        auto sp = make_op(CAD_FEATURE_OP_SPLIT);
        sp.target = 0;
        sp.a = {0.0, 0.0, 7.0};
        sp.b = {0.0, 0.0, 1.0};
        sp.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE;
        ops.push_back(sp);
        assert_parity_with_occt(ops, -1, 1e-4, 1e-4, 64u);

        ops[1].flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
        assert_parity_with_occt(ops, -1, 1e-4, 1e-4, 64u);

        // Oblique plane (1, 1, 1) through (2, 0, 10)
        ops[1].a = {2.0, 0.0, 10.0};
        ops[1].b = {1.0, 1.0, 1.0};
        ops[1].flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
        assert_parity_with_occt(ops, -1, 1e-4, 1e-4, 64u);
    }

    // 2. Circular flange with 6-hole counterbored bolt circle + half-flange split trim
    {
        std::vector<cad_feature_op> ops;
        auto disc = make_op(CAD_FEATURE_OP_CYLINDER);
        disc.a = {0.0, 0.0, 0.0};
        disc.b = {0.0, 0.0, 1.0};
        disc.p0 = 0.0;
        disc.p1 = 12.0;
        disc.p2 = 40.0;
        ops.push_back(disc);

        int cur = 0;
        const double bcr = 28.0;
        for (int k = 0; k < 6; ++k) {
            const double ang = (static_cast<double>(k) * 60.0) * (kPi / 180.0);
            auto h = make_op(CAD_FEATURE_OP_HOLE);
            h.target = cur;
            h.flags = CAD_FEATURE_HOLE_FLAG_COUNTERBORE;
            h.a = {bcr * std::cos(ang), bcr * std::sin(ang), 12.5};
            h.b = {0.0, 0.0, -1.0};
            h.p0 = 0.0;
            h.p1 = 13.0;
            h.p2 = 3.0;
            h.p3 = 5.5;
            h.c = {4.0, 0.5, 0.0};
            cur = static_cast<int>(ops.size());
            ops.push_back(h);
        }

        auto sp = make_op(CAD_FEATURE_OP_SPLIT);
        sp.target = cur;
        sp.a = {0.0, 0.0, 0.0};
        sp.b = {0.0, 1.0, 0.0};
        sp.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE;
        ops.push_back(sp);

        assert_parity_with_occt(ops, -1, 5e-3, 1e-2, 64u);
    }

    // 3. Manifold empty split rejection & invalid argument validation (0 leaks)
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {20.0, 20.0, 10.0};
        ops.push_back(box);

        auto sp = make_op(CAD_FEATURE_OP_SPLIT);
        sp.target = 0;
        sp.a = {0.0, 0.0, 25.0};
        sp.b = {0.0, 0.0, 1.0};
        ops.push_back(sp);

        cad_mesh mesh = 0;
        cad_feature_mesh_summary summary = {};
        assert(cad_feature_graph_execute_manifold_mesh(ops.data(), 2u, -1, 0, 64u, &mesh, &summary)
            == CAD_ERROR_OPERATION_FAILED);
        assert(mesh == 0);

        ops[1].a = {0.0, 0.0, 5.0};
        ops[1].b = {0.0, 0.0, 0.0};
        assert(cad_feature_graph_execute_manifold_mesh(ops.data(), 2u, -1, 0, 64u, &mesh, &summary)
            == CAD_ERROR_INVALID_ARGUMENT);
        assert(mesh == 0);
    }

    assert_zero_handles();
}

void test_import_mesh_post_machining() {
    // 1. Build a watertight 20x10x10 raw box mesh at index 0, scale by 2.0 (-> 40x20x20),
    //    place at origin (10, 5, 0), drill a through-all R=4 hole, and split at z=12 (keep negative)!
    const std::vector<double> mesh_xyz = {
        0.0, 0.0, 0.0,   20.0, 0.0, 0.0,   20.0, 10.0, 0.0,   0.0, 10.0, 0.0,
        0.0, 0.0, 10.0,  20.0, 0.0, 10.0,  20.0, 10.0, 10.0,  0.0, 10.0, 10.0
    };
    const std::vector<std::uint32_t> mesh_indices = {
        0u, 2u, 1u,  0u, 3u, 2u,
        4u, 5u, 6u,  4u, 6u, 7u,
        0u, 1u, 5u,  0u, 5u, 4u,
        2u, 3u, 7u,  2u, 7u, 6u,
        0u, 4u, 7u,  0u, 7u, 3u,
        1u, 2u, 6u,  1u, 6u, 5u
    };
    std::vector<cad_feature_op> ops;
    auto imp = make_op(CAD_FEATURE_OP_IMPORT_MESH);
    imp.a = {10.0, 5.0, 0.0};
    imp.p0 = 0.0;
    imp.p1 = 2.0;
    imp.p2 = 0.0;
    imp.profile_loop_offset = 8u;
    imp.profile_loop_count = 36u;
    ops.push_back(imp);

    auto hole = make_op(CAD_FEATURE_OP_HOLE);
    hole.target = 0;
    hole.a = {30.0, 15.0, 20.5};
    hole.b = {0.0, 0.0, -1.0};
    hole.p0 = 0.0;
    hole.p1 = 21.0;
    hole.p2 = 4.0;
    ops.push_back(hole);

    auto sp = make_op(CAD_FEATURE_OP_SPLIT);
    sp.target = 1;
    sp.a = {0.0, 0.0, 12.0};
    sp.b = {0.0, 0.0, 1.0};
    sp.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
    ops.push_back(sp);

    const cad_feature_mesh_options opts = {-1, 0u, 64u, 0u};
    cad_mesh mesh = 0;
    cad_feature_mesh_summary summary = {};
    assert(cad_feature_graph_execute_manifold_mesh_with_inputs(
        ops.data(), static_cast<std::uint32_t>(ops.size()),
        nullptr, 0u, nullptr, 0u, nullptr, 0u,
        mesh_xyz.data(), static_cast<std::uint32_t>(mesh_xyz.size()),
        mesh_indices.data(), static_cast<std::uint32_t>(mesh_indices.size()),
        &opts, &mesh, &summary) == CAD_OK);
    assert(mesh != 0);
    assert(summary.watertight == 1u);
    assert(summary.skipped_brep_ops == 0u);
    const double expected_vol = (40.0 * 20.0 - kPi * 16.0) * 12.0;
    assert(std::abs(summary.volume - expected_vol) / expected_vol < 0.005);
    assert(std::abs(summary.bounds.min.x - 10.0) < 1e-4);
    assert(std::abs(summary.bounds.max.x - 50.0) < 1e-4);
    assert(std::abs(summary.bounds.min.y - 5.0) < 1e-4);
    assert(std::abs(summary.bounds.max.y - 25.0) < 1e-4);
    assert(std::abs(summary.bounds.min.z - 0.0) < 1e-4);
    assert(std::abs(summary.bounds.max.z - 12.0) < 1e-4);
    cad_mesh_destroy(mesh);

    // 2. Out-of-range slice offset and non-positive scale rejected cleanly
    ops[0].p0 = 24.0;
    mesh = 0;
    assert(cad_feature_graph_execute_manifold_mesh_with_inputs(
        ops.data(), 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u,
        mesh_xyz.data(), static_cast<std::uint32_t>(mesh_xyz.size()),
        mesh_indices.data(), static_cast<std::uint32_t>(mesh_indices.size()),
        &opts, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
    assert(mesh == 0);

    ops[0].p0 = 0.0;
    ops[0].p1 = 0.0;
    assert(cad_feature_graph_execute_manifold_mesh_with_inputs(
        ops.data(), 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u,
        mesh_xyz.data(), static_cast<std::uint32_t>(mesh_xyz.size()),
        mesh_indices.data(), static_cast<std::uint32_t>(mesh_indices.size()),
        &opts, &mesh, &summary) == CAD_ERROR_INVALID_ARGUMENT);
    assert(mesh == 0);

    assert_zero_handles();
}

// A graph with its side tables, and what running it gives.
struct Graph {
    std::vector<cad_feature_op> ops;
    std::vector<double> profile_xy;
    std::vector<cad_feature_profile_loop> loops;
    std::vector<double> path_xyz;
    std::vector<double> mesh_xyz;
    std::vector<std::uint32_t> mesh_indices;

    std::int32_t add(cad_feature_op op) {
        ops.push_back(op);
        return static_cast<std::int32_t>(ops.size()) - 1;
    }
};

struct RunOutput {
    std::vector<unsigned char> streams[5]; // vertices, normals, indices, edge segments, edge ids
    std::vector<cad_mesh_face_range> ranges;
    cad_feature_mesh_summary summary = {};
    cad_manifold_cache_stats stats = {};
    double ms = 0.0;
};

cad_result run_graph(
    const Graph& graph, const cad_feature_mesh_options& options, const cad_manifold_cache* cache, RunOutput& out) {
    out = {};
    const auto size = [](const auto& table) { return static_cast<std::uint32_t>(table.size()); };
    cad_mesh mesh = 0;
    cad_manifold_cached_result cached = {};
    const auto start = std::chrono::steady_clock::now();
    const cad_result result = cache != nullptr
        ? cad_feature_graph_execute_manifold_cached(
            *cache, graph.ops.data(), size(graph.ops), graph.profile_xy.data(), size(graph.profile_xy),
            graph.loops.data(), size(graph.loops), graph.path_xyz.data(), size(graph.path_xyz),
            graph.mesh_xyz.data(), size(graph.mesh_xyz), graph.mesh_indices.data(), size(graph.mesh_indices),
            &options, &mesh, &cached)
        : cad_feature_graph_execute_manifold_mesh_with_inputs(
            graph.ops.data(), size(graph.ops), graph.profile_xy.data(), size(graph.profile_xy),
            graph.loops.data(), size(graph.loops), graph.path_xyz.data(), size(graph.path_xyz),
            graph.mesh_xyz.data(), size(graph.mesh_xyz), graph.mesh_indices.data(), size(graph.mesh_indices),
            &options, &mesh, &out.summary);
    out.ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    if (cache != nullptr) {
        out.summary = cached.summary;
        out.stats = cached.stats;
    }
    if (result != CAD_OK) {
        assert(mesh == 0);
        assert(out.stats.reused_ops == 0u && out.stats.executed_ops == 0u && out.stats.cache_hit == 0u);
        return result;
    }
    using Copy = cad_result (*)(cad_mesh, uint8_t*, uint32_t*);
    const Copy copies[5] = {
        cad_mesh_copy_vertices_bytes, cad_mesh_copy_normals_bytes, cad_mesh_copy_indices_bytes,
        cad_mesh_copy_edge_segments_bytes, cad_mesh_copy_edge_ids_bytes};
    for (int k = 0; k < 5; ++k) {
        std::uint32_t bytes = 0;
        static_cast<void>(copies[k](mesh, nullptr, &bytes));
        out.streams[k].resize(bytes);
        if (bytes > 0u) assert(copies[k](mesh, out.streams[k].data(), &bytes) == CAD_OK);
    }
    std::uint32_t ranges = 0;
    assert(cad_mesh_face_range_count(mesh, &ranges) == CAD_OK);
    out.ranges.resize(ranges);
    for (std::uint32_t k = 0; k < ranges; ++k) {
        assert(cad_mesh_face_range_at(mesh, k, &out.ranges[k]) == CAD_OK);
    }
    validate_mesh_buffers(mesh, out.summary);
    cad_mesh_destroy(mesh);
    return CAD_OK;
}

void assert_same_bits(const RunOutput& a, const RunOutput& b) {
    for (int k = 0; k < 5; ++k) assert(!a.streams[k].empty() && a.streams[k] == b.streams[k]);
    assert(a.ranges.size() == b.ranges.size());
    assert(std::memcmp(a.ranges.data(), b.ranges.data(), a.ranges.size() * sizeof(cad_mesh_face_range)) == 0);
    assert(std::memcmp(&a.summary, &b.summary, sizeof(a.summary)) == 0);
}

// Run `graph` through `cache` and check it against a run without one.
RunOutput run_cached(const Graph& graph, const cad_feature_mesh_options& options, cad_manifold_cache cache) {
    RunOutput plain;
    RunOutput cached;
    assert(run_graph(graph, options, nullptr, plain) == CAD_OK);
    assert(run_graph(graph, options, &cache, cached) == CAD_OK);
    assert_same_bits(plain, cached);
    assert(cached.stats.reused_ops + cached.stats.executed_ops == graph.ops.size());
    assert(cached.stats.cache_hit == (cached.stats.reused_ops > 0u ? 1u : 0u));
    return cached;
}

bool has_face_of(const RunOutput& run, std::int32_t op) {
    return std::any_of(run.ranges.begin(), run.ranges.end(), [op](const cad_mesh_face_range& range) {
        return range.face_index == static_cast<std::uint32_t>(op);
    });
}

cad_feature_op make_box(cad_vec3 corner, cad_vec3 size) {
    auto op = make_op(CAD_FEATURE_OP_BOX);
    op.a = corner;
    op.b = size;
    return op;
}

cad_feature_op make_hole(std::int32_t target, double x, double y, double depth, double radius) {
    auto op = make_op(CAD_FEATURE_OP_HOLE);
    op.target = target;
    op.a = {x, y, 11.0};
    op.b = {0.0, 0.0, -1.0};
    op.p1 = depth;
    op.p2 = radius;
    return op;
}

// A 160 x 120 x 10 plate with `holes` (at most 12) through holes: ops 0..holes.
Graph drilled_plate(int holes) {
    Graph graph;
    graph.add(make_box({-80.0, -60.0, 0.0}, {160.0, 120.0, 10.0}));
    for (int k = 0; k < holes; ++k) {
        graph.add(make_hole(k, -60.0 + 40.0 * (k % 4), -40.0 + 40.0 * (k / 4), 12.0, 4.0));
    }
    return graph;
}

// A square boss of half width `half`, drawn in the profile tables, extruded `height` from the top of `target`.
std::int32_t add_boss(Graph& graph, std::int32_t target, double half, double height) {
    auto boss = make_op(CAD_FEATURE_OP_EXTRUDE);
    boss.a = {20.0, 20.0, 9.0};
    boss.b = {1.0, 0.0, 0.0};
    boss.c = {0.0, 0.0, 1.0};
    boss.p0 = height + 1.0;
    boss.profile_loop_offset = static_cast<std::uint32_t>(graph.loops.size());
    boss.profile_loop_count = 1u;
    graph.loops.push_back({4u, 0u, 0.0});
    for (const double v : {-half, -half, half, -half, half, half, -half, half}) graph.profile_xy.push_back(v);
    auto fuse = make_op(CAD_FEATURE_OP_FUSE);
    fuse.tool = graph.add(boss);
    fuse.target = target;
    return graph.add(fuse);
}

constexpr cad_feature_mesh_options kDragOptions = {
    -1, CAD_FEATURE_GRAPH_FLAG_LOD_PREVIEW | CAD_FEATURE_GRAPH_FLAG_FACE_OP_IDS, 0u, 0u};

// Drag one tail feature at a time: only its own ops may run, and the mesh must not show it.
void test_prefix_cache_drag_parity() {
    enum class Tail { Boss, Hole, Chamfer, Fillet, Shell, Draft };
    for (const Tail tail : {Tail::Boss, Tail::Hole, Tail::Chamfer, Tail::Fillet, Tail::Shell, Tail::Draft}) {
        cad_manifold_cache cache = 0;
        assert(cad_manifold_cache_create(&cache) == CAD_OK);
        const int holes = tail == Tail::Shell || tail == Tail::Draft ? 1 : 4;
        double last_volume = 0.0;
        for (int step = 0; step < 4; ++step) {
            const double size = 1.0 + 0.5 * step;
            Graph graph = drilled_plate(holes);
            auto op = make_op(CAD_FEATURE_OP_CHAMFER);
            op.target = holes;
            op.p0 = size;
            std::int32_t marked = holes + 1; // the op whose faces the drag changes
            switch (tail) {
            case Tail::Boss: add_boss(graph, holes, 8.0, 10.0 * size); break;
            case Tail::Hole: graph.add(make_hole(holes, 0.0, 20.0, 3.0 * size, 5.0)); break;
            case Tail::Chamfer: op.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL; graph.add(op); break;
            case Tail::Fillet:
                op.opcode = CAD_FEATURE_OP_FILLET;
                op.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
                graph.add(op);
                break;
            case Tail::Shell:
                op.opcode = CAD_FEATURE_OP_SHELL;
                op.flags = CAD_FEATURE_FACE_SELECT_TOP;
                graph.add(op);
                break;
            case Tail::Draft:
                op.opcode = CAD_FEATURE_OP_DRAFT;
                op.b = {0.0, 0.0, 1.0};
                graph.add(op);
                marked = 0;
                break;
            }
            const RunOutput run = run_cached(graph, kDragOptions, cache);
            assert(run.summary.skipped_brep_ops == 0u);
            assert(run.stats.reused_ops == (step == 0 ? 0u : static_cast<std::uint32_t>(holes) + 1u));
            assert(run.summary.volume != last_volume);
            last_volume = run.summary.volume;
            assert(has_face_of(run, 0) && has_face_of(run, 1) && has_face_of(run, marked));
            for (const auto& range : run.ranges) assert(range.face_index < graph.ops.size());
        }
        cad_manifold_cache_destroy(cache);
    }
    assert_zero_handles();
}

void test_prefix_cache_invalidation() {
    cad_manifold_cache cache = 0;
    assert(cad_manifold_cache_create(&cache) == CAD_OK);
    Graph graph = drilled_plate(4);
    const std::int32_t boss = add_boss(graph, 4, 8.0, 10.0);
    graph.add(make_hole(boss, 60.0, 40.0, 5.0, 3.0));
    const auto reused = [&](const cad_feature_mesh_options& options) {
        return run_cached(graph, options, cache).stats.reused_ops;
    };
    const auto all = static_cast<std::uint32_t>(graph.ops.size());
    assert(reused(kDragOptions) == 0u);
    assert(reused(kDragOptions) == all);

    // An earlier op, down to the sign of a zero.
    graph.ops[2].p2 = 5.0;
    assert(reused(kDragOptions) == 2u);
    graph.ops[1].p0 = -0.0;
    assert(reused(kDragOptions) == 1u);
    graph.ops[0].b.z = 10.5;
    assert(reused(kDragOptions) == 0u);

    // Level of detail, segments and flags.
    cad_feature_mesh_options options = kDragOptions;
    options.flags = CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY | CAD_FEATURE_GRAPH_FLAG_FACE_OP_IDS;
    assert(reused(options) == 0u);
    options.circular_segments = 24u;
    assert(reused(options) == 0u);
    options.circular_segments = 25u;
    assert(reused(options) == 0u);
    options.flags = CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY;
    assert(reused(options) == 0u);
    assert(reused(options) == all);

    // Side tables: the profile the boss reads, and one no op reads.
    graph.profile_xy[0] -= 1.0;
    assert(reused(options) == 5u);
    graph.path_xyz = {1.0, 2.0, 3.0};
    assert(reused(options) == all);

    // Dropping and adding ops at the end.
    const cad_feature_op last = graph.ops.back();
    graph.ops.pop_back();
    assert(reused(options) == all - 1u);
    graph.ops.push_back(last);
    assert(reused(options) == all - 1u);

    // A failed run, whether the graph is invalid or an op fails, leaves the cache alone.
    RunOutput failed;
    Graph broken = graph;
    broken.ops.back().p2 = -1.0;
    assert(run_graph(broken, options, &cache, failed) == CAD_ERROR_INVALID_ARGUMENT);
    broken = graph;
    auto split = make_op(CAD_FEATURE_OP_SPLIT);
    split.target = static_cast<std::int32_t>(all) - 1;
    split.a = {0.0, 0.0, 500.0};
    split.b = {0.0, 0.0, 1.0};
    broken.ops[1].p2 = 2.0;
    broken.add(split);
    assert(run_graph(broken, options, &cache, failed) == CAD_ERROR_OPERATION_FAILED);
    assert(reused(options) == all);

    // Lofts read their stations, sweeps their path, and mesh ops their triangles.
    Graph loft;
    auto op = make_op(CAD_FEATURE_OP_LOFT);
    op.b = {1.0, 0.0, 0.0};
    op.c = {0.0, 0.0, 1.0};
    op.profile_loop_count = 2u;
    loft.add(op);
    loft.loops = {{4u, 0u, 0.0}, {4u, 0u, 10.0}};
    loft.profile_xy = {-5, -5, 5, -5, 5, 5, -5, 5, -3, -3, 3, -3, 3, 3, -3, 3};
    Graph sweep;
    op = make_op(CAD_FEATURE_OP_SWEEP);
    op.p1 = 3.0;
    op.profile_loop_count = 1u;
    sweep.add(op);
    sweep.loops = {{4u, 0u, 0.0}};
    sweep.profile_xy = {-1, -1, 1, -1, 1, 1, -1, 1};
    sweep.path_xyz = {0, 0, 0, 0, 0, 20, 15, 0, 30};
    Graph input;
    input.add(make_op(CAD_FEATURE_OP_MESH_INPUT));
    input.mesh_xyz = {0, 0, 0, 10, 0, 0, 0, 10, 0, 0, 0, 10};
    input.mesh_indices = {0, 2, 1, 0, 1, 3, 1, 2, 3, 0, 3, 2};
    for (Graph* table : {&loft, &sweep, &input}) {
        assert(run_cached(*table, options, cache).stats.reused_ops == 0u);
        assert(run_cached(*table, options, cache).stats.reused_ops == 1u);
        if (table == &loft) table->loops[1].station_z = 12.0;
        if (table == &sweep) table->path_xyz[8] = 32.0;
        if (table == &input) table->mesh_xyz[11] = 12.0;
        assert(run_cached(*table, options, cache).stats.reused_ops == 0u);
    }

    // Clearing keeps the handle; destroying retires it.
    assert(cad_manifold_cache_clear(cache) == CAD_OK);
    assert(run_cached(input, options, cache).stats.reused_ops == 0u);
    cad_resource_counts counts = {};
    assert(cad_resource_counts_get(&counts) == CAD_OK && counts.manifold_cache_count == 1u);
    cad_manifold_cache_destroy(cache);
    cad_manifold_cache_destroy(cache);
    assert(cad_manifold_cache_clear(cache) == CAD_ERROR_INVALID_HANDLE);
    assert(run_graph(input, options, &cache, failed) == CAD_ERROR_INVALID_HANDLE);
    cad_manifold_cache reborn = 0;
    assert(cad_manifold_cache_create(&reborn) == CAD_OK && reborn != cache);
    cad_manifold_cache_destroy(reborn);
    assert(cad_manifold_cache_create(nullptr) == CAD_ERROR_INVALID_ARGUMENT);
    assert_zero_handles();
}

// A base and a lid cut from the same master: asking for the other one runs nothing.
void test_prefix_cache_multi_body() {
    cad_manifold_cache cache = 0;
    assert(cad_manifold_cache_create(&cache) == CAD_OK);
    Graph graph = drilled_plate(4);
    auto split = make_op(CAD_FEATURE_OP_SPLIT);
    split.target = 4;
    split.a = {0.0, 0.0, 6.0};
    split.b = {0.0, 0.0, 1.0};
    split.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
    const std::int32_t base = graph.add(split);
    split.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE;
    const std::int32_t lid = graph.add(split);
    cad_feature_mesh_options options = kDragOptions;
    options.output_op_index = base;
    const RunOutput first = run_cached(graph, options, cache);
    assert(first.stats.executed_ops == graph.ops.size());
    // Op 2 is inside the run of holes, so its solid is first asked for here.
    for (const std::int32_t output : {lid, base, 2, lid, -1}) {
        options.output_op_index = output;
        const RunOutput run = run_cached(graph, options, cache);
        assert(run.stats.executed_ops == 0u && run.stats.reused_ops == graph.ops.size());
        if (output == lid) assert(near(run.summary.bounds.min.z, 6.0, 1e-9));
        if (output == base) assert_same_bits(run, first);
    }
    cad_manifold_cache_destroy(cache);
    assert_zero_handles();
}

// Runs, clears and a destroy from several threads at once.
void test_prefix_cache_threads() {
    cad_manifold_cache cache = 0;
    assert(cad_manifold_cache_create(&cache) == CAD_OK);
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; ++t) {
        threads.emplace_back([t, cache]() {
            for (int step = 0; step < 6; ++step) {
                Graph graph = drilled_plate(3);
                graph.add(make_hole(3, 0.0, 20.0, 2.0 + t + step, 5.0));
                static_cast<void>(run_cached(graph, kDragOptions, cache));
                if (t == 0 && step % 2 == 1) assert(cad_manifold_cache_clear(cache) == CAD_OK);
            }
        });
    }
    for (auto& thread : threads) thread.join();
    std::thread run([cache]() {
        RunOutput out;
        const cad_result result = run_graph(drilled_plate(12), kDragOptions, &cache, out);
        assert(result == CAD_OK || result == CAD_ERROR_INVALID_HANDLE);
    });
    cad_manifold_cache_destroy(cache);
    run.join();
    assert_zero_handles();
}

void benchmark_prefix_cached_drag() {
    enum class Tail { Hole, Boss, Fillet, Chamfer };
    for (const auto& [tail, name] : {
             std::pair{Tail::Hole, "13th hole"}, std::pair{Tail::Boss, "boss"},
             std::pair{Tail::Fillet, "fillet"}, std::pair{Tail::Chamfer, "chamfer"}}) {
        cad_manifold_cache cache = 0;
        assert(cad_manifold_cache_create(&cache) == CAD_OK);
        std::vector<double> plain_ms;
        std::vector<double> cached_ms;
        for (int frame = 0; frame <= 10; ++frame) {
            Graph graph = drilled_plate(12);
            if (tail == Tail::Boss) {
                add_boss(graph, 12, 8.0, 5.0 + frame);
            } else if (tail == Tail::Hole) {
                graph.add(make_hole(12, 40.0, 20.0, 2.0 + 0.5 * frame, 5.0));
            } else {
                auto op = make_op(tail == Tail::Fillet ? CAD_FEATURE_OP_FILLET : CAD_FEATURE_OP_CHAMFER);
                op.target = 12;
                op.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
                op.p0 = 1.0 + 0.25 * frame;
                graph.add(op);
            }
            RunOutput plain;
            RunOutput cached;
            assert(run_graph(graph, kDragOptions, nullptr, plain) == CAD_OK);
            assert(run_graph(graph, kDragOptions, &cache, cached) == CAD_OK);
            assert_same_bits(plain, cached);
            if (frame == 0) continue; // fills the cache
            assert(cached.stats.reused_ops >= 12u && cached.stats.executed_ops <= 2u);
            plain_ms.push_back(plain.ms);
            cached_ms.push_back(cached.ms);
        }
        cad_manifold_cache_destroy(cache);
        const auto median = [](std::vector<double>& values) {
            std::nth_element(values.begin(), values.begin() + values.size() / 2, values.end());
            return values[values.size() / 2];
        };
        const double plain = median(plain_ms);
        const double cached = median(cached_ms);
        std::cout << std::fixed << std::setprecision(2) << "12-hole plate, dragging a " << name << ": uncached "
                  << plain << " ms, cached " << cached << " ms per frame, " << plain / cached << "x\n";
        assert(cached < plain);
    }
    assert_zero_handles();
}

} // namespace

int main() {
    test_box_csg_exact_parity();
    test_curved_ops_parity();
    test_extrude_and_revolve_parity();
    test_linear_and_circular_patterns_parity();
    test_presolved_sketch_pad_pocket_and_hardening();
    test_loft_parity_and_tagged_fillet();
    test_sweep_parity_and_tagged_shell();
    test_mirror_drafted_extrude_and_draft();
    test_helix_and_rib_parity();
    test_counterbore_countersink_and_thread_parity();
    test_split_and_bolt_circle_parity();
    test_import_mesh_post_machining();
    test_brep_ops_skipped_and_strict_mode();
    test_error_paths_and_concurrency();
    test_prefix_cache_drag_parity();
    test_prefix_cache_invalidation();
    test_prefix_cache_multi_body();
    test_prefix_cache_threads();
    benchmark_occt_vs_manifold();
    benchmark_prefix_cached_drag();
    std::cout << "cadkit-manifold-feature-graph-smoke passed\n";
    return 0;
}
