#include "mujoco_tests.hpp"
#include "../src/convex_box.hpp"

#include <algorithm>
#include <array>
#include <bit>
#include <cassert>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <random>
#include <utility>
#include <vector>

namespace mujoco_tests {

// Body-level pruning must retain the caller's geom masks, including non-default bits.
void body_prefilter_preserves_contact_layers() {
    for (const bool allowed : {false, true}) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc world_desc{};
        world_desc.struct_size = sizeof(world_desc);
        world_desc.scene = scene;
        world_desc.fixed_timestep = 0.005;
        world_desc.physics_substeps = 2;
        world_desc.gravity[2] = -9.81;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
        const auto shape = make_box(world);
        nksim_body_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.node = make_node_xyz(scene, 0, 0, 0);
        desc.shape = shape;
        desc.motion_type = NKSIM_MOTION_STATIC;
        desc.collision_layer = 4;
        desc.collision_mask = 8;
        nksim_body floor = 0, falling = 0;
        assert(nksim_body_create(world, &desc, &floor) == NKSIM_OK);
        desc.node = make_node_xyz(scene, 0, 0, 1);
        desc.motion_type = NKSIM_MOTION_DYNAMIC;
        desc.mass = 1;
        desc.collision_layer = allowed ? 8 : 16;
        desc.collision_mask = allowed ? 4 : 16;
        assert(nksim_body_create(world, &desc, &falling) == NKSIM_OK);
        step_world(world, 200);
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_body_get_state(world, falling, &state) == NKSIM_OK);
        if (allowed) assert(std::abs(state.position[2] - 0.2) < 0.01);
        else assert(state.position[2] < -1);
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
    }
}

void plane_shape_stops_dynamic_body(uint32_t fidelity) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto floor_node = make_node_xyz(scene, 0.0, 0.0, 0.0);
    const auto cube_node = make_node_xyz(scene, 0.0, 0.0, 2.0);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fidelity = fidelity;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);

    const double normal[] = {0.0, 0.0, 1.0};
    const double half_extents[] = {0.25, 0.25, 0.25};
    nksim_shape floor_shape = 0;
    nksim_shape cube_shape = 0;
    assert(nksim_shape_create_plane(world, normal, 0.0, &floor_shape) == NKSIM_OK);
    assert(nksim_shape_create_box(world, half_extents, &cube_shape) == NKSIM_OK);
    const auto floor = make_body(world, floor_node, NKSIM_MOTION_STATIC, 0.0,
                                  floor_shape);
    const auto cube = make_body(world, cube_node, NKSIM_MOTION_DYNAMIC, 1.0,
                                cube_shape);
    step_world(world, 300);

    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, cube, &state) == NKSIM_OK);
    assert(state.position[2] > 0.20 && state.position[2] < 0.60);
    assert(std::abs(state.linear_velocity[2]) < 0.1);

    nksim_contact contacts[16]{};
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, contacts, 16, &count) == NKSIM_OK);
    double vertical_contact_force = 0.0;
    for (uint32_t index = 0; index < count; ++index) {
        const auto &contact = contacts[index];
        if (!contact.active || (contact.body_a != cube && contact.body_b != cube)) continue;
        assert(contact.wrench_valid != 0);
        vertical_contact_force += contact.body_a == cube ? contact.force_on_body_a[2] : -contact.force_on_body_a[2];
    }
    assert(vertical_contact_force > 5.0 && vertical_contact_force < 15.0);
    // The resting body carries its weight through the reported environment-on-body contact wrench.

    nksim_body_destroy(world, cube);
    nksim_body_destroy(world, floor);
    nksim_shape_destroy(world, cube_shape);
    nksim_shape_destroy(world, floor_shape);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

namespace {

/** Boxes in a row, the first moving, run for a tenth of a second in ticks of `substeps` steps of an eighth of a millisecond. */
std::vector<nksim_body_state> run_struck_row(uint32_t substeps, double spin) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = substeps * 0.000125;
    world_desc.physics_substeps = substeps;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const auto box = make_box(world);
    std::vector<nksim_body> bodies;
    for (int index = 0; index < 4; ++index)
        bodies.push_back(make_body(world, make_node_xyz(scene, 0.21 * index, 0.03 * index, 0.0), NKSIM_MOTION_DYNAMIC, 1.0, box));
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, bodies[0], &state) == NKSIM_OK);
    state.linear_velocity[0] = 1.5;
    state.angular_velocity[2] = spin;
    assert(nksim_body_set_state(world, bodies[0], &state) == NKSIM_OK);
    step_world(world, static_cast<int>(800 / substeps));
    std::vector<nksim_body_state> states;
    for (const auto body : bodies) {
        assert(nksim_body_get_state(world, body, &state) == NKSIM_OK);
        states.push_back(state);
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return states;
}

} // namespace

/**
 * A long tick leaves the pairs it has proved apart out of its steps, and one of 8 steps leaves out none. A body at
 * rest that is struck, and then strikes the next, all within one tick, must meet it as if nothing were left out.
 */
void bodies_that_meet_within_a_tick_collide() {
    for (const double spin : {0.0, 3.0}) {
        const auto every = run_struck_row(8, spin);
        assert(every[3].position[0] > 0.631);
        for (const uint32_t substeps : {100u, 800u}) {
            const auto row = run_struck_row(substeps, spin);
            for (std::size_t body = 0; body < row.size(); ++body) for (int axis = 0; axis < 3; ++axis) {
                assert(std::abs(row[body].position[axis] - every[body].position[axis]) < 1e-6);
                assert(std::abs(row[body].linear_velocity[axis] - every[body].linear_velocity[axis]) < 1e-4);
            }
        }
    }
}

// A part of one machine can start inside another part's hull: a lead screw
// runs through its nut bracket, whose convex hull fills the bore. Such pairs
// overlap at rest, so the backend must exclude them like overlapping boxes,
// or the carriage carrying the bracket drags on the screw and never arrives.
void convex_hulls_overlapping_at_rest_do_not_collide() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 2;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    // The screw: a long convex bar along X, fixed in the world.
    const double screw_vertices[] = {
        -0.5,-0.02,-0.02, 0.5,-0.02,-0.02, -0.5,0.02,-0.02, 0.5,0.02,-0.02,
        -0.5,-0.02,0.02, 0.5,-0.02,0.02, -0.5,0.02,0.02, 0.5,0.02,0.02};
    nksim_shape screw_hull = 0;
    assert(nksim_shape_create_convex(world, screw_vertices, 24, &screw_hull) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0, screw_hull);
    // The bracket: a block around the screw, sliding along it.
    const double bracket_vertices[] = {
        -0.05,-0.05,-0.05, 0.05,-0.05,-0.05, -0.05,0.05,-0.05, 0.05,0.05,-0.05,
        -0.05,-0.05,0.05, 0.05,-0.05,0.05, -0.05,0.05,0.05, 0.05,0.05,0.05};
    nksim_shape bracket_hull = 0;
    assert(nksim_shape_create_convex(world, bracket_vertices, 24, &bracket_hull) == NKSIM_OK);
    const auto carriage = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    const auto bracket = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0, bracket_hull);
    nksim_joint_desc slide{};
    slide.struct_size = sizeof(slide);
    slide.type = NKSIM_JOINT_PRISMATIC;
    slide.body_a = base;
    slide.body_b = carriage;
    slide.axis_a[0] = 1.0;
    slide.lower_limit = -0.4;
    slide.upper_limit = 0.4;
    slide.max_force = 100.0;
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &slide, &joint) == NKSIM_OK);
    nksim_joint_desc weld{};
    weld.struct_size = sizeof(weld);
    weld.type = NKSIM_JOINT_FIXED;
    weld.body_a = carriage;
    weld.body_b = bracket;
    nksim_joint fixed = 0;
    assert(nksim_joint_create(world, &weld, &fixed) == NKSIM_OK);
    nksim_joint_target command{};
    command.struct_size = sizeof(command);
    command.joint = joint;
    command.mode = NKSIM_JOINT_TARGET_POSITION;
    command.target = 0.3;
    command.max_force = 100.0;
    assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
    step_world(world, 200);
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
    assert(std::abs(state.position - 0.3) < 0.01);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void mounted_contact_groups_span_articulations_only() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.001;
    desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto shape = make_box(world);
    const auto first = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1, shape, 42);
    const auto second = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1, shape, 42);
    const auto loose = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1, shape);
    step_world(world, 1);
    nksim_contact contacts[64]{};
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, contacts, 64, &count) == NKSIM_OK);
    assert(count > 0 && count <= 64);
    bool loose_contact = false;
    for (uint32_t i = 0; i < count; ++i) {
        const auto &contact = contacts[i];
        assert(!((contact.body_a == first && contact.body_b == second) ||
                 (contact.body_a == second && contact.body_b == first)));
        loose_contact = loose_contact || contact.body_a == loose || contact.body_b == loose;
    }
    assert(loose_contact); // Contact groups must not swallow loose workpieces.
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void assembly_closures_compile_as_equalities() {
    for (const auto closure_type : {NKSIM_JOINT_FIXED, NKSIM_JOINT_REVOLUTE,
                                    NKSIM_JOINT_PRISMATIC, NKSIM_JOINT_SPHERICAL,
                                    NKSIM_JOINT_CYLINDRICAL, NKSIM_JOINT_PLANAR}) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.scene = scene;
        desc.fixed_timestep = 0.01;
        desc.physics_substeps = 2;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
        const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
        const auto first = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
        const auto second = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
        nksim_joint_desc joint{};
        joint.struct_size = sizeof(joint);
        joint.type = NKSIM_JOINT_PRISMATIC;
        joint.body_a = base;
        joint.axis_a[0] = 1.0;
        joint.lower_limit = -1.0;
        joint.upper_limit = 1.0;
        joint.max_force = 100.0;
        nksim_joint handle = 0;
        joint.body_b = first;
        assert(nksim_joint_create(world, &joint, &handle) == NKSIM_OK);
        joint.body_b = second;
        assert(nksim_joint_create(world, &joint, &handle) == NKSIM_OK);
        nksim_closure_desc closure{};
        closure.struct_size = sizeof(closure);
        closure.type = closure_type;
        closure.body_a = first;
        closure.body_b = second;
        closure.axis_a[0] = 1.0;
        const auto result = nksim_closure_create(world, &closure);
        if (result != NKSIM_OK)
            std::fprintf(stderr, "closure type %u failed with %d\n", closure_type, result);
        assert(result == NKSIM_OK);
        step_world(world, 2);
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
    }
}

