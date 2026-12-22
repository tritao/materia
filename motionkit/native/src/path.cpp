#include "motionkit.h"
#include "path_time_shaper.hpp"
#include "path_shaping_envelope.hpp"
#include "path_jerk_probes.hpp"
#include "trajectory_merge.hpp"
#include "retained_window_timing.hpp"
#include "window_timing_stream.hpp"
#include "clock_profile_cursor.hpp"
#include "planning_profile.hpp"
#include "scurve_profile.hpp"
#include "affine_piece_bounds.hpp"
#include "scurve_path_envelope.hpp"
#include "finite_scurve.hpp"
#include "composition_remainder.hpp"
#include "hermite_composition_error.hpp"
#include "affine_lowering_budget.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <chrono>
#include <cstdint>
#include <ctime>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <optional>
#include <system_error>
#include <type_traits>
#include <unordered_map>
#include <vector>

#include <toppra/algorithm/toppra.hpp>
#include <toppra/constraint/linear_joint_acceleration.hpp>
#include <toppra/constraint/linear_joint_velocity.hpp>
#include <toppra/geometric_path/piecewise_poly_path.hpp>
#include <toppra/solver/seidel.hpp>

namespace {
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

std::mutex mutex;
std::unordered_map<uint32_t, std::shared_ptr<const std::vector<mk_path_sample>>> paths;
// Frozen after affine/shaping preparation. Publications share this data while
// retaining their own bounded raw context, independently of stream retirement.
struct PathGeneratingInterval {
    long double begin,end;
    motionkit::SCurveLimits controls;
};
struct PathSourceEnvelope {
    std::vector<motionkit::SCurveBlock> blocks;
    std::vector<motionkit::SCurveLimits> controls;
    // Distinct from the exact generating requests: a feed transition may
    // initially be outside the newly requested V/A envelope.
    std::vector<motionkit::SCurveLimits> admission_controls;
    std::vector<long double> boundaries;
    // Retained bridge phases keep the original generating intervals, even
    // when the new planner merges them into one admission block.
    std::vector<PathGeneratingInterval> generating;
    std::vector<double> velocity,acceleration,jerk,caps;
    std::vector<double> tolerances;
    std::shared_ptr<const std::vector<mk_path_sample>> geometry;
    mk_limits position_limits{};
    double origin;
};
struct PathSourceContext {
    std::shared_ptr<const PathSourceEnvelope> envelope;
    std::vector<mk_time_stage> raw;
    std::shared_ptr<const motionkit::PathTimeShaper> shaper;
    uint32_t shaping_refinement_passes=0;
    int64_t output_epoch=0;
    std::optional<motionkit::SCurveLimits> replacement_controls;
    // A feed revision may start above its new requested feed. This retained
    // transition allowance belongs to this source, never to the machine rows
    // or the authored caps used for later revisions/resume.
    std::shared_ptr<const std::vector<double>> admission_caps;
    bool clocked_final_rest=false;
    // Immutable compact polynomial copy: future admission owns the exact
    // published state, including the lowerer's bounded geometry approximation.
    std::shared_ptr<const NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy>> execution;
};
const motionkit::SCurveLimits& source_generating_controls(const PathSourceContext& source,long double distance) {
    if(source.replacement_controls)return *source.replacement_controls;
    const auto& intervals=source.envelope->generating;
    if(intervals.empty())throw std::logic_error("Missing source generating intervals");
    auto at=std::upper_bound(intervals.begin(),intervals.end(),distance,
        [](long double s,const PathGeneratingInterval& interval){return s<interval.begin;});
    if(at==intervals.begin())return intervals.front().controls;
    return std::prev(at)->controls;
}
std::vector<PathGeneratingInterval> retained_generating_intervals(const PathSourceContext& source,
        long double begin,long double end,size_t budget) {
    std::vector<PathGeneratingInterval> result;
    long double cursor=begin;
    for(const auto& interval:source.envelope->generating) {
        if(interval.begin<=begin)continue;
        if(interval.begin>=end)break;
        if(result.size()==budget)throw std::length_error("Retained generating interval budget exhausted");
        result.push_back({cursor,interval.begin,source_generating_controls(source,(cursor+interval.begin)/2)});
        cursor=interval.begin;
    }
    if(result.size()==budget)throw std::length_error("Retained generating interval budget exhausted");
    result.push_back({cursor,end,source_generating_controls(source,(cursor+end)/2)});
    return result;
}
std::shared_ptr<const NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy>>
retain_path_execution(mk_trajectory_handle trajectory) {
    auto owned=std::make_shared<NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy>>();
    int64_t duration=0;
    auto status=mk_trajectory_duration_ns(trajectory,&duration);
    if(status==MK_OK)status=mk_trajectory_slice(trajectory,0,duration,&owned->value);
    if(status==MK_ERROR_OUT_OF_MEMORY)throw std::bad_alloc();
    if(status!=MK_OK)
        throw std::runtime_error("Unable to retain certified path polynomials");
    return owned;
}
struct Law {
    std::vector<mk_time_stage> stages;
    std::vector<mk_timing_binding> bindings;
    std::shared_ptr<const PathSourceContext> source;
    // Which limit bound each of TOPP-RA's stages is worked out when it is asked for (a plan rarely is).
    std::function<std::vector<mk_timing_binding>()> make_bindings;
};
std::unordered_map<uint32_t, std::shared_ptr<Law>> laws;
uint32_t next_path = 1;
uint32_t next_law = 1;

// Called with the mutex held.
void ensure_bindings(Law &law) {
    if (!law.make_bindings) return;
    law.bindings = law.make_bindings();
    law.make_bindings = nullptr;
}

double stage_travel(const mk_time_stage& stage,double tau) {
    return tau*(stage.speed + tau*(stage.acceleration/2 +
        tau*(stage.jerk/6 + tau*(stage.snap/24 + tau*stage.crackle/120))));
}
double stage_distance(const mk_time_stage& stage,double tau) {
    return stage.start_s+stage_travel(stage,tau);
}
// Geometry cuts belong to this stage, not to the law's final-event tolerance.
double inverse_stage_time(const mk_time_stage& stage,double distance) {
    const double target=distance-stage.start_s;
    double lower=0,upper=static_cast<double>(stage.duration_ns)*1e-9;
    for(int step=0;step<64;++step) {
        const double middle=lower+(upper-lower)/2;
        if(middle==lower || middle==upper)break;
        if(stage_travel(stage,middle)<target)lower=middle;else upper=middle;
    }
    return lower+(upper-lower)/2;
}
double end_s(const mk_time_stage &stage) {
    return stage_distance(stage,static_cast<double>(stage.duration_ns)*1e-9);
}
double stage_s(const mk_time_stage &stage, int64_t time_ns) {
    return stage_distance(stage,static_cast<double>(time_ns-stage.start_ns)*1e-9);
}
double stage_velocity(const mk_time_stage& stage,double tau) {
    return stage.speed + tau*(stage.acceleration + tau*(stage.jerk/2 +
        tau*(stage.snap/6 + tau*stage.crackle/24)));
}
double stage_speed(const mk_time_stage &stage, int64_t time_ns) {
    return stage_velocity(stage,static_cast<double>(time_ns-stage.start_ns)*1e-9);
}
double stage_acceleration(const mk_time_stage& stage,int64_t time_ns) {
    const double tau=static_cast<double>(time_ns-stage.start_ns)*1e-9;
    return stage.acceleration+tau*(stage.jerk+tau*(stage.snap/2+tau*stage.crackle/6));
}
// Isolate the acceleration roots to check every velocity extremum in a stage.
std::vector<double> roots(const Poly&);

bool valid_path(const mk_path_sample *samples, uint32_t count) {
    if (!samples || count < 2 || samples[0].joint_count == 0 ||
        samples[0].joint_count > MK_MAX_JOINTS) return false;
    const auto joints = samples[0].joint_count;
    for (uint32_t i = 0; i < count; ++i) {
        const auto &point = samples[i];
        if (point.struct_size < sizeof(point) || point.joint_count != joints ||
            !std::isfinite(point.s) || !std::isfinite(point.angular_rate) || point.angular_rate<0 ||
            (point.angular_rate>0 && point.piece_id==0) ||
            (i && point.s <= samples[i - 1].s)) return false;
        for (uint32_t j = 0; j < joints; ++j)
            if (!std::isfinite(point.position[j]) || !std::isfinite(point.first[j]) ||
                !std::isfinite(point.second[j]) || !std::isfinite(point.second_before[j]))
                return false;
    }
    return true;
}

bool valid_law(const mk_time_stage *stages, uint32_t count) {
    if (!stages || !count || stages[0].start_ns != 0) return false;
    double velocity_bound=0,acceleration_bound_all=0;
    for (uint32_t i = 0; i < count; ++i) {
        const auto &stage = stages[i];
        if (stage.struct_size < sizeof(stage) || stage.duration_ns <= 0 ||
            stage.start_ns < 0 || stage.start_ns > INT64_MAX-stage.duration_ns) return false;
        const double duration=static_cast<double>(stage.duration_ns)*1e-9;
        const double travel=stage_travel(stage,duration);
        const bool stationary=stage.speed==0 && stage.acceleration==0 && stage.jerk==0 &&
            stage.snap==0 && stage.crackle==0;
        const double velocity_scale=std::abs(stage.speed)+duration*(std::abs(stage.acceleration)+
            duration*(std::abs(stage.jerk)/2+duration*(std::abs(stage.snap)/6+
            duration*std::abs(stage.crackle)/24)));
        const double velocity_roundoff=64*std::numeric_limits<double>::epsilon()*velocity_scale+
            64*std::numeric_limits<double>::denorm_min();
        // The retained clock may place a stopping phase endpoint up to one
        // tick beyond its continuous zero. Bound that endpoint error by its
        // actual acceleration envelope, never a fixed velocity epsilon.
        const double acceleration_bound=std::abs(stage.acceleration)+duration*(std::abs(stage.jerk)+
            duration*(std::abs(stage.snap)/2+duration*std::abs(stage.crackle)/6));
        const double endpoint_roundoff=velocity_roundoff+1e-9*acceleration_bound;
        if (!std::isfinite(stage.start_s) || !std::isfinite(stage.speed) ||
            !std::isfinite(stage.acceleration) || !std::isfinite(stage.jerk) ||
            !std::isfinite(stage.snap) || !std::isfinite(stage.crackle) || stage.speed < 0.0 ||
            !std::isfinite(velocity_scale) || !std::isfinite(acceleration_bound) ||
            stage_speed(stage, stage.start_ns + stage.duration_ns) < -endpoint_roundoff ||
            !std::isfinite(end_s(stage)) ||
            !std::isfinite(stage_speed(stage, stage.start_ns + stage.duration_ns)) ||
            !std::isfinite(travel) || travel<0 || (travel==0 && !stationary)) return false;
        if (stage.jerk!=0 || stage.snap!=0 || stage.crackle!=0) {
            Poly acceleration{stage.acceleration,stage.jerk*duration,
                stage.snap*duration*duration/2,stage.crackle*duration*duration*duration/6};
            double scale=0;
            for (double value:acceleration) scale=std::max(scale,std::abs(value));
            if (!std::isfinite(scale)) return false;
            if (scale>0) for (double& value:acceleration) value/=scale;
            for (double root:roots(acceleration)) {
                const double velocity=stage_velocity(stage,root*duration);
                // The extremum at a clock-rounded stopping endpoint owns the
                // same one-tick allocation as the endpoint check above. Root
                // isolation must not turn that admitted endpoint into a stricter
                // interior check merely because its root rounds just below 1.
                const double allowance=(1-root)*duration<=1e-9
                    ? endpoint_roundoff : velocity_roundoff;
                if (!std::isfinite(velocity) || velocity < -allowance) return false;
            }
        }
        velocity_bound=std::max(velocity_bound,velocity_scale);
        acceleration_bound_all=std::max(acceleration_bound_all,acceleration_bound);
    }
    // As in continuous trajectory certification, each endpoint can round by
    // half an executor tick. Use one tick of the law's derivative envelope,
    // plus endpoint arithmetic, in the corresponding physical units. The
    // downstream certificate still measures actual polynomial extrema.
    for(uint32_t i=1;i<count;++i) {
        const auto& stage=stages[i];const auto& previous=stages[i-1];
        const auto p=end_s(previous),v=stage_speed(previous,stage.start_ns);
        if(stage.start_ns!=previous.start_ns+previous.duration_ns ||
                std::abs(stage.start_s-p)>motionkit::endpoint_roundoff(stage.start_s,p)+1e-9*velocity_bound ||
                std::abs(stage.speed-v)>motionkit::endpoint_roundoff(stage.speed,v)+1e-9*acceleration_bound_all)
            return false;
    }
    return true;
}

bool inverse_time(const std::vector<mk_time_stage> &stages, double s, double &seconds) {
    const double epsilon = 64*std::numeric_limits<double>::epsilon()*
        std::max({1e-30,std::abs(s),std::abs(stages.front().start_s),std::abs(end_s(stages.back()))});
    // Only the final rest boundary receives the larger tolerance caused by
    // nanosecond rounding. Interior path-event positions keep full precision.
    const auto &last = stages.back();
    const double final_epsilon = 1e-8 * std::max(1.0, std::abs(s));
    if (!std::isfinite(s) || s < stages.front().start_s - epsilon ||
        s > end_s(last) + final_epsilon)
        return false;
    if (s >= end_s(last) || std::abs(s - end_s(last)) <= epsilon) {
        seconds = static_cast<double>(last.start_ns + last.duration_ns) * 1e-9;
        return true;
    }
    // Stages are contiguous and ordered, so the ones that end before `s` are skipped by bisection.
    const auto first = std::partition_point(stages.begin(), stages.end(),
        [s, epsilon](const mk_time_stage &stage) { return s > end_s(stage) + epsilon; });
    for (auto at = first; at != stages.end(); ++at) {
        const auto &stage = *at;
        if (std::abs(s - stage.start_s) <= epsilon) {
            seconds = static_cast<double>(stage.start_ns) * 1e-9;
            return true;
        }
        if (s > end_s(stage) + epsilon) continue;
        if (std::abs(s - end_s(stage)) <= epsilon) {
            seconds = static_cast<double>(stage.start_ns + stage.duration_ns) * 1e-9;
            return true;
        }
        const double distance = s - stage.start_s;
        double tau;
        if (stage.jerk!=0 || stage.snap!=0 || stage.crackle!=0) {
            double lower=0,upper=static_cast<double>(stage.duration_ns)*1e-9;
            for (int step=0;step<64;++step) {
                const double middle=lower+(upper-lower)/2;
                if (middle==lower || middle==upper) break;
                if (stage_distance(stage,middle)<s) lower=middle;else upper=middle;
            }
            tau=lower+(upper-lower)/2;
        }
        else if (std::abs(stage.acceleration) < 1e-15) tau = distance / stage.speed;
        else {
            const double discriminant = stage.speed * stage.speed +
                2.0 * stage.acceleration * distance;
            if (discriminant < 0.0) return false;
            tau = 2.0 * distance / (stage.speed + std::sqrt(discriminant));
        }
        seconds = static_cast<double>(stage.start_ns) * 1e-9 + tau;
        return std::isfinite(seconds);
    }
    return false;
}

/** Distance reached `seconds` after the epoch; clamped to the law's first and last distance. */
double distance_at(const std::vector<mk_time_stage> &stages, double seconds) {
    const auto &first = stages.front();
    const auto &last = stages.back();
    if (seconds <= static_cast<double>(first.start_ns) * 1e-9) return first.start_s;
    if (seconds >= static_cast<double>(last.start_ns + last.duration_ns) * 1e-9)
        return end_s(last);
    // The first stage that ends after `seconds`; stages are contiguous and ordered.
    auto stage = std::partition_point(stages.begin(), stages.end(),
        [seconds](const mk_time_stage &candidate) {
            return static_cast<double>(candidate.start_ns + candidate.duration_ns) * 1e-9 <= seconds;
        });
    if (stage == stages.end()) stage = std::prev(stages.end());
    const double tau = seconds - static_cast<double>(stage->start_ns) * 1e-9;
    return stage_distance(*stage,tau);
}

Poly add(const Poly &a, const Poly &b) {
    Poly out(std::max(a.size(), b.size()), 0.0);
    for (size_t i = 0; i < a.size(); ++i) out[i] += a[i];
    for (size_t i = 0; i < b.size(); ++i) out[i] += b[i];
    return out;
}

Poly multiply(const Poly &a, const Poly &b) {
    Poly out(a.size() + b.size() - 1, 0.0);
    for (size_t i = 0; i < a.size(); ++i)
        for (size_t j = 0; j < b.size(); ++j) out[i + j] += a[i] * b[j];
    return out;
}

double eval(const Poly &p, double x) {
    double result = 0.0;
    for (auto i = p.rbegin(); i != p.rend(); ++i) result = result * x + *i;
    return result;
}

Poly derivative(const Poly &p) {
    Poly out;
    for (size_t i = 1; i < p.size(); ++i) out.push_back(p[i] * static_cast<double>(i));
    return out;
}

// Quintic Hermite coefficients on x in [0,1].
Poly hermite(double p0, double v0, double a0, double p1, double v1, double a1) {
    const double d = p1 - p0 - v0 - 0.5 * a0;
    const double e = v1 - v0 - a0;
    const double f = a1 - a0;
    return {p0, v0, 0.5 * a0, 10.0 * d - 4.0 * e + 0.5 * f,
        -15.0 * d + 7.0 * e - f, 6.0 * d - 3.0 * e + 0.5 * f};
}

Poly compose(const Poly &outer, const Poly &inner) {
    Poly result{0.0};
    for (auto i = outer.rbegin(); i != outer.rend(); ++i) {
        result = multiply(result, inner);
        result[0] += *i;
    }
    return result;
}

// Isolate every stationary point by recursively partitioning at the derivative's
// roots. A polynomial is monotone between consecutive roots of its derivative.
std::vector<double> roots(const Poly &p) {
    if (p.size() < 2) return {};
    if (p.size() == 2) {
        if (p[1] == 0.0) return {};
        const double root = -p[0] / p[1];
        return root > 0.0 && root < 1.0 ? std::vector<double>{root} : std::vector<double>{};
    }
    auto cuts = roots(derivative(p));
    cuts.insert(cuts.begin(), 0.0);
    cuts.push_back(1.0);
    std::vector<double> result;
    for (size_t i = 1; i < cuts.size(); ++i) {
        double lo = cuts[i - 1], hi = cuts[i];
        double ylo = eval(p, lo), yhi = eval(p, hi);
        if (std::abs(ylo) < 1e-14 && lo > 0.0) result.push_back(lo);
        if ((ylo < 0.0 && yhi < 0.0) || (ylo > 0.0 && yhi > 0.0) ||
            ylo == 0.0 || yhi == 0.0) continue;
        for (int step = 0; step < 60; ++step) {
            const double mid = 0.5 * (lo + hi);
            if (mid == lo || mid == hi) break;
            if ((eval(p, mid) < 0.0) == (ylo < 0.0)) lo = mid;
            else hi = mid;
        }
        const double root = 0.5 * (lo + hi);
        if (root > 0.0 && root < 1.0) result.push_back(root);
    }
    std::sort(result.begin(), result.end());
    result.erase(std::unique(result.begin(), result.end(), [](double a, double b) {
        return std::abs(a - b) < 1e-12;
    }), result.end());
    return result;
}

struct PathState { double position, first, second; };

Poly path_poly(const mk_path_sample &a, const mk_path_sample &b, uint32_t joint) {
    const double ds = b.s - a.s;
    return hermite(a.position[joint], a.first[joint] * ds,
        a.second[joint] * ds * ds, b.position[joint],
        b.first[joint] * ds, b.second_before[joint] * ds * ds);
}

PathState path_state(const mk_path_sample &a, const mk_path_sample &b,
                     uint32_t joint, double s) {
    const Poly q = path_poly(a, b, joint);
    const double ds = b.s - a.s;
    const double x = std::clamp((s - a.s) / ds, 0.0, 1.0);
    return {eval(q, x), eval(derivative(q), x) / ds,
        eval(derivative(derivative(q)), x) / (ds * ds)};
}

// TOPP-RA quadratic laws need at most degree ten. Higher-order laws use
// degree-five Taylor fits and bounded derivative jets, never high-degree composition.
struct Small {
    double c[11];
    int n;
};

Small small_hermite(const mk_path_sample &a, const mk_path_sample &b, uint32_t joint) {
    const double ds = b.s - a.s;
    const double p0 = a.position[joint], v0 = a.first[joint] * ds, a0 = a.second[joint] * ds * ds;
    const double p1 = b.position[joint], v1 = b.first[joint] * ds, a1 = b.second_before[joint] * ds * ds;
    const double d = p1 - p0 - v0 - 0.5 * a0;
    const double e = v1 - v0 - a0;
    const double f = a1 - a0;
    Small q{};
    q.n = 6;
    q.c[0] = p0; q.c[1] = v0; q.c[2] = 0.5 * a0; q.c[3] = 10.0 * d - 4.0 * e + 0.5 * f;
    q.c[4] = -15.0 * d + 7.0 * e - f; q.c[5] = 6.0 * d - 3.0 * e + 0.5 * f;
    // Exact zero coefficients carry no geometry. Preserve every nonzero term,
    // including tiny process/rounding terms, while avoiding fictitious degree five work.
    while (q.n > 1 && q.c[q.n-1] == 0.0) --q.n;
    return q;
}

// `outer(inner(x))` by Horner's scheme, the same sums as `compose`, keeping the first `keep` coefficients.
template<size_t N>
Small small_compose(const Small &outer, const double (&inner)[N], int keep) {
    int terms=static_cast<int>(N);
    while (terms>1 && inner[terms-1]==0) --terms;
    Small result{};
    result.n = 1;
    if (outer.n <= 2) {
        result.c[0] = outer.c[0];
        if (outer.n == 2) {
            result.n = std::min(terms,keep);
            result.c[0] = outer.c[1]*inner[0]+outer.c[0];
            for (int k=1;k<result.n;++k) result.c[k] = outer.c[1]*inner[k];
        }
        return result;
    }
    for (int k = outer.n - 1; k >= 0; --k) {
        double product[11] = {};
        const int size = std::min(result.n + terms-1, keep);
        for (int i = 0; i < result.n; ++i)
            for (int j = 0; j < terms; ++j)
                if (i + j < size) product[i + j] += result.c[i] * inner[j];
        for (int i = 0; i < size; ++i) result.c[i] = product[i];
        result.n = size;
        result.c[0] += outer.c[k];
        while (result.n>1 && result.c[result.n-1]==0) --result.n;
    }
    return result;
}

// The path's position, first and second derivative at `x` on [0,1] of a span `ds` long.
PathState small_state(const Small &q, double ds, double x) {
    double d1[10], d2[9];
    for (int i = 1; i < q.n; ++i) d1[i - 1] = q.c[i] * static_cast<double>(i);
    for (int i = 1; i < q.n - 1; ++i) d2[i - 1] = d1[i] * static_cast<double>(i);
    auto horner = [x](const double *c, int count) {
        double value = 0.0;
        for (int i = count - 1; i >= 0; --i) value = value * x + c[i];
        return value;
    };
    return {horner(q.c, q.n), horner(d1, q.n - 1) / ds, horner(d2, q.n - 2) / (ds * ds)};
}

// Detect an affine span from its authored jets, before making any Hermite
// coefficients. Equality of endpoint slopes/zero curvature is structural; only
// the endpoint position identity gets a floating-point arithmetic allowance.
bool affine_span(const mk_path_sample& a,const mk_path_sample& b,uint32_t joint,Small& q, double tolerance) {
    if (a.second[joint]!=0 || b.second_before[joint]!=0 || a.first[joint]!=b.first[joint]) return false;
    const double delta=a.first[joint]*(b.s-a.s);
    const long double residual=static_cast<long double>(b.position[joint])-a.position[joint]-delta;
    const double uncertainty=4*std::numeric_limits<double>::epsilon()*
        (std::abs(a.position[joint])+std::abs(b.position[joint])+std::abs(delta));
    if (std::abs(residual)>std::min(uncertainty,tolerance)) return false;
    q={};q.n=2;q.c[0]=a.position[joint];q.c[1]=delta;
    return true;
}

// The span's polynomials, kept between the intervals of one stage and the stages that share a span.
void copy_lowering_claims(const mk_limits* source,mk_limits& target) {
    if(!source)return;
    target.executor_time_resolution_ns=source->executor_time_resolution_ns;
    target.jerk_clock_step_window_ns=source->jerk_clock_step_window_ns;
    std::copy_n(source->acceleration_step_allocation,source->joint_count,target.acceleration_step_allocation);
    for(uint32_t joint=0;joint<target.joint_count;++joint) {
        target.position_claimed[joint]=source->position_claimed[joint];
        target.position_lower[joint]=source->position_lower[joint];
        target.position_upper[joint]=source->position_upper[joint];
    }
}

struct SpanCache {
    // Materialized rows retain their original coefficients in local seconds.
    const std::vector<mk_segment>* materialized = nullptr;
    size_t index = SIZE_MAX;
    Small poly[MK_MAX_JOINTS];
    bool exact[MK_MAX_JOINTS];
    std::unique_ptr<motionkit::Trajectory> certification_candidate;
    std::optional<mk_trajectory_state> initial_state;
    int64_t initial_ns=0,initial_end_ns=0,initial_support_limit_ns=0;
    long double initial_jerk_scale=1;
    std::array<std::array<long double,6>,MK_MAX_JOINTS> initial_correction{};

