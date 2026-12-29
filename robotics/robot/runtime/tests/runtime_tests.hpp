#pragma once

#include "robotkit_runtime.hpp"
#include "runtime_trajectory_fixtures.hpp"

#include <cassert>
#include <cstdint>
#include <initializer_list>
#include <utility>

namespace runtime_tests {

// Fixtures shared by the files of robotkit_runtime_tests, and the tests its main() runs.
// The tests use assert for setup calls; keep them active in Release builds.

class EchoEndpoint final : public robotkit::RobotEndpoint {
public:
    explicit EchoEndpoint(uint32_t joint_count, bool queue_support = true)
        : joint_count_(joint_count), queue_support_(queue_support) {}

    bool supports_trajectory_queue() const noexcept override { return queue_support_; }
    bool interpolates_position_reference() const noexcept override { return interpolating; }
    bool interpolating = false;

    rk_result apply(const rk_robot_command &command) override {
        ++apply_count;
        last_command = command;
        if (command.kind == RK_COMMAND_STOP || command.kind == RK_COMMAND_EMERGENCY_STOP ||
            command.kind == RK_COMMAND_RESET_SAFETY) {
            if (command.kind == RK_COMMAND_EMERGENCY_STOP)
                stopped_ = true;
            else
                stopped_ = false;
            return RK_OK;
        }
        if (stopped_)
            return RK_ERROR_SAFETY_STOPPED;
        for (uint32_t index = 0; index < command.target_count; ++index) {
            const auto &target = command.targets[index];
            if (target.mode == RK_TARGET_POSITION)
                position_[target.joint] = target.target;
        }
        return RK_OK;
    }

    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = timestamp_ns;
        // Backend-reported modes must not clear runtime-owned safety state.
        state.mode = RK_ROBOT_MODE_IDLE;
        state.safety = RK_SAFETY_READY;
        state.joint_count = joint_count_;
        for (uint32_t index = 0; index < joint_count_; ++index)
            state.position[index] = position_[index];
        return RK_OK;
    }

    uint32_t apply_count = 0;
    rk_robot_command last_command{};

private:
    uint32_t joint_count_ = 0;
    bool queue_support_ = true;
    double position_[RK_MAX_JOINTS]{};
    bool stopped_ = false;
};

inline rk_robot_command velocity_batch(uint64_t sequence,
                                std::initializer_list<std::pair<uint32_t, double>> targets) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = RK_COMMAND_JOINT_TARGETS;
    for (const auto &[joint, velocity] : targets)
        value.targets[value.target_count++] = {joint, RK_TARGET_VELOCITY, velocity, 0.0, 0.0};
    return value;
}

inline rk_robot_command lifecycle_command(uint64_t sequence, rk_command_kind kind) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = kind;
    return value;
}

inline rk_robot_state apply_cycle(robotkit::RobotRuntime &runtime, uint64_t &timestamp) {
    assert(runtime.apply_pending_commands() == RK_OK);
    assert(runtime.publish_sample(timestamp += 100'000'000) == RK_OK);
    rk_robot_state state{};
    assert(runtime.snapshot(state) == RK_OK);
    return state;
}

inline rk_robot_command trajectory_command(uint64_t sequence) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = RK_COMMAND_TRAJECTORY_SEGMENTS;
    return value;
}

inline rk_robot_command segment_command(uint64_t sequence) {
    auto value = trajectory_command(sequence);
    value.kind = RK_COMMAND_TRAJECTORY_SEGMENTS;
    return value;
}

inline robotkit::SegmentBatch linear_segment_chunk(double start, double slope,
                                                  uint64_t duration_ns, uint64_t tag = 0) {
    robotkit::SegmentBatch chunk{};
    chunk.segments.resize(1);
    chunk.tag = tag;
    auto &segment = chunk.segments[0];
    segment.time_from_start_ns = 0;
    segment.duration_ns = duration_ns;
    segment.degree = 1;
    segment.joint_count = 2;
    segment.coefficients[0].value[0] = start;
    segment.coefficients[0].value[1] = slope;
    segment.coefficients[1].value[0] = -start;
    segment.coefficients[1].value[1] = -slope;
    return chunk;
}

