// Shell, chamfer, fillet and draft on the Manifold backend: each case against OCCT, plus the face
// ranges, sharp edges and segment presets of its meshes.

#include "cadkit.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <set>
#include <string>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kMaxParity = 0.005;

cad_feature_op make_op(std::uint32_t opcode, std::int32_t target = CAD_FEATURE_OP_NO_INPUT,
    std::int32_t tool = CAD_FEATURE_OP_NO_INPUT) {
    cad_feature_op op{};
    op.opcode = opcode;
    op.target = target;
    op.tool = tool;
    return op;
}

cad_feature_op box(cad_vec3 origin, cad_vec3 size) {
    auto op = make_op(CAD_FEATURE_OP_BOX);
    op.a = origin;
    op.b = size;
    return op;
}

cad_feature_op cylinder(cad_vec3 origin, double from, double to, double radius) {
    auto op = make_op(CAD_FEATURE_OP_CYLINDER);
    op.a = origin;
    op.b = {0.0, 0.0, 1.0};
    op.p0 = from;
    op.p1 = to;
    op.p2 = radius;
    return op;
}

cad_feature_op hole(std::int32_t target, cad_vec3 origin, double from, double to, double radius) {
    auto op = cylinder(origin, from, to, radius);
    op.opcode = CAD_FEATURE_OP_HOLE;
    op.target = target;
    return op;
}

cad_feature_op finish(std::uint32_t opcode, std::int32_t target, std::uint32_t flags, double amount,
    std::int32_t tag = CAD_FEATURE_OP_NO_INPUT) {
    auto op = make_op(opcode, target, tag);
    op.flags = flags;
    op.p0 = amount;
    return op;
}

cad_feature_op draft(std::int32_t target, double angle, cad_vec3 origin, std::uint32_t flags = 0u,
    std::int32_t tag = CAD_FEATURE_OP_NO_INPUT) {
    auto op = finish(CAD_FEATURE_OP_DRAFT, target, flags, angle, tag);
    op.a = origin;
    op.b = {0.0, 0.0, 1.0};
    return op;
}

cad_feature_op prism(std::uint32_t loops, double height) {
    auto op = make_op(CAD_FEATURE_OP_EXTRUDE);
    op.b = {1.0, 0.0, 0.0};
    op.c = {0.0, 0.0, 1.0};
    op.p0 = height;
    op.profile_loop_count = loops;
    return op;
}

void assert_zero_handles() {
    cad_resource_counts counts{};
    assert(cad_resource_counts_get(&counts) == CAD_OK);
    assert(counts.shape_count == 0u && counts.mesh_count == 0u && counts.operation_count == 0u);
}

using Ops = std::vector<cad_feature_op>;

struct Profile {
    std::vector<double> xy;
    std::vector<cad_feature_profile_loop> loops;
};

cad_mesh run_manifold(const Ops& ops, const Profile& profile, std::uint32_t flags, std::uint32_t segments,
    cad_feature_mesh_summary& summary) {
    cad_mesh mesh = 0;
    const cad_result result = cad_feature_graph_execute_manifold_mesh_with_profiles(
        ops.data(), static_cast<std::uint32_t>(ops.size()),
        profile.xy.data(), static_cast<std::uint32_t>(profile.xy.size()),
        profile.loops.data(), static_cast<std::uint32_t>(profile.loops.size()),
        nullptr, 0u, -1, flags, segments, &mesh, &summary);
    if (result != CAD_OK) std::fprintf(stderr, "manifold: %s\n", cad_last_error());
    assert(result == CAD_OK && mesh != 0 && summary.watertight == 1u);
    return mesh;
}

