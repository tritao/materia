#pragma once

#include "PhysicsBackend.hpp"
#include "convex_overlap.hpp"
#include "KinematicCarrier.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <set>
#include <utility>
#include <vector>

namespace nksim::test_backend {

// Minimal rigid-transform helpers (translation + xyzw quaternion), mirroring
// robotkit.spatial.Transform3's a_T_b convention exactly, for F4's
// kinematic child-body placement.
using Vec3 = std::array<double, 3>;
using Quat = std::array<double, 4>;

inline Quat normalize(Quat q) {
    double length = 0.0;
    for (double c : q) length += c * c;
    length = std::sqrt(length);
    if (!std::isfinite(length) || length < 1e-12) return {0.0, 0.0, 0.0, 1.0};
    for (double &c : q) c /= length;
    return q;
}

inline Quat conjugate(const Quat &q) { return {-q[0], -q[1], -q[2], q[3]}; }

inline Quat multiply(const Quat &a, const Quat &b) {
    return {
        a[3]*b[0] + a[0]*b[3] + a[1]*b[2] - a[2]*b[1],
        a[3]*b[1] - a[0]*b[2] + a[1]*b[3] + a[2]*b[0],
        a[3]*b[2] + a[0]*b[1] - a[1]*b[0] + a[2]*b[3],
        a[3]*b[3] - a[0]*b[0] - a[1]*b[1] - a[2]*b[2],
    };
}

inline Vec3 rotate(const Quat &q, const Vec3 &v) {
    const Vec3 t{
        2.0 * (q[1]*v[2] - q[2]*v[1]),
        2.0 * (q[2]*v[0] - q[0]*v[2]),
        2.0 * (q[0]*v[1] - q[1]*v[0]),
    };
    return {
        v[0] + q[3]*t[0] + q[1]*t[2] - q[2]*t[1],
        v[1] + q[3]*t[1] + q[2]*t[0] - q[0]*t[2],
        v[2] + q[3]*t[2] + q[0]*t[1] - q[1]*t[0],
    };
}

inline Vec3 add(const Vec3 &a, const Vec3 &b) { return {a[0]+b[0], a[1]+b[1], a[2]+b[2]}; }
inline Vec3 sub(const Vec3 &a, const Vec3 &b) { return {a[0]-b[0], a[1]-b[1], a[2]-b[2]}; }
inline Vec3 scale(const Vec3 &a, double s) { return {a[0]*s, a[1]*s, a[2]*s}; }

struct Xform {
    Vec3 pos{0.0, 0.0, 0.0};
    Quat rot{0.0, 0.0, 0.0, 1.0};
};

inline Xform compose(const Xform &a, const Xform &b) {
    return {add(a.pos, rotate(a.rot, b.pos)), multiply(a.rot, b.rot)};
}

inline Xform inverse(const Xform &a) {
    const auto inv_rot = conjugate(a.rot);
    return {rotate(inv_rot, scale(a.pos, -1.0)), inv_rot};
}

inline Xform motion(std::uint32_t type, const Vec3 &axis, double q, double lead) {
    if (type == NKSIM_JOINT_PRISMATIC)
        return {scale(axis, q), {0.0, 0.0, 0.0, 1.0}};
    if (type == NKSIM_JOINT_HELICAL) {
        constexpr double two_pi = 6.28318530717958647692;
        const double half = q * 0.5;
        const double s = std::sin(half);
        return {scale(axis, lead * q / two_pi), {axis[0]*s, axis[1]*s, axis[2]*s, std::cos(half)}};
    }
    if (type == NKSIM_JOINT_REVOLUTE) {
        const double half = q * 0.5;
        const double s = std::sin(half);
        return {{0.0, 0.0, 0.0}, {axis[0]*s, axis[1]*s, axis[2]*s, std::cos(half)}};
    }
    return Xform{};
}

/** Angular velocity (world frame) via first-order finite difference. */
inline Vec3 angular_velocity_from_delta(const Quat &previous, const Quat &current, double dt) {
    const auto delta = multiply(current, conjugate(previous));
    const double sin_half = std::sqrt(delta[0]*delta[0] + delta[1]*delta[1] + delta[2]*delta[2]);
    if (sin_half < 1e-12) return {0.0, 0.0, 0.0};
    double angle = 2.0 * std::atan2(sin_half, delta[3]);
    // Take the shorter rotation for a stable rate.
    constexpr double pi = 3.14159265358979323846;
    if (angle > pi) angle -= 2.0 * pi;
    const double scale_factor = angle / (sin_half * dt);
    return {delta[0]*scale_factor, delta[1]*scale_factor, delta[2]*scale_factor};
}

/** A shape's own box, before its body's pose: measured once, since a hull may have thousands of vertices. */
struct ShapeBounds {
    Vec3 center{}, half{};
    bool offset = false; // the box is not centred on the shape's origin
};

/** A shape piece's box in the world. */
struct PlacedBox {
    Vec3 center{};
    std::array<Vec3, 3> axes{};
    Vec3 half{};
    double reach = 0.0; // from the centre to a corner
};

struct TestBody {
    std::uint64_t id = 0;
    BackendBodyDesc desc{};
    BackendBodyState state{};
    std::array<double, 3> force{};
    std::array<double, 3> torque{};
    KinematicCarrier carrier;
    /** One box for each shape part, or a single box for a shape without parts. */
    std::vector<ShapeBounds> bounds;

