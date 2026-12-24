#include "runtime_tests.hpp"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

namespace runtime_tests {

void normal_stop_decelerates_active_trajectory(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(50));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {200'000'000, 1.0}})) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.position[0] == 0.0);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.25) < 1e-9);

    auto stop = lifecycle_command(2, RK_COMMAND_STOP);
    assert(runtime.submit(stop) == RK_OK);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.5) < 1e-9);
    assert(state.mode == RK_ROBOT_MODE_STOPPING);
    assert(state.safety == RK_SAFETY_STOPPING);

    state = apply_cycle(runtime, timestamp);
    assert(state.position[0] > 0.5 && state.position[0] < 1.0);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.75) < 1e-6);
    assert(state.mode == RK_ROBOT_MODE_STOPPING);
}

void trajectory_stop_follows_path_and_reports_tag(
    const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto slow_blueprint_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &slow_blueprint = *slow_blueprint_storage;
    for (auto &joint : slow_blueprint.joints)
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(slow_blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(slow_blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {1'000'000'000, 1.0}}, 42)) == RK_OK);
    auto state = apply_cycle(runtime, timestamp);
    assert(state.trajectory_active == 1 && state.trajectory_tag == 42);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.1) < 1e-9);

    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    const auto stop_start = state.position[0];
    auto stop_state = apply_cycle(runtime, timestamp);
    assert(stop_state.trajectory_active == 1 && stop_state.trajectory_tag == 42);
    double previous_position = stop_state.position[0];
    int stop_cycles = 1;
    while (stop_state.trajectory_active) {
        stop_state = apply_cycle(runtime, timestamp);
        ++stop_cycles;
        assert(stop_state.position[0] + 1e-9 >= previous_position);
        assert(stop_state.position[0] <= 1.0 + 1e-9);
        previous_position = stop_state.position[0];
        assert(stop_cycles < 30);
    }
    assert(stop_cycles >= 8 && stop_cycles <= 14);
    assert(stop_state.trajectory_tag == 42);
    assert(stop_state.trajectory_tag_time_ns > 0);
    assert(std::abs(stop_state.position[0] -
        static_cast<double>(stop_state.trajectory_tag_time_ns) / 1'000'000'000.0) < 0.11);
    assert(stop_state.position[0] > stop_start);
}

namespace {

/** Samples position(t) every step_ns over [0, duration_ns] into one chunk. */
template <typename Position>
robotkit::SegmentBatch sampled_batch(Position position, uint64_t duration_ns, uint64_t step_ns,
                                  uint64_t tag) {
    robotkit::SegmentBatch value{};
    value.tag = tag;
    for (uint64_t time = 0; time < duration_ns; time += step_ns) {
        auto &segment = value.segments.emplace_back();
        segment.time_from_start_ns = time;
        segment.duration_ns = std::min(step_ns, duration_ns - time);
        segment.degree = 1;
        segment.joint_count = 2;
        const double before = position(static_cast<double>(time) * 1e-9);
        const double after = position(static_cast<double>(time + segment.duration_ns) * 1e-9);
        const double slope = (after - before) / (static_cast<double>(segment.duration_ns) * 1e-9);
        segment.coefficients[0].value[0] = before;
        segment.coefficients[0].value[1] = slope;
        segment.coefficients[1].value[0] = -before;
        segment.coefficients[1].value[1] = -slope;
    }
    return value;
}

robotkit::SegmentBatch segments_from_samples(const robotkit::SegmentBatch &samples) {
    return samples;
}

/** Largest |second difference| / dt^2 over consecutive observed positions. */
double peak_acceleration(const std::vector<double> &positions, double period_seconds) {
    double peak = 0.0;
    for (std::size_t index = 2; index < positions.size(); ++index)
        peak = std::max(peak, std::abs(positions[index] - 2.0 * positions[index - 1] +
            positions[index - 2]) / (period_seconds * period_seconds));
    return peak;
}

} // namespace

void trajectory_chunk_extends_running_stop(
    const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto slow_blueprint_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &slow_blueprint = *slow_blueprint_storage;
    for (auto &joint : slow_blueprint.joints)
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(slow_blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(slow_blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {1'000'000'000, 1.0}}, 7)) == RK_OK);
    apply_cycle(runtime, timestamp);
    auto state = apply_cycle(runtime, timestamp);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    double previous_position = state.position[0];
    double previous_step = 1.0;
    uint64_t sequence = 3;
    for (int cycle = 0; cycle < 40; ++cycle) {
        if (cycle == 2) {
            // More path arriving mid-stop, which would turn back towards 0,
            // must extend the stop without resuming full speed.
            assert(runtime.submit_segments(trajectory_command(sequence++),
                trajectory_batch({{0, 1.0}, {1'000'000'000, 0.0}}, 8)) == RK_OK);
        }
        if (cycle == 4) {
            // A repeated stop continues the running one instead of restarting it.
            assert(runtime.submit(lifecycle_command(sequence++, RK_COMMAND_STOP)) == RK_OK);
        }
        state = apply_cycle(runtime, timestamp);
        const double step = state.position[0] - previous_position;
        assert(step >= -1e-9);
        assert(step <= previous_step + 1e-9);
        previous_step = step;
        previous_position = state.position[0];
        if (!state.trajectory_active)
            break;
    }
    assert(state.trajectory_active == 0 && state.trajectory_queue_depth == 0);
    assert(state.trajectory_tag == 7);
    assert(state.position[0] < 1.0);
}

void trajectory_stop_counts_trajectory_braking(
    const rk_robot_runtime_blueprint &blueprint) {
    // The trajectory cruises at 0.5 for 0.2 s, then brakes at the joint limit.
    // A stop that lands in that braking must not add its own deceleration.
    constexpr double limit = 1.0;
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints)
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, limit);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    const auto profile = [](double t) {
        if (t <= 0.2)
            return 0.5 * t;
        const double braking = std::min(t - 0.2, 0.5);
        return 0.1 + 0.5 * braking - 0.5 * braking * braking;
    };
    const double end = profile(0.7);
    assert(runtime.submit_segments(trajectory_command(1),
        sampled_batch(profile, 700'000'000, 10'000'000, 1)) == RK_OK);
    std::vector<double> positions;
    for (int cycle = 0; cycle < 22; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    for (int cycle = 0; cycle < 120; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(peak_acceleration(positions, 0.01) <= limit * 1.05);
    assert(positions.back() <= end + 1e-9);
    assert(std::abs(positions.back() - positions[positions.size() - 2]) < 1e-12);
}

void stop_beyond_queued_path_ramps_within_limits(
    const rk_robot_runtime_blueprint &blueprint) {
    // Only 0.1 s of path is queued at 1 m/s, but stopping at 1 m/s^2 needs
    // 1 s. The stop must finish on a limited ramp instead of stopping dead.
    constexpr double limit = 1.0;
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints)
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, limit);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 1;
    plan.model_revision = limited.revision;
    plan.calibration_revision = limited.calibration_revision;
    plan.ends_at_rest = 0;
    plan.segments = sampled_batch([](double t) { return t; }, 100'000'000, 10'000'000, 1);
    assert(runtime.submit_plan(plan) == RK_OK);
    std::vector<double> positions;
    for (int cycle = 0; cycle < 6; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    for (int cycle = 0; cycle < 150; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(peak_acceleration(positions, 0.01) <= limit * 1.05);
    // Stopping distance from 1 m/s at 1 m/s^2 is 0.5 m.
    assert(positions.back() > 0.5 && positions.back() < 0.6);
    assert(std::abs(positions.back() - positions[positions.size() - 2]) < 1e-12);
    // With room to stop within the limit, the ramp is not a fault.
    rk_robot_state state{};
    state.struct_size = sizeof(state);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety != RK_SAFETY_FAULT);
}

void stop_ramp_stays_within_travel(const rk_robot_runtime_blueprint &blueprint) {
    // At 1 m/s with 1 m/s^2 the stop needs 0.5 m, but the queued path ends
    // 0.15 m short of the upper travel limit at 1.0. The ramp must stop at
    // the limit rather than run into it, then report braking past its limit.
    constexpr double limit = 1.0;
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints)
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, limit);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    auto initial = velocity_batch(1, {{0, 0.0}, {1, 0.0}});
    initial.targets[0].mode = RK_TARGET_POSITION;
    initial.targets[0].target = 0.8;
    initial.targets[1].mode = RK_TARGET_POSITION;
    initial.targets[1].target = -0.8;
    assert(runtime.submit(initial) == RK_OK);
    apply_cycle(runtime, timestamp);
    robotkit::PlanRequest plan{};
    plan.sequence = 2;
    plan.plan_id = 1;
    plan.model_revision = limited.revision;
    plan.calibration_revision = limited.calibration_revision;
    plan.start_position[0] = 0.8;
    plan.start_position[1] = -0.8;
    plan.ends_at_rest = 0;
    plan.segments = sampled_batch([](double t) { return 0.8 + t; }, 50'000'000, 10'000'000, 1);
    assert(runtime.submit_plan(plan) == RK_OK);
    std::vector<double> positions;
    for (int cycle = 0; cycle < 3; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(runtime.submit(lifecycle_command(3, RK_COMMAND_STOP)) == RK_OK);
    rk_result result = RK_OK;
    for (int cycle = 0; cycle < 100 && result == RK_OK; ++cycle) {
        result = runtime.apply_pending_commands();
        if (result == RK_OK)
            result = runtime.publish_sample(timestamp += 10'000'000);
        rk_robot_state state{};
        state.struct_size = sizeof(state);
        assert(runtime.snapshot(state) == RK_OK);
        positions.push_back(state.position[0]);
    }
    assert(result == RK_ERROR_LIMIT);
    double furthest = 0.0;
    for (double position : positions)
        furthest = std::max(furthest, position);
    assert(furthest <= 1.0 + 1e-12);
    assert(positions.back() > 0.95);
    rk_robot_state state{};
    state.struct_size = sizeof(state);
    assert(runtime.snapshot(state) == RK_OK);
    assert(state.safety == RK_SAFETY_FAULT);
    rk_robot_snapshot snapshot{};
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.fault_code == RK_FAULT_RAMP_LIMIT);
}

void published_clock_hold_and_override(const rk_robot_runtime_blueprint &source) {
    auto blueprint=std::make_unique<rk_robot_runtime_blueprint>(source);
    blueprint->channel_count=1;
    std::strcpy(blueprint->channels[0].id,"clock.restore");
    blueprint->channels[0].kind=RK_EVENT_DIGITAL;
    blueprint->channels[0].safe_value.kind=RK_EVENT_DIGITAL;
    for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
        auto &limit=blueprint->joints[joint];
        limit.limit_flags|=RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK;
        limit.max_velocity=2;limit.max_acceleration=100;limit.max_jerk=10000;
    }
    mk_trajectory_handle trajectory{};
    assert(runtime_fixtures::rest_two(&trajectory)==MK_OK);
    robotkit::PlanRequest publication{};
    publication.sequence=1;publication.plan_id=11;
    publication.model_revision=blueprint->revision;
    publication.calibration_revision=blueprint->calibration_revision;
    publication.required_capabilities=RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE|RK_PLAN_CAPABILITY_EVENTS|RK_PLAN_CAPABILITY_PATH_CLOCK;
    publication.ends_at_rest=true;
    publication.segments=segments_from_native(trajectory);
    publication.path_clock={20,0,1'500'000'000,.001};
    rk_timed_event event{};std::strcpy(event.channel,"clock.restore");
    event.value.kind=RK_EVENT_DIGITAL;event.value.digital=1;event.hold_policy=RK_EVENT_RESTORE_ON_RESUME;
    publication.events.push_back(event);
    {
        // A terminal Keep/off crossed during ready-stop braking supersedes
        // the earlier RestoreOnResume latch before the source becomes Held.
        int64_t duration=0;assert(mk_trajectory_duration_ns(trajectory,&duration)==MK_OK);
        auto terminal=publication;
        terminal.path_clock.primary_duration_ns=duration;
        auto off=event;off.time_ns=duration;off.value.digital=0;off.hold_policy=RK_EVENT_KEEP;
        terminal.events.push_back(off);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        assert(runtime->submit_plan(terminal)==RK_OK);
        uint64_t now=0;rk_robot_snapshot state{};state.struct_size=sizeof(state);
        auto step=[&]() {
            assert(runtime->apply_pending_commands(now)==RK_OK);
            assert(runtime->publish_sample(now+=1'000'000)==RK_OK);
            assert(runtime->snapshot_full(state)==RK_OK);
            assert(state.fault_code==0);
        };
        for(unsigned tick=0;state.trajectory_time_ns+10'000'000<static_cast<uint64_t>(duration) &&
                tick<static_cast<uint64_t>(duration)/1'000'000+100;++tick)step();
        assert(state.trajectory_time_ns+10'000'000>=static_cast<uint64_t>(duration));
        assert(runtime->submit(lifecycle_command(2,RK_COMMAND_HOLD))==RK_OK);
        for(unsigned tick=0;tick<100;++tick)step();
        assert(state.session_state==RK_SESSION_HELD && state.trajectory_time_ns==static_cast<uint64_t>(duration));
        rk_event_value value{};
        assert(runtime->channel_value("clock.restore",value)==RK_OK && value.digital==0);
        assert(runtime->submit(lifecycle_command(3,RK_COMMAND_RESUME))==RK_OK);
        for(unsigned tick=0;tick<10;++tick) {
            step();
            assert(runtime->channel_value("clock.restore",value)==RK_OK && value.digital==0);
        }
    }
    {
        // Executor feed intent can be queued between publishing a window and
        // appending its successor, before the next owner tick. Preserve the
        // source and append identity while that command is pending.
        int64_t duration=0;assert(mk_trajectory_duration_ns(trajectory,&duration)==MK_OK);
        mk_trajectory_handle first{},second{};
        assert(mk_trajectory_slice(trajectory,0,1'000'000'000,&first)==MK_OK);
        assert(mk_trajectory_slice(trajectory,1'000'000'000,duration,&second)==MK_OK);
        auto prefix=publication;prefix.ends_at_rest=false;prefix.segments=segments_from_native(first);
        prefix.path_clock.primary_duration_ns=969'000'000;
        auto suffix=publication;suffix.sequence=3;suffix.plan_id=12;suffix.events.clear();
        suffix.segments=segments_from_native(second);suffix.path_clock.primary_duration_ns=duration-1'000'000'000;
        mk_trajectory_state anchor{};anchor.struct_size=sizeof(anchor);
        assert(mk_trajectory_evaluate(trajectory,1'000'000'000,&anchor)==MK_OK);
        for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
            suffix.start_position[joint]=anchor.position[joint];
            suffix.start_velocity[joint]=anchor.velocity[joint];
            suffix.start_acceleration[joint]=anchor.acceleration[joint];
        }
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        assert(runtime->submit_plan(prefix)==RK_OK);
        auto feed=lifecycle_command(2,RK_COMMAND_FEED_OVERRIDE);feed.feed_scale=.5;
        assert(runtime->submit(feed)==RK_OK);
        assert(runtime->submit_plan(suffix)==RK_ERROR_QUEUE_FULL);
        assert(runtime->apply_pending_commands(0)==RK_OK);
        assert(runtime->publish_sample(1'000'000)==RK_OK);
        const auto appended=runtime->submit_plan(suffix);
        if(appended!=RK_OK)std::fprintf(stderr,"PENDING_CLOCK_FEED_APPEND result=%d\n",appended);
        assert(appended==RK_OK);
        rk_robot_snapshot state{};state.struct_size=sizeof(state);
        assert(runtime->snapshot_full(state)==RK_OK);
        assert(state.fault_code==0 && state.active_plan_id==prefix.plan_id);
        assert(state.queue_end_time_ns==static_cast<uint64_t>(duration));
        mk_trajectory_destroy(first);mk_trajectory_destroy(second);
    }
    for(unsigned phase:{0u,1u,199u,500u,1499u,1580u}) {
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint,std::chrono::milliseconds(1));
        assert(runtime->submit_plan(publication)==RK_OK);
        uint64_t now=0;
        auto step=[&]() {
            assert(runtime->apply_pending_commands(now)==RK_OK);
            assert(runtime->publish_sample(now+=1'000'000)==RK_OK);
            rk_robot_snapshot state{};state.struct_size=sizeof(state);
            assert(runtime->snapshot_full(state)==RK_OK);
            return state;
        };
        for(unsigned tick=0;tick<phase;++tick)step();
        assert(runtime->submit(lifecycle_command(2,RK_COMMAND_HOLD))==RK_OK);
        auto state=step();
        assert(state.session_state==RK_SESSION_HOLDING || state.session_state==RK_SESSION_HELD);
        unsigned stopping_ticks=0;
        while(state.session_state!=RK_SESSION_HELD && stopping_ticks++<61)state=step();
        assert(state.session_state==RK_SESSION_HELD);
        const auto held_clock=state.trajectory_time_ns;
        for(unsigned tick=0;tick<10;++tick) {
            state=step();
            assert(state.session_state==RK_SESSION_HELD && state.trajectory_time_ns==held_clock);
            mk_trajectory_state expected{};expected.struct_size=sizeof(expected);
            assert(mk_trajectory_evaluate(trajectory,held_clock,&expected)==MK_OK);
            for(uint32_t joint=0;joint<blueprint->joint_count;++joint)
                assert(std::abs(state.position[joint]-expected.position[joint])<1e-9);
        }
        if(phase==0)assert(held_clock==0); // Before the first owner tick, HOLD must not initiate motion.
        rk_event_value held_output{};
        assert(runtime->channel_value("clock.restore",held_output)==RK_OK && held_output.digital==0);
        if(phase==199) {
            // The host's normal planner supplies a new rest-start law. Retire
            // the paused raw source instead of joining its nonzero raw speed.
            auto resume=publication;resume.sequence=3;
            resume.plan_id=phase==1?publication.plan_id:12;resume.segments.tag=12;
            resume.events.clear(); // the event preceding the Held cursor must not be replayed
            resume.replace_after_plan_id=11;resume.replace_after_time_ns=held_clock;
            resume.path_clock.restart_from_held=1;
            const auto &last=resume.segments.segments.back();
            resume.path_clock.primary_duration_ns=last.time_from_start_ns+last.duration_ns;
            const double scale=(.5-state.position[0])/.5;
            for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
                resume.start_position[joint]=state.position[joint];
                for(auto &segment:resume.segments.segments) {
                    for(auto &coefficient:segment.coefficients[joint].value)coefficient*=scale;
                    segment.coefficients[joint].value[0]+=state.position[joint];
                }
            }
            auto stale=resume;++stale.replace_after_time_ns;
            assert(runtime->submit_plan(stale)==RK_ERROR_INVALID_STATE);
            auto displaced=resume;
            for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
                const double shift=joint==0?-5e-5:5e-5;
                displaced.position_tolerance[joint]=.02;
                displaced.start_position[joint]+=shift;
                for(auto &segment:displaced.segments.segments)segment.coefficients[joint].value[0]+=shift;
            }
            auto moving=resume;moving.ends_at_rest=false;
            moving.path_clock.primary_duration_ns-=100'000'000;
            for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
                const double velocity=joint==0?-.001:.001;
                moving.velocity_tolerance[joint]=.02;
                moving.start_velocity[joint]=velocity;
                for(auto &segment:moving.segments.segments) {
                    segment.coefficients[joint].value[0]+=velocity*(segment.time_from_start_ns*1e-9);
                    segment.coefficients[joint].value[1]+=velocity;
                    segment.degree=std::max(segment.degree,1u);
                }
            }
            const bool velocity_first=std::getenv("ROBOTKIT_TEST_RESTART_VELOCITY_FIRST")!=nullptr;
            if(velocity_first)assert(runtime->submit_plan(moving)==RK_ERROR_LIMIT);
            assert(runtime->submit_plan(displaced)==RK_ERROR_LIMIT);
            if(!velocity_first)assert(runtime->submit_plan(moving)==RK_ERROR_LIMIT);
            // A new intent may arrive before the owner has applied the later
            // HOLD. Keep the candidate unpublished and retry after that tick.
            assert(runtime->submit(lifecycle_command(3,RK_COMMAND_HOLD))==RK_OK);
            resume.sequence=4;
            const auto pending_hold_result=runtime->submit_plan(resume);
            if(pending_hold_result!=RK_ERROR_QUEUE_FULL)
                std::fprintf(stderr,"PENDING_HOLD_RESTART result=%d expected=%d\n",pending_hold_result,RK_ERROR_QUEUE_FULL);
            assert(pending_hold_result==RK_ERROR_QUEUE_FULL);
            state=step();
            assert(state.session_state==RK_SESSION_HELD && state.trajectory_time_ns==held_clock);
            assert(runtime->channel_value("clock.restore",held_output)==RK_OK && held_output.digital==0);
            assert(runtime->submit_plan(resume)==RK_OK);
            assert(runtime->channel_value("clock.restore",held_output)==RK_OK && held_output.digital==0);
            state=step();
            assert(runtime->channel_value("clock.restore",held_output)==RK_OK && held_output.digital==1);
            assert(state.active_plan_id==resume.plan_id && state.trajectory_time_ns==0);
            for(unsigned tick=0;tick<1700 && state.trajectory_active;++tick)state=step();
            assert(!state.trajectory_active && state.session_state==RK_SESSION_IDLE);
            assert(std::abs(state.position[0]-.5)<1e-9 && std::abs(state.position[1]+.5)<1e-9);
        }
    }
    {
        // An absent successor selects the published ready stop. It is a
        // resumable Held source, not a trajectory-underflow diagnostic.
        mk_trajectory_handle prefix{};
        assert(mk_trajectory_slice(trajectory,0,1'000'000'000,&prefix)==MK_OK);
        auto window=publication;window.plan_id=33;window.ends_at_rest=false;
        window.segments=segments_from_native(prefix);
        window.path_clock.primary_duration_ns=969'000'000;
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        assert(runtime->submit_plan(window)==RK_OK);
        uint64_t now=0;rk_robot_snapshot state{};state.struct_size=sizeof(state);
        for(unsigned tick=0;tick<1200;++tick) {
            assert(runtime->apply_pending_commands(now)==RK_OK);
            assert(runtime->publish_sample(now+=1'000'000)==RK_OK);
            assert(runtime->snapshot_full(state)==RK_OK);
            assert(state.fault_code==0 && state.safety==RK_SAFETY_READY);
        }
        assert(state.session_state==RK_SESSION_HELD && state.trajectory_active && state.active_plan_id==33);
        assert(state.trajectory_time_ns>=969'000'000 && state.trajectory_time_ns<1'000'000'000);
        mk_trajectory_state expected{};expected.struct_size=sizeof(expected);
        assert(mk_trajectory_evaluate(prefix,static_cast<int64_t>(state.trajectory_time_ns),&expected)==MK_OK);
        for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
            assert(std::abs(state.position[joint]-expected.position[joint])<1e-9);
            assert(state.velocity[joint]==0);
        }
        rk_event_value held_output{};
        assert(runtime->channel_value("clock.restore",held_output)==RK_OK && held_output.digital==0);
        mk_trajectory_destroy(prefix);
    }
    {
        // Preview and failed-world rollback must not consume clock history.
        auto left=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        auto right=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        assert(left->submit_plan(publication)==RK_OK && right->submit_plan(publication)==RK_OK);
        uint64_t now=0;
        for(unsigned tick=0;tick<400;++tick) {
            if(tick==100) {
                auto request=lifecycle_command(2,RK_COMMAND_FEED_OVERRIDE);request.feed_scale=.5;
                assert(left->submit(request)==RK_OK && right->submit(request)==RK_OK);
            }
            if(tick>100) {
                assert(left->apply_pending_commands(now)==RK_OK);
                left->discard_pending_commands();
            }
            assert(left->apply_pending_commands(now)==RK_OK && right->apply_pending_commands(now)==RK_OK);
            now+=1'000'000;
            assert(left->publish_sample(now)==RK_OK && right->publish_sample(now)==RK_OK);
            rk_robot_snapshot a{},b{};a.struct_size=sizeof(a);b.struct_size=sizeof(b);
            assert(left->snapshot_full(a)==RK_OK && right->snapshot_full(b)==RK_OK);
            assert(a.trajectory_time_ns==b.trajectory_time_ns && a.session_state==b.session_state);
            for(uint32_t joint=0;joint<blueprint->joint_count;++joint)assert(a.position[joint]==b.position[joint]);
        }
    }
    {
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint,std::chrono::milliseconds(1));
        assert(runtime->submit_plan(publication)==RK_OK);
        uint64_t now=0;
        auto step=[&]() {
            assert(runtime->apply_pending_commands(now)==RK_OK);
            assert(runtime->publish_sample(now+=1'000'000)==RK_OK);
            rk_robot_snapshot state{};state.struct_size=sizeof(state);
            assert(runtime->snapshot_full(state)==RK_OK);return state;
        };
        for(unsigned tick=0;tick<200;++tick)step();
        auto request=lifecycle_command(2,RK_COMMAND_FEED_OVERRIDE);request.feed_scale=.5;
        assert(runtime->submit(request)==RK_OK);
        for(unsigned tick=0;tick<65;++tick)step();
        auto before=step();auto after=step();
        assert(after.trajectory_time_ns-before.trajectory_time_ns==500'000);
        request.sequence=3;request.feed_scale=2;
        assert(runtime->submit(request)==RK_OK);
        for(unsigned tick=0;tick<65;++tick)step();
        before=step();after=step();
        assert(after.trajectory_time_ns-before.trajectory_time_ns==1'000'000);
    }
    {
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint,std::chrono::milliseconds(1));
        auto missing_guard=publication;missing_guard.ends_at_rest=false;
        const auto &last=missing_guard.segments.segments.back();
        missing_guard.path_clock.primary_duration_ns=last.time_from_start_ns+last.duration_ns;
        assert(runtime->submit_plan(missing_guard)==RK_ERROR_LIMIT);
        auto unchecked=publication;unchecked.flags|=RK_PLAN_JERK_UNCHECKED;
        assert(runtime->submit_plan(unchecked)==RK_ERROR_INVALID_ARGUMENT);
        auto lost_policy=publication;lost_policy.path_clock={};
        assert(runtime->submit_plan(lost_policy)==RK_ERROR_INVALID_ARGUMENT);
        auto lost_capability=publication;
        lost_capability.required_capabilities&=~RK_PLAN_CAPABILITY_PATH_CLOCK;
        assert(runtime->submit_plan(lost_capability)==RK_ERROR_INVALID_ARGUMENT);
        // Even an initially empty queue needs the complete incoming-path
        // certificate before the locked junction-only admission can succeed.
        auto invalid_interior=lost_policy;
        invalid_interior.required_capabilities&=~RK_PLAN_CAPABILITY_PATH_CLOCK;
        invalid_interior.segments.segments.back().coefficients[0].value[0]=100;
        assert(runtime->submit_plan(invalid_interior)==RK_ERROR_LIMIT);
    }
    {
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        assert(runtime->submit_plan(publication)==RK_OK);
        auto following=publication;following.sequence=2;following.plan_id=12;
        following.start_position[0]=.5;following.start_position[1]=-.5;
        for(auto &segment:following.segments.segments) {
            segment.coefficients[0].value[0]+=.5;
            segment.coefficients[1].value[0]-=.5;
        }
        assert(runtime->submit_plan(following)==RK_OK);
        uint64_t now=0;
        for(unsigned tick=0;tick<1700;++tick) {
            assert(runtime->apply_pending_commands(now)==RK_OK);
            assert(runtime->publish_sample(now+=1'000'000)==RK_OK);
        }
        rk_robot_snapshot state{};state.struct_size=sizeof(state);
        assert(runtime->snapshot_full(state)==RK_OK);
        assert(state.session_state==RK_SESSION_EXECUTING && state.trajectory_time_ns>1'600'000'000);
        assert(state.position[0]>.5 && state.position[1]<-.5);
    }
    for(auto kind:{RK_COMMAND_STOP,RK_COMMAND_ABORT}) {
        auto stopped=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        auto held=std::make_unique<robotkit::RobotRuntime>(*blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count),std::chrono::milliseconds(1));
        assert(stopped->submit_plan(publication)==RK_OK && held->submit_plan(publication)==RK_OK);
        uint64_t now=0;
        auto step=[&]() {
            assert(stopped->apply_pending_commands(now)==RK_OK && held->apply_pending_commands(now)==RK_OK);
            now+=1'000'000;
            assert(stopped->publish_sample(now)==RK_OK && held->publish_sample(now)==RK_OK);
        };
        for(unsigned tick=0;tick<200;++tick)step();
        assert(stopped->submit(lifecycle_command(2,kind))==RK_OK);
        assert(held->submit(lifecycle_command(2,RK_COMMAND_HOLD))==RK_OK);
        for(unsigned tick=0;tick<70;++tick) {
            step();
            rk_robot_snapshot a{},b{};a.struct_size=sizeof(a);b.struct_size=sizeof(b);
            assert(stopped->snapshot_full(a)==RK_OK && held->snapshot_full(b)==RK_OK);
            for(uint32_t joint=0;joint<blueprint->joint_count;++joint)
                assert(a.position[joint]==b.position[joint]);
            if(tick==0)assert(a.session_state==RK_SESSION_STOPPING);
            if(tick==69) {
                assert(!a.trajectory_active && a.session_state==RK_SESSION_IDLE && a.trajectory_queue_depth==0);
                assert(b.trajectory_active && b.session_state==RK_SESSION_HELD);
            }
        }
    }
    mk_trajectory_destroy(trajectory);
}

void stop_braking_uses_segment_degree(const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints) joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    const auto profile = [](double t) {
        if (t <= 0.2) return 0.5 * t;
        const double braking = std::min(t - 0.2, 0.5);
        return 0.1 + 0.5 * braking - 0.5 * braking * braking;
    };
    auto samples = sampled_batch(profile, 700'000'000, 10'000'000, 1);
    auto degree_one = segments_from_samples(samples);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(segment_command(1), degree_one) == RK_OK);
    std::vector<double> positions;
    for (int cycle = 0; cycle < 22; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    for (int cycle = 0; cycle < 120; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(peak_acceleration(positions, 0.01) <= 1.05);

    auto analytic = linear_segment_chunk(0.0, 0.5, 500'000'000);
    analytic.segments[0].degree = 2;
    analytic.segments[0].coefficients[0].value[2] = -0.5;
    analytic.segments[0].coefficients[1].value[2] = 0.5;
    auto analytic_endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto analytic_runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, analytic_endpoint,
        std::chrono::milliseconds(10));
    auto &analytic_runtime = *analytic_runtime_owner;
    timestamp = 0;
    assert(analytic_runtime.submit_segments(segment_command(1), analytic) == RK_OK);
    positions.clear();
    for (int cycle = 0; cycle < 10; ++cycle)
        positions.push_back(apply_cycle(analytic_runtime, timestamp).position[0]);
    assert(analytic_runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    for (int cycle = 0; cycle < 60; ++cycle)
        positions.push_back(apply_cycle(analytic_runtime, timestamp).position[0]);
    assert(peak_acceleration(positions, 0.01) <= 1.05);
}

void ruckig_segment_stop_uses_analytic_braking(
    const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints) {
        joint.max_velocity = (joint.limit_flags |= RK_LIMIT_VELOCITY, 1.0);
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    }
    mk_trajectory_handle trajectory{};
    assert(runtime_fixtures::moving_two(&trajectory) == MK_OK);
    int64_t duration = 0;
    assert(mk_trajectory_duration_ns(trajectory, &duration) == MK_OK);
    int64_t braking_time = -1;
    for (int64_t time = 0; time < duration; time += 10'000'000) {
        mk_trajectory_state state{};
        state.struct_size = sizeof(state);
        assert(mk_trajectory_evaluate(trajectory, time, &state) == MK_OK);
        if (state.acceleration[0] < -0.2 && state.velocity[0] > 0.05) {
            braking_time = time;
            break;
        }
    }
    assert(braking_time >= 0);
    mk_trajectory_state analytic{};
    analytic.struct_size = sizeof(analytic);
    assert(mk_trajectory_evaluate(trajectory, braking_time, &analytic) == MK_OK);
    mk_path_derivative_estimate estimate{};
    estimate.struct_size = sizeof(estimate);
    assert(mk_trajectory_estimate_path_derivatives(trajectory, braking_time,
        10'000'000, &estimate) == MK_OK);
    assert(std::abs(estimate.velocity[0] - analytic.velocity[0]) < 1e-12);
    assert(std::abs(estimate.acceleration[0] - analytic.acceleration[0]) < 1e-12);
    auto chunk = segments_from_native(trajectory);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(segment_command(1), chunk) == RK_OK);
    std::vector<double> positions;
    for (int64_t time = 0; time <= braking_time; time += 10'000'000)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    for (int cycle = 0; cycle < 150; ++cycle)
        positions.push_back(apply_cycle(runtime, timestamp).position[0]);
    assert(peak_acceleration(positions, 0.01) <= 1.05);
    mk_trajectory_destroy(trajectory);
}

void hold_with_compiled_follower(const rk_robot_runtime_blueprint &source) {
    // The compiled model supplies the screw's effective caps; runtime lowering preserves them.
    auto blueprint = source;
    blueprint.joints[0].max_acceleration = (blueprint.joints[0].limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    blueprint.joints[0].max_velocity = (blueprint.joints[0].limit_flags |= RK_LIMIT_VELOCITY, 1.0);
    blueprint.joints[1].max_acceleration = (blueprint.joints[1].limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    blueprint.joints[1].max_velocity = (blueprint.joints[1].limit_flags |= RK_LIMIT_VELOCITY, 1.0);
    blueprint.coupling_count = 1;
    blueprint.couplings[0] = {0, 1, -1.0, 0.0};
    auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    assert(runtime.blueprint().joints[1].max_acceleration == 1.0);
    assert(runtime.blueprint().joints[1].max_velocity == 1.0);
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 212;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.ends_at_rest = 1;
    plan.segments = linear_segment_chunk(0.0, 0.2, 2'000'000'000, 212);
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    for (int step = 0; step < 3; ++step) apply_cycle(runtime, timestamp);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_HOLD)) == RK_OK);
    for (int step = 0; step < 7; ++step) apply_cycle(runtime, timestamp);
    rk_robot_snapshot snapshot{};
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.session_state == RK_SESSION_HELD && snapshot.fault_code == 0);
    assert(std::abs(snapshot.position[1] + snapshot.position[0]) < 1e-9);
}

void native_hold_resume_and_abort(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        blueprint.joints[joint].max_acceleration = (blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
        blueprint.joints[joint].max_velocity = (blueprint.joints[joint].limit_flags |= RK_LIMIT_VELOCITY, 1.0);
    }
    auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 210;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.ends_at_rest = 1;
    plan.segments = linear_segment_chunk(0.0, 0.2, 2'000'000'000, 210);
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    for (int step = 0; step < 3; ++step) apply_cycle(runtime, timestamp);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_HOLD)) == RK_OK);
    for (int step = 0; step < 7; ++step) apply_cycle(runtime, timestamp);
    rk_robot_snapshot snapshot{};
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.session_state == RK_SESSION_HELD);
    assert(snapshot.trajectory_queue_depth > 0);
    const double held_position = snapshot.position[0];
    for (int step = 0; step < 3; ++step) apply_cycle(runtime, timestamp);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(std::abs(snapshot.position[0] - held_position) < 1e-9);
    assert(runtime.submit(lifecycle_command(3, RK_COMMAND_RESUME)) == RK_OK);
    apply_cycle(runtime, timestamp);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.session_state == RK_SESSION_EXECUTING);
    assert(snapshot.mode == RK_ROBOT_MODE_TRACKING);
    for (int step = 0; step < 30; ++step) apply_cycle(runtime, timestamp);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.session_state == RK_SESSION_IDLE);
    assert(std::abs(snapshot.position[0] - 0.4) < 1e-9);

    auto abort_endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto abort_runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, abort_endpoint, std::chrono::milliseconds(100));
    auto &abort_runtime = *abort_runtime_owner;
    plan.sequence = 1;
    plan.plan_id = 211;
    assert(abort_runtime.submit_plan(plan) == RK_OK);
    for (int step = 0; step < 4; ++step) apply_cycle(abort_runtime, timestamp);
    assert(abort_runtime.submit(lifecycle_command(2, RK_COMMAND_ABORT)) == RK_OK);
    std::vector<double> aborted_positions;
    for (int step = 0; step < 8; ++step)
        aborted_positions.push_back(apply_cycle(abort_runtime, timestamp).position[0]);
    for (std::size_t step = 2; step < aborted_positions.size(); ++step)
        assert(std::abs(aborted_positions[step] - 2 * aborted_positions[step - 1] +
            aborted_positions[step - 2]) <= 0.010001);
    assert(abort_runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.trajectory_queue_depth == 0);
    assert(snapshot.safety != RK_SAFETY_FAULT && snapshot.fault_code == 0);
}

void smooth_path_hold_respects_acceleration(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        blueprint.joints[joint].max_acceleration = (blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
        blueprint.joints[joint].max_velocity = (blueprint.joints[joint].limit_flags |= RK_LIMIT_VELOCITY, 1.0);
    }
    for (int hold_after : {3, 14}) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        robotkit::PlanRequest plan{};
        plan.sequence = 1;
        plan.plan_id = 220 + hold_after;
        plan.model_revision = blueprint.revision;
        plan.calibration_revision = blueprint.calibration_revision;
        plan.ends_at_rest = 1;
        plan.segments = linear_segment_chunk(0.0, 0.0, 2'000'000'000, plan.plan_id);
        auto &segment = plan.segments.segments[0];
        segment.degree = 5;
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            const double sign = joint == 0 ? 1.0 : -1.0;
            segment.coefficients[joint].value[3] = sign * 0.5;
            segment.coefficients[joint].value[4] = sign * -0.375;
            segment.coefficients[joint].value[5] = sign * 0.075;
        }
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        std::vector<double> positions;
        for (int step = 0; step < hold_after; ++step)
            positions.push_back(apply_cycle(runtime, timestamp).position[0]);
        assert(runtime.submit(lifecycle_command(2, RK_COMMAND_HOLD)) == RK_OK);
        for (int step = 0; step < 15; ++step)
            positions.push_back(apply_cycle(runtime, timestamp).position[0]);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.session_state == RK_SESSION_HELD);
        for (std::size_t step = 2; step < positions.size(); ++step)
            assert(std::abs(positions[step] - 2 * positions[step - 1] +
                positions[step - 2]) <= 0.010001);
        const double held = snapshot.position[0];
        apply_cycle(runtime, timestamp);
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(std::abs(snapshot.position[0] - held) < 1e-9);
        assert(runtime.submit(lifecycle_command(3, RK_COMMAND_RESUME)) == RK_OK);
        positions.clear();
        positions.push_back(held);
        for (int step = 0; step < 35; ++step)
            positions.push_back(apply_cycle(runtime, timestamp).position[0]);
        for (std::size_t step = 2; step < positions.size(); ++step)
            assert(std::abs(positions[step] - 2 * positions[step - 1] +
                positions[step - 2]) <= 0.010001);
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.session_state == RK_SESSION_IDLE);
        assert(std::abs(snapshot.position[0] - 0.4) < 1e-8);
    }
}

