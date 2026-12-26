#include "cadkit.h"

#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <string>
#include <thread>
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

void assert_zero_handles() {
    cad_resource_counts counts{};
    assert(cad_resource_counts_get(&counts) == CAD_OK);
    assert(counts.shape_count == 0);
    assert(counts.mesh_count == 0);
    assert(counts.operation_count == 0);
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

void assert_parity_with_occt(
    const std::vector<cad_feature_op>& ops,
    std::int32_t output_op_index,
    double bounds_tol,
    double vol_rel_tol,
    std::uint32_t circular_segments = 0u) {
    assert_zero_handles();

    // 1. Run Manifold backend first and confirm zero OCCT shapes allocated.
    cad_mesh mesh = 0;
    cad_feature_mesh_summary summary{};
    assert(cad_feature_graph_execute_manifold_mesh(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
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

    // 2. Run OCCT backend on the exact same op buffer.
    cad_shape shape = 0;
    assert(cad_feature_graph_execute(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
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

void test_brep_ops_passthrough_and_strict_mode() {
    std::vector<cad_feature_op> ops;
    auto box = make_op(CAD_FEATURE_OP_BOX);
    box.a = {0.0, 0.0, 0.0};
    box.b = {20.0, 30.0, 10.0};
    ops.push_back(box);

    auto fillet = make_op(CAD_FEATURE_OP_FILLET_ALL);
    fillet.target = 0;
    fillet.p0 = 1.5;
    ops.push_back(fillet);

    auto chamfer = make_op(CAD_FEATURE_OP_CHAMFER_ALL);
    chamfer.target = 1;
    chamfer.p0 = 0.5;
    ops.push_back(chamfer);

    // 1. Default fast-preview mode: skips B-Rep ops and reports skipped_brep_ops == 2.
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
    assert(summary.skipped_brep_ops == 2u);
    assert(near(summary.volume, 20.0 * 30.0 * 10.0, 1e-4));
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
    assert(std::string(cad_last_error()).find("fillet_all") != std::string::npos);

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

} // namespace

int main() {
    test_box_csg_exact_parity();
    test_curved_ops_parity();
    test_brep_ops_passthrough_and_strict_mode();
    test_error_paths_and_concurrency();
    benchmark_occt_vs_manifold();
    std::cout << "cadkit-manifold-feature-graph-smoke passed\n";
    return 0;
}
