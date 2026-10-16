#include "nativekit_scene.h"
#include "nativekit_sim.h"

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>

namespace {

nkscene_transform make_transform(double x, double y, double z) {
    nkscene_transform transform{};
    transform.matrix[0] = 1.0f;
    transform.matrix[5] = 1.0f;
    transform.matrix[10] = 1.0f;
    transform.matrix[15] = 1.0f;
    transform.matrix[12] = static_cast<float>(x);
    transform.matrix[13] = static_cast<float>(y);
    transform.matrix[14] = static_cast<float>(z);
    return transform;
}

nkscene_node_id make_node_at(nkscene_scene scene, double x, double y, double z) {
    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nkscene_node_id node{};
    assert(nkscene_tx_create_node(transaction, &node) == NKS_OK);
    const auto transform = make_transform(x, y, z);
    assert(nkscene_tx_set_transform(transaction, node, &transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    return node;
}

nkscene_node_id make_node(nkscene_scene scene, double z) {
    return make_node_at(scene, 0.0, 0.0, z);
}

void offset_convex_fallback_uses_its_bounds_center() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto obstacle_node = make_node(scene, 0.0);
    const auto hit_node = make_node_at(scene, 10.0, 0.0, 2.0);
    const auto miss_node = make_node_at(scene, 0.0, 0.0, 2.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    assert(nksim_world_configure_friction_impedance(world,10) == NKSIM_ERROR_UNSUPPORTED);
    // The deterministic backend keeps every coupling ideal (a follower is set from its leaders).
    uint32_t features = 1;
    assert(nksim_world_get_features(world, &features) == NKSIM_OK && features == 0);
    assert(nksim_world_get_features(world, nullptr) == NKSIM_ERROR_INVALID_ARGUMENT);
    const double vertices[] = {9.5,-0.5,-0.5, 10.5,-0.5,-0.5,
        9.5,0.5,-0.5, 10.5,0.5,-0.5, 9.5,-0.5,0.5,
        10.5,-0.5,0.5, 9.5,0.5,0.5, 10.5,0.5,0.5};
    nksim_shape hull = 0;
    assert(nksim_shape_create_convex(world, vertices, 24, &hull) == NKSIM_OK);
    const double half[] = {0.1, 0.1, 0.1};
    nksim_shape box = 0;
    assert(nksim_shape_create_box(world, half, &box) == NKSIM_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.node = obstacle_node;
    body_desc.shape = hull;
    body_desc.motion_type = NKSIM_MOTION_STATIC;
    body_desc.collision_layer = body_desc.collision_mask = 1;
    nksim_body obstacle = 0;
    assert(nksim_body_create(world, &body_desc, &obstacle) == NKSIM_OK);
    body_desc.shape = box;
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.mass = 1.0;
    body_desc.node = hit_node;
    nksim_body hit = 0;
    assert(nksim_body_create(world, &body_desc, &hit) == NKSIM_OK);
    body_desc.node = miss_node;
    nksim_body miss = 0;
    assert(nksim_body_create(world, &body_desc, &miss) == NKSIM_OK);
    for (int tick = 0; tick < 200; ++tick) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        if (step.scene_changes) nkscene_change_set_destroy(step.scene_changes);
    }
    nksim_body_state hit_state{}, miss_state{};
    hit_state.struct_size = miss_state.struct_size = sizeof(hit_state);
    assert(nksim_body_get_state(world, hit, &hit_state) == NKSIM_OK);
    assert(nksim_body_get_state(world, miss, &miss_state) == NKSIM_OK);
    assert(hit_state.position[2] > 0.55 && hit_state.position[2] < 0.7);
    assert(miss_state.position[2] < -1.0);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

nkscene_node_id make_turned_node(nkscene_scene scene, double x, double y, double z, double yaw) {
    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nkscene_node_id node{};
    assert(nkscene_tx_create_node(transaction, &node) == NKS_OK);
    auto transform = make_transform(x, y, z);
    transform.matrix[0] = static_cast<float>(std::cos(yaw));
    transform.matrix[1] = static_cast<float>(std::sin(yaw));
    transform.matrix[4] = static_cast<float>(-std::sin(yaw));
    transform.matrix[5] = static_cast<float>(std::cos(yaw));
    assert(nkscene_tx_set_transform(transaction, node, &transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    return node;
}

// A slender bar turned 45 degrees catches what falls on it, and nothing beside it: its axis-aligned
// bounds reach far past the bar, and a box falling there must fall by.
void turned_box_contacts_reach_only_the_box() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto bar_node = make_turned_node(scene, 0.0, 0.0, 0.0, M_PI / 4);
    const auto on_node = make_node_at(scene, 0.5, 0.5, 1.0);
    const auto beside_node = make_node_at(scene, 0.6, -0.6, 1.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    const double bar_half[] = {1.0, 0.05, 0.05};
    nksim_shape bar_shape = 0;
    assert(nksim_shape_create_box(world, bar_half, &bar_shape) == NKSIM_OK);
    const double half[] = {0.1, 0.1, 0.1};
    nksim_shape box = 0;
    assert(nksim_shape_create_box(world, half, &box) == NKSIM_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.node = bar_node;
    body_desc.shape = bar_shape;
    body_desc.motion_type = NKSIM_MOTION_STATIC;
    body_desc.collision_layer = body_desc.collision_mask = 1;
    nksim_body bar = 0;
    assert(nksim_body_create(world, &body_desc, &bar) == NKSIM_OK);
    body_desc.shape = box;
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.mass = 1.0;
    body_desc.node = on_node;
    nksim_body on = 0;
    assert(nksim_body_create(world, &body_desc, &on) == NKSIM_OK);
    body_desc.node = beside_node;
    nksim_body beside = 0;
    assert(nksim_body_create(world, &body_desc, &beside) == NKSIM_OK);
    for (int tick = 0; tick < 200; ++tick) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        if (step.scene_changes) nkscene_change_set_destroy(step.scene_changes);
    }
    nksim_body_state on_state{}, beside_state{};
    on_state.struct_size = beside_state.struct_size = sizeof(on_state);
    assert(nksim_body_get_state(world, on, &on_state) == NKSIM_OK);
    assert(nksim_body_get_state(world, beside, &beside_state) == NKSIM_OK);
    // Resting on the bar's top face: its centre a box's half above the bar's.
    assert(on_state.position[2] > 0.14 && on_state.position[2] < 0.16);
    assert(std::abs(on_state.position[0] - 0.5) < 1e-6 && std::abs(on_state.position[1] - 0.5) < 1e-6);
    assert(beside_state.position[2] < -1.0);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void kinematic_tool_contacts_are_reported_without_resolving_motion() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto target_node = make_node(scene, 0.0);
    const auto tool_node = make_node(scene, 0.018);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKS_OK);
    const double target_half[] = {0.1, 0.1, 0.01};
    const double tool_half[] = {0.003, 0.003, 0.01};
    nksim_shape target_shape = 0, tool_shape = 0;
    assert(nksim_shape_create_box(world, target_half, &target_shape) == NKS_OK);
    assert(nksim_shape_create_box(world, tool_half, &tool_shape) == NKS_OK);
    nksim_body_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.node = target_node;
    desc.shape = target_shape;
    desc.motion_type = NKSIM_MOTION_STATIC;
    desc.collision_layer = desc.collision_mask = 1;
    nksim_body target = 0;
    assert(nksim_body_create(world, &desc, &target) == NKSIM_OK);
    desc.node = tool_node;
    desc.shape = tool_shape;
    desc.motion_type = NKSIM_MOTION_KINEMATIC;
    nksim_body tool = 0;
    assert(nksim_body_create(world, &desc, &tool) == NKSIM_OK);

    nksim_step_result step{};
    step.struct_size = sizeof(step);
    assert(nksim_world_step(world, &step) == NKSIM_OK);
    if (step.scene_changes) nkscene_change_set_destroy(step.scene_changes);
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, nullptr, 0, &count) == NKSIM_OK && count == 1);
    nksim_contact contact{};
    contact.struct_size = sizeof(contact);
    assert(nksim_world_get_contacts(world, &contact, 1, &count) == NKSIM_OK && count == 1);
    assert(contact.body_a == tool && contact.body_b == target && contact.active && contact.distance < 0.0);
    assert(contact.normal[2] < -0.99 && std::abs(contact.position[0]) < 0.003 &&
           std::abs(contact.position[1]) < 0.003 && std::abs(contact.position[2] - 0.009) < 1e-9);
    assert(!contact.wrench_valid);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void kinematic_tool_contacts_exclude_empty_convex_bounds() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto target_node = make_node(scene, 0.0);
    const auto outside_node = make_node_at(scene, 0.03, 0.0, 0.07);
    const auto touching_node = make_node_at(scene, 0.02, 0.0, 0.057);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    const double vertices[] = {
        -0.04, -0.05, 0.0,  0.04, -0.05, 0.0,
        -0.04,  0.05, 0.0,  0.04,  0.05, 0.0,
        -0.04, -0.05, 0.08, -0.02, -0.05, 0.08,  0.04, -0.05, 0.045,
        -0.04,  0.05, 0.08, -0.02,  0.05, 0.08,  0.04,  0.05, 0.045,
    };
    nksim_shape hull = 0, tool_shape = 0;
    assert(nksim_shape_create_convex(world, vertices, 30, &hull) == NKSIM_OK);
    const double tool_half[] = {0.002, 0.002, 0.002};
    assert(nksim_shape_create_box(world, tool_half, &tool_shape) == NKSIM_OK);
    nksim_body_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.node = target_node;
    desc.shape = hull;
    desc.motion_type = NKSIM_MOTION_STATIC;
    desc.collision_layer = desc.collision_mask = 1;
    nksim_body target = 0;
    assert(nksim_body_create(world, &desc, &target) == NKSIM_OK);
    desc.shape = tool_shape;
    desc.motion_type = NKSIM_MOTION_KINEMATIC;
    desc.node = outside_node;
    nksim_body outside = 0;
    assert(nksim_body_create(world, &desc, &outside) == NKSIM_OK);
    desc.node = touching_node;
    nksim_body touching = 0;
    assert(nksim_body_create(world, &desc, &touching) == NKSIM_OK);

    nksim_step_result step{};
    step.struct_size = sizeof(step);
    assert(nksim_world_step(world, &step) == NKSIM_OK);
    if (step.scene_changes) nkscene_change_set_destroy(step.scene_changes);
    uint32_t count = 0;
    assert(nksim_world_get_contacts(world, nullptr, 0, &count) == NKSIM_OK && count == 1);
    nksim_contact contact{};
    contact.struct_size = sizeof(contact);
    assert(nksim_world_get_contacts(world, &contact, 1, &count) == NKSIM_OK && count == 1);
    assert(contact.body_a == touching && contact.body_b == target && contact.active);
    assert(contact.body_a != outside);
    // The reported point comes from the intersecting convex hulls. The local
    // AABB contact would put it well inside the hull's empty upper-right bound.
    assert(contact.position[0] > 0.016 && contact.position[0] < 0.024);
    assert(std::abs(contact.position[1]) < 0.003);
    assert(contact.position[2] > 0.053 && contact.position[2] < 0.060);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

struct NestedNodes {
    nkscene_node_id parent{};
    nkscene_node_id child{};
};

NestedNodes make_nested_nodes(nkscene_scene scene) {
    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    NestedNodes result;
    assert(nkscene_tx_create_node(transaction, &result.parent) == NKS_OK);
    assert(nkscene_tx_create_node(transaction, &result.child) == NKS_OK);
    const auto parent_transform = make_transform(0.0, 0.0, 5.0);
    const auto child_transform = make_transform(1.0, 2.0, 3.0);
    assert(nkscene_tx_set_transform(transaction, result.parent, &parent_transform) == NKS_OK);
    assert(nkscene_tx_set_transform(transaction, result.child, &child_transform) == NKS_OK);
    assert(nkscene_tx_set_parent(transaction, result.child, result.parent) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    return result;
}

void falling_body_updates_scene_and_snapshot() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto node = make_node(scene, 10.0);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    assert(nksim_world_begin_topology_update(world) == NKSIM_OK);
    assert(nksim_world_begin_topology_update(world) == NKSIM_ERROR_INVALID_STATE);
    nksim_step_result blocked_step{};
    blocked_step.struct_size = sizeof(blocked_step);
    assert(nksim_world_step(world, &blocked_step) == NKSIM_ERROR_INVALID_STATE);
    assert(nksim_world_end_topology_update(world) == NKSIM_OK);
    assert(nksim_world_end_topology_update(world) == NKSIM_ERROR_INVALID_STATE);

    const double half_extents[] = {0.5, 0.5, 0.5};
    nksim_shape shape = 0;
    assert(nksim_shape_create_box(world, half_extents, &shape) == NKSIM_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.node = node;
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.mass = 2.0;
    body_desc.shape = shape;
    body_desc.collision_layer = 1;
    body_desc.collision_mask = 1;
    body_desc.has_inertial_properties = 1;
    body_desc.center_of_mass[0] = 0.1;
    body_desc.inertia_tensor[0] = 1.0;
    body_desc.inertia_tensor[4] = 2.0;
    body_desc.inertia_tensor[8] = 3.0;
    nksim_body body = 0;
    assert(nksim_body_create(world, &body_desc, &body) == NKSIM_OK);
    auto invalid_inertia = body_desc;
    invalid_inertia.inertia_tensor[8] = 0.0;
    nksim_body invalid_body = 0;
    assert(nksim_body_create(world, &invalid_inertia, &invalid_body) == NKSIM_ERROR_INVALID_ARGUMENT);
    auto small_robot_inertia = body_desc;
    small_robot_inertia.inertia_tensor[0] = 1e-12;
    small_robot_inertia.inertia_tensor[4] = 2e-12;
    small_robot_inertia.inertia_tensor[8] = 3e-12;
    nksim_body small_inertia_body = 0;
    assert(nksim_body_create(world, &small_robot_inertia, &small_inertia_body) == NKSIM_OK);
    nksim_body_destroy(world, small_inertia_body);

    nksim_body_force force{};
    force.struct_size = sizeof(force);
    force.body = body;
    force.force[0] = 2.0;
    assert(nksim_world_apply_forces(world, &force, 1) == NKSIM_OK);

    for (int index = 0; index < 100; ++index) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        assert(step.step_index == static_cast<uint64_t>(index + 1));
        assert(std::abs(step.simulation_time - (index + 1) * 0.01) < 1e-12);
        assert(step.physics_substeps == 2);
        assert(step.scene_changes != 0);
        uint64_t revision = 0;
        assert(nkscene_change_set_get_revision(step.scene_changes, &revision) == NKS_OK);
        assert(revision >= 2);
        nkscene_change_set_destroy(step.scene_changes);
    }

    nksim_clock clock{};
    clock.struct_size = sizeof(clock);
    assert(nksim_world_get_clock(world, &clock) == NKSIM_OK);
    assert(clock.step_index == 100);
    assert(std::abs(clock.time - 1.0) < 1e-12);
    // Topology can be batched after stepping too (a session tears its bodies down this way).
    assert(nksim_world_begin_topology_update(world) == NKSIM_OK);
    assert(nksim_world_end_topology_update(world) == NKSIM_OK);

    nksim_body_state body_state{};
    body_state.struct_size = sizeof(body_state);
    assert(nksim_body_get_state(world, body, &body_state) == NKSIM_OK);
    assert(body_state.position[2] < 10.0);
    assert(body_state.linear_velocity[2] < 0.0);

    nkscene_snapshot scene_snapshot = 0;
    assert(nkscene_scene_snapshot(scene, &scene_snapshot) == NKS_OK);
    nkscene_snapshot_node node_state{};
    node_state.struct_size = sizeof(node_state);
    assert(nkscene_snapshot_get_node(scene_snapshot, 0, &node_state) == NKS_OK);
    assert(std::abs(node_state.world_transform.matrix[14] - body_state.position[2]) < 1e-5);
    nkscene_snapshot_destroy(scene_snapshot);

    nksim_snapshot snapshot = 0;
    assert(nksim_world_snapshot(world, &snapshot) == NKSIM_OK);
    uint64_t body_count = 0;
    assert(nksim_snapshot_get_body_count(snapshot, &body_count) == NKSIM_OK);
    assert(body_count == 1);
    nksim_snapshot_body_page page{};
    page.struct_size = sizeof(page);
    assert(nksim_snapshot_get_body_page(snapshot, 0, &page) == NKSIM_OK);
    assert(page.count == 1);
    assert(page.bodies[0].body == body);
    nksim_snapshot_destroy(snapshot);

    nksim_body_destroy(world, body);
    nksim_shape_destroy(world, shape);
    nksim_world_destroy(world);
    assert(nkscene_scene_snapshot(scene, &scene_snapshot) == NKS_OK);
    nkscene_snapshot_destroy(scene_snapshot);
    nkscene_scene_destroy(scene);
}

void nested_dynamic_body_updates_local_transform() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto nodes = make_nested_nodes(scene);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.1;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -10.0;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);

    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.node = nodes.child;
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.mass = 1.0;
    nksim_body body = 0;
    assert(nksim_body_create(world, &body_desc, &body) == NKSIM_OK);

    nksim_step_result step{};
    step.struct_size = sizeof(step);
    assert(nksim_world_step(world, &step) == NKSIM_OK);
    nkscene_change_set_destroy(step.scene_changes);

    nksim_body_state body_state{};
    body_state.struct_size = sizeof(body_state);
    assert(nksim_body_get_state(world, body, &body_state) == NKSIM_OK);
    assert(std::abs(body_state.position[2] - 7.9) < 1e-12);

    nkscene_snapshot snapshot = 0;
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK);
    uint64_t count = 0;
    assert(nkscene_snapshot_get_node_count(snapshot, &count) == NKS_OK);
    nkscene_snapshot_node parent_state{};
    nkscene_snapshot_node child_state{};
    parent_state.struct_size = sizeof(parent_state);
    child_state.struct_size = sizeof(child_state);
    for (uint64_t index = 0; index < count; ++index) {
        nkscene_snapshot_node state{};
        state.struct_size = sizeof(state);
        assert(nkscene_snapshot_get_node(snapshot, index, &state) == NKS_OK);
        if (state.node.value == nodes.parent.value)
            parent_state = state;
        if (state.node.value == nodes.child.value)
            child_state = state;
    }
    assert(std::abs(parent_state.world_transform.matrix[14] - 5.0f) < 1e-5f);
    assert(std::abs(child_state.world_transform.matrix[14] - 7.9f) < 1e-5f);
    assert(std::abs(child_state.local_transform.matrix[12] - 1.0f) < 1e-5f);
    assert(std::abs(child_state.local_transform.matrix[13] - 2.0f) < 1e-5f);
    assert(std::abs(child_state.local_transform.matrix[14] - 2.9f) < 1e-5f);
    nkscene_snapshot_destroy(snapshot);

    nksim_body_destroy(world, body);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

struct ReplayResult {
    std::array<double, 3> position{};
    std::array<double, 3> velocity{};
    std::array<float, 16> scene_transform{};
    std::uint64_t step_index = 0;
    double time = 0.0;
};

ReplayResult run_replay() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto node = make_node(scene, 10.0);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[0] = 1.5;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);

    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.node = node;
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.mass = 2.0;
    nksim_body body = 0;
    assert(nksim_body_create(world, &body_desc, &body) == NKSIM_OK);
    for (int index = 0; index < 200; ++index) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        nkscene_change_set_destroy(step.scene_changes);
    }

    ReplayResult result;
    nksim_body_state body_state{};
    body_state.struct_size = sizeof(body_state);
    assert(nksim_body_get_state(world, body, &body_state) == NKSIM_OK);
    std::copy(std::begin(body_state.position), std::end(body_state.position), result.position.begin());
    std::copy(std::begin(body_state.linear_velocity), std::end(body_state.linear_velocity),
              result.velocity.begin());
    nksim_clock clock{};
    clock.struct_size = sizeof(clock);
    assert(nksim_world_get_clock(world, &clock) == NKSIM_OK);
    result.step_index = clock.step_index;
    result.time = clock.time;

    nkscene_snapshot snapshot = 0;
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK);
    nkscene_snapshot_node state{};
    state.struct_size = sizeof(state);
    assert(nkscene_snapshot_get_node(snapshot, 0, &state) == NKS_OK);
    std::copy(std::begin(state.world_transform.matrix), std::end(state.world_transform.matrix),
              result.scene_transform.begin());
    nkscene_snapshot_destroy(snapshot);

    nksim_body_destroy(world, body);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return result;
}

