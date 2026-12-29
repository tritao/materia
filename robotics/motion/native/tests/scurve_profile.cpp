#include "../src/scurve_profile.hpp"
#include <ruckig/ruckig.hpp>
#include <cmath>
#include <cstdio>
#include <stdexcept>
#include <random>

using namespace motionkit;
static unsigned checks=0;
static long double context_distance=0;
static void require_at(bool ok,int line) {
    ++checks;
    if(!ok) {
        std::fprintf(stderr,"S-curve check %u failed at line %d, distance %.20Lg\n",checks,line,context_distance);
        throw std::runtime_error("S-curve invariant failed");
    }
}
#define require(ok) require_at((ok),__LINE__)
// Exact-integration residual: the 80-bit bound this suite was written against,
// but never below a few ulps where long double is IEEE double (MSVC, ARM macOS).
static long double residual(long double bound) {
    return std::max(bound,4*std::numeric_limits<long double>::epsilon());
}
static void near(long double a,long double b,long double tolerance=1e-11L) {
    if(std::abs(a-b)>tolerance*std::max({1.0L,std::abs(a),std::abs(b)}))
        std::fprintf(stderr,"S-curve near %.20Lg vs %.20Lg tolerance %.20Lg\n",a,b,tolerance);
    require(std::abs(a-b)<=tolerance*std::max({1.0L,std::abs(a),std::abs(b)}));
}
static void rest_peak_search_equivalence() {
    unsigned cases=0;
    auto verify=[&](long double distance,const SCurveLimits& limits) {
        context_distance=distance;
        // Independent full-domain bisection is the prior numerical reference.
        // The production closed-form seed must select the exact same final
        // representable peak, including tiny distances and phase boundaries.
        auto travel=[&](long double peak){return 2*speedTransitionDistance(0,peak,limits);};
        long double lo=0,hi=limits.velocity;
        if(travel(hi)<=distance)lo=hi;
        else for(;;) {
            const auto mid=lo+(hi-lo)/2;if(mid==lo || mid==hi)break;
            if(travel(mid)<=distance)lo=mid;else hi=mid;
        }
        const auto profile=makeSCurve(distance,0,0,limits);
        require(profile.peak_velocity==lo);
        require(profile.segments.size()<=7);
        require(travel(profile.peak_velocity)<=distance);
        ++cases;
    };
    std::mt19937_64 random(0x614920);
    std::uniform_real_distribution<long double> exponent(-40,40),fraction(-30,1);
    for(unsigned test=0;test<50000;++test) {
        const SCurveLimits limits{std::exp2(exponent(random)),std::exp2(exponent(random)),std::exp2(exponent(random))};
        verify(2*speedTransitionDistance(0,limits.velocity,limits)*std::exp2(fraction(random)),limits);
    }
    for(auto distance:{1e-300L,1e-100L,1e-30L,.01L,1.L,1e30L,1e100L,1e300L})
        for(auto V:{1e-100L,1.L,1e100L})for(auto A:{1e-100L,1.L,1e100L})for(auto J:{1e-100L,1.L,1e100L})
            verify(distance,{V,A,J});
    for(const SCurveLimits limits:std::vector<SCurveLimits>{{2,3,20},{1e-9L,1e-6L,1e-3L},{1e9L,1e6L,1e3L}}) {
        for(auto boundary:{2*std::pow(limits.acceleration,3)/(limits.jerk*limits.jerk),
                2*speedTransitionDistance(0,limits.velocity,limits)})
            for(auto distance:{std::nextafter(boundary,0.L),boundary,
                    std::nextafter(boundary,std::numeric_limits<long double>::infinity())})verify(distance,limits);
    }
    std::printf("Rest peak search exact equivalence: %u cases\n",cases);
}
static void verify(long double distance,long double from,long double to,SCurveLimits limits) {
    context_distance=distance;
    const auto profile=makeSCurve(distance,from,to,limits);
    require(profile.segments.size()<=7);
    near(profile.end.position,distance);near(profile.end.velocity,to);near(profile.end.acceleration,0);
    SCurveState previous{0,from,0};long double time=0;
    for(const auto& segment:profile.segments) {
        near(segment.start,time);require(segment.duration>0);
        near(segment.state.position,previous.position);near(segment.state.velocity,previous.velocity);
        near(segment.state.acceleration,previous.acceleration);
        require(std::abs(segment.jerk)<=limits.jerk);
        // Acceleration is affine; velocity's only possible interior extremum
        // is its zero-acceleration point. Check those extrema, not a sample grid.
        std::vector<long double> critical{0,segment.duration};
        if(segment.jerk!=0) {
            const long double zero=-segment.state.acceleration/segment.jerk;
            if(zero>0 && zero<segment.duration)critical.push_back(zero);
        }
        for(auto t:critical) {
            const auto state=segment.state.advance(t,segment.jerk);
            require(state.velocity>=-1e-12L && state.velocity<=limits.velocity+1e-12L);
            require(std::abs(state.acceleration)<=limits.acceleration+1e-12L);
        }
        previous=segment.state.advance(segment.duration,segment.jerk);time+=segment.duration;
    }
    near(time,profile.duration);
    ruckig::Ruckig<1> solver;
    ruckig::InputParameter<1> input;
    input.current_position={0};input.current_velocity={static_cast<double>(from)};input.current_acceleration={0};
    input.target_position={static_cast<double>(distance)};input.target_velocity={static_cast<double>(to)};
    input.target_acceleration={0};input.max_velocity={static_cast<double>(limits.velocity)};
    input.min_velocity=std::array<double,1>{0};
    input.max_acceleration={static_cast<double>(limits.acceleration)};input.max_jerk={static_cast<double>(limits.jerk)};
    ruckig::Trajectory<1> reference;
    const auto status=solver.calculate(input,reference);
    require(status==ruckig::Result::Working || status==ruckig::Result::Finished);
    near(profile.duration,reference.get_duration(),1e-8L);
}
static void verify_clock(long double distance,SCurveLimits limits) {
    context_distance=distance;
    const auto profile=makeRestSCurveOnClock(distance,limits);
    require(profile.segments.size()<=7);
    near(profile.end.position,distance,residual(2e-17L));
    near(profile.end.velocity,0,residual(2e-17L));near(profile.end.acceleration,0,residual(2e-17L));
    int64_t clock=0;SCurveState previous{};
    for(const auto& segment:profile.segments) {
        require(segment.start_ns==clock && segment.duration_ns>0);
        near(segment.state.position,previous.position,residual(2e-17L));
        near(segment.state.velocity,previous.velocity,residual(2e-17L));
        near(segment.state.acceleration,previous.acceleration,residual(2e-17L));
        require(std::abs(segment.jerk)<=limits.jerk);
        for(auto time:{0.0L,segment.duration_ns*1e-9L}) {
            const auto state=segment.state.advance(time,segment.jerk);
            require(state.velocity>=-residual(1e-17L) && state.velocity<=limits.velocity);
            require(std::abs(state.acceleration)<=limits.acceleration);
        }
        previous=segment.state.advance(segment.duration_ns*1e-9L,segment.jerk);
        clock+=segment.duration_ns;
    }
    require(clock==profile.duration_ns);
    const auto reference=makeSCurve(distance,0,0,limits);
    require(profile.duration_ns*1e-9L>=reference.duration);
    require(profile.duration_ns*1e-9L-reference.duration<7e-9L);
}
static void block_coalescence() {
    const SCurveLimits limits{2,3,20};
    for(bool mandatory_stop:{false,true}) {
        std::vector<SCurveBlock> blocks{{0.002L,limits},{0.018L,limits},{0.03L,{1.5L,2.5L,18}}};
        const auto original=blocks;
        std::vector<long double> caps{limits.velocity,mandatory_stop?0.0L:limits.velocity,1.5L,1.5L};
        auto speeds=jerkLimitedJunctionSpeeds(blocks,0,0,caps);
        long double before=0;
        for(size_t i=0;i<blocks.size();++i)before+=makeSCurve(blocks[i].distance,speeds[i],speeds[i+1],blocks[i].limits).duration;
        const auto merged=coalesceJerkLimitedBlocks(blocks,speeds,caps);
        if(!mandatory_stop)require(merged.removed>0);
        require(merged.boundaries.size()==blocks.size()+1);
        require(merged.boundaries.front()==0 && merged.boundaries.back()==original.size());
        require(caps.size()==blocks.size()+1);
        speeds=jerkLimitedJunctionSpeeds(blocks,0,0,caps);
        long double after=0,offset=0;
        bool stop_preserved=!mandatory_stop;
        for(size_t i=0;i<blocks.size();++i) {
            const auto profile=makeSCurve(blocks[i].distance,speeds[i],speeds[i+1],blocks[i].limits);
            after+=profile.duration;
            for(const auto& phase:profile.segments)for(unsigned sample=0;sample<=100;++sample) {
                const auto state=phase.state.advance(phase.duration*sample/100,phase.jerk);
                long double end=0;size_t piece=0;
                while(piece+1<original.size() && offset+state.position>(end+original[piece].distance))end+=original[piece++].distance;
                require(state.velocity<=original[piece].limits.velocity*(1+1e-12L));
                require(std::abs(state.acceleration)<=original[piece].limits.acceleration*(1+1e-12L));
                require(std::abs(phase.jerk)<=original[piece].limits.jerk*(1+1e-12L));
            }
            offset+=blocks[i].distance;
            if(std::abs(offset-.002L)<1e-18L && speeds[i+1]==0)stop_preserved=true;
        }
        require(after<=before*(1+1e-12L));near(offset,.05L);require(stop_preserved);
    }
}
static void coalesced_lookahead() {
    std::vector<SCurveBlock> blocks{
        {.042L,{.38L,1.2L,3}}, {.061L,{.30L,.9L,4}},
        {.051L,{.36L,1.9L,11}}, {.022L,{.18L,.8L,8}},
        {.083L,{.10L,1.6L,22}}, {.074L,{.08L,.3L,24}}};
    std::vector<long double> caps(blocks.size()+1,1);
    auto speeds=jerkLimitedJunctionSpeeds(blocks,0,0,caps);
    require(coalesceJerkLimitedBlocks(blocks,speeds,caps).removed==1);
    const auto improved=jerkLimitedJunctionSpeeds(blocks,0,0,caps);
    long double before=0,after=0;
    for(size_t i=0;i<blocks.size();++i) {
        require(improved[i]>=speeds[i]);
        before+=makeSCurve(blocks[i].distance,speeds[i],speeds[i+1],blocks[i].limits).duration;
        after+=makeSCurve(blocks[i].distance,improved[i],improved[i+1],blocks[i].limits).duration;
    }
    require(after<before*.99L);
    near(after,2.957103616593812L);
}
static void nearest_stop_cells() {
    const SCurveLimits limits{1,3,1256.6370614359171L};
    const auto stopping=makeSCurve(1,1,0,limits);
    for(auto fraction:{0.1L,0.49L,0.51L,0.8247L,0.99L}) {
        const auto cruise=2+std::ceil(stopping.duration)-stopping.duration+fraction*1e-9L;
        SCurveClockCursor clock;
        auto phases=clock.append(cruise,1,1,limits,false);
        const auto tail=clock.append(1,1,0,limits,true);
        phases.insert(phases.end(),tail.begin(),tail.end());
        for(size_t i=1;i<phases.size();++i) {
            const auto& left=phases[i-1];const auto& right=phases[i];
            require(left.start_ns+left.duration_ns==right.start_ns);
            const auto end=left.state.advance(left.duration_ns*1e-9L,left.jerk);
            const auto half_tick=0.5e-9L*(std::abs(left.jerk)+std::abs(right.jerk));
            require(std::abs(end.acceleration-right.state.acceleration)<=half_tick+1e-12L);
        }
        const auto& last=phases.back();
        const auto end=last.state.advance(last.duration_ns*1e-9L,last.jerk);
        require(end.velocity==0 && end.acceleration==0);
        require(std::abs(end.position-(cruise+1))<1e-15L);
    }
}
static void aligned_profiles() {
    unsigned admitted=0,refused=0;
    std::array<unsigned,3> admitted_origins{};
    const SCurveLimits limits{2,3,20};
    for(auto distance:{1e-15L,1e-9L,.001L,.1L,1.L,10000.L})
        for(auto from:{0.L,.1L,.8L})for(auto to:{0.L,.2L,.9L}) {
        if(speedTransitionDistance(from,to,limits)>distance)continue;
        context_distance=distance;
        const auto reference=makeSCurve(distance,from,to,limits);
        size_t origin_index=0;
        for(auto origin:{0.L,.123456789123L,1234.567891234123L}) {
            const auto which=origin_index++;
            const auto candidate=alignedSCurveCandidate(distance,from,to,limits,reference,origin);
            if(!candidate) {++refused;continue;}
            ++admitted;++admitted_origins[which];
            const auto& profile=candidate->profile;
            require(profile.segments.size()<=7 && profile.segments.size()==candidate->phase_ends_ns.size());
            require(profile.duration>=reference.duration && profile.duration-reference.duration<=8e-9L);
            const auto old=finiteSCurveBounds(reference,limits),now=finiteSCurveBounds(profile,limits);
            require(now.velocity<=old.velocity && now.acceleration<=old.acceleration && now.jerk<=old.jerk);
            SCurveState state{0,from,0};
            for(size_t i=0;i<profile.segments.size();++i) {
                const auto& phase=profile.segments[i];
                near(phase.state.position,state.position);near(phase.state.velocity,state.velocity);
                near(phase.state.acceleration,state.acceleration);
                if(i)require(candidate->phase_ends_ns[i]>candidate->phase_ends_ns[i-1]);
                state=state.advance(phase.duration,phase.jerk);
            }
            const auto arithmetic=64*std::numeric_limits<long double>::epsilon();
            require(std::abs(state.position-distance)<=arithmetic*(distance+old.velocity*profile.duration));
            require(std::abs(state.velocity-to)<=arithmetic*old.velocity);
            require(std::abs(state.acceleration)<=arithmetic*old.acceleration);
        }
    }
    require(admitted>20 && refused>0);
    for(auto count:admitted_origins)require(count>0);
    std::printf("Aligned S-curves: admitted %u (epochs %u/%u/%u), refused %u\n",admitted,
        admitted_origins[0],admitted_origins[1],admitted_origins[2],refused);
    const auto moving=makeSCurve(1,.1L,.2L,limits);
    require(alignedSCurveCandidate(1,.1L,.2L,limits,moving,0).has_value());
    // Pure minimum transitions cannot in general preserve D/v0/v1 by merely
    // rounding duration: they must retain the fractional carry construction.
    const auto distance=speedTransitionDistance(.2L,.7L,limits);
    const auto reference=makeSCurve(distance,.2L,.7L,limits);
    require(!alignedSCurveCandidate(distance,.2L,.7L,limits,reference,0));
}
static void aligned_one_sided_profiles() {
    unsigned admitted=0,refused=0;
    for(auto from:{0.L,.1L,.8L})for(auto to:{0.L,.2L,.9L}) {
        if(from==to)continue;
        for(auto acceleration:{.3L,3.L,30.L})for(auto jerk:{2.L,20.L,2e6L})
            for(auto cruise:{1e-12L,.001L,.1L,10.L}) {
            const SCurveLimits limits{std::max(from,to),acceleration,jerk};
            const auto distance=speedTransitionDistance(from,to,limits)+limits.velocity*cruise;
            context_distance=distance;
            const auto reference=makeSCurve(distance,from,to,limits);
            require(reference.peak_velocity==limits.velocity);
            for(auto origin:{0.L,.123456789123L,1234.567891234123L}) {
                const auto candidate=alignedSCurveCandidate(distance,from,to,limits,reference,origin);
                if(!candidate){++refused;continue;}++admitted;
                const auto& profile=candidate->profile;
                const auto old=finiteSCurveBounds(reference,limits);
                const auto arithmetic=64*std::numeric_limits<long double>::epsilon();
                require(profile.duration>=reference.duration && profile.duration-reference.duration<=8e-9L);
                require(profile.segments.size()==candidate->phase_ends_ns.size());
                for(size_t phaseIndex=0;phaseIndex<profile.segments.size();++phaseIndex) {
                    const auto& phase=profile.segments[phaseIndex];
                    require(phase.duration>0 && std::abs(phase.jerk)<=old.jerk);
                    if(phaseIndex)require(candidate->phase_ends_ns[phaseIndex]>candidate->phase_ends_ns[phaseIndex-1]);
                    for(int sample=0;sample<=64;++sample) {
                        const auto state=phase.state.advance(phase.duration*sample/64,phase.jerk);
                        require(state.velocity>=-arithmetic*old.velocity);
                        require(state.velocity<=old.velocity*(1+arithmetic));
                        require(std::abs(state.acceleration)<=old.acceleration);
                        require((to-from)*state.acceleration>=-arithmetic*old.acceleration*std::abs(to-from));
                    }
                }
                require(std::abs(profile.end.position-distance)<=arithmetic*(distance+old.velocity*profile.duration));
                require(std::abs(profile.end.velocity-to)<=arithmetic*old.velocity);
                require(std::abs(profile.end.acceleration)<=arithmetic*old.acceleration);
            }
        }
    }
    require(admitted>100 && refused>0);
    std::printf("One-sided aligned S-curves: admitted %u, refused %u\n",admitted,refused);
}

