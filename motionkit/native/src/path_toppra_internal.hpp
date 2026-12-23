#pragma once

#include "path_internal.hpp"
#include "retained_window_timing.hpp"

#include <toppra/algorithm/toppra.hpp>
#include <toppra/constraint/linear_joint_acceleration.hpp>
#include <toppra/constraint/linear_joint_velocity.hpp>
#include <toppra/geometric_path/piecewise_poly_path.hpp>
#include <toppra/solver/seidel.hpp>

namespace motionkit::path_internal {

struct PathSpeedCaps {
    std::vector<double> knots;
    std::vector<double> caps;
    std::vector<double> grid, continuous_caps;
};

struct PathProfileView {
    const std::shared_ptr<const std::vector<mk_path_sample>>& shared_samples;
    const std::vector<size_t>& span_first;
    const toppra::Vector& grid;
    const std::shared_ptr<const std::vector<uint32_t>>& shared_stage_span;
    const std::shared_ptr<const PathSpeedCaps>& window_limits;
    bool nonlinear;
};

struct PathProfileLimits {
    const double* velocity;
    const double* acceleration;
    uint32_t joint_count;
};

struct PathProfileBoundary {
    double start_speed;
    double end_speed;
    std::vector<double> lowering_tolerances;
    uint32_t require_feasible_path;
    const mk_limits* position_limits = nullptr;
};

class PreparedTimingPath {
public:
    std::vector<double> knots, caps, grid_values;
    toppra::Matrices coefficients;
    std::shared_ptr<toppra::PiecewisePolyPath> geometric;
    bool nonlinear = false;
    bool interval_acceleration = false;
    std::vector<size_t> span_first, window_first;
    std::shared_ptr<const std::vector<uint32_t>> shared_stage_span;
    toppra::Vector grid, lower_velocity, upper_velocity, lower_acceleration, upper_acceleration;
    std::shared_ptr<const PathSpeedCaps> window_limits;
    size_t span_count = 0;

    PreparedTimingPath(const std::vector<mk_path_sample>& samples, const double* max_velocity,
        const double* max_acceleration, uint32_t joint_count, const double* speed_caps,
        uint32_t speed_cap_count, bool moving_boundary, bool reference,
        const double* lowering_tolerances = nullptr, bool bound_intervals = false);

    PathProfileView view(const std::shared_ptr<const std::vector<mk_path_sample>>& shared_samples) const {
        return {shared_samples, span_first, grid, shared_stage_span, window_limits, nonlinear};
    }

    std::unique_ptr<toppra::algorithm::TOPPRA> make_window(
        size_t window, const std::shared_ptr<toppra::solver::Seidel>& workspace) const;

    std::unique_ptr<motionkit::RetainedWindowTiming> make_serial_timing() const;
};

struct PathProfileSlice {
    std::shared_ptr<const std::vector<mk_path_sample>> samples;
    std::vector<size_t> span_first;
    toppra::Vector grid;
    std::shared_ptr<const std::vector<uint32_t>> stage_span;
    std::shared_ptr<const PathSpeedCaps> caps;
    bool nonlinear;
    size_t first_span, after_span, first_node;
    PathProfileSlice(const std::shared_ptr<const std::vector<mk_path_sample>>& all_samples,
        const PreparedTimingPath& prepared, size_t window);
    PathProfileView view() const { return {samples, span_first, grid, stage_span, caps, nonlinear}; }
};

mk_result lower_timed_profile(const PathProfileView& view, const PathProfileLimits& joint_limits,
    const PathProfileBoundary& boundary, std::vector<double> speeds,
    mk_timing_report* out_report, mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory,
    const std::vector<mk_time_stage>* clock_stages = nullptr,
    const std::shared_ptr<const std::vector<mk_path_sample>>* clock_geometry = nullptr);

} // namespace motionkit::path_internal
