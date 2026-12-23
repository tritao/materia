#include "robotkit_runtime.hpp"
#include "coupling_terms.hpp"
#include "clock_step_admission.hpp"
#include "trajectory_path_clock_certificate.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <memory>
#include <new>
#include <utility>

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

void reset_robot_command(rk_robot_command &cmd, uint32_t prev_targets) noexcept {
    cmd.struct_size = sizeof(cmd);
    cmd.sequence = 0;
    cmd.timestamp_ns = 0;
    cmd.kind = RK_COMMAND_NONE;
    cmd.target_count = 0;
    cmd.expires_at_ns = 0;
    cmd.reference_duration = 0.0;
    cmd.feed_scale = 0.0;
    if (prev_targets > 0) {
        const uint32_t t = std::min<uint32_t>(prev_targets, RK_MAX_JOINTS);
        std::memset(cmd.targets, 0, t * sizeof(cmd.targets[0]));
        const uint32_t s = std::min<uint32_t>(t, RK_MAX_SERVO_JOINTS);
        std::memset(cmd.servos, 0, s * sizeof(cmd.servos[0]));
        std::memset(cmd.reference_end_position, 0, s * sizeof(cmd.reference_end_position[0]));
        std::memset(cmd.reference_end_velocity, 0, s * sizeof(cmd.reference_end_velocity[0]));
    }
}

void copy_robot_command_active(rk_robot_command &dst, const rk_robot_command &src,
                               uint32_t prev_dst_targets) noexcept {
    reset_robot_command(dst, prev_dst_targets);
    dst.struct_size = src.struct_size;
    dst.sequence = src.sequence;
    dst.timestamp_ns = src.timestamp_ns;
    dst.kind = src.kind;
    dst.target_count = src.target_count;
    dst.expires_at_ns = src.expires_at_ns;
    dst.reference_duration = src.reference_duration;
    dst.feed_scale = src.feed_scale;
    const uint32_t t = std::min<uint32_t>(src.target_count, RK_MAX_JOINTS);
    if (t > 0) {
        std::memcpy(dst.targets, src.targets, t * sizeof(dst.targets[0]));
        const uint32_t s = std::min<uint32_t>(t, RK_MAX_SERVO_JOINTS);
        std::memcpy(dst.servos, src.servos, s * sizeof(dst.servos[0]));
        std::memcpy(dst.reference_end_position, src.reference_end_position,
                    s * sizeof(dst.reference_end_position[0]));
        std::memcpy(dst.reference_end_velocity, src.reference_end_velocity,
                    s * sizeof(dst.reference_end_velocity[0]));
    }
}

struct ClockPreviewSnapshot {
    uint64_t trajectory_time_ns = 0;
    long double trajectory_time_remainder_ns = 0.0;
    double trajectory_rate = 1.0;
    uint64_t device_queue_end_ns = 0;
    uint64_t stop_ramp_time_ns = 0;
    bool plan_just_submitted = false;
    bool hold_requested = false;
    bool resume_requested = false;
    uint32_t stop_accel_count = 0;
    double stop_path_accelerations[RK_MAX_TRAJECTORY_JOINTS]{};
};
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

namespace {

uint64_t monotonic_now_ns() {
    const auto now = std::chrono::steady_clock::now().time_since_epoch();
    return static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(now).count());
}

bool lifecycle_kind(rk_command_kind kind) {
    return kind != RK_COMMAND_NONE && kind != RK_COMMAND_JOINT_TARGETS &&
        kind != RK_COMMAND_TRAJECTORY_SEGMENTS && kind != RK_COMMAND_FEED_OVERRIDE;
}

}  // namespace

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

namespace {

uint32_t queued_knot_count(const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &trajectory) {
    return trajectory.empty() ? 0u : static_cast<uint32_t>(trajectory.size() - 1);
}

RobotRuntime::RuntimeSegment native_segment(const robotkit::TrajectorySegment &input, uint64_t base_time) {
    RobotRuntime::RuntimeSegment segment;
    segment.t0_ns = static_cast<int64_t>(base_time + input.time_from_start_ns);
    segment.duration_ns = static_cast<int64_t>(input.duration_ns);
    segment.degree = input.degree;
    segment.joint_count = input.joint_count;
    segment.coefficients.resize(static_cast<std::size_t>(input.joint_count) * (input.degree + 1));
    for (uint32_t joint = 0; joint < input.joint_count; ++joint)
        std::copy_n(input.coefficients[joint].value, input.degree + 1,
            segment.coefficients.begin() + static_cast<std::ptrdiff_t>(joint) * (input.degree + 1));
    return segment;
}

void evaluate_knot(const RobotRuntime::RuntimeTrajectoryPoint &knot, uint64_t time_ns,
                   double *positions, double *velocities = nullptr,
                   double *accelerations = nullptr, double *jerks = nullptr) {
    mk_trajectory_state evaluated{};
    if (knot.has_segment) {
        const auto elapsed = time_ns > knot.point.time_from_start_ns
            ? std::min(time_ns - knot.point.time_from_start_ns,
                static_cast<uint64_t>(knot.segment.duration_ns)) : 0;
        motionkit::evaluate_segment(knot.segment.native(), static_cast<double>(elapsed) * 1e-9,
            evaluated);
    } else {
        evaluated.joint_count = knot.point.joint_count;
        std::copy_n(knot.point.positions.data(), evaluated.joint_count, evaluated.position);
    }
    std::copy_n(evaluated.position, evaluated.joint_count, positions);
    if (velocities) std::copy_n(evaluated.velocity, evaluated.joint_count, velocities);
    if (accelerations) std::copy_n(evaluated.acceleration, evaluated.joint_count, accelerations);
    if (jerks) std::copy_n(evaluated.jerk, evaluated.joint_count, jerks);
}

/**
  Validates `added` (segment knots, then an end marker) as an extension of
  `queued`, which was valid when queued. The checks are per segment and per
  junction, so the new segments and the queued segment they join are all
  that need checking: an append costs its own length, not the queue's.

  `start_tolerance`, when given, is the submitted plan's per-joint start position tolerance, which
  the validator applies to the path's first state (`mk_limits::position_start_tolerance`).
**/
rk_result validate_appended_path(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queued,
    const std::vector<RobotRuntime::RuntimeTrajectoryPoint> &added,
    const rk_robot_runtime_blueprint &blueprint, bool homing = false,
    const double *start_tolerance = nullptr, bool junction_only = false) {
    if (junction_only && queued.empty()) return RK_OK;
    if (!junction_only && !queued.empty()) {
        // The queued source already owns its certificate. Check the incoming
        // source independently before checking the seam, so an unchecked
        // neighbour cannot remove a checked source's jerk claim (or add one).
        const auto incoming = validate_appended_path({}, added, blueprint, homing,
            start_tolerance);
        return incoming == RK_OK
            ? validate_appended_path(queued, added, blueprint, homing, start_tolerance, true)
            : incoming;
    }
    const auto limits_storage = std::make_unique<mk_limits>();
    const auto report_storage = std::make_unique<mk_validation_report>();
    auto &limits = *limits_storage;
    auto &report = *report_storage;
    mk_trajectory_handle handle{};
    if (mk_trajectory_create(blueprint.joint_count, &handle) != MK_OK)
        return RK_ERROR_OUT_OF_MEMORY;
    uint32_t segments = 0;
    bool jerk_unchecked = !junction_only;
    auto append = [&](const RobotRuntime::RuntimeTrajectoryPoint &knot) {
        if (!knot.has_segment) return true;
        const auto native = knot.segment.native();
        if (mk_trajectory_append_segment(handle, &native) != MK_OK) return false;
        const bool unchecked = (knot.plan_flags & RK_PLAN_JERK_UNCHECKED) != 0;
        if (junction_only) jerk_unchecked |= unchecked;
        else jerk_unchecked &= unchecked;
        ++segments;
        return true;
    };
    for (auto it = queued.rbegin(); it != queued.rend(); ++it)
        if (it->has_segment) {
            if (!append(*it)) {
                mk_trajectory_destroy(handle);
                return RK_ERROR_LIMIT;
            }
            break;
        }
    for (const auto &knot : added) {
        if (!append(knot)) {
            mk_trajectory_destroy(handle);
            return RK_ERROR_LIMIT;
        }
        if (junction_only && knot.has_segment) break;
    }
    if (segments == 0) {
        mk_trajectory_destroy(handle);
        return RK_OK;
    }
    limits.struct_size = sizeof(limits);
    limits.joint_count = blueprint.joint_count;
    limits.executor_time_resolution_ns=1;
    if(!jerk_unchecked && !internal::apply_clock_step_admission(blueprint,limits,1)) {
        mk_trajectory_destroy(handle);return RK_ERROR_INVALID_ARGUMENT;
    }
    limits.max_continuity_jump[0] = 1e-9;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        const auto &source = blueprint.joints[joint];
        // A process drive may be compressing its end cushion while the motion
        // planner carries a constant observation of that joint.
        limits.position_claimed[joint] = blueprint.struct_size >=
            offsetof(rk_robot_runtime_blueprint, sensor_joint) &&
            blueprint.external_joint[joint] ? 0 : 1;
        const bool has_overtravel = blueprint.struct_size >=
            offsetof(rk_robot_runtime_blueprint, joint_overtravel) + sizeof(blueprint.joint_overtravel);
        const double travel = homing && has_overtravel ? blueprint.joint_overtravel[joint] : 0.0;
        limits.position_lower[joint] = source.lower_limit - travel;
        limits.position_upper[joint] = source.upper_limit + travel;
        if (start_tolerance != nullptr) limits.position_start_tolerance[joint] = start_tolerance[joint];
        if (!std::isfinite(limits.position_lower[joint]) ||
            !std::isfinite(limits.position_upper[joint])) {
            mk_trajectory_destroy(handle);
            return RK_ERROR_LIMIT;
        }
        limits.max_velocity[joint] = source.max_velocity;
        limits.max_acceleration[joint] = source.max_acceleration;
        limits.max_jerk[joint] = source.max_jerk;
        limits.derivative_claimed[joint] = ((source.limit_flags & RK_LIMIT_VELOCITY) ? 1u : 0u) |
            ((source.limit_flags & RK_LIMIT_ACCELERATION) ? 2u : 0u) |
            ((source.limit_flags & RK_LIMIT_JERK) ? 4u : 0u);
        // TOPP-RA explicitly leaves jerk unchecked. Preserve V/A enforcement
        // and report only a cheap jerk summary. A seam touching an unchecked
        // source makes no jerk claim; checked sources remain checked separately.
        if(jerk_unchecked)
            limits.derivative_claimed[joint] = (limits.derivative_claimed[joint]&~4u) | MK_DERIVATIVE_JERK_SUMMARY_ONLY;
    }
    report.struct_size = sizeof(report);
    const auto result = mk_validate(handle, &limits, &report);
    mk_trajectory_destroy(handle);
    if (result != MK_OK) return RK_ERROR_LIMIT;
    for (const auto &check : report.checks)
        if (check.status == MK_CHECK_FAILED) return RK_ERROR_LIMIT;
    return RK_OK;
}

// A Held restart joins a stationary physical reference, not the old raw
// source's moving derivatives. Validate that seam with the normal continuous
// certifier; authored start tolerances cannot hide a finite-jerk discontinuity.
rk_result validate_held_restart(const RobotRuntime::RuntimeTrajectoryPoint &incoming,
        const double *held_position,double rate,int64_t period_ns,
        const rk_robot_runtime_blueprint &blueprint,bool homing) {
    RobotRuntime::RuntimeTrajectoryPoint held{};
    held.has_segment=true;
    held.segment.joint_count=blueprint.joint_count;
    held.segment.duration_ns=std::min<int64_t>(period_ns,INT64_MAX/2);
    held.segment.coefficients.assign(held_position,held_position+blueprint.joint_count);
    auto first=incoming;
    first.segment.t0_ns=held.segment.duration_ns;
    first.segment.duration_ns=std::min(first.segment.duration_ns,held.segment.duration_ns);
    first.point.time_from_start_ns=static_cast<uint64_t>(first.segment.t0_ns);
    for(uint32_t joint=0;joint<blueprint.joint_count;++joint) {
        double power=rate;
        for(uint32_t order=1;order<=first.segment.degree;++order) {
            first.segment.coefficients[joint*(first.segment.degree+1)+order]*=power;
            power*=rate;
        }
    }
    return validate_appended_path({held},{first},blueprint,homing,nullptr,true);
}

// Preparation belongs to publication, before the owner lock. Its certificate
// covers every possible [0,1] rate history. Rest-ending support is conditional
// on the ordinary endpoint certificate checked before publication below.
rk_result prepare_path_clock(const PlanRequest &plan,const rk_robot_runtime_blueprint &blueprint,
        int64_t period_ns,std::shared_ptr<motionkit::PathClockRateFilter> &prepared) {
    if(!plan.path_clock.width_periods)return RK_OK;
    if(period_ns<=0)return RK_ERROR_UNSUPPORTED;
    try {
        auto filter=std::make_shared<motionkit::PathClockRateFilter>(plan.path_clock.width_periods,period_ns);
        const auto &terminal=plan.segments.segments.back();
        const auto end=terminal.time_from_start_ns+terminal.duration_ns;
        if(end>INT64_MAX || plan.path_clock.primary_duration_ns>end)return RK_ERROR_INVALID_ARGUMENT;
        const auto guard=motionkit::certifyPathClockGuard(0,
            static_cast<int64_t>(plan.path_clock.primary_duration_ns),static_cast<int64_t>(end),
            plan.ends_at_rest?motionkit::PathClockSourceEnd::CertifiedRest:motionkit::PathClockSourceEnd::Moving,*filter);
        if(!guard.accepted())return RK_ERROR_LIMIT;
        motionkit::SegmentDerivativeBounds source{};
        for(const auto &segment:plan.segments.segments) {
            motionkit::SegmentDerivativeBounds bounds;
            if(segment.time_from_start_ns>INT64_MAX || segment.duration_ns>INT64_MAX ||
                    !motionkit::bound_segment_derivatives(native_segment(segment,0).native(),bounds))return RK_ERROR_LIMIT;
            for(uint32_t joint=0;joint<blueprint.joint_count;++joint)
                for(unsigned derivative=0;derivative<3;++derivative)
                    source[joint][derivative]=std::max(source[joint][derivative],bounds[joint][derivative]);
        }
        for(uint32_t joint=0;joint<blueprint.joint_count;++joint) {
            const auto &limit=blueprint.joints[joint];
            const auto &bound=source[joint];
            if(bound[0]==0 && bound[1]==0 && bound[2]==0)continue;
            if((limit.limit_flags&(RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK))!=
                    (RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK))return RK_ERROR_UNSUPPORTED;
            const motionkit::PathClockRowReserve reserve{
                limit.max_acceleration*static_cast<long double>(plan.path_clock.derivative_margin),
                limit.max_jerk*static_cast<long double>(plan.path_clock.derivative_margin)};
            if(!motionkit::certifyPathClockRow({bound[0],bound[1],bound[2]},
                    {limit.max_velocity,limit.max_acceleration,limit.max_jerk},*filter,reserve).accepted())
                return RK_ERROR_LIMIT;
        }
        prepared=std::move(filter);
        return RK_OK;
    } catch(const std::invalid_argument&) {return RK_ERROR_INVALID_ARGUMENT;}
      catch(const std::bad_alloc&) {return RK_ERROR_OUT_OF_MEMORY;}
}

