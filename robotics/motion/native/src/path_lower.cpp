#include "path_internal.hpp"
#include "composition_remainder.hpp"
#include "hermite_composition_error.hpp"
#include "affine_lowering_budget.hpp"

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
#include <stdexcept>
#include <vector>

namespace motionkit::path_internal {

// The span's polynomials, kept between the intervals of one stage and the stages that share a span.
void copy_lowering_claims(const mk_limits* source,mk_limits& target) {
    if(!source)return;
    target.executor_time_resolution_ns=source->executor_time_resolution_ns;
    target.jerk_clock_step_window_ns=source->jerk_clock_step_window_ns;
    std::copy_n(source->acceleration_step_allocation,source->joint_count,target.acceleration_step_allocation);
    for(uint32_t joint=0;joint<target.joint_count;++joint) {
        target.position_claimed[joint]=source->position_claimed[joint];
        target.position_lower[joint]=source->position_lower[joint];
        target.position_upper[joint]=source->position_upper[joint];
    }
}

// An authored sample needs its own integer-clock anchor when geometry or the
// feed limit changes. Consecutive spans representing exactly the same affine
// function share a clock region: forcing every redundant sample onto a separate
// nanosecond duration creates unnecessary acceleration corrections on tiny spans.
// All authored samples remain in the path and in lowering/binding lookup tables.
bool timing_anchor_required(const std::vector<mk_path_sample>& samples,
                            const std::vector<double>& caps, std::size_t index) {
    if (index == 0 || index + 1 == samples.size()) return true;
    if (caps[index-1] != caps[index]) return true;
    const double before = samples[index].s - samples[index-1].s;
    const double after = samples[index+1].s - samples[index].s;
    for (uint32_t joint = 0; joint < samples[index].joint_count; ++joint) {
        const Small left = small_hermite(samples[index-1], samples[index], joint);
        const Small right = small_hermite(samples[index], samples[index+1], joint);
        for (int power = 2; power < 6; ++power)
            if (left.c[power] != 0.0 || right.c[power] != 0.0) return true;
        if (left.c[1] / before != right.c[1] / after) return true;
    }
    return false;
}

// Translate and normalize the same distance polynomial onto one lowering interval.
void normalized_distance(const mk_time_stage& stage,int64_t begin,double duration,
        double origin,double scale,double (&out)[6]) {
    const double tau=static_cast<double>(begin-stage.start_ns)*1e-9;
    out[0]=(stage_s(stage,begin)-origin)/scale;
    out[1]=stage_speed(stage,begin)*duration/scale;
    out[2]=0.5*stage_acceleration(stage,begin)*duration*duration/scale;
    out[3]=(stage.jerk+tau*(stage.snap+tau*stage.crackle/2))*std::pow(duration,3)/(6*scale);
    out[4]=(stage.snap+tau*stage.crackle)*std::pow(duration,4)/(24*scale);
    out[5]=stage.crackle*std::pow(duration,5)/(120*scale);
}

// Enclose the actual overlap on the integer clock, rather than compare a
// neighbouring geometric polynomial over the whole candidate. The interval
// Horner signs make uncertain roots widen the bracket, including near rest.
std::pair<int64_t,int64_t> lowering_overlap(const mk_time_stage& stage,
        double begin_s,double end_s,int64_t begin_ns,int64_t end_ns) {
    using V=motionkit::hermite_error_detail::Value;
    const V unit{1e-9L,V::rounding*1e-9L};
    const auto fraction=[](long double denominator) {
        return V{1/denominator,V::rounding/denominator};
    };
    const auto half=V{static_cast<long double>(end_ns-begin_ns)/2,0}*unit;
    const auto middle=V{static_cast<long double>(begin_ns-stage.start_ns),0}*unit+half;
    const V range{middle.center,V::outward(middle.radius+half.magnitude())};
    // Clock admission permits tiny backward endpoint motion when a stop
    // rounds beyond its continuous zero. Only restrict a proof after proving
    // monotonicity on this candidate; an inconclusive interval keeps the old
    // whole-domain proof and cannot exclude a returning geometric crossing.
    auto velocity=V{stage.crackle,0}*fraction(24);
    velocity=velocity*range+V{stage.snap,0}*fraction(6);
    velocity=velocity*range+V{stage.jerk,0}*fraction(2);
    velocity=velocity*range+V{stage.acceleration,0};
    velocity=velocity*range+V{stage.speed,0};
    if(velocity.center<velocity.radius)return {begin_ns,end_ns};
    auto distance=[&](int64_t tick,double boundary) {
        const V seconds=V{static_cast<long double>(tick-stage.start_ns),0}*
            unit;
        V result=V{stage.crackle,0}*fraction(120);
        result=result*seconds+V{stage.snap,0}*fraction(24);
        result=result*seconds+V{stage.jerk,0}*fraction(6);
        result=result*seconds+V{stage.acceleration,0}*fraction(2);
        result=result*seconds+V{stage.speed,0};
        return result*seconds+(V{stage.start_s,0}-V{boundary,0});
    };
    auto low=begin_ns,high=end_ns;
    while(high-low>1) {
        const auto middle=low+(high-low)/2;
        const auto value=distance(middle,begin_s);
        if(value.center < -value.radius)low=middle;else high=middle;
    }
    const auto first=low;
    low=begin_ns;high=end_ns;
    while(high-low>1) {
        const auto middle=low+(high-low)/2;
        const auto value=distance(middle,end_s);
        if(value.center > value.radius)high=middle;else low=middle;
    }
    return {first,high};
}

struct LoweringProfileCounts {
    uint64_t attempts=0,emitted=0,approximated=0,geometry_refinements=0,
        derivative_refinements=0,derivative_checks=0,checks_on_geometry_rejects=0,nanosecond_segments=0;
    uint64_t hermite_checks=0,geometry_refinements_jerk=0,geometry_refinements_acceleration=0,position_refinements=0;
    std::array<uint64_t,MK_MAX_JOINTS> first_unproved_row{};
};
bool append_interval(const std::vector<mk_path_sample> &path, SpanCache &cache,
                     const mk_time_stage &stage, int64_t t0, int64_t t1,
                     const std::vector<double>& tolerances, mk_trajectory_handle trajectory,
                     uint32_t depth, const mk_limits* physical_limits = nullptr,
                     LoweringProfileCounts* statistics = nullptr) {
    if (t1 <= t0) return true;
    if(statistics)++statistics->attempts;
    const double s0 = stage_s(stage, t0), s1 = stage_s(stage, t1);
    auto found = std::upper_bound(path.begin(), path.end(), 0.5 * (s0 + s1),
        [](double value, const mk_path_sample &sample) { return value < sample.s; });
    // A stationary clock tail can sit exactly at the final path point.
    // Use the adjacent polynomial there, as for a rounded geometric crossing.
    const size_t index=static_cast<size_t>(std::clamp<std::ptrdiff_t>(
        found-path.begin()-1,0,static_cast<std::ptrdiff_t>(path.size()-2)));
    if (cache.index != index) cache.load(path, index, tolerances);
    const auto &a = path[index], &b = path[index + 1];
    const double duration = static_cast<double>(t1 - t0) * 1e-9;
    const double v0 = stage_speed(stage, t0), v1 = stage_speed(stage, t1);
    const double ds = cache.materialized ? 1.0 : b.s - a.s;
    double normalized_s[6];
    normalized_distance(stage,t0,duration,a.s,ds,normalized_s);
    double duration_power[6];
    for (int i = 0; i < 6; ++i) duration_power[i] = std::pow(duration, i);

    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.t0_ns = t0;
    segment.duration_ns = t1 - t0;
    segment.degree = 5;
    segment.joint_count = a.joint_count;
    double worst = 0.0;
    bool geometry_failure=false;
    auto record_error=[&](double bound,double tolerance) {
        // Admission compares the original values: a rounded ratio may equal
        // one even when a bound is just above its budget.
        geometry_failure=geometry_failure || !(bound<=tolerance);
        worst=std::max(worst,bound/tolerance);
    };
    bool approximated = false;
    uint32_t proof_joint=UINT32_MAX;
    std::optional<motionkit::CompositionRemainder> remainder;
    std::optional<motionkit::HermiteCompositionError> hermite_error;
    for (uint32_t joint = 0; joint < a.joint_count && !geometry_failure; ++joint) {
        proof_joint=joint;
        const double tolerance=tolerances[joint];
        const Small &authored = cache.poly[joint];
        // The published polynomial owns the initial P/V/A. Transport its
        // small interpolation residual over a fixed, certified support;
        // adaptive subdivision must not squeeze that residual into fewer ticks.
        if(cache.initial_state && t0==cache.initial_ns && !cache.initial_end_ns) {
            // Maximise the residual's support while reserving half the room
            // left after its initial position error for ordinary approximation.
            // Its degree-five Bernstein
            // controls are p, p+vH/5, p+2vH/5+aH^2/20, 0,0,0. The monotone
            // absolute bound below therefore certifies this allocation without
            // depending on the first (possibly tiny) shaping-phase boundary.
            auto initial_residual=[&](uint32_t row) {
                const auto state=small_state(cache.poly[row],ds,normalized_s[0]);
                const auto& owner=*cache.initial_state;
                const double reference[]={state.position,state.first*v0,
                    state.second*v0*v0+state.first*stage_acceleration(stage,t0)},
                    published[]={owner.position[row],owner.velocity[row],owner.acceleration[row]};
                bool differs=false;
                std::array<long double,3> residual{};
                for(int order=0;order<3;++order) {
                    residual[order]=static_cast<long double>(published[order])-reference[order];
                    differs=differs || std::abs(residual[order])>
                        motionkit::endpoint_roundoff(reference[order],published[order]);
                }
                return differs?residual:std::array<long double,3>{};
            };
            long double support=static_cast<long double>(cache.initial_support_limit_ns-cache.initial_ns)*1e-9L;
            for(uint32_t row=0;row<a.joint_count;++row) {
                const auto residual=initial_residual(row);
                const long double p=std::abs(residual[0]),v=std::abs(residual[1]),acc=std::abs(residual[2]),
                    reserve=(tolerances[row]-p)*.5L,b=.4L*v,c=.05L*acc;
                if(reserve<=0) {
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_AFFINE_INITIAL_RESIDUAL row=%u p=%.17Lg v=%.17Lg a=%.17Lg tolerance=%.17g cell_ns=%lld limit_ns=%lld\n",
                        row,p,v,acc,tolerances[row],static_cast<long long>(t1-t0),
                        static_cast<long long>(cache.initial_support_limit_ns-cache.initial_ns));
                    // No support can put an already out-of-budget initial
                    // position inside this certificate. In particular, do not
                    // squeeze its correction into the first clock cell.
                    return false;
                }
                if(c>0)support=std::min(support,2*reserve/(b+std::sqrt(b*b+4*c*reserve)));
                else if(b>0)support=std::min(support,reserve/b);
            }
            cache.initial_end_ns=cache.initial_ns+std::max<int64_t>(1,
                static_cast<int64_t>(std::min<long double>(cache.initial_support_limit_ns-cache.initial_ns,std::floor(support*1e9L))));
            const long double h=static_cast<long double>(cache.initial_end_ns-cache.initial_ns)*1e-9L;
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_AFFINE_INITIAL_SUPPORT ticks=%lld\n",
                static_cast<long long>(cache.initial_end_ns-cache.initial_ns));
            for(uint32_t row=0;row<a.joint_count;++row) {
                const auto residual=initial_residual(row);
                const long double p=residual[0],v=residual[1]*h,acc=residual[2]*h*h;
                cache.initial_correction[row]={p,v,acc/2,-10*p-6*v-1.5L*acc,
                    15*p+8*v+1.5L*acc,-6*p-3*v-.5L*acc};
            }
        }
        if(cache.initial_end_ns>t0 && cache.initial_end_ns<t1)
            return append_interval(path,cache,stage,t0,cache.initial_end_ns,tolerances,trajectory,depth+1,physical_limits,statistics) &&
                append_interval(path,cache,stage,cache.initial_end_ns,t1,tolerances,trajectory,depth+1,physical_limits,statistics);
        const bool owns_start=cache.initial_end_ns && t0<cache.initial_end_ns &&
            std::any_of(cache.initial_correction[joint].begin(),cache.initial_correction[joint].end(),
                [](long double value){return value!=0;});
        std::array<long double,6> local_correction{};
        double correction_bound=0;
        if(owns_start) {
            const long double x=static_cast<long double>(t0-cache.initial_ns)/
                    (cache.initial_end_ns-cache.initial_ns),
                scale=static_cast<long double>(t1-t0)/(cache.initial_end_ns-cache.initial_ns);
            long double scale_power=1;
            for(int m=0;m<6;++m) {
                long double value=0,binomial=1,power=1;
                for(int k=m;k<6;++k) {
                    value+=cache.initial_correction[joint][k]*binomial*power;
                    binomial*=static_cast<long double>(k+1)/(k+1-m);power*=x;
                }
                local_correction[m]=value*scale_power;
                correction_bound+=static_cast<double>(std::abs(local_correction[m]));
                scale_power*=scale;
            }
        }
        if (cache.exact[joint] && !owns_start) {
            const Small fit = small_compose(authored, normalized_s, 6);
            for (int i = 0; i < 6; ++i) segment.coefficients[joint].value[i] = fit.c[i] / duration_power[i];
            continue;
        }
        const bool higher_law=stage.jerk!=0 || stage.snap!=0 || stage.crackle!=0;
        const Small composed = small_compose(authored, normalized_s, higher_law ? 6 : 11);
        if(higher_law && !remainder) remainder.emplace(normalized_s);
        const double bounded_tail=higher_law ? remainder->bound(authored.c,authored.n) : 0;
        double position_tail=bounded_tail, velocity_tail=6*bounded_tail/duration,
            acceleration_tail=30*bounded_tail/(duration*duration);
        for (int i=6;i<composed.n;++i) {
            position_tail+=std::abs(composed.c[i]);
            velocity_tail+=i*std::abs(composed.c[i])/duration;
            acceleration_tail+=i*(i-1)*std::abs(composed.c[i])/(duration*duration);
        }
        // On a sub-tick geometric crossing, subtracting two absolute endpoint
        // positions to refit a quintic can amplify one ULP into a large false
        // acceleration. Use the directly composed polynomial when its omitted
        // tail is below representation roundoff in position AND both derivatives.
        // Use the certificate's arithmetic precision in each derivative's
        // units. A unit-sized floor can silently discard a tiny coordinate's
        // whole velocity/acceleration and create a false non-C2 phase join.
        if (position_tail<=motionkit::endpoint_roundoff(composed.c[0]) &&
                velocity_tail<=motionkit::endpoint_roundoff(composed.c[1]/duration) &&
                acceleration_tail<=motionkit::endpoint_roundoff(2*composed.c[2]/(duration*duration))) {
            for (int i=0;i<6;++i) segment.coefficients[joint].value[i]=
                static_cast<double>(composed.c[i]+local_correction[i])/duration_power[i];
            approximated=approximated || owns_start;
            record_error(position_tail+correction_bound,tolerance);
            continue;
        }
        approximated = true;
        const long double u0=normalized_s[0];
        long double delta_u=0;
        for(int k=1;k<6;++k)delta_u+=normalized_s[k];
        const long double u1=u0+delta_u;
        const auto left = small_state(authored, ds, static_cast<double>(u0));
        const auto right = small_state(authored, ds, static_cast<double>(u1));
        // Compute the endpoint displacement without subtracting absolute
        // positions. A nearly stationary row at a large offset otherwise turns
        // one position ULP into fictitious high-order acceleration coefficients.
        long double at_left=authored.c[authored.n-1],divided=0;
        for(int k=authored.n-2;k>=0;--k) {
            divided=divided*u1+at_left;
            at_left=at_left*u0+authored.c[k];
        }
        // Absolute s endpoints can round equal on a nanosecond ramp from
        // rest. Retain the increment from the local time polynomial even
        // when adding it to u0 also loses precision.
        const long double position=left.position;
        const long double displacement=delta_u*divided;
        const long double lv=left.first*v0*duration,
            la=(left.second*v0*v0+left.first*stage_acceleration(stage,t0))*duration*duration,
            rv=right.first*v1*duration,
            ra=(right.second*v1*v1+right.first*stage_acceleration(stage,t1))*duration*duration;
        const long double d=displacement-lv-la/2,e=rv-lv-la,f=ra-la;
        Poly fit={static_cast<double>(position),static_cast<double>(lv),static_cast<double>(la/2),
            static_cast<double>(10*d-4*e+f/2),static_cast<double>(-15*d+7*e-f),
            static_cast<double>(6*d-3*e+f/2)};
        for(int i=0;i<6;++i)fit[i]=static_cast<double>(fit[i]+local_correction[i]);
        for (size_t i = 0; i < fit.size(); ++i)
            segment.coefficients[joint].value[i] = fit[i] / duration_power[i];
        if(higher_law) {
            double cheap=bounded_tail;
            for(int k=0;k<composed.n;++k)cheap+=std::abs(composed.c[k]-(k<6?fit[k]:0));
            if(cheap<=tolerance) {record_error(cheap,tolerance);continue;}
            if(!hermite_error)hermite_error.emplace(normalized_s,duration);
            if(statistics)++statistics->hermite_checks;
            record_error(hermite_error->bound(authored.c,authored.n,
                segment.coefficients[joint].value,bounded_tail),tolerance);
            continue;
        }
        // The truncated composition and its Taylor remainder are independent of the endpoint fit.
        const Small &full = composed;
        double residual[11] = {};
        double bound = bounded_tail;
        for (int i = 0; i < full.n; ++i) {
            residual[i] = full.c[i] - (i < 6 ? fit[static_cast<size_t>(i)] : 0.0);
            bound += std::abs(residual[i]);
        }
        // On [0,1] a polynomial stays within the sum of its coefficients' magnitudes: when that is within the
        // tolerance there is no need to isolate its extrema (nearly every stage of a fine path).
        if (bound <= tolerance) { record_error(bound,tolerance); continue; }
        // The fit matches the path's position, velocity and acceleration at both ends of the interval, so the residual
        // is x^3 (1 - x)^3 g(x) (at most g / 64) plus rounding: bounded by its quotient, it needs no extrema either
        // unless the quotient is large (a stage that cuts a tight curve in one piece).
        {
            const double divisor[7] = {0.0, 0.0, 0.0, 1.0, -3.0, 3.0, -1.0};
            double rest[11];
            std::copy(residual, residual + 11, rest);
            double quotient_sum = 0.0;
            for (int k = 10; k >= 6; --k) {
                const double q = rest[k] / divisor[6];
                quotient_sum += std::abs(q);
                for (int j = 0; j <= 6; ++j) rest[k - 6 + j] -= q * divisor[j];
            }
            double remainder_sum = 0.0;
            for (int k = 0; k < 6; ++k) remainder_sum += std::abs(rest[k]);
            const double hull = quotient_sum / 64.0 + remainder_sum;
            if (hull <= tolerance) { record_error(hull,tolerance); continue; }
        }
        const Poly extremum(residual, residual + full.n);
        record_error(std::abs(eval(extremum, 0.5)),tolerance);
        for (double root : roots(derivative(extremum)))
            record_error(std::abs(eval(extremum, root)),tolerance);
    }
    // A geometric sample usually falls between integer ticks. Clamping a
    // fitted endpoint to that sample creates a position correction over a tiny
    // interval and an artificial acceleration spike. Instead extrapolate the
    // selected polynomial and certify against every actual span it overlaps.
    auto overlap=std::upper_bound(path.begin(),path.end(),s0,
        [](double value,const mk_path_sample& sample){return value<sample.s;});
    size_t other=overlap==path.begin() ? 0 : static_cast<size_t>(overlap-path.begin()-1);
    for (;other+1<path.size() && path[other].s<s1 && !geometry_failure;++other) {
        if (other==index) continue;
        const double length=cache.materialized ? 1.0 : path[other+1].s-path[other].s;
        double normalized[6];
        normalized_distance(stage,t0,duration,path[other].s,length,normalized);
        const auto [begin,end]=lowering_overlap(stage,path[other].s,path[other+1].s,t0,t1);
        const motionkit::CompositionRemainder overlap_remainder(normalized);
        const motionkit::HermiteCompositionError overlap_error(normalized,duration,
            static_cast<long double>(begin-t0)/(t1-t0),static_cast<long double>(end-begin)/(t1-t0));
        for (uint32_t joint=0;joint<a.joint_count && !geometry_failure;++joint) {
            proof_joint=joint;
            const double tolerance=tolerances[joint];
            Small authored{};
            if(cache.materialized) {
                const auto& source=(*cache.materialized)[other];authored.n=source.degree+1;
                for(uint32_t k=0;k<=source.degree;++k)authored.c[k]=source.coefficients[joint].value[k];
            } else if (!affine_span(path[other],path[other+1],joint,authored,tolerance))
                authored=small_hermite(path[other],path[other+1],joint);
            if(statistics)++statistics->hermite_checks;
            const auto bound=overlap_error.bound(authored.c,authored.n,segment.coefficients[joint].value,
                overlap_remainder.bound(authored.c,authored.n));
            record_error(bound,tolerance);
        }
    }
    bool derivative_failure = false,position_failure=false;
    // A candidate already rejected by the geometry proof must be subdivided
    // regardless of its derivatives. Certify derivatives only for a candidate
    // that can actually be emitted; final trajectory certification is unchanged.
    if (physical_limits && approximated && !geometry_failure) {
        if(statistics) {
            ++statistics->derivative_checks;
            if(geometry_failure)++statistics->checks_on_geometry_rejects;
        }
        // A position-accurate Hermite fit can overshoot a saturated derivative.
        // Refine only these representations, using the same exact continuous
        // validator as the final trajectory, without changing any clock stage.
        auto local = segment; local.t0_ns = 0;
        if(!cache.certification_candidate)
            cache.certification_candidate=std::make_unique<motionkit::Trajectory>(segment.joint_count);
        else cache.certification_candidate->clear();
        if (!cache.certification_candidate->append(local)) {
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE candidate append t0=%lld t1=%lld\n",
                static_cast<long long>(t0),static_cast<long long>(t1));
            return false;
        }
        auto report=std::make_unique<mk_validation_report>(); report->struct_size = sizeof(*report);
        if (motionkit::validate(*cache.certification_candidate,*physical_limits,*report)!=MK_OK) {
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE candidate validation t0=%lld t1=%lld\n",
                static_cast<long long>(t0),static_cast<long long>(t1));
            return false;
        }
        position_failure=report->checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED;
        derivative_failure = report->checks[MK_CHECK_VELOCITY].status==MK_CHECK_FAILED ||
            report->checks[MK_CHECK_ACCELERATION].status==MK_CHECK_FAILED ||
            report->checks[MK_CHECK_JERK].status==MK_CHECK_FAILED;
        const auto& failed_jerk=report->checks[MK_CHECK_JERK];
        if(failed_jerk.status==MK_CHECK_FAILED && failed_jerk.joint<a.joint_count &&
                cache.initial_state && cache.initial_end_ns>t0 && cache.exact[failed_jerk.joint]) {
            // This row is a directly composed degree-five polynomial, including
            // its fixed-support C2 correction. Subdivision cannot repair a true
            // derivative excess; return its analytic reserve to the planner.
            const auto joint=failed_jerk.joint;
            const auto& c=cache.initial_correction[joint];
            const long double h=(cache.initial_end_ns-cache.initial_ns)*1e-9L;
            const long double b0=6*c[3],b1=b0+12*c[4],b2=b0+24*c[4]+60*c[5];
            const long double correction=std::max({std::abs(b0),std::abs(b1),std::abs(b2)})/(h*h*h);
            const long double limit=physical_limits->max_jerk[joint];
            if(correction>0 && limit>correction)
                cache.initial_jerk_scale=std::min(cache.initial_jerk_scale,1-correction/limit);
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                "PROCESS_AFFINE_INITIAL_JERK_RESERVE joint=%u bound=%.17Lg scale=%.17Lg\n",
                joint,correction,cache.initial_jerk_scale);
            return false;
        }
        if((derivative_failure || position_failure) && (depth>=40 || t1-t0<2) && std::getenv("PROCESS_PATH_PROFILE")) {
            for(auto check:{MK_CHECK_POSITION,MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK}) {
                const auto& item=report->checks[check];
                if(item.status!=MK_CHECK_FAILED || item.joint>=a.joint_count)continue;
                std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE check=%d joint=%u value=%.17g limit=%.17g t0=%lld t1=%lld s0=%.17g s1=%.17g span=%zu exact=%u spanStart=%.17g spanEnd=%.17g stageStart=%lld stageS=%.17g stageV=%.17g stageA=%.17g stageJ=%.17g coefficients=",
                    check,item.joint,item.value,item.limit,static_cast<long long>(t0),static_cast<long long>(t1),
                    s0,s1,index,cache.exact[item.joint]?1u:0u,a.s,b.s,static_cast<long long>(stage.start_ns),
                    stage.start_s,stage.speed,stage.acceleration,stage.jerk);
                for(unsigned k=0;k<6;++k)std::fprintf(stderr,"%.17g,",segment.coefficients[item.joint].value[k]);
                std::fprintf(stderr," pathCoefficients=");
                for(int k=0;k<cache.poly[item.joint].n;++k)std::fprintf(stderr,"%.17g,",cache.poly[item.joint].c[k]);
                std::fprintf(stderr,"\n");
            }
        }
    }
    if (geometry_failure || derivative_failure || position_failure) {
        if(statistics) {
            if(geometry_failure)++statistics->geometry_refinements;
            if(geometry_failure) {
                if(proof_joint<a.joint_count)++statistics->first_unproved_row[proof_joint];
                if(stage.jerk!=0 || stage.snap!=0 || stage.crackle!=0)++statistics->geometry_refinements_jerk;
                else ++statistics->geometry_refinements_acceleration;
            }
            if(derivative_failure)++statistics->derivative_refinements;
            if(position_failure)++statistics->position_refinements;
        }
        if (depth >= 40 || t1 - t0 < 2) {
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                "PROCESS_AFFINE_LOWER_FAILURE geometry_ratio=%.17g derivative=%u t0=%lld t1=%lld\n",
                worst,derivative_failure?1u:0u,static_cast<long long>(t0),static_cast<long long>(t1));
            return false;
        }
        const int64_t middle = t0 + (t1 - t0) / 2;
        return append_interval(path, cache, stage, t0, middle, tolerances, trajectory, depth + 1, physical_limits,statistics) &&
            append_interval(path, cache, stage, middle, t1, tolerances, trajectory, depth + 1, physical_limits,statistics);
    }
    const auto appended=mk_trajectory_append_segment(trajectory,&segment);
    if(statistics && appended==MK_OK) {
        ++statistics->emitted;
        if(approximated)++statistics->approximated;
        if(t1-t0==1)++statistics->nanosecond_segments;
    }
    if(appended!=MK_OK && std::getenv("PROCESS_PATH_PROFILE")) {
        int64_t previous=0;mk_trajectory_duration_ns(trajectory,&previous);
        std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE append status=%d previousEnd=%lld t0=%lld t1=%lld stageStart=%lld stageDuration=%lld\n",
            appended,static_cast<long long>(previous),static_cast<long long>(t0),static_cast<long long>(t1),
            static_cast<long long>(stage.start_ns),static_cast<long long>(stage.duration_ns));
    }
    return appended==MK_OK;
}

