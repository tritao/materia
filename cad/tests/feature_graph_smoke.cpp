#include "cadkit.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <iostream>
#include <limits>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;

bool near(double actual, double expected, double tol = 0.05) {
    return std::abs(actual - expected) <= tol;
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
}

void test_primitives_and_booleans() {
    // Box 40x40x10 centered X/Y, z in [0,10] + Cylinder boss r=12 z=[10,22] + Fuse + Hole d=10 + Notch box + Cut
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

    cad_shape out = 0;
    assert(cad_feature_graph_execute(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        "bp-body\nbp-boss\nbp-joined\nbp-bore\nbp-notch\nbp-final",
        -1,
        CAD_FEATURE_GRAPH_FLAG_NONE,
        &out) == CAD_OK);
    assert(out != 0);

    // Exactly 1 live shape handle (zero intermediate handles allocated!).
    cad_resource_counts counts{};
    assert(cad_resource_counts_get(&counts) == CAD_OK);
    assert(counts.shape_count == 1);
    assert(counts.operation_count == 0);

    double vol = 0.0;
    assert(cad_shape_volume(out, &vol) == CAD_OK);
    const double expected_vol = 40.0 * 40.0 * 10.0 + kPi * 144.0 * 12.0 - kPi * 25.0 * 22.0 - 5.0 * 10.0 * 10.0;
    assert(near(vol, expected_vol, 0.1));

    cad_bounds bounds{};
    assert(cad_shape_bounds(out, &bounds) == CAD_OK);
    assert(near(bounds.min.x, -20.0, 1e-4));
    assert(near(bounds.max.x, 20.0, 1e-4));
    assert(near(bounds.min.y, -20.0, 1e-4));
    assert(near(bounds.max.y, 20.0, 1e-4));
    assert(near(bounds.min.z, 0.0, 1e-4));
    assert(near(bounds.max.z, 22.0, 1e-4));

    cad_shape_destroy(out);
    assert_zero_handles();
}

void test_common_translate_transform_sphere_finish() {
    // Common of two overlapping boxes: [0,20]^3 ∩ [10,30]x[0,20]x[0,20] -> 10x20x20 = 4000,
    // then translate by (5, -2, 3), then chamfer 1mm.
    std::vector<cad_feature_op> ops;

    auto b0 = make_op(CAD_FEATURE_OP_BOX);
    b0.a = {0.0, 0.0, 0.0};
    b0.b = {20.0, 20.0, 20.0};
    ops.push_back(b0);

    auto b1 = make_op(CAD_FEATURE_OP_BOX);
    b1.a = {10.0, 0.0, 0.0};
    b1.b = {20.0, 20.0, 20.0};
    ops.push_back(b1);

    auto common = make_op(CAD_FEATURE_OP_COMMON);
    common.target = 0;
    common.tool = 1;
    ops.push_back(common);

    auto moved = make_op(CAD_FEATURE_OP_TRANSLATE);
    moved.target = 2;
    moved.a = {5.0, -2.0, 3.0};
    ops.push_back(moved);

    cad_shape out = 0;
    assert(cad_feature_graph_execute(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        "",
        -1,
        CAD_FEATURE_GRAPH_FLAG_UNNAMED,
        &out) == CAD_OK);

    double vol = 0.0;
    assert(cad_shape_volume(out, &vol) == CAD_OK);
    assert(near(vol, 4000.0, 1e-3));

    cad_bounds bounds{};
    assert(cad_shape_bounds(out, &bounds) == CAD_OK);
    assert(near(bounds.min.x, 15.0, 1e-4));
    assert(near(bounds.max.x, 25.0, 1e-4));
    assert(near(bounds.min.y, -2.0, 1e-4));
    assert(near(bounds.max.y, 18.0, 1e-4));
    assert(near(bounds.min.z, 3.0, 1e-4));
    assert(near(bounds.max.z, 23.0, 1e-4));
    cad_shape_destroy(out);

    // Transform (+90 deg around Z: x'=(0,1,0), z'=(0,0,1)) + Fillet + Sphere
    std::vector<cad_feature_op> ops2;
    auto box = make_op(CAD_FEATURE_OP_BOX);
    box.a = {0.0, 0.0, 0.0};
    box.b = {10.0, 20.0, 30.0};
    ops2.push_back(box);

    auto xform = make_op(CAD_FEATURE_OP_TRANSFORM);
    xform.target = 0;
    xform.a = {100.0, 0.0, 0.0};
    xform.b = {0.0, 1.0, 0.0};
    xform.c = {0.0, 0.0, 1.0};
    ops2.push_back(xform);

    auto fillet = make_op(CAD_FEATURE_OP_FILLET);
    fillet.target = 1;
    fillet.p0 = 1.0;
    ops2.push_back(fillet);

    cad_shape out2 = 0;
    assert(cad_feature_graph_execute(
        ops2.data(), static_cast<std::uint32_t>(ops2.size()), "", -1, 0, &out2) == CAD_OK);
    assert(cad_shape_volume(out2, &vol) == CAD_OK);
    assert(vol > 5000.0 && vol < 6000.0);
    cad_shape_destroy(out2);

    auto sph = make_op(CAD_FEATURE_OP_SPHERE);
    sph.a = {1.0, 2.0, 3.0};
    sph.p0 = 5.0;
    cad_shape out3 = 0;
    assert(cad_feature_graph_execute(&sph, 1, "", -1, 0, &out3) == CAD_OK);
    assert(cad_shape_volume(out3, &vol) == CAD_OK);
    assert(near(vol, (4.0 / 3.0) * kPi * 125.0, 0.1));
    cad_shape_destroy(out3);

    assert_zero_handles();
}

void test_batch_exports_compound() {
    // 3 unconsumed solids -> compound result + export op 0 ("flange")
    std::vector<cad_feature_op> ops;
    auto flange = make_op(CAD_FEATURE_OP_BOX);
    flange.a = {-30.0, -30.0, -6.0};
    flange.b = {60.0, 60.0, 6.0};
    ops.push_back(flange);

    auto body = make_op(CAD_FEATURE_OP_BOX);
    body.a = {-30.0, -30.0, -86.0};
    body.b = {60.0, 60.0, 80.0};
    ops.push_back(body);

    auto shaft = make_op(CAD_FEATURE_OP_CYLINDER);
    shaft.a = {0.0, 0.0, 0.0};
    shaft.b = {0.0, 0.0, 1.0};
    shaft.p0 = 0.0;
    shaft.p1 = 30.0;
    shaft.p2 = 7.0;
    ops.push_back(shaft);

    const std::uint32_t export_indices[1] = {0};
    cad_feature_batch batch = 0;
    assert(cad_feature_graph_execute_batch(
        ops.data(),
        static_cast<std::uint32_t>(ops.size()),
        "bp-flange\nbp-body\nbp-shaft",
        -1,
        CAD_FEATURE_GRAPH_FLAG_NONE,
        export_indices,
        1,
        &batch) == CAD_OK);
    assert(batch != 0);

    std::uint32_t export_count = 0;
    assert(cad_feature_batch_export_count(batch, &export_count) == CAD_OK);
    assert(export_count == 1);

    cad_bounds bounds{};
    assert(cad_feature_batch_bounds(batch, &bounds) == CAD_OK);
    assert(near(bounds.min.z, -86.0, 1e-4));
    assert(near(bounds.max.z, 30.0, 1e-4));

    cad_shape result = 0;
    cad_shape exported_flange = 0;
    assert(cad_feature_batch_result_shape(batch, &result) == CAD_OK);
    assert(cad_feature_batch_export_shape_at(batch, 0, &exported_flange) == CAD_OK);
    cad_feature_batch_destroy(batch);

    double total_vol = 0.0;
    double flange_vol = 0.0;
    assert(cad_shape_volume(result, &total_vol) == CAD_OK);
    assert(cad_shape_volume(exported_flange, &flange_vol) == CAD_OK);
    assert(near(flange_vol, 60.0 * 60.0 * 6.0, 0.1));
    assert(near(total_vol, 60.0 * 60.0 * 86.0 + kPi * 49.0 * 30.0, 0.2));

    cad_shape_destroy(result);
    cad_shape_destroy(exported_flange);
    assert_zero_handles();
}

