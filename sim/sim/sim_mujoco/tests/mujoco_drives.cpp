#include "mujoco_tests.hpp"
#include "nativekit_sim_session.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <limits>

namespace mujoco_tests {

void wheel_velocity_target_does_not_stall() {
    // F2: a MuJoCo position actuator's bias (-kp*q - kv*qdot) applies even at
    // ctrl=0, so the idle position actuator drags a velocity-commanded wheel
    // back toward q=0 and it stalls well short of the commanded rate.
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto base_node = make_node(scene, 0.0);
    const auto wheel_node = make_node(scene, 0.0);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = 0.0;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);

    const auto base = make_body(world, base_node, NKSIM_MOTION_STATIC, 0.0);
    const auto shape = make_box(world);
    const auto wheel = make_body(world, wheel_node, NKSIM_MOTION_DYNAMIC, 1.0, shape);

    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_REVOLUTE;
    joint_desc.body_a = base;
    joint_desc.body_b = wheel;
    joint_desc.axis_a[2] = 1.0;
    // No lower/upper limit: an unlimited (continuous) wheel joint.
    joint_desc.max_force = 50.0;
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);

    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = joint;
    target.mode = NKSIM_JOINT_TARGET_VELOCITY;
    target.target = 1.0;
    target.max_force = 50.0;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);

    nksim_joint_state before{};
    before.struct_size = sizeof(before);
    step_world(world, 400); // 4 s: let the velocity settle.
    assert(nksim_joint_get_state(world, joint, &before) == NKSIM_OK);
    step_world(world, 100); // one more second.
    nksim_joint_state after{};
    after.struct_size = sizeof(after);
    assert(nksim_joint_get_state(world, joint, &after) == NKSIM_OK);

    assert(std::abs(after.velocity - 1.0) < 0.05);
    assert(after.position > before.position); // still turning, not stalled.

    nksim_joint_destroy(world, joint);
    nksim_body_destroy(world, wheel);
    nksim_body_destroy(world, base);
    nksim_shape_destroy(world, shape);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void position_target_holds_under_gravity(double compensation) {
    // F2: torque is scaled by the joint's own mass-matrix diagonal plus
    // gravity/Coriolis bias, so a fixed kp/kv no longer sags under a heavier
    // link's weight.
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    const auto base_node = make_node(scene, 0.0);
    const auto arm_node = make_node(scene, 0.5); // Rest pose 0.5m out along the pivot's X.

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 2;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);

    const auto base = make_body(world, base_node, NKSIM_MOTION_STATIC, 0.0);
    const auto shape = make_box(world);
    const auto arm = make_body(world, arm_node, NKSIM_MOTION_DYNAMIC, 1.0, shape);

    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_REVOLUTE;
    joint_desc.body_a = base;
    joint_desc.body_b = arm;
    joint_desc.axis_a[1] = 1.0; // Hinge about Y: gravity torques it in the X-Z plane.
    joint_desc.anchor_b[0] = -0.5; // The arm's center is 0.5m out along the pivot's local X (matches its rest pose).
    joint_desc.max_force = 200.0;
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);

    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = joint;
    target.mode = NKSIM_JOINT_TARGET_POSITION;
    target.target = 0.0; // Hold horizontal against gravity.
    target.max_force = 200.0;
    if (compensation >= 0.0) {
        target.mode = NKSIM_JOINT_TARGET_SERVO;
        target.stiffness = 1000.0;
        target.damping = 50.0;
        target.gravity_compensation = compensation;
    }
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
    step_world(world, 300); // 3 s to settle.

    nksim_joint_state joint_state{};
    joint_state.struct_size = sizeof(joint_state);
    assert(nksim_joint_get_state(world, joint, &joint_state) == NKSIM_OK);
    if (compensation < 0.0) assert(std::abs(joint_state.position) < 1e-3);
    else {
        // Static equilibrium: the spring carries the fraction of gravity not supplied by the drive.
        // Zero is an open-loop hold, a partial fraction preserves reducer sag, one closes on the output.
        const double residual = target.stiffness * joint_state.position
            - (1.0 - compensation) * 4.905 * std::cos(joint_state.position);
        assert(std::abs(residual) < 1e-3);
    }
    assert(std::abs(joint_state.velocity) < 1e-2);
    if (compensation == 0.0) for (double next : {1.0, 0.0}) {
        // Changing load compensation without changing mode/limits refreshes its cached allocation.
        target.gravity_compensation = next;
        assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
        step_world(world, 300);
        assert(nksim_joint_get_state(world, joint, &joint_state) == NKSIM_OK);
        const double residual = target.stiffness * joint_state.position
            - (1.0 - next) * 4.905 * std::cos(joint_state.position);
        assert(std::abs(residual) < 1e-3);
        assert(std::abs(joint_state.velocity) < 1e-2);
    }

    nksim_joint_destroy(world, joint);
    nksim_body_destroy(world, arm);
    nksim_body_destroy(world, base);
    nksim_shape_destroy(world, shape);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void effort_target_respects_max_force_clamp() {
    // F2: effort mode is unchanged (torque == target, clamped to max_force).
    // An effort target far beyond max_force must behave exactly like a
    // target of max_force itself.
    auto run = [](double effort_target, double max_force) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        const auto base_node = make_node(scene, 0.0);
        const auto wheel_node = make_node(scene, 0.0);
        nksim_world_desc world_desc{};
        world_desc.struct_size = sizeof(world_desc);
        world_desc.scene = scene;
        world_desc.fixed_timestep = 0.01;
        world_desc.physics_substeps = 1;
        world_desc.gravity[2] = 0.0;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
        const auto base = make_body(world, base_node, NKSIM_MOTION_STATIC, 0.0);
        const auto shape = make_box(world);
        const auto wheel = make_body(world, wheel_node, NKSIM_MOTION_DYNAMIC, 1.0, shape);
        nksim_joint_desc joint_desc{};
        joint_desc.struct_size = sizeof(joint_desc);
        joint_desc.type = NKSIM_JOINT_REVOLUTE;
        joint_desc.body_a = base;
        joint_desc.body_b = wheel;
        joint_desc.axis_a[2] = 1.0;
        joint_desc.max_force = max_force < 0.0 ? max_force : 1000.0;
        nksim_joint joint = 0;
        assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);
        nksim_joint_target target{};
        target.struct_size = sizeof(target);
        target.joint = joint;
        target.mode = NKSIM_JOINT_TARGET_EFFORT;
        target.target = effort_target;
        target.max_force = max_force;
        assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
        step_world(world, 1);
        nksim_joint_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
        nksim_joint_destroy(world, joint);
        nksim_body_destroy(world, wheel);
        nksim_body_destroy(world, base);
        nksim_shape_destroy(world, shape);
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
        return state.velocity;
    };
    const auto clamped = run(500.0, 10.0);
    const auto at_limit = run(10.0, 10.0);
    assert(std::abs(clamped - at_limit) < 1e-9);
    assert(std::abs(clamped) > 1e-6); // The clamp still lets it move.
    assert(std::abs(run(500.0, -1.0)) < 1e-12); // RobotKit's explicit zero-effort limit disables force.
}

