#ifndef ROBOTKIT_CLOCK_STEP_ADMISSION_HPP
#define ROBOTKIT_CLOCK_STEP_ADMISSION_HPP

#include "robotkit_runtime.h"
#include "trajectory_core.h"
#include <cmath>
#include <cstdint>
#include <limits>

namespace robotkit::internal {
inline bool valid_clock_step_admission(const rk_robot_runtime_blueprint& blueprint) {
    const auto& policy=blueprint.clock_step_admission;
    bool claimed=false;
    for(uint32_t joint=0;joint<RK_MAX_JOINTS;++joint) {
        const auto allocation=policy.acceleration_step[joint];
        const auto quantum=policy.coefficient_acceleration_resolution[joint];
        if(!std::isfinite(allocation) || allocation<0 || !std::isfinite(quantum) || quantum<0 ||
                quantum>allocation || (joint>=blueprint.joint_count && (allocation!=0 || quantum!=0)))return false;
        claimed |= allocation>0;
    }
    if(!claimed)return policy.window_ns==0 && policy.source_resolution_ns==0;
    return policy.source_resolution_ns>0 && policy.window_ns>0 &&
        policy.source_resolution_ns<=static_cast<uint64_t>(INT64_MAX) &&
        policy.window_ns<=static_cast<uint64_t>(INT64_MAX) &&
        (policy.window_ns-1)/policy.source_resolution_ns<4;
}

// Admission is a machine property. Preserve the <=4-tick count when a wire
// compiler changes the clock quantum; never multiply the physical allocation
// by a time uncertainty or add it to a drive's V/A/J limits.
inline bool apply_clock_step_admission(const rk_robot_runtime_blueprint& blueprint,
        mk_limits& limits,uint64_t resolution_ns) {
    if(!valid_clock_step_admission(blueprint) || resolution_ns==0 ||
            limits.joint_count>MK_MAX_JOINTS || limits.joint_count>blueprint.joint_count)return false;
    limits.executor_time_resolution_ns=resolution_ns;
    const auto& policy=blueprint.clock_step_admission;
    if(!policy.window_ns)return true;
    const auto ticks=(policy.window_ns-1)/policy.source_resolution_ns+1;
    if(resolution_ns>static_cast<uint64_t>(INT64_MAX)/ticks)return false;
    bool claimed=false;
    for(uint32_t joint=0;joint<limits.joint_count;++joint) {
        limits.acceleration_step_allocation[joint]=policy.acceleration_step[joint];
        claimed |= policy.acceleration_step[joint]>0;
    }
    limits.jerk_clock_step_window_ns=claimed?ticks*resolution_ns:0;
    return true;
}

// The terminal-rest certificate uses actuator coordinates and a normalized
// tick-time variable. Transform the same joint allocation into those units.
inline bool apply_clock_step_actuator(const rk_robot_runtime_blueprint& blueprint,
        uint32_t joint,mk_limits& limits,long double coordinate_ratio,long double time_ratio) {
    if(!valid_clock_step_admission(blueprint) || joint>=blueprint.joint_count || limits.joint_count!=1 ||
            !std::isfinite(coordinate_ratio) || !std::isfinite(time_ratio) ||
            !(coordinate_ratio>0) || !(time_ratio>0))return false;
    const auto& policy=blueprint.clock_step_admission;
    if(!policy.window_ns || policy.acceleration_step[joint]==0)return true;
    const auto exact=policy.acceleration_step[joint]*coordinate_ratio*time_ratio*time_ratio;
    auto allocation=static_cast<double>(exact);
    if(static_cast<long double>(allocation)>exact)allocation=std::nextafter(allocation,0.0);
    if(!std::isfinite(allocation) || !(allocation>0))return false;
    limits.acceleration_step_allocation[0]=allocation;
    limits.jerk_clock_step_window_ns=(policy.window_ns-1)/policy.source_resolution_ns+1;
    limits.executor_time_resolution_ns=1;
    return true;
}
} // namespace robotkit::internal
#endif