static void aligned_jerk_changes() {
    for(auto distance:{.001L,.003L,.01L,.1L,.3L,1.L,10.L}) {
        SCurveClockCursor cursor;
        auto phases=cursor.append(distance,0,0,{2,3,10},false);
        const auto second=cursor.append(distance,0,0,{2,3,20},true);
        phases.insert(phases.end(),second.begin(),second.end());
        for(size_t i=1;i<phases.size();++i) {
            const auto& left=phases[i-1];const auto& right=phases[i];
            require(left.start_ns+left.duration_ns==right.start_ns);
            const auto end=left.state.advance(left.duration_ns*1e-9L,left.jerk);
            const auto clock=1e-9L*std::max(std::abs(left.jerk),std::abs(right.jerk));
            require(std::abs(end.acceleration-right.state.acceleration)<=clock+1e-12L);
        }
        const auto& last=phases.back();
        const auto end=last.state.advance(last.duration_ns*1e-9L,last.jerk);
        require(end.velocity==0 && end.acceleration==0);
        require(std::abs(end.position-2*distance)<1e-12L*distance);
    }
}
// Mixed generating controls must preserve the acceleration integral. Actual
// physical drive/geometry admission follows in the normal lowering owner.
static void mixed_clock_cell_moments() {
    const SCurveLimits first{1,3,100},second{.5L,.1L,.2L};
    SCurveClockCursor cursor;
    auto phases=cursor.append(speedTransitionDistance(1,.5L,first),1,.5L,first,false);
    const auto next=cursor.append(speedTransitionDistance(.5L,.001L,second),.5L,.001L,second,false);
    phases.insert(phases.end(),next.begin(),next.end());
    bool found=false;
    for(size_t i=1;i<phases.size();++i) {
        const auto& a=phases[i-1];const auto& b=phases[i];
        const auto end=a.state.advance(a.duration_ns*1e-9L,a.jerk);
        require(a.duration_ns>0 && b.start_ns==a.start_ns+a.duration_ns);
        require(std::abs(a.jerk)<=first.jerk);
        require(std::abs(end.acceleration-b.state.acceleration)<=
            64*std::numeric_limits<long double>::epsilon()*(first.acceleration+second.acceleration));
        require(std::abs(end.velocity-b.state.velocity)<1e-14L);
        require(std::abs(end.position-b.state.position)<1e-14L);
        if(b.start_ns!=196'666'667)continue;
        require(a.duration_ns==1);
        const auto moment=(b.state.acceleration-a.state.acceleration)*1e9L;
        // A moment over one tick is conditioned by the absolute timestamp: one
        // rounding of t moves it by jerk*ulp(t)/1ns. That is below 1e-6 with a
        // 64-bit significand, but not where long double is IEEE double.
        const auto resolution=std::max(1e-6L,4*std::numeric_limits<long double>::epsilon()*
            (b.start_ns*1e-9L)*first.jerk*1e9L);
        require(std::abs(moment-66.6L)<resolution);
        require(std::abs(a.jerk-moment)<resolution);
        found=true;
    }
    require(found);
}

