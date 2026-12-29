// Direct edits of B-Rep solids: face deletion and offset, variable and full-round fillets, and lofts along a spine.
#include "cadkit.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <iostream>
#include <random>
#include <string>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;

bool near(double actual, double expected, double tolerance = 1e-6) {
    if (std::abs(actual - expected) <= tolerance) return true;
    std::cerr << "got " << actual << ", expected " << expected << "\n";
    return false;
}

struct Program {
    std::vector<cad_feature_op> ops;
    std::vector<double> xy;
    std::vector<cad_feature_profile_loop> loops;
    std::vector<double> path;
    std::vector<cad_shape_ref> imports;
    std::string tags;

    // `tag` may carry the op's tab-separated fields.
    cad_feature_op& add(std::uint32_t opcode, const std::string& tag, std::int32_t target = CAD_FEATURE_OP_NO_INPUT) {
        cad_feature_op op{};
        op.opcode = opcode;
        op.target = target;
        op.tool = CAD_FEATURE_OP_NO_INPUT;
        if (!ops.empty()) tags += "\n";
        tags += tag;
        ops.push_back(op);
        return ops.back();
    }

    std::int32_t last() const { return static_cast<std::int32_t>(ops.size()) - 1; }

    void box(const std::string& tag, cad_vec3 at, cad_vec3 size) {
        auto& op = add(CAD_FEATURE_OP_BOX, tag);
        op.a = at;
        op.b = size;
    }

    void cylinder(const std::string& tag, cad_vec3 at, double height, double radius) {
        auto& op = add(CAD_FEATURE_OP_CYLINDER, tag);
        op.a = at;
        op.b = {0.0, 0.0, 1.0};
        op.p1 = height;
        op.p2 = radius;
    }

    void hole(const std::string& tag, double x, double y, double from, double to, double radius) {
        auto& op = add(CAD_FEATURE_OP_HOLE, tag, last());
        op.a = {x, y, 0.0};
        op.b = {0.0, 0.0, 1.0};
        op.p0 = from;
        op.p1 = to;
        op.p2 = radius;
    }

    void import(cad_shape shape) {
        auto& op = add(CAD_FEATURE_OP_IMPORT_MESH, "imp");
        op.p0 = static_cast<double>(imports.size());
        op.p1 = 1.0;
        imports.push_back({shape});
    }

    std::uint32_t loop(const std::vector<cad_vec2>& points, double z = 0.0) {
        for (const auto& point : points) xy.insert(xy.end(), {point.x, point.y});
        loops.push_back({static_cast<std::uint32_t>(points.size()), 0u, z});
        return static_cast<std::uint32_t>(loops.size()) - 1u;
    }

    cad_result run(cad_shape& out, std::uint32_t flags = CAD_FEATURE_GRAPH_FLAG_NONE) const {
        out = 0;
        return cad_feature_graph_execute_with_inputs(
            ops.data(), static_cast<std::uint32_t>(ops.size()), xy.data(), static_cast<std::uint32_t>(xy.size()),
            loops.data(), static_cast<std::uint32_t>(loops.size()), path.data(),
            static_cast<std::uint32_t>(path.size()), imports.data(), static_cast<std::uint32_t>(imports.size()),
            tags.c_str(), -1, flags, &out);
    }
};

std::vector<std::string> face_names(cad_shape shape) {
    std::uint32_t capacity = 0;
    cad_shape_copy_element_names_bytes(shape, CAD_SHAPE_FACE, nullptr, &capacity);
    std::vector<std::uint8_t> bytes(capacity);
    assert(cad_shape_copy_element_names_bytes(shape, CAD_SHAPE_FACE, bytes.data(), &capacity) == CAD_OK);
    std::vector<std::string> names(1);
    for (std::uint32_t i = 0; i < capacity; ++i) {
        const char c = static_cast<char>(bytes[i]);
        if (c == '\n') names.emplace_back();
        else if (c != '\0') names.back().push_back(c);
    }
    if (names.back().empty()) names.pop_back();
    std::sort(names.begin(), names.end());
    return names;
}

struct Solid {
    double volume = 0.0;
    cad_vec3 centroid{};
    cad_bounds bounds{};
    std::vector<std::string> faces;
};

