#ifndef MOTIONKIT_SCURVE_PROFILE_HPP
#define MOTIONKIT_SCURVE_PROFILE_HPP

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
#include <stdexcept>
#include <vector>

namespace motionkit {
struct SCurveLimits {
    long double velocity, acceleration, jerk;
    void validate() const {
        if (!(velocity>0) || !(acceleration>0) || !(jerk>0) ||
                !std::isfinite(velocity) || !std::isfinite(acceleration) || !std::isfinite(jerk))
            throw std::invalid_argument("S-curve limits must be finite and positive");
    }
};
struct SCurveState {
    long double position=0, velocity=0, acceleration=0;
    SCurveState advance(long double time, long double jerk) const {
        return {position+time*(velocity+time*(acceleration/2+time*jerk/6)),
            velocity+time*(acceleration+time*jerk/2),acceleration+time*jerk};
    }
};
struct SCurveSegment {
    long double start, duration, jerk;
    SCurveState state;
};
struct SCurveProfile {
    std::vector<SCurveSegment> segments;
    SCurveState end;
    long double duration=0;
    long double peak_velocity=0,cruise_duration=0;
};
struct SCurveBlock {
    long double distance;
    SCurveLimits limits;
};
inline void requirePathSpeed(long double speed, const SCurveLimits& limits) {
    if (!std::isfinite(speed) || speed<0 || speed>limits.velocity)
        throw std::invalid_argument("S-curve boundary speed exceeds its forward velocity envelope");
}
// Symmetric jerk/acceleration/jerk transition, with zero endpoint acceleration.
// Its speed is symmetric in time, hence distance = mean endpoint speed * time.
inline long double speedTransitionDuration(long double from, long double to, const SCurveLimits& limits) {
    limits.validate();requirePathSpeed(from,limits);requirePathSpeed(to,limits);
    const long double change=std::abs(to-from);
    if (change<=limits.acceleration*limits.acceleration/limits.jerk)
        return 2*std::sqrt(change/limits.jerk);
    return change/limits.acceleration+limits.acceleration/limits.jerk;
}
inline long double speedTransitionDistance(long double from, long double to, const SCurveLimits& limits) {
    return (from+to)*speedTransitionDuration(from,to,limits)/2;
}
// Used in both directions of look-ahead: forward reachability and backward
// braking are the same zero-acceleration transition with time reversed.
inline long double reachableJerkLimitedSpeed(long double distance, long double initial,
        const SCurveLimits& limits) {
    limits.validate();requirePathSpeed(initial,limits);
    if (!std::isfinite(distance) || distance<0)
        throw std::invalid_argument("S-curve reachability requires nonnegative finite travel");
    if(distance==0)return initial;
    if (speedTransitionDistance(initial,limits.velocity,limits)<=distance) return limits.velocity;
    long double lower=initial,upper=limits.velocity;
    // A fixed iteration count loses relative accuracy when travel puts the
    // reachable speed many orders below its ceiling. Adjacent floats terminate
    // the bracket for every supported scale.
    for (;;) {
        const long double middle=lower+(upper-lower)/2;
        if (middle==lower || middle==upper) break;
        if (speedTransitionDistance(initial,middle,limits)<=distance) lower=middle;
        else upper=middle;
    }
    return lower;
}
// Only junction speeds are retained; a streaming owner can construct each
// block profile lazily after looking through the next window's slow spots.
inline std::vector<long double> jerkLimitedJunctionSpeeds(const std::vector<SCurveBlock>& blocks,
        long double from, long double to, const std::vector<long double>& junctionCaps = {}) {
    if (blocks.empty()) throw std::invalid_argument("S-curve look-ahead needs blocks");
    requirePathSpeed(from,blocks.front().limits);requirePathSpeed(to,blocks.back().limits);
    if(!junctionCaps.empty() && junctionCaps.size()!=blocks.size()+1)
        throw std::invalid_argument("S-curve junction caps must cover every boundary");
    for(auto cap:junctionCaps) if(!std::isfinite(cap) || cap<0)
        throw std::invalid_argument("S-curve junction caps must be finite and nonnegative");
    std::vector<long double> speeds(blocks.size()+1);
    for (size_t i=0;i<blocks.size();++i) {
        blocks[i].limits.validate();
        if (!std::isfinite(blocks[i].distance) || blocks[i].distance<=0)
            throw std::invalid_argument("S-curve blocks need positive finite travel");
        speeds[i]=i==0 ? blocks[i].limits.velocity :
            std::min(blocks[i-1].limits.velocity,blocks[i].limits.velocity);
    }
    if(!junctionCaps.empty()) for(size_t i=0;i<blocks.size();++i) speeds[i]=std::min(speeds[i],junctionCaps[i]);
    speeds.back()=to;
    if(!junctionCaps.empty() && to>junctionCaps.back())
        throw std::invalid_argument("S-curve exit exceeds its junction cap");
    for (size_t i=blocks.size();i>0;--i)
        speeds[i-1]=std::min(speeds[i-1],
            reachableJerkLimitedSpeed(blocks[i-1].distance,speeds[i],blocks[i-1].limits));
    if (from>speeds.front()) throw std::invalid_argument("S-curve entry is not rest-feasible downstream");
    speeds.front()=from;
    for (size_t i=0;i<blocks.size();++i)
        speeds[i+1]=std::min(speeds[i+1],
            reachableJerkLimitedSpeed(blocks[i].distance,speeds[i],blocks[i].limits));
    if (speeds.back()<to) throw std::invalid_argument("S-curve exit is unreachable from its entry");
    return speeds;
}
// Forward-only seven-segment block profile; zero-duration phases are omitted.
// This numerical candidate has not yet been placed on the executor clock.
// Publication still requires the shared polynomial lowering/certification chain.
inline SCurveProfile makeSCurve(long double distance, long double from, long double to,
        const SCurveLimits& limits) {
    limits.validate();requirePathSpeed(from,limits);requirePathSpeed(to,limits);
    if (!std::isfinite(distance) || distance<0)
        throw std::invalid_argument("S-curve travel must be finite and nonnegative");
    if (speedTransitionDistance(from,to,limits)>distance)
        throw std::invalid_argument("S-curve block is shorter than its boundary transition");
    SCurveProfile result;result.end.velocity=from;result.peak_velocity=from;
    if(distance==0) {
        if(from!=to)throw std::invalid_argument("Zero S-curve travel cannot change speed");
        return result;
    }
    auto travel=[&](long double peak) {
        return speedTransitionDistance(from,peak,limits)+speedTransitionDistance(peak,to,limits);
    };
    long double lower=std::max(from,to),upper=limits.velocity;
    const bool atVelocityCeiling=travel(upper)<=distance;
    if (atVelocityCeiling) lower=upper;
    else {
        if(from==0 && to==0) {
            // A rest-to-rest profile has a cubic jerk-only solution, or a
            // quadratic solution once its acceleration plateau is reached.
            // This only seeds the numerical bracket: the same travel predicate
            // and adjacent-representable termination below remain authoritative.
            const auto ramp=std::cbrt(distance/(2*limits.jerk));
            const auto tj=limits.acceleration/limits.jerk;
            const auto estimate=limits.jerk*ramp<=limits.acceleration ? limits.jerk*ramp*ramp :
                2*distance/(tj+std::sqrt(tj*tj+4*distance/limits.acceleration));
            if(std::isfinite(estimate) && estimate>0) {
                // A search enclosure, not a physical-limit reserve. If rounding
                // fails to bracket the root, retain the original full bracket.
                const auto margin=256*std::numeric_limits<long double>::epsilon();
                const auto lo=std::max(lower,std::nextafter(estimate*(1-margin),0.L));
                const auto hi=std::min(upper,std::nextafter(estimate*(1+margin),upper));
                if(lo<hi && travel(lo)<=distance && travel(hi)>distance) {lower=lo;upper=hi;}
            }
        }
        // Use the same scale-complete termination as the reachability solve.
        for (;;) {
            const long double middle=lower+(upper-lower)/2;
            if (middle==lower || middle==upper) break;
            if (travel(middle)<=distance) lower=middle;else upper=middle;
        }
    }
    const long double peak=lower;
    result.peak_velocity=peak;
    auto append=[&](long double duration,long double jerk) {
        if (duration<=0) return;
        if(!result.segments.empty() && result.segments.back().jerk==jerk)
            result.segments.back().duration+=duration;
        else result.segments.push_back({result.duration,duration,jerk,result.end});
        const auto& last=result.segments.back();
        result.end=last.state.advance(last.duration,jerk);
        result.duration=last.start+last.duration;
    };
    auto transition=[&](long double start,long double finish) {
        const long double change=std::abs(finish-start);
        const long double ramp=std::min(limits.acceleration/limits.jerk,std::sqrt(change/limits.jerk));
        const long double plateau=std::max(0.0L,change/limits.acceleration-ramp);
        const long double sign=finish>=start ? 1 : -1;
        append(ramp,sign*limits.jerk);append(plateau,0);append(ramp,-sign*limits.jerk);
    };
    transition(from,peak);
    if (peak>0) {
        const auto travelled=travel(peak),remaining=std::max(0.0L,distance-travelled);
        // A root below the velocity ceiling has no mathematical cruise.
        // Do not turn its arithmetic distance residual into another jerk
        // boundary. Use the stored double-state precision, with no unit-sized
        // floor: a tiny move consisting entirely of cruise must remain intact.
        const long double epsilon=64*std::numeric_limits<double>::epsilon();
        const auto roundoff=epsilon*std::abs(distance)+epsilon*std::abs(travelled);
        if(atVelocityCeiling || remaining>roundoff) {
            result.cruise_duration=remaining/peak;
            append(result.cruise_duration,0);
        }
    }
    transition(peak,to);
    return result;
}
// A shared conservative box can span a geometric boundary without forcing
// scalar acceleration to zero there. Keep all mandatory rests and the already
// admitted outer speeds. A stack makes accepted coalescences amortized linear.
struct SCurveCoalescence {
    size_t removed;
    // Each retained block covers [boundaries[i], boundaries[i+1]) original
    // pieces, without reconstructing indices from floating-point distances.
    std::vector<size_t> boundaries;
};
inline SCurveCoalescence coalesceJerkLimitedBlocks(std::vector<SCurveBlock>& blocks,
        std::vector<long double>& junctions,std::vector<long double>& caps) {
    if(junctions.size()!=blocks.size()+1 || caps.size()!=junctions.size())
        throw std::invalid_argument("Coalescence needs every boundary speed and cap");
    std::vector<SCurveBlock> result;result.reserve(blocks.size());
    std::vector<long double> speeds{junctions.front()},stops{caps.front()},durations;
    speeds.reserve(junctions.size());stops.reserve(caps.size());durations.reserve(blocks.size());
    const auto original=blocks.size();
    std::vector<size_t> boundaries{0};boundaries.reserve(blocks.size()+1);
    for(size_t i=0;i<blocks.size();++i) {
        boundaries.push_back(i+1);
        result.push_back(blocks[i]);speeds.push_back(junctions[i+1]);stops.push_back(caps[i+1]);
        durations.push_back(makeSCurve(blocks[i].distance,junctions[i],junctions[i+1],blocks[i].limits).duration);
        while(result.size()>=2) {
            const auto left=result.size()-2,right=left+1;
            if(stops[left+1]==0)break;
            const auto& a=result[left];const auto& b=result[right];
            const SCurveLimits limits{std::min(a.limits.velocity,b.limits.velocity),
                std::min(a.limits.acceleration,b.limits.acceleration),std::min(a.limits.jerk,b.limits.jerk)};
            if(speeds[left]>limits.velocity || speeds[right+1]>limits.velocity)break;
            const auto distance=a.distance+b.distance;
            if(speedTransitionDistance(speeds[left],speeds[right+1],limits)>distance)break;
            const auto duration=makeSCurve(distance,speeds[left],speeds[right+1],limits).duration;
            const auto previous=durations[left]+durations[right];
            if(!(duration<previous*(1-64*std::numeric_limits<long double>::epsilon())))break;
            result[left]={distance,limits};durations[left]=duration;
            result.pop_back();durations.pop_back();
            speeds[left+1]=speeds.back();speeds.pop_back();
            stops[left+1]=stops.back();stops.pop_back();
            boundaries[left+1]=boundaries.back();boundaries.pop_back();
        }
    }
    blocks=std::move(result);junctions=std::move(speeds);caps=std::move(stops);
    return {original-blocks.size(),std::move(boundaries)};
}

// Bounds of this particular zero-endpoint-acceleration profile, not a box of
// arbitrary reachable states. Velocity extrema occur at phase endpoints or
// a=0; acceleration is affine within a phase. Keep the generating controls
// separate from these bounds and from the safe look-ahead/stopping envelope.
inline SCurveLimits finiteSCurveBounds(const SCurveProfile& profile,const SCurveLimits& controls) {
    long double velocity=0,acceleration=0,jerk=0;
    for(const auto& phase:profile.segments) {
        auto include=[&](long double t) {
            const auto state=phase.state.advance(t,phase.jerk);
            velocity=std::max(velocity,std::abs(state.velocity));
            acceleration=std::max(acceleration,std::abs(state.acceleration));
        };
        include(0);include(phase.duration);
        if(phase.jerk!=0) {
            const auto stationary=-phase.state.acceleration/phase.jerk;
            if(stationary>0 && stationary<phase.duration)include(stationary);
        }
        jerk=std::max(jerk,std::abs(phase.jerk));
    }
    const auto reserve=1+64*std::numeric_limits<long double>::epsilon();
    return {std::min(controls.velocity,velocity*reserve),
        std::min(controls.acceleration,acceleration*reserve),jerk};
}

struct ClockSCurveSegment {
    int64_t start_ns, duration_ns;
    long double jerk;
    SCurveState state;
};
struct ClockSCurveProfile {
    std::vector<ClockSCurveSegment> segments;
    SCurveState end;
    int64_t duration_ns=0;
};
// Exact-stop affine blocks admit a closed-form integer-clock construction.
// Round the symmetric ramp, acceleration plateau and cruise upward, then solve
// peak = distance/(transition_time+cruise_time). All three derivative magnitudes
// decrease: no endpoint correction or empirical limit reserve is required.
inline ClockSCurveProfile makeRestSCurveOnClock(long double distance,const SCurveLimits& limits) {
    const auto continuous=makeSCurve(distance,0,0,limits);
    ClockSCurveProfile result;
    if (distance==0) return result;
    long double ramp=0,plateau=0,cruise=0;
    for(const auto& segment:continuous.segments) {
        if(segment.jerk>0 && segment.state.acceleration==0 && ramp==0) ramp=segment.duration;
        if(segment.jerk==0 && segment.state.acceleration>0) plateau=segment.duration;
        if(segment.jerk==0 && segment.state.acceleration==0) cruise=segment.duration;
    }
    auto ticks=[](long double seconds) -> int64_t {
        const long double count=std::ceil(seconds*1e9L);
        if(!std::isfinite(count) || count>std::numeric_limits<int64_t>::max()/8)
            throw std::invalid_argument("S-curve duration exceeds the integer clock");
        return static_cast<int64_t>(count);
    };
    int64_t r=std::max<int64_t>(1,ticks(ramp));
    const int64_t p=ticks(plateau),c=ticks(cruise);
    const long double P=p*1e-9L,C=c*1e-9L;
    long double peak,jerk;
    for(;;++r) {
        const long double R=r*1e-9L;
        peak=distance/(2*R+P+C);jerk=peak/(R*(R+P));
        // A peak root rounded below an exact tick can leave a last-bit excess.
        // Increasing the ramp monotonically decreases all three magnitudes.
        if(peak<=limits.velocity && jerk*R<=limits.acceleration && jerk<=limits.jerk)break;
    }
    auto append=[&](int64_t duration,long double control) {
        if(duration==0) return;
        if(!result.segments.empty() && result.segments.back().jerk==control)
            result.segments.back().duration_ns+=duration;
        else result.segments.push_back({result.duration_ns,duration,control,result.end});
        const auto& last=result.segments.back();
        result.end=last.state.advance(last.duration_ns*1e-9L,control);
        result.duration_ns=last.start_ns+last.duration_ns;
    };
    append(r,jerk);append(p,0);append(r,-jerk);append(c,0);
    append(r,-jerk);append(p,0);append(r,jerk);
    return result;
}

struct AlignedSCurveCandidate {
    SCurveProfile profile;
    // Absolute integer endpoints, including an endpoint for every retained
    // phase. Only the first phase may start at a fractional reference time.
    std::vector<int64_t> phase_ends_ns;
};

// Round durations upward, then solve the acceleration amplitudes from the two
// endpoint constraints. Two-sided profiles retain zero acceleration between
// their transitions; one-sided profiles may spread a small acceleration into
// the original cruise. Admission is against the original finite peaks,
// not merely its (potentially looser) generating controls.
inline std::optional<AlignedSCurveCandidate> alignedSCurveCandidate(long double distance,
        long double from,long double to,const SCurveLimits& limits,
        const SCurveProfile& reference,long double origin) {
    const auto peak=reference.peak_velocity;
    if(peak<std::max(from,to) || peak==std::min(from,to) || !std::isfinite(origin) || origin<0)return std::nullopt;
    auto ramp=[&](long double change){return std::min(limits.acceleration/limits.jerk,std::sqrt(change/limits.jerk));};
    const auto up=ramp(peak-from),down=ramp(peak-to);
    const std::array<long double,7> original{up,std::max(0.0L,(peak-from)/limits.acceleration-up),up,
        reference.cruise_duration,down,std::max(0.0L,(peak-to)/limits.acceleration-down),down};
    std::array<long double,7> durations{};
    std::array<int64_t,7> ends{};
    int64_t tick=0;bool first=true;
    for(size_t i=0;i<original.size();++i) {
        if(original[i]==0)continue;
        const auto count=std::ceil(first?(origin+original[i])*1e9L:original[i]*1e9L);
        if(!std::isfinite(count) || count<=0 || count>std::numeric_limits<int64_t>::max()/8)
            return std::nullopt;
        auto rounded=static_cast<int64_t>(count);
        auto duration=first?rounded*1e-9L-origin:rounded*1e-9L;
        // ceil(t*1e9) can land exactly on an integer while the inverse
        // multiplication rounds a little below t. Preserve upward rounding
        // in the stored duration as well, rather than weakening admission.
        if(duration<original[i]) {
            ++rounded;duration=first?rounded*1e-9L-origin:rounded*1e-9L;
        }
        if(!first && tick>std::numeric_limits<int64_t>::max()-rounded)return std::nullopt;
        if(first)tick=rounded;else tick+=rounded;
        durations[i]=duration;
        if(durations[i]<original[i])return std::nullopt;
        ends[i]=tick;first=false;
    }
    std::array<long double,7> jerks{};
    long double v=peak;
    if(peak==from || peak==to) {
        // Keep the endpoint speed fixed. The existing cruise interval supplies
        // a third control: solve the two ramp jerks and its (usually tiny)
        // jerk together for final position, velocity and zero acceleration.
        // Plateaux retain zero jerk. A saturated transition without a cruise
        // need not have an integer-clock solution; retain the reference tail.
        if(!(durations[3]>0))return std::nullopt;
        const auto change=to-from;
        long double total=0;for(auto value:durations)total+=value;
        const std::array<size_t,3> free=peak==to?std::array<size_t,3>{0,2,3}:std::array<size_t,3>{3,4,6};
        long double starts[7]{},elapsed=0;
        for(size_t i=0;i<7;++i){starts[i]=elapsed;elapsed+=durations[i];}
        // Normalize time and velocity before solving the three endpoint
        // moments. No subtraction of large absolute path positions is used.
        long double system[3][4]{};
        for(size_t column=0;column<3;++column) {
            const auto index=free[column];
            const auto h=durations[index]/total,left=1-starts[index]/total;
            if(!(h>0))return std::nullopt;
            system[0][column]=h;
            system[1][column]=h*(left-h/2);
            system[2][column]=h*(left*left/2-left*h/2+h*h/6);
        }
        system[1][3]=1;
        system[2][3]=(distance-from*total)/(change*total);
        for(size_t column=0;column<3;++column) {
            size_t pivot=column;
            for(size_t row=column+1;row<3;++row)
                if(std::abs(system[row][column])>std::abs(system[pivot][column]))pivot=row;
            if(system[pivot][column]==0)return std::nullopt;
            for(size_t j=0;j<4;++j)std::swap(system[column][j],system[pivot][j]);
            const auto divisor=system[column][column];
            for(size_t j=column;j<4;++j)system[column][j]/=divisor;
            for(size_t row=0;row<3;++row)if(row!=column) {
                const auto multiplier=system[row][column];
                for(size_t j=column;j<4;++j)system[row][j]-=multiplier*system[column][j];
            }
        }
        for(size_t i=0;i<3;++i)jerks[free[i]]=system[i][3]*change/(total*total);
    } else {
        const auto Tu=durations[0]+durations[1]+durations[2];
        const auto Td=durations[4]+durations[5]+durations[6];
        const auto Wu=durations[1]+(durations[0]+durations[2])/2;
        const auto Wd=durations[5]+(durations[4]+durations[6])/2;
        auto moment=[](long double r,long double p,long double d) {
            return r*r/3+r*p+p*p/2+(r+p)*d/2+d*d/6;
        };
        const auto Cu=Tu-moment(durations[0],durations[1],durations[2])/Wu;
        const auto Cd=moment(durations[4],durations[5],durations[6])/Wd;
        v=(distance-from*(Tu-Cu)-to*(Td-Cd))/(Cu+Cd+durations[3]);
        if(!std::isfinite(v) || v<std::max(from,to) || v>peak)return std::nullopt;
        const auto Au=(v-from)/Wu,Ad=(v-to)/Wd;
        jerks={Au/durations[0],0,-Au/durations[2],0,-Ad/durations[4],0,Ad/durations[6]};
    }
    AlignedSCurveCandidate result;
    auto& profile=result.profile;profile.end.velocity=from;profile.peak_velocity=v;
    profile.cruise_duration=jerks[3]==0?durations[3]:0;
    long double start=origin;
    for(size_t i=0;i<durations.size();++i)if(durations[i]>0) {
        if(!std::isfinite(jerks[i]))return std::nullopt;
        profile.segments.push_back({start-origin,durations[i],jerks[i],profile.end});
        result.phase_ends_ns.push_back(ends[i]);
        profile.end=profile.end.advance(durations[i],jerks[i]);
        start=ends[i]*1e-9L;
    }
    profile.duration=start-origin;
    if(profile.duration<reference.duration || profile.duration-reference.duration>8e-9L)return std::nullopt;
    const auto old=finiteSCurveBounds(reference,limits);
    const auto arithmetic=64*std::numeric_limits<long double>::epsilon();
    if(std::abs(profile.end.position-distance)>arithmetic*(distance+old.velocity*profile.duration) ||
            std::abs(profile.end.velocity-to)>arithmetic*old.velocity ||
            std::abs(profile.end.acceleration)>arithmetic*old.acceleration)return std::nullopt;
    // The terminal ramp has a known endpoint. Evaluate it backwards from that
    // state, avoiding cancellation of the complete preceding integration at a
    // rest. Check the construction's arithmetic agreement before retaining it.
    auto& last=profile.segments.back();
    const auto anchored=SCurveState{distance,to,0}.advance(-last.duration,last.jerk);
    if(std::abs(last.state.position-anchored.position)>arithmetic*(distance+old.velocity*profile.duration) ||
            std::abs(last.state.velocity-anchored.velocity)>arithmetic*old.velocity ||
            std::abs(last.state.acceleration-anchored.acceleration)>arithmetic*old.acceleration)return std::nullopt;
    last.state=anchored;profile.end=anchored.advance(last.duration,last.jerk);
    const auto infinity=std::numeric_limits<long double>::infinity();
    const bool oneSided=peak==from || peak==to;
    // The original two-sided construction lowers its solved peak/amplitudes.
    // A one-sided solution instead proves monotonic velocity from the sign
    // of acceleration, so its exact endpoint bounds V; A and J are measured
    // without clamping them to the generating controls.
    const auto now=oneSided?finiteSCurveBounds(profile,{peak,infinity,infinity}):
        finiteSCurveBounds(profile,limits);
    if(oneSided)for(const auto& phase:profile.segments) {
        for(auto t:{0.0L,phase.duration}) {
            const auto state=phase.state.advance(t,phase.jerk);
            if((to-from)*state.acceleration < -arithmetic*old.acceleration*std::abs(to-from))return std::nullopt;
        }
    }
    if(now.velocity>old.velocity || now.acceleration>old.acceleration || now.jerk>old.jerk)return std::nullopt;
    return result;
}

// Keep one reference epoch and the sub-tick tail across look-ahead blocks.
// A jerk change inside a clock cell is integrated over that one-nanosecond
// cell; bulk intervals retain their exact cubic. Extrapolating a whole phase
// across a rounded boundary can otherwise manufacture an acceleration impulse
// when its neighbouring sub-tick ramp disappears.
// A mixed boundary cell preserves the reference jerk integral. Its control is
// a convex average of the actual overlapping reference controls, bounded by
// their peak. Generating controls on one side are not the physical constraint
// at every point of a mixed cell; callers must admit the clocked result against
// the original joint/motor rows on its actual geometry before publication.
class SCurveClockCursor {
    struct Reference {SCurveSegment phase;int64_t start_tick=-1,end_tick=-1;};
    long double time_=0,distance_=0;
    int64_t end_ns_=0;
    SCurveState final_state_{};
    std::vector<Reference> tail_;
    struct Rest {long double time,position;};
    std::vector<Rest> rests_;
    static long double clock(int64_t value) {return value*1e-9L;}
    SCurveState stateAt(long double time) const {
        if(time>=time_)return final_state_.advance(time-time_,0);
        for(auto it=tail_.rbegin();it!=tail_.rend();++it)
            if(time>=it->phase.start)return it->phase.state.advance(time-it->phase.start,it->phase.jerk);
        throw std::logic_error("S-curve clock lost its reference tail");
    }
public:
    SCurveClockCursor()=default;
    /** Start a suffix at an already executable, acceleration-zero clock
     * boundary. The prefix owns its own integer-clock phases; no floating
     * reference tail is discarded by this boundary constructor.
     */
    static SCurveClockCursor atBoundary(int64_t epoch_ns,long double position,long double velocity) {
        if(epoch_ns<0 || !std::isfinite(position) || position<0 ||
                !std::isfinite(velocity) || velocity<0)
            throw std::invalid_argument("S-curve suffix needs a finite forward clock boundary");
        SCurveClockCursor result;
        result.time_=clock(epoch_ns);result.end_ns_=epoch_ns;result.distance_=position;
        result.final_state_={position,velocity,0};
        return result;
    }
    int64_t endNs() const {return end_ns_;}
    long double referenceDuration() const {return time_;}
    long double referenceDistance() const {return distance_;}
    std::vector<ClockSCurveSegment> append(long double distance,long double from,long double to,
            const SCurveLimits& limits,bool final) {
        auto profile=makeSCurve(distance,from,to,limits);
        const auto aligned=alignedSCurveCandidate(distance,from,to,limits,profile,time_);
        if(aligned)profile=aligned->profile;
        auto rest=[&](long double time,long double position) {
            if(rests_.empty() || rests_.back().time!=time || rests_.back().position!=position)
                rests_.push_back({time,position});
        };
        if(from==0)rest(time_,distance_);
        size_t phase_index=0;
        for(auto phase:profile.segments) {
            phase.start+=time_;phase.state.position+=distance_;
            int64_t start_tick=-1,end_tick=-1;
            if(aligned) {
                if(phase_index) {
                    start_tick=aligned->phase_ends_ns[phase_index-1];
                    phase.start=clock(start_tick);
                } else if(time_==clock(end_ns_))start_tick=end_ns_;
                end_tick=aligned->phase_ends_ns[phase_index];
            }
            tail_.push_back({phase,start_tick,end_tick});++phase_index;
        }
        if(aligned)time_=clock(aligned->phase_ends_ns.back());else time_+=profile.duration;
        distance_+=distance;
        if(to==0)rest(time_,distance_);
        final_state_={distance_,to,0};
        long double ticks=time_*1e9L;
        const long double nearest=std::round(ticks);
        if(std::abs(ticks-nearest)<=16*std::numeric_limits<double>::epsilon()*std::max(1.0L,std::abs(ticks)))
            ticks=nearest;
        if(!std::isfinite(ticks) || ticks<0 || ticks>=std::numeric_limits<int64_t>::max()-1024.0L)
            throw std::invalid_argument("S-curve exceeds the integer clock");
        int64_t finish=static_cast<int64_t>(final?std::ceil(ticks):std::floor(ticks));
        std::vector<int64_t> knots{end_ns_};
        auto knot=[&](long double time) {
            const long double value=time*1e9L;
            for(auto tick:{std::floor(value),std::ceil(value)})
                if(tick>end_ns_ && tick<finish)knots.push_back(static_cast<int64_t>(tick));
        };
        auto integer_knot=[&](int64_t tick){if(tick>end_ns_ && tick<finish)knots.push_back(tick);};
        for(const auto& ref:tail_) {
            if(ref.start_tick>=0)integer_knot(ref.start_tick);else knot(ref.phase.start);
            if(ref.end_tick>=0)integer_knot(ref.end_tick);else knot(ref.phase.start+ref.phase.duration);
        }
        knots.push_back(finish);std::sort(knots.begin(),knots.end());
        knots.erase(std::unique(knots.begin(),knots.end()),knots.end());
        std::vector<ClockSCurveSegment> result;
        for(size_t i=1;i<knots.size();++i) {
            const auto begin=knots[i-1],end=knots[i];
            if(end<=begin)continue;
            const long double a=clock(begin),b=clock(end),duration=clock(end-begin);
            // Integer-aligned intervals lie wholly in one constant-jerk
            // phase. Use integer differences and its actual control directly;
            // subtracting absolute timestamps must not perturb that control.
            const Reference* aligned_phase=nullptr;
            for(const auto& ref:tail_)if(ref.start_tick>=0 && ref.start_tick<=begin && ref.end_tick>=end) {
                aligned_phase=&ref;break;
            }
            if(aligned_phase) {
                const auto& ref=*aligned_phase;
                result.push_back({begin,end-begin,ref.phase.jerk,
                    ref.phase.state.advance(clock(begin-ref.start_tick),ref.phase.jerk)});
                continue;
            }
            const Rest* stop=nullptr;
            if(end-begin==1)for(const auto& node:rests_)if(node.time>a && node.time<=b) {
                if(stop && stop->position!=node.position)
                    throw std::invalid_argument("Distinct path stops occupy one clock cell");
                stop=&node;
            }
            if(stop) {
                // Place the exact stopped position at its nearest clock tick.
                // The cubic has v=J*t^2/2 and a=J*t around that rest, retaining
                // forward travel and at most half a tick of state rounding.
                // At a final upper-tick stop this also gives exact zero V/A
                // without appending another stationary tick.
                long double control=0;
                long double relative_anchor;
                if(stop->time-a<=b-stop->time) {
                    relative_anchor=0;
                    for(const auto& ref:tail_)if(ref.phase.start>=stop->time) {
                        control=ref.phase.jerk;break;
                    }
                } else {
                    relative_anchor=-duration;
                    for(const auto& ref:tail_)if(ref.phase.start<stop->time)
                        control=ref.phase.jerk;
                }
                // Use the integer cell duration, avoiding cancellation of
                // two absolute timestamps when evaluating the terminal ramp.
                const auto state=SCurveState{stop->position,0,0}.advance(relative_anchor,control);
                result.push_back({begin,1,control,state});
                continue;
            }
            long double integral=0,peak_jerk=0;
            for(const auto& ref:tail_) {
                // An aligned phase's exact endpoint wins over a rounded
                // absolute sum. A spurious sub-ULP overlap would otherwise
                // apply its old jerk ceiling to the next whole phase.
                if((ref.end_tick>=0 && ref.end_tick<=begin) ||
                        (ref.start_tick>=0 && ref.start_tick>=end))continue;
                const long double overlap=std::min(b,ref.phase.start+ref.phase.duration)-std::max(a,ref.phase.start);
                if(overlap>0) {integral+=overlap*ref.phase.jerk;peak_jerk=std::max(peak_jerk,std::abs(ref.phase.jerk));}
            }
            // Preserve the acceleration moment. Clipping to the smaller input
            // control changes that integral, then resetting to the reference
            // state manufactures an acceleration jump at the next phase.
            // The peak clamp only contains arithmetic overlap roundoff; it
            // cannot remove a legitimate convex average of reference jerks.
            const long double control=std::clamp(integral/duration,-peak_jerk,peak_jerk);
            result.push_back({begin,end-begin,control,stateAt(a)});
        }
        end_ns_=finish;
        tail_.erase(tail_.begin(),std::find_if(tail_.begin(),tail_.end(),[&](const Reference& ref) {
            return ref.end_tick>=0 ? ref.end_tick>finish : ref.phase.start+ref.phase.duration>clock(finish);
        }));
        rests_.erase(rests_.begin(),std::find_if(rests_.begin(),rests_.end(),[&](const Rest& node) {
            return node.time>clock(finish);
        }));
        return result;
    }
};

}
#endif
