#include "runtime_internal.hpp"
#include "coupling_terms.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>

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
            auto &sensor_sample = next.sensors[i];
            if (!sensor_sample.sequence) continue;
            const auto &old = state_.sensors[i];
            sensor_sample.received_timestamp_ns = i < state_.sensor_count && old.sequence == sensor_sample.sequence
                && old.source_timestamp_ns == sensor_sample.source_timestamp_ns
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