void compound_shape_preserves_an_l_shaped_gap() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 2;
    desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const double horizontal_half[] = {0.5, 0.05, 0.05};
    const double vertical_half[] = {0.05, 0.05, 0.5};
    nksim_shape horizontal = 0, vertical = 0, compound = 0, sphere = 0;
    assert(nksim_shape_create_box(world, horizontal_half, &horizontal) == NKSIM_OK);
    assert(nksim_shape_create_box(world, vertical_half, &vertical) == NKSIM_OK);
    nksim_shape children[80]{};
    nksim_shape_pose poses[80]{};
    children[0] = horizontal; children[1] = vertical;
    for (uint32_t index = 2; index < 80; ++index) {
        children[index] = vertical;
        poses[index].position[0] = 3.0 * index;
        poses[index].position[2] = 0.5;
        poses[index].rotation[3] = 1.0;
    }
    poses[0].position[0] = 0.5; poses[0].position[2] = 0.05;
    poses[1].position[0] = 0.95; poses[1].position[2] = 0.5;
    poses[0].rotation[3] = poses[1].rotation[3] = 1.0;
    assert(nksim_shape_create_compound(world, children, poses, 80, &compound) == NKSIM_OK);
    assert(nksim_shape_create_sphere(world, 0.08, &sphere) == NKSIM_OK);
    (void)make_body(world, make_node_xyz(scene, 0.0, 0.0, 0.0),
                    NKSIM_MOTION_STATIC, 0.0, compound);
    const auto gap = make_body(world, make_node_xyz(scene, 0.5, 0.0, 1.2),
                               NKSIM_MOTION_DYNAMIC, 1.0, sphere);
    const auto contact = make_body(world, make_node_xyz(scene, 0.95, 0.0, 1.2),
                                   NKSIM_MOTION_DYNAMIC, 1.0, sphere);
    const auto last = make_body(world, make_node_xyz(scene, poses[79].position[0], 0.0, 1.2),
                               NKSIM_MOTION_DYNAMIC, 1.0, sphere);
    step_world(world, 20);
    nksim_body_state gap_state{}, contact_state{};
    gap_state.struct_size = contact_state.struct_size = sizeof(nksim_body_state);
    assert(nksim_body_get_state(world, gap, &gap_state) == NKSIM_OK);
    assert(nksim_body_get_state(world, contact, &contact_state) == NKSIM_OK);
    assert(std::abs(gap_state.position[0] - 0.5) < 1e-6);
    assert(gap_state.position[2] < 1.03);
    assert(contact_state.position[2] > gap_state.position[2] + 0.04);
    nksim_body_state last_state{};
    last_state.struct_size = sizeof(last_state);
    assert(nksim_body_get_state(world, last, &last_state) == NKSIM_OK);
    assert(last_state.position[2] > 1.03); // geometry beyond the old child limit still supports the load
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

namespace {

struct MeshContactResult { double velocity; uint32_t contacts; bool active; double distance; };

MeshContactResult convex_mesh_contact(double margin, double gap, double height = 0.165) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 2;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const double vertices[] = {
        -0.1,-0.1,-0.1, 0.1,-0.1,-0.1, -0.1,0.1,-0.1, 0.1,0.1,-0.1,
        -0.1,-0.1,0.1, 0.1,-0.1,0.1, -0.1,0.1,0.1, 0.1,0.1,0.1};
    nksim_shape mesh = 0, sphere = 0;
    assert(nksim_shape_create_convex(world, vertices, 24, &mesh) == NKSIM_OK);
    assert(nksim_shape_set_contact(world, mesh, margin, gap) == NKSIM_OK);
    assert(nksim_shape_create_sphere(world, 0.05, &sphere) == NKSIM_OK);
    const auto obstacle = make_body(world, make_node_xyz(scene, 0.0, 0.0, 0.0),
                                    NKSIM_MOTION_STATIC, 0.0, mesh);
    const auto moving = make_body(world, make_node_xyz(scene, 0.0, 0.0, height),
                                  NKSIM_MOTION_DYNAMIC, 1.0, sphere);
    step_world(world, 3);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, moving, &state) == NKSIM_OK);
    const double velocity = state.linear_velocity[2];
    nksim_contact contacts[8]{};
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, contacts, 8, &count) == NKSIM_OK);
    bool found = false, active = false;
    double distance = 0.0;
    for (uint32_t i = 0; i < std::min(count, 8u); ++i) {
        if ((contacts[i].body_a == obstacle && contacts[i].body_b == moving) ||
            (contacts[i].body_b == obstacle && contacts[i].body_a == moving)) {
            found = true;
            active = contacts[i].active != 0;
            distance = contacts[i].distance;
            assert(contacts[i].part_a == 0 && contacts[i].part_b == 0);
        }
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return {velocity, found ? count : 0u, active, distance};
}

} // namespace

void convex_mesh_margin_detects_before_gap_force() {
    const auto physical = convex_mesh_contact(0.03, 0.0);
    const auto proximity = convex_mesh_contact(0.0, 0.03);
    const auto touching = convex_mesh_contact(0.0, 0.03, 0.145);
    assert(physical.velocity > 1e-5 && physical.contacts > 0 && physical.active);
    assert(std::abs(proximity.velocity) < 1e-8 && proximity.contacts > 0 && !proximity.active);
    assert(proximity.distance > 0.0);
    assert(touching.velocity > 1e-5 && touching.contacts > 0 && touching.active);
}

