#include "path_toppra_internal.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace motionkit::path_internal {

bool valid_timing_request(const std::vector<mk_path_sample> &path,
                          const double *velocity, const double *acceleration,
                          uint32_t joints, const double *caps, uint32_t cap_count,
                          double start_speed, double end_speed) {
    if (!velocity || !acceleration || joints != path.front().joint_count ||
        (cap_count && (!caps || cap_count != path.size() - 1)) ||
        (!cap_count && caps) || !std::isfinite(start_speed) || start_speed < 0.0 ||
        !std::isfinite(end_speed) || end_speed < 0.0) return false;
    for (uint32_t j = 0; j < joints; ++j)
        if (!std::isfinite(velocity[j]) || velocity[j] <= 0.0 ||
            !std::isfinite(acceleration[j]) || acceleration[j] <= 0.0) return false;
    for (uint32_t i = 0; i < cap_count; ++i)
        if (!std::isfinite(caps[i]) || caps[i] < 0.0) return false;
    return true;
}

mk_timing_binding binding_for_stage(const std::vector<mk_path_sample> &path,
                                    uint32_t path_span, uint32_t stage_index,
                                    double s, double speed_squared,
                                    double path_acceleration,
                                    const double *velocity,
                                    const double *acceleration,
                                    double feed_cap) {
    mk_timing_binding binding{};
    binding.struct_size = sizeof(binding);
    binding.stage_index = stage_index;
    binding.kind = MK_TIMING_BINDING_FEED_CAP;
    binding.joint = UINT32_MAX;
    binding.limit = feed_cap;
    double ratio = feed_cap > 0.0 ? std::sqrt(speed_squared) / feed_cap : -1.0;
    for (uint32_t j = 0; j < path.front().joint_count; ++j) {
        const auto q = path_state(path[path_span], path[path_span + 1], j, s);
        const double velocity_ratio = std::abs(q.first) *
            std::sqrt(speed_squared) / velocity[j];
        if (velocity_ratio > ratio) {
            ratio = velocity_ratio;
            binding.kind = MK_TIMING_BINDING_JOINT_VELOCITY;
            binding.joint = j;
            binding.limit = velocity[j];
        }
        const double acceleration_ratio = std::abs(q.first * path_acceleration +
            q.second * speed_squared) / acceleration[j];
        if (acceleration_ratio > ratio) {
            ratio = acceleration_ratio;
            binding.kind = MK_TIMING_BINDING_JOINT_ACCELERATION;
            binding.joint = j;
            binding.limit = acceleration[j];
        }
    }
    return binding;
}