    /** Replaces the description and measures its shape. */
    void describe(BackendBodyDesc next);
    PlacedBox placed_box(std::size_t piece) const;
};

struct TestJoint {
    std::uint32_t target_mode = NKSIM_JOINT_TARGET_POSITION;
    double effort_limit = 0;
    std::uint64_t id = 0;
    BackendJointDesc desc{};
    BackendJointState state{};
};

geometry::Overlap convex_overlap(const TestBody &a, int a_piece,
                                 const TestBody &b, int b_piece, Vec3 &witness);

class TestPhysicsBackend final : public PhysicsBackend {
public:
    std::uint32_t default_fidelity() const noexcept override { return NKSIM_FIDELITY_TEST; }

    nksim_result initialize(const nksim_world_desc &desc) override;
    nksim_result body_create(const BackendBodyDesc &desc, std::uint64_t *out_body) override;
    nksim_result body_destroy(std::uint64_t id) override;
    nksim_result body_set_state(std::uint64_t id, const BackendBodyState &state) override;
    nksim_result body_reconfigure(std::uint64_t id, const BackendBodyDesc &desc) override;
    nksim_result body_set_mass(std::uint64_t id, double mass) override;
    nksim_result body_exclude_pair(std::uint64_t first, std::uint64_t second) override;
    nksim_result body_set_motion_type(std::uint64_t id, std::uint32_t motion_type, double) override;
    nksim_result body_set_carrier(std::uint64_t id, const BackendBodyCarrier &relation) override;
    nksim_result apply_forces(const BackendBodyForce *forces, std::uint32_t count) override;
    nksim_result joint_create(const BackendJointDesc &desc, std::uint64_t *out_joint) override;
    nksim_result joint_destroy(std::uint64_t id) override;
    nksim_result joint_configure_brake(std::uint64_t, BrakeParameters) override;
    nksim_result joint_set_brake_release(std::uint64_t, bool) override;
    nksim_result joint_couple(const BackendJointCoupling &coupling) override;
    nksim_result closure_create(const BackendClosure &) override;
    nksim_result set_joint_targets(const BackendJointTarget *targets, std::uint32_t count) override;
    nksim_result contact_pair_create(const BackendContactPair &pair) override;
    nksim_result step(double dt, std::uint32_t substeps) override;
    nksim_result read_body_states(BackendBodyState *states, std::uint32_t count) override;
    nksim_result read_joint_states(BackendJointState *states, std::uint32_t count) override;
    nksim_result read_contacts(std::vector<BackendContact> &out) override;
    nksim_result joint_set_state(std::uint64_t id, double position, double velocity) override;

private:
    static double box_extent(const PlacedBox &box, const Vec3 &axis);
    static bool separate_boxes(const PlacedBox &a, const PlacedBox &b, double &least, Vec3 &normal);
    static Vec3 contact_point(const PlacedBox &a, const PlacedBox &b, const Vec3 &normal);
    void place_boxes(std::size_t body);
    nksim_result place_carriers(double phase, double dt);
    bool order_followers();
    void enforce_couplings();
    const TestJoint *parent_joint(std::uint64_t body_id) const noexcept;
    TestJoint *parent_joint(std::uint64_t body_id) noexcept;
    static void clamp_joint_position(TestJoint &joint) noexcept;
    int body_index(std::uint64_t id) const noexcept;
    nksim_result recompute_articulated_poses(double dt);
    TestBody *find_body(std::uint64_t id) noexcept;
    const TestBody *find_body(std::uint64_t id) const noexcept;
    TestJoint *find_joint(std::uint64_t id) noexcept;
    const TestJoint *find_joint(std::uint64_t id) const noexcept;