Solid measure(cad_shape shape) {
    std::uint8_t valid = 0;
    assert(cad_shape_valid(shape, &valid) == CAD_OK && valid == 1);
    Solid solid;
    cad_mass_properties mass{};
    assert(cad_shape_mass_properties(shape, &mass) == CAD_OK);
    solid.volume = mass.volume;
    solid.centroid = mass.center_of_mass;
    assert(cad_shape_bounds(shape, &solid.bounds) == CAD_OK);
    std::uint32_t solids = 0;
    assert(cad_shape_subshape_count(shape, CAD_SHAPE_SOLID, &solids) == CAD_OK && solids == 1u);
    solid.faces = face_names(shape);
    return solid;
}

void assert_faces(const Solid& solid, const std::vector<std::string>& expected) {
    if (solid.faces == expected) return;
    for (const auto& name : solid.faces) std::cerr << "face " << name << "\n";
    assert(false);
}

void assert_strong(const std::vector<std::string>& names) {
    for (const auto& name : names) {
        const bool strong = !name.empty() && name.find_first_of("#~@") == std::string::npos;
        if (!strong) std::cerr << "weak name " << name << "\n";
        assert(strong);
    }
    assert(std::adjacent_find(names.begin(), names.end()) == names.end());
}

Solid run(const Program& program) {
    cad_shape shape = 0;
    if (program.run(shape) != CAD_OK) {
        std::cerr << cad_last_error() << "\n";
        assert(false);
    }
    const Solid solid = measure(shape);
    cad_shape_destroy(shape);
    return solid;
}

void assert_fails(const Program& program, cad_result expected, const std::string& message) {
    cad_shape shape = 0;
    const cad_result result = program.run(shape);
    const std::string error = cad_last_error();
    if (result != expected || error.find(message) == std::string::npos) {
        std::cerr << "result " << result << ": " << error << "\n";
        assert(false);
    }
    assert(shape == 0);
}

void assert_zero_handles() {
    cad_resource_counts counts{};
    assert(cad_resource_counts_get(&counts) == CAD_OK);
    assert(counts.shape_count == 0 && counts.mesh_count == 0 && counts.operation_count == 0);
}

// What a supplier's file gives: the same solid, without names.
cad_shape through_step(const Program& program) {
    cad_shape shape = 0;
    assert(program.run(shape) == CAD_OK);
    const std::string file = (std::filesystem::temp_directory_path() /
        ("cadkit-brep-edit-" + std::to_string(std::random_device{}()) + ".step")).string();
    assert(cad_step_export(shape, file.c_str()) == CAD_OK);
    cad_shape_destroy(shape);
    cad_shape imported = 0;
    assert(cad_step_import(file.c_str(), &imported) == CAD_OK);
    std::remove(file.c_str());
    return imported;
}

Program block_with_hole() {
    Program program;
    program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
    program.hole("bore", 20.0, 15.0, -1.0, 21.0, 5.0);
    return program;
}

Program block_with_boss() {
    Program program;
    program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
    program.cylinder("boss", {20.0, 15.0, 15.0}, 13.0, 5.0);
    program.add(CAD_FEATURE_OP_FUSE, "join", 0).tool = 1;
    return program;
}

