#pragma once

#include "motionkit.h"
#include "trajectory_merge.hpp"
#include "path_time_shaper.hpp"
#include "path_shaping_envelope.hpp"
#include "path_jerk_probes.hpp"
#include "clock_profile_cursor.hpp"
#include "planning_profile.hpp"
#include "scurve_profile.hpp"
#include "affine_piece_bounds.hpp"
#include "scurve_path_envelope.hpp"
#include "finite_scurve.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <type_traits>
#include <unordered_map>
#include <vector>

namespace motionkit::path_internal {

template<class Handle, auto Destroy>
struct NativeResultOwner {
    Handle value{};
    NativeResultOwner() = default;
    NativeResultOwner(const NativeResultOwner&) = delete;
    NativeResultOwner& operator=(const NativeResultOwner&) = delete;
    ~NativeResultOwner() { reset(); }
    void reset() { if (value.id) Destroy(value); value = {}; }
    Handle release() { const Handle result = value; value = {}; return result; }
};

using motionkit::PathProfilePhase;
using Poly = std::vector<double>; // ascending powers on the unit interval

constexpr size_t WINDOW_NODES = 8192;
constexpr int64_t AFFINE_WINDOW_NS = 10'000'000'000LL;
constexpr double MAX_PATH_SQUARED_SPEED = 1e16;
constexpr double MOVING_BOUNDARY_MARGIN = 0.98;

struct PathGeneratingInterval {
    long double begin, end;
    motionkit::SCurveLimits controls;
};

struct PathSourceEnvelope {
    std::vector<motionkit::SCurveBlock> blocks;
    std::vector<motionkit::SCurveLimits> controls;
    std::vector<motionkit::SCurveLimits> admission_controls;
    std::vector<long double> boundaries;
    std::vector<PathGeneratingInterval> generating;
    std::vector<double> velocity, acceleration, jerk, caps;
    std::vector<double> tolerances;
    std::shared_ptr<const std::vector<mk_path_sample>> geometry;
    mk_limits position_limits{};
    double origin;
};

struct PathSourceContext {
    std::shared_ptr<const PathSourceEnvelope> envelope;
    std::vector<mk_time_stage> raw;
    std::shared_ptr<const motionkit::PathTimeShaper> shaper;
    uint32_t shaping_refinement_passes = 0;
    int64_t output_epoch = 0;
    std::optional<motionkit::SCurveLimits> replacement_controls;
    std::shared_ptr<const std::vector<double>> admission_caps;
    bool clocked_final_rest = false;
    std::shared_ptr<const NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy>> execution;
};

struct Law {
    std::vector<mk_time_stage> stages;
    std::vector<mk_timing_binding> bindings;
    std::shared_ptr<const PathSourceContext> source;
    std::function<std::vector<mk_timing_binding>()> make_bindings;
};

// Backed by an immortal registry in path_core.cpp so exiting with live path/law
// handles never triggers cross-DSO static-destruction order crashes.
extern std::mutex& mutex;
extern std::unordered_map<uint32_t, std::shared_ptr<const std::vector<mk_path_sample>>>& paths;
extern std::unordered_map<uint32_t, std::shared_ptr<Law>>& laws;
extern uint32_t next_path;
extern uint32_t next_law;

// Core helpers (defined in path_core.cpp)
const motionkit::SCurveLimits& source_generating_controls(const PathSourceContext& source, long double distance);
std::vector<PathGeneratingInterval> retained_generating_intervals(
    const PathSourceContext& source, long double begin, long double end, size_t budget);
std::shared_ptr<const NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy>>
retain_path_execution(mk_trajectory_handle trajectory);
void ensure_bindings(Law& law);

double stage_travel(const mk_time_stage& stage, double tau);
double stage_distance(const mk_time_stage& stage, double tau);
double inverse_stage_time(const mk_time_stage& stage, double distance);
double end_s(const mk_time_stage& stage);
double stage_s(const mk_time_stage& stage, int64_t time_ns);
double stage_velocity(const mk_time_stage& stage, double tau);
double stage_speed(const mk_time_stage& stage, int64_t time_ns);
double stage_acceleration(const mk_time_stage& stage, int64_t time_ns);

bool valid_path(const mk_path_sample* samples, uint32_t count);
bool valid_law(const mk_time_stage* stages, uint32_t count);
bool inverse_time(const std::vector<mk_time_stage>& stages, double s, double& seconds);
double distance_at(const std::vector<mk_time_stage>& stages, double seconds);

Poly add(const Poly& a, const Poly& b);
Poly multiply(const Poly& a, const Poly& b);
double eval(const Poly& p, double x);
Poly derivative(const Poly& p);
Poly hermite(double p0, double v0, double a0, double p1, double v1, double a1);
Poly compose(const Poly& outer, const Poly& inner);
std::vector<double> roots(const Poly& p);

struct PathState { double position, first, second; };
Poly path_poly(const mk_path_sample& a, const mk_path_sample& b, uint32_t joint);
PathState path_state(const mk_path_sample& a, const mk_path_sample& b, uint32_t joint, double s);

struct Small {
    double c[11];
    int n;
};
Small small_hermite(const mk_path_sample& a, const mk_path_sample& b, uint32_t joint);
template<size_t N>
Small small_compose(const Small& outer, const double (&inner)[N], int keep) {
    Small r{};
    r.n = 1;
    for (int i = outer.n - 1; i >= 0; --i) {
        double p[11]{};
        int pn = std::min(11, r.n + static_cast<int>(N) - 1);
        for (int a = 0; a < r.n; ++a)
            for (size_t b = 0; b < N && a + static_cast<int>(b) < 11; ++b)
                p[a + b] += r.c[a] * inner[b];
        p[0] += outer.c[i];
        std::copy_n(p, pn, r.c);
        r.n = pn;
    }
    r.n = std::min(r.n, keep);
    return r;
}
PathState small_state(const Small& q, double ds, double x);
bool affine_span(const mk_path_sample& a, const mk_path_sample& b, uint32_t joint, Small& q, double tolerance);

motionkit::PathTimeShaper path_shaper(const double* delays, const double* weights, uint32_t count, double origin);
mk_result make_scalar_speed_transition(const mk_state_to_state_request& request,
    std::vector<mk_time_stage>& transition, const motionkit::SCurveLimits* admission = nullptr);
mk_result make_split_scalar_stop(const mk_state_to_state_request& source, double release_ratio,
    std::vector<mk_time_stage>& stages);

template<class Read>
mk_result read_path_source(mk_time_law_handle handle, Read read) {
    std::shared_ptr<const PathSourceContext> source;
    {
        std::lock_guard lock(mutex);
        const auto found = laws.find(handle.id);
        if (found == laws.end()) return MK_ERROR_INVALID_HANDLE;
        source = found->second->source;
    }
    if (!source) return MK_ERROR_UNSUPPORTED;
    return read(*source);
}

// Lowering helpers (defined in path_lower.cpp)
struct SpanCache {
    const std::vector<mk_segment>* materialized = nullptr;
    size_t index = SIZE_MAX;
    Small poly[MK_MAX_JOINTS];
    bool exact[MK_MAX_JOINTS];
    std::unique_ptr<motionkit::Trajectory> certification_candidate;
    std::optional<mk_trajectory_state> initial_state;
    int64_t initial_ns = 0, initial_end_ns = 0, initial_support_limit_ns = 0;
    long double initial_jerk_scale = 1;
    std::array<std::array<long double, 6>, MK_MAX_JOINTS> initial_correction{};

