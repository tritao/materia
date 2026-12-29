#pragma once

#include "runtime_internal.hpp"

#include <chrono>
#include <cstdint>
#include <deque>
#include <memory>
#include <utility>
#include <vector>

namespace robotkit::control_detail {

struct ClockStepView {
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots;
    const RobotRuntime::RuntimeTrajectoryPoint *trajectory_history = nullptr;
    const rk_robot_runtime_blueprint &blueprint;
    RobotEndpoint &endpoint;
    std::chrono::nanoseconds period{};
    bool device_running = false;
    uint64_t device_path_time_ns = 0;
    bool brakes_motion_ready = true;
    bool clock_controlled = false;
    std::shared_ptr<motionkit::PathClockRateFilter> &path_clock;
    bool &path_clock_rest_hold;
    bool &plan_just_submitted;
    uint64_t &trajectory_time_ns;
    long double &trajectory_time_remainder_ns;
    double &trajectory_rate;
    uint64_t &device_queue_end_ns;
    bool &stop_ramp_active;
    uint64_t &stop_ramp_time_ns;
    uint64_t &stop_ramp_duration_ns;
    bool &stop_ramp_homing;
    bool &hold_requested;
    bool &resume_requested;
    bool &trajectory_active;
    const double *control_acceleration = nullptr;
    double *stop_path_accelerations = nullptr;
};

struct ClockStepOutcome {
    bool trajectory_stop_completed = false;
    bool stop_crossed_queue_end = false;
    double stop_crossing_rate = 0.0;
    double stop_after_crossing_seconds = 0.0;
    double stop_path_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
    bool path_clock_failed = false;
    bool hold_safe_triggered = false;
};

struct StopRampView {
    const rk_robot_runtime_blueprint &blueprint;
    std::chrono::nanoseconds period{};
    uint64_t stop_ramp_duration_ns = 0;
    uint64_t stop_ramp_time_ns = 0;
    bool stop_ramp_homing = false;
    const double *stop_ramp_positions = nullptr;
    const double *stop_ramp_velocities = nullptr;
};

struct DirectTargetView {
    rk_joint_target *targets = nullptr;
    rk_joint_servo *servos = nullptr;
    double *position_reference = nullptr;
    bool *active = nullptr;
    bool *reference_initialized = nullptr;
    uint64_t *velocity_expiry_ns = nullptr;
    const ElectronicGear &gears;
    const double *gear_additive_position = nullptr;
    int32_t &diagnostic_code;
};

struct BrakeGearView {
    const rk_robot_runtime_blueprint &blueprint;
    const rk_robot_state &current;
    const ElectronicGear &gears;
    double *gear_additive_position = nullptr;
    double *position_reference = nullptr;
    bool *reference_initialized = nullptr;
    const double *commanded_position = nullptr;
    const double *brake_hold_positions = nullptr;
    const double *coordinate_offsets = nullptr;
    uint64_t owner_time_ns = 0;
    bool servo_enabled = false;
    bool stop_holding = false;
    bool executes_trajectory_queue = false;
    bool brakes_motion_ready = true;
    bool stop_ramp_active = false;
    void (*record_sync_event)(void *ctx, uint32_t channel, const rk_event_value &value) = nullptr;
    void *record_sync_ctx = nullptr;
};

void reset_robot_command(rk_robot_command &cmd, uint32_t prev_targets) noexcept;

void copy_robot_command_active(rk_robot_command &dst, const rk_robot_command &src,
                               uint32_t prev_dst_targets) noexcept;

bool lifecycle_kind(rk_command_kind kind) noexcept;

double acceleration_limit(const rk_robot_runtime_joint &joint) noexcept;

double control_acceleration_for_joint(const rk_robot_runtime_blueprint &blueprint,
                                      const double *control_acceleration,
                                      bool active_or_ramping, uint32_t joint) noexcept;

std::vector<mk_segment> path_region(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &trajectory,
    const RobotRuntime::RuntimeTrajectoryPoint *history = nullptr);

void advance_reference_clock(ClockStepView &ctx, ClockStepOutcome &out, bool preview_clock);

std::pair<uint64_t, bool> compute_stop_ramp_bounds(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots,
    uint64_t trajectory_time_ns,
    const rk_robot_runtime_blueprint &blueprint,
    std::chrono::nanoseconds period,
    const double *control_acceleration,
    bool active_or_ramping,
    const double *positions,
    const double *velocities,
    bool &out_homing);

void write_stop_ramp_targets(const StopRampView &ramp, rk_robot_command &value,
                             bool &stop_ramp_active, bool &stop_ramp_finished);

void estimate_terminal_segment_velocity(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots,
    const RobotRuntime::RuntimeTrajectoryPoint *history,
    uint32_t joint_count,
    double *out_velocities);

rk_result predict_trajectory_end(ClockStepView &ctx, ClockStepOutcome &outcome,
                                 const RobotRuntime::RuntimeTrajectoryPoint &front,
                                 double *out_end_positions,
                                 double *out_end_velocities,
                                 double &out_end_rate);

bool abort_would_pass_final_knot(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots,
    const rk_robot_runtime_blueprint &blueprint,
    std::chrono::nanoseconds period,
    const double *control_acceleration,
    bool active_or_ramping,
    const double *positions,
    const double *velocities);

rk_result build_trajectory_segment_knots(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queue,
    const SegmentBatch &batch,
    const rk_robot_runtime_blueprint &blueprint,
    std::vector<RobotRuntime::RuntimeTrajectoryPoint> &out_added);

uint32_t emit_direct_joint_targets(DirectTargetView &view,
                                   const rk_robot_runtime_blueprint &blueprint,
                                   std::chrono::nanoseconds period,
                                   const rk_robot_state &current,
                                   rk_robot_command &output);

rk_result apply_brake_and_gear_postprocessing(
    BrakeGearView &view,
    rk_robot_command &output,
    uint32_t &output_dirty_targets,
    uint64_t &endpoint_command_sequence,
    rk_robot_command &endpoint_output,
    uint32_t &endpoint_output_dirty_targets,
    bool device_executes,
    const rk_robot_command *&out_to_apply);

} // namespace robotkit::control_detail