// Builds the integer-nanosecond law for a reference profile: path positions
// `s` with path speeds `v` at them, each reference stage at constant
// acceleration, so stage j lasts exactly 2*(s[j+1]-s[j])/(v[j]+v[j+1]).
//
// Only knot times are rounded, each from the exact time since its span's
// start, so rounding never compounds; every knot keeps its reference speed, so a law
// stage's acceleration is its reference stage's, off by at most a nanosecond
// over the stage's duration (relative). Deriving acceleration from a rounded
// duration instead turns 1 ns on a 1 us stage of a micrometre corner span
// into tens of m/s^2. A reference stage shorter than the rounding merges into
// the next.
//
// Anchors (path ends and changes in geometry or feed limits) are reached
// exactly at their knots. Redundant affine samples share a clock region.
// Rounding the region's duration up leaves its stages
// up to a nanosecond of travel too far; that is taken off by scaling the
// interior knot speeds by 1 - c*t*(L-t), a parabola in time that vanishes at
// both anchors (least acceleration for a nearly constant speed: at most about
// 6*v*(1 ns)/L^2, about 1% of a printer's limit on a 1.5 um span) and, being
// relative, never reverses a knot at or near rest.
bool stages_from_profile(const std::vector<double> &s, const std::vector<double> &v,
                         const std::vector<char> &anchor,
                         std::vector<mk_time_stage> &stages) {
    if (s.size() < 2 || v.size() != s.size() || anchor.size() != s.size()) return false;
    const size_t n = s.size() - 1;
    std::vector<double> times(n + 1, 0.0);
    for (size_t j = 0; j < n; ++j) {
        const double ds = s[j + 1] - s[j];
        const double duration = 2.0 * ds / (std::max(0.0, v[j]) + std::max(0.0, v[j + 1]));
        if (!(ds > 0.0) || !std::isfinite(duration) || duration <= 0.0 || v[j] < 0.0)
            return false;
        times[j + 1] = times[j] + duration;
    }
    if (!(times[n] < static_cast<double>(INT64_MAX / 2) * 1e-9) || v[n] < 0.0) return false;
    stages.clear();
    stages.reserve(n);
    int64_t start_ns = 0;
    double speed = v.front();
    std::vector<int64_t> knots;
    std::vector<double> speeds;
    for (size_t a = 0; a < n;) {
        size_t b = a + 1;
        while (b < n && !anchor[b]) ++b;
        // The span's knots: its anchors and each interior reference knot
        // that rounds strictly between them.
        // The span's duration rounds up, so making up its travel only ever
        // slows the reference (never past a bound it holds); the law's clock
        // falls behind the reference's by under a nanosecond a span.
        const int64_t end_ns = start_ns +
            std::max<int64_t>(static_cast<int64_t>(std::ceil((times[b] - times[a]) * 1e9)), 1);
        knots.assign(1, start_ns);
        speeds.assign(1, speed);
        for (size_t j = a + 1; j < b; ++j) {
            const int64_t knot = start_ns + std::llround((times[j] - times[a]) * 1e9);
            if (knot > knots.back() && knot < end_ns) {
                knots.push_back(knot);
                speeds.push_back(v[j]);
            }
        }
        knots.push_back(end_ns);
        speeds.push_back(v[b]);
        const size_t m = knots.size() - 1;
        if (m > 1) {
            const double length = static_cast<double>(end_ns - start_ns) * 1e-9;
            double travel = 0.0, weight = 0.0;
            std::vector<double> bump(m + 1);
            for (size_t k = 0; k <= m; ++k) {
                const double x = static_cast<double>(knots[k] - start_ns) * 1e-9;
                bump[k] = k == 0 || k == m ? 0.0 : x * (length - x) * speeds[k];
            }
            for (size_t k = 0; k < m; ++k) {
                const double duration = static_cast<double>(knots[k + 1] - knots[k]) * 1e-9;
                travel += 0.5 * (speeds[k] + speeds[k + 1]) * duration;
                weight += 0.5 * (bump[k] + bump[k + 1]) * duration;
            }
            // With every interior knot at rest there is nothing to adjust;
            // the last stage then takes up the difference.
            const double scale = weight > 0.0 ? (s[b] - s[a] - travel) / weight : 0.0;
            for (size_t k = 1; k < m; ++k) {
                speeds[k] += scale * bump[k];
                if (!(speeds[k] >= 0.0)) return false;
            }
        }
        double position = s[a];
        for (size_t k = 0; k < m; ++k) {
            const int64_t duration_ns = knots[k + 1] - knots[k];
            const double duration = static_cast<double>(duration_ns) * 1e-9;
            mk_time_stage stage{};
            stage.struct_size = sizeof(stage);
            stage.start_ns = knots[k];
            stage.duration_ns = duration_ns;
            stage.start_s = position;
            stage.speed = speed;
            // The span's last stage lands on its anchor exactly; its end speed
            // is the anchor's to rounding (or, for a one-stage span, whatever
            // reaching the anchor takes).
            stage.acceleration = k + 1 < m ? (speeds[k + 1] - speed) / duration
                : 2.0 * (s[b] - position - speed * duration) / (duration * duration);
            stages.push_back(stage);
            position = k + 1 < m ? end_s(stage) : s[b];
            speed = stage_speed(stage, knots[k + 1]);
            if (speed < 0.0) {
                if (speed < -1e-9 * std::max(1.0, v[b])) return false;
                speed = 0.0;
            }
        }
        start_ns = end_ns;
        a = b;
    }
    return true;
}

// Preserve required geometry/feed anchors when rebuilding an integer-clock law.
std::vector<char> sample_anchors(const std::vector<mk_path_sample> &samples,
                                 const std::vector<double>& caps,
                                 const std::vector<double> &positions) {
    std::vector<double> sample_s;
    sample_s.reserve(samples.size());
    for (const auto &sample : samples) sample_s.push_back(sample.s);
    std::vector<char> anchor(positions.size(), 0);
    for (size_t i = 0; i < positions.size(); ++i) {
        const auto found = std::lower_bound(sample_s.begin(), sample_s.end(), positions[i]);
        if (found != sample_s.end() && *found == positions[i])
            anchor[i] = timing_anchor_required(samples, caps, static_cast<std::size_t>(found - sample_s.begin()));
    }
    if (!anchor.empty()) anchor.front() = anchor.back() = 1;
    return anchor;
}

// Rebuilds the stages over their own distances, from `start_speed`, each
// stage reaching its target end speed.
bool retime_stages(std::vector<mk_time_stage> &stages,
                   const std::vector<mk_path_sample> &samples, const std::vector<double>& caps, double start_speed,
                   const std::vector<double> &end_speeds) {
    std::vector<double> positions, speeds{start_speed};
    positions.reserve(stages.size() + 1);
    for (const auto &stage : stages) positions.push_back(stage.start_s);
    positions.push_back(end_s(stages.back()));
    // A law's speeds can dip below zero by rounding where it comes to rest.
    for (double speed : end_speeds) speeds.push_back(std::max(0.0, speed));
    speeds.front() = std::max(0.0, speeds.front());
    return stages_from_profile(positions, speeds, sample_anchors(samples, caps, positions), stages);
}

// Slows the whole law down uniformly by `factor`: every speed divided by it.
bool stretch_stages(std::vector<mk_time_stage> &stages,
                    const std::vector<mk_path_sample> &samples, const std::vector<double>& caps, double factor) {
    if (stages.empty() || !(factor > 0.0)) return false;
    std::vector<double> ends;
    ends.reserve(stages.size());
    for (const auto &stage : stages)
        ends.push_back(stage_speed(stage, stage.start_ns + stage.duration_ns) / factor);
    return retime_stages(stages, samples, caps, stages.front().speed / factor, ends);
}

