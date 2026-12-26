#include "rkd6_endpoint.hpp"
#include "device_frame6.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <limits>
#include <vector>

namespace robotkit {

rk_result Rkd6Endpoint::write_output(uint32_t channel, const rk_event_value &value) {
    if (channel >= 32 || output_sequence_ == std::numeric_limits<uint64_t>::max() ||
        (value.kind != RK_EVENT_DIGITAL && value.kind != RK_EVENT_ANALOG) ||
        (value.kind == RK_EVENT_DIGITAL && value.digital > 1) ||
        (value.kind == RK_EVENT_ANALOG && !std::isfinite(static_cast<float>(value.analog))))
        return RK_ERROR_INVALID_ARGUMENT;
    device_wire6::ControllerOutput6 output{};
    output.session = ack_.session; output.sequence = output_sequence_ + 1;
    output.channel = static_cast<uint8_t>(channel); output.kind = static_cast<uint8_t>(value.kind);
    if (value.kind == RK_EVENT_DIGITAL) output.digital = value.digital;
    else output.analog = static_cast<float>(value.analog);
    std::vector<uint8_t> payload(output.SIZE);
    if (!device_wire6::encode(output, payload) || !send_record(18, payload)) return RK_ERROR_BACKEND;
    output_sequence_ = output.sequence;
    return RK_OK;
}

rk_result Rkd6Endpoint::apply(const rk_robot_command &command) {
    std::uint8_t kind = 0;
    if(command.kind==RK_COMMAND_FEED_OVERRIDE) {
        if(!clock_window_)return RK_ERROR_UNSUPPORTED;
        if(!std::isfinite(command.feed_scale) || command.feed_scale<=0)return RK_ERROR_INVALID_ARGUMENT;
        const device_wire6::FeedOverride6 request {std::min(1.0,command.feed_scale)};
        std::array<std::uint8_t,device_wire6::FeedOverride6::SIZE> body{};
        return device_wire6::encode(request,body) && send_record(19,body)?RK_OK:RK_ERROR_BACKEND;
    }
    if(command.kind==RK_COMMAND_RESUME && clock_window_) {
        // RESUME can release only a fully consumed certified rest endpoint.
        // Any remaining source uses the typed, newly certified restart instead.
        if(clock_stop_pending_ || held_restart_ || !clock_source_final_rest_ || !observed_clock_ ||
            observed_clock_->rate!=0 || observed_clock_->first!=0 || observed_clock_->second!=0 ||
            observed_clock_->path_ticks<clock_window_->support_until_ticks || !pending_.empty() ||
            status_.executing_plan_id!=0 || status_.remaining_segments!=ack_.segment_capacity || status_.fault)
            return RK_ERROR_INVALID_STATE;
    }
    switch (command.kind) {
        case RK_COMMAND_HOLD: kind = 8; break;
        case RK_COMMAND_RESUME: kind = 9; break;
        case RK_COMMAND_ABORT: kind = 10; break;
        case RK_COMMAND_STOP: kind = 11; break;
        case RK_COMMAND_EMERGENCY_STOP: kind = 12; break;
        case RK_COMMAND_RESET_SAFETY: kind = 13; break;
        case RK_COMMAND_NONE: return RK_OK;
        default: return RK_ERROR_UNSUPPORTED;
    }
    const bool is_stop = kind >= 10 && kind <= 12;
    const bool clocked_stop = kind == 11 && clock_window_ && !held_restart_;
    if (is_stop && !clocked_stop) {
        clock_stop_pending_ = false;
        held_restart_.reset(); held_state_.reset(); pending_clock_.reset(); observed_clock_.reset();
        if (control_sequence_ && !counter_batch_) control_accepted_ = false;
        homing_stop_pending_ = false;
        pending_.clear(); sent_.clear(); drained_position_.clear(); sent_events_.clear();
        chunk_timings_.clear(); plan_tags_.clear();
        qualification_prefix_.reset(); qualification_rows_.clear();
        next_commit_ = 0; committed_until_ticks_ = 0; epoch_set_ = false;
    }
    if (!send_record(kind, {})) {
        if (is_stop) stop_failed_ = true;
        return RK_ERROR_BACKEND;
    }
    ++publication_generation_;
    if (kind == 8 && held_restart_ && !held_restart_->adopted) held_restart_->cancelled = true;
    if (clocked_stop) {
        // Core STOP already brakes with the publication clock and applies
        // process STOP policies immediately. Retain its executed source until
        // physical rest feedback; never replace it with a host stop forecast.
        pending_.clear(); drained_position_.clear(); sent_events_.clear(); next_commit_ = sent_.size();
        clock_stop_pending_ = true;
        return RK_OK;
    }
    if (kind == 13) {
        clock_stop_pending_ = false;
        held_restart_.reset(); held_state_.reset(); pending_clock_.reset(); observed_clock_.reset();
        if (control_sequence_ && !counter_batch_) control_accepted_ = false;
        homing_stop_pending_ = false;
        stop_failed_ = false;
        pending_.clear(); sent_.clear(); drained_position_.clear(); sent_events_.clear();
        chunk_timings_.clear(); plan_tags_.clear();
        qualification_prefix_.reset(); qualification_rows_.clear();
        next_commit_ = 0; committed_until_ticks_ = 0; epoch_set_ = false;
    }
    return RK_OK;
}

void Rkd6Endpoint::poll_frames(std::uint64_t owner_now_ns) {
    std::vector<std::uint8_t> frame;
    while (transport_->receive(frame)) {
        device_frame6::Frame decoded{};
        if (!device_frame6::decode(frame, decoded)) continue;
        if (decoded.kind == 4) {
            device_wire6::TimeSyncReply reply{};
            if (device_wire6::decode(decoded.payload, reply))
                clock_.observe(reply.host_send_ns,
                    transport_->received_at_ns() ? transport_->received_at_ns() : owner_now_ns,
                    reply.device_rx_ticks, reply.device_tx_ticks);
        } else if (decoded.kind == 23) {
            device_wire6::HomingControlAck6 ack{};
            if (device_wire6::decode(decoded.payload, ack) && ack.session == ack_.session &&
                ack.sequence == control_sequence_ && ack.scope == control_scope_ && !control_accepted_.has_value()) {
                control_accepted_ = ack.accepted != 0;
                if (homing_stop_pending_) {
                    if (ack.accepted) {
                        pending_.clear(); sent_.clear(); drained_position_.clear(); sent_events_.clear();
                        chunk_timings_.clear(); plan_tags_.clear();
                        next_commit_ = 0; committed_until_ticks_ = 0; epoch_set_ = false;
                        // Stop acceptance alone cannot prove stationary feedback.
                        counter_state_sequence_ = ack.sequence;
                        counter_state_pending_ = true;
                    }
                    homing_stop_pending_ = false;
                }
                if (counter_batch_) {
                    if (ack.accepted) {
                        counter_origins_[counter_batch_->first] += counter_batch_->first_delta;
                        counter_origins_[counter_batch_->second] += counter_batch_->second_delta;
                        drained_position_.clear(); // Calibration changes the board's held counter frame.
                        counter_state_sequence_ = ack.sequence;
                        counter_state_pending_ = true;
                    }
                    counter_batch_.reset();
                }
            }
        } else if (decoded.kind == 26) {
            device_wire6::HeldRestartAck6 ack{};
            if(device_wire6::decode(decoded.payload,ack) && ack.session==ack_.session && held_restart_ &&
                ack.queue_revision==held_restart_->preparation->request_.queue_revision &&
                ack.control_revision==held_restart_->preparation->request_.control_revision &&
                (!ack.accepted || ack.plan_id==(ack.phase==0?held_restart_->preparation->request_.plan_id:held_restart_->preparation->source_->plan_id))) {
                if(ack.phase==0 && !held_restart_->adopted)held_restart_->begin_accepted=ack.accepted!=0;
                if(ack.phase==1 && held_restart_->adopted && !ack.accepted)held_restart_->commit_refused=true;
            }
        } else if (decoded.kind == 27) {
            device_wire6::HeldState6 held{};
            if(device_wire6::decode(decoded.payload,held) && held.session==ack_.session)held_state_=held;
        } else if (decoded.kind == 28) {
            device_wire6::ClockState6 clock{};
            if(device_wire6::decode(decoded.payload,clock) && clock.session==ack_.session)pending_clock_=clock;
        } else if (decoded.kind == 14) {
            device_wire6::QueueStatus6 decoded_status{};
            if (device_wire6::decode(decoded.payload, decoded_status) &&
                decoded_status.remaining_segments <= ack_.segment_capacity) {
                status_ = decoded_status;
                has_status_ = true;
                status_at_ns_ = transport_->received_at_ns() ? transport_->received_at_ns() : owner_now_ns;
                if(!restart_waiting_for_source()) {
                while (!qualification_rows_.empty() &&
                    qualification_rows_.front().start_ticks + qualification_rows_.front().duration_ticks <
                        status_.path_clock_ticks) {
                    qualification_prefix_->append(qualification_rows_.front().duration_ns);
                    qualification_rows_.pop_front();
                }
                }
                // Begin acceptance opens the device revision while its physical
                // cursor still belongs to the old Held source.
                const bool staging=held_restart_ &&
                    (status_.queue_revision==held_restart_->preparation->request_.queue_revision ||
                     status_.queue_revision==held_restart_->preparation->request_.held_source_revision);
                const bool mismatch = !staging && (status_.queue_revision > revision_ ||
                    (revision_ != 0 && status_.queue_revision < revision_ &&
                     status_.path_clock_ticks >= revision_boundary_ticks_));
                if (mismatch && !queue_revision_mismatch_)
                    std::fprintf(stderr, "Rkd6Endpoint: queue revision mismatch: expected=%llu observed=%llu path_ticks=%llu boundary_ticks=%llu plan=%llu remaining=%u\n",
                        static_cast<unsigned long long>(revision_),
                        static_cast<unsigned long long>(status_.queue_revision),
                        static_cast<unsigned long long>(status_.path_clock_ticks),
                        static_cast<unsigned long long>(revision_boundary_ticks_),
                        static_cast<unsigned long long>(status_.executing_plan_id),
                        status_.remaining_segments);
                queue_revision_mismatch_ = mismatch;
                if(!restart_waiting_for_source()) {
                std::size_t retired = 0;
                while (retired < sent_.size() &&
                       sent_[retired].header.t0_ticks +
                           sent_[retired].header.duration_ticks < status_.path_clock_ticks)
                    ++retired;
                if (retired != 0) {
                    const auto &last = sent_[retired - 1];
                    if (last.header.ends_at_rest) {
                        const auto tau = static_cast<double>(last.header.duration_ticks) /
                            static_cast<double>(ack_.device_tick_hz);
                        drained_position_.resize(last.coefficients.size());
                        for (std::size_t i = 0; i < last.coefficients.size(); ++i)
                            drained_position_[i] = wire_position(last.coefficients[i], last.header.degree, tau,
                                layout_.empty() ? 1.0 : layout_[i].steps_per_unit);
                    } else {
                        drained_position_.clear();
                    }
                    sent_.erase(sent_.begin(), sent_.begin() + retired);
                    next_commit_ = next_commit_ > retired ? next_commit_ - retired : 0;
                }
                // An event the path has passed can no longer be reopened by a replacement.
                sent_events_.erase(std::remove_if(sent_events_.begin(), sent_events_.end(),
                    [&](const auto &event) { return event.path_ticks < status_.path_clock_ticks; }),
                    sent_events_.end());
                // QUEUE_STATUS may be newer than the paired STATE/CLOCK_STATE
                // observation. Keep its mapping until that observed cursor
                // retires it; otherwise a running source looks like prefill.
                while (chunk_timings_.size() > 1 &&
                       chunk_timings_[1].device_start_ticks <= state_header_.path_clock_ticks)
                    chunk_timings_.pop_front();
                while (plan_tags_.size() > 1 &&
                       plan_tags_[1].start_ticks <= state_header_.path_clock_ticks)
                    plan_tags_.erase(plan_tags_.begin());
                }
            }
        } else if (decoded.kind == 15) {
            device_wire6::State6Header header{};
            if (decoded.payload.size() < device_wire6::State6Header::SIZE ||
                !device_wire6::decode(decoded.payload.first(device_wire6::State6Header::SIZE), header) ||
                header.session != ack_.session || header.actuator_count != ack_.actuator_count ||
                header.input_count != input_layout_.size() ||
                (counter_state_pending_ && header.accepted_sequence < counter_state_sequence_)) continue;
            state_header_ = header;
            observed_clock_.reset();
            if(pending_clock_ && pending_clock_->timestamp_ticks==header.timestamp_ticks &&
                pending_clock_->path_ticks==header.path_clock_ticks)observed_clock_=pending_clock_;
            pending_clock_.reset();
            if(held_restart_ && held_restart_->adopted && observed_clock_ &&
                observed_clock_->source_revision==held_restart_->preparation->request_.queue_revision &&
                observed_clock_->queue_revision==held_restart_->preparation->request_.queue_revision)
                held_restart_.reset();
            for (std::size_t i = 0; i < state_header_.actuator_count; ++i)
                device_wire6::decode(decoded.payload.subspan(device_wire6::State6Header::SIZE +
                    i * device_wire6::ActuatorState6::SIZE,
                    device_wire6::ActuatorState6::SIZE), actuators_[i]);
            for (std::size_t i = 0; i < state_header_.input_count; ++i)
                device_wire6::decode(decoded.payload.subspan(device_wire6::State6Header::SIZE +
                    state_header_.actuator_count * device_wire6::ActuatorState6::SIZE +
                    i * device_wire6::InputState6::SIZE, device_wire6::InputState6::SIZE), inputs_[i]);
            if (counter_state_pending_ && state_header_.accepted_sequence >= counter_state_sequence_)
                counter_state_pending_ = false;
            last_state_at_ns_ = transport_->received_at_ns() ? transport_->received_at_ns() : owner_now_ns;
            has_state_ = true;
        } else if (decoded.kind == 17) {
            device_wire6::Sensor6Header header{};
            if (!device_wire6::decode(decoded.payload.first(header.SIZE), header) ||
                header.session != ack_.session || header.slot >= RK_MAX_SENSORS ||
                header.sequence <= sensor_headers_[header.slot].sequence ||
                header.timestamp_ticks < sensor_headers_[header.slot].timestamp_ticks) continue;
            std::size_t count = header.value_count;
            for (std::size_t slot = 0; slot < RK_MAX_SENSORS; ++slot)
                if (slot != header.slot) count += sensor_headers_[slot].value_count;
            if (count > RK_SENSOR_VALUE_POOL) continue;
            for (std::size_t i = 0; i < header.value_count; ++i) {
                device_wire6::Sensor6Value value{};
                device_wire6::decode(decoded.payload.subspan(header.SIZE + i * value.SIZE, value.SIZE), value);
                sensor_values_[header.slot][i] = value.value;
            }
            sensor_headers_[header.slot] = header;
            sensor_received_ns_[header.slot] = transport_->received_at_ns() ? transport_->received_at_ns() : owner_now_ns;
        }
    }
}

std::uint64_t Rkd6Endpoint::link_drain_ns() const noexcept {
    const auto line_ns = [&](std::uint64_t bytes) {
        const auto ns = std::ceil(10.0L * bytes * 1e9L / std::max(1u, transport_->baud()));
        return ns >= static_cast<long double>(UINT64_MAX) ? UINT64_MAX : static_cast<std::uint64_t>(ns);
    };
    // What the host knows it handed the line, and what the transport still holds.
    auto drain = link_free_at_ns_ > now_ns_ ? link_free_at_ns_ - now_ns_ : 0;
    if (const auto bytes = transport_->queued_output_bytes()) drain = std::max(drain, line_ns(*bytes));
    // What the device has not received, by its last status, which covers buffers no host
    // count sees (a USB adapter's), less the line time since and the link's latency.
    // A device count ahead of the host's means bytes the host never sent reached it,
    // such as line noise: none of the host's is in flight.
    if (has_status_ && sent_bytes_ > status_.received_bytes) {
        const auto unreceived = sent_bytes_ - status_.received_bytes;
        const auto since = (now_ns_ > status_at_ns_ ? now_ns_ - status_at_ns_ : 0) + link_latency_ns_;
        const auto pending = line_ns(unreceived);
        if (pending > since) drain = std::max(drain, pending - since);
    }
    return drain;
}

std::uint64_t Rkd6Endpoint::commit_margin_ns() const noexcept {
    return link_latency_ns_ + 2 * clock_.uncertainty_ns() + 2 * owner_period_ns_;
}

std::uint64_t Rkd6Endpoint::segment_backlog_budget_ns() const noexcept {
    // A due commit is seen up to a period late, then waits for the line, is sent,
    // and travels the link's latency: all within the margin it was due at.
    const auto commit_ns = static_cast<std::uint64_t>(std::ceil(10.0L *
        (device_frame6::HEADER_SIZE + device_wire6::Commit6::SIZE + device_frame6::CRC_SIZE) *
        1e9L / std::max(1u, transport_->baud())));
    const auto spent = link_latency_ns_ + owner_period_ns_ + commit_ns;
    const auto margin = commit_margin_ns();
    return margin > spent ? margin - spent : 0;
}

bool Rkd6Endpoint::link_has_room(const DeviceSegment6 &segment) const noexcept {
    const auto bytes = device_frame6::HEADER_SIZE + device_frame6::CRC_SIZE +
        device_wire6::Segment6Header::SIZE +
        segment.coefficients.size() * device_wire6::Segment6Coefficients::SIZE;
    const auto frame_ns = static_cast<std::uint64_t>(std::ceil(
        10.0L * bytes * 1e9L / std::max(1u, transport_->baud())));
    // Compared without adding, so a saturated drain cannot wrap round to room.
    const auto drain = link_drain_ns(), budget = segment_backlog_budget_ns();
    return drain <= budget && frame_ns <= budget - drain;
}

void Rkd6Endpoint::send_due_commit() {
    const auto margin_ticks = static_cast<std::uint64_t>(commit_margin_ns() *
        static_cast<double>(ack_.device_tick_hz) / 1e9);
    const auto stall_ticks = static_cast<std::uint64_t>(kStallAllowanceNs *
        static_cast<double>(ack_.device_tick_hz) / 1e9);
    // Refill usable motion, not its reserved braking tail. A long owner
    // cadence can make the ready-stop support exceed the ordinary stall
    // allowance; waiting for the guarded end then causes a permanent Held
    // state even with future source rows already received by the device.
    uint64_t support=0;
    if(clock_window_) {
        const auto span=3ULL*clock_window_->width_periods*clock_window_->owner_period_ticks;
        support=span/2+span%2+clock_window_->owner_period_ticks;
    }
    const auto replenish_ticks = std::max(margin_ticks, stall_ticks);
    const auto source_ticks=queue_cursor_ticks();
    const auto primary=committed_until_ticks_>support?committed_until_ticks_-support:0;
    if(next_commit_>=sent_.size() || (source_ticks<primary && primary-source_ticks>replenish_ticks))return;
    // Keep only the ordinary horizon plus its required stopping support
    // committed. Saturation avoids wrapping an absolute device clock.
    const auto add=[](uint64_t a,uint64_t b){return b>UINT64_MAX-a?UINT64_MAX:a+b;};
    const auto wanted=add(add(source_ticks,support),std::max(add(margin_ticks,margin_ticks),stall_ticks));
    auto chosen = next_commit_;
    while (chosen + 1 < sent_.size() &&
           sent_[chosen].header.t0_ticks + sent_[chosen].header.duration_ticks < wanted)
        ++chosen;
    const auto &segment = sent_[chosen];
    if (clock_commit_ready(segment.header.t0_ticks + segment.header.duration_ticks) &&
        send_commit(segment.header.t0_ticks + segment.header.duration_ticks))
        next_commit_ = chosen + 1;
}

void Rkd6Endpoint::pump_queue() {
    if (clock_stop_pending_) return;
    if (held_restart_ && (!held_restart_->adopted || held_restart_->commit_refused)) return;
    if (homing_stop_pending_ || stop_failed_ || transport_->failed() || !clock_.may_commit()) return;
    const auto occupied = std::count_if(sent_.begin(), sent_.end(), [&](const auto &row) {
        return row.header.t0_ticks + row.header.duration_ticks >= queue_cursor_ticks();
    });
    auto available = ack_.segment_capacity > occupied ? ack_.segment_capacity - occupied : 0;
    while (available > 0 && !pending_.empty() && link_has_room(pending_.front())) {
        if (!send_segment(pending_.front())) return;
        sent_.push_back(std::move(pending_.front()));
        pending_.pop_front();
        --available;
    }
    // Segments only go while the line clears within the budget, so a commit due now
    // waits no longer than that behind them.
    send_due_commit();
}

rk_result Rkd6Endpoint::sample(std::uint64_t timestamp_ns, rk_robot_state &state) {
    now_ns_ = std::max(now_ns_, timestamp_ns);
    if (clock_.sync_due(timestamp_ns, 100'000'000) && (!clock_.ready() || link_drain_ns() == 0)) {
        device_wire6::TimeSyncRequest request{timestamp_ns};
        std::array<std::uint8_t, request.SIZE> body{};
        if (!device_wire6::encode(request, body) || !send_record(3, body)) return RK_ERROR_BACKEND;
        clock_.note_sync_request(timestamp_ns);
    }
    poll_frames(timestamp_ns);
    if (stop_failed_ || transport_->failed()) return RK_ERROR_BACKEND;
    pump_queue();
    if (!has_state_) return RK_ERROR_STALE_STATE;
    if(held_restart_ && held_restart_->commit_refused)return RK_ERROR_BACKEND;
    // A control acknowledgement precedes its state frame. Keep reporting the last
    // coherent measurement while homing readiness and input captures remain blocked.
    // Its original source timestamp is retained; a missing confirming frame times out.
    if (counter_state_pending_ && now_ns_ - std::min(now_ns_, control_sent_ns_) >= control_timeout_ns_)
        return RK_ERROR_BACKEND;
    if (now_ns_ - std::min(now_ns_, last_state_at_ns_) >= control_timeout_ns_)
        return RK_ERROR_STALE_STATE;
    state.struct_size = sizeof(state);
    state.joint_count = joint_count_;
    state.source_timestamp_ns = static_cast<std::uint64_t>(
        state_header_.timestamp_ticks * (1e9 / ack_.device_tick_hz));
    state.safety = status_.fault ? static_cast<rk_safety_state>(RK_SAFETY_FAULT) :
        static_cast<rk_safety_state>(state_header_.safety);
    for (std::size_t joint = 0; joint < joint_count_; ++joint)
        state.effort[joint] = 0.0;
    for (std::size_t i = 0; i < state_header_.actuator_count; ++i) {
        const auto mapping = layout_.empty() ? DeviceActuator6{static_cast<std::uint8_t>(i)} : layout_[i];
        state.position[mapping.measured_joint()] = actuators_[i].position / mapping.measured_ratio() + mapping.measured_offset();
        state.velocity[mapping.measured_joint()] = actuators_[i].velocity / mapping.measured_ratio();
        state.effort[mapping.measured_joint()] += actuators_[i].effort * mapping.measured_ratio();
    }
    state.sensor_count = 0;
    std::size_t value_cursor = 0;
    for (std::size_t slot = 0; slot < RK_MAX_SENSORS; ++slot) {
        const auto &header = sensor_headers_[slot];
        state.sensors[slot] = {};
        if (header.sequence == 0) continue;
        state.sensor_count = static_cast<std::uint32_t>(slot + 1);
        auto &sample = state.sensors[slot];
        sample.sequence = header.sequence;
        sample.source_timestamp_ns = static_cast<std::uint64_t>(
            static_cast<long double>(header.timestamp_ticks) * 1e9L / ack_.device_tick_hz);
        sample.received_timestamp_ns = sensor_received_ns_[slot];
        sample.value_count = header.value_count;
        sample.value_offset = static_cast<std::uint32_t>(value_cursor);
        std::copy_n(sensor_values_[slot].begin(), header.value_count, state.sensor_values + value_cursor);
        value_cursor += header.value_count;
    }
    reconstruct_feedback(state);
    state.trajectory_queue_depth = status_.remaining_segments <= ack_.segment_capacity
        ? ack_.segment_capacity - status_.remaining_segments : 0;
    // Motion is still to come while segments wait to be sent, or were sent
    // and end after the device's path clock: the device reports its own
    // queue only, so a queue it has not received or started yet counts too.
    const bool clock_stop_complete=clock_stop_pending_ && status_.executing_plan_id==0 &&
        status_.remaining_segments==ack_.segment_capacity && status_.rate==0;
    state.trajectory_active = !clock_stop_complete && (status_.executing_plan_id != 0 || state.trajectory_queue_depth != 0 ||
        !pending_.empty() || (!sent_.empty() &&
            sent_.back().header.t0_ticks + sent_.back().header.duration_ticks > status_.path_clock_ticks));
    state.trajectory_time_ns = state.trajectory_active
        ? path_time_ns(state_header_.path_clock_ticks) : 0;
    if(state.trajectory_active) {
        if(const auto clock=device_source_clock())state.trajectory_time_ns=clock->path_time_ns;
    }
    state.active_plan_id = status_.executing_plan_id;
    state.committed_until_ns = path_time_ns(committed_until_ticks_);
    state.trajectory_duration_ns = state.trajectory_active
        ? std::max(state.trajectory_time_ns, state.committed_until_ns) : 0;
    if (!plan_tags_.empty()) {
        const auto path_ticks = state_header_.path_clock_ticks;
        const PlanTag *tag = nullptr;
        for (const auto &candidate : plan_tags_) {
            if (candidate.start_ticks > path_ticks) break;
            tag = &candidate;
        }
        if (tag) {
            state.trajectory_tag = tag->plan_id;
            // Tags and the global source cursor must share the same piecewise
            // clock conversion. A whole-chunk ratio can differ by an ns even
            // for a single piece (round vs floor), creating a fictitious C0
            // step when a Held source is materialized from its tag cursor.
            const auto source_ns=state.trajectory_active?state.trajectory_time_ns:path_time_ns(path_ticks);
            state.trajectory_tag_time_ns=source_ns>=tag->host_start_ns
                ?std::min(tag->duration_ns,source_ns-tag->host_start_ns):0;
        }
    }
    if(restart_waiting_for_source()) {
        // The accepted candidate shares the certified stationary start. Until
        // paired new-source feedback arrives, retain the measured position and
        // its original timestamp, but never interpret the old positive cursor
        // in the newly adopted zero-origin namespace.
        state.trajectory_active=1;state.trajectory_time_ns=0;
        state.active_plan_id=held_restart_->preparation->source_->plan_id;
        state.trajectory_tag=held_restart_->preparation->source_->segments.tag;
        state.trajectory_tag_time_ns=0;
    }
    state.session_state = clock_stop_complete ? RK_SESSION_IDLE : status_.rate == 0.0f ? RK_SESSION_HELD :
        (state.trajectory_active ? RK_SESSION_EXECUTING : RK_SESSION_IDLE);
    return RK_OK;
}

std::uint64_t Rkd6Endpoint::path_time_ns(std::uint64_t device_ticks) const noexcept {
    for (auto it = chunk_timings_.rbegin(); it != chunk_timings_.rend(); ++it) {
        if (device_ticks >= it->device_start_ticks) {
            const auto host = static_cast<long double>(it->host_path_start_ns) +
                static_cast<long double>(device_ticks - it->device_start_ticks) *
                it->host_duration_ns / it->device_duration_ticks;
            if (host <= static_cast<long double>(it->host_path_start_ns))
                return it->host_path_start_ns;
            if (host >= static_cast<long double>(UINT64_MAX)) return UINT64_MAX;
            return static_cast<std::uint64_t>(std::llround(host));
        }
    }
    return 0;
}

std::optional<std::uint64_t> Rkd6Endpoint::device_ticks_at(std::uint64_t path_ns) const noexcept {
    for (auto it = chunk_timings_.rbegin(); it != chunk_timings_.rend(); ++it)
        if (path_ns >= it->host_path_start_ns) {
            if(!it->host_duration_ns)return std::nullopt;
            // Round the relative offset exactly before adding the integer
            // origin. Zero and origins above INT64_MAX are ordinary anchors.
            const auto numerator=static_cast<unsigned __int128>(path_ns-it->host_path_start_ns)*
                it->device_duration_ticks;
            const auto offset=(numerator+it->host_duration_ns/2)/it->host_duration_ns;
            if(offset>UINT64_MAX-it->device_start_ticks)return std::nullopt;
            return it->device_start_ticks+static_cast<std::uint64_t>(offset);
        }
    return std::nullopt;
}

std::optional<DeviceInputObservation6> Rkd6Endpoint::input_observation(std::string_view switch_id) const {
    if (!has_state_ || counter_batch_ || counter_state_pending_ || state_header_.input_count != input_layout_.size()) return std::nullopt;
    for (std::size_t i = 0; i < input_layout_.size(); ++i) {
        if (input_layout_[i].switch_id != switch_id) continue;
        const bool electrical_high = (state_header_.input_bits & (std::uint64_t{1} << i)) != 0;
        return DeviceInputObservation6{electrical_high == input_layout_[i].active_high,
            state_header_.timestamp_ticks, inputs_[i]};
    }
    return std::nullopt;
}

rk_result Rkd6Endpoint::device_input(const char *switch_id, rk_device_input_observation &out) const {
    if (!switch_id || !*switch_id) return RK_ERROR_INVALID_ARGUMENT;
    const auto observed = input_observation(switch_id);
    if (!observed) return RK_ERROR_STALE_STATE;
    if (observed->capture.captured_ticks > observed->timestamp_ticks) return RK_ERROR_STALE_STATE;
    for (const auto &input : input_layout_) {
        if (input.switch_id != switch_id) continue;
        const auto actuator = input.actuator;
        const auto mapping = layout_.empty() ? DeviceActuator6{actuator} : layout_[actuator];
        out = {};
        out.struct_size = sizeof(out);
        out.active = observed->active;
        // Match sample()'s endpoint source clock, rather than substituting receive time.
        out.source_timestamp_ns = static_cast<std::uint64_t>(observed->timestamp_ticks * (1e9 / ack_.device_tick_hz));
        out.closing_count = observed->capture.closing_count;
        out.opening_count = observed->capture.opening_count;
        out.captured_steps = observed->capture.captured_steps;
        out.captured_timestamp_ns = static_cast<std::uint64_t>(observed->capture.captured_ticks * (1e9 / ack_.device_tick_hz));
        out.captured_position = (static_cast<double>(out.captured_steps) / mapping.steps_per_unit -
            counter_origins_[actuator]) / mapping.ratio + mapping.offset;
        return std::isfinite(out.captured_position) ? RK_OK : RK_ERROR_BACKEND;
    }
    return RK_ERROR_INVALID_ARGUMENT;
}

rk_result Rkd6Endpoint::homing_control_status(std::uint64_t sequence) const {
    if (!sequence || sequence != control_sequence_) return RK_ERROR_STALE_COMMAND;
    if (control_accepted_) {
        if (*control_accepted_ && counter_state_pending_)
            return now_ns_ - std::min(now_ns_, control_sent_ns_) >= control_timeout_ns_
                ? RK_ERROR_BACKEND : RK_ERROR_STALE_STATE;
        return *control_accepted_ ? RK_OK : RK_ERROR_INVALID_STATE;
    }
    if (now_ns_ - std::min(now_ns_, control_sent_ns_) >= control_timeout_ns_) return RK_ERROR_BACKEND;
    return RK_ERROR_STALE_STATE;
}

rk_result Rkd6Endpoint::request_homing_scope(std::uint64_t sequence, std::uint64_t scope,
    std::uint8_t action, std::uint8_t first, std::uint8_t second, double skew_bound) {
    if (!sequence || !scope || action > 2 || first >= ack_.actuator_count || second >= ack_.actuator_count || first == second ||
        !std::isfinite(skew_bound) || skew_bound <= 0 || skew_bound > std::numeric_limits<float>::max())
        return RK_ERROR_INVALID_ARGUMENT;
    if (sequence <= control_sequence_) return RK_ERROR_STALE_COMMAND;
    if (pending_rebase_ || (control_sequence_ && !control_accepted_) || counter_state_pending_)
        return RK_ERROR_INVALID_STATE;
    device_wire6::HomingScope6 command{};
    command.session = ack_.session; command.sequence = sequence; command.scope = scope;
    command.action = action; command.first = first; command.second = second;
    command.skew_bound = static_cast<float>(skew_bound);
    std::array<std::uint8_t, device_wire6::HomingScope6::SIZE> bytes{};
    if (!device_wire6::encode(command, bytes) || !send_record(21, bytes)) return RK_ERROR_BACKEND;
    control_sequence_ = sequence; control_scope_ = scope; control_sent_ns_ = now_ns_; control_accepted_.reset();
    homing_stop_pending_ = action == 2;
    return RK_OK;
}

rk_result Rkd6Endpoint::request_homing_side(std::uint64_t sequence, std::uint64_t scope,
    std::uint8_t actuator, bool hold) {
    if (!sequence || !scope || actuator >= ack_.actuator_count) return RK_ERROR_INVALID_ARGUMENT;
    if (sequence <= control_sequence_) return RK_ERROR_STALE_COMMAND;
    if (pending_rebase_ || (control_sequence_ && !control_accepted_) || counter_state_pending_)
        return RK_ERROR_INVALID_STATE;
    device_wire6::HomingSide6 command{};
    command.session = ack_.session; command.sequence = sequence; command.scope = scope;
    command.actuator = actuator; command.hold = hold;
    std::array<std::uint8_t, device_wire6::HomingSide6::SIZE> bytes{};
    if (!device_wire6::encode(command, bytes) || !send_record(22, bytes)) return RK_ERROR_BACKEND;
    control_sequence_ = sequence; control_scope_ = scope; control_sent_ns_ = now_ns_; control_accepted_.reset();
    return RK_OK;
}

rk_result Rkd6Endpoint::device_homing_control(const rk_device_homing_control &control) {
    if (control.struct_size < sizeof(control) || control.action > 5 ||
        !control.sequence || !control.scope || control.first >= ack_.actuator_count)
        return RK_ERROR_INVALID_ARGUMENT;
    if (control.action == 5) {
        rk_robot_command stop{};
        stop.struct_size = sizeof(stop); stop.kind = RK_COMMAND_EMERGENCY_STOP;
        return apply(stop);
    }
    if (control.action <= 1 || control.action == 4) {
        if (control.second >= ack_.actuator_count) return RK_ERROR_INVALID_ARGUMENT;
        return request_homing_scope(control.sequence, control.scope, control.action == 4 ? 2 : static_cast<std::uint8_t>(control.action),
            static_cast<std::uint8_t>(control.first), static_cast<std::uint8_t>(control.second), control.skew_bound);
    }
    return request_homing_side(control.sequence, control.scope,
        static_cast<std::uint8_t>(control.first), control.action == 2);
}

rk_result Rkd6Endpoint::request_homing_counter_batch(std::uint64_t sequence, std::uint64_t scope,
    std::uint8_t first, std::uint8_t second, double first_delta, double second_delta) {
    if (!sequence || !scope || first >= ack_.actuator_count || second >= ack_.actuator_count || first == second ||
        !std::isfinite(first_delta) || !std::isfinite(second_delta) ||
        !std::isfinite(counter_origins_[first] + first_delta) ||
        !std::isfinite(counter_origins_[second] + second_delta)) return RK_ERROR_INVALID_ARGUMENT;
    if (sequence <= control_sequence_) return RK_ERROR_STALE_COMMAND;
    if (pending_rebase_ || (control_sequence_ && !control_accepted_) || counter_state_pending_)
        return RK_ERROR_INVALID_STATE;
    device_wire6::HomingCounterBatch6 command{};
    command.session = ack_.session; command.sequence = sequence; command.scope = scope;
    command.first = first; command.second = second; command.first_delta = first_delta; command.second_delta = second_delta;
    std::array<std::uint8_t, device_wire6::HomingCounterBatch6::SIZE> bytes{};
    if (!device_wire6::encode(command, bytes) || !send_record(24, bytes)) return RK_ERROR_BACKEND;
    control_sequence_ = sequence; control_scope_ = scope; control_sent_ns_ = now_ns_; control_accepted_.reset();
    counter_batch_ = command;
    return RK_OK;
}

rk_result Rkd6Endpoint::rebase_counters(const uint32_t *joints, const double *deltas, uint32_t count) {
    if (!joints || !deltas || count != 2 || joints[0] == joints[1] ||
        joints[0] >= joint_count_ || joints[1] >= joint_count_ ||
        !std::isfinite(deltas[0]) || !std::isfinite(deltas[1])) return RK_ERROR_INVALID_ARGUMENT;
    if (pending_rebase_) {
        for (std::size_t i = 0; i < 2; ++i)
            if (pending_rebase_->joints[i] != joints[i] || pending_rebase_->deltas[i] != deltas[i])
                return RK_ERROR_INVALID_STATE;
        const auto result = homing_control_status(pending_rebase_->sequence);
        // Preserve uncertain deliveries and timeouts; only a device rejection or
        // acknowledged, fresh state resolves this transaction.
        if (result == RK_OK || result == RK_ERROR_INVALID_STATE) pending_rebase_.reset();
        return result;
    }
    if (!control_scope_ || control_sequence_ == UINT64_MAX) return RK_ERROR_INVALID_STATE;
    std::array<std::uint8_t, 2> channels{};
    std::array<double, 2> actuator_deltas{};
    for (std::size_t side = 0; side < 2; ++side) {
        bool found = false;
        for (std::size_t channel = 0; channel < ack_.actuator_count; ++channel) {
            const auto mapping = layout_.empty() ? DeviceActuator6{static_cast<std::uint8_t>(channel)} : layout_[channel];
            if (mapping.measured_joint() != joints[side]) continue;
            if (found) return RK_ERROR_INVALID_ARGUMENT;
            found = true;
            channels[side] = static_cast<std::uint8_t>(channel);
            actuator_deltas[side] = mapping.measured_ratio() * deltas[side];
        }
        if (!found || !std::isfinite(actuator_deltas[side])) return RK_ERROR_INVALID_ARGUMENT;
    }
    const auto sequence = control_sequence_ + 1;
    const auto result = request_homing_counter_batch(sequence, control_scope_, channels[0], channels[1],
        actuator_deltas[0], actuator_deltas[1]);
    if (result != RK_OK) return result;
    pending_rebase_ = PendingRebase{{joints[0], joints[1]}, {deltas[0], deltas[1]}, sequence};
    return RK_ERROR_STALE_STATE;
}

} // namespace robotkit