void repeated_replays_are_identical() {
    const auto first = run_replay();
    const auto second = run_replay();
    assert(first.position == second.position);
    assert(first.velocity == second.velocity);
    assert(first.scene_transform == second.scene_transform);
    assert(first.step_index == second.step_index);
    assert(first.time == second.time);
}

void batched_joint_targets_are_accepted() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto first = make_node(scene, 0.0);
    const auto second = make_node(scene, 1.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);

    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.motion_type = NKSIM_MOTION_KINEMATIC;
    body_desc.mass = 1.0;
    body_desc.node = first;
    nksim_body body_a = 0;
    assert(nksim_body_create(world, &body_desc, &body_a) == NKSIM_OK);
    body_desc.node = second;
    nksim_body body_b = 0;
    assert(nksim_body_create(world, &body_desc, &body_b) == NKSIM_OK);

    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_REVOLUTE;
    joint_desc.body_a = body_a;
    joint_desc.body_b = body_b;
    joint_desc.axis_a[2] = 1.0;
    joint_desc.max_force = 10.0;
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);

    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = joint;
    target.mode = NKSIM_JOINT_TARGET_POSITION;
    target.target = 0.5;
    target.max_force = 10.0;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
    nksim_step_result step{};
    step.struct_size = sizeof(step);
    assert(nksim_world_step(world, &step) == NKSIM_OK);
    nkscene_change_set_destroy(step.scene_changes);
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
    assert(std::abs(state.position - 0.5) < 1e-12);

    nksim_joint_destroy(world, joint);
    nksim_body_destroy(world, body_a);
    nksim_body_destroy(world, body_b);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void joint_child_bodies_follow_their_joint_in_default_backend() {
    // F4: the default (test) backend used to track joint positions as
    // numbers only; a joint-connected DYNAMIC body never moved with its
    // joint and instead free-fell under gravity like an unconnected body.
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto base_node = make_node(scene, 0.0);
    const auto arm_node = make_node(scene, 1.0);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);

    nksim_body_desc base_desc{};
    base_desc.struct_size = sizeof(base_desc);
    base_desc.node = base_node;
    base_desc.motion_type = NKSIM_MOTION_STATIC;
    nksim_body base = 0;
    assert(nksim_body_create(world, &base_desc, &base) == NKSIM_OK);

    nksim_body_desc arm_desc{};
    arm_desc.struct_size = sizeof(arm_desc);
    arm_desc.node = arm_node;
    arm_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    arm_desc.mass = 1.0;
    nksim_body arm = 0;
    assert(nksim_body_create(world, &arm_desc, &arm) == NKSIM_OK);

    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_REVOLUTE;
    joint_desc.body_a = base;
    joint_desc.body_b = arm;
    joint_desc.axis_a[2] = 1.0;
    joint_desc.anchor_b[0] = -1.0; // Pivot at the base's origin; the arm's rest pose is 1m out.
    joint_desc.max_force = 1000.0;
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);

    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = joint;
    target.mode = NKSIM_JOINT_TARGET_POSITION;
    target.target = 1.5707963267948966; // pi/2
    target.max_force = 1000.0;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);

    for (int index = 0; index < 5; ++index) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        nkscene_change_set_destroy(step.scene_changes);
    }

    nksim_joint_state joint_state{};
    joint_state.struct_size = sizeof(joint_state);
    assert(nksim_joint_get_state(world, joint, &joint_state) == NKSIM_OK);
    nksim_body_state arm_state{};
    arm_state.struct_size = sizeof(arm_state);
    assert(nksim_body_get_state(world, arm, &arm_state) == NKSIM_OK);
    // The arm swings with the joint, from the base's pivot, and does not
    // free-fall independently under gravity.
    assert(std::abs(arm_state.position[0] - std::cos(joint_state.position)) < 1e-6);
    assert(std::abs(arm_state.position[1] - std::sin(joint_state.position)) < 1e-6);
    assert(std::abs(arm_state.position[2]) < 1e-9);

    // Teleporting the (static) root carries the arm along with it.
    nksim_body_state base_state{};
    base_state.struct_size = sizeof(base_state);
    assert(nksim_body_get_state(world, base, &base_state) == NKSIM_OK);
    base_state.position[0] = 5.0;
    base_state.position[1] = 2.0;
    assert(nksim_body_set_state(world, base, &base_state) == NKSIM_OK);
    assert(nksim_body_get_state(world, arm, &arm_state) == NKSIM_OK);
    assert(std::abs(arm_state.position[0] - (5.0 + std::cos(joint_state.position))) < 1e-6);
    assert(std::abs(arm_state.position[1] - (2.0 + std::sin(joint_state.position))) < 1e-6);

    nksim_joint_destroy(world, joint);
    nksim_body_destroy(world, arm);
    nksim_body_destroy(world, base);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void set_node_pose(nkscene_scene scene, nkscene_node_id node, double x, double y,
                   double yaw) {
    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    auto transform = make_transform(x, y, 0.0);
    transform.matrix[0] = static_cast<float>(std::cos(yaw));
    transform.matrix[1] = static_cast<float>(std::sin(yaw));
    transform.matrix[4] = static_cast<float>(-std::sin(yaw));
    transform.matrix[5] = static_cast<float>(std::cos(yaw));
    assert(nkscene_tx_set_transform(transaction, node, &transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
}

nksim_body_state step_and_read(nksim_world world, nksim_body body) {
    nksim_step_result step{};
    step.struct_size = sizeof(step);
    assert(nksim_world_step(world, &step) == NKSIM_OK);
    nkscene_change_set_destroy(step.scene_changes);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, body, &state) == NKSIM_OK);
    return state;
}

