#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace robotkit::internal {
/** Duration rounding must not independently scale the two owners of a source
 * seam. Add a position-preserving Hermite correction that restores endpoint
 * V/A at the continuous source's common clock scale. The actual transmitted polynomial is certified afterwards.
 * Work on derivative residuals, never differences of translated positions.
 */
struct ClockPolynomial6 {
    std::array<double,6> coefficients{};
    unsigned degree=0;
    bool corrected=false;
};
/** Preserve an executed rest position while returning to the nominal source at
 * this piece's end. Endpoint V/A are unchanged. The caller must certify the
 * resulting degree-five row against the original geometry and drive limits.
 */
inline bool pin_clock_start6(ClockPolynomial6 &row,double position,
        long double seconds,unsigned max_degree) {
    if(!std::isfinite(position) || !std::isfinite(seconds) || seconds<=0)return false;
    const long double delta=static_cast<long double>(position)-row.coefficients[0];
    if(delta==0)return true;
    if(max_degree<5)return false;
    const long double correction[]{delta,0,0,-10*delta,15*delta,-6*delta};
    long double power=1;
    for(unsigned k=0;k<6;++k) {
        row.coefficients[k]=static_cast<double>(row.coefficients[k]+correction[k]/power);
        if(!std::isfinite(row.coefficients[k]))return false;
        power*=seconds;
    }
    row.coefficients[0]=position;
    row.degree=5;row.corrected=true;return true;
}
inline ClockPolynomial6 clock_polynomial6(const double* source,unsigned degree,
        long double host_seconds,long double device_seconds,unsigned max_degree,long double endpoint_scale) {
    ClockPolynomial6 result;result.degree=degree;
    const auto scale=host_seconds/device_seconds;
    long double power=1;
    for(unsigned k=0;k<=degree;++k) {
        result.coefficients[k]=static_cast<double>(source[k]*power);power*=scale;
    }
    if((scale==1 && endpoint_scale==1) || max_degree<5)return result;
    auto derivative=[&](unsigned order,long double at) {
        long double value=0;
        for(int k=degree;k>=static_cast<int>(order);--k) {
            unsigned factor=1;for(unsigned d=0;d<order;++d)factor*=k-d;
            value=value*at+source[k]*static_cast<long double>(factor);
        }
        return value;
    };
    const auto T=device_seconds;
    // Never round an endpoint derivative outwards at a physical ceiling.
    // This is the adjacent binary32 value, not a relaxed drive tolerance.
    auto inward=[](long double value) {
        float rounded=static_cast<float>(value);
        if(std::abs(static_cast<long double>(rounded))>std::abs(value))
            rounded=std::nextafter(rounded,0.0f);
        return static_cast<long double>(rounded);
    };
    const auto v0=derivative(1,0),v1=derivative(1,host_seconds);
    const auto a0=derivative(2,0),a1=derivative(2,host_seconds);
    const auto V0=(inward(endpoint_scale*v0)-scale*v0)*T;
    const auto V1=(inward(endpoint_scale*v1)-scale*v1)*T;
    const auto A0=(inward(endpoint_scale*endpoint_scale*a0)-scale*scale*a0)*T*T;
    const auto A1=(inward(endpoint_scale*endpoint_scale*a1)-scale*scale*a1)*T*T;
    if(V0==0 && V1==0 && A0==0 && A1==0)return result;
    const long double delta[]{0,V0,A0/2,-6*V0-4*V1-1.5L*A0+.5L*A1,
        8*V0+7*V1+1.5L*A0-A1,-3*V0-3*V1-.5L*A0+.5L*A1};
    power=1;
    for(unsigned k=0;k<6;++k) {
        result.coefficients[k]=static_cast<double>(result.coefficients[k]+delta[k]/power);
        power*=T;
    }
    result.degree=5;result.corrected=true;return result;
}

/** Continuous source-deviation enclosure of the transmitted binary32 row.
 * Compare in normalized time: the degree-five difference is enclosed by its
 * Bernstein controls. Include Horner/argument rounding and base addition, not
 * just coefficient quantization. Infinity refuses an unrepresentable bound.
 */
