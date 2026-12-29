#ifndef MOTIONKIT_SCURVE_PATH_ENVELOPE_HPP
#define MOTIONKIT_SCURVE_PATH_ENVELOPE_HPP

#include "affine_piece_bounds.hpp"

namespace motionkit {
struct SCurveFrameBounds {long double acceleration,jerk;};
// Every forward S-curve with zero acceleration at its block ends satisfies
// a^2 <= min(A^2, 2*J*min(v,V-v)), independent of its endpoint speeds.
// Each ramp gives a^2=2*J*delta_v; the other ramp and v_peak<=V give
// the complementary bound. The constant-acceleration plateau obeys both.
inline SCurveFrameBounds scurveFrameBounds(const SCurveLimits& limits,long double curvature) {
    const auto V=limits.velocity,A=limits.acceleration,J=limits.jerk;
    if(!std::isfinite(V) || !std::isfinite(A) || !std::isfinite(J) || !std::isfinite(curvature) ||
            V<=0 || A<=0 || J<0 || curvature<0)
        throw std::invalid_argument("S-curve state bounds need finite positive limits and nonnegative curvature");
    if(J==0) return {curvature*V*V,curvature*curvature*V*V*V};
    const auto k2=curvature*curvature;
    // The last ramp leaves the plateau at x=v/V=1-u. Keep u itself: recovering
    // it as 1-begin cancels to a few digits for a short ramp, and the "upper"
    // bound then falls below the acceleration it encloses (visibly so where
    // long double is IEEE double: MSVC, ARM macOS).
    const auto u=std::min(0.5L,A*A/(2*J*V));
    const auto begin=1-u;
    auto a2=[&](long double x,long double complement) {
        return std::min(A*A,2*J*V*std::min(x,complement));
    };
    auto squaredJerk=[&](long double x,long double complement) {
        const auto v=V*x,tangent=J+k2*v*v*v;
        return tangent*tangent+9*k2*v*v*a2(x,complement);
    };
    auto squaredAcceleration=[&](long double x,long double complement) {
        const auto v=V*x;return a2(x,complement)+k2*v*v*v*v;
    };
    // On the plateau and the first ramp the squared jerk increases with v.
    // On the last ramp its stationary equation, with x=v/V, is
    // (k^2*V^3/J)*x^4 - 8*x + 6 = 0. Its derivative has one turning point.
    long double maximum=std::max(squaredJerk(begin,u),squaredJerk(1,0));
    const auto eta=k2*V*V*V/J;
    auto stationary=[&](long double x) {return eta*x*x*x*x-8*x+6;};
    // If eta>=2, the quartic's minimum is nonnegative: at its
    // turning point x_c=(2/eta)^(1/3), g(x_c)=6*(1-x_c)>=0.
    // Otherwise it decreases on [0,1] and has at most one relevant root.
    // The root polynomial has coefficients eta in [0,2), -8, 6 on
    // normalized x in [0,1]; no geometry/time polynomial is composed here.
    const auto arithmetic=64*std::numeric_limits<long double>::epsilon();
    const auto error=arithmetic*(eta+14);
    if(eta<2 && stationary(begin)>-error) {
        long double lo=begin,hi=1;
        // Newton from the left and the chord from both endpoints converge
        // quickly on this decreasing convex quartic. Every discarded interval
        // has a sign proved with an arithmetic enclosure. An inconclusive sign
        // retains a root enclosure using lower bounds on |g'| and g''.
        // The target limits only overestimation of the squared jerk bound;
        // the interpolation remainder below remains authoritative at any width.
        const auto normalized_second=132*eta+30*eta*eta;
        const auto target=normalized_second>0 ? std::sqrt(8*std::numeric_limits<double>::epsilon()/normalized_second) : 1.L;
        auto refine=[&](long double x) {
            if(!(x>lo && x<hi))x=(lo+hi)/2;
            const auto value=stationary(x);
            if(value>error)lo=x;
            else if(value < -error)hi=x;
            else {
                // g decreases and is convex on [lo,hi]. Its derivative has
                // magnitude at least d, and g'' is at least m. Either gives
                // a root enclosure when floating-point signs are inconclusive.
                const auto d=std::max(0.L,8-4*eta*hi*hi*hi*(1+arithmetic));
                const auto m=12*eta*lo*lo*(1-arithmetic);
                auto radius=hi-lo;
                const auto residual=std::abs(value)+error;
                if(d>0)radius=std::min(radius,residual/d*(1+arithmetic));
                if(m>0)radius=std::min(radius,std::sqrt(2*residual/m)*(1+arithmetic));
                lo=std::max(lo,std::nextafter(x-radius,-std::numeric_limits<long double>::infinity()));
                hi=std::min(hi,std::nextafter(x+radius,std::numeric_limits<long double>::infinity()));
                return true;
            }
            return false;
        };
        for(int iteration=0;iteration<12 && hi-lo>target;++iteration) {
            const auto left=stationary(lo),slope=4*eta*lo*lo*lo-8;
            if(refine(lo-left/slope))break;
            if(hi-lo<=target)break;
            const auto right=stationary(hi),at_left=stationary(lo);
            if(refine(lo-at_left*(hi-lo)/(right-at_left)))break;
        }
        for(int iteration=0;iteration<24 && hi-lo>target;++iteration)
            if(refine((lo+hi)/2))break;
        // On this ramp, f(x)=J²+18*J*B*x²-16*J*B*x³+B²*x⁶,
        // B=k²*V³, so |f''|<=132*J*B+30*B² on [0,1]. Linear
        // interpolation bounds the maximum on the root bracket by its
        // endpoint maximum plus M*(hi-lo)²/8. This retains an upper bound
        // without resolving the quartic root to the full coefficient precision.
        const auto B=k2*V*V*V;
        auto rampSquared=[&](long double x) {
            const auto v=V*x,tangent=J+B*x*x*x;
            return tangent*tangent+18*k2*J*V*v*v*(1-x);
        };
        const auto secondDerivative=132*J*B+30*B*B,width=hi-lo;
        maximum=std::max(maximum,std::max(rampSquared(lo),rampSquared(hi))+
            secondDerivative*width*width/8);
    }
    // Acceleration squared is convex on the last ramp; earlier values
    // cannot exceed its beginning (the largest v at peak acceleration).
    const auto acceleration=std::sqrt(std::max(squaredAcceleration(begin,u),squaredAcceleration(1,0)));
    const auto roundoff=1+64*std::numeric_limits<long double>::epsilon();
    return {acceleration*roundoff,std::sqrt(maximum)*roundoff};
}
struct SCurvePathRow {
    AffineRowDerivatives derivatives;
    // R bounds norm(q',q''/k); E bounds |q'''+k^2*q'|. This identity
    // does not assume a circle and also covers affine drive-distance columns.
    long double paired,closure;
    long double clockFirst=0,clockSecond=0;
};
class SCurvePathEnvelope {
public:
    long double curvature=0;
    std::vector<SCurvePathRow> rows;
    // Optional signed slack serves the bracket search. Its sign uses the same
    // comparisons as admission; collecting it evaluates all rows, whereas a
    // plain certificate retains the cheap early exits and lazy frame proof.
    bool fits(const SCurveLimits& limits,long double* slack=nullptr) const {
        const auto V=limits.velocity,A=limits.acceleration,J=limits.jerk;
        if(slack)*slack=std::numeric_limits<long double>::infinity();
        if(!std::isfinite(V) || !std::isfinite(A) || !std::isfinite(J) ||
                !std::isfinite(curvature) || curvature<0 || !(V>0) || !(A>0) || J<0) return false;
        const auto peakAcceleration=std::min(A,std::sqrt(J*V));
        long double peakVA=0;
        if(J>0) {
            const auto threshold=A*A/(2*J);
            peakVA=threshold>=V/3 ? std::sqrt(8*J*V*V*V/27) : A*(V-threshold);
        }
        SCurveFrameBounds frame{};
        bool haveFrame=false,admitted=true;
        long double margin=-1;
        for(const auto& row:rows) {
            const auto& d=row.derivatives;
            if(!std::isfinite(row.clockFirst) || row.clockFirst<0 ||
                    !std::isfinite(row.clockSecond) || row.clockSecond<0)return false;
            // V is fixed throughout this J search. A violated velocity cap
            // has no root in J, hence the positive-infinite search slack.
            if(d.first*V>d.limits.velocity) return false;
            auto a=d.first*peakAcceleration+d.second*V*V;
            auto j=d.first*J+3*d.second*peakVA+d.third*V*V*V;
            const bool sourceFits=a+row.clockFirst*d.first*V<=d.limits.acceleration &&
                j+3*row.clockFirst*a+row.clockSecond*d.first*V<=d.limits.jerk;
            if(!slack && sourceFits)continue;
            if((d.second!=0 || d.third!=0) && curvature>0) {
                if(!haveFrame){frame=scurveFrameBounds(limits,curvature);haveFrame=true;}
                a=std::min(a,row.paired*frame.acceleration);
                j=std::min(j,row.paired*frame.jerk+row.closure*V*V*V);
            }
            // Complete joint-space clock chain rule. The physical row is
            // distinct from the original operating row; both must admit the
            // same source profile. Use the unmodified source A in jerk.
            j+=3*row.clockFirst*a+row.clockSecond*d.first*V;
            a+=row.clockFirst*d.first*V;
            if(a>d.limits.acceleration || j>d.limits.jerk) {
                if(!slack)return false;
                admitted=false;
            }
            if(slack) {
                margin=std::max(margin,(j-d.limits.jerk)/d.limits.jerk);
                // At fixed V/A this naive acceleration bound holds for every
                // J, since peakAcceleration <= A and the frame proof can only
                // tighten it. A satisfied constant must not mask the changing
                // jerk residual and stall interpolation at zero search slack.
                // The actual acceleration comparison above remains unchanged.
                const auto fixedAcceleration=d.first*A+d.second*V*V+row.clockFirst*d.first*V;
                if(fixedAcceleration>d.limits.acceleration)
                    margin=std::max(margin,(a-d.limits.acceleration)/d.limits.acceleration);
            }
        }
        if(slack)*slack=margin;
        return admitted;
    }
    // Retain the original safe envelope unless this one dominates it in all
    // three controls. Reachability and every block's minimum time can only
    // improve; no rest-only optimisation is substituted for through motion.
    SCurveLimits dominatingEnvelope(const SCurveLimits& base,long double speed,long double acceleration,
            long double upperJerk,long double distance) const {
        auto result=base;
        auto duration=makeSCurve(distance,0,0,result).duration;
        if(speed<=base.velocity && acceleration<=base.acceleration && upperJerk<=base.jerk)
            return result;
        // The pure centripetal speed ceiling can leave no tangential jerk
        // capacity at all. Search interior speeds as well as that ceiling;
        // every candidate must still dominate the original through envelope.
        long double previousVelocity=-1;
        for(int step=0;step<=8;++step) {
            const auto v=base.velocity+(speed-base.velocity)*step/8;
            if(v==previousVelocity)continue;
            previousVelocity=v;
            for(unsigned choice=0;choice<2;++choice) {
                const auto a=choice?acceleration:base.acceleration;
                if(choice && a==base.acceleration)continue;
                if(!fits({v,a,base.jerk})) continue;
                long double lo=base.jerk,hi=upperJerk;
                if(fits({v,a,hi})) lo=hi;
                else {
                    // Illinois interpolation accelerates the monotone jerk-cap
                    // bracket. The exact feasible/infeasible endpoints are kept;
                    // only interpolation weights are halved after a repeated side.
                    // Bisection retains the original 48-step bracket precision.
                    const auto target=(hi-lo)*std::ldexp(1.L,-48);
                    long double left,right;
                    fits({v,a,lo},&left);fits({v,a,hi},&right);
                    int last=0;
                    for(int iteration=0;iteration<16 && hi-lo>target;++iteration) {
                        auto x=lo-left*(hi-lo)/(right-left);
                        if(!std::isfinite(x) || !(x>lo && x<hi))x=(lo+hi)/2;
                        if(!(x>lo && x<hi))break;
                        long double value;
                        if(fits({v,a,x},&value)) {
                            lo=x;left=value;
                        if(value==0) {
                            const auto adjacent=std::nextafter(lo,hi);
                            if(adjacent<hi && !fits({v,a,adjacent})) {hi=adjacent;break;}
                        }
                            if(last==1)right/=2;
                            last=1;
                        } else {
                            hi=x;right=value;
                            if(last==-1)left/=2;
                            last=-1;
                        }
                    }
                    for(int iteration=0;iteration<48 && hi-lo>target;++iteration) {
                        const auto middle=(lo+hi)/2;
                        if(!(middle>lo && middle<hi))break;
                        if(fits({v,a,middle}))lo=middle;else hi=middle;
                    }
                }
                const SCurveLimits candidate{v,a,lo};
                const auto time=makeSCurve(distance,0,0,candidate).duration;
                if(time<duration) {result=candidate;duration=time;}
            }
        }
        result.validate();return result;
    }
};
}
#endif
