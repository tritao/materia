#include "mujoco_tests.hpp"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace mujoco_tests {

void coupled_prismatic_joints_use_equality_and_convex_collision() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 2;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    // MuJoCo simulates a coupling with a damping ratio as a spring, and says so.
    uint32_t features = 0;
    assert(nksim_world_get_features(world, &features) == NKSIM_OK && (features & NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS));
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto leader_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    const double vertices[] = {
        -0.1,-0.1,-0.1, 0.1,-0.1,-0.1, -0.1,0.1,-0.1, 0.1,0.1,-0.1,
        -0.1,-0.1,0.1, 0.1,-0.1,0.1, -0.1,0.1,0.1, 0.1,0.1,0.1};
    nksim_shape hull = 0;
    assert(nksim_shape_create_convex(world, vertices, 24, &hull) == NKSIM_OK);
    const auto follower_body = make_body(world, make_node(scene, 0.0),
                                         NKSIM_MOTION_DYNAMIC, 1.0, hull);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[0] = 1.0;
    joint.lower_limit = -1.0;
    joint.upper_limit = 1.0;
    joint.max_force = 100.0;
    nksim_joint source = 0, target = 0;
    joint.body_b = leader_body;
    assert(nksim_joint_create(world, &joint, &source) == NKSIM_OK);
    joint.body_b = follower_body;
    assert(nksim_joint_create(world, &joint, &target) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = source;
    coupling.follower = target;
    coupling.ratio = -2.0;
    coupling.offset = 0.1;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_joint_target command{};
    command.struct_size = sizeof(command);
    command.joint = source;
    command.mode = NKSIM_JOINT_TARGET_POSITION;
    command.target = 0.2;
    command.max_force = 100.0;
    assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
    step_world(world, 300);
    nksim_joint_state a{}, b{};
    a.struct_size = b.struct_size = sizeof(a);
    assert(nksim_joint_get_state(world, source, &a) == NKSIM_OK);
    assert(nksim_joint_get_state(world, target, &b) == NKSIM_OK);
    assert(std::abs(a.position) > 0.1);
    assert(std::abs(b.position + 2.0 * a.position - 0.1) < 0.02);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// Zero coupling stiffness denotes an ideal relation in RobotKit. It must stay
// rigid under pneumatic effort or a modeled motor spring, including a coarse stable motor step.
void rigid_coupling_holds_under_high_effort(bool modeled, uint32_t substeps,
    uint32_t fidelity, double stiffness) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fidelity = fidelity;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = substeps;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto left_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    const auto right_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[0] = 1.0;
    joint.lower_limit = -1.0;
    joint.upper_limit = 1.0;
    joint.max_force = 500.0;
    nksim_joint left = 0, right = 0;
    joint.body_b = left_body;
    assert(nksim_joint_create(world, &joint, &left) == NKSIM_OK);
    joint.body_b = right_body;
    assert(nksim_joint_create(world, &joint, &right) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = left;
    coupling.follower = right;
    coupling.ratio = -1.0;
    coupling.stiffness = stiffness;
    coupling.damping_ratio = stiffness > 0.0 ? 0.1 : 0.0;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_joint_target force{};
    force.struct_size = sizeof(force);
    force.joint = left;
    force.mode = modeled ? NKSIM_JOINT_TARGET_SERVO : NKSIM_JOINT_TARGET_EFFORT;
    force.target = modeled ? 0.3 : 500.0;
    // Synthetic authored hold: the two 1 kg masses reflect 2 kg to its shaft.
    force.stiffness = modeled ? 5000.0 : 0.0;
    force.damping = modeled ? 2.0 * std::sqrt(2.0 * force.stiffness) : 0.0;
    force.max_force = 500.0;
    assert(nksim_world_set_joint_targets(world, &force, 1) == NKSIM_OK);
    step_world(world, 4);
    nksim_joint_state left_state{}, right_state{};
    left_state.struct_size = right_state.struct_size = sizeof(left_state);
    assert(nksim_joint_get_state(world, left, &left_state) == NKSIM_OK);
    assert(nksim_joint_get_state(world, right, &right_state) == NKSIM_OK);
    assert(std::abs(left_state.position) > 0.05);
    assert(std::abs(right_state.position + left_state.position) < 0.001);
    nksim_joint_destroy(world, right);
    nksim_joint_destroy(world, left);
    nksim_body_destroy(world, right_body);
    nksim_body_destroy(world, left_body);
    nksim_body_destroy(world, base);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

namespace {

// A soft coupling rings as its damping ratio says. A body of mass 1 kg follows another through a spring of 400 N/m
// (the coupling's stiffness) while a force of 20 N pushes the leader: the follower lags behind it, settling to a
// constant lag (F / 2k, the pair accelerating together) after ringing about it. With a damping ratio of 0.1 the lag
// overshoots its final value by tens of percent; with the ratio left unset, the default, it is critically damped
// and hardly does.
double coupling_overshoot(double damping_ratio, bool ideal = false, double stiffness = 400.0) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.002;
    desc.physics_substeps = 4;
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
    coupling.damping_ratio = damping_ratio;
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
    double peak = 0.0, settled = 0.0;
    const int ticks = 600, tail = 40;
    for (int tick = 0; tick < ticks; ++tick) {
        step_world(world, 1);
        assert(nksim_joint_get_state(world, source, &leader) == NKSIM_OK);
        assert(nksim_joint_get_state(world, target, &follower) == NKSIM_OK);
        const double lag = leader.position - follower.position;
        peak = std::max(peak, lag);
        if (tick >= ticks - tail) settled += lag / tail;
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    if (ideal) return std::abs(settled) + std::abs(peak);
    assert(settled > 0.0);
    return peak / settled - 1.0;
}

} // namespace

void a_coupling_rings_as_its_damping_ratio_says() {
    // Any stiffness makes the coupling a spring, and the damping ratio says how it rings. Only a stiffness of zero is an
    // ideal constraint, which keeps the follower at the leader's side: no lag at all.
    const double ideal = coupling_overshoot(0.1, true, 0.0), ringing = coupling_overshoot(0.1);
    assert(ideal < 0.05);
    assert(ringing > 0.5);
    // A spring with no damping rings further than a damped one: zero is no damping, not "unstated".
    assert(coupling_overshoot(0.0) > ringing);
    nksim_joint_coupling_desc invalid{};
    invalid.struct_size = sizeof(invalid);
    invalid.damping_ratio = -1.0;
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 2;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    assert(nksim_joint_couple(world, &invalid) != NKSIM_OK);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// A stiff coupling is a spring too: a vertical follower of 10 kg on a 100 kN/m coupling hangs m g / K below where its
// leader (held by its drive) puts it, about a millimetre, whatever the damping ratio of the steel it is made of.
void a_vertical_follower_sags_by_its_weight_over_the_stiffness() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.002;
    desc.physics_substeps = 4;
    desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const double mass = 10.0, stiffness = 1.0e5;
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto leader_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    const auto follower_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, mass);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[2] = 1.0;
    joint.lower_limit = -10.0;
    joint.upper_limit = 10.0;
    joint.max_force = 10000.0;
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
    coupling.damping_ratio = 0.03;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_joint_target hold{};
    hold.struct_size = sizeof(hold);
    hold.joint = source;
    hold.mode = NKSIM_JOINT_TARGET_POSITION;
    hold.target = 0.0;
    hold.max_force = 10000.0;
    assert(nksim_world_set_joint_targets(world, &hold, 1) == NKSIM_OK);
    step_world(world, 2000);
    nksim_joint_state leader{}, follower{};
    leader.struct_size = follower.struct_size = sizeof(leader);
    assert(nksim_joint_get_state(world, source, &leader) == NKSIM_OK);
    assert(nksim_joint_get_state(world, target, &follower) == NKSIM_OK);
    const double sag = leader.position - follower.position, expected = mass * 9.81 / stiffness;
    std::printf("vertical follower sag %.6g m against m g / K = %.6g m\n", sag, expected);
    assert(std::abs(sag - expected) < 0.02 * expected);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// A joint's bias force (a counterbalance) acts with no drive: one equal to the weight of a vertical slide floats it, and
// a computed-torque hold supplies only the rest of the weight, which is all the joint reports as its effort.
void a_bias_force_carries_its_share_of_the_weight() {
    for (const bool held : {false, true}) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.scene = scene;
        desc.fixed_timestep = 0.002;
        desc.physics_substeps = 4;
        desc.gravity[2] = -9.81;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
        const double mass = 10.0, share = held ? 0.9 : 1.0;
        const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
        const auto slide = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, mass);
        nksim_joint_desc joint{};
        joint.struct_size = sizeof(joint);
        joint.type = NKSIM_JOINT_PRISMATIC;
        joint.body_a = base;
        joint.body_b = slide;
        joint.axis_a[2] = 1.0;
        joint.lower_limit = -10.0;
        joint.upper_limit = 10.0;
        joint.max_force = held ? 1000.0 : -1.0;
        joint.bias_force = share * mass * 9.81;
        nksim_joint handle = 0;
        assert(nksim_joint_create(world, &joint, &handle) == NKSIM_OK);
        if (held) {
            nksim_joint_target hold{};
            hold.struct_size = sizeof(hold);
            hold.joint = handle;
            hold.mode = NKSIM_JOINT_TARGET_POSITION;
            hold.target = 0.0;
            hold.max_force = 1000.0;
            assert(nksim_world_set_joint_targets(world, &hold, 1) == NKSIM_OK);
        }
        step_world(world, 1000);
        nksim_joint_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_joint_get_state(world, handle, &state) == NKSIM_OK);
        std::printf("bias force %.4g N: slide at %.3g m, drive effort %.4g N\n", joint.bias_force, state.position, state.effort);
        assert(std::abs(state.position) < 1e-6);
        assert(std::abs(state.effort - (1.0 - share) * mass * 9.81) < 1e-3 * mass * 9.81);
        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
    }
}