inline robotkit::SegmentBatch trajectory_batch(
    std::initializer_list<std::pair<uint64_t, double>> points, uint64_t tag = 0) {
    robotkit::SegmentBatch value{};
    value.tag = tag;
    auto previous = points.begin();
    assert(previous != points.end());
    for (auto next = previous + 1; next != points.end(); ++next, ++previous) {
        auto &segment = value.segments.emplace_back();
        segment.time_from_start_ns = previous->first;
        segment.duration_ns = next->first - previous->first;
        segment.degree = 1;
        segment.joint_count = 2;
        const double slope = (next->second - previous->second) /
            (static_cast<double>(segment.duration_ns) * 1e-9);
        segment.coefficients[0].value[0] = previous->second;
        segment.coefficients[0].value[1] = slope;
        segment.coefficients[1].value[0] = -previous->second;
        segment.coefficients[1].value[1] = -slope;
    }
    return value;
}

inline robotkit::SegmentBatch segments_from_native(mk_trajectory_handle trajectory) {
    robotkit::SegmentBatch chunk{};
    uint32_t count = 0;
    assert(mk_trajectory_segment_count(trajectory, &count) == MK_OK);
    assert(count > 0 && count <= RK_MAX_TRAJECTORY_QUEUE_POINTS);
    for (uint32_t index = 0; index < count; ++index) {
        mk_segment source{};
        source.struct_size = sizeof(source);
        assert(mk_trajectory_get_segment(trajectory, index, &source) == MK_OK);
        auto &target = chunk.segments.emplace_back();
        target.time_from_start_ns = static_cast<uint64_t>(source.t0_ns);
        target.duration_ns = static_cast<uint64_t>(source.duration_ns);
        target.degree = source.degree;
        target.joint_count = source.joint_count;
        for (uint32_t joint = 0; joint < source.joint_count; ++joint)
            for (uint32_t degree = 0; degree <= source.degree; ++degree)
                target.coefficients[joint].value[degree] =
                    source.coefficients[joint].value[degree];
    }
    return chunk;
}

// runtime.cpp: commands, limits, trajectory queues and endpoint faults.
void process_channel_reads_are_typed();
void unsupported_trajectory_queue_is_rejected(const rk_robot_runtime_blueprint &blueprint);
void drive_reference_timing_is_per_coupled_group(const rk_robot_runtime_blueprint &blueprint);
void process_fault_is_confined_to_its_runtime(const rk_robot_runtime_blueprint &blueprint);
void timestamped_trajectory_interpolates_and_reports_progress(
    const rk_robot_runtime_blueprint &blueprint);
void faulted_batch_skips_commands_before_reset(
    const rk_robot_runtime_blueprint &blueprint);
void invalid_trajectory_chunk_is_atomic(
    const rk_robot_runtime_blueprint &blueprint);
void trajectory_chunk_speed_is_limited(const rk_robot_runtime_blueprint &blueprint);
void trajectory_queue_is_bounded(const rk_robot_runtime_blueprint &blueprint);
void mixed_queue_depth_counts_knots(const rk_robot_runtime_blueprint &blueprint);
void overacceleration_segment_is_rejected(const rk_robot_runtime_blueprint &blueprint);
void segment_junction_jump_is_rejected(const rk_robot_runtime_blueprint &blueprint);
void same_cycle_target_batches_merge_per_joint(const rk_robot_runtime_blueprint &blueprint);
void partial_targets_and_ordered_trajectory_commands(
    const rk_robot_runtime_blueprint &blueprint);
void follower_with_two_leaders_takes_their_summed_limits(const rk_robot_runtime_blueprint &source);
void presampled_publication_does_not_sample_again(const rk_robot_runtime_blueprint &blueprint);
void single_precision_reading_at_a_limit_is_not_a_fault(const rk_robot_runtime_blueprint &blueprint);
void double_position_roundoff_does_not_hide_limit_motion(const rk_robot_runtime_blueprint &source);
void stated_zero_speed_stops_position_commands(const rk_robot_runtime_blueprint &source);
void quantized_motor_seams_keep_the_c2_bound(const rk_robot_runtime_blueprint &source);
void quantized_terminal_acceleration_is_bounded(const rk_robot_runtime_blueprint &source);