void plan_end_braking_stays_on_path(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (auto &joint : blueprint.joints) {
        joint.max_velocity = (joint.limit_flags |= RK_LIMIT_VELOCITY, 1.0);
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
    }
    mk_trajectory_handle native{};
    assert(runtime_fixtures::rest_short_two(&native) == MK_OK);
    auto ruckig = segments_from_native(native);
    int64_t ruckig_duration = 0;
    assert(mk_trajectory_duration_ns(native, &ruckig_duration) == MK_OK);
    mk_trajectory_destroy(native);
    for (bool smooth : {false, true}) {
        const auto duration_ns = smooth ? static_cast<uint64_t>(ruckig_duration) :
            1'000'000'000ULL;
        const double final_position = smooth ? 0.25 : 0.2;
        for (auto command : {RK_COMMAND_HOLD, RK_COMMAND_STOP, RK_COMMAND_ABORT}) {
            for (uint64_t remaining_ns : {300'000'000ULL, 200'000'000ULL,
                                          100'000'000ULL}) {
                auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
                auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint,
                    std::chrono::milliseconds(100));
                auto &runtime = *runtime_owner;
                robotkit::PlanRequest plan{};
                plan.sequence = 1;
                plan.plan_id = 300;
                plan.model_revision = blueprint.revision;
                plan.calibration_revision = blueprint.calibration_revision;
                plan.ends_at_rest = 1;
                plan.segments = smooth ? ruckig :
                    linear_segment_chunk(0.0, 0.2, duration_ns, 300);
                assert(runtime.submit_plan(plan) == RK_OK);
                uint64_t timestamp = 0;
                while (true) {
                    rk_robot_snapshot snapshot{};
                    assert(runtime.snapshot_full(snapshot) == RK_OK);
                    if (snapshot.trajectory_active &&
                        snapshot.trajectory_time_ns + remaining_ns >= duration_ns)
                        break;
                    apply_cycle(runtime, timestamp);
                }
                assert(runtime.submit(lifecycle_command(2, command)) == RK_OK);
                for (int step = 0; step < 40; ++step) {
                    const auto state = apply_cycle(runtime, timestamp);
                    assert(state.position[0] <= final_position + 1e-9);
                    assert(state.position[1] >= -final_position - 1e-9);
                    assert(state.safety != RK_SAFETY_FAULT);
                }
            }
        }
    }
    for (auto command : {RK_COMMAND_HOLD, RK_COMMAND_STOP, RK_COMMAND_ABORT}) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint,
            std::chrono::milliseconds(10));
        auto &runtime = *runtime_owner;
        robotkit::PlanRequest plan{};
        plan.sequence = 1;
        plan.plan_id = 301;
        plan.model_revision = blueprint.revision;
        plan.calibration_revision = blueprint.calibration_revision;
        plan.ends_at_rest = 0;
        plan.segments = linear_segment_chunk(0.0, 0.2, 1'000'000'000, 301);
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        for (int step = 0; step < 99; ++step) apply_cycle(runtime, timestamp);
        assert(runtime.submit(lifecycle_command(2, command)) == RK_OK);
        double furthest = 0.0;
        for (int step = 0; step < 100; ++step)
            furthest = std::max(furthest, apply_cycle(runtime, timestamp).position[0]);
        assert(furthest > 0.2 + 1e-6);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.safety == RK_SAFETY_READY);
    }
    {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint,
            std::chrono::milliseconds(10));
        auto &runtime = *runtime_owner;
        robotkit::PlanRequest plan{};
        plan.sequence = 1;
        plan.plan_id = 302;
        plan.model_revision = blueprint.revision;
        plan.calibration_revision = blueprint.calibration_revision;
        plan.ends_at_rest = 1;
        plan.segments = linear_segment_chunk(0.0, 0.2, 1'000'000'000, 302);
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        for (int step = 0; step < 95; ++step) apply_cycle(runtime, timestamp);
        assert(runtime.submit(lifecycle_command(2, RK_COMMAND_ABORT)) == RK_OK);
        for (int step = 0; step < 30; ++step)
            assert(apply_cycle(runtime, timestamp).position[0] <= 0.2 + 1e-9);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.safety == RK_SAFETY_READY);
        assert(std::abs(snapshot.position[0] - 0.2) < 1e-9);
    }
}

