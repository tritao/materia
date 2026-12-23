#include "runtime_internal.hpp"
#include "coupling_terms.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <deque>
#include <limits>
#include <mutex>
#include <utility>
#include <vector>

namespace robotkit {

namespace {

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

bool lifecycle_kind(rk_command_kind kind) {
    return kind != RK_COMMAND_NONE && kind != RK_COMMAND_JOINT_TARGETS &&
        kind != RK_COMMAND_TRAJECTORY_SEGMENTS && kind != RK_COMMAND_FEED_OVERRIDE;
}

/** Missing acceleration has no numeric sentinel: presence is carried in the blueprint. */
double acceleration_limit(const rk_robot_runtime_joint &joint) {
    return (joint.limit_flags & RK_LIMIT_ACCELERATION) ? joint.max_acceleration
        : std::numeric_limits<double>::infinity();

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

} // namespace robotkit
