#include "cadkit.h"

#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <iostream>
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

} // namespace

int main() {
    test_primitives_and_booleans();
    test_common_translate_transform_sphere_finish();
    test_batch_exports_compound();
    test_error_paths_zero_leaks();
    test_concurrent_batch_execution();
    std::cout << "cadkit-feature-graph-smoke passed\n";
    return 0;
}