// A counterbalanced vertical slide on a servo-held screw: the bias carries nearly all the weight, the servo the rest.
void a_counterbalanced_screw_axis_holds_still() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 4;
    desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const double mass = 138.7, lead = 0.032;
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto screw_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
    const auto head = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, mass);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_REVOLUTE;
    joint.body_a = base;
    joint.body_b = screw_body;
    joint.axis_a[2] = 1.0;
    joint.lower_limit = -1e9;
    joint.upper_limit = 1e9;
    joint.max_force = 16.2;
    joint.armature = 0.0016;
    nksim_joint screw = 0, z = 0;
    assert(nksim_joint_create(world, &joint, &screw) == NKSIM_OK);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_b = head;
    joint.lower_limit = -0.45;
    joint.upper_limit = 0.0;
    joint.max_force = 0.0;
    joint.armature = 0.0;
    joint.bias_force = 1359.05;
    assert(nksim_joint_create(world, &joint, &z) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = screw;
    coupling.follower = z;
    coupling.ratio = lead / (2.0 * M_PI);
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    nksim_joint_target hold{};
    hold.struct_size = sizeof(hold);
    hold.joint = screw;
    hold.mode = NKSIM_JOINT_TARGET_SERVO;
    hold.max_force = 16.2;
    hold.stiffness = 1620.0;
    hold.damping = 16.2;
    assert(nksim_world_set_joint_targets(world, &hold, 1) == NKSIM_OK);
    for (int tick = 0; tick < 200; ++tick) {
        step_world(world, 1);
        nksim_joint_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_joint_get_state(world, z, &state) == NKSIM_OK);
        if (tick < 12 || std::abs(state.position) > 1e-5)
            std::printf("counterbalanced tick %d: z %.3g m, v %.3g m/s\n", tick, state.position, state.velocity);
        assert(std::abs(state.position) < 1e-5);
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// A joint held by a position target rides on a parent that something else accelerates: the hold's inverse dynamics
// include the parent's motion, so the held joint stays where it is held on it (a drawbar in a spindle on a moving Z).
void a_held_joint_rides_an_accelerating_parent() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = 4;
    desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto carriage = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 100.0);
    const auto rod = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 0.4);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.body_b = carriage;
    joint.axis_a[2] = 1.0;
    joint.lower_limit = -10.0;
    joint.upper_limit = 10.0;
    joint.max_force = 5000.0;
    nksim_joint slide = 0, held = 0;
    assert(nksim_joint_create(world, &joint, &slide) == NKSIM_OK);
    joint.body_a = carriage;
    joint.body_b = rod;
    joint.max_force = 0.0;
    assert(nksim_joint_create(world, &joint, &held) == NKSIM_OK);
    // The carriage falls at 5 m/s^2 beyond gravity's pull (an effort, not a computed-torque target); the rod is held.
    nksim_joint_target targets[2]{};
    for (auto &target : targets) target.struct_size = sizeof(target);
    targets[0].joint = slide;
    targets[0].mode = NKSIM_JOINT_TARGET_EFFORT;
    targets[0].target = 100.4 * (9.81 - 5.0);
    targets[0].max_force = 5000.0;
    targets[1].joint = held;
    targets[1].mode = NKSIM_JOINT_TARGET_POSITION;
    targets[1].target = 0.0;
    assert(nksim_world_set_joint_targets(world, targets, 2) == NKSIM_OK);
    step_world(world, 20);
    nksim_joint_state carried{}, rod_state{};
    carried.struct_size = rod_state.struct_size = sizeof(carried);
    assert(nksim_joint_get_state(world, slide, &carried) == NKSIM_OK);
    assert(nksim_joint_get_state(world, held, &rod_state) == NKSIM_OK);
    std::printf("held joint on a carriage %.3g m down: %.3g m off its hold\n", carried.position, rod_state.position);
    assert(carried.position < -0.5 * 5.0 * 0.2 * 0.2 * 0.9);
    assert(std::abs(rod_state.position) < 1e-5);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