// Preserve the remaining stopped-cell counterexample separately from the
// repaired non-rest moment above. Integer durations alone do not make the
// nearest-tick rest anchor exactly C2. Keep the raw discontinuity visible;
// polynomial_time_law.cpp separately checks strict refusal and admission with
// an explicitly derived physical step allocation. Structural work is deferred.
static void stopped_clock_cell_counterexample() {
    const SCurveLimits limits{1,3,100};SCurveClockCursor cursor;
    const auto distance=speedTransitionDistance(1,0,limits);
    const auto phases=cursor.append(distance,1,0,limits,true);
    long double worst=0;
    for(size_t i=0;i<phases.size();++i) {
        const auto& phase=phases[i];require(phase.duration_ns>0);
        require(std::abs(phase.jerk)<=limits.jerk);
        if(i) {
            const auto& before=phases[i-1];
            require(phase.start_ns==before.start_ns+before.duration_ns);
            worst=std::max(worst,std::abs(before.state.advance(before.duration_ns*1e-9L,
                before.jerk).acceleration-phase.state.acceleration));
        }
    }
    require(worst>1e-8L);
    require(std::abs(worst-100.L/(3*1e9L))<1e-15L);
    const auto& last=phases.back();
    const auto end=last.state.advance(last.duration_ns*1e-9L,last.jerk);
    require(end.position==distance && end.velocity==0 && end.acceleration==0);
}

