#include "runtime_control_internal.hpp"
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

rk_result RobotRuntime::apply_pending_commands(uint64_t owner_time_ns) {
    using namespace control_detail;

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
    if (control_.path_clock) path_clock_tick_backup_ = control_.path_clock->checkpoint();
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
        return control_acceleration_for_joint(blueprint_, control_.control_acceleration,
            control_.trajectory_active || control_.stop_ramp_active, joint);
    };
    auto make_clock_view = [&]() -> ClockStepView {
        return ClockStepView{
            trajectory_.knots(),
            control_.trajectory_history_valid ? &control_.trajectory_history : nullptr,
            blueprint_,
            *endpoint_,
            period_,
            device_running,
            device_path_time_ns,
            brakes_motion_ready_,
            control_.clock_controlled(),
            control_.path_clock,
            control_.path_clock_rest_hold,
            control_.plan_just_submitted,
            control_.trajectory_time_ns,
            control_.trajectory_time_remainder_ns,
            control_.trajectory_rate,
            control_.device_queue_end_ns,
            control_.stop_ramp_active,
            control_.stop_ramp_time_ns,
            control_.stop_ramp_duration_ns,
            control_.stop_ramp_homing,
            control_.hold_requested,
            control_.resume_requested,
            control_.trajectory_active,
            control_.control_acceleration,
            control_.stop_path_accelerations,
        };
    };

    ClockStepOutcome clock_outcome{};
    {
        auto clock_view = make_clock_view();
        advance_reference_clock(clock_view, clock_outcome, false);
    }
    if (clock_outcome.hold_safe_triggered)
        safe_channels(owner_time_ns, RK_EVENT_HOLD_SAFE, true);
    if (clock_outcome.path_clock_failed) return RK_ERROR_LIMIT;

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
    auto has_gears = [&]() {
        if (!control_.gears.touched) return false;
        return std::any_of(control_.gears.relations.begin(), control_.gears.relations.end(),
            [](const auto &relation) { return relation.active; });
    };
    auto start_stop_ramp = [&](const double *positions, const double *velocities) {
        if (has_gears()) {
            // Queue underflow must stop from physical motion, not the additive path's rest point.
            positions = current.position;
            velocities = current.velocity;
            safe_channels(owner_time_ns, RK_EVENT_STOP_SAFE, false, true);
        }
        const auto bounds = compute_stop_ramp_bounds(trajectory_.knots(),
            control_.trajectory_time_ns, blueprint_, period_, control_.control_acceleration,
            control_.trajectory_active || control_.stop_ramp_active,
            positions, velocities, control_.stop_ramp_homing);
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
        control_.hold_requested = true;
        control_.resume_requested = false;
        if (endpoint_->executes_trajectory_queue()) return; // HOLD already dispatched; await physical clock feedback.
        control_.path_clock->request(0);
        const auto *source = &trajectory_.front();
        for (const auto &candidate : trajectory_) {
            if (candidate.point.time_from_start_ns > control_.trajectory_time_ns) break;
            source = &candidate;
        }
        double positions[RK_MAX_JOINTS]{}, velocities[RK_MAX_JOINTS]{}, accelerations[RK_MAX_JOINTS]{};
        evaluate_knot(*source, control_.trajectory_time_ns, positions, velocities, accelerations);
        bool rest = true;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
            rest &= velocities[joint] == 0 && accelerations[joint] == 0;
        if (rest) {
            control_.path_clock_rest_hold = true;
            control_.trajectory_rate = 0;
        }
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

            if ((value.kind == RK_COMMAND_STOP || value.kind == RK_COMMAND_ABORT) &&
                    control_.clock_controlled() && control_.trajectory_active && !trajectory_.empty()) {
                // A controlled process path already owns a certified rest tail.
                // Retire it only at physical rest; never substitute a joint ramp.
                safe_channels(owner_time_ns, RK_EVENT_STOP_SAFE, false, true);
                if (endpoint_->executes_trajectory_queue()) {
                    auto stop = value;
                    stop.kind = RK_COMMAND_STOP;
                    const auto applied = apply_intermediate_lifecycle(stop);
                    if (applied != RK_OK) return applied;
                    // A new queue after device STOP starts at standstill shaft
                    // counters, just like the ordinary device-stop route below.
                    // Keep Held restart ownership separate: HOLD retains its
                    // exact continuous source reference instead.
                    if (!pending_device_stop_source_) {
                        std::lock_guard queue_lock(queue_mutex_);
                        pending_device_stop_source_ = state_.source_timestamp_ns;
                    }
                }
                request_clock_stop();
                control_.path_clock_discard_at_rest = true;
                control_.resume_restore_pending = false;
                controlled_stop = true;
                safety = RK_SAFETY_READY;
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
                    start_stop_ramp(current.position, current.velocity);
                    controlled_stop = true;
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
                    controlled_stop = true;
                    safety = RK_SAFETY_READY;
                    continue;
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
                    if (abort_would_pass_final_knot(trajectory_.knots(), blueprint_, period_,
                            control_.control_acceleration,
                            control_.trajectory_active || control_.stop_ramp_active,
                            positions, velocities)) {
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
                if (!idle_rest && !control_.clock_controlled())
                    for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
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
                if (control_.clock_controlled() && !idle_rest) request_clock_stop();
                continue;
            }

            if (value.kind == RK_COMMAND_FEED_OVERRIDE) {
                // A source can complete between operator submission and this
                // owner tick. Keep its published-clock intent at certified
                // rest so the next publication receives the requested feed.
                if (!control_.clock_controlled() ||
                    (!control_.trajectory_active && !control_.idle_plan_rest) || control_.stop_ramp_active ||
                    control_.path_clock_discard_at_rest)
                    return RK_ERROR_UNSUPPORTED;
                control_.requested_feed_scale = std::min(1.0, value.feed_scale);
                if (endpoint_->executes_trajectory_queue()) {
                    const auto applied = apply_intermediate_lifecycle(value);
                    if (applied != RK_OK) return applied;
                } else if (!control_.hold_requested) {
                    control_.path_clock->request(control_.requested_feed_scale);
                }
                continue;
            }

            if (value.kind == RK_COMMAND_RESUME) {
                // Controlled path resume is a new rest-start Ruckig-on-s
                // publication. Do not revive the old acceleration-only ramp.
                if (control_.path_clock_discard_at_rest) return RK_ERROR_INVALID_STATE;
                if (control_.clock_controlled() && control_.trajectory_active) {
                    if (!control_.hold_requested || control_.trajectory_rate != 0 || trajectory_.empty() ||
                            !trajectory_.back().ends_at_rest ||
                            control_.trajectory_time_ns < trajectory_.back().point.time_from_start_ns)
                        return RK_ERROR_UNSUPPORTED;
                    // Empty geometric suffix: release process latches without
                    // restarting any of the retired source's motion.
                    trajectory_.clear();
                    control_.trajectory_active = false;
                    control_.idle_plan_rest = true;
                    control_.trajectory_time_ns = 0;
                    control_.trajectory_time_remainder_ns = 0;
                    control_.path_clock.reset();
                    control_.path_clock_width_periods = 0;
                    control_.path_clock_rest_hold = false;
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
                std::vector<RuntimeTrajectoryPoint> added;
                const auto checked = build_trajectory_segment_knots(
                    trajectory_.knots(), *queued.segments, blueprint_, added);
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

    if (control_.resume_restore_pending && brakes_motion_ready_ && control_.trajectory_active &&
            control_.clock_controlled() && !control_.hold_requested && !control_.stop_ramp_active) {
        for (uint32_t channel = 0; channel < blueprint_.channel_count; ++channel)
            if (control_.channel_has_fired[channel] &&
                    control_.channel_hold_policies[channel] == RK_EVENT_RESTORE_ON_RESUME)
                record_event(channel, control_.last_fired_values[channel], control_.active_plan_id,
                    control_.trajectory_time_ns, owner_time_ns, RK_EVENT_RESUME_RESTORE);
        control_.resume_restore_pending = false;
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

    bool stop_ramp_finished = false;
    auto emit_stop_ramp = [&](rk_robot_command &value) {
        const StopRampView ramp{
            blueprint_,
            period_,
            control_.stop_ramp_duration_ns,
            control_.stop_ramp_time_ns,
            control_.stop_ramp_homing,
            control_.stop_ramp_positions,
            control_.stop_ramp_velocities,
        };
        write_stop_ramp_targets(ramp, value, control_.stop_ramp_active, stop_ramp_finished);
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

        double end_positions[RK_MAX_TRAJECTORY_JOINTS]{};
        double end_velocities[RK_MAX_TRAJECTORY_JOINTS]{};
        double end_rate = 1.0;
        {
            auto clock_view = make_clock_view();
            const auto preview = predict_trajectory_end(
                clock_view, clock_outcome, front, end_positions, end_velocities, end_rate);
            if (preview != RK_OK) return preview;
        }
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
        const bool certified_terminal_hold = queue_exhausted && control_.clock_controlled() &&
            control_.hold_requested && trajectory_.back().ends_at_rest;
        const bool clock_discard_rest = control_.clock_controlled() && control_.path_clock_discard_at_rest &&
            control_.hold_requested && control_.trajectory_rate == 0;
        if (clock_discard_rest || ((queue_exhausted || clock_outcome.trajectory_stop_completed) &&
                                   !certified_terminal_hold)) {
            // Report the chunk and time where motion actually ended; a stop
            // can finish inside an earlier chunk than the last one queued.
            refresh_trajectory_progress();
            const bool declared_continuation = queue_exhausted &&
                !trajectory_.back().ends_at_rest &&
                trajectory_.back().plan_id != 0;
            const bool ramp_at_end = !clock_discard_rest && queue_exhausted &&
                !clock_outcome.trajectory_stop_completed && declared_continuation;
            if (ramp_at_end) {
                // The stop ran out of queued path before reaching rest. Finish
                // with a straight ramp, still within the acceleration limits,
                // instead of stopping dead. The ramp starts where the clock
                // crossed the queue end, at the speed reached there, and is
                // credited with the rest of the cycle so speed carries over.
                double velocities[RK_MAX_JOINTS]{};
                const double crossing_rate = clock_outcome.stop_crossed_queue_end
                    ? clock_outcome.stop_crossing_rate : control_.trajectory_rate;
                if (!clock_outcome.stop_crossed_queue_end) {
                    // At normal clock rate the end marker is already current.
                    // Its preceding segment supplies the executed terminal
                    // velocity: analytic for smooth plans, chord for linear.
                    estimate_terminal_segment_velocity(trajectory_.knots(),
                        control_.trajectory_history_valid ? &control_.trajectory_history : nullptr,
                        blueprint_.joint_count, clock_outcome.stop_path_velocities);
                }
                for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                    velocities[joint] = crossing_rate * clock_outcome.stop_path_velocities[joint];
                start_stop_ramp(point_positions, velocities);
                if (declared_continuation)
                    control_.diagnostic_code = RK_FAULT_TRAJECTORY_UNDERFLOW;
                control_.stop_ramp_time_ns = std::min(control_.stop_ramp_duration_ns,
                    static_cast<uint64_t>(clock_outcome.stop_after_crossing_seconds * 1'000'000'000.0));
                emit_stop_ramp(output);
            } else {
                control_.idle_plan_rest = clock_discard_rest ||
                    (queue_exhausted && !clock_outcome.trajectory_stop_completed &&
                     trajectory_.back().ends_at_rest && trajectory_.back().plan_id != 0);
                if (clock_discard_rest) {
                    if (endpoint_->executes_trajectory_queue()) {
                        rk_robot_command &stop = owner_scratch_command_;
                        reset_robot_command(stop, 0);
                        stop.kind = RK_COMMAND_STOP;
                        const auto applied = apply_intermediate_lifecycle(stop);
                        if (applied != RK_OK) return applied;
                    }
                    control_.path_clock.reset();
                    control_.path_clock_width_periods = 0;
                    control_.path_clock_rest_hold = false;
                    control_.path_clock_discard_at_rest = false;
                    control_.events.clear();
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
        emit_stop_ramp(output);
    } else {
        DirectTargetView target_view{
            control_.targets,
            control_.servos,
            control_.position_reference,
            control_.active,
            control_.reference_initialized,
            control_.velocity_expiry_ns,
            control_.gears,
            control_.gear_additive_position,
            control_.diagnostic_code,
        };
        const uint32_t active_count = emit_direct_joint_targets(
            target_view, blueprint_, period_, current, output);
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

    struct SyncEventCtx {
        RobotRuntime *self;
        uint64_t owner_time_ns;
    } sync_ctx{this, owner_time_ns};
    const bool device_executes =
        (device_plan_cycle || (stop_holding && endpoint_->executes_trajectory_queue())) &&
        output.kind == RK_COMMAND_JOINT_TARGETS;
    BrakeGearView post_view{
        blueprint_,
        current,
        control_.gears,
        control_.gear_additive_position,
        control_.position_reference,
        control_.reference_initialized,
        commanded_position_,
        brake_hold_positions_,
        coordinate_offsets_.data(),
        owner_time_ns,
        servo_enabled,
        stop_holding,
        endpoint_->executes_trajectory_queue(),
        brakes_motion_ready_,
        control_.stop_ramp_active,
        [](void *ctx, uint32_t ch, const rk_event_value &sync) {
            auto *s = static_cast<SyncEventCtx *>(ctx);
            s->self->record_event(ch, sync, s->self->control_.active_plan_id,
                s->self->control_.trajectory_time_ns, s->owner_time_ns, RK_EVENT_CONTROLLER);
        },
        &sync_ctx,
    };
    const rk_robot_command *to_apply = &output;
    const auto post_result = apply_brake_and_gear_postprocessing(
        post_view, output, owner_output_dirty_targets_, endpoint_command_sequence_,
        owner_endpoint_output_, owner_endpoint_output_dirty_targets_,
        device_executes, to_apply);
    if (post_result != RK_OK) {
        if (post_result == RK_ERROR_LIMIT) latch_fault();
        return post_result;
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
