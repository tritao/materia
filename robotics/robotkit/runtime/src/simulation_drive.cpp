#include "simulation_internal.hpp"
#include "virtual_device_endpoint.hpp"
#include "simulation_robot.hpp"
#include "runtime_registry.hpp"
#include "sensor_math.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace robotkit {
using namespace sim_detail;

rk_result Simulation::write_robot_base_node(uint32_t robot_index,
                                            const rk_simulation_pose &pose) {
    if (robot_index >= bindings_.size() || robot_index >= robot_base_bodies_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    if (!valid_pose(pose.position, pose.rotation)) return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    const auto root = std::find(binding->bodies_.begin(), binding->bodies_.end(),
                                robot_base_bodies_[robot_index]);
    if (root == binding->bodies_.end()) return RK_ERROR_INVALID_HANDLE;
    const auto root_index = static_cast<std::size_t>(root - binding->bodies_.begin());
    const auto result = set_node_pose(scene_, binding->nodes_[root_index], pose.position,
                                      pose.rotation);
    if (result == RK_OK) robot_base_poses_[robot_index] = pose;
    return result;
}

rk_result Simulation::set_robot_base_node_pose(uint32_t robot_index,
                                               const rk_simulation_pose &pose) {
    const auto result = write_robot_base_node(robot_index, pose);
    if (result != RK_OK) return result;
    robot_tick_poses_[robot_index] = pose;
    seed_drive(robot_index, pose);
    return RK_OK;
}

void Simulation::seed_drive(uint32_t robot_index, const rk_simulation_pose &pose) {
    auto &drive = drives_[robot_index];
    drive.x = pose.position[0];
    drive.y = pose.position[1];
    drive.height = pose.position[2];
    // Keep the plant heading continuous: choose the turn count nearest to the
    // previous unwrapped heading so a re-seed at the same pose is a no-op.
    constexpr double tau = 6.283185307179586;
    const double yaw = yaw_of(pose.rotation);
    drive.yaw = yaw + tau * std::round((drive.yaw - yaw) / tau);
    double unyaw[4];
    yaw_rotation(-yaw, unyaw);
    sensors::multiply(unyaw, pose.rotation, drive.tilt);
    double norm = 0.0;
    for (const double component : drive.tilt) norm += component * component;
    norm = std::sqrt(norm);
    for (double &component : drive.tilt) component /= norm;
}

rk_result Simulation::drive_robot_base_body(uint32_t robot_index, const rk_simulation_pose &pose,
                                            const double linear_velocity[3],
                                            const double angular_velocity[3]) {
    const auto result = write_robot_base_node(robot_index, pose);
    if (result != RK_OK) return result;
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    state.body = robot_base_bodies_[robot_index];
    std::copy_n(pose.position, 3, state.position);
    std::copy_n(pose.rotation, 4, state.rotation);
    std::copy_n(linear_velocity, 3, state.linear_velocity);
    std::copy_n(angular_velocity, 3, state.angular_velocity);
    const auto driven = nksim_session_drive_bodies(session_, &state, 1);
    return driven == NKSIM_OK ? RK_OK : RK_ERROR_BACKEND;
}

rk_result Simulation::advance_drives() {
    for (uint32_t index = 0; index < drives_.size(); ++index) {
        auto &drive = drives_[index];
        if (drive.kind == DrivePlant::Kind::None) continue;
        const auto binding = bindings_[index].lock();
        if (!binding) return RK_ERROR_INVALID_HANDLE;
        for (uint32_t wheel = 0; wheel < drive.wheel_count; ++wheel)
            drive.rates[wheel] = binding->applied_velocity(drive.joints[wheel]);
        // Body twist (forward, lateral, yaw rate) decoded from the applied rates.
        double forward = 0.0, lateral = 0.0, turn_rate = 0.0;
        if (drive.kind == DrivePlant::Kind::Differential) {
            const double left = drive.rates[0] * drive.directions[0] * drive.wheel_radius;
            const double right = drive.rates[1] * drive.directions[1] * drive.wheel_radius;
            forward = (left + right) * 0.5;
            turn_rate = (right - left) / drive.track_width;
        } else {
            double body[3] = {0.0, 0.0, 0.0};
            for (int row = 0; row < 3; ++row)
                for (int wheel = 0; wheel < 3; ++wheel)
                    body[row] += drive.inverse[row][wheel] * drive.rates[wheel] * drive.wheel_radius;
            forward = body[0];
            lateral = body[1];
            turn_rate = body[2];
        }
        // A stopped plant sends nothing: the base holds its pose at rest.
        if (forward == 0.0 && lateral == 0.0 && turn_rate == 0.0) continue;
        // Exact motion under a constant body twist over the tick: the twist
        // integrated along the turning heading (an arc when lateral is zero).
        const double turn = turn_rate * fixed_timestep_;
        double along = forward * fixed_timestep_, across = lateral * fixed_timestep_;
        if (std::abs(turn) >= 1e-9) {
            const double sine = std::sin(turn), versine = 1.0 - std::cos(turn);
            along = (forward * sine - lateral * versine) / turn_rate;
            across = (forward * versine + lateral * sine) / turn_rate;
        }
        drive.x += along * std::cos(drive.yaw) - across * std::sin(drive.yaw);
        drive.y += along * std::sin(drive.yaw) + across * std::cos(drive.yaw);
        drive.yaw += turn;
        // World-frame twist at the end of the tick.
        const double linear[3] = {forward * std::cos(drive.yaw) - lateral * std::sin(drive.yaw),
                                  forward * std::sin(drive.yaw) + lateral * std::cos(drive.yaw),
                                  0.0};
        // The wheels roll on the level floor, so the base translates in the
        // world XY plane at its seeded height and turns about world Z; its
        // authored roll and pitch (the tilt) turn with the heading.
        rk_simulation_pose pose{};
        pose.struct_size = sizeof(pose);
        pose.position[0] = drive.x;
        pose.position[1] = drive.y;
        pose.position[2] = drive.height;
        double heading[4];
        yaw_rotation(drive.yaw, heading);
        sensors::multiply(heading, drive.tilt, pose.rotation);
        const double angular[3] = {0.0, 0.0, turn_rate};
        const auto result = drive_robot_base_body(index, pose, linear, angular);
        if (result != RK_OK) return result;
    }
    return RK_OK;
}

rk_result Simulation::set_differential_drive(
    uint32_t robot_index, const rk_simulation_differential_drive_desc &desc) {
    Lock lock(session_);
    if (desc.struct_size < sizeof(desc) || robot_index >= drives_.size() ||
        !valid_drive_geometry(desc.wheel_radius) || !valid_drive_geometry(desc.track_width) ||
        desc.left_wheel_joint == desc.right_wheel_joint ||
        (desc.reversed_wheels & ~(RK_DRIVE_REVERSED_LEFT | RK_DRIVE_REVERSED_RIGHT)) != 0)
        return RK_ERROR_INVALID_ARGUMENT;
    if (robot_floating_[robot_index]) return RK_ERROR_INVALID_STATE;
    const uint32_t joints[2] = {desc.left_wheel_joint, desc.right_wheel_joint};
    const auto valid = valid_wheel_joints(robot_index, joints, 2);
    if (valid != RK_OK) return valid;
    auto &drive = drives_[robot_index];
    drive.kind = DrivePlant::Kind::Differential;
    drive.wheel_count = 2;
    std::copy_n(joints, 2, drive.joints);
    drive.wheel_radius = desc.wheel_radius;
    drive.track_width = desc.track_width;
    drive.directions[0] = (desc.reversed_wheels & RK_DRIVE_REVERSED_LEFT) != 0 ? -1.0 : 1.0;
    drive.directions[1] = (desc.reversed_wheels & RK_DRIVE_REVERSED_RIGHT) != 0 ? -1.0 : 1.0;
    std::fill(std::begin(drive.rates), std::end(drive.rates), 0.0);
    return set_robot_base_node_pose(robot_index, robot_base_poses_[robot_index]);
}

rk_result Simulation::set_omni_drive(uint32_t robot_index,
                                     const rk_simulation_omni_drive_desc &desc) {
    Lock lock(session_);
    if (desc.struct_size < sizeof(desc) || robot_index >= drives_.size() ||
        !valid_drive_geometry(desc.wheel_radius) || !valid_drive_geometry(desc.base_radius))
        return RK_ERROR_INVALID_ARGUMENT;
    if (robot_floating_[robot_index]) return RK_ERROR_INVALID_STATE;
    for (const double angle : desc.wheel_angles)
        if (!std::isfinite(angle)) return RK_ERROR_INVALID_ARGUMENT;
    const auto &j = desc.wheel_joints;
    if (j[0] == j[1] || j[0] == j[2] || j[1] == j[2]) return RK_ERROR_INVALID_ARGUMENT;
    const auto valid = valid_wheel_joints(robot_index, j, 3);
    if (valid != RK_OK) return valid;
    // Wheel i's rim speed is -sin(a_i) vx + cos(a_i) vy + base_radius * omega
    // for a body twist (vx, vy, omega); invert that map once here.
    double forward[3][3];
    for (int wheel = 0; wheel < 3; ++wheel) {
        forward[wheel][0] = -std::sin(desc.wheel_angles[wheel]);
        forward[wheel][1] = std::cos(desc.wheel_angles[wheel]);
        forward[wheel][2] = desc.base_radius;
    }
    const double determinant =
        forward[0][0] * (forward[1][1] * forward[2][2] - forward[1][2] * forward[2][1]) -
        forward[0][1] * (forward[1][0] * forward[2][2] - forward[1][2] * forward[2][0]) +
        forward[0][2] * (forward[1][0] * forward[2][1] - forward[1][1] * forward[2][0]);
    // The wheels must span every planar motion (no two parallel, not all
    // through one point); scale the check by base_radius, the matrix's units.
    if (!(std::abs(determinant) > 1e-6 * desc.base_radius)) return RK_ERROR_INVALID_ARGUMENT;
    auto &drive = drives_[robot_index];
    for (int row = 0; row < 3; ++row)
        for (int column = 0; column < 3; ++column) {
            const int r0 = (column + 1) % 3, r1 = (column + 2) % 3;
            const int c0 = (row + 1) % 3, c1 = (row + 2) % 3;
            drive.inverse[row][column] =
                (forward[r0][c0] * forward[r1][c1] - forward[r0][c1] * forward[r1][c0]) /
                determinant;
        }
    drive.kind = DrivePlant::Kind::Omni;
    drive.wheel_count = 3;
    std::copy_n(j, 3, drive.joints);
    drive.wheel_radius = desc.wheel_radius;
    drive.track_width = 0.0;
    std::fill(std::begin(drive.rates), std::end(drive.rates), 0.0);
    return set_robot_base_node_pose(robot_index, robot_base_poses_[robot_index]);
}

rk_result Simulation::valid_wheel_joints(uint32_t robot_index, const uint32_t *joints,
                                         uint32_t count) const {
    const auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    for (uint32_t index = 0; index < count; ++index)
        if (joints[index] >= binding->joints_.size() ||
            joints[index] >= binding->actuated_joints_.size() ||
            !binding->actuated_joints_[joints[index]])
            return RK_ERROR_INVALID_ARGUMENT;
    return RK_OK;
}

rk_result Simulation::clear_drive(uint32_t robot_index, int kind) {
    Lock lock(session_);
    if (robot_index >= drives_.size()) return RK_ERROR_INVALID_ARGUMENT;
    auto &drive = drives_[robot_index];
    if (static_cast<int>(drive.kind) != kind) return RK_OK;
    drive.kind = DrivePlant::Kind::None;
    std::fill(std::begin(drive.rates), std::end(drive.rates), 0.0);
    return RK_OK;
}

rk_result Simulation::clear_differential_drive(uint32_t robot_index) {
    return clear_drive(robot_index, static_cast<int>(DrivePlant::Kind::Differential));
}

rk_result Simulation::clear_omni_drive(uint32_t robot_index) {
    return clear_drive(robot_index, static_cast<int>(DrivePlant::Kind::Omni));
}

rk_result Simulation::get_differential_drive_state(
    uint32_t robot_index, rk_simulation_differential_drive_state &out_state) const {
    Lock lock(session_);
    if (out_state.struct_size < sizeof(out_state) || robot_index >= drives_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    const auto &drive = drives_[robot_index];
    out_state.enabled = drive.kind == DrivePlant::Kind::Differential ? 1u : 0u;
    out_state.x = drive.x;
    out_state.y = drive.y;
    out_state.yaw = drive.yaw;
    out_state.height = drive.height;
    out_state.left_wheel_rate = out_state.enabled ? drive.rates[0] : 0.0;
    out_state.right_wheel_rate = out_state.enabled ? drive.rates[1] : 0.0;
    return RK_OK;
}

rk_result Simulation::get_omni_drive_state(uint32_t robot_index,
                                           rk_simulation_omni_drive_state &out_state) const {
    Lock lock(session_);
    if (out_state.struct_size < sizeof(out_state) || robot_index >= drives_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    const auto &drive = drives_[robot_index];
    out_state.enabled = drive.kind == DrivePlant::Kind::Omni ? 1u : 0u;
    out_state.x = drive.x;
    out_state.y = drive.y;
    out_state.yaw = drive.yaw;
    out_state.height = drive.height;
    for (int wheel = 0; wheel < 3; ++wheel)
        out_state.wheel_rates[wheel] = out_state.enabled ? drive.rates[wheel] : 0.0;
    return RK_OK;
}

rk_result Simulation::drive_robot_base(uint32_t robot_index, const rk_simulation_pose &pose) {
    // The tick lock orders this scene edit between completed host steps. The
    // world refreshes every kinematic body from its scene node at the start of
    // a step and infers its twist from the motion, so the owner thread, host,
    // sensors, and reset pose stay intact.
    Lock lock(session_);
    if (robot_index >= robot_base_bodies_.size()) return RK_ERROR_INVALID_ARGUMENT;
    if (pose.struct_size < sizeof(pose) || !valid_pose(pose.position, pose.rotation))
        return RK_ERROR_INVALID_ARGUMENT;
    // A floating base moves only under physics; place or teleport it instead.
    if (robot_floating_[robot_index]) return RK_ERROR_INVALID_STATE;
    // The drive's twist is the motion from the pose the base held at the end
    // of the previous tick, differenced in double precision.
    const auto &from = robot_tick_poses_[robot_index];
    double linear[3], angular[3];
    for (int axis = 0; axis < 3; ++axis)
        linear[axis] = (pose.position[axis] - from.position[axis]) / fixed_timestep_;
    angular_velocity_between(from.rotation, pose.rotation, fixed_timestep_, angular);
    const auto result = drive_robot_base_body(robot_index, pose, linear, angular);
    if (result == RK_OK) seed_drive(robot_index, pose);
    return result;
}

rk_result Simulation::place_robot_base(uint32_t robot_index, const rk_simulation_pose &pose) {
    Lock lock(session_);
    if (robot_index >= robot_base_bodies_.size() || pose.struct_size < sizeof(pose) ||
        !valid_pose(pose.position, pose.rotation))
        return RK_ERROR_INVALID_ARGUMENT;
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    if (nksim_session_get_body_state(session_, robot_base_bodies_[robot_index], &state) != NKSIM_OK)
        return RK_ERROR_BACKEND;
    // Carry the body-frame twist across the jump so the new heading keeps the
    // motion the base had instead of registering a velocity spike or a stop.
    double linear[3], angular[3];
    sensors::rotate(state.rotation, state.linear_velocity, linear, true);
    sensors::rotate(state.rotation, state.angular_velocity, angular, true);
    sensors::rotate(pose.rotation, linear, state.linear_velocity);
    sensors::rotate(pose.rotation, angular, state.angular_velocity);
    std::copy_n(pose.position, 3, state.position);
    std::copy_n(pose.rotation, 4, state.rotation);
    state.sleeping = 0;
    if (nksim_session_set_body_states(session_, &state, 1) != NKSIM_OK) return RK_ERROR_BACKEND;
    return set_robot_base_node_pose(robot_index, pose);
}

rk_result Simulation::teleport_robot(uint32_t robot_index, const rk_simulation_pose &pose) {
    Lock lock(session_);
    const auto world = stopped_world();
    if (world == 0 || robot_index >= robot_base_bodies_.size())
        return RK_ERROR_INVALID_STATE;
    if (pose.struct_size < sizeof(pose)) return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    auto result = set_robot_base_node_pose(robot_index, pose);
    if (result == RK_OK)
        result = set_body_pose(world, robot_base_bodies_[robot_index], pose.position, pose.rotation);
    if (result == RK_OK) binding->reset_sensors();
    return result;
}

rk_result Simulation::set_joint_positions(uint32_t robot_index, const double *positions,
                                          uint32_t count) {
    Lock lock(session_);
    const auto world = stopped_world();
    if (world == 0 || robot_index >= bindings_.size())
        return RK_ERROR_INVALID_STATE;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (!positions || count != binding->joints_.size()) return RK_ERROR_INVALID_ARGUMENT;
    const auto &blueprint = runtimes_[robot_index]->blueprint();
    for (uint32_t joint = 0; joint < count; ++joint) {
        const auto &limits = blueprint.joints[joint];
        if (!std::isfinite(positions[joint]) ||
            (limits.type == RK_RUNTIME_JOINT_FIXED && positions[joint] != 0.0) ||
            positions[joint] < limits.lower_limit || positions[joint] > limits.upper_limit)
            return RK_ERROR_INVALID_ARGUMENT;
    }
    for (uint32_t joint = 0; joint < count; ++joint) {
        // A pose seeds passive/coupled coordinates too; motor ownership only
        // controls drive commands. Leaving a follower at zero can spawn it
        // through a workpiece and generate a large first-step contact impulse.
        if (blueprint.joints[joint].type == RK_RUNTIME_JOINT_FIXED) continue;
        if (nksim_joint_set_state(world, binding->joints_[joint], positions[joint], 0.0) != NKSIM_OK)
            return RK_ERROR_BACKEND;
    }
    for (uint32_t joint = 0; joint < count; ++joint) {
        binding->motor_position_[joint] = positions[joint];
        binding->motor_velocity_[joint] = 0.0;
        binding->motor_modes_[joint] = {};
    }
    {
        std::lock_guard physical_lock(binding->physical_mutex_);
        std::copy_n(positions, count, binding->physical_positions_.begin());
    }
    binding->reset_sensors();
    return RK_OK;
}

rk_result Simulation::set_servo_feedforward(uint32_t robot_index, uint32_t joint, double effort) {
    Lock lock(session_);
    if (robot_index >= bindings_.size() || !std::isfinite(effort)) return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    const auto &blueprint = runtimes_[robot_index]->blueprint();
    if (joint >= binding->servo_.size() || binding->servo_[joint].stiffness <= 0.0) return RK_ERROR_INVALID_ARGUMENT;
    const auto &limits = blueprint.joints[joint];
    if ((limits.limit_flags & RK_LIMIT_EFFORT) && std::abs(effort) > limits.max_effort)
        return RK_ERROR_INVALID_ARGUMENT;
    binding->servo_feedforward_[joint] = effort;
    return RK_OK;
}

rk_result Simulation::drive_process_joint(uint32_t robot_index, uint32_t joint,
                                            double position, double velocity, double max_effort) {
    Lock lock(session_);
    if (robot_index >= bindings_.size()) return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    const auto &blueprint = runtimes_[robot_index]->blueprint();
    if (joint >= binding->joints_.size() || !std::isfinite(position) || !std::isfinite(velocity) ||
        !std::isfinite(max_effort) || max_effort < 0.0 || !blueprint.process_joint[joint])
        return RK_ERROR_INVALID_ARGUMENT;
    const auto &limits = blueprint.joints[joint];
    const bool rated = (limits.limit_flags & RK_LIMIT_EFFORT) && limits.max_effort > 0.0;
    if ((limits.type != RK_RUNTIME_JOINT_PRISMATIC && limits.type != RK_RUNTIME_JOINT_REVOLUTE) ||
        position < limits.lower_limit || position > limits.upper_limit ||
        ((limits.limit_flags & RK_LIMIT_VELOCITY) && std::abs(velocity) > limits.max_velocity) ||
        (rated && max_effort > limits.max_effort))
        return RK_ERROR_INVALID_ARGUMENT;
    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = binding->joints_[joint];
    target.mode = NKSIM_JOINT_TARGET_POSITION;
    target.target = position;
    target.max_force = max_effort > 0.0 ? max_effort
        : (limits.limit_flags & RK_LIMIT_EFFORT) && limits.max_effort == 0.0 ? -1.0 : limits.max_effort;
    const auto &gains = binding->servo_[joint];
    if (gains.stiffness > 0.0) {
        target.mode = NKSIM_JOINT_TARGET_SERVO;
        target.stiffness = gains.stiffness;
        target.damping = gains.damping;
        target.feedforward = binding->servo_feedforward_[joint];
        target.gravity_compensation = gains.gravity_compensation;
        target.velocity = velocity;
    }
    return nksim_session_submit_joint_targets(session_, &target, 1) == NKSIM_OK
        ? RK_OK : RK_ERROR_BACKEND;
}

rk_result Simulation::spring_process_joint(uint32_t robot_index, uint32_t joint, double rest_position,
                                          double stiffness, double damping) {
    Lock lock(session_);
    if (robot_index >= bindings_.size()) return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    const auto &blueprint = runtimes_[robot_index]->blueprint();
    if (joint >= binding->joints_.size() || !std::isfinite(rest_position) || !std::isfinite(stiffness) ||
        !(stiffness > 0.0) || !std::isfinite(damping) || damping < 0.0 || !blueprint.process_joint[joint])
        return RK_ERROR_INVALID_ARGUMENT;
    const auto &limits = blueprint.joints[joint];
    if ((limits.type != RK_RUNTIME_JOINT_PRISMATIC && limits.type != RK_RUNTIME_JOINT_REVOLUTE) ||
        rest_position < limits.lower_limit || rest_position > limits.upper_limit)
        return RK_ERROR_INVALID_ARGUMENT;
    nksim_joint_target target{};
    target.struct_size = sizeof(target);
    target.joint = binding->joints_[joint];
    target.mode = NKSIM_JOINT_TARGET_SERVO;
    target.target = rest_position;
    target.max_force = (limits.limit_flags & RK_LIMIT_EFFORT) && limits.max_effort == 0.0
        ? -1.0 : limits.max_effort;
    target.stiffness = stiffness;
    target.damping = damping;
    return nksim_session_submit_joint_targets(session_, &target, 1) == NKSIM_OK
        ? RK_OK : RK_ERROR_BACKEND;
}

rk_result Simulation::get_robot_pose(uint32_t robot_index,rk_simulation_pose &out_pose) const {
    Lock lock(session_);
    if(out_pose.struct_size<sizeof(out_pose)||robot_index>=robot_base_bodies_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    return read_body_pose(robot_base_bodies_[robot_index],out_pose);
}

rk_result Simulation::get_robot_base_velocity(uint32_t robot_index,
                                             rk_simulation_twist &out_twist) const {
    Lock lock(session_);
    if (out_twist.struct_size < sizeof(out_twist) || robot_index >= robot_base_bodies_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    const auto result = read_body_state(robot_base_bodies_[robot_index], state);
    if (result != RK_OK) return result;
    std::copy_n(state.linear_velocity, 3, out_twist.linear);
    std::copy_n(state.angular_velocity, 3, out_twist.angular);
    return RK_OK;
}

rk_result Simulation::apply_robot_force(uint32_t robot_index, const rk_simulation_wrench &wrench) {
    Lock lock(session_);
    if (wrench.struct_size < sizeof(wrench) || robot_index >= robot_base_bodies_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    for (int axis = 0; axis < 3; ++axis)
        if (!std::isfinite(wrench.force[axis]) || !std::isfinite(wrench.torque[axis]))
            return RK_ERROR_INVALID_ARGUMENT;
    nksim_body_force push{};
    push.struct_size = sizeof(push);
    push.body = robot_base_bodies_[robot_index];
    std::copy_n(wrench.force, 3, push.force);
    std::copy_n(wrench.torque, 3, push.torque);
    return nksim_session_submit_forces(session_, &push, 1) == NKSIM_OK ? RK_OK : RK_ERROR_BACKEND;
}

rk_result Simulation::get_link_pose(uint32_t robot_index,uint32_t link_index,
                                     rk_simulation_pose &out_pose) const {
    Lock lock(session_);
    if(out_pose.struct_size<sizeof(out_pose)||robot_index>=bindings_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    const auto binding=bindings_[robot_index].lock();
    if(!binding)return RK_ERROR_INVALID_HANDLE;
    if(link_index>=binding->bodies_.size())return RK_ERROR_INVALID_ARGUMENT;
    return read_body_pose(binding->bodies_[link_index],out_pose);
}

rk_result Simulation::get_link_body(uint32_t robot_index,uint32_t link_index,
                                     nksim_body &out_body) const {
    Lock lock(session_);
    if(robot_index>=bindings_.size())return RK_ERROR_INVALID_ARGUMENT;
    const auto binding=bindings_[robot_index].lock();
    if(!binding)return RK_ERROR_INVALID_HANDLE;
    if(link_index>=binding->bodies_.size())return RK_ERROR_INVALID_ARGUMENT;
    out_body=binding->bodies_[link_index];
    return RK_OK;
}


} // namespace robotkit
