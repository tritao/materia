#include "runtime_tests.hpp"

#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <future>
#include <memory>
#include <thread>
#include <utility>
#include <vector>

namespace runtime_tests {

namespace {

class QueueExecutingEndpoint final : public robotkit::RobotEndpoint {
public:
    int plans = 0;
    int sampled_targets = 0;
    robotkit::PlanRequest received_plan;
    rk_robot_runtime_blueprint received_blueprint{};
    bool executes_trajectory_queue() const noexcept override { return true; }
    std::atomic<bool> block_preparation{false},preparing{false},release_preparation{false};
    int holds=0;
    struct Preparation final : robotkit::DevicePlanPreparation {
        QueueExecutingEndpoint &endpoint;
        std::shared_ptr<const robotkit::PlanRequest> plan;
        rk_robot_runtime_blueprint blueprint;
        Preparation(QueueExecutingEndpoint &e,std::shared_ptr<const robotkit::PlanRequest> p,
            const rk_robot_runtime_blueprint &b):endpoint(e),plan(std::move(p)),blueprint(b) {}
        rk_result prepare() override {
            endpoint.preparing=true;
            const auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(2);
            while(endpoint.block_preparation && !endpoint.release_preparation) {
                if(std::chrono::steady_clock::now()>=deadline)return RK_ERROR_BACKEND;
                std::this_thread::yield();
            }
            return RK_OK;
        }
    };
    rk_result capture_device_plan(std::shared_ptr<const robotkit::PlanRequest> plan,uint64_t,
        uint64_t,const rk_robot_runtime_blueprint &blueprint,
        std::shared_ptr<robotkit::DevicePlanPreparation> &out) override {
        out=std::make_shared<Preparation>(*this,std::move(plan),blueprint);
        return RK_OK;
    }
    rk_result submit_prepared_device_plan(const std::shared_ptr<robotkit::DevicePlanPreparation> &opaque,
        uint64_t,uint64_t,uint64_t,const rk_robot_runtime_blueprint &) override {
        const auto p=std::dynamic_pointer_cast<Preparation>(opaque);assert(p);
        received_plan=*p->plan;received_blueprint=p->blueprint;++plans;
        return RK_OK;
    }
    rk_result apply(const rk_robot_command &command) override {
        if (command.kind == RK_COMMAND_JOINT_TARGETS) ++sampled_targets;
        if (command.kind == RK_COMMAND_HOLD) ++holds;
        return RK_OK;
    }
    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.joint_count = 2;
        state.source_timestamp_ns = timestamp_ns;
        state.active_plan_id = 99;
        state.committed_until_ns = 250'000'000;
        return RK_OK;
    }
};

class OffsetEndpoint final : public robotkit::RobotEndpoint {
public:
    explicit OffsetEndpoint(double offset) : offset_(offset) {}
    void set_offset(double offset) { offset_ = offset; }
    rk_result apply(const rk_robot_command &command) override {
        for (uint32_t index = 0; index < command.target_count; ++index)
            if (command.targets[index].mode == RK_TARGET_POSITION)
                commanded_[command.targets[index].joint] = command.targets[index].target;
        return RK_OK;
    }
    rk_result sample(uint64_t timestamp_ns, rk_robot_state &state) override {
        state.struct_size = sizeof(state);
        state.source_timestamp_ns = timestamp_ns;
        state.joint_count = 2;
        state.position[0] = commanded_[0] + offset_;
        state.position[1] = commanded_[1];
        return RK_OK;
    }
private:
    double offset_ = 0.0;
    double commanded_[2]{};
};

robotkit::SegmentBatch cubic_plan_chunk(uint64_t tag) {
    auto chunk = linear_segment_chunk(0.0, 0.0, 1'000'000'000, tag);
    chunk.segments[0].degree = 3;
    chunk.segments[0].coefficients[0].value[3] = 1.0;
    chunk.segments[0].coefficients[1].value[3] = -1.0;
    return chunk;
}

robotkit::SegmentBatch replacement_plan_chunk(uint64_t tag) {
    auto chunk = linear_segment_chunk(0.125, 0.75, 500'000'000, tag);
    chunk.segments[0].degree = 3;
    chunk.segments[0].coefficients[0].value[2] = 1.5;
    chunk.segments[0].coefficients[0].value[3] = -1.0;
    chunk.segments[0].coefficients[1].value[2] = -1.5;
    chunk.segments[0].coefficients[1].value[3] = 1.0;
    return chunk;
}

} // namespace

void stated_drive_jerk_controls_admission(const rk_robot_runtime_blueprint &source) {
    for(bool incoming_unchecked:{false,true}) {
        auto blueprint=std::make_unique<rk_robot_runtime_blueprint>(source);
        for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
            blueprint->joints[joint].max_jerk=1;
            blueprint->joints[joint].limit_flags|=RK_LIMIT_JERK;
        }
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint);
        robotkit::PlanRequest first{};first.sequence=1;first.plan_id=30;
        first.model_revision=blueprint->revision;first.calibration_revision=blueprint->calibration_revision;
        first.required_capabilities=RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
        first.flags=RK_PLAN_JERK_UNCHECKED;
        first.segments=linear_segment_chunk(0,0,1'000'000'000,30);
        assert(runtime->submit_plan(first)==RK_OK);
        auto second=first;second.sequence=2;second.plan_id=31;
        second.flags=incoming_unchecked?RK_PLAN_JERK_UNCHECKED:0;
        second.segments=cubic_plan_chunk(31);
        for(auto &coefficient:second.segments.segments[0].coefficients)coefficient.value[3]*=.25;
        // An unchecked prefix must not mask the checked incoming jerk (1.5).
        assert(runtime->submit_plan(second)==(incoming_unchecked?RK_OK:RK_ERROR_LIMIT));
    }
    for(bool first_unchecked:{false,true}) {
        auto blueprint=std::make_unique<rk_robot_runtime_blueprint>(source);
        for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
            blueprint->joints[joint].max_jerk=10;
            blueprint->joints[joint].limit_flags|=RK_LIMIT_JERK;
        }
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint);
        robotkit::PlanRequest first{};first.sequence=1;first.plan_id=20;
        first.model_revision=blueprint->revision;first.calibration_revision=blueprint->calibration_revision;
        first.required_capabilities=RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
        first.flags=first_unchecked?RK_PLAN_JERK_UNCHECKED:0;
        first.segments=linear_segment_chunk(0,0,1'000'000'000,20);
        assert(runtime->submit_plan(first)==RK_OK);
        auto second=first;second.sequence=2;second.plan_id=21;second.flags=RK_PLAN_JERK_UNCHECKED;
        second.segments.tag=21;second.segments.segments[0].degree=2;
        for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
            const auto acceleration=joint==0?.1:-.1;
            second.start_acceleration[joint]=acceleration;
            second.segments.segments[0].coefficients[joint].value[2]=acceleration/2;
        }
        assert(runtime->submit_plan(second)==RK_OK);
    }
    for(bool unchecked:{false,true}) {
        auto blueprint=std::make_unique<rk_robot_runtime_blueprint>(source);
        for(uint32_t joint=0;joint<blueprint->joint_count;++joint) {
            blueprint->joints[joint].max_jerk=10;
            blueprint->joints[joint].limit_flags|=RK_LIMIT_JERK;
        }
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint);
        robotkit::PlanRequest plan{};plan.sequence=1;plan.plan_id=10;
        plan.model_revision=blueprint->revision;plan.calibration_revision=blueprint->calibration_revision;
        plan.required_capabilities=RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
        plan.flags=unchecked?RK_PLAN_JERK_UNCHECKED:0;
        plan.segments=linear_segment_chunk(0,0,1'000'000'000,10);
        auto second=plan.segments.segments.front();second.time_from_start_ns=1'000'000'000;
        second.degree=2;second.coefficients[0].value[2]=.05;second.coefficients[1].value[2]=-.05;
        plan.segments.segments.push_back(second);
        assert(runtime->submit_plan(plan)==(unchecked?RK_OK:RK_ERROR_LIMIT));
    }
    for(unsigned scenario=0;scenario<4;++scenario) {
        auto blueprint=std::make_unique<rk_robot_runtime_blueprint>(source);
        blueprint->joints[0].max_jerk=scenario==3?1:scenario==2?.5:0;
        if(scenario)blueprint->joints[0].limit_flags|=RK_LIMIT_JERK;
        auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint->joint_count);
        auto runtime=std::make_unique<robotkit::RobotRuntime>(*blueprint,endpoint);
        robotkit::PlanRequest plan{};
        plan.sequence=1;plan.plan_id=11;
        plan.model_revision=blueprint->revision;
        plan.calibration_revision=blueprint->calibration_revision;
        plan.required_capabilities=RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
        // Explicit TOPP-RA compatibility leaves jerk unchecked; V/A remain enforced.
        plan.flags=RK_PLAN_JERK_UNCHECKED;
        plan.segments=cubic_plan_chunk(11);
        for(auto& c:plan.segments.segments[0].coefficients)c.value[3]*=.125;
        const auto expected=RK_OK;
        assert(runtime->submit_plan(plan)==expected);
    }
}