// A speed amplifier must carry gravity through its transmission, in either declaration direction.
// The belt remains elastic: load sag is physical, but stopped shafts must not creep indefinitely.
void velocity_drive_carries_a_compliant_transmission_load() {
    for (bool inverse : {false, true}) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc); desc.scene = scene;
        desc.fixed_timestep = 0.001; desc.physics_substeps = 4; desc.gravity[2] = -9.81;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
        const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
        const auto rotor = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
        const auto load = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 10.0);
        nksim_joint_desc joint{};
        joint.struct_size = sizeof(joint); joint.type = NKSIM_JOINT_PRISMATIC; joint.body_a = base;
        joint.lower_limit = -10.0; joint.upper_limit = 10.0; joint.max_force = 1000.0;
        joint.body_b = rotor; joint.axis_a[0] = 1.0;
        nksim_joint motor = 0, spindle = 0;
        assert(nksim_joint_create(world, &joint, &motor) == NKSIM_OK);
        joint.body_b = load; joint.axis_a[0] = 0.0; joint.axis_a[2] = 1.0;
        assert(nksim_joint_create(world, &joint, &spindle) == NKSIM_OK);
        nksim_joint_coupling_desc coupling{};
        coupling.struct_size = sizeof(coupling);
        coupling.leader = inverse ? spindle : motor; coupling.follower = inverse ? motor : spindle;
        coupling.ratio = inverse ? -0.5 : -2.0;
        coupling.stiffness = inverse ? 4e5 : 1e5; coupling.damping_ratio = 1.0;
        assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
        nksim_joint_target command{};
        command.struct_size = sizeof(command); command.joint = motor;
        command.mode = NKSIM_JOINT_TARGET_VELOCITY; command.max_force = 1000.0;
        for (double speed : {0.0, 0.05, -0.05, 0.0}) {
            command.target = speed;
            assert(nksim_world_set_joint_targets(world, &command, 1) == NKSIM_OK);
            step_world(world, 1000);
            nksim_joint_state driven{}, measured{};
            driven.struct_size = measured.struct_size = sizeof(driven);
            assert(nksim_joint_get_state(world, motor, &driven) == NKSIM_OK);
            assert(nksim_joint_get_state(world, spindle, &measured) == NKSIM_OK);
            std::printf("belt velocity inverse=%d target=%g motor=%g load=%g effort=%g\n",
                inverse, speed, driven.velocity, measured.velocity, driven.effort);
            assert(std::abs(driven.velocity - speed) < 1e-5);
            assert(std::abs(measured.velocity + 2.0 * speed) < 2e-5);
            assert(std::abs(measured.position + 2.0 * driven.position + 98.1 / 1e5) < 2e-5);
            assert(std::abs(driven.effort) <= 1000.0001);
        }
        nksim_world_destroy(world); nkscene_scene_destroy(scene);
    }
}

namespace {

// A carriage on a belt rings at the belt's frequency. The motor (a light joint held by its drive) pulls a carriage of
// known mass through a coupling of known stiffness; a step of the motor's command makes the carriage swing, and its
// frequency must be sqrt(k / m) / 2 pi and its decay the damping ratio's. The motor's coordinate is the carriage's
// scaled by `ratio` (a pulley turning `ratio` radians for each metre of belt), so the coupling's follower-coordinate
// stiffness is k / ratio^2.
struct BeltRing {
    double frequency; // Hz, undamped (the damped one corrected by the measured ratio)
    double damping_ratio;
    int crossings;
};

BeltRing belt_ring(double mass, double stiffness, double damping_ratio, double ratio, uint32_t motor_type,
                   double timestep, uint32_t substeps, double follower_mass, double servo_stiffness,
                   bool position_law = false, double station = 0.0,
                   uint32_t integrator = NKSIM_INTEGRATOR_DEFAULT) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = timestep;
    desc.physics_substeps = substeps;
    desc.integrator = integrator;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto carriage_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, mass);
    const auto motor_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, follower_mass);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[0] = 1.0;
    joint.lower_limit = position_law ? -0.45 : -100.0;
    joint.upper_limit = position_law ? 0.45 : 100.0;
    joint.max_force = 1.0e5;
    nksim_joint carriage = 0, motor = 0;
    joint.body_b = carriage_body;
    assert(nksim_joint_create(world, &joint, &carriage) == NKSIM_OK);
    joint.lower_limit = -100.0; joint.upper_limit = 100.0;
    joint.body_b = motor_body;
    joint.type = motor_type;
    assert(nksim_joint_create(world, &joint, &motor) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = carriage;
    coupling.follower = motor;
    coupling.ratio = ratio;
    coupling.stiffness = stiffness / (ratio * ratio);
    coupling.damping_ratio = damping_ratio;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    if (position_law) {
        nksim_coupling_law_desc law{};
        law.struct_size = sizeof(law); law.leader = carriage; law.follower = motor; law.spring_count = 2;
        for (int spring = 0; spring < 2; ++spring) {
            law.compliance[spring] = 0.5 * ratio * ratio / 1000.0;
            law.coordinate_count[spring] = 1;
            law.coordinate_joint[spring * NKSIM_MAX_COMPLIANCE_COORDINATES] = carriage;
            law.gradient[spring * NKSIM_MAX_COMPLIANCE_COORDINATES] = (spring == 0 ? 1.0 : -1.0) * ratio * ratio / 1000.0;
        }
        assert(nksim_joint_set_coupling_law(world, &law) == NKSIM_OK);
        auto invalid = law; invalid.compliance[0] = 0.0;
        assert(nksim_joint_set_coupling_law(world, &invalid) == NKSIM_ERROR_INVALID_ARGUMENT);
        // A refused physical pose must not retain a partial stiffness-gradient force when repaired.
        assert(nksim_joint_set_state(world, carriage, 0.6, 0.0) == NKSIM_OK);
        nksim_step_result rejected{}; rejected.struct_size = sizeof(rejected);
        assert(nksim_world_step(world, &rejected) == NKSIM_ERROR_BACKEND);
        // The failed replacement and failed step must leave the original law intact.
        assert(nksim_joint_set_state(world, carriage, station, 0.0) == NKSIM_OK);
        assert(nksim_joint_set_state(world, motor, station * ratio, 0.0) == NKSIM_OK);
    }
    // The drive moves the belt a millimetre in four milliseconds and holds. Its stiffness (in the carriage's metres) is
    // in series with the belt's.
    const double distance = position_law ? 1.0e-4 : 1.0e-3;
    const double step = distance * ratio;
    nksim_joint_target hold{};
    hold.struct_size = sizeof(hold);
    hold.joint = motor;
    hold.mode = NKSIM_JOINT_TARGET_SERVO;
    hold.target = station * ratio;
    hold.end_position = station * ratio + step;
    hold.reference_duration = 0.004;
    hold.max_force = 1.0e5;
    hold.stiffness = servo_stiffness / (ratio * ratio);
    hold.damping = 2.0 * std::sqrt(hold.stiffness * follower_mass);
    assert(nksim_world_set_joint_targets(world, &hold, 1) == NKSIM_OK);
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    std::vector<double> position;
    const int ticks = static_cast<int>(0.6 / timestep);
    for (int tick = 0; tick < ticks; ++tick) {
        step_world(world, 1);
        assert(nksim_joint_get_state(world, carriage, &state) == NKSIM_OK);
        position.push_back(state.position - station - distance);
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    // Upward crossings of the rest position give the period; the first two peaks of the same sign give the decay.
    std::vector<double> up;
    for (size_t index = 1; index < position.size(); ++index)
        if (position[index - 1] < 0.0 && position[index] >= 0.0)
            up.push_back((static_cast<double>(index - 1) + -position[index - 1] / (position[index] - position[index - 1])) * timestep);
    BeltRing ring{0.0, 0.0, static_cast<int>(up.size())};
    if (up.size() < 3) return ring;
    const double period = (up[2] - up[0]) / 2.0;
    double peaks[2] = {0.0, 0.0};
    for (int run = 0; run < 2; ++run)
        for (size_t index = 0; index < position.size(); ++index) {
            const double time = static_cast<double>(index) * timestep;
            if (time >= up[run] && time < up[run + 1]) peaks[run] = std::max(peaks[run], position[index]);
        }
    const double decrement = std::log(peaks[0] / peaks[1]);
    ring.damping_ratio = decrement / std::sqrt(4.0 * M_PI * M_PI + decrement * decrement);
    ring.frequency = 1.0 / period / std::sqrt(1.0 - ring.damping_ratio * ring.damping_ratio);
    return ring;
}

} // namespace