namespace {

double servo_arm_angle(double stiffness, double feedforward, double max_force) {
    auto rig = make_arm_rig(0.0, 0.0, 0.0);
    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = rig.joint;
    target.mode = NKSIM_JOINT_TARGET_SERVO;
    target.max_force = max_force;
    target.stiffness = stiffness;
    target.damping = 5.0;
    target.feedforward = feedforward;
    assert(nksim_world_set_joint_targets(rig.world, &target, 1) == NKSIM_OK);
    step_world(rig.world, 1000);
    const double angle = arm_angle(rig);
    destroy_arm_rig(rig);
    return angle;
}

} // namespace

// A servo is a plain PD: it sags by load / stiffness, feedforward cancels the
// load, and max_force caps the effort.
void ideal_position_source_has_no_authored_servo_sag() {
    double measured[2]{};
    int index = 0;
    for (double stiffness : {1.0, 100000.0}) {
        auto rig = make_arm_rig(0.0, 0.0, 0.0, 0.0, NKSIM_FIDELITY_IDEAL);
        uint32_t features = 99;
        assert(nksim_world_get_features(rig.world, &features) == NKSIM_OK);
        assert((features & NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS) == 0);
        nksim_joint_target target{};
        target.struct_size = sizeof(target); target.joint = rig.joint;
        target.mode = NKSIM_JOINT_TARGET_SERVO; target.target = 0.2;
        target.stiffness = stiffness; target.damping = 5.0;
        assert(nksim_world_set_joint_targets(rig.world, &target, 1) == NKSIM_OK);
        step_world(rig.world, 500);
        measured[index++] = arm_angle(rig);
        // Constraint residual scales with the solver timestep/impedance,
        // rather than the authored motor stiffness. 1e-6 rad is below 1 um
        // at this 0.5 m arm, independent of either chosen servo gain.
        assert(std::abs(arm_angle(rig) - target.target) < 1e-6);
        target.mode = NKSIM_JOINT_TARGET_EFFORT; target.target = 0.0;
        assert(nksim_world_set_joint_targets(rig.world, &target, 1) == NKSIM_OK);
        step_world(rig.world, 50);
        assert(std::abs(arm_angle(rig) - 0.2) > 0.01);
        destroy_arm_rig(rig);
    }
    assert(measured[0] == measured[1]);
    assert(run_deterministic_fall(NKSIM_FIDELITY_IDEAL) == run_deterministic_fall(NKSIM_FIDELITY_PHYSICAL));
}

void servo_target_is_a_saturating_pd() {
    const double load = 9.81 * 0.5;
    const double sag = servo_arm_angle(100.0, 0.0, 0.0);
    assert(std::abs(std::abs(sag) - load / 100.0) < 0.003);
    assert(std::abs(servo_arm_angle(100.0, sag > 0.0 ? -load : load, 0.0)) < 1e-3);
    assert(std::abs(servo_arm_angle(100.0, 0.0, 2.0)) > 1.0);

    auto rig = make_arm_rig(0.0, 0.0, 0.0);
    nksim_joint_target invalid{};
    invalid.struct_size = sizeof(invalid);
    invalid.joint = rig.joint;
    invalid.mode = NKSIM_JOINT_TARGET_SERVO;
    invalid.stiffness = -1.0;
    assert(nksim_world_set_joint_targets(rig.world, &invalid, 1) == NKSIM_ERROR_INVALID_ARGUMENT);
    invalid.stiffness = 1.0;
    invalid.struct_size = offsetof(nksim_joint_target, velocity); // Too short to carry servo terms.
    assert(nksim_world_set_joint_targets(rig.world, &invalid, 1) == NKSIM_ERROR_INVALID_ARGUMENT);
    invalid.mode = NKSIM_JOINT_TARGET_EFFORT; // Every mode requires the current complete layout.
    assert(nksim_world_set_joint_targets(rig.world, &invalid, 1) == NKSIM_ERROR_INVALID_ARGUMENT);
    destroy_arm_rig(rig);
}

// A saturated servo has the same force and velocity derivative as a constant effort.
// A joint-only force clamp otherwise leaves its unsaturated damping in implicitfast.
void servo_interpolates_accelerating_reference_between_controller_ticks(double payload_mass,
        bool computed_position) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 40;
    desc.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    auto slider = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.body_b = slider;
    joint.axis_a[0] = 1;
    joint.lower_limit = -1;
    joint.upper_limit = 1;
    nksim_joint id = 0;
    assert(nksim_joint_create(world, &joint, &id) == NKSIM_OK);
    if (payload_mass > 0.0) {
        auto payload = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, payload_mass);
        nksim_joint_desc mount{};
        mount.struct_size = sizeof(mount);
        mount.type = NKSIM_JOINT_FIXED;
        mount.body_a = slider;
        mount.body_b = payload;
        nksim_joint attachment = 0;
        assert(nksim_joint_create(world, &mount, &attachment) == NKSIM_OK);
    }
    assert(nksim_joint_set_state(world, id, 0, 0.5) == NKSIM_OK);
    for (int tick = 0; tick < 10; ++tick) {
        const double t = tick * 0.01;
        nksim_joint_target command{};
        command.struct_size = sizeof(command);
        command.joint = id;
        command.mode = computed_position ? NKSIM_JOINT_TARGET_POSITION : NKSIM_JOINT_TARGET_SERVO;
        command.target = 0.5 * t + 0.15 * t * t;
        command.velocity = 0.5 + 0.3 * t;
        const double end_time = t + 0.01;
        command.end_position = 0.5 * end_time + 0.15 * end_time * end_time;
        command.end_velocity = 0.5 + 0.3 * end_time;
        command.reference_duration = 0.01;
        command.stiffness = 1000;
        command.damping = 63;
        assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
        step_world(world, 1);
        nksim_joint_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_joint_get_state(world, id, &state) == NKSIM_OK);
        const double end = (tick + 1) * 0.01;
        assert(std::abs(state.position - (0.5 * end + 0.15 * end * end)) < 0.00002);
    }
    if (computed_position) {
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
        return;
    }
    nksim_joint_state before_hold{};
    before_hold.struct_size = sizeof(before_hold);
    assert(nksim_joint_get_state(world, id, &before_hold) == NKSIM_OK);
    nksim_joint_target last{};
    last.struct_size = sizeof(last);
    last.joint = id;
    last.mode = NKSIM_JOINT_TARGET_SERVO;
    last.target = before_hold.position;
    last.end_position = last.target + 0.5 * 0.3 * 0.01 * 0.01;
    last.end_velocity = 0.3 * 0.01;
    last.reference_duration = 0.01;
    assert(nksim_world_set_joint_targets(world, &last, 1) == NKSIM_OK);
    step_world(world, 1);
    nksim_joint_state accelerating{};
    accelerating.struct_size = sizeof(accelerating);
    assert(nksim_joint_get_state(world, id, &accelerating) == NKSIM_OK);
    assert(std::abs(accelerating.effort - 0.3 * (1.0 + payload_mass)) < 1e-6);
    step_world(world, 1);
    nksim_joint_state held{};
    held.struct_size = sizeof(held);
    assert(nksim_joint_get_state(world, id, &held) == NKSIM_OK);
    assert(std::abs(held.effort) < 1e-6);
    assert(nksim_world_configure_integration(world, 1, NKSIM_INTEGRATOR_EULER) == NKSIM_ERROR_INVALID_STATE);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// A screw drive reflects its translated load through its actual lead; no