double occt_volume(const Ops& ops, const Profile& profile) {
    std::string tags;
    for (std::size_t i = 0; i < ops.size(); ++i) tags += (i == 0u ? "op-" : "\nop-") + std::to_string(i);
    cad_shape shape = 0;
    const cad_result result = cad_feature_graph_execute_with_profiles(
        ops.data(), static_cast<std::uint32_t>(ops.size()),
        profile.xy.data(), static_cast<std::uint32_t>(profile.xy.size()),
        profile.loops.data(), static_cast<std::uint32_t>(profile.loops.size()),
        nullptr, 0u, tags.c_str(), -1, 0u, &shape);
    if (result != CAD_OK) std::fprintf(stderr, "occt: %s\n", cad_last_error());
    assert(result == CAD_OK);
    double volume = 0.0;
    assert(cad_shape_volume(shape, &volume) == CAD_OK);
    cad_shape_destroy(shape);
    return volume;
}

// The volume that the last op adds or removes also has to match, or a small finish on a large part
// would pass without being there at all.
void check_parity(const char* name, const Ops& ops, const Profile& profile = {}, double max_change_error = 0.01) {
    cad_feature_mesh_summary summary{};
    cad_mesh_destroy(run_manifold(ops, profile, CAD_FEATURE_GRAPH_FLAG_NONE, 64u, summary));
    const double occt = occt_volume(ops, profile);

    const Ops before(ops.begin(), ops.end() - 1);
    cad_feature_mesh_summary before_summary{};
    cad_mesh_destroy(run_manifold(before, profile, CAD_FEATURE_GRAPH_FLAG_NONE, 64u, before_summary));
    const double occt_change = occt - occt_volume(before, profile);
    const double change = summary.volume - before_summary.volume;

    const double error = std::abs(summary.volume - occt) / occt;
    const double change_error = std::abs(change - occt_change) / std::abs(occt_change);
    std::printf("  %-34s occt %12.3f  manifold %12.3f  %8.4f%%  change %8.3f%%  skipped %u\n",
        name, occt, summary.volume, error * 100.0, change_error * 100.0, summary.skipped_brep_ops);
    assert(summary.skipped_brep_ops == 0u);
    assert(error < kMaxParity);
    assert(change_error < max_change_error);
    assert_zero_handles();
}

// An op outside the backend's reach is counted, leaves a sound solid, and is an error in strict mode.
void check_skipped(const char* name, const Ops& ops, bool unchanged = true) {
    cad_feature_mesh_summary summary{};
    cad_mesh_destroy(run_manifold(ops, {}, CAD_FEATURE_GRAPH_FLAG_NONE, 64u, summary));
    assert(summary.skipped_brep_ops == 1u);
    if (unchanged) {
        cad_feature_mesh_summary before{};
        cad_mesh_destroy(run_manifold(
            Ops(ops.begin(), ops.end() - 1), {}, CAD_FEATURE_GRAPH_FLAG_NONE, 64u, before));
        assert(std::abs(summary.volume - before.volume) < 1e-6 * before.volume);
    }
    cad_mesh mesh = 0;
    assert(cad_feature_graph_execute_manifold_mesh(ops.data(), static_cast<std::uint32_t>(ops.size()), -1,
        CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, &mesh, &summary) == CAD_ERROR_UNSUPPORTED);
    assert(mesh == 0);
    std::printf("  %-34s left out\n", name);
    assert_zero_handles();
}

const Profile kLShape{{0.0, 0.0, 50.0, 0.0, 50.0, 20.0, 20.0, 20.0, 20.0, 40.0, 0.0, 40.0}, {{6u, 0u, 0.0}}};
const Profile kHexagon{{20.0, 0.0, 10.0, 17.320508075688775, -10.0, 17.320508075688775, -20.0, 0.0, -10.0,
    -17.320508075688775, 10.0, -17.320508075688775}, {{6u, 0u, 0.0}}};

const cad_feature_op kBlock = box({0.0, 0.0, 0.0}, {60.0, 40.0, 30.0});
const cad_feature_op kFuse = make_op(CAD_FEATURE_OP_FUSE, 0, 1);