void belt_stiffness_follows_physical_span_lengths() {
    for (double station : {-0.4, 0.0, 0.4}) {
        const double q = station + 1e-4;
        const double k = 1000.0 * (1.0 / (0.5 + q) + 1.0 / (0.5 - q));
        const double servo = 1e7, effective = k * servo / (k + servo);
        const double expected = std::sqrt(effective) / (2 * M_PI);
        double previous = 0.0;
        for (uint32_t substeps : {16u, 32u}) {
            const auto ring = belt_ring(1.0, 4000.0, 0.1, -10.0, NKSIM_JOINT_PRISMATIC, 0.001, substeps, 0.02, servo, true, station);
            std::fprintf(stderr,"position belt q=%g: %g Hz, expected %g, damping %g\n", station, ring.frequency, expected, ring.damping_ratio);
            assert(ring.crossings >= 3);
            assert(std::abs(ring.frequency / expected - 1.0) < 0.015);
            assert(std::abs(ring.damping_ratio - 0.1) < 0.02);
            if (previous > 0.0) assert(std::abs(ring.frequency / previous - 1.0) < 0.005);
            previous = ring.frequency;
        }
    }
}

void a_belt_carriage_rings_at_its_belt_frequency() {
    // The printer's belts: 84,238 N/m under a carriage of 0.748 kg (53 Hz) or a gantry of 1.806 kg (34 Hz), damping 0.1.
    // The pulley is a light joint held by a drive of 2 MN/m, a step of 62.5 us: its stiffness is in series with the belt.
    const double stiffness = 84238.0, servo = 2.0e6, series = stiffness * servo / (stiffness + servo);
    for (const double mass : {0.748, 1.806}) {
        // The same belt under a pulley of 20 g and one of 200 g: the force is the belt's, not the bodies'.
        for (const double pulley : {0.02, 0.2}) {
            const double expected = std::sqrt(series / mass) / (2.0 * M_PI);
            const auto ring = belt_ring(mass, stiffness, 0.1, 1.0, NKSIM_JOINT_PRISMATIC, 0.001, 16, pulley, servo);
            std::fprintf(stderr, "belt ring: %.3f kg on %.0f N/m under %.2f kg: %.2f Hz (expected %.2f), damping %.3f (expected 0.1)\n",
                         mass, stiffness, pulley, ring.frequency, expected, ring.damping_ratio);
            assert(ring.crossings >= 3);
            assert(std::abs(ring.frequency / expected - 1.0) < 0.03);
            assert(std::abs(ring.damping_ratio - 0.1) < 0.02);
        }
    }
}

// Implicit integration steps at the pace of the carriage, not of the pulley the drive holds, and neither slows the belt's
// vibration nor damps it more than the belt does: a step many periods of the pulley long still rings as the belt.
void a_belt_rings_the_same_in_implicit_steps_of_its_load() {
    const double stiffness = 84238.0, servo = 2.0e6, series = stiffness * servo / (stiffness + servo);
    for (const double pulley : {0.0002, 0.02, 0.2}) {
        const double mass = 1.806, expected = std::sqrt(series / mass) / (2.0 * M_PI);
        for (const double timestep : {0.0005, 0.001, 0.004}) {
            const auto ring = belt_ring(mass, stiffness, 0.1, 1.0, NKSIM_JOINT_PRISMATIC, timestep, 1, pulley, servo,
                false, 0.0, NKSIM_INTEGRATOR_DISCRETE);
            std::fprintf(stderr, "implicit belt ring: step %g s, pulley %.4f kg: %.2f Hz (expected %.2f), damping %.3f (expected 0.1)\n",
                         timestep, pulley, ring.frequency, expected, ring.damping_ratio);
            assert(ring.crossings >= 3);
            assert(std::abs(ring.frequency / expected - 1.0) < 0.05);
            assert(std::abs(ring.damping_ratio - 0.1) < 0.03);
        }
    }
    for (const double station : {-0.4, 0.0}) {
        const double q = station + 1e-4, k = 1000.0 * (1.0 / (0.5 + q) + 1.0 / (0.5 - q));
        const double expected = std::sqrt(k * 1e7 / (k + 1e7)) / (2 * M_PI);
        const auto ring = belt_ring(1.0, 4000.0, 0.1, -10.0, NKSIM_JOINT_PRISMATIC, 0.002, 1, 0.02, 1e7, true, station,
            NKSIM_INTEGRATOR_DISCRETE);
        std::fprintf(stderr, "implicit position belt q=%g: %g Hz, expected %g, damping %g\n", station, ring.frequency, expected, ring.damping_ratio);
        assert(ring.crossings >= 3);
        assert(std::abs(ring.frequency / expected - 1.0) < 0.05);
        assert(std::abs(ring.damping_ratio - 0.1) < 0.03);
    }
}

