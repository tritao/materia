#pragma once

#include "device_compiler6.hpp"
#include <optional>

namespace robotkit {
/** Immutable clock/deployment inputs captured by the owner. Preparation never
 * polls a link, changes queue state, or borrows mutable clock-estimator state.
 */
struct DevicePublicationSettings6 {
    explicit DevicePublicationSettings6(const ClockEstimator6 &snapshot):clock(snapshot) {}
    ClockEstimator6 clock;
    device_wire6::SessionAck6 device{};
    std::uint64_t host_epoch_ns=0,base_time_ns=0,owner_period_ns=0;
    std::optional<std::uint64_t> anchor_ticks;
    std::optional<double> endpoint_scale;
    /** Executed Held reference; the compiler certifies its C2 start correction. */
    std::vector<double> initial_positions;
    double target_error=0,maximum_tick_rate_hz=0;
    unsigned baud=0;
    DeviceLink6 link;
    std::span<const DeviceActuator6> layout;
};
struct PreparedDevicePublication6 {
    rk_result status=RK_ERROR_INVALID_ARGUMENT;
    std::string error;
    CompiledDevicePlan6 compiled;
    std::optional<device_wire6::ClockWindow6> clock_window;
    std::vector<device_wire6::Event6> events;
    std::uint64_t declaration_wire_ns=0;
};
/** Compile/certify one validated plan against an immutable deployment snapshot.
 * Model/layout inputs must remain immutable for this call. Returned data owns
 * its coefficients/events; revision stamping and queue admission happen later.
 */
PreparedDevicePublication6 prepare_device_publication6(const PlanRequest &,
    const rk_robot_runtime_blueprint &,const DevicePublicationSettings6 &);
} // namespace robotkit