void test_shell() {
    constexpr auto kShell = CAD_FEATURE_OP_SHELL;
    constexpr auto kTop = CAD_FEATURE_FACE_SELECT_TOP;
    // Exact volumes: outer block less cavity.
    for (const auto& [flags, cavity] : std::vector<std::pair<std::uint32_t, double>>{
             {kTop, 54.0 * 34.0 * 27.0},
             {kTop | CAD_FEATURE_FACE_SELECT_FRONT, 54.0 * 37.0 * 27.0},
             {CAD_FEATURE_FACE_SELECT_LEFT | CAD_FEATURE_FACE_SELECT_RIGHT, 60.0 * 34.0 * 24.0},
             {CAD_FEATURE_FACE_SELECT_NONE, 54.0 * 34.0 * 24.0}}) {
        cad_feature_mesh_summary summary{};
        cad_mesh_destroy(run_manifold({kBlock, finish(kShell, 0, flags, 3.0)}, {},
            CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 64u, summary));
        assert(std::abs(summary.volume - (72000.0 - cavity)) < 1e-3);
    }
    check_parity("shell box, open top", {kBlock, finish(kShell, 0, kTop, 3.0)});
    check_parity("shell box, closed", {kBlock, finish(kShell, 0, 0u, 3.0)});
    check_parity("shell L-shape, open top", {prism(1u, 25.0), finish(kShell, 0, kTop, 3.0)}, kLShape);
    check_parity("shell hexagon, open top", {prism(1u, 25.0), finish(kShell, 0, kTop, 2.0)}, kHexagon);
    check_parity("shell cylinder, open top", {cylinder({}, 0.0, 30.0, 15.0), finish(kShell, 0, kTop, 2.0)});
    check_parity("shell box outward, open top",
        {kBlock, finish(kShell, 0, kTop | CAD_FEATURE_OP_FLAG_SHELL_OUTWARD, 3.0)});
    check_parity("shell box outward, closed", {kBlock, finish(kShell, 0, CAD_FEATURE_OP_FLAG_SHELL_OUTWARD, 3.0)});
    check_parity("shell boss, open boss top", {box({}, {60.0, 40.0, 20.0}), box({15.0, 10.0, 20.0}, {30.0, 20.0, 15.0}),
        kFuse, finish(kShell, 2, kTop | CAD_FEATURE_FACE_SELECT_FEATURE_TAG, 2.0, 1)});
    check_parity("shell box with hole", {kBlock, hole(0, {30.0, 20.0, 0.0}, -5.0, 35.0, 5.0), finish(kShell, 1, kTop, 3.0)});

    check_skipped("shell thicker than the box", {kBlock, finish(kShell, 0, kTop, 21.0)});
    auto sphere = make_op(CAD_FEATURE_OP_SPHERE);
    sphere.p0 = 10.0;
    check_skipped("shell sphere", {sphere, finish(kShell, 0, 0u, 1.0)});
}