void plan_submission_checks_and_replacement(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    blueprint.revision = 42;
    blueprint.calibration_revision = 7;
    blueprint.commit_lead_ns = 250'000'000;
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
    auto &runtime = *runtime_owner;
    auto first = cubic_plan_chunk(11);
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 11;
    plan.model_revision = 42;
    plan.calibration_revision = 7;
    plan.segments = first;
    plan.start_position[0] = 0.0;
    plan.start_position[1] = 0.0;
    assert(robotkit::validate_plan_for_blueprint(plan, blueprint) == RK_OK);
    plan.model_revision = 41;
    assert(runtime.submit_plan(plan) == RK_ERROR_MODEL_MISMATCH);
    rk_robot_snapshot rejected_snapshot{};
    assert(runtime.snapshot_full(rejected_snapshot) == RK_OK);
    assert(rejected_snapshot.trajectory_queue_depth == 0);
    plan.model_revision = 42;
    plan.calibration_revision = 6;
    assert(runtime.submit_plan(plan) == RK_ERROR_MODEL_MISMATCH);
    plan.calibration_revision = 7;
    plan.required_capabilities = 0x80000000u;
    assert(runtime.submit_plan(plan) == RK_ERROR_UNSUPPORTED);
    plan.required_capabilities = RK_PLAN_CAPABILITY_EVENTS;
    // An event-capable plan still needs a declared output channel.
    plan.events.resize(1);
    plan.events[0].time_ns = 0;
    std::strcpy(plan.events[0].channel, "sprayer.flow");
    plan.events[0].value.kind = RK_EVENT_DIGITAL;
    plan.events[0].value.digital = 1;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_ARGUMENT);
    plan.events.resize(0);
    plan.required_capabilities = 0;
    plan.start_position[0] = 0.1;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
    plan.start_position[0] = 0.0;
    plan.required_capabilities = RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
    assert(runtime.submit_plan(plan) == RK_OK);
    rk_robot_snapshot snapshot{};
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.active_plan_id == 11 && snapshot.trajectory_queue_depth == 1);
    uint64_t timestamp = 0;
    apply_cycle(runtime, timestamp);
    apply_cycle(runtime, timestamp);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.committed_until_ns == 350'000'000);
    assert(snapshot.queue_end_time_ns == 1'000'000'000);
    assert(snapshot.session_state == RK_SESSION_EXECUTING);
    auto replacement = replacement_plan_chunk(12);
    plan.sequence = 2;
    plan.plan_id = 12;
    plan.segments = replacement;
    plan.replace_after_plan_id = 11;
    plan.replace_after_time_ns = 200'000'000;
    plan.start_position[0] = 0.008;
    plan.start_position[1] = -0.008;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.active_plan_id == 11 && snapshot.queue_end_time_ns == 1'000'000'000);
    plan.replace_after_time_ns = 500'000'000;
    plan.start_position[0] = 0.125;
    plan.start_position[1] = -0.125;
    plan.start_velocity[0] = 0.75;
    plan.start_velocity[1] = -0.75;
    plan.start_acceleration[0] = 3.0;
    plan.start_acceleration[1] = -3.0;
    assert(runtime.submit_plan(plan) == RK_OK);
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.queue_end_time_ns == 1'000'000'000);
    auto state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.008) < 1e-12);
    state = apply_cycle(runtime, timestamp);
    assert(std::abs(state.position[0] - 0.027) < 1e-12);
}

void device_queue_endpoint_does_not_receive_sampled_targets(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<QueueExecutingEndpoint>();
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 99;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.segments = cubic_plan_chunk(99);
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    apply_cycle(runtime, timestamp);
    apply_cycle(runtime, timestamp);
    assert(endpoint->plans == 1);
    assert(endpoint->sampled_targets == 0);
    rk_robot_snapshot snapshot{};
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.active_plan_id == 99 && snapshot.committed_until_ns == 250'000'000);
}