void test_delete_face() {
    const std::vector<std::string> block{
        "block:box.+x", "block:box.+y", "block:box.+z", "block:box.-x", "block:box.-y", "block:box.-z"};
    // A hole by name, by the feature that made it and by selector; the faces around it keep their names.
    for (const std::string field : {"\tbore:cyl.side", "\tbore:", ""}) {
        Program program = block_with_hole();
        auto& op = program.add(CAD_FEATURE_OP_DELETE_FACE, "del" + field, 1);
        if (field.empty()) {
            op.flags = CAD_FEATURE_FACE_SELECT_HOLE;
            op.p0 = 5.0;
        }
        const Solid solid = run(program);
        assert(near(solid.volume, 24000.0));
        assert_faces(solid, block);
    }
    // A boss with its end.
    for (const std::string field : {"\tboss:", ""}) {
        Program program = block_with_boss();
        auto& op = program.add(CAD_FEATURE_OP_DELETE_FACE, "del" + field, 2);
        if (field.empty()) op.flags = CAD_FEATURE_FACE_SELECT_BOSS;
        const Solid solid = run(program);
        assert(near(solid.volume, 24000.0));
        assert_faces(solid, block);
    }
    // A blind counterbored hole goes with its step and bottom.
    {
        Program program;
        program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
        program.hole("bore", 20.0, 15.0, 5.0, 21.0, 4.0);
        program.hole("mouth", 20.0, 15.0, 14.0, 21.0, 7.0);
        program.add(CAD_FEATURE_OP_DELETE_FACE, "del", 2).flags = CAD_FEATURE_FACE_SELECT_HOLE;
        assert(near(run(program).volume, 24000.0));
    }
    // Every blend of one radius.
    {
        Program program;
        program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
        auto& fillet = program.add(CAD_FEATURE_OP_FILLET, "f", 0);
        fillet.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
        fillet.p0 = 3.0;
        auto& op = program.add(CAD_FEATURE_OP_DELETE_FACE, "del", 1);
        op.flags = CAD_FEATURE_FACE_SELECT_FILLET;
        op.p0 = 3.0;
        const Solid solid = run(program);
        assert(near(solid.volume, 24000.0));
        assert_faces(solid, block);
    }
    // Faces of an imported file have no names of their own, but the selector and indices find them.
    for (const auto& source : {block_with_hole(), block_with_boss()}) {
        const cad_shape imported = through_step(source);
        Program program;
        program.import(imported);
        program.add(CAD_FEATURE_OP_DELETE_FACE, "del", 0).flags =
            source.ops.size() == 2u ? CAD_FEATURE_FACE_SELECT_HOLE : CAD_FEATURE_FACE_SELECT_BOSS;
        const Solid solid = run(program);
        assert(near(solid.volume, 24000.0));
        assert(solid.faces.size() == 6u);
        cad_shape_destroy(imported);
    }
    assert_zero_handles();
}

void test_offset_face() {
    // A 40x40 block drafted 10 degrees: moving its top along the leaning walls shrinks or grows it.
    const double slope = std::tan(10.0 * kPi / 180.0);
    const auto frustum = [&](double height) {
        const double top = 40.0 - 2.0 * height * slope;
        return height / 3.0 * (1600.0 + 40.0 * top + top * top);
    };
    for (const double distance : {4.0, -6.0}) {
        for (const bool imported : {false, true}) {
            Program source;
            source.box("block", {0.0, 0.0, 0.0}, {40.0, 40.0, 20.0});
            auto& draft = source.add(CAD_FEATURE_OP_DRAFT, "taper", 0);
            draft.b = {0.0, 0.0, 1.0};
            draft.p0 = 10.0;
            const auto before = run(source);
            Program program = source;
            cad_shape file = 0;
            if (imported) {
                file = through_step(source);
                program = Program{};
                program.import(file);
            }
            auto& op = program.add(CAD_FEATURE_OP_OFFSET_FACE, "push", program.last());
            op.flags = CAD_FEATURE_FACE_SELECT_TOP;
            op.p0 = distance;
            const Solid solid = run(program);
            assert(near(solid.volume, frustum(20.0 + distance), 1e-5));
            assert(near(solid.bounds.max.z, 20.0 + distance, 1e-5) && near(solid.bounds.max.x, 40.0, 1e-5));
            if (imported) cad_shape_destroy(file);
            else assert_faces(solid, before.faces);
        }
    }
    // A side wall of a block with a hole, by name, after the hole is gone; and the hole's own wall.
    {
        Program program = block_with_hole();
        program.add(CAD_FEATURE_OP_OFFSET_FACE, "push\tblock:box.+x", 1).p0 = 5.0;
        const Solid solid = run(program);
        assert(near(solid.volume, 45.0 * 30.0 * 20.0 - kPi * 25.0 * 20.0, 1e-5));
        assert_strong(solid.faces);
    }
    {
        Program program = block_with_hole();
        auto& op = program.add(CAD_FEATURE_OP_OFFSET_FACE, "shrink", 1);
        op.flags = CAD_FEATURE_FACE_SELECT_HOLE;
        op.p0 = 2.0;
        assert(near(run(program).volume, 24000.0 - kPi * 9.0 * 20.0, 1e-5));
    }
    assert_zero_handles();
}