void test_edge_finishes() {
    constexpr auto kTop = CAD_FEATURE_EDGE_SELECT_TOP;
    constexpr auto kVertical = CAD_FEATURE_EDGE_SELECT_VERTICAL;
    constexpr auto kTag = CAD_FEATURE_EDGE_SELECT_FEATURE_TAG;
    for (const std::uint32_t opcode : {CAD_FEATURE_OP_CHAMFER, CAD_FEATURE_OP_FILLET}) {
        const std::string kind = opcode == CAD_FEATURE_OP_CHAMFER ? "chamfer " : "fillet ";
        const auto check = [&](const char* name, const Ops& ops, const Profile& profile = {}) {
            check_parity((kind + name).c_str(), ops, profile);
        };
        const auto rod = cylinder({}, 0.0, 30.0, 12.0);
        check("box, vertical", {kBlock, finish(opcode, 0, kVertical, 3.0)});
        check("box, top", {kBlock, finish(opcode, 0, kTop, 3.0)});
        check("box, top and vertical", {kBlock, finish(opcode, 0, kTop | kVertical, 3.0)});
        check("box, all", {kBlock, finish(opcode, 0, 0u, 3.0)});
        check("cylinder rim", {rod, finish(opcode, 0, kTop, 2.0)});
        check("cylinder, both rims", {rod, finish(opcode, 0, 0u, 2.0)});
        check("hole rim",
            {kBlock, hole(0, {30.0, 20.0, 0.0}, -5.0, 35.0, 6.0), finish(opcode, 1, kTop | kTag, 1.5, 1)});
        check("box and hole, top", {kBlock, hole(0, {30.0, 20.0, 0.0}, -5.0, 35.0, 6.0), finish(opcode, 1, kTop, 1.5)});
        check("L-shape, top", {prism(1u, 25.0), finish(opcode, 0, kTop, 2.0)}, kLShape);
        check("L-shape, vertical", {prism(1u, 25.0), finish(opcode, 0, kVertical, 2.0)}, kLShape);
        check("hexagon, vertical", {prism(1u, 25.0), finish(opcode, 0, kVertical, 2.0)}, kHexagon);
        check("hexagon, top", {prism(1u, 25.0), finish(opcode, 0, kTop, 2.0)}, kHexagon);
        check("round boss, rim and foot",
            {box({-20.0, -20.0, 0.0}, {40.0, 40.0, 10.0}), cylinder({}, 10.0, 20.0, 8.0), kFuse, finish(opcode, 2, kTag, 1.0, 1)});
        check("drafted box, top", {kBlock, draft(0, 8.0, {}), finish(opcode, 1, kTop, 2.0)});
        check("rounded box, top",
            {kBlock, finish(CAD_FEATURE_OP_FILLET, 0, kVertical, 6.0), finish(opcode, 1, kTop, 2.0)});
    }
    check_skipped("fillet deeper than the box", {kBlock, finish(CAD_FEATURE_OP_FILLET, 0, kTop, 31.0)});
    // Edges between two curved faces are left out.
    check_skipped("chamfer crossing cylinders", [] { // only their rims are finished
        auto cross = cylinder({}, -20.0, 20.0, 5.0);
        cross.b = {1.0, 0.0, 0.0};
        return Ops{cylinder({}, -20.0, 20.0, 8.0), cross, kFuse, finish(CAD_FEATURE_OP_CHAMFER, 2, 0u, 0.5)};
    }(), false);
}

void test_draft() {
    check_parity("draft box, inward", {kBlock, draft(0, 5.0, {})});
    check_parity("draft box, outward", {kBlock, draft(0, -5.0, {})});
    check_parity("draft box, neutral at mid height", {kBlock, draft(0, 5.0, {0.0, 0.0, 15.0})});
    check_parity("draft cylinder", {cylinder({}, 0.0, 30.0, 15.0), draft(0, 4.0, {})});
    check_parity("draft L-shape", {prism(1u, 25.0), draft(0, 3.0, {})}, kLShape);
    check_parity("draft boss only", {box({}, {60.0, 40.0, 20.0}), box({20.0, 10.0, 20.0}, {20.0, 20.0, 15.0}), kFuse,
        draft(2, 5.0, {0.0, 0.0, 20.0}, CAD_FEATURE_FACE_SELECT_FEATURE_TAG, 1)});
    check_skipped("draft past the apex", {kBlock, draft(0, 40.0, {})});
}

std::vector<cad_mesh_face_range> face_ranges(cad_mesh mesh) {
    std::uint32_t count = 0u;
    assert(cad_mesh_face_range_count(mesh, &count) == CAD_OK);
    std::vector<cad_mesh_face_range> ranges(count);
    assert(cad_mesh_copy_face_ranges(mesh, ranges.data(), count) == CAD_OK);
    return ranges;
}

