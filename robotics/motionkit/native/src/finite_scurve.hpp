#ifndef MOTIONKIT_FINITE_SCURVE_HPP
#define MOTIONKIT_FINITE_SCURVE_HPP

#include "scurve_profile.hpp"
#include <set>

namespace motionkit {
// Boundary speeds and A stay fixed. Return only an admitted profile faster
// than maxDuration. The generating seed need not satisfy the original pieces.
// The returned parameters must never replace the safe look-ahead envelope.
template<class Admit>
std::optional<SCurveLimits> fitFiniteSCurve(long double distance,long double from,long double to,
        const SCurveLimits& seed,long double upperVelocity,long double upperJerk,
        long double maxDuration,Admit admit) {
    if(!(maxDuration>0) || !std::isfinite(maxDuration))
        throw std::invalid_argument("Finite profile search needs a positive finite incumbent duration");
    std::optional<SCurveLimits> result;
    const auto original=makeSCurve(distance,from,to,seed);
    auto duration=maxDuration;
    auto bestPeak=original.peak_velocity;
    auto consider=[&](const SCurveLimits& controls,const SCurveProfile& profile) {
        const auto peaks=finiteSCurveBounds(profile,controls);
        if(peaks.acceleration==0 || !admit(peaks))return false;
        if(profile.duration<duration) {result=controls;duration=profile.duration;bestPeak=profile.peak_velocity;}
        return true;
    };
    auto fits=[&](long double velocity,long double jerk) {
        const SCurveLimits controls{velocity,seed.acceleration,jerk};
        return consider(controls,makeSCurve(distance,from,to,controls));
    };
    consider(seed,original);
    const auto roundoff=1+64*std::numeric_limits<long double>::epsilon();
    if(upperJerk>seed.jerk*roundoff && !(from==seed.velocity && to==seed.velocity)) {
        const SCurveLimits upper{seed.velocity,seed.acceleration,upperJerk};
        const auto optimistic=makeSCurve(distance,from,to,upper);
        if(optimistic.duration<duration && !consider(upper,optimistic)) {
            long double lo=seed.jerk,hi=upperJerk;
            for(int iteration=0;iteration<16;++iteration) {
                const auto middle=(lo+hi)/2;
                if(fits(seed.velocity,middle))lo=middle;else hi=middle;
            }
        }
    }
    // Include lower-J shapes: reserving less tangential jerk can leave more
    // of a curved piece's jerk budget available for speed.
    const auto halfStep=std::sqrt(.5L);
    const auto anchor=result.value_or(seed);
    // Raising V cannot change a profile that never reached it; lowering J
    // cannot raise that peak or beat its duration. Prune only when that
    // duration already bounds the incumbent: an unadmitted fast seed must
    // not exclude slower admissible profiles that still beat the old path.
    if((bestPeak>=seed.velocity || duration>original.duration) &&
            upperVelocity>seed.velocity*roundoff) {
        long double previous=0;
        for(auto jerk:{anchor.jerk,seed.jerk,seed.jerk*halfStep,seed.jerk/2,seed.jerk*halfStep/2,
                seed.jerk/4,seed.jerk*halfStep/4,seed.jerk/8,seed.jerk*halfStep/8,seed.jerk/16}) {
            if(!(jerk>0) || jerk==previous)continue;
            previous=jerk;
            const SCurveLimits candidate{seed.velocity,seed.acceleration,jerk};
            if(speedTransitionDistance(from,to,candidate)>distance)continue;
            // The largest V gives the minimum possible duration at this A/J,
            // even before geometric admission. If that cannot beat the actual
            // admitted incumbent, no lower-V trial can improve it either.
            const SCurveLimits upper{upperVelocity,seed.acceleration,jerk};
            const auto optimistic=makeSCurve(distance,from,to,upper);
            if(optimistic.duration>=duration)continue;
            if(!consider(upper,optimistic)) {
                long double lo=seed.velocity,hi=upperVelocity;
                for(int iteration=0;iteration<16;++iteration) {
                    const auto middle=(lo+hi)/2;
                    if(fits(middle,jerk))lo=middle;else hi=middle;
                }
            }
        }
    }
    return result;
}

// Recheck the previous rejecting piece first. This retains no admission result:
// a successful query still checks every current piece exactly once. Scratch
// ownership belongs to the caller, so concurrent timing preparations share no
// mutable certificate state.
template<class Check>
bool admitFiniteSCurveRange(size_t first,size_t end,size_t& witness,Check check) {
    if(first>end)throw std::invalid_argument("Finite admission needs an ordered piece range");
    if(first==end)return true;
    if(witness<first || witness>=end)witness=first;
    if(!check(witness))return false;
    for(size_t piece=first;piece<end;++piece) {
        if(piece==witness)continue;
        if(!check(piece)){witness=piece;return false;}
    }
    return true;
}

// A finite profile may cross a geometric boundary faster than the shared
// stopping box alone permits. Keep the outer speeds and every mandatory rest;
// the caller must prove the candidate over every original piece it covers.
// Each pass considers disjoint pairs; every accepted merge removes a boundary.
template<class Fit>
size_t coalesceFiniteSCurves(std::vector<SCurveBlock>& blocks,std::vector<long double>& speeds,
        std::vector<long double>& caps,std::vector<SCurveLimits>& controls,
        std::vector<size_t>& boundaries,Fit fit) {
    if(speeds.size()!=blocks.size()+1 || caps.size()!=speeds.size() ||
            controls.size()!=blocks.size() || boundaries.size()!=speeds.size())
        throw std::invalid_argument("Finite coalescence needs every block and boundary");
    const auto original=blocks.size();
    // Blocks only merge; they never split and their surviving endpoint speeds
    // stay fixed. An original interval recurring as a pair therefore has the
    // same two blocks, controls and incumbent duration. Its failed proof is
    // still authoritative; only new neighbour pairs need another search.
    std::set<std::pair<size_t,size_t>> refused;
    bool changed;
    do {
        changed=false;
        std::vector<SCurveBlock> next;
        std::vector<SCurveLimits> nextControls;
        std::vector<long double> nextSpeeds{speeds.front()},nextCaps{caps.front()};
        std::vector<size_t> nextBoundaries{boundaries.front()};
        next.reserve(blocks.size());nextControls.reserve(blocks.size());
        for(size_t i=0;i<blocks.size();) {
            bool merge=false;
            SCurveBlock joined{};SCurveLimits candidate{};
            if(i+1<blocks.size() && caps[i+1]>0 &&
                    !refused.count({boundaries[i],boundaries[i+2]})) {
                const auto& a=blocks[i];const auto& b=blocks[i+1];
                joined={a.distance+b.distance,{std::min(a.limits.velocity,b.limits.velocity),
                    std::min(a.limits.acceleration,b.limits.acceleration),std::min(a.limits.jerk,b.limits.jerk)}};
                const auto before=makeSCurve(a.distance,speeds[i],speeds[i+1],controls[i]).duration+
                    makeSCurve(b.distance,speeds[i+1],speeds[i+2],controls[i+1]).duration;
                // The shared box is sufficient for arbitrary through states,
                // not necessary for this particular finite profile. The caller
                // owns boundary feasibility and admission on all original pieces.
                if(fit(joined,speeds[i],speeds[i+2],boundaries[i],boundaries[i+2],before,candidate)) {
                    const auto after=makeSCurve(joined.distance,speeds[i],speeds[i+2],candidate).duration;
                    merge=after<before*(1-64*std::numeric_limits<long double>::epsilon());
                }
                if(!merge)refused.emplace(boundaries[i],boundaries[i+2]);
            }
            const auto count=merge?2:1;
            next.push_back(merge?joined:blocks[i]);nextControls.push_back(merge?candidate:controls[i]);
            nextSpeeds.push_back(speeds[i+count]);nextCaps.push_back(caps[i+count]);
            nextBoundaries.push_back(boundaries[i+count]);i+=count;changed=changed||merge;
        }
        blocks=std::move(next);controls=std::move(nextControls);speeds=std::move(nextSpeeds);
        caps=std::move(nextCaps);boundaries=std::move(nextBoundaries);
    } while(changed);
    return original-blocks.size();
}
}
#endif