    void load(const std::vector<mk_path_sample> &path, size_t span, const std::vector<double>& tolerances) {
        index = span;
        const auto &a = path[span], &b = path[span + 1];
        for (uint32_t joint = 0; joint < a.joint_count; ++joint) {
            if(materialized) {
                const auto& source=(*materialized)[span];
                poly[joint]={};poly[joint].n=source.degree+1;
                for(uint32_t k=0;k<=source.degree;++k)
                    poly[joint].c[k]=source.coefficients[joint].value[k];
                while(poly[joint].n>1 && poly[joint].c[poly[joint].n-1]==0)--poly[joint].n;
                exact[joint]=poly[joint].n<=2;
                continue;
            }
            exact[joint]=affine_span(a,b,joint,poly[joint],tolerances[joint]);
            if (!exact[joint]) poly[joint]=small_hermite(a,b,joint);
        }
    }
};

// An authored sample needs its own integer-clock anchor when geometry or the
// feed limit changes. Consecutive spans representing exactly the same affine
// function share a clock region: forcing every redundant sample onto a separate
// nanosecond duration creates unnecessary acceleration corrections on tiny spans.
// All authored samples remain in the path and in lowering/binding lookup tables.
bool timing_anchor_required(const std::vector<mk_path_sample>& samples,
                            const std::vector<double>& caps, std::size_t index) {
    if (index == 0 || index + 1 == samples.size()) return true;
    if (caps[index-1] != caps[index]) return true;
    const double before = samples[index].s - samples[index-1].s;
    const double after = samples[index+1].s - samples[index].s;
    for (uint32_t joint = 0; joint < samples[index].joint_count; ++joint) {
        const Small left = small_hermite(samples[index-1], samples[index], joint);
        const Small right = small_hermite(samples[index], samples[index+1], joint);
        for (int power = 2; power < 6; ++power)
            if (left.c[power] != 0.0 || right.c[power] != 0.0) return true;
        if (left.c[1] / before != right.c[1] / after) return true;
    }
    return false;
}

// Translate and normalize the same distance polynomial onto one lowering interval.
void normalized_distance(const mk_time_stage& stage,int64_t begin,double duration,
        double origin,double scale,double (&out)[6]) {
    const double tau=static_cast<double>(begin-stage.start_ns)*1e-9;
    out[0]=(stage_s(stage,begin)-origin)/scale;
    out[1]=stage_speed(stage,begin)*duration/scale;
    out[2]=0.5*stage_acceleration(stage,begin)*duration*duration/scale;
    out[3]=(stage.jerk+tau*(stage.snap+tau*stage.crackle/2))*std::pow(duration,3)/(6*scale);
    out[4]=(stage.snap+tau*stage.crackle)*std::pow(duration,4)/(24*scale);
    out[5]=stage.crackle*std::pow(duration,5)/(120*scale);
}

// Enclose the actual overlap on the integer clock, rather than compare a
// neighbouring geometric polynomial over the whole candidate. The interval
// Horner signs make uncertain roots widen the bracket, including near rest.
std::pair<int64_t,int64_t> lowering_overlap(const mk_time_stage& stage,
        double begin_s,double end_s,int64_t begin_ns,int64_t end_ns) {
    using V=motionkit::hermite_error_detail::Value;
    const V unit{1e-9L,V::rounding*1e-9L};
    const auto fraction=[](long double denominator) {
        return V{1/denominator,V::rounding/denominator};
    };
    const auto half=V{static_cast<long double>(end_ns-begin_ns)/2,0}*unit;
    const auto middle=V{static_cast<long double>(begin_ns-stage.start_ns),0}*unit+half;
    const V range{middle.center,V::outward(middle.radius+half.magnitude())};
    // Clock admission permits tiny backward endpoint motion when a stop
    // rounds beyond its continuous zero. Only restrict a proof after proving
    // monotonicity on this candidate; an inconclusive interval keeps the old
    // whole-domain proof and cannot exclude a returning geometric crossing.
    auto velocity=V{stage.crackle,0}*fraction(24);
    velocity=velocity*range+V{stage.snap,0}*fraction(6);
    velocity=velocity*range+V{stage.jerk,0}*fraction(2);
    velocity=velocity*range+V{stage.acceleration,0};
    velocity=velocity*range+V{stage.speed,0};
    if(velocity.center<velocity.radius)return {begin_ns,end_ns};
    auto distance=[&](int64_t tick,double boundary) {
        const V seconds=V{static_cast<long double>(tick-stage.start_ns),0}*
            unit;
        V result=V{stage.crackle,0}*fraction(120);
        result=result*seconds+V{stage.snap,0}*fraction(24);
        result=result*seconds+V{stage.jerk,0}*fraction(6);
        result=result*seconds+V{stage.acceleration,0}*fraction(2);
        result=result*seconds+V{stage.speed,0};
        return result*seconds+(V{stage.start_s,0}-V{boundary,0});
    };
    auto low=begin_ns,high=end_ns;
    while(high-low>1) {
        const auto middle=low+(high-low)/2;
        const auto value=distance(middle,begin_s);
        if(value.center < -value.radius)low=middle;else high=middle;
    }
    const auto first=low;
    low=begin_ns;high=end_ns;
    while(high-low>1) {
        const auto middle=low+(high-low)/2;
        const auto value=distance(middle,end_s);
        if(value.center > value.radius)high=middle;else low=middle;
    }
    return {first,high};
}

struct LoweringProfileCounts {
    uint64_t attempts=0,emitted=0,approximated=0,geometry_refinements=0,
        derivative_refinements=0,derivative_checks=0,checks_on_geometry_rejects=0,nanosecond_segments=0;
    uint64_t hermite_checks=0,geometry_refinements_jerk=0,geometry_refinements_acceleration=0,position_refinements=0;
    std::array<uint64_t,MK_MAX_JOINTS> first_unproved_row{};
};
bool append_interval(const std::vector<mk_path_sample> &path, SpanCache &cache,
                     const mk_time_stage &stage, int64_t t0, int64_t t1,
                     const std::vector<double>& tolerances, mk_trajectory_handle trajectory,
                     uint32_t depth, const mk_limits* physical_limits = nullptr,
                     LoweringProfileCounts* statistics = nullptr) {
    if (t1 <= t0) return true;
    if(statistics)++statistics->attempts;
    const double s0 = stage_s(stage, t0), s1 = stage_s(stage, t1);
    auto found = std::upper_bound(path.begin(), path.end(), 0.5 * (s0 + s1),
        [](double value, const mk_path_sample &sample) { return value < sample.s; });
    // A stationary clock tail can sit exactly at the final path point.
    // Use the adjacent polynomial there, as for a rounded geometric crossing.
    const size_t index=static_cast<size_t>(std::clamp<std::ptrdiff_t>(
        found-path.begin()-1,0,static_cast<std::ptrdiff_t>(path.size()-2)));
    if (cache.index != index) cache.load(path, index, tolerances);
    const auto &a = path[index], &b = path[index + 1];
    const double duration = static_cast<double>(t1 - t0) * 1e-9;
    const double v0 = stage_speed(stage, t0), v1 = stage_speed(stage, t1);
    const double ds = cache.materialized ? 1.0 : b.s - a.s;
    double normalized_s[6];
    normalized_distance(stage,t0,duration,a.s,ds,normalized_s);
    double duration_power[6];
    for (int i = 0; i < 6; ++i) duration_power[i] = std::pow(duration, i);

    mk_segment segment{};
    segment.struct_size = sizeof(segment);
    segment.t0_ns = t0;
    segment.duration_ns = t1 - t0;
    segment.degree = 5;
    segment.joint_count = a.joint_count;
    double worst = 0.0;
    bool geometry_failure=false;
    auto record_error=[&](double bound,double tolerance) {
        // Admission compares the original values: a rounded ratio may equal
        // one even when a bound is just above its budget.
        geometry_failure=geometry_failure || !(bound<=tolerance);
        worst=std::max(worst,bound/tolerance);
    };
    bool approximated = false;
    uint32_t proof_joint=UINT32_MAX;
    std::optional<motionkit::CompositionRemainder> remainder;
    std::optional<motionkit::HermiteCompositionError> hermite_error;
    for (uint32_t joint = 0; joint < a.joint_count && !geometry_failure; ++joint) {
        proof_joint=joint;
        const double tolerance=tolerances[joint];
        const Small &authored = cache.poly[joint];
        // The published polynomial owns the initial P/V/A. Transport its
        // small interpolation residual over a fixed, certified support;
        // adaptive subdivision must not squeeze that residual into fewer ticks.
        if(cache.initial_state && t0==cache.initial_ns && !cache.initial_end_ns) {
            // Maximise the residual's support while reserving half the room
            // left after its initial position error for ordinary approximation.
            // Its degree-five Bernstein
            // controls are p, p+vH/5, p+2vH/5+aH^2/20, 0,0,0. The monotone
            // absolute bound below therefore certifies this allocation without
            // depending on the first (possibly tiny) shaping-phase boundary.
            auto initial_residual=[&](uint32_t row) {
                const auto state=small_state(cache.poly[row],ds,normalized_s[0]);
                const auto& owner=*cache.initial_state;
                const double reference[]={state.position,state.first*v0,
                    state.second*v0*v0+state.first*stage_acceleration(stage,t0)},
                    published[]={owner.position[row],owner.velocity[row],owner.acceleration[row]};
                bool differs=false;
                std::array<long double,3> residual{};
                for(int order=0;order<3;++order) {
                    residual[order]=static_cast<long double>(published[order])-reference[order];
                    differs=differs || std::abs(residual[order])>
                        motionkit::endpoint_roundoff(reference[order],published[order]);
                }
                return differs?residual:std::array<long double,3>{};
            };
            long double support=static_cast<long double>(cache.initial_support_limit_ns-cache.initial_ns)*1e-9L;
            for(uint32_t row=0;row<a.joint_count;++row) {
                const auto residual=initial_residual(row);
                const long double p=std::abs(residual[0]),v=std::abs(residual[1]),acc=std::abs(residual[2]),
                    reserve=(tolerances[row]-p)*.5L,b=.4L*v,c=.05L*acc;
                if(reserve<=0) {
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_AFFINE_INITIAL_RESIDUAL row=%u p=%.17Lg v=%.17Lg a=%.17Lg tolerance=%.17g cell_ns=%lld limit_ns=%lld\n",
                        row,p,v,acc,tolerances[row],static_cast<long long>(t1-t0),
                        static_cast<long long>(cache.initial_support_limit_ns-cache.initial_ns));
                    // No support can put an already out-of-budget initial
                    // position inside this certificate. In particular, do not
                    // squeeze its correction into the first clock cell.
                    return false;
                }
                if(c>0)support=std::min(support,2*reserve/(b+std::sqrt(b*b+4*c*reserve)));
                else if(b>0)support=std::min(support,reserve/b);
            }
            cache.initial_end_ns=cache.initial_ns+std::max<int64_t>(1,
                static_cast<int64_t>(std::min<long double>(cache.initial_support_limit_ns-cache.initial_ns,std::floor(support*1e9L))));
            const long double h=static_cast<long double>(cache.initial_end_ns-cache.initial_ns)*1e-9L;
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_AFFINE_INITIAL_SUPPORT ticks=%lld\n",
                static_cast<long long>(cache.initial_end_ns-cache.initial_ns));
            for(uint32_t row=0;row<a.joint_count;++row) {
                const auto residual=initial_residual(row);
                const long double p=residual[0],v=residual[1]*h,acc=residual[2]*h*h;
                cache.initial_correction[row]={p,v,acc/2,-10*p-6*v-1.5L*acc,
                    15*p+8*v+1.5L*acc,-6*p-3*v-.5L*acc};
            }
        }
        if(cache.initial_end_ns>t0 && cache.initial_end_ns<t1)
            return append_interval(path,cache,stage,t0,cache.initial_end_ns,tolerances,trajectory,depth+1,physical_limits,statistics) &&
                append_interval(path,cache,stage,cache.initial_end_ns,t1,tolerances,trajectory,depth+1,physical_limits,statistics);
        const bool owns_start=cache.initial_end_ns && t0<cache.initial_end_ns &&
            std::any_of(cache.initial_correction[joint].begin(),cache.initial_correction[joint].end(),
                [](long double value){return value!=0;});
        std::array<long double,6> local_correction{};
        double correction_bound=0;
        if(owns_start) {
            const long double x=static_cast<long double>(t0-cache.initial_ns)/
                    (cache.initial_end_ns-cache.initial_ns),
                scale=static_cast<long double>(t1-t0)/(cache.initial_end_ns-cache.initial_ns);
            long double scale_power=1;
            for(int m=0;m<6;++m) {
                long double value=0,binomial=1,power=1;
                for(int k=m;k<6;++k) {
                    value+=cache.initial_correction[joint][k]*binomial*power;
                    binomial*=static_cast<long double>(k+1)/(k+1-m);power*=x;
                }
                local_correction[m]=value*scale_power;
                correction_bound+=static_cast<double>(std::abs(local_correction[m]));
                scale_power*=scale;
            }
        }
        if (cache.exact[joint] && !owns_start) {
            const Small fit = small_compose(authored, normalized_s, 6);
            for (int i = 0; i < 6; ++i) segment.coefficients[joint].value[i] = fit.c[i] / duration_power[i];
            continue;
        }
        const bool higher_law=stage.jerk!=0 || stage.snap!=0 || stage.crackle!=0;
        const Small composed = small_compose(authored, normalized_s, higher_law ? 6 : 11);
        if(higher_law && !remainder) remainder.emplace(normalized_s);
        const double bounded_tail=higher_law ? remainder->bound(authored.c,authored.n) : 0;
        double position_tail=bounded_tail, velocity_tail=6*bounded_tail/duration,
            acceleration_tail=30*bounded_tail/(duration*duration);
        for (int i=6;i<composed.n;++i) {
            position_tail+=std::abs(composed.c[i]);
            velocity_tail+=i*std::abs(composed.c[i])/duration;
            acceleration_tail+=i*(i-1)*std::abs(composed.c[i])/(duration*duration);
        }
        // On a sub-tick geometric crossing, subtracting two absolute endpoint
        // positions to refit a quintic can amplify one ULP into a large false
        // acceleration. Use the directly composed polynomial when its omitted
        // tail is below representation roundoff in position AND both derivatives.
        // Use the certificate's arithmetic precision in each derivative's
        // units. A unit-sized floor can silently discard a tiny coordinate's
        // whole velocity/acceleration and create a false non-C2 phase join.
        if (position_tail<=motionkit::endpoint_roundoff(composed.c[0]) &&
                velocity_tail<=motionkit::endpoint_roundoff(composed.c[1]/duration) &&
                acceleration_tail<=motionkit::endpoint_roundoff(2*composed.c[2]/(duration*duration))) {
            for (int i=0;i<6;++i) segment.coefficients[joint].value[i]=
                static_cast<double>(composed.c[i]+local_correction[i])/duration_power[i];
            approximated=approximated || owns_start;
            record_error(position_tail+correction_bound,tolerance);
            continue;
        }
        approximated = true;
        const long double u0=normalized_s[0];
        long double delta_u=0;
        for(int k=1;k<6;++k)delta_u+=normalized_s[k];
        const long double u1=u0+delta_u;
        const auto left = small_state(authored, ds, static_cast<double>(u0));
        const auto right = small_state(authored, ds, static_cast<double>(u1));
        // Compute the endpoint displacement without subtracting absolute
        // positions. A nearly stationary row at a large offset otherwise turns
        // one position ULP into fictitious high-order acceleration coefficients.
        long double at_left=authored.c[authored.n-1],divided=0;
        for(int k=authored.n-2;k>=0;--k) {
            divided=divided*u1+at_left;
            at_left=at_left*u0+authored.c[k];
        }
        // Absolute s endpoints can round equal on a nanosecond ramp from
        // rest. Retain the increment from the local time polynomial even
        // when adding it to u0 also loses precision.
        const long double position=left.position;
        const long double displacement=delta_u*divided;
        const long double lv=left.first*v0*duration,
            la=(left.second*v0*v0+left.first*stage_acceleration(stage,t0))*duration*duration,
            rv=right.first*v1*duration,
            ra=(right.second*v1*v1+right.first*stage_acceleration(stage,t1))*duration*duration;
        const long double d=displacement-lv-la/2,e=rv-lv-la,f=ra-la;
        Poly fit={static_cast<double>(position),static_cast<double>(lv),static_cast<double>(la/2),
            static_cast<double>(10*d-4*e+f/2),static_cast<double>(-15*d+7*e-f),
            static_cast<double>(6*d-3*e+f/2)};
        for(int i=0;i<6;++i)fit[i]=static_cast<double>(fit[i]+local_correction[i]);
        for (size_t i = 0; i < fit.size(); ++i)
            segment.coefficients[joint].value[i] = fit[i] / duration_power[i];
        if(higher_law) {
            double cheap=bounded_tail;
            for(int k=0;k<composed.n;++k)cheap+=std::abs(composed.c[k]-(k<6?fit[k]:0));
            if(cheap<=tolerance) {record_error(cheap,tolerance);continue;}
            if(!hermite_error)hermite_error.emplace(normalized_s,duration);
            if(statistics)++statistics->hermite_checks;
            record_error(hermite_error->bound(authored.c,authored.n,
                segment.coefficients[joint].value,bounded_tail),tolerance);
            continue;
        }
        // The truncated composition and its Taylor remainder are independent of the endpoint fit.
        const Small &full = composed;
        double residual[11] = {};
        double bound = bounded_tail;
        for (int i = 0; i < full.n; ++i) {
            residual[i] = full.c[i] - (i < 6 ? fit[static_cast<size_t>(i)] : 0.0);
            bound += std::abs(residual[i]);
        }
        // On [0,1] a polynomial stays within the sum of its coefficients' magnitudes: when that is within the
        // tolerance there is no need to isolate its extrema (nearly every stage of a fine path).
        if (bound <= tolerance) { record_error(bound,tolerance); continue; }
        // The fit matches the path's position, velocity and acceleration at both ends of the interval, so the residual
        // is x^3 (1 - x)^3 g(x) (at most g / 64) plus rounding: bounded by its quotient, it needs no extrema either
        // unless the quotient is large (a stage that cuts a tight curve in one piece).
        {
            const double divisor[7] = {0.0, 0.0, 0.0, 1.0, -3.0, 3.0, -1.0};
            double rest[11];
            std::copy(residual, residual + 11, rest);
            double quotient_sum = 0.0;
            for (int k = 10; k >= 6; --k) {
                const double q = rest[k] / divisor[6];
                quotient_sum += std::abs(q);
                for (int j = 0; j <= 6; ++j) rest[k - 6 + j] -= q * divisor[j];
            }
            double remainder_sum = 0.0;
            for (int k = 0; k < 6; ++k) remainder_sum += std::abs(rest[k]);
            const double hull = quotient_sum / 64.0 + remainder_sum;
            if (hull <= tolerance) { record_error(hull,tolerance); continue; }
        }
        const Poly extremum(residual, residual + full.n);
        record_error(std::abs(eval(extremum, 0.5)),tolerance);
        for (double root : roots(derivative(extremum)))
            record_error(std::abs(eval(extremum, root)),tolerance);
    }
    // A geometric sample usually falls between integer ticks. Clamping a
    // fitted endpoint to that sample creates a position correction over a tiny
    // interval and an artificial acceleration spike. Instead extrapolate the
    // selected polynomial and certify against every actual span it overlaps.
    auto overlap=std::upper_bound(path.begin(),path.end(),s0,
        [](double value,const mk_path_sample& sample){return value<sample.s;});
    size_t other=overlap==path.begin() ? 0 : static_cast<size_t>(overlap-path.begin()-1);
    for (;other+1<path.size() && path[other].s<s1 && !geometry_failure;++other) {
        if (other==index) continue;
        const double length=cache.materialized ? 1.0 : path[other+1].s-path[other].s;
        double normalized[6];
        normalized_distance(stage,t0,duration,path[other].s,length,normalized);
        const auto [begin,end]=lowering_overlap(stage,path[other].s,path[other+1].s,t0,t1);
        const motionkit::CompositionRemainder overlap_remainder(normalized);
        const motionkit::HermiteCompositionError overlap_error(normalized,duration,
            static_cast<long double>(begin-t0)/(t1-t0),static_cast<long double>(end-begin)/(t1-t0));
        for (uint32_t joint=0;joint<a.joint_count && !geometry_failure;++joint) {
            proof_joint=joint;
            const double tolerance=tolerances[joint];
            Small authored{};
            if(cache.materialized) {
                const auto& source=(*cache.materialized)[other];authored.n=source.degree+1;
                for(uint32_t k=0;k<=source.degree;++k)authored.c[k]=source.coefficients[joint].value[k];
            } else if (!affine_span(path[other],path[other+1],joint,authored,tolerance))
                authored=small_hermite(path[other],path[other+1],joint);
            if(statistics)++statistics->hermite_checks;
            const auto bound=overlap_error.bound(authored.c,authored.n,segment.coefficients[joint].value,
                overlap_remainder.bound(authored.c,authored.n));
            record_error(bound,tolerance);
        }
    }
    bool derivative_failure = false,position_failure=false;
    // A candidate already rejected by the geometry proof must be subdivided
    // regardless of its derivatives. Certify derivatives only for a candidate
    // that can actually be emitted; final trajectory certification is unchanged.
    if (physical_limits && approximated && !geometry_failure) {
        if(statistics) {
            ++statistics->derivative_checks;
            if(geometry_failure)++statistics->checks_on_geometry_rejects;
        }
        // A position-accurate Hermite fit can overshoot a saturated derivative.
        // Refine only these representations, using the same exact continuous
        // validator as the final trajectory, without changing any clock stage.
        auto local = segment; local.t0_ns = 0;
        if(!cache.certification_candidate)
            cache.certification_candidate=std::make_unique<motionkit::Trajectory>(segment.joint_count);
        else cache.certification_candidate->clear();
        if (!cache.certification_candidate->append(local)) {
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE candidate append t0=%lld t1=%lld\n",
                static_cast<long long>(t0),static_cast<long long>(t1));
            return false;
        }
        mk_validation_report report{}; report.struct_size = sizeof(report);
        if (motionkit::validate(*cache.certification_candidate,*physical_limits,report)!=MK_OK) {
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE candidate validation t0=%lld t1=%lld\n",
                static_cast<long long>(t0),static_cast<long long>(t1));
            return false;
        }
        position_failure=report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED;
        derivative_failure = report.checks[MK_CHECK_VELOCITY].status==MK_CHECK_FAILED ||
            report.checks[MK_CHECK_ACCELERATION].status==MK_CHECK_FAILED ||
            report.checks[MK_CHECK_JERK].status==MK_CHECK_FAILED;
        const auto& failed_jerk=report.checks[MK_CHECK_JERK];
        if(failed_jerk.status==MK_CHECK_FAILED && failed_jerk.joint<a.joint_count &&
                cache.initial_state && cache.initial_end_ns>t0 && cache.exact[failed_jerk.joint]) {
            // This row is a directly composed degree-five polynomial, including
            // its fixed-support C2 correction. Subdivision cannot repair a true
            // derivative excess; return its analytic reserve to the planner.
            const auto joint=failed_jerk.joint;
            const auto& c=cache.initial_correction[joint];
            const long double h=(cache.initial_end_ns-cache.initial_ns)*1e-9L;
            const long double b0=6*c[3],b1=b0+12*c[4],b2=b0+24*c[4]+60*c[5];
            const long double correction=std::max({std::abs(b0),std::abs(b1),std::abs(b2)})/(h*h*h);
            const long double limit=physical_limits->max_jerk[joint];
            if(correction>0 && limit>correction)
                cache.initial_jerk_scale=std::min(cache.initial_jerk_scale,1-correction/limit);
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                "PROCESS_AFFINE_INITIAL_JERK_RESERVE joint=%u bound=%.17Lg scale=%.17Lg\n",
                joint,correction,cache.initial_jerk_scale);
            return false;
        }
        if((derivative_failure || position_failure) && (depth>=40 || t1-t0<2) && std::getenv("PROCESS_PATH_PROFILE")) {
            for(auto check:{MK_CHECK_POSITION,MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK}) {
                const auto& item=report.checks[check];
                if(item.status!=MK_CHECK_FAILED || item.joint>=a.joint_count)continue;
                std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE check=%d joint=%u value=%.17g limit=%.17g t0=%lld t1=%lld s0=%.17g s1=%.17g span=%zu exact=%u spanStart=%.17g spanEnd=%.17g stageStart=%lld stageS=%.17g stageV=%.17g stageA=%.17g stageJ=%.17g coefficients=",
                    check,item.joint,item.value,item.limit,static_cast<long long>(t0),static_cast<long long>(t1),
                    s0,s1,index,cache.exact[item.joint]?1u:0u,a.s,b.s,static_cast<long long>(stage.start_ns),
                    stage.start_s,stage.speed,stage.acceleration,stage.jerk);
                for(unsigned k=0;k<6;++k)std::fprintf(stderr,"%.17g,",segment.coefficients[item.joint].value[k]);
                std::fprintf(stderr," pathCoefficients=");
                for(int k=0;k<cache.poly[item.joint].n;++k)std::fprintf(stderr,"%.17g,",cache.poly[item.joint].c[k]);
                std::fprintf(stderr,"\n");
            }
        }
    }
    if (geometry_failure || derivative_failure || position_failure) {
        if(statistics) {
            if(geometry_failure)++statistics->geometry_refinements;
            if(geometry_failure) {
                if(proof_joint<a.joint_count)++statistics->first_unproved_row[proof_joint];
                if(stage.jerk!=0 || stage.snap!=0 || stage.crackle!=0)++statistics->geometry_refinements_jerk;
                else ++statistics->geometry_refinements_acceleration;
            }
            if(derivative_failure)++statistics->derivative_refinements;
            if(position_failure)++statistics->position_refinements;
        }
        if (depth >= 40 || t1 - t0 < 2) {
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                "PROCESS_AFFINE_LOWER_FAILURE geometry_ratio=%.17g derivative=%u t0=%lld t1=%lld\n",
                worst,derivative_failure?1u:0u,static_cast<long long>(t0),static_cast<long long>(t1));
            return false;
        }
        const int64_t middle = t0 + (t1 - t0) / 2;
        return append_interval(path, cache, stage, t0, middle, tolerances, trajectory, depth + 1, physical_limits,statistics) &&
            append_interval(path, cache, stage, middle, t1, tolerances, trajectory, depth + 1, physical_limits,statistics);
    }
    const auto appended=mk_trajectory_append_segment(trajectory,&segment);
    if(statistics && appended==MK_OK) {
        ++statistics->emitted;
        if(approximated)++statistics->approximated;
        if(t1-t0==1)++statistics->nanosecond_segments;
    }
    if(appended!=MK_OK && std::getenv("PROCESS_PATH_PROFILE")) {
        int64_t previous=0;mk_trajectory_duration_ns(trajectory,&previous);
        std::fprintf(stderr,"PROCESS_AFFINE_LOWER_FAILURE append status=%d previousEnd=%lld t0=%lld t1=%lld stageStart=%lld stageDuration=%lld\n",
            appended,static_cast<long long>(previous),static_cast<long long>(t0),static_cast<long long>(t1),
            static_cast<long long>(stage.start_ns),static_cast<long long>(stage.duration_ns));
    }
    return appended==MK_OK;
}

struct PathSpeedCaps {
    std::vector<double> knots;
    std::vector<double> caps;
    std::vector<double> grid, continuous_caps;
};

class VelocityWithCaps final : public toppra::constraint::LinearJointVelocity {
public:
    VelocityWithCaps(const toppra::Vector &lower, const toppra::Vector &upper,
                     std::shared_ptr<const PathSpeedCaps> limits)
        : LinearJointVelocity(lower, upper), limits_(std::move(limits)) {}

protected:
    void computeVelocityLimits(double s) override {
        const auto& knots = limits_->knots;
        const auto& caps = limits_->caps;
        auto next = std::upper_bound(knots.begin(), knots.end(), s);
        size_t span = std::min(caps.size() - 1,
            static_cast<size_t>(std::max<int64_t>(0, next - knots.begin() - 1)));
        double cap = caps[span] > 0.0 ? caps[span] : 1e8;
        if (span > 0 && std::abs(s - knots[span]) < 1e-12 && caps[span - 1] > 0.0)
            cap = std::min(cap, caps[span - 1]);
        if (!limits_->continuous_caps.empty()) {
            const auto node=std::lower_bound(limits_->grid.begin(),limits_->grid.end(),s);
            if (node==limits_->grid.end() || *node!=s) throw std::logic_error("Velocity certificate grid mismatch");
            cap=std::min(cap,limits_->continuous_caps[static_cast<size_t>(node-limits_->grid.begin())]);
        }
        m_lower[m_lower.size() - 1] = -cap;
        m_upper[m_upper.size() - 1] = cap;
    }

private:
    std::shared_ptr<const PathSpeedCaps> limits_;
};

// For a constant-control stage, x(s)=x0+2*u*(s-s0). Joint acceleration
// q''(s)*x(s)+q'(s)*u is a quartic polynomial, linear in (u,x0).
// Bounding every Bernstein control bounds the complete interval, including
// peaks that collocation misses. Final execution validation remains mandatory.
// A window owns its immutable interval table until retirement. A shared solver
// can revisit any pending window without rebuilding its Bernstein proofs. Table
// storage follows the existing pending-window / section sample budget, rather
// than an LRU whose evictions turn backward propagation into repeated work.
struct IntervalAccelerationProofTable {
    toppra::Vector grid;
    toppra::Matrices F;
    toppra::Vectors g;
    toppra::Bounds controls;
};

class IntervalJointAcceleration final : public toppra::LinearConstraint {
    toppra::Vector lower_, upper_, velocity_;
    toppra::Matrices coefficients_;
    std::vector<double> knots_, caps_;
    const bool retain_table_;
    std::unique_ptr<const IntervalAccelerationProofTable> table_;
public:
    IntervalJointAcceleration(const toppra::Vector& lower, const toppra::Vector& upper,
            const toppra::Vector& velocity, const toppra::Matrices& coefficients, const std::vector<double>& knots,
            const std::vector<double>& caps, size_t first, size_t after,
            bool retain_table)
        : LinearConstraint(14*lower.size(), 2, false, true, false), lower_(lower), upper_(upper), velocity_(velocity),
          coefficients_(coefficients.begin()+(first ? first-1 : 0),
              coefficients.begin()+std::min(after+1,coefficients.size())),
          knots_(knots.begin()+(first ? first-1 : 0),
              knots.begin()+std::min(after+2,knots.size())),
          caps_(caps.begin()+(first ? first-1 : 0),
              caps.begin()+std::min(after+1,caps.size())),retain_table_(retain_table) {}
protected:
    void computeParams_impl(const toppra::GeometricPath& path, const toppra::Vector& grid,
            toppra::Vectors& a, toppra::Vectors& b, toppra::Vectors& c,
            toppra::Matrices& F, toppra::Vectors& g, toppra::Bounds& control_limits, toppra::Bounds&) override {
        PathProfilePhase profile("interval_acceleration_constraints");
        (void)path;
        if (table_ && table_->grid.size()==grid.size() && (table_->grid.array()==grid.array()).all()) {
            PathProfilePhase copy("interval_acceleration_table_copy");
            F=table_->F;g=table_->g;control_limits=table_->controls;
            for (Eigen::Index i=0;i<grid.size();++i) {
                a[i]<<1.0,0.0;b[i]<<0.0,1.0;c[i].setZero();
            }
            return;
        }
        PathProfilePhase construction("interval_acceleration_table_build");
        toppra::Matrix derivatives(5,lower_.size());
        for (Eigen::Index i=0;i<grid.size();++i) {
            const double h=i+1<grid.size() ? grid[i+1]-grid[i] : 0.0;
            const auto next=std::upper_bound(knots_.begin(),knots_.end(),grid[i]);
            const size_t span=std::min(coefficients_.size()-1,
                static_cast<size_t>(std::max<ptrdiff_t>(0,next-knots_.begin()-1)));
            const double offset=grid[i]-knots_[span];
            // GeometricPath exposes derivatives only through order two. Use
            // our owned polynomial snapshot for the complete Taylor law.
            for (Eigen::Index joint=0;joint<lower_.size();++joint) for (int order=1;order<=5;++order) {
                double value=0;
                for (int power=5;power>=order;--power) {
                    double factor=1;
                    for (int n=0;n<order;++n) factor*=power-n;
                    value=value*offset+coefficients_[span](5-power,joint)*factor;
                }
                derivatives(order-1,joint)=value;
            }
            a[i]<<1.0,0.0; b[i]<<0.0,1.0; c[i].setZero();
            for (Eigen::Index joint=0;joint<lower_.size();++joint) {
                double prime[5]{},second[5]{},control_u[5]{},control_x[5]{};
                double factor=1.0;
                for (int k=0;k<5;++k) {
                    prime[k]=derivatives(k,joint)*factor;
                    if (k<4) second[k]=derivatives(k+1,joint)*factor;
                    factor*=h/(k+1);
                }
                for (int k=0;k<5;++k) {
                    const double power_u=prime[k]+(k ? 2*h*second[k-1] : 0.0);
                    for (int j=k;j<5;++j) {
                        double ratio=1.0;
                        for (int n=0;n<k;++n) ratio*=static_cast<double>(j-n)/(4-n);
                        control_u[j]+=ratio*power_u;
                        control_x[j]+=ratio*second[k];
                    }
                }
                for (int k=0;k<5;++k) {
                    const Eigen::Index row=14*joint+2*k;
                    F[i](row,0)=control_u[k]; F[i](row,1)=control_x[k];
                    F[i](row+1,0)=-control_u[k]; F[i](row+1,1)=-control_x[k];
                    g[i][row]=upper_[joint]; g[i][row+1]=-lower_[joint];
                }
                // The integer clock can switch control on either side of a
                // geometric curvature join. Enforce its incoming and outgoing
                // accelerations as well as the nominal interval polynomial.
                for (int side=0;side<2;++side) {
                    const double point=side && i+1<grid.size() ? grid[i+1] : grid[i];
                    auto after=std::upper_bound(knots_.begin(),knots_.end(),point);
                    size_t other=std::min(coefficients_.size()-1,
                        static_cast<size_t>(std::max<ptrdiff_t>(0,after-knots_.begin()-1)));
                    if (!side && other>0 && point==knots_[other]) --other;
                    double qprime=0,qsecond=0;
                    const double offset=point-knots_[other];
                    for (int power=5;power>=1;--power)
                        qprime=qprime*offset+power*coefficients_[other](5-power,joint);
                    for (int power=5;power>=2;--power)
                        qsecond=qsecond*offset+power*(power-1)*coefficients_[other](5-power,joint);
                    const Eigen::Index row=14*joint+10+2*side;
                    const double u=qprime+2*(point-grid[i])*qsecond;
                    F[i](row,0)=u; F[i](row,1)=qsecond;
                    F[i](row+1,0)=-u; F[i](row+1,1)=-qsecond;
                    g[i][row]=upper_[joint]; g[i][row+1]=-lower_[joint];
                }
            }
            double cap=caps_[span]>0 ? caps_[span] : 1e8;
            if (span>0 && std::abs(grid[i]-knots_[span])<1e-12 && caps_[span-1]>0)
                cap=std::min(cap,caps_[span-1]);
            // The collocated velocity constraints already bound this node's
            // squared speed. Use that finite domain even without an authored
            // feed cap, rather than the generic 1e16 path-speed ceiling.
            for (Eigen::Index joint=0;joint<velocity_.size();++joint)
                if (derivatives(0,joint)!=0) cap=std::min(cap,std::nextafter(
                    std::nextafter(velocity_[joint]/std::abs(derivatives(0,joint)),std::numeric_limits<double>::infinity()),
                    std::numeric_limits<double>::infinity()));
            const long double xmax=std::nextafter(cap*cap,std::numeric_limits<double>::infinity());
            const long double infinity=std::numeric_limits<long double>::infinity();
            auto upward=[&](long double value){return std::nextafter(value,infinity);};
            long double control_bound=infinity;
            for (Eigen::Index row=0;row<F[i].rows();row+=2) {
                // Repeated Bernstein controls on an affine span contribute the
                // same candidate bound. Keep every LP row and its order, but
                // evaluate that outward-rounded proof only once per run.
                if (row>0 && F[i](row,0)==F[i](row-2,0) && F[i](row,1)==F[i](row-2,1) &&
                        g[i][row]==g[i][row-2] && g[i][row+1]==g[i][row-1]) continue;
                const long double slope=std::abs(F[i](row,0));
                if (slope>0) {
                    const long double term=upward(std::abs(static_cast<long double>(F[i](row,1)))*xmax);
                    const long double numerator=upward(std::max(g[i][row],g[i][row+1])+term);
                    control_bound=std::min(control_bound,upward(numerator/slope));
                }
            }
            // Retain the derived finite domain explicitly after conditioning.
            const double bounded_control=std::nextafter(static_cast<double>(control_bound),
                std::numeric_limits<double>::infinity());
            control_limits[i]<<-bounded_control,bounded_control;
            control_bound=bounded_control;
            // At a tangent, a nonzero trigonometric remnant can turn the
            // backward pass's rounding into an arbitrary control bound. Never
            // drop it: replace its contribution by its proved worst case over
            // the finite control domain, tightening both inequalities. Only do
            // this when that contribution fits the arithmetic reserve.
            double previous_slope=0;
            long double contribution=0;
            for (Eigen::Index row=0;row<F[i].rows();row+=2) {
                const double slope=std::abs(F[i](row,0));
                if (slope==0.0) continue;
                // The domain is fixed for this node. Reusing the exact same
                // rounded product leaves each inequality's tightening intact.
                if (slope!=previous_slope) {
                    contribution=upward(static_cast<long double>(slope)*control_bound);
                    previous_slope=slope;
                }
                // Tightening may consume only roundoff of the physical
                // acceleration budget, never a large cancellation against Ax.
                // In particular the feasible stationary state must survive.
                const long double scale=std::max(g[i][row],g[i][row+1]);
                if (std::isfinite(contribution) && contribution>0 && contribution<=
                        512*std::numeric_limits<double>::epsilon()*scale) {
                    F[i](row,0)=F[i](row+1,0)=0;
                    for (int side=0;side<2;++side) g[i][row+side]=std::nextafter(
                        static_cast<double>(static_cast<long double>(g[i][row+side])-contribution),
                        -std::numeric_limits<double>::infinity());
                }
            }
        }
        if (retain_table_) {
            PathProfilePhase retain("interval_acceleration_table_retain");
            table_=std::make_unique<const IntervalAccelerationProofTable>(
                IntervalAccelerationProofTable{grid,F,g,control_limits});
        }
    }
};

// TOPP-RA's stages in a span of the path: enough that the profile and the acceleration peaks between its grid points
// are resolved, never more than `MAX_STAGES_PER_SPAN` (the grid every span used to have, which the 0.8 interpolation
// margin is calibrated with).
//
// Two things need stages. The speed profile: a stage assumes one path acceleration, so it should change the speed by
// no more than `PROFILE_STEP` of itself, `a ds <= PROFILE_STEP v^2`, with `a` the path acceleration the joints allow
// and `v` the fastest the span can be taken (a joint's velocity limit, the centripetal bound of its curvature, the
// span's cap). And the collocation: the acceleration constraint is imposed at the grid points, and between them the
// velocity-normalized joint-space direction turns. `MAX_STAGE_TURN` targets the mean turn per stage; uniform s spacing
// does not bound each stage's turn when that direction changes nonuniformly. For uniform turning the missed peak is
// about turn^2 / 8 (4.5 % at 0.6 rad); continuous validation, not this estimate, enforces the limits. A straight span of a few micrometres needs two stages, a
// quarter circle of fifty micrometres' radius four.
//
// Measured on a 135 degree arc of 50 micrometres (tests/path.cpp), the acceleration the lowered law reaches over what
// TOPP-RA planned (0.8 of the limit) is about 2.4 `PROFILE_STEP`: 2.3 % with the old 32 stages a span, 12 % at 0.05
// (the value here, 0.9 of the limit), 24 % at 0.1 and, at 0.2, the whole of the margin. The planned time of the printing
// loads is unchanged at 0.05 (the 8 mm gear 2356.9 s, the cube 870.3 s, the gate 1047.2 s) and 0.015 % longer at 0.1.
constexpr size_t MAX_STAGES_PER_SPAN = 32;
constexpr size_t MIN_STAGES_PER_SPAN = 2;
constexpr double PROFILE_STEP = 0.05;
constexpr double MAX_STAGE_TURN = 0.6;

// A straight span (every joint affine in s: a line of a Cartesian machine, however long) has the same limits
// everywhere, so its speed profile changes only in the stretch next to each end where it speeds up to its fastest or
// slows from it, `Z = v^2 / 2a` long (`v` the fastest it can go, `a` the path acceleration the joints allow): beyond
// that it cruises, and one stage covers the middle. Grid size stays independent of a long line's length.
//
// For fixed boundary speeds, the exact squared-speed envelope is min(v0^2+2As,
// v1^2+2A(L-s), V^2). The discrete optimum interpolates that envelope at nodes.
// Only intervals containing a switch lose time. With spacing h, their combined
// integral squared-speed deficit is <= A*h^2 (one triangular switch, or two
// ramp/cruise switches). The derivative of x^(-1/2) bounds the time loss by
// A*h^2/(2*x_min^(3/2)). Use N stages per end zone, or 2N uniformly when L<=2Z.
// In either case, normalizing by the exact time gives a relative loss bounded by
// 1/(8*N^2*(1-1/N)^(3/2)) <= 1/(8*(N-1)^2), N>=2. On short spans, peak^2>=A*L;
// on long spans, T>=V/A and every switch lies in an end zone. In switch intervals
// x_min >= peak^2*(1-1/N). This bounds discretization, not later polynomial lowering;
// the latter retains its independent validation. Two-stage short asymmetric
// triangles can lose over 4%, even though symmetric rest-to-rest triangles are exact.
// Make the existing straight-line regression's 0.4% accuracy target explicit.
constexpr double STRAIGHT_GRID_TIME_ERROR = 0.004;
constexpr size_t straight_zone_stages() {
    size_t count = 2;
    while (8.0 * static_cast<double>((count - 1) * (count - 1)) * STRAIGHT_GRID_TIME_ERROR < 1.0) ++count;
    return count;
}
constexpr size_t STRAIGHT_ZONE_STAGES = straight_zone_stages();

// Keep each solver's constraint tables bounded. Window boundaries propagate complete squared-speed
// controllable intervals backwards and the actually reachable squared speed forwards.
constexpr size_t WINDOW_NODES = 8192;
constexpr double MAX_PATH_SQUARED_SPEED = 1e16;
constexpr double MOVING_BOUNDARY_MARGIN = 0.98;

// Stage positions within a span, chosen from its local velocity, curvature and acceleration bounds.
struct SpanGrid {
    std::vector<double> nodes; // the fractions of the span at which its stages start, the first being zero
};

// An affine straight segment has identical tangent at both ends, zero
// curvature, and joint displacement equal to rate * ds. At large scales (motor
// radians, or a coordinate origin away from zero), two six-coordinate affine
// evaluations can differ from rate * ds by roundoff (up to 16 rounding steps
// each). Test that residual in the joint's own scale before Hermite
// coefficients amplify cancellation. This selects a timing grid only: the
// represented curve and its constraints are unchanged, and final trajectory
// validation still uses their values.
bool affine_span_joint(const mk_path_sample &a, const mk_path_sample &b, uint32_t joint) {
    if (a.second[joint] != 0.0 || b.second_before[joint] != 0.0 || a.first[joint] != b.first[joint]) return false;
    const double step = a.first[joint] * (b.s - a.s);
    const double epsilon = std::numeric_limits<double>::epsilon();
    const double gamma = 32.0 * epsilon / (1.0 - 32.0 * epsilon);
    const double error = gamma * (std::abs(a.position[joint]) + std::abs(b.position[joint]) + std::abs(step));
    return std::abs((b.position[joint] - a.position[joint]) - step) <= error;
}

