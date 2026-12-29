#include "path_internal.hpp"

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
#include <vector>

namespace motionkit::path_internal {

std::unique_ptr<AffineTiming> prepare_stopped_affine(const std::vector<mk_path_sample>& samples,
        const double* velocity, const double* acceleration, const double* caps,
        uint32_t cap_count, double start_speed, double end_speed, const std::vector<double>& tolerances,const mk_limits& position_limits) {
    if (samples.size()!=2 || start_speed!=0 || end_speed!=0) return {};
    const auto &a=samples[0], &b=samples[1];
    const long double length=static_cast<long double>(b.s)-a.s;
    long double V=cap_count && caps[0]>0 ? caps[0] : std::numeric_limits<long double>::infinity();
    long double A=std::numeric_limits<long double>::infinity();
    for (uint32_t joint=0;joint<a.joint_count;++joint) {
        if (a.second[joint]!=0 || b.second_before[joint]!=0 || a.first[joint]!=b.first[joint]) return {};
        const long double delta=static_cast<long double>(b.position[joint])-a.position[joint];
        if (delta!=0) {
            V=std::min(V,velocity[joint]*length/std::abs(delta));
            A=std::min(A,acceleration[joint]*length/std::abs(delta));
        }
    }
    if (!(V>0) || !(A>0) || !std::isfinite(V) || !std::isfinite(A)) return {};
    PathProfilePhase profile("closed_form_timing");
    const long double peak=std::min(V,std::sqrt(A*length));
    const long double acceleration_time=peak/A;
    const long double cruise_time=std::max(0.0L,length/peak-acceleration_time);
    const long double acceleration_ticks=std::ceil(acceleration_time*1e9L);
    const long double cruise_ticks=std::ceil(cruise_time*1e9L);
    if (!(acceleration_ticks>=1) || 2*acceleration_ticks+cruise_ticks>=INT64_MAX/2) return {};
    const auto ta=static_cast<int64_t>(acceleration_ticks), tc=static_cast<int64_t>(cruise_ticks);
    const long double T=ta*1e-9L, C=tc*1e-9L;
    // Upward phase rounding makes both A=L/(T*(T+C)) and V=L/(T+C)
    // no larger than their continuous bounds. There is no empirical reserve.
    const double actual_a=static_cast<double>(length/(T*(T+C)));
    const double actual_v=static_cast<double>(length/(T+C));
    auto result=std::make_unique<AffineTiming>();
    auto phase=[&](int64_t start,int64_t duration,double position,double speed,double control) {
        mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.start_ns=start;stage.duration_ns=duration;
        stage.start_s=position;stage.speed=speed;stage.acceleration=control;result->stages.push_back(stage);
    };
    const double half_distance=static_cast<double>(length*T/(2*(T+C)));
    phase(0,ta,a.s,0,actual_a);
    if (tc) phase(ta,tc,a.s+half_distance,actual_v,0);
    phase(ta+tc,ta,b.s-half_distance,actual_v,-actual_a);
    if (mk_trajectory_create(a.joint_count,&result->trajectory.value)!=MK_OK) return {};
    for (size_t index=0;index<result->stages.size();++index) {
        const auto& stage=result->stages[index];
        mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=a.joint_count;
        segment.degree=2;segment.t0_ns=stage.start_ns;segment.duration_ns=stage.duration_ns;
        const double seconds=stage.duration_ns*1e-9;
        const double normalized[]={static_cast<double>((stage.start_s-a.s)/length),
            static_cast<double>(stage.speed*seconds/length),
            static_cast<double>(0.5*stage.acceleration*seconds*seconds/length)};
        mk_timing_binding binding{};binding.struct_size=sizeof(binding);binding.stage_index=index;
        binding.kind=MK_TIMING_BINDING_FEED_CAP;binding.joint=UINT32_MAX;
        binding.limit=cap_count ? caps[0] : 0;
        const double middle_speed=stage.speed+0.5*stage.acceleration*seconds;
        double ratio=binding.limit>0 ? middle_speed/binding.limit : -1;
        for (uint32_t joint=0;joint<a.joint_count;++joint) {
            const long double delta=static_cast<long double>(b.position[joint])-a.position[joint];
            const long double rate=delta/length;
            auto& c=segment.coefficients[joint].value;
            c[0]=static_cast<double>(a.position[joint]+rate*(stage.start_s-a.s));
            c[1]=static_cast<double>(rate*stage.speed);c[2]=static_cast<double>(0.5L*rate*stage.acceleration);
            const auto original=small_compose(small_hermite(a,b,joint),normalized,11);
            double bound=0,scale=0,power=1;
            for (int k=0;k<original.n;++k) {
                const double candidate=k<=2 ? c[k]*power : 0;
                bound+=std::abs(original.c[k]-candidate);scale+=std::abs(original.c[k])+std::abs(candidate);
                power*=seconds;
            }
            // Horner composition, normalization and the coefficient sum use
            // fewer than 512 operations at degree <=5; retain that arithmetic reserve.
            const double rounding=512*std::numeric_limits<double>::epsilon()*scale+
                512*std::numeric_limits<double>::denorm_min();
            if (!std::isfinite(bound) || bound+rounding>tolerances[joint]) return {};
            const double v=std::abs(static_cast<double>(rate)*middle_speed)/velocity[joint];
            const double acc=std::abs(static_cast<double>(rate)*stage.acceleration)/acceleration[joint];
            if (v>ratio) {ratio=v;binding.kind=MK_TIMING_BINDING_JOINT_VELOCITY;binding.joint=joint;binding.limit=velocity[joint];}
            if (acc>ratio) {ratio=acc;binding.kind=MK_TIMING_BINDING_JOINT_ACCELERATION;binding.joint=joint;binding.limit=acceleration[joint];}
        }
        if (mk_trajectory_append_segment(result->trajectory.value,&segment)!=MK_OK) return {};
        result->bindings.push_back(binding);
    }
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=a.joint_count;
    copy_lowering_claims(&position_limits,limits);
    for (uint32_t j=0;j<a.joint_count;++j) {
        limits.derivative_claimed[j]=3;limits.max_velocity[j]=velocity[j];limits.max_acceleration[j]=acceleration[j];
    }
    auto report=std::make_unique<mk_validation_report>();report->struct_size=sizeof(*report);
    if (mk_validate(result->trajectory.value,&limits,report.get())!=MK_OK ||
        report->checks[MK_CHECK_VELOCITY].status==MK_CHECK_FAILED ||
        report->checks[MK_CHECK_ACCELERATION].status==MK_CHECK_FAILED ||
        report->checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED) return {};
    return result;
}

// Bound path derivatives of the existing admitted quintic with its Bernstein
// controls. Position offsets never enter these derivative hulls.
long double path_derivative_bound(const Small& q,int order,long double length) {
    if(q.n<=order) return 0;
    const int degree=q.n-1-order;
    long double power[6]{};
    for(int i=order;i<q.n;++i) {
        long double value=q.c[i];
        for(int k=0;k<order;++k) value*=static_cast<long double>(i-k)/length;
        power[i-order]=value;
    }
    long double maximum=0;
    for(int control=0;control<=degree;++control) {
        long double value=0;
        for(int i=0;i<=control;++i) {
            long double ratio=1;
            for(int k=0;k<i;++k) ratio*=static_cast<long double>(control-k)/(degree-k);
            value+=power[i]*ratio;
        }
        maximum=std::max(maximum,std::abs(value));
    }
    return maximum;
}
std::unique_ptr<AffineTiming> prepare_affine_jerk(const std::vector<mk_path_sample>& samples,
        const double* velocity,const double* acceleration,const double* jerk,
        const double* caps,uint32_t cap_count,double from,double to,const std::vector<double>& tolerances,
        const mk_path_clock_reserve* clock_reserve) {
    PathProfilePhase preparation("affine_piece_derivative_bounds");
    const auto& a=samples.front();
    if(std::getenv("MOTIONKIT_REFERENCE_LOWER_BOUND")) {
        long double bound=0,feed_bound=0;uint32_t binding=0;
        if(from==0 && to==0)for(uint32_t joint=0;joint<a.joint_count;++joint) {
            const long double displacement=std::abs(static_cast<long double>(samples.back().position[joint])-a.position[joint]);
            if(displacement==0)continue;
            const auto time=motionkit::makeSCurve(displacement,0,0,
                {velocity[joint],acceleration[joint],jerk[joint]}).duration;
            if(time>bound) {bound=time;binding=joint;}
        }
        if(cap_count)for(size_t span=0;span+1<samples.size();++span)
            if(caps[span]>0)feed_bound+=(samples[span+1].s-samples[span].s)/caps[span];
        std::fprintf(stderr,"AFFINE_INDEPENDENT_DRIVE_BOUND rest=%d seconds=%.17Lg joint=%u feed_seconds=%.17Lg\n",
            from==0 && to==0,bound,binding,feed_bound);
    }
    std::vector<motionkit::SCurveBlock> blocks;
    std::vector<motionkit::AffinePieceBounds> piece_bounds;
    std::vector<size_t> piece_spans;
    std::vector<long double> junction_caps;
    bool previous_straight=false;
    for(size_t span=0;span+1<samples.size();++span) {
        const auto& left=samples[span];const auto& right=samples[span+1];
        const long double length=right.s-left.s;
        motionkit::AffinePieceBounds bounds;
        bool straight=true;
        for(uint32_t joint=0;joint<a.joint_count;++joint) {
            Small q{};const bool exact=affine_span(left,right,joint,q,tolerances[joint]);
            straight=straight && exact;
            if(!exact) q=small_hermite(left,right,joint);
            bounds.rows.push_back({exact ? std::abs(static_cast<long double>(left.first[joint])) : path_derivative_bound(q,1,length),
                exact ? 0 : path_derivative_bound(q,2,length),exact ? 0 : path_derivative_bound(q,3,length),
                {velocity[joint],acceleration[joint],jerk[joint]}});
        }
        // The existing finite path-speed domain is only a search ceiling;
        // every admitted velocity still comes from the original physical rows.
        const long double feed=cap_count && caps[span]>0 ? caps[span] : std::sqrt(MAX_PATH_SQUARED_SPEED);
        const auto local=bounds.initialEnvelope(feed);
        bool rest=false;
        if(span>0) for(uint32_t joint=0;joint<a.joint_count;++joint) {
            const long double before=left.second_before[joint],after=left.second[joint];
            const long double rounding=64*std::numeric_limits<double>::epsilon()*
                (std::abs(before)+std::abs(after)+std::abs(left.first[joint])/length);
            if(std::abs(before-after)>rounding) rest=true;
        }
        const bool same_piece=span>0 && left.piece_id!=0 && left.piece_id==samples[span-1].piece_id &&
            left.angular_rate==samples[span-1].angular_rate;
        bool merge=span>0 && !rest && (!cap_count || caps[span]==caps[span-1]) &&
            ((straight && previous_straight) || (!straight && !previous_straight && same_piece));
        if(merge && straight) for(uint32_t joint=0;joint<a.joint_count;++joint)
            if(left.first[joint]!=samples[span-1].first[joint]) merge=false;
        if(merge) {
            auto& aggregate=piece_bounds.back();
            for(size_t joint=0;joint<bounds.rows.size();++joint) {
                aggregate.rows[joint].first=std::max(aggregate.rows[joint].first,bounds.rows[joint].first);
                aggregate.rows[joint].second=std::max(aggregate.rows[joint].second,bounds.rows[joint].second);
                aggregate.rows[joint].third=std::max(aggregate.rows[joint].third,bounds.rows[joint].third);
            }
            blocks.back().distance+=length;blocks.back().limits=aggregate.initialEnvelope(feed);
            junction_caps.back()=std::min(junction_caps.back(),blocks.back().limits.velocity);
        } else {
            blocks.push_back({length,local});piece_bounds.push_back(std::move(bounds));piece_spans.push_back(span);
            junction_caps.push_back(rest ? 0 : local.velocity);
        }
        previous_straight=straight;
    }
    piece_spans.push_back(samples.size()-1);
    preparation.mark("affine_path_envelope_search");
    std::vector<motionkit::SCurvePathEnvelope> envelopes(blocks.size());
    std::vector<long double> jerk_ceilings(blocks.size()),velocity_ceilings(blocks.size());
    for(size_t piece=0;piece<blocks.size();++piece) {
        const auto& bounds=piece_bounds[piece];
        const auto span=piece_spans[piece];
        const long double feed=cap_count && caps[span]>0 ? caps[span] : std::sqrt(MAX_PATH_SQUARED_SPEED);
        velocity_ceilings[piece]=bounds.velocityCeiling(feed);
        auto& envelope=envelopes[piece];
        long double acceleration=std::numeric_limits<long double>::infinity(),jolt=acceleration;
        for(const auto& row:bounds.rows) {
            envelope.rows.push_back({row,0,0});
            if(row.first>0) {
                acceleration=std::min(acceleration,row.limits.acceleration/row.first);
                jolt=std::min(jolt,row.limits.jerk/row.first);
            }
        }
        jerk_ceilings[piece]=jolt;
        long double firstNorm=0,secondNorm=0;
        for(const auto& row:bounds.rows) {
            firstNorm+=std::pow(row.first/row.limits.velocity,2);
            secondNorm+=std::pow(row.second/row.limits.velocity,2);
        }
        if(!(secondNorm>0) || !(firstNorm>0)) continue;
        // A conditioning parameter for an exact derivative identity, not an
        // inferred geometry type: the closure residual retains every term.
        const long double authoredRate=samples[piece_spans[piece]].angular_rate;
        const long double k=authoredRate>0 ? authoredRate : std::sqrt(secondNorm/firstNorm);
        if(!std::isfinite(k) || !(k>0)) continue;
        envelope.curvature=k;
        for(size_t span=piece_spans[piece];span<piece_spans[piece+1];++span) {
            const auto& left=samples[span];const auto& right=samples[span+1];
            const long double length=right.s-left.s;
            for(uint32_t joint=0;joint<a.joint_count;++joint) {
                Small q{};if(!affine_span(left,right,joint,q,tolerances[joint])) q=small_hermite(left,right,joint);
                long double power[3][5]{};
                for(int order=1;order<=3;++order) for(int index=order;index<q.n;++index) {
                    long double value=q.c[index];
                    for(int derivative=0;derivative<order;++derivative)
                        value*=static_cast<long double>(index-derivative)/length;
                    power[order-1][index-order]=value;
                }
                for(int control=0;control<=4;++control) {
                    long double values[3]{};
                    for(int index=0;index<=control;++index) {
                        long double ratio=1;
                        for(int n=0;n<index;++n) ratio*=static_cast<long double>(control-n)/(4-n);
                        for(int order=0;order<3;++order) values[order]+=power[order][index]*ratio;
                    }
                    auto& row=envelope.rows[joint];
                    row.paired=std::max(row.paired,std::hypot(values[0],values[1]/k));
                    row.closure=std::max(row.closure,std::abs(values[2]+k*k*values[0]));
                }
            }
        }
        const auto improved=envelope.dominatingEnvelope(blocks[piece].limits,bounds.velocityCeiling(feed),acceleration,jolt,blocks[piece].distance);
        blocks[piece].limits=improved;
        if(junction_caps[piece]>0) junction_caps[piece]=improved.velocity;
    }
    if(clock_reserve)for(size_t piece=0;piece<blocks.size();++piece) {
        auto& envelope=envelopes[piece];
        const auto count=envelope.rows.size();
        const long double keep=1-clock_reserve->margin-512*std::numeric_limits<double>::epsilon();
        for(size_t joint=0;joint<count;++joint) {
            auto controlled=envelope.rows[joint];
            const auto& d=controlled.derivatives;
            if(d.first==0 && d.second==0 && d.third==0)continue;
            const auto& physical=clock_reserve->physical;
            if((physical.derivative_claimed[joint]&7)!=7 || physical.max_velocity[joint]<=0 ||
                    physical.max_acceleration[joint]<=0 || physical.max_jerk[joint]<=0)return {};
            controlled.derivatives.limits={physical.max_velocity[joint]*keep,
                physical.max_acceleration[joint]*keep,physical.max_jerk[joint]*keep};
            controlled.clockFirst=clock_reserve->first;controlled.clockSecond=clock_reserve->second;
            envelope.rows.push_back(controlled);
        }
        auto seed=blocks[piece].limits;
        if(!envelope.fits(seed)) {
            // Source V/A/J are homogeneous under time dilation. This bounded
            // scalar solve establishes a feasible seed for this piece, not a
            // path-wide velocity box or a request-time planning retry.
            long double low=0,high=1;
            for(const auto& row:envelope.rows)if(row.clockFirst>0 && row.derivatives.first>0)
                high=std::min(high,row.derivatives.limits.acceleration/
                    (row.clockFirst*row.derivatives.first*seed.velocity));
            for(const auto& row:envelope.rows)if(row.clockSecond>0 && row.derivatives.first>0)
                high=std::min(high,row.derivatives.limits.jerk/
                    (row.clockSecond*row.derivatives.first*seed.velocity));
            auto dilated=[&](long double scale) {
                return motionkit::SCurveLimits{seed.velocity*scale,seed.acceleration*scale*scale,
                    seed.jerk*scale*scale*scale};
            };
            for(int iteration=0;iteration<80;++iteration) {
                const auto middle=low+(high-low)/2;
                if(!(middle>low && middle<high))break;
                if(envelope.fits(dilated(middle)))low=middle;else high=middle;
            }
            if(!(low>0))return {};
            seed=dilated(low*(1-128*std::numeric_limits<long double>::epsilon()));
            if(!envelope.fits(seed))return {};
        }
        const auto& bounds=piece_bounds[piece];
        long double acceleration=std::numeric_limits<long double>::infinity();
        for(const auto& row:bounds.rows)if(row.first>0)
            acceleration=std::min(acceleration,row.limits.acceleration/row.first);
        blocks[piece].limits=envelope.dominatingEnvelope(seed,velocity_ceilings[piece],
            acceleration,jerk_ceilings[piece],blocks[piece].distance);
        if(junction_caps[piece]>0)junction_caps[piece]=blocks[piece].limits.velocity;
    }
    preparation.mark("affine_junction_lookahead_coalescence");
    junction_caps.push_back(blocks.back().limits.velocity);
    auto result=std::make_unique<AffineTiming>();
    result->jerk=std::make_unique<AffineJerkTiming>();
    auto& prepared=*result->jerk;
    if(clock_reserve)prepared.clock_reserve=*clock_reserve;
    prepared.junctions=motionkit::jerkLimitedJunctionSpeeds(blocks,from,to,junction_caps);
    const auto original_blocks=blocks.size();
    auto coalesced=motionkit::coalesceJerkLimitedBlocks(blocks,prepared.junctions,junction_caps);
    // Removing an acceleration-zero boundary can make higher speeds at the
    // surviving junctions reachable. Re-run look-ahead with the surviving
    // authored caps; keeping the old speeds would retain avoidable braking.
    if(coalesced.removed)
        prepared.junctions=motionkit::jerkLimitedJunctionSpeeds(blocks,from,to,junction_caps);
    if(std::getenv("PROCESS_PATH_PROFILE"))
        std::fprintf(stderr,"PROCESS_AFFINE_COALESCENCE before=%zu after=%zu removed=%zu\n",original_blocks,blocks.size(),coalesced.removed);
    preparation.mark("affine_finite_profile_search");
    {
    std::vector<size_t> witnesses(envelopes.size(),0);
    auto admits=[&](size_t first,size_t end,const motionkit::SCurveLimits& peaks) {
        return motionkit::admitFiniteSCurveRange(first,end,witnesses[first],
            [&](size_t piece){return envelopes[piece].fits(peaks);});
    };
    auto fit=[&](const motionkit::SCurveBlock& spec,long double from,long double to,
            size_t first,size_t end,long double maxDuration) {
        auto upper=std::numeric_limits<long double>::infinity(),speed=upper;
        for(size_t piece=first;piece<end;++piece) {
            upper=std::min(upper,jerk_ceilings[piece]);
            speed=std::min(speed,velocity_ceilings[piece]);
        }
        return motionkit::fitFiniteSCurve(spec.distance,from,to,spec.limits,speed,upper,maxDuration,
            [&](const motionkit::SCurveLimits& peaks){return admits(first,end,peaks);});
    };
    for(size_t block=0;block<blocks.size();++block) {
        const auto& spec=blocks[block];
        const auto before=motionkit::makeSCurve(spec.distance,prepared.junctions[block],
            prepared.junctions[block+1],spec.limits).duration;
        prepared.profile_controls.push_back(fit(spec,prepared.junctions[block],prepared.junctions[block+1],
            coalesced.boundaries[block],coalesced.boundaries[block+1],before).value_or(spec.limits));
    }
    preparation.mark("affine_finite_profile_coalescence");
    const auto removed=motionkit::coalesceFiniteSCurves(blocks,prepared.junctions,junction_caps,
        prepared.profile_controls,coalesced.boundaries,
        [&](const motionkit::SCurveBlock& spec,long double from,long double to,
                size_t first,size_t end,long double before,motionkit::SCurveLimits& controls) {
            // Even the physical V/J ceilings cannot beat this bound with
            // the fixed generating A. Avoid a futile finite-shape search.
            auto upper=spec.limits;
            upper.velocity=upper.jerk=std::numeric_limits<long double>::infinity();
            for(size_t piece=first;piece<end;++piece) {
                upper.velocity=std::min(upper.velocity,velocity_ceilings[piece]);
                upper.jerk=std::min(upper.jerk,jerk_ceilings[piece]);
            }
            if(from>upper.velocity || to>upper.velocity ||
                    motionkit::speedTransitionDistance(from,to,upper)>spec.distance ||
                    motionkit::makeSCurve(spec.distance,from,to,upper).duration>=before)return false;
            auto seed=spec;
            seed.limits.velocity=std::max({seed.limits.velocity,from,to});
            if(motionkit::speedTransitionDistance(from,to,seed.limits)>seed.distance)
                seed.limits.jerk=upper.jerk;
            const auto fitted=fit(seed,from,to,first,end,before);
            if(!fitted)return false;
            controls=*fitted;
            // Re-prove even an unchanged seed for a new cross-piece profile.
            // Refusal retains the original separately certified profiles.
            return admits(first,end,motionkit::finiteSCurveBounds(
                motionkit::makeSCurve(spec.distance,from,to,controls),controls));
        });
    if(std::getenv("PROCESS_PATH_PROFILE"))
        std::fprintf(stderr,"PROCESS_AFFINE_FINITE_COALESCENCE removed=%zu\n",removed);
    }
    preparation.mark("affine_preparation_retention");
    prepared.blocks=std::move(blocks);
    prepared.velocity.assign(velocity,velocity+a.joint_count);
    prepared.acceleration.assign(acceleration,acceleration+a.joint_count);
    prepared.jerk.assign(jerk,jerk+a.joint_count);
    if(cap_count) prepared.caps.assign(caps,caps+cap_count);
    return result;
}

// Only one current block's clock phases and a sub-tick reference tail are retained. Whole-path immutable
// geometry/caps and junction speeds prove a feasible continuation to the end.
// A preview copies this small cursor; no clock/state advances before commit.
std::vector<motionkit::ClockSCurveSegment> affine_window_phases(const AffineJerkTiming& prepared,
        AffineJerkCursor& cursor,int64_t window_ns,size_t max_phases) {
    std::vector<motionkit::ClockSCurveSegment> result;
    const int64_t epoch=cursor.emitted_ns;
    int64_t duration=0;
    while(result.size()<max_phases && duration<window_ns) {
        if(cursor.phase==cursor.active.size()) {
            cursor.active.clear();cursor.phase=0;
            if(cursor.next_block==prepared.blocks.size()) break;
            const auto block=cursor.next_block++;
            const auto& spec=prepared.blocks[block];
            const auto& controls=prepared.profile_controls[block];
            if(prepared.blocks.size()==1 && prepared.junctions.front()==0 && prepared.junctions.back()==0)
                cursor.active=motionkit::makeRestSCurveOnClock(spec.distance,controls).segments;
            else cursor.active=cursor.clock.append(spec.distance,prepared.junctions[block],
                prepared.junctions[block+1],controls,block+1==prepared.blocks.size());
        }
        if(cursor.active.empty())continue;
        auto& phase=cursor.active[cursor.phase];
        if(phase.start_ns!=cursor.emitted_ns) throw std::logic_error("Affine clock phase has a gap");
        const int64_t count=std::min(phase.duration_ns,window_ns-duration);
        auto emitted=phase;emitted.start_ns-=epoch;emitted.duration_ns=count;result.push_back(emitted);
        phase.state=phase.state.advance(count*1e-9L,phase.jerk);
        phase.start_ns+=count;phase.duration_ns-=count;
        if(phase.duration_ns==0) ++cursor.phase;
        duration+=count;cursor.emitted_ns+=count;
    }
    if(result.size()>UINT32_MAX-cursor.first_stage) throw std::length_error("Affine stage index overflow");
    cursor.first_stage+=static_cast<uint32_t>(result.size());
    return result;
}
bool affine_finished(const AffineJerkTiming& prepared,const AffineJerkCursor& cursor) {
    return cursor.next_block==prepared.blocks.size() && cursor.phase==cursor.active.size();
}
mk_time_stage affine_clock_stage(const motionkit::ClockSCurveSegment& phase,double origin,int64_t epoch) {
    mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.start_ns=epoch+phase.start_ns;
    stage.duration_ns=phase.duration_ns;stage.start_s=origin+static_cast<double>(phase.state.position);
    stage.speed=static_cast<double>(phase.state.velocity);stage.acceleration=static_cast<double>(phase.state.acceleration);
    stage.jerk=static_cast<double>(phase.jerk);return stage;
}

// Preflight and publication use the same window partition, source conversion,
// halo retirement and final-tail construction. No future trajectories are kept.
AffineShapedWindow affine_shaped_window(const AffineJerkTiming& prepared,AffineJerkCursor& next,
        double origin,const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulse_count,
        bool clocked_final_rest,int64_t window_ns) {
    const auto epoch=next.emitted_ns;
    auto context=std::move(next.shaping_history);
    if(window_ns<=shaper.tailNs())throw std::length_error("Shaping window lacks clock room for its tail");
    const auto phases=affine_window_phases(prepared,next,window_ns-shaper.tailNs(),budget/(impulse_count+1));
    if(phases.empty())throw std::logic_error("Shaping source produced an empty moving window");
    for(const auto& phase:phases)context.push_back(affine_clock_stage(phase,origin,epoch));
    if(context.size()>budget)throw std::length_error("Shaping source context budget exhausted");
    const bool final=affine_finished(prepared,next);
    if(final && next.emitted_ns>INT64_MAX-shaper.tailNs())throw std::length_error("Shaping tail exceeds clock range");
    auto stages=shaper.filter(context,epoch,next.emitted_ns+(final?shaper.tailNs():0),final,budget,
        final && clocked_final_rest);
    if(stages.size()>UINT32_MAX-next.shaped_first_stage)throw std::length_error("Shaping stage index overflow");
    next.shaped_first_stage+=static_cast<uint32_t>(stages.size());
    const auto oldest=std::max<int64_t>(0,next.emitted_ns-shaper.tailNs());
    auto retain=std::find_if(context.begin(),context.end(),[&](const mk_time_stage& stage){return stage.start_ns+stage.duration_ns>oldest;});
    next.shaping_history.assign(retain,context.end());
    return {epoch,final,std::move(context),std::move(stages)};
}
double raw_stage_peak_speed(const mk_time_stage& stage) {
    const double duration=stage.duration_ns*1e-9;
    double peak=std::max(stage.speed,stage_velocity(stage,duration));
    if(stage.snap==0 && stage.crackle==0) {
        if(stage.jerk!=0) {
            const double at=-stage.acceleration/stage.jerk;
            if(at>0 && at<duration)peak=std::max(peak,stage_velocity(stage,at));
        }
    } else {
        Poly acceleration{stage.acceleration,stage.jerk*duration,
            stage.snap*duration*duration/2,stage.crackle*duration*duration*duration/6};
        double scale=0;for(double value:acceleration)scale=std::max(scale,std::abs(value));
        if(scale>0)for(double& value:acceleration)value/=scale;
        for(double at:roots(acceleration))if(at>0 && at<1)
            peak=std::max(peak,stage_velocity(stage,at*duration));
    }
    return peak;
}
bool shaping_speed_fits(const std::vector<mk_time_stage>& context,double bound,mk_timing_report* report) {
    for(const auto& stage:context) {
        const auto peak=raw_stage_peak_speed(stage);
        if(!std::isfinite(peak) || peak>bound) {
            if(report) {report->joint=UINT32_MAX;report->derivative=1;report->value=peak;report->limit=bound;}
            return false;
        }
    }
    return true;
}

long double source_position_at(const AffineShapedWindow& window,long double time,double origin) {
    if(time<0)return origin;
    const auto& source=window.context;
    const auto end=source.back().start_ns+source.back().duration_ns;
    if(time>=end) {
        if(time>end && !window.final)throw std::logic_error("Shaping transport needs future source context");
        return end_s(source.back());
    }
    auto at=std::upper_bound(source.begin(),source.end(),time,
        [](long double value,const mk_time_stage& stage){return value<stage.start_ns;});
    if(at==source.begin())throw std::logic_error("Shaping transport lost its source halo");
    const auto& stage=*std::prev(at);const long double t=(time-stage.start_ns)*1e-9L;
    return stage.start_s+t*(stage.speed+t*(stage.acceleration/2.L+t*(stage.jerk/6.L+
        t*(stage.snap/24.L+t*stage.crackle/120.L))));
}
struct ShapingTransport {std::vector<double> begin,end,guard_begin,guard_end;};
ShapingTransport shaping_transport(const std::vector<mk_path_sample>& samples,const AffineJerkTiming& prepared,
        const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulses,double source_speed) {
    PathProfilePhase profile("affine_shaping_transport");
    std::vector<double> left(samples.size()),right(samples.size());size_t knot=1;
    left.front()=right.front()=samples.front().s;
    auto cursor=AffineJerkCursor{};
    while(!affine_finished(prepared,cursor)) {
        auto window=affine_shaped_window(prepared,cursor,samples.front().s,shaper,budget,impulses);
        for(const auto& stage:window.stages) {
            const double finish=end_s(stage);
            while(knot+1<samples.size() && samples[knot].s<=finish) {
                const auto tau=inverse_stage_time(stage,samples[knot].s);
                const long double time=window.epoch+stage.start_ns+static_cast<long double>(tau)*1e9L;
                left[knot]=std::min(samples[knot].s,static_cast<double>(source_position_at(window,time-shaper.tailNs(),samples.front().s)));
                right[knot]=std::max(samples[knot].s,static_cast<double>(source_position_at(window,time-shaper.firstDelayNs(),samples.front().s)));
                ++knot;
            }
        }
    }
    if(knot+1!=samples.size())throw std::logic_error("Shaping law did not cross every original path knot");
    left.back()=right.back()=samples.back().s;
    ShapingTransport result;
    // Guard one executable clock cell, not a whole impulse window at global V.
    // Actual raw V is checked again before retirement.
    const double guard=source_speed*1e-9;
    for(size_t span=0;span+1<samples.size();++span) {
        const auto lo=std::clamp(left[span],samples.front().s,samples.back().s);
        const auto hi=std::clamp(right[span+1],samples.front().s,samples.back().s);
        result.begin.push_back(lo);result.end.push_back(hi);
        result.guard_begin.push_back(std::max(samples.front().s,std::nextafter(lo-guard,-std::numeric_limits<double>::infinity())));
        result.guard_end.push_back(std::min(samples.back().s,std::nextafter(hi+guard,std::numeric_limits<double>::infinity())));
    }
    return result;
}
std::vector<motionkit::SCurveLimits> shaping_boxes(const std::vector<mk_path_sample>& samples,
        const AffineJerkTiming& original,const std::vector<double>& tolerances,double speed) {
    std::vector<motionkit::SCurveLimits> result;SpanCache cache;
    for(size_t span=0;span+1<samples.size();++span) {
        cache.load(samples,span,tolerances);motionkit::AffinePieceBounds bounds;
        const long double h=samples[span+1].s-samples[span].s;
        for(uint32_t joint=0;joint<samples.front().joint_count;++joint)
            bounds.rows.push_back({path_derivative_bound(cache.poly[joint],1,h),path_derivative_bound(cache.poly[joint],2,h),
                path_derivative_bound(cache.poly[joint],3,h),{original.velocity[joint],original.acceleration[joint],original.jerk[joint]}});
        auto box=bounds.initialEnvelope(original.caps.empty() || original.caps[span]==0 ? speed:std::min(speed,original.caps[span]));
        if(original.clock_reserve) {
            // Shaping transports source phases across neighbouring geometry.
            // Its replacement boxes must retain the publication clock claims,
            // just as they retain the original operating drive claims.
            const auto& reserve=*original.clock_reserve;
            const long double keep=1-reserve.margin-512*std::numeric_limits<double>::epsilon();
            motionkit::SCurvePathEnvelope envelope;
            for(size_t joint=0;joint<bounds.rows.size();++joint) {
                auto d=bounds.rows[joint];
                if(d.first==0 && d.second==0 && d.third==0)continue;
                d.limits={reserve.physical.max_velocity[joint]*keep,
                    reserve.physical.max_acceleration[joint]*keep,reserve.physical.max_jerk[joint]*keep};
                envelope.rows.push_back({d,0,0,reserve.first,reserve.second});
            }
            if(!envelope.fits(box)) {
                long double low=0,high=1;
                auto dilated=[&](long double r) {return motionkit::SCurveLimits{
                    box.velocity*r,box.acceleration*r*r,box.jerk*r*r*r};};
                for(int iteration=0;iteration<80;++iteration) {
                    const auto middle=low+(high-low)/2;
                    if(!(middle>low && middle<high))break;
                    if(envelope.fits(dilated(middle)))low=middle;else high=middle;
                }
                box=dilated(low*(1-128*std::numeric_limits<long double>::epsilon()));
                if(!(low>0) || !envelope.fits(box))throw std::length_error("Shaping clock reserve has no feasible box");
            }
        }
        result.push_back(box);
    }
    return result;
}
bool shaping_source_fits(const AffineJerkTiming& prepared,double origin,const motionkit::ShapingEnvelopeGrid& grid,
        const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulses) {
    PathProfilePhase profile("affine_shaping_source_admission");
    auto cursor=AffineJerkCursor{};size_t span=0;
    auto fits=[](long double value,long double bound){return value<=bound*(1+64*std::numeric_limits<double>::epsilon());};
    while(!affine_finished(prepared,cursor)) {
        const auto phases=affine_window_phases(prepared,cursor,AFFINE_WINDOW_NS-shaper.tailNs(),budget/(impulses+1));
        for(const auto& phase:phases) {
            const auto stage=affine_clock_stage(phase,origin);
            const double finish=end_s(stage);
            while(span+1<grid.bounds.size() && grid.knots[span+1]<stage.start_s)++span;
            for(size_t current=span;current<grid.bounds.size() && grid.knots[current]<=finish;++current) {
                const auto lo=std::max(stage.start_s,grid.knots[current]),hi=std::min(finish,grid.knots[current+1]);
                if(lo>hi)continue;
                const auto t0=inverse_stage_time(stage,lo),t1=inverse_stage_time(stage,hi);
                long double v=std::max(stage_velocity(stage,t0),stage_velocity(stage,t1));
                if(stage.jerk!=0) {const double t=-stage.acceleration/stage.jerk;
                    if(t>t0 && t<t1)v=std::max(v,static_cast<long double>(stage_velocity(stage,t)));}
                const long double a=std::max(std::abs(stage.acceleration+stage.jerk*t0),std::abs(stage.acceleration+stage.jerk*t1));
                const auto& box=grid.bounds[current];
                if(!fits(v,box.velocity) || !fits(a,box.acceleration) || !fits(std::abs(stage.jerk),box.jerk))return false;
            }
        }
    }
    return true;
}
std::unique_ptr<AffineTiming> plan_shaping_boxes(const AffineJerkTiming& original,const motionkit::ShapingEnvelopeGrid& grid) {
    auto result=std::make_unique<AffineTiming>();result->jerk=std::make_unique<AffineJerkTiming>();auto& prepared=*result->jerk;
    for(size_t span=0;span<grid.bounds.size();++span) {
        const auto& box=grid.bounds[span];
        if(!prepared.blocks.empty() && prepared.blocks.back().limits.velocity==box.velocity &&
                prepared.blocks.back().limits.acceleration==box.acceleration && prepared.blocks.back().limits.jerk==box.jerk)
            prepared.blocks.back().distance+=grid.knots[span+1]-grid.knots[span];
        else prepared.blocks.push_back({grid.knots[span+1]-grid.knots[span],box});
    }
    prepared.junctions=motionkit::jerkLimitedJunctionSpeeds(prepared.blocks,0,0);
    for(const auto& block:prepared.blocks)prepared.profile_controls.push_back(block.limits);
    prepared.velocity=original.velocity;prepared.acceleration=original.acceleration;prepared.jerk=original.jerk;prepared.caps=original.caps;
    prepared.clock_reserve=original.clock_reserve;
    return result;
}
std::unique_ptr<AffineTiming> prepare_joint_shaping(const std::vector<mk_path_sample>& samples,const AffineJerkTiming& original,
        const std::vector<double>& tolerances,const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulses,
        double source_speed,uint32_t passes) {
    auto candidate=std::make_unique<AffineTiming>();candidate->jerk=std::make_unique<AffineJerkTiming>(original);
    if(shaper.firstDelayNs()==shaper.tailNs())return candidate; // exact shift needs no joint transport refinement
    const auto boxes=shaping_boxes(samples,original,tolerances,source_speed);
    std::vector<double> knots;for(const auto& point:samples)knots.push_back(point.s);
    std::vector<double> retained_begin,retained_end;
    for(uint32_t pass=0;pass<passes;++pass) {
        const auto transport=shaping_transport(samples,*candidate->jerk,shaper,budget,impulses,source_speed);
        const auto required=motionkit::shapingEnvelopeGrid(knots,boxes,transport.begin,transport.end);
        const bool fits=shaping_source_fits(*candidate->jerk,samples.front().s,required,shaper,budget,impulses);
        if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_SHAPING_REFINEMENT pass=%u fits=%u blocks=%zu\n",pass,fits,candidate->jerk->blocks.size());
        if(fits)return candidate;
        if(retained_begin.empty()) {retained_begin=transport.guard_begin;retained_end=transport.guard_end;}
        else for(size_t i=0;i<retained_begin.size();++i) {
            retained_begin[i]=std::min(retained_begin[i],transport.guard_begin[i]);
            retained_end[i]=std::max(retained_end[i],transport.guard_end[i]);
        }
        if(pass+1<passes)candidate=plan_shaping_boxes(original,motionkit::shapingEnvelopeGrid(knots,boxes,retained_begin,retained_end));
    }
    throw std::length_error("Joint-aware shaping refinement budget exhausted");
}

// A monotone polynomial stage crosses each authored distance knot once. Check
// velocity at both sides of every crossing and at all interior extrema, rather
// than assuming a lagged scalar law still obeys the source's local feed caps.
bool affine_feed_caps(const std::vector<mk_path_sample>& samples,const std::vector<double>& caps,
        const std::vector<mk_time_stage>& stages,mk_timing_report* report) {
    if(caps.empty())return true;
    for(const auto& stage:stages) {
        const double duration=stage.duration_ns*1e-9;
        Poly acceleration{stage.acceleration,stage.jerk*duration,
            stage.snap*duration*duration/2,stage.crackle*duration*duration*duration/6};
        double scale=0;for(double value:acceleration)scale=std::max(scale,std::abs(value));
        if(scale>0)for(double& value:acceleration)value/=scale;
        const auto stationary=roots(acceleration);
        const double finish=end_s(stage);
        auto at=std::lower_bound(samples.begin(),samples.end(),stage.start_s,
            [](const mk_path_sample& point,double value){return point.s<value;});
        size_t span=at==samples.begin()?0:static_cast<size_t>(at-samples.begin()-1);
        for(;span<caps.size() && samples[span].s<=finish;++span) {
            const double cap=caps[span];if(cap==0)continue;
            const double begin=std::max(stage.start_s,samples[span].s);
            const double end=std::min(finish,samples[span+1].s);
            if(begin>end)continue;
            const double lo=inverse_stage_time(stage,begin),hi=inverse_stage_time(stage,end);
            double maximum=std::max(stage_velocity(stage,lo),stage_velocity(stage,hi));
            for(double root:stationary)if(root*duration>=lo && root*duration<=hi)
                maximum=std::max(maximum,stage_velocity(stage,root*duration));
            const double magnitude=std::abs(stage.speed)+duration*(std::abs(stage.acceleration)+
                duration*(std::abs(stage.jerk)/2+duration*(std::abs(stage.snap)/6+duration*std::abs(stage.crackle)/24)));
            const double roundoff=64*std::numeric_limits<double>::epsilon()*std::max(cap,magnitude);
            if(!std::isfinite(maximum) || maximum>cap+roundoff) {
                if(report) {report->joint=UINT32_MAX;report->derivative=1;
                    report->value=maximum;report->limit=cap;}
                return false;
            }
        }
    }
    return true;
}

// A feed revision need not regenerate a first block that already obeys its
// new cap and reaches the same future junction. Retain its clocked raw phases;
// ordinary lowering and the complete continuation certificate still own output.
// Endpoint comparisons only select a candidate within the existing one-tick
// clock allocation. They do not admit a trajectory or relax physical limits.
bool retained_feed_prefix(const PathSourceContext& source,int64_t anchor,double target_s,double target_v,
        const motionkit::SCurveLimits& admission,const std::vector<double>& caps,
        uint32_t budget,std::vector<mk_time_stage>& result) {
    if(source.raw.empty() || target_s> end_s(source.raw.back()))return false;
    double seconds=0;
    if(!inverse_time(source.raw,target_s,seconds) || !std::isfinite(seconds) ||
            seconds<0 || seconds>=static_cast<double>(INT64_MAX)/1e9)return false;
    const int64_t finish=std::llround(seconds*1e9);
    if(finish<=anchor || finish>source.raw.back().start_ns+source.raw.back().duration_ns)return false;
    std::vector<mk_time_stage> candidate;
    for(const auto& original:source.raw) {
        const int64_t begin=std::max(anchor,original.start_ns),
            end=std::min(finish,original.start_ns+original.duration_ns);
        if(begin>=end)continue;
        if(original.snap!=0 || original.crackle!=0 || candidate.size()==budget)return false;
        auto stage=original;
        stage.start_ns=begin-anchor;stage.duration_ns=end-begin;
        stage.start_s=stage_s(original,begin);stage.speed=stage_speed(original,begin);
        stage.acceleration=stage_acceleration(original,begin);
        if(raw_stage_peak_speed(stage)>admission.velocity ||
                std::max(std::abs(stage.acceleration),std::abs(stage_acceleration(stage,stage.start_ns+stage.duration_ns)))>
                    admission.acceleration || std::abs(stage.jerk)>admission.jerk)return false;
        candidate.push_back(stage);
    }
    if(candidate.empty() || candidate.back().start_ns+candidate.back().duration_ns!=finish-anchor ||
            !valid_law(candidate.data(),candidate.size()))return false;
    const auto& last=candidate.back();
    const double rounding=64*std::numeric_limits<double>::epsilon();
    const double position_scale=std::max(1.,std::abs(target_s));
    const double position_tolerance=std::min(1e-10*position_scale,
        static_cast<double>(1e-9L*admission.velocity)+rounding*position_scale);
    const double velocity_tolerance=std::min(1e-9*std::max(1.,std::abs(target_v)),
        static_cast<double>(1e-9L*admission.acceleration)+rounding*static_cast<double>(admission.velocity));
    const double acceleration_tolerance=static_cast<double>(1e-9L*admission.jerk)+
        rounding*static_cast<double>(admission.acceleration);
    if(std::abs(end_s(last)-target_s)>position_tolerance ||
            std::abs(stage_speed(last,finish-anchor)-target_v)>velocity_tolerance ||
            std::abs(stage_acceleration(last,finish-anchor))>acceleration_tolerance ||
            !affine_feed_caps(*source.envelope->geometry,caps,candidate,nullptr))return false;
    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
        "PROCESS_AFFINE_RETIME retained_first_block=1 stages=%zu seconds=%.17g\n",
        candidate.size(),(finish-anchor)*1e-9);
    if(std::getenv("PROCESS_PATH_PROFILE"))for(const auto& interval:source.envelope->generating) {
        if(interval.end<=candidate.front().start_s || interval.begin>=target_s)continue;
        const auto& control=source_generating_controls(source,(interval.begin+interval.end)/2);
        std::fprintf(stderr,"PROCESS_AFFINE_RETAINED_GENERATION begin=%.17Lg end=%.17Lg V=%.17Lg A=%.17Lg J=%.17Lg\n",
            interval.begin,interval.end,control.velocity,control.acceleration,control.jerk);
    }
    result=std::move(candidate);return true;
}