inline long double clock_wire_error6(const double* source,unsigned source_degree,
        const float* wire,unsigned degree,long double host_seconds,long double device_seconds,
        double base,double ratio,double offset) {
    std::array<long double,6> difference{};
    long double hp=1,dp=1,magnitude=0,wire_magnitude=0;
    for(unsigned k=0;k<=degree;++k) {
        const long double original=k<=source_degree?source[k]*hp:0;
        const long double actual=(static_cast<long double>(wire[k])*dp+(k==0?base:0))/ratio+(k==0?offset:0);
        difference[k]=actual-original;
        magnitude+=std::abs(actual)+std::abs(original);
        wire_magnitude+=std::abs(static_cast<long double>(wire[k])*dp);
        hp*=host_seconds;dp*=device_seconds;
    }
    auto choose=[](unsigned n,unsigned k) {
        unsigned value=1;for(unsigned i=1;i<=k;++i)value=value*(n-i+1)/i;return value;
    };
    std::array<long double,6> controls{};
    for(unsigned i=0;i<=degree;++i)
        for(unsigned k=0;k<=i;++k)controls[i]+=difference[k]*choose(i,k)/choose(degree,k);
    // Four half-domain cuts enclose cancellation without treating the loose
    // root hull as a physical deviation. Each leaf is still a rigorous hull.
    auto hull=[&](auto&& self,const std::array<long double,6>& row,unsigned depth)->long double {
        if(!depth) {
            long double result=0;for(unsigned k=0;k<=degree;++k)result=std::max(result,std::abs(row[k]));
            return result;
        }
        auto work=row;std::array<long double,6> left{},right{};left[0]=work[0];right[degree]=work[degree];
        for(unsigned level=1;level<=degree;++level) {
            for(unsigned k=0;k<=degree-level;++k)work[k]=(work[k]+work[k+1])/2;
            left[level]=work[0];right[degree-level]=work[degree-level];
        }
        return std::max(self(self,left,depth-1),self(self,right,depth-1));
    };
    long double bound=hull(hull,controls,4);
    // Horner has at most 2n rounded operations. The unclocked executor forms
    // tau as float(elapsed_ticks)/float(tick_hz): three rounded operations,
    // hence 3n argument factors. gamma_(5n+4), with unit roundoff epsilon/2,
    // covers both and reserves four more operations. The clocked executor's
    // binary64 fractional evaluation is more accurate. Coefficients are f32.
    const long double u=std::numeric_limits<float>::epsilon()/2;
    const long double error=(5*degree+4)*u;
    const long double tiny=std::numeric_limits<float>::denorm_min();
    const long double tau_max=device_seconds/(1-3*u)+3*tiny;
    long double intermediate=std::abs(wire[degree]);
    const long double overflow_reserve=1+error/(1-error);
    if(intermediate*overflow_reserve>std::numeric_limits<float>::max())
        return std::numeric_limits<long double>::infinity();
    for(int k=static_cast<int>(degree)-1;k>=0;--k) {
        intermediate=intermediate*tau_max+std::abs(wire[k]);
        if(!std::isfinite(intermediate) || intermediate*overflow_reserve>std::numeric_limits<float>::max())
            return std::numeric_limits<long double>::infinity();
    }
    // Subnormal tau and intermediate operations require an absolute allowance
    // too; a relative gamma bound alone is insufficient near zero.
    long double argument_derivative=0,power=1;
    for(unsigned k=1;k<=degree;++k) {
        argument_derivative+=k*std::abs(static_cast<long double>(wire[k]))*power;
        power*=tau_max;
    }
    const long double underflow=(2*degree+2)*tiny*std::pow(std::max(1.L,tau_max),degree);
    // Coefficient k participates in at most 2k+1 Horner operations and 3k
    // argument factors. Do not charge the linear term for all operations of
    // a tiny degree-five correction: that needlessly refuses fast coasts.
    long double evaluation=0;power=1;
    for(unsigned k=0;k<=degree;++k) {
        const long double coefficient_error=(5*k+4)*u;
        evaluation+=coefficient_error/(1-coefficient_error)*std::abs(static_cast<long double>(wire[k]))*power;
        power*=device_seconds;
    }
    const long double arithmetic=(evaluation+3*tiny*argument_derivative+underflow)/std::abs(ratio)+
        8*std::numeric_limits<double>::epsilon()*(std::abs(base/ratio)+std::abs(offset))+
        (64*std::numeric_limits<double>::epsilon()+512*std::numeric_limits<long double>::epsilon())*magnitude;
    bound=std::nextafter(bound+arithmetic,std::numeric_limits<long double>::infinity());
    return std::isfinite(bound)?bound:std::numeric_limits<long double>::infinity();
}
}