// A collocation peak can exceed a joint bound after quintic lowering. Reduce
// path speed around that peak, preserving all other stages' time scale.
bool soften_stages(std::vector<mk_time_stage> &stages,
                   const std::vector<mk_path_sample> &samples, const std::vector<double>& caps, double peak_time,
                   double factor) {
    if (stages.empty() || !std::isfinite(peak_time) || factor <= 1.0) return false;
    const int64_t peak_ns = static_cast<int64_t>(std::llround(peak_time * 1e9));
    double center_s = stages.back().start_s;
    for (const auto &stage : stages) {
        if (peak_ns <= stage.start_ns + stage.duration_ns) {
            center_s = stage_s(stage, std::clamp(peak_ns, stage.start_ns,
                stage.start_ns + stage.duration_ns));
            break;
        }
    }
    std::vector<double> positions, speeds;
    positions.reserve(stages.size() + 1);
    speeds.reserve(stages.size() + 1);
    for (const auto &stage : stages) {
        positions.push_back(stage.start_s);
        speeds.push_back(std::max(0.0, stage.speed));
    }
    positions.push_back(end_s(stages.back()));
    speeds.push_back(std::max(0.0, stage_speed(stages.back(),
        stages.back().start_ns + stages.back().duration_ns)));
    const double radius = std::min(0.015, (positions.back() - positions.front()) / 10.0);
    bool changed = false;
    for (size_t i = 1; i + 1 < speeds.size(); ++i) {
        const double offset = std::abs(positions[i] - center_s) / radius;
        const double weight = offset < 1.0 ?
            0.5 * (1.0 + std::cos(std::acos(-1.0) * offset)) : 0.0;
        if (weight > 0.0) {
            speeds[i] *= 1.0 - weight * (1.0 - 0.99 / factor);
            changed = true;
        }
    }
    if (!changed) return false;
    return retime_stages(stages, samples, caps, speeds.front(),
        std::vector<double>(speeds.begin() + 1, speeds.end()));
}

struct PathTimingSession {
    std::mutex access;
    std::shared_ptr<const std::vector<mk_path_sample>> samples;
    std::vector<double> velocity, acceleration, caps;
    double lowering_tolerance;
    uint32_t require_feasible_path;
    bool moving_boundary = false;
    std::unique_ptr<PreparedTimingPath> prepared;
    std::unique_ptr<motionkit::RetainedWindowTiming> retained;

    const PreparedTimingPath& prepare(bool moving) {
        if (!prepared || moving_boundary != moving) {
            retained.reset();
            std::vector<double> tolerances(velocity.size(), lowering_tolerance);
            prepared = std::make_unique<PreparedTimingPath>(*samples, velocity.data(), acceleration.data(),
                static_cast<uint32_t>(velocity.size()), caps.empty() ? nullptr : caps.data(),
                static_cast<uint32_t>(caps.size()), moving, false, tolerances.data());
            moving_boundary = moving;
        }
        return *prepared;
    }
    motionkit::RetainedWindowTiming& timing() {
        if (!prepared) throw std::logic_error("Timing session has no prepared path");
        if (!retained) retained = prepared->make_serial_timing();
        return *retained;
    }
};
std::unordered_map<uint32_t, std::shared_ptr<PathTimingSession>>& timing_session_map() {
    static auto* const instance = new std::unordered_map<uint32_t, std::shared_ptr<PathTimingSession>>();
    return *instance;
}
std::unordered_map<uint32_t, std::shared_ptr<PathTimingSession>>& timing_sessions = timing_session_map();
uint32_t next_timing_session = 1;

// Any failed attempt invalidates incremental state, including validation/lowering
// failures after a successful backward pass. Prepared immutable geometry survives.
struct TimingSessionAttempt {
    PathTimingSession* session;
    bool accepted = false;
    ~TimingSessionAttempt() { if (session && !accepted) session->retained.reset(); }
};

// Borrowed only for this synchronous lowering call. Returned diagnostics copy