// controller scalar is supplied to the physics target.
void servo_feedforward_reflects_transmission_load(bool computed_position) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 1e-6; desc.physics_substeps = 1;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    auto load = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 10);
    nksim_body_desc rotor_desc{};
    rotor_desc.struct_size = sizeof(rotor_desc);
    rotor_desc.node = make_node(scene, 0);
    rotor_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    rotor_desc.mass = 1; rotor_desc.has_inertial_properties = 1;
    rotor_desc.inertia_tensor[0] = rotor_desc.inertia_tensor[4] = rotor_desc.inertia_tensor[8] = 0.01;
    nksim_body rotor = 0;
    assert(nksim_body_create(world, &rotor_desc, &rotor) == NKSIM_OK);
    nksim_joint motor = 0, slide = 0;
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint); joint.body_a = base;
    joint.body_b = rotor; joint.type = NKSIM_JOINT_REVOLUTE; joint.axis_a[2] = 1;
    assert(nksim_joint_create(world, &joint, &motor) == NKSIM_OK);
    joint.body_b = load; joint.type = NKSIM_JOINT_PRISMATIC;
    joint.axis_a[2] = 0; joint.axis_a[0] = 1;
    assert(nksim_joint_create(world, &joint, &slide) == NKSIM_OK);
    const double lead = 0.005 / (2 * 3.14159265358979323846);
    nksim_joint_coupling_desc relation{};
    relation.struct_size = sizeof(relation);
    relation.leader = motor; relation.follower = slide; relation.ratio = lead;
    assert(nksim_joint_couple(world, &relation) == NKSIM_OK);
    nksim_joint_target target{};
    target.struct_size = sizeof(target); target.joint = motor;
    target.mode = computed_position ? NKSIM_JOINT_TARGET_POSITION : NKSIM_JOINT_TARGET_SERVO;
    target.end_position = 0.005; target.end_velocity = 1; target.reference_duration = 0.01;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
    step_world(world, 1);
    nksim_joint_state state{}; state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(world, motor, &state) == NKSIM_OK);
    assert(std::abs(state.effort - 100 * (0.01 + 10 * lead * lead)) < 1e-8);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

// Inertia and cross-axis effort follow the live elbow angle, not a scalar
// cached from the shoulder's immediate child or the neutral configuration.
void servo_feedforward_uses_articulated_configuration() {
    for (double elbow_angle : {0.0, 1.5707963267948966}) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.scene = scene;
        desc.fixed_timestep = 1e-6;
        desc.physics_substeps = 1;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
        auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
        auto shape = make_box(world);
        auto link = [&](double x, double mass) {
            nksim_body_desc body{};
            body.struct_size = sizeof(body);
            body.node = make_node(scene, x);
            body.motion_type = NKSIM_MOTION_DYNAMIC;
            body.mass = mass;
            body.shape = shape;
            body.has_inertial_properties = 1;
            body.inertia_tensor[0] = body.inertia_tensor[4] = body.inertia_tensor[8] = mass / 150.0;
            nksim_body result = 0;
            assert(nksim_body_create(world, &body, &result) == NKSIM_OK);
            return result;
        };
        auto first = link(0.5, 1);
        auto second = link(1.5, 2);
        nksim_joint ids[2]{};
        for (int index = 0; index < 2; ++index) {
            nksim_joint_desc joint{};
            joint.struct_size = sizeof(joint);
            joint.type = NKSIM_JOINT_REVOLUTE;
            joint.body_a = index == 0 ? base : first;
            joint.body_b = index == 0 ? first : second;
            joint.axis_a[2] = 1;
            joint.anchor_a[0] = index == 0 ? 0 : 0.5;
            joint.anchor_b[0] = -0.5;
            assert(nksim_joint_create(world, &joint, &ids[index]) == NKSIM_OK);
        }
        assert(nksim_joint_set_state(world, ids[1], elbow_angle, 0) == NKSIM_OK);
        nksim_joint_target targets[2]{};
        for (int index = 0; index < 2; ++index) {
            targets[index].struct_size = sizeof(targets[index]);
            targets[index].joint = ids[index];
            targets[index].mode = NKSIM_JOINT_TARGET_SERVO;
            targets[index].target = index == 0 ? 0 : elbow_angle;
            targets[index].end_position = targets[index].target + (index == 0 ? 0.5 * 0.3 * 0.01 * 0.01 : 0);
            targets[index].end_velocity = index == 0 ? 0.3 * 0.01 : 0;
            targets[index].reference_duration = 0.01;
        }
        assert(nksim_world_set_joint_targets(world, targets, 2) == NKSIM_OK);
        step_world(world, 1);
        const double cosine = std::cos(elbow_angle);
        const double expected[2] = {0.3 * (2.77 + 2 * cosine), 0.3 * (0.5133333333333333 + cosine)};
        for (int index = 0; index < 2; ++index) {
            nksim_joint_state state{};
            state.struct_size = sizeof(state);
            assert(nksim_joint_get_state(world, ids[index], &state) == NKSIM_OK);
            if (std::abs(state.effort - expected[index]) >= 1e-5)
                std::fprintf(stderr, "articulated angle %.9g joint %d effort %.12g expected %.12g\n", elbow_angle, index, state.effort, expected[index]);
            assert(std::abs(state.effort - expected[index]) < 1e-5);
        }
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
    }
}

