#include "runtime_tests.hpp"
#include "../src/process_channels.hpp"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <thread>

namespace runtime_tests {

void process_channel_reads_are_typed() {
    const robotkit::ProcessChannelReader reader([](const char *channel, rk_event_value &value) {
        if (std::strcmp(channel, "missing") == 0) return RK_ERROR_INVALID_ARGUMENT;
        value.kind = std::strcmp(channel, "coil") == 0 ? RK_EVENT_DIGITAL : RK_EVENT_ANALOG;
        value.digital = 1;
        value.analog = std::strcmp(channel, "invalid") == 0 ? std::nan("") : 3000.0;
        return RK_OK;
    });
    const auto coil = reader.digital("coil");
    assert(!coil.fault && coil.value);
    const auto speed = reader.analog("speed");
    assert(!speed.fault && speed.value == 3000.0);
    const auto missing = reader.digital("missing");
    assert(missing.fault && missing.fault->reason == robotkit::ProcessChannelFault::Reason::Missing &&
           missing.fault->channel == "missing" && missing.fault->source_result == RK_ERROR_INVALID_ARGUMENT &&
           missing.fault->code() == RK_FAULT_PROCESS_CHANNEL_MISSING);
    const auto wrong = reader.analog("coil");
    assert(wrong.fault && wrong.fault->reason == robotkit::ProcessChannelFault::Reason::Type &&
           wrong.fault->code() == RK_FAULT_PROCESS_CHANNEL_TYPE);
    const auto invalid = reader.analog("invalid");
    assert(invalid.fault && invalid.fault->reason == robotkit::ProcessChannelFault::Reason::Value &&
           invalid.fault->code() == RK_FAULT_PROCESS_CHANNEL_VALUE);
}

namespace {

class FaultEndpoint final : public robotkit::RobotEndpoint {
public:
    bool fail_apply = false;
    bool fail_sample = false;
    int discard_count = 0;
    int emergency_stop_count = 0;
    int sample_count = 0;

    rk_result apply(const rk_robot_command &command) override {
        if (command.kind == RK_COMMAND_EMERGENCY_STOP)
            ++emergency_stop_count;
        return fail_apply ? RK_ERROR_BACKEND : RK_OK;
    }

    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        ++sample_count;
        if (fail_sample)
            return RK_ERROR_STALE_STATE;
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = timestamp_ns;
        state.received_timestamp_ns = timestamp_ns;
        state.joint_count = 2;
        return RK_OK;
    }

    void discard_pending() noexcept override { ++discard_count; }
};

class HomingStopEndpoint final : public robotkit::RobotEndpoint {
public:
    double velocity = 0.0;
    double positions[2] = {0.25, -0.25};
    double leader_rebase_delta = 0.0;
    rk_result rebase_counters(const uint32_t *joints, const double *deltas, uint32_t count) override {
        for (uint32_t i = 0; i < count; ++i) positions[joints[i]] -= deltas[i];
        positions[0] += leader_rebase_delta;
        return RK_OK;
    }
    bool executes_trajectory_queue() const noexcept override { return true; }
    rk_result apply(const rk_robot_command &) override { return RK_OK; }
    rk_result device_homing_control(const rk_device_homing_control &) override { return RK_OK; }
    rk_result device_homing_status(uint64_t) const override { return RK_OK; }
    rk_result sample(uint64_t timestamp, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.joint_count = 2;
        state.source_timestamp_ns = state.received_timestamp_ns = timestamp;
        state.position[0] = positions[0]; state.position[1] = positions[1];
        state.velocity[0] = velocity;
        state.trajectory_active = 0; state.trajectory_queue_depth = 0;
        state.session_state = RK_SESSION_IDLE;
        return RK_OK;
    }
};

class StaleSampleEndpoint final : public robotkit::RobotEndpoint {
public:
    rk_result sample(uint64_t, rk_robot_state &state) override {
        if (++sample_count > 1)
            return RK_ERROR_STALE_STATE;
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = 42;
        state.joint_count = 2;
        return RK_OK;
    }

    rk_result apply(const rk_robot_command &command) override {
        if (command.kind == RK_COMMAND_EMERGENCY_STOP)
            emergency_stop_received = true;
        return RK_OK;
    }

    bool emergency_stop_received = false;
    uint32_t sample_count = 0;
};

class OutOfLimitEndpoint final : public robotkit::RobotEndpoint {
public:
    rk_result apply(const rk_robot_command &command) override {
        if (command.kind == RK_COMMAND_EMERGENCY_STOP)
            emergency_stop_received = true;
        return RK_OK;
    }

    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = timestamp_ns;
        state.joint_count = 2;
        state.position[0] = 1.5;
        return RK_OK;
    }

    bool emergency_stop_received = false;
};

class WrongSensorLayoutEndpoint final : public robotkit::RobotEndpoint {
public:
    rk_result apply(const rk_robot_command &command) override {
        if (command.kind == RK_COMMAND_EMERGENCY_STOP)
            emergency_stop_received = true;
        return RK_OK;
    }

    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = timestamp_ns;
        state.joint_count = 2;
        state.sensor_count = 1;
        state.sensors[0].sequence = 1;
        state.sensors[0].value_count = 1;
        RK_SENSOR_VALUE(state, 0, 0) = 1.0;
        return RK_OK;
    }

    bool emergency_stop_received = false;
};

/**
 * Runs the worker until it publishes a sample it had not published before, then stops it. The worker applies the queued
 * commands before it samples, and a tick that rejects them publishes nothing, so by then they have been handled.
 */
void run_until_next_sample(robotkit::RobotRuntime &runtime) {
    rk_robot_state state{};
    assert(runtime.snapshot(state) == RK_OK);
    const auto previous = state.sequence;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    assert(runtime.start() == RK_OK);
    while (state.sequence <= previous) {
        assert(std::chrono::steady_clock::now() < deadline && "RobotRuntime worker did not publish a sample");
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
        assert(runtime.snapshot(state) == RK_OK);
    }
    assert(runtime.stop() == RK_OK);
}

} // namespace