void test_faces_and_edges() {
    // Block with a boss, a bore through both, and the block's vertical edges rounded.
    const Ops ops{kBlock, cylinder({30.0, 20.0, 0.0}, 30.0, 40.0, 10.0), kFuse, hole(2, {30.0, 20.0, 0.0}, -5.0, 45.0, 4.0),
        finish(CAD_FEATURE_OP_FILLET, 3, CAD_FEATURE_EDGE_SELECT_VERTICAL, 5.0)};
    cad_feature_mesh_summary summary{};
    const cad_mesh mesh = run_manifold(ops, {}, CAD_FEATURE_GRAPH_FLAG_NONE, 64u, summary);
    const auto faces = face_ranges(mesh);
    // 6 block faces, boss wall and top, bore, 4 rounds.
    assert(summary.skipped_brep_ops == 0u && faces.size() == 13u);
    std::uint32_t next = 0u;
    for (std::size_t i = 0; i < faces.size(); ++i) {
        assert(faces[i].face_index == i && faces[i].first_index == next);
        assert(faces[i].index_count > 0u && faces[i].index_count % 3u == 0u);
        next += faces[i].index_count;
    }
    assert(next == summary.triangle_count * 3u);

    // 4 vertical edges became 8 smooth ones; sharp ones are the outline of the block's top and bottom
    // (4 lines and 4 arcs each), the boss foot and top rim, and both bore rims.
    std::uint32_t bytes = 0u;
    cad_mesh_copy_edge_ids_bytes(mesh, nullptr, &bytes);
    std::vector<std::uint8_t> raw(bytes);
    assert(cad_mesh_copy_edge_ids_bytes(mesh, raw.data(), &bytes) == CAD_OK);
    std::set<std::uint32_t> edges;
    for (std::size_t i = 0; i + 4u <= raw.size(); i += 4u) {
        edges.insert(raw[i] | static_cast<std::uint32_t>(raw[i + 1u]) << 8u |
            static_cast<std::uint32_t>(raw[i + 2u]) << 16u | static_cast<std::uint32_t>(raw[i + 3u]) << 24u);
    }
    assert(edges.size() == 20u);
    cad_mesh_destroy(mesh);

    // The same ranges, naming ops: the boss and bore keep theirs through every later boolean.
    const cad_mesh by_op = run_manifold(ops, {}, CAD_FEATURE_GRAPH_FLAG_FACE_OP_IDS, 64u, summary);
    const auto sources = face_ranges(by_op);
    assert(sources.size() == faces.size());
    std::vector<int> faces_of_op(ops.size(), 0);
    for (std::size_t i = 0; i < sources.size(); ++i) {
        assert(sources[i].first_index == faces[i].first_index && sources[i].index_count == faces[i].index_count);
        ++faces_of_op.at(sources[i].face_index);
    }
    assert((faces_of_op == std::vector<int>{6, 2, 0, 1, 4}));
    cad_mesh_destroy(by_op);
    assert_zero_handles();
}

void test_segment_presets() {
    const Ops ops{cylinder({}, 0.0, 10.0, 5.0)};
    const auto triangles = [&](std::uint32_t flags, std::uint32_t segments) {
        cad_feature_mesh_summary summary{};
        cad_mesh_destroy(run_manifold(ops, {}, flags, segments, summary));
        return summary.triangle_count;
    };
    const auto preview = CAD_FEATURE_GRAPH_FLAG_LOD_PREVIEW;
    const auto quality = CAD_FEATURE_GRAPH_FLAG_LOD_QUALITY;
    assert(triangles(0u, 0u) == triangles(0u, 64u));
    assert(triangles(preview, 0u) == triangles(0u, 20u));
    assert(triangles(quality, 0u) == triangles(0u, 48u));
    assert(triangles(preview, 128u) == triangles(0u, 128u));
    cad_mesh mesh = 0;
    cad_feature_mesh_summary summary{};
    assert(cad_feature_graph_execute_manifold_mesh(ops.data(), 1u, -1, preview | quality, 0u, &mesh, &summary) ==
        CAD_ERROR_INVALID_ARGUMENT);

    // Finishes hold up at the coarse preset, where one facet turns 18 degrees.
    cad_mesh_destroy(run_manifold({cylinder({}, 0.0, 30.0, 12.0), finish(CAD_FEATURE_OP_FILLET, 0, 0u, 2.0)}, {},
        preview | CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS, 0u, summary));
    assert_zero_handles();
}

} // namespace

int main() {
    std::setvbuf(stdout, nullptr, _IOLBF, BUFSIZ);
    static_assert(sizeof(cad_feature_op) == 128u, "cad_feature_op is a fixed 128-byte POD");
    test_shell();
    test_edge_finishes();
    test_draft();
    test_faces_and_edges();
    test_segment_presets();
    std::puts("cadkit-manifold-brep-ops-smoke passed");
    return 0;
}
