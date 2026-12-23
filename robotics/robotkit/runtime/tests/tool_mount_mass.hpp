#pragma once

#include <cassert>
#include <cmath>
#include <cstdio>
#include <memory>

// Exercise the same physical acceptance on both backends. A 19.62 N drive
// lifts the bare 1 kg carriage, but cannot lift it with a mounted 2 kg tool.
// Following the flange's pose without transmitting the tool load fails this.
template <class Fixture>
void mounted_tool_mass_loads_arm() {
    auto velocity = [](bool mounted) {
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
        joint = {0, RK_RUNTIME_JOINT_PRISMATIC, 0, 1, -10.0, 10.0, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
        joint.limit_flags |= RK_LIMIT_EFFORT;
        joint.axis[2] = 1.0;
        joint.parent_frame_rotation[3] = joint.child_frame_rotation[3] = 1.0;
        assert(rk_robot_runtime_blueprint_validate(arm.get()) == RK_OK);
        rk_robot_runtime runtime = RK_INVALID_ROBOT_RUNTIME;
        assert(rk_simulation_add_robot(fixture.simulation, arm.get(), nullptr, &runtime) == RK_OK);
        if (mounted) {
            auto tool = std::make_unique<rk_robot_runtime_blueprint>();
            tool->struct_size = sizeof(*tool);
            tool->link_count = 1;
            tool->floating_base = 1;
            tool->collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
            tool->links[0].mass = 2.0;
            tool->links[0].inertia_tensor[0] = tool->links[0].inertia_tensor[4] =
                tool->links[0].inertia_tensor[8] = 1.0;
            assert(rk_robot_runtime_blueprint_validate(tool.get()) == RK_OK);
            rk_robot_runtime tool_runtime = RK_INVALID_ROBOT_RUNTIME;
            assert(rk_simulation_add_robot(fixture.simulation, tool.get(), nullptr,
                &tool_runtime) == RK_OK);
            nksim_joint mount = 0;
            assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 1,
                1, 0, &mount) == RK_OK);
        }
        rk_robot_command command{};
        command.struct_size = sizeof(command);
        command.sequence = 1;
        command.kind = RK_COMMAND_JOINT_TARGETS;
        command.target_count = 1;
        command.targets[0] = {0, RK_TARGET_EFFORT, 19.62, 0.0, 100.0};
        assert(rk_robot_runtime_submit(runtime, &command) == RK_OK);
        for (uint64_t tick = 1; tick <= 100; ++tick)
            assert(nksim_session_step(fixture.session, tick * 1000000, nullptr) == NKSIM_OK);
        auto state = std::make_unique<rk_robot_state>();
        state->struct_size = sizeof(*state);
        assert(rk_robot_runtime_snapshot(runtime, state.get()) == RK_OK);
        return state->velocity[0];
    };
    const auto bare = velocity(false), loaded = velocity(true);
    std::printf("mounted tool load: bare=%g m/s, loaded=%g m/s\n", bare, loaded);
    assert(bare > 0.5);
    assert(loaded < -0.1);
    assert(std::abs(bare - 0.981) < 0.05);
    assert(std::abs(loaded + 0.327) < 0.05);
}