// An upright cylinder rests on its flat end at half its height; a capsule of
// the same radius and height would stand a radius taller on its rounded cap.
void cylinder_rests_on_its_flat_end() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto floor_node = make_node_xyz(scene, 0.0, 0.0, 0.0);
    const auto cylinder_node = make_node_xyz(scene, 0.0, 0.0, 0.5);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.005;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const double normal[] = {0.0, 0.0, 1.0};
    nksim_shape floor_shape = 0, cylinder_shape = 0, invalid = 0;
    assert(nksim_shape_create_plane(world, normal, 0.0, &floor_shape) == NKSIM_OK);
    assert(nksim_shape_create_cylinder(world, 0.1, 0.4, &cylinder_shape) == NKSIM_OK);
    assert(nksim_shape_create_cylinder(world, 0.1, 0.0, &invalid) ==
           NKSIM_ERROR_INVALID_ARGUMENT);
    const auto floor = make_body(world, floor_node, NKSIM_MOTION_STATIC, 0.0, floor_shape);
    const auto cylinder = make_body(world, cylinder_node, NKSIM_MOTION_DYNAMIC, 1.0,
                                    cylinder_shape);
    step_world(world, 400);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, cylinder, &state) == NKSIM_OK);
    assert(std::abs(state.position[2] - 0.2) < 0.005);
    assert(std::abs(state.linear_velocity[2]) < 0.01);
    nksim_body_destroy(world, cylinder);
    nksim_body_destroy(world, floor);
    nksim_shape_destroy(world, cylinder_shape);
    nksim_shape_destroy(world, floor_shape);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

namespace {

// Distance a box slides down a 20 degree incline in one second when both the
// box and the incline have the given sliding friction.
double incline_slide(double friction) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const double tilt = 20.0 * 3.14159265358979323846 / 180.0;
    const double normal[] = {std::sin(tilt), 0.0, std::cos(tilt)};
    const auto plane_node = make_node(scene, 0.0);
    const auto box_node = make_node_xyz(scene, normal[0] * 0.1, 0.0, normal[2] * 0.1);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.002;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_shape plane_shape = 0, box_shape = 0;
    assert(nksim_shape_create_plane(world, normal, 0.0, &plane_shape) == NKSIM_OK);
    box_shape = make_box(world);
    nksim_surface surface{};
    surface.struct_size = sizeof(surface);
    surface.friction_dimensions = 3;
    surface.friction[0] = friction;
    assert(nksim_shape_set_surface(world, plane_shape, &surface) == NKSIM_OK);
    assert(nksim_shape_set_surface(world, box_shape, &surface) == NKSIM_OK);
    const auto plane = make_body(world, plane_node, NKSIM_MOTION_STATIC, 0.0, plane_shape);
    const auto box = make_body(world, box_node, NKSIM_MOTION_DYNAMIC, 1.0, box_shape);
    nksim_surface invalid = surface;
    invalid.friction_dimensions = 2;
    assert(nksim_shape_set_surface(world, box_shape, &invalid) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_shape_set_surface(world, box_shape, &surface) == NKSIM_ERROR_INVALID_STATE);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, box, &state) == NKSIM_OK);
    state.rotation[0] = 0.0;
    state.rotation[1] = std::sin(tilt / 2.0);
    state.rotation[2] = 0.0;
    state.rotation[3] = std::cos(tilt / 2.0);
    assert(nksim_body_set_state(world, box, &state) == NKSIM_OK);
    const double start = state.position[0];
    step_world(world, 500);
    assert(nksim_body_get_state(world, box, &state) == NKSIM_OK);
    const double slide = std::abs(state.position[0] - start) / std::cos(tilt);
    nksim_body_destroy(world, box);
    nksim_body_destroy(world, plane);
    nksim_shape_destroy(world, box_shape);
    nksim_shape_destroy(world, plane_shape);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return slide;
}

} // namespace

// tan(20 degrees) is 0.36: a box with friction 1 holds, with friction 0.1 slides.
void surface_friction_decides_sliding() {
    assert(incline_slide(1.0) < 0.01);
    assert(incline_slide(0.1) > 0.5);
}

// Contact filters: a box that collides only through pairs falls through the
// floor, one that also meets the environment rests on it, and one with an
// explicit pair to the floor rests on it too.
void contact_filters_and_pairs_decide_contacts() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.005;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const double normal[] = {0.0, 0.0, 1.0};
    nksim_shape floor_shape = 0;
    assert(nksim_shape_create_plane(world, normal, 0.0, &floor_shape) == NKSIM_OK);
    const auto floor = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0, floor_shape);
    nksim_body boxes[3]{};
    nksim_shape shapes[3]{};
    const uint32_t filters[] = {NKSIM_CONTACT_PAIRS_ONLY, NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT,
                                NKSIM_CONTACT_PAIRS_ONLY};
    assert(nksim_world_begin_topology_update(world) == NKSIM_OK);
    for (int index = 0; index < 3; ++index) {
        shapes[index] = make_box(world);
        nksim_surface surface{};
        surface.struct_size = sizeof(surface);
        surface.contact_filter = filters[index];
        assert(nksim_shape_set_surface(world, shapes[index], &surface) == NKSIM_OK);
        boxes[index] = make_body(world, make_node_xyz(scene, index * 1.0, 0.0, 0.3),
                                 NKSIM_MOTION_DYNAMIC, 1.0, shapes[index]);
    }
    nksim_contact_pair_desc pair{};
    pair.struct_size = sizeof(pair);
    pair.body_a = boxes[2];
    pair.body_b = floor;
    pair.surface.struct_size = sizeof(pair.surface);
    assert(nksim_contact_pair_create(world, &pair) == NKSIM_OK);
    auto invalid = pair;
    invalid.part_a = 1; // The box shape has one part.
    assert(nksim_contact_pair_create(world, &invalid) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_world_end_topology_update(world) == NKSIM_OK);
    step_world(world, 200);
    double heights[3]{};
    for (int index = 0; index < 3; ++index) {
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_body_get_state(world, boxes[index], &state) == NKSIM_OK);
        heights[index] = state.position[2];
    }
    assert(heights[0] < -1.0);
    assert(std::abs(heights[1] - 0.1) < 0.005);
    assert(std::abs(heights[2] - 0.1) < 0.005);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// An arm falling onto its 0.3 rad stop rests further past it when the limit is
// softer (a longer time constant).
void joint_limit_softness_reaches_the_backend() {
    const auto rest = [](double time_constant) {
        auto rig = make_arm_rig(0.0, 1.0, 0.0, time_constant);
        step_world(rig.world, 1500);
        const double angle = arm_angle(rig);
        destroy_arm_rig(rig);
        return angle - 0.3;
    };
    const double stiff = rest(0.004), soft = rest(0.1);
    assert(stiff > 0.0 && stiff < 0.01);
    assert(soft > 5.0 * stiff);
}

void exact_convex_box_keeps_clipped_corners() {
    std::vector<float> vertices;
    for (int corner = 0; corner < 8; ++corner)
        for (int axis = 0; axis < 3; ++axis)
            vertices.push_back((corner & (1 << axis)) ? 4.0f : 2.0f);
    const auto box = nksim_mujoco::exact_convex_box(vertices);
    assert(box);
    for (int axis = 0; axis < 3; ++axis) {
        assert(box->center[axis] == 3.0);
        assert(box->half[axis] == 1.0);
    }
    auto redundant = vertices;
    redundant.insert(redundant.end(), vertices.begin(), vertices.end());
    redundant.insert(redundant.end(), {3.0f, 3.0f, 3.0f});
    assert(nksim_mujoco::exact_convex_box(redundant));
    auto clipped = vertices;
    clipped[21] = std::nextafter(4.0f, 2.0f);
    assert(!nksim_mujoco::exact_convex_box(clipped));
    auto invalid = vertices;
    invalid[0] = std::numeric_limits<float>::quiet_NaN();
    assert(!nksim_mujoco::exact_convex_box(invalid));
    auto flat = vertices;
    for (std::size_t i = 2; i < flat.size(); i += 3) flat[i] = 2.0f;
    assert(!nksim_mujoco::exact_convex_box(flat));
    auto missing = vertices;
    missing.resize(21);
    assert(!nksim_mujoco::exact_convex_box(missing));
}

