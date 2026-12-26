#include "cadkit.h"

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

    // Transform (+90 deg around Z: x'=(0,1,0), z'=(0,0,1)) + FilletAll + Sphere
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

    auto fillet = make_op(CAD_FEATURE_OP_FILLET_ALL);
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

        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            xy.data(),
            static_cast<std::uint32_t>(xy.size()),
            loop_counts.data(),
            static_cast<std::uint32_t>(loop_counts.size()),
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

        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(),
            static_cast<std::uint32_t>(ops.size()),
            xy.data(),
            static_cast<std::uint32_t>(xy.size()),
            loop_counts.data(),
            static_cast<std::uint32_t>(loop_counts.size()),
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

        const std::uint32_t exp_idx[1] = {0u};
        cad_feature_batch batch = 0;
        assert(cad_feature_graph_execute_batch_with_profiles(
            &rev180, 1u, xy.data(), static_cast<std::uint32_t>(xy.size()),
            loop_counts.data(), 1u, "bp-half-ring", -1, 0, exp_idx, 1u, &batch) == CAD_OK);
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
            loop_counts.data(), 1u, "", -1, 0, &out270) == CAD_OK);
        double vol270 = 0.0;
        assert(cad_shape_volume(out270, &vol270) == CAD_OK);
        assert(near(vol270, 0.75 * kPi * (400.0 - 100.0) * 15.0, 0.1));
        cad_shape_destroy(out270);
    }

    // 4. Invalid profile error paths -> CAD_ERROR_INVALID_ARGUMENT + 0 leaks
    {
        cad_shape out = 0;
        std::vector<double> rect_xy = {0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0};
        std::vector<std::uint32_t> counts = {4u};

        // Zero height extrude
        auto bad_ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        bad_ext.b = {1.0, 0.0, 0.0};
        bad_ext.c = {0.0, 0.0, 1.0};
        bad_ext.p0 = 0.0;
        bad_ext.profile_loop_offset = 0u;
        bad_ext.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, rect_xy.data(), 8u, counts.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Out-of-bounds loop offset
        bad_ext.p0 = 5.0;
        bad_ext.profile_loop_offset = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, rect_xy.data(), 8u, counts.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Fewer than 3 vertices
        std::vector<std::uint32_t> bad_count = {2u};
        bad_ext.profile_loop_offset = 0u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, rect_xy.data(), 4u, bad_count.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Negative r in revolve
        std::vector<double> neg_r_xy = {-1.0, 0.0, 10.0, 0.0, 10.0, 10.0, -1.0, 10.0};
        auto bad_rev = make_op(CAD_FEATURE_OP_REVOLVE);
        bad_rev.b = {0.0, 0.0, 1.0};
        bad_rev.p0 = 360.0;
        bad_rev.profile_loop_offset = 0u;
        bad_rev.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_rev, 1u, neg_r_xy.data(), 8u, counts.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Invalid revolve angle (0 and 400 deg)
        bad_rev.p0 = 0.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_rev, 1u, rect_xy.data(), 8u, counts.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        bad_rev.p0 = 400.0;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_rev, 1u, rect_xy.data(), 8u, counts.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Hole outside outer profile
        std::vector<double> bad_hole_xy = {
            0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0,
            20.0, 20.0, 25.0, 20.0, 25.0, 25.0, 20.0, 25.0
        };
        std::vector<std::uint32_t> two_counts = {4u, 4u};
        bad_ext.profile_loop_count = 2u;
        assert(cad_feature_graph_execute_with_profiles(
            &bad_ext, 1u, bad_hole_xy.data(), 16u, two_counts.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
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
        cad_shape out = 0;
        assert(cad_feature_graph_execute_with_profiles(
            ops.data(), static_cast<std::uint32_t>(ops.size()),
            xy.data(), static_cast<std::uint32_t>(xy.size()),
            loop_counts.data(), static_cast<std::uint32_t>(loop_counts.size()),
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
            loop_counts.data(), static_cast<std::uint32_t>(loop_counts.size()),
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
        std::vector<std::uint32_t> one_loop = {4u};

        auto ext = make_op(CAD_FEATURE_OP_EXTRUDE);
        ext.b = {1.0, 0.0, 0.0};
        ext.c = {0.0, 0.0, 1.0};
        ext.p0 = 10.0;
        ext.profile_loop_offset = 0u;
        ext.profile_loop_count = 1u;

        // Huge profile_loop_count with tiny profile_xy_count must fail fast with INVALID_ARGUMENT (no OOM!)
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, rect_xy.data(), 8u, one_loop.data(), 0x40000000u, "", -1, 0, &out) ==
            CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Hole edge crossing concave L-shape notch even though all 4 hole vertices lie inside the L!
        std::vector<double> concave_cross_xy = {
            // Concave L outer (6 verts): [0,40]x[0,40] minus [20,40]x[20,40]
            0.0, 0.0,  40.0, 0.0,  40.0, 20.0,  20.0, 20.0,  20.0, 40.0,  0.0, 40.0,
            // Hole whose 4 corners are inside the two legs of the L, but diagonal edge crosses the notch!
            10.0, 30.0,  30.0, 10.0,  32.0, 12.0,  12.0, 32.0
        };
        std::vector<std::uint32_t> l_counts = {6u, 4u};
        ext.profile_loop_count = 2u;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, concave_cross_xy.data(), static_cast<std::uint32_t>(concave_cross_xy.size()),
            l_counts.data(), 2u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Two overlapping holes inside outer box
        std::vector<double> overlap_holes_xy = {
            0.0, 0.0,  40.0, 0.0,  40.0, 40.0,  0.0, 40.0,
            5.0, 5.0,  20.0, 5.0,  20.0, 20.0,  5.0, 20.0,
            15.0, 15.0,  30.0, 15.0,  30.0, 30.0,  15.0, 30.0
        };
        std::vector<std::uint32_t> three_counts = {4u, 4u, 4u};
        ext.profile_loop_count = 3u;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, overlap_holes_xy.data(), static_cast<std::uint32_t>(overlap_holes_xy.size()),
            three_counts.data(), 3u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // Nested hole strictly inside another hole
        std::vector<double> nested_holes_xy = {
            0.0, 0.0,  50.0, 0.0,  50.0, 50.0,  0.0, 50.0,
            5.0, 5.0,  45.0, 5.0,  45.0, 45.0,  5.0, 45.0,
            15.0, 15.0,  35.0, 15.0,  35.0, 35.0,  15.0, 35.0
        };
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, nested_holes_xy.data(), static_cast<std::uint32_t>(nested_holes_xy.size()),
            three_counts.data(), 3u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
        assert(out == 0);

        // NaN / +Inf profile coordinates
        std::vector<double> nan_xy = {
            0.0, 0.0, std::numeric_limits<double>::quiet_NaN(), 0.0, 10.0, 10.0, 0.0, 10.0
        };
        ext.profile_loop_count = 1u;
        assert(cad_feature_graph_execute_with_profiles(
            &ext, 1u, nan_xy.data(), 8u, one_loop.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);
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
            &ext, 1u, rect_xy.data(), 8u, one_loop.data(), 1u, "", -1, 0, &out) == CAD_ERROR_INVALID_ARGUMENT);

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

} // namespace

int main() {
    test_primitives_and_booleans();
    test_common_translate_transform_sphere_finish();
    test_batch_exports_compound();
    test_extrude_and_revolve_profiles();
    test_linear_and_circular_patterns();
    test_presolved_sketch_pad_pocket_and_hardening();
    test_error_paths_zero_leaks();
    test_concurrent_batch_execution();
    std::cout << "cadkit-feature-graph-smoke passed\n";
    return 0;
}