void test_error_paths_zero_leaks() {
    cad_shape out = 0;

    // Empty op array
    assert(cad_feature_graph_execute(nullptr, 0, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
    assert(out == 0);

    // Invalid opcode
    auto bad_opcode = make_op(999);
    assert(cad_feature_graph_execute(&bad_opcode, 1, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
    assert(std::strlen(cad_last_error()) > 0);
    assert(out == 0);

    // Out-of-range target index
    auto bad_index = make_op(CAD_FEATURE_OP_CUT);
    bad_index.target = 0;
    bad_index.tool = 5;
    assert(cad_feature_graph_execute(&bad_index, 1, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
    assert(out == 0);

    // Degenerate box
    auto bad_box = make_op(CAD_FEATURE_OP_BOX);
    bad_box.b = {10.0, 0.0, 10.0};
    assert(cad_feature_graph_execute(&bad_box, 1, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
    assert(out == 0);

    // Empty solid (larger box completely cuts smaller box)
    std::vector<cad_feature_op> empty_cut;
    auto small = make_op(CAD_FEATURE_OP_BOX);
    small.a = {0.0, 0.0, 0.0};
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
    assert(cad_feature_graph_execute(
        empty_cut.data(), static_cast<std::uint32_t>(empty_cut.size()), "", -1, 0, &out) == CAD_ERROR_OPERATION_FAILED);
    assert(std::string(cad_last_error()).find("empty solid") != std::string::npos);
    assert(out == 0);

    // Overflow / NaN validation edge cases: huge axis vectors and overflowing cylinder/hole spans
    {
        std::vector<cad_feature_op> bad_xform;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {10.0, 10.0, 10.0};
        bad_xform.push_back(box);
        auto xform = make_op(CAD_FEATURE_OP_TRANSFORM);
        xform.target = 0;
        xform.b = {1e200, 1e200, 0.0};
        xform.c = {1e200, 1e200, 0.0};
        bad_xform.push_back(xform);
        assert(cad_feature_graph_execute(
            bad_xform.data(), static_cast<std::uint32_t>(bad_xform.size()), "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }
    {
        auto huge_cyl = make_op(CAD_FEATURE_OP_CYLINDER);
        huge_cyl.b = {0.0, 0.0, 1.0};
        huge_cyl.p0 = -1e308;
        huge_cyl.p1 = 1e308;
        huge_cyl.p2 = 5.0;
        assert(cad_feature_graph_execute(&huge_cyl, 1, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        auto huge_axis = make_op(CAD_FEATURE_OP_CYLINDER);
        huge_axis.b = {1e200, 0.0, 0.0};
        huge_axis.p0 = 0.0;
        huge_axis.p1 = 10.0;
        huge_axis.p2 = 5.0;
        assert(cad_feature_graph_execute(&huge_axis, 1, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }
    // Stale feature batch handle and out-of-range export index
    {
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {10.0, 10.0, 10.0};
        const std::uint32_t exp[1] = {0};
        cad_feature_batch batch = 0;
        assert(cad_feature_graph_execute_batch(&box, 1, "b", -1, 0, exp, 1, &batch) == CAD_OK);
        assert(cad_feature_batch_export_shape_at(batch, 1, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
        cad_feature_batch_destroy(batch);
        // Double destroy is a safe no-op; subsequent queries report invalid handle.
        cad_feature_batch_destroy(batch);
        cad_bounds b{};
        std::uint32_t n = 0;
        assert(cad_feature_batch_bounds(batch, &b) == CAD_ERROR_INVALID_HANDLE);
        assert(cad_feature_batch_export_count(batch, &n) == CAD_ERROR_INVALID_HANDLE);
        assert(cad_feature_batch_result_shape(batch, &out) == CAD_ERROR_INVALID_HANDLE);
        assert(cad_feature_batch_export_shape_at(batch, 0, &out) == CAD_ERROR_INVALID_HANDLE);
    }

    assert_zero_handles();
}

void test_concurrent_batch_execution() {
    constexpr int kThreads = 4;
    constexpr int kIterations = 4;
    std::vector<std::thread> workers;
    workers.reserve(kThreads);
    for (int t = 0; t < kThreads; ++t) {
        workers.emplace_back([t]() {
            for (int iter = 0; iter < kIterations; ++iter) {
                std::vector<cad_feature_op> ops;
                auto base = make_op(CAD_FEATURE_OP_BOX);
                base.a = {static_cast<double>(t), 0.0, 0.0};
                base.b = {20.0, 20.0, 10.0};
                ops.push_back(base);

                auto hole = make_op(CAD_FEATURE_OP_HOLE);
                hole.target = 0;
                hole.a = {static_cast<double>(t) + 10.0, 10.0, 0.0};
                hole.b = {0.0, 0.0, 1.0};
                hole.p0 = -10.0;
                hole.p1 = 20.0;
                hole.p2 = 3.0;
                ops.push_back(hole);

                const std::uint32_t exports[1] = {0};
                cad_feature_batch batch = 0;
                assert(cad_feature_graph_execute_batch(
                    ops.data(),
                    static_cast<std::uint32_t>(ops.size()),
                    "base\nhole",
                    -1,
                    CAD_FEATURE_GRAPH_FLAG_NONE,
                    exports,
                    1,
                    &batch) == CAD_OK);

                cad_bounds bounds{};
                assert(cad_feature_batch_bounds(batch, &bounds) == CAD_OK);
                assert(near(bounds.min.x, static_cast<double>(t), 1e-4));

                cad_shape result = 0;
                cad_shape exported = 0;
                assert(cad_feature_batch_result_shape(batch, &result) == CAD_OK);
                assert(cad_feature_batch_export_shape_at(batch, 0, &exported) == CAD_OK);
                cad_feature_batch_destroy(batch);

                double vol = 0.0;
                assert(cad_shape_volume(result, &vol) == CAD_OK);
                assert(near(vol, 4000.0 - kPi * 9.0 * 10.0, 0.1));
                cad_shape_destroy(result);
                cad_shape_destroy(exported);
            }
        });
    }
    for (auto& w : workers) {
        w.join();
    }
    assert_zero_handles();
}

void test_extrude_and_revolve_profiles() {
    // 1. Extruded L-bracket with rectangular inner cutout hole + cylindrical bolt hole cut + bp-* naming!
    {
        // Outer L-shape: 60x50 with 30x25 cutout in top-right -> area = 60*50 - 30*25 = 2250 mm^2
        // Inner rectangular cutout: [5, 25] x [5, 20] -> area = 20*15 = 300 mm^2
        // Net profile area = 1950 mm^2, extruded height = 10 mm -> 19500 mm^3
        // Minus M6 through-hole (r = 3mm) at (45, 12.5) -> minus pi*9*10 mm^3
        std::vector<double> xy = {
            // Outer CCW (6 verts)
            0.0, 0.0,
            60.0, 0.0,
            60.0, 25.0,
            30.0, 25.0,
            30.0, 50.0,
            0.0, 50.0,
            // Inner hole (passed CCW intentionally to verify automatic winding normalization!)
            5.0, 5.0,
            25.0, 5.0,
            25.0, 20.0,
            5.0, 20.0
        };
        std::vector<std::uint32_t> loop_counts = {6u, 4u};

        std::vector<cad_feature_op> ops;
        auto ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        ext.a = {10.0, -5.0, 2.0};
        ext.b = {1.0, 0.0, 0.0};
        ext.c = {0.0, 0.0, 1.0};
        ext.p0 = 10.0;
        ext.profile_loop_offset = 0u;
        ext.profile_loop_count = 2u;
        ops.push_back(ext);

        auto bolt = make_op(CAD_FEATURE_OP_HOLE);
        bolt.target = 0;
        bolt.a = {55.0, 7.5, 0.0};
        bolt.b = {0.0, 0.0, 1.0};
        bolt.p0 = -10.0;
        bolt.p1 = 30.0;
        bolt.p2 = 3.0;
        ops.push_back(bolt);

        const auto loops = make_loops(loop_counts);
        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            xy.data(),
            static_cast<std::uint32_t>(xy.size()),
            loops.data(),
            static_cast<std::uint32_t>(loops.size()),
            nullptr,
            0u,
            "bp-bracket\nbp-bolt",
            -1,
            CAD_FEATURE_GRAPH_FLAG_NONE,
            &out) == CAD_OK);
        assert(out != 0);

        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected_vol = (2250.0 - 300.0) * 10.0 - kPi * 9.0 * 10.0;
        assert(near(vol, expected_vol, 0.05));

        cad_bounds bounds{};
        assert(cad_shape_bounds(out, &bounds) == CAD_OK);
        assert(near(bounds.min.x, 10.0, 1e-4));
        assert(near(bounds.max.x, 70.0, 1e-4));
        assert(near(bounds.min.y, -5.0, 1e-4));
        assert(near(bounds.max.y, 45.0, 1e-4));
        assert(near(bounds.min.z, 2.0, 1e-4));
        assert(near(bounds.max.z, 12.0, 1e-4));

        // Verify bp-bracket topological face names were stamped cleanly!
        std::uint32_t name_bytes = 0;
        assert(cad_shape_copy_element_names_bytes(out, CAD_SHAPE_FACE, nullptr, &name_bytes) == CAD_ERROR_BUFFER_TOO_SMALL);
        assert(name_bytes > 0);
        std::string names(name_bytes, '\0');
        assert(cad_shape_copy_element_names_bytes(
            out, CAD_SHAPE_FACE, reinterpret_cast<std::uint8_t*>(names.data()), &name_bytes) == CAD_OK);
        assert(names.find("bp-bracket:") != std::string::npos);
        assert(names.find("bp-bolt:") != std::string::npos);

        cad_shape_destroy(out);
    }

    // 2. Revolved stepped shaft (touching r == 0 axis, 360 deg) + axial bore hole cut!
    {
        // Stepped shaft: r=18 for z in [0, 10], r=10 for z in [10, 40]
        // Vol = pi * (18^2 * 10 + 10^2 * 30) = pi * 6240
        // Minus axial bore r=4 through z in [-5, 45] -> minus pi * 16 * 40 = pi * 640
        std::vector<double> xy = {
            0.0, 0.0,
            18.0, 0.0,
            18.0, 10.0,
            10.0, 10.0,
            10.0, 40.0,
            0.0, 40.0
        };
        std::vector<std::uint32_t> loop_counts = {6u};

        std::vector<cad_feature_op> ops;
        auto rev = make_op(CAD_FEATURE_OP_REVOLVE);
        rev.a = {0.0, 0.0, 0.0};
        rev.b = {0.0, 0.0, 1.0};
        rev.p0 = 360.0;
        rev.profile_loop_offset = 0u;
        rev.profile_loop_count = 1u;
        ops.push_back(rev);

        auto bore = make_op(CAD_FEATURE_OP_HOLE);
        bore.target = 0;
        bore.a = {0.0, 0.0, 0.0};
        bore.b = {0.0, 0.0, 1.0};
        bore.p0 = -5.0;
        bore.p1 = 45.0;
        bore.p2 = 4.0;
        ops.push_back(bore);

        const auto loops = make_loops(loop_counts);
        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            xy.data(),
            static_cast<std::uint32_t>(xy.size()),
            loops.data(),
            static_cast<std::uint32_t>(loops.size()),
            nullptr,
            0u,
            "bp-shaft\nbp-bore",
            -1,
            CAD_FEATURE_GRAPH_FLAG_NONE,
            &out) == CAD_OK);

        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, kPi * (18.0 * 18.0 * 10.0 + 10.0 * 10.0 * 30.0 - 16.0 * 40.0), 0.1));

        cad_bounds bounds{};
        assert(cad_shape_bounds(out, &bounds) == CAD_OK);
        assert(near(bounds.min.x, -18.0, 1e-4));
        assert(near(bounds.max.x, 18.0, 1e-4));
        assert(near(bounds.min.y, -18.0, 1e-4));
        assert(near(bounds.max.y, 18.0, 1e-4));
        assert(near(bounds.min.z, 0.0, 1e-4));
        assert(near(bounds.max.z, 40.0, 1e-4));
        cad_shape_destroy(out);
    }

    // 3. Partial 180-deg and 270-deg revolved hollow flanged pulley + batch export!
    {
        // Hollow ring r in [10, 20], z in [0, 15] -> full vol = pi * 300 * 15 = 4500*pi
        std::vector<double> xy = {
            10.0, 0.0,
            20.0, 0.0,
            20.0, 15.0,
            10.0, 15.0
        };
        std::vector<std::uint32_t> loop_counts = {4u};

        auto rev180 = make_op(CAD_FEATURE_OP_REVOLVE);
        rev180.a = {0.0, 0.0, 0.0};
        rev180.b = {0.0, 0.0, 1.0};
        rev180.c = {1.0, 0.0, 0.0};
        rev180.p0 = 180.0;
        rev180.profile_loop_offset = 0u;
        rev180.profile_loop_count = 1u;

        const auto loops = make_loops(loop_counts);
        const std::uint32_t exp_idx[1] = {0u};
        cad_feature_batch batch = 0;
        assert(cad_feature_graph_execute_batch_with_profiles(
            &rev180, 1u, xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), 1u, nullptr, 0u, "bp-half-ring", -1, 0, exp_idx, 1u, &batch) == CAD_OK);
        cad_shape out180 = 0;
        assert(cad_feature_batch_result_shape(batch, &out180) == CAD_OK);
        cad_feature_batch_destroy(batch);

        double vol180 = 0.0;
        assert(cad_shape_volume(out180, &vol180) == CAD_OK);
        assert(near(vol180, 0.5 * kPi * (400.0 - 100.0) * 15.0, 0.1));
        cad_bounds b180{};
        assert(cad_shape_bounds(out180, &b180) == CAD_OK);
        assert(near(b180.min.x, -20.0, 1e-4));
        assert(near(b180.max.x, 20.0, 1e-4));
        assert(near(b180.min.y, 0.0, 1e-4));
        assert(near(b180.max.y, 20.0, 1e-4));
        cad_shape_destroy(out180);

        auto rev270 = rev180;
        rev270.p0 = 270.0;
        cad_shape out270 = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &rev270, 1u, xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), 1u, nullptr, 0u, "", -1, 0, &out270) == CAD_OK);
        double vol270 = 0.0;
        assert(cad_shape_volume(out270, &vol270) == CAD_OK);
        assert(near(vol270, 0.75 * kPi * (400.0 - 100.0) * 15.0, 0.1));
        cad_shape_destroy(out270);
    }

    // 4. Invalid profile error paths -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        std::vector<double> rect_xy = {0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0};
        const auto counts = make_loops({4u});

        // Zero height extrude
        auto bad_ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        bad_ext.b = {1.0, 0.0, 0.0};
        bad_ext.c = {0.0, 0.0, 1.0};
        bad_ext.p0 = 0.0;
        bad_ext.profile_loop_offset = 0u;
        bad_ext.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, rect_xy.data(), 8u, counts.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Out-of-bounds loop offset
        bad_ext.p0 = 5.0;
        bad_ext.profile_loop_offset = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, rect_xy.data(), 8u, counts.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Fewer than 3 vertices
        const auto bad_count = make_loops({2u});
        bad_ext.profile_loop_offset = 0u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, rect_xy.data(), 4u, bad_count.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Negative r in revolve
        std::vector<double> neg_r_xy = {-1.0, 0.0, 10.0, 0.0, 10.0, 10.0, -1.0, 10.0};
        auto bad_rev = make_op(CAD_FEATURE_OP_REVOLVE);
        bad_rev.b = {0.0, 0.0, 1.0};
        bad_rev.p0 = 360.0;
        bad_rev.profile_loop_offset = 0u;
        bad_rev.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_rev, 1u, neg_r_xy.data(), 8u, counts.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Invalid revolve angle (0 and 400 deg)
        bad_rev.p0 = 0.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_rev, 1u, rect_xy.data(), 8u, counts.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        bad_rev.p0 = 400.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_rev, 1u, rect_xy.data(), 8u, counts.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Hole outside outer profile
        std::vector<double> bad_hole_xy = {
            0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0,
            20.0, 20.0, 25.0, 20.0, 25.0, 25.0, 20.0, 25.0
        };
        const auto two_counts = make_loops({4u, 4u});
        bad_ext.profile_loop_count = 2u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, bad_hole_xy.data(), 16u, two_counts.data(), 2u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_linear_and_circular_patterns() {
    // 1. Linear pattern of 4 mounting ribs fused onto a base plate (120x60x8 plate + 4 ribs of 6x40x12 spaced 25mm)
    {
        std::vector<cad_feature_op> ops;
        auto plate = make_op(CAD_FEATURE_OP_BOX);
        plate.a = {-60.0, -30.0, 0.0};
        plate.b = {120.0, 60.0, 8.0};
        ops.push_back(plate);

        auto rib = make_op(CAD_FEATURE_OP_BOX);
        rib.a = {-40.5, -20.0, 8.0};
        rib.b = {6.0, 40.0, 12.0};
        ops.push_back(rib);

        auto ribs = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        ribs.target = 1;
        ribs.a = {25.0, 0.0, 0.0};
        ribs.p0 = 4.0;
        ribs.p1 = 1.0;
        ops.push_back(ribs);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 2;
        ops.push_back(fused);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            "bp-plate\nbp-rib\nbp-ribs\nbp-fused",
            -1,
            CAD_FEATURE_GRAPH_FLAG_NONE,
            &out) == CAD_OK);
        assert(out != 0);

        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected_vol = 120.0 * 60.0 * 8.0 + 4.0 * (6.0 * 40.0 * 12.0);
        assert(near(vol, expected_vol, 0.05));

        cad_bounds bounds{};
        assert(cad_shape_bounds(out, &bounds) == CAD_OK);
        assert(near(bounds.min.x, -60.0, 1e-4));
        assert(near(bounds.max.x, 60.0, 1e-4));
        assert(near(bounds.min.y, -30.0, 1e-4));
        assert(near(bounds.max.y, 30.0, 1e-4));
        assert(near(bounds.min.z, 0.0, 1e-4));
        assert(near(bounds.max.z, 20.0, 1e-4));
        cad_shape_destroy(out);
    }

    // 2. Overlapping linear pattern (boxes of width 10 spaced 6mm -> 3 copies cover [0, 22]x[0, 10]x[0, 5] = 1100)
    //    Verifies OCCT fuses overlapping pattern instances rather than double-counting compound volume!
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {10.0, 10.0, 5.0};
        ops.push_back(box);

        auto pat = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        pat.target = 0;
        pat.a = {6.0, 0.0, 0.0};
        pat.p0 = 3.0;
        ops.push_back(pat);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()), "", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 22.0 * 10.0 * 5.0, 0.05));
        cad_shape_destroy(out);
    }

    // 3. Circular pattern of 6 bolt holes cut out of a circular motor flange (R=36, h=8, 6x r=3 at BCD R=25)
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

        auto circle = make_op(CAD_FEATURE_OP_CIRCULAR_PATTERN);
        circle.target = 1;
        circle.a = {0.0, 0.0, 0.0};
        circle.b = {0.0, 0.0, 1.0};
        circle.p0 = 6.0;
        circle.p1 = 360.0;
        ops.push_back(circle);

        auto cut = make_op(CAD_FEATURE_OP_CUT);
        cut.target = 0;
        cut.tool = 2;
        ops.push_back(cut);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            "bp-flange\nbp-bolt\nbp-bolts\nbp-drilled",
            -1,
            CAD_FEATURE_GRAPH_FLAG_NONE,
            &out) == CAD_OK);

        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected_vol = kPi * (36.0 * 36.0 - 6.0 * 3.0 * 3.0) * 8.0;
        assert(near(vol, expected_vol, 0.1));

        cad_bounds bounds{};
        assert(cad_shape_bounds(out, &bounds) == CAD_OK);
        assert(near(bounds.min.x, -36.0, 1e-4));
        assert(near(bounds.max.x, 36.0, 1e-4));
        assert(near(bounds.min.z, 0.0, 1e-4));
        assert(near(bounds.max.z, 8.0, 1e-4));
        cad_shape_destroy(out);
    }

    // 4. Invalid pattern inputs -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {10.0, 10.0, 10.0};

        // Linear count == 0
        auto lp = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        lp.target = 0;
        lp.a = {20.0, 0.0, 0.0};
        lp.p0 = 0.0;
        std::vector<cad_feature_op> bad = {box, lp};
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Linear count > 256
        bad[1].p0 = 257.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Linear 2D product > 256 (20 * 20 = 400)
        bad[1].p0 = 20.0;
        bad[1].p1 = 20.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Non-integer count
        bad[1].p0 = 2.5;
        bad[1].p1 = 1.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Circular count == 0, count > 256, zero axis, bad angle (0 / 400), negative radius
        auto cp = make_op(CAD_FEATURE_OP_CIRCULAR_PATTERN);
        cp.target = 0;
        cp.b = {0.0, 0.0, 1.0};
        cp.p0 = 0.0;
        cp.p1 = 360.0;
        bad[1] = cp;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        bad[1].p0 = 300.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        bad[1].p0 = 6.0;
        bad[1].b = {0.0, 0.0, 0.0};
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        bad[1].b = {0.0, 0.0, 1.0};
        bad[1].p1 = 0.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        bad[1].p1 = 400.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        bad[1].p1 = 360.0;
        bad[1].p3 = -5.0;
        assert(cad_feature_graph_execute(bad.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_presolved_sketch_pad_pocket_and_hardening() {
    // 1. Pre-solved constrained lug (60x40 rect + R=20 semicircle arc + R=8 bore hole)
    //    extruded 12mm, plus a face-attached pad (+8mm with 0.01mm fuse nudge) and pocket
    //    (-4mm with 0.02mm cut nudge), plus mid-history output_op_index targeting base!
    {
        std::vector<double> xy;
        std::vector<std::uint32_t> loop_counts;

        // Loop 0: Lug outer profile: (0,0)->(60,0) + semicircle centered at (60,20) R=20 + (60,40)->(0,40)
        const std::uint32_t arc_steps = 24u;
        xy.push_back(0.0); xy.push_back(0.0);
        for (std::uint32_t s = 0; s <= arc_steps; ++s) {
            const double ang = -0.5 * kPi + kPi * (static_cast<double>(s) / static_cast<double>(arc_steps));
            xy.push_back(60.0 + 20.0 * std::cos(ang));
            xy.push_back(20.0 + 20.0 * std::sin(ang));
        }
        xy.push_back(0.0); xy.push_back(40.0);
        loop_counts.push_back(arc_steps + 3u);

        // Loop 1: Bore hole R=8 centered at (60,20) (CW)
        const std::uint32_t hole_steps = 24u;
        for (std::uint32_t s = 0; s < hole_steps; ++s) {
            const double ang = -2.0 * kPi * (static_cast<double>(s) / static_cast<double>(hole_steps));
            xy.push_back(60.0 + 8.0 * std::cos(ang));
            xy.push_back(20.0 + 8.0 * std::sin(ang));
        }
        loop_counts.push_back(hole_steps);

        // Loop 2: Rectangular pad boss [8, 38] x [8, 32] (30x24 = 720 mm^2)
        const double pad_pts[] = {8.0, 8.0, 38.0, 8.0, 38.0, 32.0, 8.0, 32.0};
        xy.insert(xy.end(), std::begin(pad_pts), std::end(pad_pts));
        loop_counts.push_back(4u);

        // Loop 3: Rectangular pocket [13, 33] x [13, 27] (20x14 = 280 mm^2)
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

        // Final output (base + pad - pocket)
        const auto loops = make_loops(loop_counts);
        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), static_cast<std::uint32_t>(loops.size()),
            nullptr, 0u,
            "hxon-base\nhxon-pad-tool\nhxon-pad\nhxon-pocket-tool\nhxon-pocket",
            -1, CAD_FEATURE_GRAPH_FLAG_NONE, &out) == CAD_OK);

        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected_base_area = 60.0 * 40.0 + 0.5 * kPi * 400.0 - kPi * 64.0;
        const double expected_final = expected_base_area * 12.0 + 720.0 * 8.0 - 280.0 * 4.0;
        assert(std::abs(vol - expected_final) / expected_final < 0.01);

        cad_bounds b{};
        assert(cad_shape_bounds(out, &b) == CAD_OK);
        assert(near(b.min.z, 0.0, 1e-4));
        assert(near(b.max.z, 20.0, 1e-4));
        cad_shape_destroy(out);

        // Mid-history targetOutputId == 0 (base only, height 12mm)
        cad_shape mid = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), static_cast<std::uint32_t>(loops.size()),
            nullptr, 0u,
            "", 0, CAD_FEATURE_GRAPH_FLAG_UNNAMED, &mid) == CAD_OK);
        assert(cad_shape_bounds(mid, &b) == CAD_OK);
        assert(near(b.max.z, 12.0, 1e-4));
        cad_shape_destroy(mid);
    }

    // 2. Hardening checks: OOM loop-count DoS, hole crossing concave outer, overlapping/nested holes,
    //    NaN/Inf & 1e308 overflow in box/sphere/cylinder/extrude/linear/circular pattern.
    {
        cad_shape out = 0;
        std::vector<double> rect_xy = {0.0, 0.0, 20.0, 0.0, 20.0, 20.0, 0.0, 20.0};
        const auto one_loop = make_loops({4u});

        auto ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        ext.b = {1.0, 0.0, 0.0};
        ext.c = {0.0, 0.0, 1.0};
        ext.p0 = 10.0;
        ext.profile_loop_offset = 0u;
        ext.profile_loop_count = 1u;

        // Huge profile_loop_count with tiny profile_xy_count must fail fast with INVALID_ARGUMENT (no OOM!)
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, rect_xy.data(), 8u, one_loop.data(), 0x40000000u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Hole edge crossing concave L-shape notch even though all 4 hole vertices lie inside the L!
        std::vector<double> concave_cross_xy = {
            // Concave L outer (6 verts): [0,40]x[0,40] minus [20,40]x[20,40]
            0.0, 0.0,  40.0, 0.0,  40.0, 20.0,  20.0, 20.0,  20.0, 40.0,  0.0, 40.0,
            // Hole whose 4 corners are inside the two legs of the L, but diagonal edge crosses the notch!
            10.0, 30.0,  30.0, 10.0,  32.0, 12.0,  12.0, 32.0
        };
        const auto l_counts = make_loops({6u, 4u});
        ext.profile_loop_count = 2u;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, concave_cross_xy.data(), static_cast<std::uint32_t>(concave_cross_xy.size()),
            l_counts.data(), 2u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Two overlapping holes inside outer box
        std::vector<double> overlap_holes_xy = {
            0.0, 0.0,  40.0, 0.0,  40.0, 40.0,  0.0, 40.0,
            5.0, 5.0,  20.0, 5.0,  20.0, 20.0,  5.0, 20.0,
            15.0, 15.0,  30.0, 15.0,  30.0, 30.0,  15.0, 30.0
        };
        const auto three_counts = make_loops({4u, 4u, 4u});
        ext.profile_loop_count = 3u;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, overlap_holes_xy.data(), static_cast<std::uint32_t>(overlap_holes_xy.size()),
            three_counts.data(), 3u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Nested hole strictly inside another hole
        std::vector<double> nested_holes_xy = {
            0.0, 0.0,  50.0, 0.0,  50.0, 50.0,  0.0, 50.0,
            5.0, 5.0,  45.0, 5.0,  45.0, 45.0,  5.0, 45.0,
            15.0, 15.0,  35.0, 15.0,  35.0, 35.0,  15.0, 35.0
        };
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, nested_holes_xy.data(), static_cast<std::uint32_t>(nested_holes_xy.size()),
            three_counts.data(), 3u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // NaN / +Inf profile coordinates
        std::vector<double> nan_xy = {
            0.0, 0.0, std::numeric_limits<double>::quiet_NaN(), 0.0, 10.0, 10.0, 0.0, 10.0
        };
        ext.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, nan_xy.data(), 8u, one_loop.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Overflowing 1e308 coordinates in Box, Sphere, Extrude, LinearPattern, CircularPattern
        auto big_box = make_op(CAD_FEATURE_OP_BOX);
        big_box.a = {1e308, 0.0, 0.0};
        big_box.b = {1e308, 10.0, 10.0};
        assert(cad_feature_graph_execute(&big_box, 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        auto big_sph = make_op(CAD_FEATURE_OP_SPHERE);
        big_sph.a = {1e308, 0.0, 0.0};
        big_sph.p0 = 1e308;
        assert(cad_feature_graph_execute(&big_sph, 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        ext.a = {0.0, 0.0, 1e308};
        ext.p0 = 1e308;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, rect_xy.data(), 8u, one_loop.data(), 1u, nullptr, 0u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        auto unit_box = make_op(CAD_FEATURE_OP_BOX);
        unit_box.b = {10.0, 10.0, 10.0};
        auto big_lp = make_op(CAD_FEATURE_OP_LINEAR_PATTERN);
        big_lp.target = 0;
        big_lp.a = {1e308, 0.0, 0.0};
        big_lp.p0 = 3.0;
        std::vector<cad_feature_op> lp_ops = {unit_box, big_lp};
        assert(cad_feature_graph_execute(lp_ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        auto big_cp = make_op(CAD_FEATURE_OP_CIRCULAR_PATTERN);
        big_cp.target = 0;
        big_cp.a = {1e308, 0.0, 0.0};
        big_cp.b = {0.0, 0.0, 1.0};
        big_cp.p0 = 4.0;
        big_cp.p1 = 360.0;
        big_cp.p3 = 1e308;
        std::vector<cad_feature_op> cp_ops = {unit_box, big_cp};
        assert(cad_feature_graph_execute(cp_ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_loft_and_selective_edge_finishes() {
    // 1. 2-section square-to-circle transition loft (40x40 square at z=0 -> R=15 circle at z=50)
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
        const auto loops = make_loops({4u, circle_n}, {0.0, 50.0});

        auto loft = make_op(CAD_FEATURE_OP_LOFT);
        loft.a = {0.0, 0.0, 0.0};
        loft.b = {1.0, 0.0, 0.0};
        loft.c = {0.0, 0.0, 1.0};
        loft.flags = CAD_FEATURE_OP_FLAG_LOFT_RULED;
        loft.profile_loop_offset = 0u;
        loft.profile_loop_count = 2u;

        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &loft, 1u, xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), 2u, nullptr, 0u, "bp-transition", -1, 0, &out) == CAD_OK);
        assert(out != 0);

        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(vol > 45000.0 && vol < 60000.0);

        cad_bounds b{};
        assert(cad_shape_bounds(out, &b) == CAD_OK);
        assert(near(b.min.x, -20.0, 1e-3));
        assert(near(b.max.x, 20.0, 1e-3));
        assert(near(b.min.y, -20.0, 1e-3));
        assert(near(b.max.y, 20.0, 1e-3));
        assert(near(b.min.z, 0.0, 1e-3));
        assert(near(b.max.z, 50.0, 1e-3));

        std::uint32_t name_bytes = 0;
        assert(cad_shape_copy_element_names_bytes(out, CAD_SHAPE_FACE, nullptr, &name_bytes) == CAD_ERROR_BUFFER_TOO_SMALL);
        std::string names(name_bytes, '\0');
        assert(cad_shape_copy_element_names_bytes(
            out, CAD_SHAPE_FACE, reinterpret_cast<std::uint8_t*>(names.data()), &name_bytes) == CAD_OK);
        assert(names.find("bp-transition:start") != std::string::npos);
        assert(names.find("bp-transition:end") != std::string::npos);
        cad_shape_destroy(out);
    }

    // 2. 5-section non-uniform tapered loft (proves arbitrary N > 4 non-uniform stations via profile_loop_z!)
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
        loft.profile_loop_count = static_cast<std::uint32_t>(stations.size());

        const auto loops = make_loops(counts, stations);
        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &loft, 1u, xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), static_cast<std::uint32_t>(loops.size()),
            nullptr, 0u,
            "bp-vase", -1, 0, &out) == CAD_OK);

        // Exact ruled frustum volume sum: sum_{k} (dz/3) * (A_k + A_{k+1} + sqrt(A_k * A_{k+1}))
        double expected_vol = 0.0;
        for (std::size_t k = 0; k + 1u < stations.size(); ++k) {
            const double dz = stations[k + 1u] - stations[k];
            const double a0 = 4.0 * halves[k] * halves[k];
            const double a1 = 4.0 * halves[k + 1u] * halves[k + 1u];
            expected_vol += (dz / 3.0) * (a0 + a1 + std::sqrt(a0 * a1));
        }
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, expected_vol, 1e-2));
        cad_shape_destroy(out);

        // Smooth 5-section loft also builds valid positive-volume solid
        loft.flags = 0u;
        assert(cad_feature_graph_execute_with_profiles(
            &loft, 1u, xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), static_cast<std::uint32_t>(loops.size()),
            nullptr, 0u,
            "bp-vase-smooth", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(vol > expected_vol * 0.85 && vol < expected_vol * 1.15);
        cad_shape_destroy(out);
    }

    // 3. Selective VERTICAL fillet on a 60x40x20 box (r = 3): exact analytical volume check!
    {
        const double W = 60.0, D = 40.0, H = 20.0, r = 3.0;
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {W, D, H};
        ops.push_back(box);

        auto fil = make_op(CAD_FEATURE_OP_FILLET);
        fil.target = 0;
        fil.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
        fil.p0 = r;
        ops.push_back(fil);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-vfil", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected = W * D * H - 4.0 * (1.0 - 0.25 * kPi) * r * r * H;
        assert(near(vol, expected, 1e-3));
        cad_bounds b{};
        assert(cad_shape_bounds(out, &b) == CAD_OK);
        assert(near(b.max.z - b.min.z, H, 1e-6));
        cad_shape_destroy(out);
    }

    // 4. Selective TOP chamfer on a 60x40x20 box (d = 2): exact analytical volume check!
    {
        const double W = 60.0, D = 40.0, H = 20.0, d = 2.0;
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {W, D, H};
        ops.push_back(box);

        auto ch = make_op(CAD_FEATURE_OP_CHAMFER);
        ch.target = 0;
        ch.flags = CAD_FEATURE_EDGE_SELECT_TOP;
        ch.p0 = d;
        ops.push_back(ch);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-tcham", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected = W * D * H - (W + D) * d * d + (4.0 / 3.0) * d * d * d;
        assert(near(vol, expected, 1e-3));
        cad_shape_destroy(out);
    }

    // 5. Selective BOTTOM fillet on a 60x40x20 box (r = 2): exact analytical volume check!
    {
        const double W = 60.0, D = 40.0, H = 20.0, r = 2.0;
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {W, D, H};
        ops.push_back(box);

        auto fil = make_op(CAD_FEATURE_OP_FILLET);
        fil.target = 0;
        fil.flags = CAD_FEATURE_EDGE_SELECT_BOTTOM;
        fil.p0 = r;
        ops.push_back(fil);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-bfil", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double expected = W * D * H - 2.0 * (W + D) * (1.0 - 0.25 * kPi) * r * r +
                                4.0 * (5.0 / 3.0 - 0.5 * kPi) * r * r * r;
        assert(near(vol, expected, 1e-3));
        cad_shape_destroy(out);
    }

    // 6. FEATURE_TAG selective fillet on fused boss (base box + boss cylinder -> fillet only boss edges!)
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.a = {-30.0, -20.0, 0.0};
        base.b = {60.0, 40.0, 10.0};
        ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_CYLINDER);
        boss.a = {0.0, 0.0, 10.0};
        boss.b = {0.0, 0.0, 1.0};
        boss.p0 = 0.0;
        boss.p1 = 15.0;
        boss.p2 = 10.0;
        ops.push_back(boss);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        ops.push_back(fused);

        auto tag_fil = make_op(CAD_FEATURE_OP_FILLET);
        tag_fil.target = 2;
        tag_fil.tool = 1; // Non-consuming reference to boss (op 1)!
        tag_fil.flags = CAD_FEATURE_EDGE_SELECT_FEATURE_TAG;
        tag_fil.p0 = 1.5;
        ops.push_back(tag_fil);

        cad_shape out_tag = 0;
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            "bp-base\nbp-boss\nbp-fused\nbp-bossfil", -1, 0, &out_tag) == CAD_OK);
        double vol_tag = 0.0;
        std::uint32_t faces_tag = 0u;
        assert(cad_shape_volume(out_tag, &vol_tag) == CAD_OK);
        assert(cad_shape_subshape_count(out_tag, CAD_SHAPE_FACE, &faces_tag) == CAD_OK);
        cad_shape_destroy(out_tag);

        // Compare against ALL edges filleted and raw unfilleted solid
        ops[3].flags = CAD_FEATURE_EDGE_SELECT_ALL;
        ops[3].tool = CAD_FEATURE_OP_NO_INPUT;
        cad_shape out_all = 0;
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            "bp-base\nbp-boss\nbp-fused\nbp-allfil", -1, 0, &out_all) == CAD_OK);
        double vol_all = 0.0;
        std::uint32_t faces_all = 0u;
        assert(cad_shape_volume(out_all, &vol_all) == CAD_OK);
        assert(cad_shape_subshape_count(out_all, CAD_SHAPE_FACE, &faces_all) == CAD_OK);
        cad_shape_destroy(out_all);

        const double vol_raw = 60.0 * 40.0 * 10.0 + kPi * 100.0 * 15.0;
        // Fillet on cylindrical boss adds a concave root torus (+radius R + 0.223r) and removes a
        // convex top rim torus (-radius R - 0.223r), producing a net positive delta ~+2.03 mm^3
        // and adding exactly 2 toroidal blend faces (8 -> 10), whereas ALL fillets all 12 base
        // corners too (removing > 150 mm^3 and adding 20+ blend/corner faces).
        assert(faces_tag == 10u);
        assert(faces_all >= 24u);
        assert(vol_tag > vol_raw + 1.5 && vol_tag < vol_raw + 3.0);
        assert(vol_all < vol_raw - 100.0);

        // Also test TOP | FEATURE_TAG on a through-hole (countersinks ONLY the top rim of the hole!).
        std::vector<cad_feature_op> hole_ops;
        hole_ops.push_back(base);
        auto hole = make_op(CAD_FEATURE_OP_HOLE);
        hole.target = 0;
        hole.a = {0.0, 0.0, 0.0};
        hole.b = {0.0, 0.0, 1.0};
        hole.p0 = -2.0;
        hole.p1 = 12.0;
        hole.p2 = 5.0;
        hole_ops.push_back(hole);

        auto csk = make_op(CAD_FEATURE_OP_CHAMFER);
        csk.target = 1;
        csk.tool = 1; // Non-consuming tag reference to the hole op itself!
        csk.flags = CAD_FEATURE_EDGE_SELECT_TOP | CAD_FEATURE_EDGE_SELECT_FEATURE_TAG;
        csk.p0 = 1.0;
        hole_ops.push_back(csk);

        cad_shape out_csk = 0;
        assert(cad_feature_graph_execute(
            hole_ops.data(), static_cast<std::uint32_t>(hole_ops.size()),
            "bp-base\nbp-hole\nbp-csk", -1, 0, &out_csk) == CAD_OK);
        double vol_csk = 0.0;
        std::uint32_t faces_csk = 0u;
        assert(cad_shape_volume(out_csk, &vol_csk) == CAD_OK);
        assert(cad_shape_subshape_count(out_csk, CAD_SHAPE_FACE, &faces_csk) == CAD_OK);
        cad_shape_destroy(out_csk);

        // Exact analytical volume of box minus R=5 through-hole minus 1x1 45-deg top countersink:
        // frustum volume = pi*1/3 * (6^2 + 6*5 + 5^2) - pi*5^2*1 = pi * (91/3 - 25) = pi * 16/3!
        const double expected_csk = 60.0 * 40.0 * 10.0 - kPi * 25.0 * 10.0 - kPi * (16.0 / 3.0);
        assert(faces_csk == 8u); // 6 box + 1 bore + 1 top countersink cone!
        assert(near(vol_csk, expected_csk, 1e-3));
    }

    // 7. Chained selective finishes: VERTICAL fillet (r=3) followed by TOP chamfer (d=1.5) on same solid!
    {
        const double W = 50.0, D = 40.0, H = 20.0, r = 3.0, d = 1.5;
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {W, D, H};
        ops.push_back(box);

        auto vfil = make_op(CAD_FEATURE_OP_FILLET);
        vfil.target = 0;
        vfil.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
        vfil.p0 = r;
        ops.push_back(vfil);

        auto tcham = make_op(CAD_FEATURE_OP_CHAMFER);
        tcham.target = 1;
        tcham.flags = CAD_FEATURE_EDGE_SELECT_TOP;
        tcham.p0 = d;
        ops.push_back(tcham);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(
            ops.data(), 3u, "bp-box\nbp-vfil\nbp-tcham", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double v_after_fillet = W * D * H - 4.0 * (1.0 - 0.25 * kPi) * r * r * H;
        assert(vol < v_after_fillet - 100.0 && vol > v_after_fillet - 350.0);
        cad_shape_destroy(out);
    }

    // 8. Validation error cases -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        std::vector<double> rect_xy = {-10.0, -10.0, 10.0, -10.0, 10.0, 10.0, -10.0, 10.0};
        const auto one_l = make_loops({4u}, {0.0});

        // Loft with < 2 sections
        auto loft = make_op(CAD_FEATURE_OP_LOFT);
        loft.b = {1.0, 0.0, 0.0};
        loft.c = {0.0, 0.0, 1.0};
        loft.profile_loop_offset = 0u;
        loft.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &loft, 1u, rect_xy.data(), 8u, one_l.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Loft with equal station heights (not strictly monotonic)
        std::vector<double> two_xy = {
            -10.0, -10.0, 10.0, -10.0, 10.0, 10.0, -10.0, 10.0,
            -5.0, -5.0, 5.0, -5.0, 5.0, 5.0, -5.0, 5.0
        };
        const auto flat_l = make_loops({4u, 4u}, {0.0, 0.0});
        loft.profile_loop_count = 2u;
        assert(cad_feature_graph_execute_with_profiles(
            &loft, 1u, two_xy.data(), 16u, flat_l.data(), 2u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Loft non-monotonic stations
        std::vector<double> three_xy = {
            -10.0, -10.0, 10.0, -10.0, 10.0, 10.0, -10.0, 10.0,
            -8.0, -8.0, 8.0, -8.0, 8.0, 8.0, -8.0, 8.0,
            -5.0, -5.0, 5.0, -5.0, 5.0, 5.0, -5.0, 5.0
        };
        const auto bad_l = make_loops({4u, 4u, 4u}, {0.0, 20.0, 10.0});
        loft.profile_loop_count = 3u;
        assert(cad_feature_graph_execute_with_profiles(
            &loft, 1u, three_xy.data(), 24u, bad_l.data(), 3u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Selective fillet with unknown flag bit
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {20.0, 20.0, 20.0};
        auto bad_fil = make_op(CAD_FEATURE_OP_FILLET);
        bad_fil.target = 0;
        bad_fil.flags = 0x100u;
        bad_fil.p0 = 1.0;
        std::vector<cad_feature_op> ops = {box, bad_fil};
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-b\nbp-f", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Selective fillet FEATURE_TAG with invalid tool index
        ops[1].flags = CAD_FEATURE_EDGE_SELECT_FEATURE_TAG;
        ops[1].tool = 1; // out of range (must be < i)
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-b\nbp-f", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Selective fillet FEATURE_TAG with empty feature_tags
        ops[1].tool = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_sweep_and_shell() {
    // 1. Straight & 90-deg L-bend square tube Sweep (10x10 profile, legs 50mm + 40mm -> exact vol = 100 * 90 = 9000)
    {
        std::vector<double> sq_xy = {-5.0, -5.0, 5.0, -5.0, 5.0, 5.0, -5.0, 5.0};
        const auto sq_loops = make_loops({4u});
        std::vector<double> straight_path = {0.0, 0.0, 0.0, 60.0, 0.0, 0.0};
        auto sw = make_op(CAD_FEATURE_OP_SWEEP);
        sw.profile_loop_offset = 0u;
        sw.profile_loop_count = 1u;
        sw.p0 = 0.0;
        sw.p1 = 2.0;

        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u,
            straight_path.data(), 6u, "bp-straight", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 6000.0, 1e-3));
        cad_shape_destroy(out);

        // 90-deg L-bend in XY plane: (0,0,0) -> (50,0,0) -> (50,40,0)
        std::vector<double> lbend_path = {0.0, 0.0, 0.0, 50.0, 0.0, 0.0, 50.0, 40.0, 0.0};
        sw.p1 = 3.0;
        assert(cad_feature_graph_execute_with_profiles(
            &sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u,
            lbend_path.data(), 9u, "bp-lbend", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 9000.0, 1e-2));
        cad_bounds b{};
        assert(cad_shape_bounds(out, &b) == CAD_OK);
        assert(near(b.min.x, 0.0, 1e-3));
        assert(near(b.max.x, 55.0, 1e-3));
        assert(near(b.min.y, -5.0, 1e-3));
        assert(near(b.max.y, 40.0, 1e-3));
        assert(near(b.min.z, -5.0, 1e-3));
        assert(near(b.max.z, 5.0, 1e-3));
        cad_shape_destroy(out);
    }

    // 2. Hollow circular pipe Sweep (outer R=10 + inner hole R=7 along 90-deg bend)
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
        const auto pipe_loops = make_loops({segs, segs});
        std::vector<double> elbow_path = {0.0, 0.0, 0.0, 60.0, 0.0, 0.0, 60.0, 50.0, 0.0};

        auto sw = make_op(CAD_FEATURE_OP_SWEEP);
        sw.profile_loop_offset = 0u;
        sw.profile_loop_count = 2u;
        sw.p0 = 0.0;
        sw.p1 = 3.0;

        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &sw, 1u, pipe_xy.data(), static_cast<std::uint32_t>(pipe_xy.size()),
            pipe_loops.data(), 2u, elbow_path.data(), 9u, "bp-pipe", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double area_ring = 0.5 * static_cast<double>(segs) * std::sin(2.0 * kPi / static_cast<double>(segs)) *
            (10.0 * 10.0 - 7.0 * 7.0);
        const double expected_vol = area_ring * (60.0 + 50.0);
        assert(std::abs(vol - expected_vol) / expected_vol < 0.01);
        cad_shape_destroy(out);
    }

    // 3. 3D dogleg Sweep & Closed rectangular frame Sweep (FLAG_SWEEP_CLOSED)
    {
        std::vector<double> sq_xy = {-4.0, -4.0, 4.0, -4.0, 4.0, 4.0, -4.0, 4.0};
        const auto sq_loops = make_loops({4u});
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

        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u,
            dogleg_path.data(), 12u, "bp-dogleg", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 64.0 * (40.0 + 35.0 + 30.0), 1e-2));
        cad_shape_destroy(out);

        // Closed rectangular frame 80x60 in XY plane (perimeter = 280, exact vol = 64 * 280 = 17920)
        std::vector<double> frame_path = {
            0.0, 0.0, 0.0,
            80.0, 0.0, 0.0,
            80.0, 60.0, 0.0,
            0.0, 60.0, 0.0
        };
        sw.flags = CAD_FEATURE_OP_FLAG_SWEEP_CLOSED;
        sw.p1 = 4.0;
        assert(cad_feature_graph_execute_with_profiles(
            &sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u,
            frame_path.data(), 12u, "bp-frame", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 64.0 * 280.0, 1e-2));
        cad_shape_destroy(out);
    }

    // 4. Shell analytical volume checks in OCCT:
    //    4a. Open-top box enclosure (60x40x30, thickness=3, FACE_SELECT_TOP):
    //        exact analytical volume = 60*40*30 - 54*34*27 = 72000 - 49572 = 22428 mm^3!
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {60.0, 40.0, 30.0};
        ops.push_back(box);

        auto sh = make_op(CAD_FEATURE_OP_SHELL);
        sh.target = 0;
        sh.flags = CAD_FEATURE_FACE_SELECT_TOP;
        sh.p0 = 3.0;
        ops.push_back(sh);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-shell", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 22428.0, 1e-4));
        cad_shape_destroy(out);

        // 4b. Open-top + open-front U-channel (FACE_SELECT_TOP | FACE_SELECT_FRONT):
        //     cavity = 54 x 37 x 27 = 53946 -> remaining = 72000 - 53946 = 18054 mm^3!
        ops[1].flags = CAD_FEATURE_FACE_SELECT_TOP | CAD_FEATURE_FACE_SELECT_FRONT;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-uchannel", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 18054.0, 1e-4));
        cad_shape_destroy(out);

        // 4c. Closed hollow box (FACE_SELECT_NONE):
        //     cavity = 54 x 34 x 24 = 44064 -> remaining = 72000 - 44064 = 27936 mm^3!
        ops[1].flags = CAD_FEATURE_FACE_SELECT_NONE;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-closed-shell", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 27936.0, 1e-4));
        cad_shape_destroy(out);

        // 4d. Outward open-top shell (FLAG_SHELL_OUTWARD | FACE_SELECT_TOP, thickness=3, OCCT GeomAbs_Arc):
        //     5 wall slabs = (60*40 + 2*60*30 + 2*40*30)*3 = 25200
        //     8 convex edges (length 4*30 + 2*60 + 2*40 = 320) quarter-cylinders = 320 * (pi/4 * 9) = 720*pi
        //     4 bottom corners (4 octants = 1/2 sphere) = (2/3)*pi*27 = 18*pi
        //     exact analytical volume = 25200 + 738*pi mm^3!
        ops[1].flags = CAD_FEATURE_FACE_SELECT_TOP | CAD_FEATURE_OP_FLAG_SHELL_OUTWARD;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-out-shell", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(near(vol, 25200.0 + 738.0 * kPi, 1e-2));
        cad_bounds b{};
        assert(cad_shape_bounds(out, &b) == CAD_OK);
        assert(near(b.min.x, -3.0, 1e-4));
        assert(near(b.max.x, 63.0, 1e-4));
        assert(near(b.min.z, -3.0, 1e-4));
        assert(near(b.max.z, 30.0, 1e-4));
        cad_shape_destroy(out);

        // 4e. Chained Shell + Hole + Selective Fillet on the shelled enclosure!
        ops[1].flags = CAD_FEATURE_FACE_SELECT_TOP;
        auto hole = make_op(CAD_FEATURE_OP_HOLE);
        hole.target = 1;
        hole.a = {30.0, 20.0, 0.0};
        hole.b = {0.0, 0.0, 1.0};
        hole.p0 = -5.0;
        hole.p1 = 10.0;
        hole.p2 = 5.0;
        ops.push_back(hole);

        auto fil = make_op(CAD_FEATURE_OP_FILLET);
        fil.target = 2;
        fil.flags = CAD_FEATURE_EDGE_SELECT_BOTTOM;
        fil.p0 = 1.0;
        ops.push_back(fil);

        assert(cad_feature_graph_execute(ops.data(), 4u, "bp-box\nbp-shell\nbp-hole\nbp-fil", -1, 0, &out) == CAD_OK);
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double vol_after_hole = 22428.0 - kPi * 25.0 * 3.0;
        assert(vol < vol_after_hole && vol > vol_after_hole - 200.0);
        cad_shape_destroy(out);
    }

    // 5. Shell with FACE_SELECT_FEATURE_TAG (open top face of a tagged boss fused onto a base box)
    {
        std::vector<cad_feature_op> ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.a = {0.0, 0.0, 0.0};
        base.b = {60.0, 40.0, 20.0};
        ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_BOX);
        boss.a = {15.0, 10.0, 20.0};
        boss.b = {30.0, 20.0, 15.0};
        ops.push_back(boss);

        auto joined = make_op(CAD_FEATURE_OP_FUSE);
        joined.target = 0;
        joined.tool = 1;
        ops.push_back(joined);

        auto sh = make_op(CAD_FEATURE_OP_SHELL);
        sh.target = 2;
        sh.tool = 1; // non-consuming metadata reference to boss tag!
        sh.flags = CAD_FEATURE_FACE_SELECT_TOP | CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
        sh.p0 = 2.0;
        ops.push_back(sh);

        cad_shape out = 0;
        assert(cad_feature_graph_execute(
            ops.data(), 4u, "bp-base\nbp-boss\nbp-joined\nbp-shell", -1, 0, &out) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        const double solid_vol = 60.0 * 40.0 * 20.0 + 30.0 * 20.0 * 15.0;
        assert(vol > 0.0 && vol < solid_vol * 0.65);
        cad_shape_destroy(out);
    }

    // 6. Sweep & Shell validation error cases -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        std::vector<double> sq_xy = {-5.0, -5.0, 5.0, -5.0, 5.0, 5.0, -5.0, 5.0};
        const auto sq_loops = make_loops({4u});

        // Sweep < 2 path points
        std::vector<double> one_pt = {0.0, 0.0, 0.0};
        auto bad_sw = make_op(CAD_FEATURE_OP_SWEEP);
        bad_sw.profile_loop_offset = 0u;
        bad_sw.profile_loop_count = 1u;
        bad_sw.p0 = 0.0;
        bad_sw.p1 = 1.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u, one_pt.data(), 3u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Sweep degenerate consecutive points
        std::vector<double> dup_pts = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 10.0, 0.0, 0.0};
        bad_sw.p1 = 3.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u, dup_pts.data(), 9u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Closed sweep < 3 path points
        std::vector<double> two_pts = {0.0, 0.0, 0.0, 20.0, 0.0, 0.0};
        bad_sw.flags = CAD_FEATURE_OP_FLAG_SWEEP_CLOSED;
        bad_sw.p1 = 2.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u, two_pts.data(), 6u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Sweep 180-deg fold-back reversal
        std::vector<double> fold_pts = {0.0, 0.0, 0.0, 20.0, 0.0, 0.0, 5.0, 0.0, 0.0};
        bad_sw.flags = 0u;
        bad_sw.p1 = 3.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_sw, 1u, sq_xy.data(), 8u, sq_loops.data(), 1u, fold_pts.data(), 9u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Shell thickness <= 0
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {20.0, 20.0, 20.0};
        auto bad_sh = make_op(CAD_FEATURE_OP_SHELL);
        bad_sh.target = 0;
        bad_sh.flags = CAD_FEATURE_FACE_SELECT_TOP;
        bad_sh.p0 = 0.0;
        std::vector<cad_feature_op> sh_ops = {box, bad_sh};
        assert(cad_feature_graph_execute(sh_ops.data(), 2u, "bp-b\nbp-s", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Shell bad FEATURE_TAG tool index
        sh_ops[1].p0 = 2.0;
        sh_ops[1].flags = CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
        sh_ops[1].tool = 1;
        assert(cad_feature_graph_execute(sh_ops.data(), 2u, "bp-b\nbp-s", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Shell unknown flag bit
        sh_ops[1].flags = 0x400u;
        sh_ops[1].tool = CAD_FEATURE_OP_NO_INPUT;
        assert(cad_feature_graph_execute(sh_ops.data(), 2u, "bp-b\nbp-s", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_mirror_and_draft() {
    constexpr double kPi = 3.14159265358979323846;

    // 1. Mirror of an asymmetric L-bracket across YZ plane (x = 0):
    //    both keepOriginal=false (copy) and keepOriginal=true (welded symmetric half).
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

        const double expected_half_vol = 30.0 * 12.0 * 10.0 + 12.0 * 12.0 * 20.0; // 3600 + 2880 = 6480

        // 1a. Mirror copy across YZ plane (x = 0, normal = (1, 0, 0))
        auto mir_copy = make_op(CAD_FEATURE_OP_MIRROR);
        mir_copy.target = 2;
        mir_copy.a = {0.0, 0.0, 0.0};
        mir_copy.b = {1.0, 0.0, 0.0};
        mir_copy.flags = 0u;
        ops.push_back(mir_copy);

        cad_shape copy_shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 4u, "b\nr\nl\nmc", -1, 0, &copy_shape) == CAD_OK);
        double copy_vol = 0.0;
        cad_bounds copy_b{};
        assert(cad_shape_volume(copy_shape, &copy_vol) == CAD_OK);
        assert(cad_shape_bounds(copy_shape, &copy_b) == CAD_OK);
        assert(copy_vol > 0.0 && near(copy_vol, expected_half_vol, 1e-6));
        assert(near(copy_b.min.x, -30.0, 1e-6) && near(copy_b.max.x, 0.0, 1e-6));
        assert(near(copy_b.min.y, 0.0, 1e-6) && near(copy_b.max.y, 12.0, 1e-6));
        assert(near(copy_b.min.z, 0.0, 1e-6) && near(copy_b.max.z, 30.0, 1e-6));
        cad_shape_destroy(copy_shape);

        // 1b. Mirror + keep original (welded U-bracket spanning x in [-30, +30])
        ops[3].flags = CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL;
        cad_shape joined_shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 4u, "b\nr\nl\nmj", -1, 0, &joined_shape) == CAD_OK);
        double joined_vol = 0.0;
        cad_bounds joined_b{};
        assert(cad_shape_volume(joined_shape, &joined_vol) == CAD_OK);
        assert(cad_shape_bounds(joined_shape, &joined_b) == CAD_OK);
        assert(near(joined_vol, 2.0 * expected_half_vol, 1e-5));
        assert(near(joined_b.min.x, -30.0, 1e-6) && near(joined_b.max.x, 30.0, 1e-6));
        assert(near(joined_b.min.z, 0.0, 1e-6) && near(joined_b.max.z, 30.0, 1e-6));
        cad_shape_destroy(joined_shape);

        // 1c. Mirror across tilted 45-deg plane (normal = (1, 1, 0), origin = (0, 0, 0))
        //     Maps (x, y, z) -> (-y, -x, z), so [0..30] x [0..12] -> [-12..0] x [-30..0]
        ops[3].flags = 0u;
        ops[3].b = {1.0, 1.0, 0.0};
        cad_shape tilted_shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 4u, "b\nr\nl\nmt", -1, 0, &tilted_shape) == CAD_OK);
        double tilted_vol = 0.0;
        cad_bounds tilted_b{};
        assert(cad_shape_volume(tilted_shape, &tilted_vol) == CAD_OK);
        assert(cad_shape_bounds(tilted_shape, &tilted_b) == CAD_OK);
        assert(tilted_vol > 0.0 && near(tilted_vol, expected_half_vol, 1e-6));
        assert(near(tilted_b.min.x, -12.0, 1e-6) && near(tilted_b.max.x, 0.0, 1e-6));
        assert(near(tilted_b.min.y, -30.0, 1e-6) && near(tilted_b.max.y, 0.0, 1e-6));
        assert(near(tilted_b.min.z, 0.0, 1e-6) && near(tilted_b.max.z, 30.0, 1e-6));
        cad_shape_destroy(tilted_shape);
    }

    // 2. Drafted Extrude (40x40 base, height = 20, draft = 10 deg, plus with 10x10 inner hole)
    {
        const double h = 20.0;
        const double draft_deg = 10.0;
        const double t = h * std::tan(draft_deg * (kPi / 180.0));
        const double a1_out = 40.0 * 40.0;
        const double w2_out = 40.0 - 2.0 * t;
        const double a2_out = w2_out * w2_out;
        const double expected_outer_vol = (h / 3.0) * (a1_out + a2_out + std::sqrt(a1_out * a2_out));

        std::vector<double> sq_xy = {-20.0, -20.0, 20.0, -20.0, 20.0, 20.0, -20.0, 20.0};
        const auto loops_1 = make_loops({4u});
        auto ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        ext.a = {0.0, 0.0, 0.0};
        ext.b = {1.0, 0.0, 0.0};
        ext.c = {0.0, 0.0, 1.0};
        ext.p0 = h;
        ext.p1 = draft_deg;
        ext.profile_loop_offset = 0u;
        ext.profile_loop_count = 1u;

        cad_shape frustum = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, sq_xy.data(), 8u, loops_1.data(), 1u, nullptr, 0u, "frustum", -1, 0, &frustum) == CAD_OK);
        double vol = 0.0;
        cad_bounds b{};
        assert(cad_shape_volume(frustum, &vol) == CAD_OK);
        assert(cad_shape_bounds(frustum, &b) == CAD_OK);
        assert(near(vol, expected_outer_vol, 1e-4));
        assert(near(b.min.x, -20.0, 1e-6) && near(b.max.x, 20.0, 1e-6));
        assert(near(b.min.z, 0.0, 1e-6) && near(b.max.z, 20.0, 1e-6));
        cad_shape_destroy(frustum);

        // Drafted Extrude with 10x10 inner square hole (hole expands to (10 + 2t) at top!)
        std::vector<double> holed_xy = {
            -20.0, -20.0, 20.0, -20.0, 20.0, 20.0, -20.0, 20.0,
            -5.0, -5.0, -5.0, 5.0, 5.0, 5.0, 5.0, -5.0
        };
        const auto loops_2 = make_loops({4u, 4u});
        ext.profile_loop_count = 2u;
        const double a1_hole = 10.0 * 10.0;
        const double w2_hole = 10.0 + 2.0 * t;
        const double a2_hole = w2_hole * w2_hole;
        const double expected_hole_vol = (h / 3.0) * (a1_hole + a2_hole + std::sqrt(a1_hole * a2_hole));
        const double expected_holed_vol = expected_outer_vol - expected_hole_vol;

        cad_shape holed = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, holed_xy.data(), 16u, loops_2.data(), 2u, nullptr, 0u, "holed", -1, 0, &holed) == CAD_OK);
        assert(cad_shape_volume(holed, &vol) == CAD_OK);
        assert(near(vol, expected_holed_vol, 1e-3));
        cad_shape_destroy(holed);
    }

    // 3. CAD_FEATURE_OP_DRAFT: 60x40x20 box (angle=5 deg, pull=+Z, neutral z=0)
    //    AND FEATURE_TAG draft on a fused 20x20x15 boss leaving 60x40x20 base vertical!
    {
        const double w = 60.0;
        const double d = 40.0;
        const double h = 20.0;
        const double angle_deg = 5.0;
        const double t = h * std::tan(angle_deg * (kPi / 180.0));
        const double expected_box_draft_vol = h * (w * d - t * (w + d) + (4.0 / 3.0) * t * t);

        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {w, d, h};
        auto dr = make_op(CAD_FEATURE_OP_DRAFT);
        dr.target = 0;
        dr.a = {0.0, 0.0, 0.0};
        dr.b = {0.0, 0.0, 1.0};
        dr.p0 = angle_deg;
        std::vector<cad_feature_op> ops = {box, dr};

        cad_shape drafted_box = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-draft", -1, 0, &drafted_box) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(drafted_box, &vol) == CAD_OK);
        assert(near(vol, expected_box_draft_vol, 1e-3));
        cad_shape_destroy(drafted_box);

        // FEATURE_TAG draft on fused 20x20x15 boss (neutral z = 20, pull = +Z, angle = 5 deg)
        std::vector<cad_feature_op> boss_ops;
        auto base = make_op(CAD_FEATURE_OP_BOX);
        base.b = {60.0, 40.0, 20.0};
        boss_ops.push_back(base);

        auto boss = make_op(CAD_FEATURE_OP_BOX);
        boss.a = {20.0, 10.0, 20.0};
        boss.b = {20.0, 20.0, 15.0};
        boss_ops.push_back(boss);

        auto fused = make_op(CAD_FEATURE_OP_FUSE);
        fused.target = 0;
        fused.tool = 1;
        boss_ops.push_back(fused);

        auto boss_dr = make_op(CAD_FEATURE_OP_DRAFT);
        boss_dr.target = 2;
        boss_dr.tool = 1; // non-consuming metadata reference to boss tag!
        boss_dr.flags = CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
        boss_dr.a = {0.0, 0.0, 20.0};
        boss_dr.b = {0.0, 0.0, 1.0};
        boss_dr.p0 = angle_deg;
        boss_ops.push_back(boss_dr);

        cad_shape drafted_boss = 0;
        assert(cad_feature_graph_execute(
            boss_ops.data(), 4u, "bp-base\nbp-boss\nbp-fused\nbp-draft", -1, 0, &drafted_boss) == CAD_OK);
        assert(cad_shape_volume(drafted_boss, &vol) == CAD_OK);
        const double tb = 15.0 * std::tan(angle_deg * (kPi / 180.0));
        const double expected_boss_vol =
            60.0 * 40.0 * 20.0 + 15.0 * (20.0 * 20.0 - tb * 40.0 + (4.0 / 3.0) * tb * tb);
        assert(near(vol, expected_boss_vol, 1e-3));
        cad_shape_destroy(drafted_boss);
    }

    // 4. Validation error cases -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.b = {20.0, 20.0, 20.0};

        // Mirror zero normal
        auto bad_mir = make_op(CAD_FEATURE_OP_MIRROR);
        bad_mir.target = 0;
        bad_mir.b = {0.0, 0.0, 0.0};
        std::vector<cad_feature_op> m_ops = {box, bad_mir};
        assert(cad_feature_graph_execute(m_ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Mirror unknown flag
        m_ops[1].b = {1.0, 0.0, 0.0};
        m_ops[1].flags = 0x4u;
        assert(cad_feature_graph_execute(m_ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Drafted extrude angle >= 85 deg
        std::vector<double> sq_xy = {-10.0, -10.0, 10.0, -10.0, 10.0, 10.0, -10.0, 10.0};
        const auto loops_1 = make_loops({4u});
        auto bad_ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        bad_ext.b = {1.0, 0.0, 0.0};
        bad_ext.c = {0.0, 0.0, 1.0};
        bad_ext.p0 = 20.0;
        bad_ext.p1 = 85.0;
        bad_ext.profile_loop_offset = 0u;
        bad_ext.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, sq_xy.data(), 8u, loops_1.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Drafted extrude collapsing top polygon (20x20 base, h=20, draft=35 deg -> offset > 10)
        bad_ext.p1 = 35.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, sq_xy.data(), 8u, loops_1.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Draft angle == 0
        auto bad_dr = make_op(CAD_FEATURE_OP_DRAFT);
        bad_dr.target = 0;
        bad_dr.b = {0.0, 0.0, 1.0};
        bad_dr.p0 = 0.0;
        std::vector<cad_feature_op> d_ops = {box, bad_dr};
        assert(cad_feature_graph_execute(d_ops.data(), 2u, "b\nd", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Draft zero pull direction
        d_ops[1].p0 = 5.0;
        d_ops[1].b = {0.0, 0.0, 0.0};
        assert(cad_feature_graph_execute(d_ops.data(), 2u, "b\nd", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Draft bad FEATURE_TAG tool index
        d_ops[1].b = {0.0, 0.0, 1.0};
        d_ops[1].flags = CAD_FEATURE_FACE_SELECT_FEATURE_TAG;
        d_ops[1].tool = 1;
        assert(cad_feature_graph_execute(d_ops.data(), 2u, "b\nd", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_helix_and_rib() {
    constexpr double kPi = 3.14159265358979323846;

    // 1. Parametric 3D Helix Sweep (coil spring, tapered conical helix, subtracted helical groove)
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

        // 1a. 3-turn coil spring (R = 15, wire r = 2, pitch = 10, height = 30, 24 segs/turn)
        const std::vector<double> spring_path = build_helix_path(15.0, 15.0, 30.0, 3.0, 24, false);
        const std::uint32_t spring_pts = static_cast<std::uint32_t>(spring_path.size() / 3u);
        std::vector<double> wire_xy;
        constexpr std::uint32_t kWireSegs = 16u;
        for (std::uint32_t k = 0; k < kWireSegs; ++k) {
            const double ang = 2.0 * kPi * static_cast<double>(k) / static_cast<double>(kWireSegs);
            wire_xy.push_back(2.0 * std::cos(ang));
            wire_xy.push_back(2.0 * std::sin(ang));
        }
        const auto loops_wire = make_loops({kWireSegs});
        auto spring_op = make_op(CAD_FEATURE_OP_SWEEP);
        spring_op.a = {1.0, 0.0, 0.0};
        spring_op.p0 = 0.0;
        spring_op.p1 = static_cast<double>(spring_pts);
        spring_op.profile_loop_offset = 0u;
        spring_op.profile_loop_count = 1u;

        cad_shape spring = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &spring_op, 1u, wire_xy.data(), static_cast<std::uint32_t>(wire_xy.size()),
            loops_wire.data(), 1u, spring_path.data(), static_cast<std::uint32_t>(spring_path.size()),
            "bp-spring", -1, 0, &spring) == CAD_OK);
        double vol = 0.0;
        cad_bounds b{};
        assert(cad_shape_volume(spring, &vol) == CAD_OK);
        assert(cad_shape_bounds(spring, &b) == CAD_OK);
        const double poly_area = 0.5 * static_cast<double>(kWireSegs) * 4.0 * std::sin(2.0 * kPi / kWireSegs);
        const double helix_len = 3.0 * std::sqrt(std::pow(2.0 * kPi * 15.0, 2.0) + 10.0 * 10.0);
        const double expected_spring_vol = poly_area * helix_len;
        assert(std::abs(vol - expected_spring_vol) / expected_spring_vol < 0.03);
        assert(near(b.min.x, -17.0, 0.25) && near(b.max.x, 17.0, 0.25));
        assert(near(b.min.y, -17.0, 0.25) && near(b.max.y, 17.0, 0.25));
        assert(b.min.z <= 0.1 && b.min.z >= -2.5);
        assert(b.max.z >= 29.9 && b.max.z <= 32.5);
        cad_shape_destroy(spring);

        // 1b. 2-turn tapered conical helix (r0 = 18 -> r1 = 8, height = 24, square 3x3 section)
        const std::vector<double> cone_path = build_helix_path(18.0, 8.0, 24.0, 2.0, 24, true);
        const std::uint32_t cone_pts = static_cast<std::uint32_t>(cone_path.size() / 3u);
        std::vector<double> sq3_xy = {-1.5, -1.5, 1.5, -1.5, 1.5, 1.5, -1.5, 1.5};
        const auto loops_sq = make_loops({4u});
        auto cone_op = make_op(CAD_FEATURE_OP_SWEEP);
        cone_op.a = {1.0, 0.0, 0.0};
        cone_op.p0 = 0.0;
        cone_op.p1 = static_cast<double>(cone_pts);
        cone_op.profile_loop_offset = 0u;
        cone_op.profile_loop_count = 1u;

        cad_shape cone_helix = 0;
        assert(cad_feature_graph_execute_with_profiles(
            &cone_op, 1u, sq3_xy.data(), 8u, loops_sq.data(), 1u,
            cone_path.data(), static_cast<std::uint32_t>(cone_path.size()),
            "bp-cone-helix", -1, 0, &cone_helix) == CAD_OK);
        assert(cad_shape_volume(cone_helix, &vol) == CAD_OK);
        assert(cad_shape_bounds(cone_helix, &b) == CAD_OK);
        assert(vol > 1000.0 && vol < 2500.0);
        assert(b.max.x > 17.0 && b.min.x < -15.0);
        assert(b.max.z > 23.0);
        cad_shape_destroy(cone_helix);

        // 1c. Subtracted helical groove cut from a cylinder (R_cyl = 12, groove at R = 12, r_wire = 1.5)
        const std::vector<double> groove_path = build_helix_path(12.0, 12.0, 20.0, 2.0, 24, false);
        const std::uint32_t groove_pts = static_cast<std::uint32_t>(groove_path.size() / 3u);
        std::vector<double> groove_xy = {-1.5, -1.5, 1.5, -1.5, 1.5, 1.5, -1.5, 1.5};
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

        cad_shape threaded = 0;
        assert(cad_feature_graph_execute_with_profiles(
            thread_ops.data(), 3u, groove_xy.data(), 8u, loops_sq.data(), 1u,
            groove_path.data(), static_cast<std::uint32_t>(groove_path.size()),
            "bp-shaft\nbp-groove\nbp-threaded", -1, 0, &threaded) == CAD_OK);
        assert(cad_shape_volume(threaded, &vol) == CAD_OK);
        const double full_cyl_vol = kPi * 144.0 * 26.0;
        assert(vol > full_cyl_vol * 0.85 && vol < full_cyl_vol - 300.0);
        cad_shape_destroy(threaded);
    }

    // 2. Structural Rib (CAD_FEATURE_OP_RIB = 22): closed gussets + open-path webs + draft + fusion
    {
        // 2a. Standalone closed triangular gusset on XZ plane (midplane symmetric, thickness = 6)
        std::vector<double> tri_xy = {0.0, 0.0, 30.0, 0.0, 0.0, 30.0};
        const auto loops_tri = make_loops({3u});
        auto gusset = make_op(CAD_FEATURE_OP_RIB);
        gusset.a = {0.0, 0.0, 0.0};
        gusset.b = {1.0, 0.0, 0.0};
        gusset.c = {0.0, -1.0, 0.0}; // XZ plane: dx=+X, dy=+Z, dz=-Y
        gusset.p0 = 6.0;
        gusset.p1 = 0.0;
        gusset.p2 = 0.0;
        gusset.profile_loop_offset = 0u;
        gusset.profile_loop_count = 1u;

        cad_shape shape = 0;
        double vol = 0.0;
        cad_bounds b{};
        assert(cad_feature_graph_execute_with_profiles(
            &gusset, 1u, tri_xy.data(), 6u, loops_tri.data(), 1u, nullptr, 0u,
            "bp-gusset", -1, 0, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        assert(near(vol, 0.5 * 30.0 * 30.0 * 6.0, 1e-4));
        assert(near(b.min.x, 0.0, 1e-4) && near(b.max.x, 30.0, 1e-4));
        assert(near(b.min.y, -3.0, 1e-4) && near(b.max.y, 3.0, 1e-4));
        assert(near(b.min.z, 0.0, 1e-4) && near(b.max.z, 30.0, 1e-4));
        cad_shape_destroy(shape);

        // 2b. One-sided closed gusset (SIDE_POSITIVE & SIDE_NEGATIVE along +Z on XY plane)
        gusset.c = {0.0, 0.0, 1.0};
        gusset.flags = CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE;
        assert(cad_feature_graph_execute_with_profiles(
            &gusset, 1u, tri_xy.data(), 6u, loops_tri.data(), 1u, nullptr, 0u,
            "bp-gusset-pos", -1, 0, &shape) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        assert(near(b.min.z, 0.0, 1e-4) && near(b.max.z, 6.0, 1e-4));
        cad_shape_destroy(shape);

        gusset.flags = CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE;
        assert(cad_feature_graph_execute_with_profiles(
            &gusset, 1u, tri_xy.data(), 6u, loops_tri.data(), 1u, nullptr, 0u,
            "bp-gusset-neg", -1, 0, &shape) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        assert(near(b.min.z, -6.0, 1e-4) && near(b.max.z, 0.0, 1e-4));
        cad_shape_destroy(shape);

        // 2c. Closed gusset fused directly into an L-bracket target (target >= 0)
        std::vector<cad_feature_op> bracket_ops;
        auto base_plate = make_op(CAD_FEATURE_OP_BOX);
        base_plate.a = {0.0, -15.0, -5.0};
        base_plate.b = {40.0, 30.0, 5.0};
        bracket_ops.push_back(base_plate);

        auto wall = make_op(CAD_FEATURE_OP_BOX);
        wall.a = {-5.0, -15.0, -5.0};
        wall.b = {5.0, 30.0, 45.0};
        bracket_ops.push_back(wall);

        auto bracket_fuse = make_op(CAD_FEATURE_OP_FUSE);
        bracket_fuse.target = 0;
        bracket_fuse.tool = 1;
        bracket_ops.push_back(bracket_fuse);

        auto fused_gusset = make_op(CAD_FEATURE_OP_RIB);
        fused_gusset.target = 2;
        fused_gusset.a = {0.0, 0.0, 0.0};
        fused_gusset.b = {1.0, 0.0, 0.0};
        fused_gusset.c = {0.0, -1.0, 0.0};
        fused_gusset.p0 = 6.0;
        fused_gusset.profile_loop_offset = 0u;
        fused_gusset.profile_loop_count = 1u;
        bracket_ops.push_back(fused_gusset);

        assert(cad_feature_graph_execute_with_profiles(
            bracket_ops.data(), 4u, tri_xy.data(), 6u, loops_tri.data(), 1u, nullptr, 0u,
            "bp-base\nbp-wall\nbp-l\nbp-gusset", -1, 0, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        const double expected_bracket_vol = 40.0 * 30.0 * 5.0 + 5.0 * 30.0 * 45.0 + 2700.0;
        assert(near(vol, expected_bracket_vol, 1e-3));
        cad_shape_destroy(shape);

        // 2d. Open-path straight web rib (2 vertices, thickness = 4, depth = 15, midplane)
        std::vector<double> straight_xy = {0.0, 0.0, 40.0, 0.0};
        const auto loops_2 = make_loops({2u});
        auto web = make_op(CAD_FEATURE_OP_RIB);
        web.flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB;
        web.a = {0.0, 0.0, 0.0};
        web.b = {1.0, 0.0, 0.0};
        web.c = {0.0, 0.0, 1.0};
        web.p0 = 4.0;
        web.p1 = 15.0;
        web.p2 = 0.0;
        web.profile_loop_offset = 0u;
        web.profile_loop_count = 1u;

        assert(cad_feature_graph_execute_with_profiles(
            &web, 1u, straight_xy.data(), 4u, loops_2.data(), 1u, nullptr, 0u,
            "bp-web", -1, 0, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        assert(near(vol, 40.0 * 4.0 * 15.0, 1e-4));
        assert(near(b.min.x, 0.0, 1e-4) && near(b.max.x, 40.0, 1e-4));
        assert(near(b.min.y, -2.0, 1e-4) && near(b.max.y, 2.0, 1e-4));
        assert(near(b.min.z, 0.0, 1e-4) && near(b.max.z, 15.0, 1e-4));
        cad_shape_destroy(shape);

        // 2e. Open-path L-shaped multi-segment web fused onto base plate + drafted web
        std::vector<double> lweb_xy = {0.0, 0.0, 30.0, 0.0, 30.0, 25.0};
        const auto loops_3 = make_loops({3u});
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

        assert(cad_feature_graph_execute_with_profiles(
            tray_ops.data(), 2u, lweb_xy.data(), 6u, loops_3.data(), 1u, nullptr, 0u,
            "bp-floor\nbp-lweb", -1, 0, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        // L-web centerline = 30 + 25 = 55, width = 4 -> exact area = 220, vol = 2640
        assert(near(vol, 60.0 * 50.0 * 5.0 + 55.0 * 4.0 * 12.0, 1e-3));
        cad_shape_destroy(shape);

        // Drafted open-path web (3 deg taper on thickness = 4, depth = 12 -> wall narrows cleanly)
        tray_ops[1].p2 = 3.0;
        assert(cad_feature_graph_execute_with_profiles(
            tray_ops.data(), 2u, lweb_xy.data(), 6u, loops_3.data(), 1u, nullptr, 0u,
            "bp-floor\nbp-lweb-draft", -1, 0, &shape) == CAD_OK);
        double drafted_vol = 0.0;
        assert(cad_shape_volume(shape, &drafted_vol) == CAD_OK);
        assert(drafted_vol > 60.0 * 50.0 * 5.0 + 1500.0 && drafted_vol < 60.0 * 50.0 * 5.0 + 2640.0);
        cad_shape_destroy(shape);
    }

    // 3. Rib validation errors -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        std::vector<double> seg_xy = {0.0, 0.0, 30.0, 0.0};
        const auto loops_2 = make_loops({2u});

        auto bad = make_op(CAD_FEATURE_OP_RIB);
        bad.flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB | CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE |
                    CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE;
        bad.b = {1.0, 0.0, 0.0};
        bad.c = {0.0, 0.0, 1.0};
        bad.p0 = 4.0;
        bad.p1 = 10.0;
        bad.profile_loop_offset = 0u;
        bad.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad, 1u, seg_xy.data(), 4u, loops_2.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Open web with p1 == 0
        bad.flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB;
        bad.p1 = 0.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad, 1u, seg_xy.data(), 4u, loops_2.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Closed gusset with 2-vertex loop -> rejected!
        bad.flags = CAD_FEATURE_RIB_FLAG_NONE;
        bad.p1 = 0.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad, 1u, seg_xy.data(), 4u, loops_2.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Open web with excessive draft collapsing thickness (4mm wall, h=20, 15deg -> offset > 5mm)
        bad.flags = CAD_FEATURE_RIB_FLAG_OPEN_WEB;
        bad.p1 = 20.0;
        bad.p2 = 15.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad, 1u, seg_xy.data(), 4u, loops_2.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);

        // Open web with 180-deg foldback
        std::vector<double> fold_xy = {0.0, 0.0, 20.0, 0.0, 0.0, 0.0};
        const auto loops_3 = make_loops({3u});
        bad.p2 = 0.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad, 1u, fold_xy.data(), 6u, loops_3.data(), 1u, nullptr, 0u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_counterbore_countersink_and_threads() {
    // 1. Native Counterbore Hole (through & blind with entry margin)
    {
        // Plate 40x40x20 [0, 40] x [0, 40] x [0, 20], hole centered at (20, 20, 20) along -Z
        // Bore R=4, Counterbore R=8 depth=6, entry margin=0.5 (from = -0.5, to = 20.5)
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
        cbore.p2 = 4.0;   // bore radius
        cbore.p3 = 8.0;   // cbore radius
        cbore.c = {6.0, 0.5, 0.0}; // depth = 6.0, entry_margin = 0.5
        ops.push_back(cbore);

        cad_shape shape = 0;
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            "bp-plate\nbp-cbore", -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        assert(shape != 0);
        double vol = 0.0;
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        const double expected = 40.0 * 40.0 * 20.0 - kPi * 64.0 * 6.0 - kPi * 16.0 * 14.0;
        assert(near(vol, expected, 1e-2));
        cad_shape_destroy(shape);

        // Blind counterbore: depth=15, cbore depth=5, entry margin=0.25
        ops[1].p0 = -0.25;
        ops[1].p1 = 15.0;
        ops[1].c = {5.0, 0.25, 0.0};
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            "bp-plate\nbp-cbore-blind", -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        const double expected_blind = 40.0 * 40.0 * 20.0 - kPi * 64.0 * 5.0 - kPi * 16.0 * 10.0;
        assert(near(vol, expected_blind, 1e-2));
        cad_shape_destroy(shape);
    }

    // 2. Native Countersink Hole (90-deg and 82-deg, through & blind with entry margin)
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
        csink.p2 = 3.0;   // bore radius
        csink.p3 = 7.0;   // mouth radius
        csink.c = {90.0, 0.5, 0.0}; // 90 deg included angle (h_cone = 4.0), entry_margin = 0.5
        ops.push_back(csink);

        cad_shape shape = 0;
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            "bp-plate\nbp-csink90", -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        // Frustum volume: (pi/3) * 4 * (49 + 21 + 9) = (316/3)*pi, bore: pi * 9 * 16 = 144*pi
        const double v_cone90 = (kPi / 3.0) * 4.0 * (49.0 + 21.0 + 9.0);
        const double expected90 = 40.0 * 40.0 * 20.0 - v_cone90 - kPi * 9.0 * 16.0;
        assert(near(vol, expected90, 1e-2));
        cad_shape_destroy(shape);

        // 82-deg ANSI countersink on tilted +X face
        ops[1].a = {40.0, 20.0, 10.0};
        ops[1].b = {-1.0, 0.0, 0.0};
        ops[1].p0 = -0.5;
        ops[1].p1 = 15.0; // blind depth = 15
        ops[1].c = {82.0, 0.5, 0.0};
        assert(cad_feature_graph_execute(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            "bp-plate\nbp-csink82", -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        const double h82 = (7.0 - 3.0) / std::tan(41.0 * kPi / 180.0);
        const double v_cone82 = (kPi / 3.0) * h82 * (49.0 + 21.0 + 9.0);
        const double expected82 = 40.0 * 40.0 * 20.0 - v_cone82 - kPi * 9.0 * (15.0 - h82);
        assert(near(vol, expected82, 1e-2));
        cad_shape_destroy(shape);
    }

    // 3. Axis-locked Helical Sweep Physical M8x1.25 External & Internal Threads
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
        std::vector<double> path_xyz;
        path_xyz.reserve(static_cast<std::size_t>(steps + 1) * 3u);
        for (int k = 0; k <= steps; ++k) {
            const double u = static_cast<double>(k) / static_cast<double>(steps);
            const double th = 2.0 * kPi * turns * u;
            path_xyz.push_back(r_major * std::cos(th));
            path_xyz.push_back(r_major * std::sin(th));
            path_xyz.push_back(length * u);
        }
        std::vector<double> ext_groove = {
            -h_th, -0.5 * w_root,
             0.0,  -0.5 * w_surf,
             clr,  -0.5 * w_surf,
             clr,   0.5 * w_surf,
             0.0,   0.5 * w_surf,
            -h_th,  0.5 * w_root
        };
        const auto loops_6 = make_loops({6u});

        std::vector<cad_feature_op> ext_ops;
        auto shaft = make_op(CAD_FEATURE_OP_CYLINDER);
        shaft.a = {0.0, 0.0, 0.0};
        shaft.b = {0.0, 0.0, 1.0};
        shaft.p0 = 0.0;
        shaft.p1 = length;
        shaft.p2 = r_major;
        ext_ops.push_back(shaft);

        auto groove = make_op(CAD_FEATURE_OP_SWEEP);
        groove.flags = CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS;
        groove.b = {0.0, 0.0, 1.0};
        groove.c = {0.0, 0.0, 0.0};
        groove.p0 = 0.0;
        groove.p1 = static_cast<double>(steps + 1);
        groove.profile_loop_offset = 0u;
        groove.profile_loop_count = 1u;
        ext_ops.push_back(groove);

        auto cut = make_op(CAD_FEATURE_OP_CUT);
        cut.target = 0;
        cut.tool = 1;
        ext_ops.push_back(cut);

        cad_shape shape = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ext_ops.data(), static_cast<std::uint32_t>(ext_ops.size()),
            ext_groove.data(), static_cast<std::uint32_t>(ext_groove.size()),
            loops_6.data(), 1u,
            path_xyz.data(), static_cast<std::uint32_t>(path_xyz.size()),
            "bp-shaft\nbp-groove\nbp-m8-ext", -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        double ext_vol = 0.0;
        assert(cad_shape_volume(shape, &ext_vol) == CAD_OK);
        const double shaft_vol = kPi * r_major * r_major * length;
        const double core_vol = kPi * r_minor * r_minor * length;
        assert(ext_vol > core_vol && ext_vol < shaft_vol);
        cad_shape_destroy(shape);

        // Internal M8x1.25 thread cut into a 20x20x7.5 nut block with r_minor tap drill bore
        std::vector<double> int_path_xyz;
        int_path_xyz.reserve(static_cast<std::size_t>(steps + 1) * 3u);
        for (int k = 0; k <= steps; ++k) {
            const double u = static_cast<double>(k) / static_cast<double>(steps);
            const double th = 2.0 * kPi * turns * u;
            int_path_xyz.push_back(r_minor * std::cos(th));
            int_path_xyz.push_back(r_minor * std::sin(th));
            int_path_xyz.push_back(length * u);
        }
        std::vector<double> int_groove = {
            -clr,  -0.5 * w_surf,
             0.0,  -0.5 * w_surf,
             h_th, -0.5 * w_root,
             h_th,  0.5 * w_root,
             0.0,   0.5 * w_surf,
            -clr,   0.5 * w_surf
        };
        std::vector<cad_feature_op> int_ops;
        auto nut = make_op(CAD_FEATURE_OP_BOX);
        nut.a = {-10.0, -10.0, 0.0};
        nut.b = {20.0, 20.0, length};
        int_ops.push_back(nut);

        auto tap_bore = make_op(CAD_FEATURE_OP_HOLE);
        tap_bore.target = 0;
        tap_bore.a = {0.0, 0.0, 0.0};
        tap_bore.b = {0.0, 0.0, 1.0};
        tap_bore.p0 = -0.5;
        tap_bore.p1 = length + 0.5;
        tap_bore.p2 = r_minor;
        int_ops.push_back(tap_bore);

        auto int_sw = make_op(CAD_FEATURE_OP_SWEEP);
        int_sw.flags = CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS;
        int_sw.b = {0.0, 0.0, 1.0};
        int_sw.c = {0.0, 0.0, 0.0};
        int_sw.p0 = 0.0;
        int_sw.p1 = static_cast<double>(steps + 1);
        int_sw.profile_loop_offset = 0u;
        int_sw.profile_loop_count = 1u;
        int_ops.push_back(int_sw);

        auto int_cut = make_op(CAD_FEATURE_OP_CUT);
        int_cut.target = 1;
        int_cut.tool = 2;
        int_ops.push_back(int_cut);

        assert(cad_feature_graph_execute_with_profiles(
            int_ops.data(), static_cast<std::uint32_t>(int_ops.size()),
            int_groove.data(), static_cast<std::uint32_t>(int_groove.size()),
            loops_6.data(), 1u,
            int_path_xyz.data(), static_cast<std::uint32_t>(int_path_xyz.size()),
            "bp-nut\nbp-tap\nbp-groove\nbp-m8-int", -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        double int_vol = 0.0;
        assert(cad_shape_volume(shape, &int_vol) == CAD_OK);
        const double drilled_nut_vol = 20.0 * 20.0 * length - core_vol;
        const double max_cut_nut_vol = 20.0 * 20.0 * length - shaft_vol;
        assert(int_vol > max_cut_nut_vol && int_vol < drilled_nut_vol);
        cad_shape_destroy(shape);
    }

    // 4. Validation errors (mutual exclusion, bad radii/depth/angle, bad lock axis) -> 0 leaks
    {
        cad_shape out = 0;
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {40.0, 40.0, 20.0};
        ops.push_back(box);

        auto h = make_op(CAD_FEATURE_OP_HOLE);
        h.target = 0;
        h.a = {20.0, 20.0, 20.0};
        h.b = {0.0, 0.0, -1.0};
        h.p0 = 0.0;
        h.p1 = 20.0;
        h.p2 = 4.0;
        h.p3 = 8.0;
        h.c = {5.0, 0.0, 0.0};

        // Both counterbore and countersink flags set
        h.flags = CAD_FEATURE_HOLE_FLAG_COUNTERBORE | CAD_FEATURE_HOLE_FLAG_COUNTERSINK;
        ops.push_back(h);
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Counterbore radius <= bore radius
        ops[1].flags = CAD_FEATURE_HOLE_FLAG_COUNTERBORE;
        ops[1].p3 = 4.0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Counterbore depth >= hole span
        ops[1].p3 = 8.0;
        ops[1].c = {20.0, 0.0, 0.0};
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Countersink angle >= 180 deg
        ops[1].flags = CAD_FEATURE_HOLE_FLAG_COUNTERSINK;
        ops[1].c = {180.0, 0.0, 0.0};
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

        // Countersink too deep for hole span (small angle 10 deg -> h_cone ~ 45.7 > 20)
        ops[1].c = {10.0, 0.0, 0.0};
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);
    }

    assert_zero_handles();
}

void test_split_and_bolt_circle_holes() {
    // 1. Axis-aligned Split (KEEP_POSITIVE & KEEP_NEGATIVE) with exact volume & bounds
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {40.0, 30.0, 20.0};
        ops.push_back(box);

        auto sp = make_op(CAD_FEATURE_OP_SPLIT);
        sp.target = 0;
        sp.a = {0.0, 0.0, 8.0};
        sp.b = {0.0, 0.0, 1.0};
        sp.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE;
        ops.push_back(sp);

        cad_shape shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-split-pos", -1,
            CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        double vol = 0.0;
        cad_bounds b = {};
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        assert(std::abs(vol - 40.0 * 30.0 * 12.0) < 1e-3);
        assert(std::abs(b.min.z - 8.0) < 1e-4 && std::abs(b.max.z - 20.0) < 1e-4);
        cad_shape_destroy(shape);

        ops[1].flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-box\nbp-split-neg", -1,
            CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        assert(std::abs(vol - 40.0 * 30.0 * 8.0) < 1e-3);
        assert(std::abs(b.min.z - 0.0) < 1e-4 && std::abs(b.max.z - 8.0) < 1e-4);
        cad_shape_destroy(shape);
    }

    // 2. Oblique 45-deg Split cuts cube diagonally in exact half
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {-10.0, -10.0, -10.0};
        box.b = {20.0, 20.0, 20.0};
        ops.push_back(box);

        auto sp = make_op(CAD_FEATURE_OP_SPLIT);
        sp.target = 0;
        sp.a = {0.0, 0.0, 0.0};
        sp.b = {1.0, 0.0, 1.0};
        sp.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE;
        ops.push_back(sp);

        cad_shape shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "bp-cube\nbp-diag", -1,
            CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(std::abs(vol - 4000.0) < 1e-2);
        cad_shape_destroy(shape);
    }

    // 3. Flange with 6-hole counterbored bolt circle + half-flange split trim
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

        cad_shape shape = 0;
        assert(cad_feature_graph_execute(ops.data(), static_cast<std::uint32_t>(ops.size()), "", -1,
            CAD_FEATURE_GRAPH_FLAG_NONE, &shape) == CAD_OK);
        double vol = 0.0;
        cad_bounds b = {};
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(cad_shape_bounds(shape, &b) == CAD_OK);
        const double full_flange = kPi * 1600.0 * 12.0 - 6.0 * (kPi * 30.25 * 4.0 + kPi * 9.0 * 8.0);
        assert(std::abs(vol - 0.5 * full_flange) / (0.5 * full_flange) < 1e-3);
        assert(std::abs(b.min.y - 0.0) < 1e-3 && std::abs(b.max.y - 40.0) < 1e-3);
        cad_shape_destroy(shape);
    }

    // 4. Non-intersecting split keeping whole solid + error rejection (zero normal, bad flags, empty cut)
    {
        std::vector<cad_feature_op> ops;
        auto box = make_op(CAD_FEATURE_OP_BOX);
        box.a = {0.0, 0.0, 0.0};
        box.b = {20.0, 20.0, 10.0};
        ops.push_back(box);

        auto sp = make_op(CAD_FEATURE_OP_SPLIT);
        sp.target = 0;
        sp.a = {0.0, 0.0, -5.0};
        sp.b = {0.0, 0.0, 1.0};
        ops.push_back(sp);

        cad_shape shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &shape) == CAD_OK);
        double vol = 0.0;
        assert(cad_shape_volume(shape, &vol) == CAD_OK);
        assert(std::abs(vol - 4000.0) < 1e-3);
        cad_shape_destroy(shape);

        // Plane removing entire solid -> CAD_ERROR_OPERATION_FAILED
        ops[1].a = {0.0, 0.0, 25.0};
        shape = 0;
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &shape) == CAD_ERROR_OPERATION_FAILED);
        assert(shape == 0);

        // Zero normal -> CAD_ERROR_INVALID_ARGUMENT
        ops[1].a = {0.0, 0.0, 5.0};
        ops[1].b = {0.0, 0.0, 0.0};
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &shape) == CAD_ERROR_INVALID_ARGUMENT);

        // Unknown flags -> CAD_ERROR_INVALID_ARGUMENT
        ops[1].b = {0.0, 0.0, 1.0};
        ops[1].flags = 4u;
        assert(cad_feature_graph_execute(ops.data(), 2u, "", -1, 0, &shape) == CAD_ERROR_INVALID_ARGUMENT);
        assert(shape == 0);
    }

    assert_zero_handles();
}

void test_imported_shape_handles_and_post_machining() {
    // Base 20x15x10 OCCT solid scaled 2x -> 40x30x20, placed with +90 deg Z rotation
    // (dx=(0,1,0), dy=(-1,0,0), dz=(0,0,1)) at origin (5,-3,1) -> [-25,5] x [-3,37] x [1,21],
    // then counterbored through-hole at center (-10,17), split at Z=19 (keep negative),
    // and vertical-edge 1mm fillet — verifying exact analytic volume & zero handle leaks.
    cad_shape blank = 0;
    assert(cad_box(20.0, 15.0, 10.0, &blank) == CAD_OK);
    assert(blank != 0);

    std::vector<cad_feature_op> ops;

    auto imp = make_op(CAD_FEATURE_OP_IMPORT_MESH);
    imp.a = {5.0, -3.0, 1.0};
    imp.b = {0.0, 1.0, 0.0};
    imp.c = {0.0, 0.0, 1.0};
    imp.p0 = 0.0;
    imp.p1 = 2.0;
    ops.push_back(imp);

    auto hole = make_op(CAD_FEATURE_OP_HOLE);
    hole.target = 0;
    hole.flags = CAD_FEATURE_HOLE_FLAG_COUNTERBORE;
    hole.a = {-10.0, 17.0, 21.5};
    hole.b = {0.0, 0.0, -1.0};
    hole.p0 = 0.0;
    hole.p1 = 21.0;
    hole.p2 = 3.0;
    hole.p3 = 6.0;
    hole.c = {5.0, 0.5, 0.0};
    ops.push_back(hole);

    auto sp = make_op(CAD_FEATURE_OP_SPLIT);
    sp.target = 1;
    sp.a = {0.0, 0.0, 19.0};
    sp.b = {0.0, 0.0, 1.0};
    sp.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
    ops.push_back(sp);

    auto fil = make_op(CAD_FEATURE_OP_FILLET);
    fil.target = 2;
    fil.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
    fil.a = {0.0, 0.0, 1.0};
    fil.p0 = 1.0;
    ops.push_back(fil);

    const cad_shape_ref import_refs[1] = {{blank}};
    const double expected_blank_vol = 40.0 * 30.0 * 20.0;
    const double expected_split_vol = 40.0 * 30.0 * 18.0 - (kPi * 36.0 * 3.0 + kPi * 9.0 * 15.0);
    const double expected_fillet_vol = expected_split_vol - (4.0 - kPi) * 1.0 * 1.0 * 18.0;

    // 1. Direct execute_with_inputs
    {
        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_inputs(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            nullptr,
            0u,
            nullptr,
            0u,
            nullptr,
            0u,
            import_refs,
            1u,
            "hxon-blank\nhxon-hole\nhxon-split\nhxon-fillet",
            -1,
            CAD_FEATURE_GRAPH_FLAG_NONE,
            &out) == CAD_OK);
        assert(out != 0);

        // Exactly 2 live shapes: borrowed `blank` + owned `out` (zero intermediate leaks!).
        cad_resource_counts counts{};
        assert(cad_resource_counts_get(&counts) == CAD_OK);
        assert(counts.shape_count == 2u);
        assert(counts.operation_count == 0u);

        double vol = 0.0;
        cad_bounds b{};
        assert(cad_shape_volume(out, &vol) == CAD_OK);
        assert(cad_shape_bounds(out, &b) == CAD_OK);
        assert(near(vol, expected_fillet_vol, 0.05));
        assert(near(b.min.x, -25.0, 1e-3));
        assert(near(b.max.x, 5.0, 1e-3));
        assert(near(b.min.y, -3.0, 1e-3));
        assert(near(b.max.y, 37.0, 1e-3));
        assert(near(b.min.z, 1.0, 1e-3));
        assert(near(b.max.z, 19.0, 1e-3));

        // Borrowed input handle remains untouched and valid.
        double orig_vol = 0.0;
        assert(cad_shape_volume(blank, &orig_vol) == CAD_OK);
        assert(near(orig_vol, 3000.0, 1e-4));

        cad_shape_destroy(out);
    }

    // 2. Batch execute_batch_with_inputs exporting intermediate op 0 (transformed blank) & op 2 (pre-fillet split)
    {
        const std::uint32_t exports[2] = {0u, 2u};
        cad_feature_batch batch = 0;
        assert(cad_feature_graph_execute_batch_with_inputs(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            nullptr,
            0u,
            nullptr,
            0u,
            nullptr,
            0u,
            import_refs,
            1u,
            "hxon-blank\nhxon-hole\nhxon-split\nhxon-fillet",
            -1,
            CAD_FEATURE_GRAPH_FLAG_NONE,
            exports,
            2u,
            &batch) == CAD_OK);
        assert(batch != 0);

        cad_shape res = 0;
        cad_shape exp0 = 0;
        cad_shape exp2 = 0;
        assert(cad_feature_batch_result_shape(batch, &res) == CAD_OK);
        assert(cad_feature_batch_export_shape_at(batch, 0u, &exp0) == CAD_OK);
        assert(cad_feature_batch_export_shape_at(batch, 1u, &exp2) == CAD_OK);

        double v_res = 0.0;
        double v_exp0 = 0.0;
        double v_exp2 = 0.0;
        assert(cad_shape_volume(res, &v_res) == CAD_OK);
        assert(cad_shape_volume(exp0, &v_exp0) == CAD_OK);
        assert(cad_shape_volume(exp2, &v_exp2) == CAD_OK);
        assert(near(v_exp0, expected_blank_vol, 0.05));
        assert(near(v_exp2, expected_split_vol, 0.05));
        assert(near(v_res, expected_fillet_vol, 0.05));

        cad_shape_destroy(res);
        cad_shape_destroy(exp0);
        cad_shape_destroy(exp2);
        cad_feature_batch_destroy(batch);
    }

    // 3. Error paths (null import_shapes, out-of-range index, zero handle, stale handle) leak 0 handles
    {
        cad_shape out = 0;
        // Missing import_shapes -> error
        assert(cad_feature_graph_execute_with_inputs(
            ops.data(), 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u, nullptr, 0u, "", -1, 0u, &out)
            == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Count > 0 with null pointer -> error
        assert(cad_feature_graph_execute_with_inputs(
            ops.data(), 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u, nullptr, 1u, "", -1, 0u, &out)
            == CAD_ERROR_INVALID_ARGUMENT);

        // Out-of-range shape index -> error
        auto bad_idx = imp;
        bad_idx.p0 = 1.0;
        assert(cad_feature_graph_execute_with_inputs(
            &bad_idx, 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u, import_refs, 1u, "", -1, 0u, &out)
            == CAD_ERROR_INVALID_ARGUMENT);

        // Zero handle -> CAD_ERROR_INVALID_HANDLE
        const cad_shape_ref zero_ref[1] = {{0u}};
        assert(cad_feature_graph_execute_with_inputs(
            &imp, 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u, zero_ref, 1u, "", -1, 0u, &out)
            == CAD_ERROR_INVALID_HANDLE);

        // Stale destroyed handle -> CAD_ERROR_INVALID_HANDLE
        cad_shape temp = 0;
        assert(cad_box(5.0, 5.0, 5.0, &temp) == CAD_OK);
        cad_shape_destroy(temp);
        const cad_shape_ref stale_ref[1] = {{temp}};
        assert(cad_feature_graph_execute_with_inputs(
            &imp, 1u, nullptr, 0u, nullptr, 0u, nullptr, 0u, stale_ref, 1u, "", -1, 0u, &out)
            == CAD_ERROR_INVALID_HANDLE);
        assert(out == 0);
    }

    cad_shape_destroy(blank);
    assert_zero_handles();
}

std::vector<std::string> element_names(cad_shape shape, cad_shape_kind kind) {
    std::uint32_t capacity = 0;
    cad_shape_copy_element_names_bytes(shape, kind, nullptr, &capacity);
    std::string text(capacity, '\0');
    assert(cad_shape_copy_element_names_bytes(
        shape, kind, reinterpret_cast<std::uint8_t*>(text.data()), &capacity) == CAD_OK);
    std::vector<std::string> result(1);
    for (char c : text) {
        if (c == '\n') result.emplace_back();
        else result.back() += c;
    }
    return result;
}

bool has_name(const std::vector<std::string>& names, const std::string& name) {
    return std::find(names.begin(), names.end(), name) != names.end();
}

// Every face and edge name is unique, strong, and starts from a tagged op.
void assert_persistent_names(const char* label, cad_shape shape) {
    for (auto kind : {CAD_SHAPE_FACE, CAD_SHAPE_EDGE}) {
        auto names = element_names(shape, kind);
        for (const auto& name : names) {
            const bool strong = !name.empty() && name.find_first_of("#~@") == std::string::npos &&
                name.find(':') != std::string::npos;
            if (!strong) std::cerr << label << ": weak or untagged name " << name << "\n";
            assert(strong);
        }
        std::sort(names.begin(), names.end());
        assert(std::adjacent_find(names.begin(), names.end()) == names.end());
    }
}

// The batch executor names every op's result as Document.recompute would, whether or not the caller tags the op.
void test_persistent_element_names() {
    static_assert(sizeof(cad_feature_op) == 128, "cad_feature_op is a fixed 128-byte ABI struct");
    const std::vector<double> xy = {0, 0, 40, 0, 40, 30, 0, 30,        // extrude: rectangle
                                    10, 0, 20, 0, 20, 8, 10, 8,        // revolve: ring section, off the axis
                                    6, 6, 24, 6, 6, 20};               // rib: triangle
    const auto loops = make_loops({4u, 4u, 3u});
    const auto run = [&](const std::vector<cad_feature_op>& ops, const char* tags) {
        cad_shape shape = 0;
        const auto status = cad_feature_graph_execute_with_profiles(
            ops.data(), static_cast<std::uint32_t>(ops.size()), xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), static_cast<std::uint32_t>(loops.size()), nullptr, 0, tags, -1, CAD_FEATURE_GRAPH_FLAG_NONE, &shape);
        if (status != CAD_OK) std::cerr << cad_last_error() << "\n";
        assert(status == CAD_OK);
        return shape;
    };
    const auto box = [&](cad_vec3 at, cad_vec3 size) {
        auto op = make_op(CAD_FEATURE_OP_BOX);
        op.a = at;
        op.b = size;
        return op;
    };
    const auto on = [&](std::uint32_t opcode, int target, int tool = CAD_FEATURE_OP_NO_INPUT) {
        auto op = make_op(opcode);
        op.target = target;
        op.tool = tool;
        return op;
    };
    const auto plate = box({0, 0, 0}, {40, 30, 10});
    auto cylinder = make_op(CAD_FEATURE_OP_CYLINDER);
    cylinder.b = {0, 0, 1};
    cylinder.p1 = 12;
    cylinder.p2 = 5;
    auto sphere = make_op(CAD_FEATURE_OP_SPHERE);
    sphere.p0 = 5;
    auto extrude = make_op(CAD_FEATURE_OP_EXTRUDE);
    extrude.b = {1, 0, 0};
    extrude.c = {0, 0, 1};
    extrude.p0 = 10;
    extrude.profile_loop_count = 1;
    auto revolve = make_op(CAD_FEATURE_OP_REVOLVE);
    revolve.b = {0, 0, 1};
    revolve.p0 = 360;
    revolve.profile_loop_offset = 1;
    revolve.profile_loop_count = 1;
    auto hole = on(CAD_FEATURE_OP_HOLE, 0);
    hole.a = {12, 11, 0};
    hole.b = {0, 0, 1};
    hole.p0 = -5;
    hole.p1 = 15;
    hole.p2 = 3;
    auto counterbore = hole;
    counterbore.p0 = 0;
    counterbore.p1 = 20;
    counterbore.p3 = 5;
    counterbore.c = {4, 0, 0};
    counterbore.flags = CAD_FEATURE_HOLE_FLAG_COUNTERBORE;
    auto fillet = on(CAD_FEATURE_OP_FILLET, 1);
    fillet.p0 = 1;
    fillet.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
    auto chamfer = fillet;
    chamfer.opcode = CAD_FEATURE_OP_CHAMFER;
    auto mirror = on(CAD_FEATURE_OP_MIRROR, 1);
    mirror.b = {1, 0, 0};
    mirror.flags = CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL;
    auto split = on(CAD_FEATURE_OP_SPLIT, 1);
    split.a = {30, 0, 0};
    split.b = {-1, 0, 0};
    auto rib = on(CAD_FEATURE_OP_RIB, 0);
    rib.a = {0, 15, 4};
    rib.b = {1, 0, 0};
    rib.c = {0, -1, 0};
    rib.p0 = 4;
    rib.profile_loop_offset = 2;
    rib.profile_loop_count = 1;
    const auto slot = box({18, -5, 6}, {4, 40, 10});

    struct Case {
        const char* label;
        std::vector<cad_feature_op> ops;
        const char* face;  // one name the last op must give or keep
    };
    const std::vector<Case> cases = {
        {"box", {plate}, "a:box.+z"},
        {"cylinder", {cylinder}, "a:cyl.side"},
        {"extrude", {extrude}, "a:side(seg.1)"},
        {"revolve", {revolve}, "a:side(seg.1)"},
        {"hole", {plate, hole}, "b:cyl.side"},
        {"counterbore", {plate, counterbore}, nullptr},
        {"cut", {plate, slot, on(CAD_FEATURE_OP_CUT, 0, 1)}, "b:box.-z"},
        {"fillet", {plate, hole, fillet}, "c:fillet(E(a:box.+x|a:box.+y))"},
        {"chamfer", {plate, hole, chamfer}, "c:chamfer(E(a:box.+x|a:box.+y))"},
        {"mirror", {plate, hole, mirror}, "c:m:b:cyl.side"},
        {"rib", {plate, rib}, nullptr},
        {"split", {plate, hole, split}, "b:cyl.side"},
    };
    for (const auto& entry : cases) {
        const auto tagged = run(entry.ops, "a\nb\nc");
        assert_persistent_names(entry.label, tagged);
        const auto faces = element_names(tagged, CAD_SHAPE_FACE);
        if (entry.face != nullptr && !has_name(faces, entry.face)) {
            for (const auto& name : faces) std::cerr << "  " << name << "\n";
            std::cerr << entry.label << " has no face " << entry.face << "\n";
            assert(false);
        }
        cad_shape_destroy(tagged);
        // Without tags the ops are stamped by index, so names are just as strong and unique.
        const auto untagged = run(entry.ops, "");
        assert_persistent_names(entry.label, untagged);
        cad_shape_destroy(untagged);
    }

    // An untagged step belongs to the tagged op it leads up to: a feature added before it leaves its names alone.
    const auto pocketed = run({plate, slot, on(CAD_FEATURE_OP_CUT, 0, 1)}, "base\n\npocket");
    assert(has_name(element_names(pocketed, CAD_SHAPE_FACE), "pocket.1:box.-z"));
    cad_shape_destroy(pocketed);
    auto rounded = fillet;
    rounded.target = 0;
    const auto shifted = run({plate, rounded, slot, on(CAD_FEATURE_OP_CUT, 1, 2)}, "base\nround\n\npocket");
    assert(has_name(element_names(shifted, CAD_SHAPE_FACE), "pocket.1:box.-z"));
    cad_shape_destroy(shifted);
    assert_zero_handles();
}

void test_checkpointed_execution_and_expected_count() {
    auto volume_of = [](cad_shape shape) {
        double v = 0.0;
        assert(cad_shape_volume(shape, &v) == CAD_OK);
        return v;
    };

    cad_feature_op plate = make_op(CAD_FEATURE_OP_BOX);
    plate.a = {0.0, 0.0, 0.0};
    plate.b = {60.0, 40.0, 12.0};

    cad_feature_op fillet = make_op(CAD_FEATURE_OP_FILLET);
    fillet.target = 0;
    fillet.a = {0.0, 0.0, 1.0};
    fillet.p0 = 3.0;
    fillet.p1 = 4.0; // expected_count = 4 vertical edges
    fillet.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;

    cad_feature_op hole = make_op(CAD_FEATURE_OP_HOLE);
    hole.target = 1;
    hole.a = {30.0, 20.0, -2.0};
    hole.b = {0.0, 0.0, 1.0};
    hole.p0 = 0.0;
    hole.p1 = 16.0;
    hole.p2 = 5.0;

    const std::vector<cad_feature_op> ops = {plate, fillet, hole};
    const char* tags = "hxon-b1\nhxon-f1\nhxon-h1";

    // Single-shot baseline.
    cad_shape baseline = 0;
    assert(cad_feature_graph_execute(ops.data(), static_cast<uint32_t>(ops.size()), tags, -1, 0, &baseline) == CAD_OK);
    const double baseline_vol = volume_of(baseline);
    cad_shape_destroy(baseline);

    // Checkpointed execution with skip (-1), intermediate box (0), filleted box (1), and final hole (2).
    const cad_feature_exec_options opts = {CAD_FEATURE_OP_NO_INPUT, 0u, 0u, 0u};
    const int32_t cp_ops[4] = {-1, 0, 1, 2};
    cad_shape_ref cp_out[4] = {};
    cad_shape final_shape = 0;
    assert(
        cad_feature_graph_execute_checkpointed(
            ops.data(), static_cast<uint32_t>(ops.size()),
            nullptr, 0, nullptr, 0, nullptr, 0, nullptr, 0,
            tags, &opts,
            cp_ops, 4, cp_out, &final_shape) == CAD_OK);
    assert(cp_out[0].shape == 0);
    assert(cp_out[1].shape != 0);
    assert(cp_out[2].shape != 0);
    assert(cp_out[3].shape != 0);
    assert(final_shape != 0);

    // Exact volume parity (0.000%) with single-shot execution and analytical box volume at cp[1].
    const double final_vol = volume_of(final_shape);
    assert(std::abs(final_vol - baseline_vol) <= 1e-9);
    assert(std::abs(volume_of(cp_out[1].shape) - (60.0 * 40.0 * 12.0)) <= 1e-6);
    assert(volume_of(cp_out[2].shape) < volume_of(cp_out[1].shape));
    assert(std::abs(volume_of(cp_out[3].shape) - final_vol) <= 1e-9);

    // Each checkpoint carries persistent ElementMap names from its op.
    assert_persistent_names("cp_box", cp_out[1].shape);
    assert(has_name(element_names(cp_out[1].shape, CAD_SHAPE_FACE), "hxon-b1:box.+x"));
    assert_persistent_names("cp_fillet", cp_out[2].shape);
    assert_persistent_names("cp_hole", cp_out[3].shape);
    assert(has_name(element_names(cp_out[3].shape, CAD_SHAPE_FACE), "hxon-h1:cyl.side"));

    cad_shape_destroy(final_shape);
    for (int k = 1; k < 4; ++k) cad_shape_destroy(cp_out[k].shape);
    assert_zero_handles();

    // Error path 1: out-of-range checkpoint op index -> CAD_ERROR_INVALID_ARGUMENT, zeroed outputs, zero leaks.
    const int32_t bad_cp[1] = {99};
    cad_shape_ref bad_out[1] = {{12345}};
    cad_shape bad_final = 12345;
    assert(
        cad_feature_graph_execute_checkpointed(
            ops.data(), static_cast<uint32_t>(ops.size()),
            nullptr, 0, nullptr, 0, nullptr, 0, nullptr, 0,
            tags, &opts,
            bad_cp, 1, bad_out, &bad_final) == CAD_ERROR_INVALID_ARGUMENT);
    assert(bad_out[0].shape == 0);
    assert(bad_final == 0);
    assert_zero_handles();

    // Error path 2: expected_count mismatch on fillet -> CAD_ERROR_INVALID_ARGUMENT, zero leaks.
    cad_feature_op bad_fillet = fillet;
    bad_fillet.p1 = 3.0;
    const std::vector<cad_feature_op> bad_ops = {plate, bad_fillet};
    cad_shape mismatch_shape = 0;
    assert(
        cad_feature_graph_execute(
            bad_ops.data(), static_cast<uint32_t>(bad_ops.size()), "hxon-b1\nhxon-f1", -1, 0, &mismatch_shape)
        == CAD_ERROR_INVALID_ARGUMENT);
    assert(mismatch_shape == 0);
    assert_zero_handles();
}

} // namespace

int main() {
    test_primitives_and_booleans();
    test_common_translate_transform_sphere_finish();
    test_batch_exports_compound();
    test_extrude_and_revolve_profiles();
    test_linear_and_circular_patterns();
    test_presolved_sketch_pad_pocket_and_hardening();
    test_loft_and_selective_edge_finishes();
    test_sweep_and_shell();
    test_mirror_and_draft();
    test_helix_and_rib();
    test_counterbore_countersink_and_threads();
    test_split_and_bolt_circle_holes();
    test_imported_shape_handles_and_post_machining();
    test_persistent_element_names();
    test_checkpointed_execution_and_expected_count();
    test_error_paths_zero_leaks();
    test_concurrent_batch_execution();
    std::cout << "cadkit-feature-graph-smoke passed\n";
    return 0;
}
