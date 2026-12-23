#include "robotkit_runtime.hpp"

#include <cassert>
#include <cstddef>
#include <cmath>
#include <cstring>

int main() {
    rk_robot_runtime_blueprint blueprint{};
    blueprint.struct_size = sizeof(blueprint);
    blueprint.revision = 7;
    blueprint.joint_count = 2;
    blueprint.link_count = 3;
    blueprint.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t i = 0; i < blueprint.link_count; ++i) {
        blueprint.links[i].mass = 1.0;
        blueprint.links[i].inertia_tensor[0] = blueprint.links[i].inertia_tensor[4] = blueprint.links[i].inertia_tensor[8] = 1.0;
    }
    blueprint.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -1.0, 1.0, 3.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    blueprint.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    blueprint.joints[1] = {1, RK_RUNTIME_JOINT_REVOLUTE, 1, 2, -1.0, 1.0, 3.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    blueprint.joints[1].limit_flags |= RK_LIMIT_EFFORT;
    for (auto &joint : blueprint.joints) {
        joint.parent_frame_rotation[3] = joint.child_frame_rotation[3] = 1.0;
        joint.axis[2] = 1.0;
    }
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    // Machine admission is independent of drive ratings and rejects incomplete
    // clocks, unsourced representation floors and claims outside the model.
    {
        auto& policy=blueprint.clock_step_admission;
        policy.source_resolution_ns=1;policy.window_ns=4;
        policy.acceleration_step[0]=1e-6;policy.coefficient_acceleration_resolution[0]=2e-7;
        assert(rk_robot_runtime_blueprint_validate(&blueprint)==RK_OK);
        policy.coefficient_acceleration_resolution[0]=2e-6;
        assert(rk_robot_runtime_blueprint_validate(&blueprint)==RK_ERROR_INVALID_ARGUMENT);
        policy.coefficient_acceleration_resolution[0]=2e-7;policy.window_ns=5;
        assert(rk_robot_runtime_blueprint_validate(&blueprint)==RK_ERROR_INVALID_ARGUMENT);
        policy.window_ns=4;policy.acceleration_step[2]=1e-6;
        assert(rk_robot_runtime_blueprint_validate(&blueprint)==RK_ERROR_INVALID_ARGUMENT);
        policy.acceleration_step[2]=0;policy.source_resolution_ns=0;
        assert(rk_robot_runtime_blueprint_validate(&blueprint)==RK_ERROR_INVALID_ARGUMENT);
        policy={};
        assert(rk_robot_runtime_blueprint_validate(&blueprint)==RK_OK);
    }
    // Unknown and an explicitly stated zero jerk are different contracts.
    blueprint.joints[0].limit_flags |= RK_LIMIT_JERK;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.joints[0].max_jerk = 12.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.joints[0].max_jerk = -1.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.joints[0].max_jerk = INFINITY;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.joints[0].max_jerk = NAN;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.joints[0].max_jerk = 0.0;
    blueprint.joints[0].limit_flags &= ~RK_LIMIT_JERK;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.channel_count = 1;
    std::strcpy(blueprint.channels[0].id, "z.brake.release");
    blueprint.channels[0].kind = RK_EVENT_DIGITAL;
    blueprint.channels[0].safe_value.kind = RK_EVENT_DIGITAL;
    blueprint.channels[0].stop_policy = RK_CHANNEL_KEEP_ON_STOP;
    blueprint.sensor_count = 1;
    blueprint.sensors[0].kind = RK_SENSOR_BRAKE_RELEASED;
    blueprint.sensors[0].rotation[3] = 1.0;
    blueprint.sensor_joint[0] = 0;
    blueprint.brake_count = 1;
    blueprint.joint_servo[0] = {100.0, 10.0, 0.0};
    blueprint.brakes[0] = {0, 0, 0, 0, 250'000'000, 30'000'000};
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    // Mechanical brake interlocks do not require a simulation motor-spring model.
    blueprint.joint_servo[0] = {};
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.joint_servo[0] = {100.0, 10.0, 0.0};
    blueprint.sensors[0].update_rate = 20.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.sensors[0].update_rate = 100.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.sensors[0].update_rate = 0.0;
    blueprint.owner_period_ns = 50'000'000;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.owner_period_ns = 10'000'000;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.channels[0].safe_value.digital = 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.channels[0].safe_value.digital = 0;
    blueprint.channels[0].stop_policy = RK_CHANNEL_SAFE_ON_STOP;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.channels[0].stop_policy = RK_CHANNEL_KEEP_ON_STOP;
    blueprint.sensor_joint[0] = 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.sensor_joint[0] = 0;
    blueprint.brakes[0].feedback_max_age_ns = 251'000'000;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.brakes[0].feedback_max_age_ns = 30'000'000;
    blueprint.brake_count = 2;
    blueprint.brakes[1] = blueprint.brakes[0];
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.brake_count = blueprint.channel_count = blueprint.sensor_count = 0;
    blueprint.joint_servo[0] = {};
    blueprint.owner_period_ns = static_cast<uint64_t>(INT64_MAX) + 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.struct_size = offsetof(rk_robot_runtime_blueprint, owner_period_ns);
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.struct_size = sizeof(blueprint);
    blueprint.owner_period_ns = 20'000'000;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.serial_processing_allowance_ns = static_cast<uint64_t>(INT64_MAX) + 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.struct_size = offsetof(rk_robot_runtime_blueprint, serial_processing_allowance_ns);
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.struct_size = sizeof(blueprint);
    blueprint.serial_processing_allowance_ns = 2'000'000;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);

    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 2;
    command.targets[0] = {0, RK_TARGET_POSITION, 1.0, 2.0, 3.0};
    command.targets[1] = {1, RK_TARGET_POSITION, -0.5, 2.0, 3.0};
    assert(rk_robot_command_validate_for_blueprint(&command, &blueprint) == RK_OK);

    command.targets[1].joint = 0;
    assert(rk_robot_command_validate(&command) == RK_ERROR_INVALID_ARGUMENT);
    command.targets[1].joint = 1;

    command.targets[1].joint = 2;
    assert(rk_robot_command_validate_for_blueprint(&command, &blueprint) == RK_ERROR_INVALID_ARGUMENT);
    command.targets[1].joint = 1;
    command.targets[1].target = NAN;
    assert(rk_robot_command_validate(&command) == RK_ERROR_INVALID_ARGUMENT);

    rk_robot_command trajectory_command{};
    trajectory_command.struct_size = sizeof(trajectory_command);
    trajectory_command.sequence = 2;
    trajectory_command.kind = RK_COMMAND_TRAJECTORY_SEGMENTS;
    assert(rk_robot_command_validate_for_blueprint(&trajectory_command, &blueprint) == RK_OK);
    trajectory_command.kind = 5;
    assert(rk_robot_command_validate(&trajectory_command) == RK_ERROR_INVALID_ARGUMENT);
    trajectory_command.kind = RK_COMMAND_TRAJECTORY_SEGMENTS;
    robotkit::SegmentBatch trajectory{};
    trajectory.segments.resize(1);
    trajectory.segments[0].duration_ns = 10'000'000;
    trajectory.segments[0].degree = 1;
    trajectory.segments[0].joint_count = 2;
    trajectory.segments[0].coefficients[0].value[1] = 10.0;
    trajectory.segments[0].coefficients[1].value[1] = -10.0;
    assert(robotkit::validate_segments_for_blueprint(trajectory, blueprint) == RK_OK);
    blueprint.coupling_count = 1;
    blueprint.couplings[0] = {0, 1, -2.0, 0.1};
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.external_joint[1] = 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.external_joint[0] = 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.process_joint[0] = 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.process_joint[1] = 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    assert(rk_robot_command_validate_for_blueprint(&command, &blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.external_joint[0] = 0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.external_joint[0] = 1;
    blueprint.process_joint[0] = blueprint.process_joint[1] = 0;
    blueprint.external_joint[0] = blueprint.external_joint[1] = 0;
    command.targets[0].target = 0.2;
    command.targets[1].target = -0.3;
    assert(rk_robot_command_validate_for_blueprint(&command, &blueprint) == RK_OK);
    command.targets[1].target = -0.2;
    assert(rk_robot_command_validate_for_blueprint(&command, &blueprint) == RK_ERROR_INVALID_ARGUMENT);
    command.targets[1].target = -0.3;
    trajectory.segments[0].coefficients[1].value[0] = 0.1;
    trajectory.segments[0].coefficients[1].value[1] = -20.0;
    {
        auto conditioned=trajectory;
        auto &segment=conditioned.segments[0];
        segment.degree=5;segment.duration_ns=1'000'000;
        for(auto &row:segment.coefficients)for(auto &value:row.value)value=0;
        segment.coefficients[0].value[0]=0.01;segment.coefficients[1].value[0]=0.08;
        // Preserve the runtime's existing physical position allowance even
        // when a residual exceeds arithmetic roundoff of a tiny coordinate.
        segment.coefficients[1].value[0]+=5e-7;
        assert(robotkit::validate_segments_for_blueprint(conditioned,blueprint)==RK_OK);
        segment.coefficients[1].value[0]-=5e-7;
        segment.coefficients[0].value[5]=1e15;
        segment.coefficients[1].value[5]=-2e15+0.25;
        // A quarter in a t^5 coefficient is only 2.5e-16 in this interval.
        assert(robotkit::validate_segments_for_blueprint(conditioned,blueprint)==RK_OK);
        segment.coefficients[1].value[5]=-2e15+1e10;
        assert(robotkit::validate_segments_for_blueprint(conditioned,blueprint)==RK_ERROR_INVALID_ARGUMENT);
        // Tiny position error alone must not hide a large acceleration error.
        segment.duration_ns=1;
        segment.coefficients[1].value[5]=1e30;
        assert(robotkit::validate_segments_for_blueprint(conditioned,blueprint)==RK_ERROR_INVALID_ARGUMENT);
        // Conversely a small raw coefficient can hide a real long-span error.
        segment.duration_ns=10'000'000'000;
        segment.coefficients[0].value[5]=0;segment.coefficients[1].value[5]=1e-8;
        assert(robotkit::validate_segments_for_blueprint(conditioned,blueprint)==RK_ERROR_INVALID_ARGUMENT);
    }
    assert(robotkit::validate_segments_for_blueprint(trajectory, blueprint) == RK_OK);
    trajectory.segments[0].coefficients[1].value[1] = -10.0;
    assert(robotkit::validate_segments_for_blueprint(trajectory, blueprint) == RK_ERROR_INVALID_ARGUMENT);
    trajectory.segments[0].coefficients[1].value[1] = -20.0;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 1;
    plan.start_position[0] = 0.2;
    plan.start_position[1] = -0.3;
    plan.segments = trajectory;
    assert(robotkit::validate_plan_for_blueprint(plan, blueprint) == RK_OK);
    plan.start_position[1] = -0.2;
    assert(robotkit::validate_plan_for_blueprint(plan, blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.coupling_count = 0;

    // A follower with two couplings is the sum of their terms: 2 a - 3 b + 0.1 + 0.05.
    auto multi = blueprint;
    multi.joint_count = 3;
    multi.link_count = 4;
    multi.links[3] = multi.links[2];
    multi.joints[2] = {2, RK_RUNTIME_JOINT_REVOLUTE, 2, 3, -10.0, 10.0, 3.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    multi.joints[2].limit_flags |= RK_LIMIT_EFFORT;
    multi.joints[2].parent_frame_rotation[3] = multi.joints[2].child_frame_rotation[3] = 1.0;
    multi.joints[2].axis[2] = 1.0;
    multi.coupling_count = 2;
    multi.couplings[0] = {0, 2, 2.0, 0.1};
    multi.couplings[1] = {1, 2, -3.0, 0.05};
    assert(rk_robot_runtime_blueprint_validate(&multi) == RK_OK);
    multi.couplings[multi.coupling_count++] = {0, 2, 1.0, 0.0};
    assert(rk_robot_runtime_blueprint_validate(&multi) == RK_ERROR_INVALID_ARGUMENT);
    multi.coupling_count = 2;
    multi.couplings[multi.coupling_count++] = {2, 0, 1.0, 0.0};
    assert(rk_robot_runtime_blueprint_validate(&multi) == RK_ERROR_INVALID_ARGUMENT);
    multi.coupling_count = 2;
    rk_robot_command sum{};
    sum.struct_size = sizeof(sum);
    sum.sequence = 1;
    sum.kind = RK_COMMAND_JOINT_TARGETS;
    sum.target_count = 3;
    sum.targets[0] = {0, RK_TARGET_POSITION, 0.2, 2.0, 3.0};
    sum.targets[1] = {1, RK_TARGET_POSITION, -0.1, 2.0, 3.0};
    sum.targets[2] = {2, RK_TARGET_POSITION, 0.85, 2.0, 3.0};
    assert(rk_robot_command_validate_for_blueprint(&sum, &multi) == RK_OK);
    sum.targets[2].target = 0.8;
    assert(rk_robot_command_validate_for_blueprint(&sum, &multi) == RK_ERROR_INVALID_ARGUMENT);
    sum.targets[2].target = 0.85;
    sum.target_count = 2;
    sum.targets[1] = sum.targets[2];
    assert(rk_robot_command_validate_for_blueprint(&sum, &multi) == RK_ERROR_INVALID_ARGUMENT);
    robotkit::SegmentBatch summed{};
    summed.segments.resize(1);
    summed.segments[0].duration_ns = 10'000'000;
    summed.segments[0].degree = 1;
    summed.segments[0].joint_count = 3;
    summed.segments[0].coefficients[0].value[0] = 0.2;
    summed.segments[0].coefficients[0].value[1] = 1.0;
    summed.segments[0].coefficients[1].value[0] = -0.1;
    summed.segments[0].coefficients[1].value[1] = -2.0;
    summed.segments[0].coefficients[2].value[0] = 0.85;
    summed.segments[0].coefficients[2].value[1] = 2.0 * 1.0 + -3.0 * -2.0;
    assert(robotkit::validate_segments_for_blueprint(summed, multi) == RK_OK);
    summed.segments[0].coefficients[2].value[1] += 0.5;
    assert(robotkit::validate_segments_for_blueprint(summed, multi) == RK_ERROR_INVALID_ARGUMENT);

    trajectory.segments[0].time_from_start_ns = 1;
    assert(robotkit::validate_segments(trajectory) == RK_ERROR_INVALID_ARGUMENT);
    trajectory.segments[0].time_from_start_ns = 0;
    trajectory.segments[0].joint_count = 1;
    assert(robotkit::validate_segments_for_blueprint(trajectory, blueprint) == RK_ERROR_INVALID_ARGUMENT);

    robotkit::SegmentBatch segments{};
    segments.segments.resize(1);
    segments.segments[0].duration_ns = 10000000;
    segments.segments[0].degree = 1;
    segments.segments[0].joint_count = 2;
    assert(robotkit::validate_segments_for_blueprint(segments, blueprint) == RK_OK);
    segments.segments[0].duration_ns = 0;
    assert(robotkit::validate_segments(segments) == RK_ERROR_INVALID_ARGUMENT);
    segments.segments[0].duration_ns = 10000000;
    segments.segments[0].coefficients[0].value[1] = NAN;
    assert(robotkit::validate_segments(segments) == RK_ERROR_INVALID_ARGUMENT);
    segments.segments[0].coefficients[0].value[1] = 0.0;
    segments.segments.resize(2);
    segments.segments[1] = segments.segments[0];
    assert(robotkit::validate_segments(segments) == RK_ERROR_INVALID_ARGUMENT);
    segments.segments[1].time_from_start_ns = 10000000;
    assert(robotkit::validate_segments_for_blueprint(segments, blueprint) == RK_OK);
    segments.segments.resize(11);
    for (uint32_t index = 0; index < segments.segments.size(); ++index) {
        auto &segment = segments.segments[index];
        segment.time_from_start_ns = index;
        segment.duration_ns = 1;
        segment.degree = 5;
        segment.joint_count = 64;
    }
    // No per-batch coefficient budget: only what the runtime queue holds bounds a batch.
    assert(robotkit::validate_segments(segments) == RK_OK);
    segments.segments.resize(RK_MAX_TRAJECTORY_QUEUE_POINTS + 1);
    for (uint32_t index = 0; index < segments.segments.size(); ++index) {
        auto &segment = segments.segments[index];
        segment.time_from_start_ns = index;
        segment.duration_ns = 1;
        segment.joint_count = 64;
    }
    assert(robotkit::validate_segments(segments) == RK_ERROR_INVALID_ARGUMENT);

    rk_robot_state state{};
    state.struct_size = sizeof(state);
    state.joint_count = 2;
    state.mode = RK_ROBOT_MODE_TRACKING;
    state.safety = RK_SAFETY_READY;
    state.position[0] = 1.0;
    state.position[1] = -0.5;
    assert(rk_robot_state_validate(&state) == RK_OK);
    state.sensor_count = RK_MAX_SENSORS + 1;
    assert(rk_robot_state_validate(&state) == RK_ERROR_INVALID_ARGUMENT);
    state.sensor_count = 1;
    state.sensors[0].sequence = 1;
    state.sensors[0].value_count = 6;
    RK_SENSOR_VALUE(state, 0, 0) = NAN;
    assert(rk_robot_state_validate(&state) == RK_ERROR_INVALID_ARGUMENT);
    RK_SENSOR_VALUE(state, 0, 0) = 0.0;
    state.sensors[0].value_count = RK_MAX_SENSOR_VALUES + 1;
    assert(rk_robot_state_validate(&state) == RK_ERROR_INVALID_ARGUMENT);
    // A full scan fits the pool; values running past its end do not.
    state.sensors[0].value_count = RK_MAX_SENSOR_VALUES;
    for (uint32_t i = 0; i < RK_MAX_SENSOR_VALUES; ++i) RK_SENSOR_VALUE(state, 0, i) = 1.0;
    assert(rk_robot_state_validate(&state) == RK_OK);
    state.sensors[0].value_offset = RK_SENSOR_VALUE_POOL - RK_MAX_SENSOR_VALUES + 1;
    assert(rk_robot_state_validate(&state) == RK_ERROR_INVALID_ARGUMENT);
    state.sensors[0].value_offset = 0;
    state.sensors[0].sequence = 0;
    state.sensors[0].value_count = 1;
    assert(rk_robot_state_validate(&state) == RK_ERROR_INVALID_ARGUMENT);
    state.sensors[0].value_count = 0;
    assert(rk_robot_state_validate(&state) == RK_OK);

    rk_robot_capabilities capabilities{};
    blueprint.sensor_count = 1;
    auto &sensor = blueprint.sensors[0];
    sensor.kind = RK_SENSOR_LIDAR;
    sensor.rotation[3] = 1.0;
    sensor.ray_count = 16;
    sensor.max_range = 20.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    sensor.update_rate = NAN;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    sensor.update_rate = 10.0;
    sensor.ray_count = RK_MAX_SENSOR_VALUES + 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    sensor.ray_count = 16;
    // Scans that are each allowed but together overfill the shared value pool are not.
    blueprint.sensor_count = 2;
    blueprint.sensors[1] = sensor;
    blueprint.sensors[0].ray_count = RK_MAX_SENSOR_VALUES;
    blueprint.sensors[1].ray_count = RK_SENSOR_VALUE_POOL - RK_MAX_SENSOR_VALUES;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_OK);
    blueprint.sensors[1].ray_count += 1;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    blueprint.sensor_count = 1;
    blueprint.sensors[0].ray_count = 16;
    sensor.rotation[3] = 0.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    sensor.rotation[3] = 1.0;
    sensor.field_of_view = 6.283185307179586 + 0.01;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    sensor.field_of_view = 6.283185307179586;
    sensor.start_angle = NAN;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    sensor.start_angle = 0.0;
    sensor.noise_stddev = -1.0;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    sensor.noise_stddev = 0.0;
    sensor.link = blueprint.link_count;
    assert(rk_robot_runtime_blueprint_validate(&blueprint) == RK_ERROR_INVALID_ARGUMENT);
    capabilities.struct_size = sizeof(capabilities);
    capabilities.joint_count = 2;
    capabilities.supports_position_targets = 1;
    capabilities.supports_trajectory_queue = 1;
    capabilities.supports_prediction = 1;
    assert(rk_robot_capabilities_validate(&capabilities) == RK_OK);
    return 0;
}
