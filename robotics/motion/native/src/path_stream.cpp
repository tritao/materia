#include "path_toppra_internal.hpp"
#include "window_timing_stream.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <optional>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace motionkit::path_internal {

struct PathTimingStream {
    std::mutex access;
    // Resume clips only the timing domain. Production lowering and all later
    // retained stops still use the original immutable joint-distance curve.
    std::shared_ptr<const std::vector<mk_path_sample>> lowering_geometry;
    std::unique_ptr<AffineJerkTiming> lowering_physical;
    std::shared_ptr<const std::vector<mk_path_sample>> samples;
    std::vector<double> velocity, acceleration;
    std::unique_ptr<PreparedTimingPath> prepared;
    std::unique_ptr<AffineTiming> affine;
    std::shared_ptr<const FastTimingRevision> fast_revision;
    std::unique_ptr<motionkit::WindowTimingStream> queue;
    std::unique_ptr<PathProfileSlice> head_slice;
    std::shared_ptr<const motionkit::ClockProfileCursor> clock;
    double start_speed, end_speed;
    std::vector<double> lowering_tolerances;
    mk_limits position_limits{};
    uint32_t require_feasible_path;
    std::shared_ptr<const motionkit::PathTimeShaper> shaper;
    std::shared_ptr<const PathSourceEnvelope> source_envelope;
    std::optional<std::vector<double>> authored_caps;
    std::optional<motionkit::SCurveLimits> first_block_admission;
    std::vector<PathGeneratingInterval> retained_generating;
    std::optional<mk_trajectory_state> initial_state;
    int64_t initial_support_ns=0;
    std::shared_ptr<const std::vector<double>> admission_caps;
    // Only a true final Ruckig rest target rounded to the executor clock may
    // authorize its half-tick Taylor remainder when extending a shaping tail.
    bool clocked_final_rest=false;
    size_t shaping_stage_budget=0,shaping_impulse_count=0;
    uint32_t shaping_refinement_passes=0;
    size_t resume_stage_budget=WINDOW_NODES;
    double shaping_source_speed_bound=0;
    bool started=false;
    size_t capacity, head = 0, next = 0;
};
struct PathTimingPreview {
    std::optional<motionkit::WindowTimingStream::Preview> token;
    size_t window;
    std::shared_ptr<const motionkit::ClockProfileCursor> clock;
    std::shared_ptr<const FastTimingRevision> fast_revision;
    std::optional<AffineJerkCursor> jerk_cursor;
};
struct TimingStreamRegistry {
    std::unordered_map<uint32_t, std::shared_ptr<PathTimingStream>> timing_streams;
    std::unordered_map<uint32_t, std::shared_ptr<PathTimingPreview>> timing_previews;
};
TimingStreamRegistry& timing_stream_registry() {
    static auto* const instance = new TimingStreamRegistry();
    return *instance;
}
std::unordered_map<uint32_t, std::shared_ptr<PathTimingStream>>& timing_streams =
    timing_stream_registry().timing_streams;
std::unordered_map<uint32_t, std::shared_ptr<PathTimingPreview>>& timing_previews =
    timing_stream_registry().timing_previews;
uint32_t next_timing_stream = 1, next_timing_preview = 1;

} // namespace motionkit::path_internal

using namespace motionkit::path_internal;