void unsupported_trajectory_queue_is_rejected(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count, false);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint);
    auto &runtime = *runtime_owner;
    assert(!runtime.supports_trajectory_queue());
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.1}})) == RK_ERROR_UNSUPPORTED);
    assert(runtime.apply_pending_commands() == RK_OK);
    rk_robot_state state{};
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.trajectory_queue_depth == 0);
    assert(state.trajectory_active == 0);
    assert(state.safety == RK_SAFETY_READY);
    assert(endpoint->apply_count == 0);
}

void drive_reference_timing_is_per_coupled_group(const rk_robot_runtime_blueprint &blueprint) {
    for (bool coupled : {false, true}) for (bool interpolating : {false, true}) {
        // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
        auto mixed_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        auto &mixed = *mixed_storage;
        mixed.joint_servo[0] = {200.0, 10.0, 0.0};
        if (coupled) {
            mixed.coupling_count = 1;
            mixed.couplings[0] = {0, 1, -1.0, 0.0};
        }
        assert(rk_robot_runtime_blueprint_validate(&mixed) == RK_OK);
        auto endpoint = std::make_shared<EchoEndpoint>(mixed.joint_count);
        endpoint->interpolating = interpolating;
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(mixed, endpoint, std::chrono::milliseconds(50));
        auto &runtime = *runtime_owner;
        uint64_t timestamp = 0;
        assert(runtime.submit_segments(trajectory_command(1),
            trajectory_batch({{0, 0.0}, {100'000'000, 0.5}, {200'000'000, 1.0}})) == RK_OK);
        apply_cycle(runtime, timestamp);
        rk_robot_snapshot state{};
        state.struct_size = sizeof(state);
        assert(runtime.snapshot_full(state) == RK_OK);
        const auto &command = endpoint->last_command;
        assert(command.reference_duration > 0.0);
        assert(state.setpoint_position[0] == command.reference_end_position[0]);
        assert(state.setpoint_position[1] == (coupled || interpolating ? command.reference_end_position[1] : command.targets[1].target));
        assert(command.targets[1].target != command.reference_end_position[1]);
    }
}

void process_fault_is_confined_to_its_runtime(const rk_robot_runtime_blueprint &blueprint) {
    auto first_endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto second_endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto first_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, first_endpoint, std::chrono::milliseconds(10));
    auto &first = *first_owner;
    auto second_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, second_endpoint, std::chrono::milliseconds(10));
    auto &second = *second_owner;
    first.fail_tick(RK_FAULT_PROCESS_CHANNEL_TYPE);
    rk_robot_snapshot failed{};
    failed.struct_size = sizeof(failed);
    assert(first.snapshot_full(failed) == RK_OK);
    assert(failed.safety == RK_SAFETY_FAULT && failed.fault_code == RK_FAULT_PROCESS_CHANNEL_TYPE);
    uint64_t timestamp = 0;
    assert(second.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.5}, {200'000'000, 1.0}})) == RK_OK);
    apply_cycle(second, timestamp);
    const auto healthy = apply_cycle(second, timestamp);
    assert(healthy.safety == RK_SAFETY_READY && healthy.position[0] > 0.0);
}

void timestamped_trajectory_interpolates_and_reports_progress(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(50));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.5},
                          {200'000'000, 1.0}})) == RK_OK);

    auto state = apply_cycle(runtime, timestamp);
    assert(state.position[0] == 0.0);
    assert(state.trajectory_active == 1 && state.trajectory_queue_depth == 2);
    assert(state.trajectory_time_ns == 0 && state.trajectory_duration_ns == 200'000'000);

    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.25) < 1e-9);
    assert(state.trajectory_active == 1 && state.trajectory_time_ns == 50'000'000);

    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.5) < 1e-9);
    assert(state.trajectory_queue_depth == 1 && state.trajectory_time_ns == 100'000'000);

    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.75) < 1e-6);
    assert(state.trajectory_queue_depth == 1 && state.trajectory_time_ns == 150'000'000);

    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 1.0) < 1e-9);
    assert(state.trajectory_active == 0 && state.trajectory_queue_depth == 0);
    assert(state.trajectory_time_ns == 0 && state.trajectory_duration_ns == 0);
}

void faulted_batch_skips_commands_before_reset(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(50));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;

    auto invalid = velocity_batch(1, {{0, 0.2}});
    invalid.targets[0].mode = RK_TARGET_POSITION;
    invalid.targets[0].target = 2.0;
    assert(runtime.submit(invalid) == RK_OK);
    assert(runtime.apply_pending_commands() == RK_ERROR_LIMIT);

    assert(runtime.submit(velocity_batch(2, {{1, -0.7}})) == RK_OK);
    assert(runtime.submit(lifecycle_command(3, RK_COMMAND_RESET_SAFETY)) == RK_OK);
    assert(runtime.submit(velocity_batch(4, {{0, 0.25}})) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.safety == RK_SAFETY_READY);
    assert(state.velocity[0] == 0.25);
    assert(state.velocity[1] == 0.0);
}

void invalid_trajectory_chunk_is_atomic(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(50));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.2}})) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.trajectory_active == 1 && state.trajectory_queue_depth == 1);

    auto invalid = trajectory_batch({{0, 0.2}, {100'000'000, 2.0}});
    assert(runtime.submit_segments(trajectory_command(2), invalid) == RK_OK);
    assert(runtime.apply_pending_commands() == RK_ERROR_LIMIT);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
    assert(state.trajectory_active == 0 && state.trajectory_queue_depth == 0);
}