void plan_end_does_not_restore_earlier_targets(const rk_robot_runtime_blueprint &blueprint) {
    // Position targets place the robot, then a plan moves it on. When the
    // plan ends the robot must stay at the plan's end, not return to the
    // targets it held before.
    auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    auto placed = velocity_batch(1, {{0, 0.0}, {1, 0.0}});
    placed.targets[0].mode = RK_TARGET_POSITION;
    placed.targets[0].target = 0.2;
    placed.targets[1].mode = RK_TARGET_POSITION;
    placed.targets[1].target = -0.2;
    assert(runtime.submit(placed) == RK_OK);
    apply_cycle(runtime, timestamp);
    robotkit::PlanRequest plan{};
    plan.sequence = 2;
    plan.plan_id = 1;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.start_position[0] = 0.2;
    plan.start_position[1] = -0.2;
    plan.ends_at_rest = 1;
    plan.segments = sampled_batch([](double t) { return 0.2 + 2.0 * t; }, 100'000'000, 10'000'000, 1);
    assert(runtime.submit_plan(plan) == RK_OK);
    rk_robot_state state{};
    for (int cycle = 0; cycle < 40; ++cycle) {
        assert(runtime.apply_pending_commands() == RK_OK);
        assert(runtime.publish_sample(timestamp += 10'000'000) == RK_OK);
        state.struct_size = sizeof(state);
        assert(runtime.snapshot(state) == RK_OK);
    }
    assert(std::abs(state.position[0] - 0.4) < 1e-9);
    assert(std::abs(state.position[1] + 0.4) < 1e-9);
    assert(state.trajectory_active == 0);
    // The snapshot names where the next plan must start.
    rk_robot_snapshot snapshot{};
    snapshot.struct_size = sizeof(snapshot);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(std::abs(snapshot.setpoint_position[0] - 0.4) < 1e-9);
    assert(std::abs(snapshot.setpoint_position[1] + 0.4) < 1e-9);
}

