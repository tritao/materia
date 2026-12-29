#ifndef MOTIONKIT_COMPENSATED_SUM_HPP
#define MOTIONKIT_COMPENSATED_SUM_HPP

#include <cmath>

namespace motionkit {
// Neumaier summation. `long double` is IEEE double on MSVC and ARM macOS, so a
// long integral cannot rely on x87's spare significand bits to keep its
// residual: the error here stays a few ulps of the total at any term count.
// Do not build with value-unsafe floating point (-ffast-math, /fp:fast).
class CompensatedSum {
public:
    void add(long double value) {
        const long double total=high_+value;
        low_+=std::abs(high_)>=std::abs(value) ? (high_-total)+value : (value-total)+high_;
        high_=total;
    }
    long double value() const {return high_+low_;}
private:
    long double high_=0,low_=0;
};
}
#endif