    static double dot3(const Vec3 &a, const Vec3 &b) { return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]; }
    static Vec3 cross3(const Vec3 &a, const Vec3 &b) {
        return {a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]};
    }

    struct SpatialColumn { Vec3 linear{}, angular{}; };
    struct FreeCoordinate {
        std::uint64_t body = 0, joint = 0;
        int axis = 0;
    };
    struct KinematicBias {
        Vec3 v{}, w{}, a{}, alpha{};
        bool ready = false;
    };
    struct PointVelocity {
        Vec3 v{}, w{};
    };
    struct ImpulseRow {
        std::vector<double> j, response;
        std::vector<std::size_t> active_j, active_response;
        double known = 0, inverse_effective = 0;
    };
    struct FrictionMetric { double uu = 0, uv = 0, vv = 0; };
    struct ImpulseContact {
        BackendContact contact;
        FrictionMetric sliding_metric, rolling_metric;
        ImpulseRow normal, tangent_u, tangent_v;
        std::array<ImpulseRow, 3> angular;
        std::array<double, 3> angular_impulse{};
        double torsion = 0, rolling = 0, time_constant = 0, damping_ratio = 1, compliance = 0,
               bias_factor = 0;
        Vec3 u{}, v{};
        double normal_impulse = 0, impulse_u = 0, impulse_v = 0, friction = .5;
    };
    struct LimitImpulse {
        ImpulseRow row;
        double target = 0, impulse = 0;
    };
    struct ForceBox {
        Vec3 center{}, half{};
        std::array<Vec3, 3> axes{};
    };
    struct ForceHull {
        std::vector<Vec3> vertices, normals;
        std::vector<std::vector<std::size_t>> faces;
        std::vector<std::pair<std::size_t, std::size_t>> edges;
    };
    struct BodyJacobian {
        std::vector<Vec3> linear, angular;
    };
    struct CachedManifold {
        Vec3 relative_position{}, normal{};
        Quat relative_rotation{};
        std::vector<std::pair<Vec3, double>> points;
        bool valid = false;
    };
    struct ForceBounds {
        Vec3 minimum{INFINITY, INFINITY, INFINITY}, maximum{-INFINITY, -INFINITY, -INFINITY};
        void include(const Vec3 &p) {
            for (int i = 0; i < 3; ++i) {
                minimum[i] = std::min(minimum[i], p[i]);
                maximum[i] = std::max(maximum[i], p[i]);
            }
        }
        bool overlaps(const ForceBounds &b) const {
            for (int i = 0; i < 3; ++i)
                if (maximum[i] < b.minimum[i] || b.maximum[i] < minimum[i])
                    return false;
            return true;
        }
    };

    void record_velocity_history();
    bool has_effort_axes() const;
    nksim_result advance_efforts(double h);
    std::vector<std::pair<std::uint64_t, double>> coordinate_sources(std::uint64_t id) const;
    std::vector<std::pair<std::size_t, double>> force_mapping(std::uint64_t id) const;
    std::vector<Vec3> raw_point_jacobian(std::uint64_t id, const Vec3 &point) const;
    PointVelocity body_velocity(std::uint64_t id) const;
    Vec3 point_velocity(std::uint64_t id, const Vec3 &point) const;
    double row_velocity(const ImpulseRow &row) const;
    ImpulseRow make_impulse_row(std::vector<double> jac, double known) const;
    ImpulseRow contact_row(std::uint64_t a, std::uint64_t b, const Vec3 &point, const Vec3 &direction) const;
    std::vector<Vec3> raw_angular_jacobian(std::uint64_t id) const;
    const BodyJacobian &body_jacobian(std::uint64_t id) const;
    std::vector<Vec3> point_jacobian(std::uint64_t id, const Vec3 &point) const;
    ImpulseRow angular_row(std::uint64_t a, std::uint64_t b, const Vec3 &direction) const;
    void apply_impulse(const ImpulseRow &row, double impulse);
    static FrictionMetric friction_metric(const ImpulseRow &u, const ImpulseRow &v);
    void solve_friction_disk(const ImpulseRow &u, const ImpulseRow &v, const FrictionMetric &metric,
                             double &iu, double &iv, double cap);

    static ForceBox force_box(const TestBody &b);
    static double box_radius(const ForceBox &b, const Vec3 &axis);
    static std::vector<Vec3> clip_polygon(const std::vector<Vec3> &polygon, const Vec3 &normal, double offset);
    static Vec3 closest_edge_midpoint(const Vec3 &a0, const Vec3 &a1, const Vec3 &b0, const Vec3 &b1);
    static std::pair<Vec3, Vec3> supporting_edge(const ForceBox &box, int edge_axis, const Vec3 &direction);
    static std::vector<std::pair<Vec3, double>> box_manifold(const ForceBox &a, const ForceBox &b, Vec3 &normal);
    static ForceHull force_hull(const std::vector<double> &coordinates);
    static std::vector<std::pair<Vec3, double>> hull_manifold(const ForceHull &a, const ForceHull &b, Vec3 &normal);
    static ForceHull body_hull(const TestBody &body);
    static TestBody part_body(const TestBody &body, int index);
    ForceHull cached_world_hull(const TestBody &body, int part);
    static bool derive_hull_inertia(BackendBodyDesc &desc);
    bool same_articulation(std::uint64_t a, std::uint64_t b) const;
    std::vector<std::pair<Vec3, double>> geometry_manifold(const TestBody &a, int pa, const TestBody &b,
                                                           int pb, const TestBody &piece_a,
                                                           const TestBody &piece_b, Vec3 &normal);
    static ForceBounds piece_bounds(const TestBody &piece);
    nksim_result force_step(double h);

    std::map<std::uint64_t, double> previous_joint_velocity;
    std::map<std::uint64_t, double> previous_joint_position;
    std::map<std::uint64_t, std::pair<Vec3, Vec3>> previous_root_velocity;
    std::vector<BackendContactPair> force_pairs;
    std::vector<FreeCoordinate> force_coordinates;
    std::vector<double> force_lower, force_velocity;
    std::vector<std::vector<std::size_t>> force_blocks;
    mutable std::map<std::uint64_t, BodyJacobian> step_jacobians;
    std::map<std::pair<std::uint64_t, int>, ForceHull> local_hulls;
    std::map<std::array<std::uint64_t, 4>, CachedManifold> contact_geometry;
    std::array<double, 3> gravity{};
    std::vector<TestBody> bodies;
    std::vector<std::vector<PlacedBox>> placed_boxes; // by body then piece, at the current substep's poses
    std::vector<BackendContact> contacts;
    std::set<std::pair<std::uint64_t, std::uint64_t>> excluded_pairs;
    std::vector<TestJoint> joints;
    std::vector<BackendJointCoupling> couplings;
    std::vector<std::uint64_t> follower_order;
    std::uint64_t next_body = 1;
    std::uint64_t next_joint = 1;
};

} // namespace nksim::test_backend
