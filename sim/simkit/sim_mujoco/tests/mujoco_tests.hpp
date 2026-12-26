#pragma once

#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"

#include <array>
#include <bit>
#include <cassert>
#include <cstdint>
#include <vector>

namespace mujoco_tests {

// Fixtures shared by the files of nativekit_sim_mujoco_tests, and the tests its main() runs.

inline nkscene_node_id make_node_xyz(nkscene_scene scene, double x, double y, double z) {
    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nkscene_node_id node{};
    assert(nkscene_tx_create_node(transaction, &node) == NKS_OK);
    nkscene_transform transform{};
    transform.matrix[0] = 1.0f;
    transform.matrix[5] = 1.0f;
    transform.matrix[10] = 1.0f;
    transform.matrix[12] = static_cast<float>(x);
    transform.matrix[13] = static_cast<float>(y);
    transform.matrix[14] = static_cast<float>(z);
    transform.matrix[15] = 1.0f;
    assert(nkscene_tx_set_transform(transaction, node, &transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    return node;
}

inline nkscene_node_id make_node(nkscene_scene scene, double x) {
    return make_node_xyz(scene, x, 0.0, 0.0);
}

inline nksim_shape make_box(nksim_world world) {
    const double half_extents[] = {0.1, 0.1, 0.1};
    nksim_shape shape = 0;
    assert(nksim_shape_create_box(world, half_extents, &shape) == NKSIM_OK);
    return shape;
}

inline nksim_body make_body(nksim_world world, nkscene_node_id node,
                    uint32_t motion_type, double mass, nksim_shape shape = 0, uint64_t rest_contact_group = 0) {
    nksim_body_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.node = node;
    desc.motion_type = motion_type;
    desc.mass = mass;
    desc.shape = shape;
    desc.rest_contact_group = rest_contact_group;
    desc.collision_layer = 1;
    desc.collision_mask = 1;
    nksim_body body = 0;
    assert(nksim_body_create(world, &desc, &body) == NKSIM_OK);
    return body;
}

inline void step_world(nksim_world world, int count) {
    for (int index = 0; index < count; ++index) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        assert(nksim_world_step(world, &step) == NKSIM_OK);
        nkscene_change_set_destroy(step.scene_changes);
    }
}

inline std::vector<std::uint64_t> run_deterministic_fall(uint32_t fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto node = make_node(scene, 0.0);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.fidelity = fidelity;
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    const auto shape = make_box(world);
    const auto floor = make_body(world, make_node_xyz(scene, 0.0, 0.0, -1.0),
        NKSIM_MOTION_STATIC, 0.0, shape);
    const auto body = make_body(world, node, NKSIM_MOTION_DYNAMIC, 1.0, shape);
    std::vector<std::uint64_t> trace;
    for (int tick = 0; tick < 100; ++tick) {
        step_world(world, 1);
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_body_get_state(world, body, &state) == NKSIM_OK);
        for (int axis = 0; axis < 3; ++axis) {
            trace.push_back(std::bit_cast<std::uint64_t>(state.position[axis]));
            trace.push_back(std::bit_cast<std::uint64_t>(state.linear_velocity[axis]));
            trace.push_back(std::bit_cast<std::uint64_t>(state.angular_velocity[axis]));
        }
        for (const auto value : state.rotation) trace.push_back(std::bit_cast<std::uint64_t>(value));
    }
    nksim_body_destroy(world, body);
    nksim_body_destroy(world, floor);
    nksim_shape_destroy(world, shape);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return trace;
}

inline nksim_body make_box_body(nksim_world world, nkscene_node_id node, uint32_t motion_type,
                         double mass, double hx, double hy, double hz) {
    const double half_extents[] = {hx, hy, hz};
    nksim_shape shape = 0;
    assert(nksim_shape_create_box(world, half_extents, &shape) == NKSIM_OK);
    return make_body(world, node, motion_type, mass, shape);
}

inline nksim_joint_state joint_state_of(nksim_world world, nksim_joint joint) {
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
    return state;
}

inline nksim_body_state body_state_of(nksim_world world, nksim_body body) {
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world, body, &state) == NKSIM_OK);
    return state;
}

