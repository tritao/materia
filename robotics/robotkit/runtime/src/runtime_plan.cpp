#include "runtime_internal.hpp"
#include "clock_step_admission.hpp"
#include "coupling_terms.hpp"
#include "trajectory_path_clock_certificate.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <new>
#include <stdexcept>
#include <utility>
#include <vector>

namespace robotkit {

RobotRuntime::RuntimeSegment native_segment(const robotkit::TrajectorySegment &input, uint64_t base_time) {
    RobotRuntime::RuntimeSegment segment;
    segment.t0_ns = static_cast<int64_t>(base_time + input.time_from_start_ns);
    segment.duration_ns = static_cast<int64_t>(input.duration_ns);
    segment.degree = input.degree;
    segment.joint_count = input.joint_count;
    segment.coefficients.resize(static_cast<std::size_t>(input.joint_count) * (input.degree + 1));
    for (uint32_t joint = 0; joint < input.joint_count; ++joint)
        std::copy_n(input.coefficients[joint].value, input.degree + 1,
            segment.coefficients.begin() + static_cast<std::ptrdiff_t>(joint) * (input.degree + 1));
    return segment;
}

void evaluate_knot(const RobotRuntime::RuntimeTrajectoryPoint &knot, uint64_t time_ns,
                   double *positions, double *velocities,
                   double *accelerations, double *jerks) {
    mk_trajectory_state evaluated{};
    if (knot.has_segment) {
        const auto elapsed = time_ns > knot.point.time_from_start_ns
            ? std::min(time_ns - knot.point.time_from_start_ns,
                static_cast<uint64_t>(knot.segment.duration_ns)) : 0;
        motionkit::evaluate_segment(knot.segment.native(), static_cast<double>(elapsed) * 1e-9,
            evaluated);
    } else {
        evaluated.joint_count = knot.point.joint_count;
        std::copy_n(knot.point.positions.data(), evaluated.joint_count, evaluated.position);
    }
    std::copy_n(evaluated.position, evaluated.joint_count, positions);
    if (velocities) std::copy_n(evaluated.velocity, evaluated.joint_count, velocities);
    if (accelerations) std::copy_n(evaluated.acceleration, evaluated.joint_count, accelerations);
    if (jerks) std::copy_n(evaluated.jerk, evaluated.joint_count, jerks);
}

rk_result validate_appended_path(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queued,
    const std::vector<RobotRuntime::RuntimeTrajectoryPoint> &added,
    const rk_robot_runtime_blueprint &blueprint, bool homing,
    const double *start_tolerance, bool junction_only) {
    if (junction_only && queued.empty()) return RK_OK;
    if (!junction_only && !queued.empty()) {
        // The queued source already owns its certificate. Check the incoming
        // source independently before checking the seam, so an unchecked
        // neighbour cannot remove a checked source's jerk claim (or add one).
        const auto incoming = validate_appended_path({}, added, blueprint, homing,
            start_tolerance);
        return incoming == RK_OK
            ? validate_appended_path(queued, added, blueprint, homing, start_tolerance, true)
            : incoming;
    }
    const auto limits_storage = std::make_unique<mk_limits>();
    const auto report_storage = std::make_unique<mk_validation_report>();
    auto &limits = *limits_storage;
    auto &report = *report_storage;
    mk_trajectory_handle handle{};
    if (mk_trajectory_create(blueprint.joint_count, &handle) != MK_OK)
        return RK_ERROR_OUT_OF_MEMORY;
    uint32_t segments = 0;
    bool jerk_unchecked = !junction_only;
    auto append = [&](const RobotRuntime::RuntimeTrajectoryPoint &knot) {
        if (!knot.has_segment) return true;
        const auto native = knot.segment.native();
        if (mk_trajectory_append_segment(handle, &native) != MK_OK) return false;
        const bool unchecked = (knot.plan_flags & RK_PLAN_JERK_UNCHECKED) != 0;
        if (junction_only) jerk_unchecked |= unchecked;
        else jerk_unchecked &= unchecked;
        ++segments;
        return true;
    };
    for (auto it = queued.rbegin(); it != queued.rend(); ++it)
        if (it->has_segment) {
            if (!append(*it)) {
                mk_trajectory_destroy(handle);
                return RK_ERROR_LIMIT;
            }
            break;
        }
    for (const auto &knot : added) {
        if (!append(knot)) {
            mk_trajectory_destroy(handle);
            return RK_ERROR_LIMIT;
        }
        if (junction_only && knot.has_segment) break;
    }
    if (segments == 0) {
        mk_trajectory_destroy(handle);
        return RK_OK;
    }
    limits.struct_size = sizeof(limits);
    limits.joint_count = blueprint.joint_count;
    limits.executor_time_resolution_ns=1;
    if(!jerk_unchecked && !internal::apply_clock_step_admission(blueprint,limits,1)) {
        mk_trajectory_destroy(handle);return RK_ERROR_INVALID_ARGUMENT;
    }
    limits.max_continuity_jump[0] = 1e-9;
    for (uint32_t joint = 0; joint < blueprint.joint_count; ++joint) {
        const auto &source = blueprint.joints[joint];
        // A process drive may be compressing its end cushion while the motion
        // planner carries a constant observation of that joint.
        limits.position_claimed[joint] = blueprint.struct_size >=
            offsetof(rk_robot_runtime_blueprint, sensor_joint) &&
            blueprint.external_joint[joint] ? 0 : 1;
        const bool has_overtravel = blueprint.struct_size >=
            offsetof(rk_robot_runtime_blueprint, joint_overtravel) + sizeof(blueprint.joint_overtravel);
        const double travel = homing && has_overtravel ? blueprint.joint_overtravel[joint] : 0.0;
        limits.position_lower[joint] = source.lower_limit - travel;
        limits.position_upper[joint] = source.upper_limit + travel;
        if (start_tolerance != nullptr) limits.position_start_tolerance[joint] = start_tolerance[joint];
        if (!std::isfinite(limits.position_lower[joint]) ||
            !std::isfinite(limits.position_upper[joint])) {
            mk_trajectory_destroy(handle);
            return RK_ERROR_LIMIT;
        }
        limits.max_velocity[joint] = source.max_velocity;
        limits.max_acceleration[joint] = source.max_acceleration;
        limits.max_jerk[joint] = source.max_jerk;
        limits.derivative_claimed[joint] = ((source.limit_flags & RK_LIMIT_VELOCITY) ? 1u : 0u) |
            ((source.limit_flags & RK_LIMIT_ACCELERATION) ? 2u : 0u) |
            ((source.limit_flags & RK_LIMIT_JERK) ? 4u : 0u);
        // TOPP-RA explicitly leaves jerk unchecked. Preserve V/A enforcement
        // and report only a cheap jerk summary. A seam touching an unchecked
        // source makes no jerk claim; checked sources remain checked separately.
        if(jerk_unchecked)
            limits.derivative_claimed[joint] = (limits.derivative_claimed[joint]&~4u) | MK_DERIVATIVE_JERK_SUMMARY_ONLY;
    }
    report.struct_size = sizeof(report);
    const auto result = mk_validate(handle, &limits, &report);
    mk_trajectory_destroy(handle);
    if (result != MK_OK) return RK_ERROR_LIMIT;
    for (const auto &check : report.checks)
        if (check.status == MK_CHECK_FAILED) return RK_ERROR_LIMIT;
    return RK_OK;
}

namespace {

// A Held restart joins a stationary physical reference, not the old raw
// source's moving derivatives. Validate that seam with the normal continuous
// certifier; authored start tolerances cannot hide a finite-jerk discontinuity.
rk_result validate_held_restart(const RobotRuntime::RuntimeTrajectoryPoint &incoming,
        const double *held_position,double rate,int64_t period_ns,
        const rk_robot_runtime_blueprint &blueprint,bool homing) {
    RobotRuntime::RuntimeTrajectoryPoint held{};
    held.has_segment=true;
    held.segment.joint_count=blueprint.joint_count;
    held.segment.duration_ns=std::min<int64_t>(period_ns,INT64_MAX/2);
    held.segment.coefficients.assign(held_position,held_position+blueprint.joint_count);
    auto first=incoming;
    first.segment.t0_ns=held.segment.duration_ns;
    first.segment.duration_ns=std::min(first.segment.duration_ns,held.segment.duration_ns);
    first.point.time_from_start_ns=static_cast<uint64_t>(first.segment.t0_ns);
    for(uint32_t joint=0;joint<blueprint.joint_count;++joint) {
        double power=rate;
        for(uint32_t order=1;order<=first.segment.degree;++order) {
            first.segment.coefficients[joint*(first.segment.degree+1)+order]*=power;
            power*=rate;
        }
    }
    return validate_appended_path({held},{first},blueprint,homing,nullptr,true);
}

// Preparation belongs to publication, before the owner lock. Its certificate
// covers every possible [0,1] rate history. Rest-ending support is conditional
// on the ordinary endpoint certificate checked before publication below.
rk_result prepare_path_clock(const PlanRequest &plan,const rk_robot_runtime_blueprint &blueprint,
        int64_t period_ns,std::shared_ptr<motionkit::PathClockRateFilter> &prepared) {
    if(!plan.path_clock.width_periods)return RK_OK;
    if(period_ns<=0)return RK_ERROR_UNSUPPORTED;
    try {
        auto filter=std::make_shared<motionkit::PathClockRateFilter>(plan.path_clock.width_periods,period_ns);
        const auto &terminal=plan.segments.segments.back();
        const auto end=terminal.time_from_start_ns+terminal.duration_ns;
        if(end>INT64_MAX || plan.path_clock.primary_duration_ns>end)return RK_ERROR_INVALID_ARGUMENT;
        const auto guard=motionkit::certifyPathClockGuard(0,
            static_cast<int64_t>(plan.path_clock.primary_duration_ns),static_cast<int64_t>(end),
            plan.ends_at_rest?motionkit::PathClockSourceEnd::CertifiedRest:motionkit::PathClockSourceEnd::Moving,*filter);
        if(!guard.accepted())return RK_ERROR_LIMIT;
        motionkit::SegmentDerivativeBounds source{};
        for(const auto &segment:plan.segments.segments) {
            motionkit::SegmentDerivativeBounds bounds;
            if(segment.time_from_start_ns>INT64_MAX || segment.duration_ns>INT64_MAX ||
                    !motionkit::bound_segment_derivatives(native_segment(segment,0).native(),bounds))return RK_ERROR_LIMIT;
            for(uint32_t joint=0;joint<blueprint.joint_count;++joint)
                for(unsigned derivative=0;derivative<3;++derivative)
                    source[joint][derivative]=std::max(source[joint][derivative],bounds[joint][derivative]);
        }
        for(uint32_t joint=0;joint<blueprint.joint_count;++joint) {
            const auto &limit=blueprint.joints[joint];
            const auto &bound=source[joint];
            if(bound[0]==0 && bound[1]==0 && bound[2]==0)continue;
            if((limit.limit_flags&(RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK))!=
                    (RK_LIMIT_VELOCITY|RK_LIMIT_ACCELERATION|RK_LIMIT_JERK))return RK_ERROR_UNSUPPORTED;
            const motionkit::PathClockRowReserve reserve{
                limit.max_acceleration*static_cast<long double>(plan.path_clock.derivative_margin),
                limit.max_jerk*static_cast<long double>(plan.path_clock.derivative_margin)};
            if(!motionkit::certifyPathClockRow({bound[0],bound[1],bound[2]},
                    {limit.max_velocity,limit.max_acceleration,limit.max_jerk},*filter,reserve).accepted())
                return RK_ERROR_LIMIT;
        }
        prepared=std::move(filter);
        return RK_OK;
    } catch(const std::invalid_argument&) {return RK_ERROR_INVALID_ARGUMENT;}
      catch(const std::bad_alloc&) {return RK_ERROR_OUT_OF_MEMORY;}
}

} // namespace

rk_result RobotRuntime::submit_plan(const PlanRequest &incoming) {
    try {
        // Submission preparation is serialized without blocking the owner. Retain
        // the exact immutable request across asynchronous device begin polling.
        std::lock_guard submission_lock(submission_mutex_);
        const bool device=endpoint_->executes_trajectory_queue();
        if(device && incoming.path_clock.restart_from_held) {
            if(!pending_device_restart_ || pending_device_restart_->source->sequence!=incoming.sequence) {
                pending_device_restart_.emplace(PendingDeviceRestart{std::make_shared<const PlanRequest>(incoming), {}, {}, false});
            }
        } else pending_device_restart_.reset();
        if(pending_device_restart_ && pending_device_restart_->source->plan_id!=incoming.plan_id)
            return RK_ERROR_STALE_COMMAND;
        const auto &plan=pending_device_restart_?*pending_device_restart_->source:incoming;
        auto model=std::make_unique<rk_robot_runtime_blueprint>();
        std::array<double,RK_MAX_JOINTS> source_offsets{};
        {
            std::lock_guard owner_lock(owner_mutex_);
            if(plan.path_clock.restart_from_held) {
                std::lock_guard queue_lock(queue_mutex_);
                // A later HOLD may still be waiting for its owner tick. Do
                // not capture an obsolete handover token or fault a prepared
                // host candidate while lifecycle commands are being applied.
                if(!commands_.empty())return RK_ERROR_QUEUE_FULL;
            }
            *model=blueprint_;source_offsets=coordinate_offsets_;
        }
        if(model->brake_count && device)return RK_ERROR_UNSUPPORTED;
        const bool host_certified=pending_device_restart_ && pending_device_restart_->host_certified;
        if(!host_certified && validate_plan_for_blueprint(plan,*model)!=RK_OK)return RK_ERROR_INVALID_ARGUMENT;
        std::shared_ptr<motionkit::PathClockRateFilter> prepared_clock;
        const auto prepared=host_certified?RK_OK:prepare_path_clock(plan,*model,period_.count(),prepared_clock);
        if(prepared!=RK_OK)return prepared;
        for (const auto &event : plan.events) if (ElectronicGear::follower(event.channel) >= 0) {
            if (endpoint_->executes_trajectory_queue()) return RK_ERROR_UNSUPPORTED;
            if (!std::strcmp(event.value.command, "gear.loop") && period_.count() * event.value.argument > 1e9 + 0.5)
                return RK_ERROR_LIMIT;
        }
        if ((plan.required_capabilities & ~(RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE |
                RK_PLAN_CAPABILITY_EVENTS | RK_PLAN_CAPABILITY_PATH_CLOCK)) != 0 ||
            !supports_trajectory_queue())
            return RK_ERROR_UNSUPPORTED;
        const bool ends_at_rest = plan.ends_at_rest;
        std::optional<PendingDeviceRestart> retired_device_restart;
        std::vector<RuntimeTrajectoryPoint> added;
        if(host_certified)added=pending_device_restart_->points;
        else {
            added.reserve(plan.segments.segments.size() + 1);
            for (const auto &source : plan.segments.segments) {
                if (source.time_from_start_ns > static_cast<uint64_t>(INT64_MAX) ||
                    source.duration_ns > static_cast<uint64_t>(INT64_MAX) - source.time_from_start_ns)
                    return RK_ERROR_INVALID_ARGUMENT;
                RuntimeTrajectoryPoint knot{};
                knot.segment = native_segment(source, 0);
                knot.has_segment = true;
                knot.point.time_from_start_ns = static_cast<uint64_t>(knot.segment.t0_ns);
                knot.point.joint_count = source.joint_count;
                knot.chunk_base_time_ns = 0;
                knot.tag = plan.segments.tag;
                knot.plan_id = plan.plan_id;
                knot.plan_flags = plan.flags;
                knot.clock_primary_end_ns = plan.path_clock.width_periods?plan.path_clock.primary_duration_ns:0;
                knot.ends_at_rest = ends_at_rest;
                std::copy_n(plan.control_acceleration, RK_MAX_TRAJECTORY_JOINTS, knot.control_acceleration);
                added.push_back(std::move(knot));
            }
            RuntimeTrajectoryPoint end{};
            const auto &last = added.back();
            end.point.time_from_start_ns = static_cast<uint64_t>(last.segment.t0_ns + last.segment.duration_ns);
            end.point.joint_count = model->joint_count;
            end.point.positions.resize(end.point.joint_count);
            evaluate_knot(last, end.point.time_from_start_ns, end.point.positions.data());
            end.chunk_base_time_ns = 0;
            end.tag = plan.segments.tag;
            end.plan_id = plan.plan_id;
            end.plan_flags = plan.flags;
            end.clock_primary_end_ns = plan.path_clock.width_periods?plan.path_clock.primary_duration_ns:0;
            end.ends_at_rest = ends_at_rest;
            std::copy_n(plan.control_acceleration, RK_MAX_TRAJECTORY_JOINTS, end.control_acceleration);
            added.push_back(std::move(end));
            const auto incoming_checked=validate_appended_path({},added,*model,
                (plan.flags & RK_PLAN_HOMING)!=0,plan.position_tolerance);
            if(incoming_checked!=RK_OK)return incoming_checked;
            if(pending_device_restart_) {
                pending_device_restart_->points=added;
                pending_device_restart_->host_certified=true;
            }
        }
        std::shared_ptr<DevicePlanPreparation> publication_preparation;
        if(device && !pending_device_restart_) {
            auto endpoint_source=std::make_shared<PlanRequest>(plan);
            auto endpoint_model=std::make_unique<rk_robot_runtime_blueprint>(*model);
            for(std::uint32_t joint=0;joint<model->joint_count;++joint) {
                const auto offset=source_offsets[joint];
                endpoint_source->start_position[joint]-=offset;
                for(auto &piece:endpoint_source->segments.segments)piece.coefficients[joint].value[0]-=offset;
                endpoint_model->joints[joint].lower_limit-=offset;
                endpoint_model->joints[joint].upper_limit-=offset;
            }
            {
                std::lock_guard owner_lock(owner_mutex_);
                std::lock_guard queue_lock(queue_mutex_);
                if(blueprint_.revision!=model->revision || blueprint_.calibration_revision!=model->calibration_revision)
                    return RK_ERROR_MODEL_MISMATCH;
                const auto &queue=trajectory_.knots();
                const auto base=plan.replace_after_plan_id?plan.replace_after_time_ns:
                    queue.empty()?0:queue.back().point.time_from_start_ns;
                const auto now=externally_driven_?last_owner_timestamp_ns_:monotonic_now_ns();
                const auto captured=endpoint_->capture_device_plan(std::move(endpoint_source),base,now,
                    *endpoint_model,publication_preparation);
                if(captured!=RK_OK)return captured;
            }
            // Conversion and the full publication certificate must not block
            // owner ticks or operator dispatch. Admission rechecks source,
            // deployment, queue base and endpoint command generation below.
            const auto checked=publication_preparation->prepare();
            if(checked!=RK_OK)return checked;
        }
        if(pending_device_restart_ && !pending_device_restart_->preparation) {
            auto endpoint_source=std::make_shared<PlanRequest>(plan);
            auto endpoint_model=std::make_unique<rk_robot_runtime_blueprint>(*model);
            for(std::uint32_t joint=0;joint<model->joint_count;++joint) {
                const auto offset=source_offsets[joint];
                endpoint_source->start_position[joint]-=offset;
                for(auto &piece:endpoint_source->segments.segments)piece.coefficients[joint].value[0]-=offset;
                endpoint_model->joints[joint].lower_limit-=offset;
                endpoint_model->joints[joint].upper_limit-=offset;
            }
            {
                std::lock_guard owner_lock(owner_mutex_);
                if(blueprint_.revision!=model->revision || blueprint_.calibration_revision!=model->calibration_revision)
                    return RK_ERROR_MODEL_MISMATCH;
                const auto now=externally_driven_?last_owner_timestamp_ns_:monotonic_now_ns();
                const auto captured=endpoint_->capture_device_restart(std::move(endpoint_source),now,*endpoint_model,
                    pending_device_restart_->preparation);
                if(captured!=RK_OK)return captured;
            }
            // No owner, queue or state lock is held during device compilation,
            // source/clock certification or serial-envelope qualification.
            const auto checked=pending_device_restart_->preparation->prepare();
            if(checked!=RK_OK)return checked;
        }
        std::lock_guard owner_lock(owner_mutex_);
        std::lock_guard queue_lock(queue_mutex_);
        if (pending_drive_calibration_ || pending_homing_stop_ || pending_device_stop_source_) return RK_ERROR_INVALID_STATE;
        if (plan.model_revision != blueprint_.revision ||
            plan.calibration_revision != blueprint_.calibration_revision)
            return RK_ERROR_MODEL_MISMATCH;
        if ((plan.flags & (RK_PLAN_JOG | RK_PLAN_HOMING)) == 0) {
            const auto referenced = references_locked();
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint)
                if (!referenced[joint]) return RK_ERROR_UNREFERENCED;
        }
        if (plan.sequence <= last_command_sequence_) return RK_ERROR_STALE_COMMAND;
        // A pending command could change the anchor before the owner applies
        // it. Reject rather than accepting a plan against stale state.
        if (!commands_.empty()) {
            // A queued clock feed request does not invalidate the source
            // endpoint used by an append. Wait for its owner tick as normal
            // flow control; keep other pending lifecycle changes a refusal.
            const bool clock_feed_pending=plan.path_clock.width_periods && control_.clock_controlled() &&
                std::all_of(commands_.begin(),commands_.end(),[](const auto &queued) {
                    return queued.command.kind==RK_COMMAND_FEED_OVERRIDE;
                });
            return clock_feed_pending?RK_ERROR_QUEUE_FULL:RK_ERROR_INVALID_STATE;
        }
        std::lock_guard state_lock(state_mutex_);
        const bool stopped_and_held = state_.safety == RK_SAFETY_STOPPING &&
            !control_.trajectory_active && !control_.stop_ramp_active;
        if ((state_.safety != RK_SAFETY_READY && !stopped_and_held) ||
            control_.stop_ramp_active)
            return RK_ERROR_INVALID_STATE;
        // Read in place: an append validates and adds only its own segments.
        const auto &queue = trajectory_.knots();
        const bool restart_held=plan.path_clock.restart_from_held!=0;
        if(restart_held && device && control_.clock_controlled() &&
                pending_device_restart_ && pending_device_restart_->preparation &&
                (!control_.hold_requested || control_.trajectory_rate!=0)) {
            // Capture/prepare has proved a paired physical Held token, but its
            // final zero-rate frame may be newer than the last owner update.
            // Retain the immutable candidate and wait for that owner tick.
            // Never clip a small remaining rate or move the restart anchor.
            return RK_ERROR_QUEUE_FULL;
        }
        if(restart_held && (!control_.clock_controlled() || !control_.hold_requested || control_.trajectory_rate!=0 ||
                plan.replace_after_time_ns!=control_.trajectory_time_ns))return RK_ERROR_INVALID_STATE;
        if(!queue.empty() && !restart_held &&
                (control_.clock_controlled()!=(plan.path_clock.width_periods!=0) ||
                 (plan.path_clock.width_periods && control_.path_clock_width_periods!=plan.path_clock.width_periods)))
            return RK_ERROR_INVALID_STATE;
        auto candidate_events = control_.events;
        const bool replace = plan.replace_after_plan_id != 0;
        uint64_t base_time = 0;
        const uint64_t lead = blueprint_.commit_lead_ns != 0 ? blueprint_.commit_lead_ns :
            static_cast<uint64_t>(std::max<int64_t>(0, period_.count())) * 2;
        const uint64_t committed = control_.trajectory_time_ns > UINT64_MAX - lead
            ? UINT64_MAX : control_.trajectory_time_ns + lead;
        if (replace) {
            if (!control_.trajectory_active || queue.empty() ||
                (!restart_held && plan.replace_after_time_ns < committed) ||
                plan.replace_after_time_ns > queue.back().point.time_from_start_ns)
                return RK_ERROR_INVALID_STATE;
            base_time = plan.replace_after_time_ns;
        } else if (!queue.empty()) {
            base_time = queue.back().point.time_from_start_ns;
        }
        double anchor_position[RK_MAX_TRAJECTORY_JOINTS]{};
        double anchor_velocity[RK_MAX_TRAJECTORY_JOINTS]{};
        double anchor_acceleration[RK_MAX_TRAJECTORY_JOINTS]{};
        double anchor_jerk[RK_MAX_TRAJECTORY_JOINTS]{};
        bool check_anchor_velocity = queue.empty();
        bool check_anchor_acceleration = queue.empty();
        if (queue.empty()) {
            // A drained path or completed stop holds its last commanded
            // setpoint. Endpoint samples are observations, not plan anchors.
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                if (    blueprint_.external_joint[joint]) {
                    anchor_position[joint] = state_.position[joint];
                    continue;
                }
                if (control_.active[joint] &&
                    control_.targets[joint].mode != RK_TARGET_POSITION &&
                    control_.targets[joint].mode != RK_TARGET_SERVO)
                    return RK_ERROR_INVALID_STATE;
                const double bound = blueprint_.following_error_bound[joint];
                if (bound > 0.0 &&
                    std::abs(state_.position[joint] - commanded_position_[joint]) > bound)
                    return RK_ERROR_FOLLOWING_ERROR;
                anchor_position[joint] = joint < RK_MAX_SERVO_JOINTS && control_.gears.relations[joint].active
                    ? control_.gear_additive_position[joint] : commanded_position_[joint];
            }
        } else {
            const RuntimeTrajectoryPoint *anchor = &queue.front();
            if (replace) {
                // The revision names the immutable queued source at the
                // anchor, which may be ahead of the playhead. Requiring the
                // currently selected chunk would make look-ahead boundaries
                // unreplaceable until the owner happened to enter them.
                // The time/range check below rejects a retired source even
                // when an earlier prefix with that id is still queued.
                anchor = nullptr;
                for (const auto &knot : queue) {
                    if (!knot.has_segment || knot.plan_id != plan.replace_after_plan_id)
                        continue;
                    const auto start = knot.point.time_from_start_ns;
                    const auto end = start + static_cast<uint64_t>(knot.segment.duration_ns);
                    if (start <= base_time && base_time <= end) {
                        anchor = &knot;
                        break;
                    }
                }
                if (anchor == nullptr) return RK_ERROR_INVALID_STATE;
            } else {
                for (std::size_t index = 0; index < queue.size(); ++index) {
                    if (queue[index].point.time_from_start_ns > base_time) break;
                    anchor = &queue[index];
                    if (!anchor->has_segment && index > 0)
                        anchor = &queue[index - 1];
                }
            }
            evaluate_knot(*anchor, base_time, anchor_position, anchor_velocity,
                anchor_acceleration, anchor_jerk);
            if(restart_held) {
                std::fill_n(anchor_velocity,blueprint_.joint_count,0);
                std::fill_n(anchor_acceleration,blueprint_.joint_count,0);
                std::fill_n(anchor_jerk,blueprint_.joint_count,0);
            }
            check_anchor_velocity = anchor->has_segment;
            check_anchor_acceleration = anchor->has_segment && anchor->segment.degree != 1;
            // A declared exact stop anchors the next plan in the held state,
            // as the device queue does. A sampled path's final chord can still
            // have nonzero slope; that slope is a continuation anchor only
            // when the preceding plan did not declare rest. Keep the ordinary
            // chord/C2 checks for chunks within a plan and replacements.
            // Raw segment batches also stop on exhaustion, but carry no
            // validated plan rest claim and retain their chord anchors.
            if (!replace && !restart_held && anchor->plan_id != 0 && anchor->ends_at_rest && anchor->has_segment &&
                base_time == static_cast<uint64_t>(anchor->segment.t0_ns + anchor->segment.duration_ns)) {
                std::fill_n(anchor_velocity, blueprint_.joint_count, 0.0);
                std::fill_n(anchor_acceleration, blueprint_.joint_count, 0.0);
                std::fill_n(anchor_jerk, blueprint_.joint_count, 0.0);
                check_anchor_velocity = true;
                check_anchor_acceleration = true;
            }
            if (replace && (!anchor->has_segment || anchor->segment.degree < 2))
                return RK_ERROR_INVALID_STATE;
        }
        // The assumption is checked against the actual anchor, and the
        // submitted polynomial must start at that same state. Degree-1 paths
        // may only promise chord velocity, never stored sample derivatives.
        constexpr double default_tolerance = 1e-6;
        const auto &first = plan.segments.segments[0];
        if (replace && first.degree < 2)
            return RK_ERROR_INVALID_STATE;
        for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
            // A process drive owns its joint independently of planned motion. Its observed
            // position can change while a program waits for a process input.
            if (blueprint_.external_joint[joint]) continue;
            const double position_tolerance = plan.position_tolerance[joint] > 0.0
                ? plan.position_tolerance[joint] : default_tolerance;
            const double velocity_tolerance = plan.velocity_tolerance[joint] > 0.0
                ? plan.velocity_tolerance[joint] : default_tolerance;
            const double requested_acceleration_tolerance = plan.acceleration_tolerance[joint] > 0.0
                ? plan.acceleration_tolerance[joint] : default_tolerance;
            // Independently lowered phases meet at a rounded nanosecond boundary. Their
            // extrapolated acceleration gap is bounded by half a tick times both jerks.
            // Keep the C2 check strict beyond that physical clock quantization, including
            // when a screw ratio magnifies a tiny carriage-coordinate rounding error.
            const double first_jerk = first.degree >= 3 ? 6.0 * first.coefficients[joint].value[3] : 0.0;
            const auto &joint_limits = blueprint_.joints[joint];
            const double acceleration_scale = (joint_limits.limit_flags & RK_LIMIT_ACCELERATION)
                ? joint_limits.max_acceleration : std::max(std::abs(anchor_acceleration[joint]),
                    std::abs(2.0 * first.coefficients[joint].value[2]));
            const double quantized_acceleration = std::min(
                0.5e-9 * (std::abs(anchor_jerk[joint]) + std::abs(first_jerk)),
                1e-6 * std::max(1.0, acceleration_scale));
            const double acceleration_tolerance = !queue.empty() &&
                (plan.flags & RK_PLAN_JERK_UNCHECKED) == 0
                ? std::min(requested_acceleration_tolerance, std::max(default_tolerance, quantized_acceleration))
                : requested_acceleration_tolerance;
            if (std::abs(plan.start_position[joint] - anchor_position[joint]) > position_tolerance ||
                (check_anchor_velocity &&
                    std::abs(plan.start_velocity[joint] - anchor_velocity[joint]) > velocity_tolerance) ||
                (check_anchor_acceleration &&
                    std::abs(plan.start_acceleration[joint] - anchor_acceleration[joint]) > acceleration_tolerance) ||
                std::abs(first.coefficients[joint].value[0] - plan.start_position[joint]) > position_tolerance ||
                (first.degree >= 2 &&
                    (std::abs(first.coefficients[joint].value[1] - plan.start_velocity[joint]) > velocity_tolerance ||
                     std::abs(2.0 * first.coefficients[joint].value[2] - plan.start_acceleration[joint]) > acceleration_tolerance)))
            {
                if(std::getenv("ROBOTKIT_TRACE_PLAN_ANCHOR"))
                    std::fprintf(stderr,"PLAN_ANCHOR joint=%u base=%llu flags=%u p=%.17g/%.17g v=%.17g/%.17g a=%.17g/%.17g first=%.17g,%.17g,%.17g tol=%.17g,%.17g,%.17g jerk=%.17g/%.17g\n",
                        joint,static_cast<unsigned long long>(base_time),plan.flags,
                        plan.start_position[joint],anchor_position[joint],plan.start_velocity[joint],anchor_velocity[joint],
                        plan.start_acceleration[joint],anchor_acceleration[joint],first.coefficients[joint].value[0],
                        first.coefficients[joint].value[1],2*first.coefficients[joint].value[2],
                        position_tolerance,velocity_tolerance,acceleration_tolerance,anchor_jerk[joint],first_jerk);
                return RK_ERROR_INVALID_STATE;
            }
        }
        const auto &terminal = plan.segments.segments.back();
        const auto plan_duration_ns = terminal.time_from_start_ns +
            static_cast<uint64_t>(terminal.duration_ns);
        for (const auto &event : plan.events)
            if (event.time_ns > plan_duration_ns)
                return RK_ERROR_INVALID_ARGUMENT;
        if (ends_at_rest && terminal.degree >= 2) {
            const mk_segment segment = native_segment(terminal, 0).native();
            mk_trajectory_state endpoint{};
            motionkit::evaluate_segment(segment,
                static_cast<double>(terminal.duration_ns) * 1e-9, endpoint);
            // A coupled joint moves its leaders' amount times the ratios, so its rest tolerance is theirs
            // scaled the same way (a screw turns 3142 rad for a metre, a belt pulley 157).
            double rest_scale[RK_MAX_JOINTS];
            std::fill_n(rest_scale, blueprint_.joint_count, 1.0);
            uint32_t followers[RK_MAX_JOINTS], follower_count = 0;
            if (internal::order_followers(blueprint_.couplings, blueprint_.coupling_count,
                    blueprint_.joint_count, nullptr, followers, follower_count))
                for (uint32_t index = 0; index < follower_count; ++index) {
                    double sum = 0.0;
                    for (uint32_t k = 0; k < blueprint_.coupling_count; ++k)
                        if (blueprint_.couplings[k].follower == followers[index])
                            sum += std::abs(blueprint_.couplings[k].ratio) *
                                rest_scale[blueprint_.couplings[k].leader];
                    rest_scale[followers[index]] = std::max(1.0, sum);
                }
            for (uint32_t joint = 0; joint < blueprint_.joint_count; ++joint) {
                const auto &limits = blueprint_.joints[joint];
                const double acceleration_scale = (limits.limit_flags & RK_LIMIT_ACCELERATION)
                    ? limits.max_acceleration : rest_scale[joint];
                const double terminal_jerk = endpoint.jerk[joint];
                const double quantized_acceleration = std::min(
                    0.5e-9 * std::abs(terminal_jerk),
                    1e-6 * std::max(1.0, acceleration_scale));
                // TOPP-RA can stop with nonzero endpoint acceleration. A
                // checked-jerk plan must also join the held state smoothly.
                if (std::abs(endpoint.velocity[joint]) > 1e-6 * rest_scale[joint] ||
                    ((plan.flags & RK_PLAN_JERK_UNCHECKED) == 0 &&
                     std::abs(endpoint.acceleration[joint]) >
                        std::max(1e-6 * rest_scale[joint], quantized_acceleration)))
                    return RK_ERROR_INVALID_ARGUMENT;
            }
        }
        // A replacement keeps the queue only up to its anchor, so it works on a copy.
        if(restart_held)base_time=0; // new source clock; the Held anchor above used the retired source clock
        std::deque<RuntimeTrajectoryPoint> replaced;
        if(restart_held)candidate_events.clear();
        else if (replace) {
            replaced = queue;
            while (!candidate_events.empty() && candidate_events.back().time_ns >= base_time)
                candidate_events.pop_back();
            while (!replaced.empty() && replaced.back().point.time_from_start_ns >= base_time)
                replaced.pop_back();
            if (!replaced.empty() && replaced.back().has_segment) {
                const auto end = replaced.back().point.time_from_start_ns +
                    static_cast<uint64_t>(replaced.back().segment.duration_ns);
                if (end > base_time)
                    replaced.back().segment.duration_ns = static_cast<int64_t>(
                        base_time - replaced.back().point.time_from_start_ns);
            }
        }
        const auto &kept = replace ? replaced : queue;
        for (const auto &event : plan.events) {
            if (event.time_ns > UINT64_MAX - base_time)
                return RK_ERROR_INVALID_ARGUMENT;
            QueuedEvent queued{};
            queued.time_ns = base_time + event.time_ns;
            queued.plan_id = plan.plan_id;
            queued.event = event;
            candidate_events.push_back(queued);
        }
        if (candidate_events.size() > RK_MAX_TRAJECTORY_QUEUE_POINTS)
            return RK_ERROR_QUEUE_FULL;
        // Local coefficients and internal seams were certified before the
        // owner lock. Only timestamps and the newly joined seam depend on it.
        for (auto &knot : added) {
            if (base_time > static_cast<uint64_t>(INT64_MAX) - knot.point.time_from_start_ns ||
                    (knot.has_segment && knot.segment.duration_ns >
                        INT64_MAX - static_cast<int64_t>(base_time) - knot.segment.t0_ns))
                return RK_ERROR_INVALID_ARGUMENT;
            knot.point.time_from_start_ns += base_time;
            if(knot.has_segment)knot.segment.t0_ns += static_cast<int64_t>(base_time);
            knot.chunk_base_time_ns=base_time;
            if(plan.path_clock.width_periods)knot.clock_primary_end_ns += base_time;
        }
        if (knots_after_append(kept, added) > RK_MAX_TRAJECTORY_QUEUE_POINTS)
            return RK_ERROR_QUEUE_FULL;
        const auto checked = restart_held
            ? validate_held_restart(added.front(),anchor_position,control_.requested_feed_scale,
                period_.count(),blueprint_,(plan.flags & RK_PLAN_HOMING)!=0)
            : validate_appended_path(kept, added, blueprint_,
                (plan.flags & RK_PLAN_HOMING) != 0, plan.position_tolerance, true);
        if (checked != RK_OK) return checked;
        if (endpoint_->executes_trajectory_queue()) {
            const auto owner_now = externally_driven_ ? last_owner_timestamp_ns_ : monotonic_now_ns();
            const auto submitted=restart_held
                ? endpoint_->submit_device_restart(pending_device_restart_->preparation,owner_now,blueprint_)
                : endpoint_->submit_prepared_device_plan(publication_preparation,base_time,owner_now,committed,blueprint_);
            if (submitted != RK_OK) return submitted;
        }
        const bool was_idle = !control_.trajectory_active || restart_held;
        if (replace) trajectory_.replace(std::move(replaced));
        trajectory_.append(std::move(added));
        control_.events = std::move(candidate_events);
        control_.trajectory_active = true;
        control_.idle_plan_rest = false;
        // A plan takes over every joint, as a trajectory chunk does: targets
        // set before it must not come back when it ends, or the robot would
        // return to where it stood before the plan.
        std::fill_n(control_.active, RK_MAX_JOINTS, false);
        std::fill_n(control_.reference_initialized, RK_MAX_JOINTS, false);
        std::fill_n(control_.velocity_expiry_ns, RK_MAX_JOINTS, uint64_t{0});
        std::fill_n(velocity_anchor_pending_, blueprint_.joint_count, false);
        // A chunk appended before the first cycle keeps that cycle at the
        // plan's start, so chunking never changes the motion's timing.
        if (was_idle) control_.plan_just_submitted = true;
        if(was_idle) {
            control_.path_clock_width_periods=plan.path_clock.width_periods;
            control_.path_clock=device?nullptr:std::move(prepared_clock);
            control_.path_clock_rest_hold=false;
            control_.path_clock_discard_at_rest=false;
            if(control_.path_clock)control_.path_clock->resetAtRest(control_.requested_feed_scale);
            control_.trajectory_time_remainder_ns=0;
            control_.trajectory_rate=device?0:control_.requested_feed_scale;
            control_.trajectory_history_valid=false;
            control_.resume_restore_pending=restart_held;
            if(restart_held) {
                control_.hold_requested=false;control_.resume_requested=false;
            }
        }
        if (was_idle) control_.trajectory_time_ns = 0;
        // Appending does not make a future source active. Its owner tick
        // selects the plan together with the corresponding tag/source cursor.
        if(was_idle)control_.active_plan_id=plan.plan_id;
        control_.diagnostic_code = 0;
        state_.trajectory_active = 1;
        state_.trajectory_queue_depth = queued_knot_count(trajectory_.knots());
        state_.trajectory_time_ns = control_.trajectory_time_ns;
        state_.trajectory_duration_ns = trajectory_.back().point.time_from_start_ns;
        state_.queue_end_time_ns = state_.trajectory_duration_ns;
        state_.committed_until_ns = restart_held?lead:committed;
        state_.active_plan_id = control_.active_plan_id;
        state_.session_state = RK_SESSION_EXECUTING;
        state_.mode = RK_ROBOT_MODE_TRACKING;
        state_.safety = RK_SAFETY_READY;
        last_command_sequence_ = plan.sequence;
        // Release the retired source/certificate buffers after owner/state/queue
        // locks unwind, rather than on the latency-sensitive owner path.
        retired_device_restart=std::move(pending_device_restart_);
        pending_device_restart_.reset();
        return RK_OK;
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }
}

} // namespace robotkit