void saturated_servo_matches_effort_with_implicit_integration() {
    auto travel = [](bool servo) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.scene = scene;
        desc.fixed_timestep = 0.001;
        desc.physics_substeps = 1;
        desc.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
        auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
        auto rotor = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1);
        nksim_joint_desc joint{};
        joint.struct_size = sizeof(joint);
        joint.type = NKSIM_JOINT_REVOLUTE;
        joint.body_a = base;
        joint.body_b = rotor;
        joint.axis_a[2] = 1;
        joint.lower_limit = -1000;
        joint.upper_limit = 1000;
        joint.armature = 0.01;
        nksim_joint id = 0;
        assert(nksim_joint_create(world, &joint, &id) == NKSIM_OK);
        nksim_joint_target command{};
        command.struct_size = sizeof(command);
        command.joint = id;
        command.mode = servo ? NKSIM_JOINT_TARGET_SERVO : NKSIM_JOINT_TARGET_EFFORT;
        command.target = servo ? 100 : 1;
        command.max_force = 1;
        command.stiffness = 1000;
        command.damping = 10;
        assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
        step_world(world, 10);
        nksim_joint_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_joint_get_state(world, id, &state) == NKSIM_OK);
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
        return state.position;
    };
    auto effort = travel(false), servo = travel(true);
    assert(effort > 1e-12);
    assert(std::abs(servo - effort) < 1e-10);
}

namespace {

double falling_arm_angle(double armature, double damping, double friction_loss, int steps) {
    auto rig = make_arm_rig(armature, damping, friction_loss);
    step_world(rig.world, steps);
    const double angle = std::abs(arm_angle(rig));
    destroy_arm_rig(rig);
    return angle;
}

} // namespace

// A passive brake holds an unpowered arm, releases only after its mechanical
// delay, and applies after its coil drops. An undersized brake still slips.
void spring_applied_brake_holds_without_a_motor_target() {
    auto rig = make_arm_rig(0.0, 0.0, 0.0);
    assert(nksim_joint_configure_brake(rig.world, rig.joint, -1.0, 0.05, 0.03) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_joint_configure_brake(rig.world, rig.joint, 10.0, 0.05, 0.03) == NKSIM_OK);
    assert(nksim_joint_configure_brake(rig.world, rig.joint, 10.0, 0.05, 0.03) == NKSIM_ERROR_INVALID_STATE);
    nksim_joint_state contact{};
    contact.struct_size = sizeof(contact);
    auto released = [&]() {
        assert(nksim_joint_get_state(rig.world, rig.joint, &contact) == NKSIM_OK);
        assert((contact.flags & NKSIM_JOINT_BRAKE_CONFIGURED) != 0);
        return (contact.flags & NKSIM_JOINT_BRAKE_RELEASED) != 0;
    };
    assert(!released());
    // No actuator command at all: holding comes from friction, not servo PD.
    step_world(rig.world, 500);
    assert(std::abs(arm_angle(rig)) < 0.01);
    assert(nksim_joint_set_brake_release(rig.world, rig.joint, 2) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_joint_set_brake_release(rig.world, rig.joint, 1) == NKSIM_OK);
    step_world(rig.world, 20);
    assert(!released());
    assert(nksim_joint_set_brake_release(rig.world, rig.joint, 1) == NKSIM_OK);
    step_world(rig.world, 6);
    assert(released());
    step_world(rig.world, 150);
    assert(std::abs(arm_angle(rig)) > 0.15);
    assert(nksim_joint_set_brake_release(rig.world, rig.joint, 0) == NKSIM_OK);
    step_world(rig.world, 14);
    assert(released());
    step_world(rig.world, 2);
    assert(!released());
    assert(nksim_joint_set_state(rig.world, rig.joint, 0.0, 0.0) == NKSIM_OK);
    step_world(rig.world, 500);
    assert(std::abs(arm_angle(rig)) < 0.01);
    destroy_arm_rig(rig);

    auto undersized = make_arm_rig(0.0, 0.0, 0.0);
    assert(nksim_joint_configure_brake(undersized.world, undersized.joint, 1.0, 0.0, 0.0) == NKSIM_OK);
    step_world(undersized.world, 150);
    assert(std::abs(arm_angle(undersized)) > 0.1);
    destroy_arm_rig(undersized);
}

// Joint damping and armature slow a released arm (unit inertia about its
// centre, 1.25 kg m^2 about the hinge); friction loss above the gravity load
// holds it, apart from the creep MuJoCo's soft dry friction allows.
void joint_dynamics_reach_the_backend() {
    const double free_fall = falling_arm_angle(0.0, 0.0, 0.0, 150);
    assert(free_fall > 0.15);
    assert(falling_arm_angle(0.0, 5.0, 0.0, 150) < 0.8 * free_fall);
    assert(falling_arm_angle(0.5, 0.0, 0.0, 150) < 0.8 * free_fall);
    assert(falling_arm_angle(0.0, 0.0, 10.0, 500) < 0.01);
    assert(falling_arm_angle(0.0, 0.0, 0.0, 500) > 1.0);
}

