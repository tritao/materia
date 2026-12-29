#include "../src/affine_piece_bounds.hpp"
#include "../src/scurve_path_envelope.hpp"
#include "../src/finite_scurve.hpp"
#include "../src/affine_lowering_budget.hpp"
#include <cstdio>
#include <stdexcept>
#include <random>
using namespace motionkit;
static unsigned checks=0;
static void require(bool value){++checks;if(!value)throw std::runtime_error("Affine piece bound failed");}
static void near(long double a,long double b){require(std::abs(a-b)<1e-12L*std::max(1.0L,std::abs(b)));}
static void cartesian_lowering_budgets() {
    using Row=std::array<double,3>;
    // Cartesian leaders, a high-gain passive follower and a distance drive.
    for(double gain:{1e-90,1.0,1e90}) {
        std::vector<Row> a{{gain,0,0},{0,1/gain,0},{0,0,1},{1e8,1e8,0},{0,0,0}};
        std::vector<Row> b{{1/a[0][0],0,0},{0,1/a[1][1],0},{0,0,1},{0,0,0},{0,0,0}};
        const auto tolerance=affineLoweringBudgets(a,b,1e-6,1e-8);
        require(tolerance.size()==5);require(tolerance[4]<=1e-8);
        require(tolerance[3]>1); // metres, not microradians, own TCP accuracy.
        for(unsigned signs=0;signs<(1U<<a.size());++signs) {
            std::array<long double,3> error{};
            for(size_t joint=0;joint<a.size();++joint)for(size_t axis=0;axis<3;++axis) {
                const auto actual=joint==axis && joint<3 ? 1.L/static_cast<long double>(a[joint][axis]) : 0.L;
                error[axis]+=(signs&(1U<<joint) ? 1.L : -1.L)*tolerance[joint]*actual;
            }
            require(std::hypot(error[0],std::hypot(error[1],error[2]))<=1e-6L);
        }
    }
    // CoreXY FK depends on both independently rounded motor rows. The
    // conditioning penalty must grow when cancellation amplifies their error.
    for(double condition:{1.,1e6,1e100}) {
        const std::vector<Row> a{{1,1,0},{1,-1,0}};
        const std::vector<Row> b{{condition/2,condition/2,0},{condition/2,-condition/2,0}};
        const auto tolerance=affineLoweringBudgets(a,b,1e-6,1e-6);
        require(tolerance[0]<=1e-6/condition);
        for(unsigned signs=0;signs<4;++signs) {
            long double x=0,y=0;
            for(size_t joint=0;joint<2;++joint) {
                const auto error=(signs&(1U<<joint) ? 1.L : -1.L)*tolerance[joint];
                x+=error*b[joint][0];y+=error*b[joint][1];
            }
            require(std::hypot(x,y)<=1e-6L);
        }
    }
    require(affineLoweringBudgets({Row{}},{Row{}},1e-6,1e-8)[0]==1e-8);
    unsigned rejected=0;
    auto invalid=[&](const auto& a,const auto& b,double tolerance) {
        try{affineLoweringBudgets(a,b,tolerance,1e-6);}catch(const std::invalid_argument&){++rejected;}
    };
    const std::vector<Row> one{{1,0,0}},empty;
    invalid(empty,empty,1e-6);invalid(one,empty,1e-6);invalid(one,one,0);
    invalid(one,one,std::numeric_limits<double>::infinity());
    invalid(one,one,std::numeric_limits<double>::denorm_min());
    auto nan=one;nan[0][0]=std::numeric_limits<double>::quiet_NaN();invalid(nan,one,1e-6);
    require(rejected==6);
}
static void profile_state_bounds() {
    for(auto velocity:{0.1L,2.0L}) for(auto acceleration:{0.01L,2.0L,30.0L})
        for(auto jerk:{0.1L,10.0L,10000.0L}) for(auto curvature:{0.0001L,50.0L,1e6L}) {
            const SCurveLimits limits{velocity,acceleration,jerk};
            const auto bound=scurveFrameBounds(limits,curvature);
            for(auto from:{0.0L,velocity*0.2L,velocity*0.8L}) for(auto to:{0.0L,velocity*0.7L}) {
                const auto distance=speedTransitionDistance(from,to,limits)+velocity*(1+speedTransitionDuration(0,velocity,limits));
                const auto profile=makeSCurve(distance,from,to,limits);
                for(const auto& phase:profile.segments) for(int step=0;step<=100;++step) {
                    const auto state=phase.state.advance(phase.duration*step/100,phase.jerk);
                    const auto v=std::max(0.0L,std::min(velocity,state.velocity)),a=state.acceleration;
                    const auto invariant=2*jerk*std::min(v,velocity-v);
                    // V-v carries the integrated state's rounding: a few ulps of
                    // V move the invariant by that much times 2J.
                    const auto resolution=8*std::numeric_limits<long double>::epsilon()*jerk*velocity;
                    require(a*a<=invariant+1e-11L*std::max(1.0L,acceleration*acceleration)+resolution);
                    const auto actualA=std::hypot(a,curvature*v*v);
                    const auto actualJ=std::hypot(phase.jerk-curvature*curvature*v*v*v,3*curvature*v*a);
                    require(actualA<=bound.acceleration*(1+1e-11L)+1e-11L);
                    require(actualJ<=bound.jerk*(1+1e-11L)+1e-11L);
                }
            }
        }
}
static void frame_root_bracket_bound() {
    long double worst=1;unsigned cases=0;
    auto verify=[&](long double V,long double J,long double eta,long double ratio) {
        const auto A=ratio*std::sqrt(J*V),k=std::sqrt(eta*J/(V*V*V));
        const auto upper=scurveFrameBounds({V,A,J},k).jerk;
        // Independent physical norm at the limiting ramp state. Resolve its
        // stationary point to adjacent long doubles for an admission oracle.
        auto norm=[&](long double x) {
            const auto v=V*x,a=std::sqrt(std::min(A*A,2*J*V*std::min(x,1-x)));
            return std::hypot(J+k*k*v*v*v,3*k*v*a);
        };
        const auto start=std::max(.5L,1-A*A/(2*J*V));
        auto reference=std::max(norm(start),norm(1));
        auto stationary=[&](long double x){return eta*x*x*x*x-8*x+6;};
        if(eta<2 && stationary(start)>0) {
            long double lo=start,hi=1;
            for(int iteration=0;iteration<160;++iteration) {
                const auto mid=(lo+hi)/2;if(mid==lo || mid==hi)break;
                if(stationary(mid)>0)lo=mid;else hi=mid;
            }
            reference=std::max(reference,norm((lo+hi)/2));
        }
        if(!(upper>=reference && upper<=reference*(1+1e-11L)))
            std::fprintf(stderr,"Frame enclosure eta=%.20Lg ratio=%.20Lg V=%.20Lg J=%.20Lg upper/reference=%.20Lg\n",
                eta,ratio,V,J,upper/reference);
        require(upper>=reference);
        require(upper<=reference*(1+1e-11L));
        worst=std::max(worst,upper/reference);++cases;
    };
    for(auto V:{1e-10L,1.L,1e10L})for(auto J:{1e-20L,1.L,1e20L})
        for(auto eta:{0.L,1e-8L,.01L,.25L,1.L,1.9L,std::nextafter(2.L,0.L),2.L,5.L,1e6L})
        for(auto ratio:{.01L,.1L,1.L,2.L,10.L})verify(V,J,eta,ratio);
    std::mt19937_64 random(0x720647);
    std::uniform_real_distribution<long double> exponent(-40,40),unit(0,1);
    for(unsigned test=0;test<20000;++test) {
        const auto V=std::exp2(exponent(random)),J=std::exp2(exponent(random));
        verify(V,J,2*unit(random),std::exp2(exponent(random)));
    }
    // Put the acceleration-plateau boundary on either side of the stationary
    // point. These cases exercise inconclusive root signs and eta approaching
    // the double root at x=1, rather than just ordinary well-conditioned roots.
    for(auto eta:{0.L,1e-20L,.01L,.5L,1.L,1.9L,std::nextafter(2.L,0.L)}) {
        long double lo=.5L,hi=1;
        for(unsigned i=0;i<160;++i) {
            const auto mid=(lo+hi)/2;if(mid==lo || mid==hi)break;
            if(eta*mid*mid*mid*mid-8*mid+6>0)lo=mid;else hi=mid;
        }
        for(int step=-4;step<=4;++step) {
            const auto x=std::clamp((lo+hi)/2+step*std::numeric_limits<long double>::epsilon(),.5L,1.L);
            if(x<1)verify(1,1,eta,std::sqrt(2*(1-x)));
        }
    }
    std::printf("Frame bracket oracle %u cases, maximum relative overestimate %.12Lg\n",cases,worst-1);
}
static void envelope_search_equivalence() {
    std::mt19937_64 random(0x715e40);
    std::uniform_real_distribution<long double> unit(0,1);
    long double worst=0;
    for(unsigned test=0;test<400;++test) {
        const auto radius=std::exp2(-16+20*unit(random)),k=1/radius;
        const auto a=std::exp2(-5+10*unit(random)),j=std::exp2(-5+22*unit(random));
        const auto feed=std::exp2(-12+10*unit(random));
        AffinePieceBounds bounds;
        bounds.rows.push_back({1,k,k*k,{feed*2,a,j}});
        bounds.rows.push_back({2,2*k,2*k*k,{feed*3,a*1.7L,j*1.5L}});
        const auto base=bounds.initialEnvelope(feed);
        const auto speed=bounds.velocityCeiling(feed);
        SCurvePathEnvelope envelope;envelope.curvature=k;
        envelope.rows.push_back({bounds.rows[0],1,0});
        envelope.rows.push_back({bounds.rows[1],2,0});
        const auto distance=radius*(.01L+6*unit(random));
        auto reference=base;
        auto time=makeSCurve(distance,0,0,reference).duration;
        // Independent original 48-bisection search, including candidate order.
        for(int step=0;step<=8;++step)for(auto acceleration:{base.acceleration,a}) {
            const auto velocity=base.velocity+(speed-base.velocity)*step/8;
            if(!envelope.fits({velocity,acceleration,base.jerk}))continue;
            long double lo=base.jerk,hi=j;
            if(envelope.fits({velocity,acceleration,hi}))lo=hi;
            else for(int iteration=0;iteration<48;++iteration) {
                const auto middle=(lo+hi)/2;
                if(envelope.fits({velocity,acceleration,middle}))lo=middle;else hi=middle;
            }
            const SCurveLimits candidate{velocity,acceleration,lo};
            const auto duration=makeSCurve(distance,0,0,candidate).duration;
            if(duration<time){time=duration;reference=candidate;}
        }
        const auto actual=envelope.dominatingEnvelope(base,speed,a,j,distance);
        require(envelope.fits(actual));
        require(actual.velocity>=base.velocity && actual.acceleration>=base.acceleration && actual.jerk>=base.jerk);
        const auto ratio=makeSCurve(distance,0,0,actual).duration/time;
        worst=std::max(worst,std::abs(ratio-1));
        require(std::abs(ratio-1)<1e-11L);
        for(int sample=0;sample<24;++sample) {
            const SCurveLimits candidate{speed*(.01L+1.5L*unit(random)),a*(.01L+2*unit(random)),j*2*unit(random)};
            long double slack;
            const auto admitted=envelope.fits(candidate,&slack);
            require(admitted==envelope.fits(candidate));
            require(admitted==(slack<=0));
        }
    }
    std::printf("Envelope search equivalence: 400 cases, maximum relative time difference %.12Lg\n",worst);
}