Program filleted(const std::vector<cad_vec2>& law, double radius = 0.0) {
    Program program;
    program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
    cad_shape block = 0;
    assert(program.run(block) == CAD_OK);
    // The top edge along x at y = 0.
    std::uint32_t edges = 0;
    std::string picked;
    assert(cad_shape_subshape_count(block, CAD_SHAPE_EDGE, &edges) == CAD_OK);
    for (std::uint32_t e = 0; e < edges; ++e) {
        cad_shape edge = 0;
        cad_bounds bounds{};
        assert(cad_shape_subshape_at(block, CAD_SHAPE_EDGE, e, &edge) == CAD_OK);
        assert(cad_shape_bounds(edge, &bounds) == CAD_OK);
        if (bounds.max.x - bounds.min.x > 39.0 && bounds.min.z > 19.0 && bounds.max.y < 1.0) picked = std::to_string(e);
        cad_shape_destroy(edge);
    }
    cad_shape_destroy(block);
    auto& op = program.add(CAD_FEATURE_OP_FILLET, "f\t" + picked, 0);
    op.p0 = radius;
    if (!law.empty()) {
        op.flags = CAD_FEATURE_FILLET_FLAG_VARIABLE;
        op.profile_loop_count = 1u;
        program.loop(law);
    }
    return program;
}

void test_variable_fillet() {
    const Solid thin = run(filleted({}, 2.0));
    const Solid thick = run(filleted({}, 6.0));
    const Solid rising = run(filleted({{0.0, 2.0}, {1.0, 6.0}}));
    assert(rising.volume < thin.volume && rising.volume > thick.volume);
    assert_strong(rising.faces);
    // A radius r along the edge takes off (1 - pi/4) r^2 per length, more or less where it changes slowly.
    assert(near(24000.0 - rising.volume, (1.0 - kPi / 4.0) * 40.0 * (4.0 + 12.0 + 36.0) / 3.0, 3.0));
    // The end with the smaller x has the first radius: more is taken off on the other side.
    assert(rising.centroid.x < thin.centroid.x);
    const Solid falling = run(filleted({{0.0, 6.0}, {1.0, 2.0}}));
    assert(near(falling.volume, rising.volume, 1e-3) && falling.centroid.x > thin.centroid.x);
    const Solid bulging = run(filleted({{0.0, 2.0}, {0.25, 6.0}, {1.0, 2.0}}));
    assert(bulging.volume < thin.volume && bulging.volume > thick.volume);
    assert(bulging.centroid.x > thin.centroid.x);
    // A constant law is the plain fillet.
    assert(near(run(filleted({{0.0, 6.0}, {1.0, 6.0}})).volume, thick.volume, 1e-3));

    // One law runs along a whole tangent chain: the top of a wall with a rounded corner.
    {
        Program program;
        program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
        auto& corner = program.add(CAD_FEATURE_OP_FILLET, "corner", 0);
        corner.flags = CAD_FEATURE_EDGE_SELECT_VERTICAL;
        corner.p0 = 8.0;
        auto& split = program.add(CAD_FEATURE_OP_SPLIT, "half", 1);
        split.a = {20.0, 0.0, 0.0};
        split.b = {1.0, 0.2, 0.0};
        split.flags = CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE;
        auto& top = program.add(CAD_FEATURE_OP_FILLET, "top", 2);
        top.flags = CAD_FEATURE_EDGE_SELECT_TOP | CAD_FEATURE_FILLET_FLAG_VARIABLE;
        top.profile_loop_count = 1u;
        program.loop({{0.0, 1.0}, {1.0, 3.0}});
        // The cut across the middle is a second chain, with sharp corners to the first.
        assert(run(program).volume > 0.0);
    }
    assert_fails(filleted({{0.0, 2.0}, {0.5, 6.0}}), CAD_ERROR_INVALID_ARGUMENT, "from 0 to 1");
    assert_fails(filleted({{0.0, 2.0}, {1.0, 0.0}}), CAD_ERROR_INVALID_ARGUMENT, "positive");
    assert_zero_handles();
}

