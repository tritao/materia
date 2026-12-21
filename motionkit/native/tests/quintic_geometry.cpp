#include "motionkit.h"
#include <array>
#include <cmath>
#include <cstdio>
#include <limits>
#include <stdexcept>
static unsigned checks=0;
static void require(bool value){++checks;if(!value)throw std::runtime_error("Quintic geometry bound failed");}
using Controls=std::array<double,18>;
// Independent Bernstein formula, rather than the implementation's restrictions.
static std::array<double,3> point(const Controls& b,double u) {
    const double choose[]={1,5,10,10,5,1};std::array<double,3> result{};
    for(unsigned axis=0;axis<3;++axis)for(unsigned k=0;k<6;++k)
        result[axis]+=choose[k]*std::pow(u,k)*std::pow(1-u,5-k)*b[axis*6+k];
    return result;
}
static double bound(const Controls& a,const Controls& b,const std::array<double,129>& knots,double from,double to) {
    double value=-1;
    require(mk_quintic_path_deviation(a.data(),b.data(),18,knots.data(),129,from,to,&value)==MK_OK);
    require(value>=0);return value;
}
int main() {
    std::array<double,129> knots{};
    for(unsigned i=0;i<129;++i)knots[i]=std::pow(i/128.0,1.4)*3.2;
    Controls reference{};
    for(unsigned k=0;k<6;++k) {
        reference[k]=k/5.0;reference[6+k]=k*(k-1.0)/20;reference[12+k]=2;
    }
    // Within one table cell q=(u,u^2,2) has an independently known restriction.
    const unsigned cell=37;
    const double from=knots[cell]+.23*(knots[cell+1]-knots[cell]);
    const double to=knots[cell]+.89*(knots[cell+1]-knots[cell]);
    const double u0=(cell+.23)/128,u1=(cell+.89)/128,du=u1-u0;
    Controls actual{};
    for(unsigned k=0;k<6;++k) {
        actual[k]=u0+du*k/5;actual[6+k]=u0*u0+2*u0*du*k/5+du*du*k*(k-1.0)/20;
        actual[12+k]=2;
    }
    require(bound(actual,reference,knots,from,to)<1e-11);
    for(unsigned k=0;k<6;++k)actual[12+k]+=1e-5;
    const auto offset=bound(actual,reference,knots,from,to);
    require(offset>=1e-5 && offset<1e-5+1e-11);
    // A many-cell interval, nonuniform distance parameterisation, and large
    // translation exercise the complete continuous control-hull bound.
    for(double translation : std::array<double,3>{0,1e6,-1e6}) {
        auto translated=reference;
        for(unsigned axis=0;axis<3;++axis)for(unsigned k=0;k<6;++k)translated[axis*6+k]+=translation;
        const auto maximum=bound(translated,translated,knots,.1,3.0);
        for(unsigned sample=0;sample<=1000;++sample) {
            const double t=sample/1000.0,d=.1+2.9*t;
            unsigned span=0;while(span+1<128 && knots[span+1]<d)++span;
            const auto u=(span+(d-knots[span])/(knots[span+1]-knots[span]))/128;
            const auto a=point(translated,t),b=point(translated,u);
            require(std::hypot(std::hypot(a[0]-b[0],a[1]-b[1]),a[2]-b[2])<=maximum);
        }
    }
    double rejected=0;
    require(mk_quintic_path_deviation(actual.data(),reference.data(),17,knots.data(),129,from,to,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    auto invalid=knots;invalid[5]=invalid[4];
    require(mk_quintic_path_deviation(actual.data(),reference.data(),18,invalid.data(),129,from,to,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    require(mk_quintic_path_deviation(actual.data(),reference.data(),18,knots.data(),129,-1,to,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    require(mk_quintic_path_deviation(actual.data(),reference.data(),18,knots.data(),129,to,from,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    require(mk_quintic_path_deviation(actual.data(),reference.data(),18,knots.data(),129,from,4,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    actual[0]=std::numeric_limits<double>::quiet_NaN();
    require(mk_quintic_path_deviation(actual.data(),reference.data(),18,knots.data(),129,from,to,&rejected)==MK_ERROR_INVALID_ARGUMENT);
    std::printf("Quintic geometry bounds passed (%u assertions)\n",checks);
}
