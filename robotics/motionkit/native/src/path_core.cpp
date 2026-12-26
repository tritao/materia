#include "path_internal.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace motionkit::path_internal {

namespace {
struct PathRegistry {
    std::mutex mutex;
    std::unordered_map<uint32_t, std::shared_ptr<const std::vector<mk_path_sample>>> paths;
    std::unordered_map<uint32_t, std::shared_ptr<Law>> laws;
};
PathRegistry& path_registry() {
    static auto* const instance = new PathRegistry();
    return *instance;
}
} // namespace

std::mutex& mutex = path_registry().mutex;
std::unordered_map<uint32_t, std::shared_ptr<const std::vector<mk_path_sample>>>& paths = path_registry().paths;
std::unordered_map<uint32_t, std::shared_ptr<Law>>& laws = path_registry().laws;
uint32_t next_path = 1;
uint32_t next_law = 1;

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
    std::vector<mk_time_stage>& transition,const motionkit::SCurveLimits* admission) {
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
    auto scalar_report=std::make_unique<mk_validation_report>();scalar_report->struct_size=sizeof(*scalar_report);
    status=mk_validate(scalar.value,&scalar_limits,scalar_report.get());
    if(status!=MK_OK)return status;
    for(auto check:{MK_CHECK_VELOCITY,MK_CHECK_ACCELERATION,MK_CHECK_JERK})
        if(scalar_report->checks[check].status!=MK_CHECK_PASSED)return MK_ERROR_LIMIT;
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

} // namespace motionkit::path_internal

using namespace motionkit::path_internal;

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
        laws.emplace(id, std::make_shared<Law>(Law{std::vector<mk_time_stage>(stages, stages + stage_count), {}, {}, {}}));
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
    if(!out_path)return MK_ERROR_INVALID_ARGUMENT;
    out_path->id=0;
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

} // extern "C"