void test_full_round() {
    const double w = 8.0;
    const double expected = w * 50.0 * 20.0 - w * 50.0 * (w / 2.0) + kPi * (w / 2.0) * (w / 2.0) / 2.0 * 50.0;
    for (const std::string fields :
         {"\trib:box.+z\trib:box.-y\trib:box.+y", "\trib:box.+z"}) {
        Program program;
        program.box("rib", {0.0, 0.0, 0.0}, {50.0, w, 20.0});
        program.add(CAD_FEATURE_OP_FILLET, "round" + fields, 0).flags = CAD_FEATURE_FILLET_FLAG_FULL_ROUND;
        const Solid solid = run(program);
        assert(near(solid.volume, expected, 1e-5));
        assert_faces(solid, {
            "rib:box.+x", "rib:box.+y", "rib:box.-x", "rib:box.-y", "rib:box.-z", "round:round"});
    }
    // A drafted rib between a wall and an open end: tangent to leaning sides, and the wall keeps its shape.
    {
        Program program;
        program.box("rib", {0.0, 0.0, 0.0}, {50.0, 10.0, 20.0});
        auto& draft = program.add(CAD_FEATURE_OP_DRAFT, "taper", 0);
        draft.b = {0.0, 0.0, 1.0};
        draft.p0 = 5.0;
        program.box("wall", {-10.0, -10.0, 0.0}, {20.0, 30.0, 40.0});
        program.add(CAD_FEATURE_OP_FUSE, "join", 1).tool = 2;
        const double joined = run(program).volume;
        program.add(CAD_FEATURE_OP_FILLET, "round\trib:box.+z", 3).flags = CAD_FEATURE_FILLET_FLAG_FULL_ROUND;
        const Solid solid = run(program);
        // Across the rib the circle touches the 2a wide top in its middle and sides leaning in by 5 degrees, so
        // r = a tan(95/2), and either side of it leaves a kite less a sector of 85 degrees.
        const double degree = kPi / 180.0;
        const double a = 5.0 - 20.0 * std::tan(5.0 * degree);
        const double r = a * std::tan(47.5 * degree);
        const double area = 2.0 * (a * r - 0.5 * r * r * 85.0 * degree);
        // From the wall at x = 10 to the end, which leans too, so the cut is a little longer further down.
        const double length = 40.0 - 20.0 * std::tan(5.0 * degree);
        const double removed = joined - solid.volume;
        assert(removed > area * length && removed < area * (length + r * std::tan(5.0 * degree)));
        assert(near(solid.bounds.max.z, 40.0, 1e-5));
        assert_strong(solid.faces);
    }
    // Too short a side for its half-width.
    {
        Program program;
        program.box("slab", {0.0, 0.0, 0.0}, {50.0, 30.0, 5.0});
        program.add(CAD_FEATURE_OP_FILLET, "round\tslab:box.+z", 0).flags = CAD_FEATURE_FILLET_FLAG_FULL_ROUND;
        assert_fails(program, CAD_ERROR_OPERATION_FAILED, "too short");
    }
    assert_zero_handles();
}

Program loft(const std::vector<cad_vec3>& spine, const std::vector<double>& half_sizes) {
    Program program;
    auto& op = program.add(CAD_FEATURE_OP_LOFT, "loft");
    op.b = {1.0, 0.0, 0.0};
    op.c = {0.0, 0.0, 1.0};
    op.profile_loop_count = static_cast<std::uint32_t>(half_sizes.size());
    if (!spine.empty()) {
        op.flags = CAD_FEATURE_OP_FLAG_LOFT_SPINE;
        op.p1 = static_cast<double>(spine.size());
    }
    const double pitch = 40.0 / static_cast<double>(half_sizes.size() - 1u);
    for (std::size_t k = 0; k < half_sizes.size(); ++k) {
        const double h = half_sizes[k];
        program.loop({{-h, -h}, {h, -h}, {h, h}, {-h, h}}, pitch * static_cast<double>(k));
    }
    for (const auto& point : spine) program.path.insert(program.path.end(), {point.x, point.y, point.z});
    return program;
}