    void load(const std::vector<mk_path_sample>& path, size_t span, const std::vector<double>& tolerances) {
        index = span;
        const auto& a = path[span], & b = path[span + 1];
        for (uint32_t joint = 0; joint < a.joint_count; ++joint) {
            if (materialized) {
                const auto& source = (*materialized)[span];
                poly[joint] = {};
                poly[joint].n = source.degree + 1;
                for (uint32_t k = 0; k <= source.degree; ++k)
                    poly[joint].c[k] = source.coefficients[joint].value[k];
                while (poly[joint].n > 1 && poly[joint].c[poly[joint].n - 1] == 0) --poly[joint].n;
                exact[joint] = poly[joint].n <= 2;
                continue;
            }
            exact[joint] = affine_span(a, b, joint, poly[joint], tolerances[joint]);
            if (!exact[joint]) poly[joint] = small_hermite(a, b, joint);
        }
    }
};

void copy_lowering_claims(const mk_limits* source, mk_limits& target);
bool timing_anchor_required(const std::vector<mk_path_sample>& samples,
    const std::vector<double>& caps, std::size_t index);
mk_result lower_path_samples(const std::vector<mk_path_sample>& samples,
    const std::vector<mk_time_stage>& stages, const std::vector<double>& tolerances,
    mk_trajectory_handle* out_trajectory, bool subrange = false, const mk_limits* physical_limits = nullptr,
    const mk_trajectory_state* initial_state = nullptr, int64_t initial_support_ns = 0,
    long double* initial_jerk_scale = nullptr, const std::vector<mk_segment>* materialized = nullptr);

// Affine/shaping helpers (defined in path_affine.cpp)
struct AffineJerkCursor {
    motionkit::SCurveClockCursor clock;
    std::vector<motionkit::ClockSCurveSegment> active;
    size_t next_block = 0, phase = 0;
    int64_t emitted_ns = 0;
    uint32_t first_stage = 0;
    std::vector<mk_time_stage> shaping_history;
    uint32_t shaped_first_stage = 0;
};
static_assert(std::is_nothrow_move_assignable_v<AffineJerkCursor>);

struct AffineJerkTiming {
    std::vector<motionkit::SCurveBlock> blocks;
    std::vector<motionkit::SCurveLimits> profile_controls;
    std::vector<long double> junctions;
    std::vector<double> velocity, acceleration, jerk, caps;
    std::optional<mk_path_clock_reserve> clock_reserve;
    AffineJerkCursor cursor;
};

struct AffineTiming {
    std::unique_ptr<AffineJerkTiming> jerk;
    std::vector<mk_time_stage> stages;
    std::vector<mk_timing_binding> bindings;
    NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> trajectory;
};

struct FastTimingRevision {};

struct AffineShapedWindow {
    int64_t epoch;
    bool final;
    std::vector<mk_time_stage> context, stages;
};

std::unique_ptr<AffineTiming> prepare_stopped_affine(const std::vector<mk_path_sample>& samples,
    const double* velocity, const double* acceleration, const double* caps,
    uint32_t cap_count, double start_speed, double end_speed,
    const std::vector<double>& tolerances, const mk_limits& position_limits);

std::unique_ptr<AffineTiming> prepare_affine_jerk(const std::vector<mk_path_sample>& samples,
    const double* velocity, const double* acceleration, const double* jerk,
    const double* caps, uint32_t cap_count, double from, double to,
    const std::vector<double>& tolerances, const mk_path_clock_reserve* clock_reserve);

std::vector<motionkit::ClockSCurveSegment> affine_window_phases(const AffineJerkTiming& prepared,
    AffineJerkCursor& cursor, int64_t window_ns = AFFINE_WINDOW_NS, size_t max_phases = WINDOW_NODES);

bool affine_finished(const AffineJerkTiming& prepared, const AffineJerkCursor& cursor);
mk_time_stage affine_clock_stage(const motionkit::ClockSCurveSegment& phase, double origin, int64_t epoch = 0);

AffineShapedWindow affine_shaped_window(const AffineJerkTiming& prepared, AffineJerkCursor& next,
    double origin, const motionkit::PathTimeShaper& shaper, size_t budget, size_t impulse_count,
    bool clocked_final_rest = false, int64_t window_ns = AFFINE_WINDOW_NS);

double raw_stage_peak_speed(const mk_time_stage& stage);
bool shaping_speed_fits(const std::vector<mk_time_stage>& context, double bound, mk_timing_report* report);

std::unique_ptr<AffineTiming> prepare_joint_shaping(const std::vector<mk_path_sample>& samples,
    const AffineJerkTiming& original, const std::vector<double>& tolerances,
    const motionkit::PathTimeShaper& shaper, size_t budget, size_t impulses,
    double source_speed, uint32_t passes);

bool affine_feed_caps(const std::vector<mk_path_sample>& samples, const std::vector<double>& caps,
    const std::vector<mk_time_stage>& stages, mk_timing_report* report);

bool retained_feed_prefix(const PathSourceContext& source, int64_t anchor, double target_s, double target_v,
    const motionkit::SCurveLimits& admission, const std::vector<double>& caps,
    uint32_t budget, std::vector<mk_time_stage>& result);

bool stop_source_jerk_probes_fit(const std::vector<mk_path_sample>& geometry,
    const std::vector<mk_time_stage>& stages, const std::vector<double>& limits,
    const std::vector<double>& tolerances);

std::unique_ptr<AffineTiming> lower_affine_time_stages(const std::vector<mk_path_sample>& samples,
    const AffineJerkTiming& prepared, std::vector<mk_time_stage> stages,
    const std::vector<double>& tolerances, const mk_limits& position_limits,
    const mk_trajectory_state* initial_state = nullptr, int64_t initial_support_ns = 0,
    long double* initial_jerk_scale = nullptr);

std::unique_ptr<AffineTiming> lower_affine_jerk_window(const std::vector<mk_path_sample>& samples,
    const AffineJerkTiming& prepared, const std::vector<motionkit::ClockSCurveSegment>& phases,
    const std::vector<double>& tolerances, const mk_limits& position_limits);

// TOPP-RA validation helper (defined in path_toppra.cpp, used by path_stream.cpp)
bool valid_timing_request(const std::vector<mk_path_sample>& path,
    const double* velocity, const double* acceleration, uint32_t joints,
    const double* caps, uint32_t cap_count, double start_speed, double end_speed);

} // namespace motionkit::path_internal
