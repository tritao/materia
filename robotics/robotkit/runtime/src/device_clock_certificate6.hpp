#pragma once

#include "device_compiler6.hpp"
#include "device_feedback_projection6.hpp"
#include "trajectory_path_clock_certificate.hpp"

namespace robotkit {
struct DeviceClockControls6 {
    std::uint16_t width_periods = 0;
    std::uint32_t owner_period_ticks = 0;
    double derivative_margin = 0;
    /** Upper bound of the actual device timebase, in ticks per physical second.
     * Explicit deployment/clock-model evidence is required; zero is unknown.
     */
    double maximum_tick_rate_hz = 0;
};
struct DeviceClockRow6 {
    bool actuator = false;
    std::uint32_t index = 0;
    motionkit::PathClockRowCertificate certificate;
};
struct DeviceClockCertificate6 {
    bool ok = false;
    bool certified_final_rest = false;
    DeviceCompileFailure6 failure = DeviceCompileFailure6::InvalidInput;
    std::string error;
    std::vector<DeviceClockRow6> rows;
};
/** Certify the actual transmitted coefficients, reconstructed joint rows,
 * actuator rows and board step cadence. This supplements ordinary continuous
 * source/seam, geometry and drive checks. The final-rest result additionally
 * checks the actual motor endpoint through the common continuity validator;
 * an authored rest flag alone is not a guard certificate. It does not admit a queue.
 */
DeviceClockCertificate6 certify_device_clock6(std::span<const DeviceSegment6>,
    const rk_robot_runtime_blueprint &, std::uint64_t device_tick_hz,
    std::uint64_t step_tick_hz, const DeviceClockControls6 &,
    std::span<const DeviceActuator6> layout = {});
} // namespace robotkit