bool near(double actual, double expected, double tolerance) {
    return std::abs(actual - expected) <= tolerance;
}

void kinematic_body_velocity_follows_node_motion() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto node = make_node(scene, 0.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.motion_type = NKSIM_MOTION_KINEMATIC;
    body_desc.mass = 1.0;
    body_desc.node = node;
    nksim_body body = 0;
    assert(nksim_body_create(world, &body_desc, &body) == NKSIM_OK);
    constexpr double tolerance = 1e-4;

    // The first tick has no motion history, so the body starts at rest.
    set_node_pose(scene, node, 1.0, 0.0, 0.0);
    auto state = step_and_read(world, body);
    assert(near(state.position[0], 1.0, 1e-6));
    for (int axis = 0; axis < 3; ++axis)
        assert(state.linear_velocity[axis] == 0.0 && state.angular_velocity[axis] == 0.0);

    // Continuous node motion is the body's twist over the tick; gravity does
    // not act on kinematic bodies.
    set_node_pose(scene, node, 1.05, 0.02, 0.03);
    state = step_and_read(world, body);
    assert(near(state.position[0], 1.05, 1e-6) && near(state.position[1], 0.02, 1e-6));
    assert(near(state.position[2], 0.0, 1e-12));
    assert(near(state.linear_velocity[0], 5.0, tolerance));
    assert(near(state.linear_velocity[1], 2.0, tolerance));
    assert(near(state.linear_velocity[2], 0.0, tolerance));
    assert(near(state.angular_velocity[0], 0.0, tolerance));
    assert(near(state.angular_velocity[1], 0.0, tolerance));
    assert(near(state.angular_velocity[2], 3.0, tolerance));
    nksim_snapshot snapshot = 0;
    assert(nksim_world_snapshot(world, &snapshot) == NKSIM_OK);
    nksim_body_state published{};
    published.struct_size = sizeof(published);
    assert(nksim_snapshot_get_body(snapshot, 0, &published) == NKSIM_OK);
    assert(published.linear_velocity[0] == state.linear_velocity[0] &&
           published.angular_velocity[2] == state.angular_velocity[2]);
    nksim_snapshot_destroy(snapshot);

    // Holding still is at rest again.
    state = step_and_read(world, body);
    for (int axis = 0; axis < 3; ++axis)
        assert(near(state.linear_velocity[axis], 0.0, tolerance) &&
               near(state.angular_velocity[axis], 0.0, tolerance));

    // Angular velocity takes the short way across the +/-pi yaw seam.
    set_node_pose(scene, node, 1.05, 0.02, 3.1);
    (void)step_and_read(world, body);
    set_node_pose(scene, node, 1.05, 0.02, -3.1);
    state = step_and_read(world, body);
    const double seam_rate = (2.0 * 3.141592653589793 - 6.2) / 0.01;
    assert(near(state.angular_velocity[2], seam_rate, 1e-2));

    // An explicit state write is a teleport: the next tick carries the written
    // twist instead of reading the jump as a velocity, then motion resumes.
    set_node_pose(scene, node, 10.0, 0.0, 0.0);
    nksim_body_state teleport = state;
    teleport.position[0] = 10.0;
    teleport.position[1] = 0.0;
    teleport.rotation[0] = teleport.rotation[1] = teleport.rotation[2] = 0.0;
    teleport.rotation[3] = 1.0;
    teleport.linear_velocity[0] = 1.0;
    teleport.linear_velocity[1] = teleport.linear_velocity[2] = 0.0;
    teleport.angular_velocity[0] = teleport.angular_velocity[1] = 0.0;
    teleport.angular_velocity[2] = 0.0;
    assert(nksim_body_set_state(world, body, &teleport) == NKSIM_OK);
    state = step_and_read(world, body);
    assert(near(state.position[0], 10.0, 1e-6));
    assert(state.linear_velocity[0] == 1.0 && state.linear_velocity[1] == 0.0);
    assert(state.angular_velocity[2] == 0.0);
    set_node_pose(scene, node, 10.01, 0.0, 0.0);
    state = step_and_read(world, body);
    assert(near(state.linear_velocity[0], 1.0, 1e-3));

    // Resets are discontinuities too: the body comes back to rest at its node.
    set_node_pose(scene, node, 2.0, 0.0, 0.0);
    assert(nksim_world_reset(world) == NKSIM_OK);
    state = step_and_read(world, body);
    assert(near(state.position[0], 2.0, 1e-6));
    for (int axis = 0; axis < 3; ++axis)
        assert(state.linear_velocity[axis] == 0.0 && state.angular_velocity[axis] == 0.0);
    set_node_pose(scene, node, 3.0, 0.0, 0.0);
    assert(nksim_body_reset(world, body) == NKSIM_OK);
    state = step_and_read(world, body);
    assert(near(state.position[0], 3.0, 1e-6) && state.linear_velocity[0] == 0.0);

    nksim_body_destroy(world, body);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// Scene nodes are single precision: 1000 m from the origin one ulp is about
// 6e-5 m, so differencing node poses at 100 Hz carries ~6e-3 m/s velocity
// noise. A drive supplies the pose and twist exactly in double precision.
void driven_kinematic_body_is_exact_far_from_origin() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto node = make_node(scene, 0.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.motion_type = NKSIM_MOTION_KINEMATIC;
    body_desc.mass = 1.0;
    body_desc.node = node;
    nksim_body body = 0;
    assert(nksim_body_create(world, &body_desc, &body) == NKSIM_OK);

    const double dt = world_desc.fixed_timestep;
    const double origin[2] = {1000.0, -1000.0};
    const double velocity[2] = {1.3, 0.7};
    const double yaw_rate = 0.4;
    set_node_pose(scene, node, origin[0], origin[1], 0.0);
    auto state = step_and_read(world, body);

    double previous_velocity[3] = {0.0, 0.0, 0.0};
    double previous_angular = 0.0;
    for (int tick = 1; tick <= 300; ++tick) {
        const double time = tick * dt;
        nksim_body_state drive = state;
        drive.position[0] = origin[0] + velocity[0] * time;
        drive.position[1] = origin[1] + velocity[1] * time;
        drive.position[2] = 0.0;
        drive.rotation[0] = drive.rotation[1] = 0.0;
        drive.rotation[2] = std::sin(0.5 * yaw_rate * time);
        drive.rotation[3] = std::cos(0.5 * yaw_rate * time);
        drive.linear_velocity[0] = velocity[0];
        drive.linear_velocity[1] = velocity[1];
        drive.linear_velocity[2] = 0.0;
        drive.angular_velocity[0] = drive.angular_velocity[1] = 0.0;
        drive.angular_velocity[2] = yaw_rate;
        set_node_pose(scene, node, drive.position[0], drive.position[1], yaw_rate * time);
        assert(nksim_body_drive(world, body, &drive) == NKSIM_OK);
        state = step_and_read(world, body);
        for (int axis = 0; axis < 3; ++axis)
            assert(near(state.position[axis], drive.position[axis], 1e-9));
        for (int axis = 0; axis < 4; ++axis)
            assert(near(state.rotation[axis], drive.rotation[axis], 1e-12));
        for (int axis = 0; axis < 3; ++axis)
            assert(state.linear_velocity[axis] == drive.linear_velocity[axis] &&
                   state.angular_velocity[axis] == drive.angular_velocity[axis]);
        if (tick > 1) {
            // Constant twist: zero acceleration (gravity does not act on a
            // kinematic body), well inside 1e-6.
            for (int axis = 0; axis < 3; ++axis)
                assert(near((state.linear_velocity[axis] - previous_velocity[axis]) / dt, 0.0,
                            1e-6));
            assert(near((state.angular_velocity[2] - previous_angular) / dt, 0.0, 1e-6));
        }
        std::copy(std::begin(state.linear_velocity), std::end(state.linear_velocity),
                  previous_velocity);
        previous_angular = state.angular_velocity[2];
    }

    // With no further drive and the node left where the drive put it, the
    // body holds the exact driven pose at rest rather than snapping to the
    // rounded node or reading the rounding as a velocity.
    const auto held = state;
    state = step_and_read(world, body);
    for (int axis = 0; axis < 3; ++axis) {
        assert(state.position[axis] == held.position[axis]);
        assert(state.linear_velocity[axis] == 0.0 && state.angular_velocity[axis] == 0.0);
    }

    // Without a drive, node motion is differenced against the previous node
    // pose (not the double-precision driven pose), within float resolution.
    set_node_pose(scene, node, held.position[0] + 0.05, held.position[1], yaw_rate * 3.0);
    state = step_and_read(world, body);
    assert(near(state.linear_velocity[0], 5.0, 1e-2));
    assert(near(state.linear_velocity[1], 0.0, 1e-2));

    // A state write after a drive is a teleport and cancels the drive.
    nksim_body_state drive = state;
    drive.position[0] += 1.0;
    drive.linear_velocity[0] = 100.0;
    assert(nksim_body_drive(world, body, &drive) == NKSIM_OK);
    nksim_body_state teleport = state;
    teleport.linear_velocity[0] = 0.25;
    assert(nksim_body_set_state(world, body, &teleport) == NKSIM_OK);
    state = step_and_read(world, body);
    assert(state.linear_velocity[0] == 0.25);

    // Only kinematic bodies can be driven.
    const auto dynamic_node = make_node(scene, 5.0);
    nksim_body_desc dynamic_desc = body_desc;
    dynamic_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    dynamic_desc.node = dynamic_node;
    nksim_body dynamic = 0;
    assert(nksim_body_create(world, &dynamic_desc, &dynamic) == NKSIM_OK);
    nksim_body_state dynamic_state{};
    dynamic_state.struct_size = sizeof(dynamic_state);
    assert(nksim_body_get_state(world, dynamic, &dynamic_state) == NKSIM_OK);
    assert(nksim_body_drive(world, dynamic, &dynamic_state) == NKSIM_ERROR_INVALID_STATE);
    drive.linear_velocity[0] = std::nan("");
    assert(nksim_body_drive(world, body, &drive) == NKSIM_ERROR_INVALID_ARGUMENT);

    nksim_body_destroy(world, dynamic);
    nksim_body_destroy(world, body);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// A kinematic root has no degrees of freedom in the backend, so the links
// articulated beneath it move relative to it; the World adds the root's twist
// so their reported world velocity includes the base's motion.
void kinematic_root_twist_carries_to_its_links() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto base_node = make_node(scene, 0.0);
    const auto arm_node = make_node(scene, 0.0);
    set_node_pose(scene, arm_node, 1.0, 0.0, 0.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    body_desc.motion_type = NKSIM_MOTION_KINEMATIC;
    body_desc.mass = 1.0;
    body_desc.node = base_node;
    nksim_body base = 0;
    assert(nksim_body_create(world, &body_desc, &base) == NKSIM_OK);
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.node = arm_node;
    nksim_body arm = 0;
    assert(nksim_body_create(world, &body_desc, &arm) == NKSIM_OK);
    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_REVOLUTE;
    joint_desc.body_a = base;
    joint_desc.body_b = arm;
    joint_desc.axis_a[2] = 1.0;
    joint_desc.anchor_b[0] = -1.0; // Pivot at the base origin.
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);
    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = joint;
    target.mode = NKSIM_JOINT_TARGET_VELOCITY;
    target.target = 0.5;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);

    const double dt = world_desc.fixed_timestep, speed = 2.0, yaw_rate = 0.3;
    auto base_state = step_and_read(world, base);
    for (int tick = 1; tick <= 20; ++tick) {
        const double time = tick * dt;
        auto drive = base_state;
        drive.position[0] = speed * time;
        drive.rotation[2] = std::sin(0.5 * yaw_rate * time);
        drive.rotation[3] = std::cos(0.5 * yaw_rate * time);
        drive.linear_velocity[0] = speed;
        drive.angular_velocity[2] = yaw_rate;
        set_node_pose(scene, base_node, drive.position[0], 0.0, yaw_rate * time);
        assert(nksim_body_drive(world, base, &drive) == NKSIM_OK);
        base_state = step_and_read(world, base);
        nksim_body_state arm_state{};
        arm_state.struct_size = sizeof(arm_state);
        assert(nksim_body_get_state(world, arm, &arm_state) == NKSIM_OK);
        assert(near(arm_state.angular_velocity[2], yaw_rate + 0.5, 1e-9));
        // v = v_base + (w_base + w_hinge) x r, r the arm's offset from the
        // pivot; the relative part is a chord over the tick.
        const double r[2] = {arm_state.position[0] - base_state.position[0],
                             arm_state.position[1] - base_state.position[1]};
        assert(near(r[0] * r[0] + r[1] * r[1], 1.0, 1e-9));
        assert(near(arm_state.linear_velocity[0], speed - (yaw_rate + 0.5) * r[1], 1e-2));
        assert(near(arm_state.linear_velocity[1], (yaw_rate + 0.5) * r[0], 1e-2));
    }

    nksim_joint_destroy(world, joint);
    nksim_body_destroy(world, arm);
    nksim_body_destroy(world, base);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

} // namespace

