#ifndef MOTIONKIT_COMPOSITION_REMAINDER_HPP
#define MOTIONKIT_COMPOSITION_REMAINDER_HPP

#include <array>
#include <cmath>
#include <limits>

namespace motionkit {
// Sixth Taylor coefficient bound for q(u(x)), x in [0,1]. The inner
// nonnegative derivative jet and its powers are shared by all joint rows.
// Seven entries suffice; no degree-25 polynomial is expanded or lowered.
class CompositionRemainder {
    std::array<long double,6> factors{};
    static long double up(long double value) {
        return std::nextafter(value,std::numeric_limits<long double>::infinity());
    }
public:
    explicit CompositionRemainder(const double (&u)[6]) {
        using Jet=std::array<long double,7>;
        Jet inner{},power{};power[0]=1;
        for(int k=0;k<6;++k) {
            unsigned choose=1;
            for(int m=k;m<6;++m) {
                if(m>k) choose=choose*m/(m-k);
                if(u[m]!=0) inner[k]=up(inner[k]+up(choose*std::abs(static_cast<long double>(u[m]))));
            }
        }
        for(int degree=1;degree<6;++degree) {
            Jet product{};
            for(int i=0;i<=6;++i) for(int j=0;i+j<=6;++j)
                if(power[i]!=0 && inner[j]!=0)
                    product[i+j]=up(product[i+j]+up(power[i]*inner[j]));
            power=product;factors[degree]=power[6];
        }
    }
    double bound(const double* coefficients,int count) const {
        long double result=0;
        for(int degree=1;degree<count;++degree)
            if(coefficients[degree]!=0 && factors[degree]!=0)
                result=up(result+up(std::abs(static_cast<long double>(coefficients[degree]))*factors[degree]));
        return result==0 ? 0 : std::nextafter(static_cast<double>(result),std::numeric_limits<double>::infinity());
    }
};
}
#endif