SpanGrid nodes_for_span(const std::vector<mk_path_sample> &samples, size_t span,
                                   const double *velocity, const double *acceleration, uint32_t joints,
                                   double cap, double margin, const double *lowering_tolerances, bool reference) {
    const double length = samples[span + 1].s - samples[span].s;
    double fastest = cap > 0.0 ? cap : std::numeric_limits<double>::infinity();
    double accelerating = std::numeric_limits<double>::infinity();
    double turn = 0.0;
    std::vector<double> before(joints, 0.0), after(joints, 0.0);
    bool moving = false, straight = true;
    for (int point = 0; point <= 4; ++point) {
        const double s = samples[span].s + length * point / 4.0;
        double load = 0.0;
        for (uint32_t j = 0; j < joints; ++j) {
            const auto q = path_state(samples[span], samples[span + 1], j, s);
            after[j] = q.first / velocity[j];
            load = std::max(load, std::abs(after[j]));
            if (q.first != 0.0) accelerating = std::min(accelerating, acceleration[j] / std::abs(q.first));
            if (q.second != 0.0)
                fastest = std::min(fastest, std::sqrt(margin * acceleration[j] / std::abs(q.second)));
        }
        if (load > 0.0) {
            moving = true;
            fastest = std::min(fastest, 1.0 / load);
            if (point > 0) {
                double dot = 0.0, a = 0.0, b = 0.0;
                for (uint32_t j = 0; j < joints; ++j) {
                    dot += before[j] * after[j]; a += before[j] * before[j]; b += after[j] * after[j];
                }
                if (a > 0.0 && b > 0.0) turn += std::acos(std::clamp(dot / std::sqrt(a * b), -1.0, 1.0));
            }
        }
        before = after;
    }
    for (uint32_t j = 0; j < joints && straight; ++j) {
        const Small q = small_hermite(samples[span], samples[span + 1], j);
        // A pinned measured start can differ minutely from the affine map,
        // even on a stationary joint at zero. The sum bounds the nonlinear
        // polynomial on [0,1]. Curvature below the requested lowering
        // resolution need not choose a coarse grid: its original polynomial
        // remains in the constraints, lowering and final validation.
        double nonlinear_part = 0.0;
        for (int k = 2; k < q.n; ++k) nonlinear_part += std::abs(q.c[k]);
        const double tolerance = lowering_tolerances ? lowering_tolerances[j] : 1e-12;
        straight = affine_span_joint(samples[span], samples[span + 1], j) || nonlinear_part <= tolerance;
    }
    SpanGrid grid;
    auto uniform = [&grid](size_t count) {
        grid.nodes.resize(count);
        for (size_t step = 0; step < count; ++step) grid.nodes[step] = static_cast<double>(step) / static_cast<double>(count);
        return grid;
    };
    if (reference) return uniform(MAX_STAGES_PER_SPAN);
    if (!moving) return uniform(MIN_STAGES_PER_SPAN);
    if (straight && std::isfinite(accelerating) && std::isfinite(fastest) && fastest > 0.0) {
        // At constant path acceleration A, reaching any speed <= V from any
        // nonnegative entry speed takes at most V^2/(2A) distance; braking is
        // symmetric. `margin` includes the exact moving-boundary acceleration
        // reserve used by the solver, so no empirical reach multiplier is needed.
        const double exact = fastest * fastest / (2.0 * margin * accelerating);
        const double step = exact / static_cast<double>(STRAIGHT_ZONE_STAGES);
        const size_t zone_stages = STRAIGHT_ZONE_STAGES;
        const double zone = step * static_cast<double>(zone_stages);
        if (length <= 2.0 * zone)
            return uniform(2 * zone_stages);
        for (size_t k = 0; k <= zone_stages; ++k) grid.nodes.push_back(step * static_cast<double>(k) / length);
        for (size_t k = 0; k < zone_stages; ++k) grid.nodes.push_back((length - zone + step * static_cast<double>(k)) / length);
        return grid;
    }
    const double profile = accelerating * length / (PROFILE_STEP * fastest * fastest);
    const double stages = std::max(profile, turn / MAX_STAGE_TURN);
    if (!std::isfinite(stages)) return uniform(MAX_STAGES_PER_SPAN);
    return uniform(static_cast<size_t>(std::clamp(std::ceil(stages),
        static_cast<double>(MIN_STAGES_PER_SPAN), static_cast<double>(MAX_STAGES_PER_SPAN))));
}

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

motionkit::PathTimeShaper path_shaper(const double* delays,const double* weights,uint32_t count,double origin) {
    if(!delays || !weights || count==0 || count>MK_MAX_SHAPER_IMPULSES)
        throw std::invalid_argument("Path shaper needs a bounded impulse sequence");
    std::vector<motionkit::PathTimeImpulse> impulses;
    for(uint32_t i=0;i<count;++i) {
        if(!std::isfinite(delays[i]) || delays[i]<0)throw std::invalid_argument("Invalid path shaper delay");
        const auto ticks=std::round(static_cast<long double>(delays[i])*1e9L);
        if(!std::isfinite(ticks) || ticks<0 || ticks>INT64_MAX)
            throw std::invalid_argument("Path shaper delay exceeds the clock");
        impulses.push_back({static_cast<int64_t>(ticks),weights[i]});
    }
    return motionkit::PathTimeShaper(std::move(impulses),origin);
}

// Shared Ruckig-on-s generation and scalar certificate. Geometry lowering stays
// with the caller, so shaped stops convolve raw phases before lowering once.
mk_result make_scalar_speed_transition(const mk_state_to_state_request& request,
    std::vector<mk_time_stage>& transition,const motionkit::SCurveLimits* admission=nullptr) {
    NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy> scalar;
    int32_t ruckig_result=0;
    auto status=mk_generate_state_to_state(&request,&scalar.value,&ruckig_result);
    if(status!=MK_OK)return status;
    // Positive a necessarily adds a^2/(2J) speed before a reaches zero.
    // This is physics, not a Ruckig defect. A certified viable source and
    // its retained jerk envelope prevent overspeed under an unchanged cap.
    // Keep the scalar certificate for lowered/position-dependent caps;
    // refuse rather than clip speed or patch the velocity-mode solver.
    mk_limits scalar_limits{};scalar_limits.struct_size=sizeof(scalar_limits);
    scalar_limits.joint_count=1;scalar_limits.derivative_claimed[0]=7;
    scalar_limits.max_velocity[0]=admission?admission->velocity:request.max_velocity[0];
    scalar_limits.max_acceleration[0]=admission?admission->acceleration:request.max_acceleration[0];
    scalar_limits.max_jerk[0]=admission?admission->jerk:request.max_jerk[0];
    mk_validation_report scalar_report{};scalar_report.struct_size=sizeof(scalar_report);
    status=mk_validate(scalar.value,&scalar_limits,&scalar_report);
    if(status!=MK_OK)return status;
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        if(scalar_report.checks[check].status!=MK_CHECK_PASSED)return MK_ERROR_LIMIT;
    uint32_t count=0;status=mk_trajectory_segment_count(scalar.value,&count);
    if(status!=MK_OK)return status;
    transition.reserve(count);
    for(uint32_t index=0;index<count;++index) {
        mk_segment segment{};segment.struct_size=sizeof(segment);
        status=mk_trajectory_get_segment(scalar.value,index,&segment);
        if(status!=MK_OK)return status;
        if(segment.degree>3)return MK_ERROR_GENERATION;
        const auto& q=segment.coefficients[0].value;
        mk_time_stage stage{};stage.struct_size=sizeof(stage);
        stage.start_ns=segment.t0_ns;stage.duration_ns=segment.duration_ns;
        stage.start_s=q[0];stage.speed=q[1];stage.acceleration=2*q[2];stage.jerk=6*q[3];
        transition.push_back(stage);
    }
    if(transition.empty() || !valid_law(transition.data(),transition.size()))return MK_ERROR_GENERATION;
    return MK_OK;
}

// Keep the source's full negative braking jerk (and therefore its positive-a
// speed-hump bound), while allowing a gentler positive release through curves.
// Ruckig solves both parts; their intermediate state follows the asymmetric
// two-ramp velocity balance. The caller still proves the complete joint path.
mk_result make_split_scalar_stop(const mk_state_to_state_request& source,double release_ratio,
        std::vector<mk_time_stage>& stages) {
    if(!(release_ratio>0 && release_ratio<1) || source.current_velocity[0]<=0)return MK_ERROR_LIMIT;
    const long double down=source.max_jerk[0],up=down*release_ratio,
        v=source.current_velocity[0],a=source.current_acceleration[0];
    const auto peak=std::min(static_cast<long double>(source.max_acceleration[0]),
        std::sqrt((2*v+a*a/down)/(1/down+1/up)));
    if(!std::isfinite(peak) || peak < -a)return MK_ERROR_LIMIT;
    auto first=source;
    first.target_velocity[0]=static_cast<double>(peak*peak/(2*up));
    first.target_acceleration[0]=-static_cast<double>(peak);
    auto status=make_scalar_speed_transition(first,stages);
    if(status!=MK_OK)return status;
    const auto& last=stages.back();const int64_t boundary=last.start_ns+last.duration_ns;
    auto second=source;
    second.current_position[0]=end_s(last);
    second.current_velocity[0]=stage_speed(last,boundary);
    second.current_acceleration[0]=stage_acceleration(last,boundary);
    if(second.current_velocity[0]<=0)return MK_ERROR_LIMIT;
    // Own the actual clock-rounded intermediate state, not its ideal target.
    const double viable=second.current_acceleration[0]<0 ?
        second.current_acceleration[0]*second.current_acceleration[0]/(2*second.current_velocity[0]):0;
    if(!(viable>0) || viable>source.max_jerk[0])return MK_ERROR_LIMIT;
    // This release is one ramp to rest from the owned clock state. Retaining
    // the nominal jerk when it is slightly larger introduces a sub-tick
    // negative-jerk phase; collapsing that phase leaves a velocity residual.
    second.max_jerk[0]=viable;
    const motionkit::SCurveLimits admission{source.max_velocity[0],source.max_acceleration[0],source.max_jerk[0]};
    std::vector<mk_time_stage> release;
    status=make_scalar_speed_transition(second,release,&admission);
    if(status!=MK_OK)return status;
    for(auto stage:release) {
        if(stage.start_ns>INT64_MAX-boundary || stage.duration_ns>INT64_MAX-boundary-stage.start_ns)
            return MK_ERROR_LIMIT;
        stage.start_ns+=boundary;stages.push_back(stage);
    }
    return valid_law(stages.data(),stages.size())?MK_OK:MK_ERROR_GENERATION;
}

template<class Read> mk_result read_path_source(mk_time_law_handle handle,Read read) {
    std::shared_ptr<const PathSourceContext> source;
    {
        std::lock_guard lock(mutex);
        const auto found=laws.find(handle.id);
        if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
        source=found->second->source;
    }
    if(!source)return MK_ERROR_UNSUPPORTED;
    return read(*source);
}

} // namespace

