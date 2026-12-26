#include "runtime_internal.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <thread>
#include <utility>
#include <vector>

namespace robotkit {

void copy_robot_state_active(rk_robot_state &dst, const rk_robot_state &src) noexcept {
    if (&dst == &src) return;
    if (src.joint_count > RK_MAX_JOINTS || src.sensor_count > RK_MAX_SENSORS) {
        dst = src;
        return;
    }
    dst.struct_size = src.struct_size;
    dst.sequence = src.sequence;
    dst.source_timestamp_ns = src.source_timestamp_ns;
    dst.mode = src.mode;
    dst.safety = src.safety;
    dst.joint_count = src.joint_count;
    dst.reserved0 = src.reserved0;
    if (src.joint_count > 0) {
        std::memcpy(dst.position, src.position, src.joint_count * sizeof(double));
        std::memcpy(dst.velocity, src.velocity, src.joint_count * sizeof(double));
        std::memcpy(dst.effort, src.effort, src.joint_count * sizeof(double));
    }
    dst.received_timestamp_ns = src.received_timestamp_ns;
    dst.trajectory_queue_depth = src.trajectory_queue_depth;
    dst.trajectory_active = src.trajectory_active;
    dst.trajectory_time_ns = src.trajectory_time_ns;
    dst.trajectory_duration_ns = src.trajectory_duration_ns;
    dst.sensor_count = src.sensor_count;
    if (src.sensor_count > 0) {
        std::memcpy(dst.sensors, src.sensors, src.sensor_count * sizeof(rk_sensor_sample));
        uint32_t value_end = 0;
        for (uint32_t i = 0; i < src.sensor_count; ++i) {
            const uint32_t off = src.sensors[i].value_offset;
            const uint32_t cnt = src.sensors[i].value_count;
            if (off <= RK_SENSOR_VALUE_POOL && cnt <= RK_SENSOR_VALUE_POOL - off)
                value_end = std::max(value_end, off + cnt);
            else {
                value_end = RK_SENSOR_VALUE_POOL;
                break;
            }
        }
        if (value_end > 0)
            std::memcpy(dst.sensor_values, src.sensor_values, value_end * sizeof(double));
    }
    dst.trajectory_tag = src.trajectory_tag;
    dst.trajectory_tag_time_ns = src.trajectory_tag_time_ns;
    dst.session_state = src.session_state;
    dst.active_plan_id = src.active_plan_id;
    dst.committed_until_ns = src.committed_until_ns;
    dst.queue_end_time_ns = src.queue_end_time_ns;
}

mk_segment RobotRuntime::RuntimeSegment::native() const {
    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.t0_ns = t0_ns;
    segment.duration_ns = duration_ns;
    segment.degree = degree;
    segment.joint_count = joint_count;
    for (uint32_t joint = 0; joint < joint_count; ++joint)
        std::copy_n(coefficients.begin() + static_cast<std::ptrdiff_t>(joint) * (degree + 1),
            degree + 1, segment.coefficients[joint].value);
    return segment;
}

InMemoryRobot::InMemoryRobot(uint32_t joint_count)
    : joint_count_(std::min(joint_count, static_cast<uint32_t>(RK_MAX_JOINTS))) {}

rk_result InMemoryRobot::apply(const rk_robot_command &command) {
    if (stopped_ && command.kind != RK_COMMAND_STOP && command.kind != RK_COMMAND_RESET_SAFETY)
        return RK_ERROR_SAFETY_STOPPED;

    if (command.kind == RK_COMMAND_EMERGENCY_STOP) {
        stopped_ = true;
        return RK_OK;
    }
    if (command.kind == RK_COMMAND_STOP) {
        stopped_ = false;
        for (uint32_t index = 0; index < joint_count_; ++index)
            has_target_[index] = false;
        return RK_OK;
    }
    if (command.kind == RK_COMMAND_RESET_SAFETY) {
        stopped_ = false;
        return RK_OK;
    }
    if (command.kind != RK_COMMAND_JOINT_TARGETS && command.kind != RK_COMMAND_NONE)
        return RK_ERROR_UNSUPPORTED;

    for (uint32_t index = 0; index < command.target_count; ++index) {
        const auto &target = command.targets[index];
        if (target.joint >= joint_count_ || target.mode < RK_TARGET_POSITION ||
            target.mode > RK_TARGET_SERVO)
            return RK_ERROR_UNSUPPORTED;
    }
    for (uint32_t index = 0; index < command.target_count; ++index) {
        const auto &target = command.targets[index];
        targets_[target.joint] = target;
        has_target_[target.joint] = true;
    }
    return RK_OK;
}

rk_result InMemoryRobot::sample(uint64_t timestamp_ns, rk_robot_state &state) {
    const auto elapsed_seconds = has_sample_timestamp_ &&
        timestamp_ns > last_sample_timestamp_ns_
        ? static_cast<double>(timestamp_ns - last_sample_timestamp_ns_) / 1'000'000'000.0
        : 0.0;
    state.struct_size = sizeof(state);
    state.source_timestamp_ns = timestamp_ns;
    state.received_timestamp_ns = timestamp_ns;
    state.joint_count = joint_count_;
    for (uint32_t index = 0; index < joint_count_; ++index) {
        const double old_position = state.position[index];
        state.velocity[index] = 0.0;
        state.effort[index] = 0.0;
        if (!stopped_ && has_target_[index]) {
            const auto &target = targets_[index];
            if (target.mode == RK_TARGET_POSITION || target.mode == RK_TARGET_SERVO) {
                state.position[index] = target.target;
                state.velocity[index] = elapsed_seconds > 0.0
                    ? (state.position[index] - old_position) / elapsed_seconds
                    : 0.0;
            } else if (target.mode == RK_TARGET_VELOCITY) {
                state.velocity[index] = target.target;
                if (elapsed_seconds > 0.0)
                    state.position[index] += target.target * elapsed_seconds;
            } else if (target.mode == RK_TARGET_EFFORT) {
                state.effort[index] = target.target;
            }
        }
    }
    last_sample_timestamp_ns_ = timestamp_ns;
    has_sample_timestamp_ = true;
    return RK_OK;
}

RobotRuntime::RobotRuntime(const rk_robot_runtime_blueprint &blueprint,
                           std::shared_ptr<RobotEndpoint> endpoint,
                 std::chrono::nanoseconds period)
    : blueprint_(blueprint), endpoint_(std::move(endpoint)), period_(period) {
    // The validated blueprint is immutable throughout execution.
    if (rk_robot_runtime_blueprint_validate(&blueprint_) == RK_OK) {
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
            interpolated_reference_[joint] = endpoint_->interpolates_position_reference() ||
                blueprint_.joint_servo[joint].stiffness > 0.0;
        bool changed = true;
        while (changed) {
            changed = false;
            for (uint32_t index = 0; index < blueprint_.coupling_count; ++index) {
                const auto &coupling = blueprint_.couplings[index];
                if (!interpolated_reference_[coupling.leader] && !interpolated_reference_[coupling.follower])
                    continue;
                if (!interpolated_reference_[coupling.leader] || !interpolated_reference_[coupling.follower])
                    changed = true;
                interpolated_reference_[coupling.leader] = interpolated_reference_[coupling.follower] = true;
            }
        }
    }
    for (uint32_t i = 0; i < blueprint_.channel_count && i < RK_MAX_PROCESS_CHANNELS; ++i)
        channel_outputs_[i] = blueprint_.channels[i].safe_value;
    for (uint32_t i = 0; i < blueprint_.brake_count; ++i)
        brake_interlocks_.emplace_back(blueprint_.brakes[i].release_timeout_ns,
            blueprint_.brakes[i].feedback_max_age_ns);
    state_.struct_size = sizeof(state_);
    state_.joint_count = blueprint_.joint_count;
    state_.safety = endpoint_ ? endpoint_->initial_safety_state() : static_cast<rk_safety_state>(RK_SAFETY_READY);
    state_.mode = state_.safety == RK_SAFETY_EMERGENCY_STOP ||
        state_.safety == RK_SAFETY_FAULT ? RK_ROBOT_MODE_FAULT : RK_ROBOT_MODE_IDLE;
}

RobotRuntime::~RobotRuntime() {
    stop();
}

rk_result RobotRuntime::start() {
    std::lock_guard lock(queue_mutex_);
    if (externally_driven_ || running_ || stopping_ || endpoint_ == nullptr ||
        rk_robot_runtime_blueprint_validate(&blueprint_) != RK_OK)
        return RK_ERROR_INVALID_STATE;
#if defined(__EMSCRIPTEN__) && !defined(__EMSCRIPTEN_PTHREADS__)
    // Only externally driven runtimes work in a build without threads.
    return RK_ERROR_UNSUPPORTED;
#endif
    running_ = true;
    worker_ = std::thread([this] { run(); });
    return RK_OK;
}

rk_result RobotRuntime::stop() {
    {
        std::lock_guard lock(queue_mutex_);
        if (!running_ && !worker_.joinable())
            return RK_OK;
        stopping_ = true;
        queue_condition_.notify_all();
    }
    if (worker_.joinable())
        worker_.join();
    std::lock_guard lock(queue_mutex_);
    running_ = false;
    stopping_ = false;
    return RK_OK;
}

rk_result RobotRuntime::submit(const rk_robot_command &command) {
    if (command.kind == RK_COMMAND_TRAJECTORY_SEGMENTS)
        return RK_ERROR_INVALID_ARGUMENT;
    if (rk_robot_command_validate_for_blueprint(&command, &blueprint_) != RK_OK)
        return RK_ERROR_INVALID_ARGUMENT;
    try {
        std::lock_guard lock(queue_mutex_);
        if ((pending_drive_calibration_ || pending_homing_stop_ || pending_device_stop_source_) && command.kind == RK_COMMAND_JOINT_TARGETS)
            return RK_ERROR_INVALID_STATE;
        if (endpoint_->executes_trajectory_queue() && command.kind == RK_COMMAND_JOINT_TARGETS &&
            std::any_of(commands_.begin(), commands_.end(), [](const QueuedCommand &queued) {
                return queued.command.kind == RK_COMMAND_STOP;
            })) return RK_ERROR_INVALID_STATE;
        if (command.kind == RK_COMMAND_JOINT_TARGETS) {
            const auto referenced = references_locked();
            for (uint32_t index = 0; index < command.target_count; ++index) {
                const auto &target = command.targets[index];
                if (!referenced[target.joint] && target.mode != RK_TARGET_VELOCITY)
                    return RK_ERROR_UNREFERENCED;
            }
        }
        if (command.sequence == 0 || command.sequence <= last_command_sequence_)
            return RK_ERROR_STALE_COMMAND;
        if (commands_.size() >= 128)
            return RK_ERROR_QUEUE_FULL;
        last_command_sequence_ = command.sequence;
        QueuedCommand queued;
        queued.command = command;
        commands_.push_back(std::move(queued));
        commands_pending_.store(true, std::memory_order_release);
        queue_condition_.notify_all();
        return RK_OK;
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }
}

rk_result RobotRuntime::submit_segments(const rk_robot_command &command, SegmentBatch batch) {
    if (blueprint_.brake_count && endpoint_->executes_trajectory_queue())
        return RK_ERROR_UNSUPPORTED;
    if (command.kind != RK_COMMAND_TRAJECTORY_SEGMENTS ||
        rk_robot_command_validate_for_blueprint(&command, &blueprint_) != RK_OK ||
        validate_segments_for_blueprint(batch, blueprint_) != RK_OK)
        return RK_ERROR_INVALID_ARGUMENT;
    if (!supports_trajectory_queue()) return RK_ERROR_UNSUPPORTED;
    uint32_t queued_knots = 0;
    {
        std::lock_guard state_lock(state_mutex_);
        queued_knots = state_.trajectory_queue_depth;
    }
    try {
        std::lock_guard lock(queue_mutex_);
        const auto referenced = references_locked();
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
            if (!referenced[joint]) return RK_ERROR_UNREFERENCED;
        if (command.sequence == 0 || command.sequence <= last_command_sequence_)
            return RK_ERROR_STALE_COMMAND;
        if (commands_.size() >= 128) return RK_ERROR_QUEUE_FULL;
        uint64_t pending_knots = queued_knots;
        for (const auto &pending : commands_)
            if (pending.segments != nullptr)
                pending_knots += pending.segments->segments.size();
        if (pending_knots + batch.segments.size() > RK_MAX_TRAJECTORY_QUEUE_POINTS)
            return RK_ERROR_QUEUE_FULL;
        auto payload = std::make_shared<const SegmentBatch>(std::move(batch));
        last_command_sequence_ = command.sequence;
        QueuedCommand queued;
        queued.command = command;
        queued.segments = std::move(payload);
        commands_.push_back(std::move(queued));
        commands_pending_.store(true, std::memory_order_release);
        queue_condition_.notify_all();
        return RK_OK;
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }
}

rk_result RobotRuntime::snapshot(rk_robot_state &out_state) const {
    std::lock_guard lock(state_mutex_);
    out_state = state_;
    return RK_OK;
}

rk_result RobotRuntime::snapshot_full(rk_robot_snapshot &out_snapshot, bool endpoint_coordinates) const {
    // The diagnostic lives with owner-controlled execution state. Every writer
    // to state_ holds owner_mutex_, so owner_lock alone yields a consistent view.
    std::lock_guard owner_lock(owner_mutex_);
    out_snapshot = {};
    out_snapshot.struct_size = sizeof(out_snapshot);
    out_snapshot.revision = blueprint_.revision;
    out_snapshot.calibration_revision = blueprint_.calibration_revision;
    out_snapshot.sequence = state_.sequence;
    out_snapshot.source_timestamp_ns = state_.source_timestamp_ns;
    out_snapshot.mode = state_.mode;
    out_snapshot.safety = state_.safety;
    out_snapshot.endpoint = state_.safety == RK_SAFETY_FAULT
        ? RK_ENDPOINT_FAULT : RK_ENDPOINT_CONNECTED;
    out_snapshot.joint_count = state_.joint_count;
    if (state_.joint_count > 0 && state_.joint_count <= RK_MAX_JOINTS) {
        std::memcpy(out_snapshot.position, state_.position, state_.joint_count * sizeof(double));
        std::memcpy(out_snapshot.velocity, state_.velocity, state_.joint_count * sizeof(double));
        std::memcpy(out_snapshot.effort, state_.effort, state_.joint_count * sizeof(double));
        std::memcpy(out_snapshot.setpoint_position, commanded_position_,
                    state_.joint_count * sizeof(double));
    }
    out_snapshot.fault_code = state_.safety == RK_SAFETY_FAULT ? latched_fault_code_ :
        control_.diagnostic_code;
    out_snapshot.received_timestamp_ns = state_.received_timestamp_ns;
    out_snapshot.trajectory_queue_depth = state_.trajectory_queue_depth;
    out_snapshot.trajectory_active = state_.trajectory_active;
    out_snapshot.trajectory_time_ns = state_.trajectory_time_ns;
    out_snapshot.trajectory_duration_ns = state_.trajectory_duration_ns;
    out_snapshot.trajectory_tag = state_.trajectory_tag;
    out_snapshot.trajectory_tag_time_ns = state_.trajectory_tag_time_ns;
    out_snapshot.session_state = state_.session_state;
    out_snapshot.active_plan_id = state_.active_plan_id;
    out_snapshot.committed_until_ns = state_.committed_until_ns;
    out_snapshot.queue_end_time_ns = state_.queue_end_time_ns;
    out_snapshot.sensor_count = state_.sensor_count;
    if (state_.sensor_count > 0 && state_.sensor_count <= RK_MAX_SENSORS) {
        std::memcpy(out_snapshot.sensors, state_.sensors,
                    state_.sensor_count * sizeof(rk_sensor_sample));
        uint32_t value_end = 0;
        for (uint32_t i = 0; i < state_.sensor_count; ++i) {
            const uint32_t off = state_.sensors[i].value_offset;
            const uint32_t cnt = state_.sensors[i].value_count;
            if (off <= RK_SENSOR_VALUE_POOL && cnt <= RK_SENSOR_VALUE_POOL - off)
                value_end = std::max(value_end, off + cnt);
            else {
                value_end = RK_SENSOR_VALUE_POOL;
                break;
            }
        }
        if (value_end > 0)
            std::memcpy(out_snapshot.sensor_values, state_.sensor_values,
                        value_end * sizeof(double));
    }
    if (endpoint_coordinates)
        for (uint32_t joint = 0; joint < state_.joint_count; ++joint) {
            out_snapshot.position[joint] = endpoint_->physical_observation(joint,
                out_snapshot.position[joint] - coordinate_offsets_[joint]);
            out_snapshot.setpoint_position[joint] = endpoint_->physical_position(joint,
                out_snapshot.setpoint_position[joint] - coordinate_offsets_[joint]);
        }
    return RK_OK;
}

bool RobotRuntime::running() const {
    std::lock_guard lock(queue_mutex_);
    return running_;
}

void RobotRuntime::run() {
    auto next_tick = std::chrono::steady_clock::now();
    for (;;) {
        {
            std::lock_guard lock(queue_mutex_);
            if (stopping_)
                break;
        }
        next_tick += period_;
        step_owner(monotonic_now_ns());
        std::unique_lock lock(queue_mutex_);
        queue_condition_.wait_until(lock, next_tick, [this] { return stopping_; });
        if (stopping_)
            break;
    }
}

rk_result RobotRuntime::step_owner(uint64_t timestamp_ns) {
    const auto apply_result = apply_pending_commands(timestamp_ns);
    if (apply_result != RK_OK)
        return apply_result;
    return publish_sample(timestamp_ns);
}

void RobotRuntime::set_externally_driven(bool value) noexcept {
    std::lock_guard lock(queue_mutex_);
    externally_driven_ = value;
}

void RobotRuntime::TrajectoryQueue::pop_front() {
    if (originals_ > 0) {
        removed_.push_back(std::move(knots_.front()));
        --originals_;
    } else {
        --appended_;
    }
    knots_.pop_front();
}

void RobotRuntime::TrajectoryQueue::clear() {
    for (std::size_t index = 0; index < originals_; ++index)
        removed_.push_back(std::move(knots_[index]));
    originals_ = 0;
    appended_ = 0;
    knots_.clear();
}

void RobotRuntime::TrajectoryQueue::append(std::vector<RuntimeTrajectoryPoint> &&added) {
    if (!knots_.empty() && !knots_.back().has_segment) {
        if (appended_ > 0) {
            --appended_;
        } else {
            end_marker_ = std::move(knots_.back());
            --originals_;
        }
        knots_.pop_back();
    }
    for (auto &knot : added) knots_.push_back(std::move(knot));
    appended_ += added.size();
}

void RobotRuntime::TrajectoryQueue::replace(Knots &&knots) {
    clear();
    knots_ = std::move(knots);
    appended_ = knots_.size();
}

void RobotRuntime::TrajectoryQueue::begin_tick() {
    removed_.clear();
    end_marker_.reset();
    originals_ = knots_.size();
    appended_ = 0;
}

void RobotRuntime::TrajectoryQueue::undo_tick() {
    for (std::size_t added = 0; added < appended_; ++added) knots_.pop_back();
    if (end_marker_) knots_.push_back(std::move(*end_marker_));
    for (auto it = removed_.rbegin(); it != removed_.rend(); ++it)
        knots_.push_front(std::move(*it));
    begin_tick();
}

void RobotRuntime::TrajectoryQueue::reset() {
    knots_.clear();
    begin_tick();
}

void RobotRuntime::ControlState::copy_active_from(
    const ControlState &src, uint32_t joint_count, uint32_t channel_count) {
    if (this == &src) return;
    const uint32_t joints = std::min<uint32_t>(joint_count, RK_MAX_JOINTS);
    const uint32_t servo_joints = std::min<uint32_t>(joint_count, RK_MAX_SERVO_JOINTS);
    const uint32_t traj_joints = std::min<uint32_t>(joint_count, RK_MAX_TRAJECTORY_JOINTS);
    const uint32_t channels = std::min<uint32_t>(channel_count, RK_MAX_PROCESS_CHANNELS);

    const bool had_gears = gears.touched;
    gears.copy_from(src.gears);
    if (servo_joints > 0 && (had_gears || src.gears.touched)) {
        if (src.gears.touched)
            std::copy_n(src.gear_additive_position, servo_joints, gear_additive_position);
        else
            std::fill_n(gear_additive_position, servo_joints, 0.0);
    }
    gear_invalid = src.gear_invalid;
    if (joints > 0) {
        std::copy_n(src.targets, joints, targets);
        std::copy_n(src.position_reference, joints, position_reference);
        std::copy_n(src.active, joints, active);
        std::copy_n(src.reference_initialized, joints, reference_initialized);
        std::copy_n(src.velocity_expiry_ns, joints, velocity_expiry_ns);
        std::copy_n(src.stop_ramp_positions, joints, stop_ramp_positions);
        std::copy_n(src.stop_ramp_velocities, joints, stop_ramp_velocities);
    }
    if (servo_joints > 0)
        std::copy_n(src.servos, servo_joints, servos);
    if (traj_joints > 0) {
        std::copy_n(src.control_acceleration, traj_joints, control_acceleration);
        std::copy_n(src.stop_path_accelerations, traj_joints, stop_path_accelerations);
    }
    if (!src.events.empty() || !events.empty())
        events = src.events;
    device_queue_end_ns = src.device_queue_end_ns;
    if (channels > 0) {
        std::copy_n(src.channel_values, channels, channel_values);
        std::copy_n(src.last_fired_values, channels, last_fired_values);
        std::copy_n(src.channel_hold_policies, channels, channel_hold_policies);
        std::copy_n(src.channel_has_fired, channels, channel_has_fired);
    }
    if (src.trajectory_history_valid) {
        trajectory_history.point.time_from_start_ns = src.trajectory_history.point.time_from_start_ns;
        trajectory_history.point.joint_count = src.trajectory_history.point.joint_count;
        trajectory_history.point.positions = src.trajectory_history.point.positions;
        trajectory_history.segment = src.trajectory_history.segment;
        trajectory_history.has_segment = src.trajectory_history.has_segment;
        trajectory_history.chunk_base_time_ns = src.trajectory_history.chunk_base_time_ns;
        trajectory_history.tag = src.trajectory_history.tag;
        trajectory_history.plan_id = src.trajectory_history.plan_id;
        trajectory_history.plan_flags = src.trajectory_history.plan_flags;
        trajectory_history.clock_primary_end_ns = src.trajectory_history.clock_primary_end_ns;
        trajectory_history.ends_at_rest = src.trajectory_history.ends_at_rest;
        if (traj_joints > 0)
            std::copy_n(src.trajectory_history.control_acceleration, traj_joints,
                trajectory_history.control_acceleration);
    } else if (trajectory_history_valid) {
        trajectory_history.point.positions.clear();
        trajectory_history.segment.coefficients.clear();
        trajectory_history.has_segment = false;
    }
    trajectory_history_valid = src.trajectory_history_valid;
    trajectory_time_ns = src.trajectory_time_ns;
    trajectory_active = src.trajectory_active;
    idle_plan_rest = src.idle_plan_rest;
    plan_just_submitted = src.plan_just_submitted;
    trajectory_tag = src.trajectory_tag;
    trajectory_tag_time_ns = src.trajectory_tag_time_ns;
    active_plan_id = src.active_plan_id;
    trajectory_rate = src.trajectory_rate;
    requested_feed_scale = src.requested_feed_scale;
    if (path_clock != src.path_clock)
        path_clock = src.path_clock;
    path_clock_width_periods = src.path_clock_width_periods;
    path_clock_rest_hold = src.path_clock_rest_hold;
    path_clock_discard_at_rest = src.path_clock_discard_at_rest;
    resume_restore_pending = src.resume_restore_pending;
    trajectory_time_remainder_ns = src.trajectory_time_remainder_ns;
    stop_ramp_time_ns = src.stop_ramp_time_ns;
    stop_ramp_duration_ns = src.stop_ramp_duration_ns;
    stop_ramp_active = src.stop_ramp_active;
    hold_requested = src.hold_requested;
    resume_requested = src.resume_requested;
    diagnostic_code = src.diagnostic_code;
    stop_ramp_hits_limit = src.stop_ramp_hits_limit;
    stop_ramp_homing = src.stop_ramp_homing;
}

void RobotRuntime::ControlState::reset() noexcept {
    gears.reset();
    std::fill_n(gear_additive_position, RK_MAX_SERVO_JOINTS, 0.0);
    gear_invalid = false;
    std::memset(targets, 0, sizeof(targets));
    std::memset(servos, 0, sizeof(servos));
    std::fill_n(position_reference, RK_MAX_JOINTS, 0.0);
    std::fill_n(active, RK_MAX_JOINTS, false);
    std::fill_n(reference_initialized, RK_MAX_JOINTS, false);
    std::fill_n(velocity_expiry_ns, RK_MAX_JOINTS, uint64_t{0});
    events.clear();
    device_queue_end_ns = 0;
    std::memset(channel_values, 0, sizeof(channel_values));
    std::memset(last_fired_values, 0, sizeof(last_fired_values));
    std::memset(channel_hold_policies, 0, sizeof(channel_hold_policies));
    std::fill_n(channel_has_fired, RK_MAX_PROCESS_CHANNELS, false);
    trajectory_history.point.time_from_start_ns = 0;
    trajectory_history.point.joint_count = 0;
    trajectory_history.point.positions.clear();
    trajectory_history.segment = {};
    trajectory_history.has_segment = false;
    trajectory_history.chunk_base_time_ns = 0;
    trajectory_history.tag = 0;
    trajectory_history.plan_id = 0;
    trajectory_history.plan_flags = 0;
    trajectory_history.clock_primary_end_ns = 0;
    trajectory_history.ends_at_rest = true;
    std::fill_n(trajectory_history.control_acceleration, RK_MAX_TRAJECTORY_JOINTS, 0.0);
    trajectory_history_valid = false;
    trajectory_time_ns = 0;
    trajectory_active = false;
    idle_plan_rest = false;
    plan_just_submitted = false;
    trajectory_tag = 0;
    trajectory_tag_time_ns = 0;
    active_plan_id = 0;
    trajectory_rate = 1.0;
    requested_feed_scale = 1.0;
    path_clock.reset();
    path_clock_width_periods = 0;
    path_clock_rest_hold = false;
    path_clock_discard_at_rest = false;
    resume_restore_pending = false;
    std::fill_n(control_acceleration, RK_MAX_TRAJECTORY_JOINTS, 0.0);
    trajectory_time_remainder_ns = 0.0;
    stop_ramp_time_ns = 0;
    stop_ramp_duration_ns = 0;
    std::fill_n(stop_ramp_positions, RK_MAX_JOINTS, 0.0);
    std::fill_n(stop_ramp_velocities, RK_MAX_JOINTS, 0.0);
    std::fill_n(stop_path_accelerations, RK_MAX_TRAJECTORY_JOINTS, 0.0);
    stop_ramp_active = false;
    hold_requested = false;
    resume_requested = false;
    diagnostic_code = 0;
    stop_ramp_hits_limit = false;
    stop_ramp_homing = false;
}

void RobotRuntime::reset_control() {
    trajectory_.clear();
    control_.reset();
}

void RobotRuntime::discard_pending_commands() noexcept {
    std::lock_guard owner_lock(owner_mutex_);
    discard_pending_commands_locked();
}

void RobotRuntime::discard_pending_commands_locked() noexcept {
    endpoint_->discard_pending();
    std::lock_guard state_lock(state_mutex_);
    if (state_backup_valid_) {
        copy_robot_state_active(state_, state_backup_);
        trajectory_.undo_tick();
        control_.copy_active_from(control_backup_, blueprint_.joint_count, blueprint_.channel_count);
        if(path_clock_tick_backup_ && control_.path_clock &&
                !control_.path_clock->restore(*path_clock_tick_backup_))std::terminate();
        if (blueprint_.brake_count > 0) {
            brake_interlocks_ = brake_backup_.interlocks;
            std::copy_n(brake_backup_.sample_sequences, blueprint_.brake_count, brake_sample_sequences_);
            std::copy_n(brake_backup_.sample_owner_ns, blueprint_.brake_count, brake_sample_owner_ns_);
            std::copy_n(brake_backup_.hold_positions, blueprint_.joint_count, brake_hold_positions_);
            std::copy_n(brake_backup_.powered, blueprint_.brake_count, brake_powered_);
            brakes_motion_ready_ = brake_backup_.motion_ready;
            brake_hold_active_ = brake_backup_.hold_active;
        }
        std::copy_n(channel_outputs_backup_, blueprint_.channel_count, channel_outputs_);
        std::copy_n(commanded_position_backup_, blueprint_.joint_count, commanded_position_);
        std::copy_n(velocity_anchor_pending_backup_, blueprint_.joint_count,
            velocity_anchor_pending_);
        state_backup_valid_ = false;
    }
}

void RobotRuntime::fail_tick(int32_t fault_code) noexcept {
    std::lock_guard owner_lock(owner_mutex_);
    {
        std::lock_guard state_lock(state_mutex_);
        if (state_.safety == RK_SAFETY_FAULT || state_.safety == RK_SAFETY_EMERGENCY_STOP) return;
    }
    // A fault already staged its emergency outputs. Do not roll them back
    // to the preceding powered reference when the session reports failure.
    discard_pending_commands_locked();
    latch_fault(true, fault_code);
}

void RobotRuntime::reset_state() noexcept {
    std::lock_guard owner_lock(owner_mutex_);
    {
        std::lock_guard queue_lock(queue_mutex_);
        commands_.clear();
        commands_pending_.store(false, std::memory_order_release);
        last_command_sequence_ = 0;
    }
    std::lock_guard state_lock(state_mutex_);
    std::memset(&state_, 0, sizeof(state_));
    state_.struct_size = sizeof(state_);
    state_.joint_count = blueprint_.joint_count;
    state_.safety = endpoint_ ? endpoint_->initial_safety_state() : static_cast<rk_safety_state>(RK_SAFETY_READY);
    state_.mode = state_.safety == RK_SAFETY_EMERGENCY_STOP ||
        state_.safety == RK_SAFETY_FAULT ? RK_ROBOT_MODE_FAULT : RK_ROBOT_MODE_IDLE;
    control_.reset();
    coordinate_offsets_.fill(0.0);
    reference_latched_.fill(false);
    limit_inputs_.fill(false);
    // A robot reset to its start has every output at its safe value again.
    for (uint32_t i = 0; i < blueprint_.channel_count && i < RK_MAX_PROCESS_CHANNELS; ++i)
        channel_outputs_[i] = blueprint_.channels[i].safe_value;
    latched_fault_code_ = 1;
    std::fill_n(commanded_position_, RK_MAX_JOINTS, 0.0);
    device_anchor_initialized_ = false;
    pending_device_stop_source_.reset();
    std::fill_n(commanded_position_backup_, RK_MAX_JOINTS, 0.0);
    std::fill_n(velocity_anchor_pending_, RK_MAX_JOINTS, false);
    std::fill_n(velocity_anchor_pending_backup_, RK_MAX_JOINTS, false);
    control_backup_.reset();
    for (auto &brake : brake_interlocks_) brake.reset();
    brakes_motion_ready_ = true;
    brake_hold_active_ = false;
    std::fill_n(brake_powered_, RK_MAX_JOINTS, false);
    std::fill_n(brake_sample_sequences_, RK_MAX_JOINTS, 0);
    std::fill_n(brake_sample_owner_ns_, RK_MAX_JOINTS, 0);
    trajectory_.reset();
    state_backup_valid_ = false;
}

} // namespace robotkit
