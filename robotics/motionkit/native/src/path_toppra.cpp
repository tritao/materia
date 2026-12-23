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

PreparedTimingPath::PreparedTimingPath(const std::vector<mk_path_sample>& samples, const double* max_velocity,
        const double* max_acceleration, uint32_t joint_count, const double* speed_caps,
        uint32_t speed_cap_count, bool moving_boundary, bool reference,
        const double* lowering_tolerances, bool bound_intervals) {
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

std::unique_ptr<toppra::algorithm::TOPPRA> PreparedTimingPath::make_window(
        size_t window, const std::shared_ptr<toppra::solver::Seidel>& workspace) const {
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

std::unique_ptr<motionkit::RetainedWindowTiming> PreparedTimingPath::make_serial_timing() const {
        auto workspace = std::make_shared<toppra::solver::Seidel>();
        std::vector<std::unique_ptr<motionkit::RetainedWindowTiming::Algorithm>> problems;
        problems.reserve(window_first.size());
        for (size_t window = 0; window < window_first.size(); ++window)
            problems.push_back(make_window(window, workspace));
        return std::make_unique<motionkit::RetainedWindowTiming>(std::move(problems));
}

PathProfileSlice::PathProfileSlice(const std::shared_ptr<const std::vector<mk_path_sample>>& all_samples,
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
            std::vector<double>(prepared.caps.begin() + first_span, prepared.caps.begin() + after_span),
            {}, {}});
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
