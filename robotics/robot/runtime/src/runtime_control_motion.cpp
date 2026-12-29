#include "runtime_control_internal.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <limits>
#include <optional>

namespace robotkit::control_detail {

namespace {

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

} // namespace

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

bool lifecycle_kind(rk_command_kind kind) noexcept {
    return kind != RK_COMMAND_NONE && kind != RK_COMMAND_JOINT_TARGETS &&
        kind != RK_COMMAND_TRAJECTORY_SEGMENTS && kind != RK_COMMAND_FEED_OVERRIDE;
}

/** Missing acceleration has no numeric sentinel: presence is carried in the blueprint. */
double acceleration_limit(const rk_robot_runtime_joint &joint) noexcept {
    return (joint.limit_flags & RK_LIMIT_ACCELERATION) ? joint.max_acceleration
        : std::numeric_limits<double>::infinity();
}

double control_acceleration_for_joint(const rk_robot_runtime_blueprint &blueprint,
                                      const double *control_acceleration,
                                      bool active_or_ramping, uint32_t joint) noexcept {
    const auto physical = acceleration_limit(blueprint.joints[joint]);
    const auto requested = joint < RK_MAX_TRAJECTORY_JOINTS && active_or_ramping
        ? control_acceleration[joint] : 0.0;
    return requested > 0.0 ? std::min(physical, requested) : physical;
}

std::vector<mk_segment> path_region(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &trajectory,
    const RobotRuntime::RuntimeTrajectoryPoint *history) {
    std::vector<mk_segment> region;
    region.reserve(trajectory.size() + (history != nullptr ? 1 : 0));
    if (history != nullptr && history->has_segment)
        region.push_back(history->segment.native());
    for (const auto &knot : trajectory)
        if (knot.has_segment) region.push_back(knot.segment.native());
    return region;
}

void advance_reference_clock(ClockStepView &ctx, ClockStepOutcome &out, bool preview_clock) {
    if (!ctx.brakes_motion_ready) return;
    const bool active_or_ramping = ctx.trajectory_active || ctx.stop_ramp_active;
    if (ctx.trajectory_active && !ctx.knots.empty()) {
        const auto period_count = ctx.period.count();
        const auto period_ns = period_count > 0 ? static_cast<uint64_t>(period_count) : 0;
        const double period_seconds = static_cast<double>(period_ns) / 1'000'000'000.0;
        if (ctx.clock_controlled && ctx.endpoint.executes_trajectory_queue()) {
            // The device owns this clock. Repeated owner/preview calls are
            // observational: never run a second rate-filter history here.
            ctx.plan_just_submitted = false;
            if (const auto observed = ctx.endpoint.device_source_clock()) {
                const auto end = ctx.knots.back().point.time_from_start_ns;
                ctx.trajectory_time_ns = std::min(observed->path_time_ns, end);
                ctx.trajectory_time_remainder_ns =
                    observed->path_time_ns >= end ? 0 : observed->path_fraction_ns;
                ctx.trajectory_rate = static_cast<double>(observed->rate.rate);
                ctx.device_queue_end_ns = end;
                if (observed->held && !ctx.hold_requested) {
                    // A paired device Held token is physical rest, not
                    // the zero-rate prefill or an old restart namespace.
                    ctx.hold_requested = true;
                    ctx.resume_requested = false;
                    if (!preview_clock) out.hold_safe_triggered = true;
                }
            }
        } else if (ctx.path_clock) {
            if (ctx.path_clock_rest_hold && ctx.hold_requested) {
                ctx.trajectory_rate = 0;
            } else if (ctx.plan_just_submitted) {
                ctx.plan_just_submitted = false;
                ctx.device_queue_end_ns = 0;
            } else {
                // An appended certified window extends the available stop
                // support. Earlier windows' guard boundaries are retired by
                // that publication, rather than stopping a healthy stream.
                const auto primary_end = ctx.knots.back().clock_primary_end_ns;
                if (primary_end && ctx.trajectory_time_ns >= primary_end && !ctx.hold_requested) {
                    ctx.hold_requested = true;
                    ctx.resume_requested = false;
                    ctx.path_clock->request(0);
                    // Reaching prepared stop support is normal Held.
                    // Actual source exhaustion retains its fault path.
                    if (!preview_clock) out.hold_safe_triggered = true;
                }
                const auto end = ctx.knots.back().point.time_from_start_ns;
                if (ctx.hold_requested && ctx.trajectory_time_ns >= end &&
                    ctx.knots.back().ends_at_rest) {
                    // The source has already reached its certified physical
                    // rest. No moving state is clipped to manufacture Held.
                    ctx.trajectory_rate = 0;
                } else {
                    motionkit::PathClockCursor cursor(ctx.trajectory_time_ns);
                    const auto advance = ctx.path_clock->advance();
                    if (!cursor.advance(ctx.trajectory_time_remainder_ns) ||
                        !cursor.advance(advance)) {
                        out.path_clock_failed = true;
                        return;
                    }
                    if (cursor.wholeNs() >= end) {
                        if (!ctx.knots.back().ends_at_rest) {
                            out.path_clock_failed = true;
                            return;
                        }
                        ctx.trajectory_time_ns = end;
                        ctx.trajectory_time_remainder_ns = 0;
                        ctx.trajectory_rate = ctx.hold_requested ? 0 :
                            static_cast<double>(ctx.path_clock->state().rate);
                    } else {
                        ctx.trajectory_time_ns = cursor.wholeNs();
                        ctx.trajectory_time_remainder_ns = cursor.fractionNs();
                        ctx.trajectory_rate = static_cast<double>(ctx.path_clock->state().rate);
                    }
                }
            }
        } else {
            double time_ns = static_cast<double>(ctx.trajectory_time_ns) +
                ctx.trajectory_time_remainder_ns;
            if (ctx.plan_just_submitted) {
                ctx.plan_just_submitted = false;
                ctx.device_queue_end_ns = 0;
            } else if (!ctx.stop_ramp_active && !ctx.hold_requested && !ctx.resume_requested) {
                // The runtime's copy of a device's queue follows the device: it
                // starts the queue after a link and clock delay, so a copy that
                // ran on the owner clock alone would retire knots the device has
                // not executed (and take an append for a new plan). The device
                // reports its queue running from submission (path time 0 until it
                // starts). Once it has finished, or failed, the copy is done at
                // once up to the end of the queue the device was running, and
                // runs out on the owner clock through anything appended since.
                if (ctx.device_running) {
                    time_ns = std::max(time_ns, static_cast<double>(ctx.device_path_time_ns));
                    ctx.device_queue_end_ns = ctx.knots.back().point.time_from_start_ns;
                } else {
                    time_ns += static_cast<double>(period_ns);
                    if (ctx.endpoint.executes_trajectory_queue())
                        time_ns = std::max(time_ns, static_cast<double>(ctx.device_queue_end_ns));
                }
            } else if (ctx.stop_ramp_active || ctx.hold_requested) {
                // Path-following stop. A joint moves at rate * v and accelerates
                // at rate' * v + rate^2 * a, where v and a belong to the queued
                // trajectory itself. Lower the rate as fast as every joint's limit
                // allows, so braking already present in the trajectory is counted
                // rather than stacked on top of the stop. The rate is integrated
                // in substeps because at low speed one period can change it a lot.
                constexpr int substeps = 16;
                const double step_seconds = period_seconds / substeps;
                const double end_ns =
                    static_cast<double>(ctx.knots.back().point.time_from_start_ns);
                const auto region = path_region(ctx.knots, ctx.trajectory_history);
                double rate = ctx.trajectory_rate;
                for (int step = 0; step < substeps && rate > 0.0; ++step) {
                    mk_path_derivative_estimate estimate{};
                    motionkit::estimate_path_derivatives(region, static_cast<int64_t>(time_ns),
                        period_ns, estimate);
                    const auto *velocities = estimate.velocity;
                    if (estimate.has_forward_acceleration)
                        std::copy_n(estimate.acceleration, ctx.blueprint.joint_count,
                            ctx.stop_path_accelerations);
                    const auto *accelerations = ctx.stop_path_accelerations;
                    const auto *recent = estimate.recent_acceleration;
                    double max_decrease = std::numeric_limits<double>::infinity();
                    for (uint32_t joint = 0; joint < ctx.blueprint.joint_count; ++joint) {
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
                        const double accel_limit = control_acceleration_for_joint(
                            ctx.blueprint, ctx.control_acceleration, active_or_ramping, joint);
                        max_decrease = std::min(max_decrease,
                            (accel_limit - rate * braking) / speed);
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
                        out.stop_crossed_queue_end = true;
                        out.stop_crossing_rate = rate + (next_rate - rate) * fraction;
                        out.stop_after_crossing_seconds =
                            ((1.0 - fraction) + (substeps - step - 1)) * step_seconds;
                        const auto &last = region.back();
                        if (last.degree >= 2) {
                            mk_trajectory_state endpoint{};
                            motionkit::evaluate_segment(last,
                                static_cast<double>(last.duration_ns) * 1e-9, endpoint);
                            std::copy_n(endpoint.velocity, ctx.blueprint.joint_count,
                                out.stop_path_velocities);
                        } else {
                            // A chord velocity belongs at its midpoint. Continue
                            // its finite-difference braking estimate to the end.
                            const double half_span_seconds =
                                static_cast<double>(last.duration_ns) * 0.5e-9;
                            for (uint32_t joint = 0; joint < ctx.blueprint.joint_count; ++joint) {
                                const double extrapolated = velocities[joint] +
                                    accelerations[joint] * half_span_seconds;
                                out.stop_path_velocities[joint] =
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
                ctx.trajectory_rate = rate;
                out.trajectory_stop_completed = ctx.stop_ramp_active && rate <= 0.0 &&
                    !out.stop_crossed_queue_end;
            } else {
                // Resume uses the same joint acceleration budget as hold. The
                // path's own acceleration is charged before increasing its rate.
                constexpr int substeps = 16;
                const double step_seconds = period_seconds / substeps;
                const auto region = path_region(ctx.knots, ctx.trajectory_history);
                double rate = ctx.trajectory_rate;
                for (int step = 0; step < substeps; ++step) {
                    if (rate >= 1.0) {
                        time_ns += step_seconds * 1'000'000'000.0;
                        continue;
                    }
                    mk_path_derivative_estimate estimate{};
                    motionkit::estimate_path_derivatives(region, static_cast<int64_t>(time_ns),
                        period_ns, estimate);
                    double max_increase = std::numeric_limits<double>::infinity();
                    for (uint32_t joint = 0; joint < ctx.blueprint.joint_count; ++joint) {
                        const double speed = std::abs(estimate.velocity[joint]);
                        if (speed <= 1e-12) continue;
                        const double path_acceleration = std::max(std::abs(estimate.acceleration[joint]),
                            std::abs(estimate.recent_acceleration[joint]));
                        const double accel_limit = control_acceleration_for_joint(
                            ctx.blueprint, ctx.control_acceleration, active_or_ramping, joint);
                        max_increase = std::min(max_increase,
                            std::max(0.0, accel_limit - rate * path_acceleration) / speed);
                    }
                    const double next_rate = !std::isfinite(max_increase) ? 1.0 :
                        std::clamp(rate + max_increase * step_seconds, rate, 1.0);
                    time_ns += 0.5 * (rate + next_rate) * step_seconds * 1'000'000'000.0;
                    rate = next_rate;
                }
                if (rate >= 1.0) ctx.resume_requested = false;
                ctx.trajectory_rate = rate;
            }
            const double max_time = static_cast<double>(std::numeric_limits<uint64_t>::max());
            if (time_ns >= max_time) {
                ctx.trajectory_time_ns = std::numeric_limits<uint64_t>::max();
                ctx.trajectory_time_remainder_ns = 0.0;
            } else {
                const auto whole = static_cast<uint64_t>(time_ns);
                ctx.trajectory_time_ns = std::max(ctx.trajectory_time_ns, whole);
                ctx.trajectory_time_remainder_ns = time_ns - static_cast<double>(whole);
            }
        }
    }
    if (ctx.stop_ramp_active) {
        const auto period_count = ctx.period.count();
        const auto period_ns = period_count > 0 ? static_cast<uint64_t>(period_count) : 0;
        if (std::numeric_limits<uint64_t>::max() - ctx.stop_ramp_time_ns < period_ns)
            ctx.stop_ramp_time_ns = ctx.stop_ramp_duration_ns;
        else
            ctx.stop_ramp_time_ns = std::min(ctx.stop_ramp_duration_ns,
                ctx.stop_ramp_time_ns + period_ns);
    }
}

// Straight-line ramp from the given pose and velocity to rest, used when
// the stop cannot follow the queued path. It lasts at least two periods,
// and long enough for every joint with a limit to stay within it. A ramp
// travels half its duration at the starting speed, so when a joint's
// travel limit is closer than that, the ramp is shortened to stop at the
// limit instead of running into it; if that means braking harder than a
// joint allows, the fault is latched once the ramp reaches rest.
std::pair<uint64_t, bool> compute_stop_ramp_bounds(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots,
    uint64_t trajectory_time_ns,
    const rk_robot_runtime_blueprint &blueprint,
    std::chrono::nanoseconds period,
    const double *control_acceleration,
    bool active_or_ramping,
    const double *positions,
    const double *velocities,
    bool &out_homing) {
    // Select the interrupted chunk, never a later appended chunk's purpose.
    const RobotRuntime::RuntimeTrajectoryPoint *interrupted = nullptr;
    for (const auto &knot : knots) {
        if (knot.point.time_from_start_ns > trajectory_time_ns) break;
        interrupted = &knot;
    }
    out_homing = interrupted != nullptr && (interrupted->plan_flags & RK_PLAN_HOMING) != 0;
    const bool has_overtravel = blueprint.struct_size >=
        offsetof(rk_robot_runtime_blueprint, joint_overtravel) + sizeof(blueprint.joint_overtravel);
    const auto ramp_overtravel = [&](uint32_t joint) {
        return out_homing && has_overtravel ? blueprint.joint_overtravel[joint] : 0.0;
    };
    const auto period_count = period.count();
    const auto period_ns = period_count > 0 ? static_cast<uint64_t>(period_count) : 1;
    double duration_seconds = 2.0 * static_cast<double>(period_ns) / 1'000'000'000.0;
    double limited_duration = 0.0;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        const auto acceleration = control_acceleration_for_joint(
            blueprint, control_acceleration, active_or_ramping, joint);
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
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        const double speed = std::abs(velocities[joint]);
        if (speed <= 1e-12)
            continue;
        const auto &limits = blueprint.joints[joint];
        const double room = std::max(0.0, velocities[joint] > 0.0
            ? limits.upper_limit + ramp_overtravel(joint) - positions[joint]
            : positions[joint] - (limits.lower_limit - ramp_overtravel(joint)));
        const double stopping = 0.5 * speed * unconstrained_duration;
        if (stopping <= room + kRampPositionTolerance)
            continue;
        ramp_hits_limit = true;
        duration_seconds = std::min(duration_seconds, 2.0 * room / speed);
    }
    return {static_cast<uint64_t>(std::ceil(duration_seconds * 1'000'000'000.0)), ramp_hits_limit};
}

// Emits the straight stop ramp's position at its current time and ends
// the ramp once it reaches rest.
void write_stop_ramp_targets(const StopRampView &ramp, rk_robot_command &value,
                             bool &stop_ramp_active, bool &stop_ramp_finished) {
    value.kind = RK_COMMAND_JOINT_TARGETS;
    const double duration = static_cast<double>(ramp.stop_ramp_duration_ns) /
        1'000'000'000.0;
    const double elapsed = static_cast<double>(ramp.stop_ramp_time_ns) /
        1'000'000'000.0;
    const double t = std::min(duration, elapsed);
    const double blend = duration <= 0.0 ? 0.0 : t - 0.5 * t * t / duration;
    value.reference_duration = std::min(std::chrono::duration<double>(ramp.period).count(),
        std::max(0.0, duration - t));
    uint32_t target_count = 0;
    for (uint32_t joint = 0; joint < ramp.blueprint.joint_count; ++joint) {
        if (ramp.blueprint.external_joint[joint]) continue;
        auto &target = value.targets[target_count];
        target.joint = joint;
        target.mode = RK_TARGET_POSITION;
        const auto &limits = ramp.blueprint.joints[joint];
        const bool has_overtravel = ramp.blueprint.struct_size >=
            offsetof(rk_robot_runtime_blueprint, joint_overtravel) +
                sizeof(ramp.blueprint.joint_overtravel);
        const double travel = ramp.stop_ramp_homing && has_overtravel
            ? ramp.blueprint.joint_overtravel[joint] : 0.0;
        target.target = std::clamp(
            ramp.stop_ramp_positions[joint] + ramp.stop_ramp_velocities[joint] * blend,
            limits.lower_limit - travel, limits.upper_limit + travel);
        if (joint < RK_MAX_SERVO_JOINTS && duration > 0.0 && t < duration) {
            const double end_t = std::min(duration, t + value.reference_duration);
            value.servos[target_count].velocity =
                ramp.stop_ramp_velocities[joint] * (1.0 - t / duration);
            value.reference_end_position[target_count] = std::clamp(
                ramp.stop_ramp_positions[joint] +
                    ramp.stop_ramp_velocities[joint] * (end_t - 0.5 * end_t * end_t / duration),
                limits.lower_limit - travel, limits.upper_limit + travel);
            value.reference_end_velocity[target_count] =
                ramp.stop_ramp_velocities[joint] * (1.0 - end_t / duration);
        }
        target.max_rate = 0.0;
        target.max_effort = 0.0;
        ++target_count;
    }
    value.target_count = target_count;
    if (ramp.stop_ramp_time_ns >= ramp.stop_ramp_duration_ns) {
        stop_ramp_active = false;
        stop_ramp_finished = true;
    }
}

void estimate_terminal_segment_velocity(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots,
    const RobotRuntime::RuntimeTrajectoryPoint *history,
    uint32_t joint_count,
    double *out_velocities) {
    const RobotRuntime::RuntimeTrajectoryPoint *terminal = nullptr;
    for (auto it = knots.rbegin(); it != knots.rend(); ++it)
        if (it->has_segment) {
            terminal = &*it;
            break;
        }
    if (terminal == nullptr && history != nullptr && history->has_segment)
        terminal = history;
    if (terminal != nullptr) {
        mk_trajectory_state state{};
        motionkit::evaluate_segment(terminal->segment.native(),
            static_cast<double>(terminal->segment.duration_ns) * 1e-9, state);
        std::copy_n(state.velocity, joint_count, out_velocities);
    }
}

rk_result predict_trajectory_end(ClockStepView &ctx, ClockStepOutcome &outcome,
                                 const RobotRuntime::RuntimeTrajectoryPoint &front,
                                 double *out_end_positions,
                                 double *out_end_velocities,
                                 double &out_end_rate) {
    // Predict with the same clock integration the next cycle will use. Holding and
    // resuming therefore use the next command's state, including its path clock rate.
    ClockPreviewSnapshot saved_control{};
    saved_control.trajectory_time_ns = ctx.trajectory_time_ns;
    saved_control.trajectory_time_remainder_ns = ctx.trajectory_time_remainder_ns;
    saved_control.trajectory_rate = ctx.trajectory_rate;
    saved_control.device_queue_end_ns = ctx.device_queue_end_ns;
    saved_control.stop_ramp_time_ns = ctx.stop_ramp_time_ns;
    saved_control.plan_just_submitted = ctx.plan_just_submitted;
    saved_control.hold_requested = ctx.hold_requested;
    saved_control.resume_requested = ctx.resume_requested;
    saved_control.stop_accel_count = std::min<uint32_t>(
        ctx.blueprint.joint_count, RK_MAX_TRAJECTORY_JOINTS);
    std::copy_n(ctx.stop_path_accelerations, saved_control.stop_accel_count,
        saved_control.stop_path_accelerations);
    std::optional<motionkit::PathClockRateFilter::Checkpoint> saved_clock;
    if (ctx.path_clock) saved_clock = ctx.path_clock->checkpoint();
    const bool saved_crossed = outcome.stop_crossed_queue_end;
    const double saved_crossing_rate = outcome.stop_crossing_rate;
    const double saved_after_crossing = outcome.stop_after_crossing_seconds;
    const bool saved_completed = outcome.trajectory_stop_completed;
    double saved_stop_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
    const uint32_t saved_vel_count = std::min<uint32_t>(
        ctx.blueprint.joint_count, RK_MAX_TRAJECTORY_JOINTS);
    std::copy_n(outcome.stop_path_velocities, saved_vel_count, saved_stop_velocities);

    advance_reference_clock(ctx, outcome, true);
    const auto end_time = ctx.trajectory_time_ns;
    out_end_rate = ctx.trajectory_rate;
    const RobotRuntime::RuntimeTrajectoryPoint *end_knot = &front;
    for (const auto &knot : ctx.knots) {
        if (knot.point.time_from_start_ns > end_time) break;
        end_knot = &knot;
    }
    evaluate_knot(*end_knot, end_time, out_end_positions, out_end_velocities);
    // Queue exhaustion can switch the next command to the bounded straight
    // stop ramp. Predict that same state rather than the stationary end marker.
    if (end_time >= ctx.knots.back().point.time_from_start_ns &&
        !outcome.trajectory_stop_completed && !ctx.knots.back().ends_at_rest &&
        ctx.knots.back().plan_id != 0) {
        if (!outcome.stop_crossed_queue_end)
            estimate_terminal_segment_velocity(ctx.knots, ctx.trajectory_history,
                ctx.blueprint.joint_count, outcome.stop_path_velocities);
        double velocities[RK_MAX_JOINTS]{};
        const double rate = outcome.stop_crossed_queue_end
            ? outcome.stop_crossing_rate : out_end_rate;
        for (uint32_t joint = 0; joint < ctx.blueprint.joint_count; ++joint)
            velocities[joint] = rate * outcome.stop_path_velocities[joint];
        const auto bounds = compute_stop_ramp_bounds(ctx.knots, ctx.trajectory_time_ns,
            ctx.blueprint, ctx.period, ctx.control_acceleration,
            ctx.trajectory_active || ctx.stop_ramp_active,
            out_end_positions, velocities, ctx.stop_ramp_homing);
        const double duration = static_cast<double>(bounds.first) * 1e-9;
        const double t = std::min(duration,
            static_cast<double>(static_cast<uint64_t>(outcome.stop_after_crossing_seconds * 1e9)) *
                1e-9);
        for (uint32_t joint = 0; joint < ctx.blueprint.joint_count; ++joint) {
            const auto &limits = ctx.blueprint.joints[joint];
            out_end_positions[joint] = std::clamp(out_end_positions[joint] + velocities[joint] *
                (duration > 0.0 ? t - 0.5 * t * t / duration : 0.0),
                limits.lower_limit, limits.upper_limit);
            out_end_velocities[joint] = duration > 0.0 ? velocities[joint] * (1.0 - t / duration) : 0.0;
        }
        out_end_rate = 1.0;
    }
    if (saved_clock && !ctx.path_clock->restore(*saved_clock)) return RK_ERROR_INVALID_STATE;
    ctx.trajectory_time_ns = saved_control.trajectory_time_ns;
    ctx.trajectory_time_remainder_ns = saved_control.trajectory_time_remainder_ns;
    ctx.trajectory_rate = saved_control.trajectory_rate;
    ctx.device_queue_end_ns = saved_control.device_queue_end_ns;
    ctx.stop_ramp_time_ns = saved_control.stop_ramp_time_ns;
    ctx.plan_just_submitted = saved_control.plan_just_submitted;
    ctx.hold_requested = saved_control.hold_requested;
    ctx.resume_requested = saved_control.resume_requested;
    std::copy_n(saved_control.stop_path_accelerations, saved_control.stop_accel_count,
        ctx.stop_path_accelerations);
    if (outcome.path_clock_failed) return RK_ERROR_LIMIT;
    std::copy_n(saved_stop_velocities, saved_vel_count, outcome.stop_path_velocities);
    outcome.stop_crossed_queue_end = saved_crossed;
    outcome.stop_crossing_rate = saved_crossing_rate;
    outcome.stop_after_crossing_seconds = saved_after_crossing;
    outcome.trajectory_stop_completed = saved_completed;
    return RK_OK;
}

bool abort_would_pass_final_knot(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &knots,
    const rk_robot_runtime_blueprint &blueprint,
    std::chrono::nanoseconds period,
    const double *control_acceleration,
    bool active_or_ramping,
    const double *positions,
    const double *velocities) {
    if (knots.back().plan_id == 0 || !knots.back().ends_at_rest)
        return false;
    double ramp_duration = 2.0 * std::chrono::duration<double>(period).count();
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        const double acceleration = control_acceleration_for_joint(
            blueprint, control_acceleration, active_or_ramping, joint);
        if (std::isfinite(acceleration) && acceleration > 0.0)
            ramp_duration = std::max(ramp_duration,
                std::abs(velocities[joint]) / acceleration);
    }
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        const double finish = positions[joint] + 0.5 * ramp_duration * velocities[joint];
        const double final_knot = knots.back().point.positions[joint];
        if ((velocities[joint] > 0.0 && finish > final_knot + 1e-12) ||
            (velocities[joint] < 0.0 && finish < final_knot - 1e-12))
            return true;
    }
    return false;
}

rk_result build_trajectory_segment_knots(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queue,
    const SegmentBatch &batch,
    const rk_robot_runtime_blueprint &blueprint,
    std::vector<RobotRuntime::RuntimeTrajectoryPoint> &out_added) {
    const uint64_t tag = batch.tag;
    const auto &segments = batch.segments;
    const auto base_time = queue.empty()
        ? uint64_t{0} : queue.back().point.time_from_start_ns;
    out_added.clear();
    out_added.reserve(segments.size() + 1);
    for (const auto &source : segments) {
        if (source.time_from_start_ns > static_cast<uint64_t>(INT64_MAX) - base_time ||
            source.duration_ns > static_cast<uint64_t>(INT64_MAX) - base_time -
                source.time_from_start_ns)
            return RK_ERROR_INVALID_ARGUMENT;
        RobotRuntime::RuntimeTrajectoryPoint knot{};
        knot.segment = native_segment(source, base_time);
        knot.has_segment = true;
        knot.point.time_from_start_ns = static_cast<uint64_t>(knot.segment.t0_ns);
        knot.point.joint_count = source.joint_count;
        knot.chunk_base_time_ns = base_time;
        knot.tag = tag;
        out_added.push_back(std::move(knot));
    }
    RobotRuntime::RuntimeTrajectoryPoint end{};
    const auto &last = out_added.back();
    end.point.time_from_start_ns = static_cast<uint64_t>(
        last.segment.t0_ns + last.segment.duration_ns);
    end.point.joint_count = blueprint.joint_count;
    end.point.positions.resize(end.point.joint_count);
    evaluate_knot(last, end.point.time_from_start_ns, end.point.positions.data());
    end.chunk_base_time_ns = base_time;
    end.tag = tag;
    out_added.push_back(std::move(end));
    if (knots_after_append(queue, out_added) > RK_MAX_TRAJECTORY_QUEUE_POINTS)
        return RK_ERROR_QUEUE_FULL;
    return validate_appended_path(queue, out_added, blueprint);
}

uint32_t emit_direct_joint_targets(DirectTargetView &view,
                                   const rk_robot_runtime_blueprint &blueprint,
                                   std::chrono::nanoseconds period,
                                   const rk_robot_state &current,
                                   rk_robot_command &output) {
    output.kind = RK_COMMAND_JOINT_TARGETS;
    const auto period_seconds = std::chrono::duration<double>(period).count();
    uint32_t active_count = 0;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        if (!view.active[joint]) {
            // A process master keeps turning across program barriers and drained chunks.
            // Keep its follower alive in additive coordinates instead of holding physical C.
            if (joint < RK_MAX_SERVO_JOINTS && view.gears.relations[joint].active) {
                const double planned = view.gear_additive_position[joint];
                const auto mode = static_cast<rk_joint_target_mode>(blueprint.joint_servo[joint].stiffness > 0.0
                    ? RK_TARGET_SERVO : RK_TARGET_POSITION);
                output.targets[active_count] = {joint, mode, planned, 0.0, blueprint.joints[joint].max_effort};
                output.servos[active_count] = {0.0, blueprint.joint_servo[joint].stiffness,
                    blueprint.joint_servo[joint].damping, 0.0};
                output.reference_end_position[active_count] = planned;
                output.reference_end_velocity[active_count] = 0.0;
                ++active_count;
            }
            continue;
        }
        auto target = view.targets[joint];
        const auto &compiled_joint = blueprint.joints[joint];
        if (target.mode == RK_TARGET_VELOCITY && (compiled_joint.limit_flags & RK_LIMIT_VELOCITY))
            target.target = std::clamp(target.target, -compiled_joint.max_velocity, compiled_joint.max_velocity);
        if (target.mode == RK_TARGET_VELOCITY && target.max_rate > 0.0)
            target.target = std::clamp(target.target, -target.max_rate, target.max_rate);
        const uint64_t expiry = view.velocity_expiry_ns[joint];
        // Deadlines are on the source clock, so they are checked against
        // the latest sample: the clock the host reads its deadline from.
        if (target.mode == RK_TARGET_VELOCITY && expiry != 0 &&
            current.source_timestamp_ns >= expiry) {
            // A lapsed velocity target: brake to zero within the joint's
            // acceleration limit, then hold an exact zero.
            const double acceleration = acceleration_limit(blueprint.joints[joint]);
            const double step = acceleration >= 0.0 && std::isfinite(period_seconds)
                ? acceleration * period_seconds : std::numeric_limits<double>::infinity();
            const double speed = std::max(0.0, std::abs(target.target) - step);
            target.target = std::copysign(speed, target.target);
            view.targets[joint].target = target.target;
            if (speed == 0.0) {
                view.targets[joint].target = 0.0;
                target.target = 0.0;
                view.velocity_expiry_ns[joint] = 0;
            }
            view.diagnostic_code = RK_FAULT_COMMAND_EXPIRED;
        }
        if (target.mode == RK_TARGET_POSITION) {
            if (!view.reference_initialized[joint]) {
                view.position_reference[joint] = current.position[joint];
                view.reference_initialized[joint] = true;
            }
            const double delta = target.target - view.position_reference[joint];
            double position_rate = std::numeric_limits<double>::infinity();
            if ((compiled_joint.limit_flags & RK_LIMIT_VELOCITY) != 0)
                position_rate = compiled_joint.max_velocity;
            if (target.max_rate > 0.0)
                position_rate = std::min(position_rate, target.max_rate);
            if (std::isfinite(position_rate) && std::isfinite(period_seconds)) {
                const double maximum_delta = position_rate * period_seconds;
                view.position_reference[joint] += std::clamp(
                    delta, -maximum_delta, maximum_delta);
            } else {
                view.position_reference[joint] = target.target;
            }
            target.target = view.position_reference[joint];
        }
        // Targets go out in joint order, so a servo joint (below
        // RK_MAX_SERVO_JOINTS) always lands at an index with servo terms.
        if (joint < RK_MAX_SERVO_JOINTS)
            output.servos[active_count] = view.servos[joint];
        output.targets[active_count++] = target;
    }
    output.target_count = active_count;
    return active_count;
}

rk_result apply_brake_and_gear_postprocessing(
    BrakeGearView &view,
    rk_robot_command &output,
    uint32_t &output_dirty_targets,
    uint64_t &endpoint_command_sequence,
    rk_robot_command &endpoint_output,
    uint32_t &endpoint_output_dirty_targets,
    bool device_executes,
    const rk_robot_command *&out_to_apply) {
    if ((view.servo_enabled || (view.stop_holding && !view.executes_trajectory_queue)) &&
        output.kind == RK_COMMAND_JOINT_TARGETS) {
        for (uint32_t i = 0; i < view.blueprint.brake_count; ++i) {
            const auto joint = view.blueprint.brakes[i].joint;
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
            const auto hold_mode = static_cast<rk_joint_target_mode>(view.blueprint.joint_servo[joint].stiffness > 0.0
                ? RK_TARGET_SERVO : RK_TARGET_POSITION);
            output.targets[slot] = {joint, hold_mode, view.commanded_position[joint],
                0.0, view.blueprint.joints[joint].max_effort};
            output.servos[slot] = {0.0, view.blueprint.joint_servo[joint].stiffness,
                view.blueprint.joint_servo[joint].damping, 0.0};
            output.reference_end_position[slot] = view.commanded_position[joint];
            output.reference_end_velocity[slot] = 0.0;
        }
    }
    if (!view.brakes_motion_ready && output.kind == RK_COMMAND_JOINT_TARGETS) {
        for (uint32_t i = 0; i < output.target_count; ++i) {
            auto &target = output.targets[i];
            const auto joint = target.joint;
            target.mode = view.blueprint.joint_servo[joint].stiffness > 0.0
                ? RK_TARGET_SERVO : RK_TARGET_POSITION;
            target.target = view.brake_hold_positions[joint];
            target.max_effort = view.blueprint.joints[joint].max_effort;
            view.position_reference[joint] = target.target;
            view.reference_initialized[joint] = true;
            if (i < RK_MAX_SERVO_JOINTS) {
                output.servos[i].velocity = output.servos[i].feedforward = 0.0;
                output.servos[i].stiffness = view.blueprint.joint_servo[joint].stiffness;
                output.servos[i].damping = view.blueprint.joint_servo[joint].damping;
            }
            output.reference_end_position[i] = target.target;
            output.reference_end_velocity[i] = 0.0;
        }
    }
    // The trajectory remains additive. Never overwrite its stored coefficients or references.
    if (output.kind == RK_COMMAND_JOINT_TARGETS && !view.stop_ramp_active && view.brakes_motion_ready) {
        const double age = view.owner_time_ns >= view.current.source_timestamp_ns
            ? (view.owner_time_ns - view.current.source_timestamp_ns) * 1e-9 : 0.0;
        for (uint32_t i = 0; i < output.target_count; ++i) {
            auto &target = output.targets[i];
            const unsigned joint = target.joint;
            if (joint >= view.gears.relations.size() || !view.gears.relations[joint].active) continue;
            if ((target.mode != RK_TARGET_SERVO && target.mode != RK_TARGET_POSITION) ||
                i >= RK_MAX_SERVO_JOINTS)
                return RK_ERROR_INVALID_STATE;
            const double offset = view.gears.offset(joint, view.current, age);
            const double velocity = view.gears.velocity(joint, view.current);
            view.gear_additive_position[joint] =
                output.reference_duration > 0 ? output.reference_end_position[i] : target.target;
            target.target += offset;
            output.servos[i].velocity += velocity;
            output.reference_end_position[i] += offset + velocity * output.reference_duration;
            output.reference_end_velocity[i] += velocity;
            const auto &limit = view.blueprint.joints[joint];
            if (!std::isfinite(target.target) ||
                ((limit.limit_flags & RK_LIMIT_VELOCITY) &&
                    std::abs(output.servos[i].velocity) > limit.max_velocity) ||
                (target.target < limit.lower_limit || target.target > limit.upper_limit)) {
                return RK_ERROR_LIMIT;
            }
            // Every owner tick records the measured follower residual at the sample epoch.
            rk_event_value sync{};
            sync.kind = RK_EVENT_PROCESS;
            std::strcpy(sync.command, "sync");
            const double planned = target.target - offset - (output.servos[i].velocity - velocity) * age;
            sync.argument = view.current.position[joint] -
                (planned + view.gears.offset(joint, view.current, 0.0));
            for (unsigned ch = 0; ch < view.blueprint.channel_count; ++ch)
                if (ElectronicGear::follower(view.blueprint.channels[ch].id) == static_cast<int>(joint))
                    view.record_sync_event(view.record_sync_ctx, ch, sync);
        }
    }
    output.sequence = ++endpoint_command_sequence;
    output_dirty_targets = std::max(output_dirty_targets, output.target_count);
    out_to_apply = &output;
    if (!device_executes && output.kind == RK_COMMAND_JOINT_TARGETS) {
        bool has_offset = false;
        for (uint32_t index = 0; index < output.target_count; ++index) {
            const auto &target = output.targets[index];
            if ((target.mode == RK_TARGET_POSITION || target.mode == RK_TARGET_SERVO) &&
                view.coordinate_offsets[target.joint] != 0.0) {
                has_offset = true;
                break;
            }
        }
        if (has_offset) {
            copy_robot_command_active(endpoint_output, output, endpoint_output_dirty_targets);
            endpoint_output_dirty_targets = output.target_count;
            for (uint32_t index = 0; index < endpoint_output.target_count; ++index) {
                auto &target = endpoint_output.targets[index];
                if (target.mode == RK_TARGET_POSITION || target.mode == RK_TARGET_SERVO) {
                    target.target -= view.coordinate_offsets[target.joint];
                    if (index < RK_MAX_SERVO_JOINTS && endpoint_output.reference_duration > 0.0)
                        endpoint_output.reference_end_position[index] -=
                            view.coordinate_offsets[target.joint];
                }
            }
            out_to_apply = &endpoint_output;
        }
    }
    return RK_OK;
}

} // namespace robotkit::control_detail