// Cheap source-jet rejection at scalar/geometric boundaries and bracketed
// stationary points. Endpoint-only probes miss interior curvature peaks and
// send infeasible source laws through futile interpolation refinements. Passing
// these bounded probes is not a certificate; continuous lowering owns admission.
bool stop_source_jerk_probes_fit(const std::vector<mk_path_sample>& geometry,
        const std::vector<mk_time_stage>& stages,const std::vector<double>& limits,
        const std::vector<double>& tolerances) {
    for(const auto& stage:stages) {
        // Probe inside each phase, so a clock-rounded geometry/jerk seam cannot
        // be mistaken for a longer physical violation. Short cells still go
        // through the full continuous certifier with its unchanged allocation.
        if(stage.duration_ns<=4)continue;
        const double duration=stage.duration_ns*1e-9,begin=stage.start_s,finish=end_s(stage);
        auto right=std::upper_bound(geometry.begin(),geometry.end(),begin,
            [](double s,const mk_path_sample& point){return s<point.s;});
        if(right==geometry.begin())right=geometry.begin()+1;
        if(right==geometry.end())right=std::prev(geometry.end());
        for(;right!=geometry.end();++right) {
            const auto& left=*std::prev(right);const double h=right->s-left.s;
            const double lo=left.s>begin?inverse_stage_time(stage,left.s)+2e-9:2e-9,
                hi=right->s<finish?inverse_stage_time(stage,right->s)-2e-9:duration-2e-9;
            // A geometric fragment shorter than four ticks has no interior
            // probe here. Its acceleration variation still goes through the
            // explicit clock-step policy in the ordinary continuous certifier.
            if(lo<=hi)for(uint32_t joint=0;joint<left.joint_count;++joint) {
                std::array<std::array<long double,5>,4> coefficients{};
                Small line{};
                if(affine_span(left,*right,joint,line,tolerances[joint]))coefficients[0][0]=left.first[joint];
                else {
                    const auto q=path_poly(left,*right,joint);
                    long double scale=1;
                    for(int order=1;order<=4;++order) {
                        scale*=h;
                        for(int power=order;power<=5;++power) {
                            long double value=q[power];
                            for(int n=0;n<order;++n)value*=power-n;
                            coefficients[order-1][power-order]=value/scale;
                        }
                    }
                }
                long double witness_time=0,witness_distance=0,witness_value=0;
                const auto fits=motionkit::pathJerkProbesFit(limits[joint]*(1+1e-6L),[&](long double fraction) {
                    const long double time=lo+fraction*(hi-lo),
                        travel=time*(stage.speed+time*(stage.acceleration/2+time*(stage.jerk/6+
                            time*(stage.snap/24+time*stage.crackle/120)))),
                        x=(static_cast<long double>(stage.start_s)-left.s+travel)/h,
                        v=stage.speed+time*(stage.acceleration+time*(stage.jerk/2+
                            time*(stage.snap/6+time*stage.crackle/24))),
                        a=stage.acceleration+time*(stage.jerk+time*(stage.snap/2+time*stage.crackle/6)),
                        j=stage.jerk+time*(stage.snap+time*stage.crackle/2),snap=stage.snap+time*stage.crackle;
                    long double jets[4]{};
                    for(int order=1;order<=4;++order)for(int power=5-order;power>=0;--power)
                        jets[order-1]=jets[order-1]*x+coefficients[order-1][power];
                    const auto value=jets[0]*j+3*jets[1]*v*a+jets[2]*v*v*v;
                    // Differentiate the factored chain rule; never expand a
                    // high-degree position/time composition just to find a peak.
                    const auto derivative=jets[0]*snap+4*jets[1]*v*j+3*jets[1]*a*a+
                        6*jets[2]*v*v*a+jets[3]*v*v*v*v;
                    witness_time=time;witness_distance=left.s+x*h;witness_value=value;
                    return motionkit::PathJerkJet{value,derivative};
                });
                // Rejection uses the ordinary certifier's maximum comparison
                // allowance. Passing still requires its continuous certificate.
                if(!fits) {
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_PATH_STOP_SOURCE_REJECT joint=%u phase=%lld tau=%.17Lg s=%.17Lg value=%.17Lg limit=%.17g\n",
                        joint,static_cast<long long>(stage.start_ns),witness_time,witness_distance,
                        std::abs(witness_value),limits[joint]);
                    return false;
                }
            }
            if(right->s>=finish)break;
        }
    }
    return true;
}