namespace {

// How far a load strays from the streamed move of the light shaft that holds it through a rigid coupling, metres, and how
// far the two slip. The hold is a stepper's: critically damped on all it carries, so the bare shaft relaxes under it
// `reflected / shaft` times faster than the load can move.
struct RigidDrive {
    std::vector<double> load;
    double slip;
};

RigidDrive rigidly_driven_load(uint32_t integrator, uint32_t substeps, double mass, double shaft_inertia, double per_metre,
                               double stiffness, bool shaft_leads) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = substeps;
    desc.integrator = integrator;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[0] = 1.0;
    joint.lower_limit = -1.0e4;
    joint.upper_limit = 1.0e4;
    joint.max_force = 1.0e6;
    nksim_joint load = 0, shaft = 0;
    joint.body_b = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, mass);
    assert(nksim_joint_create(world, &joint, &load) == NKSIM_OK);
    joint.body_b = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, shaft_inertia);
    assert(nksim_joint_create(world, &joint, &shaft) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = shaft_leads ? shaft : load;
    coupling.follower = shaft_leads ? load : shaft;
    coupling.ratio = shaft_leads ? 1.0 / per_metre : per_metre;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    const double carried = shaft_inertia + mass / (per_metre * per_metre);
    const auto position = [&](double time) { return 0.02 * per_metre * (1.0 - std::cos(4.0 * M_PI * time)); };
    const auto velocity = [&](double time) { return 0.08 * M_PI * per_metre * std::sin(4.0 * M_PI * time); };
    RigidDrive result{{}, 0.0};
    for (int tick = 0; tick < 50; ++tick) {
        nksim_joint_target target{};
        target.struct_size = sizeof(target);
        target.joint = shaft;
        target.mode = NKSIM_JOINT_TARGET_SERVO;
        target.target = position(tick * 0.01);
        target.velocity = velocity(tick * 0.01);
        target.end_position = position((tick + 1) * 0.01);
        target.end_velocity = velocity((tick + 1) * 0.01);
        target.reference_duration = 0.01;
        target.max_force = 1.0e6;
        target.stiffness = stiffness;
        target.damping = 2.0 * std::sqrt(stiffness * carried);
        assert(nksim_world_set_joint_targets(world, &target, 1) == NKSIM_OK);
        step_world(world, 1);
        result.load.push_back(joint_state_of(world, load).position);
        result.slip = std::max(result.slip,
            std::abs(result.load.back() - joint_state_of(world, shaft).position / per_metre));
    }
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return result;
}

} // namespace

// A rack, screw or cable without stretch makes the shaft and its load one body, so implicit steps at the pace of the load
// carry it where steps that resolve the bare shaft do, and closer the finer they are.
void a_light_shaft_moves_its_rigid_load_in_implicit_steps() {
    struct Drive { const char *name; double mass, shaft_inertia, per_metre, stiffness; bool shaft_leads; };
    for (const Drive &drive : {Drive{"rack", 1630.0, 5.0e-3, 100.0, 1.03e4, false},
                               Drive{"rack led by its shaft", 1630.0, 5.0e-3, 100.0, 1.03e4, true},
                               Drive{"screw", 435.0, 5.0e-3, 1256.0, 1.03e4, false}}) {
        const auto run = [&](uint32_t integrator, uint32_t substeps) {
            return rigidly_driven_load(integrator, substeps, drive.mass, drive.shaft_inertia, drive.per_metre,
                                       drive.stiffness, drive.shaft_leads);
        };
        const auto resolved = run(NKSIM_INTEGRATOR_IMPLICIT_FAST, 4000);
        const auto stray = [&](const RigidDrive &drive_run) {
            double worst = 0.0;
            for (size_t index = 0; index < resolved.load.size(); ++index)
                worst = std::max(worst, std::abs(drive_run.load[index] - resolved.load[index]));
            return worst;
        };
        double previous = 0.0;
        for (const uint32_t substeps : {20u, 40u, 80u}) {
            const auto implicit = run(NKSIM_INTEGRATOR_DISCRETE, substeps);
            const double worst = stray(implicit);
            std::fprintf(stderr, "implicit %s: %u steps, strays %.3f um, slips %.4f um\n", drive.name, substeps,
                         worst * 1e6, implicit.slip * 1e6);
            assert(worst < 1.0e-6);
            assert(implicit.slip < 0.05e-6);
            // First-order convergence, down to the reference's own error.
            if (previous > 0.0) assert(worst < 0.7 * previous || worst < 0.05e-6);
            previous = worst;
        }
    }
}

namespace {

// How fast a load hanging from a spring creeps, metres a second, once the brake on the shaft that lifts it has applied.
double braked_load_creep(uint32_t integrator, uint32_t substeps, uint32_t noslip_iterations) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 0.01;
    desc.physics_substeps = substeps;
    desc.integrator = integrator;
    desc.gravity[2] = -9.81;
    desc.noslip_iterations = noslip_iterations;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);
    const auto base = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_STATIC, 0.0);
    const auto load_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 10.0);
    const auto shaft_body = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 0.05);
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.lower_limit = -100.0;
    joint.upper_limit = 100.0;
    joint.max_force = 1.0e5;
    nksim_joint load = 0, shaft = 0;
    joint.body_b = load_body;
    joint.axis_a[2] = 1.0;
    assert(nksim_joint_create(world, &joint, &load) == NKSIM_OK);
    joint.body_b = shaft_body;
    joint.axis_a[2] = 0.0;
    joint.axis_a[0] = 1.0;
    assert(nksim_joint_create(world, &joint, &shaft) == NKSIM_OK);
    nksim_joint_coupling_desc coupling{};
    coupling.struct_size = sizeof(coupling);
    coupling.leader = load;
    coupling.follower = shaft;
    coupling.ratio = 1.0;
    coupling.stiffness = 1.0e5;
    coupling.damping_ratio = 0.1;
    assert(nksim_joint_couple(world, &coupling) == NKSIM_OK);
    assert(nksim_joint_configure_brake(world, shaft, 400.0, 0.0, 0.0) == NKSIM_OK);
    step_world(world, 200);
    const double settled = joint_state_of(world, load).position;
    step_world(world, 100);
    const double creep = joint_state_of(world, load).position - settled;
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return creep;
}

} // namespace

// The no-slip pass has to see the spring between the shaft and its load, or the brake holds against a motion the step
// does not make and the load sinks.
void a_brake_holds_a_load_through_a_spring() {
    for (const auto integrator : {NKSIM_INTEGRATOR_IMPLICIT_FAST, NKSIM_INTEGRATOR_DISCRETE})
        for (const uint32_t substeps : {5u, 20u, 80u})
            assert(std::abs(braked_load_creep(integrator, substeps, 100)) < 1e-9);
}