void convex_box_preserves_offset_and_compound_rotation() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.002;
    desc.physics_substeps = 2;
    desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    double vertices[24];
    for (int corner = 0; corner < 8; ++corner) {
        vertices[3 * corner] = (corner & 1) ? 3.0 : 1.0;
        vertices[3 * corner + 1] = (corner & 2) ? 6.0 : 2.0;
        vertices[3 * corner + 2] = (corner & 4) ? 1.5 : 0.5;
    }
    nksim_shape hull = 0, compound = 0, sphere = 0;
    assert(nksim_shape_create_convex(world, vertices, 24, &hull) == NKSIM_OK);
    nksim_shape_pose pose{};
    pose.position[0] = 10.0; pose.position[1] = 20.0; pose.position[2] = 3.0;
    pose.rotation[2] = std::sqrt(0.5); pose.rotation[3] = std::sqrt(0.5);
    assert(nksim_shape_create_compound(world, &hull, &pose, 1, &compound) == NKSIM_OK);
    make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0, compound);
    assert(nksim_shape_create_sphere(world, 0.1, &sphere) == NKSIM_OK);
    const auto ball = make_body(world, make_node_xyz(scene, 7.75, 22.0, 5.0),
                               NKSIM_MOTION_DYNAMIC, 1.0, sphere);
    step_world(world, 1000);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, ball, &state) == NKSIM_OK);
    assert(std::abs(state.position[2] - 4.6) < 0.002);
    assert(std::abs(state.position[0] - 7.75) < 0.002);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

namespace {

double contact_normal_force(const nksim_contact &contact) {
    return -(contact.force_on_body_a[0] * contact.normal[0] +
             contact.force_on_body_a[1] * contact.normal[1] +
             contact.force_on_body_a[2] * contact.normal[2]);
}

/** How far a resting 2 kg block creeps under a 5 N sideways push for 0.5 s, its friction limit
 * being 19.6 N, and the normal force its floor contacts report. */
std::pair<double, double> creep_below_friction_limit(uint32_t noslip_iterations, int push_ticks = 50) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto floor_node = make_node_xyz(scene, 0.0, 0.0, 0.0);
    const auto block_node = make_node_xyz(scene, 0.0, 0.0, 0.2);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 4;
    world_desc.gravity[2] = -9.81;
    world_desc.noslip_iterations = noslip_iterations;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const auto shape = make_box(world);
    make_body(world, floor_node, NKSIM_MOTION_STATIC, 0.0, shape);
    const auto block = make_body(world, block_node, NKSIM_MOTION_DYNAMIC, 2.0, shape);
    step_world(world, 50);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    const double start = state.position[0];
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, nullptr, 0, &count) == NKSIM_OK);
    std::vector<nksim_contact> contacts(count);
    for (auto &contact : contacts) contact.struct_size = sizeof(contact);
    assert(nksim_world_get_contacts(world, contacts.data(), count, &count) == NKSIM_OK);
    double normal = 0.0;
    for (const auto &contact : contacts) if (contact.active) normal += contact_normal_force(contact);
    for (int tick = 0; tick < push_ticks; ++tick) {
        const std::array<nksim_body_force, 1> push{body_force(block, {5.0, 0.0, 0.0}, {0.0, 0.0, 0.0})};
        assert(nksim_world_apply_forces(world, push.data(), 1) == NKSIM_OK);
        step_world(world, 1);
    }
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    const double creep = state.position[0] - start;
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return {creep, normal};
}

/** How far (radians) a resting block turns under a torque about the contact normal well below its friction limit. */
struct TwistWorld {
    uint32_t substeps = 4;
    uint32_t integrator = 0;
    double contact_time_constant = 0.0;
    double friction = 0.0;
};

double twist_below_friction_limit(uint32_t noslip_iterations, bool convex, TwistWorld setup = {}, int twist_ticks = 50) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto floor_node = make_node_xyz(scene, 0.0, 0.0, 0.0);
    const auto block_node = make_node_xyz(scene, 0.0, 0.0, 0.2);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = setup.substeps;
    world_desc.integrator = setup.integrator;
    world_desc.gravity[2] = -9.81;
    world_desc.noslip_iterations = noslip_iterations;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_shape shape = 0;
    if (convex) {
        double vertices[24];
        for (int corner = 0; corner < 8; ++corner)
            for (int axis = 0; axis < 3; ++axis) vertices[corner * 3 + axis] = (corner >> axis & 1) ? 0.1 : -0.1;
        assert(nksim_shape_create_convex(world, vertices, 24, &shape) == NKSIM_OK);
    } else shape = make_box(world);
    if (setup.contact_time_constant > 0.0 || setup.friction > 0.0) {
        nksim_surface surface{};
        surface.struct_size = sizeof(surface);
        surface.friction_dimensions = 3;
        surface.friction[0] = setup.friction;
        surface.contact_time_constant = setup.contact_time_constant;
        surface.contact_damping_ratio = setup.contact_time_constant > 0.0 ? 1.0 : 0.0;
        assert(nksim_shape_set_surface(world, shape, &surface) == NKSIM_OK);
    }
    make_body(world, floor_node, NKSIM_MOTION_STATIC, 0.0, shape);
    const auto block = make_body(world, block_node, NKSIM_MOTION_DYNAMIC, 2.0, shape);
    step_world(world, 50);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    const auto yaw = [](const nksim_body_state &value) {
        const auto *q = value.rotation;
        return std::atan2(2.0 * (q[3] * q[2] + q[0] * q[1]), 1.0 - 2.0 * (q[1] * q[1] + q[2] * q[2]));
    };
    const double start = yaw(state);
    // About 0.5 N m against a friction torque near mu * m * g * 0.13 m = 2.6 N m.
    for (int tick = 0; tick < twist_ticks; ++tick) {
        const std::array<nksim_body_force, 1> twist{body_force(block, {0.0, 0.0, 0.0}, {0.0, 0.0, 0.5})};
        assert(nksim_world_apply_forces(world, twist.data(), 1) == NKSIM_OK);
        step_world(world, 1);
    }
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    const double twist = std::abs(yaw(state) - start);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return twist;
}

/**
 * A block pinched between two pads with its weight hanging on their friction, as a gripper holds a part: how far it turns
 * (radians) about the pinch axis under `torque`, and how far it sinks (m). Pads are convex hulls of boxes.
 */