/** Missing acceleration has no numeric sentinel: presence is carried in the blueprint. */
double acceleration_limit(const rk_robot_runtime_joint &joint) {
    return (joint.limit_flags & RK_LIMIT_ACCELERATION) ? joint.max_acceleration
        : std::numeric_limits<double>::infinity();

}

/** Queued knots, excluding the end marker, once `added` replaces it. */
std::size_t knots_after_append(const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queue,
    const std::vector<RobotRuntime::RuntimeTrajectoryPoint> &added) {
    const std::size_t kept = queue.size() - (!queue.empty() && !queue.back().has_segment ? 1 : 0);
    return kept + added.size() - 1;
}

std::vector<mk_segment> path_region(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &trajectory,
    const RobotRuntime::RuntimeTrajectoryPoint *history = nullptr) {
    std::vector<mk_segment> region;
    region.reserve(trajectory.size() + (history != nullptr ? 1 : 0));
    if (history != nullptr && history->has_segment)
        region.push_back(history->segment.native());
    for (const auto &knot : trajectory)
        if (knot.has_segment) region.push_back(knot.segment.native());
    return region;
}

} // namespace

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

rk_result RobotRuntime::submit_plan(const PlanRequest &incoming) {
    try {
        // Submission preparation is serialized without blocking the owner. Retain
        // the exact immutable request across asynchronous device begin polling.
        std::lock_guard submission_lock(submission_mutex_);
        const bool device=endpoint_->executes_trajectory_queue();
        if(device && incoming.path_clock.restart_from_held) {
            if(!pending_device_restart_ || pending_device_restart_->source->sequence!=incoming.sequence) {
                pending_device_restart_.emplace(PendingDeviceRestart{std::make_shared<const PlanRequest>(incoming), {}, {}, false});
            }
        } else pending_device_restart_.reset();
        if(pending_device_restart_ && pending_device_restart_->source->plan_id!=incoming.plan_id)
            return RK_ERROR_STALE_COMMAND;
        const auto &plan=pending_device_restart_?*pending_device_restart_->source:incoming;
        auto model=std::make_unique<rk_robot_runtime_blueprint>();
        std::array<double,RK_MAX_JOINTS> source_offsets{};
        {
            std::lock_guard owner_lock(owner_mutex_);
            if(plan.path_clock.restart_from_held) {
                std::lock_guard queue_lock(queue_mutex_);
                // A later HOLD may still be waiting for its owner tick. Do
                // not capture an obsolete handover token or fault a prepared
                // host candidate while lifecycle commands are being applied.
                if(!commands_.empty())return RK_ERROR_QUEUE_FULL;
            }
            *model=blueprint_;source_offsets=coordinate_offsets_;
        }
        if(model->brake_count && device)return RK_ERROR_UNSUPPORTED;
        const bool host_certified=pending_device_restart_ && pending_device_restart_->host_certified;
        if(!host_certified && validate_plan_for_blueprint(plan,*model)!=RK_OK)return RK_ERROR_INVALID_ARGUMENT;
        std::shared_ptr<motionkit::PathClockRateFilter> prepared_clock;
        const auto prepared=host_certified?RK_OK:prepare_path_clock(plan,*model,period_.count(),prepared_clock);
        if(prepared!=RK_OK)return prepared;
        for (const auto &event : plan.events) if (ElectronicGear::follower(event.channel) >= 0) {
            if (endpoint_->executes_trajectory_queue()) return RK_ERROR_UNSUPPORTED;
            if (!std::strcmp(event.value.command, "gear.loop") && period_.count() * event.value.argument > 1e9 + 0.5)
                return RK_ERROR_LIMIT;
        }
        if ((plan.required_capabilities & ~(RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE |
                RK_PLAN_CAPABILITY_EVENTS | RK_PLAN_CAPABILITY_PATH_CLOCK)) != 0 ||
            !supports_trajectory_queue())
            return RK_ERROR_UNSUPPORTED;
        const bool ends_at_rest = plan.ends_at_rest;
        std::optional<PendingDeviceRestart> retired_device_restart;
        std::vector<RuntimeTrajectoryPoint> added;
        if(host_certified)added=pending_device_restart_->points;
        else {
            added.reserve(plan.segments.segments.size() + 1);
            for (const auto &source : plan.segments.segments) {
                if (source.time_from_start_ns > static_cast<uint64_t>(INT64_MAX) ||
                    source.duration_ns > static_cast<uint64_t>(INT64_MAX) - source.time_from_start_ns)
                    return RK_ERROR_INVALID_ARGUMENT;
                RuntimeTrajectoryPoint knot{};
                knot.segment = native_segment(source, 0);
                knot.has_segment = true;
                knot.point.time_from_start_ns = static_cast<uint64_t>(knot.segment.t0_ns);
                knot.point.joint_count = source.joint_count;
                knot.chunk_base_time_ns = 0;
                knot.tag = plan.segments.tag;
                knot.plan_id = plan.plan_id;
                knot.plan_flags = plan.flags;
                knot.clock_primary_end_ns = plan.path_clock.width_periods?plan.path_clock.primary_duration_ns:0;
                knot.ends_at_rest = ends_at_rest;
                std::copy_n(plan.control_acceleration, RK_MAX_TRAJECTORY_JOINTS, knot.control_acceleration);
                added.push_back(std::move(knot));
            }
            RuntimeTrajectoryPoint end{};
            const auto &last = added.back();
            end.point.time_from_start_ns = static_cast<uint64_t>(last.segment.t0_ns + last.segment.duration_ns);
            end.point.joint_count = model->joint_count;
            end.point.positions.resize(end.point.joint_count);
            evaluate_knot(last, end.point.time_from_start_ns, end.point.positions.data());
            end.chunk_base_time_ns = 0;
            end.tag = plan.segments.tag;
            end.plan_id = plan.plan_id;
            end.plan_flags = plan.flags;
            end.clock_primary_end_ns = plan.path_clock.width_periods?plan.path_clock.primary_duration_ns:0;
            end.ends_at_rest = ends_at_rest;
            std::copy_n(plan.control_acceleration, RK_MAX_TRAJECTORY_JOINTS, end.control_acceleration);
            added.push_back(std::move(end));
            const auto incoming_checked=validate_appended_path({},added,*model,
                (plan.flags & RK_PLAN_HOMING)!=0,plan.position_tolerance);
            if(incoming_checked!=RK_OK)return incoming_checked;
            if(pending_device_restart_) {
                pending_device_restart_->points=added;
                pending_device_restart_->host_certified=true;
            }
        }
        std::shared_ptr<DevicePlanPreparation> publication_preparation;
        if(device && !pending_device_restart_) {
            auto endpoint_source=std::make_shared<PlanRequest>(plan);
            auto endpoint_model=std::make_unique<rk_robot_runtime_blueprint>(*model);
            for(std::uint32_t joint=0;joint<model->joint_count;++joint) {
                const auto offset=source_offsets[joint];
                endpoint_source->start_position[joint]-=offset;
                for(auto &piece:endpoint_source->segments.segments)piece.coefficients[joint].value[0]-=offset;
                endpoint_model->joints[joint].lower_limit-=offset;
                endpoint_model->joints[joint].upper_limit-=offset;
            }
            {
                std::lock_guard owner_lock(owner_mutex_);
                std::lock_guard queue_lock(queue_mutex_);
                if(blueprint_.revision!=model->revision || blueprint_.calibration_revision!=model->calibration_revision)
                    return RK_ERROR_MODEL_MISMATCH;
                const auto &queue=trajectory_.knots();
                const auto base=plan.replace_after_plan_id?plan.replace_after_time_ns:
                    queue.empty()?0:queue.back().point.time_from_start_ns;
                const auto now=externally_driven_?last_owner_timestamp_ns_:monotonic_now_ns();
                const auto captured=endpoint_->capture_device_plan(std::move(endpoint_source),base,now,
                    *endpoint_model,publication_preparation);
                if(captured!=RK_OK)return captured;
            }
            // Conversion and the full publication certificate must not block
            // owner ticks or operator dispatch. Admission rechecks source,
            // deployment, queue base and endpoint command generation below.
            const auto checked=publication_preparation->prepare();
            if(checked!=RK_OK)return checked;
        }
        if(pending_device_restart_ && !pending_device_restart_->preparation) {
            auto endpoint_source=std::make_shared<PlanRequest>(plan);
            auto endpoint_model=std::make_unique<rk_robot_runtime_blueprint>(*model);
            for(std::uint32_t joint=0;joint<model->joint_count;++joint) {
                const auto offset=source_offsets[joint];
                endpoint_source->start_position[joint]-=offset;
                for(auto &piece:endpoint_source->segments.segments)piece.coefficients[joint].value[0]-=offset;
                endpoint_model->joints[joint].lower_limit-=offset;
                endpoint_model->joints[joint].upper_limit-=offset;
            }
            {
                std::lock_guard owner_lock(owner_mutex_);
                if(blueprint_.revision!=model->revision || blueprint_.calibration_revision!=model->calibration_revision)
                    return RK_ERROR_MODEL_MISMATCH;
                const auto now=externally_driven_?last_owner_timestamp_ns_:monotonic_now_ns();
                const auto captured=endpoint_->capture_device_restart(std::move(endpoint_source),now,*endpoint_model,
                    pending_device_restart_->preparation);
                if(captured!=RK_OK)return captured;
            }
            // No owner, queue or state lock is held during device compilation,
            // source/clock certification or serial-envelope qualification.
            const auto checked=pending_device_restart_->preparation->prepare();
            if(checked!=RK_OK)return checked;
        }
        std::lock_guard owner_lock(owner_mutex_);
        std::lock_guard queue_lock(queue_mutex_);
        if (pending_drive_calibration_ || pending_homing_stop_ || pending_device_stop_source_) return RK_ERROR_INVALID_STATE;
        if (plan.model_revision != blueprint_.revision ||
            plan.calibration_revision != blueprint_.calibration_revision)
            return RK_ERROR_MODEL_MISMATCH;
        if ((plan.flags & (RK_PLAN_JOG | RK_PLAN_HOMING)) == 0) {
            const auto referenced = references_locked();
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                if (!referenced[joint]) return RK_ERROR_UNREFERENCED;
        }
        if (plan.sequence <= last_command_sequence_) return RK_ERROR_STALE_COMMAND;
        // A pending command could change the anchor before the owner applies
        // it. Reject rather than accepting a plan against stale state.
        if (!commands_.empty()) {
            // A queued clock feed request does not invalidate the source
            // endpoint used by an append. Wait for its owner tick as normal
            // flow control; keep other pending lifecycle changes a refusal.
            const bool clock_feed_pending=plan.path_clock.width_periods && control_.clock_controlled() &&
                std::all_of(commands_.begin(),commands_.end(),[](const auto &queued) {
                    return queued.command.kind==RK_COMMAND_FEED_OVERRIDE;
                });
            return clock_feed_pending?RK_ERROR_QUEUE_FULL:RK_ERROR_INVALID_STATE;
        }
        std::lock_guard state_lock(state_mutex_);
        const bool stopped_and_held = state_.safety == RK_SAFETY_STOPPING &&
            !control_.trajectory_active && !control_.stop_ramp_active;
        if ((state_.safety != RK_SAFETY_READY && !stopped_and_held) ||
            control_.stop_ramp_active)
            return RK_ERROR_INVALID_STATE;
        // Read in place: an append validates and adds only its own segments.
        const auto &queue = trajectory_.knots();
        const bool restart_held=plan.path_clock.restart_from_held!=0;
        if(restart_held && device && control_.clock_controlled() &&
                pending_device_restart_ && pending_device_restart_->preparation &&
                (!control_.hold_requested || control_.trajectory_rate!=0)) {
            // Capture/prepare has proved a paired physical Held token, but its
            // final zero-rate frame may be newer than the last owner update.
            // Retain the immutable candidate and wait for that owner tick.
            // Never clip a small remaining rate or move the restart anchor.
            return RK_ERROR_QUEUE_FULL;
        }
        if(restart_held && (!control_.clock_controlled() || !control_.hold_requested || control_.trajectory_rate!=0 ||
                plan.replace_after_time_ns!=control_.trajectory_time_ns))return RK_ERROR_INVALID_STATE;
        if(!queue.empty() && !restart_held &&
                (control_.clock_controlled()!=(plan.path_clock.width_periods!=0) ||
                 (plan.path_clock.width_periods && control_.path_clock_width_periods!=plan.path_clock.width_periods)))
            return RK_ERROR_INVALID_STATE;
        auto candidate_events = control_.events;
        const bool replace = plan.replace_after_plan_id != 0;
        uint64_t base_time = 0;
        const uint64_t lead = blueprint_.commit_lead_ns != 0 ? blueprint_.commit_lead_ns :
            static_cast<uint64_t>(std::max<int64_t>(0, period_.count())) * 2;
        const uint64_t committed = control_.trajectory_time_ns > UINT64_MAX - lead
            ? UINT64_MAX : control_.trajectory_time_ns + lead;
        if (replace) {
            if (!control_.trajectory_active || queue.empty() ||
                (!restart_held && plan.replace_after_time_ns < committed) ||
                plan.replace_after_time_ns > queue.back().point.time_from_start_ns)
                return RK_ERROR_INVALID_STATE;
            base_time = plan.replace_after_time_ns;
        } else if (!queue.empty()) {
            base_time = queue.back().point.time_from_start_ns;
        }
        double anchor_position[RK_MAX_TRAJECTORY_JOINTS]{};
        double anchor_velocity[RK_MAX_TRAJECTORY_JOINTS]{};
        double anchor_acceleration[RK_MAX_TRAJECTORY_JOINTS]{};
        double anchor_jerk[RK_MAX_TRAJECTORY_JOINTS]{};
        bool check_anchor_velocity = queue.empty();
        bool check_anchor_acceleration = queue.empty();
        if (queue.empty()) {
            // A drained path or completed stop holds its last commanded
            // setpoint. Endpoint samples are observations, not plan anchors.
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                if (    blueprint_.external_joint[joint]) {
                    anchor_position[joint] = state_.position[joint];
                    continue;
                }
                if (control_.active[joint] &&
                    control_.targets[joint].mode != RK_TARGET_POSITION &&
                    control_.targets[joint].mode != RK_TARGET_SERVO)
                    return RK_ERROR_INVALID_STATE;
                const double bound = blueprint_.following_error_bound[joint];
                if (bound > 0.0 &&
                    std::abs(state_.position[joint] - commanded_position_[joint]) > bound)
                    return RK_ERROR_FOLLOWING_ERROR;
                anchor_position[joint] = joint < RK_MAX_SERVO_JOINTS && control_.gears.relations[joint].active
                    ? control_.gear_additive_position[joint] : commanded_position_[joint];
            }
        } else {
            const RuntimeTrajectoryPoint *anchor = &queue.front();
            if (replace) {
                // The revision names the immutable queued source at the
                // anchor, which may be ahead of the playhead. Requiring the
                // currently selected chunk would make look-ahead boundaries
                // unreplaceable until the owner happened to enter them.
                // The time/range check below rejects a retired source even
                // when an earlier prefix with that id is still queued.
                anchor = nullptr;
                for (const auto &knot : queue) {
                    if (!knot.has_segment || knot.plan_id != plan.replace_after_plan_id)
                        continue;
                    const auto start = knot.point.time_from_start_ns;
                    const auto end = start + static_cast<uint64_t>(knot.segment.duration_ns);
                    if (start <= base_time && base_time <= end) {
                        anchor = &knot;
                        break;
                    }
                }
                if (anchor == nullptr) return RK_ERROR_INVALID_STATE;
            } else {
                for (std::size_t index = 0; index < queue.size(); ++index) {
                    if (queue[index].point.time_from_start_ns > base_time) break;
                    anchor = &queue[index];
                    if (!anchor->has_segment && index > 0)
                        anchor = &queue[index - 1];
                }
            }
            evaluate_knot(*anchor, base_time, anchor_position, anchor_velocity,
                anchor_acceleration, anchor_jerk);
            if(restart_held) {
                std::fill_n(anchor_velocity,blueprint_.joint_count,0);
                std::fill_n(anchor_acceleration,blueprint_.joint_count,0);
                std::fill_n(anchor_jerk,blueprint_.joint_count,0);
            }
            check_anchor_velocity = anchor->has_segment;
            check_anchor_acceleration = anchor->has_segment && anchor->segment.degree != 1;
            // A declared exact stop anchors the next plan in the held state,
            // as the device queue does. A sampled path's final chord can still
            // have nonzero slope; that slope is a continuation anchor only
            // when the preceding plan did not declare rest. Keep the ordinary
            // chord/C2 checks for chunks within a plan and replacements.
            // Raw segment batches also stop on exhaustion, but carry no
            // validated plan rest claim and retain their chord anchors.
            if (!replace && !restart_held && anchor->plan_id != 0 && anchor->ends_at_rest && anchor->has_segment &&
                base_time == static_cast<uint64_t>(anchor->segment.t0_ns + anchor->segment.duration_ns)) {
                std::fill_n(anchor_velocity, blueprint_.joint_count, 0.0);
                std::fill_n(anchor_acceleration, blueprint_.joint_count, 0.0);
                std::fill_n(anchor_jerk, blueprint_.joint_count, 0.0);
                check_anchor_velocity = true;
                check_anchor_acceleration = true;
            }
            if (replace && (!anchor->has_segment || anchor->segment.degree < 2))
                return RK_ERROR_INVALID_STATE;
        }
        // The assumption is checked against the actual anchor, and the
        // submitted polynomial must start at that same state. Degree-1 paths
        // may only promise chord velocity, never stored sample derivatives.
        constexpr double default_tolerance = 1e-6;
        const auto &first = plan.segments.segments[0];
        if (replace && first.degree < 2)
            return RK_ERROR_INVALID_STATE;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            // A process drive owns its joint independently of planned motion. Its observed
            // position can change while a program waits for a process input.
            if (blueprint_.external_joint[joint]) continue;
            const double position_tolerance = plan.position_tolerance[joint] > 0.0
                ? plan.position_tolerance[joint] : default_tolerance;
            const double velocity_tolerance = plan.velocity_tolerance[joint] > 0.0
                ? plan.velocity_tolerance[joint] : default_tolerance;
            const double requested_acceleration_tolerance = plan.acceleration_tolerance[joint] > 0.0
                ? plan.acceleration_tolerance[joint] : default_tolerance;
            // Independently lowered phases meet at a rounded nanosecond boundary. Their
            // extrapolated acceleration gap is bounded by half a tick times both jerks.
            // Keep the C2 check strict beyond that physical clock quantization, including
            // when a screw ratio magnifies a tiny carriage-coordinate rounding error.
            const double first_jerk = first.degree >= 3 ? 6.0 * first.coefficients[joint].value[3] : 0.0;
            const auto &joint_limits = blueprint_.joints[joint];
            const double acceleration_scale = (joint_limits.limit_flags & RK_LIMIT_ACCELERATION)
                ? joint_limits.max_acceleration : std::max(std::abs(anchor_acceleration[joint]),
                    std::abs(2.0 * first.coefficients[joint].value[2]));
            const double quantized_acceleration = std::min(
                0.5e-9 * (std::abs(anchor_jerk[joint]) + std::abs(first_jerk)),
                1e-6 * std::max(1.0, acceleration_scale));
            const double acceleration_tolerance = !queue.empty() &&
                (plan.flags & RK_PLAN_JERK_UNCHECKED) == 0
                ? std::min(requested_acceleration_tolerance, std::max(default_tolerance, quantized_acceleration))
                : requested_acceleration_tolerance;
            if (std::abs(plan.start_position[joint] - anchor_position[joint]) > position_tolerance ||
                (check_anchor_velocity &&
                    std::abs(plan.start_velocity[joint] - anchor_velocity[joint]) > velocity_tolerance) ||
                (check_anchor_acceleration &&
                    std::abs(plan.start_acceleration[joint] - anchor_acceleration[joint]) > acceleration_tolerance) ||
                std::abs(first.coefficients[joint].value[0] - plan.start_position[joint]) > position_tolerance ||
                (first.degree >= 2 &&
                    (std::abs(first.coefficients[joint].value[1] - plan.start_velocity[joint]) > velocity_tolerance ||
                     std::abs(2.0 * first.coefficients[joint].value[2] - plan.start_acceleration[joint]) > acceleration_tolerance)))
            {
                if(std::getenv("ROBOTKIT_TRACE_PLAN_ANCHOR"))
                    std::fprintf(stderr,"PLAN_ANCHOR joint=%u base=%llu flags=%u p=%.17g/%.17g v=%.17g/%.17g a=%.17g/%.17g first=%.17g,%.17g,%.17g tol=%.17g,%.17g,%.17g jerk=%.17g/%.17g\n",
                        joint,static_cast<unsigned long long>(base_time),plan.flags,
                        plan.start_position[joint],anchor_position[joint],plan.start_velocity[joint],anchor_velocity[joint],
                        plan.start_acceleration[joint],anchor_acceleration[joint],first.coefficients[joint].value[0],
                        first.coefficients[joint].value[1],2*first.coefficients[joint].value[2],
                        position_tolerance,velocity_tolerance,acceleration_tolerance,anchor_jerk[joint],first_jerk);
                return RK_ERROR_INVALID_STATE;
            }
        }
        const auto &terminal = plan.segments.segments.back();
        const auto plan_duration_ns = terminal.time_from_start_ns +
            static_cast<uint64_t>(terminal.duration_ns);
        for (const auto &event : plan.events)
            if (event.time_ns > plan_duration_ns)
                return RK_ERROR_INVALID_ARGUMENT;
        if (ends_at_rest && terminal.degree >= 2) {
            const mk_segment segment = native_segment(terminal, 0).native();
            mk_trajectory_state endpoint{};
            motionkit::evaluate_segment(segment,
                static_cast<double>(terminal.duration_ns) * 1e-9, endpoint);
            // A coupled joint moves its leaders' amount times the ratios, so its rest tolerance is theirs
            // scaled the same way (a screw turns 3142 rad for a metre, a belt pulley 157).
            double rest_scale[RK_MAX_JOINTS];
            std::fill_n(rest_scale, blueprint_.joint_count, 1.0);
            uint32_t followers[RK_MAX_JOINTS], follower_count = 0;
            if (internal::order_followers(blueprint_.couplings, blueprint_.coupling_count,
                    blueprint_.joint_count, nullptr, followers, follower_count))
                for (uint32_t index = 0; index < follower_count; ++index) {
                    double sum = 0.0;
                    for (uint32_t k = 0; k < blueprint_.coupling_count; ++k)
                        if (blueprint_.couplings[k].follower == followers[index])
                            sum += std::abs(blueprint_.couplings[k].ratio) *
                                rest_scale[blueprint_.couplings[k].leader];
                    rest_scale[followers[index]] = std::max(1.0, sum);
                }
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                const auto &limits = blueprint_.joints[joint];
                const double acceleration_scale = (limits.limit_flags & RK_LIMIT_ACCELERATION)
                    ? limits.max_acceleration : rest_scale[joint];
                const double terminal_jerk = endpoint.jerk[joint];
                const double quantized_acceleration = std::min(
                    0.5e-9 * std::abs(terminal_jerk),
                    1e-6 * std::max(1.0, acceleration_scale));
                // TOPP-RA can stop with nonzero endpoint acceleration. A
                // checked-jerk plan must also join the held state smoothly.
                if (std::abs(endpoint.velocity[joint]) > 1e-6 * rest_scale[joint] ||
                    ((plan.flags & RK_PLAN_JERK_UNCHECKED) == 0 &&
                     std::abs(endpoint.acceleration[joint]) >
                        std::max(1e-6 * rest_scale[joint], quantized_acceleration)))
                    return RK_ERROR_INVALID_ARGUMENT;
            }
        }
        // A replacement keeps the queue only up to its anchor, so it works on a copy.
        if(restart_held)base_time=0; // new source clock; the Held anchor above used the retired source clock
        std::deque<RuntimeTrajectoryPoint> replaced;
        if(restart_held)candidate_events.clear();
        else if (replace) {
            replaced = queue;
            while (!candidate_events.empty() && candidate_events.back().time_ns >= base_time)
                candidate_events.pop_back();
            while (!replaced.empty() && replaced.back().point.time_from_start_ns >= base_time)
                replaced.pop_back();
            if (!replaced.empty() && replaced.back().has_segment) {
                const auto end = replaced.back().point.time_from_start_ns +
                    static_cast<uint64_t>(replaced.back().segment.duration_ns);
                if (end > base_time)
                    replaced.back().segment.duration_ns = static_cast<int64_t>(
                        base_time - replaced.back().point.time_from_start_ns);
            }
        }
        const auto &kept = replace ? replaced : queue;
        for (const auto &event : plan.events) {
            if (event.time_ns > UINT64_MAX - base_time)
                return RK_ERROR_INVALID_ARGUMENT;
            QueuedEvent queued{};
            queued.time_ns = base_time + event.time_ns;
            queued.plan_id = plan.plan_id;
            queued.event = event;
            candidate_events.push_back(queued);
        }
        if (candidate_events.size() > RK_MAX_TRAJECTORY_QUEUE_POINTS)
            return RK_ERROR_QUEUE_FULL;
        // Local coefficients and internal seams were certified before the
        // owner lock. Only timestamps and the newly joined seam depend on it.
        for (auto &knot : added) {
            if (base_time > static_cast<uint64_t>(INT64_MAX) - knot.point.time_from_start_ns ||
                    (knot.has_segment && knot.segment.duration_ns >
                        INT64_MAX - static_cast<int64_t>(base_time) - knot.segment.t0_ns))
                return RK_ERROR_INVALID_ARGUMENT;
            knot.point.time_from_start_ns += base_time;
            if(knot.has_segment)knot.segment.t0_ns += static_cast<int64_t>(base_time);
            knot.chunk_base_time_ns=base_time;
            if(plan.path_clock.width_periods)knot.clock_primary_end_ns += base_time;
        }
        if (knots_after_append(kept, added) > RK_MAX_TRAJECTORY_QUEUE_POINTS)
            return RK_ERROR_QUEUE_FULL;
        const auto checked = restart_held
            ? validate_held_restart(added.front(),anchor_position,control_.requested_feed_scale,
                period_.count(),blueprint_,(plan.flags & RK_PLAN_HOMING)!=0)
            : validate_appended_path(kept, added, blueprint_,
                (plan.flags & RK_PLAN_HOMING) != 0, plan.position_tolerance, true);
        if (checked != RK_OK) return checked;
        if (endpoint_->executes_trajectory_queue()) {
            const auto owner_now = externally_driven_ ? last_owner_timestamp_ns_ : monotonic_now_ns();
            const auto submitted=restart_held
                ? endpoint_->submit_device_restart(pending_device_restart_->preparation,owner_now,blueprint_)
                : endpoint_->submit_prepared_device_plan(publication_preparation,base_time,owner_now,committed,blueprint_);
            if (submitted != RK_OK) return submitted;
        }
        const bool was_idle = !control_.trajectory_active || restart_held;
        if (replace) trajectory_.replace(std::move(replaced));
        trajectory_.append(std::move(added));
        control_.events = std::move(candidate_events);
        control_.trajectory_active = true;
        control_.idle_plan_rest = false;
        // A plan takes over every joint, as a trajectory chunk does: targets
        // set before it must not come back when it ends, or the robot would
        // return to where it stood before the plan.
        std::fill_n(control_.active, RK_MAX_JOINTS, false);
        std::fill_n(control_.reference_initialized, RK_MAX_JOINTS, false);
        std::fill_n(control_.velocity_expiry_ns, RK_MAX_JOINTS, uint64_t{0});
        std::fill_n(velocity_anchor_pending_, blueprint_.joint_count, false);
        // A chunk appended before the first cycle keeps that cycle at the
        // plan's start, so chunking never changes the motion's timing.
        if (was_idle) control_.plan_just_submitted = true;
        if(was_idle) {
            control_.path_clock_width_periods=plan.path_clock.width_periods;
            control_.path_clock=device?nullptr:std::move(prepared_clock);
            control_.path_clock_rest_hold=false;
            control_.path_clock_discard_at_rest=false;
            if(control_.path_clock)control_.path_clock->resetAtRest(control_.requested_feed_scale);
            control_.trajectory_time_remainder_ns=0;
            control_.trajectory_rate=device?0:control_.requested_feed_scale;
            control_.trajectory_history_valid=false;
            control_.resume_restore_pending=restart_held;
            if(restart_held) {
                control_.hold_requested=false;control_.resume_requested=false;
            }
        }
        if (was_idle) control_.trajectory_time_ns = 0;
        // Appending does not make a future source active. Its owner tick
        // selects the plan together with the corresponding tag/source cursor.
        if(was_idle)control_.active_plan_id=plan.plan_id;
        control_.diagnostic_code = 0;
        state_.trajectory_active = 1;
        state_.trajectory_queue_depth = queued_knot_count(trajectory_.knots());
        state_.trajectory_time_ns = control_.trajectory_time_ns;
        state_.trajectory_duration_ns = trajectory_.back().point.time_from_start_ns;
        state_.queue_end_time_ns = state_.trajectory_duration_ns;
        state_.committed_until_ns = restart_held?lead:committed;
        state_.active_plan_id = control_.active_plan_id;
        state_.session_state = RK_SESSION_EXECUTING;
        state_.mode = RK_ROBOT_MODE_TRACKING;
        state_.safety = RK_SAFETY_READY;
        last_command_sequence_ = plan.sequence;
        // Release the retired source/certificate buffers after owner/state/queue
        // locks unwind, rather than on the latency-sensitive owner path.
        retired_device_restart=std::move(pending_device_restart_);
        pending_device_restart_.reset();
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

