#include "rkd6_endpoint.hpp"
#include "device_frame6.hpp"
#include <optional>
#include <type_traits>
#include <cassert>
#include <deque>
#include <string>

using namespace robotkit;

class MockLink final : public Rkd6Transport {
public:
    int segment_frames = 0;
    int commit_frames = 0;
    int queue_begin_frames = 0;
    int time_sync_frames = 0;
    device_wire6::QueueBegin6 last_begin{};
    device_wire6::Segment6Header last_segment{};
    device_wire6::Segment6Coefficients last_coefficients{};
    std::array<std::uint8_t, 16> controller{};
    bool minimal = false;
    std::uint16_t maximum_clock_width = 0;
    /** The id the board reports when it is not the one the host expects. */
    std::optional<std::array<std::uint8_t, 16>> reported_controller;
    /** Channels the board reports, when not as many as the session asked for. */
    std::optional<std::uint8_t> board_channels;
    /** Xored into the digest the board acknowledges, as a board that read other bytes would. */
    std::uint64_t digest_flip = 0;
    std::deque<std::vector<std::uint8_t>> incoming;
    std::vector<std::uint8_t> delayed;
    bool delay_once = false;
    std::uint64_t jump_ticks = 0;
    /** Bytes received since the session began: this device takes in everything sent at once. */
    std::uint64_t received_bytes = 0;
    /** What the device reports it has received, when not everything sent; see `received_bytes`. */
    std::optional<std::uint64_t> reported_received;
    unsigned line_baud = 921'600;
    bool fail_next_send = false;
    bool transport_failed = false;
    unsigned baud() const noexcept override { return line_baud; }
    bool failed() const noexcept override { return transport_failed; }
    template<class T> void push(std::uint8_t kind, const T &value) {
        std::vector<std::uint8_t> payload(T::SIZE);
        if constexpr (std::is_same_v<T, device_wire6::QueueStatus6>) {
            auto reported = value;
            reported.received_bytes = reported_received ? *reported_received : received_bytes;
            assert(device_wire6::encode(reported, payload));
        } else {
            assert(device_wire6::encode(value, payload));
        }
        std::vector<std::uint8_t> frame;
        assert(device_frame6::encode(kind, payload, frame));
        incoming.push_back(std::move(frame));
    }
    bool send(std::span<const std::uint8_t> frame) override {
        if (fail_next_send) { fail_next_send = false; return false; }
        if (transport_failed) return false;
        device_frame6::Frame decoded{};
        assert(device_frame6::decode(frame, decoded));
        received_bytes += frame.size();
        if (decoded.kind == 1) {
            received_bytes = 0;
            device_wire6::SessionBegin6 begin{};
            assert(device_wire6::decode(decoded.payload.first(begin.SIZE), begin));
            device_wire6::SessionAck6 ack{};
            ack.session = begin.session;
            ack.protocol_version = device_wire6::PROTOCOL_VERSION;
            ack.controller = reported_controller.value_or(controller);
            // The board's own FNV-1a over what it received after the session field.
            ack.config_digest = 14695981039346656037ULL;
            for (std::size_t i = 8; i < begin.SIZE; ++i) {
                ack.config_digest ^= decoded.payload[i];
                ack.config_digest *= 1099511628211ULL;
            }
            ack.config_digest ^= digest_flip;
            ack.status = ack.controller == begin.expected_controller &&
                begin.actuator_count <= board_channels.value_or(begin.actuator_count);
            ack.device_tick_hz = 1'000'000;
            ack.step_tick_hz = 40'000;
            ack.segment_capacity = minimal ? 8 : 4;
            ack.event_capacity = 4;
            ack.max_degree = minimal ? 1 : 5;
            ack.actuator_count = board_channels.value_or(begin.actuator_count);
            ack.profile = minimal ? 2 : 1;
            ack.max_path_clock_width_periods=maximum_clock_width;
            push(2, ack);
            device_wire6::State6Header state{};
            state.session = begin.session;
            state.actuator_count = begin.actuator_count;
            state.safety = 0;
            std::vector<std::uint8_t> body(state.SIZE +
                begin.actuator_count * device_wire6::ActuatorState6::SIZE);
            assert(device_wire6::encode(state, std::span(body).first(state.SIZE)));
            for (std::size_t i = 0; i < begin.actuator_count; ++i) {
                device_wire6::ActuatorState6 actuator{};
                actuator.effort = 2.0f;
                assert(device_wire6::encode(actuator, std::span(body).subspan(
                    state.SIZE + i * actuator.SIZE, actuator.SIZE)));
            }
            std::vector<std::uint8_t> framed;
            assert(device_frame6::encode(15, body, framed));
            incoming.push_back(std::move(framed));
        } else if (decoded.kind == 3) {
            ++time_sync_frames;
            device_wire6::TimeSyncRequest request{};
            assert(device_wire6::decode(decoded.payload, request));
            const auto ticks = 50'000 + request.host_send_ns / 1'000 + 100 + jump_ticks;
            device_wire6::TimeSyncReply reply{request.host_send_ns, ticks, ticks};
            std::vector<std::uint8_t> body(reply.SIZE);
            assert(device_wire6::encode(reply, body));
            assert(device_frame6::encode(4, body, delayed));
            delay_once = true;
        } else if (decoded.kind == 5) {
            ++queue_begin_frames;
            assert(device_wire6::decode(decoded.payload.first(last_begin.SIZE), last_begin));
        } else if (decoded.kind == 6) {
            ++segment_frames;
            assert(device_wire6::decode(decoded.payload.first(last_segment.SIZE), last_segment));
            assert(device_wire6::decode(decoded.payload.subspan(last_segment.SIZE, last_coefficients.SIZE),
                last_coefficients));
        } else if (decoded.kind == 7) {
            ++commit_frames;
        }
        return true;
    }
    bool receive(std::vector<std::uint8_t> &frame) override {
        if (!incoming.empty()) {
            frame = std::move(incoming.front());
            incoming.pop_front();
            return true;
        }
        if (delay_once) { delay_once = false; return false; }
        if (!delayed.empty()) {
            frame = std::move(delayed);
            delayed.clear();
            return true;
        }
        return false;
    }
};