void trajectory_chunk_speed_is_limited(const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints)
        joint.max_velocity = (joint.limit_flags |= RK_LIMIT_VELOCITY, 1.0);

    {
        // 0.1 m in 100 ms is 1 m/s: exactly at the limit.
        auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(50));
        auto &runtime = *runtime_owner;
        uint64_t timestamp = 0;
        assert(runtime.submit_segments(trajectory_command(1),
            trajectory_batch({{0, 0.0}, {100'000'000, 0.1}})) == RK_OK);
        auto state = apply_cycle(runtime, timestamp);
        assert(state.safety == RK_SAFETY_READY && state.trajectory_active == 1);

        // Continuing from where the queue ends is accepted; jumping away is not.
        assert(runtime.submit_segments(trajectory_command(2),
            trajectory_batch({{0, 0.1}, {100'000'000, 0.2}})) == RK_OK);
        state = apply_cycle(runtime, timestamp);
        assert(state.safety == RK_SAFETY_READY && state.trajectory_queue_depth > 0);
        assert(runtime.submit_segments(trajectory_command(3),
            trajectory_batch({{0, 0.5}, {100'000'000, 0.5}})) == RK_OK);
        assert(runtime.apply_pending_commands() == RK_ERROR_LIMIT);
        assert(runtime.snapshot(state) == RK_OK);
        assert(state.safety == RK_SAFETY_FAULT);
        assert(state.trajectory_active == 0 && state.trajectory_queue_depth == 0);
    }

    {
        // 0.2 m in 100 ms is 2 m/s: twice the limit.
        auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(50));
        auto &runtime = *runtime_owner;
        assert(runtime.submit_segments(trajectory_command(1),
            trajectory_batch({{0, 0.0}, {100'000'000, 0.2}})) == RK_OK);
        assert(runtime.apply_pending_commands() == RK_ERROR_LIMIT);
        rk_robot_state state{};
        state.struct_size = sizeof(state);
        assert(runtime.snapshot(state) == RK_OK);
        assert(state.safety == RK_SAFETY_FAULT && state.trajectory_queue_depth == 0);
    }
}

void trajectory_queue_is_bounded(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(50));
    auto &runtime = *runtime_owner;
    constexpr uint32_t batch_size = 128;
    robotkit::SegmentBatch full{};
    for (uint32_t index = 0; index < batch_size; ++index) {
        auto &segment = full.segments.emplace_back();
        segment.time_from_start_ns = static_cast<uint64_t>(index) * 1'000'000;
        segment.duration_ns = 1'000'000;
        segment.degree = 1;
        segment.joint_count = 2;
    }
    const uint32_t chunks = RK_MAX_TRAJECTORY_QUEUE_POINTS / batch_size;
    uint64_t sequence = 1;
    for (uint32_t index = 0; index < chunks; ++index)
        assert(runtime.submit_segments(trajectory_command(sequence++), full) == RK_OK);
    // Pending mailbox chunks count towards the bound before the owner runs.
    assert(runtime.submit_segments(trajectory_command(sequence++), full) == RK_ERROR_QUEUE_FULL);
    assert(runtime.apply_pending_commands() == RK_OK);
    rk_robot_state state{};
    state.struct_size = sizeof(state);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.trajectory_queue_depth <= RK_MAX_TRAJECTORY_QUEUE_POINTS);
    // Once queued, the published depth keeps the bound.
    assert(runtime.submit_segments(trajectory_command(sequence++), full) == RK_ERROR_QUEUE_FULL);
}

void mixed_queue_depth_counts_knots(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.1}})) == RK_OK);
    assert(runtime.submit_segments(segment_command(2),
        linear_segment_chunk(0.1, 1.0, 100'000'000)) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.trajectory_queue_depth == 2);
    state = apply_cycle(runtime, timestamp);
    assert(state.trajectory_queue_depth == 1);
}

void overacceleration_segment_is_rejected(const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints) joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    auto chunk = linear_segment_chunk(0.0, 0.0, 100'000'000);
    chunk.segments[0].degree = 2;
    chunk.segments[0].coefficients[0].value[2] = 1.0;
    chunk.segments[0].coefficients[1].value[2] = -1.0;
    assert(runtime.submit_segments(segment_command(1), chunk) == RK_OK);
    assert(runtime.apply_pending_commands() == RK_ERROR_LIMIT);
    rk_robot_state state{};
    state.struct_size = sizeof(state);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
}

void segment_junction_jump_is_rejected(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    assert(runtime.submit_segments(segment_command(1),
        linear_segment_chunk(0.0, 1.0, 100'000'000)) == RK_OK);
    assert(runtime.apply_pending_commands() == RK_OK);
    assert(runtime.submit_segments(segment_command(2),
        linear_segment_chunk(0.3, 1.0, 100'000'000)) == RK_OK);
    assert(runtime.apply_pending_commands() == RK_ERROR_LIMIT);
}

void same_cycle_target_batches_merge_per_joint(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;

    // Separate batches for different joints in one cycle both apply, like a
    // drive and an arm commanded independently.
    assert(runtime.submit(velocity_batch(1, {{0, 0.2}})) == RK_OK);
    assert(runtime.submit(velocity_batch(2, {{1, -0.3}})) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.velocity[0] == 0.2 && state.velocity[1] == -0.3);

    // For a joint both batches set, the newer target wins; a joint neither
    // batch names keeps its target.
    assert(runtime.submit(velocity_batch(3, {{0, 0.5}})) == RK_OK);
    assert(runtime.submit(velocity_batch(4, {{0, 0.1}})) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.velocity[0] == 0.1 && state.velocity[1] == -0.3);

    // A newest stop wins alone: the earlier target in the cycle never runs.
    assert(runtime.submit(velocity_batch(5, {{1, 0.4}})) == RK_OK);
    assert(runtime.submit(lifecycle_command(6, RK_COMMAND_STOP)) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.velocity[0] == 0.0 && state.velocity[1] == 0.0);

    // Only batches newer than the latest stop merge.
    assert(runtime.submit(velocity_batch(7, {{0, 0.3}, {1, 0.3}})) == RK_OK);
    assert(runtime.submit(lifecycle_command(8, RK_COMMAND_STOP)) == RK_OK);
    assert(runtime.submit(velocity_batch(9, {{0, 0.2}})) == RK_OK);
    assert(runtime.submit(velocity_batch(10, {{1, 0.25}})) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.velocity[0] == 0.2 && state.velocity[1] == 0.25);

    // An emergency stop anywhere in the cycle wins over every batch.
    assert(runtime.submit(velocity_batch(11, {{0, 0.4}})) == RK_OK);
    assert(runtime.submit(lifecycle_command(12, RK_COMMAND_EMERGENCY_STOP)) == RK_OK);
    assert(runtime.submit(velocity_batch(13, {{1, 0.4}})) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.safety == RK_SAFETY_EMERGENCY_STOP);
    assert(state.velocity[0] == 0.0 && state.velocity[1] == 0.0);
}