rk_result RobotRuntime::apply_pending_commands(uint64_t owner_time_ns) {
    std::lock_guard owner_lock(owner_mutex_);
    // A braked axis cannot establish a hold pose until its first real sample.
    // Keep normal commands queued while the owner publishes that sample;
    // emergency stop must still reach the endpoint immediately.
    // Every writer to state_ holds owner_mutex_, so reading state_ here needs no state_mutex_.
    if (blueprint_.brake_count && state_.sequence == 0) {
        if (!commands_pending_.load(std::memory_order_acquire)) return RK_OK;
        std::lock_guard queue_lock(queue_mutex_);
        const bool emergency = std::any_of(commands_.begin(), commands_.end(),
            [](const QueuedCommand &queued) {
                return queued.command.kind == RK_COMMAND_EMERGENCY_STOP;
            });
        if (!emergency) return RK_OK;
    }
    std::deque<QueuedCommand> commands;
    if (commands_pending_.load(std::memory_order_acquire)) {
        std::lock_guard queue_lock(queue_mutex_);
        commands.swap(commands_);
        commands_pending_.store(false, std::memory_order_release);
    }
    copy_robot_state_active(state_backup_, state_);
    state_backup_valid_ = true;
    // A device that executes the queue reports its own path clock.
    const bool device_running = endpoint_->executes_trajectory_queue() && device_queue_active_;
    const uint64_t device_path_time_ns = state_.trajectory_time_ns;
    rk_safety_state safety = state_.safety;
    control_backup_.copy_active_from(control_, blueprint_.joint_count, blueprint_.channel_count);
    path_clock_tick_backup_.reset();
    if(control_.path_clock)path_clock_tick_backup_=control_.path_clock->checkpoint();
    if (blueprint_.brake_count > 0) {
        brake_backup_.interlocks = brake_interlocks_;
        std::copy_n(brake_sample_sequences_, blueprint_.brake_count, brake_backup_.sample_sequences);
        std::copy_n(brake_sample_owner_ns_, blueprint_.brake_count, brake_backup_.sample_owner_ns);
        std::copy_n(brake_hold_positions_, blueprint_.joint_count, brake_backup_.hold_positions);
        std::copy_n(brake_powered_, blueprint_.brake_count, brake_backup_.powered);
        brake_backup_.motion_ready = brakes_motion_ready_;
        brake_backup_.hold_active = brake_hold_active_;
    }
    trajectory_.begin_tick();
    std::copy_n(channel_outputs_, blueprint_.channel_count, channel_outputs_backup_);
    std::copy_n(commanded_position_, blueprint_.joint_count, commanded_position_backup_);
    std::copy_n(velocity_anchor_pending_, blueprint_.joint_count,
        velocity_anchor_pending_backup_);

    const bool has_command = !commands.empty();
    rk_command_kind final_kind = RK_COMMAND_NONE;
    uint64_t final_timestamp_ns = 0;
    const rk_robot_state &current = state_backup_;
    if (owner_time_ns == UINT64_MAX)
        owner_time_ns = current.source_timestamp_ns +
            static_cast<uint64_t>(std::max<int64_t>(0, period_.count()));
    current_owner_time_ns_ = owner_time_ns;
    // Emergency stop remains the one intentionally non-sequential operation:
    // it wins over every other command in the drained owner cycle. All other
    // commands are then applied in mailbox order so a reset/flush/chunk
    // sequence and multiple trajectory chunks retain their meaning.
    const rk_robot_command *emergency = nullptr;
    for (const auto &queued : commands) {
        const auto &value = queued.command;
        if (value.kind == RK_COMMAND_EMERGENCY_STOP) {
            emergency = &value;
            break;
        }
    }

    std::size_t last_reset_index = commands.size();
    for (std::size_t index = 0; index < commands.size(); ++index)
        if (commands[index].command.kind == RK_COMMAND_RESET_SAFETY)
            last_reset_index = index;

    if (emergency == nullptr && last_reset_index != commands.size()) {
        for (auto &brake : brake_interlocks_) brake.reset();
        std::fill_n(brake_powered_, RK_MAX_JOINTS, false);
        brake_hold_active_ = false;
    }
    const bool servo_enabled = emergency == nullptr &&
        (safety == RK_SAFETY_READY || safety == RK_SAFETY_STOPPING || last_reset_index != commands.size());
    const bool was_brake_stopping = brake_stop_holding();
    const bool powered_emergency = emergency != nullptr ||
        (safety == RK_SAFETY_EMERGENCY_STOP && last_reset_index == commands.size());
    const auto brake_mode = powered_emergency ? internal::BrakePowerMode::controlled_stop :
        servo_enabled ? internal::BrakePowerMode::enabled : internal::BrakePowerMode::power_off;
    const auto brake_result = update_brake_interlocks(owner_time_ns, brake_mode, current);
    const bool stop_holding = brake_stop_holding();
    if (brake_result != 0) {
        latch_fault(true, brake_result);
        return RK_ERROR_SAFETY_STOPPED;
    }

    bool trajectory_stop_completed = false;
    // Set when a path-following stop reaches the end of the queued path this
    // cycle while still moving, so it can hand over to a straight ramp with
    // the same speed instead of stopping dead.
    bool stop_crossed_queue_end = false;
    double stop_crossing_rate = 0.0;
    double stop_after_crossing_seconds = 0.0;
    double stop_path_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
    // The active queued segment owns the planning limit used by stops and resumes.
    if (control_.trajectory_active && !trajectory_.empty()) {
        const auto *selected = &trajectory_.front();
        for (const auto &point : trajectory_) {
            if (point.point.time_from_start_ns > control_.trajectory_time_ns) break;
            selected = &point;
        }
        std::copy_n(selected->control_acceleration, RK_MAX_TRAJECTORY_JOINTS,
            control_.control_acceleration);
    }
    auto control_acceleration = [&](uint32_t joint) {
        const auto physical = acceleration_limit(blueprint_.joints[joint]);
        const auto requested = joint < RK_MAX_TRAJECTORY_JOINTS &&
            (control_.trajectory_active || control_.stop_ramp_active)
            ? control_.control_acceleration[joint] : 0.0;
        return requested > 0.0 ? std::min(physical, requested) : physical;
    };
    bool path_clock_failed=false,preview_clock=false;
    auto advance_reference_clock = [&]() {
        if (!brakes_motion_ready_) return;
        if (control_.trajectory_active && !trajectory_.empty()) {
            const auto period_count = period_.count();
            const auto period_ns = period_count > 0 ? static_cast<uint64_t>(period_count) : 0;
            const double period_seconds = static_cast<double>(period_ns) / 1'000'000'000.0;
            if(control_.clock_controlled() && endpoint_->executes_trajectory_queue()) {
                // The device owns this clock. Repeated owner/preview calls are
                // observational: never run a second rate-filter history here.
                control_.plan_just_submitted=false;
                if(const auto observed=endpoint_->device_source_clock()) {
                    const auto end=trajectory_.back().point.time_from_start_ns;
                    control_.trajectory_time_ns=std::min(observed->path_time_ns,end);
                    control_.trajectory_time_remainder_ns=observed->path_time_ns>=end?0:observed->path_fraction_ns;
                    control_.trajectory_rate=static_cast<double>(observed->rate.rate);
                    control_.device_queue_end_ns=end;
                    if(observed->held && !control_.hold_requested) {
                        // A paired device Held token is physical rest, not
                        // the zero-rate prefill or an old restart namespace.
                        control_.hold_requested=true;control_.resume_requested=false;
                        if(!preview_clock)safe_channels(owner_time_ns,RK_EVENT_HOLD_SAFE,true);
                    }
                }
            } else if(control_.path_clock) {
                if(control_.path_clock_rest_hold && control_.hold_requested) {
                    control_.trajectory_rate=0;
                } else if(control_.plan_just_submitted) {
                    control_.plan_just_submitted=false;
                    control_.device_queue_end_ns=0;
                } else {
                    // An appended certified window extends the available stop
                    // support. Earlier windows' guard boundaries are retired by
                    // that publication, rather than stopping a healthy stream.
                    const auto primary_end=trajectory_.back().clock_primary_end_ns;
                    if(primary_end && control_.trajectory_time_ns>=primary_end && !control_.hold_requested) {
                        control_.hold_requested=true;control_.resume_requested=false;
                        control_.path_clock->request(0);
                        // Reaching prepared stop support is normal Held.
                        // Actual source exhaustion retains its fault path.
                        if(!preview_clock)safe_channels(owner_time_ns,RK_EVENT_HOLD_SAFE,true);
                    }
                    const auto end=trajectory_.back().point.time_from_start_ns;
                    if(control_.hold_requested && control_.trajectory_time_ns>=end && trajectory_.back().ends_at_rest) {
                        // The source has already reached its certified physical
                        // rest. No moving state is clipped to manufacture Held.
                        control_.trajectory_rate=0;
                    } else {
                        motionkit::PathClockCursor cursor(control_.trajectory_time_ns);
                        const auto advance=control_.path_clock->advance();
                        if(!cursor.advance(control_.trajectory_time_remainder_ns) || !cursor.advance(advance)) {
                            path_clock_failed=true;return;
                        }
                        if(cursor.wholeNs()>=end) {
                            if(!trajectory_.back().ends_at_rest) {path_clock_failed=true;return;}
                            control_.trajectory_time_ns=end;
                            control_.trajectory_time_remainder_ns=0;
                            control_.trajectory_rate=control_.hold_requested?0:
                                static_cast<double>(control_.path_clock->state().rate);
                        } else {
                            control_.trajectory_time_ns=cursor.wholeNs();
                            control_.trajectory_time_remainder_ns=cursor.fractionNs();
                            control_.trajectory_rate=static_cast<double>(control_.path_clock->state().rate);
                        }
                    }
                }
            } else {
            double time_ns = static_cast<double>(control_.trajectory_time_ns) +
                control_.trajectory_time_remainder_ns;
            if (control_.plan_just_submitted) {
                control_.plan_just_submitted = false;
                control_.device_queue_end_ns = 0;
            } else if (!control_.stop_ramp_active && !control_.hold_requested &&
                       !control_.resume_requested) {
                // The runtime's copy of a device's queue follows the device: it
                // starts the queue after a link and clock delay, so a copy that
                // ran on the owner clock alone would retire knots the device has
                // not executed (and take an append for a new plan). The device
                // reports its queue running from submission (path time 0 until it
                // starts). Once it has finished, or failed, the copy is done at
                // once up to the end of the queue the device was running, and
                // runs out on the owner clock through anything appended since.
                if (device_running) {
                    time_ns = std::max(time_ns, static_cast<double>(device_path_time_ns));
                    control_.device_queue_end_ns = trajectory_.back().point.time_from_start_ns;
                } else {
                    time_ns += static_cast<double>(period_ns);
                    if (endpoint_->executes_trajectory_queue())
                        time_ns = std::max(time_ns, static_cast<double>(control_.device_queue_end_ns));

                }
            } else if (control_.stop_ramp_active || control_.hold_requested) {
                // Path-following stop. A joint moves at rate * v and accelerates
                // at rate' * v + rate^2 * a, where v and a belong to the queued
                // trajectory itself. Lower the rate as fast as every joint's limit
                // allows, so braking already present in the trajectory is counted
                // rather than stacked on top of the stop. The rate is integrated
                // in substeps because at low speed one period can change it a lot.
                constexpr int substeps = 16;
                const double step_seconds = period_seconds / substeps;
                const double end_ns =
                    static_cast<double>(trajectory_.back().point.time_from_start_ns);
                const auto region = path_region(trajectory_.knots(),
                    control_.trajectory_history_valid ? &control_.trajectory_history : nullptr);
                double rate = control_.trajectory_rate;
                for (int step = 0; step < substeps && rate > 0.0; ++step) {
                    mk_path_derivative_estimate estimate{};
                    motionkit::estimate_path_derivatives(region, static_cast<int64_t>(time_ns),
                        period_ns, estimate);
                    const auto *velocities = estimate.velocity;
                    if (estimate.has_forward_acceleration)
                        std::copy_n(estimate.acceleration, blueprint_.joint_count,
                            control_.stop_path_accelerations);
                    const auto *accelerations = control_.stop_path_accelerations;
                    const auto *recent = estimate.recent_acceleration;
                    double max_decrease = std::numeric_limits<double>::infinity();
                    for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                        const double speed = std::abs(velocities[joint]);
                        if (speed <= 1e-12)
                            continue;
                        const double direction = velocities[joint] > 0.0 ? 1.0 : -1.0;
                        // With rate' = -k, the path's own braking consumes part
                        // of the joint acceleration budget. MotionKit gives
                        // analytic derivatives for degree >= 2 and conservative
                        // chord differences at degree 1, including the recent
                        // knot behind the clock. Budgeting rate * |a| rather than
                        // the continuous rate^2 * |a| covers a whole velocity
                        // step when the clock is slowed and is conservative for
                        // smooth segments too. Path speed-ups are not credited.
                        const double braking = std::max(0.0, std::max(
                            -direction * accelerations[joint], -direction * recent[joint]));
                        max_decrease = std::min(max_decrease,
                            (control_acceleration(joint) - rate * braking) / speed);
                    }
                    // No joint moving: the trajectory is at rest and can stop now.
                    // A non-positive bound means the trajectory already brakes at
                    // the limit, so it keeps its rate and brakes by itself.
                    const double next_rate = !std::isfinite(max_decrease) ? 0.0 :
                        std::clamp(rate - std::max(0.0, max_decrease) * step_seconds, 0.0, rate);
                    const double step_ns = 0.5 * (rate + next_rate) * step_seconds * 1'000'000'000.0;
                    if (time_ns + step_ns >= end_ns && next_rate > 0.0) {
                        const double fraction = step_ns > 0.0
                            ? std::clamp((end_ns - time_ns) / step_ns, 0.0, 1.0) : 1.0;
                        stop_crossed_queue_end = true;
                        stop_crossing_rate = rate + (next_rate - rate) * fraction;
                        stop_after_crossing_seconds =
                            ((1.0 - fraction) + (substeps - step - 1)) * step_seconds;
                        const auto &last = region.back();
                        if (last.degree >= 2) {
                            mk_trajectory_state endpoint{};
                            motionkit::evaluate_segment(last,
                                static_cast<double>(last.duration_ns) * 1e-9, endpoint);
                            std::copy_n(endpoint.velocity, blueprint_.joint_count,
                                stop_path_velocities);
                        } else {
                            // A chord velocity belongs at its midpoint. Continue
                            // its finite-difference braking estimate to the end.
                            const double half_span_seconds =
                                static_cast<double>(last.duration_ns) * 0.5e-9;
                            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                                const double extrapolated = velocities[joint] +
                                    accelerations[joint] * half_span_seconds;
                                stop_path_velocities[joint] =
                                    extrapolated * velocities[joint] > 0.0 ? extrapolated : 0.0;
                            }
                        }
                        time_ns = end_ns;
                        rate = next_rate;
                        break;
                    }
                    time_ns += step_ns;
                    rate = next_rate;
                }
                control_.trajectory_rate = rate;
                trajectory_stop_completed = control_.stop_ramp_active && rate <= 0.0 &&
                    !stop_crossed_queue_end;
            } else {
                // Resume uses the same joint acceleration budget as hold. The
                // path's own acceleration is charged before increasing its rate.
                constexpr int substeps = 16;
                const double step_seconds = period_seconds / substeps;
                const auto region = path_region(trajectory_.knots(),
                    control_.trajectory_history_valid ? &control_.trajectory_history : nullptr);
                double rate = control_.trajectory_rate;
                for (int step = 0; step < substeps; ++step) {
                    if (rate >= 1.0) {
                        time_ns += step_seconds * 1'000'000'000.0;
                        continue;
                    }
                    mk_path_derivative_estimate estimate{};
                    motionkit::estimate_path_derivatives(region, static_cast<int64_t>(time_ns),
                        period_ns, estimate);
                    double max_increase = std::numeric_limits<double>::infinity();
                    for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                        const double speed = std::abs(estimate.velocity[joint]);
                        if (speed <= 1e-12) continue;
                        const double path_acceleration = std::max(std::abs(estimate.acceleration[joint]),
                            std::abs(estimate.recent_acceleration[joint]));
                        max_increase = std::min(max_increase,
                            std::max(0.0, control_acceleration(joint) -
                                rate * path_acceleration) / speed);
                    }
                    const double next_rate = !std::isfinite(max_increase) ? 1.0 :
                        std::clamp(rate + max_increase * step_seconds, rate, 1.0);
                    time_ns += 0.5 * (rate + next_rate) * step_seconds * 1'000'000'000.0;
                    rate = next_rate;
                }
                if (rate >= 1.0) control_.resume_requested = false;
                control_.trajectory_rate = rate;
            }
            const double max_time = static_cast<double>(std::numeric_limits<uint64_t>::max());
            if (time_ns >= max_time) {
                control_.trajectory_time_ns = std::numeric_limits<uint64_t>::max();
                control_.trajectory_time_remainder_ns = 0.0;
            } else {
                const auto whole = static_cast<uint64_t>(time_ns);
                control_.trajectory_time_ns = std::max(control_.trajectory_time_ns, whole);
                control_.trajectory_time_remainder_ns = time_ns - static_cast<double>(whole);

            }
            }
        }
        if (control_.stop_ramp_active) {
            const auto period_count = period_.count();
            const auto period_ns = period_count > 0 ? static_cast<uint64_t>(period_count) : 0;
            if (std::numeric_limits<uint64_t>::max() - control_.stop_ramp_time_ns < period_ns)
                control_.stop_ramp_time_ns = control_.stop_ramp_duration_ns;
            else
                control_.stop_ramp_time_ns = std::min(control_.stop_ramp_duration_ns,
                    control_.stop_ramp_time_ns + period_ns);
        }

    };
    advance_reference_clock();
    if(path_clock_failed)return RK_ERROR_LIMIT;

    bool controlled_stop = false;
    auto refresh_trajectory_progress = [&]() {
        if (trajectory_.empty()) return;
        const auto *selected = &trajectory_.front();
        for (const auto &candidate : trajectory_) {
            if (candidate.point.time_from_start_ns > control_.trajectory_time_ns)
                break;
            selected = &candidate;
        }
        // The selected point identifies the chunk; the reported time is the
        // trajectory clock itself, clamped to the queued end.
        const auto selected_time = std::min(control_.trajectory_time_ns,
            trajectory_.back().point.time_from_start_ns);
        control_.trajectory_tag = selected->tag;
        control_.active_plan_id = selected->plan_id;
        control_.trajectory_tag_time_ns = selected_time >= selected->chunk_base_time_ns
            ? selected_time - selected->chunk_base_time_ns : 0;
    };
    // Straight-line ramp from the given pose and velocity to rest, used when
    // the stop cannot follow the queued path. It lasts at least two periods,
    // and long enough for every joint with a limit to stay within it. A ramp
    // travels half its duration at the starting speed, so when a joint's
    // travel limit is closer than that, the ramp is shortened to stop at the
    // limit instead of running into it; if that means braking harder than a
    // joint allows, the fault is latched once the ramp reaches rest.
    auto stop_ramp_bounds = [&](const double *positions, const double *velocities) {
        // Select the interrupted chunk, never a later appended chunk's purpose.
        const RuntimeTrajectoryPoint *interrupted = nullptr;
        for (const auto &knot : trajectory_) {
            if (knot.point.time_from_start_ns > control_.trajectory_time_ns) break;
            interrupted = &knot;
        }
        control_.stop_ramp_homing = interrupted != nullptr &&
            (interrupted->plan_flags & RK_PLAN_HOMING) != 0;
        const bool has_overtravel = blueprint_.struct_size >=
            offsetof(rk_robot_runtime_blueprint, joint_overtravel) + sizeof(blueprint_.joint_overtravel);
        const auto ramp_overtravel = [&](uint32_t joint) {
            return control_.stop_ramp_homing && has_overtravel ? blueprint_.joint_overtravel[joint] : 0.0;
        };
        const auto period_count = period_.count();
        const auto period_ns = period_count > 0 ? static_cast<uint64_t>(period_count) : 1;
        double duration_seconds = 2.0 * static_cast<double>(period_ns) / 1'000'000'000.0;
        double limited_duration = 0.0;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            const auto acceleration = control_acceleration(joint);
            if (std::isfinite(acceleration) && acceleration > 0.0)
                limited_duration = std::max(limited_duration,
                    std::abs(velocities[joint]) / acceleration);
        }
        duration_seconds = std::max(duration_seconds, limited_duration);
        const double unconstrained_duration = duration_seconds;
        bool ramp_hits_limit = false;
        // A joint resting against its limit carries solver noise in its velocity: its stopping distance is far
        // below any position anyone can resolve. Only a ramp that would overshoot the travel left by more than
        // this tolerance is shortened, or reported as hitting the limit.
        constexpr double kRampPositionTolerance = 1e-9;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            const double speed = std::abs(velocities[joint]);
            if (speed <= 1e-12)
                continue;
            const auto &limits = blueprint_.joints[joint];
            const double room = std::max(0.0, velocities[joint] > 0.0
                ? limits.upper_limit + ramp_overtravel(joint) - positions[joint]
                : positions[joint] - (limits.lower_limit - ramp_overtravel(joint)));
            const double stopping = 0.5 * speed * unconstrained_duration;
            if (stopping <= room + kRampPositionTolerance)
                continue;
            ramp_hits_limit = true;
            duration_seconds = std::min(duration_seconds, 2.0 * room / speed);
        }
        return std::pair<uint64_t, bool>{
            static_cast<uint64_t>(std::ceil(duration_seconds * 1'000'000'000.0)), ramp_hits_limit};
    };
    auto has_gears = [&]() {
        if (!control_.gears.touched) return false;
        return std::any_of(control_.gears.relations.begin(), control_.gears.relations.end(),
            [](const auto &relation) { return relation.active; });
    };
    auto start_stop_ramp = [&](const double *positions, const double *velocities) {
        if (has_gears()) {
            // Queue underflow must stop from physical motion, not the additive path's rest point.
            positions = current.position; velocities = current.velocity;
            safe_channels(owner_time_ns, RK_EVENT_STOP_SAFE, false, true);
        }
        const auto bounds = stop_ramp_bounds(positions, velocities);
        control_.stop_ramp_hits_limit = bounds.second;
        control_.stop_ramp_duration_ns = bounds.first;
        control_.stop_ramp_time_ns = 0;
        std::copy_n(positions, blueprint_.joint_count, control_.stop_ramp_positions);
        std::copy_n(velocities, blueprint_.joint_count, control_.stop_ramp_velocities);
        trajectory_.clear();
        control_.trajectory_history_valid = false;
        control_.trajectory_time_ns = 0;
        control_.trajectory_active = false;
        control_.trajectory_rate = 1.0;
        control_.trajectory_time_remainder_ns = 0.0;
        control_.stop_ramp_active = true;
        control_.hold_requested = false;
        control_.resume_requested = false;
    };
    auto begin_controlled_stop = [&]() {
        // A stop that is already running keeps its progress; restarting it
        // would jump back to full trajectory speed.
        if (control_.stop_ramp_active)
            return true;
        if (!control_.trajectory_active || trajectory_.empty()) {
            reset_control();
            return false;
        }
        refresh_trajectory_progress();
        bool has_acceleration_limits = true;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            const auto acceleration = control_acceleration(joint);
            if (!std::isfinite(acceleration) || acceleration <= 0.0) {
                has_acceleration_limits = false;
                break;
            }
        }
        if (has_acceleration_limits) {
            if (control_.trajectory_rate <= 0.0) {
                trajectory_.clear();
                control_.trajectory_history_valid = false;
                control_.trajectory_active = false;
                control_.hold_requested = false;
                control_.resume_requested = false;
                return false;
            }
            control_.trajectory_time_remainder_ns = 0.0;
            std::fill_n(control_.stop_path_accelerations, RK_MAX_TRAJECTORY_JOINTS, 0.0);
            control_.stop_ramp_active = true;
            control_.hold_requested = false;
            control_.resume_requested = false;
        } else {
            double positions[RK_MAX_TRAJECTORY_JOINTS]{};
            double velocities[RK_MAX_TRAJECTORY_JOINTS]{};
            const RuntimeTrajectoryPoint *active = &trajectory_.front();
            for (const auto &knot : trajectory_) {
                if (knot.point.time_from_start_ns > control_.trajectory_time_ns) break;
                active = &knot;
            }
            evaluate_knot(*active, control_.trajectory_time_ns, positions);
            const auto region = path_region(trajectory_.knots(),
                control_.trajectory_history_valid ? &control_.trajectory_history : nullptr);
            mk_path_derivative_estimate estimate{};
            if (motionkit::estimate_path_derivatives(region,
                    static_cast<int64_t>(control_.trajectory_time_ns), 0, estimate))
                std::copy_n(estimate.velocity, blueprint_.joint_count, velocities);
            start_stop_ramp(positions, velocities);
        }
        return true;
    };

    auto request_clock_stop = [&]() {
        control_.hold_requested=true;control_.resume_requested=false;
        if(endpoint_->executes_trajectory_queue())return; // HOLD already dispatched; await physical clock feedback.
        control_.path_clock->request(0);
        const auto *source=&trajectory_.front();
        for(const auto &candidate:trajectory_) {
            if(candidate.point.time_from_start_ns>control_.trajectory_time_ns)break;
            source=&candidate;
        }
        double positions[RK_MAX_JOINTS]{},velocities[RK_MAX_JOINTS]{},accelerations[RK_MAX_JOINTS]{};
        evaluate_knot(*source,control_.trajectory_time_ns,positions,velocities,accelerations);
        bool rest=true;
        for(uint32_t joint=0;joint<blueprint_.joint_count;++joint)
            rest&=velocities[joint]==0 && accelerations[joint]==0;
        if(rest) {control_.path_clock_rest_hold=true;control_.trajectory_rate=0;}
    };

    auto apply_intermediate_lifecycle = [&](rk_robot_command &value) {
        // The caller sequence belongs to the runtime mailbox. Lifecycle
        // commands sent through an endpoint also need the endpoint-local
        // monotonic sequence, otherwise a few owner cycles with no host
        // command can make an intermediate stop/reset look stale to a device.
        value.sequence = ++endpoint_command_sequence_;
        const auto result = endpoint_->apply(value);
        if (result != RK_OK)
            latch_fault();
        return result;
    };

    if (emergency != nullptr) {
        safe_channels(owner_time_ns, RK_EVENT_STOP_SAFE);
        reset_control();
        final_kind = RK_COMMAND_EMERGENCY_STOP;
        final_timestamp_ns = emergency->timestamp_ns;
        safety = RK_SAFETY_EMERGENCY_STOP;
    } else {
        if (!commands.empty() &&
            (safety == RK_SAFETY_EMERGENCY_STOP || safety == RK_SAFETY_FAULT) &&
            last_reset_index == commands.size()) {
            std::lock_guard state_lock(state_mutex_);
            state_backup_valid_ = false;
            return RK_ERROR_SAFETY_STOPPED;
        }
        for (std::size_t index = 0; index < commands.size(); ++index) {
            auto &queued = commands[index];
            auto &value = queued.command;
            bool has_later_effective_command = false;
            for (std::size_t next = index + 1; next < commands.size(); ++next) {
                if (commands[next].command.kind != RK_COMMAND_NONE) {
                    has_later_effective_command = true;
                    break;
                }
            }
            final_timestamp_ns = value.timestamp_ns;

            if ((safety == RK_SAFETY_EMERGENCY_STOP || safety == RK_SAFETY_FAULT) &&
                value.kind != RK_COMMAND_RESET_SAFETY) {
                if (index < last_reset_index)
                    continue;
                std::lock_guard state_lock(state_mutex_);
                state_backup_valid_ = false;
                return RK_ERROR_SAFETY_STOPPED;
            }

            if (value.kind == RK_COMMAND_NONE)
                continue;
            final_kind = value.kind;

            if (value.kind == RK_COMMAND_RESET_SAFETY) {
                for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                    if (limit_inputs_[joint]) return RK_ERROR_SAFETY_STOPPED;
                reset_control();
                latched_fault_code_ = 1;
                controlled_stop = false;
                safety = RK_SAFETY_READY;
                if (has_later_effective_command) {
                    const auto result = apply_intermediate_lifecycle(value);
                    if (result != RK_OK)
                        return result;
                }
                continue;
            }

            if ((value.kind==RK_COMMAND_STOP || value.kind==RK_COMMAND_ABORT) &&
                    control_.clock_controlled() && control_.trajectory_active && !trajectory_.empty()) {
                // A controlled process path already owns a certified rest tail.
                // Retire it only at physical rest; never substitute a joint ramp.
                safe_channels(owner_time_ns,RK_EVENT_STOP_SAFE,false,true);
                if(endpoint_->executes_trajectory_queue()) {
                    auto stop=value;stop.kind=RK_COMMAND_STOP;
                    const auto applied=apply_intermediate_lifecycle(stop);
                    if(applied!=RK_OK)return applied;
                    // A new queue after device STOP starts at standstill shaft
                    // counters, just like the ordinary device-stop route below.
                    // Keep Held restart ownership separate: HOLD retains its
                    // exact continuous source reference instead.
                    if(!pending_device_stop_source_) {
                        std::lock_guard queue_lock(queue_mutex_);
                        pending_device_stop_source_=state_.source_timestamp_ns;
                    }
                }
                request_clock_stop();
                control_.path_clock_discard_at_rest=true;
                control_.resume_restore_pending=false;
                controlled_stop=true;safety=RK_SAFETY_READY;
                continue;
            }

            if (value.kind == RK_COMMAND_STOP) {
                const bool geared = has_gears();
                safe_channels(owner_time_ns, RK_EVENT_STOP_SAFE, false, true);
                if (endpoint_->executes_trajectory_queue()) {
                    // The device owns its queued path and deceleration. A host
                    // ramp is never sent to a queue-executing endpoint.
                    reset_control();
                    if (!pending_device_stop_source_) {
                        std::lock_guard queue_lock(queue_mutex_);
                        pending_device_stop_source_ = state_.source_timestamp_ns;
                    }
                    controlled_stop = false;
                } else if (geared) {
                    start_stop_ramp(current.position, current.velocity); controlled_stop = true;
                } else controlled_stop = begin_controlled_stop();
                safety = RK_SAFETY_READY;
                if (has_later_effective_command) {
                    const auto result = apply_intermediate_lifecycle(value);
                    if (result != RK_OK)
                        return result;
                }
                continue;
            }

            if (value.kind == RK_COMMAND_ABORT) {
                const bool geared = has_gears();
                safe_channels(owner_time_ns, RK_EVENT_STOP_SAFE, false, true);
                if (geared) {
                    start_stop_ramp(current.position, current.velocity);
                    controlled_stop = true; safety = RK_SAFETY_READY; continue;
                }
                if (control_.trajectory_active && !trajectory_.empty()) {
                    refresh_trajectory_progress();
                    double positions[RK_MAX_TRAJECTORY_JOINTS]{};
                    double velocities[RK_MAX_TRAJECTORY_JOINTS]{};
                    const auto region = path_region(trajectory_.knots(),
                        control_.trajectory_history_valid ? &control_.trajectory_history : nullptr);
                    const RuntimeTrajectoryPoint *active = &trajectory_.front();
                    for (const auto &knot : trajectory_) {
                        if (knot.point.time_from_start_ns > control_.trajectory_time_ns) break;
                        active = &knot;
                    }
                    evaluate_knot(*active, control_.trajectory_time_ns, positions);
                    mk_path_derivative_estimate estimate{};
                    if (motionkit::estimate_path_derivatives(region,
                            static_cast<int64_t>(control_.trajectory_time_ns), 0, estimate))
                        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                            velocities[joint] = control_.trajectory_rate * estimate.velocity[joint];
                    bool would_pass_final_knot = false;
                    if (trajectory_.back().plan_id != 0 &&
                        trajectory_.back().ends_at_rest) {
                        double ramp_duration = 2.0 * std::chrono::duration<double>(period_).count();
                        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                            const double acceleration = control_acceleration(joint);
                            if (std::isfinite(acceleration) && acceleration > 0.0)
                                ramp_duration = std::max(ramp_duration,
                                    std::abs(velocities[joint]) / acceleration);
                        }
                        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                            const double finish = positions[joint] +
                                0.5 * ramp_duration * velocities[joint];
                            const double final_knot =
                                trajectory_.back().point.positions[joint];
                            if ((velocities[joint] > 0.0 && finish > final_knot + 1e-12) ||
                                (velocities[joint] < 0.0 && finish < final_knot - 1e-12))
                                would_pass_final_knot = true;
                        }
                    }
                    if (would_pass_final_knot) {
                        // The declared final path is the shorter stop. Let its
                        // authored endpoint complete instead of decelerating
                        // early or extending beyond it on a straight ramp.
                        control_.stop_ramp_active = false;
                        control_.hold_requested = false;
                        control_.resume_requested = control_.trajectory_rate < 1.0;
                    } else {
                        start_stop_ramp(positions, velocities);
                    }
                    controlled_stop = true;
                } else if (control_.stop_ramp_active) {
                    controlled_stop = true;
                } else {
                    reset_control();
                }
                safety = RK_SAFETY_READY;
                continue;
            }

            if (value.kind == RK_COMMAND_HOLD) {
                const bool idle_rest = !control_.trajectory_active && trajectory_.empty() &&
                    control_.idle_plan_rest &&
                    std::none_of(control_.active, control_.active + blueprint_.joint_count,
                        [](bool active) { return active; });
                if ((!idle_rest && (!control_.trajectory_active || trajectory_.empty())) ||
                    control_.stop_ramp_active)
                    return RK_ERROR_INVALID_STATE;
                if (!idle_rest && !control_.clock_controlled()) for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                    if (control_acceleration(joint) <= 0.0)
                        return RK_ERROR_UNSUPPORTED;
                if (endpoint_->executes_trajectory_queue()) {
                    const auto result = apply_intermediate_lifecycle(value);
                    if (result != RK_OK) return result;
                }
                safe_channels(owner_time_ns, RK_EVENT_HOLD_SAFE, true);
                // The path has already stopped under its own certificate. Only
                // process latches change; do not run a second clock brake.
                if (idle_rest) control_.trajectory_rate = 0.0;
                control_.hold_requested = true;
                control_.resume_requested = false;
                if(control_.clock_controlled() && !idle_rest)request_clock_stop();
                continue;
            }

            if(value.kind==RK_COMMAND_FEED_OVERRIDE) {
                // A source can complete between operator submission and this
                // owner tick. Keep its published-clock intent at certified
                // rest so the next publication receives the requested feed.
                if(!control_.clock_controlled() ||
                    (!control_.trajectory_active && !control_.idle_plan_rest) || control_.stop_ramp_active ||
                    control_.path_clock_discard_at_rest)
                    return RK_ERROR_UNSUPPORTED;
                control_.requested_feed_scale=std::min(1.0,value.feed_scale);
                if(endpoint_->executes_trajectory_queue()) {
                    const auto applied=apply_intermediate_lifecycle(value);
                    if(applied!=RK_OK)return applied;
                } else if(!control_.hold_requested)control_.path_clock->request(control_.requested_feed_scale);
                continue;
            }

            if (value.kind == RK_COMMAND_RESUME) {
                // Controlled path resume is a new rest-start Ruckig-on-s
                // publication. Do not revive the old acceleration-only ramp.
                if(control_.path_clock_discard_at_rest)return RK_ERROR_INVALID_STATE;
                if(control_.clock_controlled() && control_.trajectory_active) {
                    if(!control_.hold_requested || control_.trajectory_rate!=0 || trajectory_.empty() ||
                            !trajectory_.back().ends_at_rest ||
                            control_.trajectory_time_ns<trajectory_.back().point.time_from_start_ns)
                        return RK_ERROR_UNSUPPORTED;
                    // Empty geometric suffix: release process latches without
                    // restarting any of the retired source's motion.
                    trajectory_.clear();control_.trajectory_active=false;
                    control_.idle_plan_rest=true;control_.trajectory_time_ns=0;
                    control_.trajectory_time_remainder_ns=0;control_.path_clock.reset();control_.path_clock_width_periods=0;
                    control_.path_clock_rest_hold=false;
                }
                const bool idle_rest = !control_.trajectory_active && trajectory_.empty() &&
                    control_.idle_plan_rest &&
                    std::none_of(control_.active, control_.active + blueprint_.joint_count,
                        [](bool active) { return active; });
                if ((!idle_rest && (!control_.trajectory_active || trajectory_.empty())) ||
                    !control_.hold_requested || control_.stop_ramp_active)
                    return RK_ERROR_INVALID_STATE;
                if (endpoint_->executes_trajectory_queue()) {
                    const auto result = apply_intermediate_lifecycle(value);
                    if (result != RK_OK) return result;
                }
                for (uint32_t channel = 0; channel < blueprint_.channel_count; ++channel)
                    if (control_.channel_has_fired[channel] &&
                        control_.channel_hold_policies[channel] == RK_EVENT_RESTORE_ON_RESUME)
                        record_event(channel, control_.last_fired_values[channel],
                            control_.active_plan_id, control_.trajectory_time_ns,
                            owner_time_ns, RK_EVENT_RESUME_RESTORE);
                control_.hold_requested = false;
                control_.resume_requested = !idle_rest;
                if (idle_rest) control_.trajectory_rate = 1.0;
                continue;
            }

            if (value.kind == RK_COMMAND_JOINT_TARGETS) {
                control_.idle_plan_rest = false;
                // A target batch is a replacement when trajectory execution
                // is active, but remains a partial update during ordinary
                // target control. This preserves independent drive/arm
                // updates without appending a new move behind old motion.
                const bool replace_active_motion = control_.trajectory_active ||
                    !trajectory_.empty() || control_.stop_ramp_active;
                if (replace_active_motion) {
                    trajectory_.clear();
                    control_.trajectory_history_valid = false;
                    control_.trajectory_time_ns = 0;
                    control_.trajectory_active = false;
                    control_.stop_ramp_active = false;
                    control_.trajectory_rate = 1.0;
                    control_.trajectory_time_remainder_ns = 0.0;
                    std::fill_n(control_.active, RK_MAX_JOINTS, false);
                    std::fill_n(control_.reference_initialized, RK_MAX_JOINTS, false);
                }
                for (uint32_t target_index = 0; target_index < value.target_count; ++target_index) {
                    const auto &target = value.targets[target_index];
                    const auto &joint = blueprint_.joints[target.joint];
                    if ((target.mode == RK_TARGET_POSITION || target.mode == RK_TARGET_SERVO) &&
                        (target.target < joint.lower_limit || target.target > joint.upper_limit)) {
                        latch_fault();
                        return RK_ERROR_LIMIT;
                    }
                    const double effort = target.mode == RK_TARGET_EFFORT ? target.target
                        : target.mode == RK_TARGET_SERVO ? value.servos[target_index].feedforward
                        : 0.0;
                    if ((joint.limit_flags & RK_LIMIT_EFFORT) && std::abs(effort) > joint.max_effort) {
                        latch_fault();
                        return RK_ERROR_LIMIT;
                    }
                }
                if (control_.diagnostic_code == RK_FAULT_COMMAND_EXPIRED)
                    control_.diagnostic_code = 0;
                for (uint32_t target_index = 0; target_index < value.target_count; ++target_index) {
                    const auto &target = value.targets[target_index];
                    const auto joint = target.joint;
                    control_.velocity_expiry_ns[joint] =
                        target.mode == RK_TARGET_VELOCITY ? value.expires_at_ns : 0;
                    if (target.mode == RK_TARGET_POSITION &&
                        (!control_.active[joint] || control_.targets[joint].mode != RK_TARGET_POSITION)) {
                        control_.position_reference[joint] = current.position[joint];
                        control_.reference_initialized[joint] = true;
                    }
                    control_.targets[joint] = target;
                    // Validation keeps servo targets below RK_MAX_SERVO_JOINTS.
                    if (joint < RK_MAX_SERVO_JOINTS)
                        control_.servos[joint] = target.mode == RK_TARGET_SERVO
                            ? value.servos[target_index] : rk_joint_servo{};
                    velocity_anchor_pending_[joint] = target.mode == RK_TARGET_VELOCITY;
                    if (target.mode == RK_TARGET_EFFORT && target.max_effort > 0.0 &&
                        std::abs(control_.targets[joint].target) > target.max_effort)
                        control_.targets[joint].target = std::copysign(
                            target.max_effort, control_.targets[joint].target);
                    control_.active[joint] = true;
                }
                controlled_stop = false;
                continue;
            }

            if (value.kind == RK_COMMAND_TRAJECTORY_SEGMENTS) {
                if (queued.segments == nullptr)
                    return RK_ERROR_INVALID_ARGUMENT;
                if (!supports_trajectory_queue())
                    return RK_ERROR_UNSUPPORTED;
                const uint64_t tag = queued.segments->tag;
                const auto &segments = queued.segments->segments;
                const auto &queue = trajectory_.knots();
                const auto base_time = queue.empty()
                    ? uint64_t{0} : queue.back().point.time_from_start_ns;
                std::vector<RuntimeTrajectoryPoint> added;
                added.reserve(segments.size() + 1);
                for (const auto &source : segments) {
                    if (source.time_from_start_ns > static_cast<uint64_t>(INT64_MAX) - base_time ||
                        source.duration_ns > static_cast<uint64_t>(INT64_MAX) - base_time -
                            source.time_from_start_ns)
                        return RK_ERROR_INVALID_ARGUMENT;
                    RuntimeTrajectoryPoint knot{};
                    knot.segment = native_segment(source, base_time);
                    knot.has_segment = true;
                    knot.point.time_from_start_ns = static_cast<uint64_t>(knot.segment.t0_ns);
                    knot.point.joint_count = source.joint_count;
                    knot.chunk_base_time_ns = base_time;
                    knot.tag = tag;
                    added.push_back(std::move(knot));
                }
                RuntimeTrajectoryPoint end{};
                const auto &last = added.back();
                end.point.time_from_start_ns = static_cast<uint64_t>(
                    last.segment.t0_ns + last.segment.duration_ns);
                end.point.joint_count = blueprint_.joint_count;
                end.point.positions.resize(end.point.joint_count);
                evaluate_knot(last, end.point.time_from_start_ns, end.point.positions.data());
                end.chunk_base_time_ns = base_time;
                end.tag = tag;
                added.push_back(std::move(end));
                if (knots_after_append(queue, added) > RK_MAX_TRAJECTORY_QUEUE_POINTS)
                    return RK_ERROR_QUEUE_FULL;
                const auto checked = validate_appended_path(queue, added, blueprint_);
                if (checked == RK_ERROR_LIMIT) {
                    latch_fault();
                    return RK_ERROR_LIMIT;
                }
                if (checked != RK_OK) return checked;
                trajectory_.append(std::move(added));
                // While a path-following stop runs, a chunk only extends the
                // path the stop may use; the stop keeps its current rate and
                // still ends at rest. Resuming means waiting for the stop to
                // finish, or flushing with a target batch first.
                const bool stopping_along_path = control_.trajectory_active &&
                    (control_.stop_ramp_active || control_.hold_requested ||
                     control_.resume_requested);
                if (!stopping_along_path) {
                    std::fill_n(control_.active, RK_MAX_JOINTS, false);
                    std::fill_n(control_.reference_initialized, RK_MAX_JOINTS, false);
                    control_.stop_ramp_active = false;
                    control_.trajectory_rate = 1.0;
                    control_.trajectory_time_remainder_ns = 0.0;
                    controlled_stop = false;
                }
                control_.trajectory_active = true;
                control_.idle_plan_rest = false;
            }
        }
    }

    if(control_.resume_restore_pending && brakes_motion_ready_ && control_.trajectory_active &&
            control_.clock_controlled() && !control_.hold_requested && !control_.stop_ramp_active) {
        for(uint32_t channel=0;channel<blueprint_.channel_count;++channel)
            if(control_.channel_has_fired[channel] &&
                    control_.channel_hold_policies[channel]==RK_EVENT_RESTORE_ON_RESUME)
                record_event(channel,control_.last_fired_values[channel],control_.active_plan_id,
                    control_.trajectory_time_ns,owner_time_ns,RK_EVENT_RESUME_RESTORE);
        control_.resume_restore_pending=false;
    }
    if (control_.trajectory_active && !control_.stop_ramp_active &&
        (!control_.hold_requested || control_.clock_controlled())) {
        while (!control_.events.empty() &&
               control_.events.front().time_ns <= control_.trajectory_time_ns) {
            const auto queued = control_.events.front();
            control_.events.pop_front();
            for (uint32_t channel = 0; channel < blueprint_.channel_count; ++channel)
                if (std::strcmp(queued.event.channel, blueprint_.channels[channel].id) == 0) {
                    record_event(channel, queued.event.value, queued.plan_id, queued.time_ns,
                        owner_time_ns, RK_EVENT_SCHEDULED);
                    control_.last_fired_values[channel] = queued.event.value;
                    control_.channel_hold_policies[channel] = queued.event.hold_policy;
                    control_.channel_has_fired[channel] = true;
                    // Published HOLD still advances the certified source while
                    // braking. Consume crossed events and their ownership now,
                    // including terminal Keep/off, rather than restoring an
                    // obsolete latch on Resume. Safe policies remain safe for
                    // the entire hold; the owner dispatches only the final value.
                    if (control_.hold_requested && queued.event.hold_policy != RK_EVENT_KEEP)
                        record_event(channel, blueprint_.channels[channel].safe_value,
                            queued.plan_id, queued.time_ns, owner_time_ns, RK_EVENT_HOLD_SAFE);
                    break;
                }
        }
    }

    if (control_.gear_invalid) { latch_fault(); return RK_ERROR_INVALID_ARGUMENT; }

    const bool lifecycle_command = has_command && lifecycle_kind(final_kind);

    // Emits the straight stop ramp's position at its current time and ends
    // the ramp once it reaches rest.
    bool stop_ramp_finished = false;
    auto write_stop_ramp_targets = [&](rk_robot_command &value) {
        value.kind = RK_COMMAND_JOINT_TARGETS;
        const double duration = static_cast<double>(control_.stop_ramp_duration_ns) /
            1'000'000'000.0;
        const double elapsed = static_cast<double>(control_.stop_ramp_time_ns) /
            1'000'000'000.0;
        const double t = std::min(duration, elapsed);
        const double blend = duration <= 0.0 ? 0.0 : t - 0.5 * t * t / duration;
        value.reference_duration = std::min(std::chrono::duration<double>(period_).count(),
            std::max(0.0, duration - t));
        uint32_t target_count = 0;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            if (blueprint_.external_joint[joint]) continue;
            auto &target = value.targets[target_count];
            target.joint = joint;
            target.mode = RK_TARGET_POSITION;
            const auto &limits = blueprint_.joints[joint];
            const bool has_overtravel = blueprint_.struct_size >=
                offsetof(rk_robot_runtime_blueprint, joint_overtravel) + sizeof(blueprint_.joint_overtravel);
            const double travel = control_.stop_ramp_homing && has_overtravel
                ? blueprint_.joint_overtravel[joint] : 0.0;
            target.target = std::clamp(
                control_.stop_ramp_positions[joint] +
                    control_.stop_ramp_velocities[joint] * blend,
                limits.lower_limit - travel, limits.upper_limit + travel);
            if (joint < RK_MAX_SERVO_JOINTS && duration > 0.0 && t < duration) {
                const double end_t = std::min(duration, t + value.reference_duration);
                value.servos[target_count].velocity = control_.stop_ramp_velocities[joint] * (1.0 - t / duration);
                value.reference_end_position[target_count] = std::clamp(control_.stop_ramp_positions[joint] +
                    control_.stop_ramp_velocities[joint] * (end_t - 0.5 * end_t * end_t / duration),
                    limits.lower_limit - travel, limits.upper_limit + travel);
                value.reference_end_velocity[target_count] = control_.stop_ramp_velocities[joint] * (1.0 - end_t / duration);
            }
            target.max_rate = 0.0;
            target.max_effort = 0.0;
            ++target_count;
        }
        value.target_count = target_count;
        if (control_.stop_ramp_time_ns >= control_.stop_ramp_duration_ns) {
            control_.stop_ramp_active = false;
            stop_ramp_finished = true;
        }
    };

    const bool device_plan_cycle = endpoint_->executes_trajectory_queue() &&
        (!trajectory_.empty() || control_.trajectory_active || control_.stop_ramp_active);
    rk_robot_command &output = owner_output_;
    reset_robot_command(output, owner_output_dirty_targets_);
    output.timestamp_ns = has_command ? final_timestamp_ns : 0;
    if (lifecycle_command && !controlled_stop && final_kind != RK_COMMAND_HOLD &&
        final_kind != RK_COMMAND_RESUME) {
        output.kind = final_kind == RK_COMMAND_ABORT ? static_cast<rk_command_kind>(RK_COMMAND_STOP) : final_kind;
        output.target_count = 0;
    } else if (!trajectory_.empty()) {
        while (trajectory_.size() > 1 &&
               trajectory_[1].point.time_from_start_ns <= control_.trajectory_time_ns) {
            control_.trajectory_history = trajectory_.front();
            control_.trajectory_history_valid = true;
            trajectory_.pop_front();
        }
        const auto &front = trajectory_.front();
        double point_positions[RK_MAX_TRAJECTORY_JOINTS]{};
        double point_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
        evaluate_knot(front, control_.trajectory_time_ns, point_positions, point_velocities);
        output.reference_duration = std::chrono::duration<double>(period_).count();
        // Predict with the same clock integration the next cycle will use. Holding and
        // resuming therefore use the next command's state, including its path clock rate.
        ClockPreviewSnapshot saved_control{};
        saved_control.trajectory_time_ns = control_.trajectory_time_ns;
        saved_control.trajectory_time_remainder_ns = control_.trajectory_time_remainder_ns;
        saved_control.trajectory_rate = control_.trajectory_rate;
        saved_control.device_queue_end_ns = control_.device_queue_end_ns;
        saved_control.stop_ramp_time_ns = control_.stop_ramp_time_ns;
        saved_control.plan_just_submitted = control_.plan_just_submitted;
        saved_control.hold_requested = control_.hold_requested;
        saved_control.resume_requested = control_.resume_requested;
        saved_control.stop_accel_count = std::min<uint32_t>(
            blueprint_.joint_count, RK_MAX_TRAJECTORY_JOINTS);
        std::copy_n(control_.stop_path_accelerations, saved_control.stop_accel_count,
            saved_control.stop_path_accelerations);
        std::optional<motionkit::PathClockRateFilter::Checkpoint> saved_clock;
        if(control_.path_clock)saved_clock=control_.path_clock->checkpoint();
        const bool saved_crossed = stop_crossed_queue_end;
        const double saved_crossing_rate = stop_crossing_rate;
        const double saved_after_crossing = stop_after_crossing_seconds;
        const bool saved_completed = trajectory_stop_completed;
        double saved_stop_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
        const uint32_t saved_vel_count = std::min<uint32_t>(
            blueprint_.joint_count, RK_MAX_TRAJECTORY_JOINTS);
        std::copy_n(stop_path_velocities, saved_vel_count, saved_stop_velocities);
        preview_clock=true;
        advance_reference_clock();
        preview_clock=false;
        const auto end_time = control_.trajectory_time_ns;
        double end_rate = control_.trajectory_rate;
        const RuntimeTrajectoryPoint *end_knot = &front;
        for (const auto &knot : trajectory_) {
            if (knot.point.time_from_start_ns > end_time) break;
            end_knot = &knot;
        }
        double end_positions[RK_MAX_TRAJECTORY_JOINTS]{};
        double end_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
        evaluate_knot(*end_knot, end_time, end_positions, end_velocities);
        // Queue exhaustion can switch the next command to the bounded straight
        // stop ramp. Predict that same state rather than the stationary end marker.
        if (end_time >= trajectory_.back().point.time_from_start_ns &&
            !trajectory_stop_completed && !trajectory_.back().ends_at_rest &&
            trajectory_.back().plan_id != 0) {
            if (!stop_crossed_queue_end) {
                const RuntimeTrajectoryPoint *terminal = nullptr;
                for (auto it = trajectory_.rbegin(); it != trajectory_.rend(); ++it)
                    if (it->has_segment) { terminal = &*it; break; }
                if (!terminal && control_.trajectory_history_valid &&
                    control_.trajectory_history.has_segment)
                    terminal = &control_.trajectory_history;
                if (terminal) {
                    mk_trajectory_state state{};
                    motionkit::evaluate_segment(terminal->segment.native(),
                        static_cast<double>(terminal->segment.duration_ns) * 1e-9, state);
                    std::copy_n(state.velocity, blueprint_.joint_count, stop_path_velocities);
                }
            }
            double velocities[RK_MAX_JOINTS]{};
            const double rate = stop_crossed_queue_end ? stop_crossing_rate : end_rate;
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                velocities[joint] = rate * stop_path_velocities[joint];
            const auto bounds = stop_ramp_bounds(end_positions, velocities);
            const double duration = static_cast<double>(bounds.first) * 1e-9;
            const double t = std::min(duration,
                static_cast<double>(static_cast<uint64_t>(stop_after_crossing_seconds * 1e9)) * 1e-9);
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                const auto &limits = blueprint_.joints[joint];
                end_positions[joint] = std::clamp(end_positions[joint] + velocities[joint] *
                    (duration > 0.0 ? t - 0.5 * t * t / duration : 0.0),
                    limits.lower_limit, limits.upper_limit);
                end_velocities[joint] = duration > 0.0 ? velocities[joint] * (1.0 - t / duration) : 0.0;
            }
            end_rate = 1.0;
        }
        if(saved_clock && !control_.path_clock->restore(*saved_clock))return RK_ERROR_INVALID_STATE;
        control_.trajectory_time_ns = saved_control.trajectory_time_ns;
        control_.trajectory_time_remainder_ns = saved_control.trajectory_time_remainder_ns;
        control_.trajectory_rate = saved_control.trajectory_rate;
        control_.device_queue_end_ns = saved_control.device_queue_end_ns;
        control_.stop_ramp_time_ns = saved_control.stop_ramp_time_ns;
        control_.plan_just_submitted = saved_control.plan_just_submitted;
        control_.hold_requested = saved_control.hold_requested;
        control_.resume_requested = saved_control.resume_requested;
        std::copy_n(saved_control.stop_path_accelerations, saved_control.stop_accel_count,
            control_.stop_path_accelerations);
        if(path_clock_failed)return RK_ERROR_LIMIT;
        std::copy_n(saved_stop_velocities, saved_vel_count, stop_path_velocities);
        stop_crossed_queue_end = saved_crossed;
        stop_crossing_rate = saved_crossing_rate;
        stop_after_crossing_seconds = saved_after_crossing;
        trajectory_stop_completed = saved_completed;
        output.kind = RK_COMMAND_JOINT_TARGETS;
        output.target_count = 0;
        for (uint32_t joint = 0; joint < front.point.joint_count; ++joint) {
            if (blueprint_.external_joint[joint]) continue;
            const auto target_index = output.target_count++;
            output.targets[target_index].joint = joint;
            output.targets[target_index].mode = RK_TARGET_POSITION;
            output.targets[target_index].target = point_positions[joint];
            if (target_index < RK_MAX_SERVO_JOINTS) {
                const double rate = control_.trajectory_rate;
                output.servos[target_index].velocity = point_velocities[joint] * rate;
                output.reference_end_position[target_index] = end_positions[joint];
                output.reference_end_velocity[target_index] = end_velocities[joint] * end_rate;
            }
            output.targets[target_index].max_rate = 0.0;
            output.targets[target_index].max_effort = 0.0;
        }
        const bool queue_exhausted =
            control_.trajectory_time_ns >= trajectory_.back().point.time_from_start_ns;
        const bool certified_terminal_hold=queue_exhausted && control_.clock_controlled() &&
            control_.hold_requested && trajectory_.back().ends_at_rest;
        const bool clock_discard_rest=control_.clock_controlled() && control_.path_clock_discard_at_rest &&
            control_.hold_requested && control_.trajectory_rate==0;
        if (clock_discard_rest || ((queue_exhausted || trajectory_stop_completed) && !certified_terminal_hold)) {
            // Report the chunk and time where motion actually ended; a stop
            // can finish inside an earlier chunk than the last one queued.
            refresh_trajectory_progress();
            const bool declared_continuation = queue_exhausted &&
                !trajectory_.back().ends_at_rest &&
                trajectory_.back().plan_id != 0;
            const bool ramp_at_end = !clock_discard_rest && queue_exhausted && !trajectory_stop_completed &&
                declared_continuation;
            if (ramp_at_end) {
                // The stop ran out of queued path before reaching rest. Finish
                // with a straight ramp, still within the acceleration limits,
                // instead of stopping dead. The ramp starts where the clock
                // crossed the queue end, at the speed reached there, and is
                // credited with the rest of the cycle so speed carries over.
                double velocities[RK_MAX_JOINTS]{};
                const double crossing_rate = stop_crossed_queue_end
                    ? stop_crossing_rate : control_.trajectory_rate;
                if (!stop_crossed_queue_end) {
                    // At normal clock rate the end marker is already current.
                    // Its preceding segment supplies the executed terminal
                    // velocity: analytic for smooth plans, chord for linear.
                    const RuntimeTrajectoryPoint *terminal_segment = nullptr;
                    for (auto it = trajectory_.rbegin();
                         it != trajectory_.rend(); ++it)
                        if (it->has_segment) {
                            terminal_segment = &*it;
                            break;
                        }
                    if (terminal_segment == nullptr && control_.trajectory_history_valid &&
                        control_.trajectory_history.has_segment)
                        terminal_segment = &control_.trajectory_history;
                    if (terminal_segment != nullptr) {
                        mk_trajectory_state endpoint{};
                        motionkit::evaluate_segment(terminal_segment->segment.native(),
                            static_cast<double>(terminal_segment->segment.duration_ns) * 1e-9,
                            endpoint);
                        std::copy_n(endpoint.velocity, blueprint_.joint_count,
                            stop_path_velocities);
                    }
                }
                for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                    velocities[joint] = crossing_rate * stop_path_velocities[joint];
                start_stop_ramp(point_positions, velocities);
                if (declared_continuation)
                    control_.diagnostic_code = RK_FAULT_TRAJECTORY_UNDERFLOW;
                control_.stop_ramp_time_ns = std::min(control_.stop_ramp_duration_ns,
                    static_cast<uint64_t>(stop_after_crossing_seconds * 1'000'000'000.0));
                write_stop_ramp_targets(output);
            } else {
                control_.idle_plan_rest = clock_discard_rest || (queue_exhausted && !trajectory_stop_completed &&
                    trajectory_.back().ends_at_rest && trajectory_.back().plan_id != 0);
                if(clock_discard_rest) {
                    if(endpoint_->executes_trajectory_queue()) {
                        rk_robot_command &stop = owner_scratch_command_;
                        reset_robot_command(stop, 0);
                        stop.kind=RK_COMMAND_STOP;
                        const auto applied=apply_intermediate_lifecycle(stop);
                        if(applied!=RK_OK)return applied;
                    }
                    control_.path_clock.reset();control_.path_clock_width_periods=0;control_.path_clock_rest_hold=false;
                    control_.path_clock_discard_at_rest=false;control_.events.clear();
                }
                trajectory_.clear();
                control_.trajectory_history_valid = false;
                control_.trajectory_time_ns = 0;
                control_.trajectory_active = false;
                control_.stop_ramp_active = false;
                control_.trajectory_rate = 1.0;
                control_.trajectory_time_remainder_ns = 0.0;
                control_.hold_requested = false;
                control_.resume_requested = false;
            }
        }
    } else if (control_.stop_ramp_active) {
        write_stop_ramp_targets(output);
    } else {
        output.kind = RK_COMMAND_JOINT_TARGETS;
        const auto period_seconds = std::chrono::duration<double>(period_).count();
        uint32_t active_count = 0;
        const rk_robot_state &current = state_backup_;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            if (!control_.active[joint]) {
                // A process master keeps turning across program barriers and drained chunks.
                // Keep its follower alive in additive coordinates instead of holding physical C.
                if (joint < RK_MAX_SERVO_JOINTS && control_.gears.relations[joint].active) {
                    const double planned = control_.gear_additive_position[joint];
                    const auto mode = blueprint_.joint_servo[joint].stiffness > 0.0 ? RK_TARGET_SERVO : RK_TARGET_POSITION;
                    output.targets[active_count] = {joint, mode, planned, 0.0, blueprint_.joints[joint].max_effort};
                    output.servos[active_count] = {0.0, blueprint_.joint_servo[joint].stiffness, blueprint_.joint_servo[joint].damping, 0.0};
                    output.reference_end_position[active_count] = planned;
                    output.reference_end_velocity[active_count] = 0.0;
                    ++active_count;
                }
                continue;
            }
            auto target = control_.targets[joint];
            const auto &compiled_joint = blueprint_.joints[joint];
            if (target.mode == RK_TARGET_VELOCITY && (compiled_joint.limit_flags & RK_LIMIT_VELOCITY))
                target.target = std::clamp(target.target, -compiled_joint.max_velocity, compiled_joint.max_velocity);
            if (target.mode == RK_TARGET_VELOCITY && target.max_rate > 0.0)
                target.target = std::clamp(target.target, -target.max_rate, target.max_rate);
            const uint64_t expiry = control_.velocity_expiry_ns[joint];
            // Deadlines are on the source clock, so they are checked against
            // the latest sample: the clock the host reads its deadline from.
            if (target.mode == RK_TARGET_VELOCITY && expiry != 0 &&
                current.source_timestamp_ns >= expiry) {
                // A lapsed velocity target: brake to zero within the joint's
                // acceleration limit, then hold an exact zero.
                const double acceleration = acceleration_limit(blueprint_.joints[joint]);
                const double step = acceleration >= 0.0 && std::isfinite(period_seconds)
                    ? acceleration * period_seconds : std::numeric_limits<double>::infinity();
                const double speed = std::max(0.0, std::abs(target.target) - step);
                target.target = std::copysign(speed, target.target);
                control_.targets[joint].target = target.target;
                if (speed == 0.0) {
                    control_.targets[joint].target = 0.0;
                    target.target = 0.0;
                    control_.velocity_expiry_ns[joint] = 0;
                }
                control_.diagnostic_code = RK_FAULT_COMMAND_EXPIRED;
            }
            if (target.mode == RK_TARGET_POSITION) {
                if (!control_.reference_initialized[joint]) {
                    control_.position_reference[joint] = current.position[joint];
                    control_.reference_initialized[joint] = true;
                }
                const double delta = target.target - control_.position_reference[joint];
                double position_rate = std::numeric_limits<double>::infinity();
                if ((compiled_joint.limit_flags & RK_LIMIT_VELOCITY) != 0)
                    position_rate = compiled_joint.max_velocity;
                if (target.max_rate > 0.0)
                    position_rate = std::min(position_rate, target.max_rate);
                if (std::isfinite(position_rate) && std::isfinite(period_seconds)) {
                    const double maximum_delta = position_rate * period_seconds;
                    control_.position_reference[joint] += std::clamp(
                        delta, -maximum_delta, maximum_delta);
                } else {
                    control_.position_reference[joint] = target.target;
                }
                target.target = control_.position_reference[joint];
            }
            // Targets go out in joint order, so a servo joint (below
            // RK_MAX_SERVO_JOINTS) always lands at an index with servo terms.
            if (joint < RK_MAX_SERVO_JOINTS)
                output.servos[active_count] = control_.servos[joint];
            output.targets[active_count++] = target;
        }
        output.target_count = active_count;
        // A completed plan's HOLD/RESUME changes process latches and session
        // state even though it needs no new joint target. Keep these cycles
        // on the ordinary publication path instead of the idle fast return.
        const bool idle_plan_lifecycle = control_.idle_plan_rest &&
            (control_.hold_requested || (has_command && final_kind == RK_COMMAND_RESUME));
        if (active_count == 0 &&
                ((has_command && final_kind == RK_COMMAND_NONE) || idle_plan_lifecycle))
            output.kind = RK_COMMAND_NONE;
        else if (active_count == 0 && (!blueprint_.brake_count || !servo_enabled) &&
                 !stop_holding && !was_brake_stopping) {
            if (!stop_ramp_finished && !control_.trajectory_active &&
                !control_.stop_ramp_active) {
                std::lock_guard state_lock(state_mutex_);
                if (state_.safety == RK_SAFETY_STOPPING) {
                    state_.mode = RK_ROBOT_MODE_IDLE;
                    state_.safety = RK_SAFETY_READY;
                    state_.session_state = RK_SESSION_IDLE;
                }
            }
            state_backup_valid_ = false;
            return RK_OK;
        }
    }

    if (powered_emergency && blueprint_.brake_count) {
        if (stop_holding) {
            if (emergency != nullptr) {
                // Stop the endpoint's motion first, while keeping its position
                // loop enabled. Host-owned joints then hold the measured pose;
                // a queued device retains its own stopped position reference.
                rk_robot_command &stopped = owner_scratch_command_;
                reset_robot_command(stopped, 0);
                stopped.kind = RK_COMMAND_STOP;
                stopped.sequence = ++endpoint_command_sequence_;
                const auto result = endpoint_->apply(stopped);
                if (result != RK_OK) { latch_fault(); return result; }
            }
            output.kind = RK_COMMAND_JOINT_TARGETS;
            output.target_count = 0;
        } else if (emergency != nullptr || was_brake_stopping) {
            // Fresh engagement acknowledgement completes the powered handoff.
            output.kind = RK_COMMAND_EMERGENCY_STOP;
            output.target_count = 0;
        }
    }

    if (blueprint_.brake_count && servo_enabled &&
        (output.kind == RK_COMMAND_STOP || output.kind == RK_COMMAND_RESET_SAFETY)) {
        output.sequence = ++endpoint_command_sequence_;
        const auto lifecycle_result = endpoint_->apply(output);
        if (lifecycle_result != RK_OK) { latch_fault(); return lifecycle_result; }
        output.kind = RK_COMMAND_JOINT_TARGETS;
        output.target_count = 0;
    }
    if ((servo_enabled || (stop_holding && !endpoint_->executes_trajectory_queue())) &&
        output.kind == RK_COMMAND_JOINT_TARGETS) {
        for (uint32_t i = 0; i < blueprint_.brake_count; ++i) {
            const auto joint = blueprint_.brakes[i].joint;
            bool targeted = false;
            for (uint32_t j = 0; j < output.target_count; ++j)
                if (output.targets[j].joint == joint) targeted = true;
            if (targeted) continue;
            uint32_t slot = 0;
            while (slot < output.target_count && output.targets[slot].joint < joint) ++slot;
            for (uint32_t j = output.target_count; j > slot; --j) {
                output.targets[j] = output.targets[j - 1];
                output.reference_end_position[j] = output.reference_end_position[j - 1];
                output.reference_end_velocity[j] = output.reference_end_velocity[j - 1];
                if (j < RK_MAX_SERVO_JOINTS) output.servos[j] = output.servos[j - 1];
            }
            ++output.target_count;
            // The brake interlock also works with an unmodeled drive's ordinary position law.
            const auto hold_mode = blueprint_.joint_servo[joint].stiffness > 0.0 ? RK_TARGET_SERVO : RK_TARGET_POSITION;
            output.targets[slot] = {joint, hold_mode, commanded_position_[joint],
                0.0, blueprint_.joints[joint].max_effort};
            output.servos[slot] = {0.0, blueprint_.joint_servo[joint].stiffness,
                blueprint_.joint_servo[joint].damping, 0.0};
            output.reference_end_position[slot] = commanded_position_[joint];
            output.reference_end_velocity[slot] = 0.0;
        }
    }
    if (!brakes_motion_ready_ && output.kind == RK_COMMAND_JOINT_TARGETS) {
        for (uint32_t i = 0; i < output.target_count; ++i) {
            auto &target = output.targets[i];
            const auto joint = target.joint;
            target.mode = blueprint_.joint_servo[joint].stiffness > 0.0 ? RK_TARGET_SERVO : RK_TARGET_POSITION;
            target.target = brake_hold_positions_[joint];
            target.max_effort = blueprint_.joints[joint].max_effort;
            control_.position_reference[joint] = target.target;
            control_.reference_initialized[joint] = true;
            if (i < RK_MAX_SERVO_JOINTS) {
                output.servos[i].velocity = output.servos[i].feedforward = 0.0;
                output.servos[i].stiffness = blueprint_.joint_servo[joint].stiffness;
                output.servos[i].damping = blueprint_.joint_servo[joint].damping;
            }
            output.reference_end_position[i] = target.target;
            output.reference_end_velocity[i] = 0.0;
        }
    }
    // The trajectory remains additive. Never overwrite its stored coefficients or references.
    if (output.kind == RK_COMMAND_JOINT_TARGETS && !control_.stop_ramp_active && brakes_motion_ready_) {
        const double age = owner_time_ns >= current.source_timestamp_ns
            ? (owner_time_ns - current.source_timestamp_ns) * 1e-9 : 0.0;
        for (uint32_t i = 0; i < output.target_count; ++i) {
            auto &target = output.targets[i];
            const unsigned joint = target.joint;
            if (joint >= control_.gears.relations.size() || !control_.gears.relations[joint].active) continue;
            if ((target.mode != RK_TARGET_SERVO && target.mode != RK_TARGET_POSITION) || i >= RK_MAX_SERVO_JOINTS)
                return RK_ERROR_INVALID_STATE;
            const double offset = control_.gears.offset(joint, current, age);
            const double velocity = control_.gears.velocity(joint, current);
            control_.gear_additive_position[joint] = output.reference_duration > 0 ? output.reference_end_position[i] : target.target;
            target.target += offset;
            output.servos[i].velocity += velocity;
            output.reference_end_position[i] += offset + velocity * output.reference_duration;
            output.reference_end_velocity[i] += velocity;
            const auto &limit = blueprint_.joints[joint];
            if (!std::isfinite(target.target) ||
                ((limit.limit_flags & RK_LIMIT_VELOCITY) && std::abs(output.servos[i].velocity) > limit.max_velocity) ||
                (target.target < limit.lower_limit || target.target > limit.upper_limit)) {
                latch_fault(); return RK_ERROR_LIMIT;
            }
            // Every owner tick records the measured follower residual at the sample epoch.
            rk_event_value sync{}; sync.kind = RK_EVENT_PROCESS;
            std::strcpy(sync.command, "sync");
            const double planned = target.target - offset - (output.servos[i].velocity - velocity) * age;
            sync.argument = current.position[joint] - (planned + control_.gears.offset(joint, current, 0.0));
            for (unsigned ch = 0; ch < blueprint_.channel_count; ++ch)
                if (ElectronicGear::follower(blueprint_.channels[ch].id) == static_cast<int>(joint))
                    record_event(ch, sync, control_.active_plan_id, control_.trajectory_time_ns, owner_time_ns, RK_EVENT_CONTROLLER);
        }
    }
    output.sequence = ++endpoint_command_sequence_;
    owner_output_dirty_targets_ = std::max(owner_output_dirty_targets_, output.target_count);
    const bool device_executes = (device_plan_cycle || (stop_holding && endpoint_->executes_trajectory_queue())) &&
        output.kind == RK_COMMAND_JOINT_TARGETS;
    const rk_robot_command *to_apply = &output;
    if (!device_executes && output.kind == RK_COMMAND_JOINT_TARGETS) {
        bool has_offset = false;
        for (uint32_t index = 0; index < output.target_count; ++index) {
            const auto &target = output.targets[index];
            if ((target.mode == RK_TARGET_POSITION || target.mode == RK_TARGET_SERVO) &&
                coordinate_offsets_[target.joint] != 0.0) {
                has_offset = true;
                break;
            }
        }
        if (has_offset) {
            copy_robot_command_active(owner_endpoint_output_, output,
                                      owner_endpoint_output_dirty_targets_);
            owner_endpoint_output_dirty_targets_ = output.target_count;
            for (uint32_t index = 0; index < owner_endpoint_output_.target_count; ++index) {
                auto &target = owner_endpoint_output_.targets[index];
                if (target.mode == RK_TARGET_POSITION || target.mode == RK_TARGET_SERVO) {
                    target.target -= coordinate_offsets_[target.joint];
                    if (index < RK_MAX_SERVO_JOINTS && owner_endpoint_output_.reference_duration > 0.0)
                        owner_endpoint_output_.reference_end_position[index] -= coordinate_offsets_[target.joint];
                }
            }
            to_apply = &owner_endpoint_output_;
        }
    }
    const auto result = device_executes ? RK_OK : endpoint_->apply(*to_apply);
    if (result != RK_OK) {
        latch_fault();
        return result;
    }
    // Observed brake-release holds are temporary endpoint commands, not new
    // trajectory anchors. In particular, a loaded spring may have non-nominal
    // measured coordinates while its commanded coupling remains consistent.
    if (output.kind == RK_COMMAND_JOINT_TARGETS && brakes_motion_ready_)
        for (uint32_t index = 0; index < output.target_count; ++index) {
            const auto &target = output.targets[index];
            if (target.mode != RK_TARGET_POSITION && target.mode != RK_TARGET_SERVO)
                continue;
            const bool interpolating = output.reference_duration > 0.0 &&
                index < RK_MAX_SERVO_JOINTS && (target.mode == RK_TARGET_SERVO ||
                interpolated_reference_[target.joint]);
            // Only a drive that interpolates samples its reference at the interval end.
            // Other joints retain the position actually sent to their endpoint.
            commanded_position_[target.joint] = interpolating
                ? output.reference_end_position[index] : target.target;
        }
    if (stop_ramp_finished && control_.stop_ramp_hits_limit) {
        // The commanded setpoint is clamped to the travel limit; distinguish
        // this backstop from an ordinary endpoint completion.
        latch_fault(true, RK_FAULT_RAMP_LIMIT);
        return RK_ERROR_LIMIT;
    }
    refresh_trajectory_progress();
    std::lock_guard state_lock(state_mutex_);
    // A device that executes the queue reports its own progress in every
    // sample; the runtime's copy must not stand in for it between samples
    // (a missed sample would publish the copy's view of the device's queue).
    if (!endpoint_->executes_trajectory_queue()) {
        state_.trajectory_queue_depth = queued_knot_count(trajectory_.knots());
        state_.trajectory_active = control_.trajectory_active ? 1u : 0u;
        state_.trajectory_time_ns = control_.trajectory_active ? control_.trajectory_time_ns : 0;
        state_.trajectory_duration_ns = control_.trajectory_active && !trajectory_.empty()
            ? trajectory_.back().point.time_from_start_ns : 0;
        state_.trajectory_tag = control_.trajectory_tag;
        state_.trajectory_tag_time_ns = control_.trajectory_tag_time_ns;
        state_.queue_end_time_ns = state_.trajectory_duration_ns;
        state_.active_plan_id = control_.trajectory_active ? control_.active_plan_id : 0;
        const uint64_t lead = blueprint_.commit_lead_ns != 0 ? blueprint_.commit_lead_ns :
            static_cast<uint64_t>(std::max<int64_t>(0, period_.count())) * 2;
        state_.committed_until_ns = control_.trajectory_active
            ? (control_.trajectory_time_ns > UINT64_MAX - lead ? UINT64_MAX :
                control_.trajectory_time_ns + lead) : 0;
    }
    if (lifecycle_command && final_kind == RK_COMMAND_EMERGENCY_STOP) {
        state_.mode = RK_ROBOT_MODE_FAULT;
        state_.safety = RK_SAFETY_EMERGENCY_STOP;
    } else if (lifecycle_command && (final_kind == RK_COMMAND_STOP ||
               final_kind == RK_COMMAND_ABORT)) {
        state_.mode = RK_ROBOT_MODE_STOPPING;
        state_.safety = RK_SAFETY_STOPPING;
    } else if (lifecycle_command && final_kind == RK_COMMAND_RESET_SAFETY) {
        state_.mode = RK_ROBOT_MODE_IDLE;
        state_.safety = RK_SAFETY_READY;
    } else if (control_.hold_requested) {
        state_.mode = control_.trajectory_rate <= 0.0 ? RK_ROBOT_MODE_IDLE : RK_ROBOT_MODE_TRACKING;
        state_.safety = RK_SAFETY_READY;
    } else if (control_.resume_requested) {
        state_.mode = RK_ROBOT_MODE_TRACKING;
        state_.safety = RK_SAFETY_READY;
    } else if (controlled_stop || control_.stop_ramp_active) {
        state_.mode = RK_ROBOT_MODE_STOPPING;
        state_.safety = RK_SAFETY_STOPPING;
    } else if (has_command && (final_kind == RK_COMMAND_JOINT_TARGETS ||
                               final_kind == RK_COMMAND_TRAJECTORY_SEGMENTS)) {
        state_.mode = RK_ROBOT_MODE_TRACKING;
        state_.safety = RK_SAFETY_READY;
    } else if (state_.safety == RK_SAFETY_STOPPING && !stop_ramp_finished &&
               !control_.trajectory_active) {
        state_.mode = RK_ROBOT_MODE_IDLE;
        state_.safety = RK_SAFETY_READY;
    }
    state_.session_state = state_.safety == RK_SAFETY_FAULT ||
        state_.safety == RK_SAFETY_EMERGENCY_STOP ? RK_SESSION_FAULTED :
        state_.safety == RK_SAFETY_STOPPING || control_.stop_ramp_active ||
        control_.path_clock_discard_at_rest ? RK_SESSION_STOPPING :
        control_.hold_requested ? (control_.trajectory_rate <= 0.0 ? RK_SESSION_HELD :
            RK_SESSION_HOLDING) :
        control_.trajectory_active ? RK_SESSION_EXECUTING : RK_SESSION_IDLE;

    return RK_OK;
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

} // namespace robotkit

namespace robotkit {
rk_result RobotRuntime::device_input(const char *switch_id, rk_device_input_observation &out) const {
    if (!switch_id || !*switch_id) return RK_ERROR_INVALID_ARGUMENT;
    std::lock_guard owner_lock(owner_mutex_);
    return endpoint_ ? endpoint_->device_input(switch_id, out) : RK_ERROR_BACKEND;
}
}

namespace robotkit {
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
}
