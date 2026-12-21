#ifdef NDEBUG
#undef NDEBUG
#endif
#include "motionkit.h"
#include "redundancy_qp_fixtures.h"
#include <cassert>
#include <cmath>
#include <vector>
#include <iterator>

int main() {
    constexpr unsigned n=51;
    std::vector<mk_refinement_sample> s(n);
    std::vector<mk_refinement_solution> q(n),repeat(n);
    mk_refinement_limits limits{};limits.struct_size=sizeof(limits);limits.coordinate_count=1;
    limits.max_velocity[0]=.02;limits.max_acceleration[0]=.0001;
    limits.curvature_weight=.1;
    // Equal pulls to a wavy route and a straight seed: one cost at their mean.
    std::vector<mk_refinement_cost> pulls(n);
    for(unsigned i=0;i<n;++i) {
        auto &k=s[i];k.struct_size=sizeof(k);k.s=2.6*i/(n-1);k.feed=.01146;
        k.lower[0]=-.2;k.upper[0]=2.8;
        auto &pull=pulls[i];pull.struct_size=sizeof(pull);pull.sample=i;pull.coefficients[0]=1;
        pull.target=(k.s+.02*std::sin(20*k.s)+k.s)/2;pull.weight=2;
    }
    std::vector<mk_refinement_bound> bounds(2);
    for(auto &pin:bounds){pin.struct_size=sizeof(pin);pin.coefficients[0]=1;}
    bounds[0].sample=0;bounds[0].lower=bounds[0].upper=0;
    bounds[1].sample=n-1;bounds[1].lower=bounds[1].upper=2.6;
    assert(mk_refine_redundancy(&limits,s.data(),n,bounds.data(),2,pulls.data(),n,q.data())==MK_OK);
    assert(mk_refine_redundancy(&limits,s.data(),n,bounds.data(),2,pulls.data(),n,repeat.data())==MK_OK);
    for(unsigned i=0;i<n;++i) {
        assert(q[i].value[0]==repeat[i].value[0]);assert(q[i].first[0]==repeat[i].first[0]);
        assert(std::abs(q[i].first[0])*.01146<=.02+1e-8);
        assert(std::abs(q[i].second[0])*.01146*.01146<=.0001+1e-10);
        assert(std::abs(q[i].value[0]-s[i].s)<.004);
    }
    for(unsigned i=0;i+1<n;++i)for(unsigned k=0;k<=100;++k) {
        const double h=s[i+1].s-s[i].s,t=k/100.,delta=q[i+1].value[0]-q[i].value[0];
        const double b=q[i].first[0],c=3*delta/(h*h)-(2*b+q[i+1].first[0])/h;
        const double d=-2*delta/(h*h*h)+(b+q[i+1].first[0])/(h*h),x=t*h;
        assert(std::abs(b+x*(2*c+3*x*d))*.01146<=.02+1e-8);
        assert(std::abs(2*c+6*x*d)*.01146*.01146<=.0001+1e-10);
        if(i+2<n && k==100)assert(std::abs(2*c+6*x*d-q[i+1].second[0])<1e-6);
    }
    // A pinned displacement cannot be supplied at an impossibly low drive speed.
    limits.max_velocity[0]=.005;
    assert(mk_refine_redundancy(&limits,s.data(),n,bounds.data(),2,pulls.data(),n,q.data())==MK_ERROR_GENERATION);
    limits.max_velocity[0]=.02;
    mk_refinement_bound arm{};arm.struct_size=sizeof(arm);arm.sample=n/2;arm.coefficients[0]=1;
    arm.lower=1.29;arm.upper=1.31;
    bounds.push_back(arm);
    assert(mk_refine_redundancy(&limits,s.data(),n,bounds.data(),3,pulls.data(),n,q.data())==MK_OK);
    assert(q[n/2].value[0]>=1.29-1e-7 && q[n/2].value[0]<=1.31+1e-7);
    arm.lower=3;arm.upper=4;
    bounds[2]=arm;
    assert(mk_refine_redundancy(&limits,s.data(),n,bounds.data(),3,pulls.data(),n,q.data())==MK_ERROR_GENERATION);
    s[1].s=s[0].s;
    assert(mk_refine_redundancy(&limits,s.data(),n,bounds.data(),2,pulls.data(),n,q.data())==MK_ERROR_INVALID_ARGUMENT);
    // Quantized lattice route: a constant-rate turntable seen through a
    // 0.25 rad grid. A joint-rate cost inside half-cell bands recovers it.
    {
        constexpr unsigned m=33;const double slope=.196/.0589;
        std::vector<mk_refinement_sample> knots(m);std::vector<mk_refinement_solution> fit(m);
        std::vector<mk_refinement_bound> bands;std::vector<mk_refinement_cost> costs;
        mk_refinement_limits free{};free.struct_size=sizeof(free);free.coordinate_count=1;
        // Free rates: no drive limits apply to the untimed fit.
        free.max_velocity[0]=free.max_acceleration[0]=INFINITY;free.curvature_weight=.01;
        for(unsigned i=0;i<m;++i){auto &k=knots[i];k={};k.struct_size=sizeof(k);k.s=.0589*i;k.feed=1;
            const double route=.25*std::round(slope*k.s/.25);k.lower[0]=-10;k.upper[0]=10;
            mk_refinement_bound band{};band.struct_size=sizeof(band);band.sample=i;band.coefficients[0]=1;
            band.lower=route-.125;band.upper=route+.125;bands.push_back(band);
            mk_refinement_cost rate{};rate.struct_size=sizeof(rate);rate.sample=i;rate.derivative=1;
            rate.coefficients[0]=1;rate.target=slope;rate.weight=1;costs.push_back(rate);
        }
        bands[0].lower=bands[0].upper=0;
        assert(mk_refine_redundancy(&free,knots.data(),m,bands.data(),m,costs.data(),m,fit.data())==MK_OK);
        for(unsigned i=0;i<m;++i)assert(std::abs(fit[i].value[0]-slope*knots[i].s)<1e-3);
        costs[0].derivative=2;
        assert(mk_refine_redundancy(&free,knots.data(),m,bands.data(),m,costs.data(),m,fit.data())==MK_ERROR_INVALID_ARGUMENT);
        costs[0].derivative=1;free.max_acceleration[0]=1;
        assert(mk_refine_redundancy(&free,knots.data(),m,bands.data(),m,costs.data(),m,fit.data())==MK_ERROR_INVALID_ARGUMENT);
    }
    // One-sided costs: a clearance is free once met and exact while unmet.
    {
        constexpr unsigned m=5;
        std::vector<mk_refinement_sample> knots(m);std::vector<mk_refinement_solution> fit(m);
        std::vector<mk_refinement_cost> costs;
        mk_refinement_limits free{};free.struct_size=sizeof(free);free.coordinate_count=1;
        free.max_velocity[0]=free.max_acceleration[0]=INFINITY;free.curvature_weight=0;
        for(unsigned i=0;i<m;++i){auto &k=knots[i];k={};k.struct_size=sizeof(k);k.s=.1*i;k.feed=1;k.lower[0]=-10;k.upper[0]=10;
            mk_refinement_cost pull{};pull.struct_size=sizeof(pull);pull.sample=i;pull.coefficients[0]=1;pull.weight=1;
            costs.push_back(pull);
            mk_refinement_cost clearance=pull;clearance.side=MK_COST_BELOW_TARGET;clearance.target=.5;clearance.weight=100;
            costs.push_back(clearance);
        }
        assert(mk_refine_redundancy(&free,knots.data(),m,nullptr,0,costs.data(),static_cast<uint32_t>(costs.size()),fit.data())==MK_OK);
        for(unsigned i=0;i<m;++i)assert(std::abs(fit[i].value[0]-50./101)<1e-5);
        for(auto &cost:costs)if(cost.side!=MK_COST_BOTH_SIDES){cost.side=MK_COST_ABOVE_TARGET;}
        assert(mk_refine_redundancy(&free,knots.data(),m,nullptr,0,costs.data(),static_cast<uint32_t>(costs.size()),fit.data())==MK_OK);
        for(unsigned i=0;i<m;++i)assert(std::abs(fit[i].value[0])<1e-5);
        costs[1].side=3;
        assert(mk_refine_redundancy(&free,knots.data(),m,nullptr,0,costs.data(),static_cast<uint32_t>(costs.size()),fit.data())==MK_ERROR_INVALID_ARGUMENT);
    }
    // Very short spans (sub-millimetre touch/seat moves) must stay well-conditioned.
    for(double span:{5e-4,1e-5}){
        mk_refinement_limits free{};free.struct_size=sizeof(free);free.coordinate_count=1;
        free.max_velocity[0]=free.max_acceleration[0]=INFINITY;free.curvature_weight=.01;
        mk_refinement_sample knots[2]{};mk_refinement_solution fit[2]{};
        for(unsigned i=0;i<2;++i){knots[i].struct_size=sizeof(knots[i]);knots[i].s=i*span;knots[i].feed=1;
            knots[i].lower[0]=-1e6;knots[i].upper[0]=1e6;}
        mk_refinement_bound pin{};pin.struct_size=sizeof(pin);pin.sample=0;pin.coefficients[0]=1;
        std::vector<mk_refinement_cost> costs;
        for(unsigned i=0;i<2;++i){
            mk_refinement_cost pull{};pull.struct_size=sizeof(pull);pull.sample=i;pull.coefficients[0]=1;pull.weight=500;
            costs.push_back(pull);
            mk_refinement_cost rate{};rate.struct_size=sizeof(rate);rate.sample=i;rate.derivative=1;
            rate.coefficients[0]=1;rate.target=-.001;rate.weight=.06;costs.push_back(rate);
        }
        assert(mk_refine_redundancy(&free,knots,2,&pin,1,costs.data(),static_cast<uint32_t>(costs.size()),fit)==MK_OK);
        assert(std::abs(fit[0].value[0])<1e-6 && std::abs(fit[1].value[0])<1e-4);
    }
    // Actual roll-only weldment input, with nonuniform stopped-section knots.
    // The original 500-iteration budget rejected this feasible problem.
    std::vector<mk_refinement_sample> captured(std::size(weldment_samples));
    std::vector<mk_refinement_bound> capturedBounds(std::size(weldment_bounds));
    std::vector<mk_refinement_cost> capturedCosts(captured.size());
    for(size_t i=0;i<captured.size();++i){auto &k=captured[i];k={};k.struct_size=sizeof(k);
        k.s=weldment_samples[i][0];k.feed=weldment_samples[i][1];k.lower[0]=-1e6;k.upper[0]=1e6;
        // The captured objective, route (1) + seed (10) pulls and a linear
        // posture term, is one squared cost up to a constant.
        auto &c=capturedCosts[i];c={};c.struct_size=sizeof(c);c.sample=static_cast<uint32_t>(i);c.coefficients[0]=1;
        c.weight=11;c.target=(2*weldment_samples[i][2]+20*weldment_samples[i][3]-weldment_samples[i][4])/22;
    }
    for(size_t i=0;i<capturedBounds.size();++i){auto &b=capturedBounds[i];b={};b.struct_size=sizeof(b);
        b.sample=static_cast<uint32_t>(weldment_bounds[i][0]);b.derivative=static_cast<uint32_t>(weldment_bounds[i][1]);
        b.coefficients[0]=weldment_bounds[i][2];b.lower=weldment_bounds[i][3];b.upper=weldment_bounds[i][4];
    }
    limits.max_velocity[0]=1e6;limits.max_acceleration[0]=8e5;
    limits.curvature_weight=.01;
    std::vector<mk_refinement_solution> checked(captured.size());
    assert(mk_refine_redundancy(&limits,captured.data(),static_cast<uint32_t>(captured.size()),
        capturedBounds.data(),static_cast<uint32_t>(capturedBounds.size()),
        capturedCosts.data(),static_cast<uint32_t>(capturedCosts.size()),checked.data())==MK_OK);
    for(const auto &b:capturedBounds){const auto &v=checked[b.sample];
        const double value=b.coefficients[0]*(b.derivative==0?v.value[0]:b.derivative==1?v.first[0]:v.second[0]);
        assert(value>=b.lower-1e-7 && value<=b.upper+1e-7);
    }

}
