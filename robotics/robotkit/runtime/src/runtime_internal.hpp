#pragma once

#include "robotkit_runtime.hpp"

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <vector>

namespace robotkit {

// Helpers shared by the files that implement RobotRuntime.

inline uint64_t monotonic_now_ns() {
    const auto now = std::chrono::steady_clock::now().time_since_epoch();
    return static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(now).count());
}

inline uint32_t queued_knot_count(const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &trajectory) {
    return trajectory.empty() ? 0u : static_cast<uint32_t>(trajectory.size() - 1);
}

/** Queued knots, excluding the end marker, once `added` replaces it. */
inline std::size_t knots_after_append(const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queue,
    const std::vector<RobotRuntime::RuntimeTrajectoryPoint> &added) {
    const std::size_t kept = queue.size() - (!queue.empty() && !queue.back().has_segment ? 1 : 0);
    return kept + added.size() - 1;
}

void copy_robot_state_active(rk_robot_state &dst, const rk_robot_state &src) noexcept;

RobotRuntime::RuntimeSegment native_segment(const robotkit::TrajectorySegment &input, uint64_t base_time);

void evaluate_knot(const RobotRuntime::RuntimeTrajectoryPoint &knot, uint64_t time_ns,
                   double *positions, double *velocities = nullptr,
                   double *accelerations = nullptr, double *jerks = nullptr);

/**
  Validates `added` (segment knots, then an end marker) as an extension of
  `queued`, which was valid when queued. The checks are per segment and per
  junction, so the new segments and the queued segment they join are all
  that need checking: an append costs its own length, not the queue's.

  `start_tolerance`, when given, is the submitted plan's per-joint start position tolerance, which
  the validator applies to the path's first state (`mk_limits::position_start_tolerance`).
**/
rk_result validate_appended_path(
    const std::deque<RobotRuntime::RuntimeTrajectoryPoint> &queued,
    const std::vector<RobotRuntime::RuntimeTrajectoryPoint> &added,
    const rk_robot_runtime_blueprint &blueprint, bool homing = false,
    const double *start_tolerance = nullptr, bool junction_only = false);

} // namespace robotkit