void device_preparation_does_not_block_operator_dispatch(const rk_robot_runtime_blueprint &source) {
    auto blueprint=source;
    for(auto &joint:blueprint.joints) {
        joint.max_velocity=2;joint.max_acceleration=20;joint.max_jerk=1000;
        joint.limit_flags|=RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK;
    }
    auto endpoint=std::make_shared<QueueExecutingEndpoint>();
    robotkit::RobotRuntime runtime(blueprint,endpoint,std::chrono::milliseconds(10));
    robotkit::PlanRequest plan{};plan.sequence=1;plan.plan_id=99;
    plan.model_revision=blueprint.revision;plan.calibration_revision=blueprint.calibration_revision;
    plan.segments=cubic_plan_chunk(99);
    for(auto &segment:plan.segments.segments)for(auto &row:segment.coefficients)row={};
    plan.ends_at_rest=1;plan.path_clock={60,0,1'000'000'000,.01};
    plan.required_capabilities=RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE|RK_PLAN_CAPABILITY_PATH_CLOCK;
    assert(runtime.submit_plan(plan)==RK_OK);
    endpoint->preparing=false;endpoint->block_preparation=true;
    plan.sequence=2;plan.plan_id=100;
    auto worker=std::async(std::launch::async,[&]{return runtime.submit_plan(plan);});
    const auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(1);
    while(!endpoint->preparing && std::chrono::steady_clock::now()<deadline)std::this_thread::yield();
    assert(endpoint->preparing);
    auto owner=std::async(std::launch::async,[&] {
        const auto hold=lifecycle_command(3,RK_COMMAND_HOLD);
        const auto result=runtime.submit(hold);
        uint64_t timestamp=0;apply_cycle(runtime,timestamp);
        return result;
    });
    const bool dispatched=owner.wait_for(std::chrono::milliseconds(100))==std::future_status::ready;
    // Release even on failure so the regression terminates without deadlock.
    endpoint->release_preparation=true;
    assert(owner.get()==RK_OK);const auto submitted=worker.get();
    assert(dispatched && endpoint->holds==1);
    assert(submitted==RK_ERROR_STALE_COMMAND && endpoint->plans==1);
}

void plan_events_follow_path_clock(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint)
        blueprint.joints[joint].max_acceleration = (blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION, 100.0);
    blueprint.channel_count = 1;
    std::strcpy(blueprint.channels[0].id, "sprayer.flow");
    blueprint.channels[0].kind = RK_EVENT_DIGITAL;
    blueprint.channels[0].safe_value.kind = RK_EVENT_DIGITAL;
    blueprint.channels[0].safe_value.digital = 0;
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 100;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.required_capabilities = RK_PLAN_CAPABILITY_EVENTS;
    plan.segments = cubic_plan_chunk(100);
    plan.events.resize(2);
    std::strcpy(plan.events[0].channel, "sprayer.flow");
    plan.events[0].time_ns = 0;
    plan.events[0].value.kind = RK_EVENT_DIGITAL;
    plan.events[0].value.digital = 1;
    plan.events[0].hold_policy = RK_EVENT_RESTORE_ON_RESUME;
    plan.events[1] = plan.events[0];
    plan.events[1].time_ns = 200'000'000;
    plan.events[1].value.digital = 0;
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    apply_cycle(runtime, timestamp);
    rk_event_record_batch records{};
    records.struct_size = sizeof(records);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == 1 && records.records[0].cause == RK_EVENT_SCHEDULED);
    assert(records.records[0].scheduled_time_ns == 0);
    for (int cycle = 0; cycle < 10; ++cycle) apply_cycle(runtime, timestamp);
    assert(runtime.submit(lifecycle_command(2, RK_COMMAND_HOLD)) == RK_OK);
    apply_cycle(runtime, timestamp);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == 1 && records.records[0].cause == RK_EVENT_HOLD_SAFE);
    for (int cycle = 0; cycle < 40; ++cycle) apply_cycle(runtime, timestamp);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == 0);
    assert(runtime.submit(lifecycle_command(3, RK_COMMAND_RESUME)) == RK_OK);
    apply_cycle(runtime, timestamp);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == 1 && records.records[0].cause == RK_EVENT_RESUME_RESTORE);
    for (int cycle = 0; cycle < 40; ++cycle) apply_cycle(runtime, timestamp);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == 1 && records.records[0].scheduled_time_ns == 200'000'000);
    assert(records.records[0].applied_owner_time_ns >= records.records[0].scheduled_time_ns);
}

// A certified on-path brake finishes before HOLD changes process latches. This
// must also work once its queue is empty, without a second motion clock brake.
void completed_plan_rest_preserves_hold_process_latches(const rk_robot_runtime_blueprint &source) {
    auto blueprint=source;blueprint.channel_count=3;
    const char* channels[]={"keep","safe","restore"};
    for(uint32_t i=0;i<3;++i) {
        std::strcpy(blueprint.channels[i].id,channels[i]);
        blueprint.channels[i].kind=RK_EVENT_DIGITAL;
        blueprint.channels[i].safe_value.kind=RK_EVENT_DIGITAL;
        blueprint.channels[i].safe_value.digital=0;
    }
    for(uint32_t joint=0;joint<blueprint.joint_count;++joint) {
        blueprint.joints[joint].limit_flags|=RK_LIMIT_ACCELERATION;
        blueprint.joints[joint].max_acceleration=100;
    }
    auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    robotkit::RobotRuntime runtime(blueprint,endpoint,std::chrono::milliseconds(10));
    robotkit::PlanRequest plan{};plan.sequence=1;plan.plan_id=100;
    plan.model_revision=blueprint.revision;plan.calibration_revision=blueprint.calibration_revision;
    plan.required_capabilities=RK_PLAN_CAPABILITY_EVENTS;plan.ends_at_rest=true;
    plan.segments=linear_segment_chunk(0,0,100'000'000,100);
    plan.segments.segments[0].degree=3;
    for(uint32_t channel=0;channel<3;++channel) {
        rk_timed_event event{};
        std::strcpy(event.channel,channels[channel]);event.value.kind=RK_EVENT_DIGITAL;event.value.digital=1;
        event.hold_policy=static_cast<rk_event_hold_policy>(channel);plan.events.push_back(event);
    }
    assert(runtime.submit_plan(plan)==RK_OK);
    uint64_t timestamp=0;for(int tick=0;tick<13;++tick)apply_cycle(runtime,timestamp);
    rk_robot_snapshot snapshot{};snapshot.struct_size=sizeof(snapshot);
    assert(runtime.snapshot_full(snapshot)==RK_OK);
    assert(!snapshot.trajectory_active && snapshot.session_state==RK_SESSION_IDLE);
    rk_event_record_batch records{};records.struct_size=sizeof(records);
    assert(runtime.poll_events(records)==RK_OK && records.count==3);
    assert(runtime.submit(lifecycle_command(2,RK_COMMAND_HOLD))==RK_OK);
    apply_cycle(runtime,timestamp);
    assert(runtime.snapshot_full(snapshot)==RK_OK);
    assert(!snapshot.trajectory_active && snapshot.session_state==RK_SESSION_HELD);
    assert(runtime.poll_events(records)==RK_OK && records.count==2);
    for(uint32_t i=0;i<records.count;++i)assert(records.records[i].cause==RK_EVENT_HOLD_SAFE);
    for(uint32_t channel=0;channel<3;++channel) {
        rk_event_value value{};assert(runtime.channel_value(channels[channel],value)==RK_OK);
        assert(value.digital==(channel==0?1u:0u));
    }
    assert(runtime.submit(lifecycle_command(3,RK_COMMAND_RESUME))==RK_OK);
    apply_cycle(runtime,timestamp);
    assert(runtime.snapshot_full(snapshot)==RK_OK);
    assert(!snapshot.trajectory_active && snapshot.session_state==RK_SESSION_IDLE);
    assert(runtime.poll_events(records)==RK_OK && records.count==1);
    assert(records.records[0].cause==RK_EVENT_RESUME_RESTORE);
    for(uint32_t channel=0;channel<3;++channel) {
        rk_event_value value{};assert(runtime.channel_value(channels[channel],value)==RK_OK);
        assert(value.digital==(channel==1?0u:1u));
    }
    // Resuming idle process state must not leave the next certified path frozen.
    plan.sequence=4;plan.plan_id=101;plan.events.clear();
    auto& segment=plan.segments.segments[0];segment.degree=5;
    segment.coefficients[0].value[3]=1;segment.coefficients[0].value[4]=-15;segment.coefficients[0].value[5]=60;
    assert(runtime.submit_plan(plan)==RK_OK);
    for(int tick=0;tick<13;++tick)apply_cycle(runtime,timestamp);
    rk_robot_state state{};assert(runtime.snapshot(state)==RK_OK);
    assert(std::abs(state.position[0]-1e-4)<1e-10);
    // A direct velocity command invalidates the completed-plan rest witness.
    rk_robot_command velocity=lifecycle_command(5,RK_COMMAND_JOINT_TARGETS);
    velocity.target_count=1;velocity.targets[0].joint=0;velocity.targets[0].mode=RK_TARGET_VELOCITY;
    velocity.targets[0].target=.1;
    assert(runtime.submit(velocity)==RK_OK);apply_cycle(runtime,timestamp);
    assert(runtime.submit(lifecycle_command(6,RK_COMMAND_HOLD))==RK_OK);
    assert(runtime.apply_pending_commands()==RK_ERROR_INVALID_STATE);
}

