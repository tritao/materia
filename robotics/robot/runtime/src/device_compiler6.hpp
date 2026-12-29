#pragma once

#include "clock_estimator6.hpp"
#include "device_wire6.hpp"
#include "robotkit_runtime.hpp"
#include <array>
#include <cstdint>
#include <span>
#include <optional>
#include <string>
#include <vector>

namespace robotkit {

/** One RKD6 channel driven by a SimpleTransmission. Channel order is stable. */
struct DeviceActuator6 {
    std::uint8_t joint = 0;
    double ratio = 1.0;
    double offset = 0.0;
    double steps_per_unit = 1'000.0;
    // The least whole step-tick periods between two steps, chosen by the host's device binding.
    std::uint32_t min_step_ticks = 1;
    std::uint16_t direction_setup_ticks = 0;
    double dual_drive_skew_bound = 0.0;
    std::string id{};
    // Original shaft mapping; 255 retains the legacy planner mapping.
    std::uint8_t feedback_joint = 255;
    double feedback_ratio = 1.0;
    double feedback_offset = 0.0;
    std::uint8_t measured_joint() const { return feedback_joint == 255 ? joint : feedback_joint; }
    double measured_ratio() const { return feedback_joint == 255 ? ratio : feedback_ratio; }
    double measured_offset() const { return feedback_joint == 255 ? offset : feedback_offset; }
};

struct DeviceInput6 {
    std::uint8_t actuator = 0;
    bool active_high = false;
    std::string switch_id;
};

struct DeviceSegment6 {
    std::uint64_t host_time_from_start_ns = 0;
    std::uint64_t host_duration_ns = 0;
    device_wire6::Segment6Header header{};
    std::vector<device_wire6::Segment6Coefficients> coefficients;
};

enum class DeviceCompileFailure6 { None, InvalidInput, Clock, Limits, StepRate, Precision, Coupling, Overflow, Resource, MergeRefused };

/** UART is 8N1 (ten bits per byte). A zero description disables optional merging. */
struct DeviceLink6 {
    std::uint32_t segment_frame_bytes = 0;
    std::uint64_t baud = 0;
    std::uint32_t queue_capacity = 0;
    double segment_rate = 0;
    std::uint64_t refill_delay_ns = 0;
};
struct DeviceMergeWindow6 { std::uint64_t below_ns = 0, up_to_ns = 0; };
DeviceMergeWindow6 device_merge_window6(const DeviceLink6 &link);

struct CompiledDevicePlan6 {
    bool ok = false;
    DeviceCompileFailure6 failure = DeviceCompileFailure6::None;
    DeviceCompileFailure6 merge_cause = DeviceCompileFailure6::None;
    bool retried_without_merge = false;
    std::string error;
    double worst_position_error = 0;
    std::vector<DeviceSegment6> segments;
};

/**
  An actuator's position `tau` seconds into a segment, as the device computes it: the f32 coefficients evaluated
  in 64-bit float, added to the integer step base over `steps_per_unit` (a base of zero leaves the polynomial absolute).
**/
double wire_position(const device_wire6::Segment6Coefficients &c, std::uint8_t degree, double tau,
                     double steps_per_unit);

/**
  Compiles host segments starting at `host_plan_start_ns` into device segments.
  Clock mapping schedules the start; durations round conservatively without
  compressing physical motion. An explicit `anchor_ticks` (including zero) starts the plan on
  that tick so a continuation meets the queued path exactly. `endpoint_scale`
  owns one continuous source's derivative clock (0 < scale <= 1); retain it
  across appended windows despite later clock-sync refinements. When absent,
  derive it from this clock snapshot, clamped against physical compression.
  Tick-rounded pieces use bounded degree-five C2 correction within target_error;
  unchanged physical V/A/J and actuator step-rate checks still apply.
  If independent tick rounding makes that fit violate jerk, publication lowering
  may relocate interior polynomial boundaries through the common continuous
  source-deviation merger. It first certifies the original source's physical
  limits; source translation/merging and final conversion share target_error.
  The fitted result still undergoes every ordinary device certification check.
  `initial_positions` may retain a Held device reference at the first boundary.
  A degree-five C2 correction returns to the nominal end; its complete source
  deviation consumes the same target_error, with no extra geometry allowance.
  Homing alone may use the blueprint's declared overtravel past soft limits;
  derivative and actuator step-rate limits still apply.
  `start_tolerance`, when given, is the plan's per-joint start position tolerance, which the shared
  validator applies to the first state (`mk_limits::position_start_tolerance`) of a joint no actuator drives; of a driven
  joint the tolerance is one step of its finest actuator (what the drive can miss a target by).
**/
CompiledDevicePlan6 compile_device_segments6(
    std::span<const robotkit::TrajectorySegment> segments, std::uint64_t plan_id,
    bool ends_at_rest, std::uint64_t host_plan_start_ns,
    const ClockEstimator6 &clock, const rk_robot_runtime_blueprint &blueprint,
    std::uint64_t device_tick_hz, std::uint64_t step_tick_hz,
    std::uint8_t max_degree, double target_error,
    std::span<const DeviceActuator6> layout = {},
    std::optional<std::uint64_t> anchor_ticks = std::nullopt, bool homing = false,
    const double *start_tolerance = nullptr, const DeviceLink6 &link = {},
    std::optional<double> endpoint_scale = std::nullopt,
    std::span<const double> initial_positions = {}, bool jerk_unchecked = false);

} // namespace robotkit
