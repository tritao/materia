#pragma once
#include "nativekit_sim_session.h"
#include <cassert>
#include <cmath>
#include <limits>
#include <vector>

// Shared C-ABI acceptance on the deterministic and physical backends.
namespace reconfigure_cases {
inline nksim_pose pose(double x, double y, double z) {
    nksim_pose p{};
    p.struct_size = sizeof(p);
    p.position[0] = x;
    p.position[1] = y;
    p.position[2] = z;
    p.rotation[3] = 1.0;
    return p;
}
inline nksim_object_desc box(uint32_t motion, double mass, double x, double y, double z, double half = 0.5) {
    nksim_object_desc d{};
    d.struct_size = sizeof(d);
    d.motion_type = motion;
    d.mass = mass;
    d.pose = pose(x, y, z);
    d.shape.struct_size = sizeof(d.shape);
    d.shape.type = NKSIM_SHAPE_BOX;
    for (int k = 0; k < 3; ++k) d.shape.parameters[k] = half;
    return d;
}
inline nksim_body body(nksim_session session, nksim_object object) {
    nksim_body result = 0;
    assert(nksim_session_get_object_body(session, object, &result) == NKSIM_OK);
    return result;
}
inline nksim_body_state state(nksim_session session, nksim_body body) {
    nksim_body_state result{};
    result.struct_size = sizeof(result);
    assert(nksim_session_get_body_state(session, body, &result) == NKSIM_OK);
    return result;
}
inline void same_state(const nksim_body_state &a, const nksim_body_state &b) {
    assert(a.body == b.body && a.node.value == b.node.value);
    for (int k = 0; k < 3; ++k) {
        assert(std::abs(a.position[k] - b.position[k]) < 1e-10);
        assert(std::abs(a.linear_velocity[k] - b.linear_velocity[k]) < 1e-10);
        assert(std::abs(a.angular_velocity[k] - b.angular_velocity[k]) < 1e-10);
    }
    for (int k = 0; k < 4; ++k) assert(std::abs(a.rotation[k] - b.rotation[k]) < 1e-10);
}
inline uint32_t overlap(nksim_session session, nksim_object object, const nksim_body_state &s) {
    auto p = pose(s.position[0], s.position[1], s.position[2]);
    for (int k = 0; k < 4; ++k) p.rotation[k] = s.rotation[k];
    uint32_t present = 0;
    assert(nksim_session_object_overlaps_volume(session, object, &p, 0.01, 0.01, 0.01, &present) == NKSIM_OK);
    return present;
}

template <typename Factory> void run(Factory create_world, bool physical) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(create_world(&world_desc, &world) == NKSIM_OK);
    nksim_session_desc session_desc{};
    session_desc.struct_size = sizeof(session_desc);
    session_desc.world = world;
    session_desc.scene = scene;
    nksim_session session = 0;
    assert(nksim_session_create(&session_desc, &session) == NKSIM_OK);
    auto initial = box(NKSIM_MOTION_DYNAMIC, 2.0, 0.0, 0.0, 2.0);
    nksim_object object = 0;
    assert(nksim_session_create_object(session, &initial, &object) == NKSIM_OK);
    auto child_desc = box(NKSIM_MOTION_DYNAMIC, 0.1, 0.0, 0.0, 2.7, 0.1);
    nksim_object child = 0;
    assert(nksim_session_create_object(session, &child_desc, &child) == NKSIM_OK);
    nksim_joint fixed = 0;
    assert(nksim_session_create_fixed_joint(session, object, child, &fixed) == NKSIM_OK);
    auto probe_desc = box(NKSIM_MOTION_STATIC, 0.0, 0.0, 0.0, 2.0);
    nksim_object probe = 0;
    assert(nksim_session_create_object(session, &probe_desc, &probe) == NKSIM_OK);
    const auto id = body(session, object), child_id = body(session, child);
    assert(nksim_session_exclude_body_pair(session, id, body(session, probe)) == NKSIM_OK);
    auto fixture_desc = box(NKSIM_MOTION_STATIC, 0.0, 5.0, 0.0, 2.0);
    nksim_object fixture = 0;
    assert(nksim_session_create_object(session, &fixture_desc, &fixture) == NKSIM_OK);
    const auto fixture_id = body(session, fixture);