void plan_event_records_report_overflow(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    blueprint.channel_count = 1;
    std::strcpy(blueprint.channels[0].id, "sprayer.flow");
    blueprint.channels[0].kind = RK_EVENT_DIGITAL;
    blueprint.channels[0].safe_value.kind = RK_EVENT_DIGITAL;
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 101;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.required_capabilities = RK_PLAN_CAPABILITY_EVENTS;
    plan.segments = cubic_plan_chunk(101);
    plan.events.resize(RK_MAX_EVENT_RECORDS + 6);
    for (uint32_t index = 0; index < plan.events.size(); ++index) {
        std::strcpy(plan.events[index].channel, "sprayer.flow");
        plan.events[index].value.kind = RK_EVENT_DIGITAL;
        plan.events[index].value.digital = index % 2;
    }
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    apply_cycle(runtime, timestamp);
    rk_event_record_batch records{};
    records.struct_size = sizeof(records);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == RK_MAX_EVENT_RECORDS && records.overflow == 1);
    assert(records.records[0].value.digital == 0);
    assert(runtime.poll_events(records) == RK_OK);
    assert(records.count == 0 && records.overflow == 0);
}

void queued_source_revision_can_replace_before_its_playhead(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto control_endpoint=std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime=std::make_unique<robotkit::RobotRuntime>(blueprint,endpoint,std::chrono::milliseconds(1));
    auto reference=std::make_unique<robotkit::RobotRuntime>(blueprint,control_endpoint,std::chrono::milliseconds(1));
    robotkit::PlanRequest first{};
    first.sequence=1;first.plan_id=901;first.model_revision=blueprint.revision;
    first.calibration_revision=blueprint.calibration_revision;first.segments=cubic_plan_chunk(901);
    for(int joint=0;joint<2;++joint)first.segments.segments[0].coefficients[joint].value[3]*=.001;
    assert(runtime->submit_plan(first)==RK_OK && reference->submit_plan(first)==RK_OK);
    auto second=first;second.sequence=2;second.plan_id=902;second.segments.tag=902;
    for(int joint=0;joint<2;++joint) {
        const double sign=joint==0?1:-1;
        second.start_position[joint]=.001*sign;second.start_velocity[joint]=.003*sign;
        second.start_acceleration[joint]=.006*sign;
        auto& c=second.segments.segments[0].coefficients[joint].value;
        c[0]=.001*sign;c[1]=.003*sign;c[2]=.003*sign;c[3]=.001*sign;
    }
    assert(runtime->submit_plan(second)==RK_OK && reference->submit_plan(second)==RK_OK);
    uint64_t time=0,reference_time=0;
    for(int tick=0;tick<995;++tick) {apply_cycle(*runtime,time);apply_cycle(*reference,reference_time);}
    rk_robot_snapshot before{};before.struct_size=sizeof(before);
    assert(runtime->snapshot_full(before)==RK_OK && before.active_plan_id==901);
    auto replacement=first;replacement.sequence=3;replacement.plan_id=903;
    replacement.replace_after_plan_id=902;replacement.replace_after_time_ns=1'005'000'000;
    replacement.segments.tag=903;replacement.segments.segments[0].duration_ns=500'000'000;
    for(int joint=0;joint<2;++joint) {
        const double sign=joint==0?1:-1,t=1.005;
        replacement.start_position[joint]=.001*t*t*t*sign;
        replacement.start_velocity[joint]=.003*t*t*sign;
        replacement.start_acceleration[joint]=.006*t*sign;
        auto& c=replacement.segments.segments[0].coefficients[joint].value;
        c[0]=replacement.start_position[joint];c[1]=replacement.start_velocity[joint];
        c[2]=replacement.start_acceleration[joint]/2;c[3]=0;
    }
    auto wrong=replacement;wrong.replace_after_plan_id=901;
    assert(runtime->submit_plan(wrong)==RK_ERROR_INVALID_STATE); // current id does not own the future anchor
    assert(runtime->submit_plan(replacement)==RK_OK);
    auto retired=replacement;retired.sequence=4;retired.plan_id=904;retired.segments.tag=904;
    retired.replace_after_time_ns=1'010'000'000;
    assert(runtime->submit_plan(retired)==RK_ERROR_INVALID_STATE); // id 902 survives only before 1.005 s
    for(int tick=995;tick<1005;++tick) {
        const auto actual=apply_cycle(*runtime,time),expected=apply_cycle(*reference,reference_time);
        for(uint32_t joint=0;joint<blueprint.joint_count;++joint) {
            assert(std::memcmp(&actual.position[joint],&expected.position[joint],sizeof(double))==0);
            assert(std::memcmp(&actual.velocity[joint],&expected.velocity[joint],sizeof(double))==0);
        }
    }
    const auto actual=apply_cycle(*runtime,time),expected=apply_cycle(*reference,reference_time);
    assert(actual.trajectory_time_ns==replacement.replace_after_time_ns);
    assert(actual.trajectory_tag==903 && std::abs(actual.position[0]-expected.position[0])<1e-14);
    assert(std::abs(actual.velocity[0]-expected.velocity[0])<1e-14);
}

