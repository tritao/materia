#include "path_toppra_internal.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <limits>
#include <memory>
#include <stdexcept>
#include <vector>

namespace motionkit::path_internal {

namespace {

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

} // namespace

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

} // namespace motionkit::path_internal
