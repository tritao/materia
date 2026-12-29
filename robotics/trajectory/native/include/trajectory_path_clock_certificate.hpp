#ifndef MOTIONKIT_PATH_CLOCK_CERTIFICATE_HPP
#define MOTIONKIT_PATH_CLOCK_CERTIFICATE_HPP

#include "trajectory_path_clock_filter.hpp"
#include <type_traits>

namespace motionkit {

struct PathClockRowBounds {
    long double velocity,acceleration,jerk;
};
struct PathClockRowReserve {
    long double acceleration=0,jerk=0;
};
enum class PathClockRowRefusal {
    None,InvalidBounds,Velocity,Acceleration,Jerk
};
struct PathClockRowCertificate {
    PathClockRowRefusal refusal=PathClockRowRefusal::InvalidBounds;
    PathClockRowBounds physical{},mapped{};
    PathClockRowReserve reserve{};
    bool accepted() const noexcept {return refusal==PathClockRowRefusal::None;}
};

enum class PathClockSourceEnd {Moving,CertifiedRest};
enum class PathClockGuardRefusal {None,InvalidWindow,InsufficientSupport};
struct PathClockGuardCertificate {
    PathClockGuardRefusal refusal=PathClockGuardRefusal::InvalidWindow;
    std::int64_t requiredGuardNs=0;
    bool usesFinalRest=false;
    bool accepted() const noexcept {return refusal==PathClockGuardRefusal::None;}
};

// CertifiedRest must come from the source endpoint certificate, never merely
// from an authored flag. Bounds/geometry must cover both primary and guard.
inline PathClockGuardCertificate certifyPathClockGuard(std::int64_t primaryBeginNs,
        std::int64_t primaryEndNs,std::int64_t guardedEndNs,PathClockSourceEnd end,
        const PathClockRateFilter& filter) noexcept {
    PathClockGuardCertificate result;
    if(primaryBeginNs<0 || primaryEndNs<=primaryBeginNs || guardedEndNs<primaryEndNs)return result;
    // A boundary can be crossed during an owner step. Automatic braking on the
    // next step can consume one extra source period before its <=1.5T support.
    result.requiredGuardNs=filter.stopSupportNs()+filter.ownerPeriodNs();
    if(guardedEndNs-primaryEndNs>=result.requiredGuardNs)result.refusal=PathClockGuardRefusal::None;
    else if(end==PathClockSourceEnd::CertifiedRest) {
        result.refusal=PathClockGuardRefusal::None;result.usesFinalRest=true;
    } else result.refusal=PathClockGuardRefusal::InsufficientSupport;
    return result;
}

// Source bounds must cover the actual executed source polynomial and its
// complete ready stopping support, including coefficient/evaluation errors.
// Call for every joint AND motor row. This is a clock-transform certificate,
// not a geometry/drive-check substitute or an admission of clock-step events.
// Arithmetic follows the selected executor precision with outward rounding.
template<class Real=double>
PathClockRowCertificate certifyPathClockRow(const PathClockRowBounds& source,
        const PathClockRowBounds& physical,const PathClockRateFilter& filter,
        const PathClockRowReserve& reserve={}) noexcept {
    static_assert(std::is_floating_point<Real>::value && std::numeric_limits<Real>::is_iec559,
        "Path clock certification needs IEEE execution arithmetic");
    PathClockRowCertificate result;result.physical=physical;result.reserve=reserve;
    for(auto value:{source.velocity,source.acceleration,source.jerk,physical.velocity,
            physical.acceleration,physical.jerk,reserve.acceleration,reserve.jerk})
        if(!std::isfinite(value) || value<0)return result;
    if(reserve.acceleration>physical.acceleration || reserve.jerk>physical.jerk)return result;
    const auto infinity=std::numeric_limits<Real>::infinity();
    const auto upper=[&](long double value)->Real {
        Real converted=static_cast<Real>(value);
        if(static_cast<long double>(converted)<value)converted=std::nextafter(converted,infinity);
        return converted;
    };
    const auto add=[&](Real a,Real b)->Real {
        if(a==0)return b;
        if(b==0)return a;
        return std::nextafter(static_cast<Real>(a+b),infinity);
    };
    const auto multiply=[&](Real a,Real b)->Real {
        if(a==0 || b==0)return 0;
        return std::nextafter(static_cast<Real>(a*b),infinity);
    };
    const auto bounds=filter.derivativeBounds();
    const Real v=upper(source.velocity),a=upper(source.acceleration),j=upper(source.jerk),
        d=upper(bounds.first),e=upper(bounds.second);
    // For 0<=k<=1: |a|<=As+Vs D and
    // |j|<=Js+3 As D+Vs E. Never omit the k-dot / k-double-dot terms.
    result.mapped={v,add(a,multiply(v,d)),
        add(j,add(multiply(multiply(Real(3),a),d),multiply(v,e)))};
    if(!std::isfinite(result.mapped.velocity) || !std::isfinite(result.mapped.acceleration) ||
            !std::isfinite(result.mapped.jerk))return result;
    if(result.mapped.velocity>physical.velocity)result.refusal=PathClockRowRefusal::Velocity;
    else if(add(upper(result.mapped.acceleration),upper(reserve.acceleration))>physical.acceleration)
        result.refusal=PathClockRowRefusal::Acceleration;
    else if(add(upper(result.mapped.jerk),upper(reserve.jerk))>physical.jerk)
        result.refusal=PathClockRowRefusal::Jerk;
    else result.refusal=PathClockRowRefusal::None;
    return result;
}
}
#endif
