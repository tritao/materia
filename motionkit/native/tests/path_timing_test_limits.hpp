#ifndef MOTIONKIT_PATH_TIMING_TEST_LIMITS_HPP
#define MOTIONKIT_PATH_TIMING_TEST_LIMITS_HPP
#include "motionkit.h"
#include <cmath>
struct TimingTestLimits : mk_limits {
    TimingTestLimits(const double* velocity,const double* acceleration,uint32_t count,
            const double* jerk=nullptr,uint32_t jerk_count=0,
            const double* lower=nullptr,const double* upper=nullptr,uint32_t position_count=0) : mk_limits{} {
        struct_size=sizeof(mk_limits);joint_count=count;
        for(uint32_t joint=0;joint<count;++joint) {
            max_velocity[joint]=velocity[joint];max_acceleration[joint]=acceleration[joint];derivative_claimed[joint]=3;
            if(joint<jerk_count) {max_jerk[joint]=jerk[joint];derivative_claimed[joint]|=4;}
            if(joint<position_count && std::isfinite(lower[joint])) {
                position_claimed[joint]=1;position_lower[joint]=lower[joint];position_upper[joint]=upper[joint];
            }
        }
    }
    operator const mk_limits*() const {return this;}
};
#endif