mk_result lower_path_samples(const std::vector<mk_path_sample>& samples,
        const std::vector<mk_time_stage>& stages, const std::vector<double>& tolerances,
        mk_trajectory_handle* out_trajectory, bool subrange, const mk_limits* physical_limits,
        const mk_trajectory_state* initial_state,int64_t initial_support_ns,
        long double* initial_jerk_scale,const std::vector<mk_segment>* materialized) {
    if(initial_jerk_scale)*initial_jerk_scale=1;
    if (initial_support_ns<0)return MK_ERROR_INVALID_ARGUMENT;
    if (!out_trajectory || tolerances.size()!=samples.front().joint_count ||
            std::any_of(tolerances.begin(),tolerances.end(),[](double v){return !std::isfinite(v) || v<=0;}))
        return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    LoweringProfileCounts statistics;
    const auto* profileValue=std::getenv("PROCESS_PATH_PROFILE");
    const bool profile=profileValue && std::strcmp(profileValue,"1")==0;
    try {
        if (subrange ? (stages.front().start_s < samples.front().s-1e-10 ||
                end_s(stages.back()) > samples.back().s+1e-8) :
                (std::abs(samples.front().s - stages.front().start_s) > 1e-10 ||
                 std::abs(samples.back().s - end_s(stages.back())) > 1e-8))
            return MK_ERROR_INVALID_ARGUMENT;
        NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> owner;
        auto& trajectory = owner.value;
        auto cache = std::make_unique<SpanCache>();
        cache->materialized=materialized;
        if(initial_state) {
            if(initial_state->joint_count!=samples.front().joint_count)return MK_ERROR_INVALID_ARGUMENT;
            cache->initial_state=*initial_state;cache->initial_ns=stages.front().start_ns;
            cache->initial_support_limit_ns=stages.back().start_ns+stages.back().duration_ns;
            if(initial_support_ns>0)cache->initial_support_limit_ns=std::min(cache->initial_support_limit_ns,
                cache->initial_ns+std::min(initial_support_ns,INT64_MAX-cache->initial_ns));
        }
        auto result = mk_trajectory_create(samples.front().joint_count, &trajectory);
        if (result != MK_OK) return result;
        for (const auto &stage : stages) {
            std::vector<int64_t> knots{stage.start_ns,
                stage.start_ns + stage.duration_ns};
            const double stage_end = end_s(stage);
            for (auto at = std::upper_bound(samples.begin(), samples.end(), stage.start_s,
                     [](double value, const mk_path_sample &sample) { return value < sample.s; });
                 at != samples.end() && at->s < stage_end; ++at) {
                const auto &sample = *at;
                const size_t index=static_cast<size_t>(at-samples.begin());
                bool affine_join=!materialized && index>0 && index+1<samples.size();
                for(uint32_t joint=0;affine_join && joint<sample.joint_count;++joint) {
                    Small left{},right{};
                    affine_join=affine_span(samples[index-1],sample,joint,left,tolerances[joint]) &&
                        affine_span(sample,samples[index+1],joint,right,tolerances[joint]) &&
                        samples[index-1].first[joint]==sample.first[joint];
                }
                // Redundant affine samples do not change the geometry. The
                // existing overlap bound still checks every original span;
                // drift beyond tolerance forces adaptive subdivision there.
                if(affine_join) continue;
                const double tau=inverse_stage_time(stage,sample.s);
                const auto offset=std::clamp<int64_t>(std::llround(tau*1e9),0,stage.duration_ns);
                knots.push_back(stage.start_ns+offset);
            }
            if(cache->initial_end_ns>stage.start_ns &&
                    cache->initial_end_ns<stage.start_ns+stage.duration_ns)knots.push_back(cache->initial_end_ns);
            std::sort(knots.begin(), knots.end());
            knots.erase(std::unique(knots.begin(), knots.end()), knots.end());
            for (size_t i = 1; i < knots.size(); ++i) {
                if (!append_interval(samples, *cache, stage, knots[i - 1], knots[i],
                    tolerances, trajectory, 0, physical_limits,profile?&statistics:nullptr)) {
                    if(initial_jerk_scale)*initial_jerk_scale=cache->initial_jerk_scale;
                    return MK_ERROR_GENERATION;
                }
            }
        }
        if(profile) {
            size_t cells=0;
            for(const auto& stage:stages)if(stage.duration_ns==1)++cells;
            std::fprintf(stderr,"PROCESS_PATH_LOWER_COUNTS {\"stages\":%zu,\"clock_cells\":%zu,\"attempts\":%llu,\"emitted\":%llu,\"approximated\":%llu,\"geometry_refinements\":%llu,\"derivative_refinements\":%llu,\"derivative_checks\":%llu,\"checks_on_geometry_rejects\":%llu,\"nanosecond_segments\":%llu,\"hermite_checks\":%llu,\"geometry_refinements_jerk\":%llu,\"geometry_refinements_acceleration\":%llu,\"position_refinements\":%llu}\n",
                stages.size(),cells,static_cast<unsigned long long>(statistics.attempts),
                static_cast<unsigned long long>(statistics.emitted),static_cast<unsigned long long>(statistics.approximated),
                static_cast<unsigned long long>(statistics.geometry_refinements),static_cast<unsigned long long>(statistics.derivative_refinements),
                static_cast<unsigned long long>(statistics.derivative_checks),static_cast<unsigned long long>(statistics.checks_on_geometry_rejects),
                static_cast<unsigned long long>(statistics.nanosecond_segments),static_cast<unsigned long long>(statistics.hermite_checks),
                static_cast<unsigned long long>(statistics.geometry_refinements_jerk),static_cast<unsigned long long>(statistics.geometry_refinements_acceleration),
                static_cast<unsigned long long>(statistics.position_refinements));
            std::fprintf(stderr,"PROCESS_PATH_LOWER_ROWS [");
            for(uint32_t joint=0;joint<samples.front().joint_count;++joint)
                std::fprintf(stderr,"%s%llu",joint?",":"",static_cast<unsigned long long>(statistics.first_unproved_row[joint]));
            std::fprintf(stderr,"]\n");
        }
        *out_trajectory = owner.release();
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
}

} // namespace motionkit::path_internal