void expired_velocity_targets_brake_within_limits(const rk_robot_runtime_blueprint &blueprint) {
    // Joint 0 brakes at 2 rad/s^2; joint 1 has no acceleration limit.
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    limited.joints[0].max_acceleration = (limited.joints[0].limit_flags |= RK_LIMIT_ACCELERATION, 2.0);
    limited.joints[1].max_acceleration = (limited.joints[1].limit_flags &= ~RK_LIMIT_ACCELERATION, 0.0);
    auto endpoint = std::make_shared<EchoEndpoint>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 10'000'000;
    assert(runtime.publish_sample(timestamp) == RK_OK);
    auto emitted = [&](uint32_t joint) {
        const auto &command = endpoint->last_command;
        for (uint32_t index = 0; index < command.target_count; ++index)
            if (command.targets[index].joint == joint) {
                assert(command.targets[index].mode == RK_TARGET_VELOCITY);
                return command.targets[index].target;
            }
        assert(false && "joint target missing");
        return 0.0;
    };
    auto cycle = [&] {
        assert(runtime.apply_pending_commands() == RK_OK);
        assert(runtime.publish_sample(timestamp += 10'000'000) == RK_OK);
    };
    auto fault_code = [&] {
        rk_robot_snapshot snapshot{};
        snapshot.struct_size = sizeof(snapshot);
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.safety == RK_SAFETY_READY);
        return snapshot.fault_code;
    };

    // Lapses 50 ms after the sample it was sent against, then brakes 0.02 per period.
    auto streamed = velocity_batch(1, {{0, 1.0}, {1, 0.5}});
    streamed.expires_at_ns = timestamp + 50'000'000;
    assert(runtime.submit(streamed) == RK_OK);
    int running = 0;
    for (;;) {
        cycle();
        if (emitted(0) != 1.0) break;
        assert(emitted(1) == 0.5 && fault_code() == 0);
        ++running;
        assert(running < 10);
    }
    assert(running == 5);
    assert(std::abs(emitted(0) - 0.98) < 1e-12 && emitted(1) == 0.0);
    assert(fault_code() == RK_FAULT_COMMAND_EXPIRED);
    double previous = emitted(0);
    int braking = 1;
    while (emitted(0) != 0.0) {
        cycle();
        assert(previous - emitted(0) <= 0.02 + 1e-12 && emitted(0) >= 0.0);
        previous = emitted(0);
        ++braking;
        assert(braking < 100);
    }
    assert(braking == 50);
    for (int hold = 0; hold < 20; ++hold) {
        cycle();
        assert(emitted(0) == 0.0 && emitted(1) == 0.0);
    }

    // A batch without a deadline runs on and clears the diagnostic.
    assert(runtime.submit(velocity_batch(2, {{0, -0.3}})) == RK_OK);
    for (int held = 0; held < 100; ++held) {
        cycle();
        assert(emitted(0) == -0.3);
    }
    assert(fault_code() == 0);

    // A deadline already past lapses at once; a later target replaces a lapsed one.
    auto late = velocity_batch(3, {{0, -0.8}});
    late.expires_at_ns = timestamp - 1;
    assert(runtime.submit(late) == RK_OK);
    cycle();
    assert(std::abs(emitted(0) + 0.78) < 1e-12);
    auto renewed = velocity_batch(4, {{0, 0.4}});
    renewed.expires_at_ns = timestamp + 1'000'000'000;
    assert(runtime.submit(renewed) == RK_OK);
    for (int held = 0; held < 20; ++held) {
        cycle();
        assert(emitted(0) == 0.4);
    }
    assert(fault_code() == 0);
}