extern "C" {

mk_result MK_CALL mk_path_timing_stream_create(mk_path_handle path,
        const mk_limits* requested,uint32_t method,
        const double* caps,uint32_t cap_count,double start_speed,double end_speed,
        const double* tolerances,uint32_t tolerance_count,uint32_t require_feasible,uint32_t capacity,
        const mk_path_clock_reserve* clock_reserve,
        mk_path_timing_stream_handle* out_stream) {
    if (!out_stream) return MK_ERROR_INVALID_ARGUMENT;
    out_stream->id = 0;
    if(!requested || requested->struct_size<sizeof(mk_limits))return MK_ERROR_INVALID_ARGUMENT;
    const auto joint_count=requested->joint_count;
    const auto* velocity=requested->max_velocity;const auto* acceleration=requested->max_acceleration;
    const auto* jerk=requested->max_jerk;
    if (joint_count==0 || joint_count>MK_MAX_JOINTS || method>MK_PATH_TIMING_AFFINE_JERK)
        return MK_ERROR_INVALID_ARGUMENT;
    for(uint32_t joint=0;joint<joint_count;++joint) {
        const auto claims=requested->derivative_claimed[joint];
        if((claims&3)!=3 || (method==MK_PATH_TIMING_AFFINE_JERK &&
            ((claims&4)==0 || !std::isfinite(jerk[joint]) || jerk[joint]<=0)))return MK_ERROR_INVALID_ARGUMENT;
    }
    if(clock_reserve) {
        if(method!=MK_PATH_TIMING_AFFINE_JERK)return MK_ERROR_UNSUPPORTED;
        const auto& physical=clock_reserve->physical;
        if(clock_reserve->struct_size<sizeof(mk_path_clock_reserve) ||
                physical.struct_size<sizeof(mk_limits) || physical.joint_count!=joint_count ||
                !std::isfinite(clock_reserve->first) || clock_reserve->first<0 ||
                !std::isfinite(clock_reserve->second) || clock_reserve->second<0 ||
                !std::isfinite(clock_reserve->margin) || clock_reserve->margin<0 ||
                clock_reserve->margin>=1-512*std::numeric_limits<double>::epsilon())return MK_ERROR_INVALID_ARGUMENT;
        for(uint32_t joint=0;joint<joint_count;++joint)
            if(((physical.derivative_claimed[joint]&1) &&
                    (!std::isfinite(physical.max_velocity[joint]) || physical.max_velocity[joint]<0)) ||
                    ((physical.derivative_claimed[joint]&2) &&
                    (!std::isfinite(physical.max_acceleration[joint]) || physical.max_acceleration[joint]<0)) ||
                    ((physical.derivative_claimed[joint]&4) &&
                    (!std::isfinite(physical.max_jerk[joint]) || physical.max_jerk[joint]<0)))
                return MK_ERROR_INVALID_ARGUMENT;
    }
    if(!tolerances || tolerance_count!=joint_count) return MK_ERROR_INVALID_ARGUMENT;
    for(uint32_t joint=0;joint<joint_count;++joint)
        if(!std::isfinite(tolerances[joint]) || tolerances[joint]<=0) return MK_ERROR_INVALID_ARGUMENT;
    if (!capacity || require_feasible > 1 ||
            !std::isfinite(start_speed * start_speed) || !std::isfinite(end_speed * end_speed) ||
            start_speed * start_speed > MAX_PATH_SQUARED_SPEED || end_speed * end_speed > MAX_PATH_SQUARED_SPEED)
        return MK_ERROR_INVALID_ARGUMENT;
    try {
        auto stream = std::make_shared<PathTimingStream>();
        {
            std::lock_guard lock(mutex);
            const auto found = paths.find(path.id);
            if (found == paths.end()) return MK_ERROR_INVALID_HANDLE;
            stream->samples = found->second;
        }
        if (!valid_timing_request(*stream->samples, velocity, acceleration, joint_count,
                caps, cap_count, start_speed, end_speed)) return MK_ERROR_INVALID_ARGUMENT;
        stream->velocity.assign(velocity, velocity + joint_count);
        stream->acceleration.assign(acceleration, acceleration + joint_count);
        stream->lowering_tolerances.assign(tolerances,tolerances+tolerance_count);
        stream->position_limits.struct_size=sizeof(mk_limits);stream->position_limits.joint_count=joint_count;
        stream->position_limits.executor_time_resolution_ns=requested->executor_time_resolution_ns;
        stream->position_limits.jerk_clock_step_window_ns=requested->jerk_clock_step_window_ns;
        std::copy_n(requested->acceleration_step_allocation,requested->joint_count,
            stream->position_limits.acceleration_step_allocation);
        for(uint32_t joint=0;joint<joint_count;++joint)if(requested->position_claimed[joint]) {
            const auto lo=requested->position_lower[joint],hi=requested->position_upper[joint];
            if(!std::isfinite(lo) || !std::isfinite(hi) || lo>hi)return MK_ERROR_INVALID_ARGUMENT;
            stream->position_limits.position_claimed[joint]=1;
            // Admit the true whole-path start once. Candidate subintervals and
            // later windows must never widen the bound around their own starts.
            double admitted_lower=0,admitted_upper=0;
            if(mk_limits_admit_start(requested,joint,stream->samples->front().position[joint],
                    requested->position_start_tolerance[joint],&admitted_lower,&admitted_upper)!=MK_OK)
                return MK_ERROR_INVALID_ARGUMENT;
            stream->position_limits.position_lower[joint]=admitted_lower;
            stream->position_limits.position_upper[joint]=admitted_upper;
        }
        if(method==MK_PATH_TIMING_AFFINE_JERK) {
            stream->affine=prepare_affine_jerk(*stream->samples,velocity,acceleration,jerk,caps,cap_count,
                start_speed,end_speed,stream->lowering_tolerances,clock_reserve);
            if(!stream->affine) return MK_ERROR_LIMIT;
            // Preserve the shared API's moving-final-state budget rule. A dry
            // bounded cursor counts only as far as the caller's queue permits;
            // no lowered future trajectories are retained.
            if(end_speed>0) {
                auto preview=stream->affine->jerk->cursor;
                uint32_t windows=0;
                while(!affine_finished(*stream->affine->jerk,preview)) {
                    affine_window_phases(*stream->affine->jerk,preview);
                    if(++windows>capacity) return MK_ERROR_LIMIT;
                }
            }
        } else stream->affine=prepare_stopped_affine(*stream->samples,velocity,acceleration,caps,cap_count,
            start_speed,end_speed,stream->lowering_tolerances,stream->position_limits);
        if (!stream->affine) {
            stream->prepared = std::make_unique<PreparedTimingPath>(*stream->samples, velocity, acceleration,
                joint_count, caps, cap_count, start_speed > 0 || end_speed > 0, false,
                nullptr, true);
            if (end_speed > 0 && stream->prepared->window_first.size() > capacity) return MK_ERROR_LIMIT;
            stream->queue = std::make_unique<motionkit::WindowTimingStream>(start_speed * start_speed,
                capacity, MAX_PATH_SQUARED_SPEED);
        }
        stream->capacity = capacity; stream->start_speed = start_speed; stream->end_speed = end_speed;
        stream->require_feasible_path = require_feasible;
        std::lock_guard lock(mutex);
        while (!next_timing_stream || timing_streams.count(next_timing_stream)) ++next_timing_stream;
        const uint32_t id = next_timing_stream++;
        timing_streams.emplace(id, std::move(stream));
        out_stream->id = id;
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (...) { return MK_ERROR_GENERATION; }
}
mk_result MK_CALL mk_path_timing_stream_set_shaper(mk_path_timing_stream_handle handle,
        const double* delays,const double* amplitudes,uint32_t impulse_count,uint32_t max_stage_count,uint32_t max_refinement_passes) {
    std::shared_ptr<PathTimingStream> stream;
    {std::lock_guard lock(mutex);const auto found=timing_streams.find(handle.id);
        if(found==timing_streams.end())return MK_ERROR_INVALID_HANDLE;
        stream=found->second;}
    std::lock_guard owner(stream->access);
    try {
        if(max_refinement_passes==0 || max_refinement_passes>64 || impulse_count==0 || impulse_count>MK_MAX_SHAPER_IMPULSES ||
                stream->started || stream->shaper || !stream->affine || !stream->affine->jerk ||
                stream->start_speed!=0 || stream->end_speed!=0 ||
                max_stage_count>WINDOW_NODES || max_stage_count<2*(impulse_count+1))return MK_ERROR_INVALID_ARGUMENT;
        const auto& junctions=stream->affine->jerk->junctions;
        for(size_t i=1;i+1<junctions.size();++i)if(junctions[i]==0)return MK_ERROR_INVALID_ARGUMENT;
        auto candidate=std::make_shared<const motionkit::PathTimeShaper>(
            path_shaper(delays,amplitudes,impulse_count,stream->samples->front().s));
        if(candidate->tailNs()>=AFFINE_WINDOW_NS)return MK_ERROR_INVALID_ARGUMENT;
        auto& original=*stream->affine->jerk;
        // A declared scalar envelope is checked on the actual clock stages
        // before convolution. Its clock allowance is not a physical cap waiver.
        long double velocity=0,acceleration=0;
        for(const auto& controls:original.profile_controls) {
            velocity=std::max(velocity,controls.velocity);
            acceleration=std::max(acceleration,controls.acceleration);
        }
        const double source_bound=std::nextafter(static_cast<double>(velocity+1e-9L*acceleration),
            std::numeric_limits<double>::infinity());
        if(!std::isfinite(source_bound) || source_bound<=0)return MK_ERROR_LIMIT;
        auto anticipated=prepare_joint_shaping(*stream->samples,original,stream->lowering_tolerances,*candidate,
            max_stage_count,impulse_count,source_bound,max_refinement_passes);
        stream->affine=std::move(anticipated);
        stream->shaping_source_speed_bound=source_bound;
        stream->shaper=std::move(candidate);stream->shaping_stage_budget=max_stage_count;
        stream->shaping_impulse_count=impulse_count;
        stream->shaping_refinement_passes=max_refinement_passes;
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::invalid_argument&) {return MK_ERROR_INVALID_ARGUMENT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}
mk_result MK_CALL mk_path_resume_stream(mk_path_handle path,mk_time_law_handle stopped_law,
        double feed_ratio,uint32_t max_path_spans,uint32_t capacity,
        uint32_t max_stage_count,uint32_t max_refinement_passes,mk_path_timing_stream_handle* out_stream) {
    if(!out_stream)return MK_ERROR_INVALID_ARGUMENT;
    out_stream->id=0;
    if(!std::isfinite(feed_ratio) || feed_ratio<=0 || !max_path_spans || !capacity ||
            max_stage_count<2 || max_stage_count>WINDOW_NODES ||
            !max_refinement_passes || max_refinement_passes>64)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<const PathSourceContext> source;
        std::shared_ptr<const std::vector<mk_path_sample>> geometry;
        {
            std::lock_guard lock(mutex);
            auto p=paths.find(path.id);auto l=laws.find(stopped_law.id);
            if(p==paths.end() || l==laws.end())return MK_ERROR_INVALID_HANDLE;
            geometry=p->second;source=l->second->source;
        }
        if(!source || !source->envelope)return MK_ERROR_UNSUPPORTED;
        if(geometry!=source->envelope->geometry || !source->clocked_final_rest || source->raw.empty())
            return MK_ERROR_INVALID_ARGUMENT;
        const auto& envelope=*source->envelope;
        const double start=end_s(source->raw.back());
        if(start<geometry->front().s || start>=geometry->back().s)return MK_ERROR_LIMIT;
        auto right=std::upper_bound(geometry->begin(),geometry->end(),start,
            [](double s,const mk_path_sample& point){return s<point.s;});
        const size_t first=static_cast<size_t>(right-geometry->begin()-1);
        if(geometry->size()-1-first>max_path_spans)return MK_ERROR_LIMIT;
        auto domain=std::make_shared<std::vector<mk_path_sample>>(geometry->begin()+first,geometry->end());
        if(start!=domain->front().s) {
            auto& begin=domain->front();
            for(uint32_t joint=0;joint<begin.joint_count;++joint) {
                const auto value=path_state((*geometry)[first],(*geometry)[first+1],joint,start);
                begin.position[joint]=value.position;begin.first[joint]=value.first;
                begin.second[joint]=begin.second_before[joint]=value.second;
            }
            begin.s=start;
        }
        std::vector<double> caps=envelope.caps;
        for(auto& cap:caps) {
            cap*=feed_ratio;if(!std::isfinite(cap))return MK_ERROR_INVALID_ARGUMENT;
        }
        std::vector<double> domain_caps;
        if(!caps.empty())domain_caps.assign(caps.begin()+first,caps.end());
        auto stream=std::make_shared<PathTimingStream>();
        stream->samples=std::move(domain);stream->lowering_geometry=geometry;
        stream->velocity=envelope.velocity;stream->acceleration=envelope.acceleration;
        stream->lowering_tolerances=envelope.tolerances;stream->position_limits=envelope.position_limits;
        stream->affine=prepare_affine_jerk(*stream->samples,envelope.velocity.data(),envelope.acceleration.data(),
            envelope.jerk.data(),domain_caps.data(),domain_caps.size(),0,0,envelope.tolerances,nullptr);
        if(!stream->affine)return MK_ERROR_LIMIT;
        stream->lowering_physical=std::make_unique<AffineJerkTiming>();
        auto& physical=*stream->lowering_physical;
        physical.velocity=envelope.velocity;physical.acceleration=envelope.acceleration;
        physical.jerk=envelope.jerk;physical.caps=std::move(caps);
        stream->capacity=capacity;stream->resume_stage_budget=max_stage_count;
        stream->start_speed=stream->end_speed=0;stream->require_feasible_path=1;
        NativeResultOwner<mk_path_timing_stream_handle,mk_path_timing_stream_destroy> result;
        {
            std::lock_guard lock(mutex);
            while(!next_timing_stream || timing_streams.count(next_timing_stream))++next_timing_stream;
            result.value.id=next_timing_stream++;
            timing_streams.emplace(result.value.id,std::move(stream));
        }
        if(source->shaper) {
            std::vector<double> delays,amplitudes;
            for(const auto& impulse:source->shaper->impulses()) {
                delays.push_back(impulse.delay_ns*1e-9);amplitudes.push_back(impulse.amplitude);
            }
            const auto status=mk_path_timing_stream_set_shaper(result.value,delays.data(),amplitudes.data(),
                delays.size(),max_stage_count,max_refinement_passes);
            if(status!=MK_OK)return status;
        }
        *out_stream=result.release();return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::overflow_error&) {return MK_ERROR_LIMIT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}

/** A moving feed revision starts with a position-target scalar solve on the
 * first look-ahead block. Its target is an acceleration-zero junction with a
 * rest-feasible remainder. A lower requested feed is a target for this solve,
 * never a clamp on the certified current state. All emitted output still uses
 * the original physical rows and ordinary polynomial certification.
 */
static mk_result prepare_path_retime_stream(mk_path_handle path,mk_time_law_handle law,
        int64_t anchor_ns,double feed_ratio,uint32_t max_path_spans,uint32_t capacity,
        uint32_t max_stage_count,mk_path_timing_stream_handle* out_stream,
        long double planning_jerk_scale,long double* required_jerk_scale) {
    *required_jerk_scale=1;
    if(!out_stream)return MK_ERROR_INVALID_ARGUMENT;
    out_stream->id=0;
    if(anchor_ns<0 || !std::isfinite(feed_ratio) || feed_ratio<=0 || !max_path_spans || !capacity ||
            max_stage_count<2 || max_stage_count>WINDOW_NODES)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<const PathSourceContext> source;
        std::shared_ptr<const std::vector<mk_path_sample>> geometry;
        {
            std::lock_guard lock(mutex);
            auto p=paths.find(path.id);auto l=laws.find(law.id);
            if(p==paths.end() || l==laws.end())return MK_ERROR_INVALID_HANDLE;
            if(anchor_ns>=l->second->stages.back().start_ns+l->second->stages.back().duration_ns)
                return MK_ERROR_INVALID_ARGUMENT;
            geometry=p->second;source=l->second->source;
        }
        if(!source || !source->envelope || !source->execution)return MK_ERROR_UNSUPPORTED;
        mk_trajectory_state initial{};initial.struct_size=sizeof(initial);
        if(mk_trajectory_evaluate(source->execution->value,anchor_ns,&initial)!=MK_OK)return MK_ERROR_INVALID_ARGUMENT;
        const auto& envelope=*source->envelope;
        if(geometry!=envelope.geometry || anchor_ns>INT64_MAX-source->output_epoch)
            return MK_ERROR_INVALID_ARGUMENT;
        bool globally_affine=true;
        if(source->shaper) {
            // Constant joint-distance rows commute with scalar convolution,
            // so certified raw physical bounds also cover the complete shaped
            // continuation. Nonlinear transport needs its own future proof;
            // never let a later window discover an unproved stopping tail.
            for(size_t span=0;span+1<geometry->size();++span)
                for(uint32_t joint=0;joint<geometry->front().joint_count;++joint) {
                    Small row{};
                    if((*geometry)[span].first[joint]!=geometry->front().first[joint] ||
                            !affine_span((*geometry)[span],(*geometry)[span+1],joint,row,envelope.tolerances[joint]))
                        globally_affine=false;
                }
        }
        const int64_t anchor=source->output_epoch+anchor_ns;
        const auto raw_end=source->raw.back().start_ns+source->raw.back().duration_ns;
        if(anchor>=raw_end)return MK_ERROR_LIMIT;
        auto at=std::upper_bound(source->raw.begin(),source->raw.end(),anchor,
            [](int64_t time,const mk_time_stage& stage){return time<stage.start_ns;});
        if(at==source->raw.begin())return MK_ERROR_INVALID_ARGUMENT;
        const auto& state=*std::prev(at);
        const double start=stage_s(state,anchor),speed=stage_speed(state,anchor),
            acceleration=stage_acceleration(state,anchor);
        if(start<geometry->front().s || start>=geometry->back().s)return MK_ERROR_LIMIT;
        auto right=std::upper_bound(geometry->begin(),geometry->end(),start,
            [](double s,const mk_path_sample& point){return s<point.s;});
        const size_t first=right-geometry->begin()-1;
        if(geometry->size()-1-first>max_path_spans)return MK_ERROR_LIMIT;
        auto domain=std::make_shared<std::vector<mk_path_sample>>(geometry->begin()+first,geometry->end());
        if(start!=domain->front().s) {
            auto& begin=domain->front();
            for(uint32_t joint=0;joint<begin.joint_count;++joint) {
                const auto value=path_state((*geometry)[first],(*geometry)[first+1],joint,start);
                begin.position[joint]=value.position;begin.first[joint]=value.first;
                begin.second[joint]=begin.second_before[joint]=value.second;
            }
            begin.s=start;
        }
        std::vector<double> caps=envelope.caps;
        for(auto& cap:caps){cap*=feed_ratio;if(!std::isfinite(cap))return MK_ERROR_INVALID_ARGUMENT;}
        std::vector<double> local_caps;
        if(!caps.empty())local_caps.assign(caps.begin()+first,caps.end());
        std::optional<double> transported_speed_bound;
        if(source->shaper && !caps.empty()) {
            // Every contributing source position is within V * support-width
            // of their positive-weight mean. Expand output slow regions by
            // that proven distance before planning raw input; filtering must
            // not smear a velocity-cap crossing into the next piece.
            long double physical_v=std::numeric_limits<long double>::infinity(),physical_a=physical_v,physical_j=physical_v;
            if(globally_affine) {
            for(uint32_t joint=0;joint<geometry->front().joint_count;++joint) {
                const long double row=std::abs(geometry->front().first[joint]);
                if(row>0) {
                    physical_v=std::min(physical_v,envelope.velocity[joint]/row);
                    physical_a=std::min(physical_a,envelope.acceleration[joint]/row);
                    physical_j=std::min(physical_j,envelope.jerk[joint]/row);
                }
            }
            } else {
                // A finite global transport distance is a speed bound, not
                // a whole-path machine cap. Local rows still plan each piece.
                auto seed=prepare_affine_jerk(*domain,envelope.velocity.data(),envelope.acceleration.data(),
                    envelope.jerk.data(),local_caps.data(),local_caps.size(),0,0,envelope.tolerances,nullptr);
                if(!seed)return MK_ERROR_LIMIT;
                physical_v=physical_a=physical_j=0;
                auto include=[&](const motionkit::SCurveLimits& control) {
                    physical_v=std::max(physical_v,control.velocity);
                    physical_a=std::max(physical_a,control.acceleration);
                    physical_j=std::max(physical_j,control.jerk);
                };
                for(const auto& control:seed->jerk->profile_controls)include(control);
                for(const auto& control:envelope.controls)include(control);
                for(const auto& control:envelope.admission_controls)include(control);
                if(source->replacement_controls)include(*source->replacement_controls);
                for(const auto& stage:source->raw)
                    physical_v=std::max(physical_v,static_cast<long double>(raw_stage_peak_speed(stage)));
            }
            if(!std::isfinite(physical_v) || !std::isfinite(physical_a) || !std::isfinite(physical_j))
                return MK_ERROR_UNSUPPORTED;
            long double requested=0;bool unlimited=false;
            const auto& previous_caps=source->admission_caps?*source->admission_caps:envelope.caps;
            for(const auto* values:std::array<const std::vector<double>*,2>{&caps,&previous_caps})for(double cap:*values) {
                if(cap==0)unlimited=true;else requested=std::max(requested,static_cast<long double>(cap));
            }
            const long double source_bound=(unlimited?physical_v:std::min(physical_v,requested))+1e-9L*physical_a;
            transported_speed_bound=std::nextafter(static_cast<double>(source_bound),std::numeric_limits<double>::infinity());
            const auto spread=source->shaper->tailNs()-source->shaper->firstDelayNs();
            const double halo=std::nextafter(static_cast<double>(source_bound*spread*1e-9L),
                std::numeric_limits<double>::infinity());
            if(!std::isfinite(halo))return MK_ERROR_LIMIT;
            std::vector<double> knots,begin,end;
            std::vector<motionkit::SCurveLimits> boxes;
            for(const auto& point:*geometry)knots.push_back(point.s);
            for(size_t span=0;span<caps.size();++span) {
                boxes.push_back({caps[span]>0?std::min(physical_v,static_cast<long double>(caps[span])):physical_v,
                    physical_a,physical_j});
                begin.push_back(knots[span]-halo);end.push_back(knots[span+1]+halo);
            }
            const auto grid=motionkit::shapingEnvelopeGrid(knots,boxes,begin,end);
            auto refined=std::make_shared<std::vector<mk_path_sample>>();
            auto add=[&](double distance) {
                auto at=std::lower_bound(geometry->begin(),geometry->end(),distance,
                    [](const mk_path_sample& point,double s){return point.s<s;});
                if(at!=geometry->end() && at->s==distance) {refined->push_back(*at);return;}
                if(at==geometry->begin() || at==geometry->end())throw std::logic_error("Retiming cap grid leaves geometry");
                const auto& original=*std::prev(at);auto point=original;point.s=distance;
                // Preserve exact straight rows directly. Curved timing-only
                // knots sample the original jets; execution lowers the original
                // immutable geometry and certifies every resulting polynomial.
                for(uint32_t joint=0;joint<point.joint_count;++joint) {
                    Small row{};
                    if(affine_span(original,*at,joint,row,envelope.tolerances[joint])) {
                        point.position[joint]=original.position[joint]+original.first[joint]*(distance-original.s);
                        point.second[joint]=point.second_before[joint]=0;
                    } else {
                        const auto value=path_state(original,*at,joint,distance);
                        point.position[joint]=value.position;point.first[joint]=value.first;
                        point.second[joint]=point.second_before[joint]=value.second;
                    }
                }
                refined->push_back(point);
            };
            add(start);
            for(double knot:grid.knots)if(knot>start)add(knot);
            if(refined->size()-1>max_path_spans)return MK_ERROR_LIMIT;
            local_caps.clear();
            for(size_t span=0;span+1<refined->size();++span) {
                auto at=std::upper_bound(grid.knots.begin(),grid.knots.end(),(*refined)[span].s);
                local_caps.push_back(grid.bounds[at-grid.knots.begin()-1].velocity);
            }
            domain=std::move(refined);
        }
        auto boundary=std::upper_bound(envelope.boundaries.begin(),envelope.boundaries.end(),
            static_cast<long double>(start));
        size_t block=boundary==envelope.boundaries.begin()?0:boundary-envelope.boundaries.begin()-1;
        block=std::min(block,envelope.controls.size()-1);
        const auto old=source->replacement_controls?*source->replacement_controls:
            envelope.admission_controls.empty()?envelope.controls[block]:envelope.admission_controls[block];
        // Look-ahead computes future zero-acceleration junctions, not the
        // moving splice. Its provisional entry is rest: treating the actual
        // speed as an acceleration-zero entry can reject a certified source
        // already braking for a downstream cap. Ruckig below replaces the
        // first block from the actual (s,v,a); scalar and geometry certificates
        // still prove that entire transition before any publication is exposed.
        auto stream=std::make_shared<PathTimingStream>();
        stream->samples=std::move(domain);stream->lowering_geometry=geometry;stream->initial_state=initial;
        stream->velocity=envelope.velocity;stream->acceleration=envelope.acceleration;
        stream->lowering_tolerances=envelope.tolerances;stream->position_limits=envelope.position_limits;
        stream->affine=prepare_affine_jerk(*stream->samples,envelope.velocity.data(),envelope.acceleration.data(),
            envelope.jerk.data(),local_caps.data(),local_caps.size(),0,0,envelope.tolerances,nullptr);
        if(!stream->affine)return MK_ERROR_LIMIT;
        std::optional<double> joint_shaping_speed_bound;
        if(source->shaper && !globally_affine) {
            // Scalar convolution does not commute with curved joint geometry.
            // Replan the new future with the same joint-aware transport owner
            // as a nominal shaped stream, before installing its moving splice.
            if(!source->shaping_refinement_passes)return MK_ERROR_INVALID_ARGUMENT;
            long double speed_bound=speed,acceleration_bound=std::abs(acceleration);
            auto include=[&](const motionkit::SCurveLimits& control) {
                speed_bound=std::max(speed_bound,control.velocity);
                acceleration_bound=std::max(acceleration_bound,control.acceleration);
            };
            for(const auto& control:stream->affine->jerk->profile_controls)include(control);
            for(const auto& control:envelope.controls)include(control);
            for(const auto& control:envelope.admission_controls)include(control);
            if(source->replacement_controls)include(*source->replacement_controls);
            for(const auto& stage:source->raw)speed_bound=std::max(speed_bound,
                static_cast<long double>(raw_stage_peak_speed(stage)));
            const double bound=std::nextafter(static_cast<double>(speed_bound+1e-9L*acceleration_bound),
                std::numeric_limits<double>::infinity());
            if(!std::isfinite(bound) || bound<=0)return MK_ERROR_LIMIT;
            // The rest-to-rest future template has a new distance origin;
            // execution below keeps the original shaper and actual old halo.
            const motionkit::PathTimeShaper future_shaper(source->shaper->impulses(),stream->samples->front().s);
            auto anticipated=prepare_joint_shaping(*stream->samples,*stream->affine->jerk,
                stream->lowering_tolerances,future_shaper,max_stage_count,source->shaper->impulses().size(),
                bound,source->shaping_refinement_passes);
            stream->affine=std::move(anticipated);joint_shaping_speed_bound=bound;
        }
        auto& prepared=*stream->affine->jerk;
        motionkit::SCurveLimits admission=old;
        mk_state_to_state_request request{};request.struct_size=sizeof(request);request.joint_count=1;
        request.control_mode=MK_CONTROL_POSITION;request.synchronization=MK_SYNCHRONIZATION_TIME;
        request.current_position[0]=start;request.current_velocity[0]=speed;request.current_acceleration[0]=acceleration;
        std::vector<mk_time_stage> prefix;
        bool retained_prefix=false;
        size_t bridge_blocks=0,trials=0;
        long double bridge_distance=0,velocity=std::numeric_limits<long double>::infinity(),acceleration_limit=velocity;
        // Joint-aware transport introduces timing knots, not mandatory stops.
        // The actual moving state may need more than the first short block to
        // reach an acceleration-zero junction. Search bounded forward bridges
        // without reversing s or changing the downstream certified junctions.
        for(size_t end=1;end<=prepared.blocks.size() && trials<32;++end) {
            const auto& controls=prepared.profile_controls[end-1];
            bridge_distance+=prepared.blocks[end-1].distance;
            velocity=std::min(velocity,controls.velocity);
            acceleration_limit=std::min(acceleration_limit,controls.acceleration);
            admission.velocity=std::max(admission.velocity,controls.velocity);
            admission.acceleration=std::max(admission.acceleration,controls.acceleration);
            admission.jerk=std::max(admission.jerk,controls.jerk);
            const auto target=prepared.junctions[end];
            // Even unlimited jerk cannot beat this acceleration-only lower
            // bound. Skip impossible near knots before invoking Ruckig.
            if(bridge_distance<std::abs(static_cast<long double>(speed)*speed-target*target)/
                    (2*admission.acceleration))continue;
            ++trials;prefix.clear();
            request.target_position[0]=static_cast<double>(start+bridge_distance);
            request.target_velocity[0]=target;request.target_acceleration[0]=0;
            request.max_velocity[0]=std::max(velocity,target);
            request.max_acceleration[0]=acceleration_limit;
            request.max_jerk[0]=admission.jerk*planning_jerk_scale;
            retained_prefix=planning_jerk_scale==1 && retained_feed_prefix(*source,anchor,
                request.target_position[0],request.target_velocity[0],admission,caps,max_stage_count,prefix);
            if(!retained_prefix) {
                const auto status=make_scalar_speed_transition(request,prefix,&admission);
                if(status!=MK_OK) {
                    if(status!=MK_ERROR_LIMIT && status!=MK_ERROR_GENERATION)return status;
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_AFFINE_MOVING_BRIDGE blocks=%zu status=%d\n",end,status);
                    continue;
                }
            }
            bridge_blocks=end;break;
        }
        if(!bridge_blocks || prefix.size()>max_stage_count)return MK_ERROR_LIMIT;
        if(retained_prefix)stream->retained_generating=retained_generating_intervals(*source,start,
            static_cast<long double>(start)+bridge_distance,max_stage_count);
        if(bridge_blocks>1) {
            prepared.blocks.erase(prepared.blocks.begin()+1,prepared.blocks.begin()+bridge_blocks);
            prepared.profile_controls.erase(prepared.profile_controls.begin()+1,
                prepared.profile_controls.begin()+bridge_blocks);
            prepared.junctions.erase(prepared.junctions.begin()+1,prepared.junctions.begin()+bridge_blocks);
        }
        prepared.blocks.front()={bridge_distance,admission};
        if(stream->retained_generating.size()+prepared.blocks.size()-1>max_stage_count)return MK_ERROR_LIMIT;
        if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
            "PROCESS_AFFINE_MOVING_BRIDGE blocks=%zu trials=%zu distance=%.17Lg\n",bridge_blocks,trials,bridge_distance);
        const auto duration=prefix.back().start_ns+prefix.back().duration_ns;
        if(duration>INT64_MAX-anchor)return MK_ERROR_LIMIT;
        // The interpolation residual belongs to this replacement splice,
        // never to unrelated later blocks in a larger emitted window. Share
        // the exact support ceiling between preflight and publication.
        stream->initial_support_ns=duration;
        auto& cursor=prepared.cursor;
        cursor.emitted_ns=anchor;cursor.next_block=1;
        cursor.clock=motionkit::SCurveClockCursor::atBoundary(anchor+duration,
            prepared.blocks.front().distance,prepared.junctions[1]);
        for(const auto& stage:prefix)cursor.active.push_back({anchor+stage.start_ns,stage.duration_ns,
            stage.jerk,{stage.start_s-start,stage.speed,stage.acceleration}});
        prepared.junctions.front()=speed;
        // Retain the actual generating request, including any splice reserve.
        // Later holds use at least this jerk; admission stays separately physical.
        prepared.profile_controls.front()={request.max_velocity[0],request.max_acceleration[0],request.max_jerk[0]};
        stream->first_block_admission=admission;
        stream->clocked_final_rest=prepared.blocks.size()==1;
        stream->lowering_physical=std::make_unique<AffineJerkTiming>();
        auto& physical=*stream->lowering_physical;
        physical.velocity=envelope.velocity;physical.acceleration=envelope.acceleration;physical.jerk=envelope.jerk;
        // A lowered feed cannot hold instantaneously at the old state. Retain
        // the old admitted feed ceiling only for certification of the initial
        // transition. The new suffix junction/profile caps remain explicit.
        physical.caps=caps;
        const auto& old_caps=source->admission_caps?*source->admission_caps:envelope.caps;
        for(size_t i=0;i<caps.size();++i)physical.caps[i]=std::max(caps[i],old_caps[i]);
        stream->authored_caps=caps;
        stream->admission_caps=std::make_shared<const std::vector<double>>(physical.caps);
        // Prove the entire custom block before any moving publication can be
        // admitted. Later blocks retain the ordinary affine jerk envelope/look-ahead
        // proof. The temporary candidate is discarded; execution still uses
        // normal bounded windows, lowering and device compilation.
        if(!source->shaper || globally_affine) {
            if(!affine_feed_caps(*geometry,physical.caps,prefix,nullptr))return MK_ERROR_LIMIT;
            auto first_proof=lower_affine_time_stages(*geometry,physical,prefix,
                envelope.tolerances,envelope.position_limits,source->shaper?nullptr:&initial,0,required_jerk_scale);
            if(!first_proof)return MK_ERROR_LIMIT;
            uint32_t proof_segments=0;
            if(mk_trajectory_segment_count(first_proof->trajectory.value,&proof_segments)!=MK_OK ||
                    proof_segments>max_stage_count)return MK_ERROR_LIMIT;
        }
        stream->capacity=capacity;stream->resume_stage_budget=max_stage_count;
        stream->start_speed=speed;stream->end_speed=0;stream->require_feasible_path=1;
        if(source->shaper) {
            stream->shaper=source->shaper;stream->shaping_stage_budget=max_stage_count;
            stream->shaping_impulse_count=source->shaper->impulses().size();
            stream->shaping_refinement_passes=source->shaping_refinement_passes;
            long double bound=admission.velocity,peak_a=admission.acceleration;
            for(const auto& limits:prepared.profile_controls) {
                bound=std::max(bound,limits.velocity);peak_a=std::max(peak_a,limits.acceleration);
            }
            stream->shaping_source_speed_bound=std::nextafter(static_cast<double>(bound+1e-9L*peak_a),
                std::numeric_limits<double>::infinity());
            if(transported_speed_bound)stream->shaping_source_speed_bound=std::max(
                stream->shaping_source_speed_bound,*transported_speed_bound);
            if(joint_shaping_speed_bound)stream->shaping_source_speed_bound=std::max(
                stream->shaping_source_speed_bound,*joint_shaping_speed_bound);
            const auto begin=std::max<int64_t>(0,anchor-source->shaper->tailNs());
            if(source->raw.front().start_ns>begin)return MK_ERROR_LIMIT;
            for(auto stage:source->raw) {
                if(stage.start_ns>=anchor)break;
                if(stage.start_ns+stage.duration_ns<=begin)continue;
                stage.duration_ns=std::min(stage.duration_ns,anchor-stage.start_ns);
                cursor.shaping_history.push_back(stage);
            }
            if(!globally_affine) {
                // Filtering does not commute with nonlinear joint geometry.
                // Prove the complete filtered future, including the original
                // history and final rest tail, before exposing any publication.
                // Group by phase budget rather than seconds so a long cruise
                // never creates a duration-dependent preflight loop.
                auto proof=cursor;
                while(!affine_finished(prepared,proof)) {
                    const auto* owned_initial=proof.first_stage==0?&initial:nullptr;
                    auto window=affine_shaped_window(prepared,proof,stream->samples->front().s,*stream->shaper,
                        max_stage_count,stream->shaping_impulse_count,stream->clocked_final_rest,
                        INT64_MAX-proof.emitted_ns);
                    if(!shaping_speed_fits(window.context,stream->shaping_source_speed_bound,nullptr) ||
                            !affine_feed_caps(*geometry,physical.caps,window.stages,nullptr))return MK_ERROR_LIMIT;
                    auto candidate=lower_affine_time_stages(*geometry,physical,std::move(window.stages),
                        envelope.tolerances,envelope.position_limits,owned_initial,stream->initial_support_ns,required_jerk_scale);
                    if(!candidate)return MK_ERROR_LIMIT;
                    uint32_t segments=0;
                    if(mk_trajectory_segment_count(candidate->trajectory.value,&segments)!=MK_OK ||
                            segments>max_stage_count)return MK_ERROR_LIMIT;
                }
            }
        }
        {
            std::lock_guard lock(mutex);
            while(!next_timing_stream || timing_streams.count(next_timing_stream))++next_timing_stream;
            out_stream->id=next_timing_stream++;timing_streams.emplace(out_stream->id,std::move(stream));
        }
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::overflow_error&) {return MK_ERROR_LIMIT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}

mk_result MK_CALL mk_path_retime_stream(mk_path_handle path,mk_time_law_handle law,
        int64_t anchor_ns,double feed_ratio,uint32_t max_path_spans,uint32_t capacity,
        uint32_t max_stage_count,mk_path_timing_stream_handle* out_stream) {
    long double scale=1;
    for(unsigned attempt=0;attempt<3;++attempt) {
        long double required=1;
        const auto status=prepare_path_retime_stream(path,law,anchor_ns,feed_ratio,max_path_spans,capacity,
            max_stage_count,out_stream,scale,&required);
        if(status!=MK_ERROR_LIMIT || !(required>0 && required<scale))return status;
        scale=std::nextafter(required,0.L);
        if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
            "PROCESS_AFFINE_MOVING_JERK_RESERVE attempt=%u scale=%.17Lg\n",attempt+1,scale);
    }
    return MK_ERROR_LIMIT;
}

void MK_CALL mk_path_timing_stream_destroy(mk_path_timing_stream_handle handle) {
    std::shared_ptr<PathTimingStream> removed;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_streams.find(handle.id);
        if (found == timing_streams.end()) return;
        removed = std::move(found->second); timing_streams.erase(found);
    }
}
void MK_CALL mk_path_timing_preview_destroy(mk_path_timing_preview_handle handle) {
    std::shared_ptr<PathTimingPreview> removed;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_previews.find(handle.id);
        if (found == timing_previews.end()) return;
        removed = std::move(found->second); timing_previews.erase(found);
    }
}
mk_result MK_CALL mk_path_timing_stream_step(mk_path_timing_stream_handle handle,
        mk_path_timing_stream_progress* out_progress, mk_path_timing_preview_handle* out_preview,
        mk_timing_report* out_report, mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory) {
    if (out_progress) { *out_progress = {}; out_progress->struct_size = sizeof(*out_progress); }
    if (out_preview) out_preview->id = 0;
    if (out_law) out_law->id = 0;
    if (out_trajectory) out_trajectory->id = 0;
    if (out_report) { *out_report = {}; out_report->struct_size = sizeof(*out_report); out_report->joint = UINT32_MAX; out_report->sustainable_scale = 1; }
    if (!out_progress || !out_preview || !out_law || !out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    std::shared_ptr<PathTimingStream> stream;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_streams.find(handle.id);
        if (found == timing_streams.end()) return MK_ERROR_INVALID_HANDLE;
        stream = found->second;
    }
    std::lock_guard owner(stream->access);
    stream->started=true;
    stream->fast_revision.reset();
    try {
        mk_path_timing_stream_progress progress{};
        progress.struct_size = sizeof(progress);
        progress.window_index = static_cast<uint32_t>(stream->head);
        if(stream->affine && stream->affine->jerk) {
            PathProfilePhase affineProfile("affine_window_clock");
            auto& prepared=*stream->affine->jerk;
            if(affine_finished(prepared,prepared.cursor)) {
                progress.state=MK_TIMING_STREAM_DONE;progress.total_windows=stream->head;
                *out_progress=progress;return MK_OK;
            }
            if(!stream->source_envelope) {
                auto frozen=std::make_shared<PathSourceEnvelope>();
                frozen->blocks=prepared.blocks;frozen->controls=prepared.profile_controls;
                if(stream->first_block_admission) {
                    frozen->admission_controls=frozen->controls;
                    frozen->admission_controls.front()=*stream->first_block_admission;
                }
                frozen->velocity=prepared.velocity;frozen->acceleration=prepared.acceleration;
                frozen->jerk=prepared.jerk;
                frozen->caps=stream->authored_caps?*stream->authored_caps:
                    stream->lowering_physical?stream->lowering_physical->caps:prepared.caps;
                frozen->origin=stream->samples->front().s;
                frozen->geometry=stream->lowering_geometry?stream->lowering_geometry:stream->samples;
                frozen->tolerances=stream->lowering_tolerances;
                frozen->position_limits=stream->position_limits;
                frozen->boundaries.reserve(frozen->blocks.size()+1);
                frozen->boundaries.push_back(frozen->origin);
                for(const auto& block:frozen->blocks)
                    frozen->boundaries.push_back(frozen->boundaries.back()+block.distance);
                for(size_t block=0;block<frozen->blocks.size();++block) {
                    if(block==0 && !stream->retained_generating.empty()) {
                        frozen->generating.insert(frozen->generating.end(),stream->retained_generating.begin(),
                            stream->retained_generating.end());
                    } else frozen->generating.push_back({frozen->boundaries[block],frozen->boundaries[block+1],
                        frozen->controls[block]});
                }
                stream->source_envelope=std::move(frozen);
            }
            auto source=std::make_shared<PathSourceContext>();
            source->envelope=stream->source_envelope;source->shaper=stream->shaper;
            source->shaping_refinement_passes=stream->shaping_refinement_passes;
            source->admission_caps=stream->admission_caps;
            source->output_epoch=prepared.cursor.emitted_ns;
            auto next=prepared.cursor;
            affineProfile.mark("affine_window_lowering_certification");
            std::unique_ptr<AffineTiming> candidate;
            const auto& geometry=stream->lowering_geometry?*stream->lowering_geometry:*stream->samples;
            const auto& physical=stream->lowering_physical?*stream->lowering_physical:prepared;
            const auto* owned_initial=stream->initial_state && prepared.cursor.first_stage==0?&*stream->initial_state:nullptr;
            if(stream->shaper) {
                auto window=affine_shaped_window(prepared,next,stream->samples->front().s,*stream->shaper,
                    stream->shaping_stage_budget,stream->shaping_impulse_count,stream->clocked_final_rest);
                if(!shaping_speed_fits(window.context,stream->shaping_source_speed_bound,out_report))return MK_ERROR_LIMIT;
                if(!affine_feed_caps(geometry,physical.caps,window.stages,out_report))return MK_ERROR_LIMIT;
                candidate=lower_affine_time_stages(geometry,physical,std::move(window.stages),
                    stream->lowering_tolerances,stream->position_limits,owned_initial,stream->initial_support_ns);
                source->raw=std::move(window.context);
                source->output_epoch=window.epoch;
            } else {
                const auto phases=affine_window_phases(prepared,next);
                if(phases.empty())return MK_ERROR_GENERATION;
                if(phases.size()>stream->resume_stage_budget)return MK_ERROR_LIMIT;
                if(stream->lowering_geometry) {
                    std::vector<mk_time_stage> stages;stages.reserve(phases.size());
                    for(const auto& phase:phases)stages.push_back(affine_clock_stage(phase,stream->samples->front().s));
                    candidate=lower_affine_time_stages(geometry,physical,std::move(stages),
                        stream->lowering_tolerances,stream->position_limits,owned_initial,stream->initial_support_ns);
                } else candidate=lower_affine_jerk_window(*stream->samples,prepared,phases,
                    stream->lowering_tolerances,stream->position_limits);
                source->raw.reserve(phases.size());
                for(const auto& phase:phases)source->raw.push_back(affine_clock_stage(
                    phase,stream->samples->front().s,source->output_epoch));
            }
            source->clocked_final_rest=stream->clocked_final_rest && affine_finished(prepared,next);
            if(!candidate) return MK_ERROR_GENERATION;
            source->execution=retain_path_execution(candidate->trajectory.value);
            affineProfile.mark("affine_window_registration");
            NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> law;
            auto status=mk_time_law_create(candidate->stages.data(),candidate->stages.size(),&law.value);
            if(status!=MK_OK) return status;
            auto revision=std::make_shared<const FastTimingRevision>();
            auto token=std::make_shared<PathTimingPreview>(PathTimingPreview{std::nullopt,stream->head,nullptr,revision,std::move(next)});
            progress.state=MK_TIMING_STREAM_READY;
            progress.first_stage=stream->shaper?prepared.cursor.shaped_first_stage:prepared.cursor.first_stage;
            progress.final_window=affine_finished(prepared,*token->jerk_cursor) ? 1 : 0;
            progress.total_windows=progress.final_window ? static_cast<uint32_t>(stream->head+1) : 0;
            const auto& first=candidate->stages.front();const auto& last=candidate->stages.back();
            progress.start_s=first.start_s;progress.end_s=end_s(last);
            progress.start_speed=first.speed;progress.end_speed=stage_speed(last,last.start_ns+last.duration_ns);
            const auto& samples=*stream->samples;
            auto before=std::upper_bound(samples.begin(),samples.end(),progress.start_s,
                [](double value,const mk_path_sample& sample){return value<sample.s;});
            auto after=std::lower_bound(samples.begin(),samples.end(),progress.end_s,
                [](const mk_path_sample& sample,double value){return sample.s<value;});
            progress.first_span=before==samples.begin() ? 0 : static_cast<uint32_t>(before-samples.begin()-1);
            progress.span_count=static_cast<uint32_t>(std::min(samples.size()-1,static_cast<size_t>(after-samples.begin())))-progress.first_span;
            uint32_t id;
            {
                std::lock_guard lock(mutex);
                laws.at(law.value.id)->bindings=std::move(candidate->bindings);
                laws.at(law.value.id)->source=std::move(source);
                while(!next_timing_preview || timing_previews.count(next_timing_preview)) ++next_timing_preview;
                id=next_timing_preview++;timing_previews.emplace(id,std::move(token));
            }
            stream->fast_revision=std::move(revision);
            if(out_report) out_report->windows=1;
            *out_progress=progress;out_preview->id=id;*out_law=law.release();*out_trajectory=candidate->trajectory.release();
            return MK_OK;
        }
        if (stream->affine) {
            progress.total_windows=1;progress.final_window=1;
            if (stream->head) { progress.state=MK_TIMING_STREAM_DONE;*out_progress=progress;return MK_OK; }
            auto& affine=*stream->affine;
            NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> law;
            NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy> trajectory;
            auto status=mk_time_law_create(affine.stages.data(),affine.stages.size(),&law.value);
            if (status!=MK_OK) return status;
            const auto &last=affine.stages.back();
            status=mk_trajectory_slice(affine.trajectory.value,0,last.start_ns+last.duration_ns,&trajectory.value);
            if (status!=MK_OK) return status;
            auto revision=std::make_shared<const FastTimingRevision>();
            auto token=std::make_shared<PathTimingPreview>(PathTimingPreview{std::nullopt,0,nullptr,revision,std::nullopt});
            uint32_t id;
            {
                std::lock_guard lock(mutex);
                laws.at(law.value.id)->bindings=affine.bindings;
                while (!next_timing_preview || timing_previews.count(next_timing_preview)) ++next_timing_preview;
                id=next_timing_preview++;timing_previews.emplace(id,std::move(token));
            }
            stream->fast_revision=std::move(revision);
            progress.state=MK_TIMING_STREAM_READY;progress.span_count=stream->samples->size()-1;
            progress.start_speed=stream->start_speed;progress.end_speed=stream->end_speed;
            progress.start_s=stream->samples->front().s;progress.end_s=stream->samples->back().s;
            if (out_report) out_report->windows=1;
            *out_progress=progress;out_preview->id=id;*out_law=law.release();*out_trajectory=trajectory.release();
            return MK_OK;
        }
        PathProfilePhase stream_profile("stream_queue_append");
        const auto& prepared = *stream->prepared;
        progress.total_windows = static_cast<uint32_t>(prepared.window_first.size());
        progress.final_window=stream->head+1==prepared.window_first.size() ? 1 : 0;
        if (stream->queue->finished()) {
            progress.state = MK_TIMING_STREAM_DONE; *out_progress = progress; return MK_OK;
        }
        if (stream->next < prepared.window_first.size() && stream->queue->pendingWindows() < stream->capacity) {
            stream->queue->append(prepared.make_window(stream->next, std::make_shared<toppra::solver::Seidel>()));
            ++stream->next;
            if (stream->next == prepared.window_first.size()) stream->queue->finish(stream->end_speed * stream->end_speed);
        }
        if (stream->end_speed > 0 && stream->next < prepared.window_first.size()) {
            progress.state = MK_TIMING_STREAM_WAITING; *out_progress = progress; return MK_OK;
        }
        stream_profile.mark("stream_queue_preview");
        auto candidate = stream->queue->preview();
        if (!candidate) {
            if (stream->queue->pendingWindows() == stream->capacity && stream->next < prepared.window_first.size())
                return MK_ERROR_LIMIT;
            progress.state = MK_TIMING_STREAM_WAITING; *out_progress = progress; return MK_OK;
        }
        stream_profile.mark("stream_clock_construction");
        if (!stream->clock) stream->clock=std::make_shared<const motionkit::ClockProfileCursor>(
            stream->samples->front().s,stream->start_speed);
        if (!stream->head_slice) stream->head_slice = std::make_unique<PathProfileSlice>(stream->samples, prepared, stream->head);
        const auto& slice = *stream->head_slice;
        const auto& squared = candidate->profiles().front();
        std::vector<double> speeds;
        speeds.reserve(static_cast<size_t>(squared.size()));
        for (Eigen::Index i = 0; i < squared.size(); ++i) speeds.push_back(std::sqrt(std::max(0.0, squared[i])));
        progress.start_speed = stream->head == 0 ? stream->start_speed : std::sqrt(stream->queue->entrySquaredSpeed());
        progress.end_speed = stream->head + 1 == prepared.window_first.size() ? stream->end_speed :
            std::sqrt(std::max(0.0, candidate->endSquaredSpeed()));
        speeds.front() = progress.start_speed; speeds.back() = progress.end_speed;
        progress.first_span = static_cast<uint32_t>(slice.first_span);
        progress.span_count = static_cast<uint32_t>(slice.after_span - slice.first_span);
        progress.first_stage = static_cast<uint32_t>(slice.first_node);
        progress.start_s = slice.samples->front().s; progress.end_s = slice.samples->back().s;
        const auto& original_controls=candidate->controls().front();
        if (const char* profile = std::getenv("PROCESS_PATH_PROFILE"); profile && std::strcmp(profile, "1") == 0) {
            double minimum = std::numeric_limits<double>::infinity(), maximum = -minimum;
            for (Eigen::Index i = 0; i < original_controls.size(); ++i) {
                const double control = original_controls[i];
                minimum = std::min(minimum, control); maximum = std::max(maximum, control);
            }
            std::fprintf(stderr, "PROCESS_PATH_STREAM_PREVIEW {\"window\":%zu,\"firstSpan\":%zu,\"spanCount\":%zu,\"gridNodes\":%td,\"startDistance\":%.17g,\"endDistance\":%.17g,\"startSpeed\":%.17g,\"endSpeed\":%.17g,\"rawPathAccelerationMin\":%.17g,\"rawPathAccelerationMax\":%.17g}\n",
                stream->head, slice.first_span, slice.after_span - slice.first_span,
                static_cast<std::ptrdiff_t>(slice.grid.size()), progress.start_s, progress.end_s,
                progress.start_speed, progress.end_speed, minimum, maximum);
        }
        const std::vector<double> controls(original_controls.data(),original_controls.data()+original_controls.size());
        auto next_clock=std::make_shared<motionkit::ClockProfileCursor>(*stream->clock);
        double clock_velocity_bound=0, clock_acceleration_bound=0;
        for (size_t i=0;i<speeds.size();++i) {
            clock_velocity_bound=std::max(clock_velocity_bound,speeds[i]);
            if (i) clock_acceleration_bound=std::max(clock_acceleration_bound,
                std::abs((squared[static_cast<Eigen::Index>(i)]-squared[static_cast<Eigen::Index>(i-1)]) /
                    (2*(slice.grid[static_cast<Eigen::Index>(i)]-slice.grid[static_cast<Eigen::Index>(i-1)]))));
        }
        if (clock_acceleration_bound==0) {
            // A constant-speed reference still needs a nonzero search domain
            // to correct a fractional final clock tick. Affine joint limits
            // supply it; curved candidates remain subject to full validation.
            clock_acceleration_bound=std::numeric_limits<double>::infinity();
            for (const auto& point:*slice.samples) for (size_t j=0;j<stream->acceleration.size();++j)
                if (point.first[j]!=0) clock_acceleration_bound=std::min(clock_acceleration_bound,
                    stream->acceleration[j]/std::abs(point.first[j]));
        }
        // Rounded speed endpoints and original LP controls can differ on tiny
        // spans. Cover both in this search domain; only the original controls
        // drive integration, and physical validation still certifies the result.
        for (const double control:controls) clock_acceleration_bound=std::max(clock_acceleration_bound,std::abs(control));
        // Existing moving-boundary slack supplies the final clock candidate's
        // search domain. These scalar search bounds are not joint certificates;
        // the unchanged continuous validator below remains authoritative.
        const auto pieces=next_clock->append(std::vector<double>(slice.grid.data(),slice.grid.data()+slice.grid.size()),
            speeds,stream->head+1==prepared.window_first.size(),
            clock_velocity_bound/MOVING_BOUNDARY_MARGIN,clock_acceleration_bound/MOVING_BOUNDARY_MARGIN,&controls);
        std::vector<mk_time_stage> clock_stages;
        clock_stages.reserve(pieces.size());
        for (const auto& piece:pieces) {
            mk_time_stage stage{}; stage.struct_size=sizeof(stage);
            stage.start_ns=piece.start_tick; stage.duration_ns=piece.duration;
            stage.start_s=piece.position; stage.speed=piece.velocity; stage.acceleration=piece.acceleration;
            clock_stages.push_back(stage);
        }
        progress.start_s=stream->clock->position(); progress.start_speed=stream->clock->velocity();
        progress.end_s=next_clock->position(); progress.end_speed=next_clock->velocity();
        NativeResultOwner<mk_time_law_handle, mk_time_law_destroy> law;
        NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> trajectory;
        if (out_report) { out_report->windows = 1; out_report->boundary_lowerings = 0; }
        stream_profile.mark("stream_lowering_total");
        auto status = lower_timed_profile(slice.view(), {stream->velocity.data(), stream->acceleration.data(),
            static_cast<uint32_t>(stream->velocity.size())}, {progress.start_speed, progress.end_speed,
            stream->lowering_tolerances, stream->require_feasible_path,&stream->position_limits}, std::move(speeds), out_report,
            &law.value, &trajectory.value, &clock_stages, &stream->samples);
        if (status != MK_OK) return status;
        stream_profile.mark("stream_preview_registration");
        auto token = std::make_shared<PathTimingPreview>(PathTimingPreview{std::move(*candidate), stream->head,
            std::move(next_clock),nullptr,std::nullopt});
        uint32_t id;
        {
            std::lock_guard lock(mutex);
            while (!next_timing_preview || timing_previews.count(next_timing_preview)) ++next_timing_preview;
            id = next_timing_preview++;
            timing_previews.emplace(id, std::move(token));
        }
        progress.state = MK_TIMING_STREAM_READY;
        *out_progress = progress; out_preview->id = id;
        *out_law = law.release(); *out_trajectory = trajectory.release();
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (const std::length_error&) { return MK_ERROR_LIMIT; }
    catch (const std::exception& error) {
        if (const char* profile=std::getenv("PROCESS_PATH_PROFILE"); profile && std::strcmp(profile,"1")==0)
            std::fprintf(stderr,"PROCESS_PATH_STREAM_FAILURE %s\n",error.what());
        return MK_ERROR_GENERATION;
    }
    catch (...) { return MK_ERROR_GENERATION; }
}
mk_result MK_CALL mk_path_timing_stream_commit(mk_path_timing_stream_handle handle,
        mk_path_timing_preview_handle preview) {
    std::shared_ptr<PathTimingStream> stream;
    std::shared_ptr<PathTimingPreview> token;
    {
        std::lock_guard lock(mutex);
        const auto a = timing_streams.find(handle.id);
        const auto b = timing_previews.find(preview.id);
        if (a == timing_streams.end() || b == timing_previews.end()) return MK_ERROR_INVALID_HANDLE;
        stream = a->second; token = b->second;
    }
    std::lock_guard owner(stream->access);
    try {
        if (token->window != stream->head) return MK_ERROR_INVALID_ARGUMENT;
        if (stream->affine) {
            if (!stream->fast_revision || token->fast_revision!=stream->fast_revision) return MK_ERROR_INVALID_ARGUMENT;
            if(stream->affine->jerk) {
                if(!token->jerk_cursor) return MK_ERROR_INVALID_ARGUMENT;
                stream->affine->jerk->cursor=std::move(*token->jerk_cursor);
            }
            ++stream->head;stream->fast_revision.reset();return MK_OK;
        }
        if (!token->token) return MK_ERROR_INVALID_ARGUMENT;
        // Solver state advances at its nominal geometry boundary; the owned
        // clock cursor retains the fractional tail until the next publication.
        stream->queue->retireCertified(*token->token);
        stream->clock=token->clock;
        ++stream->head; stream->head_slice.reset();
        return MK_OK;
    } catch (const std::logic_error&) { return MK_ERROR_INVALID_ARGUMENT; }
    catch (...) { return MK_ERROR_GENERATION; }
}

mk_result MK_CALL mk_path_stop(mk_path_handle path,mk_time_law_handle law,
        int64_t anchor_ns,uint32_t max_path_spans,uint32_t max_stage_count,
        mk_time_law_handle* out_law,mk_trajectory_handle* out_trajectory) {
    if(!out_law || !out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_law->id=0;out_trajectory->id=0;
    if(anchor_ns<0 || max_path_spans==0 || max_stage_count==0)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<const PathSourceContext> source;
        std::shared_ptr<const std::vector<mk_path_sample>> geometry;
        {
            std::lock_guard lock(mutex);
            const auto p=paths.find(path.id);const auto l=laws.find(law.id);
            if(p==paths.end() || l==laws.end())return MK_ERROR_INVALID_HANDLE;
            const auto& stages=l->second->stages;
            if(anchor_ns>=stages.back().start_ns+stages.back().duration_ns)return MK_ERROR_INVALID_ARGUMENT;
            geometry=p->second;source=l->second->source;
        }
        if(!source || !source->execution)return MK_ERROR_UNSUPPORTED;
        mk_trajectory_state initial{};initial.struct_size=sizeof(initial);
        if(mk_trajectory_evaluate(source->execution->value,anchor_ns,&initial)!=MK_OK)return MK_ERROR_INVALID_ARGUMENT;
        const auto& envelope=*source->envelope;
        if(geometry!=envelope.geometry)return MK_ERROR_INVALID_ARGUMENT;
        if(anchor_ns>INT64_MAX-source->output_epoch)return MK_ERROR_INVALID_ARGUMENT;
        const int64_t anchor=source->output_epoch+anchor_ns;
        const int64_t raw_end=source->raw.back().start_ns+source->raw.back().duration_ns;
        const int64_t tail=source->shaper?source->shaper->tailNs():0;
        if(raw_end>INT64_MAX-tail)return MK_ERROR_LIMIT;
        auto lower_stop=[&](std::vector<mk_time_stage> candidate)->std::unique_ptr<AffineTiming> {
            if(candidate.empty())return nullptr;
            if(!stop_source_jerk_probes_fit(*geometry,candidate,envelope.jerk,envelope.tolerances))return nullptr;
            const double begin=candidate.front().start_s,finish=end_s(candidate.back());
            // A stop requested while already braking to the path end lands on
            // it again, and the replayed state can round one ulp beyond. Admit
            // the same arc-length roundoff the time-law evaluator does.
            const double end=geometry->back().s;
            const double roundoff=64*std::numeric_limits<double>::epsilon()*std::max(1.0,std::abs(end));
            if(begin<geometry->front().s || finish>end+roundoff)return nullptr;
            auto first=std::upper_bound(geometry->begin(),geometry->end(),begin,
                [](double s,const mk_path_sample& point){return s<point.s;});
            if(first!=geometry->begin())--first;
            if(first==std::prev(geometry->end()))--first;
            auto last=std::lower_bound(first+1,geometry->end(),std::min(finish,end),
            [](const mk_path_sample& point,double s){return point.s<s;});
            if(last==geometry->end() || static_cast<size_t>(last-first)>max_path_spans)return nullptr;
            const size_t first_span=first-geometry->begin(),last_span=last-geometry->begin();
            std::vector<mk_path_sample> samples(first,last+1);
            AffineJerkTiming physical;
            physical.velocity=envelope.velocity;physical.acceleration=envelope.acceleration;physical.jerk=envelope.jerk;
            const auto& admitted_caps=source->admission_caps?*source->admission_caps:envelope.caps;
            if(!admitted_caps.empty())physical.caps.assign(admitted_caps.begin()+first_span,admitted_caps.begin()+last_span);
            if(!affine_feed_caps(samples,physical.caps,candidate,nullptr))return nullptr;
            return lower_affine_time_stages(samples,physical,std::move(candidate),envelope.tolerances,envelope.position_limits,&initial);
        };
        std::unique_ptr<AffineTiming> lowered;
        std::vector<mk_time_stage> stages;
        auto retained=std::make_shared<PathSourceContext>();
        retained->envelope=source->envelope;retained->shaper=source->shaper;
        retained->shaping_refinement_passes=source->shaping_refinement_passes;
        retained->admission_caps=source->admission_caps;
        retained->output_epoch=anchor;
        if(anchor>=raw_end) {
            // The raw source is already stopped; preserve the remaining
            // filtered tail instead of inventing another source transition.
            if(!source->shaper || anchor>=raw_end+tail)return MK_ERROR_LIMIT;
            if(source->raw.size()>max_stage_count)return MK_ERROR_LIMIT;
            retained->raw=source->raw;retained->replacement_controls=source->replacement_controls;
            retained->clocked_final_rest=source->clocked_final_rest;
            stages=source->shaper->filter(source->raw,anchor,raw_end+tail,true,max_stage_count,
                source->clocked_final_rest);
            lowered=lower_stop(std::move(stages));
        } else {
            auto at=std::upper_bound(source->raw.begin(),source->raw.end(),anchor,
                [](int64_t time,const mk_time_stage& stage){return time<stage.start_ns;});
            if(at==source->raw.begin())return MK_ERROR_INVALID_ARGUMENT;
            const auto& current=*std::prev(at);
            const auto position=stage_s(current,anchor);
            auto boundary=std::upper_bound(envelope.boundaries.begin(),envelope.boundaries.end(),
                static_cast<long double>(position));
            size_t block=boundary==envelope.boundaries.begin()?0:boundary-envelope.boundaries.begin()-1;
            block=std::min(block,envelope.controls.size()-1);
            auto controls=source->replacement_controls?*source->replacement_controls:
                envelope.admission_controls.empty()?envelope.controls[block]:envelope.admission_controls[block];
            // V/A retain the admitted transition allowance. Braking jerk is
            // the generating limit at this retained source interval, not a
            // broader admission box belonging to the merged bridge.
            controls.jerk=source_generating_controls(*source,position).jerk;
            mk_state_to_state_request request{};request.struct_size=sizeof(request);request.joint_count=1;
            request.control_mode=MK_CONTROL_VELOCITY;request.synchronization=MK_SYNCHRONIZATION_TIME;
            request.current_position[0]=position;request.current_velocity[0]=stage_speed(current,anchor);
            request.current_acceleration[0]=stage_acceleration(current,anchor);
            request.max_velocity[0]=controls.velocity;request.max_acceleration[0]=controls.acceleration;
            request.max_jerk[0]=controls.jerk;
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                "PROCESS_PATH_STOP_REQUEST anchor=%lld s=%.17g v=%.17g a=%.17g V=%.17g A=%.17g J=%.17g source_j=%.17g\n",
                static_cast<long long>(anchor),request.current_position[0],request.current_velocity[0],
                request.current_acceleration[0],request.max_velocity[0],request.max_acceleration[0],
                request.max_jerk[0],current.jerk);
            // Preserve near-symmetric candidates, then continue the bounded
            // geometric search rather than impose an arbitrary 1/8 release
            // floor. A curved moving revision can need a gentler release even
            // though its full initial braking jerk remains source-feasible.
            // All candidates retain the same continuous admission owner.
            constexpr std::array<double,7> initial_release_ratios{1.,.999,.99,.95,.9,.75,.5};
            for(unsigned trial=0;trial<32;++trial) {
                const double release_ratio=trial<initial_release_ratios.size()?initial_release_ratios[trial]:
                    std::ldexp(.5,-static_cast<int>(trial-initial_release_ratios.size()+1));
                stages.clear();
                const auto status=release_ratio==1 ? make_scalar_speed_transition(request,stages):
                    make_split_scalar_stop(request,release_ratio,stages);
                if(status!=MK_OK) {
                    if(release_ratio==1 || status==MK_ERROR_OUT_OF_MEMORY || status==MK_ERROR_INVALID_ARGUMENT)
                        return status;
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_PATH_STOP_RELEASE ratio=%.17g generation_status=%d\n",release_ratio,status);
                    continue;
                }
                if(stages.size()>max_stage_count)return MK_ERROR_LIMIT;
                std::vector<mk_time_stage> raw;raw.reserve(stages.size());
                for(auto stage:stages) {
                    if(stage.start_ns>INT64_MAX-anchor || stage.start_ns+anchor>INT64_MAX-stage.duration_ns)
                        return MK_ERROR_LIMIT;
                    stage.start_ns+=anchor;raw.push_back(stage);
                }
                retained->replacement_controls=controls;retained->clocked_final_rest=true;
                if(source->shaper) {
                    auto splice=source->shaper->splice(source->raw,raw,anchor,max_stage_count,max_stage_count,true);
                    retained->raw=std::move(splice.source);stages=std::move(splice.output);
                } else retained->raw=std::move(raw);
                lowered=lower_stop(std::move(stages));
                if(lowered) {
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_PATH_STOP_RELEASE ratio=%.17g\n",release_ratio);
                    break;
                }
            }
        }
        if(!lowered)return MK_ERROR_LIMIT;
        retained->execution=retain_path_execution(lowered->trajectory.value);
        NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> result;
        auto status=mk_time_law_create(lowered->stages.data(),lowered->stages.size(),&result.value);
        if(status!=MK_OK)return status;
        {
            std::lock_guard lock(mutex);
            auto& value=*laws.at(result.value.id);
            value.bindings=std::move(lowered->bindings);value.source=std::move(retained);
        }
        *out_law=result.release();*out_trajectory=lowered->trajectory.release();return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::overflow_error&) {return MK_ERROR_LIMIT;}
      catch(const std::exception& error) {
        if(const char* profile=std::getenv("PROCESS_PATH_PROFILE");profile && std::strcmp(profile,"1")==0)
            std::fprintf(stderr,"PROCESS_PATH_STOP_FAILURE %s\n",error.what());
        return MK_ERROR_GENERATION;
    }
}

} // extern "C"