void a_follower_with_two_leaders_is_the_sum_of_its_terms() {
    // A CoreXY motor follows both axes: follower = 2 a - 3 b + 0.1 + 0.05.
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_body_desc base_desc{};
    base_desc.struct_size = sizeof(base_desc);
    base_desc.node = make_node(scene, 0.0);
    base_desc.motion_type = NKSIM_MOTION_STATIC;
    nksim_body base = 0;
    assert(nksim_body_create(world, &base_desc, &base) == NKSIM_OK);
    nksim_joint joints[3] = {};
    for (auto &joint : joints) {
        nksim_body_desc body_desc{};
        body_desc.struct_size = sizeof(body_desc);
        body_desc.node = make_node(scene, 0.0);
        body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
        body_desc.mass = 1.0;
        nksim_body body = 0;
        assert(nksim_body_create(world, &body_desc, &body) == NKSIM_OK);
        nksim_joint_desc joint_desc{};
        joint_desc.struct_size = sizeof(joint_desc);
        joint_desc.type = NKSIM_JOINT_PRISMATIC;
        joint_desc.body_a = base;
        joint_desc.body_b = body;
        joint_desc.axis_a[0] = 1.0;
        joint_desc.lower_limit = -10.0;
        joint_desc.upper_limit = 10.0;
        joint_desc.max_force = 1000.0;
        assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);
    }
    nksim_joint_coupling_desc term{};
    term.struct_size = sizeof(term);
    term.follower = joints[2];
    term.leader = joints[0];
    term.ratio = 2.0;
    term.offset = 0.1;
    assert(nksim_joint_couple(world, &term) == NKSIM_OK);
    // The same leader twice, and a cycle through the sum, are refused.
    assert(nksim_joint_couple(world, &term) == NKSIM_ERROR_INVALID_ARGUMENT);
    nksim_joint_coupling_desc cycle{};
    cycle.struct_size = sizeof(cycle);
    cycle.follower = joints[0];
    cycle.leader = joints[2];
    cycle.ratio = 1.0;
    assert(nksim_joint_couple(world, &cycle) == NKSIM_ERROR_INVALID_ARGUMENT);
    term.leader = joints[1];
    term.ratio = -3.0;
    term.offset = 0.05;
    assert(nksim_joint_couple(world, &term) == NKSIM_OK);
    nksim_joint_target targets[2]{};
    for (int index = 0; index < 2; ++index) {
        targets[index].struct_size = sizeof(targets[index]);
        targets[index].joint = joints[index];
        targets[index].mode = NKSIM_JOINT_TARGET_POSITION;
        targets[index].target = index == 0 ? 0.4 : -0.2;
        targets[index].max_force = 1000.0;
    }
    assert(nksim_world_set_joint_targets(world, targets, 2) == NKSIM_OK);
    for (int index = 0; index < 20; ++index) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        nkscene_change_set_destroy(step.scene_changes);
    }
    nksim_joint_state state[3]{};
    for (int index = 0; index < 3; ++index) {
        state[index].struct_size = sizeof(state[index]);
        assert(nksim_joint_get_state(world, joints[index], &state[index]) == NKSIM_OK);
    }
    assert(std::abs(state[0].position) > 0.05 && std::abs(state[1].position) > 0.02);
    assert(std::abs(state[2].position - (2.0 * state[0].position - 3.0 * state[1].position + 0.15)) < 1e-9);
    assert(std::abs(state[2].velocity - (2.0 * state[0].velocity - 3.0 * state[1].velocity)) < 1e-9);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

int main() {
    offset_convex_fallback_uses_its_bounds_center();
    turned_box_contacts_reach_only_the_box();
    kinematic_tool_contacts_are_reported_without_resolving_motion();
    kinematic_tool_contacts_exclude_empty_convex_bounds();
    falling_body_updates_scene_and_snapshot();
    nested_dynamic_body_updates_local_transform();
    repeated_replays_are_identical();
    batched_joint_targets_are_accepted();
    joint_child_bodies_follow_their_joint_in_default_backend();
    kinematic_body_velocity_follows_node_motion();
    driven_kinematic_body_is_exact_far_from_origin();
    kinematic_root_twist_carries_to_its_links();
    a_follower_with_two_leaders_is_the_sum_of_its_terms();
    return 0;
}