void trajectory_drive_endpoints_join_through_hold_resume_and_stop(
        const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto bounded_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &bounded = *bounded_storage;
    for (uint32_t joint = 0; joint < bounded.joint_count; ++joint)
        bounded.joints[joint].max_acceleration = 0.2;
    auto endpoint = std::make_shared<EchoEndpoint>(bounded.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(bounded, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    robotkit::SegmentBatch batch{};
    auto &segment = batch.segments.emplace_back();
    segment.duration_ns = 2'000'000'000;
    segment.degree = 3;
    segment.joint_count = bounded.joint_count;
    for (uint32_t joint = 0; joint < bounded.joint_count; ++joint) {
        const double sign = joint == 0 ? 1.0 : -1.0;
        segment.coefficients[joint].value[2] = 0.0;
        segment.coefficients[joint].value[3] = sign * 0.01;
    }
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 80;
    plan.model_revision = bounded.revision;
    plan.calibration_revision = bounded.calibration_revision;
    plan.segments = batch;
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    rk_robot_command previous{};
    for (int cycle = 0; cycle < 150; ++cycle) {
        if (cycle == 5) {
            auto replacement = plan;
            replacement.sequence = 2;
            replacement.plan_id = 81;
            replacement.replace_after_plan_id = 80;
            replacement.replace_after_time_ns = 200'000'000;
            auto &next = replacement.segments.segments[0];
            next.duration_ns = 1'800'000'000;
            for (uint32_t joint = 0; joint < bounded.joint_count; ++joint) {
                const double sign = joint == 0 ? 1.0 : -1.0;
                replacement.start_position[joint] = sign * 0.00008;
                replacement.start_velocity[joint] = sign * 0.0012;
                replacement.start_acceleration[joint] = sign * 0.012;
                next.coefficients[joint].value[0] = replacement.start_position[joint];
                next.coefficients[joint].value[1] = replacement.start_velocity[joint];
                next.coefficients[joint].value[2] = sign * 0.006;
            }
            assert(runtime.submit_plan(replacement) == RK_OK);
        }
        if (cycle == 10) assert(runtime.submit(lifecycle_command(3, RK_COMMAND_HOLD)) == RK_OK);
        if (cycle == 40) assert(runtime.submit(lifecycle_command(4, RK_COMMAND_RESUME)) == RK_OK);
        if (cycle == 70) assert(runtime.submit(lifecycle_command(5, RK_COMMAND_STOP)) == RK_OK);
        apply_cycle(runtime, timestamp);
        const auto &command = endpoint->last_command;
        if (previous.reference_duration > 0.0 && command.reference_duration > 0.0)
            for (uint32_t joint = 0; joint < bounded.joint_count; ++joint) {
                assert(std::abs(command.targets[joint].target - previous.reference_end_position[joint]) < 1e-10);
                assert(std::abs(command.servos[joint].velocity - previous.reference_end_velocity[joint]) < 1e-10);
            }
        previous = command;
    }
}

void trajectory_drive_endpoints_join_at_queue_exhaustion(
        const rk_robot_runtime_blueprint &blueprint) {
    for (bool stop : {false, true}) {
        // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
        auto bounded_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
        auto &bounded = *bounded_storage;
        for (uint32_t joint = 0; joint < bounded.joint_count; ++joint)
            bounded.joints[joint].max_acceleration = 1.0;
        auto endpoint = std::make_shared<EchoEndpoint>(bounded.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(bounded, endpoint, std::chrono::milliseconds(10));
        auto &runtime = *runtime_owner;
        robotkit::PlanRequest plan{};
        plan.sequence = 1;
        plan.plan_id = 90;
        plan.model_revision = bounded.revision;
        plan.calibration_revision = bounded.calibration_revision;
        plan.ends_at_rest = false;
        auto &segment = plan.segments.segments.emplace_back();
        segment.duration_ns = 100'000'000;
        segment.degree = 1;
        segment.joint_count = bounded.joint_count;
        for (uint32_t joint = 0; joint < bounded.joint_count; ++joint)
            segment.coefficients[joint].value[1] = 1.0;
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        rk_robot_command previous{};
        for (int cycle = 0; cycle < 150; ++cycle) {
            if (stop && cycle == 6)
                assert(runtime.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
            apply_cycle(runtime, timestamp);
            const auto &command = endpoint->last_command;
            if (previous.reference_duration > 0.0 && command.target_count > 0)
                for (uint32_t joint = 0; joint < bounded.joint_count; ++joint) {
                    assert(std::abs(command.targets[joint].target - previous.reference_end_position[joint]) < 1e-10);
                    assert(std::abs(command.servos[joint].velocity - previous.reference_end_velocity[joint]) < 1e-10);
                }
            previous = command;
        }
    }
}

} // namespace runtime_tests