void test_spine_loft() {
    const Solid straight = run(loft({}, {5.0, 5.0}));
    const Solid upright = run(loft({{0.0, 0.0, 0.0}, {0.0, 0.0, 40.0}}, {5.0, 5.0}));
    assert(near(straight.volume, 4000.0) && near(upright.volume, 4000.0));
    assert_faces(upright, straight.faces);
    // A rail that bows out in x and y and comes back.
    const std::vector<cad_vec3> bow{
        {0.0, 0.0, 0.0}, {8.0, 4.0, 10.0}, {12.0, 6.0, 20.0}, {8.0, 4.0, 30.0}, {0.0, 0.0, 40.0}};
    const Solid bowed = run(loft(bow, {5.0, 5.0}));
    assert(bowed.centroid.x > 6.0 && bowed.centroid.y > 3.0 && near(bowed.centroid.z, 20.0, 0.1));
    assert(bowed.bounds.max.x > straight.bounds.max.x + 6.0);
    // Every cross-section stays the 10 mm square, so the volume does too, however far the rail bows out.
    assert(near(bowed.volume, 4000.0, 1e-4));
    const Solid steep = run(loft({{0.0, 0.0, 0.0}, {30.0, 0.0, 20.0}, {0.0, 0.0, 40.0}}, {5.0, 5.0}));
    assert(near(steep.volume, 4000.0, 1e-4) && steep.centroid.x > 15.0);
    assert_faces(bowed, straight.faces);
    assert_strong(bowed.faces);
    // Sections of different sizes: from 5 to 3 in halves.
    const Solid tapered = run(loft(bow, {5.0, 3.0}));
    assert(tapered.volume < bowed.volume && tapered.centroid.x > 5.0);

    Program both = loft(bow, {5.0, 5.0});
    both.ops[0].flags |= CAD_FEATURE_OP_FLAG_LOFT_RULED;
    assert_fails(both, CAD_ERROR_INVALID_ARGUMENT, "cannot be ruled");
    Program short_path = loft(bow, {5.0, 5.0});
    short_path.ops[0].p1 = 6.0;
    assert_fails(short_path, CAD_ERROR_INVALID_ARGUMENT, "exceeds available path_xyz");
    assert_zero_handles();
}