inline nksim_body_force body_force(nksim_body body, std::array<double, 3> force,
                            std::array<double, 3> torque) {
    nksim_body_force value{};
    value.struct_size = sizeof(value);
    value.body = body;
    for (int axis = 0; axis < 3; ++axis) {
        value.force[axis] = force[axis];
        value.torque[axis] = torque[axis];
    }
    return value;
}

// A 1 kg arm, centre 0.5 m from a hinge about Y, in a MuJoCo world. Gravity
// loads the hinge with 4.905 N m at the horizontal pose.
struct ArmRig {
    nkscene_scene scene = 0;
    nksim_world world = 0;
    nksim_body base = 0, arm = 0;
    nksim_shape shape = 0;
    nksim_joint joint = 0;
};

inline ArmRig make_arm_rig(double armature, double damping, double friction_loss,
                   double limit_time_constant = 0.0, uint32_t fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT) {
    ArmRig rig;
    assert(nkscene_scene_create(&rig.scene) == NKS_OK);
    const auto base_node = make_node(rig.scene, 0.0);
    const auto arm_node = make_node(rig.scene, 0.5);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = rig.scene;
    world_desc.fidelity = fidelity;
    world_desc.fixed_timestep = 0.002;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    assert(nksim_mujoco_world_create(&world_desc, &rig.world) == NKSIM_OK);
    rig.base = make_body(rig.world, base_node, NKSIM_MOTION_STATIC, 0.0);
    rig.shape = make_box(rig.world);
    rig.arm = make_body(rig.world, arm_node, NKSIM_MOTION_DYNAMIC, 1.0, rig.shape);
    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_REVOLUTE;
    joint_desc.body_a = rig.base;
    joint_desc.body_b = rig.arm;
    joint_desc.axis_a[1] = 1.0;
    joint_desc.anchor_b[0] = -0.5;
    joint_desc.armature = armature;
    joint_desc.damping = damping;
    joint_desc.friction_loss = friction_loss;
    if (limit_time_constant > 0.0) {
        joint_desc.lower_limit = -1.0;
        joint_desc.upper_limit = 0.3;
        joint_desc.limit_time_constant = limit_time_constant;
        joint_desc.limit_damping_ratio = 1.0;
    }
    assert(nksim_joint_create(rig.world, &joint_desc, &rig.joint) == NKSIM_OK);
    return rig;
}

inline double arm_angle(const ArmRig &rig) {
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(rig.world, rig.joint, &state) == NKSIM_OK);
    return state.position;
}

inline void destroy_arm_rig(ArmRig &rig) {
    nksim_joint_destroy(rig.world, rig.joint);
    nksim_body_destroy(rig.world, rig.arm);
    nksim_body_destroy(rig.world, rig.base);
    nksim_shape_destroy(rig.world, rig.shape);
    nksim_world_destroy(rig.world);
    nkscene_scene_destroy(rig.scene);
}

// mujoco.cpp: worlds, joints and kinematic bodies.
void revolute_joint_is_owned_by_nativekit();
void prismatic_joint_uses_mujoco_velocity_control();
void fixed_joint_rebuilds_and_can_be_removed();
void kinematic_scene_state_drives_mujoco();
void mujoco_replay_is_deterministic();
void rotated_free_body_preserves_world_angular_velocity();
void kinematic_root_child_velocity_matches_joint_across_substeps();
void two_joint_arm_on_kinematic_base_holds_position_under_gravity();
void non_adjacent_links_do_not_self_collide();
void cross_backend_link_poses_agree_with_fk();
void kinematic_base_is_not_moved_by_child_reaction();
void kinematic_platform_carries_resting_box();
void kinematic_bodies_never_contact_static_or_each_other();
void distant_kinematic_pairs_skip_distance_calls();
void kinematic_parent_child_gap_is_filtered();
void world_welded_kinematic_root_reports_static_proximity();
void kinematic_chain_self_collision_mask_blocks_proximity();
void body_without_inertials_has_center_of_mass_at_origin();
void applied_force_and_torque_act_on_their_own_axes();
void world_options_are_validated();
void unstable_dynamics_reject_the_tick();
void joint_far_from_the_origin_matches_single_precision_poses();

