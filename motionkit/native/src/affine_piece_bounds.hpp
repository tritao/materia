#ifndef MOTIONKIT_AFFINE_PIECE_BOUNDS_HPP
#define MOTIONKIT_AFFINE_PIECE_BOUNDS_HPP

#include "scurve_profile.hpp"
#include <array>

namespace motionkit {
struct AffineDriveRow {
    std::array<long double,3> coefficients;
    SCurveLimits limits;
};
struct AffineRowDerivatives {
    long double first, second, third;
    SCurveLimits limits;
};
inline long double affineDot(const std::array<long double,3>& a,const std::array<long double,3>& b) {
    return a[0]*b[0]+a[1]*b[1]+a[2]*b[2];
}
inline void requireAffineRows(const std::vector<AffineDriveRow>& rows) {
    if(rows.empty()) throw std::invalid_argument("Affine timing needs joint and motor rows");
    for(const auto& row:rows) {
        row.limits.validate();
        for(auto value:row.coefficients) if(!std::isfinite(value))
            throw std::invalid_argument("Affine rows must be finite");
    }
}
inline void requireUnitVector(const std::array<long double,3>& direction) {
    const auto norm=affineDot(direction,direction);
    if(!std::isfinite(norm) || std::abs(norm-1)>1e-12L)
        throw std::invalid_argument("Affine path directions must use arc length");
}
// Exact extremum of |a*cos(theta)+b*sin(theta)| over the authored sweep.
inline long double affineSinusoidMaximum(long double a,long double b,long double begin,long double end) {
    if(!std::isfinite(begin) || !std::isfinite(end))
        throw std::invalid_argument("Arc angles must be finite");
    if(begin>end) std::swap(begin,end);
    const long double pi=std::acos(-1.0L),radius=std::hypot(a,b),sweep=end-begin;
    if(radius==0 || sweep>=pi) return radius;
    begin=std::remainder(begin,2*pi);end=begin+sweep;
    long double maximum=std::max(std::abs(a*std::cos(begin)+b*std::sin(begin)),
        std::abs(a*std::cos(end)+b*std::sin(end)));
    const long double phase=std::atan2(b,a);
    if(phase+pi*std::ceil((begin-phase)/pi)<=end) maximum=radius;
    return maximum;
}
// Bounds are on physical rows, including motor-space rows, not tool coordinates.
// For |s'|<=v and |s''|<=a the pullback is
// |q''|<=first*a+second*v^2;
// |q'''|<=first*j+3*second*v*a+third*v^3.
class AffinePieceBounds {
public:
    std::vector<AffineRowDerivatives> rows;
    static AffinePieceBounds straight(const std::array<long double,3>& direction,
            const std::vector<AffineDriveRow>& drives) {
        requireAffineRows(drives);requireUnitVector(direction);
        AffinePieceBounds result;
        for(const auto& drive:drives)
            result.rows.push_back({std::abs(affineDot(drive.coefficients,direction)),0,0,drive.limits});
        return result;
    }
    static AffinePieceBounds arc(const std::array<long double,3>& u,const std::array<long double,3>& v,
            long double radius,long double begin,long double end,const std::vector<AffineDriveRow>& drives) {
        requireAffineRows(drives);requireUnitVector(u);requireUnitVector(v);
        if(std::abs(affineDot(u,v))>1e-12L || !std::isfinite(radius) || radius<=0)
            throw std::invalid_argument("Affine arcs need an orthonormal plane and positive radius");
        AffinePieceBounds result;
        for(const auto& drive:drives) {
            const auto a=affineDot(drive.coefficients,u),b=affineDot(drive.coefficients,v);
            const auto first=affineSinusoidMaximum(b,-a,begin,end);
            result.rows.push_back({first,affineSinusoidMaximum(a,b,begin,end)/radius,
                first/(radius*radius),drive.limits});
        }
        return result;
    }
    long double velocityCeiling(long double feed) const {
        if(!std::isfinite(feed) || feed<=0) throw std::invalid_argument("Affine timing needs a positive feed ceiling");
        for(const auto& row:rows) {
            if(row.first>0) feed=std::min(feed,row.limits.velocity/row.first);
            if(row.second>0) feed=std::min(feed,std::sqrt(row.limits.acceleration/row.second));
            if(row.third>0) feed=std::min(feed,std::cbrt(row.limits.jerk/row.third));
        }
        return feed;
    }
    long double accelerationCeiling(long double speed) const {
        if(!std::isfinite(speed) || speed<0)
            throw std::invalid_argument("Affine acceleration bounds need finite nonnegative speed");
        long double result=std::numeric_limits<long double>::infinity();
        for(const auto& row:rows) {
            const auto remaining=row.limits.acceleration-row.second*speed*speed;
            if(remaining<0) return 0;
            if(row.first>0) result=std::min(result,remaining/row.first);
        }
        return result;
    }
    // Pull back an initial tangential box, then shrink it by the exact
    // homogeneity of V/A/J under time dilation. This is a closed-form safe
    // initial envelope; it introduces no empirical reserve. Straight pieces
    // have zero curvature terms and therefore receive no shrinkage.
    SCurveLimits initialEnvelope(long double feed) const {
        const auto speed=velocityCeiling(feed);
        long double acceleration=std::numeric_limits<long double>::infinity(),jerk=acceleration;
        for(const auto& row:rows) if(row.first>0) {
            acceleration=std::min(acceleration,row.limits.acceleration/row.first);
            jerk=std::min(jerk,row.limits.jerk/row.first);
        }
        SCurveLimits initial{speed,acceleration,jerk};initial.validate();
        long double dilation=1;
        for(const auto& row:rows) {
            const auto a=row.first*acceleration+row.second*speed*speed;
            const auto j=row.first*jerk+3*row.second*speed*acceleration+row.third*speed*speed*speed;
            dilation=std::max({dilation,std::sqrt(a/row.limits.acceleration),std::cbrt(j/row.limits.jerk)});
        }
        SCurveLimits result{speed/dilation,acceleration/(dilation*dilation),jerk/(dilation*dilation*dilation)};
        result.validate();return result;
    }
    SCurveLimits envelope(long double speed,long double acceleration) const {
        if(!std::isfinite(speed) || speed<=0 || !std::isfinite(acceleration) || acceleration<=0 ||
                speed>velocityCeiling(speed) || acceleration>accelerationCeiling(speed))
            throw std::invalid_argument("Affine timing envelope exceeds its physical rows");
        long double jerk=std::numeric_limits<long double>::infinity();
        for(const auto& row:rows) {
            const auto remaining=row.limits.jerk-3*row.second*speed*acceleration-row.third*speed*speed*speed;
            if(remaining<=0) throw std::invalid_argument("Affine timing envelope has no tangential jerk capacity");
            if(row.first>0) jerk=std::min(jerk,remaining/row.first);
        }
        SCurveLimits result{speed,acceleration,jerk};result.validate();return result;
    }
};
}
#endif