using namespace motionkit::path_internal;

extern "C" {

mk_result MK_CALL mk_path_lower(mk_path_handle path, mk_time_law_handle law,
                                 double tolerance, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory || !std::isfinite(tolerance) || tolerance <= 0.0)
        return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    try {
        // Immutable snapshots keep the source alive after its handle retires.
        // Only registry lookup holds the global lock.
        std::shared_ptr<const std::vector<mk_path_sample>> samples;
        std::shared_ptr<Law> timed;
        {
            std::lock_guard lock(mutex);
            const auto p = paths.find(path.id);
            const auto l = laws.find(law.id);
            if (p == paths.end() || l == laws.end()) return MK_ERROR_INVALID_HANDLE;
            samples = p->second;
            timed = l->second;
        }
        return lower_path_samples(*samples, timed->stages, std::vector<double>(samples->front().joint_count,tolerance), out_trajectory);
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
}


mk_result MK_CALL mk_trajectory_retime(mk_trajectory_handle source,mk_time_law_handle clock,
        double tolerance,mk_trajectory_handle* out_trajectory) {
    if(!out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id=0;
    if(!std::isfinite(tolerance) || tolerance<=0)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<Law> law;
        {
            std::lock_guard lock(mutex);const auto found=laws.find(clock.id);
            if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
            law=found->second;
        }
        // Ruckig scalar phases are cubic. Never expand the degree-15
        // composition: use the common bounded degree-five lowerer.
        for(const auto& stage:law->stages)
            if(stage.snap!=0 || stage.crackle!=0)return MK_ERROR_UNSUPPORTED;
        uint32_t count=0,joints=0;
        auto status=mk_trajectory_segment_count(source,&count);if(status!=MK_OK)return status;
        status=mk_trajectory_joint_count(source,&joints);if(status!=MK_OK)return status;
        if(!count)return MK_ERROR_INVALID_ARGUMENT;
        std::vector<mk_segment> segments(count);
        std::vector<mk_path_sample> samples(count+1);
        int64_t end=0;
        for(uint32_t i=0;i<count;++i) {
            auto& segment=segments[i];segment.struct_size=sizeof(segment);
            status=mk_trajectory_get_segment(source,i,&segment);if(status!=MK_OK)return status;
            if(segment.t0_ns!=end || segment.duration_ns<=0 || segment.degree>5 ||
                    segment.joint_count!=joints || end>INT64_MAX-segment.duration_ns)
                return MK_ERROR_INVALID_ARGUMENT;
            auto& sample=samples[i];sample.struct_size=sizeof(sample);
            sample.joint_count=joints;sample.s=static_cast<double>(end)*1e-9;
            end+=segment.duration_ns;
            if(i && !(sample.s>samples[i-1].s))return MK_ERROR_LIMIT;
        }
        samples.back().struct_size=sizeof(mk_path_sample);samples.back().joint_count=joints;
        samples.back().s=static_cast<double>(end)*1e-9;
        if(!(samples.back().s>samples[count-1].s))return MK_ERROR_LIMIT;
        return lower_path_samples(samples,law->stages,std::vector<double>(joints,tolerance),
            out_trajectory,true,nullptr,nullptr,0,nullptr,&segments);
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
}

mk_result MK_CALL mk_affine_lowering_budgets(const double* inverse,const double* forward,
        uint32_t coefficient_count,double cartesian,double auxiliary,
        double* out_tolerances,uint32_t joint_count) {
    if(!inverse || !forward || !out_tolerances || joint_count==0 || joint_count>MK_MAX_JOINTS ||
            coefficient_count!=3*joint_count) return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::vector<std::array<double,3>> a(joint_count),b(joint_count);
        for(uint32_t joint=0;joint<joint_count;++joint)for(uint32_t axis=0;axis<3;++axis) {
            a[joint][axis]=inverse[3*joint+axis];b[joint][axis]=forward[3*joint+axis];
        }
        const auto budgets=motionkit::affineLoweringBudgets(a,b,cartesian,auxiliary);
        std::copy(budgets.begin(),budgets.end(),out_tolerances);
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::invalid_argument&) {return MK_ERROR_INVALID_ARGUMENT;}
}

} // extern "C"