std::pair<double, double> pinch_twist(uint32_t noslip_iterations, double torque, int ticks = 50,
                                      bool mixed_surfaces = false, bool environment_pairs = false,
                                      double unrelated_mass = 0.0, bool changing_load = false) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const double half = 0.03, overlap = 0.0002;
    const auto left_node = make_node_xyz(scene, -(half + 0.005 - overlap), 0.0, 0.5);
    const auto right_node = make_node_xyz(scene, half + 0.005 - overlap, 0.0, 0.5);
    const auto block_node = make_node_xyz(scene, 0.0, 0.0, 0.5);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 40;
    world_desc.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST;
    world_desc.gravity[2] = -9.81;
    world_desc.noslip_iterations = noslip_iterations;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const auto hull = [&](double hx, double hy, double hz) {
        double vertices[24];
        for (int corner = 0; corner < 8; ++corner) {
            vertices[corner * 3] = (corner & 1) ? hx : -hx;
            vertices[corner * 3 + 1] = (corner & 2) ? hy : -hy;
            vertices[corner * 3 + 2] = (corner & 4) ? hz : -hz;
        }
        nksim_shape shape = 0;
        assert(nksim_shape_create_convex(world, vertices, 24, &shape) == NKSIM_OK);
        nksim_surface surface{};
        surface.struct_size = sizeof(surface);
        const bool pad = hx < half;
        surface.friction_dimensions = mixed_surfaces && pad ? 4 : 3;
        surface.friction[0] = mixed_surfaces && !pad ? 0.1 : 1.5;
        if (mixed_surfaces && pad) surface.friction[1] = 0.01;
        if (environment_pairs && !pad) surface.contact_filter = NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT;
        surface.contact_time_constant = 0.0005;
        surface.contact_damping_ratio = 1.0;
        assert(nksim_shape_set_surface(world, shape, &surface) == NKSIM_OK);
        return shape;
    };
    make_body(world, left_node, NKSIM_MOTION_STATIC, 0.0, hull(0.005, 0.02, 0.01));
    make_body(world, right_node, NKSIM_MOTION_STATIC, 0.0, hull(0.005, 0.02, 0.01));
    nksim_body block = 0;
    if (changing_load) {
        nksim_body_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.node = block_node;
        desc.motion_type = NKSIM_MOTION_DYNAMIC;
        desc.mass = 0.2;
        desc.shape = hull(half, 0.02, 0.015);
        desc.collision_layer = desc.collision_mask = 1;
        desc.has_inertial_properties = 1;
        desc.inertia_tensor[0] = desc.mass * (0.04 * 0.04 + 0.03 * 0.03) / 12.0;
        desc.inertia_tensor[4] = desc.mass * (0.06 * 0.06 + 0.03 * 0.03) / 12.0;
        desc.inertia_tensor[8] = desc.mass * (0.06 * 0.06 + 0.04 * 0.04) / 12.0;
        assert(nksim_body_create(world, &desc, &block) == NKSIM_OK);
    } else {
        block = make_body(world, block_node, NKSIM_MOTION_DYNAMIC, 0.2, hull(half, 0.02, 0.015));
    }
    // Far away, unsupported and never in contact: it changes only the solver's global inertia scale.
    if (unrelated_mass > 0.0)
        make_body(world, make_node_xyz(scene, 10.0, 10.0, 10.0), NKSIM_MOTION_DYNAMIC,
            unrelated_mass, hull(0.1, 0.1, 0.1));
    step_world(world, 50);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    const auto roll = [](const nksim_body_state &value) {
        const auto *q = value.rotation;
        return std::atan2(2.0 * (q[3] * q[0] + q[1] * q[2]), 1.0 - 2.0 * (q[0] * q[0] + q[1] * q[1]));
    };
    const double start = roll(state), height = state.position[2], initial_y = state.position[1];
    double drift = 0.0;
    for (int tick = 0; tick < ticks; ++tick) {
        // Rotate the supported weight from one pad tangent to the other, like carrying a part to a camera view.
        const double angle = 1.5707963267948966 * std::min(1.0, tick / 50.0);
        const std::array<double, 3> load = changing_load
            ? std::array<double, 3>{0.0, -0.2 * 9.81 * std::sin(angle), 0.2 * 9.81 * (1.0 - std::cos(angle))}
            : std::array<double, 3>{0.0, 0.0, 0.0};
        const std::array<nksim_body_force, 1> twist{body_force(block, load, {torque, 0.0, 0.0})};
        assert(nksim_world_apply_forces(world, twist.data(), 1) == NKSIM_OK);
        step_world(world, 1);
        if (changing_load) {
            assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
            drift = std::max(drift, std::hypot(state.position[1] - initial_y, state.position[2] - height));
        }
    }
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    const auto result = std::make_pair(std::abs(roll(state) - start), changing_load ? drift : height - state.position[2]);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return result;
}

} // namespace

void noslip_holds_a_resting_block_against_twist() {
    // A block pinched between two pads and twisted about the pinch axis below its friction limit turns several
    // times further under soft friction than under the no-slip pass.
    const auto soft_pinch = pinch_twist(0, 0.05), held_pinch = pinch_twist(10, 0.05);
    assert(held_pinch.first < 1e-3 && held_pinch.first < soft_pinch.first / 3.0);
    // A face resting on a face resists turning about its normal through the spread of its contact points. The
    // box primitive and its convex hull must both hold under the no-slip pass.
    for (const bool convex : {false, true}) {
        const auto soft = twist_below_friction_limit(0, convex), held = twist_below_friction_limit(10, convex);
        assert(held < 1e-3 && held < soft / 5.0);
    }
    // The tending cell's settings: 0.25 ms substeps, implicit integration, a 0.5 ms contact and pad friction.
    const TwistWorld settings[] = {{40, 0, 0.0, 0.0}, {40, NKSIM_INTEGRATOR_IMPLICIT_FAST, 0.0, 0.0},
        {40, NKSIM_INTEGRATOR_IMPLICIT_FAST, 0.0005, 0.0}, {40, NKSIM_INTEGRATOR_IMPLICIT_FAST, 0.0005, 1.5},
        {4, 0, 0.0005, 0.0}, {40, NKSIM_INTEGRATOR_DISCRETE, 0.0005, 1.5}, {5, NKSIM_INTEGRATOR_DISCRETE, 0.0, 0.0}};
    for (const auto &setup : settings) {
        const auto soft = twist_below_friction_limit(0, true, setup), held = twist_below_friction_limit(10, true, setup);
        // Native box-box contacts have lower soft-friction creep than convex meshes at 4-substep / 0.5 ms contacts.
        std::fprintf(stderr, "twist: integrator %u, %u substeps: soft %g, held %g\n", setup.integrator, setup.substeps, soft, held);
        assert(held < 1e-3 && held < soft / 4.0);
    }
}

void noslip_holds_static_friction_below_its_limit() {
    // Soft friction creeps at a steady rate under a push below the friction limit; the no-slip pass
    // leaves the contact's small elastic give and a creep two orders of magnitude slower.
    const auto soft_short = creep_below_friction_limit(0, 50), soft_long = creep_below_friction_limit(0, 200);
    const auto held_short = creep_below_friction_limit(10, 50), held_long = creep_below_friction_limit(10, 200);
    assert(soft_short.first > 1e-4);
    assert(held_short.first < soft_short.first / 10.0);
    assert(held_long.first - held_short.first < (soft_long.first - soft_short.first) / 50.0);
    // The floor carries the block's weight through its contacts' normal forces.
    for (const auto &run : {soft_short, held_short})
        assert(std::abs(run.second - 2.0 * 9.81) < 2.0 * 9.81 * 0.05);
}

void environment_pairs_preserve_both_contact_surfaces() {
    // A machining blank uses pairs to avoid its cutter, but must still inherit its pads' friction and torsion.
    const auto layered = pinch_twist(100, 0.05, 50, true, false);
    const auto paired = pinch_twist(100, 0.05, 50, true, true);
    assert(layered.first < 1e-3);
    assert(std::abs(paired.first - layered.first) < 1e-7);
    assert(std::abs(paired.second - layered.second) < 1e-7);
}

void noslip_holding_does_not_depend_on_unrelated_inertia() {
    // The final synthetic mass stresses solver normalization, not a cell design.
    for (const double mass : {0.0, 1000.0, 10000.0, 1e12}) {
        const auto held = pinch_twist(100, 0.05, 200, true, true, mass, true);
        // Micrometre holding accuracy must not disappear because an unrelated mechanism joins the cell.
        assert(held.second < 1e-6);
    }
}

