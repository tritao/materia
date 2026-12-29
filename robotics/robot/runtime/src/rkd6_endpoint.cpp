#include "rkd6_endpoint.hpp"
#include "device_frame6.hpp"
#include "device_publication6.hpp"
#include "coupling_terms.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstdio>
#include <limits>
#include <string>

namespace robotkit {

namespace {

bool is_zero(const std::array<std::uint8_t, 16> &id) {
    return std::all_of(id.begin(), id.end(), [](std::uint8_t byte) { return byte == 0; });
}

std::string controller_hex(const std::array<std::uint8_t, 16> &id) {
    char text[33];
    for (std::size_t i = 0; i < id.size(); ++i) std::snprintf(text + 2 * i, 3, "%02x", id[i]);
    return text;
}

/** 64-bit FNV-1a of a SESSION_BEGIN6 payload after its `session` field. */
std::uint64_t device_wire6_config_digest(std::span<const std::uint8_t> payload) {
    std::uint64_t hash = 14695981039346656037ULL;
    for (std::size_t i = 8; i < payload.size(); ++i) {
        hash ^= payload[i];
        hash *= 1099511628211ULL;
    }
    return hash;
}

} // namespace

BufferedLinkQualification6::BufferedLinkQualification6(unsigned baud, std::uint8_t actuators,
    std::uint16_t capacity, std::uint64_t processing_ns, std::uint64_t guard_ns, std::uint64_t owner_period_ns)
    : capacity_(capacity), guard_ns_(guard_ns) {
    const auto bytes = device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE +
        device_wire6::Segment6Header::SIZE + actuators * device_wire6::Segment6Coefficients::SIZE;
    // The blueprint allowance is one-way latency, not a serialized CPU service
    // rate. Successive packets can be in flight through that latency together.
    latency_ns_ = processing_ns;
    service_ns_ = baud && actuators ? std::ceil(10.0L * bytes * 1e9L / baud)
        : std::numeric_limits<long double>::infinity();
    if (owner_period_ns && std::isfinite(service_ns_)) {
        const auto commit_ns = std::ceil(10.0L * (device_frame6::HEADER_SIZE +
            device_frame6::CRC_SIZE + device_wire6::Commit6::SIZE) * 1e9L / baud);
        // At zero clock uncertainty, the backlog budget is one owner period
        // minus a commit frame. Reserve the loss from sending whole-frame batches.
        const auto frames = std::floor(std::max(0.0L, owner_period_ns - commit_ns) / service_ns_);
        service_ns_ = frames > 0 ? std::max(service_ns_, std::ceil(owner_period_ns / frames))
            : std::numeric_limits<long double>::infinity();
    }
}

bool BufferedLinkQualification6::append(std::uint64_t duration_ns) {
    if (!capacity_ || !duration_ns || !std::isfinite(service_ns_)) return false;
    auto delivery = delivered_ns_;
    if (ends_.size() == capacity_) {
        // The oldest row must finish before its slot can receive another row. The
        // owner may see that release late; queued serial work and clock error add delay.
        delivery = std::max(delivery, ends_.front() + guard_ns_ + latency_ns_) + service_ns_;
        if (delivery > elapsed_ns_) return false;
        ends_.pop_front();
    }
    delivered_ns_ = delivery;
    elapsed_ns_ += duration_ns;
    ends_.push_back(elapsed_ns_);
    return true;
}

std::uint64_t Rkd6Endpoint::minimum_baud(std::uint8_t actuator_count,
    std::uint64_t minimum_segment_ns) {
    if (actuator_count == 0 || minimum_segment_ns == 0) return UINT64_MAX;
    const auto bytes = device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE +
        device_wire6::Segment6Header::SIZE +
        actuator_count * device_wire6::Segment6Coefficients::SIZE +
        device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE + device_wire6::Commit6::SIZE;
    return static_cast<std::uint64_t>(std::ceil(
        10.0L * bytes * 1e9L / minimum_segment_ns));
}

std::uint16_t Rkd6Endpoint::minimum_queue_depth(unsigned baud, std::uint8_t actuator_count,
    std::uint64_t minimum_segment_ns, std::uint64_t link_latency_ns,
    std::uint64_t clock_uncertainty_ns, std::uint64_t processing_allowance_ns) {
    if (baud == 0 || minimum_segment_ns == 0) return UINT16_MAX;
    const auto bytes = device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE +
        device_wire6::Segment6Header::SIZE +
        actuator_count * device_wire6::Segment6Coefficients::SIZE;
    const auto frame_ns = std::ceil(10.0L * bytes * 1e9L / baud);
    const auto depth = std::ceil((frame_ns + link_latency_ns + processing_allowance_ns +
        2.0L * clock_uncertainty_ns) / minimum_segment_ns) + 1;
    return static_cast<std::uint16_t>(std::min<long double>(depth, UINT16_MAX));
}

Rkd6Endpoint::Rkd6Endpoint(std::unique_ptr<Rkd6Transport> transport,
    device_wire6::SessionAck6 ack, double target_error, std::uint64_t clock_bound_ns,
    std::uint64_t link_latency_ns, std::vector<DeviceActuator6> layout,
    std::uint32_t joint_count)
    : transport_(std::move(transport)), ack_(ack), layout_(std::move(layout)),
      joint_count_(joint_count), clock_(ack.device_tick_hz, clock_bound_ns), target_error_(target_error),
      link_latency_ns_(link_latency_ns) {}

std::shared_ptr<Rkd6Endpoint> Rkd6Endpoint::attach(std::unique_ptr<Rkd6Transport> transport,
    const rk_robot_runtime_blueprint &blueprint, std::array<std::uint8_t, 16> expected_controller,
    std::uint64_t session, double target_error, std::uint64_t clock_bound_ns,
    std::uint64_t link_latency_ns, std::uint32_t step_tick_hz,
    std::uint64_t link_loss_timeout_ns, std::span<const DeviceActuator6> layout,
    rk_result *error, std::span<const DeviceInput6> inputs) {
    if (error) *error = RK_ERROR_BACKEND;
    const auto actuator_count = layout.empty() ? blueprint.joint_count : layout.size();
    if (!transport || session == 0 || blueprint.joint_count == 0 ||
        blueprint.joint_count > device_wire6::MAX_ACTUATORS ||
        actuator_count == 0 || actuator_count > device_wire6::MAX_ACTUATORS ||
        !std::isfinite(target_error) || target_error < 0 || clock_bound_ns == 0 ||
        step_tick_hz == 0 || link_loss_timeout_ns == 0 ||
        blueprint.channel_count > RK_MAX_PROCESS_CHANNELS ||
        is_zero(expected_controller)) {
        if (error) *error = RK_ERROR_INVALID_ARGUMENT;
        return {};
    }
    device_wire6::SessionBegin6 begin{};
    begin.session = session;
    begin.protocol_version = device_wire6::PROTOCOL_VERSION;
    begin.expected_controller = expected_controller;
    begin.actuator_count = static_cast<std::uint8_t>(actuator_count);
    begin.max_degree = 5;
    begin.step_tick_hz = step_tick_hz;
    begin.link_loss_timeout_ns = link_loss_timeout_ns;
    begin.channel_count = static_cast<std::uint8_t>(blueprint.channel_count);
    for (std::uint32_t i = 0; i < blueprint.channel_count; ++i) {
        const auto &channel = blueprint.channels[i];
        begin.channel_kind[i] = static_cast<std::uint8_t>(channel.kind);
        begin.safe_digital[i] = static_cast<std::uint8_t>(channel.safe_value.digital);
        begin.channel_stop_policy[i] = static_cast<std::uint8_t>(channel.stop_policy);
        if (!std::isfinite(channel.safe_value.analog) ||
            !std::isfinite(channel.safe_value.argument) ||
            std::abs(channel.safe_value.analog) > std::numeric_limits<float>::max() ||
            std::abs(channel.safe_value.argument) > std::numeric_limits<float>::max()) return {};
        begin.safe_analog[i] = static_cast<float>(channel.safe_value.analog);
        begin.safe_argument[i] = static_cast<float>(channel.safe_value.argument);
        std::memcpy(begin.channel_id.data() + i * RK_PROCESS_CHANNEL_ID_BYTES,
            channel.id, RK_PROCESS_CHANNEL_ID_BYTES);
        std::memcpy(begin.safe_command.data() + i * RK_PROCESS_COMMAND_BYTES,
            channel.safe_value.command, RK_PROCESS_COMMAND_BYTES);
    }
    for (std::size_t i = 0; i < actuator_count; ++i) {
        const auto mapping = layout.empty() ? DeviceActuator6{static_cast<std::uint8_t>(i)} : layout[i];
        if (mapping.measured_joint() >= blueprint.joint_count ||
            !std::isfinite(mapping.measured_ratio()) || mapping.measured_ratio() == 0 ||
            !std::isfinite(mapping.measured_offset()) || mapping.joint >= blueprint.joint_count ||
            !std::isfinite(mapping.ratio) ||
            mapping.ratio == 0 || !std::isfinite(mapping.offset) ||
            !std::isfinite(mapping.steps_per_unit) || mapping.steps_per_unit <= 0 ||
            mapping.min_step_ticks == 0 ||
            !std::isfinite(mapping.dual_drive_skew_bound) || mapping.dual_drive_skew_bound < 0)
            return {};
        const auto &joint = blueprint.joints[mapping.joint];
        const double max_accel = std::abs(mapping.ratio) * joint.max_acceleration;
        const double step_rate_limit = static_cast<double>(step_tick_hz) /
            (static_cast<double>(mapping.min_step_ticks) * mapping.steps_per_unit);
        double max_vel = step_rate_limit;
        if ((joint.limit_flags & RK_LIMIT_VELOCITY) != 0) {
            const double joint_vel = std::abs(mapping.ratio) * joint.max_velocity;
            max_vel = layout.empty() ? joint_vel : std::min(joint_vel, step_rate_limit);
        } else if (std::isfinite(joint.max_velocity) && joint.max_velocity > 0.0) {
            const double joint_vel = std::abs(mapping.ratio) * joint.max_velocity;
            max_vel = layout.empty() ? joint_vel : std::min(joint_vel, step_rate_limit);
        }
        const double bound0 = mapping.ratio * (joint.lower_limit - mapping.offset);
        const double bound1 = mapping.ratio * (joint.upper_limit - mapping.offset);
        const double lower_limit = std::min(bound0, bound1);
        const double upper_limit = std::max(bound0, bound1);
        const bool has_overtravel = blueprint.struct_size >=
            offsetof(rk_robot_runtime_blueprint, joint_overtravel) + sizeof(blueprint.joint_overtravel);
        const double overtravel = has_overtravel ? std::abs(mapping.ratio) * blueprint.joint_overtravel[mapping.joint] : 0.0;
        if (!std::isfinite(max_accel) || max_accel <= 0.0 ||
            max_accel > std::numeric_limits<float>::max() ||
            !std::isfinite(max_vel) || max_vel <= 0.0 ||
            max_vel > std::numeric_limits<float>::max() ||
            !std::isfinite(lower_limit) || !std::isfinite(upper_limit) || !(lower_limit < upper_limit) ||
            !std::isfinite(overtravel) || overtravel < 0.0)
            return {};
        begin.actuator_max_acceleration[i] = static_cast<float>(max_accel);
        begin.actuator_max_velocity[i] = static_cast<float>(max_vel);
        begin.actuator_lower_limit[i] = lower_limit;
        begin.actuator_upper_limit[i] = upper_limit;
        begin.actuator_overtravel[i] = overtravel;
        begin.steps_per_unit[i] = mapping.steps_per_unit;
        begin.min_step_ticks[i] = mapping.min_step_ticks;
        begin.direction_setup_ticks[i] = mapping.direction_setup_ticks;
        begin.actuator_joint[i] = mapping.joint;
        begin.actuator_ratio[i] = mapping.ratio;
        begin.dual_drive_skew_bound[i] = static_cast<float>(mapping.dual_drive_skew_bound);
        begin.max_acceleration = std::max(begin.max_acceleration,
            begin.actuator_max_acceleration[i]);
    }
    if (inputs.size() > 64) return {};
    begin.input_count = static_cast<std::uint8_t>(inputs.size());
    for (std::size_t i = 0; i < inputs.size(); ++i) {
        if (inputs[i].actuator >= actuator_count || inputs[i].switch_id.empty()) return {};
        for (std::size_t j = 0; j < i; ++j)
            if (inputs[j].switch_id == inputs[i].switch_id) return {};
        begin.input_actuator[i] = inputs[i].actuator;
        if (inputs[i].active_high) begin.input_active_high |= std::uint64_t{1} << i;
    }
    if (begin.max_acceleration <= 0 || !std::isfinite(begin.max_acceleration)) return {};
    std::vector<std::uint8_t> payload(begin.SIZE);
    if (!device_wire6::encode(begin, payload)) return {};
    std::vector<std::uint8_t> frame;
    if (!device_frame6::encode(1, payload, frame) || !transport->send(frame)) return {};
    const auto digest = device_wire6_config_digest(payload);
    std::vector<std::uint8_t> reply;
    device_wire6::SessionAck6 ack{};
    bool acknowledged = false;
    while (transport->receive(reply)) {
        device_frame6::Frame decoded{};
        if (!device_frame6::decode(reply, decoded)) return {};
        if (decoded.kind == 2) {
            acknowledged = device_wire6::decode(decoded.payload, ack);
            break;
        }
    }
    if (!acknowledged || ack.session != session) {
        std::fprintf(stderr, "Rkd6Endpoint: the device did not acknowledge the session\n");
        if (error) *error = RK_ERROR_BACKEND;
        return {};
    }
    if (ack.protocol_version != device_wire6::PROTOCOL_VERSION) {
        std::fprintf(stderr, "Rkd6Endpoint: device speaks protocol %u, the host speaks %u\n",
            ack.protocol_version, device_wire6::PROTOCOL_VERSION);
        if (error) *error = RK_ERROR_UNSUPPORTED;
        return {};
    }
    // The board says who it is even when it refuses, so a wrong board is named, not just refused.
    if (ack.controller != expected_controller) {
        std::fprintf(stderr, "Rkd6Endpoint: the deployment is for controller %s but the device is "
            "controller %s (robotd identify prints a board's id)\n",
            controller_hex(expected_controller).c_str(), controller_hex(ack.controller).c_str());
        if (error) *error = RK_ERROR_MODEL_MISMATCH;
        return {};
    }
    if (ack.actuator_count < actuator_count) {
        std::fprintf(stderr, "Rkd6Endpoint: the layout wires %zu channels but the board has %u\n",
            static_cast<std::size_t>(actuator_count), ack.actuator_count);
        if (error) *error = RK_ERROR_MODEL_MISMATCH;
        return {};
    }
    if (ack.step_tick_hz != step_tick_hz) {
        std::fprintf(stderr, "Rkd6Endpoint: the deployment plans for a %u Hz step tick but the "
            "board generates %u Hz\n", step_tick_hz, ack.step_tick_hz);
        if (error) *error = RK_ERROR_MODEL_MISMATCH;
        return {};
    }
    if (ack.config_digest != digest) {
        std::fprintf(stderr, "Rkd6Endpoint: the device configured itself from a different session "
            "than the host sent (digest %016llx, expected %016llx)\n",
            static_cast<unsigned long long>(ack.config_digest),
            static_cast<unsigned long long>(digest));
        if (error) *error = RK_ERROR_MODEL_MISMATCH;
        return {};
    }
    if (ack.status != 1 ||
        ack.actuator_count != actuator_count || ack.device_tick_hz == 0 ||
        ack.step_tick_hz == 0 || ack.segment_capacity == 0 || ack.max_degree > 5 ||
        (ack.profile != 1 && ack.profile != 2) ||
        (ack.profile == 2 && ack.max_degree != 1)) {
        std::fprintf(stderr, "Rkd6Endpoint: the device refused the session configuration "
            "(status %u, %u channels)\n", ack.status, ack.actuator_count);
        if (error) *error = RK_ERROR_UNSUPPORTED;
        return {};
    }
    const auto period_ns = blueprint.owner_period_ns ? blueprint.owner_period_ns : 10'000'000ULL;
    const auto allowance_ns = blueprint.serial_processing_allowance_ns
        ? blueprint.serial_processing_allowance_ns : 2'000'000ULL;
    const auto required_baud = minimum_baud(ack.actuator_count, period_ns);
    const auto required_depth = minimum_queue_depth(transport->baud(), ack.actuator_count,
        period_ns, link_latency_ns, clock_bound_ns, allowance_ns);
    const auto segment_bytes = device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE +
        device_wire6::Segment6Header::SIZE +
        ack.actuator_count * device_wire6::Segment6Coefficients::SIZE;
    // Processing is the declared one-way latency, not serialized CPU service.
    // Cover it with queue depth/prefill. Baud covers a row plus its compact commit.
    const auto minimum_period_ns = transport->baud() == 0 ? UINT64_MAX :
        static_cast<std::uint64_t>(std::ceil(10.0L * (segment_bytes+
            device_frame6::HEADER_SIZE+device_frame6::CRC_SIZE+device_wire6::Commit6::SIZE)*1e9L/transport->baud()));
    if (transport->baud() < required_baud || ack.segment_capacity < required_depth) {
        std::fprintf(stderr, "Rkd6Endpoint: unqualified serial link: minimum_baud=%llu "
            "minimum_queue_depth=%u minimum_period_ns=%llu configured_period_ns=%llu configured_baud=%u configured_queue_depth=%u\n",
            static_cast<unsigned long long>(required_baud), required_depth,
            static_cast<unsigned long long>(minimum_period_ns),
            static_cast<unsigned long long>(period_ns),
            transport->baud(), ack.segment_capacity);
        if (error) *error = RK_ERROR_UNSUPPORTED;
        return {};
    }
    auto endpoint = std::shared_ptr<Rkd6Endpoint>(new Rkd6Endpoint(
        std::move(transport), ack, target_error, clock_bound_ns, link_latency_ns,
        std::vector<DeviceActuator6>(layout.begin(), layout.end()), blueprint.joint_count));
    endpoint->input_layout_.assign(inputs.begin(), inputs.end());
    endpoint->control_timeout_ns_ = link_loss_timeout_ns;
    if (!endpoint->configure_feedback(blueprint)) {
        if (error) *error = RK_ERROR_MODEL_MISMATCH;
        return {};
    }
    endpoint->owner_period_ns_ = period_ns;
    if (error) *error = RK_OK;
    return endpoint;
}

bool Rkd6Endpoint::configure_feedback(const rk_robot_runtime_blueprint &blueprint) {
    return feedback_.configure(blueprint,layout_);
}

void Rkd6Endpoint::reconstruct_feedback(rk_robot_state &state) const {
    feedback_.apply(state.position,state.velocity);
}

rk_result Rkd6Endpoint::identify(std::unique_ptr<Rkd6Transport> transport,
    std::uint64_t session, std::array<std::uint8_t, 16> &controller) {
    if (!transport || session == 0) return RK_ERROR_INVALID_ARGUMENT;
    // A session for the all-zero controller is one no board accepts; its refusal carries the
    // board's own id, which is all this asks for.
    device_wire6::SessionBegin6 begin{};
    begin.session = session;
    begin.protocol_version = device_wire6::PROTOCOL_VERSION;
    begin.actuator_count = 1;
    begin.max_degree = 5;
    begin.step_tick_hz = 1;
    begin.max_acceleration = 1.0f;
    begin.actuator_max_acceleration[0] = 1.0f;
    begin.actuator_max_velocity[0] = 1.0f;
    begin.actuator_lower_limit[0] = -1.0;
    begin.actuator_upper_limit[0] = 1.0;
    begin.actuator_overtravel[0] = 0.0;
    begin.steps_per_unit[0] = 1.0f;
    begin.min_step_ticks[0] = 1;
    begin.actuator_ratio[0] = 1.0f;
    begin.link_loss_timeout_ns = 1;
    std::vector<std::uint8_t> payload(begin.SIZE), frame, reply;
    if (!device_wire6::encode(begin, payload) || !device_frame6::encode(1, payload, frame) ||
        !transport->send(frame)) return RK_ERROR_BACKEND;
    while (transport->receive(reply)) {
        device_frame6::Frame decoded{};
        if (!device_frame6::decode(reply, decoded)) return RK_ERROR_BACKEND;
        device_wire6::SessionAck6 ack{};
        if (decoded.kind != 2 || !device_wire6::decode(decoded.payload, ack) || ack.session != session)
            continue;
        if (ack.protocol_version != device_wire6::PROTOCOL_VERSION) {
            std::fprintf(stderr, "Rkd6Endpoint: device speaks protocol %u, the host speaks %u\n",
                ack.protocol_version, device_wire6::PROTOCOL_VERSION);
            return RK_ERROR_UNSUPPORTED;
        }
        controller = ack.controller;
        return RK_OK;
    }
    return RK_ERROR_BACKEND;
}

bool Rkd6Endpoint::send_record(std::uint8_t kind, std::span<const std::uint8_t> payload) {
    std::vector<std::uint8_t> frame;
    if (!device_frame6::encode(kind, payload, frame) || !transport_->send(frame)) return false;
    sent_bytes_ += frame.size();
    // Ten bits a byte on the line; frames queue behind each other.
    link_free_at_ns_ = std::max(link_free_at_ns_, now_ns_) + static_cast<std::uint64_t>(
        std::ceil(10.0L * frame.size() * 1e9L / std::max(1u, transport_->baud())));
    return true;
}

bool Rkd6Endpoint::send_segment(const DeviceSegment6 &segment) {
    std::vector<std::uint8_t> body(segment.header.SIZE +
        segment.coefficients.size() * device_wire6::Segment6Coefficients::SIZE);
    if (!device_wire6::encode(segment.header, std::span(body).first(segment.header.SIZE)))
        return false;
    for (std::size_t i = 0; i < segment.coefficients.size(); ++i)
        if (!device_wire6::encode(segment.coefficients[i], std::span(body).subspan(
            segment.header.SIZE + i * device_wire6::Segment6Coefficients::SIZE,
            device_wire6::Segment6Coefficients::SIZE))) return false;
    return send_record(6, body);
}

bool Rkd6Endpoint::clock_commit_ready(std::uint64_t through_ticks) const {
    if(!clock_window_)return true;
    const auto &window=*clock_window_;
    const auto last=std::find_if(sent_.begin(),sent_.end(),[&](const auto &row){
        return row.header.t0_ticks+row.header.duration_ticks==through_ticks;});
    if(last==sent_.end() || through_ticks>window.support_until_ticks)return false;
    const auto span=3ULL*window.width_periods*window.owner_period_ticks;
    const auto support=span/2+span%2+window.owner_period_ticks;
    if(!last->header.ends_at_rest && through_ticks<support)return false;
    const auto primary=std::min<std::uint64_t>(window.primary_until_ticks,
        last->header.ends_at_rest?through_ticks:through_ticks-support);
    const auto bound=transport_->timebase_bound();
    if(!bound || !std::isfinite(bound->maximum_tick_rate_hz) || bound->maximum_tick_rate_hz<=0)return false;
    const long double at_delivery=static_cast<long double>(queue_cursor_ticks())+
        std::ceil(static_cast<long double>(commit_margin_ns())*bound->maximum_tick_rate_hz/1e9L);
    return primary>at_delivery;
}

bool Rkd6Endpoint::send_commit(std::uint64_t through_ticks) {
    device_wire6::Commit6 commit{through_ticks};
    std::array<std::uint8_t, device_wire6::Commit6::SIZE> body{};
    if (!device_wire6::encode(commit, body) || !send_record(7, body)) return false;
    committed_until_ticks_ = through_ticks;
    return true;
}

rk_result Rkd6Endpoint::capture_device_plan(std::shared_ptr<const PlanRequest> source,
    std::uint64_t base_time_ns,std::uint64_t owner_now_ns,
    const rk_robot_runtime_blueprint &blueprint,std::shared_ptr<DevicePlanPreparation> &out) {
    out.reset();
    if(!source)return RK_ERROR_INVALID_ARGUMENT;
    const auto &plan=*source;
    const bool controlled=plan.path_clock.width_periods!=0;
    // Typed Held adoption is connected separately; never revive its old source
    // with an ordinary queue begin or silently drop a publication policy.
    if(plan.path_clock.restart_from_held)return RK_ERROR_UNSUPPORTED;
    if(held_restart_)return RK_ERROR_INVALID_STATE;
    const auto timebase=transport_->timebase_bound();
    if(controlled && (!timebase || !std::isfinite(timebase->maximum_tick_rate_hz) ||
        timebase->maximum_tick_rate_hz<=0 || timebase->provenance.empty() ||
        plan.path_clock.width_periods>ack_.max_path_clock_width_periods))return RK_ERROR_UNSUPPORTED;
    if (counter_batch_ || counter_state_pending_) return RK_ERROR_INVALID_STATE;
    if (stop_failed_ || transport_->failed()) return RK_ERROR_SAFETY_STOPPED;
    if (!clock_.may_commit()) return RK_ERROR_INVALID_STATE;
    std::optional<std::pair<std::uint64_t,std::uint64_t>> completed_clock;
    const bool reset_source=base_time_ns==0 && plan.replace_after_plan_id==0 &&
        status_.executing_plan_id==0 && status_.remaining_segments==ack_.segment_capacity && pending_.empty();
    if(reset_source && controlled && clock_window_ && epoch_set_ && has_state_)
        completed_clock={{state_header_.timestamp_ticks,state_header_.path_clock_ticks}};
    auto host_epoch=host_epoch_ns_,device_epoch=device_epoch_ticks_;
    if(!reset_source && clock_window_ && !controlled)return RK_ERROR_INVALID_STATE;
    if(!reset_source && controlled && !clock_window_ && (!sent_.empty() || !pending_.empty() ||
        status_.executing_plan_id!=0 || status_.remaining_segments<ack_.segment_capacity))return RK_ERROR_INVALID_STATE;
    if (reset_source || !epoch_set_) {
        std::uint64_t prefill_count = 0;
        for (const auto &segment : plan.segments.segments) {
            const auto rows = ack_.profile == 2 ?
                segment.duration_ns / owner_period_ns_ + (segment.duration_ns % owner_period_ns_ != 0) : 1;
            prefill_count += std::min<std::uint64_t>(rows, ack_.segment_capacity - prefill_count);
            if (prefill_count == ack_.segment_capacity) break;
        }
        const auto envelope = device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE;
        const auto startup_bytes = envelope + device_wire6::QueueBegin6::SIZE +
            plan.events.size() * (envelope + device_wire6::Event6::SIZE) +
            envelope + device_wire6::Commit6::SIZE +
            (controlled?envelope+device_wire6::ClockWindow6::SIZE:0);
        const auto startup_ns = static_cast<std::uint64_t>(std::ceil(
            10.0L * startup_bytes * 1e9L / transport_->baud()));
        const auto processing_ns = blueprint.serial_processing_allowance_ns
            ? blueprint.serial_processing_allowance_ns : 2'000'000ULL;
        const BufferedLinkQualification6 prefill(transport_->baud(), ack_.actuator_count,
            ack_.segment_capacity, processing_ns, 0, owner_period_ns_);
        const auto delay = static_cast<long double>(link_latency_ns_) + 2.0L * clock_.uncertainty_ns() +
            prefill.prefill_ns(prefill_count) + owner_period_ns_ + startup_ns;
        if (delay > UINT64_MAX - owner_now_ns) return RK_ERROR_LIMIT;
        host_epoch = owner_now_ns + static_cast<std::uint64_t>(std::ceil(delay));
        device_epoch = clock_.map_host_ns(host_epoch);
        if(completed_clock) {
            // A completed controlled source retains its executor feed. Its
            // cursor may lag physical time; continue that cursor, not the wall
            // clock. STATE6 observes both clocks atomically. k<=1 bounds source
            // advance by the physical prefill interval, including observation age.
            const auto [physical,source]=*completed_clock;
            if(device_epoch<physical)return RK_ERROR_INVALID_STATE;
            const auto delta=device_epoch-physical;
            if(delta==UINT64_MAX)return RK_ERROR_LIMIT;
            // STATE6 reports whole source ticks; cover its omitted fraction.
            const auto lead=delta+1;
            if(lead>UINT64_MAX-source)return RK_ERROR_LIMIT;
            device_epoch=source+lead;
        }
    }
    if (host_epoch > UINT64_MAX - base_time_ns) return RK_ERROR_LIMIT;
    // A plan that continues or replaces the queued path starts on the device tick the
    // queued path has at that time, through the mapping it was compiled with: a time
    // sync since would move a freshly mapped boundary off the queued segments.
    const auto anchor_ticks = base_time_ns != 0 ? device_ticks_at(base_time_ns) :
        completed_clock?std::optional<std::uint64_t>(device_epoch):std::nullopt;
    const bool append = plan.replace_after_plan_id == 0 && base_time_ns != 0 && anchor_ticks.has_value();
    const auto replace_ticks = anchor_ticks ? *anchor_ticks :
        clock_.map_host_ns(host_epoch + base_time_ns);
    if (plan.replace_after_plan_id && replace_ticks < committed_until_ticks_)
        return RK_ERROR_INVALID_STATE;
    // The device begins a revision only at a segment boundary. A replacement inside a
    // segment begins it at that segment's start and sends the segment again, cut short
    // at the boundary: its polynomial runs from its own start, so only its length changes.
    auto revision_ticks = replace_ticks;
    std::optional<DeviceSegment6> head;
    if (plan.replace_after_plan_id) {
        // The device must hold the boundary, as its status reports; that a segment was
        // sent does not prove it arrived.
        if (!has_status_ || replace_ticks > status_.received_until_ticks)
            return RK_ERROR_INVALID_STATE;
        const auto ends_there = std::any_of(sent_.begin(), sent_.end(), [&](const auto &segment) {
            return segment.header.t0_ticks + segment.header.duration_ticks == replace_ticks;
        });
        if (!ends_there) {
            const auto within = std::find_if(sent_.begin(), sent_.end(), [&](const auto &segment) {
                return segment.header.t0_ticks < replace_ticks &&
                    replace_ticks < segment.header.t0_ticks + segment.header.duration_ticks;
            });
            if (within == sent_.end() || within->header.t0_ticks < committed_until_ticks_ ||
                within->header.t0_ticks < status_.committed_until_ticks)
                return RK_ERROR_INVALID_STATE;
            head = *within;
            head->header.duration_ticks = replace_ticks - within->header.t0_ticks;
            head->header.ends_at_rest = 0;
            revision_ticks = within->header.t0_ticks;
        }
    }
    const auto link=publication_link(blueprint);
    DevicePublicationSettings6 settings(clock_);
    settings.device=ack_;settings.host_epoch_ns=host_epoch;settings.base_time_ns=base_time_ns;
    settings.owner_period_ns=owner_period_ns_;settings.anchor_ticks=anchor_ticks;
    settings.target_error=target_error_;settings.maximum_tick_rate_hz=timebase?timebase->maximum_tick_rate_hz:0;
    settings.baud=transport_->baud();settings.link=link;settings.layout=layout_;
    settings.endpoint_scale=(!reset_source && clock_source_scale_)?clock_source_scale_:
        std::optional<double>(ack_.device_tick_hz/std::max(static_cast<double>(ack_.device_tick_hz),clock_.snapshot().rate*1e9));
    auto result=std::shared_ptr<DevicePublicationPreparation6>(new DevicePublicationPreparation6(
        this,std::move(source),blueprint,std::move(settings)));
    result->generation_=publication_generation_;result->revision_=revision_;
    result->replace_ticks_=replace_ticks;result->revision_ticks_=revision_ticks;
    result->head_=std::move(head);result->append_=append;
    result->captured_host_epoch_=host_epoch_ns_;result->captured_epoch_set_=epoch_set_;
    result->device_epoch_=device_epoch;result->reset_source_=reset_source;
    out=std::move(result);
    return RK_OK;
}

DevicePublicationPreparation6::DevicePublicationPreparation6(const Rkd6Endpoint *owner,
    std::shared_ptr<const PlanRequest> source,const rk_robot_runtime_blueprint &blueprint,
    DevicePublicationSettings6 settings):owner_(owner),source_(std::move(source)),
    blueprint_(std::make_unique<const rk_robot_runtime_blueprint>(blueprint)),
    layout_(settings.layout.begin(),settings.layout.end()),settings_(std::move(settings)) {
    settings_.layout=layout_;
}
rk_result DevicePublicationPreparation6::prepare() {
    if(!attempted_) {
        attempted_=true;
        publication_=prepare_device_publication6(*source_,*blueprint_,settings_);
        if(publication_.status!=RK_OK)
            std::fprintf(stderr, "Rkd6Endpoint: plan refused: %s\n", publication_.error.c_str());
    }
    return publication_.status;
}

rk_result Rkd6Endpoint::submit_device_plan(const PlanRequest &plan,std::uint64_t base_time_ns,
    std::uint64_t owner_now_ns,std::uint64_t committed_through_ns,
    const rk_robot_runtime_blueprint &blueprint) {
    std::shared_ptr<DevicePlanPreparation> prepared;
    auto status=capture_device_plan(std::make_shared<const PlanRequest>(plan),base_time_ns,owner_now_ns,blueprint,prepared);
    if(status!=RK_OK)return status;
    status=prepared->prepare();
    if(status!=RK_OK)return status;
    return submit_prepared_device_plan(prepared,base_time_ns,owner_now_ns,committed_through_ns,blueprint);
}

rk_result Rkd6Endpoint::submit_prepared_device_plan(const std::shared_ptr<DevicePlanPreparation> &opaque,
    std::uint64_t base_time_ns,std::uint64_t owner_now_ns,std::uint64_t committed_through_ns,
    const rk_robot_runtime_blueprint &blueprint) {
    const auto candidate=std::dynamic_pointer_cast<DevicePublicationPreparation6>(opaque);
    if(!candidate || candidate->owner_!=this || !candidate->attempted_ || candidate->consumed_)
        return RK_ERROR_INVALID_ARGUMENT;
    if(candidate->blueprint_->revision!=blueprint.revision ||
        candidate->blueprint_->calibration_revision!=blueprint.calibration_revision)return RK_ERROR_MODEL_MISMATCH;
    if(candidate->settings_.base_time_ns!=base_time_ns || candidate->generation_!=publication_generation_ ||
        candidate->revision_!=revision_ || candidate->captured_epoch_set_!=epoch_set_ ||
        candidate->captured_host_epoch_!=host_epoch_ns_)return RK_ERROR_STALE_COMMAND;
    if(counter_batch_ || counter_state_pending_ || held_restart_ || !clock_.may_commit())return RK_ERROR_INVALID_STATE;
    const auto &plan=*candidate->source_;
    const auto controlled=plan.path_clock.width_periods!=0;
    const auto replace_ticks=candidate->replace_ticks_,revision_ticks=candidate->revision_ticks_;
    const auto append=candidate->append_;
    auto head=candidate->head_;
    if(plan.replace_after_plan_id && (replace_ticks<committed_until_ticks_ ||
        (head && revision_ticks<status_.committed_until_ticks)))return RK_ERROR_INVALID_STATE;
    if(!append && base_time_ns==0 && owner_now_ns>=candidate->settings_.host_epoch_ns) {
        return RK_ERROR_QUEUE_FULL;
    }
    auto &prepared=candidate->publication_;
    if(prepared.status!=RK_OK)return prepared.status;
    candidate->consumed_=true;
    now_ns_=std::max(now_ns_,owner_now_ns);
    auto &compiled=prepared.compiled;
    auto &publication=prepared.clock_window;
    auto &wire_events=prepared.events;
    const auto publication_wire_ns=prepared.declaration_wire_ns;
    if(publication && !candidate->reset_source_ && clock_window_ && (publication->width_periods!=clock_window_->width_periods ||
        publication->owner_period_ticks!=clock_window_->owner_period_ticks ||
        publication->primary_until_ticks<clock_window_->primary_until_ticks))return RK_ERROR_INVALID_STATE;
    // The first device segment may cover several of the plan's (merged), or be a piece of one (the minimal profile).
    const auto first_host_duration = compiled.segments.front().host_duration_ns;
    const auto path_rate = static_cast<double>(compiled.segments.front().header.duration_ticks) /
        static_cast<double>(first_host_duration);
    if (!std::isfinite(path_rate) || path_rate <= 0) return RK_ERROR_LIMIT;
    const auto allowance_ns = blueprint.serial_processing_allowance_ns
        ? blueprint.serial_processing_allowance_ns : 2'000'000ULL;
    // Preserve the admitted prefix across chunks: a new chunk cannot borrow a new
    // full queue. A replacement changes only the rows at its revision boundary.
    auto rows = qualification_rows_;
    if(candidate->reset_source_)rows.clear();
    if (plan.replace_after_plan_id)
        while (!rows.empty() && rows.back().start_ticks >= revision_ticks) rows.pop_back();
    const auto add_row = [&](const DeviceSegment6 &segment) {
        const auto duration = std::floor(static_cast<long double>(segment.header.duration_ticks) *
            1e9L / ack_.device_tick_hz);
        if (duration < 1 || duration > UINT64_MAX) return false;
        rows.push_back({segment.header.t0_ticks, segment.header.duration_ticks,
            static_cast<std::uint64_t>(duration)});
        return true;
    };
    if (head && !add_row(*head)) return RK_ERROR_LIMIT;
    for (const auto &segment : compiled.segments) if (!add_row(segment)) return RK_ERROR_LIMIT;
    auto qualification = (candidate->reset_source_?std::optional<BufferedLinkQualification6>{}:qualification_prefix_).value_or(BufferedLinkQualification6(
        transport_->baud(), ack_.actuator_count, ack_.segment_capacity, allowance_ns, 0, owner_period_ns_));
    qualification.reserve_guard(commit_margin_ns() + segment_backlog_budget_ns() + publication_wire_ns);
    for (const auto &row : rows)
        if (!qualification.append(row.duration_ns)) {
            std::fprintf(stderr, "Rkd6Endpoint: serial refill misses segment at tick %llu "
                "(queue=%u, baud=%u)\n", static_cast<unsigned long long>(row.start_ticks),
                ack_.segment_capacity, transport_->baud());
            return RK_ERROR_LIMIT;
        }
    // Capture is observational. Only successful owner admission retires the
    // completed source or installs a newly prepared activation epoch.
    if(candidate->reset_source_) {
        sent_.clear();chunk_timings_.clear();sent_events_.clear();
        next_commit_=0;committed_until_ticks_=0;
        qualification_prefix_.reset();qualification_rows_.clear();clock_window_.reset();
        clock_source_final_rest_=false;clock_stop_pending_=false;
    }
    clock_source_scale_=candidate->settings_.endpoint_scale;
    host_epoch_ns_=candidate->settings_.host_epoch_ns;
    device_epoch_ticks_=candidate->device_epoch_;epoch_set_=true;
    // A queue begin opens a revision at a replacement boundary, or a fresh queue. An
    // append is more segments of the current revision: a new revision would make
    // the device drop segments still waiting to be sent under the old one.
    if (!append) {
        device_wire6::QueueBegin6 begin{};
        begin.queue_revision = ++revision_;
        revision_boundary_ticks_ = revision_ticks;
        begin.replace_after_ticks = revision_ticks;
        begin.actuator_count = ack_.actuator_count;
        begin.clock_required=controlled?1:0;
        for (std::size_t i = 0; i < ack_.actuator_count; ++i) {
            const auto mapping = layout_.empty() ? DeviceActuator6{static_cast<std::uint8_t>(i)} : layout_[i];
            begin.expected_position[i] = mapping.ratio *
                (plan.start_position[mapping.joint] - mapping.offset);
            begin.expected_velocity[i] = static_cast<float>(mapping.ratio * plan.start_velocity[mapping.joint]);
        }
        // A continuation starts at the previous wire polynomial's endpoint.
        // Re-evaluate that wire polynomial exactly as the device does: converting
        // an independently rounded joint anchor can exceed its 1e-4 actuator
        // check even when both chunks meet the target-error bound.
        auto state_at = [&](const DeviceSegment6 &segment, std::uint64_t local_ticks) {
                const auto tau = static_cast<double>(local_ticks) /
                    static_cast<double>(ack_.device_tick_hz);
                const auto degree = static_cast<std::size_t>(segment.header.degree);
                for (std::size_t i = 0; i < ack_.actuator_count; ++i) {
                    const auto &row = segment.coefficients[i];
                    const float c[]{row.c0, row.c1, row.c2, row.c3, row.c4, row.c5};
                    const auto position = wire_position(row, segment.header.degree, tau,
                        layout_.empty() ? 1.0 : layout_[i].steps_per_unit);
                    double velocity = 0.0;
                    if (degree != 0) {
                        velocity = static_cast<double>(degree) * static_cast<double>(c[degree]);
                        for (std::size_t k = degree; k-- > 1;)
                            velocity = velocity * tau + static_cast<double>(k) * static_cast<double>(c[k]);
                    }
                    begin.expected_position[i] = position;
                    begin.expected_velocity[i] = segment.header.ends_at_rest &&
                        local_ticks == segment.header.duration_ticks ? 0.0f : static_cast<float>(velocity);
                }
        };
        auto anchor_from = [&](const auto &segments) {
            for (const auto &segment : segments)
                if (segment.header.t0_ticks + segment.header.duration_ticks == revision_ticks) {
                    state_at(segment, segment.header.duration_ticks);
                    return true;
                }
            return false;
        };
        // The device checks the state where the revision begins: the end of the
        // segment before it, or the start of the one being cut short.
        if (!anchor_from(sent_) && !anchor_from(pending_)) {
            if (head) state_at(*head, 0);
            else if (!drained_position_.empty())
                for (std::size_t i = 0; i < drained_position_.size() && i < ack_.actuator_count; ++i)
                    begin.expected_position[i] = drained_position_[i];
        }
        std::array<std::uint8_t, device_wire6::QueueBegin6::SIZE> body{};
        if (!device_wire6::encode(begin, body) || !send_record(5, body)) return RK_ERROR_BACKEND;
    }
    if(publication) {
        publication->queue_revision=revision_;
        std::array<std::uint8_t,device_wire6::ClockWindow6::SIZE> body{};
        if(!device_wire6::encode(*publication,body) || !send_record(25,body))return RK_ERROR_BACKEND;
        clock_window_=publication;
        clock_source_final_rest_=compiled.segments.back().header.ends_at_rest!=0;
    }
    // A revision drops the device's events from its boundary on: send again the ones
    // the replaced path scheduled before the replacement takes over.
    if (plan.replace_after_plan_id) {
        std::vector<device_wire6::Event6> kept;
        for (const auto &event : sent_events_)
            if (event.path_ticks < revision_ticks) kept.push_back(event);
            else if (event.path_ticks < replace_ticks) {
                kept.push_back(event);
                wire_events.insert(wire_events.begin(), event);
            }
        sent_events_ = std::move(kept);
    }
    for (auto &event : wire_events) {
        event.queue_revision = revision_;
        std::array<std::uint8_t, device_wire6::Event6::SIZE> event_body{};
        if (!device_wire6::encode(event, event_body) || !send_record(16, event_body))
            return RK_ERROR_BACKEND;
    }
    for (const auto &event : wire_events)
        if (std::none_of(sent_events_.begin(), sent_events_.end(), [&](const auto &kept) {
                return kept.plan_id == event.plan_id && kept.path_ticks == event.path_ticks &&
                    kept.channel == event.channel;
            })) sent_events_.push_back(event);
    // A replacement drops the queued chunks from its boundary on.
    if (plan.replace_after_plan_id)
        while (!chunk_timings_.empty() && chunk_timings_.back().host_path_start_ns >= base_time_ns)
            chunk_timings_.pop_back();
    for (const auto &segment : compiled.segments)
        chunk_timings_.push_back({base_time_ns + segment.host_time_from_start_ns,
            segment.header.t0_ticks, segment.host_duration_ns, segment.header.duration_ticks});
    if (plan.replace_after_plan_id) {
        while (!plan_tags_.empty() && plan_tags_.back().start_ticks >= replace_ticks)
            plan_tags_.pop_back();
        if (!plan_tags_.empty() && plan_tags_.back().end_ticks > replace_ticks) {
            auto &previous = plan_tags_.back();
            previous.duration_ns = std::min(previous.duration_ns,
                base_time_ns>=previous.host_start_ns?base_time_ns-previous.host_start_ns:0);
            previous.end_ticks = replace_ticks;
        }
        while (!pending_.empty() && pending_.back().header.t0_ticks >= revision_ticks)
            pending_.pop_back();
        while (!sent_.empty() && sent_.back().header.t0_ticks >= revision_ticks)
            sent_.pop_back();
        next_commit_ = std::min(next_commit_, sent_.size());
        for (auto &segment : pending_)
            segment.header.queue_revision = revision_;
        if (head) {
            head->header.queue_revision = revision_;
            pending_.push_back(std::move(*head));
        }
    }
    const auto plan_start_ticks = compiled.segments.front().header.t0_ticks;
    if (!qualification_prefix_) qualification_prefix_.emplace(
        transport_->baud(), ack_.actuator_count, ack_.segment_capacity, allowance_ns, 0, owner_period_ns_);
    qualification_prefix_->reserve_guard(commit_margin_ns() + segment_backlog_budget_ns() + publication_wire_ns);
    qualification_rows_ = std::move(rows);
    const auto plan_end_ticks = compiled.segments.back().header.t0_ticks +
        compiled.segments.back().header.duration_ticks;
    for (auto &segment : compiled.segments) {
        segment.header.queue_revision = revision_;
        pending_.push_back(std::move(segment));
    }
    const auto &last_host_segment = plan.segments.segments.back();
    plan_tags_.push_back({plan.plan_id, plan_start_ticks, plan_end_ticks,
        last_host_segment.time_from_start_ns + last_host_segment.duration_ns,base_time_ns});
    const auto occupied = std::count_if(sent_.begin(), sent_.end(), [&](const auto &row) {
        return row.header.t0_ticks + row.header.duration_ticks >= status_.path_clock_ticks;
    });
    std::size_t available = ack_.segment_capacity > occupied ? ack_.segment_capacity - occupied : 0;
    while (available > 0 && !pending_.empty() && link_has_room(pending_.front())) {
        if (!send_segment(pending_.front())) return RK_ERROR_BACKEND;
        sent_.push_back(std::move(pending_.front()));
        pending_.pop_front();
        --available;
    }
    if (next_commit_ < sent_.size()) {
        const auto queued_target = device_ticks_at(committed_through_ns);
        const auto target = queued_target ? *queued_target :
            clock_.map_host_ns(host_epoch_ns_ + committed_through_ns);
        std::size_t chosen = next_commit_;
        while (chosen + 1 < sent_.size() &&
               sent_[chosen + 1].header.t0_ticks + sent_[chosen + 1].header.duration_ticks <= target)
            ++chosen;
        const auto end = sent_[chosen].header.t0_ticks + sent_[chosen].header.duration_ticks;
        if(clock_commit_ready(end)) {
            if (!send_commit(end)) return RK_ERROR_BACKEND;
            next_commit_ = chosen + 1;
        }
    }
    ++publication_generation_;
    return RK_OK;
}

} // namespace robotkit
