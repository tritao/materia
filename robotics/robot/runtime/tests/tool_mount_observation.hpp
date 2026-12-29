#pragma once

#include <cassert>
#include <cmath>
#include <limits>
#include <memory>

/** A parked tool can share the flange's carrier body: retain its measured spatial mount identity. */
template <class Fixture>
void robot_mount_observations_come_from_physics() {
    Fixture fixture(0.001, 4);
    auto model = std::make_unique<rk_robot_runtime_blueprint>();
    model->struct_size = sizeof(*model);
    model->link_count = 1;
    model->collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    model->links[0].mass = 1.0;
    model->links[0].inertia_tensor[0] = model->links[0].inertia_tensor[4] = model->links[0].inertia_tensor[8] = 1.0;
    rk_robot_runtime parent = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, model.get(), nullptr, &parent) == RK_OK);
    model->floating_base = 1;
    for (uint32_t index = 1; index <= 2; ++index) {
        const auto pose_storage = std::make_unique<rk_simulation_robot_desc>();
        auto &pose = *pose_storage;
        pose.struct_size = sizeof(pose);
        pose.initial_pose.struct_size = sizeof(pose.initial_pose);
        pose.initial_pose.position[0] = index == 1 ? 0.2 : -0.2;
        pose.initial_pose.rotation[3] = 1.0;
        rk_robot_runtime tool = RK_INVALID_ROBOT_RUNTIME;
        assert(rk_simulation_add_robot(fixture.simulation, model.get(), &pose, &tool) == RK_OK);
    }
    auto observe = [&](uint32_t index) {
        rk_simulation_robot_mount_observation observation{};
        observation.struct_size = sizeof(observation);
        assert(rk_simulation_observe_robot_mount(fixture.simulation, index, &observation) == RK_OK);
        return observation;
    };
    auto loose = observe(1);
    assert(!loose.mounted && loose.joint == 0 && loose.parent_body == 0);
    assert(loose.parent_robot_index == std::numeric_limits<uint32_t>::max());
    rk_simulation_pose root{};
    root.struct_size = sizeof(root);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &root) == RK_OK);
    assert(std::abs(loose.root_pose.position[0] - root.position[0]) < 1e-12);
    assert(std::abs(loose.root_pose.position[0] - 0.2) < 1e-6);
    nksim_joint first = 0, second = 0;
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 0, 1, 0, &first) == RK_OK);
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 0, 2, 0, &second) == RK_OK);
    assert(nksim_session_step(fixture.session, 1000000, nullptr) == NKSIM_OK);
    auto flange = observe(1), parked = observe(2);
    assert(flange.mounted && parked.mounted && flange.joint == first && parked.joint == second);
    assert(flange.parent_robot_index == 0 && parked.parent_robot_index == 0);
    assert(flange.parent_body != 0 && flange.parent_body == parked.parent_body);
    assert(flange.step_index == 1 && parked.step_index == flange.step_index);
    assert(std::abs(flange.simulation_time - 0.001) < 1e-12);
    assert(std::abs(flange.root_pose.position[0] - flange.parent_pose.position[0] - 0.2) < 1e-6);
    assert(std::abs(parked.root_pose.position[0] - parked.parent_pose.position[0] + 0.2) < 1e-6);
    assert(nksim_session_stop(fixture.session) == NKSIM_OK);
    assert(rk_simulation_destroy_robot_joint(fixture.simulation, first) == RK_OK);
    auto released = observe(1);
    assert(!released.mounted && released.joint == 0 && released.parent_body == 0);
    // Reading the same snapshot cannot invent a new observation time.
    assert(released.step_index == flange.step_index && released.simulation_time == flange.simulation_time);
    assert(observe(2).mounted);
    rk_simulation_robot_mount_observation invalid{};
    assert(rk_simulation_observe_robot_mount(fixture.simulation, 1, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid.struct_size = sizeof(invalid);
    assert(rk_simulation_observe_robot_mount(fixture.simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_observe_robot_mount(fixture.simulation, 99, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_observe_robot_mount(fixture.simulation, 1, nullptr) == RK_ERROR_INVALID_ARGUMENT);
}
