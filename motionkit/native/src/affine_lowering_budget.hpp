#ifndef MOTIONKIT_AFFINE_LOWERING_BUDGET_HPP
#define MOTIONKIT_AFFINE_LOWERING_BUDGET_HPP

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <vector>

namespace motionkit {
// A is joint displacement per metre, B is the actual FK differential in
// metres per joint unit (each nonzero coefficient within one encoded double
// ULP of its analytic value, e.g. the reciprocal of an authored axis scale).
// B must describe FK for independent joint errors;
// an arbitrary left inverse of A is insufficient for redundant followers.
// For |dq_j| <= delta*g_j, |dp_i| <= delta*sum_j |B_ij|*g_j.
// Choose delta so the Euclidean Cartesian error is at most the caller's
// budget. Unmapped auxiliary rows retain their independent accuracy cap.
inline std::vector<double> affineLoweringBudgets(
        const std::vector<std::array<double,3>>& inverse,
        const std::vector<std::array<double,3>>& forward,
        double cartesian, double auxiliary) {
    if(inverse.empty() || inverse.size()!=forward.size() ||
            !std::isfinite(cartesian) || cartesian<=0 ||
            !std::isfinite(auxiliary) || auxiliary<=0)
        throw std::invalid_argument("Affine lowering needs finite positive error budgets and paired rows");
    const auto infinity=std::numeric_limits<long double>::infinity();
    auto up=[&](long double value) {
        if(!std::isfinite(value))throw std::invalid_argument("Affine error amplification overflow");
        return std::nextafter(value,infinity);
    };
    auto down=[](long double value) {
        if(!std::isfinite(value) || value<=0)
            throw std::invalid_argument("Affine lowering budget is not representable");
        double result=static_cast<double>(value);
        if(static_cast<long double>(result)>value)result=std::nextafter(result,0.0);
        // One additional double ULP also covers the preceding LD division
        // and multiplication. Reject underflow rather than enlarging a budget.
        result=std::nextafter(result,0.0);
        if(!std::isfinite(result) || result<=0)
            throw std::invalid_argument("Affine lowering budget is not representable");
        return result;
    };
    std::vector<long double> scale(inverse.size());
    std::array<long double,3> amplification{};
    for(size_t joint=0;joint<inverse.size();++joint) {
        for(size_t axis=0;axis<3;++axis) {
            if(!std::isfinite(inverse[joint][axis]) || !std::isfinite(forward[joint][axis]))
                throw std::invalid_argument("Affine error maps need finite coefficients");
            scale[joint]=std::max(scale[joint],std::abs(static_cast<long double>(inverse[joint][axis])));
        }
        const auto weight=scale[joint]==0 ? 1.L : scale[joint];
        for(size_t axis=0;axis<3;++axis)if(forward[joint][axis]!=0) {
            const auto coefficient=std::nextafter(std::abs(forward[joint][axis]),
                std::numeric_limits<double>::infinity());
            amplification[axis]=up(amplification[axis]+up(static_cast<long double>(coefficient)*weight));
        }
    }
    const auto maximum=*std::max_element(amplification.begin(),amplification.end());
    if(maximum==0)return std::vector<double>(inverse.size(),auxiliary);
    // Normalize before squaring to avoid overflow on ill-conditioned maps.
    long double squares=0;
    for(auto component:amplification)if(component!=0) {
        const auto normalized=up(component/maximum);
        squares=up(squares+up(normalized*normalized));
    }
    const auto norm=up(maximum*up(std::sqrt(squares)));
    const auto delta=std::nextafter(static_cast<long double>(cartesian)/norm,0.L);
    std::vector<double> result;
    result.reserve(inverse.size());
    for(auto weight:scale)result.push_back(weight==0 ?
        std::min(auxiliary,down(delta)) : down(delta*weight));
    return result;
}
}
#endif