void accepted_plan_keeps_committed_region_identical(
    const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    blueprint.channel_count = 1;
    std::strcpy(blueprint.channels[0].id, "sprayer.flow");
    blueprint.channels[0].kind = RK_EVENT_DIGITAL;
    blueprint.channels[0].safe_value.kind = RK_EVENT_DIGITAL;
    auto reference_endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto replacement_endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto reference_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, reference_endpoint,
        std::chrono::milliseconds(1));
    auto &reference = *reference_owner;
    auto replacement_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, replacement_endpoint,
        std::chrono::milliseconds(1));
    auto &replacement = *replacement_owner;
    robotkit::PlanRequest first{};
    first.sequence = 1;
    first.plan_id = 71;
    first.model_revision = blueprint.revision;
    first.calibration_revision = blueprint.calibration_revision;
    first.segments = cubic_plan_chunk(71);
    first.required_capabilities = RK_PLAN_CAPABILITY_EVENTS;
    first.events.resize(1);
    first.events[0].time_ns = 700'000'000;
    std::strcpy(first.events[0].channel, "sprayer.flow");
    first.events[0].value.kind = RK_EVENT_DIGITAL;
    first.events[0].value.digital = 1;
    assert(reference.submit_plan(first) == RK_OK);
    assert(replacement.submit_plan(first) == RK_OK);
    uint64_t ref_time = 0, replacement_time = 0;
    for (int tick = 0; tick < 100; ++tick) {
        apply_cycle(reference, ref_time);
        apply_cycle(replacement, replacement_time);
    }
    robotkit::PlanRequest next = first;
    next.sequence = 2;
    next.plan_id = 72;
    next.replace_after_plan_id = 71;
    next.replace_after_time_ns = 500'000'000;
    next.start_position[0] = 0.125;
    next.start_position[1] = -0.125;
    next.start_velocity[0] = 0.75;
    next.start_velocity[1] = -0.75;
    next.start_acceleration[0] = 3.0;
    next.start_acceleration[1] = -3.0;
    next.segments = replacement_plan_chunk(72);
    next.events[0].time_ns = 200'000'000;
    next.events[0].value.digital = 0;
    assert(replacement.submit_plan(next) == RK_OK);
    // One sample per millisecond across the entire committed part, not just
    // the replacement junction. The two queues must produce identical bytes.
    for (int tick = 100; tick < 500; ++tick) {
        const auto before = apply_cycle(reference, ref_time);
        const auto after = apply_cycle(replacement, replacement_time);
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint)
            assert(std::memcmp(&before.position[joint], &after.position[joint],
                sizeof(double)) == 0);
    }
    for (int tick = 500; tick < 800; ++tick) {
        apply_cycle(reference, ref_time);
        apply_cycle(replacement, replacement_time);
    }
    rk_event_record_batch records{};
    records.struct_size = sizeof(records);
    assert(reference.poll_events(records) == RK_OK);
    assert(records.count == 1 && records.records[0].value.digital == 1);
    assert(replacement.poll_events(records) == RK_OK);
    assert(records.count == 1 && records.records[0].plan_id == 72 &&
        records.records[0].value.digital == 0);
}

void moving_degree_one_plan_cannot_retarget(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 81;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.segments = linear_segment_chunk(0.0, 1.0, 1'000'000'000, 81);
    assert(runtime.submit_plan(plan) == RK_OK);
    uint64_t timestamp = 0;
    for (int tick = 0; tick < 10; ++tick) apply_cycle(runtime, timestamp);
    plan.sequence = 2;
    plan.plan_id = 82;
    plan.replace_after_plan_id = 81;
    plan.replace_after_time_ns = 500'000'000;
    plan.start_position[0] = 0.5;
    plan.start_position[1] = -0.5;
    plan.segments = linear_segment_chunk(0.5, 0.5, 500'000'000, 82);
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
}

void initial_coupled_anchor_preserves_feedback(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    blueprint.coupling_count = 1;
    blueprint.couplings[0] = {0, 1, -1.0, 0.0};
    constexpr double origin = 0.000023;
    auto endpoint = std::make_shared<OffsetEndpoint>(origin);
    auto runtime = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint,
        std::chrono::milliseconds(10));
    assert(runtime->publish_sample(1) == RK_OK);
    rk_robot_snapshot snapshot{};
    assert(runtime->snapshot_full(snapshot) == RK_OK);
    assert(snapshot.position[0] == origin);
    assert(snapshot.position[1] == 0.0);
    assert(snapshot.setpoint_position[0] == origin);
    assert(snapshot.setpoint_position[1] == -origin);

    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 93;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.start_position[0] = origin;
    plan.start_position[1] = -origin;
    plan.position_tolerance[0] = plan.position_tolerance[1] = 1e-6;
    plan.segments = cubic_plan_chunk(93);
    plan.segments.segments[0].coefficients[0].value[0] = origin;
    plan.segments.segments[0].coefficients[1].value[0] = -origin;
    plan.segments.segments[0].coefficients[0].value[3] = 0.2;
    plan.segments.segments[0].coefficients[1].value[3] = -0.2;
    assert(runtime->submit_plan(plan) == RK_OK);
}

void idle_plan_uses_commanded_anchor_and_following_error(
    const rk_robot_runtime_blueprint &source) {
    // Four runtimes and two plans exceed a comfortable stack; keep the
    // runtimes on the heap, as the C API does.
    auto blueprint = source;
    blueprint.following_error_bound[0] = 0.0002;
    auto accepted_endpoint = std::make_shared<OffsetEndpoint>(0.0);
    auto accepted_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, accepted_endpoint,
        std::chrono::milliseconds(10));
    auto &accepted = *accepted_owner;
    assert(accepted.publish_sample(1) == RK_OK);
    accepted_endpoint->set_offset(0.0001);
    assert(accepted.publish_sample(2) == RK_OK);
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 91;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.segments = cubic_plan_chunk(91);
    const auto initial_plan = plan;
    assert(accepted.submit_plan(plan) == RK_OK);

    auto held_endpoint = std::make_shared<OffsetEndpoint>(0.0001);
    auto held_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, held_endpoint, std::chrono::milliseconds(10));
    auto &held = *held_owner;
    uint64_t timestamp = 0;
    assert(held.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {1'000'000'000, 0.5}}, 90)) == RK_OK);
    for (int tick = 0; tick < 101; ++tick) apply_cycle(held, timestamp);
    rk_robot_state held_state{};
    assert(held.snapshot(held_state) == RK_OK);
    assert(held_state.trajectory_queue_depth == 0);
    assert(std::abs(held_state.position[0] - 0.5001) < 1e-12);
    assert(held.submit(lifecycle_command(2, RK_COMMAND_STOP)) == RK_OK);
    apply_cycle(held, timestamp);
    plan.sequence = 3;
    plan.start_position[0] = 0.5;
    plan.start_position[1] = -0.5;
    plan.segments.segments[0].coefficients[0].value[0] = 0.5;
    plan.segments.segments[0].coefficients[0].value[3] = 0.2;
    plan.segments.segments[0].coefficients[1].value[0] = -0.5;
    plan.segments.segments[0].coefficients[1].value[3] = -0.2;
    assert(held.submit_plan(plan) == RK_OK);

    auto rejected_endpoint = std::make_shared<OffsetEndpoint>(0.0);
    auto rejected_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, rejected_endpoint,
        std::chrono::milliseconds(10));
    auto &rejected = *rejected_owner;
    assert(rejected.publish_sample(1) == RK_OK);
    rejected_endpoint->set_offset(0.0003);
    assert(rejected.publish_sample(2) == RK_OK);
    assert(rejected.submit_plan(plan) == RK_ERROR_FOLLOWING_ERROR);
    rk_robot_snapshot snapshot{};
    assert(rejected.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.trajectory_queue_depth == 0);

    auto unchecked_blueprint = source;
    auto unchecked_endpoint = std::make_shared<OffsetEndpoint>(0.0);
    auto unchecked_owner = std::make_unique<robotkit::RobotRuntime>(unchecked_blueprint, unchecked_endpoint,
        std::chrono::milliseconds(10));
    auto &unchecked = *unchecked_owner;
    assert(unchecked.publish_sample(1) == RK_OK);
    unchecked_endpoint->set_offset(0.0003);
    assert(unchecked.publish_sample(2) == RK_OK);
    assert(unchecked.submit_plan(initial_plan) == RK_OK);
}

