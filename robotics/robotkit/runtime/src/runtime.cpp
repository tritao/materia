#include "runtime_internal.hpp"
#include "coupling_terms.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <thread>
#include <utility>
#include <vector>

namespace robotkit {

namespace {

void project_commanded_couplings(const rk_robot_runtime_blueprint &blueprint, double *positions) {
    uint32_t followers[RK_MAX_JOINTS], count = 0;
    if (!internal::order_followers(blueprint.couplings, blueprint.coupling_count,
            blueprint.joint_count, nullptr, followers, count)) return;
    for (uint32_t index = 0; index < count; ++index)
        positions[followers[index]] = internal::coupled_follower_value(blueprint.couplings,
            blueprint.coupling_count, followers[index], positions, true);
}

} // namespace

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

rk_result RobotRuntime::poll_events(rk_event_record_batch &out_batch) {
    if (out_batch.struct_size < sizeof(out_batch)) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    out_batch.count = 0;
    out_batch.overflow = event_records_overflow_ ? 1u : 0u;
    event_records_overflow_ = false;
    while (!event_records_.empty() && out_batch.count < RK_MAX_EVENT_RECORDS) {
        out_batch.records[out_batch.count++] = event_records_.front();
        event_records_.pop_front();
    }
    return RK_OK;
}

rk_result RobotRuntime::channel_value(const char *channel, rk_event_value &out_value) const {
    if (!channel) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    for (uint32_t i = 0; i < blueprint_.channel_count; ++i) {
        if (std::strncmp(blueprint_.channels[i].id, channel, sizeof(blueprint_.channels[i].id)) != 0) continue;
        out_value = channel_outputs_[i];
        return RK_OK;
    }
    return RK_ERROR_INVALID_ARGUMENT;
}

void RobotRuntime::read_process_snapshot(ProcessSnapshot &out) const {
    std::lock_guard owner_lock(owner_mutex_);
    const uint32_t count = std::min<uint32_t>(blueprint_.channel_count, RK_MAX_PROCESS_CHANNELS);
    out.count = count;
    out.safety = state_.safety;
    if (count > 0)
        std::copy_n(channel_outputs_, count, out.values);
}

rk_result RobotRuntime::write_output(const char *channel, const rk_event_value &value) {
    if (!channel || channel[0] == '\0') return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    uint32_t index = blueprint_.channel_count;
    for (uint32_t i = 0; i < blueprint_.channel_count; ++i) {
        if (std::strncmp(blueprint_.channels[i].id, channel,
                sizeof(blueprint_.channels[i].id)) == 0) {
            index = i;
            break;
        }
    }
    if (index == blueprint_.channel_count ||
        blueprint_.channels[index].safe_value.kind != value.kind ||
        (value.kind != RK_EVENT_DIGITAL && value.kind != RK_EVENT_ANALOG) ||
        (value.kind == RK_EVENT_DIGITAL && value.digital > 1) ||
        (value.kind == RK_EVENT_ANALOG && !std::isfinite(value.analog)))
        return RK_ERROR_INVALID_ARGUMENT;

    const auto &safe = blueprint_.channels[index].safe_value;
    const bool is_safe = value.kind == RK_EVENT_DIGITAL
        ? value.digital == safe.digital : value.analog == safe.analog;
    if (state_.safety != RK_SAFETY_READY && !is_safe)
        return RK_ERROR_INVALID_STATE;
    const auto &current = channel_outputs_[index];
    const bool unchanged = value.kind == RK_EVENT_DIGITAL
        ? current.digital == value.digital : current.analog == value.analog;
    const auto result = endpoint_->write_output(index, value);
    if (result != RK_OK) return result;
    // The device may have made its output safe independently (including while paused).
    // Re-send an explicit write, but do not manufacture another host change record.
    if (unchanged && !control_.channel_has_fired[index]) return RK_OK;
    // A controller write supersedes this channel's old scheduled HOLD/resume latch.
    control_.channel_hold_policies[index] = RK_EVENT_KEEP;
    control_.channel_has_fired[index] = false;
    record_event(index, value, 0, 0, state_.source_timestamp_ns, RK_EVENT_CONTROLLER);
    return RK_OK;
}

void RobotRuntime::record_event(uint32_t channel_index, const rk_event_value &value,
    uint64_t plan_id, uint64_t scheduled_ns, uint64_t owner_ns, rk_event_cause cause) {
    const int follower = ElectronicGear::follower(blueprint_.channels[channel_index].id);
    if (follower >= 0 && std::strncmp(value.command, "gear.", 5) == 0) {
        if (endpoint_->executes_trajectory_queue() ||
            !control_.gears.event(follower, value, blueprint_.joint_count, scheduled_ns))
            control_.gear_invalid = true;
        if (control_.gears.relations[follower].active &&
            period_.count() * control_.gears.relations[follower].loop_hz > 1e9 + 0.5)
            control_.gear_invalid = true;
    }
    control_.channel_values[channel_index] = value;
    channel_outputs_[channel_index] = value;
    rk_event_record record{};
    record.plan_id = plan_id;
    record.scheduled_time_ns = scheduled_ns;
    record.applied_owner_time_ns = owner_ns;
    std::memcpy(record.channel, blueprint_.channels[channel_index].id, sizeof(record.channel));
    record.value = value;
    record.cause = cause;
    if (event_records_.size() == RK_MAX_EVENT_RECORDS) {
        event_records_.pop_front();
        event_records_overflow_ = true;
    }
    event_records_.push_back(record);
}

void RobotRuntime::safe_channels(uint64_t owner_ns, rk_event_cause cause, bool hold_only, bool commanded_stop) {
    for (uint32_t i = 0; i < blueprint_.channel_count; ++i) {
        if (hold_only && control_.channel_hold_policies[i] == RK_EVENT_KEEP) continue;
        if (commanded_stop && blueprint_.channels[i].stop_policy == RK_CHANNEL_KEEP_ON_STOP) continue;
        record_event(i, blueprint_.channels[i].safe_value, control_.active_plan_id,
            control_.trajectory_time_ns, owner_ns, cause);
    }
    if (!hold_only) control_.events.clear();
}

bool RobotRuntime::brake_stop_holding() const {
    return std::any_of(brake_interlocks_.begin(), brake_interlocks_.end(),
        [](const auto &brake) { return brake.holding_required(); });
}

int32_t RobotRuntime::update_brake_interlocks(uint64_t owner_ns, internal::BrakePowerMode mode,
    const rk_robot_state &sample) {
    const bool servo_enabled = mode == internal::BrakePowerMode::enabled;
    const bool stop_begins = mode == internal::BrakePowerMode::controlled_stop &&
        std::any_of(brake_interlocks_.begin(), brake_interlocks_.end(),
            [](const auto &brake) { return brake.release_coil(); });
    if (stop_begins) std::copy_n(sample.position, blueprint_.joint_count, brake_hold_positions_);
    brakes_motion_ready_ = true;
    int32_t fault = 0;
    for (uint32_t i = 0; i < blueprint_.brake_count; ++i) {
        const auto &binding = blueprint_.brakes[i];
        if (servo_enabled && !brake_powered_[i]) {
            // A coupled command is one affine state. Rebasing only the braked
            // shaft destroys its plan anchor when the load has settled through
            // compliance. The release hold below already uses observed positions.
            bool coupled = false;
            for (uint32_t term = 0; term < blueprint_.coupling_count; ++term)
                coupled = coupled || blueprint_.couplings[term].leader == binding.joint ||
                    blueprint_.couplings[term].follower == binding.joint;
            if (!coupled) commanded_position_[binding.joint] = sample.position[binding.joint];
            brake_powered_[i] = true;
        } else if (!servo_enabled) {
            brake_powered_[i] = false;
        }
        internal::BrakeReleaseFeedback feedback{};
        if (binding.released_sensor < sample.sensor_count) {
            const auto &sensor = sample.sensors[binding.released_sensor];
            if (sensor.value_count == 1) {
                feedback.sequence = sensor.sequence;
                feedback.received_ns = brake_sample_owner_ns_[i];
                const double value = RK_SENSOR_VALUE(sample, binding.released_sensor, 0);
                feedback.released = value == 1.0;
                if (value != 0.0 && value != 1.0) feedback.sequence = 0;
            }
        }
        auto &brake = brake_interlocks_[i];
        brake.update(mode, owner_ns, feedback);
        if (mode == internal::BrakePowerMode::controlled_stop &&
            brake.fault() != internal::BrakeReleaseFault::none)
            control_.diagnostic_code = RK_FAULT_BRAKE_FEEDBACK;
        brakes_motion_ready_ = brakes_motion_ready_ && brake.motion_ready();
        rk_event_value coil{};
        coil.kind = RK_EVENT_DIGITAL;
        coil.digital = brake.release_coil() ? 1 : 0;
        if (channel_outputs_[binding.release_channel].digital != coil.digital)
            record_event(binding.release_channel, coil, 0, 0, owner_ns, RK_EVENT_CONTROLLER);
        if (servo_enabled && brake.fault() != internal::BrakeReleaseFault::none)
            fault = brake.fault() == internal::BrakeReleaseFault::release_timeout
                ? RK_FAULT_BRAKE_RELEASE_TIMEOUT : RK_FAULT_BRAKE_FEEDBACK;
    }
    if (!servo_enabled) {
        brake_hold_active_ = brake_stop_holding();
    } else if (!brakes_motion_ready_ && !brake_hold_active_) {
        std::copy_n(sample.position, blueprint_.joint_count, brake_hold_positions_);
        brake_hold_active_ = true;
    } else if (brakes_motion_ready_) {
        brake_hold_active_ = false;
    }
    return fault;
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

std::array<bool, RK_MAX_JOINTS> RobotRuntime::references_locked() const {
    std::array<bool, RK_MAX_JOINTS> ready;
    ready.fill(true);
    for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
        ready[joint] = !reference_required_[joint] || reference_latched_[joint];
    for (uint32_t pass = 0; pass < blueprint_.joint_count; ++pass) {
        bool changed = false;
        for (uint32_t term = 0; term < blueprint_.coupling_count; ++term) {
            const auto &coupling = blueprint_.couplings[term];
            if (ready[coupling.follower] && !ready[coupling.leader]) {
                ready[coupling.follower] = false;
                changed = true;
            }
        }
        if (!changed) break;
    }
    return ready;
}

rk_result RobotRuntime::require_reference(uint32_t joint, bool required) {
    if (joint >= blueprint_.joint_count) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    std::lock_guard queue_lock(queue_mutex_);
    std::lock_guard state_lock(state_mutex_);
    if (!commands_.empty() || control_.trajectory_active || control_.stop_ramp_active ||
        std::abs(state_.velocity[joint]) > 1e-6 ||
        (control_.active[joint] && control_.targets[joint].mode == RK_TARGET_VELOCITY &&
         std::abs(control_.targets[joint].target) > 1e-6)) return RK_ERROR_INVALID_STATE;
    reference_required_[joint] = required;
    reference_latched_[joint] = false;
    return RK_OK;
}

rk_result RobotRuntime::latch_reference(uint32_t joint) {
    if (joint >= blueprint_.joint_count) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    std::lock_guard queue_lock(queue_mutex_);
    std::lock_guard state_lock(state_mutex_);
    if (!reference_required_[joint] || !commands_.empty() || control_.trajectory_active ||
        control_.stop_ramp_active || std::abs(state_.velocity[joint]) > 1e-6 ||
        (control_.active[joint] && control_.targets[joint].mode == RK_TARGET_VELOCITY &&
         std::abs(control_.targets[joint].target) > 1e-6))
        return RK_ERROR_INVALID_STATE;
    reference_latched_[joint] = true;
    return RK_OK;
}

rk_result RobotRuntime::reference_status(uint32_t joint, uint32_t &out_referenced) const {
    if (joint >= blueprint_.joint_count) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard queue_lock(queue_mutex_);
    out_referenced = references_locked()[joint] ? 1u : 0u;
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

rk_result RobotRuntime::calibrate_coordinates(const double *offsets, uint32_t count,
                                             const uint32_t *reference_joints, uint32_t reference_count) {
    if (!offsets || count != blueprint_.joint_count || reference_count > count ||
        (reference_count != 0 && !reference_joints)) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    std::lock_guard queue_lock(queue_mutex_);
    std::lock_guard state_lock(state_mutex_);
    if (pending_drive_calibration_ || pending_device_stop_source_) return RK_ERROR_INVALID_STATE;
    for (uint32_t i = 0; i < reference_count; ++i) {
        if (reference_joints[i] >= count || !reference_required_[reference_joints[i]])
            return RK_ERROR_INVALID_ARGUMENT;
        for (uint32_t j = 0; j < i; ++j)
            if (reference_joints[j] == reference_joints[i]) return RK_ERROR_INVALID_ARGUMENT;
    }
    if (blueprint_.calibration_revision == UINT64_MAX) return RK_ERROR_INVALID_STATE;
    if (state_.safety == RK_SAFETY_FAULT || state_.safety == RK_SAFETY_EMERGENCY_STOP)
        return RK_ERROR_SAFETY_STOPPED;
    if (!commands_.empty() || !trajectory_.empty() || control_.trajectory_active ||
        control_.stop_ramp_active || device_queue_active_ ||
        (endpoint_->executes_trajectory_queue() && state_.trajectory_queue_depth != 0))
        return RK_ERROR_INVALID_STATE;
    for (uint32_t joint = 0; joint < count; ++joint) {
        if (!std::isfinite(offsets[joint])) return RK_ERROR_INVALID_ARGUMENT;
        if (std::abs(state_.velocity[joint]) > 1e-6 ||
            (control_.active[joint] && control_.targets[joint].mode != RK_TARGET_POSITION &&
             control_.targets[joint].mode != RK_TARGET_SERVO)) return RK_ERROR_INVALID_STATE;
        const double delta = offsets[joint] - coordinate_offsets_[joint];
        if (!std::isfinite(delta) || !std::isfinite(state_.position[joint] + delta) ||
            !std::isfinite(commanded_position_[joint] + delta) ||
            !std::isfinite(control_.position_reference[joint] + delta) ||
            (control_.active[joint] && !std::isfinite(control_.targets[joint].target + delta)))
            return RK_ERROR_INVALID_ARGUMENT;
    }
    // A coordinate translation has no affine coupling intercept: those are
    // already carried in both endpoint and logical coordinates by the blueprint.
    for (uint32_t i = 0; i < blueprint_.coupling_count; ++i) {
        const auto &term = blueprint_.couplings[i];
        if (!internal::first_term_of_follower(blueprint_.couplings, i)) continue;
        double expected = 0.0;
        for (uint32_t k = 0; k < blueprint_.coupling_count; ++k)
            if (blueprint_.couplings[k].follower == term.follower)
                expected += blueprint_.couplings[k].ratio * offsets[blueprint_.couplings[k].leader];
        if (!std::isfinite(expected) || std::abs(offsets[term.follower] - expected) > 1e-6)
            return RK_ERROR_INVALID_ARGUMENT;
    }
    for (uint32_t joint = 0; joint < count; ++joint) {
        const double delta = offsets[joint] - coordinate_offsets_[joint];
        state_.position[joint] += delta;
        commanded_position_[joint] += delta;
        control_.position_reference[joint] += delta;
        if (control_.active[joint]) control_.targets[joint].target += delta;
        coordinate_offsets_[joint] = offsets[joint];
    }
    for (uint32_t i = 0; i < reference_count; ++i)
        reference_latched_[reference_joints[i]] = true;
    ++blueprint_.calibration_revision;
    state_backup_valid_ = false;
    return RK_OK;
}

rk_result RobotRuntime::calibrate_home_drives(const uint32_t *joints, const double *side_zeros,
                                            uint32_t count) {
    if (!joints || !side_zeros || count == 0 || count > blueprint_.joint_count)
        return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    std::lock_guard queue_lock(queue_mutex_);
    std::lock_guard state_lock(state_mutex_);
    const bool queued_endpoint = endpoint_->executes_trajectory_queue();
    if (pending_device_stop_source_) return RK_ERROR_INVALID_STATE;
    if (pending_drive_calibration_) {
        const auto &pending = *pending_drive_calibration_;
        if (count != pending.count) return RK_ERROR_INVALID_STATE;
        for (uint32_t i = 0; i < count; ++i)
            if (joints[i] != pending.joints[i] || side_zeros[i] != pending.zeros[i])
                return RK_ERROR_INVALID_STATE;
    }
    if (state_.safety == RK_SAFETY_FAULT || state_.safety == RK_SAFETY_EMERGENCY_STOP)
        return RK_ERROR_SAFETY_STOPPED;
    if (!commands_.empty() || !trajectory_.empty() || control_.trajectory_active ||
        control_.stop_ramp_active) return RK_ERROR_INVALID_STATE;
    for (uint32_t i = 0; i < blueprint_.joint_count; ++i)
        if (std::abs(state_.velocity[i]) > 1e-6 ||
            (control_.active[i] && control_.targets[i].mode != RK_TARGET_POSITION &&
             control_.targets[i].mode != RK_TARGET_SERVO)) return RK_ERROR_INVALID_STATE;
    std::array<double, RK_MAX_JOINTS> deltas{};
    const auto referenced = references_locked();
    for (uint32_t i = 0; i < count; ++i) {
        const auto joint = joints[i];
        if (joint >= blueprint_.joint_count || !std::isfinite(side_zeros[i]))
            return RK_ERROR_INVALID_ARGUMENT;
        for (uint32_t k = 0; k < i; ++k)
            if (joints[k] == joint) return RK_ERROR_INVALID_ARGUMENT;
        if (!referenced[joint]) return RK_ERROR_UNREFERENCED;
        deltas[i] = coordinate_offsets_[joint] - side_zeros[i];
        if (!std::isfinite(deltas[i]) || !std::isfinite(state_.position[joint] - deltas[i]))
            return RK_ERROR_INVALID_ARGUMENT;
    }
    if (blueprint_.calibration_revision == UINT64_MAX) return RK_ERROR_INVALID_STATE;
    if (queued_endpoint && !pending_drive_calibration_) {
        PendingDriveCalibration pending;
        pending.count = count;
        for (uint32_t i = 0; i < count; ++i) {
            pending.joints[i] = joints[i]; pending.zeros[i] = side_zeros[i]; pending.deltas[i] = deltas[i];
        }
        pending_drive_calibration_ = pending;
    }
    if (!pending_drive_calibration_ || !pending_drive_calibration_->acknowledged) {
        const auto result = endpoint_->rebase_counters(joints,
            pending_drive_calibration_ ? pending_drive_calibration_->deltas.data() : deltas.data(), count);
        if (result != RK_OK) {
            if (result == RK_ERROR_INVALID_ARGUMENT || result == RK_ERROR_UNSUPPORTED ||
                result == RK_ERROR_INVALID_STATE) pending_drive_calibration_.reset();
            return result;
        }
        if (pending_drive_calibration_) pending_drive_calibration_->acknowledged = true;
    }
    if (queued_endpoint || endpoint_->reconstructs_motor_feedback()) {
        // Shaft origins already shifted; refresh the independent axes reconstructed from those counters too.
        auto fresh = state_;
        const auto result = endpoint_->sample(last_owner_timestamp_ns_, fresh);
        if (result != RK_OK) return result;
        if (fresh.joint_count != blueprint_.joint_count) return RK_ERROR_BACKEND;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            const double delta = fresh.position[joint] + coordinate_offsets_[joint] - state_.position[joint];
            if (!queued_endpoint) {
                commanded_position_[joint] += delta;
                control_.position_reference[joint] += delta;
                if (control_.active[joint]) control_.targets[joint].target += delta;
            }
            state_.position[joint] = fresh.position[joint] + coordinate_offsets_[joint];
            state_.velocity[joint] = fresh.velocity[joint];
            state_.effort[joint] = fresh.effort[joint];
        }
        state_.source_timestamp_ns = fresh.source_timestamp_ns;
        state_.received_timestamp_ns = fresh.received_timestamp_ns;
    } else {
        for (uint32_t i = 0; i < count; ++i) state_.position[joints[i]] -= deltas[i];
    }
    if (queued_endpoint) std::copy_n(state_.position, blueprint_.joint_count, commanded_position_);
    // Independently captured sides are observations in the rebased frame.
    // Their commanded coordinates must again follow the nominal coupling;
    // retaining pre-calibration side offsets makes the next coupled plan jump.
    project_commanded_couplings(blueprint_, commanded_position_);
    pending_drive_calibration_.reset();
    ++blueprint_.calibration_revision;
    state_backup_valid_ = false;
    return RK_OK;
}

rk_result RobotRuntime::limit_input(uint32_t joint, bool active) {
    std::lock_guard owner_lock(owner_mutex_);
    std::lock_guard queue_lock(queue_mutex_);
    if (joint >= blueprint_.joint_count) return RK_ERROR_INVALID_ARGUMENT;
    limit_inputs_[joint] = active;
    if (active) {
        commands_.clear();
        commands_pending_.store(false, std::memory_order_release);
        latch_fault(true, RK_FAULT_LIMIT_SWITCH);
    }
    return RK_OK;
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

void RobotRuntime::latch_fault(bool clear_control, int32_t fault_code) {
    safe_channels(current_owner_time_ns_, RK_EVENT_STOP_SAFE);
    rk_robot_command emergency_stop{};
    emergency_stop.struct_size = sizeof(emergency_stop);
    emergency_stop.sequence = ++endpoint_command_sequence_;
    emergency_stop.kind = RK_COMMAND_EMERGENCY_STOP;
    endpoint_->apply(emergency_stop);
    if (clear_control)
        reset_control();
    latched_fault_code_ = fault_code;
    std::lock_guard state_lock(state_mutex_);
    if (clear_control) {
        state_.trajectory_queue_depth = 0;
        state_.trajectory_active = 0;
        state_.trajectory_time_ns = 0;
        state_.trajectory_duration_ns = 0;
        state_.trajectory_tag = 0;
        state_.trajectory_tag_time_ns = 0;
        state_.active_plan_id = 0;
        state_.committed_until_ns = 0;
        state_.queue_end_time_ns = 0;
    }
    state_.mode = RK_ROBOT_MODE_FAULT;
    state_.safety = RK_SAFETY_FAULT;
    state_.session_state = RK_SESSION_FAULTED;
    state_backup_valid_ = false;
}

rk_result RobotRuntime::publish_sample(uint64_t timestamp_ns) {
    return publish_sample_impl(timestamp_ns, nullptr, RK_OK);
}

rk_result RobotRuntime::publish_presampled(uint64_t timestamp_ns,
                                           const rk_robot_state &sample,
                                           rk_result sample_result) {
    return publish_sample_impl(timestamp_ns, &sample, sample_result);
}

rk_result RobotRuntime::publish_sample_impl(uint64_t timestamp_ns,
                                            const rk_robot_state *sample,
                                            rk_result sample_result) {
    std::lock_guard owner_lock(owner_mutex_);
    last_owner_timestamp_ns_ = timestamp_ns;
    // Every writer to state_ holds owner_mutex_, so reading state_ needs no state_mutex_.
    const auto runtime_mode = state_.mode;
    const auto runtime_safety = state_.safety;
    const auto trajectory_queue_depth = state_.trajectory_queue_depth;
    const auto trajectory_active = state_.trajectory_active;
    const auto trajectory_time_ns = state_.trajectory_time_ns;
    const auto trajectory_duration_ns = state_.trajectory_duration_ns;
    const auto trajectory_tag = state_.trajectory_tag;
    const auto trajectory_tag_time_ns = state_.trajectory_tag_time_ns;
    const auto session_state = state_.session_state;
    const auto active_plan_id = state_.active_plan_id;
    const auto committed_until_ns = state_.committed_until_ns;
    const auto queue_end_time_ns = state_.queue_end_time_ns;
    rk_robot_state &next = owner_sample_state_;
    rk_result result;
    if (sample) {
        copy_robot_state_active(next, *sample);
        result = sample_result;
    } else {
        copy_robot_state_active(next, state_);
        next.source_timestamp_ns = 0;
        next.received_timestamp_ns = 0;
        next.sensor_count = 0;
        result = endpoint_->sample(timestamp_ns, next);
    }
    if (result == RK_OK && next.joint_count == blueprint_.joint_count)
        for (uint32_t joint = 0; joint < next.joint_count; ++joint)
            next.position[joint] += coordinate_offsets_[joint];
    if (endpoint_->executes_trajectory_queue()) {
        control_.diagnostic_code = endpoint_->diagnostic_code();
        // The runtime's copy of the device's queue follows the device's path time, so it runs
        // out a little after the device finishes, and until then a plan joins it. The queue is
        // active until both are done: a plan submitted after that starts afresh instead of
        // joining a queue the device has already finished.
        device_queue_active_ = next.trajectory_active != 0;
        if (control_.trajectory_active) next.trajectory_active = 1;
    }
    next.mode = runtime_mode;
    if (!endpoint_->executes_trajectory_queue()) {
        next.trajectory_queue_depth = trajectory_queue_depth;
        next.trajectory_active = trajectory_active;
        next.trajectory_time_ns = trajectory_time_ns;
        next.trajectory_duration_ns = trajectory_duration_ns;
        next.trajectory_tag = trajectory_tag;
        next.trajectory_tag_time_ns = trajectory_tag_time_ns;
        next.session_state = session_state;
        next.active_plan_id = active_plan_id;
        next.committed_until_ns = committed_until_ns;
        next.queue_end_time_ns = queue_end_time_ns;
    }
    if (!endpoint_->reports_safety_state())
        next.safety = runtime_safety;
    else if (next.safety == RK_SAFETY_EMERGENCY_STOP || next.safety == RK_SAFETY_FAULT)
        next.mode = RK_ROBOT_MODE_FAULT;
    if (next.safety == RK_SAFETY_EMERGENCY_STOP || next.safety == RK_SAFETY_FAULT)
        next.session_state = RK_SESSION_FAULTED;
    const auto sample_validation = result == RK_OK
        ? rk_robot_state_validate(&next) : RK_OK;
    const auto configured_sensor_count = blueprint_.sensor_count == 0 ? 3 : blueprint_.sensor_count;
    if (result != RK_OK || sample_validation != RK_OK ||
        next.joint_count != blueprint_.joint_count ||
        next.sensor_count > configured_sensor_count ||
            (next.sensor_count != 0 && next.sensor_count != configured_sensor_count)) {
        std::fprintf(stderr, "RobotRuntime observation rejected: result=%d joints=%u/%u sensors=%u/%u\n", result, next.joint_count, blueprint_.joint_count, next.sensor_count, configured_sensor_count);
        latch_fault();
        return result != RK_OK ? result : RK_ERROR_BACKEND;
    }
    const double tolerance = blueprint_.observed_limit_tolerance;
    // Position representation roundoff only. Physical stop compliance belongs to the explicit model tolerance/overtravel.
    const double precision = endpoint_->observed_position_precision();
    for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
        const auto &limits = blueprint_.joints[joint];
        const double margin = tolerance + blueprint_.joint_overtravel[joint];
        if (next.position[joint] < limits.lower_limit - margin -
                precision * std::max(1.0, std::abs(limits.lower_limit)) ||
            next.position[joint] > limits.upper_limit + margin +
                precision * std::max(1.0, std::abs(limits.upper_limit))) {
            std::fprintf(stderr, "RobotRuntime observed limit: joint=%u position=%.17g bounds=[%.17g,%.17g] margin=%.17g precision=%.17g\n", joint, next.position[joint], limits.lower_limit, limits.upper_limit, margin, precision);
            latch_fault();
            return RK_ERROR_LIMIT;
        }
    }
    {
        const bool had_device_stop = pending_device_stop_source_.has_value();
        const bool clear_device_stop = had_device_stop &&
            next.source_timestamp_ns > *pending_device_stop_source_ &&
            next.trajectory_active == 0 && next.trajectory_queue_depth == 0 &&
            next.safety != RK_SAFETY_FAULT && next.safety != RK_SAFETY_EMERGENCY_STOP &&
            std::all_of(next.velocity, next.velocity + blueprint_.joint_count,
                [](double velocity) { return std::abs(velocity) <= 1e-6; });
        if (clear_device_stop) {
            std::lock_guard queue_lock(queue_mutex_);
            pending_device_stop_source_.reset();
        }
        std::lock_guard state_lock(state_mutex_);
        // The first accepted observation establishes the held origin for untouched joints.
        // Explicit commands and plans already own their anchors, even before that observation.
        if (state_.sequence == 0 && !control_.trajectory_active && trajectory_.empty() &&
            !control_.stop_ramp_active) {
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                if (!control_.active[joint]) commanded_position_[joint] = next.position[joint];
            // Feedback can include independent settling of coupled shafts.
            // Held commands must describe one consistent coupling state.
            project_commanded_couplings(blueprint_, commanded_position_);
        }
        next.sequence = state_.sequence + 1;
        // Source epoch zero is valid. Receipt is always the local monotonic
        // acceptance clock, never the caller's simulation/source tick.
        next.received_timestamp_ns = monotonic_now_ns();
        for (uint32_t i = 0; i < next.sensor_count; ++i) {
            auto &sample = next.sensors[i];
            if (!sample.sequence) continue;
            const auto &old = state_.sensors[i];
            sample.received_timestamp_ns = i < state_.sensor_count && old.sequence == sample.sequence
                && old.source_timestamp_ns == sample.source_timestamp_ns
                ? old.received_timestamp_ns : next.received_timestamp_ns;
        }
        for (uint32_t i = 0; i < blueprint_.brake_count; ++i) {
            const auto slot = blueprint_.brakes[i].released_sensor;
            if (slot < next.sensor_count && next.sensors[slot].sequence != brake_sample_sequences_[i]) {
                brake_sample_sequences_[i] = next.sensors[slot].sequence;
                brake_sample_owner_ns_[i] = timestamp_ns;
            }
        }
        next.struct_size = sizeof(next);
        if (clear_device_stop) {
            std::copy_n(next.position, blueprint_.joint_count, commanded_position_);
            project_commanded_couplings(blueprint_, commanded_position_);
        }
        if (had_device_stop && !clear_device_stop && next.safety != RK_SAFETY_FAULT &&
            next.safety != RK_SAFETY_EMERGENCY_STOP) {
            next.mode = RK_ROBOT_MODE_STOPPING;
            next.session_state = RK_SESSION_STOPPING;
            next.trajectory_active = 1;
        }
        copy_robot_state_active(state_, next);
        if (endpoint_->executes_trajectory_queue() && !device_anchor_initialized_ &&
            next.source_timestamp_ns != 0 && result == RK_OK &&
            !control_.trajectory_active && trajectory_.empty() && !control_.stop_ramp_active) {
            // A device boots with its own counter origin. Model placement is
            // not evidence of the held motor coordinates; seed only once.
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                if (!control_.active[joint]) commanded_position_[joint] = next.position[joint];
            project_commanded_couplings(blueprint_, commanded_position_);
            device_anchor_initialized_ = true;
        }
        // After velocity control stops, use its observed resting position as
        // the next plan anchor. Position-controlled and untouched joints keep
        // their commanded anchor despite small observation offsets.
        if (!control_.trajectory_active && trajectory_.empty() &&
            !control_.stop_ramp_active)
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                if (!control_.active[joint] && velocity_anchor_pending_[joint])
                    commanded_position_[joint] = next.position[joint];
        state_backup_valid_ = false;
    }
    return RK_OK;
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

rk_result RobotRuntime::device_input(const char *switch_id, rk_device_input_observation &out) const {
    if (!switch_id || !*switch_id) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    return endpoint_ ? endpoint_->device_input(switch_id, out) : RK_ERROR_BACKEND;
}

rk_result RobotRuntime::device_homing_control(const rk_device_homing_control &control) {
    if (control.struct_size < sizeof(control) || control.action > 5 || !control.sequence || !control.scope)
        return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    std::lock_guard queue_lock(queue_mutex_);
    if (control.action == 5) {
        const auto result = endpoint_ ? endpoint_->device_homing_control(control) : RK_ERROR_BACKEND;
        std::lock_guard state_lock(state_mutex_);
        safe_channels(current_owner_time_ns_, RK_EVENT_STOP_SAFE);
        commands_.clear();
        commands_pending_.store(false, std::memory_order_release);
        reset_control(); pending_homing_stop_.reset();
        state_.mode = RK_ROBOT_MODE_FAULT; state_.safety = RK_SAFETY_EMERGENCY_STOP;
        state_backup_valid_ = false;
        // A counter batch may already have applied: retain uncertain calibration.
        return result;
    }
    if (pending_homing_stop_ || pending_drive_calibration_ || pending_device_stop_source_) return RK_ERROR_INVALID_STATE;
    const auto result = endpoint_ ? endpoint_->device_homing_control(control) : RK_ERROR_BACKEND;
    if (result == RK_OK && control.action == 4) pending_homing_stop_ = control.sequence;
    return result;
}

rk_result RobotRuntime::device_homing_status(uint64_t sequence) {
    if (!sequence) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    const auto result = endpoint_ ? endpoint_->device_homing_status(sequence) : RK_ERROR_BACKEND;
    std::lock_guard queue_lock(queue_mutex_);
    if (pending_homing_stop_ && *pending_homing_stop_ == sequence) {
        if (result == RK_OK) {
            std::lock_guard state_lock(state_mutex_);
            safe_channels(current_owner_time_ns_, RK_EVENT_STOP_SAFE, false, true);
            commands_.clear();
            commands_pending_.store(false, std::memory_order_release);
            reset_control();
            device_queue_active_ = false;
            state_.trajectory_active = 0; state_.trajectory_queue_depth = 0;
            state_.active_plan_id = 0; state_.committed_until_ns = 0;
            state_.queue_end_time_ns = 0;
            state_.mode = RK_ROBOT_MODE_STOPPING; state_.safety = RK_SAFETY_STOPPING;
            // The acknowledgment precedes completion of device deceleration.
            // Hold admissions until fresh stationary feedback supplies the
            // actual anchor, including independently held squaring sides.
            pending_device_stop_source_ = state_.source_timestamp_ns;
            state_backup_valid_ = false;
            pending_homing_stop_.reset();
        } else if (result == RK_ERROR_INVALID_STATE) pending_homing_stop_.reset();
    }
    // The caller must not act on its pre-ack snapshot in this same tick.
    // Report readiness only after the rest barrier has refreshed the anchor.
    if (result == RK_OK && pending_device_stop_source_) return RK_ERROR_STALE_STATE;
    return result;
}

} // namespace robotkit
