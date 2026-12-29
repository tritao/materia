#include "rkd6_endpoint.hpp"
#include "device_frame6.hpp"
#include "u128_math.hpp"
#include <bit>
#include <cmath>

namespace robotkit {
DeviceLink6 Rkd6Endpoint::publication_link(const rk_robot_runtime_blueprint &blueprint) const {
    const auto segment_bytes=device_frame6::HEADER_SIZE+device_frame6::CRC_SIZE+
        device_wire6::Segment6Header::SIZE+ack_.actuator_count*device_wire6::Segment6Coefficients::SIZE;
    const auto service=std::ceil(10.L*segment_bytes*1e9L/transport_->baud());
    const auto commit=std::ceil(10.L*(device_frame6::HEADER_SIZE+device_frame6::CRC_SIZE+
        device_wire6::Commit6::SIZE)*1e9L/transport_->baud());
    const auto period=owner_period_ns_?owner_period_ns_:10'000'000ULL;
    const auto frames=std::floor(std::max(0.L,period-commit)/service);
    return {static_cast<std::uint32_t>(segment_bytes),transport_->baud(),ack_.segment_capacity,
        static_cast<double>(frames*1e9L/period),
        (blueprint.serial_processing_allowance_ns?blueprint.serial_processing_allowance_ns:2'000'000ULL)+
            commit_margin_ns()+segment_backlog_budget_ns()};
}

bool Rkd6Endpoint::restart_waiting_for_source() const noexcept {
    return held_restart_ && held_restart_->adopted;
}

std::uint64_t Rkd6Endpoint::queue_cursor_ticks() const noexcept {
    if(restart_waiting_for_source())return 0;
    // STATE/CLOCK_STATE may arrive when QUEUE_STATUS was lost. Its old positive
    // cursor must not participate in the new source's refill/commit admission.
    if(clock_window_ && observed_clock_ && observed_clock_->source_revision==revision_)
        return observed_clock_->path_ticks;
    return status_.path_clock_ticks;
}

std::optional<DeviceSourceClockObservation> Rkd6Endpoint::device_source_clock() const noexcept {
    if(!clock_window_ || !has_state_ || !ack_.device_tick_hz || chunk_timings_.empty())return std::nullopt;
    const auto timestamp=mul_div_rem_u64(state_header_.timestamp_ticks,1'000'000'000,ack_.device_tick_hz);
    if(!timestamp)return std::nullopt;
    DeviceSourceClockObservation result{};result.timestamp_ns=timestamp->quotient;
    if(restart_waiting_for_source()) {
        result.stationary_handover=true;
        return result;
    }
    if(!observed_clock_)return std::nullopt;
    const auto &clock=*observed_clock_;
    result.held=held_state_ && held_state_->timestamp_ticks==clock.timestamp_ticks &&
        held_state_->queue_revision==clock.queue_revision &&
        held_state_->held_source_revision==clock.source_revision &&
        held_state_->control_revision==clock.control_revision &&
        held_state_->path_ticks==clock.path_ticks && held_state_->fraction_bits==clock.fraction_bits &&
        clock.rate==0 && clock.first==0 && clock.second==0;
    const ChunkTiming *piece=nullptr;
    for(auto it=chunk_timings_.rbegin();it!=chunk_timings_.rend();++it)
        if(clock.path_ticks>=it->device_start_ticks) {piece=&*it;break;}
    if(!piece)return result; // Certified rest before the fresh source's prefill origin.
    if(!piece->device_duration_ticks)return std::nullopt;
    const auto local=std::min(clock.path_ticks-piece->device_start_ticks,piece->device_duration_ticks);
    const auto scaled=mul_div_rem_u64(local,piece->host_duration_ns,piece->device_duration_ticks);
    if(!scaled)return std::nullopt;
    const auto whole=scaled->quotient;
    auto fraction=static_cast<long double>(scaled->remainder)/piece->device_duration_ticks;
    if(local<piece->device_duration_ticks)
        fraction+=std::bit_cast<double>(clock.fraction_bits)*
            static_cast<long double>(piece->host_duration_ns)/piece->device_duration_ticks;
    const auto carry=std::floor(fraction);
    // Rejects NaN too. The bound is 2^64 exactly: where long double is double (MSVC), UINT64_MAX rounds up to it.
    if(!(carry>=0.0L) || !(carry<0x1p64L))return std::nullopt;
    const auto carry_u64=static_cast<std::uint64_t>(carry);
    if(whole>UINT64_MAX-piece->host_path_start_ns)return std::nullopt;
    const auto base=whole+piece->host_path_start_ns;
    if(carry_u64>UINT64_MAX-base)return std::nullopt;
    const auto time=base+carry_u64;
    result.path_time_ns=time;result.path_fraction_ns=fraction-carry;
    const auto gain=static_cast<long double>(piece->host_duration_ns)*ack_.device_tick_hz/
        (static_cast<long double>(piece->device_duration_ticks)*1e9L);
    result.rate={gain*clock.rate,gain*clock.first,gain*clock.second,gain*clock.third};
    return result;
}

bool Rkd6Endpoint::send_restart_begin() {
    std::array<std::uint8_t,device_wire6::HeldRestart6::SIZE> bytes{};
    if(!held_restart_ || !device_wire6::encode(held_restart_->preparation->request_,bytes) || !send_record(20,bytes))return false;
    held_restart_->last_sent_ns=now_ns_;
    return true;
}

rk_result Rkd6Endpoint::submit_device_restart(const std::shared_ptr<DevicePlanPreparation> &opaque,
        std::uint64_t owner_now_ns,const rk_robot_runtime_blueprint &blueprint) {
    now_ns_=std::max(now_ns_,owner_now_ns);
    const auto candidate=std::dynamic_pointer_cast<DeviceRestartPreparation6>(opaque);
    if(!candidate || candidate->owner_!=this || !candidate->attempted_)return RK_ERROR_INVALID_ARGUMENT;
    const auto &source=candidate->source_;
    if(source->model_revision!=blueprint.revision || source->calibration_revision!=blueprint.calibration_revision)
        return RK_ERROR_MODEL_MISMATCH;
    if(candidate->publication_.status!=RK_OK)return candidate->publication_.status;
    if(counter_batch_ || counter_state_pending_ || !clock_.may_commit())return RK_ERROR_INVALID_STATE;
    if(held_restart_ && candidate!=held_restart_->preparation &&
        (held_restart_->begin_accepted==false || (held_restart_->cancelled && held_state_ &&
            held_state_->control_revision!=held_restart_->preparation->request_.control_revision)))held_restart_.reset();
    if(held_restart_) {
        // Identity belongs to the immutable object, not a repeated plan number
        // or mutable caller buffers. Preparation/certification happens once.
        if(candidate!=held_restart_->preparation)return RK_ERROR_INVALID_STATE;
        if(held_restart_->cancelled)return RK_ERROR_STALE_COMMAND;
        if(held_restart_->adopted)return RK_ERROR_INVALID_STATE;
        if(held_restart_->begin_accepted==false)return RK_ERROR_INVALID_STATE;
        if(!held_restart_->begin_accepted) {
            // Exact-token retransmission is idempotent in the device. This is
            // protocol delivery, not a new stop solve or a moving retry anchor.
            if(now_ns_-held_restart_->last_sent_ns>=100'000'000 && !send_restart_begin())return RK_ERROR_BACKEND;
            return RK_ERROR_QUEUE_FULL;
        }
        const auto &request=held_restart_->preparation->request_;
        if(!held_state_ || held_state_->held_source_revision!=request.held_source_revision ||
            held_state_->control_revision!=request.control_revision || held_state_->plan_id!=request.plan_id ||
            held_state_->path_ticks!=request.path_ticks || held_state_->fraction_bits!=request.fraction_bits)
            return RK_ERROR_STALE_STATE;
        auto &prepared=held_restart_->preparation->publication_;
        auto publication=*prepared.clock_window;publication.queue_revision=request.queue_revision;
        std::array<std::uint8_t,device_wire6::ClockWindow6::SIZE> bytes{};
        if(!device_wire6::encode(publication,bytes) || !send_record(25,bytes))return RK_ERROR_BACKEND;
        for(auto &event:prepared.events) {
            event.queue_revision=request.queue_revision;
            std::array<std::uint8_t,device_wire6::Event6::SIZE> body{};
            if(!device_wire6::encode(event,body) || !send_record(16,body))return RK_ERROR_BACKEND;
        }
        // Adopt only after the begin acknowledgment. The caller adopts this
        // exact owned source on OK. No segment or commit is dispatched here;
        // the next owner sample is the host-to-device activation barrier.
        pending_.clear();sent_.clear();chunk_timings_.clear();plan_tags_.clear();
        sent_events_=std::move(prepared.events);next_commit_=0;committed_until_ticks_=0;
        revision_=request.queue_revision;revision_boundary_ticks_=0;clock_window_=publication;
        clock_source_final_rest_=prepared.compiled.segments.back().header.ends_at_rest!=0;
        host_epoch_ns_=owner_now_ns;device_epoch_ticks_=0;epoch_set_=true;
        const auto allowance=blueprint.serial_processing_allowance_ns?blueprint.serial_processing_allowance_ns:2'000'000ULL;
        qualification_prefix_.emplace(transport_->baud(),ack_.actuator_count,ack_.segment_capacity,
            allowance,0,owner_period_ns_);
        qualification_prefix_->reserve_guard(commit_margin_ns()+segment_backlog_budget_ns()+prepared.declaration_wire_ns);
        qualification_rows_.clear();
        for(auto &segment:prepared.compiled.segments) {
            chunk_timings_.push_back({segment.host_time_from_start_ns,segment.header.t0_ticks,
                segment.host_duration_ns,segment.header.duration_ticks});
            const auto duration=static_cast<std::uint64_t>(std::floor(
                static_cast<long double>(segment.header.duration_ticks)*1e9L/ack_.device_tick_hz));
            qualification_rows_.push_back({segment.header.t0_ticks,segment.header.duration_ticks,duration});
            segment.header.queue_revision=revision_;pending_.push_back(std::move(segment));
        }
        const auto &last=source->segments.segments.back();
        plan_tags_.push_back({source->plan_id,0,pending_.back().header.t0_ticks+pending_.back().header.duration_ticks,
            last.time_from_start_ns+last.duration_ns,0});
        held_restart_->adopted=true;
        return RK_OK;
    }
    if(candidate->consumed_)return RK_ERROR_INVALID_STATE;
    const auto &request=candidate->request_;
    if(!clock_window_ || !held_state_ ||
        held_state_->held_source_revision!=request.held_source_revision ||
        held_state_->control_revision!=request.control_revision || held_state_->plan_id!=request.plan_id ||
        held_state_->path_ticks!=request.path_ticks || held_state_->fraction_bits!=request.fraction_bits ||
        std::max(revision_,held_state_->queue_revision)>=request.queue_revision)return RK_ERROR_STALE_STATE;
    candidate->consumed_=true;
    held_restart_ = std::make_unique<HeldRestartPublication>(HeldRestartPublication{candidate, {}, 0, false, false, false});
    if(!send_restart_begin()) {held_restart_.reset();return RK_ERROR_BACKEND;}
    return RK_ERROR_QUEUE_FULL;
}

rk_result Rkd6Endpoint::capture_device_restart(std::shared_ptr<const PlanRequest> source,
        std::uint64_t owner_now_ns,const rk_robot_runtime_blueprint &blueprint,
        std::shared_ptr<DevicePlanPreparation> &out) {
    out.reset();
    if(!source || !source->path_clock.restart_from_held || !source->path_clock.width_periods)
        return RK_ERROR_INVALID_ARGUMENT;
    if(source->model_revision!=blueprint.revision || source->calibration_revision!=blueprint.calibration_revision)
        return RK_ERROR_MODEL_MISMATCH;
    if(counter_batch_ || counter_state_pending_ || !clock_.may_commit())return RK_ERROR_INVALID_STATE;
    const auto mapped_clock=device_source_clock();
    if(!clock_window_ || !held_state_ || !observed_clock_ || !mapped_clock ||
        observed_clock_->timestamp_ticks!=state_header_.timestamp_ticks ||
        held_state_->timestamp_ticks!=state_header_.timestamp_ticks ||
        observed_clock_->rate!=0 || observed_clock_->first!=0 || observed_clock_->second!=0 ||
        source->plan_id==held_state_->plan_id || source->replace_after_plan_id!=held_state_->plan_id ||
        source->replace_after_time_ns!=mapped_clock->path_time_ns)return RK_ERROR_INVALID_STATE;
    const auto timebase=transport_->timebase_bound();
    if(!timebase || !std::isfinite(timebase->maximum_tick_rate_hz) || timebase->maximum_tick_rate_hz<=0 ||
        timebase->provenance.empty() || source->path_clock.width_periods>ack_.max_path_clock_width_periods)
        return RK_ERROR_UNSUPPORTED;
    const auto next=std::max(revision_,held_state_->queue_revision);
    if(next==UINT64_MAX)return RK_ERROR_LIMIT;
    DevicePublicationSettings6 settings(clock_);
    settings.device=ack_;settings.host_epoch_ns=owner_now_ns;settings.anchor_ticks=0;
    // A Held restart and its following windows share the admitted source's
    // derivative clock; synchronization cannot independently retime either.
    settings.endpoint_scale=clock_source_scale_;
    settings.owner_period_ns=owner_period_ns_;settings.target_error=target_error_;
    settings.maximum_tick_rate_hz=timebase->maximum_tick_rate_hz;
    settings.baud=transport_->baud();settings.link=publication_link(blueprint);settings.layout=layout_;
    const auto &held=*held_state_;
    // The public source cursor is an integer ns; the device stopped at a
    // fractional tick of the transmitted polynomial. Retain that executed
    // position, rather than differentiating a newly rounded source origin.
    // Compilation proves the C2 correction against the original source budget.
    const auto piece=std::find_if(sent_.rbegin(),sent_.rend(),[&](const auto &row) {
        return row.header.t0_ticks<=held.path_ticks &&
            held.path_ticks<=row.header.t0_ticks+row.header.duration_ticks;
    });
    if(piece==sent_.rend() || source->segments.segments.empty())return RK_ERROR_STALE_STATE;
    const auto fraction=std::bit_cast<double>(held.fraction_bits);
    if(!std::isfinite(fraction) || fraction<0 || fraction>=1)return RK_ERROR_INVALID_STATE;
    const auto elapsed=std::min(static_cast<double>(held.path_ticks-piece->header.t0_ticks)+fraction,
        static_cast<double>(piece->header.duration_ticks));
    const auto tau=elapsed/static_cast<double>(ack_.device_tick_hz);
    for(unsigned joint=0;joint<blueprint.joint_count;++joint)
        settings.initial_positions.push_back(source->segments.segments.front().coefficients[joint].value[0]);
    std::array<bool,RK_MAX_JOINTS> assigned{};
    for(std::size_t actuator=0;actuator<ack_.actuator_count;++actuator) {
        const auto joint=layout_.empty()?actuator:layout_[actuator].joint;
        if(assigned[joint])continue;
        const auto &row=piece->coefficients[actuator];
        const double c[]{row.c0,row.c1,row.c2,row.c3,row.c4,row.c5};
        double value=c[piece->header.degree];
        for(int k=piece->header.degree-1;k>=0;--k)value=value*tau+c[k];
        value+=static_cast<double>(row.base_steps)/(layout_.empty()?1.0:layout_[actuator].steps_per_unit);
        settings.initial_positions[joint]=layout_.empty()?value:value/layout_[actuator].ratio+layout_[actuator].offset;
        assigned[joint]=true;
    }
    auto command_layout=layout_;
    for(auto &mapping:command_layout)mapping.feedback_joint=255;
    DeviceFeedbackProjection6 command_projection;
    if(!command_projection.configure(blueprint,command_layout))return RK_ERROR_UNSUPPORTED;
    std::array<double,RK_MAX_JOINTS> zero_velocity{};
    command_projection.apply(settings.initial_positions.data(),zero_velocity.data());
    device_wire6::HeldRestart6 request{};
    request.session=ack_.session;request.queue_revision=next+1;
    request.held_source_revision=held.held_source_revision;request.control_revision=held.control_revision;
    request.plan_id=held.plan_id;request.path_ticks=held.path_ticks;request.fraction_bits=held.fraction_bits;
    request.actuator_count=ack_.actuator_count;
    for(std::size_t i=0;i<ack_.actuator_count;++i)
        request.maximum_position_step[i]=target_error_*std::abs(layout_.empty()?1.0:layout_[i].ratio);
    out=std::shared_ptr<DeviceRestartPreparation6>(new DeviceRestartPreparation6(
        this,std::move(source),blueprint,std::move(settings),request));
    return RK_OK;
}

DeviceRestartPreparation6::DeviceRestartPreparation6(const Rkd6Endpoint *owner,
        std::shared_ptr<const PlanRequest> source,const rk_robot_runtime_blueprint &blueprint,
        DevicePublicationSettings6 settings,device_wire6::HeldRestart6 request):
    owner_(owner),source_(std::move(source)),blueprint_(std::make_unique<const rk_robot_runtime_blueprint>(blueprint)),
    layout_(settings.layout.begin(),settings.layout.end()),settings_(std::move(settings)),request_(request) {
    settings_.layout=layout_;
}

rk_result DeviceRestartPreparation6::prepare() {
    if(attempted_)return publication_.status;
    attempted_=true;
    if(validate_plan_for_blueprint(*source_,*blueprint_)!=RK_OK)return publication_.status;
    publication_=prepare_device_publication6(*source_,*blueprint_,settings_);
    if(publication_.status!=RK_OK)return publication_.status;
    const auto &device=settings_.device;
    const auto allowance=blueprint_->serial_processing_allowance_ns?blueprint_->serial_processing_allowance_ns:2'000'000ULL;
    if(settings_.link.refill_delay_ns<allowance) {
        publication_.status=RK_ERROR_INVALID_ARGUMENT;return publication_.status;
    }
    const auto guard=settings_.link.refill_delay_ns-allowance;
    BufferedLinkQualification6 qualification(settings_.baud,device.actuator_count,device.segment_capacity,
        allowance,guard+publication_.declaration_wire_ns,settings_.owner_period_ns);
    for(const auto &segment:publication_.compiled.segments) {
        const auto duration=std::floor(static_cast<long double>(segment.header.duration_ticks)*1e9L/device.device_tick_hz);
        if(duration<1 || duration>UINT64_MAX || !qualification.append(static_cast<std::uint64_t>(duration))) {
            publication_.status=RK_ERROR_LIMIT;publication_.error="restart exceeds serial refill envelope";
            return publication_.status;
        }
    }
    return RK_OK;
}
} // namespace robotkit