// mujoco_drives.cpp: joint targets, servos and speed sources.
void wheel_velocity_target_does_not_stall();
void position_target_holds_under_gravity(double compensation = -1.0);
void effort_target_respects_max_force_clamp();
void ideal_position_source_has_no_authored_servo_sag();
void servo_target_is_a_saturating_pd();
void servo_interpolates_accelerating_reference_between_controller_ticks(double payload_mass = 0.0,
        bool computed_position = false);
void servo_feedforward_reflects_transmission_load(bool computed_position = false);
void servo_feedforward_uses_articulated_configuration();
void saturated_servo_matches_effort_with_implicit_integration();
void spring_applied_brake_holds_without_a_motor_target();
void joint_dynamics_reach_the_backend();
void pressure_limited_speed_source_carries_load_and_stalls_at_capacity();
void neutral_flow_stop_respects_force_limited_travel(uint32_t integrator);
void pressure_source_resolves_contact_load_with_carried_geometry();
void cross_level_accelerating_pair(double stiffness, double timestep, uint32_t substeps);
void generic_coupled_drive_carries_its_load();
void generic_feedback_is_not_physical_reference_feedforward();
void held_light_shaft_drives_rigid_load();
void generic_axis_tracks_its_streamed_reference();
void generic_reference_reacts_on_physical_carriage();
void physical_reference_accelerates_generic_arm();

// mujoco_transmissions.cpp: couplings, belts, screws and brakes.
void coupled_prismatic_joints_use_equality_and_convex_collision();
void rigid_coupling_holds_under_high_effort(bool modeled, uint32_t substeps,
    uint32_t fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT, double stiffness = 0.0);
void a_coupling_rings_as_its_damping_ratio_says();
void a_vertical_follower_sags_by_its_weight_over_the_stiffness();
void a_bias_force_carries_its_share_of_the_weight();
void a_counterbalanced_screw_axis_holds_still();
void a_held_joint_rides_an_accelerating_parent();
void velocity_drive_carries_a_compliant_transmission_load();
void belt_stiffness_follows_physical_span_lengths();
void a_belt_carriage_rings_at_its_belt_frequency();
void a_belt_rings_the_same_in_implicit_steps_of_its_load();
void a_light_shaft_moves_its_rigid_load_in_implicit_steps(const char *name, double mass, double per_metre,
                                                          bool shaft_leads);
void a_brake_holds_a_load_through_a_spring();
void physical_screw_lead_transmits_workpiece_reaction();
void a_helical_screw_turned_through_its_socket_clamps_its_seat();
void a_follower_with_two_leaders_uses_a_tendon_equality();

// mujoco_contacts.cpp: shapes, contact filters and friction.
void body_prefilter_preserves_contact_layers();
void plane_shape_stops_dynamic_body(uint32_t fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT);
void bodies_that_meet_within_a_tick_collide();
void what_steps_reuse_changes_nothing();
void convex_hulls_overlapping_at_rest_do_not_collide();
void mounted_contact_groups_span_articulations_only();
void assembly_closures_compile_as_equalities();
void compound_shape_preserves_an_l_shaped_gap();
void convex_mesh_margin_detects_before_gap_force();
void cylinder_rests_on_its_flat_end();
void surface_friction_decides_sliding();
void contact_filters_and_pairs_decide_contacts();
void joint_limit_softness_reaches_the_backend();
void exact_convex_box_keeps_clipped_corners();
void convex_box_preserves_offset_and_compound_rotation();
void noslip_holds_a_resting_block_against_twist();
void noslip_holds_static_friction_below_its_limit();
void environment_pairs_preserve_both_contact_surfaces();
void noslip_holding_does_not_depend_on_unrelated_inertia();
void noslip_carries_a_blank_through_a_circle(uint32_t integrator, uint32_t substeps);
void mesh_splits_preserve_contact_support_and_static_friction();

} // namespace mujoco_tests