namespace {

// A pressure-limited speed source builds contact effort without changing unloaded response.
nksim_joint_state run_speed_source(uint32_t mode, double ceiling, bool loaded, double upper = 1.0,
                                  uint32_t load_motion = NKSIM_MOTION_DYNAMIC, bool close_valve = false,
                                  bool carried_witness = false, uint32_t fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene; desc.fidelity = fidelity;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 2; desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const double floor_half[] = {2, 2, 0.1};
    nksim_shape floor_shape = 0;
    assert(nksim_shape_create_box(world, floor_half, &floor_shape) == NKSIM_OK);
    make_body(world, make_node_xyz(scene, 0, 0, -0.1), NKSIM_MOTION_STATIC, 0, floor_shape);
    const auto shape = make_box(world);
    const auto base = make_body(world, make_node_xyz(scene, -0.2, 0, 0.1), NKSIM_MOTION_STATIC, 0);
    const auto slider = make_body(world, make_node_xyz(scene, -0.2, 0, 0.1), NKSIM_MOTION_DYNAMIC, 100, shape);
    if (loaded) make_body(world, make_node_xyz(scene, 0, 0, 0.1), load_motion,
        load_motion == NKSIM_MOTION_DYNAMIC ? 100 : 0, shape);
    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc); joint_desc.type = NKSIM_JOINT_PRISMATIC;
    joint_desc.body_a = base; joint_desc.body_b = slider; joint_desc.axis_a[0] = 1;
    joint_desc.lower_limit = -1; joint_desc.upper_limit = upper; joint_desc.max_force = ceiling;
    nksim_joint joint = 0;
    assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);
    nksim_session witness_session = 0;
    nksim_object witness = 0;
    if (carried_witness) {
        // A held part refreshes derived positions before every actuator input,
        // even when it is far from the loaded drive. Exercise that path while
        // pressure compensation still has to carry a real contact load.
        nksim_session_desc session_desc{};
        session_desc.struct_size = sizeof(session_desc); session_desc.scene = scene; session_desc.world = world;
        assert(nksim_session_create(&session_desc, &witness_session) == NKSIM_OK);
        nksim_object_desc object{};
        object.struct_size = sizeof(object); object.motion_type = NKSIM_MOTION_DYNAMIC; object.mass = 0.1;
        object.shape.type = NKSIM_SHAPE_BOX;
        object.shape.parameters[0] = object.shape.parameters[1] = object.shape.parameters[2] = 0.01;
        object.pose.struct_size = sizeof(object.pose);
        object.pose.position[0] = 2.8; object.pose.position[2] = 1.1; object.pose.rotation[3] = 1;
        assert(nksim_session_create_object(witness_session, &object, &witness) == NKSIM_OK);
        nksim_pose offset{}; offset.struct_size = sizeof(offset);
        offset.position[0] = 3; offset.position[2] = 1; offset.rotation[3] = 1;
        assert(nksim_session_hold_object(witness_session, witness, base, &offset) == NKSIM_OK);
    }
    step_world(world, 200);
    nksim_joint_target target{};
    target.struct_size = sizeof(target); target.joint = joint; target.mode = mode;
    target.target = 0.01; target.max_force = ceiling;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
    step_world(world, 2000);
    nksim_joint_state state{}; state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
    if (close_valve) {
        const auto position = state.position;
        target.target = 0;
        assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
        step_world(world, 200);
        assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
        state.position -= position;
    }
    std::printf("speed source mode=%u load=%d ceiling=%g q=%g v=%g effort=%g\n",
        mode, loaded, ceiling, state.position, state.velocity, state.effort);
    if (witness_session) {
        nksim_body carrier = 0;
        assert(nksim_session_get_object_carrier(witness_session, witness, &carrier) == NKSIM_OK);
        assert(carrier == base);
        nksim_session_destroy(witness_session);
    }
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
    return state;
}

} // namespace

void pressure_limited_speed_source_carries_load_and_stalls_at_capacity() {
    for (bool loaded : {false, true}) {
        const auto physical = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, loaded);
        const auto ideal = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, loaded, 1.0,
            NKSIM_MOTION_DYNAMIC, false, false, NKSIM_FIDELITY_IDEAL);
        assert(physical.position == ideal.position && physical.velocity == ideal.velocity);
        assert(physical.effort == ideal.effort);
    }

    const auto unloaded = run_speed_source(NKSIM_JOINT_TARGET_VELOCITY, 2000, false);
    const auto source = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, false);
    assert(std::abs(source.position - unloaded.position) < 1e-9);
    assert(std::abs(source.velocity - unloaded.velocity) < 1e-9);
    const auto ordinary = run_speed_source(NKSIM_JOINT_TARGET_VELOCITY, 2000, true);
    const auto powered = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, true);
    assert(ordinary.velocity < 0.005);
    assert(std::abs(powered.velocity - 0.01) <= 0.0005);
    assert(std::abs(powered.effort) <= 2000.0001);
    const auto stalled = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 100, true, 1.0,
        NKSIM_MOTION_STATIC);
    assert(std::abs(stalled.velocity) < 0.0001);
    assert(std::abs(stalled.effort) <= 100.0001);
    const auto stopped = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, false, 0.005);
    assert(stopped.position < 0.0051);
    assert(std::abs(stopped.velocity) < 0.0001);
    const auto closed = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, false, 1.0,
        NKSIM_MOTION_DYNAMIC, true);
    assert(std::abs(closed.position) < 0.00001);
    assert(std::abs(closed.velocity) < 0.0001);
    assert(std::abs(closed.effort) <= 2000.0001);
}

// The nominal speed response is insufficient for an extraction stop envelope.
// Exercise a pressure-saturated neutral stop with known moving inertia and an
// adverse body load. This fixture has one translational DOF and no contacts;
// a complete press must separately establish its inertia/load envelope.
void neutral_flow_stop_respects_force_limited_travel(uint32_t integrator) {
    for (const double mass : {100.0, 1000.0}) {
        for (const uint32_t substeps : {1u, 4u}) {
            for (const int scans : {1, 2}) {
                constexpr double tick = 0.01, speed = 0.07, adverse_acceleration = 2.0;
                const double ceiling = mass * 2.5;
                const double deceleration = ceiling / mass - adverse_acceleration;
                nkscene_scene scene = 0;
                assert(nkscene_scene_create(&scene) == NKS_OK);
                nksim_world_desc desc{};
                desc.struct_size = sizeof(desc); desc.scene = scene;
                desc.fixed_timestep = tick; desc.physics_substeps = substeps; desc.integrator = integrator;
                desc.gravity[0] = -adverse_acceleration;
                nksim_world world = 0;
                assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
                const auto base = make_body(world, make_node_xyz(scene, 0, 0, 0), NKSIM_MOTION_STATIC, 0);
                const auto slider = make_body(world, make_node_xyz(scene, 0, 0, 0), NKSIM_MOTION_DYNAMIC, mass, make_box(world));
                nksim_joint_desc joint_desc{};
                joint_desc.struct_size = sizeof(joint_desc); joint_desc.type = NKSIM_JOINT_PRISMATIC;
                joint_desc.body_a = base; joint_desc.body_b = slider; joint_desc.axis_a[0] = 1;
                joint_desc.lower_limit = -10; joint_desc.upper_limit = 10; joint_desc.max_force = ceiling;
                nksim_joint joint = 0;
                assert(nksim_joint_create(world, &joint_desc, &joint) == NKSIM_OK);
                nksim_joint_target target{};
                target.struct_size = sizeof(target); target.joint = joint;
                target.mode = NKSIM_JOINT_TARGET_FLOW; target.target = -speed; target.max_force = ceiling;
                assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
                step_world(world, 200);
                nksim_joint_state state{}; state.struct_size = sizeof(state);
                assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
                assert(std::abs(state.velocity + speed) < 1e-8);
                const double release_position = state.position;
                step_world(world, scans); // Detection and output transport are not instantaneous.
                target.target = 0;
                assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
                double travel = 0, maximum_effort = 0;
                for (int step = 0; step < 100; ++step) {
                    step_world(world, 1);
                    assert(nksim_joint_get_state(world, joint, &state) == NKSIM_OK);
                    travel = std::max(travel, release_position - state.position);
                    maximum_effort = std::max(maximum_effort, std::abs(state.effort));
                }
                const double stopping = speed * speed / (2 * deceleration);
                const double bound = speed * scans * tick + stopping + speed * tick / substeps;
                assert(travel <= bound + 1e-9);
                assert(maximum_effort <= ceiling + 1e-6);
                assert(std::abs(state.velocity) < 1e-8);
                // Force saturation makes this materially longer than one substep.
                assert(travel > speed * scans * tick + stopping * 0.5);
                std::printf("neutral flow stop: integrator=%u mass=%g substeps=%u scans=%d travel=%g bound=%g\n",
                    integrator, mass, substeps, scans, travel, bound);
                nksim_world_destroy(world); nkscene_scene_destroy(scene);
            }
        }
    }
}