static void interior_speed_envelope() {
    for(auto radius:{5e-5L,0.02L}) for(auto jerk:{20.0L,312.5L,20000.0L}) {
        const auto k=1/radius;
        AffinePieceBounds bounds;bounds.rows.push_back({1,k,k*k,{.25L,12.5L,jerk}});
        const auto base=bounds.initialEnvelope(.06L);
        SCurvePathEnvelope envelope;envelope.curvature=k;
        envelope.rows.push_back({bounds.rows.front(),1,0});
        const auto distance=radius*std::acos(-1.0L)*.75L;
        const auto candidate=envelope.dominatingEnvelope(base,bounds.velocityCeiling(.06L),12.5L,jerk,distance);
        require(envelope.fits(candidate));
        require(candidate.velocity>=base.velocity && candidate.acceleration>=base.acceleration && candidate.jerk>=base.jerk);
        require(makeSCurve(distance,0,0,candidate).duration<=makeSCurve(distance,0,0,base).duration);
        if(radius==5e-5L && jerk==20) require(makeSCurve(distance,0,0,candidate).duration<.1L);
    }
}
static void controlled_clock_rows() {
    SCurvePathEnvelope envelope;
    envelope.rows.push_back({{1,0,0,{1,1,20}},0,0,4,8});
    require(!envelope.fits({.5L,1,10}));
    const SCurveLimits limits{.1L,.2L,1};
    require(envelope.fits(limits));
    const auto profile=makeSCurve(.4L,0,0,limits);
    for(const auto& phase:profile.segments)for(int sample=0;sample<=128;++sample) {
        const auto source=phase.state.advance(phase.duration*sample/128,phase.jerk);
        for(auto k:{0.L,.25L,.5L,.75L,1.L})for(auto first:{-4.L,0.L,4.L})for(auto second:{-8.L,0.L,8.L}) {
            const auto v=source.velocity*k,
                a=source.acceleration*k*k+source.velocity*first,
                j=phase.jerk*k*k*k+3*source.acceleration*k*first+source.velocity*second;
            require(std::abs(v)<=1 && std::abs(a)<=1 && std::abs(j)<=20);
        }
    }
    envelope.rows.front().clockFirst=-1;require(!envelope.fits(limits));
}