// A free blank in a rotating pinch: the pad normals turn, unlike a twist about the pinch axis.
void noslip_carries_a_blank_through_a_circle(uint32_t integrator, uint32_t substeps) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = substeps;
    desc.integrator = integrator;
    desc.gravity[2] = -9.81;
    desc.noslip_iterations = 100;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    constexpr double radius = 0.2, base_z = 0.4, overlap = 0.0002;
    const auto shape = [&](double hx, double hy, double hz, bool pad) {
        double vertices[24];
        for (int corner = 0; corner < 8; ++corner) {
            vertices[3*corner] = (corner & 1) ? hx : -hx;
            vertices[3*corner+1] = (corner & 2) ? hy : -hy;
            vertices[3*corner+2] = (corner & 4) ? hz : -hz;
        }
        nksim_shape hull = 0;
        assert(nksim_shape_create_convex(world, vertices, 24, &hull) == NKSIM_OK);
        nksim_surface surface{};
        surface.struct_size = sizeof(surface);
        surface.friction_dimensions = pad ? 4 : 3;
        surface.friction[0] = pad ? 1.5 : 0.1;
        surface.friction[1] = pad ? 0.0045 : 0.0;
        surface.contact_time_constant = 0.0005;
        surface.contact_damping_ratio = 1.0;
        if (!pad) surface.contact_filter = NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT;
        assert(nksim_shape_set_surface(world, hull, &surface) == NKSIM_OK);
        return hull;
    };
    const auto left = make_body(world, make_node_xyz(scene, -0.035+overlap, 0, base_z+radius),
        NKSIM_MOTION_DYNAMIC, 0.1, shape(0.005, 0.02, 0.01, true));
    const auto right = make_body(world, make_node_xyz(scene, 0.035-overlap, 0, base_z+radius),
        NKSIM_MOTION_DYNAMIC, 0.1, shape(0.005, 0.02, 0.01, true));
    const auto ground = make_box_body(world, make_node_xyz(scene, 0, 0, base_z),
        NKSIM_MOTION_STATIC, 0, 0.001, 0.001, 0.001);
    const auto rotor = make_box_body(world, make_node_xyz(scene, 0, 0, base_z),
        NKSIM_MOTION_DYNAMIC, 1, 0.001, 0.001, 0.001);
    nksim_joint motor = 0;
    nksim_joint_desc hinge{};
    hinge.struct_size = sizeof(hinge);
    hinge.type = NKSIM_JOINT_REVOLUTE;
    hinge.body_a = ground; hinge.body_b = rotor;
    hinge.axis_a[1] = 1; hinge.lower_limit = -12; hinge.upper_limit = 12; hinge.max_force = 100;
    assert(nksim_joint_create(world, &hinge, &motor) == NKSIM_OK);
    nksim_joint slides[2]{};
    for (int side = 0; side < 2; ++side) {
        nksim_joint_desc guide{};
        guide.struct_size = sizeof(guide); guide.type = NKSIM_JOINT_PRISMATIC;
        guide.body_a = rotor; guide.body_b = side ? right : left;
        guide.anchor_a[0] = (side ? 1 : -1)*(0.035-overlap);
        guide.anchor_a[2] = radius; guide.axis_a[0] = 1;
        guide.lower_limit = -0.005; guide.upper_limit = 0.005; guide.max_force = 500;
        assert(nksim_joint_create(world, &guide, &slides[side]) == NKSIM_OK);
    }
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling); coupling.leader = slides[0]; coupling.follower = slides[1]; coupling.ratio = -1;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_body_desc blank_desc{};
    blank_desc.struct_size = sizeof(blank_desc);
    blank_desc.node = make_node_xyz(scene, 0, 0, base_z+radius);
    blank_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    blank_desc.mass = 0.2;
    blank_desc.shape = shape(0.03, 0.02, 0.015, false);
    blank_desc.collision_layer = blank_desc.collision_mask = 1;
    blank_desc.has_inertial_properties = 1;
    blank_desc.inertia_tensor[0] = 0.2*(0.04*0.04+0.03*0.03)/12;
    blank_desc.inertia_tensor[4] = 0.2*(0.06*0.06+0.03*0.03)/12;
    blank_desc.inertia_tensor[8] = 0.2*(0.06*0.06+0.04*0.04)/12;
    nksim_body blank = 0;
    assert(nksim_body_create(world, &blank_desc, &blank) == NKSIM_OK);
    nksim_joint_target close{};
    close.struct_size = sizeof(close); close.joint = slides[0]; close.mode = NKSIM_JOINT_TARGET_EFFORT;
    close.target = 482; close.max_force = 500;
    nksim_joint_target command{};
    command.struct_size = sizeof(command); command.joint = motor; command.mode = NKSIM_JOINT_TARGET_SERVO;
    command.stiffness = 10000; command.damping = 2*std::sqrt(10000*0.4*radius*radius); command.max_force = 100;
    assert(nksim_world_set_joint_targets(world, &close, 1) == NKSIM_OK);
    assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
    step_world(world, 50);
    const auto initial = body_state_of(world, blank);
    const double initial_angle = joint_state_of(world, motor).position;
    const double local_x = std::cos(initial_angle)*initial.position[0] - std::sin(initial_angle)*(initial.position[2]-base_z);
    const double local_z = std::sin(initial_angle)*initial.position[0] + std::cos(initial_angle)*(initial.position[2]-base_z);
    const double pi = std::acos(-1.0), corner_radius = std::sqrt(0.03*0.03+0.02*0.02+0.015*0.015);
    double worst_corner = 0, least_pad_force = 1e30;
    for (int tick = 0; tick < 350; ++tick) {
        // Smoothly reach 3 rad/s, carry for two seconds, then stop: 7.5 rad total.
        const double time = std::min(3.0, (tick+1)*0.01);
        if (time < 0.5) {
            command.velocity = 1.5*(1-std::cos(2*pi*time));
            command.target = 1.5*(time-std::sin(2*pi*time)/(2*pi));
        } else if (time < 2.5) {
            command.velocity = 3; command.target = 0.75+3*(time-0.5);
        } else {
            const double u = time-2.5;
            command.velocity = 1.5*(1+std::cos(2*pi*u));
            command.target = 6.75+1.5*(u+std::sin(2*pi*u)/(2*pi));
        }
        assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
        step_world(world, 1);
        const double angle = joint_state_of(world, motor).position;
        const auto part = body_state_of(world, blank);
        const double dx = part.position[0] - (local_x*std::cos(angle)+local_z*std::sin(angle));
        const double dy = part.position[1]-initial.position[1];
        const double dz = part.position[2] - (base_z-local_x*std::sin(angle)+local_z*std::cos(angle));
        const double sh = std::sin((angle-initial_angle)/2), ch = std::cos((angle-initial_angle)/2);
        const double expected[4] = {ch*initial.rotation[0]+sh*initial.rotation[2], ch*initial.rotation[1]+sh*initial.rotation[3],
            ch*initial.rotation[2]-sh*initial.rotation[0], ch*initial.rotation[3]-sh*initial.rotation[1]};
        double dot = 0;
        for (int axis=0; axis<4; ++axis) dot += part.rotation[axis]*expected[axis];
        const double turn = 2*std::acos(std::min(1.0,std::abs(dot)));
        worst_corner = std::max(worst_corner, std::sqrt(dx*dx+dy*dy+dz*dz)+corner_radius*turn);
        nksim_contact contacts[32]{}; uint32_t count = 0; double force[2]{};
        for (auto &c : contacts) c.struct_size = sizeof(c);
        assert(nksim_world_get_contacts(world, contacts, 32, &count) == NKSIM_OK);
        for (uint32_t i=0; i<count && i<32; ++i) if (contacts[i].active) for (int side=0; side<2; ++side) {
            const auto pad = side ? right : left;
            if ((contacts[i].body_a==pad && contacts[i].body_b==blank) ||
                (contacts[i].body_b==pad && contacts[i].body_a==blank)) force[side] += contact_normal_force(contacts[i]);
        }
        least_pad_force = std::min(least_pad_force,std::min(force[0],force[1]));
    }
    std::printf("circular pinch: corner drift %.9g mm, least pad force %.9g N\n",worst_corner*1000,least_pad_force);
    assert(least_pad_force > 0);
    assert(worst_corner < 0.0005); // The same 0.5 mm corner-drift budget as the tending carry.
    // A real free body must still slip under a tangential load above both pads' Coulomb capacity.
    const double before_y = body_state_of(world, blank).position[1];
    for (int tick=0; tick<10; ++tick) {
        const auto load = body_force(blank, {0, 1000, 0}, {});
        assert(nksim_world_apply_forces(world, &load, 1) == NKSIM_OK);
        step_world(world, 1);
    }
    assert(body_state_of(world, blank).position[1]-before_y > 0.01);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