extern "C" {

mk_result MK_CALL mk_path_create(const mk_path_sample *samples, uint32_t sample_count,
                                  mk_path_handle *out_path) {
    if (!out_path || !valid_path(samples, sample_count)) return MK_ERROR_INVALID_ARGUMENT;
    out_path->id = 0;
    try {
        std::lock_guard lock(mutex);
        while (!next_path || paths.count(next_path)) ++next_path;
        const uint32_t id = next_path++;
        paths.emplace(id, std::make_shared<const std::vector<mk_path_sample>>(samples, samples + sample_count));
        out_path->id = id;
        return MK_OK;
    } catch (const std::bad_alloc &) { return MK_ERROR_OUT_OF_MEMORY; }
}

mk_result MK_CALL mk_path_retain(mk_path_handle source,mk_path_handle* out_retained) {
    if(!out_retained)return MK_ERROR_INVALID_ARGUMENT;
    out_retained->id=0;
    try {
        std::lock_guard lock(mutex);
        const auto found=paths.find(source.id);
        if(found==paths.end())return MK_ERROR_INVALID_HANDLE;
        if(paths.size()>=UINT32_MAX-1)return MK_ERROR_OUT_OF_MEMORY;
        auto value=found->second;
        while(!next_path || paths.count(next_path))++next_path;
        const auto id=next_path++;
        paths.emplace(id,std::move(value));out_retained->id=id;return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
}

void MK_CALL mk_path_destroy(mk_path_handle path) {
    std::lock_guard lock(mutex);
    paths.erase(path.id);
}

mk_result MK_CALL mk_time_law_create(const mk_time_stage *stages, uint32_t stage_count,
                                      mk_time_law_handle *out_law) {
    if (!out_law || !valid_law(stages, stage_count)) return MK_ERROR_INVALID_ARGUMENT;
    out_law->id = 0;
    try {
        std::lock_guard lock(mutex);
        while (!next_law || laws.count(next_law)) ++next_law;
        const uint32_t id = next_law++;
        laws.emplace(id, std::make_shared<Law>(Law{std::vector<mk_time_stage>(stages, stages + stage_count), {}}));
        out_law->id = id;
        return MK_OK;
    } catch (const std::bad_alloc &) { return MK_ERROR_OUT_OF_MEMORY; }
}

mk_result MK_CALL mk_time_law_retain(mk_time_law_handle source,mk_time_law_handle* out_retained) {
    if(!out_retained)return MK_ERROR_INVALID_ARGUMENT;
    out_retained->id=0;
    try {
        std::lock_guard lock(mutex);
        const auto found=laws.find(source.id);
        if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
        if(laws.size()>=UINT32_MAX-1)return MK_ERROR_OUT_OF_MEMORY;
        auto value=found->second;
        while(!next_law || laws.count(next_law))++next_law;
        const auto id=next_law++;
        laws.emplace(id,std::move(value));out_retained->id=id;return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
}

void MK_CALL mk_time_law_destroy(mk_time_law_handle law) {
    std::lock_guard lock(mutex);
    laws.erase(law.id);
}

mk_result MK_CALL mk_time_law_copy_trajectory(mk_time_law_handle law,mk_trajectory_handle* out_trajectory) {
    if(!out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id=0;
    try {
        std::shared_ptr<const Law> source;
        {
            std::lock_guard lock(mutex);
            const auto found=laws.find(law.id);
            if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
            source=found->second;
        }
        NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy> result;
        auto status=mk_trajectory_create(1,&result.value);
        if(status!=MK_OK)return status;
        for(const auto& stage:source->stages) {
            mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=1;
            segment.degree=5;segment.t0_ns=stage.start_ns;segment.duration_ns=stage.duration_ns;
            auto& c=segment.coefficients[0].value;
            c[0]=stage.start_s;c[1]=stage.speed;c[2]=stage.acceleration/2;
            c[3]=stage.jerk/6;c[4]=stage.snap/24;c[5]=stage.crackle/120;
            status=mk_trajectory_append_segment(result.value,&segment);
            if(status!=MK_OK)return status;
        }
        *out_trajectory=result.value;result.value.id=0;
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
    catch(...) {return MK_ERROR_INVALID_ARGUMENT;}
}

mk_result MK_CALL mk_time_law_retain_geometry(mk_time_law_handle law,mk_path_handle* out_path) {
    if(!out_path)return MK_ERROR_INVALID_ARGUMENT;out_path->id=0;
    try {
        std::lock_guard lock(mutex);
        const auto found=laws.find(law.id);
        if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
        const auto& source=found->second->source;
        if(!source)return MK_ERROR_UNSUPPORTED;
        if(paths.size()>=UINT32_MAX-1)return MK_ERROR_OUT_OF_MEMORY;
        while(!next_path || paths.count(next_path))++next_path;
        const auto id=next_path++;
        paths.emplace(id,source->envelope->geometry);out_path->id=id;return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
}

mk_result MK_CALL mk_time_law_source_info(mk_time_law_handle law,mk_path_source_info* out) {
    if(!out || out->struct_size<sizeof(*out))return MK_ERROR_INVALID_ARGUMENT;
    return read_path_source(law,[&](const PathSourceContext& source) {
        mk_path_source_info info{};info.struct_size=sizeof(info);
        info.output_epoch_ns=source.output_epoch;
        info.raw_begin_ns=source.raw.front().start_ns;
        info.raw_end_ns=source.raw.back().start_ns+source.raw.back().duration_ns;
        info.raw_stage_count=source.raw.size();info.block_count=source.envelope->generating.size();
        info.impulse_count=source.shaper?source.shaper->impulses().size():0;
        *out=info;return MK_OK;
    });
}
mk_result MK_CALL mk_time_law_source_stage(mk_time_law_handle law,uint32_t index,mk_time_stage* out) {
    if(!out || out->struct_size<sizeof(*out))return MK_ERROR_INVALID_ARGUMENT;
    return read_path_source(law,[&](const PathSourceContext& source) {
        if(index>=source.raw.size())return MK_ERROR_INVALID_ARGUMENT;
        *out=source.raw[index];return MK_OK;
    });
}
mk_result MK_CALL mk_time_law_source_block(mk_time_law_handle law,uint32_t index,mk_path_source_block* out) {
    if(!out || out->struct_size<sizeof(*out))return MK_ERROR_INVALID_ARGUMENT;
    return read_path_source(law,[&](const PathSourceContext& source) {
        const auto& envelope=*source.envelope;
        if(index>=envelope.generating.size())return MK_ERROR_INVALID_ARGUMENT;
        const auto& interval=envelope.generating[index];
        auto right=std::upper_bound(envelope.boundaries.begin(),envelope.boundaries.end(),
            (interval.begin+interval.end)/2);
        const auto block_index=std::min(envelope.blocks.size()-1,
            static_cast<size_t>(std::max<ptrdiff_t>(0,right-envelope.boundaries.begin()-1)));
        const auto& block=envelope.blocks[block_index];
        const auto& controls=source.replacement_controls?*source.replacement_controls:interval.controls;
        mk_path_source_block result{};result.struct_size=sizeof(result);
        result.begin_s=interval.begin;result.end_s=interval.end;
        result.max_velocity=block.limits.velocity;result.max_acceleration=block.limits.acceleration;
        result.max_jerk=block.limits.jerk;result.generating_velocity=controls.velocity;
        result.generating_acceleration=controls.acceleration;result.generating_jerk=controls.jerk;
        *out=result;return MK_OK;
    });
}
mk_result MK_CALL mk_time_law_source_impulse(mk_time_law_handle law,uint32_t index,mk_path_source_impulse* out) {
    if(!out || out->struct_size<sizeof(*out))return MK_ERROR_INVALID_ARGUMENT;
    return read_path_source(law,[&](const PathSourceContext& source) {
        if(!source.shaper || index>=source.shaper->impulses().size())return MK_ERROR_INVALID_ARGUMENT;
        const auto& impulse=source.shaper->impulses()[index];
        mk_path_source_impulse result{};result.struct_size=sizeof(result);
        result.delay_ns=impulse.delay_ns;result.amplitude=impulse.amplitude;
        *out=result;return MK_OK;
    });
}

mk_result MK_CALL mk_shape_time_law(mk_time_law_handle law,const double* delays_seconds,
        const double* amplitudes,uint32_t impulse_count,uint32_t max_stage_count,
        mk_time_law_handle* out_law) {
    if(!out_law)return MK_ERROR_INVALID_ARGUMENT;
    out_law->id=0;
    if(!delays_seconds || !amplitudes || impulse_count==0 ||
            impulse_count>MK_MAX_SHAPER_IMPULSES || max_stage_count==0)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::vector<mk_time_stage> source;
        {
            std::lock_guard lock(mutex);
            const auto found=laws.find(law.id);
            if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
            source=found->second->stages;
        }
        const auto shaper=path_shaper(delays_seconds,amplitudes,impulse_count,source.front().start_s);
        const auto end=source.back().start_ns+source.back().duration_ns;
        if(end>INT64_MAX-shaper.tailNs())return MK_ERROR_INVALID_ARGUMENT;
        const auto shaped=shaper.filter(source,0,end+shaper.tailNs(),true,max_stage_count);
        return mk_time_law_create(shaped.data(),static_cast<uint32_t>(shaped.size()),out_law);
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::invalid_argument&) {return MK_ERROR_INVALID_ARGUMENT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}

mk_result MK_CALL mk_path_distance_to_time(mk_time_law_handle law, double s,
                                            double *out_seconds) {
    if (!out_seconds) return MK_ERROR_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    const auto found = laws.find(law.id);
    if (found == laws.end()) return MK_ERROR_INVALID_HANDLE;
    return inverse_time(found->second->stages, s, *out_seconds) ? MK_OK : MK_ERROR_INVALID_ARGUMENT;
}

mk_result MK_CALL mk_path_times_to_distances(mk_time_law_handle law, const double *seconds,
                                              uint32_t count, double *out_distances) {
    if ((count && (!seconds || !out_distances))) return MK_ERROR_INVALID_ARGUMENT;
    for (uint32_t i = 0; i < count; ++i)
        if (!std::isfinite(seconds[i])) return MK_ERROR_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    const auto found = laws.find(law.id);
    if (found == laws.end()) return MK_ERROR_INVALID_HANDLE;
    for (uint32_t i = 0; i < count; ++i)
        out_distances[i] = distance_at(found->second->stages, seconds[i]);
    return MK_OK;
}

namespace {


mk_result lower_path_samples(const std::vector<mk_path_sample>& samples,
        const std::vector<mk_time_stage>& stages, const std::vector<double>& tolerances,
        mk_trajectory_handle* out_trajectory, bool subrange = false, const mk_limits* physical_limits = nullptr,
        const mk_trajectory_state* initial_state=nullptr,int64_t initial_support_ns=0,
        long double* initial_jerk_scale=nullptr,const std::vector<mk_segment>* materialized=nullptr) {
    if(initial_jerk_scale)*initial_jerk_scale=1;
    if (initial_support_ns<0)return MK_ERROR_INVALID_ARGUMENT;
    if (!out_trajectory || tolerances.size()!=samples.front().joint_count ||
            std::any_of(tolerances.begin(),tolerances.end(),[](double v){return !std::isfinite(v) || v<=0;}))
        return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    LoweringProfileCounts statistics;
    const auto* profileValue=std::getenv("PROCESS_PATH_PROFILE");
    const bool profile=profileValue && std::strcmp(profileValue,"1")==0;
    try {
        if (subrange ? (stages.front().start_s < samples.front().s-1e-10 ||
                end_s(stages.back()) > samples.back().s+1e-8) :
                (std::abs(samples.front().s - stages.front().start_s) > 1e-10 ||
                 std::abs(samples.back().s - end_s(stages.back())) > 1e-8))
            return MK_ERROR_INVALID_ARGUMENT;
        NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> owner;
        auto& trajectory = owner.value;
        auto cache = std::make_unique<SpanCache>();
        cache->materialized=materialized;
        if(initial_state) {
            if(initial_state->joint_count!=samples.front().joint_count)return MK_ERROR_INVALID_ARGUMENT;
            cache->initial_state=*initial_state;cache->initial_ns=stages.front().start_ns;
            cache->initial_support_limit_ns=stages.back().start_ns+stages.back().duration_ns;
            if(initial_support_ns>0)cache->initial_support_limit_ns=std::min(cache->initial_support_limit_ns,
                cache->initial_ns+std::min(initial_support_ns,INT64_MAX-cache->initial_ns));
        }
        auto result = mk_trajectory_create(samples.front().joint_count, &trajectory);
        if (result != MK_OK) return result;
        for (const auto &stage : stages) {
            std::vector<int64_t> knots{stage.start_ns,
                stage.start_ns + stage.duration_ns};
            const double stage_end = end_s(stage);
            for (auto at = std::upper_bound(samples.begin(), samples.end(), stage.start_s,
                     [](double value, const mk_path_sample &sample) { return value < sample.s; });
                 at != samples.end() && at->s < stage_end; ++at) {
                const auto &sample = *at;
                const size_t index=static_cast<size_t>(at-samples.begin());
                bool affine_join=!materialized && index>0 && index+1<samples.size();
                for(uint32_t joint=0;affine_join && joint<sample.joint_count;++joint) {
                    Small left{},right{};
                    affine_join=affine_span(samples[index-1],sample,joint,left,tolerances[joint]) &&
                        affine_span(sample,samples[index+1],joint,right,tolerances[joint]) &&
                        samples[index-1].first[joint]==sample.first[joint];
                }
                // Redundant affine samples do not change the geometry. The
                // existing overlap bound still checks every original span;
                // drift beyond tolerance forces adaptive subdivision there.
                if(affine_join) continue;
                const double tau=inverse_stage_time(stage,sample.s);
                const auto offset=std::clamp<int64_t>(std::llround(tau*1e9),0,stage.duration_ns);
                knots.push_back(stage.start_ns+offset);
            }
            if(cache->initial_end_ns>stage.start_ns &&
                    cache->initial_end_ns<stage.start_ns+stage.duration_ns)knots.push_back(cache->initial_end_ns);
            std::sort(knots.begin(), knots.end());
            knots.erase(std::unique(knots.begin(), knots.end()), knots.end());
            for (size_t i = 1; i < knots.size(); ++i) {
                if (!append_interval(samples, *cache, stage, knots[i - 1], knots[i],
                    tolerances, trajectory, 0, physical_limits,profile?&statistics:nullptr)) {
                    if(initial_jerk_scale)*initial_jerk_scale=cache->initial_jerk_scale;
                    return MK_ERROR_GENERATION;
                }
            }
        }
        if(profile) {
            size_t cells=0;
            for(const auto& stage:stages)if(stage.duration_ns==1)++cells;
            std::fprintf(stderr,"PROCESS_PATH_LOWER_COUNTS {\"stages\":%zu,\"clock_cells\":%zu,\"attempts\":%llu,\"emitted\":%llu,\"approximated\":%llu,\"geometry_refinements\":%llu,\"derivative_refinements\":%llu,\"derivative_checks\":%llu,\"checks_on_geometry_rejects\":%llu,\"nanosecond_segments\":%llu,\"hermite_checks\":%llu,\"geometry_refinements_jerk\":%llu,\"geometry_refinements_acceleration\":%llu,\"position_refinements\":%llu}\n",
                stages.size(),cells,static_cast<unsigned long long>(statistics.attempts),
                static_cast<unsigned long long>(statistics.emitted),static_cast<unsigned long long>(statistics.approximated),
                static_cast<unsigned long long>(statistics.geometry_refinements),static_cast<unsigned long long>(statistics.derivative_refinements),
                static_cast<unsigned long long>(statistics.derivative_checks),static_cast<unsigned long long>(statistics.checks_on_geometry_rejects),
                static_cast<unsigned long long>(statistics.nanosecond_segments),static_cast<unsigned long long>(statistics.hermite_checks),
                static_cast<unsigned long long>(statistics.geometry_refinements_jerk),static_cast<unsigned long long>(statistics.geometry_refinements_acceleration),
                static_cast<unsigned long long>(statistics.position_refinements));
            std::fprintf(stderr,"PROCESS_PATH_LOWER_ROWS [");
            for(uint32_t joint=0;joint<samples.front().joint_count;++joint)
                std::fprintf(stderr,"%s%llu",joint?",":"",static_cast<unsigned long long>(statistics.first_unproved_row[joint]));
            std::fprintf(stderr,"]\n");
        }
        *out_trajectory = owner.release();
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
}
} // namespace

mk_result MK_CALL mk_path_lower(mk_path_handle path, mk_time_law_handle law,
                                 double tolerance, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory || !std::isfinite(tolerance) || tolerance <= 0.0)
        return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    try {
        // Immutable snapshots keep the source alive after its handle retires.
        // Only registry lookup holds the global lock.
        std::shared_ptr<const std::vector<mk_path_sample>> samples;
        std::shared_ptr<Law> timed;
        {
            std::lock_guard lock(mutex);
            const auto p = paths.find(path.id);
            const auto l = laws.find(law.id);
            if (p == paths.end() || l == laws.end()) return MK_ERROR_INVALID_HANDLE;
            samples = p->second;
            timed = l->second;
        }
        return lower_path_samples(*samples, timed->stages, std::vector<double>(samples->front().joint_count,tolerance), out_trajectory);
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
}


mk_result MK_CALL mk_trajectory_retime(mk_trajectory_handle source,mk_time_law_handle clock,
        double tolerance,mk_trajectory_handle* out_trajectory) {
    if(!out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id=0;
    if(!std::isfinite(tolerance) || tolerance<=0)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<Law> law;
        {
            std::lock_guard lock(mutex);const auto found=laws.find(clock.id);
            if(found==laws.end())return MK_ERROR_INVALID_HANDLE;
            law=found->second;
        }
        // Ruckig scalar phases are cubic. Never expand the degree-15
        // composition: use the common bounded degree-five lowerer.
        for(const auto& stage:law->stages)
            if(stage.snap!=0 || stage.crackle!=0)return MK_ERROR_UNSUPPORTED;
        uint32_t count=0,joints=0;
        auto status=mk_trajectory_segment_count(source,&count);if(status!=MK_OK)return status;
        status=mk_trajectory_joint_count(source,&joints);if(status!=MK_OK)return status;
        if(!count)return MK_ERROR_INVALID_ARGUMENT;
        std::vector<mk_segment> segments(count);
        std::vector<mk_path_sample> samples(count+1);
        int64_t end=0;
        for(uint32_t i=0;i<count;++i) {
            auto& segment=segments[i];segment.struct_size=sizeof(segment);
            status=mk_trajectory_get_segment(source,i,&segment);if(status!=MK_OK)return status;
            if(segment.t0_ns!=end || segment.duration_ns<=0 || segment.degree>5 ||
                    segment.joint_count!=joints || end>INT64_MAX-segment.duration_ns)
                return MK_ERROR_INVALID_ARGUMENT;
            auto& sample=samples[i];sample.struct_size=sizeof(sample);
            sample.joint_count=joints;sample.s=static_cast<double>(end)*1e-9;
            end+=segment.duration_ns;
            if(i && !(sample.s>samples[i-1].s))return MK_ERROR_LIMIT;
        }
        samples.back().struct_size=sizeof(mk_path_sample);samples.back().joint_count=joints;
        samples.back().s=static_cast<double>(end)*1e-9;
        if(!(samples.back().s>samples[count-1].s))return MK_ERROR_LIMIT;
        return lower_path_samples(samples,law->stages,std::vector<double>(joints,tolerance),
            out_trajectory,true,nullptr,nullptr,0,nullptr,&segments);
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
}

namespace {
// Prepared geometry, adaptive grid and constraints have one owner independent of any
// endpoint solve/result. A session can retain this object without capturing a caller's stack.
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
            const double* lowering_tolerances = nullptr, bool bound_intervals = false) {
        interval_acceleration = bound_intervals;
        PathProfilePhase stage_profile("native_geometry");
        const auto dof = static_cast<Eigen::Index>(joint_count + 1);
        // Scale each joint by its velocity limit so rotary shafts and linear
        // carriages have comparable LP coefficients. The time law remains in
        // the original path coordinate and the final validation uses SI units.
        std::vector<double> coordinate_scale(joint_count);
        for (uint32_t j = 0; j < joint_count; ++j)
            coordinate_scale[j] = 1.0 / max_velocity[j];
        size_t affine_spans=0, zero_curvature_spans=0;
        knots.reserve(samples.size());
        caps.reserve(samples.size() - 1);
        coefficients.reserve(samples.size() - 1);
        for (const auto &sample : samples) knots.push_back(sample.s);
        for (size_t i = 0; i + 1 < samples.size(); ++i) {
            const double ds = samples[i + 1].s - samples[i].s;
            bool affine_span=true, zero_curvature_span=true;
            toppra::Matrix matrix = toppra::Matrix::Zero(6, dof);
            for (uint32_t j = 0; j < joint_count; ++j) {
                const Poly p = path_poly(samples[i], samples[i + 1], j);
                if (stage_profile.enabled()) {
                    if (samples[i].second[j]!=0 || samples[i+1].second_before[j]!=0 ||
                        samples[i].first[j]!=samples[i+1].first[j]) zero_curvature_span=false;
                    for (size_t k=2;k<p.size();++k) if (std::abs(p[k])>=1e-12) affine_span=false;
                }
                for (size_t k = 0; k < p.size(); ++k)
                    matrix(5 - static_cast<Eigen::Index>(k), j) =
                        p[k] * coordinate_scale[j] /
                        std::pow(ds, static_cast<int>(k));
            }
            if (stage_profile.enabled()) {
                if (affine_span) ++affine_spans;
                if (zero_curvature_span) ++zero_curvature_spans;
            }
            matrix(4, joint_count) = 1.0;
            matrix(5, joint_count) = samples[i].s;
            coefficients.push_back(std::move(matrix));
            caps.push_back(speed_cap_count ? speed_caps[i] : 0.0);
        }
        geometric = std::make_shared<toppra::PiecewisePolyPath>(coefficients, knots);
        nonlinear = false;
        for (size_t span = 0; span + 1 < samples.size() && !nonlinear; ++span)
            for (uint32_t joint = 0; joint < joint_count; ++joint)
                if (std::abs(samples[span].second[joint]) > 1e-10 ||
                    std::abs(samples[span + 1].second_before[joint]) > 1e-10 ||
                    std::abs(samples[span].first[joint] - samples[span + 1].first[joint]) > 1e-10) {
                    nonlinear = true;
                    break;
                }
        // Collocation can miss acceleration peaks between samples on a curved
        // path. Reserve room for those peaks; final validation still uses the
        // caller's exact acceleration limit.
        const double interpolation_margin = nonlinear ? 0.8 : 1.0;
        const double moving_boundary_margin = moving_boundary ? MOVING_BOUNDARY_MARGIN : 1.0;
        std::vector<double> grid_velocity(joint_count);
        for (uint32_t j = 0; j < joint_count; ++j)
            grid_velocity[j] = max_velocity[j] * moving_boundary_margin;
        stage_profile.mark("grid_construction");
        // Stages per span, and the grid they make: each span's first point is a path sample (an anchor).
        span_first.resize(samples.size(), 0);
        std::vector<uint32_t> stage_span;
        for (size_t span = 0; span + 1 < samples.size(); ++span) {
            span_first[span] = stage_span.size();
            const auto span_grid = nodes_for_span(samples, span, grid_velocity.data(), max_acceleration, joint_count,
                speed_cap_count ? speed_caps[span] : 0.0, interpolation_margin * moving_boundary_margin,
                lowering_tolerances, reference);
            const double begin = samples[span].s, length = samples[span + 1].s - begin;
            for (const double node : span_grid.nodes) {
                const double position = begin + length * node;
                // End-zone ramp nodes can round onto one another when the
                // cruise interval is sub-ULP, or onto a sample boundary.
                // Keep every authored anchor, but omit unrepresentable interior
                // intervals before handing the strictly increasing grid to TOPPRA.
                if (node != 0.0 && (position >= samples[span + 1].s ||
                        position <= grid_values.back())) continue;
                stage_span.push_back(static_cast<uint32_t>(span));
                grid_values.push_back(position);
            }
        }
        span_first.back() = stage_span.size();
        grid_values.push_back(samples.back().s);
        if (stage_profile.enabled())
            std::fprintf(stderr,"PROCESS_PATH_KIND {\"affine_spans\":%zu,\"zero_curvature_spans\":%zu,\"spans\":%zu,\"grid_nodes\":%zu,\"joints\":%u}\n",
                affine_spans,zero_curvature_spans,samples.size()-1,grid_values.size(),joint_count);
        shared_stage_span = std::make_shared<const std::vector<uint32_t>>(std::move(stage_span));
        grid = Eigen::Map<const toppra::Vector>(grid_values.data(), static_cast<Eigen::Index>(grid_values.size()));
        lower_velocity.resize(dof); upper_velocity.resize(dof);
        lower_acceleration.resize(dof); upper_acceleration.resize(dof);
        for (uint32_t j = 0; j < joint_count; ++j) {
            lower_velocity[j] = -max_velocity[j] * coordinate_scale[j] * moving_boundary_margin;
            upper_velocity[j] = max_velocity[j] * coordinate_scale[j] * moving_boundary_margin;
            lower_acceleration[j] = -max_acceleration[j] * coordinate_scale[j] *
                moving_boundary_margin * interpolation_margin;
            upper_acceleration[j] = max_acceleration[j] * coordinate_scale[j] *
                moving_boundary_margin * interpolation_margin;
        }
        lower_velocity[joint_count] = -1e8;
        upper_velocity[joint_count] = 1e8;
        lower_acceleration[joint_count] = -1e12;
        upper_acceleration[joint_count] = 1e12;
        // Cap lookup data is immutable across windows. Constraint objects retain
        // mutable evaluation scratch, so every window owns separate instances.
        std::vector<double> continuous_caps;
        if (bound_intervals) {
            continuous_caps.assign(grid_values.size(),1e8);
            for (size_t span=0;span+1<samples.size();++span) {
                const double ds=knots[span+1]-knots[span];
                for (uint32_t joint=0;joint<joint_count;++joint) {
                    const auto q=small_hermite(samples[span],samples[span+1],joint);
                    Small prime{};prime.n=std::max(1,q.n-1);
                    bool varying=false;
                    for (int k=1;k<q.n;++k) {
                        prime.c[k-1]=k*q.c[k]*coordinate_scale[joint]/ds;
                        if (k>1 && prime.c[k-1]!=0) varying=true;
                    }
                    if (!varying) continue; // Existing point bounds are exact for constant tangents.
                    for (size_t node=span_first[span];node<span_first[span+1];++node) {
                        const double inner[3]={(grid_values[node]-knots[span])/ds,
                            (grid_values[node+1]-grid_values[node])/ds,0};
                        const auto local=small_compose(prime,inner,5);
                        long double magnitude=0,bound=0;
                        for (int k=0;k<local.n;++k) magnitude+=std::abs(static_cast<long double>(local.c[k]));
                        for (int control=0;control<5;++control) {
                            long double value=0;
                            for (int k=0;k<=control;++k) {
                                long double ratio=1;
                                for (int n=0;n<k;++n) ratio*=static_cast<long double>(control-n)/(4-n);
                                value+=ratio*local.c[k];
                            }
                            bound=std::max(bound,std::abs(value));
                        }
                        // Bernstein's convex hull bounds the full quartic
                        // tangent. Both endpoint squared-speed bounds enforce
                        // it throughout the affine x(s), without extra LP rows.
                        bound+=512*std::numeric_limits<double>::epsilon()*magnitude;
                        if (bound==0) continue;
                        const double cap=std::nextafter(static_cast<double>(moving_boundary_margin/bound),0.0);
                        continuous_caps[node]=std::min(continuous_caps[node],cap);
                        continuous_caps[node+1]=std::min(continuous_caps[node+1],cap);
                    }
                }
            }
        }
        window_limits = std::make_shared<const PathSpeedCaps>(PathSpeedCaps{knots,caps,grid_values,std::move(continuous_caps)});
        // Full controllable intervals matter: a following window may require a minimum entry speed to reach
        // a moving end, and a maximum computed for one fixed exit is not a valid bound for every slower exit.
        window_first.push_back(0);
        span_count = samples.size() - 1;
        for (size_t span = 1; span < span_count && !reference; ++span)
            if (span_first[span] - span_first[window_first.back()] >= WINDOW_NODES &&
                span_first[span_count] - span_first[span] >= WINDOW_NODES / 4) window_first.push_back(span);
    }

    std::unique_ptr<toppra::algorithm::TOPPRA> make_window(size_t window,
            const std::shared_ptr<toppra::solver::Seidel>& workspace) const {
        const size_t first_node = span_first[window_first[window]];
        const size_t last_node = window + 1 < window_first.size() ? span_first[window_first[window + 1]]
            : grid_values.size() - 1;
        toppra::Vector window_grid = Eigen::Map<const toppra::Vector>(grid_values.data() + first_node,
            static_cast<Eigen::Index>(last_node - first_node + 1));
        std::shared_ptr<toppra::GeometricPath> window_path = geometric;
        if (window_first.size() > 1) {
            const size_t first_span = window_first[window];
            const size_t after_span = window + 1 < window_first.size() ? window_first[window + 1] : span_count;
            toppra::Matrices window_coefficients(coefficients.begin() + static_cast<std::ptrdiff_t>(first_span),
                coefficients.begin() + static_cast<std::ptrdiff_t>(after_span));
            std::vector<double> window_knots(knots.begin() + static_cast<std::ptrdiff_t>(first_span),
                knots.begin() + static_cast<std::ptrdiff_t>(after_span) + 1);
            window_path = std::make_shared<toppra::PiecewisePolyPath>(window_coefficients, window_knots);
        }
        toppra::LinearConstraintPtrs constraints{
            std::make_shared<VelocityWithCaps>(lower_velocity, upper_velocity, window_limits)};
        if (interval_acceleration) {
            const size_t first_span=window_first[window];
            const size_t after_span=window+1<window_first.size() ? window_first[window+1] : span_count;
            constraints.push_back(std::make_shared<IntervalJointAcceleration>(lower_acceleration,upper_acceleration,upper_velocity,
                coefficients,knots,caps,first_span,after_span,window_first.size()>1));
        }
        else constraints.push_back(std::make_shared<toppra::constraint::LinearJointAcceleration>(
            lower_acceleration, upper_acceleration));
        for (auto& constraint : constraints)
            constraint->discretizationType(toppra::DiscretizationType::Collocation);
        auto algorithm = std::make_unique<toppra::algorithm::TOPPRA>(std::move(constraints), window_path);
        algorithm->solver(workspace);
        algorithm->setGridpoints(window_grid);
        algorithm->setInitialXBounds(toppra::Bound{0.0, MAX_PATH_SQUARED_SPEED});
        return algorithm;
    }

    std::unique_ptr<motionkit::RetainedWindowTiming> make_serial_timing() const {
        auto workspace = std::make_shared<toppra::solver::Seidel>();
        std::vector<std::unique_ptr<motionkit::RetainedWindowTiming::Algorithm>> problems;
        problems.reserve(window_first.size());
        for (size_t window = 0; window < window_first.size(); ++window)
            problems.push_back(make_window(window, workspace));
        return std::make_unique<motionkit::RetainedWindowTiming>(std::move(problems));
    }
};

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
std::unordered_map<uint32_t, std::shared_ptr<PathTimingSession>> timing_sessions;
uint32_t next_timing_session = 1;

// Any failed attempt invalidates incremental state, including validation/lowering
// failures after a successful backward pass. Prepared immutable geometry survives.
struct TimingSessionAttempt {
    PathTimingSession* session;
    bool accepted = false;
    ~TimingSessionAttempt() { if (session && !accepted) session->retained.reset(); }
};

// Borrowed only for this synchronous lowering call. Returned diagnostics copy
// shared ownership of their samples/caps/span indices, never references to this view.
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
    const mk_limits* position_limits=nullptr;
};

// Lower and validate a supplied profile without rebuilding its geometry, grid
// or constraint policy. The same path will serve full and streamed profiles.
mk_result lower_timed_profile(const PathProfileView& view, const PathProfileLimits& joint_limits,
        const PathProfileBoundary& boundary, std::vector<double> speeds,
        mk_timing_report* out_report, mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory,
        const std::vector<mk_time_stage>* clock_stages = nullptr,
        const std::shared_ptr<const std::vector<mk_path_sample>>* clock_geometry = nullptr) {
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
            mk_validation_report report{};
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

// A window view copies only its own sample/grid slice. It preserves the
// prepared whole-path policy and never recomputes adaptive nodes or reserves.
struct PathProfileSlice {
    std::shared_ptr<const std::vector<mk_path_sample>> samples;
    std::vector<size_t> span_first;
    toppra::Vector grid;
    std::shared_ptr<const std::vector<uint32_t>> stage_span;
    std::shared_ptr<const PathSpeedCaps> caps;
    bool nonlinear;
    size_t first_span, after_span, first_node;
    PathProfileSlice(const std::shared_ptr<const std::vector<mk_path_sample>>& all_samples,
            const PreparedTimingPath& prepared, size_t window) : nonlinear(prepared.nonlinear) {
        first_span = prepared.window_first.at(window);
        after_span = window + 1 < prepared.window_first.size() ? prepared.window_first[window + 1] : prepared.span_count;
        first_node = prepared.span_first[first_span];
        const size_t last_node = prepared.span_first[after_span];
        samples = std::make_shared<const std::vector<mk_path_sample>>(
            all_samples->begin() + first_span, all_samples->begin() + after_span + 1);
        for (size_t span = first_span; span <= after_span; ++span)
            span_first.push_back(prepared.span_first[span] - first_node);
        grid = prepared.grid.segment(static_cast<Eigen::Index>(first_node),
            static_cast<Eigen::Index>(last_node - first_node + 1));
        std::vector<uint32_t> spans;
        spans.reserve(last_node - first_node);
        for (size_t node = first_node; node < last_node; ++node)
            spans.push_back((*prepared.shared_stage_span)[node] - static_cast<uint32_t>(first_span));
        stage_span = std::make_shared<const std::vector<uint32_t>>(std::move(spans));
        caps = std::make_shared<const PathSpeedCaps>(PathSpeedCaps{
            std::vector<double>(prepared.knots.begin() + first_span, prepared.knots.begin() + after_span + 1),
            std::vector<double>(prepared.caps.begin() + first_span, prepared.caps.begin() + after_span)});
    }
    PathProfileView view() const { return {samples, span_first, grid, stage_span, caps, nonlinear}; }
};
struct AffineJerkCursor {
    motionkit::SCurveClockCursor clock;
    std::vector<motionkit::ClockSCurveSegment> active;
    size_t next_block=0,phase=0;
    int64_t emitted_ns=0;
    uint32_t first_stage=0;
    // Delayed source halo belongs to a preview until its revision retires.
    std::vector<mk_time_stage> shaping_history;
    uint32_t shaped_first_stage=0;
};
// Retiring a token must not allocate or partially advance delayed history.
static_assert(std::is_nothrow_move_assignable_v<AffineJerkCursor>);
struct AffineJerkTiming {
    std::vector<motionkit::SCurveBlock> blocks;
    // Generating parameters for the already admitted, fixed-boundary profiles.
    // blocks[].limits remains the safe envelope used by look-ahead/stopping.
    std::vector<motionkit::SCurveLimits> profile_controls;
    std::vector<long double> junctions;
    std::vector<double> velocity,acceleration,jerk,caps;
    std::optional<mk_path_clock_reserve> clock_reserve;
    AffineJerkCursor cursor;
};
struct AffineTiming {
    std::unique_ptr<AffineJerkTiming> jerk;
    std::vector<mk_time_stage> stages;
    std::vector<mk_timing_binding> bindings;
    NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> trajectory;
};

// The declared derivatives identify a straight joint path. Endpoint storage can
// still add tiny Hermite terms: certify the linear replacement against that
// polynomial instead of amplifying those terms on a short time interval.
std::unique_ptr<AffineTiming> prepare_stopped_affine(const std::vector<mk_path_sample>& samples,
        const double* velocity, const double* acceleration, const double* caps,
        uint32_t cap_count, double start_speed, double end_speed, const std::vector<double>& tolerances,const mk_limits& position_limits) {
    if (samples.size()!=2 || start_speed!=0 || end_speed!=0) return {};
    const auto &a=samples[0], &b=samples[1];
    const long double length=static_cast<long double>(b.s)-a.s;
    long double V=cap_count && caps[0]>0 ? caps[0] : std::numeric_limits<long double>::infinity();
    long double A=std::numeric_limits<long double>::infinity();
    for (uint32_t joint=0;joint<a.joint_count;++joint) {
        if (a.second[joint]!=0 || b.second_before[joint]!=0 || a.first[joint]!=b.first[joint]) return {};
        const long double delta=static_cast<long double>(b.position[joint])-a.position[joint];
        if (delta!=0) {
            V=std::min(V,velocity[joint]*length/std::abs(delta));
            A=std::min(A,acceleration[joint]*length/std::abs(delta));
        }
    }
    if (!(V>0) || !(A>0) || !std::isfinite(V) || !std::isfinite(A)) return {};
    PathProfilePhase profile("closed_form_timing");
    const long double peak=std::min(V,std::sqrt(A*length));
    const long double acceleration_time=peak/A;
    const long double cruise_time=std::max(0.0L,length/peak-acceleration_time);
    const long double acceleration_ticks=std::ceil(acceleration_time*1e9L);
    const long double cruise_ticks=std::ceil(cruise_time*1e9L);
    if (!(acceleration_ticks>=1) || 2*acceleration_ticks+cruise_ticks>=INT64_MAX/2) return {};
    const auto ta=static_cast<int64_t>(acceleration_ticks), tc=static_cast<int64_t>(cruise_ticks);
    const long double T=ta*1e-9L, C=tc*1e-9L;
    // Upward phase rounding makes both A=L/(T*(T+C)) and V=L/(T+C)
    // no larger than their continuous bounds. There is no empirical reserve.
    const double actual_a=static_cast<double>(length/(T*(T+C)));
    const double actual_v=static_cast<double>(length/(T+C));
    auto result=std::make_unique<AffineTiming>();
    auto phase=[&](int64_t start,int64_t duration,double position,double speed,double control) {
        mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.start_ns=start;stage.duration_ns=duration;
        stage.start_s=position;stage.speed=speed;stage.acceleration=control;result->stages.push_back(stage);
    };
    const double half_distance=static_cast<double>(length*T/(2*(T+C)));
    phase(0,ta,a.s,0,actual_a);
    if (tc) phase(ta,tc,a.s+half_distance,actual_v,0);
    phase(ta+tc,ta,b.s-half_distance,actual_v,-actual_a);
    if (mk_trajectory_create(a.joint_count,&result->trajectory.value)!=MK_OK) return {};
    for (size_t index=0;index<result->stages.size();++index) {
        const auto& stage=result->stages[index];
        mk_segment segment{};segment.struct_size=sizeof(segment);segment.joint_count=a.joint_count;
        segment.degree=2;segment.t0_ns=stage.start_ns;segment.duration_ns=stage.duration_ns;
        const double seconds=stage.duration_ns*1e-9;
        const double normalized[]={static_cast<double>((stage.start_s-a.s)/length),
            static_cast<double>(stage.speed*seconds/length),
            static_cast<double>(0.5*stage.acceleration*seconds*seconds/length)};
        mk_timing_binding binding{};binding.struct_size=sizeof(binding);binding.stage_index=index;
        binding.kind=MK_TIMING_BINDING_FEED_CAP;binding.joint=UINT32_MAX;
        binding.limit=cap_count ? caps[0] : 0;
        const double middle_speed=stage.speed+0.5*stage.acceleration*seconds;
        double ratio=binding.limit>0 ? middle_speed/binding.limit : -1;
        for (uint32_t joint=0;joint<a.joint_count;++joint) {
            const long double delta=static_cast<long double>(b.position[joint])-a.position[joint];
            const long double rate=delta/length;
            auto& c=segment.coefficients[joint].value;
            c[0]=static_cast<double>(a.position[joint]+rate*(stage.start_s-a.s));
            c[1]=static_cast<double>(rate*stage.speed);c[2]=static_cast<double>(0.5L*rate*stage.acceleration);
            const auto original=small_compose(small_hermite(a,b,joint),normalized,11);
            double bound=0,scale=0,power=1;
            for (int k=0;k<original.n;++k) {
                const double candidate=k<=2 ? c[k]*power : 0;
                bound+=std::abs(original.c[k]-candidate);scale+=std::abs(original.c[k])+std::abs(candidate);
                power*=seconds;
            }
            // Horner composition, normalization and the coefficient sum use
            // fewer than 512 operations at degree <=5; retain that arithmetic reserve.
            const double rounding=512*std::numeric_limits<double>::epsilon()*scale+
                512*std::numeric_limits<double>::denorm_min();
            if (!std::isfinite(bound) || bound+rounding>tolerances[joint]) return {};
            const double v=std::abs(static_cast<double>(rate)*middle_speed)/velocity[joint];
            const double acc=std::abs(static_cast<double>(rate)*stage.acceleration)/acceleration[joint];
            if (v>ratio) {ratio=v;binding.kind=MK_TIMING_BINDING_JOINT_VELOCITY;binding.joint=joint;binding.limit=velocity[joint];}
            if (acc>ratio) {ratio=acc;binding.kind=MK_TIMING_BINDING_JOINT_ACCELERATION;binding.joint=joint;binding.limit=acceleration[joint];}
        }
        if (mk_trajectory_append_segment(result->trajectory.value,&segment)!=MK_OK) return {};
        result->bindings.push_back(binding);
    }
    mk_limits limits{};limits.struct_size=sizeof(limits);limits.joint_count=a.joint_count;
    copy_lowering_claims(&position_limits,limits);
    for (uint32_t j=0;j<a.joint_count;++j) {
        limits.derivative_claimed[j]=3;limits.max_velocity[j]=velocity[j];limits.max_acceleration[j]=acceleration[j];
    }
    mk_validation_report report{};report.struct_size=sizeof(report);
    if (mk_validate(result->trajectory.value,&limits,&report)!=MK_OK ||
        report.checks[MK_CHECK_VELOCITY].status==MK_CHECK_FAILED ||
        report.checks[MK_CHECK_ACCELERATION].status==MK_CHECK_FAILED ||
        report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED) return {};
    return result;
}

struct FastTimingRevision {};
// Bound path derivatives of the existing admitted quintic with its Bernstein
// controls. Position offsets never enter these derivative hulls.
long double path_derivative_bound(const Small& q,int order,long double length) {
    if(q.n<=order) return 0;
    const int degree=q.n-1-order;
    long double power[6]{};
    for(int i=order;i<q.n;++i) {
        long double value=q.c[i];
        for(int k=0;k<order;++k) value*=static_cast<long double>(i-k)/length;
        power[i-order]=value;
    }
    long double maximum=0;
    for(int control=0;control<=degree;++control) {
        long double value=0;
        for(int i=0;i<=control;++i) {
            long double ratio=1;
            for(int k=0;k<i;++k) ratio*=static_cast<long double>(control-k)/(degree-k);
            value+=power[i]*ratio;
        }
        maximum=std::max(maximum,std::abs(value));
    }
    return maximum;
}
std::unique_ptr<AffineTiming> prepare_affine_jerk(const std::vector<mk_path_sample>& samples,
        const double* velocity,const double* acceleration,const double* jerk,
        const double* caps,uint32_t cap_count,double from,double to,const std::vector<double>& tolerances,
        const mk_path_clock_reserve* clock_reserve) {
    PathProfilePhase preparation("affine_piece_derivative_bounds");
    const auto& a=samples.front();
    if(std::getenv("MOTIONKIT_REFERENCE_LOWER_BOUND")) {
        long double bound=0,feed_bound=0;uint32_t binding=0;
        if(from==0 && to==0)for(uint32_t joint=0;joint<a.joint_count;++joint) {
            const long double displacement=std::abs(static_cast<long double>(samples.back().position[joint])-a.position[joint]);
            if(displacement==0)continue;
            const auto time=motionkit::makeSCurve(displacement,0,0,
                {velocity[joint],acceleration[joint],jerk[joint]}).duration;
            if(time>bound) {bound=time;binding=joint;}
        }
        if(cap_count)for(size_t span=0;span+1<samples.size();++span)
            if(caps[span]>0)feed_bound+=(samples[span+1].s-samples[span].s)/caps[span];
        std::fprintf(stderr,"AFFINE_INDEPENDENT_DRIVE_BOUND rest=%d seconds=%.17Lg joint=%u feed_seconds=%.17Lg\n",
            from==0 && to==0,bound,binding,feed_bound);
    }
    std::vector<motionkit::SCurveBlock> blocks;
    std::vector<motionkit::AffinePieceBounds> piece_bounds;
    std::vector<size_t> piece_spans;
    std::vector<long double> junction_caps;
    bool previous_straight=false;
    for(size_t span=0;span+1<samples.size();++span) {
        const auto& left=samples[span];const auto& right=samples[span+1];
        const long double length=right.s-left.s;
        motionkit::AffinePieceBounds bounds;
        bool straight=true;
        for(uint32_t joint=0;joint<a.joint_count;++joint) {
            Small q{};const bool exact=affine_span(left,right,joint,q,tolerances[joint]);
            straight=straight && exact;
            if(!exact) q=small_hermite(left,right,joint);
            bounds.rows.push_back({exact ? std::abs(static_cast<long double>(left.first[joint])) : path_derivative_bound(q,1,length),
                exact ? 0 : path_derivative_bound(q,2,length),exact ? 0 : path_derivative_bound(q,3,length),
                {velocity[joint],acceleration[joint],jerk[joint]}});
        }
        // The existing finite path-speed domain is only a search ceiling;
        // every admitted velocity still comes from the original physical rows.
        const long double feed=cap_count && caps[span]>0 ? caps[span] : std::sqrt(MAX_PATH_SQUARED_SPEED);
        const auto local=bounds.initialEnvelope(feed);
        bool rest=false;
        if(span>0) for(uint32_t joint=0;joint<a.joint_count;++joint) {
            const long double before=left.second_before[joint],after=left.second[joint];
            const long double rounding=64*std::numeric_limits<double>::epsilon()*
                (std::abs(before)+std::abs(after)+std::abs(left.first[joint])/length);
            if(std::abs(before-after)>rounding) rest=true;
        }
        const bool same_piece=span>0 && left.piece_id!=0 && left.piece_id==samples[span-1].piece_id &&
            left.angular_rate==samples[span-1].angular_rate;
        bool merge=span>0 && !rest && (!cap_count || caps[span]==caps[span-1]) &&
            ((straight && previous_straight) || (!straight && !previous_straight && same_piece));
        if(merge && straight) for(uint32_t joint=0;joint<a.joint_count;++joint)
            if(left.first[joint]!=samples[span-1].first[joint]) merge=false;
        if(merge) {
            auto& aggregate=piece_bounds.back();
            for(size_t joint=0;joint<bounds.rows.size();++joint) {
                aggregate.rows[joint].first=std::max(aggregate.rows[joint].first,bounds.rows[joint].first);
                aggregate.rows[joint].second=std::max(aggregate.rows[joint].second,bounds.rows[joint].second);
                aggregate.rows[joint].third=std::max(aggregate.rows[joint].third,bounds.rows[joint].third);
            }
            blocks.back().distance+=length;blocks.back().limits=aggregate.initialEnvelope(feed);
            junction_caps.back()=std::min(junction_caps.back(),blocks.back().limits.velocity);
        } else {
            blocks.push_back({length,local});piece_bounds.push_back(std::move(bounds));piece_spans.push_back(span);
            junction_caps.push_back(rest ? 0 : local.velocity);
        }
        previous_straight=straight;
    }
    piece_spans.push_back(samples.size()-1);
    preparation.mark("affine_path_envelope_search");
    std::vector<motionkit::SCurvePathEnvelope> envelopes(blocks.size());
    std::vector<long double> jerk_ceilings(blocks.size()),velocity_ceilings(blocks.size());
    for(size_t piece=0;piece<blocks.size();++piece) {
        const auto& bounds=piece_bounds[piece];
        const auto span=piece_spans[piece];
        const long double feed=cap_count && caps[span]>0 ? caps[span] : std::sqrt(MAX_PATH_SQUARED_SPEED);
        velocity_ceilings[piece]=bounds.velocityCeiling(feed);
        auto& envelope=envelopes[piece];
        long double acceleration=std::numeric_limits<long double>::infinity(),jolt=acceleration;
        for(const auto& row:bounds.rows) {
            envelope.rows.push_back({row,0,0});
            if(row.first>0) {
                acceleration=std::min(acceleration,row.limits.acceleration/row.first);
                jolt=std::min(jolt,row.limits.jerk/row.first);
            }
        }
        jerk_ceilings[piece]=jolt;
        long double firstNorm=0,secondNorm=0;
        for(const auto& row:bounds.rows) {
            firstNorm+=std::pow(row.first/row.limits.velocity,2);
            secondNorm+=std::pow(row.second/row.limits.velocity,2);
        }
        if(!(secondNorm>0) || !(firstNorm>0)) continue;
        // A conditioning parameter for an exact derivative identity, not an
        // inferred geometry type: the closure residual retains every term.
        const long double authoredRate=samples[piece_spans[piece]].angular_rate;
        const long double k=authoredRate>0 ? authoredRate : std::sqrt(secondNorm/firstNorm);
        if(!std::isfinite(k) || !(k>0)) continue;
        envelope.curvature=k;
        for(size_t span=piece_spans[piece];span<piece_spans[piece+1];++span) {
            const auto& left=samples[span];const auto& right=samples[span+1];
            const long double length=right.s-left.s;
            for(uint32_t joint=0;joint<a.joint_count;++joint) {
                Small q{};if(!affine_span(left,right,joint,q,tolerances[joint])) q=small_hermite(left,right,joint);
                long double power[3][5]{};
                for(int order=1;order<=3;++order) for(int index=order;index<q.n;++index) {
                    long double value=q.c[index];
                    for(int derivative=0;derivative<order;++derivative)
                        value*=static_cast<long double>(index-derivative)/length;
                    power[order-1][index-order]=value;
                }
                for(int control=0;control<=4;++control) {
                    long double values[3]{};
                    for(int index=0;index<=control;++index) {
                        long double ratio=1;
                        for(int n=0;n<index;++n) ratio*=static_cast<long double>(control-n)/(4-n);
                        for(int order=0;order<3;++order) values[order]+=power[order][index]*ratio;
                    }
                    auto& row=envelope.rows[joint];
                    row.paired=std::max(row.paired,std::hypot(values[0],values[1]/k));
                    row.closure=std::max(row.closure,std::abs(values[2]+k*k*values[0]));
                }
            }
        }
        const auto improved=envelope.dominatingEnvelope(blocks[piece].limits,bounds.velocityCeiling(feed),acceleration,jolt,blocks[piece].distance);
        blocks[piece].limits=improved;
        if(junction_caps[piece]>0) junction_caps[piece]=improved.velocity;
    }
    if(clock_reserve)for(size_t piece=0;piece<blocks.size();++piece) {
        auto& envelope=envelopes[piece];
        const auto count=envelope.rows.size();
        const long double keep=1-clock_reserve->margin-512*std::numeric_limits<double>::epsilon();
        for(size_t joint=0;joint<count;++joint) {
            auto controlled=envelope.rows[joint];
            const auto& d=controlled.derivatives;
            if(d.first==0 && d.second==0 && d.third==0)continue;
            const auto& physical=clock_reserve->physical;
            if((physical.derivative_claimed[joint]&7)!=7 || physical.max_velocity[joint]<=0 ||
                    physical.max_acceleration[joint]<=0 || physical.max_jerk[joint]<=0)return {};
            controlled.derivatives.limits={physical.max_velocity[joint]*keep,
                physical.max_acceleration[joint]*keep,physical.max_jerk[joint]*keep};
            controlled.clockFirst=clock_reserve->first;controlled.clockSecond=clock_reserve->second;
            envelope.rows.push_back(controlled);
        }
        auto seed=blocks[piece].limits;
        if(!envelope.fits(seed)) {
            // Source V/A/J are homogeneous under time dilation. This bounded
            // scalar solve establishes a feasible seed for this piece, not a
            // path-wide velocity box or a request-time planning retry.
            long double low=0,high=1;
            for(const auto& row:envelope.rows)if(row.clockFirst>0 && row.derivatives.first>0)
                high=std::min(high,row.derivatives.limits.acceleration/
                    (row.clockFirst*row.derivatives.first*seed.velocity));
            for(const auto& row:envelope.rows)if(row.clockSecond>0 && row.derivatives.first>0)
                high=std::min(high,row.derivatives.limits.jerk/
                    (row.clockSecond*row.derivatives.first*seed.velocity));
            auto dilated=[&](long double scale) {
                return motionkit::SCurveLimits{seed.velocity*scale,seed.acceleration*scale*scale,
                    seed.jerk*scale*scale*scale};
            };
            for(int iteration=0;iteration<80;++iteration) {
                const auto middle=low+(high-low)/2;
                if(!(middle>low && middle<high))break;
                if(envelope.fits(dilated(middle)))low=middle;else high=middle;
            }
            if(!(low>0))return {};
            seed=dilated(low*(1-128*std::numeric_limits<long double>::epsilon()));
            if(!envelope.fits(seed))return {};
        }
        const auto& bounds=piece_bounds[piece];
        long double acceleration=std::numeric_limits<long double>::infinity();
        for(const auto& row:bounds.rows)if(row.first>0)
            acceleration=std::min(acceleration,row.limits.acceleration/row.first);
        blocks[piece].limits=envelope.dominatingEnvelope(seed,velocity_ceilings[piece],
            acceleration,jerk_ceilings[piece],blocks[piece].distance);
        if(junction_caps[piece]>0)junction_caps[piece]=blocks[piece].limits.velocity;
    }
    preparation.mark("affine_junction_lookahead_coalescence");
    junction_caps.push_back(blocks.back().limits.velocity);
    auto result=std::make_unique<AffineTiming>();
    result->jerk=std::make_unique<AffineJerkTiming>();
    auto& prepared=*result->jerk;
    if(clock_reserve)prepared.clock_reserve=*clock_reserve;
    prepared.junctions=motionkit::jerkLimitedJunctionSpeeds(blocks,from,to,junction_caps);
    const auto original_blocks=blocks.size();
    auto coalesced=motionkit::coalesceJerkLimitedBlocks(blocks,prepared.junctions,junction_caps);
    // Removing an acceleration-zero boundary can make higher speeds at the
    // surviving junctions reachable. Re-run look-ahead with the surviving
    // authored caps; keeping the old speeds would retain avoidable braking.
    if(coalesced.removed)
        prepared.junctions=motionkit::jerkLimitedJunctionSpeeds(blocks,from,to,junction_caps);
    if(std::getenv("PROCESS_PATH_PROFILE"))
        std::fprintf(stderr,"PROCESS_AFFINE_COALESCENCE before=%zu after=%zu removed=%zu\n",original_blocks,blocks.size(),coalesced.removed);
    preparation.mark("affine_finite_profile_search");
    {
    std::vector<size_t> witnesses(envelopes.size(),0);
    auto admits=[&](size_t first,size_t end,const motionkit::SCurveLimits& peaks) {
        return motionkit::admitFiniteSCurveRange(first,end,witnesses[first],
            [&](size_t piece){return envelopes[piece].fits(peaks);});
    };
    auto fit=[&](const motionkit::SCurveBlock& spec,long double from,long double to,
            size_t first,size_t end,long double maxDuration) {
        auto upper=std::numeric_limits<long double>::infinity(),speed=upper;
        for(size_t piece=first;piece<end;++piece) {
            upper=std::min(upper,jerk_ceilings[piece]);
            speed=std::min(speed,velocity_ceilings[piece]);
        }
        return motionkit::fitFiniteSCurve(spec.distance,from,to,spec.limits,speed,upper,maxDuration,
            [&](const motionkit::SCurveLimits& peaks){return admits(first,end,peaks);});
    };
    for(size_t block=0;block<blocks.size();++block) {
        const auto& spec=blocks[block];
        const auto before=motionkit::makeSCurve(spec.distance,prepared.junctions[block],
            prepared.junctions[block+1],spec.limits).duration;
        prepared.profile_controls.push_back(fit(spec,prepared.junctions[block],prepared.junctions[block+1],
            coalesced.boundaries[block],coalesced.boundaries[block+1],before).value_or(spec.limits));
    }
    preparation.mark("affine_finite_profile_coalescence");
    const auto removed=motionkit::coalesceFiniteSCurves(blocks,prepared.junctions,junction_caps,
        prepared.profile_controls,coalesced.boundaries,
        [&](const motionkit::SCurveBlock& spec,long double from,long double to,
                size_t first,size_t end,long double before,motionkit::SCurveLimits& controls) {
            // Even the physical V/J ceilings cannot beat this bound with
            // the fixed generating A. Avoid a futile finite-shape search.
            auto upper=spec.limits;
            upper.velocity=upper.jerk=std::numeric_limits<long double>::infinity();
            for(size_t piece=first;piece<end;++piece) {
                upper.velocity=std::min(upper.velocity,velocity_ceilings[piece]);
                upper.jerk=std::min(upper.jerk,jerk_ceilings[piece]);
            }
            if(from>upper.velocity || to>upper.velocity ||
                    motionkit::speedTransitionDistance(from,to,upper)>spec.distance ||
                    motionkit::makeSCurve(spec.distance,from,to,upper).duration>=before)return false;
            auto seed=spec;
            seed.limits.velocity=std::max({seed.limits.velocity,from,to});
            if(motionkit::speedTransitionDistance(from,to,seed.limits)>seed.distance)
                seed.limits.jerk=upper.jerk;
            const auto fitted=fit(seed,from,to,first,end,before);
            if(!fitted)return false;
            controls=*fitted;
            // Re-prove even an unchanged seed for a new cross-piece profile.
            // Refusal retains the original separately certified profiles.
            return admits(first,end,motionkit::finiteSCurveBounds(
                motionkit::makeSCurve(spec.distance,from,to,controls),controls));
        });
    if(std::getenv("PROCESS_PATH_PROFILE"))
        std::fprintf(stderr,"PROCESS_AFFINE_FINITE_COALESCENCE removed=%zu\n",removed);
    }
    preparation.mark("affine_preparation_retention");
    prepared.blocks=std::move(blocks);
    prepared.velocity.assign(velocity,velocity+a.joint_count);
    prepared.acceleration.assign(acceleration,acceleration+a.joint_count);
    prepared.jerk.assign(jerk,jerk+a.joint_count);
    if(cap_count) prepared.caps.assign(caps,caps+cap_count);
    return result;
}
constexpr int64_t AFFINE_WINDOW_NS=10'000'000'000LL;
// Only one current block's clock phases and a sub-tick reference tail are retained. Whole-path immutable
// geometry/caps and junction speeds prove a feasible continuation to the end.
// A preview copies this small cursor; no clock/state advances before commit.
std::vector<motionkit::ClockSCurveSegment> affine_window_phases(const AffineJerkTiming& prepared,
        AffineJerkCursor& cursor,int64_t window_ns=AFFINE_WINDOW_NS,size_t max_phases=WINDOW_NODES) {
    std::vector<motionkit::ClockSCurveSegment> result;
    const int64_t epoch=cursor.emitted_ns;
    int64_t duration=0;
    while(result.size()<max_phases && duration<window_ns) {
        if(cursor.phase==cursor.active.size()) {
            cursor.active.clear();cursor.phase=0;
            if(cursor.next_block==prepared.blocks.size()) break;
            const auto block=cursor.next_block++;
            const auto& spec=prepared.blocks[block];
            const auto& controls=prepared.profile_controls[block];
            if(prepared.blocks.size()==1 && prepared.junctions.front()==0 && prepared.junctions.back()==0)
                cursor.active=motionkit::makeRestSCurveOnClock(spec.distance,controls).segments;
            else cursor.active=cursor.clock.append(spec.distance,prepared.junctions[block],
                prepared.junctions[block+1],controls,block+1==prepared.blocks.size());
        }
        if(cursor.active.empty())continue;
        auto& phase=cursor.active[cursor.phase];
        if(phase.start_ns!=cursor.emitted_ns) throw std::logic_error("Affine clock phase has a gap");
        const int64_t count=std::min(phase.duration_ns,window_ns-duration);
        auto emitted=phase;emitted.start_ns-=epoch;emitted.duration_ns=count;result.push_back(emitted);
        phase.state=phase.state.advance(count*1e-9L,phase.jerk);
        phase.start_ns+=count;phase.duration_ns-=count;
        if(phase.duration_ns==0) ++cursor.phase;
        duration+=count;cursor.emitted_ns+=count;
    }
    if(result.size()>UINT32_MAX-cursor.first_stage) throw std::length_error("Affine stage index overflow");
    cursor.first_stage+=static_cast<uint32_t>(result.size());
    return result;
}
bool affine_finished(const AffineJerkTiming& prepared,const AffineJerkCursor& cursor) {
    return cursor.next_block==prepared.blocks.size() && cursor.phase==cursor.active.size();
}
mk_time_stage affine_clock_stage(const motionkit::ClockSCurveSegment& phase,double origin,int64_t epoch=0) {
    mk_time_stage stage{};stage.struct_size=sizeof(stage);stage.start_ns=epoch+phase.start_ns;
    stage.duration_ns=phase.duration_ns;stage.start_s=origin+static_cast<double>(phase.state.position);
    stage.speed=static_cast<double>(phase.state.velocity);stage.acceleration=static_cast<double>(phase.state.acceleration);
    stage.jerk=static_cast<double>(phase.jerk);return stage;
}
struct AffineShapedWindow {
    int64_t epoch;
    bool final;
    std::vector<mk_time_stage> context,stages;
};
// Preflight and publication use the same window partition, source conversion,
// halo retirement and final-tail construction. No future trajectories are kept.
AffineShapedWindow affine_shaped_window(const AffineJerkTiming& prepared,AffineJerkCursor& next,
        double origin,const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulse_count,
        bool clocked_final_rest=false,int64_t window_ns=AFFINE_WINDOW_NS) {
    const auto epoch=next.emitted_ns;
    auto context=std::move(next.shaping_history);
    if(window_ns<=shaper.tailNs())throw std::length_error("Shaping window lacks clock room for its tail");
    const auto phases=affine_window_phases(prepared,next,window_ns-shaper.tailNs(),budget/(impulse_count+1));
    if(phases.empty())throw std::logic_error("Shaping source produced an empty moving window");
    for(const auto& phase:phases)context.push_back(affine_clock_stage(phase,origin,epoch));
    if(context.size()>budget)throw std::length_error("Shaping source context budget exhausted");
    const bool final=affine_finished(prepared,next);
    if(final && next.emitted_ns>INT64_MAX-shaper.tailNs())throw std::length_error("Shaping tail exceeds clock range");
    auto stages=shaper.filter(context,epoch,next.emitted_ns+(final?shaper.tailNs():0),final,budget,
        final && clocked_final_rest);
    if(stages.size()>UINT32_MAX-next.shaped_first_stage)throw std::length_error("Shaping stage index overflow");
    next.shaped_first_stage+=static_cast<uint32_t>(stages.size());
    const auto oldest=std::max<int64_t>(0,next.emitted_ns-shaper.tailNs());
    auto retain=std::find_if(context.begin(),context.end(),[&](const mk_time_stage& stage){return stage.start_ns+stage.duration_ns>oldest;});
    next.shaping_history.assign(retain,context.end());
    return {epoch,final,std::move(context),std::move(stages)};
}
double raw_stage_peak_speed(const mk_time_stage& stage) {
    const double duration=stage.duration_ns*1e-9;
    double peak=std::max(stage.speed,stage_velocity(stage,duration));
    if(stage.snap==0 && stage.crackle==0) {
        if(stage.jerk!=0) {
            const double at=-stage.acceleration/stage.jerk;
            if(at>0 && at<duration)peak=std::max(peak,stage_velocity(stage,at));
        }
    } else {
        Poly acceleration{stage.acceleration,stage.jerk*duration,
            stage.snap*duration*duration/2,stage.crackle*duration*duration*duration/6};
        double scale=0;for(double value:acceleration)scale=std::max(scale,std::abs(value));
        if(scale>0)for(double& value:acceleration)value/=scale;
        for(double at:roots(acceleration))if(at>0 && at<1)
            peak=std::max(peak,stage_velocity(stage,at*duration));
    }
    return peak;
}
bool shaping_speed_fits(const std::vector<mk_time_stage>& context,double bound,mk_timing_report* report) {
    for(const auto& stage:context) {
        const auto peak=raw_stage_peak_speed(stage);
        if(!std::isfinite(peak) || peak>bound) {
            if(report) {report->joint=UINT32_MAX;report->derivative=1;report->value=peak;report->limit=bound;}
            return false;
        }
    }
    return true;
}

long double source_position_at(const AffineShapedWindow& window,long double time,double origin) {
    if(time<0)return origin;
    const auto& source=window.context;
    const auto end=source.back().start_ns+source.back().duration_ns;
    if(time>=end) {
        if(time>end && !window.final)throw std::logic_error("Shaping transport needs future source context");
        return end_s(source.back());
    }
    auto at=std::upper_bound(source.begin(),source.end(),time,
        [](long double value,const mk_time_stage& stage){return value<stage.start_ns;});
    if(at==source.begin())throw std::logic_error("Shaping transport lost its source halo");
    const auto& stage=*std::prev(at);const long double t=(time-stage.start_ns)*1e-9L;
    return stage.start_s+t*(stage.speed+t*(stage.acceleration/2.L+t*(stage.jerk/6.L+
        t*(stage.snap/24.L+t*stage.crackle/120.L))));
}
struct ShapingTransport {std::vector<double> begin,end,guard_begin,guard_end;};
ShapingTransport shaping_transport(const std::vector<mk_path_sample>& samples,const AffineJerkTiming& prepared,
        const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulses,double source_speed) {
    PathProfilePhase profile("affine_shaping_transport");
    std::vector<double> left(samples.size()),right(samples.size());size_t knot=1;
    left.front()=right.front()=samples.front().s;
    auto cursor=AffineJerkCursor{};
    while(!affine_finished(prepared,cursor)) {
        auto window=affine_shaped_window(prepared,cursor,samples.front().s,shaper,budget,impulses);
        for(const auto& stage:window.stages) {
            const double finish=end_s(stage);
            while(knot+1<samples.size() && samples[knot].s<=finish) {
                const auto tau=inverse_stage_time(stage,samples[knot].s);
                const long double time=window.epoch+stage.start_ns+static_cast<long double>(tau)*1e9L;
                left[knot]=std::min(samples[knot].s,static_cast<double>(source_position_at(window,time-shaper.tailNs(),samples.front().s)));
                right[knot]=std::max(samples[knot].s,static_cast<double>(source_position_at(window,time-shaper.firstDelayNs(),samples.front().s)));
                ++knot;
            }
        }
    }
    if(knot+1!=samples.size())throw std::logic_error("Shaping law did not cross every original path knot");
    left.back()=right.back()=samples.back().s;
    ShapingTransport result;
    // Guard one executable clock cell, not a whole impulse window at global V.
    // Actual raw V is checked again before retirement.
    const double guard=source_speed*1e-9;
    for(size_t span=0;span+1<samples.size();++span) {
        const auto lo=std::clamp(left[span],samples.front().s,samples.back().s);
        const auto hi=std::clamp(right[span+1],samples.front().s,samples.back().s);
        result.begin.push_back(lo);result.end.push_back(hi);
        result.guard_begin.push_back(std::max(samples.front().s,std::nextafter(lo-guard,-std::numeric_limits<double>::infinity())));
        result.guard_end.push_back(std::min(samples.back().s,std::nextafter(hi+guard,std::numeric_limits<double>::infinity())));
    }
    return result;
}
std::vector<motionkit::SCurveLimits> shaping_boxes(const std::vector<mk_path_sample>& samples,
        const AffineJerkTiming& original,const std::vector<double>& tolerances,double speed) {
    std::vector<motionkit::SCurveLimits> result;SpanCache cache;
    for(size_t span=0;span+1<samples.size();++span) {
        cache.load(samples,span,tolerances);motionkit::AffinePieceBounds bounds;
        const long double h=samples[span+1].s-samples[span].s;
        for(uint32_t joint=0;joint<samples.front().joint_count;++joint)
            bounds.rows.push_back({path_derivative_bound(cache.poly[joint],1,h),path_derivative_bound(cache.poly[joint],2,h),
                path_derivative_bound(cache.poly[joint],3,h),{original.velocity[joint],original.acceleration[joint],original.jerk[joint]}});
        auto box=bounds.initialEnvelope(original.caps.empty() || original.caps[span]==0 ? speed:std::min(speed,original.caps[span]));
        if(original.clock_reserve) {
            // Shaping transports source phases across neighbouring geometry.
            // Its replacement boxes must retain the publication clock claims,
            // just as they retain the original operating drive claims.
            const auto& reserve=*original.clock_reserve;
            const long double keep=1-reserve.margin-512*std::numeric_limits<double>::epsilon();
            motionkit::SCurvePathEnvelope envelope;
            for(size_t joint=0;joint<bounds.rows.size();++joint) {
                auto d=bounds.rows[joint];
                if(d.first==0 && d.second==0 && d.third==0)continue;
                d.limits={reserve.physical.max_velocity[joint]*keep,
                    reserve.physical.max_acceleration[joint]*keep,reserve.physical.max_jerk[joint]*keep};
                envelope.rows.push_back({d,0,0,reserve.first,reserve.second});
            }
            if(!envelope.fits(box)) {
                long double low=0,high=1;
                auto dilated=[&](long double r) {return motionkit::SCurveLimits{
                    box.velocity*r,box.acceleration*r*r,box.jerk*r*r*r};};
                for(int iteration=0;iteration<80;++iteration) {
                    const auto middle=low+(high-low)/2;
                    if(!(middle>low && middle<high))break;
                    if(envelope.fits(dilated(middle)))low=middle;else high=middle;
                }
                box=dilated(low*(1-128*std::numeric_limits<long double>::epsilon()));
                if(!(low>0) || !envelope.fits(box))throw std::length_error("Shaping clock reserve has no feasible box");
            }
        }
        result.push_back(box);
    }
    return result;
}
bool shaping_source_fits(const AffineJerkTiming& prepared,double origin,const motionkit::ShapingEnvelopeGrid& grid,
        const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulses) {
    PathProfilePhase profile("affine_shaping_source_admission");
    auto cursor=AffineJerkCursor{};size_t span=0;
    auto fits=[](long double value,long double bound){return value<=bound*(1+64*std::numeric_limits<double>::epsilon());};
    while(!affine_finished(prepared,cursor)) {
        const auto phases=affine_window_phases(prepared,cursor,AFFINE_WINDOW_NS-shaper.tailNs(),budget/(impulses+1));
        for(const auto& phase:phases) {
            const auto stage=affine_clock_stage(phase,origin);
            const double finish=end_s(stage);
            while(span+1<grid.bounds.size() && grid.knots[span+1]<stage.start_s)++span;
            for(size_t current=span;current<grid.bounds.size() && grid.knots[current]<=finish;++current) {
                const auto lo=std::max(stage.start_s,grid.knots[current]),hi=std::min(finish,grid.knots[current+1]);
                if(lo>hi)continue;
                const auto t0=inverse_stage_time(stage,lo),t1=inverse_stage_time(stage,hi);
                long double v=std::max(stage_velocity(stage,t0),stage_velocity(stage,t1));
                if(stage.jerk!=0) {const double t=-stage.acceleration/stage.jerk;
                    if(t>t0 && t<t1)v=std::max(v,static_cast<long double>(stage_velocity(stage,t)));}
                const long double a=std::max(std::abs(stage.acceleration+stage.jerk*t0),std::abs(stage.acceleration+stage.jerk*t1));
                const auto& box=grid.bounds[current];
                if(!fits(v,box.velocity) || !fits(a,box.acceleration) || !fits(std::abs(stage.jerk),box.jerk))return false;
            }
        }
    }
    return true;
}
std::unique_ptr<AffineTiming> plan_shaping_boxes(const AffineJerkTiming& original,const motionkit::ShapingEnvelopeGrid& grid) {
    auto result=std::make_unique<AffineTiming>();result->jerk=std::make_unique<AffineJerkTiming>();auto& prepared=*result->jerk;
    for(size_t span=0;span<grid.bounds.size();++span) {
        const auto& box=grid.bounds[span];
        if(!prepared.blocks.empty() && prepared.blocks.back().limits.velocity==box.velocity &&
                prepared.blocks.back().limits.acceleration==box.acceleration && prepared.blocks.back().limits.jerk==box.jerk)
            prepared.blocks.back().distance+=grid.knots[span+1]-grid.knots[span];
        else prepared.blocks.push_back({grid.knots[span+1]-grid.knots[span],box});
    }
    prepared.junctions=motionkit::jerkLimitedJunctionSpeeds(prepared.blocks,0,0);
    for(const auto& block:prepared.blocks)prepared.profile_controls.push_back(block.limits);
    prepared.velocity=original.velocity;prepared.acceleration=original.acceleration;prepared.jerk=original.jerk;prepared.caps=original.caps;
    prepared.clock_reserve=original.clock_reserve;
    return result;
}
std::unique_ptr<AffineTiming> prepare_joint_shaping(const std::vector<mk_path_sample>& samples,const AffineJerkTiming& original,
        const std::vector<double>& tolerances,const motionkit::PathTimeShaper& shaper,size_t budget,size_t impulses,
        double source_speed,uint32_t passes) {
    auto candidate=std::make_unique<AffineTiming>();candidate->jerk=std::make_unique<AffineJerkTiming>(original);
    if(shaper.firstDelayNs()==shaper.tailNs())return candidate; // exact shift needs no joint transport refinement
    const auto boxes=shaping_boxes(samples,original,tolerances,source_speed);
    std::vector<double> knots;for(const auto& point:samples)knots.push_back(point.s);
    std::vector<double> retained_begin,retained_end;
    for(uint32_t pass=0;pass<passes;++pass) {
        const auto transport=shaping_transport(samples,*candidate->jerk,shaper,budget,impulses,source_speed);
        const auto required=motionkit::shapingEnvelopeGrid(knots,boxes,transport.begin,transport.end);
        const bool fits=shaping_source_fits(*candidate->jerk,samples.front().s,required,shaper,budget,impulses);
        if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,"PROCESS_SHAPING_REFINEMENT pass=%u fits=%u blocks=%zu\n",pass,fits,candidate->jerk->blocks.size());
        if(fits)return candidate;
        if(retained_begin.empty()) {retained_begin=transport.guard_begin;retained_end=transport.guard_end;}
        else for(size_t i=0;i<retained_begin.size();++i) {
            retained_begin[i]=std::min(retained_begin[i],transport.guard_begin[i]);
            retained_end[i]=std::max(retained_end[i],transport.guard_end[i]);
        }
        if(pass+1<passes)candidate=plan_shaping_boxes(original,motionkit::shapingEnvelopeGrid(knots,boxes,retained_begin,retained_end));
    }
    throw std::length_error("Joint-aware shaping refinement budget exhausted");
}

// A monotone polynomial stage crosses each authored distance knot once. Check
// velocity at both sides of every crossing and at all interior extrema, rather
// than assuming a lagged scalar law still obeys the source's local feed caps.
bool affine_feed_caps(const std::vector<mk_path_sample>& samples,const std::vector<double>& caps,
        const std::vector<mk_time_stage>& stages,mk_timing_report* report) {
    if(caps.empty())return true;
    for(const auto& stage:stages) {
        const double duration=stage.duration_ns*1e-9;
        Poly acceleration{stage.acceleration,stage.jerk*duration,
            stage.snap*duration*duration/2,stage.crackle*duration*duration*duration/6};
        double scale=0;for(double value:acceleration)scale=std::max(scale,std::abs(value));
        if(scale>0)for(double& value:acceleration)value/=scale;
        const auto stationary=roots(acceleration);
        const double finish=end_s(stage);
        auto at=std::lower_bound(samples.begin(),samples.end(),stage.start_s,
            [](const mk_path_sample& point,double value){return point.s<value;});
        size_t span=at==samples.begin()?0:static_cast<size_t>(at-samples.begin()-1);
        for(;span<caps.size() && samples[span].s<=finish;++span) {
            const double cap=caps[span];if(cap==0)continue;
            const double begin=std::max(stage.start_s,samples[span].s);
            const double end=std::min(finish,samples[span+1].s);
            if(begin>end)continue;
            const double lo=inverse_stage_time(stage,begin),hi=inverse_stage_time(stage,end);
            double maximum=std::max(stage_velocity(stage,lo),stage_velocity(stage,hi));
            for(double root:stationary)if(root*duration>=lo && root*duration<=hi)
                maximum=std::max(maximum,stage_velocity(stage,root*duration));
            const double magnitude=std::abs(stage.speed)+duration*(std::abs(stage.acceleration)+
                duration*(std::abs(stage.jerk)/2+duration*(std::abs(stage.snap)/6+duration*std::abs(stage.crackle)/24)));
            const double roundoff=64*std::numeric_limits<double>::epsilon()*std::max(cap,magnitude);
            if(!std::isfinite(maximum) || maximum>cap+roundoff) {
                if(report) {report->joint=UINT32_MAX;report->derivative=1;
                    report->value=maximum;report->limit=cap;}
                return false;
            }
        }
    }
    return true;
}

// A feed revision need not regenerate a first block that already obeys its
// new cap and reaches the same future junction. Retain its clocked raw phases;
// ordinary lowering and the complete continuation certificate still own output.
// Endpoint comparisons only select a candidate within the existing one-tick
// clock allocation. They do not admit a trajectory or relax physical limits.
bool retained_feed_prefix(const PathSourceContext& source,int64_t anchor,double target_s,double target_v,
        const motionkit::SCurveLimits& admission,const std::vector<double>& caps,
        uint32_t budget,std::vector<mk_time_stage>& result) {
    if(source.raw.empty() || target_s> end_s(source.raw.back()))return false;
    double seconds=0;
    if(!inverse_time(source.raw,target_s,seconds) || !std::isfinite(seconds) ||
            seconds<0 || seconds>=static_cast<double>(INT64_MAX)/1e9)return false;
    const int64_t finish=std::llround(seconds*1e9);
    if(finish<=anchor || finish>source.raw.back().start_ns+source.raw.back().duration_ns)return false;
    std::vector<mk_time_stage> candidate;
    for(const auto& original:source.raw) {
        const int64_t begin=std::max(anchor,original.start_ns),
            end=std::min(finish,original.start_ns+original.duration_ns);
        if(begin>=end)continue;
        if(original.snap!=0 || original.crackle!=0 || candidate.size()==budget)return false;
        auto stage=original;
        stage.start_ns=begin-anchor;stage.duration_ns=end-begin;
        stage.start_s=stage_s(original,begin);stage.speed=stage_speed(original,begin);
        stage.acceleration=stage_acceleration(original,begin);
        if(raw_stage_peak_speed(stage)>admission.velocity ||
                std::max(std::abs(stage.acceleration),std::abs(stage_acceleration(stage,stage.start_ns+stage.duration_ns)))>
                    admission.acceleration || std::abs(stage.jerk)>admission.jerk)return false;
        candidate.push_back(stage);
    }
    if(candidate.empty() || candidate.back().start_ns+candidate.back().duration_ns!=finish-anchor ||
            !valid_law(candidate.data(),candidate.size()))return false;
    const auto& last=candidate.back();
    const double rounding=64*std::numeric_limits<double>::epsilon();
    const double position_scale=std::max(1.,std::abs(target_s));
    const double position_tolerance=std::min(1e-10*position_scale,
        static_cast<double>(1e-9L*admission.velocity)+rounding*position_scale);
    const double velocity_tolerance=std::min(1e-9*std::max(1.,std::abs(target_v)),
        static_cast<double>(1e-9L*admission.acceleration)+rounding*static_cast<double>(admission.velocity));
    const double acceleration_tolerance=static_cast<double>(1e-9L*admission.jerk)+
        rounding*static_cast<double>(admission.acceleration);
    if(std::abs(end_s(last)-target_s)>position_tolerance ||
            std::abs(stage_speed(last,finish-anchor)-target_v)>velocity_tolerance ||
            std::abs(stage_acceleration(last,finish-anchor))>acceleration_tolerance ||
            !affine_feed_caps(*source.envelope->geometry,caps,candidate,nullptr))return false;
    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
        "PROCESS_AFFINE_RETIME retained_first_block=1 stages=%zu seconds=%.17g\n",
        candidate.size(),(finish-anchor)*1e-9);
    if(std::getenv("PROCESS_PATH_PROFILE"))for(const auto& interval:source.envelope->generating) {
        if(interval.end<=candidate.front().start_s || interval.begin>=target_s)continue;
        const auto& control=source_generating_controls(source,(interval.begin+interval.end)/2);
        std::fprintf(stderr,"PROCESS_AFFINE_RETAINED_GENERATION begin=%.17Lg end=%.17Lg V=%.17Lg A=%.17Lg J=%.17Lg\n",
            interval.begin,interval.end,control.velocity,control.acceleration,control.jerk);
    }
    result=std::move(candidate);return true;
}

// Cheap source-jet rejection at scalar/geometric boundaries and bracketed
// stationary points. Endpoint-only probes miss interior curvature peaks and
// send infeasible source laws through futile interpolation refinements. Passing
// these bounded probes is not a certificate; continuous lowering owns admission.
bool stop_source_jerk_probes_fit(const std::vector<mk_path_sample>& geometry,
        const std::vector<mk_time_stage>& stages,const std::vector<double>& limits,
        const std::vector<double>& tolerances) {
    for(const auto& stage:stages) {
        // Probe inside each phase, so a clock-rounded geometry/jerk seam cannot
        // be mistaken for a longer physical violation. Short cells still go
        // through the full continuous certifier with its unchanged allocation.
        if(stage.duration_ns<=4)continue;
        const double duration=stage.duration_ns*1e-9,begin=stage.start_s,finish=end_s(stage);
        auto right=std::upper_bound(geometry.begin(),geometry.end(),begin,
            [](double s,const mk_path_sample& point){return s<point.s;});
        if(right==geometry.begin())right=geometry.begin()+1;
        if(right==geometry.end())right=std::prev(geometry.end());
        for(;right!=geometry.end();++right) {
            const auto& left=*std::prev(right);const double h=right->s-left.s;
            const double lo=left.s>begin?inverse_stage_time(stage,left.s)+2e-9:2e-9,
                hi=right->s<finish?inverse_stage_time(stage,right->s)-2e-9:duration-2e-9;
            // A geometric fragment shorter than four ticks has no interior
            // probe here. Its acceleration variation still goes through the
            // explicit clock-step policy in the ordinary continuous certifier.
            if(lo<=hi)for(uint32_t joint=0;joint<left.joint_count;++joint) {
                std::array<std::array<long double,5>,4> coefficients{};
                Small line{};
                if(affine_span(left,*right,joint,line,tolerances[joint]))coefficients[0][0]=left.first[joint];
                else {
                    const auto q=path_poly(left,*right,joint);
                    long double scale=1;
                    for(int order=1;order<=4;++order) {
                        scale*=h;
                        for(int power=order;power<=5;++power) {
                            long double value=q[power];
                            for(int n=0;n<order;++n)value*=power-n;
                            coefficients[order-1][power-order]=value/scale;
                        }
                    }
                }
                long double witness_time=0,witness_distance=0,witness_value=0;
                const auto fits=motionkit::pathJerkProbesFit(limits[joint]*(1+1e-6L),[&](long double fraction) {
                    const long double time=lo+fraction*(hi-lo),
                        travel=time*(stage.speed+time*(stage.acceleration/2+time*(stage.jerk/6+
                            time*(stage.snap/24+time*stage.crackle/120)))),
                        x=(static_cast<long double>(stage.start_s)-left.s+travel)/h,
                        v=stage.speed+time*(stage.acceleration+time*(stage.jerk/2+
                            time*(stage.snap/6+time*stage.crackle/24))),
                        a=stage.acceleration+time*(stage.jerk+time*(stage.snap/2+time*stage.crackle/6)),
                        j=stage.jerk+time*(stage.snap+time*stage.crackle/2),snap=stage.snap+time*stage.crackle;
                    long double jets[4]{};
                    for(int order=1;order<=4;++order)for(int power=5-order;power>=0;--power)
                        jets[order-1]=jets[order-1]*x+coefficients[order-1][power];
                    const auto value=jets[0]*j+3*jets[1]*v*a+jets[2]*v*v*v;
                    // Differentiate the factored chain rule; never expand a
                    // high-degree position/time composition just to find a peak.
                    const auto derivative=jets[0]*snap+4*jets[1]*v*j+3*jets[1]*a*a+
                        6*jets[2]*v*v*a+jets[3]*v*v*v*v;
                    witness_time=time;witness_distance=left.s+x*h;witness_value=value;
                    return motionkit::PathJerkJet{value,derivative};
                });
                // Rejection uses the ordinary certifier's maximum comparison
                // allowance. Passing still requires its continuous certificate.
                if(!fits) {
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_PATH_STOP_SOURCE_REJECT joint=%u phase=%lld tau=%.17Lg s=%.17Lg value=%.17Lg limit=%.17g\n",
                        joint,static_cast<long long>(stage.start_ns),witness_time,witness_distance,
                        std::abs(witness_value),limits[joint]);
                    return false;
                }
            }
            if(right->s>=finish)break;
        }
    }
    return true;
}

// All affine time-law transforms re-enter this one lowering/certification owner.
// In particular, scalar shaping may introduce snap/crackle; neither admission
// nor binding diagnostics may silently treat its stages as cubic S-curves.
std::unique_ptr<AffineTiming> lower_affine_time_stages(const std::vector<mk_path_sample>& samples,
        const AffineJerkTiming& prepared,std::vector<mk_time_stage> stages,
        const std::vector<double>& tolerances,const mk_limits& position_limits,
        const mk_trajectory_state* initial_state=nullptr,int64_t initial_support_ns=0,
        long double* initial_jerk_scale=nullptr) {
    if(initial_jerk_scale)*initial_jerk_scale=1;
    const auto& a=samples.front();
    const auto* velocity=prepared.velocity.data();const auto* acceleration=prepared.acceleration.data();
    const auto* jerk=prepared.jerk.data();const auto* caps=prepared.caps.data();
    const size_t cap_count=prepared.caps.size();
    auto result=std::make_unique<AffineTiming>();
    result->stages=std::move(stages);
    const char* profiling=std::getenv("PROCESS_PATH_PROFILE");
    const bool profile=profiling && std::strcmp(profiling,"1")==0;
    NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> law;
    const auto law_status=mk_time_law_create(result->stages.data(),result->stages.size(),&law.value);
    if(law_status!=MK_OK) {
        if(profile)std::fprintf(stderr,"PROCESS_AFFINE_FAILURE law status=%d stages=%zu\n",law_status,result->stages.size());
        if(profile)for(size_t i=0;i<result->stages.size();++i) {
            auto local=result->stages[i];local.start_ns=0;
            bool bad=!valid_law(&local,1),seam=false;
            if(!bad && i) {
                mk_time_stage pair[]{result->stages[i-1],result->stages[i]};
                pair[0].start_ns=0;pair[1].start_ns=pair[0].duration_ns;
                seam=!valid_law(pair,2);
            }
            if(bad || seam) {
                const auto& stage=result->stages[i];
                std::fprintf(stderr,"PROCESS_AFFINE_INVALID_LAW index=%zu seam=%d start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g end_v=%.17g travel=%.17g\n",
                    i,seam,static_cast<long long>(stage.start_ns),static_cast<long long>(stage.duration_ns),
                    stage.start_s,stage.speed,stage.acceleration,stage.jerk,
                    stage_speed(stage,stage.start_ns+stage.duration_ns),stage_travel(stage,stage.duration_ns*1e-9));
                if(i) {
                    const auto& before=result->stages[i-1];
                    std::fprintf(stderr,"PROCESS_AFFINE_INVALID_LAW_PREVIOUS start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g delta_s=%.17g delta_v=%.17g\n",
                        static_cast<long long>(before.start_ns),static_cast<long long>(before.duration_ns),
                        before.start_s,before.speed,before.acceleration,before.jerk,
                        stage.start_s-end_s(before),stage.speed-stage_speed(before,stage.start_ns));
                }
                break;
            }
        }
        return {};
    }
    mk_limits physical{};physical.struct_size=sizeof(physical);physical.joint_count=a.joint_count;
    copy_lowering_claims(&position_limits,physical);
    for(uint32_t joint=0;joint<a.joint_count;++joint) {
        physical.derivative_claimed[joint]=7;physical.max_velocity[joint]=velocity[joint];
        physical.max_acceleration[joint]=acceleration[joint];physical.max_jerk[joint]=jerk[joint];
    }
    const auto lower_status=lower_path_samples(samples,result->stages,tolerances,&result->trajectory.value,true,&physical,initial_state,initial_support_ns,initial_jerk_scale);
    if(lower_status!=MK_OK) {
        if(profile)std::fprintf(stderr,"PROCESS_AFFINE_FAILURE lowering status=%d stages=%zu samples=%zu\n",
            lower_status,result->stages.size(),samples.size());
        return {};
    }
    mk_validation_report report{};report.struct_size=sizeof(report);
    if(mk_validate(result->trajectory.value,&physical,&report)!=MK_OK ||
        report.checks[MK_CHECK_POSITION].status==MK_CHECK_FAILED) return {};
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        if(report.checks[check].status!=MK_CHECK_PASSED) {
            const auto& failed=report.checks[check];
            if(profile)std::fprintf(stderr,"PROCESS_AFFINE_FAILURE certificate check=%d status=%u joint=%u value=%.17g limit=%.17g time=%.17g\n",
                check,failed.status,failed.joint,failed.value,failed.limit,failed.time_seconds);
            if(profile && failed.joint<a.joint_count) {
                const auto tick=std::llround(failed.time_seconds*1e9);
                std::fprintf(stderr,"PROCESS_AFFINE_SEAM derivative=%u tolerance=%.17g\n",failed.derivative_order,failed.tolerance);
                uint32_t count=0;mk_trajectory_segment_count(result->trajectory.value,&count);
                for(uint32_t index=0;index<count;++index) {
                    mk_segment segment{};segment.struct_size=sizeof(segment);
                    mk_trajectory_get_segment(result->trajectory.value,index,&segment);
                    if(segment.t0_ns<=tick && segment.t0_ns+segment.duration_ns>=tick) {
                        const auto& c=segment.coefficients[failed.joint].value;
                        std::fprintf(stderr,"PROCESS_AFFINE_SEAM segment=%u start=%lld duration=%lld degree=%u c=[%.17g,%.17g,%.17g,%.17g,%.17g,%.17g]\n",
                            index,static_cast<long long>(segment.t0_ns),static_cast<long long>(segment.duration_ns),segment.degree,c[0],c[1],c[2],c[3],c[4],c[5]);
                    }
                }
                for(size_t index=0;index<result->stages.size();++index) {
                    const auto& stage=result->stages[index];
                    if(stage.start_ns<=tick && stage.start_ns+stage.duration_ns>=tick)
                        std::fprintf(stderr,"PROCESS_AFFINE_SEAM stage=%zu start=%lld duration=%lld s=%.17g v=%.17g a=%.17g j=%.17g\n",
                            index,static_cast<long long>(stage.start_ns),static_cast<long long>(stage.duration_ns),stage.start_s,stage.speed,stage.acceleration,stage.jerk);
                }
                for(int delta=0;delta<2 && tick<=INT64_MAX-delta;++delta) {
                    const int64_t probe=tick+delta;
                for(const auto& stage:result->stages)if(stage.start_ns<=probe && stage.start_ns+stage.duration_ns>=probe) {
                    const long double tau=(probe-stage.start_ns)*1e-9L;
                    const long double distance=stage.start_s+tau*(stage.speed+tau*(stage.acceleration/2.L+
                        tau*(stage.jerk/6.L+tau*(stage.snap/24.L+tau*stage.crackle/120.L))));
                    const long double v=stage.speed+tau*(stage.acceleration+tau*(stage.jerk/2.L+
                        tau*(stage.snap/6.L+tau*stage.crackle/24.L)));
                    const long double acc=stage.acceleration+tau*(stage.jerk+tau*(stage.snap/2.L+tau*stage.crackle/6.L));
                    const long double j=stage.jerk+tau*(stage.snap+tau*stage.crackle/2.L);
                    auto at=std::upper_bound(samples.begin(),samples.end(),distance,
                        [](long double value,const mk_path_sample& point){return value<point.s;});
                    const size_t center=std::min(samples.size()-2,at==samples.begin()?size_t(0):static_cast<size_t>(at-samples.begin()-1));
                    for(size_t span=center?center-1:0;span<std::min(samples.size()-1,center+2);++span) {
                        SpanCache exact;exact.load(samples,span,tolerances);
                        const auto& q=exact.poly[failed.joint];
                        const long double h=samples[span+1].s-samples[span].s;
                        const long double x=(distance-samples[span].s)/h;
                        long double derivative[4]{};
                        for(int order=1;order<=3;++order) {
                            for(int power=q.n-1;power>=order;--power) {
                                long double factor=1;for(int k=0;k<order;++k)factor*=power-k;
                                derivative[order]=derivative[order]*x+factor*q.c[power];
                            }
                            derivative[order]/=std::pow(h,order);
                        }
                        std::fprintf(stderr,"PROCESS_AFFINE_CHAIN tick=%lld active=%u span=%zu s0=%.17g s1=%.17g s=%.21Lg x=%.21Lg v=%.21Lg a=%.21Lg j=%.21Lg q1=%.21Lg q2=%.21Lg q3=%.21Lg joint_j=%.21Lg crossing_ns=%.21Lg\n",
                            static_cast<long long>(probe),static_cast<unsigned>(span==center),span,samples[span].s,samples[span+1].s,distance,x,v,acc,j,
                            derivative[1],derivative[2],derivative[3],
                            derivative[1]*j+3*derivative[2]*v*acc+derivative[3]*v*v*v,
                            stage.start_ns+static_cast<long double>(inverse_stage_time(stage,samples[span+1].s))*1e9L);
                    }
                }
                }
            }
            return {};
        }
    if(prepared.clock_reserve) {
        // Re-prove the actual lowered rows, including scalar shaping and
        // representation error. A planning envelope is never a substitute
        // for publication admission of the emitted coefficients.
        const auto& reserve=*prepared.clock_reserve;
        const long double keep=1-reserve.margin-512*std::numeric_limits<double>::epsilon();
        uint32_t count=0;
        if(mk_trajectory_segment_count(result->trajectory.value,&count)!=MK_OK)return {};
        for(uint32_t index=0;index<count;++index) {
            mk_segment segment{};segment.struct_size=sizeof(segment);
            motionkit::SegmentDerivativeBounds bounds;
            if(mk_trajectory_get_segment(result->trajectory.value,index,&segment)!=MK_OK ||
                    !motionkit::bound_segment_derivatives(segment,bounds))return {};
            for(uint32_t joint=0;joint<a.joint_count;++joint) {
                const auto& b=bounds[joint];
                if(b[0]==0 && b[1]==0 && b[2]==0)continue;
                if((reserve.physical.derivative_claimed[joint]&7)!=7)return {};
                const auto roundoff=1+128*std::numeric_limits<long double>::epsilon();
                const auto acceleration=(b[1]+reserve.first*b[0])*roundoff,
                    jerk=(b[2]+3*reserve.first*b[1]+reserve.second*b[0])*roundoff;
                if(b[0]>reserve.physical.max_velocity[joint]*keep ||
                        acceleration>reserve.physical.max_acceleration[joint]*keep ||
                        jerk>reserve.physical.max_jerk[joint]*keep) {
                    if(profile)std::fprintf(stderr,
                        "PROCESS_PATH_CLOCK_RESERVE_REFUSAL segment=%u joint=%u duration_ns=%lld V=%.17Lg A=%.17Lg J=%.17Lg sourceA=%.17Lg sourceJ=%.17Lg physicalV=%.17g physicalA=%.17g physicalJ=%.17g keep=%.17Lg first=%.17g second=%.17g\n",
                        index,joint,static_cast<long long>(segment.duration_ns),b[0],acceleration,jerk,b[1],b[2],
                        reserve.physical.max_velocity[joint],reserve.physical.max_acceleration[joint],reserve.physical.max_jerk[joint],
                        keep,reserve.first,reserve.second);
                    if(profile) {
                        const auto& c=segment.coefficients[joint].value;
                        std::fprintf(stderr,"PROCESS_PATH_CLOCK_RESERVE_POLYNOMIAL start_ns=%lld degree=%u c=[%.17g,%.17g,%.17g,%.17g,%.17g,%.17g]\n",
                            static_cast<long long>(segment.t0_ns),segment.degree,c[0],c[1],c[2],c[3],c[4],c[5]);
                    }
                    return {};
                }
            }
        }
    }
    SpanCache bindings_cache;
    for(size_t index=0;index<result->stages.size();++index) {
        const auto& stage=result->stages[index];
        const long double t=stage.duration_ns*0.5e-9L;
        const long double v=stage_velocity(stage,t);
        const long double acc=stage.acceleration+t*(stage.jerk+t*(stage.snap/2.L+t*stage.crackle/6.L));
        const long double path_jerk=stage.jerk+t*(stage.snap+t*stage.crackle/2.L);
        const double position=stage_distance(stage,t);
        auto at=std::upper_bound(samples.begin(),samples.end(),position,
            [](double distance,const mk_path_sample& sample){return distance<sample.s;});
        const size_t span=std::min(samples.size()-2,at==samples.begin() ? size_t(0) : static_cast<size_t>(at-samples.begin()-1));
        const double cap=cap_count ? caps[span] : 0;
        double ratio=cap>0 ? std::abs(v)/cap : -1;
        mk_timing_binding binding{};binding.struct_size=sizeof(binding);binding.stage_index=index;
        binding.kind=MK_TIMING_BINDING_FEED_CAP;binding.joint=UINT32_MAX;binding.limit=cap;
        if(bindings_cache.index!=span) bindings_cache.load(samples,span,tolerances);
        for(uint32_t joint=0;joint<a.joint_count;++joint) {
            const auto& polynomial=bindings_cache.poly[joint];
            const double length=samples[span+1].s-samples[span].s,x=(position-samples[span].s)/length;
            const auto state=small_state(polynomial,length,x);
            double third=0;
            for(int power=polynomial.n-1;power>=3;--power)
                third=third*x+power*(power-1)*(power-2)*polynomial.c[power];
            third/=length*length*length;
            const long double measures[]={std::abs(state.first*v)/velocity[joint],
                std::abs(state.first*acc+state.second*v*v)/acceleration[joint],
                std::abs(state.first*path_jerk+3*state.second*v*acc+third*v*v*v)/jerk[joint]};
            const uint32_t kinds[]={MK_TIMING_BINDING_JOINT_VELOCITY,MK_TIMING_BINDING_JOINT_ACCELERATION,MK_TIMING_BINDING_JOINT_JERK};
            const double values[]={velocity[joint],acceleration[joint],jerk[joint]};
            for(int derivative=0;derivative<3;++derivative) if(measures[derivative]>ratio) {
                ratio=measures[derivative];binding.kind=kinds[derivative];binding.joint=joint;binding.limit=values[derivative];
            }
        }
        result->bindings.push_back(binding);
    }
    return result;
}
std::unique_ptr<AffineTiming> lower_affine_jerk_window(const std::vector<mk_path_sample>& samples,
        const AffineJerkTiming& prepared,const std::vector<motionkit::ClockSCurveSegment>& phases,
        const std::vector<double>& tolerances,const mk_limits& position_limits) {
    std::vector<mk_time_stage> stages;
    stages.reserve(phases.size());
    for(const auto& phase:phases)stages.push_back(affine_clock_stage(phase,samples.front().s));
    return lower_affine_time_stages(samples,prepared,std::move(stages),tolerances,position_limits);
}

struct PathTimingStream {
    std::mutex access;
    // Resume clips only the timing domain. Production lowering and all later
    // retained stops still use the original immutable joint-distance curve.
    std::shared_ptr<const std::vector<mk_path_sample>> lowering_geometry;
    std::unique_ptr<AffineJerkTiming> lowering_physical;
    std::shared_ptr<const std::vector<mk_path_sample>> samples;
    std::vector<double> velocity, acceleration;
    std::unique_ptr<PreparedTimingPath> prepared;
    std::unique_ptr<AffineTiming> affine;
    std::shared_ptr<const FastTimingRevision> fast_revision;
    std::unique_ptr<motionkit::WindowTimingStream> queue;
    std::unique_ptr<PathProfileSlice> head_slice;
    std::shared_ptr<const motionkit::ClockProfileCursor> clock;
    double start_speed, end_speed;
    std::vector<double> lowering_tolerances;
    mk_limits position_limits{};
    uint32_t require_feasible_path;
    std::shared_ptr<const motionkit::PathTimeShaper> shaper;
    std::shared_ptr<const PathSourceEnvelope> source_envelope;
    std::optional<std::vector<double>> authored_caps;
    std::optional<motionkit::SCurveLimits> first_block_admission;
    std::vector<PathGeneratingInterval> retained_generating;
    std::optional<mk_trajectory_state> initial_state;
    int64_t initial_support_ns=0;
    std::shared_ptr<const std::vector<double>> admission_caps;
    // Only a true final Ruckig rest target rounded to the executor clock may
    // authorize its half-tick Taylor remainder when extending a shaping tail.
    bool clocked_final_rest=false;
    size_t shaping_stage_budget=0,shaping_impulse_count=0;
    uint32_t shaping_refinement_passes=0;
    size_t resume_stage_budget=WINDOW_NODES;
    double shaping_source_speed_bound=0;
    bool started=false;
    size_t capacity, head = 0, next = 0;
};
struct PathTimingPreview {
    std::optional<motionkit::WindowTimingStream::Preview> token;
    size_t window;
    std::shared_ptr<const motionkit::ClockProfileCursor> clock;
    std::shared_ptr<const FastTimingRevision> fast_revision;
    std::optional<AffineJerkCursor> jerk_cursor;
};
std::unordered_map<uint32_t, std::shared_ptr<PathTimingStream>> timing_streams;
std::unordered_map<uint32_t, std::shared_ptr<PathTimingPreview>> timing_previews;
uint32_t next_timing_stream = 1, next_timing_preview = 1;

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
} // namespace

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

mk_result MK_CALL mk_affine_lowering_budgets(const double* inverse,const double* forward,
        uint32_t coefficient_count,double cartesian,double auxiliary,
        double* out_tolerances,uint32_t joint_count) {
    if(!inverse || !forward || !out_tolerances || joint_count==0 || joint_count>MK_MAX_JOINTS ||
            coefficient_count!=3*joint_count) return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::vector<std::array<double,3>> a(joint_count),b(joint_count);
        for(uint32_t joint=0;joint<joint_count;++joint)for(uint32_t axis=0;axis<3;++axis) {
            a[joint][axis]=inverse[3*joint+axis];b[joint][axis]=forward[3*joint+axis];
        }
        const auto budgets=motionkit::affineLoweringBudgets(a,b,cartesian,auxiliary);
        std::copy(budgets.begin(),budgets.end(),out_tolerances);
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::invalid_argument&) {return MK_ERROR_INVALID_ARGUMENT;}
}

mk_result MK_CALL mk_path_timing_stream_create(mk_path_handle path,
        const mk_limits* requested,uint32_t method,
        const double* caps,uint32_t cap_count,double start_speed,double end_speed,
        const double* tolerances,uint32_t tolerance_count,uint32_t require_feasible,uint32_t capacity,
        const mk_path_clock_reserve* clock_reserve,
        mk_path_timing_stream_handle* out_stream) {
    if (!out_stream) return MK_ERROR_INVALID_ARGUMENT;
    out_stream->id = 0;
    if(!requested || requested->struct_size<sizeof(mk_limits))return MK_ERROR_INVALID_ARGUMENT;
    const auto joint_count=requested->joint_count;
    const auto* velocity=requested->max_velocity;const auto* acceleration=requested->max_acceleration;
    const auto* jerk=requested->max_jerk;
    if (joint_count==0 || joint_count>MK_MAX_JOINTS || method>MK_PATH_TIMING_AFFINE_JERK)
        return MK_ERROR_INVALID_ARGUMENT;
    for(uint32_t joint=0;joint<joint_count;++joint) {
        const auto claims=requested->derivative_claimed[joint];
        if((claims&3)!=3 || (method==MK_PATH_TIMING_AFFINE_JERK &&
            ((claims&4)==0 || !std::isfinite(jerk[joint]) || jerk[joint]<=0)))return MK_ERROR_INVALID_ARGUMENT;
    }
    if(clock_reserve) {
        if(method!=MK_PATH_TIMING_AFFINE_JERK)return MK_ERROR_UNSUPPORTED;
        const auto& physical=clock_reserve->physical;
        if(clock_reserve->struct_size<sizeof(mk_path_clock_reserve) ||
                physical.struct_size<sizeof(mk_limits) || physical.joint_count!=joint_count ||
                !std::isfinite(clock_reserve->first) || clock_reserve->first<0 ||
                !std::isfinite(clock_reserve->second) || clock_reserve->second<0 ||
                !std::isfinite(clock_reserve->margin) || clock_reserve->margin<0 ||
                clock_reserve->margin>=1-512*std::numeric_limits<double>::epsilon())return MK_ERROR_INVALID_ARGUMENT;
        for(uint32_t joint=0;joint<joint_count;++joint)
            if(((physical.derivative_claimed[joint]&1) &&
                    (!std::isfinite(physical.max_velocity[joint]) || physical.max_velocity[joint]<0)) ||
                    ((physical.derivative_claimed[joint]&2) &&
                    (!std::isfinite(physical.max_acceleration[joint]) || physical.max_acceleration[joint]<0)) ||
                    ((physical.derivative_claimed[joint]&4) &&
                    (!std::isfinite(physical.max_jerk[joint]) || physical.max_jerk[joint]<0)))
                return MK_ERROR_INVALID_ARGUMENT;
    }
    if(!tolerances || tolerance_count!=joint_count) return MK_ERROR_INVALID_ARGUMENT;
    for(uint32_t joint=0;joint<joint_count;++joint)
        if(!std::isfinite(tolerances[joint]) || tolerances[joint]<=0) return MK_ERROR_INVALID_ARGUMENT;
    if (!capacity || require_feasible > 1 ||
            !std::isfinite(start_speed * start_speed) || !std::isfinite(end_speed * end_speed) ||
            start_speed * start_speed > MAX_PATH_SQUARED_SPEED || end_speed * end_speed > MAX_PATH_SQUARED_SPEED)
        return MK_ERROR_INVALID_ARGUMENT;
    try {
        auto stream = std::make_shared<PathTimingStream>();
        {
            std::lock_guard lock(mutex);
            const auto found = paths.find(path.id);
            if (found == paths.end()) return MK_ERROR_INVALID_HANDLE;
            stream->samples = found->second;
        }
        if (!valid_timing_request(*stream->samples, velocity, acceleration, joint_count,
                caps, cap_count, start_speed, end_speed)) return MK_ERROR_INVALID_ARGUMENT;
        stream->velocity.assign(velocity, velocity + joint_count);
        stream->acceleration.assign(acceleration, acceleration + joint_count);
        stream->lowering_tolerances.assign(tolerances,tolerances+tolerance_count);
        stream->position_limits.struct_size=sizeof(mk_limits);stream->position_limits.joint_count=joint_count;
        stream->position_limits.executor_time_resolution_ns=requested->executor_time_resolution_ns;
        stream->position_limits.jerk_clock_step_window_ns=requested->jerk_clock_step_window_ns;
        std::copy_n(requested->acceleration_step_allocation,requested->joint_count,
            stream->position_limits.acceleration_step_allocation);
        for(uint32_t joint=0;joint<joint_count;++joint)if(requested->position_claimed[joint]) {
            const auto lo=requested->position_lower[joint],hi=requested->position_upper[joint];
            if(!std::isfinite(lo) || !std::isfinite(hi) || lo>hi)return MK_ERROR_INVALID_ARGUMENT;
            stream->position_limits.position_claimed[joint]=1;
            // Admit the true whole-path start once. Candidate subintervals and
            // later windows must never widen the bound around their own starts.
            double admitted_lower=0,admitted_upper=0;
            if(mk_limits_admit_start(requested,joint,stream->samples->front().position[joint],
                    requested->position_start_tolerance[joint],&admitted_lower,&admitted_upper)!=MK_OK)
                return MK_ERROR_INVALID_ARGUMENT;
            stream->position_limits.position_lower[joint]=admitted_lower;
            stream->position_limits.position_upper[joint]=admitted_upper;
        }
        if(method==MK_PATH_TIMING_AFFINE_JERK) {
            stream->affine=prepare_affine_jerk(*stream->samples,velocity,acceleration,jerk,caps,cap_count,
                start_speed,end_speed,stream->lowering_tolerances,clock_reserve);
            if(!stream->affine) return MK_ERROR_LIMIT;
            // Preserve the shared API's moving-final-state budget rule. A dry
            // bounded cursor counts only as far as the caller's queue permits;
            // no lowered future trajectories are retained.
            if(end_speed>0) {
                auto preview=stream->affine->jerk->cursor;
                uint32_t windows=0;
                while(!affine_finished(*stream->affine->jerk,preview)) {
                    affine_window_phases(*stream->affine->jerk,preview);
                    if(++windows>capacity) return MK_ERROR_LIMIT;
                }
            }
        } else stream->affine=prepare_stopped_affine(*stream->samples,velocity,acceleration,caps,cap_count,
            start_speed,end_speed,stream->lowering_tolerances,stream->position_limits);
        if (!stream->affine) {
            stream->prepared = std::make_unique<PreparedTimingPath>(*stream->samples, velocity, acceleration,
                joint_count, caps, cap_count, start_speed > 0 || end_speed > 0, false,
                nullptr, true);
            if (end_speed > 0 && stream->prepared->window_first.size() > capacity) return MK_ERROR_LIMIT;
            stream->queue = std::make_unique<motionkit::WindowTimingStream>(start_speed * start_speed,
                capacity, MAX_PATH_SQUARED_SPEED);
        }
        stream->capacity = capacity; stream->start_speed = start_speed; stream->end_speed = end_speed;
        stream->require_feasible_path = require_feasible;
        std::lock_guard lock(mutex);
        while (!next_timing_stream || timing_streams.count(next_timing_stream)) ++next_timing_stream;
        const uint32_t id = next_timing_stream++;
        timing_streams.emplace(id, std::move(stream));
        out_stream->id = id;
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (...) { return MK_ERROR_GENERATION; }
}
mk_result MK_CALL mk_path_timing_stream_set_shaper(mk_path_timing_stream_handle handle,
        const double* delays,const double* amplitudes,uint32_t impulse_count,uint32_t max_stage_count,uint32_t max_refinement_passes) {
    std::shared_ptr<PathTimingStream> stream;
    {std::lock_guard lock(mutex);const auto found=timing_streams.find(handle.id);
        if(found==timing_streams.end())return MK_ERROR_INVALID_HANDLE;stream=found->second;}
    std::lock_guard owner(stream->access);
    try {
        if(max_refinement_passes==0 || max_refinement_passes>64 || impulse_count==0 || impulse_count>MK_MAX_SHAPER_IMPULSES ||
                stream->started || stream->shaper || !stream->affine || !stream->affine->jerk ||
                stream->start_speed!=0 || stream->end_speed!=0 ||
                max_stage_count>WINDOW_NODES || max_stage_count<2*(impulse_count+1))return MK_ERROR_INVALID_ARGUMENT;
        const auto& junctions=stream->affine->jerk->junctions;
        for(size_t i=1;i+1<junctions.size();++i)if(junctions[i]==0)return MK_ERROR_INVALID_ARGUMENT;
        auto candidate=std::make_shared<const motionkit::PathTimeShaper>(
            path_shaper(delays,amplitudes,impulse_count,stream->samples->front().s));
        if(candidate->tailNs()>=AFFINE_WINDOW_NS)return MK_ERROR_INVALID_ARGUMENT;
        auto& original=*stream->affine->jerk;
        // A declared scalar envelope is checked on the actual clock stages
        // before convolution. Its clock allowance is not a physical cap waiver.
        long double velocity=0,acceleration=0;
        for(const auto& controls:original.profile_controls) {
            velocity=std::max(velocity,controls.velocity);
            acceleration=std::max(acceleration,controls.acceleration);
        }
        const double source_bound=std::nextafter(static_cast<double>(velocity+1e-9L*acceleration),
            std::numeric_limits<double>::infinity());
        if(!std::isfinite(source_bound) || source_bound<=0)return MK_ERROR_LIMIT;
        auto anticipated=prepare_joint_shaping(*stream->samples,original,stream->lowering_tolerances,*candidate,
            max_stage_count,impulse_count,source_bound,max_refinement_passes);
        stream->affine=std::move(anticipated);
        stream->shaping_source_speed_bound=source_bound;
        stream->shaper=std::move(candidate);stream->shaping_stage_budget=max_stage_count;
        stream->shaping_impulse_count=impulse_count;
        stream->shaping_refinement_passes=max_refinement_passes;
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::invalid_argument&) {return MK_ERROR_INVALID_ARGUMENT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}
mk_result MK_CALL mk_path_resume_stream(mk_path_handle path,mk_time_law_handle stopped_law,
        double feed_ratio,uint32_t max_path_spans,uint32_t capacity,
        uint32_t max_stage_count,uint32_t max_refinement_passes,mk_path_timing_stream_handle* out_stream) {
    if(!out_stream)return MK_ERROR_INVALID_ARGUMENT;
    out_stream->id=0;
    if(!std::isfinite(feed_ratio) || feed_ratio<=0 || !max_path_spans || !capacity ||
            max_stage_count<2 || max_stage_count>WINDOW_NODES ||
            !max_refinement_passes || max_refinement_passes>64)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<const PathSourceContext> source;
        std::shared_ptr<const std::vector<mk_path_sample>> geometry;
        {
            std::lock_guard lock(mutex);
            auto p=paths.find(path.id);auto l=laws.find(stopped_law.id);
            if(p==paths.end() || l==laws.end())return MK_ERROR_INVALID_HANDLE;
            geometry=p->second;source=l->second->source;
        }
        if(!source || !source->envelope)return MK_ERROR_UNSUPPORTED;
        if(geometry!=source->envelope->geometry || !source->clocked_final_rest || source->raw.empty())
            return MK_ERROR_INVALID_ARGUMENT;
        const auto& envelope=*source->envelope;
        const double start=end_s(source->raw.back());
        if(start<geometry->front().s || start>=geometry->back().s)return MK_ERROR_LIMIT;
        auto right=std::upper_bound(geometry->begin(),geometry->end(),start,
            [](double s,const mk_path_sample& point){return s<point.s;});
        const size_t first=static_cast<size_t>(right-geometry->begin()-1);
        if(geometry->size()-1-first>max_path_spans)return MK_ERROR_LIMIT;
        auto domain=std::make_shared<std::vector<mk_path_sample>>(geometry->begin()+first,geometry->end());
        if(start!=domain->front().s) {
            auto& begin=domain->front();
            for(uint32_t joint=0;joint<begin.joint_count;++joint) {
                const auto value=path_state((*geometry)[first],(*geometry)[first+1],joint,start);
                begin.position[joint]=value.position;begin.first[joint]=value.first;
                begin.second[joint]=begin.second_before[joint]=value.second;
            }
            begin.s=start;
        }
        std::vector<double> caps=envelope.caps;
        for(auto& cap:caps) {
            cap*=feed_ratio;if(!std::isfinite(cap))return MK_ERROR_INVALID_ARGUMENT;
        }
        std::vector<double> domain_caps;
        if(!caps.empty())domain_caps.assign(caps.begin()+first,caps.end());
        auto stream=std::make_shared<PathTimingStream>();
        stream->samples=std::move(domain);stream->lowering_geometry=geometry;
        stream->velocity=envelope.velocity;stream->acceleration=envelope.acceleration;
        stream->lowering_tolerances=envelope.tolerances;stream->position_limits=envelope.position_limits;
        stream->affine=prepare_affine_jerk(*stream->samples,envelope.velocity.data(),envelope.acceleration.data(),
            envelope.jerk.data(),domain_caps.data(),domain_caps.size(),0,0,envelope.tolerances,nullptr);
        if(!stream->affine)return MK_ERROR_LIMIT;
        stream->lowering_physical=std::make_unique<AffineJerkTiming>();
        auto& physical=*stream->lowering_physical;
        physical.velocity=envelope.velocity;physical.acceleration=envelope.acceleration;
        physical.jerk=envelope.jerk;physical.caps=std::move(caps);
        stream->capacity=capacity;stream->resume_stage_budget=max_stage_count;
        stream->start_speed=stream->end_speed=0;stream->require_feasible_path=1;
        NativeResultOwner<mk_path_timing_stream_handle,mk_path_timing_stream_destroy> result;
        {
            std::lock_guard lock(mutex);
            while(!next_timing_stream || timing_streams.count(next_timing_stream))++next_timing_stream;
            result.value.id=next_timing_stream++;
            timing_streams.emplace(result.value.id,std::move(stream));
        }
        if(source->shaper) {
            std::vector<double> delays,amplitudes;
            for(const auto& impulse:source->shaper->impulses()) {
                delays.push_back(impulse.delay_ns*1e-9);amplitudes.push_back(impulse.amplitude);
            }
            const auto status=mk_path_timing_stream_set_shaper(result.value,delays.data(),amplitudes.data(),
                delays.size(),max_stage_count,max_refinement_passes);
            if(status!=MK_OK)return status;
        }
        *out_stream=result.release();return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::overflow_error&) {return MK_ERROR_LIMIT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}

/** A moving feed revision starts with a position-target scalar solve on the
 * first look-ahead block. Its target is an acceleration-zero junction with a
 * rest-feasible remainder. A lower requested feed is a target for this solve,
 * never a clamp on the certified current state. All emitted output still uses
 * the original physical rows and ordinary polynomial certification.
 */
static mk_result prepare_path_retime_stream(mk_path_handle path,mk_time_law_handle law,
        int64_t anchor_ns,double feed_ratio,uint32_t max_path_spans,uint32_t capacity,
        uint32_t max_stage_count,mk_path_timing_stream_handle* out_stream,
        long double planning_jerk_scale,long double* required_jerk_scale) {
    *required_jerk_scale=1;
    if(!out_stream)return MK_ERROR_INVALID_ARGUMENT;
    out_stream->id=0;
    if(anchor_ns<0 || !std::isfinite(feed_ratio) || feed_ratio<=0 || !max_path_spans || !capacity ||
            max_stage_count<2 || max_stage_count>WINDOW_NODES)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<const PathSourceContext> source;
        std::shared_ptr<const std::vector<mk_path_sample>> geometry;
        {
            std::lock_guard lock(mutex);
            auto p=paths.find(path.id);auto l=laws.find(law.id);
            if(p==paths.end() || l==laws.end())return MK_ERROR_INVALID_HANDLE;
            if(anchor_ns>=l->second->stages.back().start_ns+l->second->stages.back().duration_ns)
                return MK_ERROR_INVALID_ARGUMENT;
            geometry=p->second;source=l->second->source;
        }
        if(!source || !source->envelope || !source->execution)return MK_ERROR_UNSUPPORTED;
        mk_trajectory_state initial{};initial.struct_size=sizeof(initial);
        if(mk_trajectory_evaluate(source->execution->value,anchor_ns,&initial)!=MK_OK)return MK_ERROR_INVALID_ARGUMENT;
        const auto& envelope=*source->envelope;
        if(geometry!=envelope.geometry || anchor_ns>INT64_MAX-source->output_epoch)
            return MK_ERROR_INVALID_ARGUMENT;
        bool globally_affine=true;
        if(source->shaper) {
            // Constant joint-distance rows commute with scalar convolution,
            // so certified raw physical bounds also cover the complete shaped
            // continuation. Nonlinear transport needs its own future proof;
            // never let a later window discover an unproved stopping tail.
            for(size_t span=0;span+1<geometry->size();++span)
                for(uint32_t joint=0;joint<geometry->front().joint_count;++joint) {
                    Small row{};
                    if((*geometry)[span].first[joint]!=geometry->front().first[joint] ||
                            !affine_span((*geometry)[span],(*geometry)[span+1],joint,row,envelope.tolerances[joint]))
                        globally_affine=false;
                }
        }
        const int64_t anchor=source->output_epoch+anchor_ns;
        const auto raw_end=source->raw.back().start_ns+source->raw.back().duration_ns;
        if(anchor>=raw_end)return MK_ERROR_LIMIT;
        auto at=std::upper_bound(source->raw.begin(),source->raw.end(),anchor,
            [](int64_t time,const mk_time_stage& stage){return time<stage.start_ns;});
        if(at==source->raw.begin())return MK_ERROR_INVALID_ARGUMENT;
        const auto& state=*std::prev(at);
        const double start=stage_s(state,anchor),speed=stage_speed(state,anchor),
            acceleration=stage_acceleration(state,anchor);
        if(start<geometry->front().s || start>=geometry->back().s)return MK_ERROR_LIMIT;
        auto right=std::upper_bound(geometry->begin(),geometry->end(),start,
            [](double s,const mk_path_sample& point){return s<point.s;});
        const size_t first=right-geometry->begin()-1;
        if(geometry->size()-1-first>max_path_spans)return MK_ERROR_LIMIT;
        auto domain=std::make_shared<std::vector<mk_path_sample>>(geometry->begin()+first,geometry->end());
        if(start!=domain->front().s) {
            auto& begin=domain->front();
            for(uint32_t joint=0;joint<begin.joint_count;++joint) {
                const auto value=path_state((*geometry)[first],(*geometry)[first+1],joint,start);
                begin.position[joint]=value.position;begin.first[joint]=value.first;
                begin.second[joint]=begin.second_before[joint]=value.second;
            }
            begin.s=start;
        }
        std::vector<double> caps=envelope.caps;
        for(auto& cap:caps){cap*=feed_ratio;if(!std::isfinite(cap))return MK_ERROR_INVALID_ARGUMENT;}
        std::vector<double> local_caps;
        if(!caps.empty())local_caps.assign(caps.begin()+first,caps.end());
        std::optional<double> transported_speed_bound;
        if(source->shaper && !caps.empty()) {
            // Every contributing source position is within V * support-width
            // of their positive-weight mean. Expand output slow regions by
            // that proven distance before planning raw input; filtering must
            // not smear a velocity-cap crossing into the next piece.
            long double physical_v=std::numeric_limits<long double>::infinity(),physical_a=physical_v,physical_j=physical_v;
            if(globally_affine) {
            for(uint32_t joint=0;joint<geometry->front().joint_count;++joint) {
                const long double row=std::abs(geometry->front().first[joint]);
                if(row>0) {
                    physical_v=std::min(physical_v,envelope.velocity[joint]/row);
                    physical_a=std::min(physical_a,envelope.acceleration[joint]/row);
                    physical_j=std::min(physical_j,envelope.jerk[joint]/row);
                }
            }
            } else {
                // A finite global transport distance is a speed bound, not
                // a whole-path machine cap. Local rows still plan each piece.
                auto seed=prepare_affine_jerk(*domain,envelope.velocity.data(),envelope.acceleration.data(),
                    envelope.jerk.data(),local_caps.data(),local_caps.size(),0,0,envelope.tolerances,nullptr);
                if(!seed)return MK_ERROR_LIMIT;
                physical_v=physical_a=physical_j=0;
                auto include=[&](const motionkit::SCurveLimits& control) {
                    physical_v=std::max(physical_v,control.velocity);
                    physical_a=std::max(physical_a,control.acceleration);
                    physical_j=std::max(physical_j,control.jerk);
                };
                for(const auto& control:seed->jerk->profile_controls)include(control);
                for(const auto& control:envelope.controls)include(control);
                for(const auto& control:envelope.admission_controls)include(control);
                if(source->replacement_controls)include(*source->replacement_controls);
                for(const auto& stage:source->raw)
                    physical_v=std::max(physical_v,static_cast<long double>(raw_stage_peak_speed(stage)));
            }
            if(!std::isfinite(physical_v) || !std::isfinite(physical_a) || !std::isfinite(physical_j))
                return MK_ERROR_UNSUPPORTED;
            long double requested=0;bool unlimited=false;
            const auto& previous_caps=source->admission_caps?*source->admission_caps:envelope.caps;
            for(const auto* values:std::array<const std::vector<double>*,2>{&caps,&previous_caps})for(double cap:*values) {
                if(cap==0)unlimited=true;else requested=std::max(requested,static_cast<long double>(cap));
            }
            const long double source_bound=(unlimited?physical_v:std::min(physical_v,requested))+1e-9L*physical_a;
            transported_speed_bound=std::nextafter(static_cast<double>(source_bound),std::numeric_limits<double>::infinity());
            const auto spread=source->shaper->tailNs()-source->shaper->firstDelayNs();
            const double halo=std::nextafter(static_cast<double>(source_bound*spread*1e-9L),
                std::numeric_limits<double>::infinity());
            if(!std::isfinite(halo))return MK_ERROR_LIMIT;
            std::vector<double> knots,begin,end;
            std::vector<motionkit::SCurveLimits> boxes;
            for(const auto& point:*geometry)knots.push_back(point.s);
            for(size_t span=0;span<caps.size();++span) {
                boxes.push_back({caps[span]>0?std::min(physical_v,static_cast<long double>(caps[span])):physical_v,
                    physical_a,physical_j});
                begin.push_back(knots[span]-halo);end.push_back(knots[span+1]+halo);
            }
            const auto grid=motionkit::shapingEnvelopeGrid(knots,boxes,begin,end);
            auto refined=std::make_shared<std::vector<mk_path_sample>>();
            auto add=[&](double distance) {
                auto at=std::lower_bound(geometry->begin(),geometry->end(),distance,
                    [](const mk_path_sample& point,double s){return point.s<s;});
                if(at!=geometry->end() && at->s==distance) {refined->push_back(*at);return;}
                if(at==geometry->begin() || at==geometry->end())throw std::logic_error("Retiming cap grid leaves geometry");
                const auto& original=*std::prev(at);auto point=original;point.s=distance;
                // Preserve exact straight rows directly. Curved timing-only
                // knots sample the original jets; execution lowers the original
                // immutable geometry and certifies every resulting polynomial.
                for(uint32_t joint=0;joint<point.joint_count;++joint) {
                    Small row{};
                    if(affine_span(original,*at,joint,row,envelope.tolerances[joint])) {
                        point.position[joint]=original.position[joint]+original.first[joint]*(distance-original.s);
                        point.second[joint]=point.second_before[joint]=0;
                    } else {
                        const auto value=path_state(original,*at,joint,distance);
                        point.position[joint]=value.position;point.first[joint]=value.first;
                        point.second[joint]=point.second_before[joint]=value.second;
                    }
                }
                refined->push_back(point);
            };
            add(start);
            for(double knot:grid.knots)if(knot>start)add(knot);
            if(refined->size()-1>max_path_spans)return MK_ERROR_LIMIT;
            local_caps.clear();
            for(size_t span=0;span+1<refined->size();++span) {
                auto at=std::upper_bound(grid.knots.begin(),grid.knots.end(),(*refined)[span].s);
                local_caps.push_back(grid.bounds[at-grid.knots.begin()-1].velocity);
            }
            domain=std::move(refined);
        }
        auto boundary=std::upper_bound(envelope.boundaries.begin(),envelope.boundaries.end(),
            static_cast<long double>(start));
        size_t block=boundary==envelope.boundaries.begin()?0:boundary-envelope.boundaries.begin()-1;
        block=std::min(block,envelope.controls.size()-1);
        const auto old=source->replacement_controls?*source->replacement_controls:
            envelope.admission_controls.empty()?envelope.controls[block]:envelope.admission_controls[block];
        // Look-ahead computes future zero-acceleration junctions, not the
        // moving splice. Its provisional entry is rest: treating the actual
        // speed as an acceleration-zero entry can reject a certified source
        // already braking for a downstream cap. Ruckig below replaces the
        // first block from the actual (s,v,a); scalar and geometry certificates
        // still prove that entire transition before any publication is exposed.
        auto stream=std::make_shared<PathTimingStream>();
        stream->samples=std::move(domain);stream->lowering_geometry=geometry;stream->initial_state=initial;
        stream->velocity=envelope.velocity;stream->acceleration=envelope.acceleration;
        stream->lowering_tolerances=envelope.tolerances;stream->position_limits=envelope.position_limits;
        stream->affine=prepare_affine_jerk(*stream->samples,envelope.velocity.data(),envelope.acceleration.data(),
            envelope.jerk.data(),local_caps.data(),local_caps.size(),0,0,envelope.tolerances,nullptr);
        if(!stream->affine)return MK_ERROR_LIMIT;
        std::optional<double> joint_shaping_speed_bound;
        if(source->shaper && !globally_affine) {
            // Scalar convolution does not commute with curved joint geometry.
            // Replan the new future with the same joint-aware transport owner
            // as a nominal shaped stream, before installing its moving splice.
            if(!source->shaping_refinement_passes)return MK_ERROR_INVALID_ARGUMENT;
            long double speed_bound=speed,acceleration_bound=std::abs(acceleration);
            auto include=[&](const motionkit::SCurveLimits& control) {
                speed_bound=std::max(speed_bound,control.velocity);
                acceleration_bound=std::max(acceleration_bound,control.acceleration);
            };
            for(const auto& control:stream->affine->jerk->profile_controls)include(control);
            for(const auto& control:envelope.controls)include(control);
            for(const auto& control:envelope.admission_controls)include(control);
            if(source->replacement_controls)include(*source->replacement_controls);
            for(const auto& stage:source->raw)speed_bound=std::max(speed_bound,
                static_cast<long double>(raw_stage_peak_speed(stage)));
            const double bound=std::nextafter(static_cast<double>(speed_bound+1e-9L*acceleration_bound),
                std::numeric_limits<double>::infinity());
            if(!std::isfinite(bound) || bound<=0)return MK_ERROR_LIMIT;
            // The rest-to-rest future template has a new distance origin;
            // execution below keeps the original shaper and actual old halo.
            const motionkit::PathTimeShaper future_shaper(source->shaper->impulses(),stream->samples->front().s);
            auto anticipated=prepare_joint_shaping(*stream->samples,*stream->affine->jerk,
                stream->lowering_tolerances,future_shaper,max_stage_count,source->shaper->impulses().size(),
                bound,source->shaping_refinement_passes);
            stream->affine=std::move(anticipated);joint_shaping_speed_bound=bound;
        }
        auto& prepared=*stream->affine->jerk;
        motionkit::SCurveLimits admission=old;
        mk_state_to_state_request request{};request.struct_size=sizeof(request);request.joint_count=1;
        request.control_mode=MK_CONTROL_POSITION;request.synchronization=MK_SYNCHRONIZATION_TIME;
        request.current_position[0]=start;request.current_velocity[0]=speed;request.current_acceleration[0]=acceleration;
        std::vector<mk_time_stage> prefix;
        bool retained_prefix=false;
        size_t bridge_blocks=0,trials=0;
        long double bridge_distance=0,velocity=std::numeric_limits<long double>::infinity(),acceleration_limit=velocity;
        // Joint-aware transport introduces timing knots, not mandatory stops.
        // The actual moving state may need more than the first short block to
        // reach an acceleration-zero junction. Search bounded forward bridges
        // without reversing s or changing the downstream certified junctions.
        for(size_t end=1;end<=prepared.blocks.size() && trials<32;++end) {
            const auto& controls=prepared.profile_controls[end-1];
            bridge_distance+=prepared.blocks[end-1].distance;
            velocity=std::min(velocity,controls.velocity);
            acceleration_limit=std::min(acceleration_limit,controls.acceleration);
            admission.velocity=std::max(admission.velocity,controls.velocity);
            admission.acceleration=std::max(admission.acceleration,controls.acceleration);
            admission.jerk=std::max(admission.jerk,controls.jerk);
            const auto target=prepared.junctions[end];
            // Even unlimited jerk cannot beat this acceleration-only lower
            // bound. Skip impossible near knots before invoking Ruckig.
            if(bridge_distance<std::abs(static_cast<long double>(speed)*speed-target*target)/
                    (2*admission.acceleration))continue;
            ++trials;prefix.clear();
            request.target_position[0]=static_cast<double>(start+bridge_distance);
            request.target_velocity[0]=target;request.target_acceleration[0]=0;
            request.max_velocity[0]=std::max(velocity,target);
            request.max_acceleration[0]=acceleration_limit;
            request.max_jerk[0]=admission.jerk*planning_jerk_scale;
            retained_prefix=planning_jerk_scale==1 && retained_feed_prefix(*source,anchor,
                request.target_position[0],request.target_velocity[0],admission,caps,max_stage_count,prefix);
            if(!retained_prefix) {
                const auto status=make_scalar_speed_transition(request,prefix,&admission);
                if(status!=MK_OK) {
                    if(status!=MK_ERROR_LIMIT && status!=MK_ERROR_GENERATION)return status;
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_AFFINE_MOVING_BRIDGE blocks=%zu status=%d\n",end,status);
                    continue;
                }
            }
            bridge_blocks=end;break;
        }
        if(!bridge_blocks || prefix.size()>max_stage_count)return MK_ERROR_LIMIT;
        if(retained_prefix)stream->retained_generating=retained_generating_intervals(*source,start,
            static_cast<long double>(start)+bridge_distance,max_stage_count);
        if(bridge_blocks>1) {
            prepared.blocks.erase(prepared.blocks.begin()+1,prepared.blocks.begin()+bridge_blocks);
            prepared.profile_controls.erase(prepared.profile_controls.begin()+1,
                prepared.profile_controls.begin()+bridge_blocks);
            prepared.junctions.erase(prepared.junctions.begin()+1,prepared.junctions.begin()+bridge_blocks);
        }
        prepared.blocks.front()={bridge_distance,admission};
        if(stream->retained_generating.size()+prepared.blocks.size()-1>max_stage_count)return MK_ERROR_LIMIT;
        if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
            "PROCESS_AFFINE_MOVING_BRIDGE blocks=%zu trials=%zu distance=%.17Lg\n",bridge_blocks,trials,bridge_distance);
        const auto duration=prefix.back().start_ns+prefix.back().duration_ns;
        if(duration>INT64_MAX-anchor)return MK_ERROR_LIMIT;
        // The interpolation residual belongs to this replacement splice,
        // never to unrelated later blocks in a larger emitted window. Share
        // the exact support ceiling between preflight and publication.
        stream->initial_support_ns=duration;
        auto& cursor=prepared.cursor;
        cursor.emitted_ns=anchor;cursor.next_block=1;
        cursor.clock=motionkit::SCurveClockCursor::atBoundary(anchor+duration,
            prepared.blocks.front().distance,prepared.junctions[1]);
        for(const auto& stage:prefix)cursor.active.push_back({anchor+stage.start_ns,stage.duration_ns,
            stage.jerk,{stage.start_s-start,stage.speed,stage.acceleration}});
        prepared.junctions.front()=speed;
        // Retain the actual generating request, including any splice reserve.
        // Later holds use at least this jerk; admission stays separately physical.
        prepared.profile_controls.front()={request.max_velocity[0],request.max_acceleration[0],request.max_jerk[0]};
        stream->first_block_admission=admission;
        stream->clocked_final_rest=prepared.blocks.size()==1;
        stream->lowering_physical=std::make_unique<AffineJerkTiming>();
        auto& physical=*stream->lowering_physical;
        physical.velocity=envelope.velocity;physical.acceleration=envelope.acceleration;physical.jerk=envelope.jerk;
        // A lowered feed cannot hold instantaneously at the old state. Retain
        // the old admitted feed ceiling only for certification of the initial
        // transition. The new suffix junction/profile caps remain explicit.
        physical.caps=caps;
        const auto& old_caps=source->admission_caps?*source->admission_caps:envelope.caps;
        for(size_t i=0;i<caps.size();++i)physical.caps[i]=std::max(caps[i],old_caps[i]);
        stream->authored_caps=caps;
        stream->admission_caps=std::make_shared<const std::vector<double>>(physical.caps);
        // Prove the entire custom block before any moving publication can be
        // admitted. Later blocks retain the ordinary affine jerk envelope/look-ahead
        // proof. The temporary candidate is discarded; execution still uses
        // normal bounded windows, lowering and device compilation.
        if(!source->shaper || globally_affine) {
            if(!affine_feed_caps(*geometry,physical.caps,prefix,nullptr))return MK_ERROR_LIMIT;
            auto first_proof=lower_affine_time_stages(*geometry,physical,prefix,
                envelope.tolerances,envelope.position_limits,source->shaper?nullptr:&initial,0,required_jerk_scale);
            if(!first_proof)return MK_ERROR_LIMIT;
            uint32_t proof_segments=0;
            if(mk_trajectory_segment_count(first_proof->trajectory.value,&proof_segments)!=MK_OK ||
                    proof_segments>max_stage_count)return MK_ERROR_LIMIT;
        }
        stream->capacity=capacity;stream->resume_stage_budget=max_stage_count;
        stream->start_speed=speed;stream->end_speed=0;stream->require_feasible_path=1;
        if(source->shaper) {
            stream->shaper=source->shaper;stream->shaping_stage_budget=max_stage_count;
            stream->shaping_impulse_count=source->shaper->impulses().size();
            stream->shaping_refinement_passes=source->shaping_refinement_passes;
            long double bound=admission.velocity,peak_a=admission.acceleration;
            for(const auto& limits:prepared.profile_controls) {
                bound=std::max(bound,limits.velocity);peak_a=std::max(peak_a,limits.acceleration);
            }
            stream->shaping_source_speed_bound=std::nextafter(static_cast<double>(bound+1e-9L*peak_a),
                std::numeric_limits<double>::infinity());
            if(transported_speed_bound)stream->shaping_source_speed_bound=std::max(
                stream->shaping_source_speed_bound,*transported_speed_bound);
            if(joint_shaping_speed_bound)stream->shaping_source_speed_bound=std::max(
                stream->shaping_source_speed_bound,*joint_shaping_speed_bound);
            const auto begin=std::max<int64_t>(0,anchor-source->shaper->tailNs());
            if(source->raw.front().start_ns>begin)return MK_ERROR_LIMIT;
            for(auto stage:source->raw) {
                if(stage.start_ns>=anchor)break;
                if(stage.start_ns+stage.duration_ns<=begin)continue;
                stage.duration_ns=std::min(stage.duration_ns,anchor-stage.start_ns);
                cursor.shaping_history.push_back(stage);
            }
            if(!globally_affine) {
                // Filtering does not commute with nonlinear joint geometry.
                // Prove the complete filtered future, including the original
                // history and final rest tail, before exposing any publication.
                // Group by phase budget rather than seconds so a long cruise
                // never creates a duration-dependent preflight loop.
                auto proof=cursor;
                while(!affine_finished(prepared,proof)) {
                    const auto* owned_initial=proof.first_stage==0?&initial:nullptr;
                    auto window=affine_shaped_window(prepared,proof,stream->samples->front().s,*stream->shaper,
                        max_stage_count,stream->shaping_impulse_count,stream->clocked_final_rest,
                        INT64_MAX-proof.emitted_ns);
                    if(!shaping_speed_fits(window.context,stream->shaping_source_speed_bound,nullptr) ||
                            !affine_feed_caps(*geometry,physical.caps,window.stages,nullptr))return MK_ERROR_LIMIT;
                    auto candidate=lower_affine_time_stages(*geometry,physical,std::move(window.stages),
                        envelope.tolerances,envelope.position_limits,owned_initial,stream->initial_support_ns,required_jerk_scale);
                    if(!candidate)return MK_ERROR_LIMIT;
                    uint32_t segments=0;
                    if(mk_trajectory_segment_count(candidate->trajectory.value,&segments)!=MK_OK ||
                            segments>max_stage_count)return MK_ERROR_LIMIT;
                }
            }
        }
        {
            std::lock_guard lock(mutex);
            while(!next_timing_stream || timing_streams.count(next_timing_stream))++next_timing_stream;
            out_stream->id=next_timing_stream++;timing_streams.emplace(out_stream->id,std::move(stream));
        }
        return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::overflow_error&) {return MK_ERROR_LIMIT;}
      catch(const std::exception&) {return MK_ERROR_GENERATION;}
}

mk_result MK_CALL mk_path_retime_stream(mk_path_handle path,mk_time_law_handle law,
        int64_t anchor_ns,double feed_ratio,uint32_t max_path_spans,uint32_t capacity,
        uint32_t max_stage_count,mk_path_timing_stream_handle* out_stream) {
    long double scale=1;
    for(unsigned attempt=0;attempt<3;++attempt) {
        long double required=1;
        const auto status=prepare_path_retime_stream(path,law,anchor_ns,feed_ratio,max_path_spans,capacity,
            max_stage_count,out_stream,scale,&required);
        if(status!=MK_ERROR_LIMIT || !(required>0 && required<scale))return status;
        scale=std::nextafter(required,0.L);
        if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
            "PROCESS_AFFINE_MOVING_JERK_RESERVE attempt=%u scale=%.17Lg\n",attempt+1,scale);
    }
    return MK_ERROR_LIMIT;
}

void MK_CALL mk_path_timing_stream_destroy(mk_path_timing_stream_handle handle) {
    std::shared_ptr<PathTimingStream> removed;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_streams.find(handle.id);
        if (found == timing_streams.end()) return;
        removed = std::move(found->second); timing_streams.erase(found);
    }
}
void MK_CALL mk_path_timing_preview_destroy(mk_path_timing_preview_handle handle) {
    std::shared_ptr<PathTimingPreview> removed;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_previews.find(handle.id);
        if (found == timing_previews.end()) return;
        removed = std::move(found->second); timing_previews.erase(found);
    }
}
mk_result MK_CALL mk_path_timing_stream_step(mk_path_timing_stream_handle handle,
        mk_path_timing_stream_progress* out_progress, mk_path_timing_preview_handle* out_preview,
        mk_timing_report* out_report, mk_time_law_handle* out_law, mk_trajectory_handle* out_trajectory) {
    if (out_progress) { *out_progress = {}; out_progress->struct_size = sizeof(*out_progress); }
    if (out_preview) out_preview->id = 0;
    if (out_law) out_law->id = 0;
    if (out_trajectory) out_trajectory->id = 0;
    if (out_report) { *out_report = {}; out_report->struct_size = sizeof(*out_report); out_report->joint = UINT32_MAX; out_report->sustainable_scale = 1; }
    if (!out_progress || !out_preview || !out_law || !out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    std::shared_ptr<PathTimingStream> stream;
    {
        std::lock_guard lock(mutex);
        const auto found = timing_streams.find(handle.id);
        if (found == timing_streams.end()) return MK_ERROR_INVALID_HANDLE;
        stream = found->second;
    }
    std::lock_guard owner(stream->access);
    stream->started=true;
    stream->fast_revision.reset();
    try {
        mk_path_timing_stream_progress progress{};
        progress.struct_size = sizeof(progress);
        progress.window_index = static_cast<uint32_t>(stream->head);
        if(stream->affine && stream->affine->jerk) {
            PathProfilePhase affineProfile("affine_window_clock");
            auto& prepared=*stream->affine->jerk;
            if(affine_finished(prepared,prepared.cursor)) {
                progress.state=MK_TIMING_STREAM_DONE;progress.total_windows=stream->head;
                *out_progress=progress;return MK_OK;
            }
            if(!stream->source_envelope) {
                auto frozen=std::make_shared<PathSourceEnvelope>();
                frozen->blocks=prepared.blocks;frozen->controls=prepared.profile_controls;
                if(stream->first_block_admission) {
                    frozen->admission_controls=frozen->controls;
                    frozen->admission_controls.front()=*stream->first_block_admission;
                }
                frozen->velocity=prepared.velocity;frozen->acceleration=prepared.acceleration;
                frozen->jerk=prepared.jerk;
                frozen->caps=stream->authored_caps?*stream->authored_caps:
                    stream->lowering_physical?stream->lowering_physical->caps:prepared.caps;
                frozen->origin=stream->samples->front().s;
                frozen->geometry=stream->lowering_geometry?stream->lowering_geometry:stream->samples;
                frozen->tolerances=stream->lowering_tolerances;
                frozen->position_limits=stream->position_limits;
                frozen->boundaries.reserve(frozen->blocks.size()+1);
                frozen->boundaries.push_back(frozen->origin);
                for(const auto& block:frozen->blocks)
                    frozen->boundaries.push_back(frozen->boundaries.back()+block.distance);
                for(size_t block=0;block<frozen->blocks.size();++block) {
                    if(block==0 && !stream->retained_generating.empty()) {
                        frozen->generating.insert(frozen->generating.end(),stream->retained_generating.begin(),
                            stream->retained_generating.end());
                    } else frozen->generating.push_back({frozen->boundaries[block],frozen->boundaries[block+1],
                        frozen->controls[block]});
                }
                stream->source_envelope=std::move(frozen);
            }
            auto source=std::make_shared<PathSourceContext>();
            source->envelope=stream->source_envelope;source->shaper=stream->shaper;
            source->shaping_refinement_passes=stream->shaping_refinement_passes;
            source->admission_caps=stream->admission_caps;
            source->output_epoch=prepared.cursor.emitted_ns;
            auto next=prepared.cursor;
            affineProfile.mark("affine_window_lowering_certification");
            std::unique_ptr<AffineTiming> candidate;
            const auto& geometry=stream->lowering_geometry?*stream->lowering_geometry:*stream->samples;
            const auto& physical=stream->lowering_physical?*stream->lowering_physical:prepared;
            const auto* owned_initial=stream->initial_state && prepared.cursor.first_stage==0?&*stream->initial_state:nullptr;
            if(stream->shaper) {
                auto window=affine_shaped_window(prepared,next,stream->samples->front().s,*stream->shaper,
                    stream->shaping_stage_budget,stream->shaping_impulse_count,stream->clocked_final_rest);
                if(!shaping_speed_fits(window.context,stream->shaping_source_speed_bound,out_report))return MK_ERROR_LIMIT;
                if(!affine_feed_caps(geometry,physical.caps,window.stages,out_report))return MK_ERROR_LIMIT;
                candidate=lower_affine_time_stages(geometry,physical,std::move(window.stages),
                    stream->lowering_tolerances,stream->position_limits,owned_initial,stream->initial_support_ns);
                source->raw=std::move(window.context);
                source->output_epoch=window.epoch;
            } else {
                const auto phases=affine_window_phases(prepared,next);
                if(phases.empty())return MK_ERROR_GENERATION;
                if(phases.size()>stream->resume_stage_budget)return MK_ERROR_LIMIT;
                if(stream->lowering_geometry) {
                    std::vector<mk_time_stage> stages;stages.reserve(phases.size());
                    for(const auto& phase:phases)stages.push_back(affine_clock_stage(phase,stream->samples->front().s));
                    candidate=lower_affine_time_stages(geometry,physical,std::move(stages),
                        stream->lowering_tolerances,stream->position_limits,owned_initial,stream->initial_support_ns);
                } else candidate=lower_affine_jerk_window(*stream->samples,prepared,phases,
                    stream->lowering_tolerances,stream->position_limits);
                source->raw.reserve(phases.size());
                for(const auto& phase:phases)source->raw.push_back(affine_clock_stage(
                    phase,stream->samples->front().s,source->output_epoch));
            }
            source->clocked_final_rest=stream->clocked_final_rest && affine_finished(prepared,next);
            if(!candidate) return MK_ERROR_GENERATION;
            source->execution=retain_path_execution(candidate->trajectory.value);
            affineProfile.mark("affine_window_registration");
            NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> law;
            auto status=mk_time_law_create(candidate->stages.data(),candidate->stages.size(),&law.value);
            if(status!=MK_OK) return status;
            auto revision=std::make_shared<const FastTimingRevision>();
            auto token=std::make_shared<PathTimingPreview>(PathTimingPreview{std::nullopt,stream->head,nullptr,revision,std::move(next)});
            progress.state=MK_TIMING_STREAM_READY;
            progress.first_stage=stream->shaper?prepared.cursor.shaped_first_stage:prepared.cursor.first_stage;
            progress.final_window=affine_finished(prepared,*token->jerk_cursor) ? 1 : 0;
            progress.total_windows=progress.final_window ? static_cast<uint32_t>(stream->head+1) : 0;
            const auto& first=candidate->stages.front();const auto& last=candidate->stages.back();
            progress.start_s=first.start_s;progress.end_s=end_s(last);
            progress.start_speed=first.speed;progress.end_speed=stage_speed(last,last.start_ns+last.duration_ns);
            const auto& samples=*stream->samples;
            auto before=std::upper_bound(samples.begin(),samples.end(),progress.start_s,
                [](double value,const mk_path_sample& sample){return value<sample.s;});
            auto after=std::lower_bound(samples.begin(),samples.end(),progress.end_s,
                [](const mk_path_sample& sample,double value){return sample.s<value;});
            progress.first_span=before==samples.begin() ? 0 : static_cast<uint32_t>(before-samples.begin()-1);
            progress.span_count=static_cast<uint32_t>(std::min(samples.size()-1,static_cast<size_t>(after-samples.begin())))-progress.first_span;
            uint32_t id;
            {
                std::lock_guard lock(mutex);
                laws.at(law.value.id)->bindings=std::move(candidate->bindings);
                laws.at(law.value.id)->source=std::move(source);
                while(!next_timing_preview || timing_previews.count(next_timing_preview)) ++next_timing_preview;
                id=next_timing_preview++;timing_previews.emplace(id,std::move(token));
            }
            stream->fast_revision=std::move(revision);
            if(out_report) out_report->windows=1;
            *out_progress=progress;out_preview->id=id;*out_law=law.release();*out_trajectory=candidate->trajectory.release();
            return MK_OK;
        }
        if (stream->affine) {
            progress.total_windows=1;progress.final_window=1;
            if (stream->head) { progress.state=MK_TIMING_STREAM_DONE;*out_progress=progress;return MK_OK; }
            auto& affine=*stream->affine;
            NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> law;
            NativeResultOwner<mk_trajectory_handle,mk_trajectory_destroy> trajectory;
            auto status=mk_time_law_create(affine.stages.data(),affine.stages.size(),&law.value);
            if (status!=MK_OK) return status;
            const auto &last=affine.stages.back();
            status=mk_trajectory_slice(affine.trajectory.value,0,last.start_ns+last.duration_ns,&trajectory.value);
            if (status!=MK_OK) return status;
            auto revision=std::make_shared<const FastTimingRevision>();
            auto token=std::make_shared<PathTimingPreview>(PathTimingPreview{std::nullopt,0,nullptr,revision});
            uint32_t id;
            {
                std::lock_guard lock(mutex);
                laws.at(law.value.id)->bindings=affine.bindings;
                while (!next_timing_preview || timing_previews.count(next_timing_preview)) ++next_timing_preview;
                id=next_timing_preview++;timing_previews.emplace(id,std::move(token));
            }
            stream->fast_revision=std::move(revision);
            progress.state=MK_TIMING_STREAM_READY;progress.span_count=stream->samples->size()-1;
            progress.start_speed=stream->start_speed;progress.end_speed=stream->end_speed;
            progress.start_s=stream->samples->front().s;progress.end_s=stream->samples->back().s;
            if (out_report) out_report->windows=1;
            *out_progress=progress;out_preview->id=id;*out_law=law.release();*out_trajectory=trajectory.release();
            return MK_OK;
        }
        PathProfilePhase stream_profile("stream_queue_append");
        const auto& prepared = *stream->prepared;
        progress.total_windows = static_cast<uint32_t>(prepared.window_first.size());
        progress.final_window=stream->head+1==prepared.window_first.size() ? 1 : 0;
        if (stream->queue->finished()) {
            progress.state = MK_TIMING_STREAM_DONE; *out_progress = progress; return MK_OK;
        }
        if (stream->next < prepared.window_first.size() && stream->queue->pendingWindows() < stream->capacity) {
            stream->queue->append(prepared.make_window(stream->next, std::make_shared<toppra::solver::Seidel>()));
            ++stream->next;
            if (stream->next == prepared.window_first.size()) stream->queue->finish(stream->end_speed * stream->end_speed);
        }
        if (stream->end_speed > 0 && stream->next < prepared.window_first.size()) {
            progress.state = MK_TIMING_STREAM_WAITING; *out_progress = progress; return MK_OK;
        }
        stream_profile.mark("stream_queue_preview");
        auto candidate = stream->queue->preview();
        if (!candidate) {
            if (stream->queue->pendingWindows() == stream->capacity && stream->next < prepared.window_first.size())
                return MK_ERROR_LIMIT;
            progress.state = MK_TIMING_STREAM_WAITING; *out_progress = progress; return MK_OK;
        }
        stream_profile.mark("stream_clock_construction");
        if (!stream->clock) stream->clock=std::make_shared<const motionkit::ClockProfileCursor>(
            stream->samples->front().s,stream->start_speed);
        if (!stream->head_slice) stream->head_slice = std::make_unique<PathProfileSlice>(stream->samples, prepared, stream->head);
        const auto& slice = *stream->head_slice;
        const auto& squared = candidate->profiles().front();
        std::vector<double> speeds;
        speeds.reserve(static_cast<size_t>(squared.size()));
        for (Eigen::Index i = 0; i < squared.size(); ++i) speeds.push_back(std::sqrt(std::max(0.0, squared[i])));
        progress.start_speed = stream->head == 0 ? stream->start_speed : std::sqrt(stream->queue->entrySquaredSpeed());
        progress.end_speed = stream->head + 1 == prepared.window_first.size() ? stream->end_speed :
            std::sqrt(std::max(0.0, candidate->endSquaredSpeed()));
        speeds.front() = progress.start_speed; speeds.back() = progress.end_speed;
        progress.first_span = static_cast<uint32_t>(slice.first_span);
        progress.span_count = static_cast<uint32_t>(slice.after_span - slice.first_span);
        progress.first_stage = static_cast<uint32_t>(slice.first_node);
        progress.start_s = slice.samples->front().s; progress.end_s = slice.samples->back().s;
        const auto& original_controls=candidate->controls().front();
        if (const char* profile = std::getenv("PROCESS_PATH_PROFILE"); profile && std::strcmp(profile, "1") == 0) {
            double minimum = std::numeric_limits<double>::infinity(), maximum = -minimum;
            for (Eigen::Index i = 0; i < original_controls.size(); ++i) {
                const double control = original_controls[i];
                minimum = std::min(minimum, control); maximum = std::max(maximum, control);
            }
            std::fprintf(stderr, "PROCESS_PATH_STREAM_PREVIEW {\"window\":%zu,\"firstSpan\":%zu,\"spanCount\":%zu,\"gridNodes\":%td,\"startDistance\":%.17g,\"endDistance\":%.17g,\"startSpeed\":%.17g,\"endSpeed\":%.17g,\"rawPathAccelerationMin\":%.17g,\"rawPathAccelerationMax\":%.17g}\n",
                stream->head, slice.first_span, slice.after_span - slice.first_span,
                static_cast<std::ptrdiff_t>(slice.grid.size()), progress.start_s, progress.end_s,
                progress.start_speed, progress.end_speed, minimum, maximum);
        }
        const std::vector<double> controls(original_controls.data(),original_controls.data()+original_controls.size());
        auto next_clock=std::make_shared<motionkit::ClockProfileCursor>(*stream->clock);
        double clock_velocity_bound=0, clock_acceleration_bound=0;
        for (size_t i=0;i<speeds.size();++i) {
            clock_velocity_bound=std::max(clock_velocity_bound,speeds[i]);
            if (i) clock_acceleration_bound=std::max(clock_acceleration_bound,
                std::abs((squared[static_cast<Eigen::Index>(i)]-squared[static_cast<Eigen::Index>(i-1)]) /
                    (2*(slice.grid[static_cast<Eigen::Index>(i)]-slice.grid[static_cast<Eigen::Index>(i-1)]))));
        }
        if (clock_acceleration_bound==0) {
            // A constant-speed reference still needs a nonzero search domain
            // to correct a fractional final clock tick. Affine joint limits
            // supply it; curved candidates remain subject to full validation.
            clock_acceleration_bound=std::numeric_limits<double>::infinity();
            for (const auto& point:*slice.samples) for (size_t j=0;j<stream->acceleration.size();++j)
                if (point.first[j]!=0) clock_acceleration_bound=std::min(clock_acceleration_bound,
                    stream->acceleration[j]/std::abs(point.first[j]));
        }
        // Rounded speed endpoints and original LP controls can differ on tiny
        // spans. Cover both in this search domain; only the original controls
        // drive integration, and physical validation still certifies the result.
        for (const double control:controls) clock_acceleration_bound=std::max(clock_acceleration_bound,std::abs(control));
        // Existing moving-boundary slack supplies the final clock candidate's
        // search domain. These scalar search bounds are not joint certificates;
        // the unchanged continuous validator below remains authoritative.
        const auto pieces=next_clock->append(std::vector<double>(slice.grid.data(),slice.grid.data()+slice.grid.size()),
            speeds,stream->head+1==prepared.window_first.size(),
            clock_velocity_bound/MOVING_BOUNDARY_MARGIN,clock_acceleration_bound/MOVING_BOUNDARY_MARGIN,&controls);
        std::vector<mk_time_stage> clock_stages;
        clock_stages.reserve(pieces.size());
        for (const auto& piece:pieces) {
            mk_time_stage stage{}; stage.struct_size=sizeof(stage);
            stage.start_ns=piece.start_tick; stage.duration_ns=piece.duration;
            stage.start_s=piece.position; stage.speed=piece.velocity; stage.acceleration=piece.acceleration;
            clock_stages.push_back(stage);
        }
        progress.start_s=stream->clock->position(); progress.start_speed=stream->clock->velocity();
        progress.end_s=next_clock->position(); progress.end_speed=next_clock->velocity();
        NativeResultOwner<mk_time_law_handle, mk_time_law_destroy> law;
        NativeResultOwner<mk_trajectory_handle, mk_trajectory_destroy> trajectory;
        if (out_report) { out_report->windows = 1; out_report->boundary_lowerings = 0; }
        stream_profile.mark("stream_lowering_total");
        auto status = lower_timed_profile(slice.view(), {stream->velocity.data(), stream->acceleration.data(),
            static_cast<uint32_t>(stream->velocity.size())}, {progress.start_speed, progress.end_speed,
            stream->lowering_tolerances, stream->require_feasible_path,&stream->position_limits}, std::move(speeds), out_report,
            &law.value, &trajectory.value, &clock_stages, &stream->samples);
        if (status != MK_OK) return status;
        stream_profile.mark("stream_preview_registration");
        auto token = std::make_shared<PathTimingPreview>(PathTimingPreview{std::move(*candidate), stream->head,
            std::move(next_clock),nullptr});
        uint32_t id;
        {
            std::lock_guard lock(mutex);
            while (!next_timing_preview || timing_previews.count(next_timing_preview)) ++next_timing_preview;
            id = next_timing_preview++;
            timing_previews.emplace(id, std::move(token));
        }
        progress.state = MK_TIMING_STREAM_READY;
        *out_progress = progress; out_preview->id = id;
        *out_law = law.release(); *out_trajectory = trajectory.release();
        return MK_OK;
    } catch (const std::bad_alloc&) { return MK_ERROR_OUT_OF_MEMORY; }
    catch (const std::length_error&) { return MK_ERROR_LIMIT; }
    catch (const std::exception& error) {
        if (const char* profile=std::getenv("PROCESS_PATH_PROFILE"); profile && std::strcmp(profile,"1")==0)
            std::fprintf(stderr,"PROCESS_PATH_STREAM_FAILURE %s\n",error.what());
        return MK_ERROR_GENERATION;
    }
    catch (...) { return MK_ERROR_GENERATION; }
}
mk_result MK_CALL mk_path_timing_stream_commit(mk_path_timing_stream_handle handle,
        mk_path_timing_preview_handle preview) {
    std::shared_ptr<PathTimingStream> stream;
    std::shared_ptr<PathTimingPreview> token;
    {
        std::lock_guard lock(mutex);
        const auto a = timing_streams.find(handle.id);
        const auto b = timing_previews.find(preview.id);
        if (a == timing_streams.end() || b == timing_previews.end()) return MK_ERROR_INVALID_HANDLE;
        stream = a->second; token = b->second;
    }
    std::lock_guard owner(stream->access);
    try {
        if (token->window != stream->head) return MK_ERROR_INVALID_ARGUMENT;
        if (stream->affine) {
            if (!stream->fast_revision || token->fast_revision!=stream->fast_revision) return MK_ERROR_INVALID_ARGUMENT;
            if(stream->affine->jerk) {
                if(!token->jerk_cursor) return MK_ERROR_INVALID_ARGUMENT;
                stream->affine->jerk->cursor=std::move(*token->jerk_cursor);
            }
            ++stream->head;stream->fast_revision.reset();return MK_OK;
        }
        if (!token->token) return MK_ERROR_INVALID_ARGUMENT;
        // Solver state advances at its nominal geometry boundary; the owned
        // clock cursor retains the fractional tail until the next publication.
        stream->queue->retireCertified(*token->token);
        stream->clock=token->clock;
        ++stream->head; stream->head_slice.reset();
        return MK_OK;
    } catch (const std::logic_error&) { return MK_ERROR_INVALID_ARGUMENT; }
    catch (...) { return MK_ERROR_GENERATION; }
}

mk_result MK_CALL mk_path_stop(mk_path_handle path,mk_time_law_handle law,
        int64_t anchor_ns,uint32_t max_path_spans,uint32_t max_stage_count,
        mk_time_law_handle* out_law,mk_trajectory_handle* out_trajectory) {
    if(!out_law || !out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_law->id=0;out_trajectory->id=0;
    if(anchor_ns<0 || max_path_spans==0 || max_stage_count==0)return MK_ERROR_INVALID_ARGUMENT;
    try {
        std::shared_ptr<const PathSourceContext> source;
        std::shared_ptr<const std::vector<mk_path_sample>> geometry;
        {
            std::lock_guard lock(mutex);
            const auto p=paths.find(path.id);const auto l=laws.find(law.id);
            if(p==paths.end() || l==laws.end())return MK_ERROR_INVALID_HANDLE;
            const auto& stages=l->second->stages;
            if(anchor_ns>=stages.back().start_ns+stages.back().duration_ns)return MK_ERROR_INVALID_ARGUMENT;
            geometry=p->second;source=l->second->source;
        }
        if(!source || !source->execution)return MK_ERROR_UNSUPPORTED;
        mk_trajectory_state initial{};initial.struct_size=sizeof(initial);
        if(mk_trajectory_evaluate(source->execution->value,anchor_ns,&initial)!=MK_OK)return MK_ERROR_INVALID_ARGUMENT;
        const auto& envelope=*source->envelope;
        if(geometry!=envelope.geometry)return MK_ERROR_INVALID_ARGUMENT;
        if(anchor_ns>INT64_MAX-source->output_epoch)return MK_ERROR_INVALID_ARGUMENT;
        const int64_t anchor=source->output_epoch+anchor_ns;
        const int64_t raw_end=source->raw.back().start_ns+source->raw.back().duration_ns;
        const int64_t tail=source->shaper?source->shaper->tailNs():0;
        if(raw_end>INT64_MAX-tail)return MK_ERROR_LIMIT;
        auto lower_stop=[&](std::vector<mk_time_stage> candidate)->std::unique_ptr<AffineTiming> {
            if(candidate.empty())return nullptr;
            if(!stop_source_jerk_probes_fit(*geometry,candidate,envelope.jerk,envelope.tolerances))return nullptr;
            const double begin=candidate.front().start_s,finish=end_s(candidate.back());
            if(begin<geometry->front().s || finish>geometry->back().s)return nullptr;
            auto first=std::upper_bound(geometry->begin(),geometry->end(),begin,
                [](double s,const mk_path_sample& point){return s<point.s;});
            if(first!=geometry->begin())--first;
            if(first==std::prev(geometry->end()))--first;
            auto last=std::lower_bound(first+1,geometry->end(),finish,
            [](const mk_path_sample& point,double s){return point.s<s;});
            if(last==geometry->end() || static_cast<size_t>(last-first)>max_path_spans)return nullptr;
            const size_t first_span=first-geometry->begin(),last_span=last-geometry->begin();
            std::vector<mk_path_sample> samples(first,last+1);
            AffineJerkTiming physical;
            physical.velocity=envelope.velocity;physical.acceleration=envelope.acceleration;physical.jerk=envelope.jerk;
            const auto& admitted_caps=source->admission_caps?*source->admission_caps:envelope.caps;
            if(!admitted_caps.empty())physical.caps.assign(admitted_caps.begin()+first_span,admitted_caps.begin()+last_span);
            if(!affine_feed_caps(samples,physical.caps,candidate,nullptr))return nullptr;
            return lower_affine_time_stages(samples,physical,std::move(candidate),envelope.tolerances,envelope.position_limits,&initial);
        };
        std::unique_ptr<AffineTiming> lowered;
        std::vector<mk_time_stage> stages;
        auto retained=std::make_shared<PathSourceContext>();
        retained->envelope=source->envelope;retained->shaper=source->shaper;
        retained->shaping_refinement_passes=source->shaping_refinement_passes;
        retained->admission_caps=source->admission_caps;
        retained->output_epoch=anchor;
        if(anchor>=raw_end) {
            // The raw source is already stopped; preserve the remaining
            // filtered tail instead of inventing another source transition.
            if(!source->shaper || anchor>=raw_end+tail)return MK_ERROR_LIMIT;
            if(source->raw.size()>max_stage_count)return MK_ERROR_LIMIT;
            retained->raw=source->raw;retained->replacement_controls=source->replacement_controls;
            retained->clocked_final_rest=source->clocked_final_rest;
            stages=source->shaper->filter(source->raw,anchor,raw_end+tail,true,max_stage_count,
                source->clocked_final_rest);
            lowered=lower_stop(std::move(stages));
        } else {
            auto at=std::upper_bound(source->raw.begin(),source->raw.end(),anchor,
                [](int64_t time,const mk_time_stage& stage){return time<stage.start_ns;});
            if(at==source->raw.begin())return MK_ERROR_INVALID_ARGUMENT;
            const auto& current=*std::prev(at);
            const auto position=stage_s(current,anchor);
            auto boundary=std::upper_bound(envelope.boundaries.begin(),envelope.boundaries.end(),
                static_cast<long double>(position));
            size_t block=boundary==envelope.boundaries.begin()?0:boundary-envelope.boundaries.begin()-1;
            block=std::min(block,envelope.controls.size()-1);
            auto controls=source->replacement_controls?*source->replacement_controls:
                envelope.admission_controls.empty()?envelope.controls[block]:envelope.admission_controls[block];
            // V/A retain the admitted transition allowance. Braking jerk is
            // the generating limit at this retained source interval, not a
            // broader admission box belonging to the merged bridge.
            controls.jerk=source_generating_controls(*source,position).jerk;
            mk_state_to_state_request request{};request.struct_size=sizeof(request);request.joint_count=1;
            request.control_mode=MK_CONTROL_VELOCITY;request.synchronization=MK_SYNCHRONIZATION_TIME;
            request.current_position[0]=position;request.current_velocity[0]=stage_speed(current,anchor);
            request.current_acceleration[0]=stage_acceleration(current,anchor);
            request.max_velocity[0]=controls.velocity;request.max_acceleration[0]=controls.acceleration;
            request.max_jerk[0]=controls.jerk;
            if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                "PROCESS_PATH_STOP_REQUEST anchor=%lld s=%.17g v=%.17g a=%.17g V=%.17g A=%.17g J=%.17g source_j=%.17g\n",
                static_cast<long long>(anchor),request.current_position[0],request.current_velocity[0],
                request.current_acceleration[0],request.max_velocity[0],request.max_acceleration[0],
                request.max_jerk[0],current.jerk);
            // Preserve near-symmetric candidates, then continue the bounded
            // geometric search rather than impose an arbitrary 1/8 release
            // floor. A curved moving revision can need a gentler release even
            // though its full initial braking jerk remains source-feasible.
            // All candidates retain the same continuous admission owner.
            constexpr std::array<double,7> initial_release_ratios{1.,.999,.99,.95,.9,.75,.5};
            for(unsigned trial=0;trial<32;++trial) {
                const double release_ratio=trial<initial_release_ratios.size()?initial_release_ratios[trial]:
                    std::ldexp(.5,-static_cast<int>(trial-initial_release_ratios.size()+1));
                stages.clear();
                const auto status=release_ratio==1 ? make_scalar_speed_transition(request,stages):
                    make_split_scalar_stop(request,release_ratio,stages);
                if(status!=MK_OK) {
                    if(release_ratio==1 || status==MK_ERROR_OUT_OF_MEMORY || status==MK_ERROR_INVALID_ARGUMENT)
                        return status;
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_PATH_STOP_RELEASE ratio=%.17g generation_status=%d\n",release_ratio,status);
                    continue;
                }
                if(stages.size()>max_stage_count)return MK_ERROR_LIMIT;
                std::vector<mk_time_stage> raw;raw.reserve(stages.size());
                for(auto stage:stages) {
                    if(stage.start_ns>INT64_MAX-anchor || stage.start_ns+anchor>INT64_MAX-stage.duration_ns)
                        return MK_ERROR_LIMIT;
                    stage.start_ns+=anchor;raw.push_back(stage);
                }
                retained->replacement_controls=controls;retained->clocked_final_rest=true;
                if(source->shaper) {
                    auto splice=source->shaper->splice(source->raw,raw,anchor,max_stage_count,max_stage_count,true);
                    retained->raw=std::move(splice.source);stages=std::move(splice.output);
                } else retained->raw=std::move(raw);
                lowered=lower_stop(std::move(stages));
                if(lowered) {
                    if(std::getenv("PROCESS_PATH_PROFILE"))std::fprintf(stderr,
                        "PROCESS_PATH_STOP_RELEASE ratio=%.17g\n",release_ratio);
                    break;
                }
            }
        }
        if(!lowered)return MK_ERROR_LIMIT;
        retained->execution=retain_path_execution(lowered->trajectory.value);
        NativeResultOwner<mk_time_law_handle,mk_time_law_destroy> result;
        auto status=mk_time_law_create(lowered->stages.data(),lowered->stages.size(),&result.value);
        if(status!=MK_OK)return status;
        {
            std::lock_guard lock(mutex);
            auto& value=*laws.at(result.value.id);
            value.bindings=std::move(lowered->bindings);value.source=std::move(retained);
        }
        *out_law=result.release();*out_trajectory=lowered->trajectory.release();return MK_OK;
    } catch(const std::bad_alloc&) {return MK_ERROR_OUT_OF_MEMORY;}
      catch(const std::length_error&) {return MK_ERROR_LIMIT;}
      catch(const std::overflow_error&) {return MK_ERROR_LIMIT;}
      catch(const std::exception& error) {
        if(const char* profile=std::getenv("PROCESS_PATH_PROFILE");profile && std::strcmp(profile,"1")==0)
            std::fprintf(stderr,"PROCESS_PATH_STOP_FAILURE %s\n",error.what());
        return MK_ERROR_GENERATION;
    }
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

mk_result MK_CALL mk_project_couplings(mk_trajectory_handle trajectory,
                                       const uint32_t *followers, const uint32_t *leaders,
                                       const double *ratios, const double *offsets,
                                       uint32_t term_count, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    if (term_count && (!followers || !leaders || !ratios || !offsets)) return MK_ERROR_INVALID_ARGUMENT;
    uint32_t joints = 0, segments = 0;
    auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    status = mk_trajectory_segment_count(trajectory, &segments);
    if (status != MK_OK) return status;
    for (uint32_t term = 0; term < term_count; ++term)
        if (followers[term] >= joints || leaders[term] >= joints || !std::isfinite(ratios[term]) ||
            !std::isfinite(offsets[term])) return MK_ERROR_INVALID_ARGUMENT;
    mk_trajectory_handle projected{};
    status = mk_trajectory_create(joints, &projected);
    if (status != MK_OK) return status;
    try {
        auto segment = std::make_unique<mk_segment>();
        // One retention decision per complete follower row. Mixing retained
        // and reprojected pieces can introduce a C2 seam even when each local
        // polynomial identity is individually within rounding error.
        auto identity_row=[&](const mk_segment& piece,uint32_t first,uint32_t last,
                mk_joint_coefficients& output,bool check) {
            motionkit::PolynomialIdentityRoundoff identity;
            long double power=1;
            const long double seconds=static_cast<long double>(piece.duration_ns)*1e-9L;
            const auto& target=piece.coefficients[followers[first]];
            for(uint32_t degree=0;degree<=piece.degree;++degree) {
                long double sum=0,magnitude=0;
                for(uint32_t term=first;term<last;++term) {
                    const long double product=static_cast<long double>(ratios[term])*piece.coefficients[leaders[term]].value[degree];
                    const long double offset=degree==0 ? offsets[term] : 0;
                    sum+=product+offset;magnitude+=std::abs(product)+std::abs(offset);
                }
                output.value[degree]=static_cast<double>(sum);
                if(check)identity.coefficient(degree,target.value[degree],sum,magnitude,power);
                power*=seconds;
            }
            return !check || (identity.holds() && identity.stateHolds(seconds,1e-6L,1e-9L));
        };
        std::array<bool,MK_MAX_JOINTS> retain;retain.fill(true);
        uint32_t remaining=0;
        for(uint32_t term=0;term<term_count;++term)
            if(term==0 || followers[term]!=followers[term-1])++remaining;
        for(uint32_t index=0;index<segments && remaining>0;++index) {
            segment->struct_size=sizeof(mk_segment);
            status=mk_trajectory_get_segment(trajectory,index,segment.get());
            if(status!=MK_OK) {mk_trajectory_destroy(projected);return status;}
            for(uint32_t first=0;first<term_count;) {
                uint32_t last=first+1;while(last<term_count && followers[last]==followers[first])++last;
                if(retain[followers[first]]) {
                    mk_joint_coefficients output{};
                    retain[followers[first]]=identity_row(*segment,first,last,output,true);
                    if(!retain[followers[first]])--remaining;
                }
                first=last;
            }
        }
        // A changed leader invalidates a follower's proof against the original
        // rows. Terms arrive in dependency order, so this closure needs one pass.
        for(uint32_t term=0;term<term_count;++term)
            if(!retain[leaders[term]])retain[followers[term]]=false;
        for (uint32_t index = 0; index < segments; ++index) {
            *segment = mk_segment{};
            segment->struct_size = sizeof(mk_segment);
            status = mk_trajectory_get_segment(trajectory, index, segment.get());
            if (status != MK_OK) { mk_trajectory_destroy(projected); return status; }
            // Projection is idempotent to its arithmetic error. Native path
            // composition and common-time Hermite fits already preserve linear
            // couplings. Re-summing their independently rounded leader rows can
            // destroy a well-conditioned stationary follower through cancellation.
            // Keep that row when its entire normalized-time polynomial satisfies
            // the identity within roundoff of the defining linear combination.
            for (uint32_t first = 0; first < term_count;) {
                uint32_t last=first+1;
                while(last<term_count && followers[last]==followers[first])++last;
                auto &target=segment->coefficients[followers[first]];
                mk_joint_coefficients projected_row{};
                const bool already_projected=retain[followers[first]];
                if(!already_projected)identity_row(*segment,first,last,projected_row,false);
                if(!already_projected) {
                    if(std::getenv("MOTIONKIT_TRACE_PROJECTION") && index<2) {
                        std::fprintf(stderr,"PROJECTION index=%u t=%lld row=%u duration=%lld",index,
                            static_cast<long long>(segment->t0_ns),followers[first],static_cast<long long>(segment->duration_ns));
                        for(uint32_t degree=0;degree<=segment->degree;++degree)
                            std::fprintf(stderr," c%u=%.17g->%.17g",degree,target.value[degree],projected_row.value[degree]);
                        std::fprintf(stderr,"\n");
                    }
                    target=projected_row;
                }
                first=last;
            }
            status = mk_trajectory_append_segment(projected, segment.get());
            if (status != MK_OK) { mk_trajectory_destroy(projected); return status; }
        }
    } catch (const std::bad_alloc &) { mk_trajectory_destroy(projected); return MK_ERROR_OUT_OF_MEMORY; }
    *out_trajectory = projected;
    return MK_OK;
}

static mk_result advance_joint_context(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
        double window_seconds, int64_t origin_ns, bool final_context, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    if (!std::isfinite(lead_seconds) || lead_seconds < 0.0 || !std::isfinite(window_seconds) || window_seconds <= 0.0 ||
            origin_ns<0 || window_seconds*0.5e9>static_cast<double>(INT64_MAX/16))
        return MK_ERROR_INVALID_ARGUMENT;
    uint32_t joints = 0, segments = 0;
    int64_t duration_ns = 0;
    auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    if (joint >= joints) return MK_ERROR_INVALID_ARGUMENT;
    status = mk_trajectory_segment_count(trajectory, &segments);
    if (status != MK_OK) return status;
    status = mk_trajectory_duration_ns(trajectory, &duration_ns);
    if (status != MK_OK) return status;
    if (!segments || duration_ns<=0) return MK_ERROR_INVALID_ARGUMENT;
    const int64_t half_ns = std::max<int64_t>(1, static_cast<int64_t>(std::llround(window_seconds * 0.5e9)));
    if (half_ns>INT64_MAX/16 || duration_ns>INT64_MAX-half_ns || origin_ns>INT64_MAX-duration_ns)
        return MK_ERROR_INVALID_ARGUMENT;
    const double window = static_cast<double>(2 * half_ns) * 1e-9;
    // Cut at source boundaries, their half-window shifts, and the true-end taper
    // cuts. Each piece has a known polynomial: degree five outside the taper,
    // up to fifteen when both tapers overlap. Preserve its quintic terms directly
    // and endpoint-fit only the higher-degree remainder. Other joints keep their
    // polynomials, re-expressed from the start of each piece.
    std::vector<mk_segment> source;
    try {
        source.resize(segments);
        for (uint32_t index = 0; index < segments; ++index) {
            source[index] = mk_segment{};
            source[index].struct_size = sizeof(mk_segment);
            status = mk_trajectory_get_segment(trajectory, index, &source[index]);
            if (status != MK_OK) return status;
        }
    } catch (const std::bad_alloc &) { return MK_ERROR_OUT_OF_MEMORY; }
    std::vector<int64_t> cuts;
    const int64_t window_ns = 2 * half_ns;
    auto cut = [&](int64_t at) { if (at > 0 && at < duration_ns) cuts.push_back(at); };
    for (const auto &piece : source) {
        for (const int64_t boundary : {piece.t0_ns, piece.t0_ns + piece.duration_ns}) {
            cut(boundary); cut(boundary - half_ns); cut(boundary + half_ns);
        }
    }
    for (int k = 1; k <= 8; ++k) {
        cut(window_ns*k/8-origin_ns);
        if (final_context) cut(duration_ns-window_ns*k/8);
    }
    cuts.push_back(0);
    cuts.push_back(duration_ns);
    std::sort(cuts.begin(), cuts.end());
    cuts.erase(std::unique(cuts.begin(), cuts.end()), cuts.end());
    mk_trajectory_handle advanced{};
    status = mk_trajectory_create(joints, &advanced);
    if (status != MK_OK) return status;
    try {
        auto piece = std::make_unique<mk_segment>();
        size_t from = 0;
        for (size_t index = 0; index + 1 < cuts.size() && status == MK_OK; ++index) {
            const int64_t begin = cuts[index], finish = cuts[index + 1];
            // The plan's segment the piece lies in.
            while (from + 1 < source.size() && source[from].t0_ns + source[from].duration_ns <= begin) ++from;
            const auto &original = source[from];
            *piece = mk_segment{};
            piece->struct_size = sizeof(mk_segment);
            piece->t0_ns = begin;
            piece->duration_ns = finish - begin;
            piece->joint_count = original.joint_count;
            piece->degree = 5;
            // p(shift + tau) = sum_k c_k (shift + tau)^k, re-expanded in tau.
            const double shift = static_cast<double>(begin - original.t0_ns) * 1e-9;
            for (uint32_t joint_index = 0; joint_index < original.joint_count; ++joint_index) {
                const auto &c = original.coefficients[joint_index].value;
                auto &out = piece->coefficients[joint_index].value;
                for (int m = 0; m <= MK_MAX_DEGREE; ++m) {
                    double sum = 0.0, binomial = 1.0, power = 1.0;
                    for (int k = m; k <= static_cast<int>(original.degree); ++k) {
                        sum += c[k] * binomial * power;
                        binomial = binomial * static_cast<double>(k + 1) / static_cast<double>(k + 1 - m);
                        power *= shift;
                    }
                    out[m] = sum;
                }
            }
            // Work in normalized local time. Outside the taper the pressure
            // advance is exactly quintic; refitting absolute positions over a
            // one-tick piece would turn their rounding into false acceleration.
            using Local = std::array<long double,16>;
            const long double h=static_cast<long double>(finish-begin)*1e-9L;
            auto shifted = [&](int64_t advance) {
                Local result{};
                const long double middle=static_cast<long double>(begin)+
                    static_cast<long double>(finish-begin)*0.5L+advance;
                if ((middle<0 && origin_ns==0) || (middle>=duration_ns && final_context)) {
                    const auto& edge=middle<0 ? source.front() : source.back();
                    const long double t=middle<0 ? 0.0L : edge.duration_ns*1e-9L;
                    for (int k=static_cast<int>(edge.degree);k>=0;--k)
                        result[0]=result[0]*t+edge.coefficients[joint].value[k];
                    return result;
                }
                auto found=std::upper_bound(source.begin(),source.end(),middle,
                    [](long double time,const mk_segment& segment){return time<segment.t0_ns;});
                // A retained context edge is not a physical stop. Continue
                // its polynomial outside the borrowed support; publication
                // still crops that speculative part using the filter horizon.
                const auto& segment=found==source.begin() ? source.front() : *(found-1);
                const long double offset=(static_cast<long double>(begin)+advance-segment.t0_ns)*1e-9L;
                long double time_power=1;
                for (unsigned m=0;m<=segment.degree;++m) {
                    long double binomial=1,power=1;
                    for (unsigned k=m;k<=segment.degree;++k) {
                        result[m]+=segment.coefficients[joint].value[k]*binomial*power*time_power;
                        binomial*=static_cast<long double>(k+1)/(k+1-m);power*=offset;
                    }
                    time_power*=h;
                }
                return result;
            };
            auto smooth = [&](long double start,long double slope) {
                Local result{};
                const long double middle=start+slope*0.5L;
                if (middle>=1) { result[0]=1;return result; }
                if (middle<=0) return result;
                const long double coefficients[]={0,0,0,10,-15,6};
                long double slope_power=1;
                for (int m=0;m<=5;++m) {
                    long double binomial=1,power=1;
                    for (int k=m;k<=5;++k) {
                        result[m]+=coefficients[k]*binomial*power*slope_power;
                        binomial*=static_cast<long double>(k+1)/(k+1-m);power*=start;
                    }
                    slope_power*=slope;
                }
                return result;
            };
            const long double window_ticks=2*static_cast<long double>(half_ns);
            const auto rise=smooth((static_cast<long double>(origin_ns)+begin)/window_ticks,
                static_cast<long double>(finish-begin)/window_ticks);
            Local fall{};fall[0]=1;
            if (final_context) fall=smooth(static_cast<long double>(duration_ns-begin)/window_ticks,
                -static_cast<long double>(finish-begin)/window_ticks);
            Local taper{},mean{},full=shifted(0);
            for (int i=0;i<=5;++i) for (int j=0;j<=5;++j) taper[i+j]+=rise[i]*fall[j];
            const auto plus=shifted(half_ns),minus=shifted(-half_ns);
            for (int i=0;i<=5;++i) mean[i]=(plus[i]-minus[i])*lead_seconds/window;
            for (int i=0;i<=5;++i) for (int j=0;j<=10;++j) full[i+j]+=mean[i]*taper[j];
            // Fit only the high-degree remainder. It and its first two
            // derivatives vanish at zero, so endpoint matching never subtracts
            // the large absolute position or velocity from its own prediction.
            long double value=0,first=0,second=0;
            for (int k=6;k<16;++k) {
                value+=full[k];first+=k*full[k];second+=k*(k-1)*full[k];
            }
            full[3]+=10*value-4*first+0.5L*second;
            full[4]+=-15*value+7*first-second;
            full[5]+=6*value-3*first+0.5L*second;
            long double power=1;
            for (int k=0;k<=5;++k) {
                piece->coefficients[joint].value[k]=static_cast<double>(full[k]/power);
                power*=h;
            }
            status = mk_trajectory_append_segment(advanced, piece.get());
        }
        if (status != MK_OK) { mk_trajectory_destroy(advanced); return status; }
    } catch (const std::bad_alloc &) { mk_trajectory_destroy(advanced); return MK_ERROR_OUT_OF_MEMORY; }
    *out_trajectory = advanced;
    return MK_OK;
}

mk_result MK_CALL mk_advance_joint(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
        double window_seconds, mk_trajectory_handle* out_trajectory) {
    return advance_joint_context(trajectory,joint,lead_seconds,window_seconds,0,true,out_trajectory);
}

mk_result MK_CALL mk_advance_joint_context(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
        double window_seconds, int64_t origin_ns, uint32_t final_context, mk_trajectory_handle* out_trajectory) {
    if (out_trajectory) out_trajectory->id=0;
    if (final_context>1) return MK_ERROR_INVALID_ARGUMENT;
    return advance_joint_context(trajectory,joint,lead_seconds,window_seconds,origin_ns,final_context!=0,out_trajectory);
}

mk_result MK_CALL mk_merge_segments(mk_trajectory_handle trajectory, const double *position_tolerance,
                                    const double *velocity_tolerance, const double *acceleration_tolerance,
                                    const double *velocity_limit, const double *acceleration_limit,
                                    const double *position_lower, const double *position_upper,
                                    uint32_t joint_count, double max_duration_seconds,
                                    mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    uint32_t joints = 0;
    const auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    if (joints != joint_count) return MK_ERROR_INVALID_ARGUMENT;
    return motionkit::merge_trajectory(trajectory, {position_tolerance, velocity_tolerance, acceleration_tolerance,
        velocity_limit, acceleration_limit, position_lower, position_upper, max_duration_seconds}, out_trajectory);
}

mk_result MK_CALL mk_merge_segments_position_budget(mk_trajectory_handle trajectory,const double *position_tolerance,
    const double *velocity_limit,const double *acceleration_limit,const double *jerk_limit,const double *position_lower,const double *position_upper,
    uint32_t joint_count,double max_duration_seconds,mk_trajectory_handle *out_trajectory) {
    if(!out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id=0;
    if(!jerk_limit)return MK_ERROR_INVALID_ARGUMENT;
    uint32_t joints=0;
    const auto status=mk_trajectory_joint_count(trajectory,&joints);
    if(status!=MK_OK)return status;
    if(joints!=joint_count)return MK_ERROR_INVALID_ARGUMENT;
    return motionkit::merge_trajectory_position_budget(trajectory,{position_tolerance,nullptr,nullptr,
        velocity_limit,acceleration_limit,position_lower,position_upper,max_duration_seconds,INT64_MAX,jerk_limit},out_trajectory);
}

mk_result MK_CALL mk_shape_trajectory(mk_trajectory_handle trajectory, const uint32_t *impulse_counts,
                                       const double *delays_seconds, const double *amplitudes, uint32_t joint_count,
                                       uint32_t table_size, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    if (!impulse_counts || !delays_seconds || !amplitudes || joint_count == 0 ||
        table_size != joint_count * static_cast<uint32_t>(MK_MAX_SHAPER_IMPULSES))
        return MK_ERROR_INVALID_ARGUMENT;
    constexpr uint32_t kSlots = MK_MAX_SHAPER_IMPULSES;
    std::vector<int64_t> delay_ns(table_size, 0);
    for (uint32_t j = 0; j < joint_count; ++j) {
        if (impulse_counts[j] == 0 || impulse_counts[j] > kSlots) return MK_ERROR_INVALID_ARGUMENT;
        double sum = 0.0;
        for (uint32_t i = 0; i < impulse_counts[j]; ++i) {
            const double delay = delays_seconds[j * kSlots + i], amplitude = amplitudes[j * kSlots + i];
            if (!std::isfinite(delay) || delay < 0.0 || delay > 60.0 || !std::isfinite(amplitude) || !(amplitude > 0.0))
                return MK_ERROR_INVALID_ARGUMENT;
            delay_ns[j * kSlots + i] = static_cast<int64_t>(std::llround(delay * 1e9));
            sum += amplitude;
        }
        if (std::abs(sum - 1.0) > 1e-6) return MK_ERROR_INVALID_ARGUMENT;
    }
    uint32_t joints = 0, count = 0;
    auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    if (joints != joint_count) return MK_ERROR_INVALID_ARGUMENT;
    status = mk_trajectory_segment_count(trajectory, &count);
    if (status != MK_OK) return status;
    if (count == 0) return MK_ERROR_INVALID_ARGUMENT;
    constexpr int kTerms = MK_MAX_DEGREE + 1;
    mk_trajectory_handle shaped{};
    status = mk_trajectory_create(joints, &shaped);
    if (status != MK_OK) return status;
    try {
        // The input in compact form: where each segment starts, how long it is, its degree and its coefficients.
        std::vector<int64_t> start(count), length(count);
        std::vector<uint8_t> degree(count);
        std::vector<double> coefficient(static_cast<size_t>(count) * joints * kTerms, 0.0);
        {
            auto segment = std::make_unique<mk_segment>();
            for (uint32_t s = 0; s < count; ++s) {
                *segment = mk_segment{};
                segment->struct_size = sizeof(mk_segment);
                status = mk_trajectory_get_segment(trajectory, s, segment.get());
                if (status != MK_OK) { mk_trajectory_destroy(shaped); return status; }
                start[s] = segment->t0_ns;
                length[s] = segment->duration_ns;
                degree[s] = static_cast<uint8_t>(segment->degree);
                for (uint32_t j = 0; j < joints; ++j)
                    for (int k = 0; k < kTerms; ++k)
                        coefficient[(static_cast<size_t>(s) * joints + j) * kTerms + k] = segment->coefficients[j].value[k];
            }
        }
        const int64_t origin = start[0], finish = start[count - 1] + length[count - 1];
        auto coefficients_of = [&](uint32_t s, uint32_t j) { return &coefficient[(static_cast<size_t>(s) * joints + j) * kTerms]; };
        // A joint's position at the end of the last segment: where it is held afterwards.
        std::vector<double> first_position(joints), last_position(joints);
        for (uint32_t j = 0; j < joints; ++j) {
            first_position[j] = coefficients_of(0, j)[0];
            const double tau = static_cast<double>(length[count - 1]) * 1e-9;
            double p = 0.0;
            for (int k = kTerms - 1; k >= 0; --k) p = p * tau + coefficients_of(count - 1, j)[k];
            last_position[j] = p;
        }
        // Every instant at which some delayed copy of some joint changes segment, the start and the end of the result.
        std::vector<int64_t> distinct;
        for (uint32_t j = 0; j < joints; ++j)
            for (uint32_t i = 0; i < impulse_counts[j]; ++i) {
                const auto offset = delay_ns[j * kSlots + i];
                if (std::find(distinct.begin(), distinct.end(), offset) == distinct.end()) distinct.push_back(offset);
            }
        int64_t longest = 0;
        for (const auto offset : distinct) longest = std::max(longest, offset);
        std::vector<int64_t> cuts;
        cuts.reserve((static_cast<size_t>(count) + 1) * distinct.size() + 2);
        cuts.push_back(origin);
        cuts.push_back(finish + longest);
        for (const auto offset : distinct) {
            for (uint32_t s = 0; s < count; ++s) cuts.push_back(start[s] + offset);
            cuts.push_back(finish + offset);
        }
        std::sort(cuts.begin(), cuts.end());
        cuts.erase(std::unique(cuts.begin(), cuts.end()), cuts.end());
        // Index of the segment holding instant `t` (start[s] <= t < start[s] + length[s]), found from a moving guess.
        auto segment_at = [&](int64_t t) {
            const auto found = std::upper_bound(start.begin(), start.end(), t);
            return static_cast<uint32_t>(found - start.begin()) - 1;
        };
        double binomial[kTerms][kTerms] = {};
        for (int m = 0; m < kTerms; ++m) {
            binomial[m][0] = 1.0;
            for (int k = 1; k <= m; ++k) binomial[m][k] = binomial[m - 1][k - 1] + (k <= m - 1 ? binomial[m - 1][k] : 0.0);
        }
        auto output = std::make_unique<mk_segment>();
        for (size_t c = 0; c + 1 < cuts.size(); ++c) {
            const int64_t u0 = cuts[c], u1 = cuts[c + 1];
            *output = mk_segment{};
            output->struct_size = sizeof(mk_segment);
            output->t0_ns = u0;
            output->duration_ns = u1 - u0;
            uint32_t used_degree = 0;
            for (uint32_t j = 0; j < joints; ++j) {
                double sum[kTerms] = {};
                for (uint32_t i = 0; i < impulse_counts[j]; ++i) {
                    const double amplitude = amplitudes[j * kSlots + i];
                    const int64_t begin = u0 - delay_ns[j * kSlots + i];
                    // The copy is in the segment it spends the interval in (its middle says which, for a cut that was dropped
                    // as too close leaves a change of segment a hair inside the interval).
                    const int64_t middle = begin + (u1 - u0) / 2;
                    if (middle < origin) { sum[0] += amplitude * first_position[j]; continue; }
                    if (middle >= finish) { sum[0] += amplitude * last_position[j]; continue; }
                    const uint32_t s = segment_at(middle);
                    used_degree = std::max<uint32_t>(used_degree, degree[s]);
                    // The segment's polynomial in the time since `u0`: its coefficients moved by `shift` seconds.
                    const double shift = static_cast<double>(begin - start[s]) * 1e-9;
                    const double *source = coefficients_of(s, j);
                    for (int k = 0; k <= static_cast<int>(degree[s]); ++k) {
                        double moved = 0.0, power = 1.0;
                        for (int m = k; m <= static_cast<int>(degree[s]); ++m) {
                            moved += binomial[m][k] * source[m] * power;
                            power *= shift;
                        }
                        sum[k] += amplitude * moved;
                    }
                }
                for (int k = 0; k < kTerms; ++k) output->coefficients[j].value[k] = sum[k];
            }
            output->joint_count = joints;
            output->degree = used_degree;
            status = mk_trajectory_append_segment(shaped, output.get());
            if (status != MK_OK) { mk_trajectory_destroy(shaped); return status; }
        }
    } catch (const std::bad_alloc &) { mk_trajectory_destroy(shaped); return MK_ERROR_OUT_OF_MEMORY; }
    *out_trajectory = shaped;
    return MK_OK;
}

mk_result MK_CALL mk_time_law_binding_count(mk_time_law_handle law,
                                             uint32_t *out_count) {
    if (!out_count) return MK_ERROR_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    const auto found = laws.find(law.id);
    if (found == laws.end()) return MK_ERROR_INVALID_HANDLE;
    ensure_bindings(*found->second);
    *out_count = static_cast<uint32_t>(found->second->bindings.size());
    return MK_OK;
}

mk_result MK_CALL mk_time_law_get_binding(mk_time_law_handle law,
                                          uint32_t index, mk_timing_binding *out_binding) {
    if (!out_binding || out_binding->struct_size < sizeof(*out_binding))
        return MK_ERROR_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    const auto found = laws.find(law.id);
    if (found == laws.end()) return MK_ERROR_INVALID_HANDLE;
    ensure_bindings(*found->second);
    if (index >= found->second->bindings.size()) return MK_ERROR_INVALID_ARGUMENT;
    *out_binding = found->second->bindings[index];
    return MK_OK;
}

} // extern C