static void finite_profile_admission() {
    {
        // Raising J can make a previously unreachable V cap binding. The
        // V search must use that admitted higher-J profile as its anchor.
        const SCurveLimits seed{.1L,1,1};
        SCurvePathEnvelope physical;physical.rows.push_back({{1,0,0,{1,1,20}},0,0});
        const auto before=makeSCurve(.05L,0,0,seed);
        require(before.peak_velocity<seed.velocity);
        const auto found=fitFiniteSCurve(.05L,0,0,seed,1,20,before.duration,
            [&](const SCurveLimits& peaks){return physical.fits(peaks);});
        require(found.has_value() && found->velocity>seed.velocity);
        const auto profile=makeSCurve(.05L,0,0,*found);
        require(profile.duration<makeSCurve(.05L,0,0,{seed.velocity,1,20}).duration);
        require(physical.fits(finiteSCurveBounds(profile,*found)));
    }
    {
        // A fast generating seed is not a feasible incumbent. It must not
        // suppress an admitted, slower shape that still beats the old path.
        const SCurveLimits seed{.1L,1,20};
        SCurvePathEnvelope physical;physical.rows.push_back({{1,0,0,{1,1,2}},0,0});
        const auto found=fitFiniteSCurve(.01L,0,0,seed,1,20,1,
            [&](const SCurveLimits& peaks){return physical.fits(peaks);});
        require(found.has_value());
        const auto profile=makeSCurve(.01L,0,0,*found);
        require(physical.fits(finiteSCurveBounds(profile,*found)));
        require(profile.duration>makeSCurve(.01L,0,0,seed).duration);
        require(profile.duration<1);
    }
    const long double radius=.02L,k=1/radius;
    AffinePieceBounds bounds;bounds.rows.push_back({1,k,k*k,{.5L,2,20}});
    SCurvePathEnvelope envelope;envelope.curvature=k;
    envelope.rows.push_back({bounds.rows.front(),1,0});
    unsigned improved=0;
    for(auto distance:{.001L,.01L,.04L})for(auto speed:{0.L,.005L,.02L}) {
        const auto initial=bounds.initialEnvelope(.1L);
        const auto safe=envelope.dominatingEnvelope(initial,bounds.velocityCeiling(.1L),2,20,distance);
        if(speedTransitionDistance(speed,0,safe)>distance)continue;
        const auto controls=fitFiniteSCurve(distance,speed,0,safe,.1L,20,makeSCurve(distance,speed,0,safe).duration,
            [&](const SCurveLimits& peaks){return envelope.fits(peaks);}).value_or(safe);
        const auto old=makeSCurve(distance,speed,0,safe);
        const auto profile=makeSCurve(distance,speed,0,controls);
        require(profile.duration<=old.duration);
        if(profile.duration<old.duration)++improved;
        for(const auto& phase:profile.segments)for(int sample=0;sample<=100;++sample) {
            const auto state=phase.state.advance(phase.duration*sample/100,phase.jerk);
            const auto v=state.velocity,a=state.acceleration;
            // Circle-plane norms bound every signed Cartesian axis row.
            require(std::abs(v)<=.5L*(1+1e-12L));
            require(std::hypot(a,k*v*v)<=2*(1+1e-12L));
            require(std::hypot(phase.jerk-k*k*v*v*v,3*k*v*a)<=20*(1+1e-12L));
        }
    }
    require(improved>0);
}
static void canonical_profile_peak() {
    for(auto distance:{.001L,.01L,.1L})for(auto from:{0.L,.01L,.1L})
        for(auto velocity:{.3L,3.L})for(auto acceleration:{.2L,2.L})for(auto jerk:{1.L,20.L}) {
        const SCurveLimits limits{velocity,acceleration,jerk};
        if(speedTransitionDistance(from,0,limits)>distance)continue;
        const auto original=makeSCurve(distance,from,0,limits);
        if(original.peak_velocity>=velocity)continue;
        for(auto fraction:{.5L,.25L,.0625L}) {
            const SCurveLimits lowerJ{velocity,acceleration,jerk*fraction};
            if(speedTransitionDistance(from,0,lowerJ)>distance)continue;
            const auto slower=makeSCurve(distance,from,0,lowerJ);
            require(slower.peak_velocity<=original.peak_velocity*(1+1e-15L));
            require(slower.duration>=original.duration*(1-1e-15L));
        }
    }
    // Analytic S-curve: +1 for 1 s, -1 for 2 s, +1 for 1 s.
    // Peak velocity 1 is inside the middle phase, whose endpoint speeds
    // are both 1/2. Finite admission must retain that interior extremum.
    const SCurveLimits controls{2,2,1};
    const auto profile=makeSCurve(2,0,0,controls);
    require(profile.segments.size()==3);
    near(profile.duration,4);
    near(profile.segments[1].duration,2);
    require(profile.segments[1].state.acceleration>0);
    require(profile.segments[1].state.advance(2,-1).acceleration<0);
    const auto bounds=finiteSCurveBounds(profile,controls);
    require(bounds.velocity>=1 && bounds.velocity<1+1e-12L);
    require(bounds.acceleration>=1 && bounds.acceleration<1+1e-12L);
    const auto clock=makeRestSCurveOnClock(2,controls);
    require(clock.segments.size()==3 && clock.segments[1].duration_ns==2'000'000'000);
    for(auto distance:{1e-30L,1e-15L,.001L,.007L,.1L}) {
        const auto triangular=makeSCurve(distance,0,0,{2,3,20});
        require(triangular.segments.size()==3);
        near(triangular.end.position,distance);
    }
    const auto tinyCruise=makeSCurve(1e-30L,.1L,.1L,{2,3,20});
    require(tinyCruise.segments.size()==1 && tinyCruise.segments[0].jerk==0);
    require(tinyCruise.duration>0 && std::abs(tinyCruise.end.position-1e-30L)<1e-44L);
    const auto empty=makeSCurve(0,0,0,{2,3,20});
    require(empty.duration==0 && empty.segments.empty());
    require(reachableJerkLimitedSpeed(0,0,{2,3,20})==0);
}
static void finite_coalescence() {
    {
        const SCurveLimits seed{.1L,1,20};
        const auto incumbent=makeSCurve(.1L,0,0,seed);
        SCurvePathEnvelope physical;
        physical.rows.push_back({{1,0,0,{.11L,1,20}},0,0});
        size_t uncompetitiveProofs=0;
        const auto found=fitFiniteSCurve(.1L,0,0,seed,1,20,incumbent.duration,
            [&](const SCurveLimits& peaks) {
                if(makeSCurve(.1L,0,0,{1,1,peaks.jerk}).duration>=incumbent.duration)
                    ++uncompetitiveProofs;
                return physical.fits(peaks);
            });
        require(found.has_value() && uncompetitiveProofs==0);
        const auto profile=makeSCurve(.1L,0,0,*found);
        require(profile.duration<incumbent.duration);
        require(physical.fits(finiteSCurveBounds(profile,*found)));
    }
    {
        SCurvePathEnvelope envelope;
        envelope.rows.push_back({{1,1,1,{2,2,10}},0,0});
        long double slack;
        require(envelope.fits({1,1,2},&slack) && slack<0);
        require(!envelope.fits({1,1,8},&slack) && slack>0);
        // Acceleration is exactly on its cap throughout this J search, but
        // cannot restrict J. The signed search residual must follow jerk.
        for(unsigned i=0;i<=100;++i) {
            const SCurveLimits limits{1,1,2+i*.06L};
            require(envelope.fits(limits,&slack)==envelope.fits(limits));
            require(envelope.fits(limits)==(slack<=0));
        }
    }
    {
        std::vector<bool> admitted(64,true);admitted.back()=false;
        size_t witness=0,checks=0;
        auto check=[&](size_t piece){++checks;return admitted[piece];};
        require(!admitFiniteSCurveRange(0,64,witness,check) && checks==64);
        checks=0;
        require(!admitFiniteSCurveRange(0,64,witness,check) && checks==1);
        // Changed controls may admit the old witness and fail elsewhere.
        // Every query rechecks current constraints, rather than caching truth.
        admitted.back()=true;admitted[3]=false;checks=0;
        require(!admitFiniteSCurveRange(0,64,witness,check) && witness==3 && checks==5);
        admitted[3]=true;checks=0;
        require(admitFiniteSCurveRange(0,64,witness,check) && checks==64);
        checks=0;
        require(admitFiniteSCurveRange(16,32,witness,check) && checks==16);
        require(witness>=16 && witness<32);
        for(size_t query=0;query<128;++query) {
            for(size_t piece=0;piece<64;++piece)admitted[piece]=(piece+query)%17!=0;
            const auto first=query%32,end=first+query%33;
            const auto expected=std::all_of(admitted.begin()+first,admitted.begin()+end,
                [](bool value){return value;});
            require(admitFiniteSCurveRange(first,end,witness,check)==expected);
        }
    }
    {
        // A growing suffix must not repeatedly re-prove unchanged rejected
        // prefix pairs. Count proof work rather than imposing a CPU-dependent
        // deadline, while retaining every useful merge and endpoint state.
        constexpr size_t count=64;
        std::vector<SCurveBlock> blocks(count,{.1L,{.1L,1,1}});
        std::vector<SCurveLimits> controls(count,blocks.front().limits);
        std::vector<long double> speeds(count+1,0),caps(count+1,.1L);
        caps.front()=caps.back()=0;
        std::vector<size_t> boundaries;
        for(size_t i=0;i<=count;++i)boundaries.push_back(i);
        size_t proofs=0;
        const auto removed=coalesceFiniteSCurves(blocks,speeds,caps,controls,boundaries,
            [&](const SCurveBlock&,long double,long double,size_t,size_t end,long double,SCurveLimits& out) {
                ++proofs;if(end!=count)return false;
                out={.2L,1,20};return true;
            });
        require(removed==count-1 && blocks.size()==1 && proofs<=2*count);
        require(boundaries.front()==0 && boundaries.back()==count);
        require(speeds.front()==0 && speeds.back()==0);
        const auto profile=makeSCurve(blocks.front().distance,0,0,controls.front());
        near(profile.end.position,.1L*count);near(profile.end.velocity,0);near(profile.end.acceleration,0);
    }
    {
        // A conservative shared box cannot cover the incoming speed, but a
        // finite merged profile can. Admission still proves the original rows.
        std::vector<SCurveBlock> blocks{{.4L,{.3L,1,20}},{.2L,{.1L,1,20}}};
        std::vector<SCurveLimits> controls{blocks[0].limits,blocks[1].limits};
        std::vector<long double> speeds{.2L,.05L,0},caps{.2L,.1L,0};
        std::vector<size_t> boundaries{0,1,2};
        SCurvePathEnvelope physical;
        physical.rows.push_back({{1,0,0,{.4L,1,20}},0,0});
        const auto removed=coalesceFiniteSCurves(blocks,speeds,caps,controls,boundaries,
            [&](const SCurveBlock& spec,long double from,long double to,size_t first,size_t end,long double before,SCurveLimits& out) {
                require(from>spec.limits.velocity);require(first==0 && end==2);
                out={.4L,1,20};
                const auto profile=makeSCurve(spec.distance,from,to,out);
                require(profile.duration<before);
                require(physical.fits(finiteSCurveBounds(profile,out)));
                return true;
            });
        require(removed==1 && blocks.size()==1);
        require(speeds.front()==.2L && speeds.back()==0);
        require(boundaries.front()==0 && boundaries.back()==2);
    }
    for(bool stop:{false,true})for(bool accepts:{false,true}) {
        std::vector<SCurveBlock> blocks(4,{.1L,{.1L,1,1}});
        std::vector<SCurveLimits> controls(4,blocks.front().limits);
        std::vector<long double> speeds{0,.05L,stop?0:.05L,.05L,0},caps{0,.1L,stop?0:.1L,.1L,0};
        std::vector<size_t> boundaries{0,1,2,3,4};
        long double before=0;
        for(size_t i=0;i<blocks.size();++i)before+=makeSCurve(blocks[i].distance,speeds[i],speeds[i+1],controls[i]).duration;
        const auto removed=coalesceFiniteSCurves(blocks,speeds,caps,controls,boundaries,
            [&](const SCurveBlock& joined,long double from,long double to,size_t first,size_t end,long double before,SCurveLimits& out) {
                require(first<end && end<=4);near(joined.distance,.1L*(end-first));
                require(before>0);
                if(!accepts)return false;
                out={.2L,1,20};
                const auto peaks=finiteSCurveBounds(makeSCurve(joined.distance,from,to,out),out);
                require(peaks.velocity<=out.velocity && peaks.acceleration<=out.acceleration && peaks.jerk<=out.jerk);
                return true;
            });
        require(removed==(accepts?(stop?2:3):0));
        require(boundaries.front()==0 && boundaries.back()==4);
        require(speeds.front()==0 && speeds.back()==0);
        if(stop) {
            auto rest=std::find(boundaries.begin(),boundaries.end(),2);
            require(rest!=boundaries.end());const auto index=rest-boundaries.begin();
            require(speeds[index]==0 && caps[index]==0);
        }
        long double after=0;
        for(size_t i=0;i<blocks.size();++i) {
            const auto profile=makeSCurve(blocks[i].distance,speeds[i],speeds[i+1],controls[i]);
            after+=profile.duration;near(profile.end.position,blocks[i].distance);
            near(profile.end.velocity,speeds[i+1]);near(profile.end.acceleration,0);
        }
        require(accepts?after<before:after==before);
    }
}
int main() {
    controlled_clock_rows();
    cartesian_lowering_budgets();
    frame_root_bracket_bound();
    finite_coalescence();
    canonical_profile_peak();
    finite_profile_admission();
    interior_speed_envelope();
    envelope_search_equivalence();
    profile_state_bounds();
    const long double root=std::sqrt(0.5L),pi=std::acos(-1.0L);
    const std::vector<AffineDriveRow> corexy{
        {{1,0,0},{0.5L,2,20}},{{0,1,0},{0.5L,2,20}},
        {{1,1,0},{0.6L,1.2L,8}},{{1,-1,0},{0.6L,1.2L,8}}};
    for(auto sign:{-1,1}) {
        const auto line=AffinePieceBounds::straight({root,sign*root,0},corexy);
        const auto speed=line.velocityCeiling(1);
        const auto acceleration=line.accelerationCeiling(speed);
        const auto envelope=line.envelope(speed,acceleration);
        near(speed,0.6L/std::sqrt(2.0L));near(acceleration,1.2L/std::sqrt(2.0L));
        near(envelope.jerk,8/std::sqrt(2.0L));
    }
    const std::vector<AffineDriveRow> axes{{{1,0,0},{0.5L,2,20}},{{0,1,0},{0.5L,2,20}}};
    const auto arc=AffinePieceBounds::arc({1,0,0},{0,1,0},0.02L,0,2*pi,axes);
    near(arc.velocityCeiling(1),0.2L);
    const auto envelope=arc.envelope(0.05L,0.5L);
    for(int index=0;index<=1000;++index) {
        const auto angle=index*2*pi/1000;
        for(auto acceleration:{-envelope.acceleration,envelope.acceleration})
            for(auto jerk:{-envelope.jerk,envelope.jerk}) {
                const long double speed=envelope.velocity;
                const std::array<long double,3> tangent{-std::sin(angle),std::cos(angle),0};
                const std::array<long double,3> normal{-std::cos(angle)/0.02L,-std::sin(angle)/0.02L,0};
                for(const auto& row:axes) {
                    const auto q1=affineDot(row.coefficients,tangent),q2=affineDot(row.coefficients,normal);
                    require(std::abs(q1*speed)<=row.limits.velocity+1e-16L);
                    require(std::abs(q1*acceleration+q2*speed*speed)<=row.limits.acceleration+1e-16L);
                    require(std::abs(q1*jerk+3*q2*speed*acceleration-q1*speed*speed*speed/(0.02L*0.02L))
                        <=row.limits.jerk+1e-16L);
                }
            }
    }
    const auto tiny=AffinePieceBounds::arc({1,0,0},{0,1,0},1e-6L,0,1e-5L,axes);
    near(tiny.rows[0].first,std::sin(1e-5L));near(tiny.rows[0].second,1e6L);
    near(tiny.rows[1].first,1);near(tiny.rows[1].third,1e12L);
    for(long double start:{-9.0L,-0.1L,0.0L,0.5L,6.0L}) {
        const auto bound=affineSinusoidMaximum(2,-3,start,start+0.2L);
        for(int i=0;i<=100;++i) {
            const auto theta=start+0.2L*i/100;
            require(std::abs(2*std::cos(theta)-3*std::sin(theta))<=bound+1e-17L);
        }
    }
    std::printf("Affine piece bounds passed (%u assertions)\n",checks);
}