// runtime_plans.cpp: plan submission, replacement and events.
void stated_drive_jerk_controls_admission(const rk_robot_runtime_blueprint &source);
void plan_submission_checks_and_replacement(const rk_robot_runtime_blueprint &source);
void device_queue_endpoint_does_not_receive_sampled_targets(
    const rk_robot_runtime_blueprint &blueprint);
void device_preparation_does_not_block_operator_dispatch(const rk_robot_runtime_blueprint &source);
void plan_events_follow_path_clock(const rk_robot_runtime_blueprint &source);
void completed_plan_rest_preserves_hold_process_latches(const rk_robot_runtime_blueprint &source);
void plan_event_records_report_overflow(const rk_robot_runtime_blueprint &source);
void queued_source_revision_can_replace_before_its_playhead(
    const rk_robot_runtime_blueprint &blueprint);
void accepted_plan_keeps_committed_region_identical(
    const rk_robot_runtime_blueprint &source);
void moving_degree_one_plan_cannot_retarget(const rk_robot_runtime_blueprint &blueprint);
void initial_coupled_anchor_preserves_feedback(const rk_robot_runtime_blueprint &source);
void idle_plan_uses_commanded_anchor_and_following_error(
    const rk_robot_runtime_blueprint &source);
void initial_device_origin_is_held_once_and_reset(const rk_robot_runtime_blueprint &blueprint);
void submitted_start_tolerances_control_acceptance(
    const rk_robot_runtime_blueprint &blueprint);
void degree_one_append_checks_chord_velocity(const rk_robot_runtime_blueprint &blueprint);
void ruckig_segments_match_motionkit_evaluation(
    const rk_robot_runtime_blueprint &blueprint);
void declared_plan_completion_and_underflow(const rk_robot_runtime_blueprint &source);
void plan_start_ignores_chunking(const rk_robot_runtime_blueprint &blueprint);
void queued_exact_stop_anchors_at_rest(const rk_robot_runtime_blueprint &blueprint);
void discarded_tick_restores_trajectory(const rk_robot_runtime_blueprint &blueprint);
void queued_coordinate_calibration_translates_device_plan(const rk_robot_runtime_blueprint &blueprint);

// runtime_stops.cpp: stops, holds and braking.
void normal_stop_decelerates_active_trajectory(const rk_robot_runtime_blueprint &blueprint);
void trajectory_stop_follows_path_and_reports_tag(
    const rk_robot_runtime_blueprint &blueprint);
void trajectory_chunk_extends_running_stop(
    const rk_robot_runtime_blueprint &blueprint);
void trajectory_stop_counts_trajectory_braking(
    const rk_robot_runtime_blueprint &blueprint);
void stop_beyond_queued_path_ramps_within_limits(
    const rk_robot_runtime_blueprint &blueprint);
void stop_ramp_stays_within_travel(const rk_robot_runtime_blueprint &blueprint);
void published_clock_hold_and_override(const rk_robot_runtime_blueprint &source);
void stop_braking_uses_segment_degree(const rk_robot_runtime_blueprint &blueprint);
void ruckig_segment_stop_uses_analytic_braking(
    const rk_robot_runtime_blueprint &blueprint);
void hold_with_compiled_follower(const rk_robot_runtime_blueprint &source);
void native_hold_resume_and_abort(const rk_robot_runtime_blueprint &source);
void smooth_path_hold_respects_acceleration(const rk_robot_runtime_blueprint &source);
void plan_end_braking_stays_on_path(const rk_robot_runtime_blueprint &source);
void plan_end_does_not_restore_earlier_targets(const rk_robot_runtime_blueprint &blueprint);
void expired_velocity_targets_brake_within_limits(const rk_robot_runtime_blueprint &blueprint);
void trajectory_drive_endpoints_join_through_hold_resume_and_stop(
        const rk_robot_runtime_blueprint &blueprint);
void trajectory_drive_endpoints_join_at_queue_exhaustion(
        const rk_robot_runtime_blueprint &blueprint);

} // namespace runtime_tests