void partial_targets_and_ordered_trajectory_commands(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(50));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;

    // Partial target batches retain joints that the newer batch does not
    // name, including across owner cycles.
    assert(runtime.submit(velocity_batch(1, {{0, 0.2}, {1, -0.3}})) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.velocity[0] == 0.2 && state.velocity[1] == -0.3);
    assert(runtime.submit(velocity_batch(2, {{0, 0.4}})) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.velocity[0] == 0.4 && state.velocity[1] == -0.3);

    // Updating another joint must not reset an in-progress position
    // reference or silently drop its rate-limited motion.
    auto position_endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto position_runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, position_endpoint,
                                            std::chrono::milliseconds(50));
    auto &position_runtime = *position_runtime_owner;
    auto position = velocity_batch(1, {{1, 0.2}});
    position.targets[0] = {0, RK_TARGET_POSITION, 0.8, 1.0, 0.0};
    assert(position_runtime.submit(position) == RK_OK);
    uint64_t position_timestamp = 0;
    state = apply_cycle(position_runtime, position_timestamp);
    assert(std::abs(state.position[0] - 0.05) < 1e-9);
    assert(position_runtime.submit(velocity_batch(2, {{1, 0.3}})) == RK_OK);
    state = apply_cycle(position_runtime, position_timestamp);
    assert(std::abs(state.position[0] - 0.1) < 1e-9);

    // Multiple chunks in one mailbox drain append in sequence order instead
    // of the newest chunk replacing the earlier one.
    assert(runtime.submit_segments(trajectory_command(3),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.2}})) == RK_OK);
    assert(runtime.submit_segments(trajectory_command(4),
        trajectory_batch({{0, 0.2}, {100'000'000, 0.4}})) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.trajectory_active == 1 && state.trajectory_queue_depth == 2);
    assert(state.trajectory_duration_ns == 200'000'000);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.1) < 1e-9);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.2) < 1e-9);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.3) < 1e-9);

    // A stop followed by a replacement chunk clears the old queue before the
    // new motion is accepted; the final owner output is the new trajectory.
    assert(runtime.submit(lifecycle_command(5, RK_COMMAND_STOP)) == RK_OK);
    assert(runtime.submit_segments(trajectory_command(6),
        trajectory_batch({{0, 0.1}, {100'000'000, 0.3}})) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(state.trajectory_active == 1 && state.trajectory_queue_depth == 1);
    assert(std::abs(state.position[0] - 0.1) < 1e-9);
    assert(state.mode == RK_ROBOT_MODE_TRACKING);

    // Reset and a chunk in one owner cycle are also sequential. The reset is
    // delivered to the endpoint before the generated trajectory setpoint.
    auto reset_endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto reset_runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, reset_endpoint,
                                         std::chrono::milliseconds(50));
    auto &reset_runtime = *reset_runtime_owner;
    assert(reset_runtime.submit(lifecycle_command(1, RK_COMMAND_EMERGENCY_STOP)) == RK_OK);
    state = apply_cycle(reset_runtime, timestamp);
    assert(state.safety == RK_SAFETY_EMERGENCY_STOP);
    assert(reset_runtime.submit(lifecycle_command(2, RK_COMMAND_RESET_SAFETY)) == RK_OK);
    assert(reset_runtime.submit_segments(trajectory_command(3),
        trajectory_batch({{0, 0.0}, {100'000'000, 0.25}})) == RK_OK);
    state = apply_cycle(reset_runtime, timestamp);
    assert(state.safety == RK_SAFETY_READY);
    assert(state.trajectory_active == 1 && state.trajectory_queue_depth == 1);
}

void follower_with_two_leaders_takes_their_summed_limits(const rk_robot_runtime_blueprint &source) {
    // A CoreXY motor follows both axes: with no limit of its own it moves as fast as the two together turn it.
    auto blueprint = source;
    blueprint.joint_count = 3;
    blueprint.link_count = std::max(blueprint.link_count, 4u);
    blueprint.links[3] = blueprint.links[2];
    blueprint.joints[2] = blueprint.joints[1];
    blueprint.joints[2].joint = 2;
    blueprint.joints[2].parent_link = 2;
    blueprint.joints[2].child_link = 3;
    for (uint32_t joint = 0; joint < 2; ++joint) {
        blueprint.joints[joint].max_acceleration = (blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION, 1.0 + joint);
        blueprint.joints[joint].max_velocity = (blueprint.joints[joint].limit_flags |= RK_LIMIT_VELOCITY, 1.0 + joint);
    }
    blueprint.joints[2].max_acceleration = (blueprint.joints[2].limit_flags |= RK_LIMIT_ACCELERATION, 8.0);
    blueprint.joints[2].max_velocity = (blueprint.joints[2].limit_flags |= RK_LIMIT_VELOCITY, 8.0);
    blueprint.coupling_count = 2;
    blueprint.couplings[0] = {0, 2, 2.0, 0.0};
    blueprint.couplings[1] = {1, 2, -3.0, 0.0};
    auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    assert(std::abs(runtime.blueprint().joints[2].max_velocity - (2.0 * 1.0 + 3.0 * 2.0)) < 1e-12);
    assert(std::abs(runtime.blueprint().joints[2].max_acceleration - (2.0 * 1.0 + 3.0 * 2.0)) < 1e-12);
}

void presampled_publication_does_not_sample_again(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<FaultEndpoint>();
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint);
    auto &runtime = *runtime_owner;
    rk_robot_state sampled{};
    assert(endpoint->sample(100, sampled) == RK_OK);
    assert(runtime.publish_presampled(100, sampled) == RK_OK);
    assert(endpoint->sample_count == 1);
}