void pressure_source_resolves_contact_load_with_carried_geometry() {
    const auto powered = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, true, 1.0,
        NKSIM_MOTION_DYNAMIC, false, true);
    assert(std::abs(powered.velocity - 0.01) <= 0.0005);
    assert(std::abs(powered.effort) <= 2000.0001);
    const auto stalled = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 100, true, 1.0,
        NKSIM_MOTION_STATIC, false, true);
    assert(std::abs(stalled.velocity) < 0.0001);
    assert(std::abs(stalled.effort) <= 100.0001);
    const auto closed = run_speed_source(NKSIM_JOINT_TARGET_FLOW, 2000, false, 1.0,
        NKSIM_MOTION_DYNAMIC, true, true);
    assert(std::abs(closed.position) < 0.00001);
    assert(std::abs(closed.velocity) < 0.0001);
}

// Synthetic, fully authored references: no defaults or inferred drive data.
void cross_level_accelerating_pair(double stiffness, double timestep, uint32_t substeps) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = timestep;
    desc.physics_substeps = substeps;
    desc.fidelity = NKSIM_FIDELITY_PHYSICAL;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto leader_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    const auto follower_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[0] = 1.0;
    joint.lower_limit = -100.0;
    joint.upper_limit = 100.0;
    joint.max_force = 1000.0;
    nksim_joint source = 0, target = 0;
    joint.body_b = leader_body;
    assert(nksim_joint_create(world, &joint, &source) == NKSIM_OK);
    joint.body_b = follower_body;
    assert(nksim_joint_create(world, &joint, &target) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = source;
    coupling.follower = target;
    coupling.ratio = 1.0;
    coupling.stiffness = stiffness;
    coupling.damping_ratio = 0.0;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_joint_target push{};
    push.struct_size = sizeof(push);
    push.joint = source;
    push.mode = NKSIM_JOINT_TARGET_EFFORT;
    push.target = 20.0;
    push.max_force = 1000.0;
    assert(nksim_world_set_joint_targets(world, &push, 1) == NKSIM_OK);
    nksim_joint_state leader{}, follower{};
    leader.struct_size = follower.struct_size = sizeof(leader);
    const double h = timestep / substeps, acceleration = 10.0;
    const double r2 = (2.0 * stiffness) * h * h / 4.0;
    assert(r2 < 1.0);
    const double relative_bound = 10.0 / stiffness * (1.0 + 1.0 / std::sqrt(1.0 - r2));
    double peak_error = 0.0, peak_bound = 0.0;
    const double theta = 2.0 * std::asin(std::sqrt(r2));
    for (int tick = 1; tick <= 300; ++tick) {
        step_world(world, 1);
        assert(nksim_joint_get_state(world, source, &leader) == NKSIM_OK);
        assert(nksim_joint_get_state(world, target, &follower) == NKSIM_OK);
        const double t = tick * timestep;
        const double reference = 0.5 * acceleration * t * t;
        const double bound = relative_bound / 2.0 + acceleration * t * h / 2.0;
        const double n = tick * substeps;
        const double relative = 10.0 / stiffness *
            (1.0 - std::cos(n * theta) + std::tan(theta / 2.0) * std::sin(n * theta));
        const double center = reference + acceleration * t * h / 2.0;
        const double roundoff = 128.0 * std::numeric_limits<double>::epsilon() * n * n * (1.0 + center);
        nksim_body_state bodies[2]{};
        const nksim_body ids[] = {leader_body, follower_body};
        const double coordinates[] = {leader.position, follower.position};
        for (int i = 0; i < 2; ++i) {
            bodies[i].struct_size = sizeof(bodies[i]);
            assert(nksim_body_get_state(world, ids[i], &bodies[i]) == NKSIM_OK);
            const double error = std::abs(bodies[i].position[0] - reference);
            assert(error <= bound);
            const double predicted = center + (i == 0 ? 0.5 : -0.5) * relative;
            assert(std::abs(bodies[i].position[0] - predicted) <= roundoff);
            assert(std::abs(bodies[i].position[0] - coordinates[i]) <= roundoff);
            assert(std::abs(bodies[i].position[1]) <= roundoff);
            assert(std::abs(bodies[i].position[2]) <= roundoff);
            peak_error = std::max(peak_error, error);
            peak_bound = std::max(peak_bound, bound);
        }
    }
    std::printf("SF4 pair K=%.0f h=%.6g peak_geometry_error=%.9g derived_bound=%.9g m\n",
                stiffness, h, peak_error, peak_bound);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

void generic_coupled_drive_carries_its_load() {
    nkscene_scene scene = 0; assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 4; desc.gravity[2] = -9.81;
    nksim_world world = 0; assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    nksim_body_desc rotor{}; rotor.struct_size = sizeof(rotor); rotor.node = make_node(scene, 0.0);
    rotor.motion_type = NKSIM_MOTION_DYNAMIC; rotor.mass = 0.1; rotor.has_inertial_properties = 1;
    rotor.inertia_tensor[0] = rotor.inertia_tensor[4] = rotor.inertia_tensor[8] = 1e-4;
    nksim_body shaft = 0; assert(nksim_body_create(world, &rotor, &shaft) == NKSIM_OK);
    const auto load_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 20.0);
    nksim_joint_desc joint{}; joint.struct_size = sizeof(joint); joint.body_a = base;
    joint.body_b = shaft; joint.type = NKSIM_JOINT_REVOLUTE; joint.axis_a[2] = 1.0;
    joint.lower_limit = -100.0; joint.upper_limit = 100.0; joint.max_force = 3.0;
    nksim_joint motor = 0, load = 0; assert(nksim_joint_create(world, &joint, &motor) == NKSIM_OK);
    joint.body_b = load_body; joint.type = NKSIM_JOINT_PRISMATIC; joint.max_force = 1000.0;
    assert(nksim_joint_create(world, &joint, &load) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{}; coupling.struct_size = sizeof(coupling);
    coupling.leader = motor; coupling.follower = load; coupling.ratio = 0.002;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_joint_target target{}; target.struct_size = sizeof(target); target.joint = motor;
    target.mode = NKSIM_JOINT_TARGET_POSITION; target.max_force = 3.0;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
    step_world(world, 2000);
    nksim_joint_state drive{}, carried{}; drive.struct_size = carried.struct_size = sizeof(drive);
    assert(nksim_joint_get_state(world, motor, &drive) == NKSIM_OK);
    assert(nksim_joint_get_state(world, load, &carried) == NKSIM_OK);
    std::printf("generic coupled load: rotor=%g load=%g torque=%g expected=%g\n", drive.position, carried.position, drive.effort, 20.0 * 9.81 * coupling.ratio);
    assert(std::abs(drive.position) < 1e-4);
    assert(std::abs(carried.position) < 1e-5);
    assert(std::abs(drive.effort - 20.0 * 9.81 * coupling.ratio) < 1e-4);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

void generic_feedback_is_not_physical_reference_feedforward() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 1e-6; desc.physics_substeps = 1; desc.gravity[2] = 0.0;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    const auto carriage = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1);
    const auto arm = make_body(world, make_node_xyz(scene, 0, 1, 0), NKSIM_MOTION_DYNAMIC, 1);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint); joint.body_a = base; joint.body_b = carriage;
    joint.type = NKSIM_JOINT_PRISMATIC; joint.axis_a[0] = 1;
    joint.lower_limit = -2; joint.upper_limit = 2; joint.max_force = 100;
    nksim_joint slide = 0, turn = 0;
    assert(nksim_joint_create(world, &joint, &slide) == NKSIM_OK);
    joint.body_a = carriage; joint.body_b = arm; joint.type = NKSIM_JOINT_REVOLUTE;
    joint.axis_a[0] = 0; joint.axis_a[2] = 1; joint.anchor_b[1] = -1;
    assert(nksim_joint_create(world, &joint, &turn) == NKSIM_OK);
    nksim_joint_target targets[2]{};
    for (auto &target : targets) { target.struct_size = sizeof(target); target.max_force = 100; }
    targets[0].joint = slide; targets[0].mode = NKSIM_JOINT_TARGET_SERVO;
    targets[0].stiffness = 1000; targets[0].damping = 100;
    targets[1].joint = turn; targets[1].mode = NKSIM_JOINT_TARGET_POSITION; targets[1].target = 0.01;
    assert(nksim_world_set_joint_targets(world, targets, 2) == NKSIM_OK);
    step_world(world, 1);
    nksim_joint_state held{}; held.struct_size = sizeof(held);
    assert(nksim_joint_get_state(world, slide, &held) == NKSIM_OK);
    const double reference_effort = held.effort + targets[0].stiffness * held.position
        + targets[0].damping * held.velocity;
    std::printf("static hold: effort=%g N, reference residual=%g N\n", held.effort, reference_effort);
    std::fflush(stdout);
    assert(std::abs(reference_effort) < 1e-8);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

