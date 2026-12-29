#include "trajectory_core.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <memory>
#include <vector>

namespace motionkit {
namespace {

using Polynomial = std::array<long double, MK_MAX_DEGREE + 1>;

int degree_of(const Polynomial &coefficients, int degree) {
    while (degree > 0 && coefficients[degree] == 0.0L) --degree;
    return degree;
}

long double evaluate(const Polynomial &coefficients, int degree, long double time) {
    long double value = coefficients[degree];
    for (int index = degree - 1; index >= 0; --index)
        value = value * time + coefficients[index];
    return value;
}

bool is_zero(const Polynomial &coefficients, int degree) {
    for (int index = 0; index <= degree; ++index)
        if (coefficients[index] != 0.0L) return false;
    return true;
}

Polynomial derivative(const Polynomial &coefficients, int degree) {
    Polynomial result{};
    for (int index = 1; index <= degree; ++index)
        result[index - 1] = coefficients[index] * index;
    return result;
}

void unique_sorted(std::vector<long double> &roots) {
    std::sort(roots.begin(), roots.end());
    roots.erase(std::unique(roots.begin(), roots.end(), [](long double a, long double b) {
        return std::abs(a - b) <= 1e-13L;
    }), roots.end());
}

/** Closed-form real roots for degree one through three. */
std::vector<long double> closed_roots(const Polynomial &coefficients, int requested_degree) {
    const int degree = degree_of(coefficients, requested_degree);
    std::vector<long double> roots;
    if (degree == 0) return roots;
    if (degree == 1) {
        roots.push_back(-coefficients[0] / coefficients[1]);
    } else if (degree == 2) {
        const long double a = coefficients[2], b = coefficients[1], c = coefficients[0];
        const long double discriminant = b * b - 4.0L * a * c;
        if (discriminant < 0.0L) return roots;
        const long double square_root = std::sqrt(discriminant);
        const long double q = -0.5L * (b + std::copysign(square_root, b));
        if (q == 0.0L) roots.push_back(-b / (2.0L * a));
        else { roots.push_back(q / a); roots.push_back(c / q); }
    } else {
        const long double a = coefficients[3];
        const long double b = coefficients[2] / a;
        const long double c = coefficients[1] / a;
        const long double d = coefficients[0] / a;
        const long double p = c - b * b / 3.0L;
        const long double q = 2.0L * b * b * b / 27.0L - b * c / 3.0L + d;
        const long double discriminant = q * q / 4.0L + p * p * p / 27.0L;
        const long double shift = b / 3.0L;
        if (discriminant > 0.0L) {
            const long double square_root = std::sqrt(discriminant);
            roots.push_back(std::cbrt(-q / 2.0L + square_root) +
                            std::cbrt(-q / 2.0L - square_root) - shift);
        } else if (discriminant == 0.0L) {
            const long double u = std::cbrt(-q / 2.0L);
            roots.push_back(2.0L * u - shift);
            roots.push_back(-u - shift);
        } else {
            const long double radius = 2.0L * std::sqrt(-p / 3.0L);
            const long double cosine = std::clamp((-q / 2.0L) /
                std::sqrt(-(p * p * p) / 27.0L), -1.0L, 1.0L);
            const long double angle = std::acos(cosine) / 3.0L;
            const long double two_pi_over_three = 2.0943951023931954923L;
            for (int index = 0; index < 3; ++index)
                roots.push_back(radius * std::cos(angle - index * two_pi_over_three) - shift);
        }
    }
    unique_sorted(roots);
    return roots;
}

/** Quartic roots: 64 brackets, plus cubic stationary points for tangent roots. */
std::vector<long double> quartic_roots(const Polynomial &coefficients, long double duration) {
    const auto slope = derivative(coefficients, 4);
    std::vector<long double> divisions;
    divisions.reserve(68);
    for (int index = 0; index <= 64; ++index)
        divisions.push_back(duration * index / 64.0L);
    for (long double root : closed_roots(slope, 3))
        if (root > 0.0L && root < duration) divisions.push_back(root);
    unique_sorted(divisions);
    long double scale = 1.0L;
    long double power = 1.0L;
    for (int index = 0; index <= 4; ++index) {
        scale += std::abs(coefficients[index] * power);
        power *= duration;
    }
    const long double residual_tolerance = scale * 1e-15L;
    std::vector<long double> roots;
    for (long double point : divisions)
        if (std::abs(evaluate(coefficients, 4, point)) <= residual_tolerance)
            roots.push_back(point);
    for (std::size_t index = 1; index < divisions.size(); ++index) {
        long double left = divisions[index - 1], right = divisions[index];
        long double left_value = evaluate(coefficients, 4, left);
        long double right_value = evaluate(coefficients, 4, right);
        if ((left_value < 0.0L) == (right_value < 0.0L)) continue;
        for (int iteration = 0; iteration < 96 && right - left > 1e-14L; ++iteration) {
            const long double middle = (left + right) / 2.0L;
            const long double middle_value = evaluate(coefficients, 4, middle);
            if ((left_value < 0.0L) == (middle_value < 0.0L)) {
                left = middle; left_value = middle_value;
            } else {
                right = middle; right_value = middle_value;
            }
        }
        long double root = (left + right) / 2.0L;
        const long double gradient = evaluate(slope, 3, root);
        if (gradient != 0.0L) {
            const long double refined = root - evaluate(coefficients, 4, root) / gradient;
            if (refined >= divisions[index - 1] && refined <= divisions[index]) root = refined;
        }
        roots.push_back(root);
    }
    unique_sorted(roots);
    return roots;
}

/** Bernstein's convex-hull property proves a derivative has no interior
 * zero when all controls have one strict sign. The roundoff reserve covers
 * normalization, binomial conversion and summation on double/long double.
 * Inconclusive signs retain the existing exact extrema solver. The reserve for
 * `rounded_double` is sized for double arithmetic, which the bounds are then
 * computed in (the x87 long double they used to use costs several times more,
 * and this runs for every joint of every segment of a print). */
template <class Real>
bool bernstein_bounds_in(const Polynomial &coefficients, int degree, long double duration,
                         long double &lower, long double &upper, bool rounded_double) {
    Real normalized[MK_MAX_DEGREE + 1] = {};
    Real power = 1, scale = 0;
    const Real span = static_cast<Real>(duration);
    for(int i=0;i<=degree;++i){
        normalized[i]=static_cast<Real>(coefficients[i])*power;
        if(!std::isfinite(normalized[i]) || (coefficients[i]!=0.0L && normalized[i]==0)) return false;
        scale+=std::abs(normalized[i]);power*=span;
    }
    if(!std::isfinite(scale))return false;
    const Real epsilon=rounded_double ? std::numeric_limits<double>::epsilon() :
        std::numeric_limits<long double>::epsilon();
    const Real error=512*epsilon*scale+512*static_cast<Real>(std::numeric_limits<double>::denorm_min());
    Real low=std::numeric_limits<Real>::infinity(), high=-low;
    for(int k=0;k<=degree;++k){
        Real control=0,ratio=1;
        for(int i=0;i<=k;++i){
            if(i)ratio*=static_cast<Real>(k-i+1)/static_cast<Real>(degree-i+1);
            control+=ratio*normalized[i];
        }
        low=std::min(low,control-error);high=std::max(high,control+error);
    }
    lower=low;upper=high;
    return std::isfinite(low) && std::isfinite(high);
}
bool bernstein_bounds(const Polynomial &coefficients, int degree, long double duration,
                      long double &lower, long double &upper, bool rounded_double=false) {
    return rounded_double ? bernstein_bounds_in<double>(coefficients, degree, duration, lower, upper, true)
                          : bernstein_bounds_in<long double>(coefficients, degree, duration, lower, upper, false);
}
bool derivative_range_bounds(const Polynomial &coefficients,int degree,long double duration,
                             long double &lower,long double &upper) {
    degree=degree_of(coefficients,degree);
    if(degree!=2)return bernstein_bounds(coefficients,degree,duration,lower,upper);
    // A cubic source's velocity is quadratic. Its Bernstein control polygon
    // can exceed the interior maximum enough to falsely spend a clock reserve.
    // Evaluate the endpoints and vertex in normalized time, with the same
    // outward arithmetic enclosure used by the Bernstein conversion.
    const long double a=coefficients[0],b=coefficients[1]*duration,
        c=coefficients[2]*duration*duration;
    if(!std::isfinite(a) || !std::isfinite(b) || !std::isfinite(c) ||
            (coefficients[1]!=0 && b==0) || (coefficients[2]!=0 && c==0))return false;
    const auto scale=std::abs(a)+std::abs(b)+std::abs(c);
    if(!std::isfinite(scale))return false;
    const auto error=512*std::numeric_limits<long double>::epsilon()*scale+
        512*static_cast<long double>(std::numeric_limits<double>::denorm_min());
    const auto end=(c+b)+a;
    auto low=std::min(a,end),high=std::max(a,end);
    const auto vertex=-(b/c)/2;
    if(vertex>0 && vertex<1) {
        const auto value=(c*vertex+b)*vertex+a;
        low=std::min(low,value);high=std::max(high,value);
    }
    lower=std::nextafter(low-error,-std::numeric_limits<long double>::infinity());
    upper=std::nextafter(high+error,std::numeric_limits<long double>::infinity());
    return std::isfinite(lower) && std::isfinite(upper);
}
bool strict_bernstein_sign(const Polynomial &coefficients, int degree, long double duration) {
    long double lower,upper;
    return bernstein_bounds(coefficients,degree,duration,lower,upper) && (lower>0 || upper<0);
}

std::vector<long double> roots_inside(const Polynomial &coefficients, int degree,
                                      long double duration, bool prove_monotonic) {
    // The ABI stores all segments at a maximum degree. Dispatch on the actual
    // polynomial, so a linear derivative never takes the quartic bracket scan.
    // Remove only exact zero terms; all nonzero coefficients keep their bound.
    degree = degree_of(coefficients,degree);
    if (degree <= 0 || (prove_monotonic && strict_bernstein_sign(coefficients,degree,duration))) return {};
    auto roots = degree <= 3 ? closed_roots(coefficients, degree) :
        quartic_roots(coefficients, duration);
    roots.erase(std::remove_if(roots.begin(), roots.end(), [duration](long double root) {
        return !std::isfinite(root) || root <= 0.0L || root >= duration;
    }), roots.end());
    return roots;
}

void assumption(mk_validation_report &report, const char *kind, uint32_t joint) {
    if (report.assumption_count >= MK_MAX_ASSUMPTIONS) return;
    auto &text = report.assumptions[report.assumption_count++].text;
    if (joint == UINT32_MAX)
        std::snprintf(text, MK_ASSUMPTION_LENGTH, "%s not claimed", kind);
    else
        std::snprintf(text, MK_ASSUMPTION_LENGTH, "%s not claimed for joint %u", kind, joint);
}

bool valid_limits(const Trajectory &trajectory, const mk_limits &limits) {
    if (limits.struct_size < sizeof(mk_limits) ||
        limits.joint_count != trajectory.joint_count() || trajectory.segment_count() == 0)
        return false;
    for (uint32_t joint = 0; joint < limits.joint_count; ++joint) {
        if (limits.position_claimed[joint] > 1 || (limits.derivative_claimed[joint] & ~15u) ||
            ((limits.derivative_claimed[joint] & MK_DERIVATIVE_JERK_SUMMARY_ONLY) &&
                (limits.derivative_claimed[joint] & 4u)) ||
            !std::isfinite(limits.max_velocity[joint]) || limits.max_velocity[joint] < 0.0 ||
            !std::isfinite(limits.max_acceleration[joint]) || limits.max_acceleration[joint] < 0.0 ||
            !std::isfinite(limits.max_jerk[joint]) || limits.max_jerk[joint] < 0.0)
            return false;
        if (limits.position_claimed[joint] &&
            (!std::isfinite(limits.position_lower[joint]) ||
             !std::isfinite(limits.position_upper[joint]) ||
             limits.position_lower[joint] > limits.position_upper[joint]))
            return false;
    }
    for (double limit : limits.max_continuity_jump)
        if (!std::isfinite(limit) || limit < 0.0) return false;
    const auto resolution=limits.executor_time_resolution_ns ? limits.executor_time_resolution_ns : 1;
    bool step_claimed=false;
    for(uint32_t joint=0;joint<limits.joint_count;++joint) {
        const auto allocation=limits.acceleration_step_allocation[joint];
        if(!std::isfinite(allocation) || allocation<0)return false;
        step_claimed|=allocation>0;
    }
    if(step_claimed != (limits.jerk_clock_step_window_ns!=0) ||
            (step_claimed && (limits.jerk_clock_step_window_ns-1)/resolution>=4))return false;
    return true;
}

void observe(mk_validation_report &report, std::array<long double, MK_CHECK_COUNT> &scores,
             uint32_t kind, uint32_t joint, uint32_t derivative_order,
             double value, double time_seconds, double limit, double margin,
             double tolerance, long double score,
             bool failed) {
    auto &check = report.checks[kind];
    // An unclaimed jerk measurement may be infinite. A failed claim must
    // still name its own offending joint, including with mixed joint claims.
    if (failed && check.status != MK_CHECK_FAILED)
        scores[kind] = -std::numeric_limits<long double>::infinity();
    if ((check.status != MK_CHECK_FAILED || failed) && score > scores[kind]) {
        scores[kind] = score;
        check.joint = joint;
        check.method = MK_CHECK_METHOD_EXACT;
        check.derivative_order = derivative_order;
        check.value = value;
        check.time_seconds = time_seconds;
        check.limit = limit;
        check.margin = margin;
        check.tolerance = tolerance;
    }
    if (failed) check.status = MK_CHECK_FAILED;
}

using DerivativeMaxima = std::array<std::array<double, 5>, MK_MAX_JOINTS>;

/** Extrema through snap: each check's clock tolerance reads the next derivative.
 * Exact jerk measurements need all four. An explicitly unclaimed hull summary
 * needs only through jerk for acceleration's clock tolerance. */
void compute_derivative_maxima(const Trajectory &trajectory, const mk_limits &limits, bool prove_monotonic,
                               DerivativeMaxima &maxima) {
    maxima = {};
    for (uint32_t index = 0; index < trajectory.segment_count(); ++index) {
        const auto *coeffs = trajectory.segment_coefficients(index);
        const uint32_t seg_degree = trajectory.segment_degree(index);
        const long double duration = static_cast<long double>(trajectory.segment_duration(index)) / 1e9L;
        for (uint32_t joint = 0; joint < trajectory.joint_count(); ++joint) {
            Polynomial polynomial{};
            for (uint32_t coefficient = 0; coefficient <= seg_degree; ++coefficient)
                polynomial[coefficient] = coeffs[joint].value[coefficient];
            int degree = static_cast<int>(seg_degree);
            int actual_degree = degree_of(polynomial, degree);
            for (uint32_t order = 1; order <= ((limits.derivative_claimed[joint] & MK_DERIVATIVE_JERK_SUMMARY_ONLY) ? 3u : 4u); ++order) {
                polynomial = derivative(polynomial, degree);
                degree = std::max(0, degree - 1);
                actual_degree = std::max(0, actual_degree - 1);
                // A joint that holds still in the segment (the usual one) has no derivatives to find the extremes of.
                if (actual_degree == 0 && polynomial[0] == 0.0L) continue;
                // Constant and affine derivatives attain their absolute maximum
                // at an endpoint. No hull conversion or root storage is needed;
                // evaluate in the original degree to preserve report arithmetic.
                if (prove_monotonic && actual_degree <= 1) {
                    maxima[joint][order] = std::max(maxima[joint][order],
                        static_cast<double>(std::abs(evaluate(polynomial, degree, 0.0L))));
                    maxima[joint][order] = std::max(maxima[joint][order],
                        static_cast<double>(std::abs(evaluate(polynomial, degree, duration))));
                    continue;
                }
                long double lower,upper;
                // A continuous hull below the existing exact maximum cannot
                // change the quantization reserve. Keep its exact value.
                if(prove_monotonic && bernstein_bounds(polynomial,actual_degree,duration,lower,upper,true) &&
                    std::max(std::abs(lower),std::abs(upper))<maxima[joint][order])continue;
                std::vector<long double> times{0.0L, duration};
                const auto critical = roots_inside(derivative(polynomial, degree),
                    std::max(0, degree - 1), duration, prove_monotonic);
                times.insert(times.end(), critical.begin(), critical.end());
                for (const long double time : times)
                    maxima[joint][order] = std::max(maxima[joint][order],
                        static_cast<double>(std::abs(evaluate(polynomial, degree, time))));
            }
        }
    }
}

double comparison_tolerance(double magnitude_scale, double next_derivative_maximum,
                            uint64_t resolution_ns) {
    // 1e-9 relative slack covers floating-point comparisons. The 1e-6
    // relative cap matches RobotKit's existing chord-velocity slack and
    // prevents extreme higher derivatives from widening the limit unchecked.
    constexpr double relative_epsilon = 1e-9;
    constexpr double maximum_relative_tolerance = 1e-6;
    const long double quantization = static_cast<long double>(next_derivative_maximum) *
        static_cast<long double>(resolution_ns) * 0.5e-9L;
    return static_cast<double>(std::min(
        std::max(static_cast<long double>(relative_epsilon * magnitude_scale), quantization),
        static_cast<long double>(maximum_relative_tolerance * magnitude_scale)));
}

double position_comparison_tolerance(double lower, double upper,
                                     double maximum_velocity, uint64_t resolution_ns) {
    // Positions are affine: shifting the joint origin must not change its
    // tolerance. A degenerate range uses a 1e-12 absolute comparison floor
    // (the same floor as a 1e-3 range under the 1e-9 relative rule).
    const long double range = static_cast<long double>(upper) - lower;
    const double scale = range > 0.0L
        ? static_cast<double>(std::min(range,
            static_cast<long double>(std::numeric_limits<double>::max())))
        : 1e-3;
    return comparison_tolerance(scale, maximum_velocity, resolution_ns);
}

} // namespace

mk_result position_bounds(const Trajectory &trajectory, int64_t start_ns, int64_t end_ns,
                          mk_position_bounds &out) {
    const auto count = trajectory.segment_count();
    if (!count || start_ns > end_ns) return MK_ERROR_INVALID_ARGUMENT;
    const auto first = trajectory.segment(0), last = trajectory.segment(count - 1);
    if (start_ns < first.t0_ns || end_ns > last.t0_ns + last.duration_ns)
        return MK_ERROR_INVALID_ARGUMENT;
    out = {};
    out.struct_size = sizeof(out);
    out.joint_count = trajectory.joint_count();
    std::fill_n(out.lower, out.joint_count, std::numeric_limits<double>::infinity());
    std::fill_n(out.upper, out.joint_count, -std::numeric_limits<double>::infinity());
    for (uint32_t index = 0; index < count; ++index) {
        const auto segment = trajectory.segment(index);
        const auto begin = std::max(start_ns, segment.t0_ns);
        const auto end = std::min(end_ns, segment.t0_ns + segment.duration_ns);
        if (begin > end) continue;
        const long double offset = static_cast<long double>(begin - segment.t0_ns) * 1e-9L;
        const long double span = static_cast<long double>(end - begin) * 1e-9L;
        const long double extent = static_cast<long double>(end - segment.t0_ns) * 1e-9L;
        for (uint32_t joint = 0; joint < out.joint_count; ++joint) {
            Polynomial shifted{};
            // Translate p(t) to p(offset + u). The same Bernstein enclosure
            // used by validation then covers u in [0, span].
            for (uint32_t power = 0; power <= segment.degree; ++power) {
                long double factor = 1.0L, choose = 1.0L;
                for (uint32_t source = power; source <= segment.degree; ++source) {
                    shifted[power] += segment.coefficients[joint].value[source] * choose * factor;
                    factor *= offset;
                    choose *= static_cast<long double>(source + 1) / (source + 1 - power);
                }
            }
            long double scale = 0.0L, factor = 1.0L;
            for (uint32_t power = 0; power <= segment.degree; ++power) {
                scale += std::abs(segment.coefficients[joint].value[power]) * factor;
                factor *= extent;
            }
            // In addition to conversion roundoff, cover translation and the
            // executor's double Horner evaluation and nanosecond conversion.
            const long double reserve = 512 * std::numeric_limits<double>::epsilon() * scale +
                512 * static_cast<long double>(std::numeric_limits<double>::denorm_min());
            long double low, high;
            if (!std::isfinite(scale) ||
                !bernstein_bounds(shifted, span == 0 ? 0 : segment.degree, span, low, high, true))
                return MK_ERROR_UNSUPPORTED;
            const double lower = std::nextafter(static_cast<double>(low - reserve), -INFINITY);
            const double upper = std::nextafter(static_cast<double>(high + reserve), INFINITY);
            if (!std::isfinite(lower) || !std::isfinite(upper)) return MK_ERROR_UNSUPPORTED;
            out.lower[joint] = std::min(out.lower[joint], lower);
            out.upper[joint] = std::max(out.upper[joint], upper);
        }
    }
    return MK_OK;
}

bool bound_polynomial_derivatives(const double *coefficients,std::uint32_t degree,
        long double duration,std::array<long double,3> &out) noexcept {
    if(!coefficients || degree>MK_MAX_DEGREE || !std::isfinite(duration) || duration<=0)return false;
    Polynomial polynomial{};
    for(std::uint32_t i=0;i<=degree;++i) {
        if(!std::isfinite(coefficients[i]))return false;
        polynomial[i]=coefficients[i];
    }
    std::array<long double,3> result{};
    auto d=static_cast<int>(degree);
    for(unsigned order=0;order<3;++order) {
        polynomial=derivative(polynomial,d);
        d=std::max(0,d-1);
        if(is_zero(polynomial,d))continue;
        long double lower,upper;
        if(!derivative_range_bounds(polynomial,d,duration,lower,upper))return false;
        result[order]=std::nextafter(std::max(std::abs(lower),std::abs(upper)),
            std::numeric_limits<long double>::infinity());
        if(!std::isfinite(result[order]))return false;
    }
    out=result;
    return true;
}

bool bound_segment_derivatives(const mk_segment &segment,SegmentDerivativeBounds &out) noexcept {
    if(segment.struct_size!=sizeof(segment) || !segment.joint_count ||
            segment.joint_count>MK_MAX_JOINTS || segment.degree>MK_MAX_DEGREE ||
            segment.t0_ns<0 || segment.duration_ns<=0 ||
            segment.t0_ns>INT64_MAX-segment.duration_ns)return false;
    SegmentDerivativeBounds result{};
    const auto duration=static_cast<long double>(segment.duration_ns)/1e9L;
    for(uint32_t joint=0;joint<segment.joint_count;++joint)
        if(!bound_polynomial_derivatives(segment.coefficients[joint].value,segment.degree,
                duration,result[joint]))return false;
    out=result;
    return true;
}

void admit_start(const mk_limits &limits, uint32_t joint, double start, double tolerance,
                 double &lower, double &upper) {
    lower = limits.position_lower[joint];
    upper = limits.position_upper[joint];
    if (!(tolerance > 0.0)) return;
    if (start < lower && start >= lower - tolerance) lower = start;
    if (start > upper && start <= upper + tolerance) upper = start;
}

mk_result validate(const Trajectory &trajectory, const mk_limits &requested,
                   mk_validation_report &report) {
    if (!valid_limits(trajectory, requested)) return MK_ERROR_INVALID_ARGUMENT;
    struct Scratch {
        mk_limits limits{};
        DerivativeMaxima maxima{};
        mk_trajectory_state state_a{};
        mk_trajectory_state state_b{};
    };
    auto scratch = std::make_unique<Scratch>();
    // A joint resting just outside a claimed bound within its start tolerance begins there.
    mk_limits &limits = scratch->limits;
    limits = requested;
    if (requested.struct_size >= sizeof(mk_limits)) {
        mk_trajectory_state &first = scratch->state_a;
        first = {};
        evaluate_coefficients(trajectory.segment_coefficients(0), trajectory.segment_degree(0),
            trajectory.joint_count(), 0.0, first);
        for (uint32_t joint = 0; joint < limits.joint_count; ++joint)
            if (limits.position_claimed[joint])
                admit_start(requested, joint, first.position[joint], requested.position_start_tolerance[joint],
                    limits.position_lower[joint], limits.position_upper[joint]);
    }
    report = {};
    report.struct_size = sizeof(report);
    report.collision.status = MK_CHECK_UNCHECKED;
    report.collision.joint = UINT32_MAX;
    report.collision_pair.object_a = UINT32_MAX;
    report.collision_pair.object_b = UINT32_MAX;
    report.model_revision = limits.model_revision;
    report.calibration_revision = limits.calibration_revision;
    report.trajectory_revision = trajectory.revision();
    report.executor_time_resolution_ns =
        limits.executor_time_resolution_ns != 0 ? limits.executor_time_resolution_ns : 1;
    const char *audit=std::getenv("PROCESS_PATH_VERIFY_EXECUTION");
    const bool prove_monotonic=!(audit && audit[0]=='1' && audit[1]=='\0');
    DerivativeMaxima &maxima = scratch->maxima;
    compute_derivative_maxima(trajectory, limits, prove_monotonic, maxima);
    for (uint32_t joint = 0; joint < trajectory.joint_count(); ++joint)
        for (uint32_t order = 1; order <= ((limits.derivative_claimed[joint] & MK_DERIVATIVE_JERK_SUMMARY_ONLY) ? 3u : 4u); ++order)
            if (!std::isfinite(maxima[joint][order])) return MK_ERROR_INVALID_ARGUMENT;
    std::array<long double, MK_CHECK_COUNT> scores;
    scores.fill(-std::numeric_limits<long double>::infinity());
    std::array<bool, MK_CHECK_COUNT> unchecked{};
    for (auto &check : report.checks) {
        check.status = MK_CHECK_PASSED;
        check.joint = UINT32_MAX;
    }
    unchecked[MK_CHECK_TASK_SPACE] = true;
    for (uint32_t joint = 0; joint < limits.joint_count; ++joint) {
        if (!limits.position_claimed[joint]) {
            unchecked[MK_CHECK_POSITION] = true; assumption(report, "position limit", joint);
        }
        if (!(limits.derivative_claimed[joint] & 1)) {
            unchecked[MK_CHECK_VELOCITY] = true; assumption(report, "velocity limit", joint);
        }
        if (!(limits.derivative_claimed[joint] & 2)) {
            unchecked[MK_CHECK_ACCELERATION] = true; assumption(report, "acceleration limit", joint);
        }
        if (!(limits.derivative_claimed[joint] & 4)) {
            unchecked[MK_CHECK_JERK] = true; assumption(report,
                (limits.derivative_claimed[joint] & MK_DERIVATIVE_JERK_SUMMARY_ONLY)
                    ? "jerk unchecked; coefficient-hull summary only" : "jerk limit", joint);
        }
    }
    for (uint32_t order = 0; order < 3; ++order) {
        bool claimed=limits.max_continuity_jump[order]>0;
        if(order==2 && !claimed) {
            claimed=true;
            for(uint32_t joint=0;joint<trajectory.joint_count();++joint)
                claimed &= limits.acceleration_step_allocation[joint]>0;
        }
        if (!claimed) {
            unchecked[MK_CHECK_CONTINUITY] = true;
            if (report.assumption_count < MK_MAX_ASSUMPTIONS)
                std::snprintf(report.assumptions[report.assumption_count++].text,
                    MK_ASSUMPTION_LENGTH, "C%u continuity limit not claimed", order);
        }
    }

    // Splitting a sustained excessive jerk into nanosecond cells must not
    // turn it into a sequence of independently admitted acceleration steps.
    const auto clock_window=limits.jerk_clock_step_window_ns;
    std::vector<uint32_t> clock_begin,clock_end;
    if(clock_window){clock_begin.resize(trajectory.segment_count());clock_end.resize(trajectory.segment_count());}
    if(clock_window)for(uint32_t first=0;first<trajectory.segment_count();) {
        if(static_cast<uint64_t>(trajectory.segment_duration(first))>clock_window){++first;continue;}
        uint32_t last=first;uint64_t total=0;
        while(last<trajectory.segment_count() &&
                static_cast<uint64_t>(trajectory.segment_duration(last))<=clock_window &&
                (last==first || trajectory.segment_start(last-1)+trajectory.segment_duration(last-1)==
                    trajectory.segment_start(last))) {
            total+=static_cast<uint64_t>(trajectory.segment_duration(last));++last;
        }
        if(total<=clock_window)for(auto cell=first;cell<last;++cell) {
            clock_begin[cell]=first;clock_end[cell]=last;
        }
        first=last;
    }
    uint32_t clock_step_count=0;
    for (uint32_t index = 0; index < trajectory.segment_count(); ++index) {
        const auto *seg_coeffs = trajectory.segment_coefficients(index);
        const int64_t seg_t0 = trajectory.segment_start(index);
        const int64_t seg_dur = trajectory.segment_duration(index);
        const uint32_t seg_deg = trajectory.segment_degree(index);
        const long double duration = static_cast<long double>(seg_dur) / 1e9L;
        for (uint32_t joint = 0; joint < trajectory.joint_count(); ++joint) {
            double clock_jerk_extra=0;
            if(clock_window && limits.acceleration_step_allocation[joint]>0 &&
                    clock_end[index] && (limits.derivative_claimed[joint]&4)) {
                // Bound TOTAL variation across the whole short group, not its
                // net endpoint change or a fresh budget for every tiny cell.
                long double change=0,local_bound=0;
                for(auto cell=clock_begin[index];cell<clock_end[index];++cell) {
                    const auto *part_coeffs = trajectory.segment_coefficients(cell);
                    const uint32_t part_deg = trajectory.segment_degree(cell);
                    const long double dt=trajectory.segment_duration(cell)*1e-9L;
                    long double bound=0,power=1;
                    for(uint32_t k=3;k<=part_deg;++k) {
                        bound+=std::abs(static_cast<long double>(part_coeffs[joint].value[k]))*
                            k*(k-1)*(k-2)*power;
                        power*=dt;
                    }
                    change+=bound*dt;
                    if(cell+1<clock_end[index]) {
                        mk_trajectory_state &end_state = scratch->state_a;
                        end_state = {};
                        evaluate_coefficients(part_coeffs, part_deg, trajectory.joint_count(),
                            static_cast<double>(dt), end_state);
                        const auto next_acceleration=2*trajectory.segment_coefficients(cell+1)[joint].value[2];
                        change+=std::abs(end_state.acceleration[joint]-next_acceleration);
                    }
                    if(cell==index)local_bound=bound;
                }
                if(change<=limits.acceleration_step_allocation[joint] && local_bound>limits.max_jerk[joint]) {
                    clock_jerk_extra=std::nextafter(static_cast<double>(local_bound),
                        std::numeric_limits<double>::infinity())-limits.max_jerk[joint];
                    ++clock_step_count;
                }
            }
            Polynomial polynomial{};
            for (uint32_t coefficient = 0; coefficient <= seg_deg; ++coefficient)
                polynomial[coefficient] = seg_coeffs[joint].value[coefficient];
            int degree = static_cast<int>(seg_deg);
            int actual_degree = degree_of(polynomial, degree);
            for (uint32_t order = 0; order <= 3; ++order) {
                const bool claimed = order == 0 ? limits.position_claimed[joint] != 0 :
                    order == 1 ? (limits.derivative_claimed[joint] & 1) :
                    order == 2 ? (limits.derivative_claimed[joint] & 2) :
                                 (limits.derivative_claimed[joint] & 4);
                if (order == 3 && (limits.derivative_claimed[joint] & MK_DERIVATIVE_JERK_SUMMARY_ONLY)) {
                    long double lower, upper;
                    if (!bernstein_bounds(polynomial, actual_degree, duration, lower, upper, true))
                        return MK_ERROR_INVALID_ARGUMENT;
                    const double bound = static_cast<double>(std::max(std::abs(lower), std::abs(upper)));
                    if (!std::isfinite(bound)) return MK_ERROR_INVALID_ARGUMENT;
                    observe(report, scores, MK_CHECK_JERK, joint, 3, bound, 0,
                        limits.max_jerk[joint], limits.max_jerk[joint]-bound, 0, bound, false);
                    if (report.checks[MK_CHECK_JERK].joint == joint)
                        report.checks[MK_CHECK_JERK].method = MK_CHECK_METHOD_BOUND;
                    continue;
                }
                bool dominated=false;
                const bool endpoint_extrema = prove_monotonic && actual_degree <= 1;
                if(claimed && order==0 && prove_monotonic){
                    long double lower,upper;
                    if(bernstein_bounds(polynomial,actual_degree,duration,lower,upper,true)){
                        const double tolerance=position_comparison_tolerance(limits.position_lower[joint],
                            limits.position_upper[joint],maxima[joint][1],report.executor_time_resolution_ns);
                        const long double excess=std::max(upper-limits.position_upper[joint],
                            limits.position_lower[joint]-lower);
                        dominated=(excess-tolerance)/std::max(1.0,limits.position_upper[joint]-
                            limits.position_lower[joint])<scores[MK_CHECK_POSITION];
                    }
                }
                if(claimed && order>=1 && prove_monotonic){
                    // The same proof for a derivative: a segment whose hull stays under the worst score so far
                    // changes neither the worst value nor the verdict (a failure scores above zero, so an earlier one
                    // is already recorded).
                    long double lower = 0.0L, upper = 0.0L;
                    if((actual_degree == 0 && polynomial[0] == 0.0L) || bernstein_bounds(polynomial,actual_degree,duration,lower,upper,true)){
                        const double limit = order == 1 ? limits.max_velocity[joint] :
                            order == 2 ? limits.max_acceleration[joint] : limits.max_jerk[joint];
                        const double tolerance = comparison_tolerance(std::abs(limit),
                            maxima[joint][order + 1], report.executor_time_resolution_ns)+
                            (order==3 ? clock_jerk_extra : 0);
                        const long double bound = std::max(std::abs(lower), std::abs(upper));
                        const double scale = std::max({limit, tolerance, 1e-30});
                        // Unclaimed measurements use physical magnitudes,
                        // whereas claims use normalized excess. Those scores
                        // cannot prove dominance over a new claimed check.
                        dominated = (!unchecked[order] ||
                            report.checks[order].status == MK_CHECK_FAILED) &&
                            (bound - limit - tolerance) / scale < scores[order];
                    }
                }
                // Dominance preserves the original worst value, time and joint.
                if ((claimed || order >= 1) && !dominated) {
                    std::vector<long double> critical;
                    if (!endpoint_extrema) {
                        const auto next = derivative(polynomial, degree);
                        critical = roots_inside(next, std::max(0, degree - 1), duration, prove_monotonic);
                    }
                    // Preserve endpoint-first report ordering without allocating
                    // an endpoint vector for every constant or affine check.
                    for (size_t point = 0; point < critical.size() + 2; ++point) {
                        const long double local_time = point == 0 ? 0.0L :
                            point == 1 ? duration : critical[point - 2];
                        const double value = static_cast<double>(evaluate(polynomial, degree, local_time));
                        if (!std::isfinite(value)) return MK_ERROR_INVALID_ARGUMENT;
                        const double time_seconds = static_cast<double>(seg_t0) * 1e-9 +
                            static_cast<double>(local_time);
                        if (order == 0) {
                            const double upper = limits.position_upper[joint];
                            const double lower = limits.position_lower[joint];
                            const bool upper_side = value - upper >= lower - value;
                            const double limit = upper_side ? upper : lower;
                            const long double excess = upper_side ? value - upper : lower - value;
                            const double tolerance = position_comparison_tolerance(lower, upper,
                                maxima[joint][1], report.executor_time_resolution_ns);
                            const double margin = -static_cast<double>(excess);
                            const long double score = (excess - tolerance) /
                                std::max(1.0, upper - lower);
                            observe(report, scores, MK_CHECK_POSITION, joint, 0, value,
                                time_seconds, limit, margin, tolerance, score,
                                margin < -tolerance);
                        } else {
                            const double limit = order == 1 ? limits.max_velocity[joint] :
                                order == 2 ? limits.max_acceleration[joint] : limits.max_jerk[joint];
                            const double magnitude = std::abs(value);
                            const double tolerance = comparison_tolerance(std::abs(limit),
                                maxima[joint][order + 1], report.executor_time_resolution_ns)+
                            (order==3 ? clock_jerk_extra : 0);
                            const double margin = limit - magnitude;
                            const double scale = std::max({limit, tolerance, 1e-30});
                            observe(report, scores, order, joint, order, magnitude,
                                time_seconds, limit, margin, tolerance,
                                claimed ? (magnitude - limit - tolerance) / scale : magnitude,
                                claimed && margin < -tolerance);
                        }
                    }
                }
                polynomial = derivative(polynomial, degree);
                degree = std::max(0, degree - 1);
                actual_degree = std::max(0, actual_degree - 1);
            }
        }
    }

    if(clock_step_count && report.assumption_count<MK_MAX_ASSUMPTIONS)
        std::snprintf(report.assumptions[report.assumption_count++].text,MK_ASSUMPTION_LENGTH,
            "Clock-step jerk: %u joint-cells <=%llu ns; per-coordinate acceleration allocations",
            clock_step_count,static_cast<unsigned long long>(clock_window));

    uint32_t admitted_acceleration_seams=0;
    for (uint32_t index = 0; index + 1 < trajectory.segment_count(); ++index) {
        const auto *before_coeffs = trajectory.segment_coefficients(index);
        const auto *after_coeffs = trajectory.segment_coefficients(index + 1);
        const uint32_t before_deg = trajectory.segment_degree(index);
        const uint32_t after_deg = trajectory.segment_degree(index + 1);
        const int64_t before_t0 = trajectory.segment_start(index);
        const int64_t before_dur = trajectory.segment_duration(index);
        const int64_t after_t0 = trajectory.segment_start(index + 1);
        const int64_t after_dur = trajectory.segment_duration(index + 1);
        mk_trajectory_state &left = scratch->state_a, &right = scratch->state_b;
        left = {}; right = {};
        evaluate_coefficients(before_coeffs, before_deg, trajectory.joint_count(),
            static_cast<double>(before_dur) / 1e9, left);
        evaluate_coefficients(after_coeffs, after_deg, trajectory.joint_count(), 0.0, right);
        const double time = static_cast<double>(after_t0) * 1e-9;
        for (uint32_t joint = 0; joint < trajectory.joint_count(); ++joint) {
            const double jumps[3] = {
                std::abs(left.position[joint] - right.position[joint]),
                std::abs(left.velocity[joint] - right.velocity[joint]),
                std::abs(left.acceleration[joint] - right.acceleration[joint])
            };
            for (double jump : jumps)
                if (!std::isfinite(jump)) return MK_ERROR_INVALID_ARGUMENT;
            // A finite q''' bound requires q, q' and q'' to join continuously.
            // Within-piece extrema alone would call constant-acceleration TOPP-RA
            // stages (or degree-one chords) zero-jerk trajectories. Do not allow
            // a separately authored continuity allowance to hide an impulse.
            const double left_values[] = {left.position[joint], left.velocity[joint], left.acceleration[joint]};
            const double right_values[] = {right.position[joint], right.velocity[joint], right.acceleration[joint]};
            for (uint32_t order = 0; order < 3; ++order) {
                // Each side may have rounded its boundary by half an executor
                // tick. Also admit arithmetic roundoff in endpoint evaluation.
                const double roundoff = endpoint_roundoff(left_values[order],right_values[order]);
                // The permitted one-tick state uncertainty cannot depend on
                // which neighbouring phases happen to be present in a chunk.
                // Use its claimed derivative cap; an unclaimed row retains
                // the measured bound. This changes no within-piece limit.
                const double rated_derivatives[]={limits.max_velocity[joint],
                    limits.max_acceleration[joint],limits.max_jerk[joint]};
                const double clock_rate=(limits.derivative_claimed[joint]&(1u<<order))
                    ?rated_derivatives[order]:maxima[joint][order+1];
                const double clock = clock_rate *
                    static_cast<double>(report.executor_time_resolution_ns) * 1e-9;
                // An explicit modal allocation already includes representation
                // and clock uncertainty. Do not add J*tick or roundoff to it:
                // a coarse executor must not silently enlarge that budget.
                const bool physical_acceleration=order==2 && limits.acceleration_step_allocation[joint]>0;
                if (!physical_acceleration && jumps[order] <= roundoff + clock) continue;
                // The explicit physical clock allocation covers acceleration
                // steps as well as the short-cell jerk integrals above. A
                // rounded geometry boundary can lie between two long pieces;
                // their duration does not change the modal response of its
                // acceleration step. Position/velocity and long-span V/A/J
                // remain subject to their ordinary certificates.
                if(physical_acceleration &&
                        jumps[order]<=limits.acceleration_step_allocation[joint]) {
                    ++admitted_acceleration_seams;
                    continue;
                }
                if(std::getenv("MOTIONKIT_TRACE_JERK_JOIN") && (limits.derivative_claimed[joint]&4)) {
                    std::fprintf(stderr,"JERK_JOIN time=%.17g joint=%u order=%u left=%.17g right=%.17g jump=%.17g tolerance=%.17g\n",
                        time,joint,order,left_values[order],right_values[order],jumps[order],roundoff+clock);
                    const struct { int64_t t0, dur; uint32_t deg; const mk_joint_coefficients *coeffs; } pieces[2] = {
                        {before_t0, before_dur, before_deg, before_coeffs},
                        {after_t0, after_dur, after_deg, after_coeffs}
                    };
                    for(const auto &piece : pieces) {
                        std::fprintf(stderr,"JERK_JOIN_POLY t=%lld duration=%lld joint=%u",
                            static_cast<long long>(piece.t0),static_cast<long long>(piece.dur),joint);
                        for(unsigned k=0;k<=piece.deg;++k)
                            std::fprintf(stderr," c%u=%.17g",k,piece.coeffs[joint].value[k]);
                        std::fprintf(stderr,"\n");
                    }
                }
                const double unbounded = std::numeric_limits<double>::infinity();
                observe(report, scores, MK_CHECK_JERK, joint, order, unbounded,
                    time, limits.max_jerk[joint], -unbounded, roundoff + clock,
                    unbounded, (limits.derivative_claimed[joint] & 4) != 0);
                break;
            }
            for (uint32_t order = 0; order < 3; ++order) {
                const double limit = order==2 && limits.acceleration_step_allocation[joint]>0 ?
                    limits.acceleration_step_allocation[joint] : limits.max_continuity_jump[order];
                if (limit > 0.0) {
                    // C0 uses position uncertainty, capped by one clock quantum of
                    // observed travel. An unbounded continuous-joint range must not
                    // turn a tiny continuity claim into an unrestricted jump.
                    const double tolerance = order==2 && limits.acceleration_step_allocation[joint]>0 ? 0.0 :
                        order == 0 && limits.position_claimed[joint]
                        ? std::min(position_comparison_tolerance(limits.position_lower[joint],
                            limits.position_upper[joint], maxima[joint][1],
                            report.executor_time_resolution_ns), maxima[joint][1] * 1e-9 *
                                std::max<uint64_t>(1, report.executor_time_resolution_ns))
                        : comparison_tolerance(std::abs(limit), maxima[joint][order + 1],
                            report.executor_time_resolution_ns);
                    const double margin = limit - jumps[order];
                    const double scale = std::max({limit, tolerance, 1e-30});
                    observe(report, scores, MK_CHECK_CONTINUITY, joint, order,
                        jumps[order], time, limit, margin, tolerance,
                        (jumps[order] - limit - tolerance) / scale,
                        margin < -tolerance);
                }
            }
        }
    }
    if(admitted_acceleration_seams && report.assumption_count<MK_MAX_ASSUMPTIONS)
        std::snprintf(report.assumptions[report.assumption_count++].text,MK_ASSUMPTION_LENGTH,
            "Clock-step acceleration seams: %u; per-coordinate acceleration allocations",
            admitted_acceleration_seams);
    for (uint32_t kind = 0; kind < MK_CHECK_COUNT; ++kind)
        if (report.checks[kind].status != MK_CHECK_FAILED && unchecked[kind])
            report.checks[kind].status = MK_CHECK_UNCHECKED;
    return MK_OK;
}

} // namespace motionkit