// The modeling function a document's own loft uses gives the solid the op gives.
void test_spine_loft_operation() {
    const std::vector<cad_vec3> rail{{0.0, 0.0, 0.0}, {12.0, 0.0, 20.0}, {0.0, 0.0, 40.0}};
    std::vector<cad_shape> owned;
    std::vector<cad_shape_ref> wires;
    for (const double z : {0.0, 40.0}) {
        const cad_vec3 corners[]{{-5.0, -5.0, z}, {5.0, -5.0, z}, {5.0, 5.0, z}, {-5.0, 5.0, z}};
        cad_shape wire{};
        assert(cad_polyline(corners, 4u, 1u, &wire) == CAD_OK);
        owned.push_back(wire);
        wires.push_back({wire});
    }
    cad_operation operation{};
    if (cad_loft_along_operation(wires.data(), 2u, rail.data(), 3u, &operation) != CAD_OK) {
        std::fprintf(stderr, "%s\n", cad_last_error());
        assert(false);
    }
    cad_shape made{};
    assert(cad_operation_result_shape(operation, &made) == CAD_OK);
    double volume = 0.0;
    std::uint8_t valid = 0;
    assert(cad_shape_volume(made, &volume) == CAD_OK && cad_shape_valid(made, &valid) == CAD_OK && valid == 1u);
    assert(near(volume, 4000.0, 1e-4) && near(volume, run(loft(rail, {5.0, 5.0})).volume));
    cad_shape_destroy(made);
    cad_operation_destroy(operation);

    assert(cad_loft_along_operation(wires.data(), 2u, rail.data(), 1u, &operation) == CAD_ERROR_INVALID_ARGUMENT);
    const cad_vec3 still[]{{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};
    assert(cad_loft_along_operation(wires.data(), 2u, still, 2u, &operation) == CAD_ERROR_INVALID_ARGUMENT);
    for (const auto wire : owned) cad_shape_destroy(wire);
    assert_zero_handles();
}

void test_errors() {
    const auto edit = [](std::uint32_t opcode, const std::string& fields, std::uint32_t flags, double p0, double p1 = 0.0) {
        Program program;
        program.box("block", {0.0, 0.0, 0.0}, {40.0, 30.0, 20.0});
        auto& op = program.add(opcode, "edit" + fields, 0);
        op.flags = flags;
        op.p0 = p0;
        op.p1 = p1;
        return program;
    };
    const auto remove = CAD_FEATURE_OP_DELETE_FACE;
    const auto move = CAD_FEATURE_OP_OFFSET_FACE;
    assert_fails(edit(remove, "", 0u, 0.0), CAD_ERROR_INVALID_ARGUMENT, "exactly one face selector");
    assert_fails(edit(remove, "\t0", CAD_FEATURE_FACE_SELECT_TOP, 0.0), CAD_ERROR_INVALID_ARGUMENT, "not both");
    assert_fails(edit(remove, "\t6", 0u, 0.0), CAD_ERROR_INVALID_ARGUMENT, "unknown element");
    assert_fails(edit(remove, "\tblock:box.up", 0u, 0.0), CAD_ERROR_INVALID_ARGUMENT, "no face is named");
    assert_fails(edit(remove, "\tother:", 0u, 0.0), CAD_ERROR_INVALID_ARGUMENT, "no face was made");
    assert_fails(edit(remove, "", CAD_FEATURE_FACE_SELECT_HOLE, 0.0), CAD_ERROR_INVALID_ARGUMENT, "matched no face");
    assert_fails(edit(remove, "\tblock:box.+z", 0u, 0.0), CAD_ERROR_OPERATION_FAILED, "do not close");
    assert_fails(edit(move, "", CAD_FEATURE_FACE_SELECT_TOP, 0.0), CAD_ERROR_INVALID_ARGUMENT, "nonzero");
    assert_fails(edit(move, "", CAD_FEATURE_FACE_SELECT_TOP, 1.0, 2.0), CAD_ERROR_INVALID_ARGUMENT, "radius goes with");
    for (const double distance : {-20.0, -25.0}) {
        assert_fails(edit(move, "", CAD_FEATURE_FACE_SELECT_TOP, distance), CAD_ERROR_OPERATION_FAILED, "offset");
    }
    assert_zero_handles();
}

// The mesh preview leaves these ops out and says so, or fails when told to be strict.
void test_manifold_skips() {
    std::vector<Program> programs;
    Program base = block_with_hole();
    const double solid = 24000.0 - kPi * 25.0 * 20.0;
    base.add(CAD_FEATURE_OP_DELETE_FACE, "del", 1).flags = CAD_FEATURE_FACE_SELECT_HOLE;
    base.add(CAD_FEATURE_OP_OFFSET_FACE, "push\tblock:box.+z", 2).p0 = 5.0;
    base.add(CAD_FEATURE_OP_FILLET, "round\tblock:box.+z", 3).flags = CAD_FEATURE_FILLET_FLAG_FULL_ROUND;
    programs.push_back(base);
    programs.push_back(filleted({{0.0, 2.0}, {1.0, 6.0}}));
    programs.push_back(loft({{0.0, 0.0, 0.0}, {9.0, 0.0, 20.0}, {0.0, 0.0, 40.0}}, {5.0, 5.0}));
    const std::uint32_t skipped[] = {3u, 1u, 1u};
    const double volumes[] = {solid, 24000.0, 4000.0};
    for (std::size_t k = 0; k < programs.size(); ++k) {
        const auto& program = programs[k];
        for (const std::uint32_t flags : {CAD_FEATURE_GRAPH_FLAG_NONE, CAD_FEATURE_GRAPH_FLAG_STRICT_BREP_OPS}) {
            cad_mesh mesh = 0;
            cad_feature_mesh_summary summary{};
            const cad_result result = cad_feature_graph_execute_manifold_mesh_with_profiles(
                program.ops.data(), static_cast<std::uint32_t>(program.ops.size()), program.xy.data(),
                static_cast<std::uint32_t>(program.xy.size()), program.loops.data(),
                static_cast<std::uint32_t>(program.loops.size()), program.path.data(),
                static_cast<std::uint32_t>(program.path.size()), -1, flags, 0u, &mesh, &summary);
            if (flags != CAD_FEATURE_GRAPH_FLAG_NONE) {
                assert(result == CAD_ERROR_UNSUPPORTED && mesh == 0);
                continue;
            }
            assert(result == CAD_OK);
            assert(summary.skipped_brep_ops == skipped[k]);
            assert(near(summary.volume, volumes[k], 5.0));
            cad_mesh_destroy(mesh);
        }
    }
    assert_zero_handles();
}

} // namespace

int main() {
    static_assert(sizeof(cad_feature_op) == 128u, "cad_feature_op is a 128-byte POD");
    test_delete_face();
    test_offset_face();
    test_variable_fillet();
    test_full_round();
    test_spine_loft();
    test_spine_loft_operation();
    test_errors();
    test_manifold_skips();
    std::cout << "cadkit-brep-edit-smoke passed\n";
    return 0;
}