void initial_device_origin_is_held_once_and_reset(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<OffsetEndpoint>(-0.25);
    auto runtime = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    assert(runtime->publish_sample(1) == RK_OK);
    rk_robot_snapshot snapshot{};
    assert(runtime->snapshot_full(snapshot) == RK_OK);
    assert(snapshot.setpoint_position[0] == -0.25);
    endpoint->set_offset(-0.3);
    assert(runtime->publish_sample(2) == RK_OK);
    assert(runtime->snapshot_full(snapshot) == RK_OK);
    assert(snapshot.position[0] == -0.3 && snapshot.setpoint_position[0] == -0.25);
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 93;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.start_position[0] = -0.25;
    robotkit::TrajectorySegment segment{};
    segment.joint_count = 2;
    segment.duration_ns = 100'000'000;
    segment.coefficients[0].value[0] = -0.25;
    plan.segments.segments.push_back(segment);
    assert(runtime->submit_plan(plan) == RK_OK);
    runtime->reset_state();
    endpoint->set_offset(-0.4);
    assert(runtime->publish_sample(3) == RK_OK);
    assert(runtime->snapshot_full(snapshot) == RK_OK);
    assert(snapshot.setpoint_position[0] == -0.4);
    plan.start_position[0] = -0.4;
    plan.segments.segments[0].coefficients[0].value[0] = -0.4;
    assert(runtime->submit_plan(plan) == RK_OK);
}

void submitted_start_tolerances_control_acceptance(
    const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    robotkit::PlanRequest plan{};
    plan.sequence = 1;
    plan.plan_id = 92;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.start_position[0] = 0.00005;
    plan.start_velocity[0] = 0.00002;
    plan.start_acceleration[0] = 0.00003;
    plan.segments = cubic_plan_chunk(92);
    plan.segments.segments[0].coefficients[0].value[0] = 0.00005;
    plan.segments.segments[0].coefficients[0].value[1] = 0.00002;
    plan.segments.segments[0].coefficients[0].value[2] = 0.000015;
    plan.segments.segments[0].coefficients[0].value[3] = 0.5;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
    plan.position_tolerance[0] = 0.0001;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
    plan.velocity_tolerance[0] = 0.0001;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
    plan.acceleration_tolerance[0] = 0.0001;
    assert(runtime.submit_plan(plan) == RK_OK);
}

