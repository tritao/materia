#pragma once

#include <cassert>
#include <cmath>
#include <cstdio>
#include <memory>

/** Capturing a live mount must also work when only its parent left the CAD rest pose. */
template <class Fixture>
void robot_mount_with_only_parent_displaced() {
    Fixture fixture(0.001, 4);
    auto arm = std::make_unique<rk_robot_runtime_blueprint>();
    arm->struct_size = sizeof(*arm);
    arm->link_count = 2;
    arm->joint_count = 1;
    arm->collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    for (auto &link : {&arm->links[0], &arm->links[1]}) {
        link->mass = 1.0;
        link->inertia_tensor[0] = link->inertia_tensor[4] = link->inertia_tensor[8] = 1.0;
    }
    auto &joint = arm->joints[0];
    joint = {0, RK_RUNTIME_JOINT_PRISMATIC, 0, 1, -1.0, 1.0, 100.0};
    joint.limit_flags |= RK_LIMIT_EFFORT;
    joint.axis[0] = 1.0;
    joint.parent_frame_rotation[3] = joint.child_frame_rotation[3] = 1.0;
    rk_robot_runtime runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, arm.get(), nullptr, &runtime) == RK_OK);
    auto tool = std::make_unique<rk_robot_runtime_blueprint>(*arm);
    tool->floating_base = 1;
    tool->joints[0].type = RK_RUNTIME_JOINT_REVOLUTE;
    tool->joints[0].axis[0] = 0.0;
    tool->joints[0].axis[2] = 1.0;
    rk_simulation_robot_desc placed{};
    placed.struct_size = sizeof(placed);
    placed.initial_pose.struct_size = sizeof(placed.initial_pose);
    placed.initial_pose.position[0] = 0.5;
    placed.initial_pose.rotation[3] = 1.0;
    rk_robot_runtime tool_runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, tool.get(), &placed, &tool_runtime) == RK_OK);
    const double displacement = 0.125;
    assert(rk_simulation_set_joint_positions(fixture.simulation, 0, &displacement, 1) == RK_OK);
    rk_simulation_pose before{}, parent{};
    before.struct_size = parent.struct_size = sizeof(before);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &before) == RK_OK);
    assert(rk_simulation_get_link_pose(fixture.simulation, 0, 1, &parent) == RK_OK);
    assert(std::abs(before.position[0] - 0.5) < 1e-9 && std::abs(parent.position[0] - displacement) < 1e-9);
    nksim_joint mount = 0;
    const auto result = rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 1, 1, 0, &mount);
    std::printf("parent-only displaced tool mount: result=%d\n", result);
    std::fflush(stdout);
    assert(result == RK_OK);
    rk_simulation_pose attached{};
    attached.struct_size = sizeof(attached);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &attached) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(attached.position[axis] - before.position[axis]) < 1e-9);
    for (uint64_t tick = 1; tick <= 100; ++tick)
        assert(nksim_session_step(fixture.session, tick * 1000000, nullptr) == NKSIM_OK);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &attached) == RK_OK);
    assert(std::abs(attached.position[0] - before.position[0]) < 1e-5);
}