// A rotating screwdriver spindle and the screw slide form a helical pair. The
// screw stays dynamic, so a workpiece contact closes the reaction path through
// the lead coupling and back into the spindle actuator: the torque-limited
// spindle stalls with the screw seated, and the plate carries 2 pi torque / lead.
//
// Both the thread and the steel contact state their stiffness. MuJoCo scales a
// soft constraint's impedance by the effective mass it acts on, and here that
// is a 10 g screw: an unstiffened coupling slips by millimetres under tens of
// newtons and a default contact lets the screw sink through the plate. A stiff
// thread spring on a bare 10 g body is too fast for the step and chatters, so
// the slide carries armature: a tenth of the spindle inertia that a rigid
// thread reflects onto the screw axis (I / ratio^2), which adds a tenth to the
// spindle's own effective inertia.
void physical_screw_lead_transmits_workpiece_reaction() {
    const double timesteps[] = {0.001, 0.002};
    for (const double timestep : timesteps) {
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.scene = scene;
        desc.fixed_timestep = timestep;
        desc.physics_substeps = 8;
        desc.gravity[2] = 0.0;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);

        const double plate_half_extents[] = {0.05, 0.05, 0.002};
        nksim_shape plate_shape = 0;
        assert(nksim_shape_create_box(world, plate_half_extents, &plate_shape) == NKSIM_OK);
        // The stiffest contact MuJoCo keeps stable: a time constant of two substeps.
        nksim_surface steel{};
        steel.struct_size = sizeof(steel);
        steel.friction_dimensions = 3;
        steel.friction[0] = 0.15;
        steel.contact_time_constant = 2.0 * timestep / 8.0;
        steel.contact_damping_ratio = 1.0;
        assert(nksim_shape_set_surface(world, plate_shape, &steel) == NKSIM_OK);
        const auto plate = make_body(world, make_node_xyz(scene, 0.0, 0.0, -0.002),
                                     NKSIM_MOTION_STATIC, 0.0, plate_shape);
        const auto spindle_base = make_body(world, make_node_xyz(scene, 0.0, 0.0, 0.03505),
                                            NKSIM_MOTION_STATIC, 0.0);
        // Real inertias: without them a dynamic body is given a nominal 1 kg m^2 per axis, a flywheel that the
        // 0.02 N m drive cannot turn within the run.
        auto inertial = [&](const nksim_body_desc &base, double radius, double length) {
            nksim_body_desc desc = base;
            desc.has_inertial_properties = 1;
            const double axial = 0.5 * desc.mass * radius * radius;
            const double transverse = desc.mass * (3.0 * radius * radius + length * length) / 12.0;
            desc.inertia_tensor[0] = desc.inertia_tensor[4] = transverse;
            desc.inertia_tensor[8] = axial;
            nksim_body body = 0;
            assert(nksim_body_create(world, &desc, &body) == NKSIM_OK);
            return body;
        };
        nksim_body_desc spindle_body{};
        spindle_body.struct_size = sizeof(spindle_body);
        spindle_body.node = make_node_xyz(scene, 0.0, 0.0, 0.03505);
        spindle_body.motion_type = NKSIM_MOTION_DYNAMIC;
        spindle_body.mass = 0.1;
        spindle_body.collision_layer = 1;
        spindle_body.collision_mask = 1;
        const auto spindle = inertial(spindle_body, 0.01, 0.05);  // axial inertia 0.5 m r^2 = spindle_inertia
        nksim_shape screw_shape = 0;
        assert(nksim_shape_create_cylinder(world, 0.003, 0.01, &screw_shape) == NKSIM_OK);
        assert(nksim_shape_set_surface(world, screw_shape, &steel) == NKSIM_OK);
        nksim_body_desc screw_body = spindle_body;
        screw_body.node = make_node_xyz(scene, 0.0, 0.0, 0.00505);
        screw_body.mass = 0.01;
        screw_body.shape = screw_shape;
        const auto screw = inertial(screw_body, 0.003, 0.01);

        nksim_joint_desc spindle_desc{};
        spindle_desc.struct_size = sizeof(spindle_desc);
        spindle_desc.type = NKSIM_JOINT_REVOLUTE;
        spindle_desc.body_a = spindle_base;
        spindle_desc.body_b = spindle;
        spindle_desc.axis_a[2] = 1.0;
        spindle_desc.lower_limit = -10.0;
        spindle_desc.upper_limit = 10.0;
        spindle_desc.max_force = 0.02;
        nksim_joint spindle_joint = 0;
        assert(nksim_joint_create(world, &spindle_desc, &spindle_joint) == NKSIM_OK);

        nksim_joint_desc slide_desc{};
        slide_desc.struct_size = sizeof(slide_desc);
        slide_desc.type = NKSIM_JOINT_PRISMATIC;
        slide_desc.body_a = spindle;
        slide_desc.body_b = screw;
        slide_desc.anchor_a[2] = -0.03;
        slide_desc.axis_a[2] = 1.0;
        slide_desc.lower_limit = -0.02;
        slide_desc.upper_limit = 0.02;
        slide_desc.max_force = 200.0;
        constexpr double lead_m = 0.002;
        constexpr double spindle_inertia = 0.5 * 0.1 * 0.01 * 0.01;
        const double lead_ratio = lead_m / (2.0 * 3.14159265358979323846);
        slide_desc.armature = 0.1 * spindle_inertia / (lead_ratio * lead_ratio);
        nksim_joint screw_slide = 0;
        assert(nksim_joint_create(world, &slide_desc, &screw_slide) == NKSIM_OK);

        nksim_joint_coupling_desc thread{};
        thread.struct_size = sizeof(thread);
        thread.leader = spindle_joint;
        thread.follower = screw_slide;
        thread.ratio = -lead_ratio;
        // Axial stiffness of an engaged steel M6 thread, critically damped.
        constexpr double thread_stiffness = 1.0e7;
        thread.stiffness = thread_stiffness;
        thread.damping_ratio = 1.0;
        assert(nksim_joint_couple(world, &thread) == NKSIM_OK);

        nksim_joint_target drive{};
        drive.struct_size = sizeof(drive);
        drive.joint = spindle_joint;
        drive.mode = NKSIM_JOINT_TARGET_POSITION;
        drive.target = 2.0;
        drive.max_force = 0.02;
        assert(nksim_world_set_joint_targets(world, &drive, 1) == NKSIM_OK);

        double peak_spindle_effort = 0.0;
        double peak_contact_force = 0.0, final_contact_force = 0.0;
        nksim_contact contacts[16]{};
        for (int tick = 0; tick < 800; ++tick) {
            step_world(world, 1);
            nksim_joint_state spindle_state{}, slide_state{};
            spindle_state.struct_size = slide_state.struct_size = sizeof(spindle_state);
            assert(nksim_joint_get_state(world, spindle_joint, &spindle_state) == NKSIM_OK);
            assert(nksim_joint_get_state(world, screw_slide, &slide_state) == NKSIM_OK);
            peak_spindle_effort = std::max(peak_spindle_effort, std::abs(spindle_state.effort));
            // The thread yields by its compliance under the peak load seen so far, plus what spinning it up takes.
            assert(std::abs(slide_state.position - thread.ratio * spindle_state.position) <
                   std::max(peak_contact_force, 1.0) / thread_stiffness + 1e-5);

            uint32_t count = 0;
            final_contact_force = 0.0;
            assert(nksim_world_get_contacts(world, contacts, 16, &count) == NKSIM_OK);
            for (uint32_t index = 0; index < count && index < 16; ++index) {
                const auto &contact = contacts[index];
                if (!contact.active || !contact.wrench_valid ||
                    (contact.body_a != plate && contact.body_b != plate)) continue;
                const double force = std::sqrt(contact.force_on_body_a[0] * contact.force_on_body_a[0] +
                    contact.force_on_body_a[1] * contact.force_on_body_a[1] +
                    contact.force_on_body_a[2] * contact.force_on_body_a[2]);
                peak_contact_force = std::max(peak_contact_force, force);
                final_contact_force += force;
            }
        }

        nksim_joint_state final_spindle{}, final_slide{};
        final_spindle.struct_size = final_slide.struct_size = sizeof(final_spindle);
        assert(nksim_joint_get_state(world, spindle_joint, &final_spindle) == NKSIM_OK);
        assert(nksim_joint_get_state(world, screw_slide, &final_slide) == NKSIM_OK);
        // Seated: the 50 um gap closes after 0.157 rad, and the stalled spindle stays far from its 2 rad target.
        assert(final_spindle.position > 0.15 && final_spindle.position < 0.25);
        assert(final_slide.position < -4.0e-5);
        assert(peak_spindle_effort >= 0.02 * 0.99);
        const double static_load = 2.0 * 3.14159265358979323846 * drive.max_force / lead_m;
        assert(final_contact_force > 0.75 * static_load && final_contact_force < 1.25 * static_load);

        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
    }
}