namespace {

// Reports joint 0 at its upper limit as a 32-bit float would carry it.
class SinglePrecisionEndpoint final : public robotkit::RobotEndpoint {
public:
    explicit SinglePrecisionEndpoint(double limit, bool declares) : limit_(limit), declares_(declares) {}
    rk_result apply(const rk_robot_command &) override { return RK_OK; }
    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = timestamp_ns;
        state.joint_count = 2;
        state.position[0] = static_cast<double>(static_cast<float>(limit_));
        return RK_OK;
    }
    double observed_position_precision() const noexcept override {
        return declares_ ? std::numeric_limits<float>::epsilon() : 0.0;
    }
private:
    double limit_;
    bool declares_;
};

} // namespace

void single_precision_reading_at_a_limit_is_not_a_fault(const rk_robot_runtime_blueprint &blueprint) {
    // 1.2 as a float is 1.2000000477: past the limit unless the endpoint's precision is allowed for.
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    limited.joints[0].upper_limit = 1.2;
    for (bool declares : {true, false}) {
        auto endpoint = std::make_shared<SinglePrecisionEndpoint>(1.2, declares);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
        auto &runtime = *runtime_owner;
        const auto result = runtime.publish_sample(10'000'000);
        assert(declares ? result == RK_OK : result == RK_ERROR_LIMIT);
    }
}

void double_position_roundoff_does_not_hide_limit_motion(const rk_robot_runtime_blueprint &source) {
    struct RoundedEndpoint final : robotkit::RobotEndpoint {
        double position = 0.0;
        rk_result apply(const rk_robot_command &) override { return RK_OK; }
        rk_result sample(uint64_t timestamp, rk_robot_state &out) override {
            out.struct_size = sizeof(out); out.source_timestamp_ns = timestamp; out.joint_count = 2;
            out.position[0] = position;
            return RK_OK;
        }
        double observed_position_precision() const noexcept override {
            return 8.0 * std::numeric_limits<double>::epsilon();
        }
    };
    for (double scale : {1e-3, 1.0, 1e3}) for (double sign : {-1.0, 1.0}) {
        for (double multiples : {0.5, 2.0}) {
            auto blueprint = source;
            blueprint.joints[0].lower_limit = -scale;
            blueprint.joints[0].upper_limit = scale;
            blueprint.observed_limit_tolerance = 0.0;
            blueprint.joint_overtravel[0] = 0.0;
            auto endpoint = std::make_shared<RoundedEndpoint>();
            endpoint->position = sign * (scale + multiples * endpoint->observed_position_precision() * std::max(1.0, scale));
            auto runtime = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint);
            assert(runtime->publish_sample(1) == (multiples < 1.0 ? RK_OK : RK_ERROR_LIMIT));
        }
    }
}

void stated_zero_speed_stops_position_commands(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    blueprint.joints[0].limit_flags |= RK_LIMIT_VELOCITY;
    blueprint.joints[0].max_velocity = 0.0;
    auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    assert(runtime.publish_sample(10'000'000) == RK_OK);
    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.sequence = 1;
    command.target_count = 1;
    command.targets[0] = {0, RK_TARGET_POSITION, 0.5, 0.0, 0.0};
    assert(runtime.submit(command) == RK_OK);
    assert(runtime.apply_pending_commands() == RK_OK);
    assert(endpoint->last_command.targets[0].target == 0.0);
}

void quantized_motor_seams_keep_the_c2_bound(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION;
        blueprint.joints[joint].max_acceleration = 100.0;
    }
    for (double gap : {4e-6, 1e-4}) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
        auto &runtime = *runtime_owner;
        robotkit::PlanRequest first{};
        first.sequence = 1; first.plan_id = 401;
        first.model_revision = blueprint.revision;
        first.calibration_revision = blueprint.calibration_revision;
        first.segments = linear_segment_chunk(0.0, 0.0, 1000, 401);
        auto &segment = first.segments.segments[0];
        segment.degree = 3;
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint)
            segment.coefficients[joint].value[3] = 10000.0 / 6.0;
        assert(runtime.submit_plan(first) == RK_OK);
        auto second = first;
        second.sequence = 2; second.plan_id = 402;
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            second.start_position[joint] = 10000.0 * 1e-18 / 6.0;
            second.start_velocity[joint] = 10000.0 * 1e-12 / 2.0;
            second.start_acceleration[joint] = 0.01 + gap;
            second.acceleration_tolerance[joint] = 0.001;
            auto &coefficients = second.segments.segments[0].coefficients[joint].value;
            coefficients[0] = second.start_position[joint];
            coefficients[1] = second.start_velocity[joint];
            coefficients[2] = second.start_acceleration[joint] / 2.0;
            coefficients[3] = -10000.0 / 6.0;
        }
        assert(runtime.submit_plan(second) == (gap < 1e-5 ? RK_OK : RK_ERROR_INVALID_STATE));
    }
}

void quantized_terminal_acceleration_is_bounded(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION;
        blueprint.joints[joint].max_acceleration = 100.0;
    }
    for (double gap : {4e-6, 1e-4}) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
        auto &runtime = *runtime_owner;
        robotkit::PlanRequest plan{};
        plan.sequence = 1; plan.plan_id = 403;
        plan.model_revision = blueprint.revision;
        plan.calibration_revision = blueprint.calibration_revision;
        plan.ends_at_rest = true;
        plan.segments = linear_segment_chunk(0.0, 0.0, 1000, 403);
        auto &segment = plan.segments.segments[0];
        segment.degree = 3;
        // A 10,000-unit jerk permits at most 5e-6 acceleration error from
        // rounding the terminal time by half a nanosecond, never 1e-4.
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            auto &c = segment.coefficients[joint].value;
            c[1] = 5000.0 * 1e-12 - gap * 1e-6;
            c[2] = (gap - 0.01) / 2.0;
            c[3] = 10000.0 / 6.0;
            plan.start_velocity[joint] = c[1];
            plan.start_acceleration[joint] = 2.0 * c[2];
            // This fixture isolates terminal readiness from the start-anchor check.
            plan.acceleration_tolerance[joint] = 0.02;
        }
        const auto result = runtime.submit_plan(plan);
        if (gap < 5e-6) assert(result == RK_OK);
        else assert(result == RK_ERROR_INVALID_ARGUMENT);
    }
}

} // namespace runtime_tests