void unseen_backlog_holds_segments(const rk_robot_runtime_blueprint &blueprint) {
    // Bytes the host cannot see waiting, such as in a USB adapter, still count: the device's
    // status says what it has received, and segments wait while the rest would delay a commit.
    auto link = std::make_unique<MockLink>();
    auto *observed = link.get();
    observed->controller.fill(7);
    observed->line_baud = 115'200;
    auto endpoint = Rkd6Endpoint::attach(std::move(link), blueprint, observed->controller,
        77, 1e-6, 500'000, 100'000);
    assert(endpoint);
    rk_robot_state state{};
    for (const std::uint64_t now : {0ull, 200'000ull, 100'000'000ull, 100'200'000ull})
        assert(endpoint->sample(now, state) == RK_OK);
    robotkit::PlanRequest plan{};
    plan.plan_id = 8;
    plan.sequence = 1;
    plan.ends_at_rest = 1;
    plan.segments.segments.resize(1);
    plan.segments.segments[0].duration_ns = 1'000'000'000;
    plan.segments.segments[0].degree = 1;
    plan.segments.segments[0].joint_count = 1;
    plan.segments.segments[0].coefficients[0].value[1] = 0.5;
    device_wire6::QueueStatus6 status{};
    status.remaining_segments = 4;
    // The device has received nothing since the session began: the queue begin that opens
    // the plan is still on its way, longer than a commit can wait, so its segment waits.
    observed->reported_received = 0;
    assert(endpoint->submit_device_plan(plan, 0, 100'300'000, 20'000'000, blueprint) == RK_OK);
    observed->push(14, status);
    assert(endpoint->sample(100'310'000, state) == RK_OK);
    assert(observed->queue_begin_frames == 1 && observed->segment_frames == 0);
    // Once the line has had time to send it, bytes the host never sent, such as line
    // noise, put the device's count ahead of the host's: that is no backlog.
    observed->reported_received = observed->received_bytes + 100;
    observed->push(14, status);
    assert(endpoint->sample(175'000'000, state) == RK_OK);
    assert(observed->segment_frames == 1);
    // An established clock update must not sit behind an unseen serial backlog:
    // asymmetric queuing would masquerade as clock drift in the RTT midpoint.
    observed->reported_received = 0;
    observed->push(14, status);
    assert(endpoint->sample(199'000'000, state) == RK_OK);
    const auto syncs = observed->time_sync_frames;
    assert(endpoint->sample(200'000'000, state) == RK_OK);
    assert(observed->time_sync_frames == syncs);
    observed->reported_received = observed->received_bytes;
    observed->push(14, status);
    assert(endpoint->sample(300'000'000, state) == RK_OK);
    assert(observed->time_sync_frames == syncs + 1);
}

void drained_queue_keeps_encoded_hold() {
    rk_robot_runtime_blueprint model{}; model.struct_size = sizeof(model); model.joint_count = 1;
    model.owner_period_ns = 10'000'000;
    model.joints[0].lower_limit = 1100; model.joints[0].upper_limit = 1200;
    model.joints[0].limit_flags = RK_LIMIT_VELOCITY | RK_LIMIT_ACCELERATION;
    model.joints[0].max_velocity = 10; model.joints[0].max_acceleration = 200;
    auto link = std::make_unique<MockLink>(); auto *observed = link.get(); observed->controller.fill(7);
    auto endpoint = Rkd6Endpoint::attach(std::move(link), model, observed->controller, 77, 0.0002, 500'000, 100'000);
    assert(endpoint); rk_robot_state state{};
    for (const std::uint64_t now : {0ull, 200'000ull, 100'000'000ull, 100'200'000ull}) assert(endpoint->sample(now, state) == RK_OK);
    constexpr double dt = 0.026937, start = 1130.00005;
    robotkit::PlanRequest move{}; move.plan_id = 80; move.sequence = 1; move.ends_at_rest = 1;
    move.segments.segments.resize(2); move.start_position[0] = start;
    auto &a = move.segments.segments[0], &b = move.segments.segments[1];
    for (auto &row : move.segments.segments) { row.joint_count = 1; row.degree = 2; row.duration_ns = 26'937'000; }
    a.coefficients[0].value[0] = start; a.coefficients[0].value[1] = 0.01; a.coefficients[0].value[2] = 50;
    b.time_from_start_ns = a.duration_ns; b.coefficients[0].value[0] = start + 0.01 * dt + 50 * dt * dt;
    b.coefficients[0].value[1] = 0.01 + 100 * dt; b.coefficients[0].value[2] = -50;
    assert(endpoint->submit_device_plan(move, 0, 100'300'000, 20'000'000, model) == RK_OK);
    assert(endpoint->sample(120'300'000, state) == RK_OK);
    assert(observed->segment_frames == 2);
    const auto &c = observed->last_coefficients;
    const double tau = static_cast<double>(observed->last_segment.duration_ticks) / 1'000'000.0;
    const double held = wire_position(c, observed->last_segment.degree, tau, 1.0);
    const double desired = b.coefficients[0].value[0] + b.coefficients[0].value[1] * dt - 50 * dt * dt;
    assert(std::abs(held - desired) < 2e-4);
    device_wire6::QueueStatus6 drained{}; drained.queue_revision = 1; drained.remaining_segments = 4;
    drained.path_clock_ticks = observed->last_segment.t0_ticks + observed->last_segment.duration_ticks + 1;
    drained.received_until_ticks = drained.committed_until_ticks = drained.path_clock_ticks - 1;
    drained.rate = 1.0f; observed->push(14, drained);
    assert(endpoint->sample(120'400'000, state) == RK_OK);
    assert(endpoint->bookkeeping_counts().first == 0);
    robotkit::PlanRequest output{}; output.plan_id = 81; output.sequence = 2; output.ends_at_rest = 1;
    output.start_position[0] = desired; output.segments.segments.resize(1);
    auto &packet = output.segments.segments[0]; packet.joint_count = 1; packet.degree = 0;
    packet.duration_ns = 10'000'000; packet.coefficients[0].value[0] = desired;
    assert(endpoint->submit_device_plan(output, 0, 120'500'000, 20'000'000, model) == RK_OK);
    assert(observed->last_begin.expected_position[0] == held);
    // UART pacing may keep the row behind QueueBegin until the line clears.
    assert(endpoint->sample(120'500'000, state) == RK_OK);
    assert(endpoint->sample(140'500'000, state) == RK_OK);
    assert(observed->segment_frames == 3);
    assert(std::abs(wire_position(observed->last_coefficients, 0, 0.0f, 1.0) - desired) < 1e-4);
    // An explicit stop establishes a new counter hold, invalidating the old polynomial endpoint.
    rk_robot_command stop{}; stop.struct_size = sizeof(stop); stop.kind = RK_COMMAND_STOP;
    assert(endpoint->apply(stop) == RK_OK);
    output.plan_id = 82; output.sequence = 3; output.start_position[0] = 1140;
    packet.coefficients[0].value[0] = 1140;
    assert(endpoint->submit_device_plan(output, 0, 140'600'000, 20'000'000, model) == RK_OK);
    assert(observed->last_begin.expected_position[0] == 1140);
}

int main() {
    drained_queue_keeps_encoded_hold();
    {
        // Same total time and mean rate, but only one ordering can refill a four-row queue.
        BufferedLinkQualification6 smooth(921'600, 1, 4, 2'000'000, 2'000'000);
        for (auto ns : {100'000'000ull, 100'000'000ull, 100'000ull, 100'000ull, 100'000ull})
            assert(smooth.append(ns));
        BufferedLinkQualification6 burst(921'600, 1, 4, 2'000'000, 2'000'000);
        for (int i = 0; i < 4; ++i) assert(burst.append(i == 0 ? 100'000'000 : 100'000));
        assert(!burst.append(100'000'000));
        // A finite short program fitting the queue can be prefetched completely.
        BufferedLinkQualification6 finite(921'600, 1, 4, 2'000'000, 2'000'000);
        for (int i = 0; i < 4; ++i) assert(finite.append(100'000));
        // Chunk boundaries must preserve the outstanding refill schedule.
        auto continuation = finite;
        assert(!continuation.append(100'000));
        // Sustained excess traffic eventually exhausts even a larger prefill.
        BufferedLinkQualification6 overload(921'600, 1, 16, 2'000'000, 2'000'000);
        for (int i = 0; i < 16; ++i) assert(overload.append(100'000));
        assert(!overload.append(100'000));
        BufferedLinkQualification6 steady(921'600, 1, 4, 2'000'000, 2'000'000);
        for (int i = 0; i < 1000; ++i) assert(steady.append(10'000'000));
        // The 2 ms one-way latency is preserved while packets pipeline faster than that.
        BufferedLinkQualification6 pipeline(921'600, 1, 4, 2'000'000, 1'000'000);
        for (int i = 0; i < 1000; ++i) assert(pipeline.append(2'000'000));
        // A line can carry this rate, but a host sending one whole frame per tick cannot.
        BufferedLinkQualification6 wire(115'200, 1, 4, 0, 0);
        BufferedLinkQualification6 paced(115'200, 1, 4, 0, 0, 10'000'000);
        assert(paced.prefill_ns(4) > wire.prefill_ns(4));
        bool paced_rejected = false;
        for (int i = 0; i < 100; ++i) {
            assert(wire.append(8'000'000));
            if (!paced_rejected && !paced.append(8'000'000)) paced_rejected = true;
        }
        assert(paced_rejected);
        BufferedLinkQualification6 stalled(921'600, 1, 4, 2'000'000, 100'000'000);
        for (int i = 0; i < 4; ++i) assert(stalled.append(10'000'000));
        assert(!stalled.append(10'000'000));
        assert(!steady.append(0));
        // Four-axis 2-Mbaud binding: a 180-byte row plus ordinary commit
        // must still fit a 1-ms owner period (the pre-clock-policy baseline).
        BufferedLinkQualification6 four_axis(2'000'000, 4, 4, 0, 0, 1'000'000);
        for (int i = 0; i < 100; ++i) assert(four_axis.append(10'000'000));
        BufferedLinkQualification6 invalid(0, 1, 4, 0, 0);
        assert(!invalid.append(10'000'000));
    }
    assert(Rkd6Endpoint::minimum_baud(64, 10'000'000) > 921'600);
    assert(Rkd6Endpoint::minimum_queue_depth(921'600, 1, 10'000'000,
        100'000, 500'000, 2'000'000) <= 4);
    assert(Rkd6Endpoint::minimum_baud(2, 10'000'000) <= 921'600);
    assert(Rkd6Endpoint::minimum_queue_depth(921'600, 2, 10'000'000,
        100'000, 30'000'000, 2'000'000) <= 8);
    // The documented 2-ms processing allowance is one-way latency; it
    // requires prefetched rows, not a slower owner or an impossible baud.
    assert(Rkd6Endpoint::minimum_baud(4,1'000'000)==2'000'000);
    assert(Rkd6Endpoint::minimum_queue_depth(2'000'000,4,1'000'000,100'000,500'000,2'000'000)==5);
    rk_robot_runtime_blueprint blueprint{};
    blueprint.struct_size = sizeof(blueprint);
    blueprint.joint_count = 1;
    blueprint.owner_period_ns = 10'000'000;
    blueprint.joints[0].lower_limit = -10;
    blueprint.joints[0].upper_limit = 10;
    blueprint.joints[0].max_velocity = (blueprint.joints[0].limit_flags |= RK_LIMIT_VELOCITY, 10);
    blueprint.joints[0].max_acceleration = (blueprint.joints[0].limit_flags |= RK_LIMIT_ACCELERATION, 10);
    unseen_backlog_holds_segments(blueprint);
    {
        auto known=blueprint;known.joints[0].limit_flags|=RK_LIMIT_JERK;known.joints[0].max_jerk=1000;
        auto link=std::make_unique<MockLink>();auto *wire=link.get();wire->controller.fill(7);
        wire->maximum_clock_width=64; // Board supports the filter, but this transport has no timebase evidence.
        auto endpoint=Rkd6Endpoint::attach(std::move(link),known,wire->controller,89,1e-6,500'000,100'000);
        assert(endpoint);
        PlanRequest plan{};plan.plan_id=1;plan.path_clock={6,0,900'000'000,.01};
        TrajectorySegment row{};row.duration_ns=1'000'000'000;row.degree=3;row.joint_count=1;
        row.coefficients[0].value[3]=.01;plan.segments.segments.push_back(row);
        assert(endpoint->submit_device_plan(plan,0,0,0,known)==RK_ERROR_UNSUPPORTED);
        assert(wire->queue_begin_frames==0 && wire->segment_frames==0 && wire->commit_frames==0);
    }
    {
        auto paired = blueprint;
        paired.joint_count = 2; paired.joints[1] = paired.joints[0];
        auto link = std::make_unique<MockLink>();
        auto *wire = link.get(); wire->controller.fill(7);
        auto homing = Rkd6Endpoint::attach(std::move(link), paired,
            wire->controller, 91, 1e-6, 500'000, 100'000);
        assert(homing);
        rk_robot_state measured{};
        assert(homing->sample(0, measured) == RK_OK);
        assert(homing->request_homing_scope(1, 1, 0, 0, 1, 0.01) == RK_OK);
        wire->push(23, device_wire6::HomingControlAck6{91, 1, 1, 1});
        assert(homing->sample(100'000, measured) == RK_OK);
        assert(homing->homing_control_status(1) == RK_OK);
        assert(homing->request_homing_counter_batch(2, 1, 0, 1, 0.01, -0.01) == RK_OK);
        wire->push(23, device_wire6::HomingControlAck6{91, 2, 1, 1});
        assert(homing->sample(200'000, measured) == RK_OK);
        assert(measured.position[0] == 0 && measured.position[1] == 0);
        assert(measured.source_timestamp_ns == 0);
        assert(homing->homing_control_status(2) == RK_ERROR_STALE_STATE);
        auto feedback = [&](uint64_t session, uint64_t sequence, uint8_t count) {
            device_wire6::State6Header header{};
            header.session = session; header.accepted_sequence = sequence;
            header.actuator_count = count; header.timestamp_ticks = 300;
            std::vector<uint8_t> body(header.SIZE + count * device_wire6::ActuatorState6::SIZE);
            assert(device_wire6::encode(header, std::span(body).first(header.SIZE)));
            for (uint8_t i = 0; i < count; ++i) {
                device_wire6::ActuatorState6 motor{}; motor.position = 0.3f;
                assert(device_wire6::encode(motor, std::span(body).subspan(
                    header.SIZE + i * motor.SIZE, motor.SIZE)));
            }
            std::vector<uint8_t> frame;
            assert(device_frame6::encode(15, body, frame));
            wire->incoming.push_back(std::move(frame));
        };
        feedback(90, 2, 2);
        assert(homing->sample(300'000, measured) == RK_OK);
        assert(measured.position[0] == 0 && measured.position[1] == 0);
        assert(measured.source_timestamp_ns == 0);
        feedback(91, 1, 2);
        assert(homing->sample(400'000, measured) == RK_OK);
        assert(measured.position[0] == 0 && measured.position[1] == 0);
        assert(measured.source_timestamp_ns == 0);
        feedback(91, 2, 1);
        assert(homing->sample(500'000, measured) == RK_OK);
        assert(measured.position[0] == 0 && measured.position[1] == 0);
        assert(measured.source_timestamp_ns == 0);
        assert(homing->request_homing_scope(3, 1, 1, 0, 1, 0.01) == RK_ERROR_INVALID_STATE);
        feedback(91, 2, 2);
        assert(homing->sample(600'000, measured) == RK_OK);
        assert(homing->homing_control_status(2) == RK_OK);
        assert(std::abs(measured.position[1] - 0.3) < 1e-6);
        assert(homing->request_homing_scope(3, 1, 2, 0, 1, 0.01) == RK_OK);
        wire->push(23, device_wire6::HomingControlAck6{91, 3, 1, 1});
        assert(homing->sample(700'000, measured) == RK_OK);
        assert(homing->homing_control_status(3) == RK_ERROR_STALE_STATE);
        assert(std::abs(measured.position[1] - 0.3) < 1e-6);
        assert(homing->sample(501'000'000, measured) == RK_ERROR_BACKEND);
        assert(homing->homing_control_status(3) == RK_ERROR_BACKEND);
    }
    {
        auto wrong = std::make_unique<MockLink>();
        wrong->controller.fill(4);
        rk_result reason = RK_OK;
        auto rejected = Rkd6Endpoint::attach(std::move(wrong), blueprint,
            std::array<std::uint8_t, 16>{7, 7, 7, 7, 7, 7, 7, 7,
                7, 7, 7, 7, 7, 7, 7, 7},
            89, 1e-6, 500'000, 100'000, 40'000, 500'000'000, {}, &reason);
        assert(!rejected && reason == RK_ERROR_MODEL_MISMATCH);
        auto fast = blueprint;
        fast.owner_period_ns = 1'000'000;
        auto short_queue = std::make_unique<MockLink>();
        short_queue->controller.fill(4);
        reason = RK_OK;
        rejected = Rkd6Endpoint::attach(std::move(short_queue), fast,
            std::array<std::uint8_t, 16>{4, 4, 4, 4, 4, 4, 4, 4,
                4, 4, 4, 4, 4, 4, 4, 4},
            90, 1e-6, 500'000, 100'000, 40'000, 500'000'000, {}, &reason);
        assert(!rejected && reason == RK_ERROR_UNSUPPORTED);
    }
    {
        // A board that reports another id, or read other bytes, or has fewer channels than the
        // layout wires, or generates another step tick, is refused with its reason.
        const std::array<std::uint8_t, 16> seven{7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7};
        rk_result reason = RK_OK;
        auto attach = [&](MockLink &&setup, std::span<const DeviceActuator6> layout,
                          const std::array<std::uint8_t, 16> &expected, std::uint32_t step_tick) {
            auto link = std::make_unique<MockLink>(std::move(setup));
            reason = RK_OK;
            return Rkd6Endpoint::attach(std::move(link), blueprint, expected, 91, 1e-6, 500'000,
                100'000, step_tick, 500'000'000, layout, &reason);
        };
        MockLink healthy;
        healthy.controller = seven;
        assert(attach(MockLink(healthy), {}, seven, 40'000));
        MockLink other = healthy;
        other.reported_controller = std::array<std::uint8_t, 16>{9, 9, 9, 9, 9, 9, 9, 9,
            9, 9, 9, 9, 9, 9, 9, 9};
        assert(!attach(MockLink(other), {}, seven, 40'000) && reason == RK_ERROR_MODEL_MISMATCH);
        MockLink flipped = healthy;
        flipped.digest_flip = 1;
        assert(!attach(MockLink(flipped), {}, seven, 40'000) && reason == RK_ERROR_MODEL_MISMATCH);
        assert(!attach(MockLink(healthy), {}, seven, 20'000) && reason == RK_ERROR_MODEL_MISMATCH);
        // The host never asks a board to configure itself for no controller.
        assert(!attach(MockLink(healthy), {}, std::array<std::uint8_t, 16>{}, 40'000) &&
            reason == RK_ERROR_INVALID_ARGUMENT);
        auto wide = blueprint;
        wide.joint_count = 2;
        wide.joints[1] = wide.joints[0];
        MockLink narrow = healthy;
        narrow.board_channels = 1;
        auto link = std::make_unique<MockLink>(narrow);
        auto refused = Rkd6Endpoint::attach(std::move(link), wide, seven, 92, 1e-6, 500'000,
            100'000, 40'000, 500'000'000, {}, &reason);
        assert(!refused && reason == RK_ERROR_MODEL_MISMATCH);
        // identify reads the board's id from a refused session.
        auto probe = std::make_unique<MockLink>(healthy);
        probe->reported_controller = std::array<std::uint8_t, 16>{1, 2, 3, 4, 5, 6, 7, 8,
            9, 10, 11, 12, 13, 14, 15, 16};
        std::array<std::uint8_t, 16> found{};
        assert(Rkd6Endpoint::identify(std::move(probe), 5, found) == RK_OK);
        assert(found[0] == 1 && found[15] == 16);
    }
    {
        auto mismatched = std::make_unique<MockLink>();
        auto *device = mismatched.get();
        device->controller.fill(7);
        auto endpoint = Rkd6Endpoint::attach(std::move(mismatched), blueprint,
            device->controller, 88, 1e-6, 500'000, 100'000);
        assert(endpoint);
        rk_robot_state state{};
        assert(endpoint->sample(0, state) == RK_OK);
        device_wire6::QueueStatus6 wrong{};
        wrong.queue_revision = 7;
        device->push(14, wrong);
        assert(endpoint->sample(200'000, state) == RK_OK);
        assert(endpoint->diagnostic_code() != 0);
        assert(std::string(endpoint->fault_reason()) == "queue_revision_mismatch");
    }
    {
        auto bench = blueprint;
        bench.joint_count = 2;
        bench.joints[1] = bench.joints[0];
        auto minimal_link = std::make_unique<MockLink>();
        minimal_link->minimal = true;
        minimal_link->controller.fill(9);
        auto qualified = Rkd6Endpoint::attach(std::move(minimal_link), bench,
            std::array<std::uint8_t, 16>{9, 9, 9, 9, 9, 9, 9, 9,
                9, 9, 9, 9, 9, 9, 9, 9},
            78, 1e-5, 30'000'000, 100'000);
        assert(qualified);
    }
    auto link = std::make_unique<MockLink>();
    auto *observed = link.get();
    observed->controller.fill(7);
    auto endpoint = Rkd6Endpoint::attach(std::move(link), blueprint,
        observed->controller, 77, 1e-6, 500'000, 100'000);
    assert(endpoint);
    rk_robot_state state{};
    assert(endpoint->sample(0, state) == RK_OK);
    assert(state.effort[0] == 2.0);
    auto sensor_packet = [&](std::uint64_t session, std::uint64_t sequence, std::uint64_t ticks, float current) {
        device_wire6::Sensor6Header header{session, ticks, sequence, 0, 6};
        std::vector<std::uint8_t> body(header.SIZE + 6 * device_wire6::Sensor6Value::SIZE);
        assert(device_wire6::encode(header, std::span(body).first(header.SIZE)));
        const float values[] = {1, current, 24, 0, 0, 6400};
        for (std::size_t i = 0; i < 6; ++i) {
            device_wire6::Sensor6Value value{values[i]};
            assert(device_wire6::encode(value, std::span(body).subspan(header.SIZE + i * value.SIZE, value.SIZE)));
        }
        std::vector<std::uint8_t> frame;
        assert(device_frame6::encode(17, body, frame)); observed->incoming.push_back(std::move(frame));
    };
    sensor_packet(77, 2, 100, 240);
    assert(endpoint->sample(100'000, state) == RK_OK);
    assert(state.sensor_count == 1 && state.sensors[0].value_count == 6);
    assert(state.sensors[0].sequence == 2 && state.sensors[0].source_timestamp_ns == 100'000);
    assert(state.sensors[0].received_timestamp_ns == 100'000);
    assert(RK_SENSOR_VALUE(state, 0, 0) == 1 && RK_SENSOR_VALUE(state, 0, 1) == 240);
    sensor_packet(76, 3, 101, 10); // Wrong deployment session.
    sensor_packet(77, 1, 101, 20); // Older acquisition sequence.
    sensor_packet(77, 3, 99, 30); // Device acquisition time moved backwards.
    assert(endpoint->sample(110'000, state) == RK_OK);
    assert(state.sensors[0].sequence == 2 && RK_SENSOR_VALUE(state, 0, 1) == 240);
    sensor_packet(77, 3, 102, 250);
    assert(endpoint->sample(120'000, state) == RK_OK);
    assert(state.sensors[0].sequence == 3 && RK_SENSOR_VALUE(state, 0, 1) == 250);

    assert(endpoint->sample(200'000, state) == RK_OK);
    assert(state.effort[0] == 2.0);
    assert(endpoint->sample(100'000'000, state) == RK_OK);
    assert(endpoint->sample(100'200'000, state) == RK_OK);
    robotkit::PlanRequest plan{};
    plan.plan_id = 8;
    plan.sequence = 1;
    plan.ends_at_rest = 1;
    plan.segments.segments.resize(1);
    auto &segment = plan.segments.segments[0];
    segment.duration_ns = 1'000'000'000;
    segment.degree = 1;
    segment.joint_count = 1;
    segment.coefficients[0].value[1] = 0.5;
    auto too_fast = plan;
    too_fast.segments.segments.resize(5);
    for (std::size_t i = 0; i < 5; ++i) {
        auto &row = too_fast.segments.segments[i];
        row.time_from_start_ns = i * 1'000'000;
        row.duration_ns = 1'000'000;
        row.degree = 1;
        row.joint_count = 1;
        row.coefficients[0].value[1] = 0;
    }
    assert(endpoint->submit_device_plan(too_fast, 0, 100'200'000, 20'000'000,
        blueprint) == RK_ERROR_LIMIT);
    assert(observed->queue_begin_frames == 0 && observed->segment_frames == 0);
    assert(endpoint->submit_device_plan(plan, 0, 100'200'000, 20'000'000,
        blueprint) == RK_OK);
    assert(observed->queue_begin_frames == 1);
    assert(observed->segment_frames == 1);
    assert(observed->commit_frames == 1);
    assert(endpoint->committed_until_ticks() > 0);
    device_wire6::QueueStatus6 status{};
    status.queue_revision = 1;
    status.committed_until_ticks = endpoint->committed_until_ticks();
    // The device holds plan 8's one segment, which the commit runs through.
    status.received_until_ticks = status.committed_until_ticks;
    status.executing_plan_id = 8;
    status.path_clock_ticks = status.committed_until_ticks - 100;
    status.rate = 1.0f;
    status.remaining_segments = 3;
    observed->push(14, status);
    assert(endpoint->sample(100'400'000, state) == RK_OK);
    assert(state.trajectory_active == 1 && state.active_plan_id == 8);
    assert(state.trajectory_queue_depth == 1 && state.committed_until_ns > 0);
    auto late = plan;
    late.replace_after_plan_id = 8;
    assert(endpoint->submit_device_plan(late, 500'000'000, 100'400'000,
        520'000'000, blueprint) == RK_ERROR_INVALID_STATE);
    // The device has only received the first plan's segment; an anchor beyond
    // its received horizon cannot be repaired by later pending host segments.
    assert(endpoint->submit_device_plan(late, 2'000'000'000,
        100'400'000, 2'020'000'000, blueprint) == RK_ERROR_INVALID_STATE);
    auto replacement = plan;
    replacement.plan_id = 9;
    replacement.replace_after_plan_id = 8;
    replacement.start_position[0] = 0.5;
    replacement.segments.segments[0].degree = 2;
    replacement.segments.segments[0].coefficients[0].value[0] = 0.5;
    assert(endpoint->submit_device_plan(replacement, 1'000'000'000,
        100'400'000, 1'020'000'000, blueprint) == RK_OK);
    // The boundary goes at once; the segment waits until the line clears within an
    // owner period, so a commit never queues behind a backlog of segments.
    assert(observed->queue_begin_frames == 2 && observed->segment_frames == 1);
    status.queue_revision = 2;
    status.path_clock_ticks = endpoint->committed_until_ticks() + 2'000'000;
    status.remaining_segments = 4;
    observed->push(14, status);
    assert(endpoint->sample(150'000'000, state) == RK_OK);
    assert(observed->segment_frames == 2);
    // The next status retires the segment the device has since run past.
    observed->push(14, status);
    assert(endpoint->sample(150'200'000, state) == RK_OK);
    assert(endpoint->bookkeeping_counts().first == 0);
    // Queue status alone cannot retire the timing owner of an older state.
    assert(endpoint->bookkeeping_counts().second == 2);
    device_wire6::State6Header caught_up{};
    caught_up.session=77;caught_up.actuator_count=1;
    caught_up.timestamp_ticks=200'300;caught_up.path_clock_ticks=status.path_clock_ticks;
    std::vector<std::uint8_t> state_body(caught_up.SIZE+device_wire6::ActuatorState6::SIZE);
    assert(device_wire6::encode(caught_up,std::span(state_body).first(caught_up.SIZE)));
    device_wire6::ActuatorState6 actuator{};
    assert(device_wire6::encode(actuator,std::span(state_body).subspan(caught_up.SIZE)));
    std::vector<std::uint8_t> state_frame;
    assert(device_frame6::encode(15,state_body,state_frame));
    observed->incoming.push_back(std::move(state_frame));
    observed->push(14,status);
    assert(endpoint->sample(150'300'000,state)==RK_OK);
    assert(endpoint->bookkeeping_counts().second == 1);
    observed->jump_ticks = 10'000;
    assert(endpoint->sample(200'000'000, state) == RK_OK);
    assert(endpoint->sample(200'200'000, state) == RK_OK);
    assert(endpoint->diagnostic_code() == 0);
    assert(endpoint->sample(300'000'000, state) == RK_OK);
    assert(endpoint->sample(300'200'000, state) == RK_OK);
    assert(endpoint->sample(400'000'000, state) == RK_OK);
    assert(endpoint->sample(400'200'000, state) == RK_OK);
    assert(endpoint->diagnostic_code() == RK_FAULT_CLOCK_SYNC_LOST);
    assert(std::string(endpoint->fault_reason()) == "clock_sync_lost");
    assert(endpoint->submit_device_plan(plan, 0, 200'200'000, 20'000'000,
        blueprint) == RK_ERROR_INVALID_STATE);

    // 1. Silent device: once State6 ages past link_loss_timeout_ns (500 ms), sample() returns RK_ERROR_STALE_STATE.
    {
        auto link = std::make_unique<MockLink>();
        auto *mock = link.get();
        mock->controller.fill(7);
        auto ep = Rkd6Endpoint::attach(std::move(link), blueprint, mock->controller,
            101, 1e-6, 500'000, 100'000);
        assert(ep);
        rk_robot_state st{};
        assert(ep->sample(0, st) == RK_OK);
        // Oversized remaining_segments must not underflow trajectory_queue_depth.
        device_wire6::QueueStatus6 bad_status{};
        bad_status.remaining_segments = 999;
        mock->push(14, bad_status);
        assert(ep->sample(100'000'000, st) == RK_OK);
        assert(st.trajectory_queue_depth <= 4);
        assert(ep->sample(499'999'999, st) == RK_OK);
        assert(ep->sample(500'000'000, st) == RK_ERROR_STALE_STATE);
        // Fatal transport failure (e.g. EOF / EIO) fails immediately even before timeout.
        mock->transport_failed = true;
        assert(ep->sample(500'000'001, st) == RK_ERROR_BACKEND);
    }

    // 2. Failed STOP / ABORT / ESTOP must clear pending_ and never continue streaming segments.
    for (rk_command_kind stop_kind : {RK_COMMAND_ABORT, RK_COMMAND_STOP, RK_COMMAND_EMERGENCY_STOP}) {
        auto link = std::make_unique<MockLink>();
        auto *mock = link.get();
        mock->controller.fill(7);
        mock->line_baud = 115'200;
        auto ep = Rkd6Endpoint::attach(std::move(link), blueprint, mock->controller,
            102, 1e-6, 500'000, 100'000);
        assert(ep);
        rk_robot_state st{};
        for (const std::uint64_t t : {0ull, 200'000ull, 100'000'000ull, 100'200'000ull})
            assert(ep->sample(t, st) == RK_OK);
        // Hold segments in pending_ by reporting 0 received bytes.
        mock->reported_received = 0;
        device_wire6::QueueStatus6 qs{};
        qs.remaining_segments = 4;
        mock->push(14, qs);
        assert(ep->submit_device_plan(plan, 0, 100'300'000, 20'000'000, blueprint) == RK_OK);
        assert(ep->sample(100'310'000, st) == RK_OK);
        assert(mock->segment_frames == 0);
        // Fail the stop frame transmission.
        mock->fail_next_send = true;
        rk_robot_command cmd{};
        cmd.kind = stop_kind;
        assert(ep->apply(cmd) == RK_ERROR_BACKEND);
        // Even after backlog clears, pump_queue() must not stream any pending segments and sample() must fail.
        mock->reported_received = mock->received_bytes;
        mock->push(14, qs);
        assert(ep->sample(175'000'000, st) == RK_ERROR_BACKEND);
        assert(mock->segment_frames == 0);
        assert(ep->submit_device_plan(plan, 0, 175'100'000, 20'000'000, blueprint) == RK_ERROR_SAFETY_STOPPED);
    }
}