// A screw on a helical joint in its tapped member, turned through a socket coupling, runs down by
// its lead and clamps its head against the seat with 2 pi torque / lead. Nothing ties it to the
// spindle axially: the reaction stays between the screw and the work.
void a_helical_screw_turned_through_its_socket_clamps_its_seat() {
    constexpr double pi = 3.14159265358979323846;
    const double timesteps[] = {0.001, 0.002};
    for (const double timestep : timesteps) for (int contact_case : {0, 1, 2}) {
        const bool with_seat = contact_case != 0;
        const bool frictional = contact_case == 2;
        nkscene_scene scene = 0;
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{};
        desc.struct_size = sizeof(desc);
        desc.scene = scene;
        desc.fixed_timestep = timestep;
        desc.physics_substeps = 8;
        desc.gravity[2] = 0.0;
        nksim_world world = 0;
        assert(nksim_mujoco_world_create(&desc, &world) == NKSIM_OK);

        nksim_surface steel{};
        steel.struct_size = sizeof(steel);
        steel.friction_dimensions = frictional ? 3 : 1;
        steel.friction[0] = 0.15;
        steel.contact_time_constant = 2.0 * timestep / 8.0;
        steel.contact_damping_ratio = 1.0;
        // The seat's face is at z = 0; the tapped member below it carries the thread.
        const double seat_half_extents[] = {0.02, 0.02, 0.002};
        nksim_shape seat_shape = 0;
        assert(nksim_shape_create_box(world, seat_half_extents, &seat_shape) == NKSIM_OK);
        assert(nksim_shape_set_surface(world, seat_shape, &steel) == NKSIM_OK);
        const auto seat = make_body(world, make_node_xyz(scene, 0.0, 0.0, -0.002), NKSIM_MOTION_STATIC, 0.0, with_seat ? seat_shape : 0);
        const auto nut = make_body(world, make_node_xyz(scene, 0.0, 0.0, -0.01), NKSIM_MOTION_STATIC, 0.0);
        const auto spindle_base = make_body(world, make_node_xyz(scene, 0.0, 0.0, 0.03), NKSIM_MOTION_STATIC, 0.0);

        auto inertial = [&](nksim_body_desc body, double radius, double length) {
            body.has_inertial_properties = 1;
            body.inertia_tensor[0] = body.inertia_tensor[4] = body.mass * (3.0 * radius * radius + length * length) / 12.0;
            body.inertia_tensor[8] = 0.5 * body.mass * radius * radius;
            nksim_body handle = 0;
            assert(nksim_body_create(world, &body, &handle) == NKSIM_OK);
            return handle;
        };
        nksim_body_desc spindle_body{};
        spindle_body.struct_size = sizeof(spindle_body);
        spindle_body.node = make_node_xyz(scene, 0.0, 0.0, 0.03);
        spindle_body.motion_type = NKSIM_MOTION_DYNAMIC;
        spindle_body.mass = 0.1;
        spindle_body.collision_layer = 1;
        spindle_body.collision_mask = 1;
        const auto spindle = inertial(spindle_body, 0.01, 0.05);
        // The head: 50 um above the seat.
        constexpr double gap = 5.0e-5;
        nksim_shape head_shape = 0;
        assert(nksim_shape_create_cylinder(world, 0.005, 0.002, &head_shape) == NKSIM_OK);
        assert(nksim_shape_set_surface(world, head_shape, &steel) == NKSIM_OK);
        nksim_body_desc screw_body = spindle_body;
        const double screw_z = 0.001 + gap;
        screw_body.node = make_node_xyz(scene, 0.0, 0.0, screw_z);
        screw_body.mass = 0.01;
        screw_body.shape = head_shape;
        const auto screw = inertial(screw_body, 0.003, 0.01);

        nksim_joint_desc spindle_desc{};
        spindle_desc.struct_size = sizeof(spindle_desc);
        spindle_desc.type = NKSIM_JOINT_REVOLUTE;
        spindle_desc.body_a = spindle_base;
        spindle_desc.body_b = spindle;
        spindle_desc.axis_a[2] = -1.0;
        spindle_desc.lower_limit = -10.0;
        spindle_desc.upper_limit = 10.0;
        spindle_desc.max_force = 0.02;
        nksim_joint spindle_joint = 0;
        assert(nksim_joint_create(world, &spindle_desc, &spindle_joint) == NKSIM_OK);

        // Right-hand, 1 mm lead, advancing down (+axis) as it turns about the axis.
        constexpr double lead = 0.001;
        constexpr double spindle_inertia = 0.5 * 0.1 * 0.01 * 0.01;
        const double per_radian = lead / (2.0 * pi);
        nksim_joint_desc helix{};
        helix.struct_size = sizeof(helix);
        helix.type = NKSIM_JOINT_HELICAL;
        helix.body_a = nut;
        helix.body_b = screw;
        helix.anchor_a[2] = screw_z + 0.01;
        helix.axis_a[2] = -1.0;
        helix.lower_limit = -20.0;
        helix.upper_limit = 20.0;
        helix.lead = lead;
        constexpr double thread_stiffness = 1.0e7;
        helix.lead_stiffness = thread_stiffness;
        helix.lead_damping_ratio = 1.0;
        helix.lead_armature = 0.1 * spindle_inertia / (per_radian * per_radian);
        nksim_joint thread = 0;
        {
            // A lead on any other joint, or none on a helix, is refused.
            nksim_joint_desc wrong = spindle_desc;
            wrong.lead = lead;
            nksim_joint refused = 0;
            assert(nksim_joint_create(world, &wrong, &refused) == NKSIM_ERROR_INVALID_ARGUMENT);
            wrong = helix;
            wrong.lead = 0.0;
            assert(nksim_joint_create(world, &wrong, &refused) == NKSIM_ERROR_INVALID_ARGUMENT);
        }
        assert(nksim_joint_create(world, &helix, &thread) == NKSIM_OK);

        // The socket: the screw turns with the spindle.
        nksim_joint_coupling_desc socket{};
        socket.struct_size = sizeof(socket);
        socket.leader = spindle_joint;
        socket.follower = thread;
        socket.ratio = 1.0;
        assert(nksim_joint_couple(world, &socket) == NKSIM_OK);

        nksim_joint_target drive{};
        drive.struct_size = sizeof(drive);
        drive.joint = spindle_joint;
        drive.mode = NKSIM_JOINT_TARGET_POSITION;
        drive.target = 2.0;
        drive.max_force = 0.02;
        assert(nksim_world_set_joint_targets(world, &drive, 1) == NKSIM_OK);

        double final_force = 0.0, final_friction_torque = 0.0;
        nksim_contact contacts[16]{};
        for (int tick = 0; tick < 800; ++tick) {
            step_world(world, 1);
            nksim_joint_state turn{};
            turn.struct_size = sizeof(turn);
            assert(nksim_joint_get_state(world, thread, &turn) == NKSIM_OK);
            nksim_body_state body{};
            body.struct_size = sizeof(body);
            assert(nksim_body_get_state(world, screw, &body) == NKSIM_OK);
            // The seat-free companion checks free rundown over the whole motion. A gap after
            // an impact is rebound, not free rundown; loaded flanks may still be stretched.
            const double advance = screw_z - body.position[2];
            if (!with_seat) assert(std::abs(advance - per_radian * turn.position) < 2.0e-6);
            assert(std::abs(body.position[0]) < 1e-6 && std::abs(body.position[1]) < 1e-6);
            uint32_t count = 0;
            final_force = final_friction_torque = 0.0;
            assert(nksim_world_get_contacts(world, contacts, 16, &count) == NKSIM_OK);
            for (uint32_t index = 0; index < count && index < 16; ++index) {
                const auto &contact = contacts[index];
                if (!contact.active || !contact.wrench_valid || (contact.body_a != seat && contact.body_b != seat)) continue;
                final_force += std::abs(contact.force_on_body_a[2]);
                final_friction_torque += contact.position[0] * contact.force_on_body_a[1]
                    - contact.position[1] * contact.force_on_body_a[0] + contact.torque_on_body_a[2];
            }
        }
        nksim_joint_state spindle_state{}, turn{};
        spindle_state.struct_size = turn.struct_size = sizeof(turn);
        assert(nksim_joint_get_state(world, spindle_joint, &spindle_state) == NKSIM_OK);
        assert(nksim_joint_get_state(world, thread, &turn) == NKSIM_OK);
        if (!with_seat) {
            assert(final_force == 0.0);
            assert(std::abs(spindle_state.position - drive.target) < 5e-3);
            nksim_world_destroy(world);
            nkscene_scene_destroy(scene);
            continue;
        }
        // The socket held the screw to the spindle; the 50 um gap closes after 0.314 rad and the drive stalls there.
        // The ideal socket turns the screw with the spindle; it has no authored torsional spring.
        assert(std::abs(turn.position - spindle_state.position) < 5e-3);
        // The 50 um gap closes after 0.314 rad; the flank then stretches by the clamp load over its stiffness
        // (0.08 rad more) and the torque-limited drive stalls, far from its 2 rad target.
        if (!frictional) assert(spindle_state.position > 0.35 && spindle_state.position < 0.45);
        else assert(spindle_state.position > gap / per_radian && spindle_state.position < drive.target);
        // Head friction consumes spindle torque too. Apply the lead/work relation to the torque
        // left for the thread, retaining the original force and deflection tolerances.
        assert(std::abs(spindle_state.effort) > 0.99 * drive.max_force);
        const double thread_torque = drive.max_force - std::abs(final_friction_torque);
        assert(thread_torque > 0.0);
        const double clamp = 2.0 * pi * thread_torque / lead;
        assert(final_force > 0.75 * clamp && final_force < 1.25 * clamp);
        // Seated, the flank yields by the clamp load over its stiffness.
        nksim_body_state seated{};
        seated.struct_size = sizeof(seated);
        assert(nksim_body_get_state(world, screw, &seated) == NKSIM_OK);
        const double stretch = per_radian * turn.position - (screw_z - seated.position[2]);
        assert(stretch > 0.5 * clamp / thread_stiffness && stretch < 1.5 * clamp / thread_stiffness);

        nksim_world_destroy(world);
        nkscene_scene_destroy(scene);
    }
}