int main() {
    using namespace runtime_tests;
    // Heap-own the long-lived runtimes below so this aggregate fixture leaves
    // room for owner calls on the standard 8 MiB test-thread stack.
    process_channel_reads_are_typed();
    static_assert(sizeof(rk_robot_command) < 20'000,
        "trajectory payload must not be embedded in the command mailbox value");
    rk_robot_runtime_blueprint blueprint{};
    blueprint.struct_size = sizeof(blueprint);
    blueprint.revision = 1;
    blueprint.calibration_revision = 9;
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
    drive_reference_timing_is_per_coupled_group(blueprint);
    process_fault_is_confined_to_its_runtime(blueprint);
    trajectory_drive_endpoints_join_at_queue_exhaustion(blueprint);
    trajectory_drive_endpoints_join_through_hold_resume_and_stop(blueprint);
    presampled_publication_does_not_sample_again(blueprint);
    same_cycle_target_batches_merge_per_joint(blueprint);
    partial_targets_and_ordered_trajectory_commands(blueprint);
    unsupported_trajectory_queue_is_rejected(blueprint);
    timestamped_trajectory_interpolates_and_reports_progress(blueprint);
    normal_stop_decelerates_active_trajectory(blueprint);
    trajectory_stop_follows_path_and_reports_tag(blueprint);
    trajectory_chunk_extends_running_stop(blueprint);
    trajectory_stop_counts_trajectory_braking(blueprint);
    stop_beyond_queued_path_ramps_within_limits(blueprint);
    stop_ramp_stays_within_travel(blueprint);
    stated_zero_speed_stops_position_commands(blueprint);
    quantized_motor_seams_keep_the_c2_bound(blueprint);
    quantized_terminal_acceleration_is_bounded(blueprint);
    expired_velocity_targets_brake_within_limits(blueprint);
    plan_end_does_not_restore_earlier_targets(blueprint);
    single_precision_reading_at_a_limit_is_not_a_fault(blueprint);
    double_position_roundoff_does_not_hide_limit_motion(blueprint);
    faulted_batch_skips_commands_before_reset(blueprint);
    invalid_trajectory_chunk_is_atomic(blueprint);
    trajectory_chunk_speed_is_limited(blueprint);
    trajectory_queue_is_bounded(blueprint);
    mixed_queue_depth_counts_knots(blueprint);
    queued_coordinate_calibration_translates_device_plan(blueprint);
    plan_submission_checks_and_replacement(blueprint);
    stated_drive_jerk_controls_admission(blueprint);
    published_clock_hold_and_override(blueprint);
    device_queue_endpoint_does_not_receive_sampled_targets(blueprint);
    device_preparation_does_not_block_operator_dispatch(blueprint);
    plan_events_follow_path_clock(blueprint);
    completed_plan_rest_preserves_hold_process_latches(blueprint);
    plan_event_records_report_overflow(blueprint);
    queued_source_revision_can_replace_before_its_playhead(blueprint);
    accepted_plan_keeps_committed_region_identical(blueprint);
    moving_degree_one_plan_cannot_retarget(blueprint);
    initial_coupled_anchor_preserves_feedback(blueprint);
    idle_plan_uses_commanded_anchor_and_following_error(blueprint);
    initial_device_origin_is_held_once_and_reset(blueprint);
    submitted_start_tolerances_control_acceptance(blueprint);
    degree_one_append_checks_chord_velocity(blueprint);
    ruckig_segments_match_motionkit_evaluation(blueprint);
    overacceleration_segment_is_rejected(blueprint);
    segment_junction_jump_is_rejected(blueprint);
    stop_braking_uses_segment_degree(blueprint);
    declared_plan_completion_and_underflow(blueprint);
    plan_start_ignores_chunking(blueprint);
    queued_exact_stop_anchors_at_rest(blueprint);
    discarded_tick_restores_trajectory(blueprint);
    native_hold_resume_and_abort(blueprint);
    hold_with_compiled_follower(blueprint);
    follower_with_two_leaders_takes_their_summed_limits(blueprint);
    plan_end_braking_stays_on_path(blueprint);
    smooth_path_hold_respects_acceleration(blueprint);
    ruckig_segment_stop_uses_analytic_braking(blueprint);

    // Zero is a valid source epoch, not a missing-timestamp sentinel.
    auto clock_endpoint = std::make_shared<FaultEndpoint>();
    auto clock_runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, clock_endpoint);
    auto &clock_runtime = *clock_runtime_owner;
    const auto before_receive = std::chrono::steady_clock::now().time_since_epoch();
    assert(clock_runtime.publish_sample(0) == RK_OK);
    rk_robot_state clock_state{};
    assert(clock_runtime.snapshot(clock_state) == RK_OK);
    rk_robot_snapshot revision_snapshot{};
    assert(clock_runtime.snapshot_full(revision_snapshot) == RK_OK);
    assert(revision_snapshot.revision == 1);
    assert(revision_snapshot.calibration_revision == 9);
    const auto after_receive = std::chrono::steady_clock::now().time_since_epoch();
    assert(clock_state.source_timestamp_ns == 0);
    assert(clock_state.received_timestamp_ns >= static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(before_receive).count()));
    assert(clock_state.received_timestamp_ns <= static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(after_receive).count()));

    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, std::move(endpoint));
    auto &runtime = *runtime_owner;
    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0] = {0, RK_TARGET_POSITION, 1.0, 1.0, 0.0};
    assert(runtime.submit(command) == RK_OK);
    assert(runtime.submit(command) == RK_ERROR_STALE_COMMAND);
    run_until_next_sample(runtime);

    rk_robot_state state{};
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.sequence >= 1);
    assert(state.mode == RK_ROBOT_MODE_TRACKING);
    assert(state.safety == RK_SAFETY_READY);
    // At 1 rad/s and the default 10 ms period, each tick moves the joint at most 0.01 rad.
    assert(state.position[0] > 0.0 && state.position[0] < 0.01 * static_cast<double>(state.sequence) + 1e-9);

    // One runtime controller emits the same rate-bounded setpoints regardless
    // of whether its endpoint is the loopback adapter or a hardware-like peer.
    auto simulated_endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto physical_endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto simulated_control_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, simulated_endpoint,
                                             std::chrono::milliseconds(100));
    auto &simulated_control = *simulated_control_owner;
    auto physical_control_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, physical_endpoint,
                                            std::chrono::milliseconds(100));
    auto &physical_control = *physical_control_owner;
    rk_robot_command rate_limited{};
    rate_limited.struct_size = sizeof(rate_limited);
    rate_limited.sequence = 1;
    rate_limited.kind = RK_COMMAND_JOINT_TARGETS;
    rate_limited.target_count = 1;
    rate_limited.targets[0] = {0, RK_TARGET_POSITION, 0.8, 1.0, 0.0};
    assert(simulated_control.submit(rate_limited) == RK_OK);
    assert(physical_control.submit(rate_limited) == RK_OK);
    for (uint64_t tick = 1; tick <= 3; ++tick) {
        const auto timestamp = tick * 100'000'000;
        assert(simulated_control.apply_pending_commands() == RK_OK);
        assert(physical_control.apply_pending_commands() == RK_OK);
        assert(simulated_control.publish_sample(timestamp) == RK_OK);
        assert(physical_control.publish_sample(timestamp) == RK_OK);
        rk_robot_state simulated_state{};
        rk_robot_state physical_state{};
        assert(simulated_control.snapshot(simulated_state) == RK_OK);
        assert(physical_control.snapshot(physical_state) == RK_OK);
        const double expected = static_cast<double>(tick) * 0.1;
        assert(std::abs(simulated_state.position[0] - expected) < 1e-9);
        assert(std::abs(physical_state.position[0] - expected) < 1e-9);
        assert(physical_state.mode == RK_ROBOT_MODE_TRACKING);
        assert(physical_state.safety == RK_SAFETY_READY);
        assert(std::abs(physical_endpoint->last_command.targets[0].target - expected) < 1e-9);
    }
    assert(physical_endpoint->apply_count == 3);

    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.

    auto mixed_blueprint_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);

    auto &mixed_blueprint = *mixed_blueprint_storage;
    mixed_blueprint.joint_count = 3;
    mixed_blueprint.link_count = 4;
    mixed_blueprint.joints[2] = {2, RK_RUNTIME_JOINT_REVOLUTE, 2, 3, -1.0, 1.0, 3.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    mixed_blueprint.joints[2].limit_flags |= RK_LIMIT_EFFORT;
    mixed_blueprint.joints[2].parent_frame_rotation[3] = 1.0;
    mixed_blueprint.joints[2].child_frame_rotation[3] = 1.0;
    mixed_blueprint.joints[2].axis[2] = 1.0;
    mixed_blueprint.links[3].mass = 1.0;
    mixed_blueprint.links[3].inertia_tensor[0] = 1.0;
    mixed_blueprint.links[3].inertia_tensor[4] = 1.0;
    mixed_blueprint.links[3].inertia_tensor[8] = 1.0;
    auto mixed_endpoint = std::make_shared<robotkit::InMemoryRobot>(3);
    auto mixed_control_owner = std::make_unique<robotkit::RobotRuntime>(mixed_blueprint, mixed_endpoint,
                                         std::chrono::milliseconds(100));
    auto &mixed_control = *mixed_control_owner;
    rk_robot_command mixed_targets{};
    mixed_targets.struct_size = sizeof(mixed_targets);
    mixed_targets.sequence = 1;
    mixed_targets.kind = RK_COMMAND_JOINT_TARGETS;
    mixed_targets.target_count = 3;
    mixed_targets.targets[0] = {0, RK_TARGET_POSITION, 0.8, 1.0, 3.0};
    mixed_targets.targets[1] = {1, RK_TARGET_VELOCITY, 2.0, 0.25, 3.0};
    mixed_targets.targets[2] = {2, RK_TARGET_EFFORT, -2.0, 0.0, 3.0};
    assert(mixed_control.submit(mixed_targets) == RK_OK);
    assert(mixed_control.apply_pending_commands() == RK_OK);
    assert(mixed_control.publish_sample(100'000'000) == RK_OK);
    rk_robot_state mixed_state{};
    assert(mixed_control.snapshot(mixed_state) == RK_OK);
    assert(std::abs(mixed_state.position[0] - 0.1) < 1e-9);
    assert(std::abs(mixed_state.velocity[1] - 0.25) < 1e-9);
    assert(std::abs(mixed_state.effort[2] + 2.0) < 1e-9);

    rk_robot_command normal_stop{};
    normal_stop.struct_size = sizeof(normal_stop);
    normal_stop.sequence = 2;
    normal_stop.kind = RK_COMMAND_STOP;
    assert(simulated_control.submit(normal_stop) == RK_OK);
    assert(physical_control.submit(normal_stop) == RK_OK);
    assert(simulated_control.apply_pending_commands() == RK_OK);
    assert(physical_control.apply_pending_commands() == RK_OK);
    assert(simulated_control.publish_sample(400'000'000) == RK_OK);
    assert(physical_control.publish_sample(400'000'000) == RK_OK);
    rk_robot_state stopped_state{};
    assert(simulated_control.snapshot(stopped_state) == RK_OK);
    assert(std::abs(stopped_state.position[0] - 0.3) < 1e-9);
    assert(stopped_state.mode == RK_ROBOT_MODE_STOPPING);
    assert(stopped_state.safety == RK_SAFETY_STOPPING);
    rk_robot_state physical_stopped_state{};
    assert(physical_control.snapshot(physical_stopped_state) == RK_OK);
    assert(physical_stopped_state.mode == RK_ROBOT_MODE_STOPPING);
    assert(physical_stopped_state.safety == RK_SAFETY_STOPPING);

    auto stale_sample_endpoint = std::make_shared<StaleSampleEndpoint>();
    auto stale_sample_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, stale_sample_endpoint);
    auto &stale_sample = *stale_sample_owner;
    assert(stale_sample.publish_sample(100) == RK_OK);
    assert(stale_sample.publish_sample(200) == RK_ERROR_STALE_STATE);
    assert(stale_sample.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
    assert(stale_sample_endpoint->emergency_stop_received);

    auto out_of_limit_endpoint = std::make_shared<OutOfLimitEndpoint>();
    auto out_of_limit_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, out_of_limit_endpoint);
    auto &out_of_limit = *out_of_limit_owner;
    assert(out_of_limit.publish_sample(100) == RK_ERROR_LIMIT);
    assert(out_of_limit.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
    assert(out_of_limit_endpoint->emergency_stop_received);

    auto wrong_sensor_endpoint = std::make_shared<WrongSensorLayoutEndpoint>();
    auto wrong_sensor_layout_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, wrong_sensor_endpoint);
    auto &wrong_sensor_layout = *wrong_sensor_layout_owner;
    assert(wrong_sensor_layout.publish_sample(100) == RK_ERROR_BACKEND);
    assert(wrong_sensor_layout.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
    assert(wrong_sensor_endpoint->emergency_stop_received);

    command.sequence = 2;
    command.kind = RK_COMMAND_EMERGENCY_STOP;
    command.target_count = 0;
    assert(runtime.submit(command) == RK_OK);
    run_until_next_sample(runtime);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_EMERGENCY_STOP);

    command.sequence = 3;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    assert(runtime.submit(command) == RK_OK);
    run_until_next_sample(runtime);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_EMERGENCY_STOP);

    command.sequence = 4;
    command.kind = RK_COMMAND_RESET_SAFETY;
    command.target_count = 0;
    assert(runtime.submit(command) == RK_OK);
    run_until_next_sample(runtime);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_READY);

    command.sequence = 5;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0].target = 2.0;
    assert(runtime.submit(command) == RK_OK);
    run_until_next_sample(runtime);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);

    auto threaded_endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto threaded_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, std::move(threaded_endpoint),
                               std::chrono::milliseconds(1));
    auto &threaded = *threaded_owner;
    assert(threaded.start() == RK_OK);
    assert(threaded.running());
    assert(threaded.stop() == RK_OK);
    assert(!threaded.running());

    auto apply_failure_endpoint = std::make_shared<FaultEndpoint>();
    apply_failure_endpoint->fail_apply = true;
    auto apply_failure_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, apply_failure_endpoint);
    auto &apply_failure = *apply_failure_owner;
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0] = {0, RK_TARGET_POSITION, 0.25, 0.0, 0.0};
    assert(apply_failure.submit(command) == RK_OK);
    assert(apply_failure.apply_pending_commands() == RK_ERROR_BACKEND);
    assert(apply_failure_endpoint->emergency_stop_count == 1);
    assert(apply_failure_endpoint->discard_count == 0);
    apply_failure.discard_pending_commands();
    assert(apply_failure_endpoint->discard_count == 1);
    assert(apply_failure.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);

    auto sample_failure_endpoint = std::make_shared<FaultEndpoint>();
    sample_failure_endpoint->fail_sample = true;
    auto sample_failure_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, sample_failure_endpoint);
    auto &sample_failure = *sample_failure_owner;
    assert(sample_failure.publish_sample(100) == RK_ERROR_STALE_STATE);
    assert(sample_failure_endpoint->emergency_stop_count == 1);
    assert(sample_failure.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
    {
        auto stop_endpoint = std::make_shared<HomingStopEndpoint>();
        auto stopped_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, stop_endpoint);
        auto &stopped = *stopped_owner;
        assert(stopped.publish_sample(100'000'000) == RK_OK);
        rk_device_homing_control stop{};
        stop.struct_size = sizeof(stop); stop.action = 4;
        stop.sequence = 1; stop.scope = 1; stop.first = 0; stop.second = 1;
        stop.skew_bound = 0.01;
        assert(stopped.device_homing_control(stop) == RK_OK);
        // Acceptance must not let the caller use the snapshot from before ACK.
        assert(stopped.device_homing_status(1) == RK_ERROR_STALE_STATE);
        stop_endpoint->velocity = 0.01;
        assert(stopped.publish_sample(200'000'000) == RK_OK);
        assert(stopped.device_homing_status(1) == RK_ERROR_STALE_STATE);
        stop_endpoint->velocity = 0.0;
        assert(stopped.publish_sample(300'000'000) == RK_OK);
        assert(stopped.device_homing_status(1) == RK_OK);
    }
    {
        auto calibrated_blueprint = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        calibrated_blueprint->coupling_count = 1;
        calibrated_blueprint->couplings[0] = {0, 1, -1.0, 0.0};
        auto calibrated_endpoint = std::make_shared<HomingStopEndpoint>();
        calibrated_endpoint->positions[1] = -0.24;
        calibrated_endpoint->leader_rebase_delta = 0.005;
        auto calibrated = std::make_unique<robotkit::RobotRuntime>(*calibrated_blueprint, calibrated_endpoint);
        assert(calibrated->publish_sample(100'000'000) == RK_OK);
        const uint32_t shaft = 1;
        const double side_zero = 0.01;
        assert(calibrated->calibrate_home_drives(&shaft, &side_zero, 1) == RK_OK);
        auto calibrated_state = std::make_unique<rk_robot_snapshot>();
        calibrated_state->struct_size = sizeof(*calibrated_state);
        assert(calibrated->snapshot_full(*calibrated_state) == RK_OK);
        // Retain individual measured feedback but hand off a coupled command.
        assert(std::abs(calibrated_state->position[1] - -0.23) < 1e-12);
        assert(std::abs(calibrated_state->setpoint_position[0] - 0.255) < 1e-12);
        assert(std::abs(calibrated_state->setpoint_position[1] - -0.255) < 1e-12);
    }
    return 0;
}