// All affine time-law transforms re-enter this one lowering/certification owner.
// In particular, scalar shaping may introduce snap/crackle; neither admission
// nor binding diagnostics may silently treat its stages as cubic S-curves.
std::unique_ptr<AffineTiming> lower_affine_time_stages(const std::vector<mk_path_sample>& samples,
        const AffineJerkTiming& prepared,std::vector<mk_time_stage> stages,
        const std::vector<double>& tolerances,const mk_limits& position_limits,
        const mk_trajectory_state* initial_state,int64_t initial_support_ns,
        long double* initial_jerk_scale) {
    if(initial_jerk_scale)*initial_jerk_scale=1;
    const auto& a=samples.front();
    const auto* velocity=prepared.velocity.data();const auto* acceleration=prepared.acceleration.data();
    const auto* jerk=prepared.jerk.data();const auto* caps=prepared.caps.data();
    const size_t cap_count=prepared.caps.size();
    auto result=std::make_unique<AffineTiming>();
    result->stages=std::move(stages);
    const char* profiling=std::getenv("PROCESS_PATH_PROFILE");
    const bool profile=profiling && std::strcmp(profiling,"1")==0;
    NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> law;
    const auto law_status=mk_time_law_create(result->stages.data(),result->stages.size(),&law.value);
    if(law_status!=MK_OK) {
        if(profile)std::fprintf(stderr,"PROCESS_AFFINE_FAILURE law status=%d stages=%zu\n",law_status,result->stages.size());
        if(profile)for(size_t i=0;i<result->stages.size();++i) {
            auto local=result->stages[i];local.start_ns=0;
            bool bad=!valid_law(&local,1),seam=false;
            if(!bad && i) {
                mk_time_stage pair[]{result->stages[i-1],result->stages[i]};
                pair[0].start_ns=0;pair[1].start_ns=pair[0].duration_ns;
                seam=!valid_law(pair,2);
            }
            if(bad || seam) {
                const auto& stage=result->stages[i];
                std::fprintf(stderr,"PROCESS_AFFINE_INVALID_LAW index=%zu seam=%d start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g end_v=%.17g travel=%.17g\n",
                    i,seam,static_cast<long long>(stage.start_ns),static_cast<long long>(stage.duration_ns),
                    stage.start_s,stage.speed,stage.acceleration,stage.jerk,
                    stage_speed(stage,stage.start_ns+stage.duration_ns),stage_travel(stage,stage.duration_ns*1e-9));
                if(i) {
                    const auto& before=result->stages[i-1];
                    std::fprintf(stderr,"PROCESS_AFFINE_INVALID_LAW_PREVIOUS start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g delta_s=%.17g delta_v=%.17g\n",
                        static_cast<long long>(before.start_ns),static_cast<long long>(before.duration_ns),
                        before.start_s,before.speed,before.acceleration,before.jerk,
                        stage.start_s-end_s(before),stage.speed-stage_speed(before,stage.start_ns));
                }
                break;
            }
        }
        return {};
    }
    mk_limits physical{};physical.struct_size=sizeof(physical);physical.joint_count=a.joint_count;
    copy_lowering_claims(&position_limits,physical);
    for(uint32_t joint=0;joint<a.joint_count;++joint) {
        physical.derivative_claimed[joint]=7;physical.max_velocity[joint]=velocity[joint];
        physical.max_acceleration[joint]=acceleration[joint];physical.max_jerk[joint]=jerk[joint];
    }
    const auto lower_status=lower_path_samples(samples,result->stages,tolerances,&result->trajectory.value,true,&physical,initial_state,initial_support_ns,initial_jerk_scale);
    if(lower_status!=MK_OK) {
        if(profile)std::fprintf(stderr,"PROCESS_AFFINE_FAILURE lowering status=%d stages=%zu samples=%zu\n",
            lower_status,result->stages.size(),samples.size());
        return {};
    }
    auto report_ptr=std::make_unique<mk_validation_report>();
    auto& report=*report_ptr;
    report.struct_size=sizeof(report);
    if(mk_validate(result->trajectory.value,&physical,&report)!=MK_OK ||
        report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED) return {};
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        if(report.checks[check].status!=MK_CHECK_PASSED) {
            const auto& failed=report.checks[check];
            if(profile)std::fprintf(stderr,"PROCESS_AFFINE_FAILURE certificate check=%d status=%u joint=%u value=%.17g limit=%.17g time=%.17g\n",
                check,failed.status,failed.joint,failed.value,failed.limit,failed.time_seconds);
            if(profile && failed.joint<a.joint_count) {
                const auto tick=std::llround(failed.time_seconds*1e9);
                std::fprintf(stderr,"PROCESS_AFFINE_SEAM derivative=%u tolerance=%.17g\n",failed.derivative_order,failed.tolerance);
                uint32_t count=0;mk_trajectory_segment_count(result->trajectory.value,&count);
                for(uint32_t index=0;index<count;++index) {
                    mk_segment segment{};segment.struct_size=sizeof(segment);
                    mk_trajectory_get_segment(result->trajectory.value,index,&segment);
                    if(segment.t0_ns<=tick && segment.t0_ns+segment.duration_ns>=tick) {
                        const auto& c=segment.coefficients[failed.joint].value;
                        std::fprintf(stderr,"PROCESS_AFFINE_SEAM segment=%u start=%lld duration=%lld degree=%u c=[%.17g,%.17g,%.17g,%.17g,%.17g,%.17g]\n",
                            index,static_cast<long long>(segment.t0_ns),static_cast<long long>(segment.duration_ns),segment.degree,c[0],c[1],c[2],c[3],c[4],c[5]);
                    }
                }
                for(size_t index=0;index<result->stages.size();++index) {
                    const auto& stage=result->stages[index];
                    if(stage.start_ns<=tick && stage.start_ns+stage.duration_ns>=tick)
                        std::fprintf(stderr,"PROCESS_AFFINE_SEAM stage=%zu start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g\n",
                            index,static_cast<long long>(stage.start_ns),static_cast<long long>(stage.duration_ns),stage.start_s,stage.speed,stage.acceleration,stage.jerk);
                }
                for(int delta=0;delta<2 && tick<=INT64_MAX-delta;++delta) {
                    const int64_t probe=tick+delta;
                for(const auto& stage:result->stages)if(stage.start_ns<=probe && stage.start_ns+stage.duration_ns>=probe) {
                    const long double tau=(probe-stage.start_ns)*1e-9L;
                    const long double distance=stage.start_s+tau*(stage.speed+tau*(stage.acceleration/2.L+
                        tau*(stage.jerk/6.L+tau*(stage.snap/24.L+tau*stage.crackle/120.L))));
                    const long double v=stage.speed+tau*(stage.acceleration+tau*(stage.jerk/2.L+
                        tau*(stage.snap/6.L+tau*stage.crackle/24.L)));
                    const long double acc=stage.acceleration+tau*(stage.jerk+tau*(stage.snap/2.L+tau*stage.crackle/6.L));
                    const long double j=stage.jerk+tau*(stage.snap+tau*stage.crackle/2.L);
                    auto at=std::upper_bound(samples.begin(),samples.end(),distance,
                        [](long double value,const mk_path_sample& point){return value<point.s;});
                    const size_t center=std::min(samples.size()-2,at==samples.begin()?size_t(0):static_cast<size_t>(at-samples.begin()-1));
                    for(size_t span=center?center-1:0;span<std::min(samples.size()-1,center+2);++span) {
                        auto exact=std::make_unique<SpanCache>();exact->load(samples,span,tolerances);
                        const auto& q=exact->poly[failed.joint];
                        const long double h=samples[span+1].s-samples[span].s;
                        const long double x=(distance-samples[span].s)/h;
                        long double derivative[4]{};
                        for(int order=1;order<=3;++order) {
                            for(int power=q.n-1;power>=order;--power) {
                                long double factor=1;for(int k=0;k<order;++k)factor*=power-k;
                                derivative[order]=derivative[order]*x+factor*q.c[power];
                            }
                            derivative[order]/=std::pow(h,order);
                        }
                        std::fprintf(stderr,"PROCESS_AFFINE_CHAIN tick=%lld active=%u span=%zu s0=%.17g s1=%.17g s=%.21Lg x=%.21Lg v=%.21Lg a=%.21Lg j=%.21Lg q1=%.21Lg q2=%.21Lg q3=%.21Lg joint_j=%.21Lg crossing_ns=%.21Lg\n",
                            static_cast<long long>(probe),static_cast<unsigned>(span==center),span,samples[span].s,samples[span+1].s,distance,x,v,acc,j,
                            derivative[1],derivative[2],derivative[3],
                            derivative[1]*j+3*derivative[2]*v*acc+derivative[3]*v*v*v,
                            stage.start_ns+static_cast<long double>(inverse_stage_time(stage,samples[span+1].s))*1e9L);
                    }
                }
                }
            }
            return {};
        }
    if(prepared.clock_reserve) {
        // Re-prove the actual lowered rows, including scalar shaping and
        // representation error. A planning envelope is never a substitute
        // for publication admission of the emitted coefficients.
        const auto& reserve=*prepared.clock_reserve;
        const long double keep=1-reserve.margin-512*std::numeric_limits<double>::epsilon();
        uint32_t count=0;
        if(mk_trajectory_segment_count(result->trajectory.value,&count)!=MK_OK)return {};
        for(uint32_t index=0;index<count;++index) {
            mk_segment segment{};segment.struct_size=sizeof(segment);
            motionkit::SegmentDerivativeBounds bounds;
            if(mk_trajectory_get_segment(result->trajectory.value,index,&segment)!=MK_OK ||
                    !motionkit::bound_segment_derivatives(segment,bounds))return {};
            for(uint32_t joint=0;joint<a.joint_count;++joint) {
                const auto& b=bounds[joint];
                if(b[0]==0 && b[1]==0 && b[2]==0)continue;
                if((reserve.physical.derivative_claimed[joint]&7)!=7)return {};
                const auto roundoff=1+128*std::numeric_limits<long double>::epsilon();
                const auto acceleration=(b[1]+reserve.first*b[0])*roundoff,
                    jerk=(b[2]+3*reserve.first*b[1]+reserve.second*b[0])*roundoff;
                if(b[0]>reserve.physical.max_velocity[joint]*keep ||
                        acceleration>reserve.physical.max_acceleration[joint]*keep ||
                        jerk>reserve.physical.max_jerk[joint]*keep) {
                    if(profile)std::fprintf(stderr,
                        "PROCESS_PATH_CLOCK_RESERVE_REFUSAL segment=%u joint=%u duration_ns=%lld V=%.17Lg A=%.17Lg J=%.17Lg sourceA=%.17Lg sourceJ=%.17Lg physicalV=%.17g physicalA=%.17g physicalJ=%.17g keep=%.17Lg first=%.17g second=%.17g\n",
                        index,joint,static_cast<long long>(segment.duration_ns),b[0],acceleration,jerk,b[1],b[2],
                        reserve.physical.max_velocity[joint],reserve.physical.max_acceleration[joint],reserve.physical.max_jerk[joint],
                        keep,reserve.first,reserve.second);
                    if(profile) {
                        const auto& c=segment.coefficients[joint].value;
                        std::fprintf(stderr,"PROCESS_PATH_CLOCK_RESERVE_POLYNOMIAL start_ns=%lld degree=%u c=[%.17g,%.17g,%.17g,%.17g,%.17g,%.17g]\n",
                            static_cast<long long>(segment.t0_ns),segment.degree,c[0],c[1],c[2],c[3],c[4],c[5]);
                    }
                    return {};
                }
            }
        }
    }
    auto bindings_cache_ptr=std::make_unique<SpanCache>();
    auto& bindings_cache=*bindings_cache_ptr;
    for(size_t index=0;index<result->stages.size();++index) {
        const auto& stage=result->stages[index];
        const long double t=stage.duration_ns*0.5e-9L;
        const long double v=stage_velocity(stage,t);
        const long double acc=stage.acceleration+t*(stage.jerk+t*(stage.snap/2.L+t*stage.crackle/6.L));
        const long double path_jerk=stage.jerk+t*(stage.snap+t*stage.crackle/2.L);
        const double position=stage_distance(stage,t);
        auto at=std::upper_bound(samples.begin(),samples.end(),position,
            [](double distance,const mk_path_sample& sample){return distance<sample.s;});
        const size_t span=std::min(samples.size()-2,at==samples.begin() ? size_t(0) : static_cast<size_t>(at-samples.begin()-1));
        const double cap=cap_count ? caps[span] : 0;
        double ratio=cap>0 ? std::abs(v)/cap : -1;
        mk_timing_binding binding{};binding.struct_size=sizeof(binding);binding.stage_index=index;
        binding.kind=MK_TIMING_BINDING_FEED_CAP;binding.joint=UINT32_MAX;binding.limit=cap;
        if(bindings_cache.index!=span) bindings_cache.load(samples,span,tolerances);
        for(uint32_t joint=0;joint<a.joint_count;++joint) {
            const auto& polynomial=bindings_cache.poly[joint];
            const double length=samples[span+1].s-samples[span].s,x=(position-samples[span].s)/length;
            const auto state=small_state(polynomial,length,x);
            double third=0;
            for(int power=polynomial.n-1;power>=3;--power)
                third=third*x+power*(power-1)*(power-2)*polynomial.c[power];
            third/=length*length*length;
            const long double measures[]={std::abs(state.first*v)/velocity[joint],
                std::abs(state.first*acc+state.second*v*v)/acceleration[joint],
                std::abs(state.first*path_jerk+3*state.second*v*acc+third*v*v*v)/jerk[joint]};
            const uint32_t kinds[]={MK_TIMING_BINDING_JOINT_VELOCITY,MK_TIMING_BINDING_JOINT_ACCELERATION,MK_TIMING_BINDING_JOINT_JERK};
            const double values[]={velocity[joint],acceleration[joint],jerk[joint]};
            for(int derivative=0;derivative<3;++derivative) if(measures[derivative]>ratio) {
                ratio=measures[derivative];binding.kind=kinds[derivative];binding.joint=joint;binding.limit=values[derivative];
            }
        }
        result->bindings.push_back(binding);
    }
    return result;
}
std::unique_ptr<AffineTiming> lower_affine_jerk_window(const std::vector<mk_path_sample>& samples,
        const AffineJerkTiming& prepared,const std::vector<motionkit::ClockSCurveSegment>& phases,
        const std::vector<double>& tolerances,const mk_limits& position_limits) {
    std::vector<mk_time_stage> stages;
    stages.reserve(phases.size());
    for(const auto& phase:phases)stages.push_back(affine_clock_stage(phase,samples.front().s));
    return lower_affine_time_stages(samples,prepared,std::move(stages),tolerances,position_limits);
}

} // namespace motionkit::path_internal