// A follower with two leaders is held by a fixed tendon and a tendon equality, like a CoreXY
// motor turning with both axes.
void a_follower_with_two_leaders_uses_a_tendon_equality() {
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
    nksim_joint_desc joint{};
    joint.struct_size = sizeof(joint);
    joint.type = NKSIM_JOINT_PRISMATIC;
    joint.body_a = base;
    joint.axis_a[0] = 1.0;
    joint.lower_limit = -1.0;
    joint.upper_limit = 1.0;
    joint.max_force = 100.0;
    nksim_joint joints[3] = {};
    for (auto &handle : joints) {
        joint.body_b = make_body(world, make_node(scene, 0.0), NKSIM_MOTION_DYNAMIC, 1.0);
        assert(nksim_joint_create(world, &joint, &handle) == NKSIM_OK);
    }
    // follower = 2 a - 3 b + 0.1 + 0.05.
    nksim_joint_coupling_desc term{};
    term.struct_size = sizeof(term);
    term.follower = joints[2];
    term.leader = joints[0];
    term.ratio = 2.0;
    term.offset = 0.1;
    assert(nksim_joint_couple(world, &term) == NKSIM_OK);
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
    nksim_joint_target commands[2]{};
    for (int index = 0; index < 2; ++index) {
        commands[index].struct_size = sizeof(commands[index]);
        commands[index].joint = joints[index];
        commands[index].mode = NKSIM_JOINT_TARGET_POSITION;
        commands[index].target = index == 0 ? 0.1 : -0.05;
        commands[index].max_force = 100.0;
    }
    assert(nksim_world_set_joint_targets(world, commands, 2) == NKSIM_OK);
    step_world(world, 400);
    nksim_joint_state state[3]{};
    for (int index = 0; index < 3; ++index) {
        state[index].struct_size = sizeof(state[index]);
        assert(nksim_joint_get_state(world, joints[index], &state[index]) == NKSIM_OK);
    }
    assert(std::abs(state[0].position) > 0.05 && std::abs(state[1].position) > 0.02);
    assert(std::abs(state[2].position - (2.0 * state[0].position - 3.0 * state[1].position + 0.15)) < 0.02);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

} // namespace mujoco_tests