mk_result lower_timed_profile(const PathProfileView& view, const PathProfileLimits& joint_limits,
        const PathProfileBoundary& boundary, std::vector<double> speeds,
        mk_timing_report* out_report, mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory,
        const std::vector<mk_time_stage>* clock_stages,
        const std::shared_ptr<const std::vector<mk_path_sample>>* clock_geometry) {
    if (!out_law || !out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_law->id = 0; out_trajectory->id = 0;
    if (speeds.size() != static_cast<size_t>(view.grid.size()) || speeds.size() < 2)
        return MK_ERROR_INVALID_ARGUMENT;
    const auto& shared_samples = view.shared_samples;
    const auto& samples = *shared_samples;
    const auto& caps = view.window_limits->caps;
    const auto& span_first = view.span_first;
    const auto& grid = view.grid;
    const bool nonlinear = view.nonlinear;
    const auto* max_velocity = joint_limits.velocity;
    const auto* max_acceleration = joint_limits.acceleration;
    const uint32_t joint_count = joint_limits.joint_count;
    const double start_speed = boundary.start_speed, end_speed = boundary.end_speed;
    const auto& lowering_tolerances = boundary.lowering_tolerances;
    const uint32_t require_feasible_path = boundary.require_feasible_path;
    try {
        std::vector<mk_time_stage> stages;
        std::vector<double> positions(grid.data(), grid.data() + grid.size());
        std::vector<char> anchors(positions.size(), 0);
        for (size_t span = 0; span + 1 < samples.size(); ++span)
            anchors[span_first[span]] = timing_anchor_required(samples, caps, span);
        anchors.back() = 1;
        if (clock_stages) stages=*clock_stages;
        else if (!stages_from_profile(positions, speeds, anchors, stages)) return MK_ERROR_GENERATION;
        NativeResultOwner<mk_time_law_handle, mk_time_law_destroy> law_owner;
        NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> trajectory_owner;
        auto& created = law_owner.value;
        bool accepted = false;
        bool softened = false;
        double softened_factor = std::numeric_limits<double>::infinity();
        for (int attempt = 0; attempt < 24; ++attempt) {
            PathProfilePhase stage_profile("law_registration");
            const auto result = mk_time_law_create(stages.data(),
                static_cast<uint32_t>(stages.size()), &created);
            if (result != MK_OK) return result;
            auto& lowered = trajectory_owner.value;
            stage_profile.mark("polynomial_lowering");
            const auto lowered_result = lower_path_samples(clock_geometry ? **clock_geometry : samples, stages,
                lowering_tolerances, &lowered, clock_geometry != nullptr);
            if (lowered_result != MK_OK) {
                law_owner.reset();
                return lowered_result;
            }
            mk_limits limits{};
            limits.struct_size = sizeof(limits);
            limits.joint_count = joint_count;
            copy_lowering_claims(boundary.position_limits,limits);
            for (uint32_t j = 0; j < joint_count; ++j) {
                limits.derivative_claimed[j] = 3u;
                limits.max_velocity[j] = max_velocity[j];
                limits.max_acceleration[j] = max_acceleration[j];
            }
            auto report_ptr = std::make_unique<mk_validation_report>();
            auto& report = *report_ptr;
            report.struct_size = sizeof(report);
            stage_profile.mark("continuous_validation");
            const auto validation = mk_validate(lowered, &limits, &report);
            stage_profile.mark("validation_policy");
            if (validation != MK_OK) {
                trajectory_owner.reset();
                law_owner.reset();
                return MK_ERROR_GENERATION;
            }
            if (clock_stages && (report.checks[MK_CHECK_VELOCITY].status==MK_CHECK_FAILED ||
                    report.checks[MK_CHECK_ACCELERATION].status==MK_CHECK_FAILED ||
                    report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED)) {
                // Try a derivative-certified representation of the unchanged
                // law before rejecting it. Normal successful paths pay no
                // per-piece validation cost.
                trajectory_owner.reset();
                stage_profile.mark("derivative_certified_lowering");
                const auto refined = lower_path_samples(clock_geometry ? **clock_geometry : samples,
                    stages,lowering_tolerances,&lowered,clock_geometry!=nullptr,&limits);
                if (refined!=MK_OK) return refined;
                stage_profile.mark("continuous_validation");
                if (mk_validate(lowered,&limits,&report)!=MK_OK) return MK_ERROR_GENERATION;
                stage_profile.mark("validation_policy");
            }
            if(report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED)return MK_ERROR_LIMIT;
            double factor = 1.0;
            const auto &velocity_check = report.checks[MK_CHECK_VELOCITY];
            const auto &acceleration_check = report.checks[MK_CHECK_ACCELERATION];
            if (velocity_check.status == MK_CHECK_FAILED)
                factor = std::max(factor, velocity_check.value / velocity_check.limit);
            if (acceleration_check.status == MK_CHECK_FAILED)
                factor = std::max(factor, std::sqrt(acceleration_check.value /
                    acceleration_check.limit));
            if(out_report){
                out_report->adjustments=static_cast<uint32_t>(attempt);
                if(factor>1){
                    const bool acceleration=acceleration_check.status==MK_CHECK_FAILED &&
                        (velocity_check.status!=MK_CHECK_FAILED || std::sqrt(acceleration_check.value/acceleration_check.limit)>=velocity_check.value/velocity_check.limit);
                    const auto &binding=acceleration?acceleration_check:velocity_check;
                    out_report->joint=binding.joint;out_report->derivative=acceleration?2u:1u;
                    out_report->value=binding.value;out_report->limit=binding.limit;out_report->sustainable_scale=1/factor;
                }else {out_report->derivative=0;out_report->joint=UINT32_MAX;out_report->sustainable_scale=1;}
            }
            const char *profile = std::getenv("PROCESS_PATH_PROFILE");
            if (profile && std::strcmp(profile, "1") == 0) {
                const auto &last = stages.back();
                std::fprintf(stderr, "PROCESS_PATH_TIMING_CHECK {\"attempt\":%d,\"stages\":%zu,\"durationSeconds\":%.12g,\"factor\":%.12g,\"velocityJoint\":%u,\"velocityValue\":%.12g,\"velocityLimit\":%.12g,\"accelerationJoint\":%u,\"accelerationValue\":%.12g,\"accelerationLimit\":%.12g,\"accelerationTime\":%.12g}\n",
                    attempt, stages.size(), (last.start_ns + last.duration_ns) * 1e-9,
                    factor, velocity_check.joint, velocity_check.value, velocity_check.limit,
                    acceleration_check.joint, acceleration_check.value,
                    acceleration_check.limit, acceleration_check.time_seconds);
                if (velocity_check.status==MK_CHECK_FAILED && velocity_check.joint<joint_count) {
                    const auto& geometry=clock_geometry ? **clock_geometry : samples;
                    const int64_t tick=std::llround(velocity_check.time_seconds*1e9);
                    auto at=std::upper_bound(stages.begin(),stages.end(),tick,
                        [](int64_t t,const mk_time_stage& stage){return t<stage.start_ns;});
                    if (at!=stages.begin()) --at;
                    const double distance=stage_s(*at,tick),speed=stage_speed(*at,tick);
                    auto point=std::upper_bound(geometry.begin(),geometry.end(),distance,
                        [](double value,const mk_path_sample& sample){return value<sample.s;});
                    const size_t span=std::min(geometry.size()-2,point==geometry.begin() ? size_t{0} : static_cast<size_t>(point-geometry.begin()-1));
                    const auto q=path_state(geometry[span],geometry[span+1],velocity_check.joint,distance);
                    std::fprintf(stderr,"PROCESS_PATH_VELOCITY_FAILURE time=%.17g span=%zu distance=%.17g speed=%.17g reference=%.17g fitted=%.17g\n",
                        velocity_check.time_seconds,span,distance,speed,q.first*speed,velocity_check.value);
                }
                if (acceleration_check.status==MK_CHECK_FAILED && acceleration_check.joint<joint_count) {
                    const auto& geometry=clock_geometry ? **clock_geometry : samples;
                    const double time=acceleration_check.time_seconds;
                    const int64_t tick=std::llround(time*1e9);
                    auto at=std::upper_bound(stages.begin(),stages.end(),tick,
                        [](int64_t t,const mk_time_stage& stage){return t<stage.start_ns;});
                    if (at!=stages.begin()) --at;
                    const double s=stage_s(*at,tick),v=stage_speed(*at,tick);
                    auto point=std::upper_bound(geometry.begin(),geometry.end(),s,
                        [](double distance,const mk_path_sample& point){return distance<point.s;});
                    size_t span=point==geometry.begin() ? 0 : static_cast<size_t>(point-geometry.begin()-1);
                    span=std::min(span,geometry.size()-2);
                    const auto q=path_state(geometry[span],geometry[span+1],acceleration_check.joint,s);
                    std::fprintf(stderr,"PROCESS_PATH_ACCELERATION_FAILURE {\"span\":%zu,\"distance\":%.17g,\"speed\":%.17g,\"control\":%.17g,\"reference_acceleration\":%.17g,\"fitted_acceleration\":%.17g,\"stage_ns\":%lld,\"span_length\":%.17g}\n",
                        span,s,v,at->acceleration,q.first*at->acceleration+q.second*v*v,
                        acceleration_check.value,static_cast<long long>(at->duration_ns),geometry[span+1].s-geometry[span].s);
                }
            }
            if (factor <= 1.0) {
                accepted = true;
                break;
            }
            trajectory_owner.reset();
            law_owner.reset();
            // A supplied clock preview has an owned continuation cursor. A
            // local retry must not silently retime it behind that cursor.
            if(require_feasible_path || clock_stages)return MK_ERROR_GENERATION;
            // Uniform stretching would change an authored moving endpoint
            // speed, so report infeasibility instead of returning a law with
            // a different boundary contract.
            if (start_speed > 0.0 || end_speed > 0.0) return MK_ERROR_GENERATION;
            // Both boundaries are at rest here (checked above). A long law is first slowed only around its peak, which
            // keeps the rest of it fast; but slowing a stretch makes its own accelerations at the stretch's ends, and
            // where that does not lower the excess (the peak only moves on) the whole law is slowed instead, which scales
            // every acceleration by the inverse square of the factor and so always converges.
            const bool softening_helps = !softened || factor < softened_factor;
            if (nonlinear && stages.size() > 1000 &&
                acceleration_check.status == MK_CHECK_FAILED && attempt < 20 &&
                softening_helps && soften_stages(stages, samples, caps, acceleration_check.time_seconds, factor * 1.002)) {
                softened = true;
                softened_factor = factor;
                continue;
            }
            if (!stretch_stages(stages, samples, caps, factor * 1.002)) return MK_ERROR_GENERATION;
        }
        if (!accepted) return MK_ERROR_GENERATION;
        {
            // Bindings name TOPP-RA's own stages, with its own control.
            std::vector<double> velocity_limits(max_velocity, max_velocity + joint_count);
            std::vector<double> acceleration_limits(max_acceleration, max_acceleration + joint_count);
            auto make = [shared_samples, positions = std::move(positions), speeds = std::move(speeds),
                         stage_span = view.shared_stage_span, limits = view.window_limits,
                         velocity_limits = std::move(velocity_limits),
                         acceleration_limits = std::move(acceleration_limits)]() {
                std::vector<mk_timing_binding> bindings;
                bindings.reserve(positions.size() - 1);
                for (size_t i = 0; i + 1 < positions.size(); ++i) {
                    const double ds = positions[i + 1] - positions[i];
                    const double path_acceleration =
                        (speeds[i + 1] * speeds[i + 1] - speeds[i] * speeds[i]) / (2.0 * ds);
                    const auto span = (*stage_span)[i];
                    bindings.push_back(binding_for_stage(*shared_samples, static_cast<uint32_t>(span),
                        static_cast<uint32_t>(i), 0.5 * (positions[i] + positions[i + 1]),
                        std::max(0.0, speeds[i] * speeds[i] + path_acceleration * ds),
                        path_acceleration, velocity_limits.data(), acceleration_limits.data(), limits->caps[span]));
                }
                return bindings;
            };
            std::lock_guard lock(mutex);
            laws.at(created.id)->make_bindings = std::move(make);
        }
        *out_law = law_owner.release();
        *out_trajectory = trajectory_owner.release();
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (...) { return MK_ERROR_GENERATION; }
}


mk_result time_path(mk_path_handle path, const double *max_velocity,
                    const double *max_acceleration, uint32_t joint_count,
                    const double *speed_caps, uint32_t speed_cap_count,
                    double start_speed, double end_speed,
                    double lowering_tolerance, uint32_t require_feasible_path,
                    mk_timing_report *out_report,
                    mk_time_law_handle *out_law,
                    mk_trajectory_handle *out_trajectory, bool reference, PathTimingSession* session = nullptr,
                    const toppra::Bound* terminal_squared = nullptr, double* reached_speed = nullptr) {
    TimingSessionAttempt attempt{session};
    if (reached_speed) *reached_speed = 0;
    if (!out_law || !out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_law->id = 0;
    out_trajectory->id = 0;
    if(out_report){*out_report={};out_report->struct_size=sizeof(*out_report);out_report->joint=UINT32_MAX;out_report->sustainable_scale=1;}
    if (terminal_squared && (!terminal_squared->allFinite() || (*terminal_squared)[0] < 0 ||
            (*terminal_squared)[0] > (*terminal_squared)[1])) return MK_ERROR_INVALID_ARGUMENT;
    if(require_feasible_path>1)return MK_ERROR_INVALID_ARGUMENT;
    if (!std::isfinite(lowering_tolerance) || lowering_tolerance <= 0.0)
        return MK_ERROR_INVALID_ARGUMENT;
    std::shared_ptr<const std::vector<mk_path_sample>> shared_samples;
    try {
        if (session) shared_samples = session->samples;
        else {
            std::lock_guard lock(mutex);
            const auto found = paths.find(path.id);
            if (found == paths.end()) return MK_ERROR_INVALID_HANDLE;
            shared_samples = found->second;
        }
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    const auto& samples = *shared_samples;
    if (!valid_timing_request(samples, max_velocity, max_acceleration, joint_count,
        speed_caps, speed_cap_count, start_speed, end_speed))
        return MK_ERROR_INVALID_ARGUMENT;
    try {
        const bool moving_boundary = start_speed > 0.0 || end_speed > 0.0;
        std::unique_ptr<PreparedTimingPath> local_prepared;
        if (!session) {
            std::vector<double> tolerances(joint_count, lowering_tolerance);
            local_prepared = std::make_unique<PreparedTimingPath>(samples, max_velocity, max_acceleration,
                joint_count, speed_caps, speed_cap_count, moving_boundary, reference, tolerances.data());
        }
        const auto& prepared = session ? session->prepare(moving_boundary) : *local_prepared;
        const auto& grid_values = prepared.grid_values;
        const auto& span_first = prepared.span_first;
        const auto& window_first = prepared.window_first;
        if (out_report) {
            out_report->windows = static_cast<uint32_t>(window_first.size());
            out_report->boundary_lowerings = 0;
        }
        toppra::Bound terminal;
        if (terminal_squared) terminal = *terminal_squared;
        else terminal.setConstant(end_speed * end_speed);
        std::vector<double> speeds(grid_values.size(), 0.0);
        double reached_squared = start_speed * start_speed;
        {
            PathProfilePhase stage_profile("solver_preparation");
            std::unique_ptr<motionkit::RetainedWindowTiming> local_retained;
            if (!session) local_retained = prepared.make_serial_timing();
            auto& timing = session ? session->timing() : *local_retained;
            stage_profile.mark("toppra_backward");
            auto result = timing.backward(terminal);
            std::vector<toppra::Vector> profiles;
            stage_profile.mark("toppra_forward");
            if (result == toppra::ReturnCode::OK) result = timing.forward(reached_squared, profiles);
            stage_profile.mark("profile_transfer");
            if (result != toppra::ReturnCode::OK) {
                if (std::getenv("PROCESS_PATH_PROFILE"))
                    std::fprintf(stderr, "PROCESS_PATH_WINDOW result=%d %s\n",
                        static_cast<int>(result), timing.error().c_str());
                return MK_ERROR_GENERATION;
            }
            for (size_t window = 0; window < profiles.size(); ++window) {
                const size_t first_node = span_first[window_first[window]];
                for (Eigen::Index node = 0; node < profiles[window].size(); ++node)
                    speeds[first_node + static_cast<size_t>(node)] =
                        std::sqrt(std::max(0.0, profiles[window][node]));
            }
            if (std::getenv("PROCESS_PATH_PROFILE"))
                std::fprintf(stderr, "PROCESS_PATH_WINDOW_PREPARATION workers=0 prepared=0 windows=%zu\n",
                    window_first.size());
        }

        speeds.front() = start_speed;
        // A terminal interval is permission, not a promise to attain its upper bound.
        if (terminal_squared) end_speed = speeds.back();
        speeds.back() = end_speed;
        const PathProfileView view{shared_samples, prepared.span_first, prepared.grid,
            prepared.shared_stage_span, prepared.window_limits, prepared.nonlinear};
        const auto result = lower_timed_profile(view, {max_velocity, max_acceleration, joint_count},
            {start_speed, end_speed, std::vector<double>(joint_count,lowering_tolerance), require_feasible_path}, std::move(speeds),
            out_report, out_law, out_trajectory);
        if (result != MK_OK) return result;
        if (reached_speed) *reached_speed = end_speed;
        attempt.accepted = true;
        return MK_OK;
    } catch (const std::bad_alloc &) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (...) { return MK_ERROR_GENERATION; }
}

} // namespace motionkit::path_internal

using namespace motionkit::path_internal;

extern "C" {

mk_result MK_CALL mk_time_path(mk_path_handle path, const double *max_velocity,
                               const double *max_acceleration, uint32_t joint_count,
                               const double *speed_caps, uint32_t speed_cap_count,
                               double start_speed, double end_speed,
                               double lowering_tolerance, uint32_t require_feasible_path,
                               mk_timing_report *out_report,
                               mk_time_law_handle *out_law,
                               mk_trajectory_handle *out_trajectory) {
    PathProfilePhase stage_profile("native_timing_total");
    return time_path(path, max_velocity, max_acceleration, joint_count, speed_caps, speed_cap_count, start_speed,
        end_speed, lowering_tolerance, require_feasible_path, out_report, out_law, out_trajectory, false);
}

mk_result MK_CALL mk_path_timing_session_create(mk_path_handle path,
        const double* max_velocity, const double* max_acceleration, uint32_t joint_count,
        const double* speed_caps, uint32_t speed_cap_count, double lowering_tolerance,
        uint32_t require_feasible_path, mk_path_timing_session_handle* out_session) {
    if (!out_session) return MK_ERROR_INVALID_ARGUMENT;
    out_session->id = 0;
    if (!std::isfinite(lowering_tolerance) || lowering_tolerance <= 0 || require_feasible_path > 1)
        return MK_ERROR_INVALID_ARGUMENT;
    try {
        auto session = std::make_shared<PathTimingSession>();
        {
            std::lock_guard lock(mutex);
            const auto found = paths.find(path.id);
            if (found == paths.end()) return MK_ERROR_INVALID_HANDLE;
            session->samples = found->second;
        }
        if (!valid_timing_request(*session->samples, max_velocity, max_acceleration, joint_count,
                speed_caps, speed_cap_count, 0, 0)) return MK_ERROR_INVALID_ARGUMENT;
        session->velocity.assign(max_velocity, max_velocity + joint_count);
        session->acceleration.assign(max_acceleration, max_acceleration + joint_count);
        if (speed_cap_count) session->caps.assign(speed_caps, speed_caps + speed_cap_count);
        session->lowering_tolerance = lowering_tolerance;
        session->require_feasible_path = require_feasible_path;
        std::lock_guard lock(mutex);
        while (!next_timing_session || timing_sessions.count(next_timing_session)) ++next_timing_session;
        const uint32_t id = next_timing_session++;
        timing_sessions.emplace(id, std::move(session));
        out_session->id = id;
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (...) { return MK_ERROR_GENERATION; }
}

void MK_CALL mk_path_timing_session_destroy(mk_path_timing_session_handle handle) {
    std::shared_ptr<PathTimingSession> removed;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_sessions.find(handle.id);
        if (found == timing_sessions.end()) return;
        removed = std::move(found->second);
        timing_sessions.erase(found);
    } // Release large tables outside the global handle lock; in-flight calls own their session.
}

mk_result MK_CALL mk_path_timing_session_time(mk_path_timing_session_handle handle,
        double start_speed, double end_speed, mk_timing_report* out_report,
        mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory) {
    if (out_law) out_law->id = 0;
    if (out_trajectory) out_trajectory->id = 0;
    if (out_report) {
        *out_report = {};
        out_report->struct_size = sizeof(*out_report);
        out_report->joint = UINT32_MAX;
        out_report->sustainable_scale = 1;
    }
    std::shared_ptr<PathTimingSession> session;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_sessions.find(handle.id);
        if (found == timing_sessions.end()) return MK_ERROR_INVALID_HANDLE;
        session = found->second;
    }
    std::lock_guard owner(session->access);
    return time_path({}, session->velocity.data(), session->acceleration.data(),
        static_cast<uint32_t>(session->velocity.size()), session->caps.empty() ? nullptr : session->caps.data(),
        static_cast<uint32_t>(session->caps.size()), start_speed, end_speed, session->lowering_tolerance,
        session->require_feasible_path, out_report, out_law, out_trajectory, false, session.get());
}

mk_result MK_CALL mk_path_timing_session_time_to_interval(mk_path_timing_session_handle handle,
        double start_speed, double end_lower_speed, double end_upper_speed, double* out_reached_speed,
        mk_timing_report* out_report, mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory) {
    if (out_reached_speed) *out_reached_speed = 0;
    if (out_law) out_law->id = 0;
    if (out_trajectory) out_trajectory->id = 0;
    if (out_report) {
        *out_report = {};
        out_report->struct_size = sizeof(*out_report);
        out_report->joint = UINT32_MAX;
        out_report->sustainable_scale = 1;
    }
    std::shared_ptr<PathTimingSession> session;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_sessions.find(handle.id);
        if (found == timing_sessions.end()) return MK_ERROR_INVALID_HANDLE;
        session = found->second;
    }
    std::lock_guard owner(session->access);
    if (!out_reached_speed || !std::isfinite(end_lower_speed) || end_lower_speed < 0 ||
            !std::isfinite(end_upper_speed) || end_upper_speed < end_lower_speed) {
        session->retained.reset();
        return MK_ERROR_INVALID_ARGUMENT;
    }
    const toppra::Bound terminal{end_lower_speed * end_lower_speed, end_upper_speed * end_upper_speed};
    return time_path({}, session->velocity.data(), session->acceleration.data(),
        static_cast<uint32_t>(session->velocity.size()), session->caps.empty() ? nullptr : session->caps.data(),
        static_cast<uint32_t>(session->caps.size()), start_speed, end_upper_speed, session->lowering_tolerance,
        session->require_feasible_path, out_report, out_law, out_trajectory, false, session.get(), &terminal,
        out_reached_speed);
}

mk_result MK_CALL mk_path_timing_session_entry_interval(mk_path_timing_session_handle handle,
        double end_lower_speed, double end_upper_speed, uint32_t entry_may_move,
        double* out_lower_speed, double* out_upper_speed) {
    if (out_lower_speed) *out_lower_speed = 0;
    if (out_upper_speed) *out_upper_speed = 0;
    std::shared_ptr<PathTimingSession> session;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_sessions.find(handle.id);
        if (found == timing_sessions.end()) return MK_ERROR_INVALID_HANDLE;
        session = found->second;
    }
    std::lock_guard owner(session->access);
    TimingSessionAttempt attempt{session.get()};
    if (!out_lower_speed || !out_upper_speed || entry_may_move > 1 || !std::isfinite(end_lower_speed) ||
            end_lower_speed < 0 || !std::isfinite(end_upper_speed) || end_lower_speed > end_upper_speed)
        return MK_ERROR_INVALID_ARGUMENT;
    const toppra::Bound terminal{end_lower_speed * end_lower_speed, end_upper_speed * end_upper_speed};
    if (!terminal.allFinite()) return MK_ERROR_INVALID_ARGUMENT;
    try {
        session->prepare(entry_may_move || end_upper_speed > 0);
        auto& timing = session->timing();
        if (timing.backward(terminal) != toppra::ReturnCode::OK) return MK_ERROR_GENERATION;
        const auto entry = timing.entrySquaredBounds();
        if (!entry_may_move) {
            if (entry[0] > 0 || entry[1] < 0) return MK_ERROR_GENERATION;
        } else {
            *out_lower_speed = std::sqrt(std::max(0.0, entry[0]));
            *out_upper_speed = std::sqrt(std::max(0.0, entry[1]));
        }
        attempt.accepted = true;
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (...) { return MK_ERROR_GENERATION; }
}

mk_result MK_CALL mk_time_path_reference(mk_path_handle path, const double *max_velocity,
                                         const double *max_acceleration, uint32_t joint_count,
                                         const double *speed_caps, uint32_t speed_cap_count,
                                         double start_speed, double end_speed,
                                         double lowering_tolerance, uint32_t require_feasible_path,
                                         mk_timing_report *out_report,
                                         mk_time_law_handle *out_law,
                                         mk_trajectory_handle *out_trajectory) {
    return time_path(path, max_velocity, max_acceleration, joint_count, speed_caps, speed_cap_count, start_speed,
        end_speed, lowering_tolerance, require_feasible_path, out_report, out_law, out_trajectory, true);
}

} // extern "C"