void degree_one_append_checks_chord_velocity(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(trajectory_command(1),
        trajectory_batch({{0, 0.0}, {1'000'000'000, 0.5}}, 93)) == RK_OK);
    apply_cycle(runtime, timestamp);
    robotkit::PlanRequest plan{};
    plan.sequence = 2;
    plan.plan_id = 94;
    plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.segments = linear_segment_chunk(0.5, 0.4, 100'000'000, 94);
    plan.segments.segments[0].degree = 3;
    plan.start_position[0] = 0.5;
    plan.start_position[1] = -0.5;
    plan.start_velocity[0] = 0.4;
    plan.start_velocity[1] = -0.4;
    assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_STATE);
    plan.start_velocity[0] = 0.5;
    plan.start_velocity[1] = -0.5;
    plan.segments.segments[0].coefficients[0].value[1] = 0.5;
    plan.segments.segments[0].coefficients[1].value[1] = -0.5;
    assert(runtime.submit_plan(plan) == RK_OK);
}

void ruckig_segments_match_motionkit_evaluation(
    const rk_robot_runtime_blueprint &blueprint) {
    // The blueprint is ~300 kB: copies live on the heap, not in the (8 MB) stack frame.
    auto limited_storage = std::make_unique<rk_robot_runtime_blueprint>(blueprint);
    auto &limited = *limited_storage;
    for (auto &joint : limited.joints) {
        joint.max_velocity = (joint.limit_flags |= RK_LIMIT_VELOCITY, 1.0);
        joint.max_acceleration = (joint.limit_flags |= RK_LIMIT_ACCELERATION, 2.0);
    }
    mk_trajectory_handle trajectory{};
    assert(runtime_fixtures::rest_two(&trajectory) == MK_OK);
    auto chunk = segments_from_native(trajectory);
    auto endpoint = std::make_shared<robotkit::InMemoryRobot>(limited.joint_count);
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(limited, endpoint, std::chrono::milliseconds(10));
    auto &runtime = *runtime_owner;
    uint64_t timestamp = 0;
    assert(runtime.submit_segments(segment_command(1), chunk) == RK_OK);
    int64_t duration = 0;
    assert(mk_trajectory_duration_ns(trajectory, &duration) == MK_OK);
    for (int64_t time = 0; time < duration; time += 10'000'000) {
        const auto state = apply_cycle(runtime, timestamp);
        mk_trajectory_state reference{};
        reference.struct_size = sizeof(reference);
        assert(mk_trajectory_evaluate(trajectory, time, &reference) == MK_OK);
        for (uint32_t joint = 0; joint < 2; ++joint)
            assert(std::abs(state.position[joint] - reference.position[joint]) < 1e-12);
    }
    mk_trajectory_destroy(trajectory);
}

void declared_plan_completion_and_underflow(const rk_robot_runtime_blueprint &source) {
    auto blueprint = source;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        blueprint.joints[joint].max_acceleration = (blueprint.joints[joint].limit_flags |= RK_LIMIT_ACCELERATION, 1.0);
        blueprint.joints[joint].max_velocity = (blueprint.joints[joint].limit_flags |= RK_LIMIT_VELOCITY, 1.0);
    }
    auto make_plan = [&](uint64_t id, bool ends_at_rest, bool smooth) {
        robotkit::PlanRequest plan{};
        plan.sequence = 1;
        plan.plan_id = id;
        plan.model_revision = blueprint.revision;
        plan.calibration_revision = blueprint.calibration_revision;
        plan.ends_at_rest = ends_at_rest ? 1u : 0u;
        plan.segments = linear_segment_chunk(0.0, 0.2, 1'000'000'000, id);
        if (smooth) {
            plan.segments.segments[0].degree = 4;
            for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
                const double sign = joint == 0 ? 1.0 : -1.0;
                plan.segments.segments[0].coefficients[joint].value[1] = 0.0;
                plan.segments.segments[0].coefficients[joint].value[2] = 0.0;
                plan.segments.segments[0].coefficients[joint].value[3] = sign * 0.2;
                plan.segments.segments[0].coefficients[joint].value[4] = sign * -0.1;
            }
        }
        return plan;
    };
    {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto plan = make_plan(201, true, false);
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        for (int step = 0; step < 14; ++step) apply_cycle(runtime, timestamp);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.trajectory_active == 0 && snapshot.fault_code == 0);
        assert(std::abs(snapshot.position[0] - 0.2) < 1e-9);
    }
    {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto plan = make_plan(202, true, true);
        assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_ARGUMENT);
    }
    {
        // Reach zero velocity with bounded but nonzero endpoint acceleration,
        // as a TOPP-RA path can do at its final knot.
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto plan = make_plan(205, true, false);
        plan.flags = RK_PLAN_JERK_UNCHECKED;
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            const double sign = joint == 0 ? 1.0 : -1.0;
            auto &segment = plan.segments.segments[0];
            segment.degree = 4;
            segment.coefficients[joint].value[1] = 0.0;
            segment.coefficients[joint].value[2] = 0.0;
            segment.coefficients[joint].value[3] = sign * 0.08;
            segment.coefficients[joint].value[4] = sign * -0.06;
        }
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        for (int step = 0; step < 14; ++step) apply_cycle(runtime, timestamp);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.trajectory_active == 0 && snapshot.fault_code == 0);
    }
    {
        // A checked-jerk plan must finish with zero acceleration.
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto plan = make_plan(206, true, false);
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            const double sign = joint == 0 ? 1.0 : -1.0;
            auto &segment = plan.segments.segments[0];
            segment.degree = 4;
            segment.coefficients[joint].value[1] = 0.0;
            segment.coefficients[joint].value[2] = 0.0;
            segment.coefficients[joint].value[3] = sign * 0.08;
            segment.coefficients[joint].value[4] = sign * -0.06;
        }
        assert(runtime.submit_plan(plan) == RK_ERROR_INVALID_ARGUMENT);
        plan.flags = RK_PLAN_JERK_UNCHECKED;
        assert(runtime.submit_plan(plan) == RK_OK);
    }
    for (bool unchecked : {false, true}) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto first = make_plan(207, false, false);
        first.segments.segments[0].degree = 2;
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            const double sign = joint == 0 ? 1.0 : -1.0;
            first.segments.segments[0].coefficients[joint].value[1] = 0.0;
            first.segments.segments[0].coefficients[joint].value[2] = sign * 0.1;
            first.start_acceleration[joint] = sign * 0.2;
            first.acceleration_tolerance[joint] = 0.5;
        }
        assert(runtime.submit_plan(first) == RK_OK);
        auto second = make_plan(208, false, false);
        second.sequence = 2;
        second.flags = unchecked ? RK_PLAN_JERK_UNCHECKED : 0;
        second.segments.segments[0].degree = 2;
        for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
            const double sign = joint == 0 ? 1.0 : -1.0;
            second.start_position[joint] = sign * 0.1;
            second.start_velocity[joint] = sign * 0.2;
            second.start_acceleration[joint] = sign * 0.4;
            second.acceleration_tolerance[joint] = 0.5;
            auto &coefficients = second.segments.segments[0].coefficients[joint].value;
            coefficients[0] = sign * 0.1;
            coefficients[1] = sign * 0.2;
            coefficients[2] = sign * 0.2;
        }
        assert(runtime.submit_plan(second) == (unchecked ? RK_OK : RK_ERROR_INVALID_STATE));
    }
    for (bool smooth : {false, true}) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto plan = make_plan(smooth ? 204 : 203, false, smooth);
        assert(runtime.submit_plan(plan) == RK_OK);
        uint64_t timestamp = 0;
        std::vector<double> positions;
        for (int step = 0; step < 16; ++step)
            positions.push_back(apply_cycle(runtime, timestamp).position[0]);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.fault_code == RK_FAULT_TRAJECTORY_UNDERFLOW);
        assert(snapshot.safety == RK_SAFETY_READY);
        assert(positions.back() > positions[11]);
        for (std::size_t step = 2; step < positions.size(); ++step)
            assert(std::abs(positions[step] - 2 * positions[step - 1] +
                positions[step - 2]) <= 0.010001);
    }
    {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto first = make_plan(205, false, false);
        assert(runtime.submit_plan(first) == RK_OK);
        uint64_t timestamp = 0;
        for (int step = 0; step < 4; ++step) apply_cycle(runtime, timestamp);
        auto refill = make_plan(206, true, false);
        refill.sequence = 2;
        refill.start_position[0] = 0.2;
        refill.start_position[1] = -0.2;
        refill.start_velocity[0] = 0.2;
        refill.start_velocity[1] = -0.2;
        refill.segments = linear_segment_chunk(0.2, 0.2, 1'000'000'000, 206);
        assert(runtime.submit_plan(refill) == RK_OK);
        for (int step = 0; step < 23; ++step) apply_cycle(runtime, timestamp);
        rk_robot_snapshot snapshot{};
        assert(runtime.snapshot_full(snapshot) == RK_OK);
        assert(snapshot.fault_code == 0 && snapshot.trajectory_active == 0);
        assert(std::abs(snapshot.position[0] - 0.4) < 1e-9);
    }
}