    nksim_object motor_link = 0;
    nksim_joint motor = 0;
    if (physical) {
        auto base_desc = box(NKSIM_MOTION_STATIC, 0.0, 10.0, 0.0, 2.0, 0.1);
        auto link_desc = box(NKSIM_MOTION_DYNAMIC, 1.0, 10.0, 0.0, 2.0, 0.1);
        nksim_object base = 0;
        assert(nksim_session_create_object(session, &base_desc, &base) == NKSIM_OK);
        assert(nksim_session_create_object(session, &link_desc, &motor_link) == NKSIM_OK);
        nksim_joint_desc joint{};
        joint.struct_size = sizeof(joint);
        joint.type = NKSIM_JOINT_REVOLUTE;
        joint.body_a = body(session, base);
        joint.body_b = body(session, motor_link);
        joint.rotation_a[3] = joint.rotation_b[3] = 1.0;
        joint.axis_a[2] = 1.0;
        assert(nksim_joint_create(world, &joint, &motor) == NKSIM_OK);
        nksim_joint_target command{};
        command.struct_size = sizeof(command);
        command.joint = motor;
        command.mode = NKSIM_JOINT_TARGET_SERVO;
        command.max_force = 1000.0;
        command.stiffness = 10000.0;
        command.damping = 200.0;
        command.reference_duration = 1.0;
        command.end_position = 1.0;
        assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
    }
    auto moving = state(session, id);
    moving.linear_velocity[0] = 0.2;
    moving.linear_velocity[1] = -0.1;
    moving.linear_velocity[2] = 0.3;
    moving.angular_velocity[2] = 0.4;
    assert(nksim_session_set_body_states(session, &moving, 1) == NKSIM_OK);
    nksim_clock clock{};
    clock.struct_size = sizeof(clock);
    for (int k = 0; k < 10; ++k) assert(nksim_session_step(session, 0, &clock) == NKSIM_OK);
    nksim_frame archived = 0;
    assert(nksim_session_capture(session, &archived) == NKSIM_OK);
    const auto before = state(session, id), before_child = state(session, child_id);
    assert(overlap(session, object, before) == 1);