static void moving_clock_boundary() {
    for(auto epoch:{0LL,1'000'000'000LL,123'456'789'123LL})for(auto speed:{.1L,1.L}) {
        const long double position=1234.567L;
        auto clock=SCurveClockCursor::atBoundary(epoch,position,speed);
        const auto phases=clock.append(3,speed,0,{2,1,5},true);
        require(!phases.empty());require(phases.front().start_ns==epoch);
        near(phases.front().state.position,position);near(phases.front().state.velocity,speed);
        near(phases.front().state.acceleration,0);
        const auto& last=phases.back();
        auto end=last.state.advance(last.duration_ns*1e-9L,last.jerk);
        near(end.position,position+3);near(end.velocity,0);near(end.acceleration,0,1e-8L);
        require(clock.endNs()==last.start_ns+last.duration_ns);
    }
    bool refused=false;
    try {SCurveClockCursor::atBoundary(-1,0,1);}catch(const std::invalid_argument&){refused=true;}
    require(refused);
}

int main() {
    moving_clock_boundary();
    stopped_clock_cell_counterexample();
    mixed_clock_cell_moments();
    rest_peak_search_equivalence();
    aligned_jerk_changes();
    aligned_profiles();
    aligned_one_sided_profiles();
    block_coalescence();
    coalesced_lookahead();
    nearest_stop_cells();
    near(speedTransitionDistance(1,0,{2,1,1}),1);
    near(speedTransitionDistance(1,0,{2,1,4}),0.625L);
    const SCurveLimits limits{2,3,20};
    for(auto distance:{1e-30L,1e-15L,1e-9L,1e-6L,0.001L,0.1L,1.0L,10.0L,10000.0L})
        verify_clock(distance,limits);
    verify_clock(0,limits);
    for(int i=0;i<80;++i) {
        const long double from=(i%7)*0.2L,to=(i%11)*0.1L;
        const long double minimum=speedTransitionDistance(from,to,limits);
        const long double distance=minimum+0.000001L*(1+(i*i*i));
        verify(distance,from,to,limits);
        const long double reachable=reachableJerkLimitedSpeed(distance,from,limits);
        require(reachable>=from && reachable<=limits.velocity);
        require(speedTransitionDistance(from,reachable,limits)<=distance);
        if(reachable<limits.velocity)near(speedTransitionDistance(from,reachable,limits),distance);
    }
    for(long double length:{1e-9L,1e-6L,0.001L,0.1L,1.0L,10.0L})verify(length,0,0,limits);
    verify(1,2,2,limits);verify(0,0,0,limits);
    bool refused=false;
    try {makeSCurve(0.0001L,1,0,limits);}catch(const std::invalid_argument&){refused=true;}
    require(refused);
    refused=false;
    try {makeSCurve(1,0,0,{2,0,20});}catch(const std::invalid_argument&){refused=true;}
    require(refused);
    std::vector<SCurveBlock> blocks;
    for(int i=0;i<30;++i)blocks.push_back({0.01L,{i==17 ? 0.05L : 2.0L,3,20}});
    const auto junctions=jerkLimitedJunctionSpeeds(blocks,0,0);
    require(junctions.front()==0 && junctions.back()==0);
    require(junctions[17]<=0.05L && junctions[18]<=0.05L);
    // Braking must begin before the slow block itself; stopping at a window
    // boundary immediately before it would conceal that look-ahead requirement.
    require(junctions[14]<junctions[10]);
    for(size_t i=0;i<blocks.size();++i) {
        require(speedTransitionDistance(junctions[i],junctions[i+1],blocks[i].limits)<=blocks[i].distance);
        verify(blocks[i].distance,junctions[i],junctions[i+1],blocks[i].limits);
    }
    refused=false;
    try {jerkLimitedJunctionSpeeds({{0.001L,limits}},1,0);}
    catch(const std::invalid_argument&){refused=true;}
    require(refused);
    std::printf("Scalar S-curve tests passed (%u assertions)\n",checks);
}