namespace {

struct SplitSupportRun { double creep, normal, height; };

SplitSupportRun split_support_run(int pieces, bool stepped=false) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    auto floor_node = make_node_xyz(scene, 0, 0, 0);
    auto block_node = make_node_xyz(scene, 0, 0, 0.2);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 4;
    world_desc.gravity[2] = -9.81;
    world_desc.noslip_iterations = 100;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_surface surface{};
    surface.struct_size = sizeof(surface);
    surface.friction_dimensions = 3;
    surface.friction[0] = 1;
    surface.contact_time_constant = 0.0001;
    surface.contact_damping_ratio = 1;
    auto floor = make_box(world);
    assert(nksim_shape_set_surface(world, floor, &surface) == NKSIM_OK);
    make_body(world, floor_node, NKSIM_MOTION_STATIC, 0, floor);
    double half[] = {0.1 / pieces, 0.1, 0.1};
    nksim_shape bar = 0;
    assert(nksim_shape_create_box(world, half, &bar) == NKSIM_OK);
    assert(nksim_shape_set_surface(world, bar, &surface) == NKSIM_OK);
    nksim_shape shape = bar;
    if (pieces > 1) {
        std::vector<nksim_shape> children(pieces, bar);
        std::vector<nksim_shape_pose> poses(pieces);
        for (int i=0;i<pieces;++i) {
            poses[i].position[0] = -0.1 + (2*i+1)*half[0];
            poses[i].position[2] = stepped && (i % 2) ? 1e-6 : 0;
            poses[i].rotation[3] = 1;
        }
        assert(nksim_shape_create_compound(world, children.data(), poses.data(), pieces, &shape) == NKSIM_OK);
    }
    nksim_body_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.node = block_node;
    desc.motion_type = NKSIM_MOTION_DYNAMIC;
    desc.mass = 2;
    desc.shape = shape;
    desc.collision_layer = desc.collision_mask = 1;
    desc.has_inertial_properties = 1;
    desc.inertia_tensor[0] = desc.inertia_tensor[4] = desc.inertia_tensor[8] = 2*(0.2*0.2+0.2*0.2)/12;
    nksim_body block = 0;
    assert(nksim_body_create(world, &desc, &block) == NKSIM_OK);
    step_world(world, 50);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    double start = state.position[0];
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, nullptr, 0, &count) == NKSIM_OK);
    std::vector<nksim_contact> contacts(count);
    for(auto &c:contacts)c.struct_size=sizeof(c);
    assert(nksim_world_get_contacts(world, contacts.data(), count, &count) == NKSIM_OK);
    double normal = 0;
    for(const auto &c:contacts)if(c.active)normal+=contact_normal_force(c);
    for(int i=0;i<50;++i) {
        auto force=body_force(block,{5,0,0},{0,0,0});
        assert(nksim_world_apply_forces(world,&force,1)==NKSIM_OK);
        step_world(world,1);
    }
    assert(nksim_body_get_state(world, block, &state) == NKSIM_OK);
    SplitSupportRun result{state.position[0]-start,normal,state.position[2]};
    std::printf("Support pieces=%d contacts=%u drift=%.12g normal=%.12g height=%.12g\n",pieces,count,result.creep,result.normal,result.height);
    std::fflush(stdout);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return result;
}

} // namespace

void mesh_splits_preserve_contact_support_and_static_friction() {
    const auto whole=split_support_run(1), split=split_support_run(95);
    // A micron-height step prevents coplanar reduction. All 380 contacts must
    // survive arena growth, including their solver rows and warm start.
    const auto stepped=split_support_run(95, true);
    assert(std::abs(stepped.normal-19.62)<.05*19.62);
    assert(std::abs(stepped.creep)<1e-5);
    assert(std::abs(stepped.height-.2)<1e-5);
    for(const auto &run:{whole,split}) {
        assert(std::abs(run.creep)<1e-5);
        assert(std::abs(run.normal-2*9.81)<2*9.81*.05);
    }
    assert(std::abs(split.creep-whole.creep)<1e-5);
    assert(std::abs(split.height-whole.height)<1e-5);
}