    auto next = initial;
    next.mass = 1.0;
    next.shape.type = NKSIM_SHAPE_COMPOUND;
    next.has_inertial_properties = 1;
    next.center_of_mass[0] = 0.1;
    next.inertia_tensor[0] = 1.0 / 6.0;
    next.inertia_tensor[4] = next.inertia_tensor[8] = 1.16 / 12.0 + 0.09;
    // The pose is deliberately invalid: geometry changes must neither consume
    // it nor teleport an existing body from its measured state.
    next.pose.position[0] = std::numeric_limits<double>::quiet_NaN();
    std::vector<double> points;
    for (int side = 0; side < 2; ++side)
        for (double z : {-0.5, 0.5})
            for (double y : {-0.5, 0.5})
                for (double x : {side == 0 ? -0.5 : 0.1, side == 0 ? -0.1 : 0.5})
                    points.insert(points.end(), {x, y, z});
    const uint32_t counts[2] = {24, 24};
    auto update = [&](const nksim_object_desc &d) {
        return nksim_session_reconfigure_object(
            session, object, &d, points.data(), uint32_t(points.size()), counts, 2);
    };
    assert(update(next) == NKSIM_ERROR_INVALID_STATE); // hosted
    assert(nksim_session_stop(session) == NKSIM_OK);
    nksim_session_status status{};
    status.struct_size = sizeof(status);
    assert(nksim_session_get_status(session, &status) == NKSIM_OK);
    const auto old_time = status.simulation_time;
    const auto old_step = status.step_index;
    assert(nksim_world_begin_topology_update(world) == NKSIM_OK);
    assert(update(next) == NKSIM_ERROR_INVALID_STATE);
    assert(nksim_world_end_topology_update(world) == NKSIM_OK);
    assert(update(next) == NKSIM_OK);
    assert(body(session, object) == id && body(session, child) == child_id);
    same_state(before, state(session, id));
    same_state(before_child, state(session, child_id));
    if (physical) {
        // Force a fresh MuJoCo observation, rather than trusting World caches,
        // to verify the new COM frame preserves body-origin twist. The test
        // backend deliberately zeroes articulated twist on state-write teleports.
        auto unmodified = state(session, fixture_id);
        assert(nksim_session_set_body_states(session, &unmodified, 1) == NKSIM_OK);
        same_state(before, state(session, id));
        same_state(before_child, state(session, child_id));
    }
    assert(overlap(session, object, before) == 0); // Old full-stock collider is gone.
    assert(nksim_session_get_status(session, &status) == NKSIM_OK);
    assert(status.simulation_time == old_time && status.step_index == old_step);
    auto bad = next;
    bad.inertia_tensor[0] = -1.0;
    assert(update(bad) == NKSIM_ERROR_INVALID_ARGUMENT);
    same_state(before, state(session, id));
    assert(overlap(session, object, before) == 0);
    if (physical) {
        // Positive definite but physically impossible: MuJoCo must reject it.
        // The backend rollback must restore the old geometry and servo clock.
        bad = next;
        bad.inertia_tensor[0] = 10.0;
        bad.inertia_tensor[4] = bad.inertia_tensor[8] = 1.0;
        assert(update(bad) != NKSIM_OK);
        same_state(before, state(session, id));
        assert(overlap(session, object, before) == 0);
    }
    nksim_joint_state servo_before{};
    servo_before.struct_size = sizeof(servo_before);
    if (physical) {
        assert(nksim_joint_get_state(world, motor, &servo_before) == NKSIM_OK);
        auto changed = box(NKSIM_MOTION_DYNAMIC, 0.5, 0.0, 0.0, 0.0, 0.08);
        assert(nksim_session_reconfigure_object(session, motor_link, &changed, nullptr, 0, nullptr, 0) == NKSIM_OK);
        nksim_joint_state unchanged{};
        unchanged.struct_size = sizeof(unchanged);
        assert(nksim_joint_get_state(world, motor, &unchanged) == NKSIM_OK);
        assert(std::abs(unchanged.position - servo_before.position) < 1e-12 &&
               std::abs(unchanged.velocity - servo_before.velocity) < 1e-12);
    }
    // Probe the new gap with real engine contacts too: metadata overlap
    // queries alone would not prove the compiled old solid was removed.
    auto gap_desc = box(NKSIM_MOTION_STATIC, 0.0, before.position[0], before.position[1], before.position[2], 0.005);
    nksim_object gap_probe = 0;
    assert(nksim_session_create_object(session, &gap_desc, &gap_probe) == NKSIM_OK);
    const auto gap_id = body(session, gap_probe);
    for (int k = 0; k < 5; ++k) assert(nksim_session_step(session, 0, &clock) == NKSIM_OK);
    assert(nksim_session_stop(session) == NKSIM_OK);
    if (physical) {
        nksim_joint_state after{};
        after.struct_size = sizeof(after);
        assert(nksim_joint_get_state(world, motor, &after) == NKSIM_OK);
        assert(after.position > servo_before.position + 0.0001);
    }
    nksim_contact contacts[64]{};
    uint32_t contact_count = 0;
    assert(nksim_world_get_contacts(world, contacts, 64, &contact_count) == NKSIM_OK);
    for (uint32_t k = 0; k < contact_count; ++k) {
        assert(!((contacts[k].body_a == id && contacts[k].body_b == body(session, probe)) ||
                 (contacts[k].body_b == id && contacts[k].body_a == body(session, probe))));
        assert(!((contacts[k].body_a == id && contacts[k].body_b == gap_id) ||
                 (contacts[k].body_b == id && contacts[k].body_a == gap_id)));
    }