void held_light_shaft_drives_rigid_load() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.01; desc.physics_substeps = 1; desc.gravity[2] = 0;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    const auto load = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1);
    const auto shaft = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 0.0001);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint); joint.body_a = base;
    joint.type = NKSIM_JOINT_PRISMATIC; joint.axis_a[0] = 1;
    joint.lower_limit = -1; joint.upper_limit = 1; joint.max_force = 100;
    nksim_joint driven = 0, motor = 0;
    joint.body_b = load; assert(nksim_joint_create(world, &joint, &driven) == NKSIM_OK);
    joint.body_b = shaft; assert(nksim_joint_create(world, &joint, &motor) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling); coupling.leader = driven;
    coupling.follower = motor; coupling.ratio = 1;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    const double mass = 1.0001, stiffness = 100, omega = std::sqrt(stiffness / mass);
    nksim_joint_target target{};
    target.struct_size = sizeof(target); target.joint = motor; target.mode = NKSIM_JOINT_TARGET_SERVO;
    target.target = 0.1; target.stiffness = stiffness; target.damping = 2 * std::sqrt(stiffness * mass);
    target.max_force = 100;
    assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
    double residual = 0;
    nksim_joint_state a{}, b{}; a.struct_size = b.struct_size = sizeof(a);
    for (int step = 0; step < 100; ++step) {
        step_world(world, 1);
        assert(nksim_joint_get_state(world, driven, &a) == NKSIM_OK);
        assert(nksim_joint_get_state(world, motor, &b) == NKSIM_OK);
        residual = std::max(residual, std::abs(a.position - b.position));
    }
    const double predicted = target.target * (1 - (1 + omega) * std::exp(-omega));
    std::printf("light shaft: predicted=%g m, measured=%g m, ideal residual=%g m\n", predicted, a.position, residual);
    std::fflush(stdout);
    assert(std::abs(a.position - predicted) < 0.0001);
    assert(residual < 0.00001);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

