#include "motionkit.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace {
using Row=std::array<double,6>;
using Controls=std::array<Row,3>;
void cut(const Row& row,double at,Row* left,Row* right) {
    auto work=row;
    if(left)(*left)[0]=work[0];
    if(right)(*right)[5]=work[5];
    for(unsigned level=1;level<6;++level) {
        for(unsigned i=0;i<6-level;++i)
            work[i]=at==0.5 ? (work[i]+work[i+1])/2 : (1-at)*work[i]+at*work[i+1];
        if(left)(*left)[level]=work[0];
        if(right)(*right)[5-level]=work[5-level];
    }
}
Row restrict_row(const Row& row,double from,double to) {
    Row result=row;
    if(to!=1)cut(row,to,&result,nullptr);
    if(from!=0)cut(result,from/to,nullptr,&result);
    return result;
}
double difference(const Controls& a,const Controls& b) {
    double largest=0,scale=0;
    for(unsigned control=0;control<6;++control) {
        double squared=0;
        for(unsigned axis=0;axis<3;++axis) {
            if(!std::isfinite(a[axis][control]) || !std::isfinite(b[axis][control]))
                return std::numeric_limits<double>::infinity();
            const auto delta=a[axis][control]-b[axis][control];
            squared+=delta*delta;
            scale=std::max(scale,std::abs(a[axis][control])+std::abs(b[axis][control]));
        }
        largest=std::max(largest,squared);
    }
    return std::sqrt(largest)+512*std::numeric_limits<double>::epsilon()*scale;
}
}

mk_result MK_CALL mk_quintic_path_deviation(const double* actual,const double* reference,uint32_t control_count,
        const double* distances,uint32_t knot_count,double from,double to,double* out_bound) {
    if(!out_bound)return MK_ERROR_INVALID_ARGUMENT;
    *out_bound=std::numeric_limits<double>::quiet_NaN();
    if(!actual || !reference || !distances || control_count!=18 || knot_count<2 ||
            !std::isfinite(from) || !std::isfinite(to) || from<0 || to<=from || distances[0]!=0)
        return MK_ERROR_INVALID_ARGUMENT;
    for(uint32_t i=0;i<knot_count;++i)
        if(!std::isfinite(distances[i]) || (i && distances[i]<=distances[i-1]))return MK_ERROR_INVALID_ARGUMENT;
    if(to>distances[knot_count-1])return MK_ERROR_INVALID_ARGUMENT;
    Controls a{},b{};
    for(unsigned axis=0;axis<3;++axis)for(unsigned i=0;i<6;++i) {
        const auto index=axis*6+i;
        if(!std::isfinite(actual[index]) || !std::isfinite(reference[index]))return MK_ERROR_INVALID_ARGUMENT;
        a[axis][i]=actual[index];b[axis][i]=reference[index];
    }
    const auto cells=knot_count-1;
    double bound=0;
    for(uint32_t cell=0;cell<cells;++cell) {
        const auto low=std::max(from,distances[cell]),high=std::min(to,distances[cell+1]);
        if(high<=low)continue;
        const auto width=distances[cell+1]-distances[cell];
        const auto reference_from=(cell+(low-distances[cell])/width)/cells;
        const auto reference_to=(cell+(high-distances[cell])/width)/cells;
        const auto actual_from=std::clamp((low-from)/(to-from),0.0,1.0);
        const auto actual_to=std::clamp((high-from)/(to-from),0.0,1.0);
        Controls left{},right{};
        for(unsigned axis=0;axis<3;++axis) {
            left[axis]=restrict_row(a[axis],actual_from,actual_to);
            right[axis]=restrict_row(b[axis],std::clamp(reference_from,0.0,1.0),std::clamp(reference_to,0.0,1.0));
        }
        bound=std::max(bound,difference(left,right));
    }
    *out_bound=bound;
    return MK_OK;
}