    // Static -> dynamic conversion keeps both handles and then uses the new
    // mass and inertia, rather than the old static descriptor or a new body.
    auto released = box(NKSIM_MOTION_DYNAMIC, 2.0, 0.0, 0.0, 0.0, 0.2);
    released.has_inertial_properties = 1;
    released.inertia_tensor[0] = released.inertia_tensor[4] = released.inertia_tensor[8] =
        2.0 * (0.4 * 0.4 + 0.4 * 0.4) / 12.0;
    const auto stationary = state(session, fixture_id);
    assert(nksim_session_reconfigure_object(session, fixture, &released, nullptr, 0, nullptr, 0) == NKSIM_OK);
    assert(body(session, fixture) == fixture_id);
    same_state(stationary, state(session, fixture_id));
    nksim_body_force force{};
    force.struct_size = sizeof(force);
    force.body = fixture_id;
    force.force[0] = 2.0;
    force.torque[2] = 0.1;
    assert(nksim_world_apply_forces(world, &force, 1) == NKSIM_OK);
    assert(nksim_session_step(session, 0, &clock) == NKSIM_OK);
    auto accelerated = state(session, fixture_id);
    assert(std::abs(accelerated.linear_velocity[0] - 0.01) < 1e-6);
    if (physical) assert(std::abs(accelerated.angular_velocity[2] - 0.01875) < 1e-6);
    nksim_body_state old{};
    old.struct_size = sizeof(old);
    assert(nksim_frame_get_body_state(archived, id, &old) == NKSIM_OK);
    same_state(before, old);
    assert(nksim_session_stop(session) == NKSIM_OK);
    assert(nksim_session_reset(session) == NKSIM_OK);
    auto reset = state(session, id);
    assert(reset.position[2] == 2.0 && reset.linear_velocity[0] == 0.0 && overlap(session, object, reset) == 0);
    auto held_offset = pose(0.0, 0.0, 0.0);
    assert(nksim_session_hold_object(session, object, body(session, probe), &held_offset) == NKSIM_OK);
    assert(update(next) == NKSIM_ERROR_INVALID_STATE);
    assert(body(session, object) == id);
    assert(nksim_session_release_object(session, object) == NKSIM_OK);
    auto kinematic_desc = box(NKSIM_MOTION_KINEMATIC, 0.0, 20.0, 0.0, 2.0, 0.1);
    nksim_object kinematic = 0;
    assert(nksim_session_create_object(session, &kinematic_desc, &kinematic) == NKSIM_OK);
    auto driven = pose(20.123456789, 0.0, 2.2);
    assert(nksim_session_drive_object(session, kinematic, &driven) == NKSIM_OK);
    kinematic_desc.shape.type = NKSIM_SHAPE_SPHERE;
    kinematic_desc.shape.parameters[0] = 0.1;
    assert(nksim_session_reconfigure_object(session, kinematic, &kinematic_desc, nullptr, 0, nullptr, 0) == NKSIM_OK);
    assert(nksim_session_step(session, 0, &clock) == NKSIM_OK);
    auto followed = state(session, body(session, kinematic));
    assert(std::abs(followed.position[0] - driven.position[0]) < 1e-12);
    assert(std::abs(followed.position[2] - driven.position[2]) < 1e-12);
    assert(std::abs(followed.linear_velocity[0] - 12.3456789) < 1e-9);
    assert(nksim_session_stop(session) == NKSIM_OK);
    assert(nksim_session_destroy_fixed_joint(session, fixed) == NKSIM_OK);
    nksim_frame_destroy(archived);
    nksim_session_destroy(session);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}
} // namespace reconfigure_cases