void generic_axis_tracks_its_streamed_reference() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 10; desc.gravity[2] = 0;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    const auto moving = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint); joint.body_a = base; joint.body_b = moving;
    joint.type = NKSIM_JOINT_PRISMATIC; joint.axis_a[0] = 1;
    joint.lower_limit = -1; joint.upper_limit = 1; joint.max_force = 100;
    nksim_joint axis = 0;
    assert(nksim_joint_create(world, &joint, &axis) == NKSIM_OK);
    constexpr double speed = 0.1, dt = 0.001;
    nksim_joint_target target{};
    target.struct_size = sizeof(target); target.joint = axis;
    target.mode = NKSIM_JOINT_TARGET_POSITION; target.max_force = 100;
    target.velocity = target.end_velocity = speed; target.reference_duration = dt;
    for (int step = 0; step < 2000; ++step) {
        target.target = speed * step * dt; target.end_position = target.target + speed * dt;
        assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
        step_world(world, 1);
    }
    nksim_joint_state state{}; state.struct_size = sizeof(state);
    assert(nksim_joint_get_state(world, axis, &state) == NKSIM_OK);
    std::printf("generic ramp: old-law lag prediction=%g m, observed=%g m\n",
        2 * speed / (20 * 3.14159265358979323846) + speed * dt / 2, 0.2 - state.position);
    std::fflush(stdout);
    assert(std::abs(state.position - 0.2) < 0.00001);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

void generic_reference_reacts_on_physical_carriage() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 1e-6; desc.physics_substeps = 1; desc.gravity[2] = 0.0;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    const auto carriage = make_body(world, make_node(scene, 0), NKSIM_MOTION_DYNAMIC, 1);
    const auto arm = make_body(world, make_node_xyz(scene, 0, 1, 0), NKSIM_MOTION_DYNAMIC, 1);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint); joint.body_a = base; joint.body_b = carriage;
    joint.type = NKSIM_JOINT_PRISMATIC; joint.axis_a[0] = 1;
    joint.lower_limit = -2; joint.upper_limit = 2; joint.max_force = 100;
    nksim_joint slide = 0, turn = 0;
    assert(nksim_joint_create(world, &joint, &slide) == NKSIM_OK);
    joint.body_a = carriage; joint.body_b = arm; joint.type = NKSIM_JOINT_REVOLUTE;
    joint.axis_a[0] = 0; joint.axis_a[2] = 1; joint.anchor_b[1] = -1;
    assert(nksim_joint_create(world, &joint, &turn) == NKSIM_OK);
    nksim_joint_target targets[2]{};
    for (auto &target : targets) { target.struct_size = sizeof(target); target.max_force = 100; }
    targets[0].joint = slide; targets[0].mode = NKSIM_JOINT_TARGET_SERVO;
    targets[0].stiffness = 1000; targets[0].damping = 100;
    targets[1].joint = turn; targets[1].mode = NKSIM_JOINT_TARGET_POSITION; targets[1].target = 0.0;
    constexpr double acceleration = 0.2, duration = 0.001;
    targets[1].velocity = 0.0;
    targets[1].reference_duration = duration;
    targets[1].end_position = 0.5 * acceleration * duration * duration;
    targets[1].end_velocity = acceleration * duration;
    assert(nksim_world_set_joint_targets(world, targets, 2) == NKSIM_OK);
    step_world(world, 1);
    nksim_joint_state held{}; held.struct_size = sizeof(held);
    assert(nksim_joint_get_state(world, slide, &held) == NKSIM_OK);
    const double reference_effort = held.effort + targets[0].stiffness * held.position
        + targets[0].damping * held.velocity;
    std::printf("generic reference reaction: expected=-0.2 N, observed=%g N, reference=%g N\n", held.effort, reference_effort);
    std::fflush(stdout);
    assert(std::abs(reference_effort + acceleration) < 1e-8);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

void physical_reference_accelerates_generic_arm() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 10; desc.gravity[2] = 0;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0), NKSIM_MOTION_STATIC, 0);
    auto body = [&](double y) {
        nksim_body_desc value{};
        value.struct_size = sizeof(value); value.node = make_node_xyz(scene, 0, y, 0);
        value.motion_type = NKSIM_MOTION_DYNAMIC; value.mass = 1; value.has_inertial_properties = 1;
        value.inertia_tensor[0] = value.inertia_tensor[4] = value.inertia_tensor[8] = 0.01;
        nksim_body result = 0;
        assert(nksim_body_create(world, &value, &result) == NKSIM_OK);
        return result;
    };
    const auto carriage = body(0), arm = body(1);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint); joint.body_a = base; joint.body_b = carriage;
    joint.type = NKSIM_JOINT_PRISMATIC; joint.axis_a[0] = 1;
    joint.lower_limit = -2; joint.upper_limit = 2; joint.max_force = 100;
    nksim_joint slide = 0, turn = 0;
    assert(nksim_joint_create(world, &joint, &slide) == NKSIM_OK);
    joint.body_a = carriage; joint.body_b = arm; joint.type = NKSIM_JOINT_REVOLUTE;
    joint.axis_a[0] = 0; joint.axis_a[2] = 1; joint.anchor_b[1] = -1;
    assert(nksim_joint_create(world, &joint, &turn) == NKSIM_OK);
    constexpr double acceleration = 0.2, dt = 0.001, omega = 2 * 3.14159265358979323846 * 10;
    nksim_joint_target targets[2]{};
    for (auto &target : targets) { target.struct_size = sizeof(target); target.max_force = 100; }
    targets[0].joint = slide; targets[0].mode = NKSIM_JOINT_TARGET_SERVO;
    targets[0].stiffness = 1000; targets[0].damping = 100;
    targets[1].joint = turn; targets[1].mode = NKSIM_JOINT_TARGET_POSITION;
    for (int step = 0; step < 2000; ++step) {
        const double t = step * dt;
        targets[0].target = 0.5 * acceleration * t * t;
        targets[0].velocity = acceleration * t;
        targets[0].end_position = 0.5 * acceleration * (t + dt) * (t + dt);
        targets[0].end_velocity = acceleration * (t + dt);
        targets[0].reference_duration = dt;
        assert(nksim_world_set_joint_targets(world, targets, 2) == NKSIM_OK);
        step_world(world, 1);
    }
    nksim_joint_state held{}, mounted{};
    held.struct_size = mounted.struct_size = sizeof(held);
    assert(nksim_joint_get_state(world, slide, &held) == NKSIM_OK);
    assert(nksim_joint_get_state(world, turn, &mounted) == NKSIM_OK);
    const double missing_reference_error = acceleration / (1.01 * omega * omega);
    std::printf("mounted generic arm: missing-reference prediction=%g rad, observed=%g rad, effort=%g N m\n",
        missing_reference_error, mounted.position, mounted.effort);
    assert(std::abs(mounted.position) < missing_reference_error * 0.01);
    assert(std::abs(mounted.effort + acceleration) < 1e-5);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}

} // namespace mujoco_tests