void plan_start_ignores_chunking(const rk_robot_runtime_blueprint &blueprint) {
    // A plan's first cycle commands its start, however many chunks were
    // queued before that cycle ran.
    auto run = [&](bool split) {
        auto endpoint = std::make_shared<EchoEndpoint>(blueprint.joint_count);
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint, std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto chunk = [&](uint64_t sequence, double start, uint64_t duration_ns, bool ends_at_rest) {
            robotkit::PlanRequest plan{};
            plan.sequence = sequence;
            plan.plan_id = 301;
            plan.model_revision = blueprint.revision;
            plan.calibration_revision = blueprint.calibration_revision;
            plan.ends_at_rest = ends_at_rest ? 1u : 0u;
            plan.segments = linear_segment_chunk(start, 0.2, duration_ns, sequence);
            for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
                const double sign = joint == 0 ? 1.0 : -1.0;
                plan.start_position[joint] = sign * start;
                if (sequence > 1) plan.start_velocity[joint] = sign * 0.2;
            }
            return plan;
        };
        if (split) {
            assert(runtime.submit_plan(chunk(1, 0.0, 500'000'000, false)) == RK_OK);
            assert(runtime.submit_plan(chunk(2, 0.1, 500'000'000, true)) == RK_OK);
        } else {
            assert(runtime.submit_plan(chunk(1, 0.0, 1'000'000'000, true)) == RK_OK);
        }
        uint64_t timestamp = 0;
        std::vector<double> positions;
        for (int step = 0; step < 16; ++step) {
            const auto state = apply_cycle(runtime, timestamp);
            if (step == 0) assert(state.trajectory_time_ns == 0);
            positions.push_back(state.trajectory_active ? state.position[0] : -1.0);
        }
        return positions;
    };
    const auto whole = run(false), split = run(true);
    for (std::size_t step = 0; step < whole.size(); ++step)
        assert(std::abs(whole[step] - split[step]) < 1e-9);
}

// A declared exact stop anchors the next plan at rest even when the final
// sampled chord has nonzero slope. Ordinary continuation still promises that
// chord velocity; the rest contract must neither be ignored nor weaken it.
void queued_exact_stop_anchors_at_rest(const rk_robot_runtime_blueprint &blueprint) {
    for (int trial = 0; trial < 3; ++trial) {
        auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint,
            std::make_shared<EchoEndpoint>(blueprint.joint_count), std::chrono::milliseconds(100));
        auto &runtime = *runtime_owner;
        auto make = [&](uint64_t id, double position, double slope, double velocity, bool rest) {
            robotkit::PlanRequest plan{};
            plan.sequence = id; plan.plan_id = id;
            plan.model_revision = blueprint.revision;
            plan.calibration_revision = blueprint.calibration_revision;
            plan.ends_at_rest = rest;
            plan.start_position[0] = position; plan.start_position[1] = -position;
            plan.start_velocity[0] = velocity; plan.start_velocity[1] = -velocity;
            plan.segments = linear_segment_chunk(position, slope, 1'000'000'000, id);
            return plan;
        };
        assert(runtime.submit_plan(make(1, 0.0, 0.2, 0.0, trial != 1)) == RK_OK);
        const auto result = runtime.submit_plan(make(2, 0.2, -0.2, trial == 2 ? 0.2 : 0.0, true));
        assert(result == (trial == 0 ? RK_OK : RK_ERROR_INVALID_STATE));
        if (trial == 0) {
            uint64_t timestamp = 0;
            for (int tick = 0; tick < 23; ++tick) {
                const auto sample = apply_cycle(runtime, timestamp);
                if (tick == 10) {
                    assert(sample.trajectory_active && sample.trajectory_time_ns == 1'000'000'000);
                    assert(sample.trajectory_tag == 2 && sample.trajectory_tag_time_ns == 0);
                }
            }
            rk_robot_snapshot state{};
            assert(runtime.snapshot_full(state) == RK_OK);
            assert(state.fault_code == 0 && state.trajectory_active == 0);
            assert(std::abs(state.position[0]) < 1e-9 && std::abs(state.position[1]) < 1e-9);
            assert(state.trajectory_tag == 2 && state.trajectory_tag_time_ns == 1'000'000'000);
        }
    }
}

void discarded_tick_restores_trajectory(const rk_robot_runtime_blueprint &blueprint) {
    // A discarded world tick leaves the runtime as if it never ran: the knots it
    // consumed, the path it appended and the stop that cleared it are all undone.
    auto make = [&]() {
        auto runtime = std::make_unique<robotkit::RobotRuntime>(blueprint,
            std::make_shared<robotkit::InMemoryRobot>(blueprint.joint_count),
            std::chrono::milliseconds(100));
        assert(runtime->submit_segments(trajectory_command(1), trajectory_batch(
            {{0, 0.0}, {100'000'000, 0.1}, {200'000'000, 0.2}, {300'000'000, 0.3},
             {400'000'000, 0.4}, {500'000'000, 0.5}})) == RK_OK);
        return runtime;
    };
    auto kept = make(), discarded = make();
    uint64_t kept_time = 0, discarded_time = 0;
    for (int step = 0; step < 2; ++step) {
        apply_cycle(*kept, kept_time);
        apply_cycle(*discarded, discarded_time);
    }
    assert(discarded->submit_segments(trajectory_command(2), trajectory_batch(
        {{0, 0.5}, {100'000'000, 0.6}})) == RK_OK);
    assert(discarded->apply_pending_commands() == RK_OK);
    discarded->discard_pending_commands();
    assert(discarded->submit(lifecycle_command(3, RK_COMMAND_STOP)) == RK_OK);
    assert(discarded->apply_pending_commands() == RK_OK);
    discarded->discard_pending_commands();
    for (int step = 0; step < 8; ++step) {
        const auto a = apply_cycle(*kept, kept_time);
        const auto b = apply_cycle(*discarded, discarded_time);
        assert(a.position[0] == b.position[0] && a.trajectory_active == b.trajectory_active &&
            a.trajectory_queue_depth == b.trajectory_queue_depth);
    }
}

void queued_coordinate_calibration_translates_device_plan(const rk_robot_runtime_blueprint &blueprint) {
    auto endpoint = std::make_shared<QueueExecutingEndpoint>();
    auto runtime_owner = std::make_unique<robotkit::RobotRuntime>(blueprint, endpoint);
    auto &runtime = *runtime_owner;
    const double offsets[] = {-0.1, 0.0};
    assert(runtime.calibrate_coordinates(offsets, 2, nullptr, 0) == RK_OK);
    rk_robot_snapshot snapshot{};
    assert(runtime.snapshot_full(snapshot) == RK_OK);
    assert(snapshot.calibration_revision == blueprint.calibration_revision + 1);
    robotkit::PlanRequest plan{};
    plan.sequence = 1; plan.plan_id = 11; plan.model_revision = blueprint.revision;
    plan.calibration_revision = blueprint.calibration_revision;
    plan.segments = cubic_plan_chunk(11);
    plan.start_position[0] = -0.1;
    for (auto &segment : plan.segments.segments) segment.coefficients[0].value[0] -= 0.1;
    assert(runtime.submit_plan(plan) == RK_ERROR_MODEL_MISMATCH);
    plan.calibration_revision = snapshot.calibration_revision;
    assert(runtime.submit_plan(plan) == RK_OK);
    assert(std::abs(endpoint->received_plan.start_position[0]) < 1e-12);
    assert(std::abs(endpoint->received_plan.segments.segments[0].coefficients[0].value[0]) < 1e-12);
    assert(std::abs(endpoint->received_blueprint.joints[0].lower_limit -
        (blueprint.joints[0].lower_limit + 0.1)) < 1e-12);
}

} // namespace runtime_tests
