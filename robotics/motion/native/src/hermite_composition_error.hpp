#ifndef MOTIONKIT_HERMITE_COMPOSITION_ERROR_HPP
#define MOTIONKIT_HERMITE_COMPOSITION_ERROR_HPP

#include <array>
#include <algorithm>
#include <cmath>
#include <limits>

namespace motionkit {
namespace hermite_error_detail {
// Center/radius arithmetic for the small endpoint polynomials. The reserve
// covers each operation and the positive arithmetic constructing its radius;
// underflow has an explicit absolute reserve. No high-degree composition is
// formed. In particular, subtract the two constant offsets before evaluation.
struct Value {
    long double center=0,radius=0;
    // Each rounded center costs at most epsilon/2 of its magnitude, and each
    // radius expression takes no more than four rounded positive operations.
    // A wider reserve is harmless with a 64-bit significand, but where long
    // double is IEEE double it outgrows nanometre budgets on metre-scale spans
    // and subdivides exact geometry.
    static constexpr long double rounding=4*std::numeric_limits<long double>::epsilon();
    static long double outward(long double x) {
        // A normal floor encloses underflow without making every ordinary
        // operation consume a subnormal operand (slow on x87 targets).
        constexpr auto floor=1024*std::numeric_limits<long double>::min();
        return x<floor?floor:x*(1+rounding);
    }
    long double magnitude() const { return outward(std::abs(center)+radius); }
    friend Value operator+(Value a,Value b) {
        if(a.center==0 && a.radius==0)return b;
        if(b.center==0 && b.radius==0)return a;
        const auto center=a.center+b.center;
        if(center==0 && a.radius==0 && b.radius==0)return {};
        return {center,outward(a.radius+b.radius+rounding*std::abs(center))};
    }
    friend Value operator-(Value a,Value b) {return a+Value{-b.center,b.radius};}
    friend Value operator*(Value a,Value b) {
        if((a.center==0 && a.radius==0) || (b.center==0 && b.radius==0))return {};
        if(a.center==1 && a.radius==0)return b;
        if(b.center==1 && b.radius==0)return a;
        const auto center=a.center*b.center;
        return {center,outward(std::abs(a.center)*b.radius+std::abs(b.center)*a.radius+
            a.radius*b.radius+rounding*std::abs(center))};
    }
};
}

// For f(x)=q(u(x)), let H interpolate its position and first two derivatives at
// 0 and 1. The Hermite remainder is at most max|f^(6)|/(6!*64). For any quintic
// candidate P, f-P=(f-H)+H(f-P). The second term is bounded by the six Bezier
// controls of its endpoint residuals, including all arithmetic enclosures.
// The inner endpoint jets and physical-time powers are shared by every row.
class HermiteCompositionError {
    using Value=hermite_error_detail::Value;
    std::array<std::array<Value,3>,2> inner{};
    std::array<Value,6> timePowers{};
    Value origin{},width{1,0};
    static std::array<Value,6> restrict(const std::array<Value,6>& source,Value origin,Value width) {
        if(origin.center==0 && origin.radius==0 && width.center==1 && width.radius==0)return source;
        std::array<Value,6> result{};
        Value scale{1,0};
        for(int k=0;k<6;++k) {
            Value power{1,0};unsigned choose=1;
            for(int m=k;m<6;++m) {
                result[k]=result[k]+source[m]*Value{static_cast<long double>(choose),0}*power;
                power=power*origin;choose=choose*(m+1)/(m+1-k);
            }
            result[k]=result[k]*scale;scale=scale*width;
        }
        return result;
    }
    static Value derivative(const double* q,int count,int order,Value u) {
        Value result{};
        // Exclude the position offset. It cancels the candidate's offset
        // separately, avoiding a large translated origin in the error radius.
        const int last=order==0?1:order;
        for(int k=count-1;k>=last;--k) {
            int factor=1;
            for(int j=0;j<order;++j)factor*=k-j;
            result=result*u+Value{q[k],0}*Value{static_cast<long double>(factor),0};
        }
        return order==0?result*u:result;
    }
public:
    HermiteCompositionError(const double (&u)[6],double seconds,
            long double begin=0,long double span=1) {
        // begin/span come from integer clock ratios. Enclose their division;
        // exact identity and zero retain the original fast path.
        origin={begin,begin==0?0:Value::rounding*std::abs(begin)};
        width={span,span==1?0:Value::rounding*std::abs(span)};
        std::array<Value,6> source{};
        for(int k=0;k<6;++k)source[k]={u[k],0};
        const auto local=restrict(source,origin,width);
        inner[0]={local[0],local[1],local[2]*Value{2,0}};
        for(int k=0;k<6;++k) {
            inner[1][0]=inner[1][0]+local[k];
            if(k)inner[1][1]=inner[1][1]+local[k]*Value{static_cast<long double>(k),0};
            if(k>=2)inner[1][2]=inner[1][2]+local[k]*Value{static_cast<long double>(k*(k-1)),0};
        }
        timePowers[0]={1,0};
        for(int k=1;k<6;++k)timePowers[k]=timePowers[k-1]*Value{seconds,0};
    }
    double bound(const double* q,int count,const double* physicalCandidate,double sixthTaylorBound) const {
        if(!std::isfinite(sixthTaylorBound) || sixthTaylorBound<0)
            return std::numeric_limits<double>::infinity();
        std::array<Value,6> p{};
        // Cancel the absolute position before restricting the candidate.
        p[0]=Value{physicalCandidate[0],0}-Value{q[0],0};
        for(int k=1;k<6;++k)p[k]=Value{physicalCandidate[k],0}*timePowers[k];
        p=restrict(p,origin,width);
        long double endpointBound=0;
        for(int side=0;side<2;++side) {
            const auto& u=inner[side];
            const auto first=derivative(q,count,1,u[0]);
            const auto second=derivative(q,count,2,u[0]);
            std::array<Value,3> residual{
                derivative(q,count,0,u[0])-p[0],
                first*u[1],second*u[1]*u[1]+first*u[2]};
            if(side==0) {
                residual[1]=residual[1]-p[1];residual[2]=residual[2]-p[2]*Value{2,0};
            } else for(int k=1;k<6;++k) {
                residual[0]=residual[0]-p[k];
                residual[1]=residual[1]-p[k]*Value{static_cast<long double>(k),0};
                if(k>=2)residual[2]=residual[2]-p[k]*Value{static_cast<long double>(k*(k-1)),0};
            }
            // Bezier controls: e0, e0+e1/5, e0+2e1/5+e2/20 on the left;
            // reflected signs on the right. Absolute residual radii bound both.
            const auto hull=Value::outward(residual[0].magnitude()+
                2*residual[1].magnitude()/5+residual[2].magnitude()/20);
            if(!std::isfinite(hull))return std::numeric_limits<double>::infinity();
            endpointBound=std::max(endpointBound,hull);
        }
        Value remainder{sixthTaylorBound,0};
        for(int k=0;k<6;++k)remainder=remainder*width;
        const auto total=Value::outward(remainder.magnitude()/64+endpointBound);
        return std::nextafter(static_cast<double>(total),std::numeric_limits<double>::infinity());
    }
};
}
#endif