namespace {

/**
 * A frame far from all else, with a wheel on it. The world places a kinematic frame before every step: where it already
 * stands, or somewhere else, which leaves the step nothing to reuse.
 */
enum class Marker { Stands, Moves };
struct FarFrame {
    nksim_body frame = 0;
    nksim_body_state state{};
};

FarFrame make_far_frame(nkscene_scene scene, nksim_world world) {
    FarFrame far;
    far.frame = make_box_body(world, make_node(scene, 50.0), NKSIM_MOTION_KINEMATIC, 1.0, 0.1, 0.1, 0.1);
    nksim_joint_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.type = NKSIM_JOINT_REVOLUTE;
    desc.body_a = far.frame;
    desc.body_b = make_box_body(world, make_node_xyz(scene, 50.0, 0.0, 1.0), NKSIM_MOTION_DYNAMIC, 1.0, 0.1, 0.1, 0.1);
    desc.anchor_a[2] = 1.0;
    desc.axis_a[2] = 1.0;
    nksim_joint wheel = 0;
    assert(nksim_joint_create(world, &desc, &wheel) == NKSIM_OK);
    far.state = body_state_of(world, far.frame);
    return far;
}

void place_far_frame(nksim_world world, FarFrame &far, Marker marker, int tick) {
    if (marker == Marker::Stands) return;
    far.state.position[1] = tick % 2 + 1.0;
    assert(nksim_body_drive(world, far.frame, &far.state) == NKSIM_OK);
}

/**
 * What a cluttered machine does, in the bits of its poses and contacts: a carriage slides over a bed among loose blocks,
 * carrying an off-centre rotor at spindle speed with a slow flap on it, and an arm.
 */
std::vector<std::uint64_t> cluttered_machine_trace(unsigned seed, Marker marker) {
    std::mt19937 random(seed);
    const auto between = [&](double low, double high) { return low + (high - low) * (random() / 4294967296.0); };
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = seed % 2 ? 0.0005 : 0.002;
    world_desc.physics_substeps = std::array{1u, 2u, 24u}[seed % 3];
    world_desc.integrator = std::array{NKSIM_INTEGRATOR_IMPLICIT_FAST, NKSIM_INTEGRATOR_DISCRETE,
        NKSIM_INTEGRATOR_EULER, NKSIM_INTEGRATOR_IMPLICIT_FAST}[seed / 3 % 4];
    world_desc.noslip_iterations = seed % 4 < 2 ? 20 : 0;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    // `count` boxes scattered in a box of the given half size.
    const auto cluster = [&](std::uint32_t count, double x, double y, double z) {
        std::vector<nksim_shape> pieces(count);
        std::vector<nksim_shape_pose> poses(count);
        for (std::uint32_t piece = 0; piece < count; ++piece) {
            const double half[] = {between(0.01, 0.04), between(0.01, 0.04), between(0.01, 0.04)};
            assert(nksim_shape_create_box(world, half, &pieces[piece]) == NKSIM_OK);
            const double turn = between(-1.5, 1.5);
            poses[piece] = {{between(-x, x), between(-y, y), between(-z, z)}, {0.0, 0.0, std::sin(turn), std::cos(turn)}};
        }
        nksim_shape shape = 0;
        assert(nksim_shape_create_compound(world, pieces.data(), poses.data(), count, &shape) == NKSIM_OK);
        return shape;
    };
    std::vector<nksim_body> watched;
    const auto body = [&](double x, double y, double z, uint32_t motion, double mass, nksim_shape shape) {
        const auto made = make_body(world, make_node_xyz(scene, x, y, z), motion, mass, shape);
        watched.push_back(made);
        return made;
    };
    const auto joint = [&](uint32_t type, nksim_body parent, nksim_body child, std::array<double, 3> anchor,
                           std::array<double, 3> axis) {
        nksim_joint_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.type = type;
        desc.body_a = parent;
        desc.body_b = child;
        std::copy(anchor.begin(), anchor.end(), desc.anchor_a);
        std::copy(axis.begin(), axis.end(), desc.axis_a);
        desc.armature = 0.01;
        desc.damping = 0.01;
        nksim_joint made = 0;
        assert(nksim_joint_create(world, &desc, &made) == NKSIM_OK);
        return made;
    };
    const double slab[] = {1.0, 0.5, 0.05};
    nksim_shape floor = 0;
    assert(nksim_shape_create_box(world, slab, &floor) == NKSIM_OK);
    body(0.0, 0.0, -0.05, NKSIM_MOTION_STATIC, 0.0, floor);
    const auto bed = body(0.0, 0.0, 0.3, seed % 5 == 0 ? NKSIM_MOTION_KINEMATIC : NKSIM_MOTION_STATIC, 1.0,
        cluster(12, 0.6, 0.3, 0.05));
    const auto carriage = body(-0.3, 0.0, 0.55, NKSIM_MOTION_DYNAMIC, 5.0, cluster(6, 0.1, 0.1, 0.03));
    const auto slide = joint(NKSIM_JOINT_PRISMATIC, bed, carriage, {-0.3, 0.0, 0.25}, {1.0, 0.0, 0.0});
    const bool upright = random() % 2;
    const auto rotor = body(-0.3, 0.0, 0.42, NKSIM_MOTION_DYNAMIC, 1.0, cluster(5, 0.08, 0.08, 0.03));
    const auto spin = joint(NKSIM_JOINT_REVOLUTE, carriage, rotor, {0.0, 0.0, -0.13},
        upright ? std::array{0.0, 0.0, 1.0} : std::array{0.6, 0.8, 0.0});
    const auto flap = body(-0.2, 0.0, 0.42, NKSIM_MOTION_DYNAMIC, 0.2, cluster(2, 0.03, 0.03, 0.01));
    const auto swing = joint(NKSIM_JOINT_REVOLUTE, rotor, flap, {0.1, 0.0, 0.0}, {0.0, 1.0, 0.0});
    const auto arm = body(-0.3, 0.25, 0.55, NKSIM_MOTION_DYNAMIC, 1.0, cluster(4, 0.03, 0.12, 0.03));
    const auto turn = joint(NKSIM_JOINT_REVOLUTE, carriage, arm, {0.0, 0.25, 0.0}, {1.0, 0.0, 0.0});
    for (int block = 0; block < 6; ++block)
        body(between(-0.5, 0.5), between(-0.3, 0.3), between(0.05, 0.6), NKSIM_MOTION_DYNAMIC, 0.3, cluster(3, 0.03, 0.03, 0.03));
    auto far = make_far_frame(scene, world);
    const double speed = seed % 4 == 0 ? 0.0 : between(20.0, 320.0), rate = between(1.0, 8.0);
    std::vector<std::uint64_t> trace;
    const auto keep = [&](const double *values, int count) {
        for (int index = 0; index < count; ++index) trace.push_back(std::bit_cast<std::uint64_t>(values[index]));
    };
    for (int tick = 0; tick < 240; ++tick) {
        const double time = tick * world_desc.fixed_timestep;
        const auto target = [&](nksim_joint which, uint32_t mode, double value, double force) {
            nksim_joint_target desc{};
            desc.struct_size = sizeof(desc);
            desc.joint = which;
            desc.mode = mode;
            desc.target = value;
            desc.max_force = force;
            assert(nksim_world_set_joint_targets(world, &desc, 1) == NKSIM_OK);
        };
        // The rotor stops and starts again; for a while everything only holds.
        const bool moving = tick < 90 || tick > 150;
        target(slide, NKSIM_JOINT_TARGET_POSITION, moving ? 0.3 * std::sin(rate * time) : 0.1, 2000.0);
        target(spin, NKSIM_JOINT_TARGET_VELOCITY, moving ? speed : 0.0, 40.0);
        target(swing, NKSIM_JOINT_TARGET_POSITION, 0.0, 20.0);
        target(turn, NKSIM_JOINT_TARGET_POSITION, 0.5 * std::sin(2.0 * rate * time), 50.0);
        place_far_frame(world, far, marker, tick);
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        const auto result = nksim_world_step(world, &step);
        trace.push_back(result);
        if (result != NKSIM_OK) break;
        nkscene_change_set_destroy(step.scene_changes);
        for (const auto each : watched) {
            const auto state = body_state_of(world, each);
            keep(state.position, 3);
            keep(state.rotation, 4);
            keep(state.linear_velocity, 3);
            keep(state.angular_velocity, 3);
        }
        std::array<nksim_contact, 512> contacts{};
        for (auto &contact : contacts) contact.struct_size = sizeof(contact);
        std::uint32_t count = 0;
        assert(nksim_world_get_contacts(world, contacts.data(), contacts.size(), &count) == NKSIM_OK);
        for (std::uint32_t index = 0; index < count && index < contacts.size(); ++index) {
            const auto &contact = contacts[index];
            trace.insert(trace.end(), {contact.body_a, contact.body_b, static_cast<std::uint64_t>(contact.part_a),
                static_cast<std::uint64_t>(contact.part_b), contact.active});
            keep(contact.position, 3);
            keep(contact.normal, 3);
            keep(&contact.distance, 1);
            keep(contact.force_on_body_a, 3);
        }
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return trace;
}

/** The first tick a spinning blade meets a loose peg that stood on the far side of its axis, and where the peg then flies. */
std::pair<int, std::array<double, 3>> blade_meets_peg(Marker marker) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.00025;
    world_desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const auto hub = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto blade = make_box_body(world, make_node(scene, 0.2), NKSIM_MOTION_DYNAMIC, 1.0, 0.05, 0.01, 0.01);
    const auto peg = make_box_body(world, make_node(scene, -0.2), NKSIM_MOTION_DYNAMIC, 0.1, 0.01, 0.01, 0.01);
    auto far = make_far_frame(scene, world);
    nksim_joint_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.type = NKSIM_JOINT_REVOLUTE;
    desc.body_a = hub;
    desc.body_b = blade;
    desc.anchor_b[0] = -0.2;
    desc.axis_a[2] = 1.0;
    nksim_joint spin = 0;
    assert(nksim_joint_create(world, &desc, &spin) == NKSIM_OK);
    assert(nksim_joint_set_state(world, spin, 0.0, 100.0) == NKSIM_OK);
    int met = -1;
    for (int tick = 0; tick < 200; ++tick) {
        place_far_frame(world, far, marker, tick);
        step_world(world, 1);
        nksim_contact contact{};
        contact.struct_size = sizeof(contact);
        std::uint32_t count = 0;
        nksim_world_get_contacts(world, &contact, 1, &count);
        if (met < 0 && count > 0) met = tick;
    }
    const auto state = body_state_of(world, peg);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return {met, {state.position[0], state.position[1], state.position[2]}};
}

} // namespace

// A step starts from what the last one derived, and leaves out the pairs of bodies that stay out of reach over many
// steps. Neither may change a pose, a contact or a force in its last bit.
void what_steps_reuse_changes_nothing() {
    for (unsigned seed = 0; seed < 12; ++seed)
        assert(cluttered_machine_trace(seed, Marker::Stands) == cluttered_machine_trace(seed, Marker::Moves));
    const auto reused = blade_meets_peg(Marker::Stands);
    assert(reused == blade_meets_peg(Marker::Moves));
    // Half a turn less the half widths of blade and peg, at 100 rad/s.
    assert(reused.first > 100 && reused.first < 130);
    assert(reused.second[1] < -0.01);

    // Tipping the frame of a driven arm sets the arm upright between two steps. Gravity no longer speeds it up, as it did
    // where the last step left it.
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.002;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const auto frame = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_KINEMATIC, 1.0);
    const auto arm = make_box_body(world, make_node(scene, 0.5), NKSIM_MOTION_DYNAMIC, 1.0, 0.1, 0.1, 0.1);
    nksim_joint_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.type = NKSIM_JOINT_REVOLUTE;
    desc.body_a = frame;
    desc.body_b = arm;
    desc.anchor_b[0] = -0.5;
    desc.axis_a[1] = 1.0;
    nksim_joint hinge = 0;
    assert(nksim_joint_create(world, &desc, &hinge) == NKSIM_OK);
    nksim_joint_target limp{};
    limp.struct_size = sizeof(limp);
    limp.joint = hinge;
    limp.mode = NKSIM_JOINT_TARGET_EFFORT;
    assert(nksim_world_set_joint_targets(world, &limp, 1) == NKSIM_OK);
    step_world(world, 1);
    const double falling = joint_state_of(world, hinge).velocity;
    assert(falling > 0.005);
    auto tipped = body_state_of(world, frame);
    tipped.rotation[1] = tipped.rotation[3] = std::sqrt(0.5);
    assert(nksim_body_drive(world, frame, &tipped) == NKSIM_OK);
    step_world(world, 1);
    assert(std::abs(joint_state_of(world, hinge).velocity - falling) < 1e-5);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

} // namespace mujoco_tests
