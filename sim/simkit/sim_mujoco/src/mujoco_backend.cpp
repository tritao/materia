#include "nativekit_sim_mujoco.h"

#include "PhysicsBackend.hpp"
#include "KinematicCarrier.hpp"
#include "internal.hpp"
#include "planar_contact_manifold.hpp"
#include "servo_feedforward.hpp"
#include "convex_box.hpp"

#include <mujoco/mujoco.h>

// The stages mj_step2 runs under the discrete integrator that MuJoCo does not declare publicly. Contact references are
// made between them, and correcting those needs the stages one at a time.
extern "C" {
void mjd_effBuild(const mjModel *m, mjData *d, int active, int flg_factor);
void mjd_effActuation(const mjModel *m, mjData *d);
void mjd_effSolve(const mjModel *m, mjData *d, mjtNum *x, const mjtNum *b);
void mjd_effPrec(const mjModel *m, mjData *d, mjtNum *x, const mjtNum *b);
void mj_regularizeConstraint(const mjModel *m, mjData *d, int flg_AR);
void mj_discrete(const mjModel *m, mjData *d);
}

#include <algorithm>
#include <atomic>
#include <array>
#include <cmath>
#include <limits>
#include <cstdint>
#include <memory>
#include <numeric>
#include <optional>
#include <map>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>
#include <functional>

namespace nksim_mujoco {
namespace {

constexpr double velocity_response_rate = 50.0;

// Marks a geom as one of ours in mjModel::geom_user, so the contact filter below treats any other model as MuJoCo
// would. Slot 0 is the marker; slot 1 is 1 for a geom whose body is, or can become, dynamic.
constexpr mjtNum kGeomMarker = 7019.3125;
constexpr int kGeomUser = 2;

// Neither a KINEMATIC nor a STATIC body can be moved by a contact, so a contact between two bodies that cannot be
// dynamic only costs solver work. Filtering them here is a table lookup per candidate pair; the by-name excludes this
// replaces were added one pair at a time, each making MuJoCo hash the whole model, so building a world of N
// kinematic bodies took time cubic in N. The rest is MuJoCo's own test (the layer and mask of either geom meeting
// the other's), which a contact filter replaces rather than adds to.
int contact_filter(const mjModel *m, mjData *, int geom1, int geom2) {
    // The masks come first: ContactReach empties those of most geoms.
    if (!(m->geom_contype[geom1] & m->geom_conaffinity[geom2]) &&
        !(m->geom_contype[geom2] & m->geom_conaffinity[geom1])) return 1;
    if (m->nuser_geom < kGeomUser) return 0;
    const mjtNum *first = m->geom_user + kGeomUser * geom1;
    const mjtNum *second = m->geom_user + kGeomUser * geom2;
    return first[0] == kGeomMarker && second[0] == kGeomMarker && first[1] == 0.0 && second[1] == 0.0;
}

/**
 * The geom pairs that may touch while no body moves further than its allowance, found once and then used by many steps.
 *
 * MuJoCo walks the bounding boxes of two bodies, and measures every pair of geoms they do not separate, on each step.
 * A tick may take a thousand steps in which nothing moves a tenth of a millimetre, so between steps this leaves out
 * the pairs proved apart: a direction separates the two geoms by more than their contact distance and both bodies'
 * allowances. No such pair can have a contact, so the contacts, and their order, are those of the full detection.
 */
class ContactReach {
public:
    ContactReach() = default;
    ContactReach(const ContactReach &) = delete;
    ContactReach &operator=(const ContactReach &) = delete;

    /** Call when the model is compiled, or its bodies' masks change. */
    void forget_model() { stale = true; }

    /**
     * Finds the pairs in reach, from the poses `data` derived at `qpos`, for bodies moving about as fast as now for
     * `duration`, and has collision detection leave the others out until `release`.
     */
    void find(mjModel *model, mjData *data, const std::vector<mjtNum> &qpos, double duration) {
        release(model);
        if (stale) find_body_pairs(model);
        if (!supported) return;
        reference = qpos;
        find_allowances(model, data, duration);
        const auto bodies = static_cast<std::size_t>(model->nbody), geoms = static_cast<std::size_t>(model->ngeom);
        geom_boxes.resize(geoms);
        body_boxes.assign(bodies, Box{});
        for (int geom = 0; geom < model->ngeom; ++geom) {
            const int body = model->geom_bodyid[geom];
            geom_boxes[geom] = box_of(model, data, geom, allowance[body]);
            body_boxes[body].add(geom_boxes[geom]);
        }
        near_pairs.clear();
        body_near.assign(bodies, 0);
        geom_near.assign(geoms, 0);
        for (const auto &[first, second] : body_pairs) {
            if (!body_boxes[first].meets(body_boxes[second])) continue;
            const auto found = near_pairs.size();
            const int end_a = model->body_geomadr[first] + model->body_geomnum[first];
            const int end_b = model->body_geomadr[second] + model->body_geomnum[second];
            for (int a = model->body_geomadr[first]; a < end_a; ++a) {
                if (!geom_boxes[a].meets(body_boxes[second])) continue;
                for (int b = model->body_geomadr[second]; b < end_b; ++b)
                    if (geom_boxes[a].meets(geom_boxes[b]) && !contact_filter(model, data, a, b) &&
                        !apart(model, data, a, b, allowance[first] + allowance[second])) near_pairs.push_back({a, b});
            }
            if (near_pairs.size() != found) body_near[first] = body_near[second] = 1;
        }
        std::sort(near_pairs.begin(), near_pairs.end());
        near_begin.assign(geoms + 1, 0);
        for (const auto &[first, second] : near_pairs) {
            ++near_begin[first + 1];
            geom_near[first] = geom_near[second] = 1;
        }
        std::partial_sum(near_begin.begin(), near_begin.end(), near_begin.begin());
        // A body or geom with nothing near it takes no further part; `leaves_out` answers for the pairs of the rest.
        body_masks.empty(model->body_contype, model->body_conaffinity, body_near);
        geom_masks.empty(model->geom_contype, model->geom_conaffinity, geom_near);
        prune_trees(model);
        finding = true;
        current = this;
    }

    /** Whether every body is still within its allowance at `qpos`. */
    bool holds(const mjModel *model, const mjtNum *qpos) {
        travel.assign(static_cast<std::size_t>(model->nbody), 0.0);
        for (int body = 1; body < model->nbody; ++body) {
            travel[body] = travel[model->body_parentid[body]];
            const int end = model->body_jntadr[body] + model->body_jntnum[body];
            for (int joint = model->body_jntadr[body]; joint >= 0 && joint < end; ++joint)
                travel[body] += displacement(model, joint, [&](int at) { return qpos[at] - reference[at]; });
            // Written so that a position that is not a number fails.
            if (!(travel[body] <= allowance[body])) return false;
        }
        return true;
    }

    bool active() const { return finding; }

    void release(mjModel *model) {
        if (!finding) return;
        body_masks.restore(model->body_contype, model->body_conaffinity);
        geom_masks.restore(model->geom_contype, model->geom_conaffinity);
        for (const auto &branch : pruned)
            std::copy(branch.centre.begin(), branch.centre.end(), model->bvh_aabb + 6 * branch.node);
        pruned.clear();
        finding = false;
        current = nullptr;
    }

    /** Whether the detection under way on this thread may leave out a pair of geoms. */
    static bool leaves_out(int first, int second) {
        if (current == nullptr) return false;
        if (first > second) std::swap(first, second);
        const auto begin = current->near_pairs.begin() + current->near_begin[first];
        const auto end = current->near_pairs.begin() + current->near_begin[first + 1];
        for (auto pair = begin; pair != end; ++pair) if (pair->second == second) return false;
        return true;
    }

private:
    struct Box {
        std::array<double, 3> low{infinity, infinity, infinity}, high{-infinity, -infinity, -infinity};
        void add(const Box &other) {
            for (int axis = 0; axis < 3; ++axis) {
                low[axis] = std::min(low[axis], other.low[axis]);
                high[axis] = std::max(high[axis], other.high[axis]);
            }
        }
        bool meets(const Box &other) const {
            for (int axis = 0; axis < 3; ++axis)
                if (low[axis] > other.high[axis] || other.low[axis] > high[axis]) return false;
            return true;
        }
    };

    /** The masks that say what collides with what, while some are emptied. */
    struct Masks {
        std::vector<int> types, affinities;
        void empty(int *type, int *affinity, const std::vector<std::uint8_t> &kept) {
            types.assign(type, type + kept.size());
            affinities.assign(affinity, affinity + kept.size());
            for (std::size_t index = 0; index < kept.size(); ++index) if (!kept[index]) type[index] = affinity[index] = 0;
        }
        void restore(int *type, int *affinity) const {
            std::copy(types.begin(), types.end(), type);
            std::copy(affinities.begin(), affinities.end(), affinity);
        }
    };

    static constexpr double infinity = std::numeric_limits<double>::infinity();
    /** Bounds of a body's allowance, metres: the least covers rounding, the most keeps `joint_reach` honest. */
    static constexpr double least_allowance = 1e-5, most_allowance = 5e-3;
    static inline thread_local const ContactReach *current = nullptr;

    /** A node of a body's tree of boxes moved out of reach, and where its box belongs. */
    struct Branch {
        int node;
        std::array<mjtNum, 3> centre;
    };

    /**
     * Moves the boxes with nothing near inside them out of reach, so that walking two trees stops at them. The walk
     * itself stays MuJoCo's: it puts contacts in an order of its own, and their sum depends on it in the last digits.
     */
    void prune_trees(mjModel *model) {
        constexpr mjtNum out_of_reach = 1e9;
        for (int body = 0; body < model->nbody; ++body) {
            const int root = model->body_bvhadr[body], count = model->body_bvhnum[body];
            if (!body_near[body] || root < 0) continue;
            node_near.assign(static_cast<std::size_t>(count), 0);
            // A node's children follow it.
            for (int node = count - 1; node >= 0; --node) {
                const int geom = model->bvh_nodeid[root + node];
                bool near = geom >= 0 && geom_near[geom];
                for (int side = 0; side < 2; ++side) {
                    const int child = model->bvh_child[2 * (root + node) + side];
                    near = near || (child >= 0 && (child <= node || node_near[child]));
                }
                node_near[node] = near;
                if (near) continue;
                auto *centre = model->bvh_aabb + 6 * (root + node);
                pruned.push_back({root + node, {centre[0], centre[1], centre[2]}});
                std::fill_n(centre, 3, out_of_reach);
            }
        }
    }

    /** The furthest one joint's motion can move any point of the bodies it carries, given each coordinate's change. */
    template <typename Change>
    double displacement(const mjModel *model, int joint, Change &&change) const {
        const int at = model->jnt_qposadr[joint];
        const auto norm = [&](int first, int count) {
            double squares = 0.0;
            for (int index = at + first; index < at + first + count; ++index) squares += change(index) * change(index);
            return std::sqrt(squares);
        };
        // A turn moves a point by at most twice its quaternion's change times the point's distance from the centre.
        switch (model->jnt_type[joint]) {
        case mjJNT_FREE: return norm(0, 3) + 2.0 * joint_reach[joint] * norm(3, 4);
        case mjJNT_BALL: return 2.0 * joint_reach[joint] * norm(0, 4);
        case mjJNT_SLIDE: return norm(0, 1);
        default: return joint_reach[joint] * norm(0, 1);
        }
    }

    /** The body pairs MuJoCo's own rules let collide, whatever their poses. */
    void find_body_pairs(const mjModel *model) {
        stale = false;
        body_pairs.clear();
        // RK4 collides at positions between the ones a step starts from; a flex or a mocap body moves without a joint.
        supported = model->nflex == 0 && model->nmocap == 0 && model->opt.integrator != mjINT_RK4 &&
            (model->opt.enableflags & (mjENBL_OVERRIDE | mjENBL_SLEEP)) == 0;
        if (!supported) return;
        const std::unordered_set<int> excluded(model->exclude_signature, model->exclude_signature + model->nexclude);
        for (int first = 0; first < model->nbody; ++first) for (int second = first + 1; second < model->nbody; ++second) {
            if (!(model->body_contype[first] & model->body_conaffinity[second]) &&
                !(model->body_contype[second] & model->body_conaffinity[first])) continue;
            const int weld_a = model->body_weldid[first], weld_b = model->body_weldid[second];
            if (weld_a == weld_b || (model->body_dofnum[weld_a] == 0 && model->body_dofnum[weld_b] == 0)) continue;
            if (model->body_geomnum[first] == 0 || model->body_geomnum[second] == 0 ||
                excluded.count((first << 16) + second) != 0) continue;
            body_pairs.push_back({first, second});
        }
    }

    void find_allowances(const mjModel *model, const mjData *data, double duration) {
        // Taking the joints from the leaves inwards, a joint's axis has not moved when it turns, and the points it
        // carries by no more than their allowance.
        joint_reach.assign(static_cast<std::size_t>(model->njnt), most_allowance);
        for (int geom = 0; geom < model->ngeom; ++geom)
            for (int body = model->geom_bodyid[geom]; body != 0; body = model->body_parentid[body])
                for (int joint = model->body_jntadr[body];
                     joint >= 0 && joint < model->body_jntadr[body] + model->body_jntnum[body]; ++joint)
                    if (model->jnt_type[joint] != mjJNT_SLIDE)
                        joint_reach[joint] = std::max(joint_reach[joint],
                            most_allowance + turning_radius(model, data, geom, joint));
        allowance.assign(static_cast<std::size_t>(model->nbody), 0.0);
        std::vector<double> &speed = travel;
        speed.assign(static_cast<std::size_t>(model->nbody), 0.0);
        for (int body = 1; body < model->nbody; ++body) {
            speed[body] = speed[model->body_parentid[body]];
            for (int joint = model->body_jntadr[body];
                 joint >= 0 && joint < model->body_jntadr[body] + model->body_jntnum[body]; ++joint) {
                const auto *velocity = data->qvel + model->jnt_dofadr[joint];
                switch (model->jnt_type[joint]) {
                case mjJNT_FREE: speed[body] += mju_norm3(velocity) + joint_reach[joint] * mju_norm3(velocity + 3); break;
                case mjJNT_BALL: speed[body] += joint_reach[joint] * mju_norm3(velocity); break;
                case mjJNT_SLIDE: speed[body] += std::abs(velocity[0]); break;
                default: speed[body] += joint_reach[joint] * std::abs(velocity[0]); break;
                }
            }
            // Room to speed up in; `holds` decides, so a poor guess only costs finding the pairs again.
            const double expected = 2.0 * speed[body] * duration + least_allowance;
            allowance[body] = expected < most_allowance ? expected : most_allowance;
        }
    }

    /** How far a geom's box reaches from a hinge's axis, or from the centre a ball or free joint turns about. */
    static double turning_radius(const mjModel *model, const mjData *data, int geom, int joint) {
        const auto *local = model->geom_aabb + 6 * geom, *turn = data->geom_xmat + 9 * geom;
        const auto *axis = data->xaxis + 3 * joint;
        const bool hinge = model->jnt_type[joint] == mjJNT_HINGE;
        double furthest = 0.0;
        for (int corner = 0; corner < 8; ++corner) {
            mjtNum point[3], arm[3];
            for (int column = 0; column < 3; ++column)
                point[column] = local[column] + ((corner >> column) & 1 ? local[3 + column] : -local[3 + column]);
            mju_mulMatVec3(arm, turn, point);
            for (int row = 0; row < 3; ++row) arm[row] += data->geom_xpos[3 * geom + row] - data->xanchor[3 * joint + row];
            const double along = hinge ? mju_dot3(arm, axis) : 0.0;
            furthest = std::max(furthest, mju_dot3(arm, arm) - along * along);
        }
        return std::sqrt(furthest);
    }

    /** A geom's box in the world, grown by half of what may separate it from a contact and by its body's allowance. */
    static Box box_of(const mjModel *model, const mjData *data, int geom, double allowance) {
        Box box;
        const double around = allowance + std::max(0.0, model->geom_margin[geom]) + std::max(0.0, model->geom_gap[geom]);
        const auto *local = model->geom_aabb + 6 * geom, *turn = data->geom_xmat + 9 * geom;
        // A plane has no bounding sphere: it reaches everywhere.
        const bool unbounded = !(model->geom_rbound[geom] > 0.0);
        for (int axis = 0; axis < 3; ++axis) {
            double centre = data->geom_xpos[3 * geom + axis], half = around;
            for (int column = 0; column < 3; ++column) {
                centre += turn[3 * axis + column] * local[column];
                half += std::abs(turn[3 * axis + column]) * local[3 + column];
            }
            box.low[axis] = unbounded ? -infinity : centre - half;
            box.high[axis] = unbounded ? infinity : centre + half;
        }
        return box;
    }

    /** Whether a direction separates two geoms by more than their contact distance and `room`. */
    static bool apart(const mjModel *model, mjData *data, int first, int second, double room) {
        if (!convex(model->geom_type[first]) || !convex(model->geom_type[second])) return false;
        const double contact = std::max(0.0, model->geom_margin[first] + model->geom_margin[second]) +
            std::max(0.0, model->geom_gap[first] + model->geom_gap[second]);
        // The nearest points only suggest the direction; the extents along it are the proof.
        mjtNum points[6];
        constexpr double furthest = 1.0;
        if (mj_geomDistance(model, data, first, second, furthest, points) <= 0.0) return false;
        double direction[3], length = 0.0;
        for (int axis = 0; axis < 3; ++axis) {
            direction[axis] = points[3 + axis] - points[axis];
            length += direction[axis] * direction[axis];
        }
        length = std::sqrt(length);
        if (!(length > 0.0)) return false;
        double back[3];
        for (int axis = 0; axis < 3; ++axis) back[axis] = -(direction[axis] /= length);
        const double separation = -extent(model, data, second, back) - extent(model, data, first, direction);
        return separation > contact + room + 2.0 * model->opt.ccd_tolerance + rounding;
    }

    /** World coordinates are metres, so this is thousands of times their rounding. */
    static constexpr double rounding = 1e-9;

    static bool convex(int type) {
        return type == mjGEOM_SPHERE || type == mjGEOM_CAPSULE || type == mjGEOM_ELLIPSOID || type == mjGEOM_CYLINDER ||
            type == mjGEOM_BOX || type == mjGEOM_MESH;
    }

    /** The furthest a convex geom reaches along a unit direction, from the world origin. */
    static double extent(const mjModel *model, const mjData *data, int geom, const double direction[3]) {
        const auto *size = model->geom_size + 3 * geom, *turn = data->geom_xmat + 9 * geom;
        double local[3];
        for (int axis = 0; axis < 3; ++axis)
            local[axis] = turn[axis] * direction[0] + turn[3 + axis] * direction[1] + turn[6 + axis] * direction[2];
        double reach = -infinity;
        switch (model->geom_type[geom]) {
        case mjGEOM_SPHERE: reach = size[0]; break;
        case mjGEOM_CAPSULE: reach = size[0] + size[1] * std::abs(local[2]); break;
        case mjGEOM_CYLINDER: reach = size[0] * std::hypot(local[0], local[1]) + size[1] * std::abs(local[2]); break;
        case mjGEOM_ELLIPSOID: reach = std::hypot(size[0] * local[0], size[1] * local[1], size[2] * local[2]); break;
        case mjGEOM_BOX:
            reach = size[0] * std::abs(local[0]) + size[1] * std::abs(local[1]) + size[2] * std::abs(local[2]);
            break;
        default: {
            const int mesh = model->geom_dataid[geom];
            const float *vertex = model->mesh_vert + 3 * model->mesh_vertadr[mesh];
            for (const float *end = vertex + 3 * model->mesh_vertnum[mesh]; vertex != end; vertex += 3)
                reach = std::max(reach, vertex[0] * local[0] + vertex[1] * local[1] + vertex[2] * local[2]);
        }
        }
        const auto *centre = data->geom_xpos + 3 * geom;
        return reach + centre[0] * direction[0] + centre[1] * direction[1] + centre[2] * direction[2];
    }

    bool stale = true, supported = false, finding = false;
    std::vector<std::pair<int, int>> body_pairs, near_pairs;
    std::vector<int> near_begin;
    std::vector<std::uint8_t> body_near, geom_near, node_near;
    Masks body_masks, geom_masks;
    std::vector<Branch> pruned;
    std::vector<Box> geom_boxes, body_boxes;
    std::vector<mjtNum> reference;
    std::vector<double> allowance, joint_reach, travel;
};

int collision_filter(const mjModel *m, mjData *d, int geom1, int geom2) {
    return contact_filter(m, d, geom1, geom2) != 0 || ContactReach::leaves_out(geom1, geom2);
}

std::atomic<std::uint64_t> distance_call_count{0};

using Vec3 = std::array<double, 3>;
using Quat = std::array<double, 4>;

struct BodyRecord {
    nksim::BackendBodyDesc desc{};
    nksim::BackendBodyState state{};
    std::string name;
    double free_mass = 0.0;
    std::array<double, 3> free_inertia{};
    std::array<double, 3> free_center{};
    std::array<double, 4> free_rotation{};
    bool free_inertia_saved = false;
    nksim::KinematicCarrier carrier;
    /** This body's index in the compiled model, -1 while it is not in it. */
    int model_id = -1;
};

// A held free body may become dynamic again without another rebuild, so it keeps its contacts with static bodies.
bool can_be_dynamic(const BodyRecord &body) {
    return body.desc.motion_type == NKSIM_MOTION_DYNAMIC ||
        (body.desc.motion_type == NKSIM_MOTION_KINEMATIC && body.free_inertia_saved);
}

// The surface of a contact between two parts, as MuJoCo mixes geoms of equal priority: the larger friction, the mean
// softness. A zero field is unset, so the other part's value stands alone rather than being mixed with a default: a
// plain sheet neither softens a contact authored stiff nor adds friction to one authored frictionless.
nksim::BackendShapePart combined_surface(const nksim::BackendShapePart &first, const nksim::BackendShapePart &second) {
    const auto mean = [](double a, double b) { return a > 0.0 && b > 0.0 ? (a + b) * 0.5 : std::max(a, b); };
    nksim::BackendShapePart surface;
    surface.friction_dimensions = std::max(first.friction_dimensions, second.friction_dimensions);
    for (std::size_t axis = 0; axis < surface.friction.size(); ++axis)
        surface.friction[axis] = std::max(first.friction[axis], second.friction[axis]);
    surface.contact_time_constant = mean(first.contact_time_constant, second.contact_time_constant);
    surface.contact_damping_ratio = mean(first.contact_damping_ratio, second.contact_damping_ratio);
    return surface;
}

struct RestBox {
    Vec3 center{};
    Vec3 half{};
    Vec3 axis[3]{};
};

constexpr double kTwoPi = 6.28318530717958647692;

struct JointRecord {
    nksim::BackendJointDesc desc{};
    nksim::BackendJointState state{};
    std::string name;
    std::uint32_t target_mode = 0;
    double target = 0.0;
    double target_max_force = 0.0;
    // NKSIM_JOINT_TARGET_SERVO terms.
    double target_velocity = 0.0;
    double target_stiffness = 0.0;
    double target_damping = 0.0;
    double target_feedforward = 0.0;
    double gravity_compensation = 0.0;
    double end_position = 0.0;
    double end_velocity = 0.0;
    double reference_duration = 0.0;
    double reference_epoch = 0.0;
    std::optional<nksim::BrakeState> brake;
    /** NKSIM_JOINT_HELICAL: the advance coordinate, kept across recompilation like `state`. */
    double advance = 0.0;
    double advance_velocity = 0.0;
    /** This joint's indices in the compiled model, -1 for whatever it has none of. */
    int model_id = -1;
    int model_advance = -1;
    int model_servo = -1;
    int model_motor = -1;
};

double dot(const Vec3 &a, const Vec3 &b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

Vec3 cross(const Vec3 &a, const Vec3 &b) {
    return {a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0]};
}

Vec3 subtract(const Vec3 &a, const Vec3 &b) {
    return {a[0] - b[0], a[1] - b[1], a[2] - b[2]};
}

Vec3 add(const Vec3 &a, const Vec3 &b) {
    return {a[0] + b[0], a[1] + b[1], a[2] + b[2]};
}

Vec3 normalize(Vec3 value, const Vec3 &fallback = {1.0, 0.0, 0.0}) {
    const auto length = std::sqrt(dot(value, value));
    if (!std::isfinite(length) || length < 1e-12)
        return fallback;
    for (auto &component : value)
        component /= length;
    return value;
}

Quat normalize(Quat value) {
    const auto length = std::sqrt(value[0] * value[0] + value[1] * value[1] +
                                   value[2] * value[2] + value[3] * value[3]);
    if (!std::isfinite(length) || length < 1e-12)
        return {0.0, 0.0, 0.0, 1.0};
    for (auto &component : value)
        component /= length;
    return value;
}

Quat rotation_from_z(Vec3 normal) {
    normal = normalize(normal, {0.0, 0.0, 1.0});
    const auto scalar = 1.0 + normal[2];
    if (scalar < 1e-12)
        return {1.0, 0.0, 0.0, 0.0};
    return normalize({-normal[1], normal[0], 0.0, scalar});
}

Quat conjugate(const Quat &value) {
    return {-value[0], -value[1], -value[2], value[3]};
}

Quat multiply(const Quat &a, const Quat &b) {
    return {
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

Vec3 rotate(const Quat &rotation, const Vec3 &value) {
    const Quat vector{value[0], value[1], value[2], 0.0};
    const auto rotated = multiply(multiply(rotation, vector), conjugate(rotation));
    return {rotated[0], rotated[1], rotated[2]};
}

// Nominal mass/inertia given to a KINEMATIC root's free joint (see
// configure_body). Chosen well above any plausible dynamic payload so a
// contact impulse against it approximates what an immovable obstacle
// moving at the same velocity would give; the body's own qpos/qvel are
// re-pinned to the prescribed trajectory every substep regardless (see
// step()), so these values never affect this body's own motion.
constexpr double kKinematicBodyMass = 1000.0;

// The incremental rotation a body with constant LOCAL-frame angular
// velocity `local_angular_velocity` accumulates over `dt`, matching
// mju_quatIntegrate's own convention exactly (vendored MuJoCo,
// engine_util_spatial.c: "quat = quat * qrot(vel*dt)", i.e. a right
// multiply by an axis-angle quaternion built from the LOCAL angular
// velocity) — mj_integratePosInd (engine_support.c) applies a free
// joint's qpos update the same way, so placing this body's qpos with the
// identical formula keeps step()'s per-substep placement consistent with
// what MuJoCo's own integrator would produce.
Quat axis_angle(const Vec3 &local_angular_velocity, double dt) {
    const auto length = std::sqrt(dot(local_angular_velocity, local_angular_velocity));
    if (!std::isfinite(length) || length < 1e-12)
        return {0.0, 0.0, 0.0, 1.0};
    const auto angle = length * dt;
    const auto axis = normalize(local_angular_velocity);
    const auto half = angle * 0.5;
    return {axis[0] * std::sin(half), axis[1] * std::sin(half), axis[2] * std::sin(half),
            std::cos(half)};
}

RestBox rest_box(const BodyRecord &body) {
    RestBox result;
    result.center = {body.desc.position[0], body.desc.position[1], body.desc.position[2]};
    result.half = {body.desc.shape_parameters[0], body.desc.shape_parameters[1],
                   body.desc.shape_parameters[2]};
    const auto rotation = normalize(Quat{body.desc.rotation[0], body.desc.rotation[1],
                                         body.desc.rotation[2], body.desc.rotation[3]});
    for (int axis = 0; axis < 3; ++axis) {
        Vec3 local{0.0, 0.0, 0.0};
        local[axis] = 1.0;
        result.axis[axis] = rotate(rotation, local);
    }
    return result;
}

bool rest_boxes_overlap(const RestBox &a, const RestBox &b) {
    double rotation[3][3]{};
    double absolute[3][3]{};
    for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) {
        rotation[i][j] = dot(a.axis[i], b.axis[j]);
        absolute[i][j] = std::abs(rotation[i][j]) + 1e-10;
    }
    const auto delta = subtract(b.center, a.center);
    double translated_a[3]{};
    double translated_b[3]{};
    for (int i = 0; i < 3; ++i) {
        translated_a[i] = dot(delta, a.axis[i]);
        translated_b[i] = dot(delta, b.axis[i]);
    }
    for (int i = 0; i < 3; ++i) {
        double extent_b = 0.0;
        for (int j = 0; j < 3; ++j) extent_b += b.half[j] * absolute[i][j];
        if (std::abs(translated_a[i]) > a.half[i] + extent_b)
            return false;
    }
    for (int j = 0; j < 3; ++j) {
        double extent_a = 0.0;
        for (int i = 0; i < 3; ++i) extent_a += a.half[i] * absolute[i][j];
        if (std::abs(translated_b[j]) > extent_a + b.half[j])
            return false;
    }
    for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) {
        const auto separating_axis = cross(a.axis[i], b.axis[j]);
        const auto axis_length = std::sqrt(dot(separating_axis, separating_axis));
        if (axis_length < 1e-12) continue;
        const auto axis = normalize(separating_axis);
        double extent_a = 0.0, extent_b = 0.0;
        for (int k = 0; k < 3; ++k) {
            extent_a += a.half[k] * std::abs(dot(a.axis[k], axis));
            extent_b += b.half[k] * std::abs(dot(b.axis[k], axis));
        }
        if (std::abs(dot(delta, axis)) > extent_a + extent_b)
            return false;
    }
    return true;
}

std::vector<RestBox> rest_piece_boxes(const BodyRecord &body) {
    std::vector<RestBox> result;
    const auto body_rotation = normalize(Quat{body.desc.rotation[0], body.desc.rotation[1],
                                               body.desc.rotation[2], body.desc.rotation[3]});
    for (const auto &part : body.desc.shape_parts) {
        if (part.type == NKSIM_SHAPE_PLANE) continue;
        RestBox box{};
        Vec3 local_center{part.position[0], part.position[1], part.position[2]};
        if (part.type == NKSIM_SHAPE_CONVEX && !part.vertices.empty()) {
            Vec3 minimum{INFINITY, INFINITY, INFINITY}, maximum{-INFINITY, -INFINITY, -INFINITY};
            for (std::size_t index = 0; index < part.vertices.size(); ++index) {
                minimum[index % 3] = std::min(minimum[index % 3],
                    static_cast<double>(part.vertices[index]));
                maximum[index % 3] = std::max(maximum[index % 3],
                    static_cast<double>(part.vertices[index]));
            }
            for (int axis = 0; axis < 3; ++axis) {
                local_center[axis] += (minimum[axis] + maximum[axis]) * 0.5;
                box.half[axis] = (maximum[axis] - minimum[axis]) * 0.5;
            }
        } else if (part.type == NKSIM_SHAPE_BOX) {
            for (int axis = 0; axis < 3; ++axis) box.half[axis] = part.parameters[axis];
        } else if (part.type == NKSIM_SHAPE_SPHERE) {
            box.half = {part.parameters[0], part.parameters[0], part.parameters[0]};
        } else if (part.type == NKSIM_SHAPE_CAPSULE) {
            box.half = {part.parameters[0], part.parameters[0],
                        part.parameters[0] + part.parameters[1] * 0.5};
        } else if (part.type == NKSIM_SHAPE_CYLINDER) {
            box.half = {part.parameters[0], part.parameters[0], part.parameters[1] * 0.5};
        }
        const auto rotation = normalize(multiply(body_rotation, normalize(part.rotation)));
        const auto offset = rotate(body_rotation, local_center);
        box.center = {body.desc.position[0] + offset[0],
                      body.desc.position[1] + offset[1], body.desc.position[2] + offset[2]};
        for (int axis = 0; axis < 3; ++axis) {
            Vec3 basis{0.0, 0.0, 0.0};
            basis[axis] = 1.0;
            box.axis[axis] = rotate(rotation, basis);
        }
        result.push_back(box);
    }
    return result;
}

double rest_shape_radius(const BodyRecord &body) {
    switch (body.desc.shape_type) {
    case NKSIM_SHAPE_BOX:
        return std::sqrt(body.desc.shape_parameters[0] * body.desc.shape_parameters[0] +
                         body.desc.shape_parameters[1] * body.desc.shape_parameters[1] +
                         body.desc.shape_parameters[2] * body.desc.shape_parameters[2]);
    case NKSIM_SHAPE_SPHERE:
        return body.desc.shape_parameters[0];
    case NKSIM_SHAPE_CAPSULE:
    case NKSIM_SHAPE_CYLINDER:
        return std::sqrt(body.desc.shape_parameters[0] * body.desc.shape_parameters[0] +
                         0.25 * body.desc.shape_parameters[1] * body.desc.shape_parameters[1]);
    default:
        return 0.0;
    }
}

bool has_convex_part(const BodyRecord &body) {
    for (const auto &part : body.desc.shape_parts)
        if (part.type == NKSIM_SHAPE_CONVEX) return true;
    return false;
}

bool geometries_overlap_at_rest(const BodyRecord &a, const BodyRecord &b) {
    // A convex hull has no bounding radius below; its vertices' bounds give
    // the rest box, as they do for a hull inside a compound shape.
    if (a.desc.shape_parts.size() > 1 || b.desc.shape_parts.size() > 1 ||
        has_convex_part(a) || has_convex_part(b)) {
        struct BoundedBox {
            RestBox box;
            double min_x, max_x, min_y, max_y, min_z, max_z;
        };
        auto build = [](const BodyRecord &body) {
            auto raw = rest_piece_boxes(body);
            std::vector<BoundedBox> out;
            out.reserve(raw.size());
            for (const auto &box : raw) {
                const double ex = box.half[0] * std::abs(box.axis[0][0]) +
                                  box.half[1] * std::abs(box.axis[1][0]) +
                                  box.half[2] * std::abs(box.axis[2][0]);
                const double ey = box.half[0] * std::abs(box.axis[0][1]) +
                                  box.half[1] * std::abs(box.axis[1][1]) +
                                  box.half[2] * std::abs(box.axis[2][1]);
                const double ez = box.half[0] * std::abs(box.axis[0][2]) +
                                  box.half[1] * std::abs(box.axis[1][2]) +
                                  box.half[2] * std::abs(box.axis[2][2]);
                out.push_back({box,
                    box.center[0] - ex, box.center[0] + ex,
                    box.center[1] - ey, box.center[1] + ey,
                    box.center[2] - ez, box.center[2] + ez});
            }
            std::sort(out.begin(), out.end(), [](const BoundedBox &u, const BoundedBox &v) {
                return u.min_x < v.min_x;
            });
            return out;
        };
        const auto boxes_a = build(a);
        if (boxes_a.empty()) return false;
        const auto boxes_b = build(b);
        if (boxes_b.empty()) return false;
        std::size_t start_b = 0;
        for (const auto &first : boxes_a) {
            while (start_b < boxes_b.size() && boxes_b[start_b].max_x < first.min_x)
                ++start_b;
            for (std::size_t j = start_b; j < boxes_b.size() && boxes_b[j].min_x <= first.max_x; ++j) {
                const auto &second = boxes_b[j];
                if (second.max_x < first.min_x ||
                    first.max_y < second.min_y || second.max_y < first.min_y ||
                    first.max_z < second.min_z || second.max_z < first.min_z)
                    continue;
                if (rest_boxes_overlap(first.box, second.box)) return true;
            }
        }
        return false;
    }
    if (a.desc.shape_type == NKSIM_SHAPE_BOX && b.desc.shape_type == NKSIM_SHAPE_BOX)
        return rest_boxes_overlap(rest_box(a), rest_box(b));
    const auto radius_a = rest_shape_radius(a), radius_b = rest_shape_radius(b);
    if (radius_a <= 0.0 || radius_b <= 0.0) return false;
    const Vec3 center_a{a.desc.position[0], a.desc.position[1], a.desc.position[2]};
    const Vec3 center_b{b.desc.position[0], b.desc.position[1], b.desc.position[2]};
    const auto delta = subtract(center_b, center_a);
    const auto distance = std::sqrt(dot(delta, delta));
    return distance <= radius_a + radius_b;
}

// Both sides of a joint describe the same physical pivot: anchor_a/rotation_a
// in body_a's own rest frame, anchor_b/rotation_b in body_b's. With rest poses
// now correct (F1), this must agree; a mismatch means the joint description
// itself is inconsistent (e.g. hand-built rather than derived from one set
// of link transforms) and must be diagnosed, not silently resolved by
// trusting anchor_b alone as the previous implementation did.
bool joint_frame_matches_rest_pose(const nksim::BackendJointDesc &joint,
                                   const nksim::BackendBodyDesc &parent,
                                   const nksim::BackendBodyDesc &child) {
    const Vec3 parent_position{parent.position[0], parent.position[1], parent.position[2]};
    const Vec3 child_position{child.position[0], child.position[1], child.position[2]};
    const auto from_parent = add(parent_position,
        rotate(normalize(Quat{parent.rotation[0], parent.rotation[1], parent.rotation[2], parent.rotation[3]}),
               joint.anchor_a));
    const auto from_child = add(child_position,
        rotate(normalize(Quat{child.rotation[0], child.rotation[1], child.rotation[2], child.rotation[3]}),
               joint.anchor_b));
    const auto delta = subtract(from_parent, from_child);
    // Body poses reach the backend through the scene's single-precision transforms, so a body far from the origin
    // is only placed to within the spacing of floats at its distance (about 4e-6 at 50 m).
    double magnitude = 1.0;
    for (const auto &point : {from_parent, from_child, parent_position, child_position})
        for (const auto coordinate : point) magnitude = std::max(magnitude, std::abs(coordinate));
    return std::sqrt(dot(delta, delta)) <= 1e-6 * magnitude;
}

void write_pose(const Vec3 &position, const Quat &rotation, mjsBody &body) {
    std::copy(position.begin(), position.end(), body.pos);
    const auto normalized = normalize(rotation);
    body.quat[0] = normalized[3];
    body.quat[1] = normalized[0];
    body.quat[2] = normalized[1];
    body.quat[3] = normalized[2];
}

class MujocoBackend final : public nksim::PhysicsBackend {
public:
    ~MujocoBackend() override {
        if (data)
            mj_deleteData(data);
        if (model)
            mj_deleteModel(model);
        if (spec)
            mj_deleteSpec(spec);
    }

    nksim_result initialize(const nksim_world_desc &desc) override {
        ideal = desc.fidelity == NKSIM_FIDELITY_IDEAL;
        spec = mj_makeSpec();
        if (!spec)
            return NKSIM_ERROR_OUT_OF_MEMORY;
        spec->compiler.degree = 0; // SimKit joint limits are SI radians.
        spec->nuser_geom = kGeomUser;
        if (desc.arena_memory_bytes != 0)
            spec->memory = static_cast<mjtSize>(desc.arena_memory_bytes);
        // The hook is process-wide and idempotent; models that are not ours get MuJoCo's own test from it.
        mjcb_contactfilter = &collision_filter;
        spec->option.gravity[0] = desc.gravity[0];
        spec->option.gravity[1] = desc.gravity[1];
        spec->option.gravity[2] = desc.gravity[2];
        switch (desc.integrator) {
        case NKSIM_INTEGRATOR_EULER: spec->option.integrator = mjINT_EULER; break;
        case NKSIM_INTEGRATOR_IMPLICIT_FAST: spec->option.integrator = mjINT_IMPLICITFAST; break;
        case NKSIM_INTEGRATOR_RK4: spec->option.integrator = mjINT_RK4; break;
        case NKSIM_INTEGRATOR_DISCRETE: spec->option.integrator = mjINT_DISCRETE; break;
        default: break;
        }
        if (desc.friction_cone == NKSIM_FRICTION_CONE_PYRAMIDAL)
            spec->option.cone = mjCONE_PYRAMIDAL;
        else if (desc.friction_cone == NKSIM_FRICTION_CONE_ELLIPTIC)
            spec->option.cone = mjCONE_ELLIPTIC;
        if (desc.solver_iterations != 0)
            spec->option.iterations = static_cast<int>(desc.solver_iterations);
        if (desc.line_search_iterations != 0)
            spec->option.ls_iterations = static_cast<int>(desc.line_search_iterations);
        if (desc.friction_impedance_ratio != 0.0)
            spec->option.impratio = desc.friction_impedance_ratio;
        spec->option.noslip_iterations = static_cast<int>(desc.noslip_iterations);
        base_noslip_tolerance = desc.solver_tolerance != 0.0 ? desc.solver_tolerance : holding_cost_tolerance;
        if (desc.solver_tolerance != 0.0) {
            spec->option.tolerance = desc.solver_tolerance;
            spec->option.noslip_tolerance = desc.solver_tolerance;
        } else if (desc.noslip_iterations > 0) {
            spec->option.noslip_tolerance = holding_cost_tolerance;
        }
        return rebuild();
    }

    nksim_result begin_topology_update() override {
        if (topology_update)
            return NKSIM_ERROR_INVALID_STATE;
        capture_advances();
        try {
            saved_bodies = bodies;
            saved_body_order = body_order;
            saved_joints = joints;
            saved_joint_order = joint_order;
            saved_couplings = couplings;
            saved_closures = closures;
            saved_contact_pairs = contact_pairs;
            saved_manual_excludes = manual_excludes;
            saved_next_body = next_body;
            saved_next_joint = next_joint;
        } catch (const std::bad_alloc &) {
            clear_topology_backup();
            return NKSIM_ERROR_OUT_OF_MEMORY;
        }
        topology_update = true;
        return NKSIM_OK;
    }

    nksim_result end_topology_update() override {
        if (!topology_update)
            return NKSIM_ERROR_INVALID_STATE;
        topology_update = false;
        const auto result = rebuild();
        if (result != NKSIM_OK) {
            bodies.swap(saved_bodies);
            body_order.swap(saved_body_order);
            joints.swap(saved_joints);
            joint_order.swap(saved_joint_order);
            couplings.swap(saved_couplings);
            closures.swap(saved_closures);
            contact_pairs.swap(saved_contact_pairs);
            manual_excludes.swap(saved_manual_excludes);
            next_body = saved_next_body;
            next_joint = saved_next_joint;
            (void)rebuild();
        }
        clear_topology_backup();
        return result;
    }

    nksim_result body_create(const nksim::BackendBodyDesc &desc,
                             std::uint64_t *out_body) override {
        if (!out_body)
            return NKSIM_ERROR_INVALID_ARGUMENT;

        const auto id = next_body++;
        BodyRecord record;
        record.desc = desc;
        record.name = "nk_body_" + std::to_string(id);
        record.state.backend_body = id;
        record.state.position = desc.position;
        record.state.rotation = normalize(desc.rotation);
        bodies.emplace(id, std::move(record));
        body_order.push_back(id);

        if (topology_update) {
            *out_body = id;
            return NKSIM_OK;
        }

        const auto result = rebuild();
        if (result != NKSIM_OK) {
            bodies.erase(id);
            body_order.pop_back();
            rebuild();
            return result;
        }

        *out_body = id;
        return NKSIM_OK;
    }

    nksim_result body_destroy(std::uint64_t id) override {
        const auto found = bodies.find(id);
        if (found == bodies.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        for (const auto joint_id : joint_order) {
            const auto &joint = joints.at(joint_id);
            if (joint.desc.body_a == id || joint.desc.body_b == id)
                return NKSIM_ERROR_INVALID_STATE;
        }
        for (const auto &closure : closures)
            if (closure.body_a == id || closure.body_b == id)
                return NKSIM_ERROR_INVALID_STATE;
        contact_pairs.erase(std::remove_if(contact_pairs.begin(), contact_pairs.end(),
            [id](const nksim::BackendContactPair &pair) { return pair.body_a == id || pair.body_b == id; }),
            contact_pairs.end());
        for (auto pair = manual_excludes.begin(); pair != manual_excludes.end();) {
            if (pair->first == id || pair->second == id) pair = manual_excludes.erase(pair);
            else ++pair;
        }
        bodies.erase(found);
        body_order.erase(std::remove(body_order.begin(), body_order.end(), id), body_order.end());
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result body_set_state(std::uint64_t id,
                                const nksim::BackendBodyState &state) override {
        return set_body_state_impl(id, state, false);
    }

    nksim_result body_reset_state(std::uint64_t id,
                                  const nksim::BackendBodyState &state) override {
        return set_body_state_impl(id, state, true);
    }

    nksim_result set_body_state_impl(std::uint64_t id,
                                    const nksim::BackendBodyState &state, bool resetting) {
        const auto found = bodies.find(id);
        if (found == bodies.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        const auto body_id = model_body_id(id);
        if (body_id < 0)
            return NKSIM_ERROR_INVALID_HANDLE;
        const auto joint_id = model->body_jntadr[body_id];
        if (joint_id >= 0 && model->jnt_type[joint_id] == mjJNT_FREE) {
            // A DYNAMIC root or a driven KINEMATIC free root (including
            // a formerly dynamic rigid tree held by a carrier)
            // (configure_body gives both a free joint) land here. For a KINEMATIC root this is
            // just bookkeeping for the tick: it records the driven pose and
            // twist in found->second.state below, which step()'s
            // kinematic_drives() reads to place the body correctly across
            // every substep this tick, not only right now.
            set_free_body_state(body_id, state);
        } else if (const auto incoming = parent_joint_id(id); incoming != 0) {
            // Reset owns the joint coordinate. A mount may have rebased this
            // compiled rest frame since the original body pose was recorded.
            // Ordinary pose writes still cannot teleport a constrained link.
            const auto &desc = found->second.desc;
            if (!resetting) for (int i = 0; i < 3; ++i)
                if (std::abs(state.position[i] - desc.position[i]) > 1e-9)
                    return NKSIM_ERROR_UNSUPPORTED;
            if (!resetting) for (int i = 0; i < 4; ++i)
                if (std::abs(state.rotation[i] - desc.rotation[i]) > 1e-9)
                    return NKSIM_ERROR_UNSUPPORTED;
            auto &joint = joints.at(incoming);
            joint.state.position = joint.state.velocity = joint.state.effort = 0.0;
            joint.target_mode = 0;
            drive_coordinates_dirty = true;
            if (joint.brake) joint.brake->reset();
            if (joint_id >= 0) {
                data->qpos[model->jnt_qposadr[joint_id]] = 0.0;
                data->qvel[model->jnt_dofadr[joint_id]] = 0.0;
            }
            joint.advance = joint.advance_velocity = 0.0;
            if (const auto advance = model_advance_id(joint); advance >= 0) {
                data->qpos[model->jnt_qposadr[advance]] = 0.0;
                data->qvel[model->jnt_dofadr[advance]] = 0.0;
            }
            apply_joint_targets();
        } else {
            // A STATIC root's pose, or a welded KINEMATIC root's (one that
            // carries other bodies), is model state, not a free-joint qpos.
            std::copy(state.position.begin(), state.position.end(), model->body_pos + 3*body_id);
            const auto q = normalize(state.rotation);
            model->body_quat[4*body_id] = q[3];
            for (int i = 0; i < 3; ++i) model->body_quat[4*body_id+i+1] = q[i];
        }
        found->second.state = state;
        found->second.state.backend_body = id;
        // Derived quantities are recomputed once, by whichever read or step
        // needs them next, not once per written body: a world driving many
        // kinematic bodies each tick would otherwise run a full forward pass
        // (collision included) per body.
        derived_stale = true;
        return NKSIM_OK;
    }

    nksim_result body_reconfigure(std::uint64_t id, const nksim::BackendBodyDesc &desc) override {
        if (topology_update) return NKSIM_ERROR_INVALID_STATE;
        auto found = bodies.find(id);
        if (found == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
        capture_advances();
        auto previous = found->second;
        const double clock = data ? data->time : 0.0;
        found->second.desc = desc;
        found->second.desc.position = previous.desc.position;
        found->second.desc.rotation = previous.desc.rotation;
        found->second.free_inertia_saved = false;
        if (desc.motion_type != NKSIM_MOTION_KINEMATIC) found->second.carrier.clear();
        const auto result = rebuild(clock);
        if (result != NKSIM_OK) {
            found->second = std::move(previous);
            const auto restored = rebuild(clock);
            if (data) data->time = clock;
            return restored == NKSIM_OK ? result : restored;
        }
        if (data) data->time = clock;
        return NKSIM_OK;
    }

    nksim_result body_set_mass(std::uint64_t id, double mass) override {
        auto found = bodies.find(id);
        if (found == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
        if (!std::isfinite(mass) || mass <= 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
        auto &record = found->second;
        if (record.desc.motion_type == NKSIM_MOTION_STATIC) return NKSIM_ERROR_INVALID_STATE;
        const int body_id = model_body_id(id);
        if (body_id < 0) return NKSIM_ERROR_INVALID_HANDLE;
        const int joint_id = model->body_jntadr[body_id];
        if (joint_id < 0 || model->jnt_type[joint_id] != mjJNT_FREE)
            return NKSIM_ERROR_UNSUPPORTED;

        const bool held = record.desc.motion_type == NKSIM_MOTION_KINEMATIC;
        if (held) {
            if (!record.free_inertia_saved) {
                record.free_mass = model->body_mass[body_id];
                std::copy_n(model->body_inertia + 3 * body_id, 3, record.free_inertia.begin());
                std::copy_n(model->body_ipos + 3 * body_id, 3, record.free_center.begin());
                std::copy_n(model->body_iquat + 4 * body_id, 4, record.free_rotation.begin());
                record.free_inertia_saved = true;
            }
            const double ratio = mass / record.free_mass;
            record.free_mass = mass;
            for (int axis = 0; axis < 3; ++axis) record.free_inertia[axis] *= ratio;
        } else {
            const double ratio = mass / model->body_mass[body_id];
            model->body_mass[body_id] = mass;
            for (int axis = 0; axis < 3; ++axis) model->body_inertia[3 * body_id + axis] *= ratio;
            if (record.free_inertia_saved) {
                record.free_mass = mass;
                for (int axis = 0; axis < 3; ++axis) record.free_inertia[axis] *= ratio;
            }
        }
        record.desc.mass = mass;
        const std::vector<mjtNum> qpos(data->qpos, data->qpos + model->nq);
        const std::vector<mjtNum> qvel(data->qvel, data->qvel + model->nv);
        mj_setConst(model, data);
        std::copy(qpos.begin(), qpos.end(), data->qpos);
        std::copy(qvel.begin(), qvel.end(), data->qvel);
        forward_with_contact_bias();
        derived_stale = true;
        return NKSIM_OK;
    }

    nksim_result body_exclude_pair(std::uint64_t first, std::uint64_t second) override {
        if (bodies.find(first) == bodies.end() || bodies.find(second) == bodies.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        if (first == second) return NKSIM_ERROR_INVALID_ARGUMENT;
        manual_excludes.emplace(std::min(first, second), std::max(first, second));
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result body_set_motion_type(std::uint64_t id, std::uint32_t motion_type,
                                      double) override {
        auto found = bodies.find(id);
        if (found == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
        if (motion_type != NKSIM_MOTION_DYNAMIC && motion_type != NKSIM_MOTION_KINEMATIC)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        if (found->second.desc.motion_type == motion_type) return NKSIM_OK;
        // A free root can carry rigid descendants without changing its DOFs.
        // Articulated descendants retain the robot-base restriction.
        if (parent_joint_id(id) != 0 || has_articulated_descendants(id)) return NKSIM_ERROR_UNSUPPORTED;
        const int model_id = model_body_id(id);
        if (model_id < 0) return NKSIM_ERROR_INVALID_HANDLE;
        const int joint_id = model->body_jntadr[model_id];
        if (joint_id < 0 || model->jnt_type[joint_id] != mjJNT_FREE)
            return NKSIM_ERROR_UNSUPPORTED;
        auto &record = found->second;
        if (!record.free_inertia_saved) {
            record.free_mass = model->body_mass[model_id];
            std::copy_n(model->body_inertia + 3 * model_id, 3, record.free_inertia.begin());
            std::copy_n(model->body_ipos + 3 * model_id, 3, record.free_center.begin());
            std::copy_n(model->body_iquat + 4 * model_id, 4, record.free_rotation.begin());
            record.free_inertia_saved = true;
        }
        const bool held = motion_type == NKSIM_MOTION_KINEMATIC;
        if (!held) {
            std::copy(record.free_center.begin(), record.free_center.end(), model->body_ipos + 3 * model_id);
            std::copy(record.free_rotation.begin(), record.free_rotation.end(), model->body_iquat + 4 * model_id);
        }
        model->body_mass[model_id] = held ? kKinematicBodyMass : record.free_mass;
        for (int axis = 0; axis < 3; ++axis)
            model->body_inertia[3 * model_id + axis] =
                held ? kKinematicBodyMass : record.free_inertia[axis];
        model->body_gravcomp[model_id] = held ? 1.0 : 0.0;
        // mj_setConst recomputes body_invweight0 and dof_invweight0 from the
        // edited inertial properties (engine_setconst.c). The held object
        // keeps its original collision pairs, including STATIC/KINEMATIC
        // pairs; only contacts against DYNAMIC bodies can move another body.
        const std::vector<mjtNum> qpos(data->qpos, data->qpos + model->nq);
        const std::vector<mjtNum> qvel(data->qvel, data->qvel + model->nv);
        mj_setConst(model, data);
        std::copy(qpos.begin(), qpos.end(), data->qpos);
        std::copy(qvel.begin(), qvel.end(), data->qvel);
        forward_with_contact_bias();
        record.desc.motion_type = motion_type;
        if (motion_type != NKSIM_MOTION_KINEMATIC) record.carrier.clear();
        mark_geoms(id);
        update_body_collision_masks();
        return NKSIM_OK;
    }

    nksim_result body_set_carrier(std::uint64_t id, const nksim::BackendBodyCarrier &relation) override {
        auto child = bodies.find(id), parent = bodies.find(relation.carrier);
        if (child == bodies.end() || parent == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
        if (!free_kinematic_root(id) || id == relation.carrier) return NKSIM_ERROR_INVALID_STATE;
        if (model_body_id(id) < 0 || model_body_id(relation.carrier) < 0) return NKSIM_ERROR_INVALID_STATE;
        refresh_derived();
        child->second.carrier.bind(relation, actual_body_state(id), actual_body_state(relation.carrier));
        return NKSIM_OK;
    }

    // Coarse body masks implement the same non-dynamic-pair rejection as
    // contact_filter before MuJoCo descends into each pair's geometry BVHs.
    // Original caller masks stay on the geoms and are checked by that filter.
    void update_body_collision_masks() {
        contact_reach.forget_model();
        if (!model || model->nflex || model->nuser_geom < kGeomUser) return;
        for (int geom = 0; geom < model->ngeom; ++geom)
            if (model->geom_user[kGeomUser * geom] != kGeomMarker) return;
        std::fill_n(model->body_contype, model->nbody, 0);
        std::fill_n(model->body_conaffinity, model->nbody, 0);
        for (int geom = 0; geom < model->ngeom; ++geom) {
            const int body = model->geom_bodyid[geom];
            model->body_contype[body] |= model->geom_user[kGeomUser * geom + 1] != 0.0 ? 1 : 0;
            model->body_conaffinity[body] = 1;
        }
    }

    /** Tells the contact filter whether a body's geoms belong to a body that is, or can become, dynamic. */
    void mark_geoms(std::uint64_t body_id) {
        const auto found = bodies.find(body_id);
        if (found == bodies.end() || !model) return;
        const auto &record = found->second;
        const int mj_body = model_body_id(body_id);
        if (mj_body < 0) return;
        const int adr = model->body_geomadr[mj_body];
        const int num = model->body_geomnum[mj_body];
        const double dynamic_flag = can_be_dynamic(record) ? 1.0 : 0.0;
        for (int offset = 0; offset < num; ++offset) {
            const int geom_id = adr + offset;
            model->geom_user[kGeomUser * geom_id] = kGeomMarker;
            model->geom_user[kGeomUser * geom_id + 1] = dynamic_flag;
        }
    }

    nksim_result apply_forces(const nksim::BackendBodyForce *forces,
                              std::uint32_t count) override {
        if (count != 0 && !forces)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        for (std::uint32_t index = 0; index < count; ++index) {
            const auto body_id = model_body_id(forces[index].backend_body);
            if (body_id < 0)
                return NKSIM_ERROR_INVALID_HANDLE;
            // xfrc_applied is force then torque, applied at the body's centre of mass.
            // Accumulate, like the default backend, so several forces on one body sum.
            auto *external = data->xfrc_applied + body_id * 6;
            for (int axis = 0; axis < 3; ++axis) {
                external[axis] += forces[index].force[axis];
                external[axis + 3] += forces[index].torque[axis];
            }
        }
        return NKSIM_OK;
    }

    nksim_result joint_create(const nksim::BackendJointDesc &desc,
                              std::uint64_t *out_joint) override {
        if (!out_joint)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        if (bodies.find(desc.body_a) == bodies.end() ||
            bodies.find(desc.body_b) == bodies.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        if (desc.body_a == desc.body_b || parent_joint_id(desc.body_b) != 0)
            return NKSIM_ERROR_INVALID_STATE;
        if (desc.type != NKSIM_JOINT_FIXED && desc.type != NKSIM_JOINT_REVOLUTE &&
            desc.type != NKSIM_JOINT_PRISMATIC && desc.type != NKSIM_JOINT_HELICAL)
            return NKSIM_ERROR_UNSUPPORTED;
        if (would_create_cycle(desc.body_a, desc.body_b))
            return NKSIM_ERROR_INVALID_STATE;

        // A fixed mount defines its complete relative frame. Derive its child's
        // rest transform from that frame even when only the parent moved.
        // The separately retained initial body state still owns reset, and
        // the measured live state is restored after recompilation.
        auto &child = bodies.at(desc.body_b);
        const auto &parent = bodies.at(desc.body_a);
        const auto moved = [&] {
            for (int axis = 0; axis < 3; ++axis)
                if (std::abs(child.state.position[axis] - child.desc.position[axis]) > 1e-8) return true;
            const auto state_rotation = normalize(Quat{child.state.rotation[0], child.state.rotation[1],
                child.state.rotation[2], child.state.rotation[3]});
            const auto rest_rotation = normalize(Quat{child.desc.rotation[0], child.desc.rotation[1],
                child.desc.rotation[2], child.desc.rotation[3]});
            double alignment = 0.0;
            for (int axis = 0; axis < 4; ++axis) alignment += state_rotation[axis] * rest_rotation[axis];
            return std::abs(alignment) < 1.0 - 1e-10;
        }();
        if (topology_update && parent_joint_id(desc.body_b) == 0 &&
            (desc.type == NKSIM_JOINT_FIXED || moved)) {
            const auto parent_position = Vec3{parent.desc.position[0], parent.desc.position[1], parent.desc.position[2]};
            const auto parent_rotation = normalize(Quat{parent.desc.rotation[0], parent.desc.rotation[1],
                parent.desc.rotation[2], parent.desc.rotation[3]});
            const auto frame_a = normalize(Quat{desc.rotation_a[0], desc.rotation_a[1],
                desc.rotation_a[2], desc.rotation_a[3]});
            const auto frame_b = normalize(Quat{desc.rotation_b[0], desc.rotation_b[1],
                desc.rotation_b[2], desc.rotation_b[3]});
            const auto world_joint_rotation = normalize(multiply(parent_rotation, frame_a));
            const auto child_rest_rotation = normalize(multiply(world_joint_rotation, conjugate(frame_b)));
            const auto world_joint_position = add(parent_position,
                rotate(parent_rotation, Vec3{desc.anchor_a[0], desc.anchor_a[1], desc.anchor_a[2]}));
            const auto child_offset = rotate(child_rest_rotation,
                Vec3{desc.anchor_b[0], desc.anchor_b[1], desc.anchor_b[2]});
            const auto child_rest_position = subtract(world_joint_position, child_offset);
            // The child's articulated descendants keep their rest frames relative to it: carry the whole subtree
            // rigidly, delta = new rest * old rest^-1, or their own joints no longer meet at rest.
            const auto old_position = Vec3{child.desc.position[0], child.desc.position[1], child.desc.position[2]};
            const auto old_rotation = normalize(Quat{child.desc.rotation[0], child.desc.rotation[1],
                child.desc.rotation[2], child.desc.rotation[3]});
            const auto delta_rotation = normalize(multiply(child_rest_rotation, conjugate(old_rotation)));
            std::vector<std::uint64_t> subtree{desc.body_b};
            for (std::size_t index = 0; index < subtree.size(); ++index)
                for (const auto joint_id : joint_order) {
                    const auto &joint = joints.at(joint_id);
                    if (joint.desc.body_a == subtree[index]) subtree.push_back(joint.desc.body_b);
                }
            for (std::size_t index = 1; index < subtree.size(); ++index) {
                auto &descendant = bodies.at(subtree[index]).desc;
                const auto offset = rotate(delta_rotation, subtract(Vec3{descendant.position[0],
                    descendant.position[1], descendant.position[2]}, old_position));
                const auto position = add(child_rest_position, offset);
                const auto rotation = normalize(multiply(delta_rotation, Quat{descendant.rotation[0],
                    descendant.rotation[1], descendant.rotation[2], descendant.rotation[3]}));
                for (int axis = 0; axis < 3; ++axis) descendant.position[axis] = position[axis];
                for (int axis = 0; axis < 4; ++axis) descendant.rotation[axis] = rotation[axis];
            }
            child.desc.position = child_rest_position;
            child.desc.rotation = child_rest_rotation;
        }

        const auto id = next_joint++;
        JointRecord record;
        record.desc = desc;
        if (ideal) record.desc.lead_stiffness = record.desc.lead_damping_ratio = 0.0;
        record.name = "nk_joint_" + std::to_string(id);
        record.state.backend_joint = id;
        joints.emplace(id, std::move(record));
        joint_order.push_back(id);

        if (topology_update) {
            *out_joint = id;
            return NKSIM_OK;
        }

        const auto result = rebuild();
        if (result != NKSIM_OK) {
            joints.erase(id);
            joint_order.pop_back();
            rebuild();
            return result;
        }

        *out_joint = id;
        return NKSIM_OK;
    }

    nksim_result joint_destroy(std::uint64_t id) override {
        const auto found = joints.find(id);
        if (found == joints.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        for (auto law = coupling_laws.begin(); law != coupling_laws.end();) {
            bool dependent = law->first.first == id || law->first.second == id;
            for (const auto &spring : law->second) for (const auto &coordinate : spring.coordinates)
                dependent |= coordinate.joint == id;
            if (dependent) law = coupling_laws.erase(law); else ++law;
        }
        joints.erase(found);
        joint_order.erase(std::remove(joint_order.begin(), joint_order.end(), id), joint_order.end());
        couplings.erase(std::remove_if(couplings.begin(), couplings.end(),
            [id](const auto &value) { return value.leader == id || value.follower == id; }),
            couplings.end());
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result joint_configure_brake(std::uint64_t id, nksim::BrakeParameters parameters) override {
        const auto found = joints.find(id);
        if (found == joints.end()) return NKSIM_ERROR_INVALID_HANDLE;
        if (found->second.desc.type == NKSIM_JOINT_FIXED || found->second.brake)
            return NKSIM_ERROR_INVALID_STATE;
        const auto state = nksim::BrakeState::create(parameters);
        if (!state) return NKSIM_ERROR_INVALID_ARGUMENT;
        found->second.brake = state;
        const auto result = rebuild();
        if (result != NKSIM_OK) {
            found->second.brake.reset();
            rebuild();
        }
        return result;
    }

    nksim_result joint_set_brake_release(std::uint64_t id, bool energized) override {
        const auto found = joints.find(id);
        if (found == joints.end()) return NKSIM_ERROR_INVALID_HANDLE;
        if (!found->second.brake) return NKSIM_ERROR_INVALID_STATE;
        found->second.brake->set_release_coil(energized);
        return NKSIM_OK;
    }

    std::uint32_t default_fidelity() const noexcept override { return NKSIM_FIDELITY_PHYSICAL; }
    bool supports_fidelity(std::uint32_t value) const noexcept override {
        return value == NKSIM_FIDELITY_PHYSICAL || value == NKSIM_FIDELITY_IDEAL;
    }
    std::uint32_t features() const noexcept override {
        return ideal ? 0 : NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS;
    }
    double position_precision() const noexcept override {
        // qpos is mjtNum. Preserve the runtime's sixteen representation roundoffs at the coordinate scale, not opt.tolerance:
        // the latter is a dimensionless optimization stopping criterion. Soft limits still require model overtravel.
        return 16.0 * std::numeric_limits<mjtNum>::epsilon();
    }

    nksim_result joint_couple(const nksim::BackendJointCoupling &coupling) override {
        if (joints.find(coupling.leader) == joints.end() ||
            joints.find(coupling.follower) == joints.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        // A follower with several couplings is the sum of their terms: each leader once, no cycles.
        for (const auto &existing : couplings)
            if (existing.follower == coupling.follower && existing.leader == coupling.leader)
                return NKSIM_ERROR_INVALID_ARGUMENT;
        couplings.push_back(coupling);
        if (couplings_cyclic()) {
            couplings.pop_back();
            return NKSIM_ERROR_INVALID_ARGUMENT;
        }
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result set_coupling_law(std::uint64_t leader, std::uint64_t follower,
                                  std::vector<nksim::BackendComplianceSpring> springs) override {
        const auto found = std::find_if(couplings.begin(), couplings.end(), [&](const auto &term) {
            return term.leader == leader && term.follower == follower;
        });
        if (found == couplings.end() || !is_spring(*found)) return NKSIM_ERROR_INVALID_ARGUMENT;
        const auto key = std::make_pair(leader, follower);
        const auto previous = coupling_laws.find(key);
        auto saved = previous == coupling_laws.end() ? std::vector<nksim::BackendComplianceSpring>{} : previous->second;
        coupling_laws[key] = std::move(springs);
        const auto result = topology_update ? NKSIM_OK : rebuild();
        if (result != NKSIM_OK) {
            if (saved.empty()) coupling_laws.erase(key); else coupling_laws[key] = std::move(saved);
            if (!topology_update) (void)rebuild();
        }
        return result;
    }

    nksim_result closure_create(const nksim::BackendClosure &closure) override {
        if (bodies.find(closure.body_a) == bodies.end() ||
            bodies.find(closure.body_b) == bodies.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        if (closure.type < NKSIM_JOINT_FIXED || closure.type > NKSIM_JOINT_PLANAR)
            return NKSIM_ERROR_UNSUPPORTED;
        closures.push_back(closure);
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result contact_pair_create(const nksim::BackendContactPair &pair) override {
        const auto a = bodies.find(pair.body_a), b = bodies.find(pair.body_b);
        if (a == bodies.end() || b == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
        if (pair.part_a >= a->second.desc.shape_parts.size() ||
            pair.part_b >= b->second.desc.shape_parts.size())
            return NKSIM_ERROR_INVALID_ARGUMENT;
        contact_pairs.push_back(pair);
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result exclusions_set(const std::vector<std::uint64_t> &set,
                                const std::vector<std::pair<std::uint64_t, std::uint64_t>> &pairs) override {
        for (const auto body : set)
            if (bodies.find(body) == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
        // Replace what was declared for these bodies.
        for (auto it = explicit_excludes.begin(); it != explicit_excludes.end();)
            it = std::find(set.begin(), set.end(), it->first) != set.end() ||
                         std::find(set.begin(), set.end(), it->second) != set.end()
                     ? explicit_excludes.erase(it)
                     : std::next(it);
        for (const auto body : set) explicit_bodies[body] = set.front();
        explicit_excludes.insert(pairs.begin(), pairs.end());
        return topology_update ? NKSIM_OK : rebuild();
    }

    nksim_result set_joint_targets(const nksim::BackendJointTarget *targets,
                                   std::uint32_t count) override {
        if (count != 0 && !targets)
            return NKSIM_ERROR_INVALID_ARGUMENT;

        for (std::uint32_t index = 0; index < count; ++index) {
            const auto found = joints.find(targets[index].backend_joint);
            if (found == joints.end())
                return NKSIM_ERROR_INVALID_HANDLE;
            if (targets[index].mode < NKSIM_JOINT_TARGET_POSITION ||
                targets[index].mode > NKSIM_JOINT_TARGET_FLOW ||
                !std::isfinite(targets[index].target) ||
                !std::isfinite(targets[index].max_force))
                return NKSIM_ERROR_INVALID_ARGUMENT;
            if (found->second.desc.type == NKSIM_JOINT_FIXED)
                return NKSIM_ERROR_UNSUPPORTED;
        }

        bool hold_changed = false;
        for (std::uint32_t index = 0; index < count; ++index) {
            auto &record = joints.at(targets[index].backend_joint);
            hold_changed |= record.target_mode != targets[index].mode || record.target_stiffness != targets[index].stiffness ||
                record.target_damping != targets[index].damping || record.target_max_force != targets[index].max_force;
            if (record.target_mode != targets[index].mode ||
                record.target_max_force != targets[index].max_force ||
                (record.gravity_compensation > 0.0) != (targets[index].gravity_compensation > 0.0) ||
                (record.reference_duration > 0.0) != (targets[index].reference_duration > 0.0))
                drive_coordinates_dirty = true;
            record.target_mode = targets[index].mode;
            record.target = targets[index].target;
            record.target_max_force = targets[index].max_force;
            record.target_velocity = targets[index].velocity;
            record.target_stiffness = targets[index].stiffness;
            record.target_damping = targets[index].damping;
            record.target_feedforward = targets[index].feedforward;
            record.gravity_compensation = targets[index].gravity_compensation;
            record.end_position = targets[index].end_position;
            record.end_velocity = targets[index].end_velocity;
            record.reference_duration = targets[index].reference_duration;
            record.reference_epoch = data ? data->time : 0.0;
        }
        if (hold_changed) rebuild_hold_interval();
        return NKSIM_OK;
    }

    // A KINEMATIC root's target for this whole outer step was already
    // written into its free joint's qpos/qvel by body_set_state (called by
    // World::refresh_kinematic_bodies before World's own call into
    // backend->step()), via the same set_free_body_state() path a DYNAMIC
    // free body uses. Left there for the whole step, the body would sit
    // still through every substep — the exact "teleport" bug this backend
    // used to have. kinematic_drives() below instead re-derives, for a
    // given substep, the pose that lies `remaining` seconds before that
    // known end pose along the constant twist the caller supplied
    // (position extrapolates linearly; rotation undoes axis_angle(), the
    // exact inverse of the forward integration MuJoCo's own free joint
    // uses — see axis_angle()'s comment), so placing it before every
    // mj_step() call makes the body move smoothly across the step and lets
    // the contact solver see its true instantaneous velocity.
    struct KinematicDrive {
        int qpos_adr = 0;
        int qvel_adr = 0;
        Vec3 position{};
        Quat rotation{0.0, 0.0, 0.0, 1.0};
        Vec3 linear_velocity{};
        Vec3 local_angular_velocity{};
    };

    nksim::BackendBodyState actual_body_state(std::uint64_t id) const {
        nksim::BackendBodyState state;
        state.backend_body = id;
        const auto native = model_body_id(id);
        std::copy_n(data->xpos + 3 * native, 3, state.position.begin());
        state.rotation = {data->xquat[4*native+1], data->xquat[4*native+2],
            data->xquat[4*native+3], data->xquat[4*native]};
        mjtNum velocity[6];
        mj_objectVelocity(model, data, mjOBJ_XBODY, native, velocity, 0);
        std::copy_n(velocity, 3, state.angular_velocity.begin());
        std::copy_n(velocity + 3, 3, state.linear_velocity.begin());
        // A pinned robot base has no DOFs: include its externally prescribed
        // twist, which MuJoCo omits from the articulated body's velocity.
        const auto owner = body_ids.find(model->body_rootid[native]);
        if (owner != body_ids.end()) {
            const auto &root = bodies.at(owner->second);
            if (root.desc.motion_type == NKSIM_MOTION_KINEMATIC && !free_kinematic_root(owner->second)) {
                const Vec3 offset{state.position[0]-root.state.position[0], state.position[1]-root.state.position[1],
                    state.position[2]-root.state.position[2]};
                const auto transport = cross(root.state.angular_velocity, offset);
                for (int axis = 0; axis < 3; ++axis) {
                    state.linear_velocity[axis] += root.state.linear_velocity[axis] + transport[axis];
                    state.angular_velocity[axis] += root.state.angular_velocity[axis];
                }
            }
        }
        return state;
    }

    /** Follow current articulated carriers, including nested held rigid trees. */
    nksim_result place_carriers(double phase, double dt) {
        if (std::none_of(body_order.begin(), body_order.end(), [&](auto id) { return bodies.at(id).carrier.target.carrier != 0; }))
            return NKSIM_OK;
        mj_kinematics(model, data);
        mj_comPos(model, data);
        mj_comVel(model, data);
        std::map<std::uint64_t, nksim::BackendBodyState> placed;
        std::set<std::uint64_t> visiting;
        nksim_result status = NKSIM_OK;
        std::function<nksim::BackendBodyState(std::uint64_t)> resolve;
        resolve = [&](std::uint64_t id) -> nksim::BackendBodyState {
            const auto found = placed.find(id);
            if (found != placed.end()) return found->second;
            if (bodies.find(id) == bodies.end() || model_body_id(id) < 0 || !visiting.insert(id).second) {
                status = NKSIM_ERROR_INVALID_STATE; return {};
            }
            const auto &body = bodies.at(id);
            auto value = actual_body_state(id);
            if (body.carrier.target.carrier != 0)
                value = body.carrier.at(resolve(body.carrier.target.carrier), phase, dt);
            else {
                const auto root = body_ids.find(model->body_rootid[model_body_id(id)]);
                if (root != body_ids.end() && bodies.at(root->second).carrier.target.carrier != 0) {
                    const auto original = actual_body_state(root->second);
                    const auto local = nksim::KinematicCarrier::relative(original, value);
                    Vec3 linear{}, angular{};
                    nksim::KinematicCarrier::relative_twist(original, value, linear, angular);
                    value = nksim::KinematicCarrier::compose(resolve(root->second), local, linear, angular);
                }
            }
            value.backend_body = id;
            visiting.erase(id);
            placed.emplace(id, value);
            return value;
        };
        for (const auto id : body_order) if (bodies.at(id).carrier.target.carrier != 0) resolve(id);
        if (status != NKSIM_OK) return status;
        for (const auto id : body_order) if (bodies.at(id).carrier.target.carrier != 0)
            set_free_body_state(model_body_id(id), placed.at(id));
        derived_stale = true;
        return NKSIM_OK;
    }

    std::vector<KinematicDrive> kinematic_drives() const {
        std::vector<KinematicDrive> drives;
        for (const auto body_id : body_order) {
            const auto &record = bodies.at(body_id);
            if (!free_kinematic_root(body_id) || record.carrier.target.carrier != 0)
                continue;
            const auto model_id = model_body_id(body_id);
            if (model_id < 0)
                continue;
            const auto joint_id = model->body_jntadr[model_id];
            if (joint_id < 0 || model->jnt_type[joint_id] != mjJNT_FREE)
                continue;
            KinematicDrive drive;
            drive.qpos_adr = model->jnt_qposadr[joint_id];
            drive.qvel_adr = model->jnt_dofadr[joint_id];
            drive.position = {record.state.position[0], record.state.position[1],
                              record.state.position[2]};
            drive.rotation = normalize(Quat{record.state.rotation[0], record.state.rotation[1],
                                            record.state.rotation[2], record.state.rotation[3]});
            drive.linear_velocity = {record.state.linear_velocity[0],
                                     record.state.linear_velocity[1],
                                     record.state.linear_velocity[2]};
            const Vec3 world_angular{record.state.angular_velocity[0],
                                     record.state.angular_velocity[1],
                                     record.state.angular_velocity[2]};
            // set_free_body_state() stores the same world-to-local
            // conversion for a DYNAMIC free body's qvel; matching it here
            // keeps both paths consistent.
            drive.local_angular_velocity = rotate(conjugate(drive.rotation), world_angular);
            drives.push_back(drive);
        }
        return drives;
    }

    void place_kinematic_drives(const std::vector<KinematicDrive> &drives, double remaining) {
        for (const auto &drive : drives) {
            Vec3 position;
            for (int axis = 0; axis < 3; ++axis)
                position[axis] = drive.position[axis] - drive.linear_velocity[axis] * remaining;
            const auto undo = axis_angle(drive.local_angular_velocity, remaining);
            const auto rotation = normalize(multiply(drive.rotation, conjugate(undo)));
            std::copy(position.begin(), position.end(), data->qpos + drive.qpos_adr);
            data->qpos[drive.qpos_adr + 3] = rotation[3];
            data->qpos[drive.qpos_adr + 4] = rotation[0];
            data->qpos[drive.qpos_adr + 5] = rotation[1];
            data->qpos[drive.qpos_adr + 6] = rotation[2];
            std::copy(drive.linear_velocity.begin(), drive.linear_velocity.end(),
                      data->qvel + drive.qvel_adr);
            std::copy(drive.local_angular_velocity.begin(), drive.local_angular_velocity.end(),
                      data->qvel + drive.qvel_adr + 3);
        }
    }

    nksim_result configure_integration(std::uint32_t integrator) override {
        const int selected = integrator == NKSIM_INTEGRATOR_IMPLICIT_FAST ? mjINT_IMPLICITFAST
            : integrator == NKSIM_INTEGRATOR_RK4 ? mjINT_RK4
            : integrator == NKSIM_INTEGRATOR_DISCRETE ? mjINT_DISCRETE : mjINT_EULER;
        spec->option.integrator = selected;
        if (model) model->opt.integrator = selected;
        return NKSIM_OK;
    }

    static constexpr double holding_cost_tolerance = 1e-12;

    void resolve_noslip_tolerance() {
        // No-slip scales improvement by 1/(meaninertia*nv), even for an
        // isolated contact island. Undo that scale in the stopping tolerance:
        // unrelated bodies must not make a holding contact stop converging.
        const double scale = model->stat.meaninertia * std::max(1.0, static_cast<double>(model->nv));
        model->opt.noslip_tolerance = base_noslip_tolerance / std::max(mjMINVAL, scale);
    }

    bool uses_stiction_bias() const { return model->opt.noslip_iterations > 0 && splits_step(); }

    /** Whether mj_step1 and mj_step2 make the whole step; RK4 keeps its own intermediate evaluations. */
    bool splits_step() const { return model->opt.integrator != mjINT_RK4; }

    bool discrete() const { return model->opt.integrator == mjINT_DISCRETE; }

    /**
     * Gives the no-slip pass the response of the bodies as the belts and leads couple them. MuJoCo assembles it from
     * the part of the discrete metric its factor covers, B, which keeps a tendon's own diagonal but not its coupling
     * between joints, E. The pass would then hold a brake or a grip against an acceleration the step does not take, and
     * what it holds would creep. With H = B + E the missing part of J inv(H) J' is -J inv(H) E inv(B) J'.
     */
    void couple_noslip_response() {
        const int nv = model->nv, rows = data->nefc;
        if (!rows || !data->nefmT || !data->efc_AR) return;
        coupled_dofs.clear();
        for (int index = 0; index < data->nefmT; ++index) {
            const int tendon = data->efm_tid[index];
            for (int term = 0; term < model->ten_J_rownnz[tendon]; ++term)
                coupled_dofs.push_back(model->ten_J_colind[model->ten_J_rowadr[tendon] + term]);
        }
        std::sort(coupled_dofs.begin(), coupled_dofs.end());
        coupled_dofs.erase(std::unique(coupled_dofs.begin(), coupled_dofs.end()), coupled_dofs.end());
        const std::size_t size = coupled_dofs.size();
        const auto slot = [&](int dof) {
            return std::lower_bound(coupled_dofs.begin(), coupled_dofs.end(), dof) - coupled_dofs.begin();
        };
        coupled_metric.assign(size * size, 0.0);
        for (int index = 0; index < data->nefmT; ++index) {
            const int tendon = data->efm_tid[index], first = model->ten_J_rowadr[tendon];
            for (int a = first; a < first + model->ten_J_rownnz[tendon]; ++a)
                for (int b = first; b < first + model->ten_J_rownnz[tendon]; ++b)
                    if (a != b) coupled_metric[slot(model->ten_J_colind[a]) * size + slot(model->ten_J_colind[b])] +=
                        data->efm_ts[index] * data->ten_J[a] * data->ten_J[b];
        }
        // Each coupled joint's unit force as the constraint rows feel it, through H and through B.
        coupled_unit.assign(nv, 0.0);
        coupled_response.resize(nv);
        full_rows.resize(size * rows);
        factor_rows.resize(size * rows);
        for (std::size_t index = 0; index < size; ++index) {
            coupled_unit[coupled_dofs[index]] = 1.0;
            mjd_effSolve(model, data, coupled_response.data(), coupled_unit.data());
            mj_mulJacVec(model, data, full_rows.data() + index * rows, coupled_response.data());
            mjd_effPrec(model, data, coupled_response.data(), coupled_unit.data());
            mj_mulJacVec(model, data, factor_rows.data() + index * rows, coupled_response.data());
            coupled_unit[coupled_dofs[index]] = 0.0;
        }
        for (std::size_t a = 0; a < size; ++a) for (std::size_t b = 0; b < size; ++b) {
            const double metric = coupled_metric[a * size + b];
            if (metric == 0.0) continue;
            for (int row = 0; row < rows; ++row) {
                const double scale = metric * full_rows[a * rows + row];
                if (scale != 0.0) mju_addToScl(data->efc_AR + static_cast<std::size_t>(row) * rows,
                    factor_rows.data() + b * rows, -scale, rows);
            }
        }
    }

    /**
     * Finishes the forward pass after prepare_contact_step() with the contact references corrected. MuJoCo builds the
     * references from the position and velocity stages, except under the discrete integrator, where they need the
     * drives' share of the metric and so follow the actuation.
     */
    void solve_with_contact_bias() {
        if (!discrete()) {
            correct_stiction_acceleration_bias();
            mj_forwardSkip(model, data, mjSTAGE_VEL, 0);
            return;
        }
        mj_fwdActuation(model, data);
        mjd_effActuation(model, data);
        mj_regularizeConstraint(model, data, 1);
        couple_noslip_response();
        mj_referenceConstraint(model, data);
        correct_stiction_acceleration_bias();
        mj_fwdAcceleration(model, data);
        mj_fwdConstraint(model, data);
        data->flg_rnepost = 0;
        mj_sensorAcc(model, data);
    }

    /** Solves the prepared contacts with their references corrected, and advances the state. */
    void advance_with_contact_bias() {
        if (!discrete()) {
            correct_stiction_acceleration_bias();
            mj_step2(model, data);
            return;
        }
        solve_with_contact_bias();
        mj_checkAcc(model, data);
        mj_discrete(model, data);
    }

    void grow_contact_arena(std::size_t required) {
        // mj_copyData requires equal arena sizes. Transfer the public integration
        // state instead, including inputs and warm start; retry before advancing.
        // This backend does not enable MuJoCo sleeping or attach a thread pool.
        std::vector<mjtNum> state(mj_stateSize(model, mjSTATE_INTEGRATION));
        mj_getState(model, data, state.data(), mjSTATE_INTEGRATION);
        const auto previous_size = model->narena;
        std::size_t capacity = previous_size;
        while (capacity < required) {
            if (capacity > std::numeric_limits<std::size_t>::max() / 2)
                throw std::bad_alloc();
            capacity *= 2;
        }
        model->narena = capacity;
        auto *replacement = mj_makeData(model);
        if (!replacement) { model->narena = previous_size; throw std::bad_alloc(); }
        mj_setState(model, replacement, state.data(), mjSTATE_INTEGRATION);
        std::copy(std::begin(data->warning), std::end(data->warning), replacement->warning);
        mj_deleteData(data);
        data = replacement;
    }

    void prepare_contact_step() {
        // A belt couples constraint rows a sparse response has no entries for; see couple_noslip_response().
        if (discrete() && model->opt.noslip_iterations > 0) model->opt.jacobian = mjJAC_DENSE;
        for (;;) {
            const auto prev_contact_warn = data->warning[mjWARN_CONTACTFULL];
            const auto prev_cnstr_warn = data->warning[mjWARN_CNSTRFULL];
            // Step1 only prepares position/velocity. Defer its dual matrix until
            // redundant coplanar rows are removed; all solves retain no-slip.
            const auto iterations = model->opt.noslip_iterations;
            model->opt.noslip_iterations = 0;
            try { mj_step1(model, data); }
            catch (...) { model->opt.noslip_iterations = iterations; throw; }
            model->opt.noslip_iterations = iterations;
            if (data->warning[mjWARN_CONTACTFULL].number != prev_contact_warn.number ||
                data->warning[mjWARN_CNSTRFULL].number != prev_cnstr_warn.number) {
                grow_contact_arena(2 * data->narena);
                data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
                data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
                continue;
            }
            const bool reduced = nksim_mujoco::detail::reduce_coplanar_contacts(model, data);
            if (reduced) {
                mj_makeConstraint(model, data);
                mj_island(model, data);
            }
            if (data->warning[mjWARN_CNSTRFULL].number != prev_cnstr_warn.number) {
                grow_contact_arena(2 * data->narena);
                data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
                data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
                continue;
            }
            // Y and its transpose are at most rows*nv, AR at most rows*rows.
            // Include value/index arrays, solver scratch and both primal/dual
            // workspaces. This sizes storage, without changing contact physics.
            const std::size_t rows = data->nefc, nv = model->nv;
            const long double entries = static_cast<long double>(rows) * rows +
                3.L * rows * nv + static_cast<long double>(nv) * nv + 64.L * (rows + nv);
            const long double required = data->parena +
                2.L * entries * (sizeof(mjtNum) + sizeof(int)) + 1024 * 1024;
            if (required > std::numeric_limits<std::size_t>::max()) throw std::bad_alloc();
            if (required > data->narena) {
                grow_contact_arena(static_cast<std::size_t>(required));
                data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
                data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
                continue;
            }
            mj_projectConstraint(model, data);
            if (data->warning[mjWARN_CNSTRFULL].number != prev_cnstr_warn.number) {
                grow_contact_arena(2 * data->narena);
                data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
                data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
                continue;
            }
            if (reduced) {
                // The remade rows took the storage behind the contacts, where the metric was.
                if (discrete()) mjd_effBuild(model, data, 1, 1);
                mj_fwdVelocity(model, data);
            }
            return;
        }
    }

    void correct_stiction_acceleration_bias() {
        if (!model->nv) return;
        stiction_position_jacobian.resize(3 * model->nv);
        stiction_rotation_jacobian.resize(3 * model->nv);
        // The contact reference damps J*v but omits Jdot*v. A sticking
        // material point on a rotating link needs that acceleration even at
        // zero relative velocity; otherwise holding requires continuous creep.
        for (int index = 0; index < data->ncon; ++index) {
            const auto &contact = data->contact[index];
            if (contact.dim < 3 || contact.efc_address < 0 || contact.geom[0] < 0 || contact.geom[1] < 0)
                continue;
            mjtNum linear[3]{}, angular[3]{};
            for (int side = 0; side < 2; ++side) {
                const int body = model->geom_bodyid[contact.geom[side]];
                if (body == 0) continue;
                mj_jacDot(model, data, stiction_position_jacobian.data(), stiction_rotation_jacobian.data(),
                    contact.pos, body);
                const double sign = side == 0 ? -1.0 : 1.0;
                for (int axis = 0; axis < 3; ++axis) {
                    linear[axis] += sign * mju_dot(stiction_position_jacobian.data() + axis * model->nv,
                        data->qvel, model->nv);
                    angular[axis] += sign * mju_dot(stiction_rotation_jacobian.data() + axis * model->nv,
                        data->qvel, model->nv);
                }
            }
            const mjtNum bias[5] = {mju_dot3(contact.frame + 3, linear), mju_dot3(contact.frame + 6, linear),
                mju_dot3(contact.frame, angular), mju_dot3(contact.frame + 3, angular),
                mju_dot3(contact.frame + 6, angular)};
            for (int axis = 0; axis < contact.dim - 1; ++axis) {
                const int row = contact.efc_address;
                if (model->opt.cone == mjCONE_ELLIPTIC) {
                    data->efc_aref[row + 1 + axis] -= bias[axis];
                } else {
                    // Each pyramid edge is normal +/- mu*tangent. Leave the
                    // normal reference alone and correct the opposing pair.
                    data->efc_aref[row + 2 * axis] -= contact.friction[axis] * bias[axis];
                    data->efc_aref[row + 2 * axis + 1] += contact.friction[axis] * bias[axis];
                }
            }
        }
    }

    void forward_with_contact_bias() {
        if (model->opt.noslip_iterations > 0) resolve_noslip_tolerance();
        if (!uses_stiction_bias()) { mj_forward(model, data); return; }
        prepare_contact_step();
        // Refresh dynamics and sensors without advancing integration or
        // rebuilding the raw per-piece contact matrix.
        solve_with_contact_bias();
    }

    nksim_result step(double dt, std::uint32_t substeps) override {
        if (!model || !data || !std::isfinite(dt) || dt <= 0.0 || substeps == 0)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        // A belt's spring vibrates at a rate the caller's step may not resolve, so the step is divided until it does: the
        // rate of its light pulley where springs are explicit, or of its load where they are implicit. Its damper on a
        // pulley of grams is stiffer still, and explicit Euler can not take it.
        const double interval = std::min(belt_interval(), hold_interval);
        if (interval < dt) {
            const double required = std::ceil(dt / interval);
            if (!std::isfinite(required) || required > std::numeric_limits<std::uint32_t>::max())
                return NKSIM_ERROR_INVALID_ARGUMENT;
            substeps = std::max(substeps, static_cast<std::uint32_t>(required));
        }
        if (std::isfinite(interval) && model->opt.integrator == mjINT_EULER)
            model->opt.integrator = mjINT_IMPLICITFAST;
        model->opt.timestep = dt / static_cast<double>(substeps);
        if (model->opt.noslip_iterations > 0)
            resolve_noslip_tolerance();
        // Topology owns the physical response; only the integration floor changes here.
        for (const auto &response : coupling_responses) {
            model->eq_solref[2 * response.equality] =
                std::max(2.0 * model->opt.timestep, response.time_constant);
            model->eq_solref[2 * response.equality + 1] = response.damping_ratio;
        }
        const auto drives = kinematic_drives();
        // However the loop ends, what follows it sees the whole model.
        struct Release {
            ContactReach &reach;
            mjModel *model;
            ~Release() { reach.release(model); }
        } release{contact_reach, model};
        std::uint32_t reach_found = 0;
        bool reach_worthwhile = true;
        for (std::uint32_t index = 0; index < substeps; ++index) {
            for (auto &response : brake_responses) {
                auto &joint = *response.joint;
                if (!joint.brake->advance(model->opt.timestep)) return NKSIM_ERROR_INVALID_ARGUMENT;
                model->dof_frictionloss[response.dof] = joint.desc.friction_loss + joint.brake->friction_effort();
                std::copy(response.reference.begin(), response.reference.end(), model->dof_solref + response.dof * mjNREF);
                std::copy(response.impedance.begin(), response.impedance.end(), model->dof_solimp + response.dof * mjNIMP);
                if (!joint.brake->released()) {
                    // Dry friction has a velocity residual, not an elastic position
                    // residual. Use the solver's maximum impedance and timestep floor
                    // for a sticking brake; its rated effort still bounds the reaction.
                    model->dof_solref[response.dof * mjNREF] = 2.0 * model->opt.timestep;
                    model->dof_solimp[response.dof * mjNIMP] = mjMAXIMP;
                    model->dof_solimp[response.dof * mjNIMP + 1] = mjMAXIMP;
                }
            }
            if (!drives.empty())
                place_kinematic_drives(drives,
                    static_cast<double>(substeps - index) * model->opt.timestep);
            const auto carried = place_carriers(index * 1.0 / substeps, dt);
            if (carried != NKSIM_OK) return carried;
            if (contact_reach.active() && !contact_reach.holds(model, data->qpos)) {
                contact_reach.release(model);
                // Something is moving too fast, for this tick, to leave anything out for long.
                if (index - reach_found < least_reach_substeps) reach_worthwhile = false;
            }
            const bool find_reach = reach_worthwhile && !contact_reach.active() &&
                substeps - index > least_reach_substeps;
            if (find_reach) stepped_from.assign(data->qpos, data->qpos + model->nq);
            if (!update_position_stiffness()) return NKSIM_ERROR_BACKEND;
            update_ideal_sources();
            // A driven-joint update already needs fresh positions, velocities and
            // contact forces before choosing its input. Split the supported step
            // at that input boundary so mj_step does not rebuild those same
            // collision and inertia quantities a second time. Keep the first
            // force solve: flow-source load compensation reads its contact forces.
            const bool split_step = derived_stale && model->nplugin == 0 &&
                !mjcb_control && !mjcb_passive && !mjcb_sensor &&
                splits_step() &&
                std::any_of(joint_order.begin(), joint_order.end(),
                    [&](auto id) { return joints.at(id).target_mode != 0; });
            if (split_step) {
                if (uses_stiction_bias()) {
                    prepare_contact_step();
                    solve_with_contact_bias();
                } else {
                    mj_step1(model, data);
                    mj_forwardSkip(model, data, mjSTAGE_VEL, 0);
                }
                derived_stale = false;
            }
            apply_joint_targets();
            if (!split_step && !uses_stiction_bias()) {
                mj_step(model, data);
            } else {
                if (!split_step) prepare_contact_step();
                // The first solve of a split step corrected the references, which last unless the solve remakes them.
                if (!split_step || (discrete() && uses_stiction_bias())) advance_with_contact_bias();
                else mj_step2(model, data);
            }
            // MuJoCo can auto-reset an unstable state and return finite values.
            // Treat that as a failed tick instead of presenting a fresh fling.
            if (failed_dynamics()) return NKSIM_ERROR_BACKEND;
            // The step left every pose as derived where it started, before it moved on from there.
            if (find_reach) {
                contact_reach.find(model, data, stepped_from, (substeps - index) * model->opt.timestep);
                reach_found = index;
            }
        }
        contact_reach.release(model);
        // Any reaction mj_step computed back onto a kinematic root's free
        // joint (it has real mass so the contact solve treats it like any
        // other body) is discarded here: it lands back exactly on its
        // authored trajectory regardless of what physics did to it.
        if (!drives.empty())
            place_kinematic_drives(drives, 0.0);
        const auto carried = place_carriers(1.0, dt);
        if (carried != NKSIM_OK) return carried;
        for (auto &[id, body] : bodies) body.carrier.finish();
        // mj_step integrates qpos/qvel after computing derived body quantities.
        // Refresh them so snapshots contain pose and velocity at the same time,
        // and so read_contacts() sees contacts recomputed from the final,
        // exact kinematic placement above rather than the last substep's.
        forward_with_contact_bias();
        if (failed_dynamics()) return NKSIM_ERROR_BACKEND;
        derived_stale = false;
        std::fill(data->xfrc_applied, data->xfrc_applied + model->nbody * 6, 0.0);
        return NKSIM_OK;
    }

    nksim_result read_body_states(nksim::BackendBodyState *states,
                                  std::uint32_t count) override {
        refresh_derived();
        if (count != 0 && !states)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        for (std::uint32_t index = 0; index < count; ++index) {
            auto found = bodies.find(states[index].backend_body);
            if (found == bodies.end())
                return NKSIM_ERROR_INVALID_HANDLE;
            const auto body_id = model_body_id(states[index].backend_body);
            if (body_id < 0)
                return NKSIM_ERROR_INVALID_HANDLE;
            auto &state = states[index];
            std::copy(data->xpos + body_id * 3, data->xpos + body_id * 3 + 3,
                      state.position.begin());
            state.rotation = {data->xquat[body_id * 4 + 1], data->xquat[body_id * 4 + 2],
                              data->xquat[body_id * 4 + 3], data->xquat[body_id * 4 + 0]};
            mjtNum velocity[6];
            // World-oriented velocity at the body origin, including all
            // ancestor joints. MuJoCo returns angular then linear components.
            mj_objectVelocity(model, data, mjOBJ_XBODY, body_id, velocity, 0);
            std::copy_n(velocity, 3, state.angular_velocity.begin());
            std::copy_n(velocity + 3, 3, state.linear_velocity.begin());
            state.sleeping = 0;
            found->second.state = state;
        }
        return NKSIM_OK;
    }

    nksim_result joint_set_state(std::uint64_t id, double position, double velocity) override {
        const auto found = joints.find(id);
        if (found == joints.end()) return NKSIM_ERROR_INVALID_HANDLE;
        const auto joint_id = model_joint_id(found->second);
        if (joint_id < 0) return NKSIM_ERROR_INVALID_STATE;
        const auto type = model->jnt_type[joint_id];
        if (type != mjJNT_HINGE && type != mjJNT_SLIDE) return NKSIM_ERROR_UNSUPPORTED;
        data->qpos[model->jnt_qposadr[joint_id]] = position;
        data->qvel[model->jnt_dofadr[joint_id]] = velocity;
        found->second.state.position = position;
        found->second.state.velocity = velocity;
        // A set helix stands unloaded: its advance is where the lead puts it.
        if (const auto advance = model_advance_id(found->second); advance >= 0) {
            const double per_radian = found->second.desc.lead / kTwoPi;
            found->second.advance = data->qpos[model->jnt_qposadr[advance]] = per_radian * position;
            found->second.advance_velocity = data->qvel[model->jnt_dofadr[advance]] = per_radian * velocity;
        }
        derived_stale = true;
        return NKSIM_OK;
    }

    nksim_result read_joint_states(nksim::BackendJointState *states,
                                   std::uint32_t count) override {
        refresh_derived();
        if (count != 0 && !states)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        for (std::uint32_t index = 0; index < count; ++index) {
            auto found = joints.find(states[index].backend_joint);
            if (found == joints.end())
                return NKSIM_ERROR_INVALID_HANDLE;
            auto &state = states[index];
            state.brake_released = found->second.brake && found->second.brake->released();
            state.position = 0.0;
            state.velocity = 0.0;
            state.effort = 0.0;
            const auto joint_id = model_joint_id(found->second);
            if (joint_id >= 0) {
                state.position = data->qpos[model->jnt_qposadr[joint_id]];
                state.velocity = data->qvel[model->jnt_dofadr[joint_id]];
                // The joint's drive effort: what its actuators exert less the constant bias force that no drive supplies.
                state.effort = data->qfrc_actuator[model->jnt_dofadr[joint_id]] - found->second.desc.bias_force;
            }
            found->second.state = state;
            if (const auto advance = model_advance_id(found->second); advance >= 0) {
                found->second.advance = data->qpos[model->jnt_qposadr[advance]];
                found->second.advance_velocity = data->qvel[model->jnt_dofadr[advance]];
            }
        }
        return NKSIM_OK;
    }

    bool failed_dynamics() const {
        return data && (data->warning[mjWARN_CNSTRFULL].number || data->warning[mjWARN_CONTACTFULL].number ||
            data->warning[mjWARN_BADQPOS].number || data->warning[mjWARN_BADQVEL].number ||
            data->warning[mjWARN_BADQACC].number || data->warning[mjWARN_BADCTRL].number);
    }

    nksim_result read_contacts(std::vector<nksim::BackendContact> &out) override {
        out.clear();
        if (!model || !data) return NKSIM_OK;
        refresh_derived();
        if (failed_dynamics()) return NKSIM_ERROR_BACKEND;
        std::unordered_set<std::uint64_t> reported_pairs;
        const auto pair_key = [](int first, int second) {
            const auto low = static_cast<std::uint32_t>(std::min(first, second));
            const auto high = static_cast<std::uint32_t>(std::max(first, second));
            return (static_cast<std::uint64_t>(low) << 32) | high;
        };
        for (int i = 0; i < data->ncon; ++i) {
            const auto &source = data->contact[i];
            reported_pairs.insert(pair_key(source.geom[0], source.geom[1]));
            nksim::BackendContact contact{};
            auto first = geom_owner.find(source.geom[0]);
            auto second = geom_owner.find(source.geom[1]);
            if (first != geom_owner.end()) {
                contact.body_a = first->second.first;
                contact.part_a = first->second.second;
            }
            if (second != geom_owner.end()) {
                contact.body_b = second->second.first;
                contact.part_b = second->second.second;
            }
            std::copy_n(source.pos, 3, contact.position.begin());
            std::copy_n(source.frame, 3, contact.normal.begin());
            contact.distance = source.dist;
            contact.active = source.efc_address >= 0;
            if (contact.active) {
                mjtNum local_wrench[6]{};
                mjtNum world_force[3]{};
                mjtNum world_torque[3]{};
                mj_contactForce(model, data, i, local_wrench);
                mju_mulMatTVec3(world_force, source.frame, local_wrench);
                mju_mulMatTVec3(world_torque, source.frame, local_wrench + 3);
                for (std::size_t axis = 0; axis < 3; ++axis) {
                    // MuJoCo's contact wrench is applied negatively to geom 0
                    // and positively to geom 1 (engine_core_smooth.c).
                    contact.force_on_body_a[axis] = -world_force[axis];
                    contact.torque_on_body_a[axis] = -world_torque[axis];
                }
                contact.wrench_valid = true;
            }
            out.push_back(contact);
        }
        // MuJoCo does not create contacts between two bodies with no dynamic
        // degrees of freedom. A tool on a kinematic flange still needs to
        // report its proximity to a fixed cell obstacle.
        for (const auto &candidate : proximity_candidates) {
            const int first = candidate.first, second = candidate.second;
            if (reported_pairs.count(pair_key(first, second)) != 0) continue;
            const double detection = candidate.detection;
            const double dx = data->geom_xpos[3 * first] - data->geom_xpos[3 * second];
            const double dy = data->geom_xpos[3 * first + 1] - data->geom_xpos[3 * second + 1];
            const double dz = data->geom_xpos[3 * first + 2] - data->geom_xpos[3 * second + 2];
            const double reach = model->geom_rbound[first] + model->geom_rbound[second] + detection;
            if (model->geom_type[first] != mjGEOM_PLANE &&
                model->geom_type[second] != mjGEOM_PLANE &&
                dx * dx + dy * dy + dz * dz > reach * reach) continue;
            mjtNum fromto[6]{};
            distance_call_count.fetch_add(1, std::memory_order_relaxed);
            const double distance = mj_geomDistance(model, data, first, second, detection, fromto);
            if (!std::isfinite(distance) || distance >= detection) continue;
            nksim::BackendContact contact{};
            contact.body_a = geom_owner.at(first).first;
            contact.part_a = geom_owner.at(first).second;
            contact.body_b = geom_owner.at(second).first;
            contact.part_b = geom_owner.at(second).second;
            contact.distance = distance;
            for (int axis = 0; axis < 3; ++axis)
                contact.position[axis] = (fromto[axis] + fromto[axis + 3]) * 0.5;
            const Vec3 delta{fromto[3] - fromto[0], fromto[4] - fromto[1],
                             fromto[5] - fromto[2]};
            contact.normal = normalize(delta);
            // Neither body can receive a MuJoCo contact force.
            contact.active = false;
            out.push_back(contact);
        }
        return NKSIM_OK;
    }

private:
    void clear_topology_backup() noexcept {
        saved_bodies.clear();
        saved_body_order.clear();
        saved_joints.clear();
        saved_joint_order.clear();
        saved_couplings.clear();
        saved_closures.clear();
        saved_contact_pairs.clear();
        saved_manual_excludes.clear();
    }

    const JointRecord *parent_joint(std::uint64_t body_id) const {
        for (const auto joint_id : joint_order) {
            const auto &joint = joints.at(joint_id);
            if (joint.desc.body_b == body_id)
                return &joint;
        }
        return nullptr;
    }

    std::uint64_t parent_joint_id(std::uint64_t body_id) const {
        for (const auto joint_id : joint_order) {
            if (joints.at(joint_id).desc.body_b == body_id)
                return joint_id;
        }
        return 0;
    }

    bool has_children(std::uint64_t body_id) const {
        for (const auto joint_id : joint_order)
            if (joints.at(joint_id).desc.body_a == body_id)
                return true;
        return false;
    }

    bool has_articulated_descendants(std::uint64_t body_id) const {
        for (const auto &[id, joint] : joints) {
            if (joint.desc.type == NKSIM_JOINT_FIXED) continue;
            auto ancestor = joint.desc.body_a;
            while (ancestor != 0) {
                if (ancestor == body_id) return true;
                const auto *parent = parent_joint(ancestor);
                ancestor = parent ? parent->desc.body_a : 0;
            }
        }
        return false;
    }

    // A held, formerly dynamic rigid tree keeps the free joint used on release.
    // Authored kinematic robot bases keep their existing welded topology; a free
    // root's dynamics must not leak into articulated joints beneath it.
    bool free_kinematic_root(std::uint64_t body_id) const {
        const auto &record = bodies.at(body_id);
        return record.desc.motion_type == NKSIM_MOTION_KINEMATIC &&
               parent_joint_id(body_id) == 0 && (!has_children(body_id) ||
                   (record.free_inertia_saved && !has_articulated_descendants(body_id)));
    }

    bool would_create_cycle(std::uint64_t parent, std::uint64_t child) const {
        auto current = parent;
        while (current != 0) {
            if (current == child)
                return true;
            const auto *joint = parent_joint(current);
            current = joint ? joint->desc.body_a : 0;
        }
        return false;
    }

    nksim_result validate_topology() const {
        for (const auto joint_id : joint_order) {
            const auto &joint = joints.at(joint_id);
            if (bodies.find(joint.desc.body_a) == bodies.end() ||
                bodies.find(joint.desc.body_b) == bodies.end())
                return NKSIM_ERROR_INVALID_STATE;
            if (joint.desc.body_a == joint.desc.body_b ||
                would_create_cycle(joint.desc.body_a, joint.desc.body_b))
                return NKSIM_ERROR_INVALID_STATE;
        }
        for (const auto body_id : body_order) {
            bool found = false;
            for (const auto joint_id : joint_order) {
                if (joints.at(joint_id).desc.body_b != body_id)
                    continue;
                if (found)
                    return NKSIM_ERROR_INVALID_STATE;
                found = true;
            }
        }
        return NKSIM_OK;
    }

    nksim_result rebuild(std::optional<double> preserved_clock = std::nullopt) {
        const double clock = preserved_clock.value_or(data ? data->time : 0.0);
        if (!spec)
            return NKSIM_ERROR_INVALID_STATE;
        const auto topology_result = validate_topology();
        if (topology_result != NKSIM_OK)
            return topology_result;

        // MuJoCo's mjs_delete detaches elements; their storage is retained
        // until the containing spec is destroyed. Reusing that spec across
        // material edits therefore retains every historical compiler tree.
        // Geometry comes from our live body/joint records, so replace the
        // entire compiler spec while preserving the world's solver options.
        auto *fresh = mj_makeSpec();
        if (!fresh)
            return NKSIM_ERROR_OUT_OF_MEMORY;
        fresh->compiler.degree = 0;
        fresh->nuser_geom = kGeomUser;
        fresh->option = spec->option;
        fresh->memory = spec->memory;
        mj_deleteSpec(spec);
        spec = fresh;
        auto *world = mjs_findBody(spec, "world");
        if (!world)
            return NKSIM_ERROR_BACKEND;

        rebuild_bodies.clear();
        rebuild_geoms.clear();
        std::unordered_set<std::uint64_t> added;
        for (const auto body_id : body_order) {
            if (parent_joint_id(body_id) == 0) {
                const auto result = add_body(body_id, world, added);
                if (result != NKSIM_OK)
                    return result;
            }
        }
        if (added.size() != bodies.size())
            return NKSIM_ERROR_INVALID_STATE;
        const auto exclude_result = add_self_collision_excludes();
        if (exclude_result != NKSIM_OK)
            return exclude_result;
        const auto pair_result = add_contact_pairs();
        if (pair_result != NKSIM_OK)
            return pair_result;
        const auto actuator_result = add_joint_actuators();
        if (actuator_result != NKSIM_OK)
            return actuator_result;
        // Ideal position sources are rigid solver constraints, not high-gain
        // servos. Their residual is numerical, independent of authored gains.
        // Effort/flow sources retain their declared capacity and contact response.
        if (ideal) for (const auto id : joint_order) {
            const auto &joint = joints.at(id);
            if (joint.desc.type == NKSIM_JOINT_FIXED) continue;
            auto *equality = mjs_addEquality(spec, nullptr);
            if (!equality) return NKSIM_ERROR_OUT_OF_MEMORY;
            const auto name = "nksim_ideal_source_" + std::to_string(id);
            mjs_setName(equality->element, name.c_str());
            equality->type = mjEQ_JOINT;
            equality->objtype = mjOBJ_JOINT;
            mjs_setString(equality->name1, joint.name.c_str());
            equality->active = 0;
            equality->solimp[0] = equality->solimp[1] = mjMAXIMP;
        }
        for (std::size_t index = 0; index < couplings.size(); ++index) {
            const auto &coupling = couplings[index];
            const auto follower = joints.find(coupling.follower);
            if (follower == joints.end() || joints.find(coupling.leader) == joints.end())
                return NKSIM_ERROR_INVALID_STATE;
            bool first = true, soft = false;
            for (std::size_t other = 0; other < couplings.size(); ++other)
                if (couplings[other].follower == coupling.follower) {
                    soft |= is_spring(couplings[other]);
                    if (other < index) first = false;
                }
            if (!first) continue;
            // A fixed tendon includes the gearing in MuJoCo's inverse constraint mass, including a single leader.
            // A joint equality omits its polynomial gearing from diagApprox, making high reductions spuriously soft.
            // sum(ratio_i * leader_i) - follower is held by a tendon
            // equality at minus the summed offsets, so follower = sum(ratio_i * leader_i + offset_i).
            // Like the joint equality, the constraint is measured from the joints' reference pose.
            const std::string tendon_name = "nksim_coupling_" + std::to_string(coupling.follower);
            auto *tendon = mjs_addTendon(spec, nullptr);
            if (!tendon) return NKSIM_ERROR_OUT_OF_MEMORY;
            if (mjs_setName(tendon->element, tendon_name.c_str()) != 0) return NKSIM_ERROR_BACKEND;
            if (!mjs_wrapJoint(tendon, follower->second.name.c_str(), -1.0)) return NKSIM_ERROR_BACKEND;
            double offsets = 0.0;
            for (const auto &term : couplings) {
                if (term.follower != coupling.follower) continue;
                const auto leader = joints.find(term.leader);
                if (!mjs_wrapJoint(tendon, leader->second.name.c_str(), term.ratio)) return NKSIM_ERROR_BACKEND;
                offsets += term.offset;
            }
            // A belt (a coupling with stiffness) is that tendon with a spring and a damper on it, no equality: see
            // `rebuild_coupling_responses`.
            if (soft) continue;
            auto *equality = mjs_addEquality(spec, nullptr);
            if (!equality) return NKSIM_ERROR_OUT_OF_MEMORY;
            const std::string name = "nksim_drive_coupling_" + std::to_string(coupling.follower);
            mjs_setName(equality->element, name.c_str());
            equality->type = mjEQ_TENDON;
            equality->objtype = mjOBJ_TENDON;
            mjs_setString(equality->name1, tendon_name.c_str());
            if (ideal) equality->solimp[0] = equality->solimp[1] = mjMAXIMP;
            equality->data[0] = -offsets;
        }
        for (std::size_t closure_index = 0; closure_index < closures.size(); ++closure_index) {
            const auto &closure = closures[closure_index];
            const auto &first = bodies.at(closure.body_a).name;
            const auto &second = bodies.at(closure.body_b).name;
            // Closures that leave some motion free: an auxiliary body under body_a at body_b's relative pose
            // carries that motion as joints and is welded to body_b.
            if (closure.type == NKSIM_JOINT_PRISMATIC || closure.type == NKSIM_JOINT_CYLINDRICAL ||
                closure.type == NKSIM_JOINT_PLANAR) {
                auto *parent = rebuild_bodies.at(closure.body_a);
                auto *aux = mjs_addBody(parent, nullptr);
                if (!aux) return NKSIM_ERROR_OUT_OF_MEMORY;
                const auto aux_name = first + "_slide_closure_" + std::to_string(closure_index);
                if (mjs_setName(aux->element, aux_name.c_str()) != 0)
                    return NKSIM_ERROR_BACKEND;
                const auto &parent_pose = bodies.at(closure.body_a).desc;
                const auto &child_pose = bodies.at(closure.body_b).desc;
                const auto parent_q = normalize(parent_pose.rotation);
                const auto child_q = normalize(child_pose.rotation);
                const auto relative_q = normalize(multiply(conjugate(parent_q), child_q));
                const auto relative_p = rotate(conjugate(parent_q),
                    subtract(child_pose.position, parent_pose.position));
                write_pose(relative_p, relative_q, *aux);
                aux->explicitinertial = 1;
                aux->mass = 1e-6;
                aux->inertia[0] = aux->inertia[1] = aux->inertia[2] = 1e-8;
                const auto axis = normalize(rotate(conjugate(relative_q), closure.axis_a));
                // The anchor (on body_a's axis line or plane) in the auxiliary body's frame.
                const auto anchor = rotate(conjugate(relative_q), subtract(closure.anchor_a, relative_p));
                auto add_joint = [&](mjtJoint type, const Vec3 &direction) -> bool {
                    auto *joint = mjs_addJoint(aux, nullptr);
                    if (!joint) return false;
                    joint->type = type;
                    std::copy(direction.begin(), direction.end(), joint->axis);
                    std::copy(anchor.begin(), anchor.end(), joint->pos);
                    return true;
                };
                if (closure.type == NKSIM_JOINT_PLANAR) {
                    // Two slides spanning the plane and a hinge about its normal.
                    const Vec3 helper = std::abs(axis[0]) < 0.9 ? Vec3{1.0, 0.0, 0.0} : Vec3{0.0, 1.0, 0.0};
                    const auto u = normalize(cross(axis, helper));
                    const auto v = cross(axis, u);
                    if (!add_joint(mjJNT_SLIDE, u) || !add_joint(mjJNT_SLIDE, v) || !add_joint(mjJNT_HINGE, axis))
                        return NKSIM_ERROR_OUT_OF_MEMORY;
                } else {
                    if (!add_joint(mjJNT_SLIDE, axis)) return NKSIM_ERROR_OUT_OF_MEMORY;
                    if (closure.type == NKSIM_JOINT_CYLINDRICAL && !add_joint(mjJNT_HINGE, axis))
                        return NKSIM_ERROR_OUT_OF_MEMORY;
                }
                auto *equality = mjs_addEquality(spec, nullptr);
                if (!equality) return NKSIM_ERROR_OUT_OF_MEMORY;
                equality->type = mjEQ_WELD;
                equality->objtype = mjOBJ_BODY;
                mjs_setString(equality->name1, aux_name.c_str());
                mjs_setString(equality->name2, second.c_str());
                continue;
            }
            // Fixed: one weld. Revolute: connects at two points of the axis. Spherical: one connect at the anchor.
            const int count = closure.type == NKSIM_JOINT_REVOLUTE ? 2 : 1;
            for (int point = 0; point < count; ++point) {
                auto *equality = mjs_addEquality(spec, nullptr);
                if (!equality) return NKSIM_ERROR_OUT_OF_MEMORY;
                equality->type = closure.type == NKSIM_JOINT_FIXED ? mjEQ_WELD : mjEQ_CONNECT;
                equality->objtype = mjOBJ_BODY;
                mjs_setString(equality->name1, first.c_str());
                mjs_setString(equality->name2, second.c_str());
                for (int axis = 0; axis < 3; ++axis)
                    equality->data[axis] = closure.anchor_a[axis] +
                        point * 0.1 * closure.axis_a[axis];
            }
        }

        // spec is always freshly built from live records, so mj_recompile must
        // not be used here: SaveState reads data->ctrl against the new spec's
        // actuator count and uncompiled element addresses.
        mjModel *next_model = mj_compile(spec, nullptr);
        if (!next_model) {
            if (data) mj_deleteData(data);
            if (model) mj_deleteModel(model);
            model = nullptr;
            data = nullptr;
            return NKSIM_ERROR_BACKEND;
        }
        mjData *next_data = mj_makeData(next_model);
        if (!next_data) {
            mj_deleteModel(next_model);
            if (data) mj_deleteData(data);
            if (model) mj_deleteModel(model);
            model = nullptr;
            data = nullptr;
            return NKSIM_ERROR_OUT_OF_MEMORY;
        }
        if (data) mj_deleteData(data);
        if (model) mj_deleteModel(model);
        model = next_model;
        data = next_data;

        resolve_model_ids();
        data->time = clock;
        restore_model_state();
        geom_owner.clear();
        for (const auto body_id : body_order) {
            const int mj_body = model_body_id(body_id);
            if (mj_body < 0) continue;
            const int adr = model->body_geomadr[mj_body];
            const int num = model->body_geomnum[mj_body];
            for (int offset = 0; offset < num; ++offset) {
                geom_owner.emplace(adr + offset,
                    std::make_pair(body_id, static_cast<std::int32_t>(offset)));
            }
        }
        for (const auto body_id : body_order) mark_geoms(body_id);
        update_body_collision_masks();
        proximity_candidates.clear();
        for (int first = 0; first < model->ngeom; ++first) {
            const auto first_owner = geom_owner.find(first);
            if (first_owner == geom_owner.end() ||
                bodies.at(first_owner->second.first).desc.motion_type == NKSIM_MOTION_DYNAMIC)
                continue;
            for (int second = first + 1; second < model->ngeom; ++second) {
                const auto second_owner = geom_owner.find(second);
                if (second_owner == geom_owner.end() ||
                    first_owner->second.first == second_owner->second.first ||
                    bodies.at(second_owner->second.first).desc.motion_type == NKSIM_MOTION_DYNAMIC)
                    continue;
                if ((model->geom_contype[first] & model->geom_conaffinity[second]) == 0 &&
                    (model->geom_contype[second] & model->geom_conaffinity[first]) == 0)
                    continue;
                const auto low = std::min(first_owner->second.first, second_owner->second.first);
                const auto high = std::max(first_owner->second.first, second_owner->second.first);
                if (real_excludes.count({low, high}) != 0) continue;
                const double detection = model->geom_margin[first] + model->geom_margin[second] +
                    model->geom_gap[first] + model->geom_gap[second];
                if (detection > 0.0) proximity_candidates.push_back({first, second, detection});
            }
        }
        derived_stale = false;
        if (model->opt.noslip_iterations > 0) resolve_noslip_tolerance();
        ideal_sources.clear();
        if (ideal) for (const auto id : joint_order) {
            const auto name = "nksim_ideal_source_" + std::to_string(id);
            const int equality = mj_name2id(model, mjOBJ_EQUALITY, name.c_str());
            if (equality >= 0) ideal_sources.push_back({id, equality});
        }
        rebuild_drive_coordinates();
        apply_joint_targets();
        // A topology rebuild is not a physics tick. The authored joint-zero
        // pose may intersect itself before the stopped robot is seeded. Build
        // kinematics/inertia here, but do not solve that temporary contact set.
        // Normal stepping (or a subsequent explicit state refresh) solves the
        // constraints after the caller has finished placing the assembly.
        const auto disableflags = model->opt.disableflags;
        model->opt.disableflags |= mjDSBL_CONSTRAINT;
        mj_forward(model, data);
        model->opt.disableflags = disableflags;
        rebuild_coupling_responses();
        rebuild_brake_responses();
        rebuild_hold_interval();
        body_ids.clear();
        for (const auto id : body_order) body_ids.emplace(model_body_id(id), id);
        return NKSIM_OK;
    }

    struct ServoReference { double position, velocity, acceleration; };

    /** What a streamed target asks for now, or `ahead` seconds from now. */
    ServoReference servo_reference(const JointRecord &joint, double ahead = 0.0) const {
        ServoReference result{joint.target, joint.target_velocity, 0.0};
        if (joint.reference_duration <= 0.0) return result;
        const double duration = joint.reference_duration;
        const double elapsed = data->time + ahead - joint.reference_epoch;
        const double t = std::clamp(elapsed, 0.0, duration);
        const double delta = joint.end_position - joint.target;
        const double c2 = (3.0 * delta / duration - 2.0 * joint.target_velocity - joint.end_velocity) / duration;
        const double c3 = (-2.0 * delta / duration + joint.target_velocity + joint.end_velocity) / (duration * duration);
        result.position += t * (joint.target_velocity + t * (c2 + t * c3));
        result.velocity += t * (2.0 * c2 + 3.0 * t * c3);
        if (elapsed < duration) result.acceleration = 2.0 * c2 + 6.0 * t * c3;
        return result;
    }

    // All scalar coordinates share one cached nominal transmission space. The
    // mass matrix couples independent axes too, so splitting by transmission
    // would lose the articulated cross terms between an arm's joints.
    void rebuild_drive_coordinates() {
        drive_space = {};
        std::unordered_map<std::uint64_t, std::size_t> columns;
        for (auto id : joint_order) {
            const int joint = model_joint_id(joints.at(id));
            if (joint < 0 || (model->jnt_type[joint] != mjJNT_HINGE && model->jnt_type[joint] != mjJNT_SLIDE)) continue;
            columns.emplace(id, drive_space.dofs.size());
            drive_space.dofs.push_back(model->jnt_dofadr[joint]);
        }
        std::map<std::uint64_t, std::vector<double>> rows;
        for (const auto &term : couplings) {
            if (!columns.count(term.follower) || !columns.count(term.leader)) continue;
            auto [row, fresh] = rows.try_emplace(term.follower, drive_space.dofs.size(), 0.0);
            if (fresh) row->second[columns.at(term.follower)] = 1.0;
            row->second[columns.at(term.leader)] -= term.ratio;
        }
        DenseRows equations;
        for (auto &[id, row] : rows) {
            double norm = 0.0;
            for (double value : row) norm += value * value;
            norm = std::sqrt(norm);
            if (norm > 0.0) for (double &value : row) value /= norm;
            equations.push_back(std::move(row));
        }
        drive_space.basis = coupling_nullspace(std::move(equations), drive_space.dofs.size());
        servo_accelerations.assign(model->nv, 0.0);
        generic_reference_accelerations.assign(model->nv, 0.0);
        generic_reference_effort.assign(model->nv, 0.0);
        servo_qacc.assign(model->nv, 0.0);
        servo_mass_effort.assign(model->nv, 0.0);
        servo_effort.assign(model->nv, 0.0);
        servo_mapped.assign(model->nv, false);
        reference_coordinates.reset();
        drive_limits.assign(model->nv, 0.0);
        drive_coordinates_dirty = true;
        bias_coordinates.reset();
        bias_effort.assign(model->nv, 0.0);
        generic_coordinates.reset();
        generic_coupled.assign(model->nv, false);
        generic_actuated.assign(model->nv, false);
        generic_mapped.assign(model->nv, false);
        for (const auto &term : couplings) for (auto id : {term.leader, term.follower}) {
            const int joint = model_joint_id(joints.at(id));
            if (joint >= 0) generic_coupled[model->jnt_dofadr[joint]] = true;
        }
        generic_lifted.assign(model->nv, 0.0);
        generic_effort.assign(model->nv, 0.0);
        generic_limits.assign(model->nv, 0.0);
    }

    void generic_coupled_accelerations(std::vector<mjtNum> &qacc_desired) {
        std::vector<int> active;
        if (drive_coordinates_dirty) {
            std::fill(generic_actuated.begin(), generic_actuated.end(), false);
            std::fill(generic_mapped.begin(), generic_mapped.end(), false);
        }
        for (auto id : joint_order) {
            const auto &joint = joints.at(id);
            if (ideal_source(joint)) continue;
            if (joint.target_mode != NKSIM_JOINT_TARGET_POSITION && joint.target_mode != NKSIM_JOINT_TARGET_VELOCITY) continue;
            const int native = model_joint_id(joint);
            if (native < 0 || (model->jnt_type[native] != mjJNT_HINGE && model->jnt_type[native] != mjJNT_SLIDE)) continue;
            const int dof = model->jnt_dofadr[native];
            const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
            if (!generic_coupled[dof] || limit < 0.0) continue;
            generic_limits[dof] = limit;
            if (drive_coordinates_dirty) { active.push_back(dof); generic_actuated[dof] = true; }
        }
        if (drive_coordinates_dirty) {
            generic_coordinates = active.empty() ? nullptr : std::make_unique<DriveCoordinateMap>(drive_space, active);
            if (generic_coordinates) for (std::size_t row = 0; row < generic_coordinates->dofs.size(); ++row)
                generic_mapped[generic_coordinates->dofs[row]] = std::any_of(
                    generic_coordinates->body_map[row].begin(), generic_coordinates->body_map[row].end(),
                    [](double value) { return value != 0.0; });
        }
        if (!generic_coordinates) return;
        std::fill(generic_lifted.begin(), generic_lifted.end(), 0.0);
        generic_coordinates->accelerations(qacc_desired, generic_lifted);
        for (int dof = 0; dof < model->nv; ++dof) if (generic_mapped[dof]) qacc_desired[dof] = generic_lifted[dof];
    }

    void servo_inertia_feedforward(const std::vector<mjtNum> &bias_forces) {
        std::fill(servo_accelerations.begin(), servo_accelerations.end(), 0.0);
        std::fill(generic_reference_accelerations.begin(), generic_reference_accelerations.end(), 0.0);
        std::fill(servo_qacc.begin(), servo_qacc.end(), 0.0);
        std::fill(servo_effort.begin(), servo_effort.end(), 0.0);
        std::vector<int> active;
        std::vector<int> reference_drives;
        bool needs_bias = false, needs_generic_reference = false;
        for (auto id : joint_order) {
            const auto &joint = joints.at(id);
            const bool physical = !ideal && joint.target_mode == NKSIM_JOINT_TARGET_SERVO;
            const bool generic = !ideal_source(joint) && (joint.target_mode == NKSIM_JOINT_TARGET_POSITION ||
                joint.target_mode == NKSIM_JOINT_TARGET_VELOCITY);
            if (!physical && !generic) continue;
            const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
            if (limit < 0.0) continue;
            const int native = model_joint_id(joint);
            if (native < 0 || (model->jnt_type[native] != mjJNT_HINGE && model->jnt_type[native] != mjJNT_SLIDE)) continue;
            const int dof = model->jnt_dofadr[native];
            if (drive_coordinates_dirty) reference_drives.push_back(dof);
            drive_limits[dof] = limit;
            if (!physical) {
                generic_reference_accelerations[dof] = servo_reference(joint).acceleration;
                needs_generic_reference |= generic_reference_accelerations[dof] != 0.0;
                continue;
            }
            if (drive_coordinates_dirty) active.push_back(dof);
            servo_accelerations[dof] = servo_reference(joint).acceleration;
            needs_bias |= joint.gravity_compensation > 0.0;
        }
        if (drive_coordinates_dirty) {
            servo_coordinates = std::make_unique<DriveCoordinateMap>(drive_space, active);
            std::fill(servo_mapped.begin(), servo_mapped.end(), false);
            for (std::size_t row = 0; row < servo_coordinates->dofs.size(); ++row)
                servo_mapped[servo_coordinates->dofs[row]] = std::any_of(
                    servo_coordinates->body_map[row].begin(), servo_coordinates->body_map[row].end(),
                    [](double value) { return value != 0.0; });
            reference_coordinates = std::make_unique<DriveCoordinateMap>(drive_space, reference_drives);
            auto bias_drives = active;
            for (int dof = 0; dof < model->nv; ++dof) if (generic_actuated[dof]) {
                bias_drives.push_back(dof);
                drive_limits[dof] = generic_limits[dof];
            }
            bias_coordinates = needs_bias || bias_drives.size() > active.size()
                ? std::make_unique<DriveCoordinateMap>(drive_space, bias_drives) : nullptr;
            drive_coordinates_dirty = false;
        }
        servo_coordinates->accelerations(servo_accelerations, servo_qacc);
        mj_mulM(model, data, servo_mass_effort.data(), servo_qacc.data());
        // A moving physical axis also accelerates a generic arm mounted on it.
        // Allocate that known reference load to all drives, while keeping the
        // generic position-error feedback out of the physical reference law.
        reference_coordinates->efforts(servo_mass_effort, drive_limits, servo_effort);
        // Converse cross term: a generic arm's planned acceleration reacts on
        // its physical carriage. Only the plan reference enters this term, never
        // the generic controller's position-error acceleration. Do not add a new
        // self-feedforward here: generic reference tracking stays in its own controller.
        if (needs_generic_reference && !servo_coordinates->motors.empty()) {
            std::fill(servo_qacc.begin(), servo_qacc.end(), 0.0);
            reference_coordinates->accelerations(generic_reference_accelerations, servo_qacc);
            mj_mulM(model, data, servo_mass_effort.data(), servo_qacc.data());
            std::fill(generic_reference_effort.begin(), generic_reference_effort.end(), 0.0);
            servo_coordinates->efforts(servo_mass_effort, drive_limits, generic_reference_effort);
            for (int dof = 0; dof < model->nv; ++dof) servo_effort[dof] += generic_reference_effort[dof];
        }
        // Allocate the steady load once, netting out passive counterbalance bias forces.
        // Reference feedforward and generic feedback retain their own drive laws;
        // feedback from one controller is not another's reference.
        std::fill(bias_effort.begin(), bias_effort.end(), 0.0);
        if (bias_coordinates) {
            for (int dof = 0; dof < model->nv; ++dof)
                servo_qacc[dof] = data->qfrc_bias[dof] - bias_forces[dof];
            bias_coordinates->efforts(servo_qacc, drive_limits, bias_effort);
        }
        for (auto id : joint_order) {
            const auto &joint = joints.at(id);
            if (ideal || joint.target_mode != NKSIM_JOINT_TARGET_SERVO || joint.gravity_compensation == 0.0) continue;
            const int native = model_joint_id(joint);
            if (native < 0) continue;
            const int dof = model->jnt_dofadr[native];
            servo_effort[dof] += joint.gravity_compensation * bias_effort[dof];
        }
    }

    // MuJoCo's mass-normalised equality response follows transmission compliance
    // and follower inertia. Resolve names and combine terms once per model rebuild.
    void rebuild_brake_responses() {
        brake_responses.clear();
        for (auto &[id, joint] : joints) if (joint.brake) {
            const auto native = model_joint_id(joint);
            if (native < 0) continue;
            BrakeSolverResponse response;
            response.joint = &joint;
            response.dof = model->jnt_dofadr[native];
            std::copy_n(model->dof_solref + response.dof * mjNREF, mjNREF, response.reference.begin());
            std::copy_n(model->dof_solimp + response.dof * mjNIMP, mjNIMP, response.impedance.begin());
            brake_responses.push_back(response);
        }
    }

    /**
     * The damper to give a belt's tendon for it to damp as `damping` does. The discrete integrator takes the spring's
     * force at the end of the step, where it opposes the velocity as a damper of the step times the stiffness would.
     * Take that out of the belt's own damper: the metric keeps the stiffness, which is what holds the step stable.
     */
    double spring_damper(double stiffness, double damping) const {
        return discrete() ? damping - model->opt.timestep * stiffness : damping;
    }

    /**
     * The longest step the belts' springs allow, seconds. Taken explicitly a spring has to be stepped at the pace of
     * its light pulley, at the stiffest it can become. The discrete integrator is stable at any step, so it follows the
     * load the belt moves, at the stiffness the belt has now.
     */
    double belt_interval() {
        if (!discrete()) return coupling_interval;
        double interval = std::numeric_limits<double>::infinity();
        const auto resolve = [&](double stiffness, double load_inverse) {
            interval = std::min(interval, kLoadRadiansPerStep / std::sqrt(stiffness * load_inverse));
        };
        for (const auto &spring : constant_springs) resolve(spring.stiffness, spring.load_inverse);
        for (const auto &response : position_springs)
            resolve(model->tendon_stiffness[response.tendon], response.load_inverse);
        return interval;
    }

    bool update_position_stiffness() {
        for (const auto &spring : constant_springs)
            model->tendon_damping[spring.tendon] = spring_damper(spring.stiffness, spring.damping);
        if (position_springs.empty()) return true;
        std::fill(next_position_force.begin(), next_position_force.end(), 0.0);
        for (const auto &response : position_springs) {
            double stretch = data->qpos[response.follower_qpos] - response.offset;
            for (const auto &leader : response.leaders) stretch -= leader.second * data->qpos[leader.first];
            double stiffness = 0.0, damped = 0.0;
            for (const auto &part : response.parts) {
                double value = part.law.empty() ? part.stiffness : 0.0;
                for (const auto &spring : part.law) {
                    double compliance = spring.compliance;
                    for (const auto &coordinate : spring.coordinates)
                        compliance += coordinate.gradient * data->qpos[coordinate.qpos];
                    if (!(compliance > 0.0) || !std::isfinite(compliance)) return false;
                    value += 1.0 / compliance;
                    // U = K(q) * stretch^2 / 2. The ordinary tendon supplies -K*stretch*J;
                    // the geometry derivative supplies the remaining -stretch^2*grad(K)/2.
                    for (const auto &coordinate : spring.coordinates)
                        next_position_force[coordinate.dof] += 0.5 * stretch * stretch * coordinate.gradient /
                            (compliance * compliance * response.parts.size());
                }
                stiffness += value; damped += part.damping * value;
            }
            const double ratio = damped / stiffness;
            stiffness /= response.parts.size();
            model->tendon_stiffness[response.tendon] = stiffness;
            model->tendon_damping[response.tendon] =
                spring_damper(stiffness, 2.0 * ratio * std::sqrt(stiffness / response.load_inverse));
        }
        for (int dof = 0; dof < model->nv; ++dof) data->qfrc_applied[dof] += next_position_force[dof] - position_force[dof];
        position_force.swap(next_position_force);
        return true;
    }

    // Whether a coupling is a spring to simulate: any stiffness. Only a stiffness of zero is an ideal constraint; a damping
    // ratio of zero is an undamped spring.
    bool is_spring(const nksim::BackendJointCoupling &term) const { return !ideal && term.stiffness > 0.0; }

    // Equality impulses are solved separately from the actuator update. A hold
    // tuned on the full reflected load must also resolve its shaft before that
    // impulse transmits the load. Using only the rigid-load inertia can leave
    // the fast shaft/constraint relaxation unresolved even under implicit damping.
    // Without such an equality the implicit integrator handles damping in the
    // same solve as the motion, so this extra limit does not apply.
    // Resolve half a pole per step: sqrt(K/I) for a conjugate pair, or
    // C/(2I) + sqrt((C/(2I))^2-K/I) for the fast overdamped pole.
    void rebuild_hold_interval() {
        hold_interval = std::numeric_limits<double>::infinity();
        if (!model || ideal) return;
        for (auto id : joint_order) {
            const auto &joint = joints.at(id);
            if (!hold_constraint_joints.count(id) || joint.target_mode != NKSIM_JOINT_TARGET_SERVO ||
                !(joint.target_stiffness > 0 || joint.target_damping > 0)) continue;
            const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
            if (limit < 0) continue;
            const int native = model_joint_id(joint);
            if (native < 0) continue;
            const double inverse = model->dof_invweight0[model->jnt_dofadr[native]];
            if (inverse > 0) {
                const double frequency = std::sqrt(joint.target_stiffness * inverse);
                const double decay = 0.5 * joint.target_damping * inverse;
                const double fastest = decay > frequency
                    ? decay + std::sqrt((decay - frequency) * (decay + frequency)) : frequency;
                hold_interval = std::min(hold_interval, 0.5 / fastest);
            }
        }
    }

    // A coupling with stiffness and a damping ratio is a belt, and a belt is a spring: the fixed tendon of the stretch (the leaders'
    // motion less the follower's) carries MuJoCo's own passive spring and damper, so the force is the belt's whatever
    // the bodies weigh or drive it. (A soft equality constraint is not that. Its force is its reference acceleration
    // scaled by the inverse inertia of the constraint, which a light pulley held by its drive dominates, and by an
    // impedance that lets the drive's own force through; a belt built on it came out a hundred times too soft or
    // not a spring at all.) A tendon wraps every term, so a follower with several leaders (a CoreXY pulley) is one
    // belt: its stiffness is the terms' mean, each term's being the belt's seen from its leader, and its damping
    // ratios are weighted by stiffness. The damping ratio is the load's: the leaders
    // carry an inverse inertia L = sum(ratio^2 / m_leader) in the follower's coordinate, so C = 2 zeta sqrt(K / L),
    // the damping the carriage rings with whatever the pulley weighs. A coupling without stiffness stays an equality
    // with MuJoCo's standard reference and the follower's inertia.
    void rebuild_coupling_responses() {
        coupling_responses.clear();
        hold_constraint_joints.clear();
        for (const auto &term : couplings) {
            const auto name = "nksim_drive_coupling_" + std::to_string(term.follower);
            if (mj_name2id(model, mjOBJ_EQUALITY, name.c_str()) >= 0) {
                hold_constraint_joints.insert(term.leader);
                hold_constraint_joints.insert(term.follower);
            }
        }
        position_springs.clear();
        constant_springs.clear();
        position_force.assign(model->nv, 0.0);
        next_position_force.assign(model->nv, 0.0);
        coupling_interval = std::numeric_limits<double>::infinity();
        std::map<std::uint64_t, double> stiffnesses, damped;
        std::map<std::uint64_t, int> softs;
        std::map<std::uint64_t, double> offsets;
        for (const auto &term : couplings) {
            stiffnesses[term.follower];
            offsets[term.follower] += term.offset;
            if (is_spring(term)) {
                stiffnesses[term.follower] += term.stiffness;
                damped[term.follower] += term.damping_ratio * term.stiffness;
                ++softs[term.follower];
            }
        }
        for (const auto &[follower_id, total] : stiffnesses) {
            const int jid = model_joint_id(joints.at(follower_id));
            if (jid < 0) continue;
            const double follower_inverse = model->dof_invweight0[model->jnt_dofadr[jid]];
            if (total > 0.0) {
                const int tendon = mj_name2id(model, mjOBJ_TENDON, ("nksim_coupling_" + std::to_string(follower_id)).c_str());
                if (tendon < 0) continue;
                double load = 0.0;
                for (const auto &term : couplings) {
                    if (term.follower != follower_id) continue;
                    const int leader = model_joint_id(joints.at(term.leader));
                    if (leader >= 0) load += term.ratio * term.ratio * model->dof_invweight0[model->jnt_dofadr[leader]];
                }
                if (!(load > 0.0)) load = follower_inverse;
                if (!(load > 0.0)) continue;
                const double stiffness = total / softs.at(follower_id), ratio = damped.at(follower_id) / total;
                // At rest the follower stands where its leaders put it: the tendon is as long as it was at the reference
                // pose less the terms' offsets (follower = sum(ratio_i * leader_i + offset_i)).
                const double rest = model->tendon_length0[tendon] - offsets.at(follower_id);
                // The stretch turns at sqrt(K A) with A the inverse inertia of the follower and its load; half a radian a step
                // keeps the explicit spring stable and its period resolved.
                PositionSpringResponse response{};
                response.tendon = tendon;
                response.load_inverse = load;
                response.follower_qpos = model->jnt_qposadr[jid];
                response.offset = offsets.at(follower_id);
                double largest = 0.0;
                for (const auto &term : couplings) if (term.follower == follower_id) {
                    const int leader = model_joint_id(joints.at(term.leader));
                    response.leaders.push_back({model->jnt_qposadr[leader], term.ratio});
                    if (!is_spring(term)) continue;
                    PositionSpringTerm part{term.stiffness, term.damping_ratio, {}};
                    const auto law = coupling_laws.find({term.leader, term.follower});
                    double maximum = term.stiffness;
                    if (law != coupling_laws.end()) {
                        maximum = 0.0;
                        for (const auto &spring : law->second) {
                            PositionCompliance cached{spring.compliance, {}};
                            double least = spring.compliance;
                            for (const auto &coordinate : spring.coordinates) {
                                const auto &joint = joints.at(coordinate.joint);
                                const int id = model_joint_id(joint);
                                cached.coordinates.push_back({model->jnt_qposadr[id], model->jnt_dofadr[id], coordinate.gradient});
                                least += coordinate.gradient * (coordinate.gradient > 0.0 ? joint.desc.lower_limit : joint.desc.upper_limit);
                            }
                            maximum += 1.0 / least;
                            part.law.push_back(std::move(cached));
                        }
                        response.variable = true;
                    }
                    largest += maximum;
                    response.parts.push_back(std::move(part));
                }
                coupling_interval = std::min(coupling_interval, 0.5 / std::sqrt((largest / softs.at(follower_id)) * (follower_inverse + load)));
                model->tendon_stiffness[tendon] = stiffness;
                model->tendon_damping[tendon] = 2.0 * ratio * std::sqrt(stiffness / load);
                if (response.variable) position_springs.push_back(std::move(response));
                else constant_springs.push_back({tendon, stiffness, model->tendon_damping[tendon], load});
                model->tendon_lengthspring[2 * tendon] = model->tendon_lengthspring[2 * tendon + 1] = rest;
                continue;
            }
            const int equality = mj_name2id(model, mjOBJ_EQUALITY, ("nksim_drive_coupling_" + std::to_string(follower_id)).c_str());
            if (equality < 0) continue;
            // A zero-stiffness relation is an ideal mechanical constraint. Give
            // it the smallest stable MuJoCo time constant at step time; leaving
            // the default 20 ms response lets high-force drives stretch it.
            // Zero authored stiffness means an ideal transmission, independently of drive mode.
            // Topology fixes its impedance; only the integration time-constant floor changes at step time.
            model->eq_solimp[mjNIMP * equality] = mjMAXIMP;
            model->eq_solimp[mjNIMP * equality + 1] = mjMAXIMP;
            if (follower_inverse > 0.0) coupling_responses.push_back({equality, 0.0, 1.0});
        }
        for (const auto &[joint_id, joint] : joints) {
            if (joint.desc.type != NKSIM_JOINT_HELICAL) continue;
            const int hinge = model_joint_id(joint), advance = model_advance_id(joint);
            if (hinge < 0 || advance < 0) continue;
            const auto name = "nksim_helix_" + std::to_string(joint_id);
            const double advance_inverse = model->dof_invweight0[model->jnt_dofadr[advance]];
            const int tendon = mj_name2id(model, mjOBJ_TENDON, name.c_str());
            if (tendon < 0) {
                hold_constraint_joints.insert(joint_id);
                // An ideal helix takes the stiffest stable response, as an ideal coupling does.
                const int equality = mj_name2id(model, mjOBJ_EQUALITY, name.c_str());
                if (equality >= 0 && advance_inverse > 0.0) coupling_responses.push_back({equality, 0.0, 1.0});
                continue;
            }
            const double per_radian = joint.desc.lead / kTwoPi;
            const double load = per_radian * per_radian * model->dof_invweight0[model->jnt_dofadr[hinge]];
            const double inverse = advance_inverse + load;
            if (!(inverse > 0.0)) continue;
            const double stiffness = joint.desc.lead_stiffness;
            coupling_interval = std::min(coupling_interval, 0.5 / std::sqrt(stiffness * inverse));
            model->tendon_stiffness[tendon] = stiffness;
            model->tendon_damping[tendon] = 2.0 * joint.desc.lead_damping_ratio * std::sqrt(stiffness / inverse);
            constant_springs.push_back({tendon, stiffness, model->tendon_damping[tendon], inverse});
            model->tendon_lengthspring[2 * tendon] = model->tendon_lengthspring[2 * tendon + 1] = 0.0;
        }
    }

    // F2: a single motor actuator per non-fixed joint. apply_joint_targets
    // computes the actual torque every substep (position/velocity gains
    // scaled by the joint's own mass-matrix diagonal, plus gravity/Coriolis
    // compensation), rather than relying on MuJoCo's built-in position and
    // velocity actuators, whose bias (-kp*q - kv*qdot for a position
    // actuator) applies even at ctrl=0 — an idle position actuator dragged a
    // velocity- or effort-commanded joint back toward q=0.
    // F4: within one articulation, keep direct parent/child pairs out of contact,
    // and keep pairs that already overlap in the authored rest pose out of contact.
    // Unrelated environment bodies must never inherit a self-collision exclusion.
    // Other links
    // in one articulation remain collision-enabled, so a folded arm can
    // contact its own base instead of passing through it. Rest-pose geometry
    // is tested with an oriented-box SAT for the shapes RobotKit supplies;
    // the generic sphere/capsule fallback is conservative for those shapes.
    //
    // A KINEMATIC root now carries a real free joint (configure_body), so it
    // no longer gets MuJoCo's own free pass on collision between two
    // dof-less bodies (engine_collision_driver.c's mj_collision: the
    // exclude_signature check — see below — sits at the exact point in the
    // pipeline that used to be preceded by filterBodyPair's "both dof-less:
    // no forces can act, skip"; that skip is now gone for a KINEMATIC body,
    // since it has dof). Neither a KINEMATIC nor a STATIC body can ever be
    // moved by a contact (both are pinned to a prescribed pose every
    // substep or forever), so a contact between two non-DYNAMIC bodies —
    // two overlapping kinematic actor capsules, or a kinematic robot base
    // resting on the static floor — could still never do anything physical;
    // it would only waste solver work and couple bodies that can't respond
    // into the same constraint island as real contacts. This loop restores
    // that old skip explicitly, for any pair where neither body is DYNAMIC,
    // regardless of articulation.
    //
    // Excludes, not contype/conaffinity, restore it: mjs_addExclude adds a
    // body pair (by name) to model->exclude_signature, which mj_collision
    // consults right after broadphase and before any narrowphase geom work
    // (the same early, cheap point where the self-collision excludes below
    // already rely on it) — an excluded pair costs nothing further and
    // never appears in d->contact[]. contype/conaffinity is a per-GEOM
    // bitmask copied directly, bit for bit, from SimKit's own
    // collision_layer/collision_mask (configure_body); tagging "is this
    // body's owner DYNAMIC" into it would mean reserving a bit out of that
    // caller-controlled mask, which is not available to steal without
    // narrowing what collision_layer/collision_mask can express for every
    // body, DYNAMIC or not. Excludes leave every pair that involves a
    // DYNAMIC body — including a KINEMATIC body's contact and friction
    // against one — governed by exactly the same contype/conaffinity logic,
    // and exactly the same collision_layer/collision_mask semantics, as
    // before this whole fix.
    nksim_result add_self_collision_excludes() {
        real_excludes.clear();
        const auto is_same_articulation = [&](std::uint64_t first, std::uint64_t second) {
            return same_articulation(first, second);
        };
        auto is_parent_child = [&](std::uint64_t first, std::uint64_t second) {
            for (const auto joint_id : joint_order) {
                const auto &joint = joints.at(joint_id);
                if ((joint.desc.body_a == first && joint.desc.body_b == second) ||
                    (joint.desc.body_a == second && joint.desc.body_b == first))
                    return true;
            }
            return false;
        };
        for (std::size_t i = 0; i < body_order.size(); ++i) {
            for (std::size_t j = i + 1; j < body_order.size(); ++j) {
                const auto first = body_order[i], second = body_order[j];
                const auto &body_a = bodies.at(first), &body_b = bodies.at(second);
                const bool same_articulation = is_same_articulation(first, second);
                const bool same_mount = body_a.desc.rest_contact_group != 0 &&
                    body_a.desc.rest_contact_group == body_b.desc.rest_contact_group;
                // A pair in one declared set is excluded exactly as declared (nksim_world_set_exclusions).
                const auto set_a = explicit_bodies.find(first), set_b = explicit_bodies.find(second);
                const bool declared = set_a != explicit_bodies.end() && set_b != explicit_bodies.end() &&
                    set_a->second == set_b->second;
                const bool real_exclude = declared
                    ? explicit_excludes.count({std::min(first, second), std::max(first, second)}) != 0
                    : (same_articulation &&
                       (is_parent_child(first, second) || geometries_overlap_at_rest(body_a, body_b))) ||
                      (same_mount && !same_articulation && geometries_overlap_at_rest(body_a, body_b));
                if (real_exclude) real_excludes.emplace(std::min(first, second), std::max(first, second));
                if (!real_exclude) continue;
                auto *exclude = mjs_addExclude(spec);
                if (!exclude) return NKSIM_ERROR_OUT_OF_MEMORY;
                mjs_setString(exclude->bodyname1, body_a.name.c_str());
                mjs_setString(exclude->bodyname2, body_b.name.c_str());
            }
        }
        for (const auto &pair : manual_excludes) {
            real_excludes.insert(pair);
            auto *exclude = mjs_addExclude(spec);
            if (!exclude) return NKSIM_ERROR_OUT_OF_MEMORY;
            mjs_setString(exclude->bodyname1, bodies.at(pair.first).name.c_str());
            mjs_setString(exclude->bodyname2, bodies.at(pair.second).name.c_str());
        }
        return NKSIM_OK;
    }

    // Whether joints connect two bodies, directly or through others.
    bool same_articulation(std::uint64_t first, std::uint64_t second) const {
        std::vector<std::uint64_t> visited{first};
        for (std::size_t index = 0; index < visited.size(); ++index) {
            const auto current = visited[index];
            for (const auto joint_id : joint_order) {
                const auto &joint = joints.at(joint_id);
                const auto next = joint.desc.body_a == current ? joint.desc.body_b :
                    joint.desc.body_b == current ? joint.desc.body_a : 0;
                if (next == second) return true;
                if (next != 0 && std::find(visited.begin(), visited.end(), next) == visited.end())
                    visited.push_back(next);
            }
        }
        return false;
    }

    // Explicit pairs, and for each part that also meets the environment, one
    // pair with every layered part of every body outside its articulation.
    nksim_result add_contact_pairs() {
        const auto ensure_named = [&](std::uint64_t body, std::size_t part, std::string &out_name) -> nksim_result {
            const auto found = rebuild_geoms.find(body);
            if (found == rebuild_geoms.end() || part >= found->second.size())
                return NKSIM_ERROR_INVALID_STATE;
            auto *geom = found->second[part];
            out_name = bodies.at(body).name + "_part_" + std::to_string(part);
            const auto *existing = mjs_getName(geom->element);
            if (!existing || existing->empty()) {
                if (mjs_setName(geom->element, out_name.c_str()) != 0)
                    return NKSIM_ERROR_BACKEND;
            }
            return NKSIM_OK;
        };
        const auto add_pair = [&](std::uint64_t body_a, std::size_t part_a, std::uint64_t body_b,
                                  std::size_t part_b, const nksim::BackendShapePart &surface) -> nksim_result {
            std::string name_a, name_b;
            if (const auto r = ensure_named(body_a, part_a, name_a); r != NKSIM_OK) return r;
            if (const auto r = ensure_named(body_b, part_b, name_b); r != NKSIM_OK) return r;
            auto *pair = mjs_addPair(spec, nullptr);
            if (!pair) return NKSIM_ERROR_OUT_OF_MEMORY;
            mjs_setString(pair->geomname1, name_a.c_str());
            mjs_setString(pair->geomname2, name_b.c_str());
            // Zero surface fields keep MuJoCo's pair defaults.
            if (surface.friction_dimensions != 0)
                pair->condim = static_cast<int>(surface.friction_dimensions);
            if (surface.friction[0] > 0.0) pair->friction[0] = pair->friction[1] = surface.friction[0];
            if (surface.friction[1] > 0.0) pair->friction[2] = surface.friction[1];
            if (surface.friction[2] > 0.0) pair->friction[3] = pair->friction[4] = surface.friction[2];
            if (surface.contact_time_constant > 0.0) pair->solref[0] = surface.contact_time_constant;
            if (surface.contact_damping_ratio > 0.0) pair->solref[1] = surface.contact_damping_ratio;
            const auto &a = bodies.at(body_a).desc.shape_parts[part_a];
            const auto &b = bodies.at(body_b).desc.shape_parts[part_b];
            pair->margin = std::max(a.margin, b.margin);
            pair->gap = std::max(a.gap, b.gap);
            return NKSIM_OK;
        };
        for (const auto &pair : contact_pairs) {
            const auto result = add_pair(pair.body_a, pair.part_a, pair.body_b, pair.part_b, pair.surface);
            if (result != NKSIM_OK) return result;
        }
        // A part that meets the environment collides, as by layers, with every
        // layered part outside its own articulation: environment objects and
        // other robots' links alike, so a humanoid's foot meets a machine bed
        // as it meets the floor. A body on no layer (a link with no shape
        // under the "none" approximation) collides with nothing, and a part
        // that collides only through pairs is not part of the environment.
        std::unordered_map<std::uint64_t, std::uint64_t> group;
        const auto find = [&](std::uint64_t body) {
            while (group.count(body) != 0 && group[body] != body) body = group[body];
            return body;
        };
        for (const auto body_id : body_order) group[body_id] = body_id;
        for (const auto joint_id : joint_order) {
            const auto &joint = joints.at(joint_id);
            group[find(joint.desc.body_a)] = find(joint.desc.body_b);
        }
        for (const auto body_id : body_order) {
            const auto &body = bodies.at(body_id).desc;
            const auto &parts = body.shape_parts;
            for (std::size_t part = 0; part < parts.size(); ++part) {
                if (parts[part].contact_filter != NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT) continue;
                for (const auto other : body_order) {
                    if (find(other) == find(body_id)) continue;
                    if (real_excludes.count({std::min(body_id, other), std::max(body_id, other)})) continue;
                    const auto &other_body = bodies.at(other).desc;
                    if ((body.collision_layer & other_body.collision_mask) == 0 &&
                        (other_body.collision_layer & body.collision_mask) == 0)
                        continue;
                    for (std::size_t other_part = 0;
                         other_part < other_body.shape_parts.size(); ++other_part) {
                        if (other_body.shape_parts[other_part].contact_filter != NKSIM_CONTACT_LAYERS)
                            continue;
                        const auto result = add_pair(body_id, part, other, other_part,
                            combined_surface(parts[part], other_body.shape_parts[other_part]));
                        if (result != NKSIM_OK) return result;
                    }
                }
            }
        }
        return NKSIM_OK;
    }

    nksim_result add_joint_actuators() {
        for (const auto joint_id : joint_order) {
            const auto &joint = joints.at(joint_id);
            if (joint.desc.type == NKSIM_JOINT_FIXED)
                continue;
            auto *actuator = mjs_addActuator(spec, nullptr);
            if (!actuator)
                return NKSIM_ERROR_OUT_OF_MEMORY;
            const auto name = joint.name + "_motor";
            if (mjs_setName(actuator->element, name.c_str()) != 0)
                return NKSIM_ERROR_BACKEND;
            actuator->trntype = mjTRN_JOINT;
            mjs_setString(actuator->target, joint.name.c_str());
            const char *error = mjs_setToMotor(actuator);
            if (error && error[0] != '\0')
                return NKSIM_ERROR_BACKEND;
            // NKSIM_JOINT_TARGET_SERVO runs as MuJoCo's own affine servo, so
            // integrators that treat velocity-dependent actuator force
            // implicitly (implicitfast) treat its damping implicitly too, as
            // for an MJCF position actuator. apply_joint_targets sets its
            // gains each step; they stay zero, and it exerts nothing, while
            // the joint is in another mode.
            auto *servo = mjs_addActuator(spec, nullptr);
            if (!servo)
                return NKSIM_ERROR_OUT_OF_MEMORY;
            const auto servo_name = joint.name + "_servo";
            if (mjs_setName(servo->element, servo_name.c_str()) != 0)
                return NKSIM_ERROR_BACKEND;
            servo->trntype = mjTRN_JOINT;
            mjs_setString(servo->target, joint.name.c_str());
            servo->gaintype = mjGAIN_FIXED;
            servo->biastype = mjBIAS_AFFINE;
            servo->ctrllimited = mjLIMITED_FALSE;
            // Its limit is the joint's actuator force range, as for an MJCF
            // actuatorfrcrange: MuJoCo keeps a joint-clamped actuator in the
            // implicit velocity derivative, but drops one clamped by its own
            // forcerange.
            servo->forcelimited = mjLIMITED_FALSE;
            // A bias force (a counterbalance) is an actuator of its own with only a constant bias, so it acts in
            // every mode and survives a model rebuild; nothing writes its control.
            if (joint.desc.bias_force != 0.0) {
                auto *bias = mjs_addActuator(spec, nullptr);
                if (!bias)
                    return NKSIM_ERROR_OUT_OF_MEMORY;
                const auto bias_name = joint.name + "_bias";
                if (mjs_setName(bias->element, bias_name.c_str()) != 0)
                    return NKSIM_ERROR_BACKEND;
                bias->trntype = mjTRN_JOINT;
                mjs_setString(bias->target, joint.name.c_str());
                bias->gaintype = mjGAIN_FIXED;
                bias->gainprm[0] = 0.0;
                bias->biastype = mjBIAS_AFFINE;
                bias->biasprm[0] = joint.desc.bias_force;
                bias->biasprm[1] = 0.0;
                bias->biasprm[2] = 0.0;
                bias->ctrllimited = mjLIMITED_FALSE;
                bias->forcelimited = mjLIMITED_FALSE;
            }
        }
        return NKSIM_OK;
    }

    // A helix is the hinge that is its coordinate plus a slide along the same axis, held to lead / 2 pi per radian.
    // With a stiffness and damping ratio the relation is a spring: a fixed tendon of the advance less the lead's,
    // carrying MuJoCo's passive spring and damper (see `rebuild_coupling_responses` for why not a soft equality).
    // Without one it is an ideal joint equality.
    nksim_result add_helix(mjsBody &body, const JointRecord &record, std::uint64_t joint_id, const mjsJoint &hinge) {
        auto *slide = mjs_addJoint(&body, nullptr);
        if (!slide) return NKSIM_ERROR_OUT_OF_MEMORY;
        const auto slide_name = record.name + "_advance";
        if (mjs_setName(slide->element, slide_name.c_str()) != 0) return NKSIM_ERROR_BACKEND;
        slide->type = mjJNT_SLIDE;
        std::copy(hinge.pos, hinge.pos + 3, slide->pos);
        std::copy(hinge.axis, hinge.axis + 3, slide->axis);
        slide->limited = mjLIMITED_FALSE;
        slide->armature = record.desc.lead_armature;
        const double per_radian = record.desc.lead / kTwoPi;
        if (record.desc.lead_stiffness > 0.0 && record.desc.lead_damping_ratio > 0.0) {
            auto *tendon = mjs_addTendon(spec, nullptr);
            if (!tendon) return NKSIM_ERROR_OUT_OF_MEMORY;
            const auto tendon_name = "nksim_helix_" + std::to_string(joint_id);
            if (mjs_setName(tendon->element, tendon_name.c_str()) != 0) return NKSIM_ERROR_BACKEND;
            if (!mjs_wrapJoint(tendon, slide_name.c_str(), 1.0) ||
                !mjs_wrapJoint(tendon, record.name.c_str(), -per_radian))
                return NKSIM_ERROR_BACKEND;
            return NKSIM_OK;
        }
        auto *equality = mjs_addEquality(spec, nullptr);
        if (!equality) return NKSIM_ERROR_OUT_OF_MEMORY;
        const auto equality_name = "nksim_helix_" + std::to_string(joint_id);
        mjs_setName(equality->element, equality_name.c_str());
        equality->type = mjEQ_JOINT;
        equality->objtype = mjOBJ_JOINT;
        mjs_setString(equality->name1, slide_name.c_str());
        mjs_setString(equality->name2, record.name.c_str());
        equality->data[0] = 0.0;
        equality->data[1] = per_radian;
        return NKSIM_OK;
    }

    nksim_result add_body(std::uint64_t id, mjsBody *parent,
                          std::unordered_set<std::uint64_t> &added) {
        const auto found = bodies.find(id);
        if (found == bodies.end() || !parent)
            return NKSIM_ERROR_INVALID_STATE;
        if (!added.insert(id).second)
            return NKSIM_ERROR_INVALID_STATE;

        auto *body = mjs_addBody(parent, nullptr);
        if (!body)
            return NKSIM_ERROR_OUT_OF_MEMORY;
        if (mjs_setName(body->element, found->second.name.c_str()) != 0)
            return NKSIM_ERROR_BACKEND;
        rebuild_bodies[id] = body;

        const auto *incoming = parent_joint(id);
        const auto *parent_record = incoming ? &bodies.at(incoming->desc.body_a) : nullptr;
        if (incoming && parent_record &&
            !joint_frame_matches_rest_pose(incoming->desc, parent_record->desc, found->second.desc))
            return NKSIM_ERROR_INVALID_STATE;
        // Rebuild articulations from rest transforms. Using the live pose here
        // and then restoring qpos applies joint displacement twice.
        const auto world_position = incoming ? found->second.desc.position : found->second.state.position;
        const auto world_rotation = normalize(incoming ? found->second.desc.rotation : found->second.state.rotation);
        Vec3 local_position = world_position;
        Quat local_rotation = world_rotation;
        if (parent_record) {
            const auto parent_rotation = normalize(parent_record->desc.rotation);
            const auto inverse_parent = conjugate(parent_rotation);
            local_position = rotate(inverse_parent,
                                    subtract(world_position, parent_record->desc.position));
            local_rotation = normalize(multiply(inverse_parent, world_rotation));
        }
        write_pose(local_position, local_rotation, *body);

        // Release restores the physical inertial frame after a held rebuild.
        // MuJoCo's simple-body optimization cannot change that frame at runtime.
        if (found->second.free_inertia_saved &&
            (found->second.free_center != Vec3{} ||
             found->second.free_rotation != std::array<double, 4>{1, 0, 0, 0}))
            body->simple = 0;
        const auto body_result = configure_body(*body, id, found->second.desc, incoming,
                                                free_kinematic_root(id));
        if (body_result != NKSIM_OK)
            return body_result;

        for (const auto child_id : body_order) {
            const auto *joint = parent_joint(child_id);
            if (!joint || joint->desc.body_a != id)
                continue;
            const auto result = add_body(child_id, body, added);
            if (result != NKSIM_OK)
                return result;
        }
        return NKSIM_OK;
    }

    nksim_result configure_body(mjsBody &body,
                                       std::uint64_t body_id,
                                       const nksim::BackendBodyDesc &desc,
                                       const JointRecord *incoming,
                                       bool kinematic_root) {
        // A KINEMATIC root (e.g. a walking actor's capsule, or a robot's own
        // base link) is externally scripted from its owning World's scene
        // node or an nksim_body_drive() every outer step
        // (World::refresh_kinematic_bodies) — it must never be pushed by
        // contact forces, and it must still make its motion visible to
        // MuJoCo's contact solver so friction/velocity transfer with a
        // DYNAMIC body works.
        //
        // A plain MuJoCo "mocap" body (mjsBody.mocap = true) does not do
        // this: a mocap body has zero degrees of freedom, and MuJoCo
        // explicitly special-cases dof-less bodies twice in the vendored
        // source. mj_objectVelocity/mj_objectAcceleration
        // (engine_core_util.c: "dof-less body (static or mocap): quick
        // return") always report zero velocity for one, and
        // filterBodyPair() in engine_collision_driver.c skips collision
        // detection outright "if (dofnum1 == 0 && dofnum2 == 0)" ("both
        // dof-less: no forces can act, skip") — i.e. even the contacts that
        // *are* generated against a mocap body (it can carry colliding
        // geoms; only the KINEMATIC-vs-STATIC/KINEMATIC-vs-KINEMATIC case is
        // skipped, since a DYNAMIC body always has dof) are resolved with
        // zero relative velocity on the mocap side — exactly the bug this
        // fix targets, not a solution to it.
        //
        // So a KINEMATIC root that carries no other bodies instead gets a
        // genuine free joint, exactly like a DYNAMIC body, giving it real degrees of freedom that
        // participate normally in MuJoCo's contact Jacobian and cvel.
        // step() below re-places its qpos/qvel onto the exact prescribed
        // trajectory before every physics substep, not just once per outer
        // step (re-pinning only once per OUTER step would leave the body
        // sitting still through every substep in between — the same
        // teleport problem, one level down — and would let a substep's
        // contact force give it spurious velocity).
        // Re-placing before every substep means the solver
        // always sees the correct instantaneous relative velocity for
        // friction, while any reaction it computes back onto this body is
        // discarded before it can move the body or accumulate.
        //
        // The mass/inertia below are nominal: World zeroes desc.mass for
        // anything but a DYNAMIC body, and this body's own dynamics never
        // actually run (step() pins it every substep), so the values only
        // set how much of a contact impulse a DYNAMIC body picks up on
        // impact. kKinematicBodyMass is chosen well above any plausible
        // dynamic payload so that impulse approximates what an immovable
        // obstacle of the same velocity would give.
        // Gravity compensation keeps its own weight from pulling it off its
        // path within a substep, under whatever rests on it.
        if (kinematic_root)
            body.gravcomp = 1.0;
        if (desc.motion_type == NKSIM_MOTION_DYNAMIC || kinematic_root) {
            body.mass = desc.motion_type == NKSIM_MOTION_DYNAMIC ? desc.mass : kKinematicBodyMass;
            if (body.mass > 0.0) {
                body.explicitinertial = 1;
                if (desc.motion_type == NKSIM_MOTION_DYNAMIC && desc.has_inertial_properties) {
                    std::copy(desc.center_of_mass.begin(), desc.center_of_mass.end(), body.ipos);
                    const auto &m = desc.inertia_tensor;
                    body.fullinertia[0] = m[0];
                    body.fullinertia[1] = m[4];
                    body.fullinertia[2] = m[8];
                    body.fullinertia[3] = m[1];
                    body.fullinertia[4] = m[2];
                    body.fullinertia[5] = m[5];
                } else {
                    // Centre of mass at the body origin. Left undefined, MuJoCo
                    // copies the body's parent-relative position into ipos and
                    // displaces the centre of mass by that offset.
                    std::fill(body.ipos, body.ipos + 3, 0.0);
                    body.inertia[0] = body.inertia[1] = body.inertia[2] = 1.0;
                }
            }
        }

        if (!incoming) {
            if (desc.motion_type == NKSIM_MOTION_DYNAMIC || kinematic_root) {
                auto *free_joint = mjs_addFreeJoint(&body);
                if (!free_joint)
                    return NKSIM_ERROR_OUT_OF_MEMORY;
            }
        } else if (incoming->desc.type != NKSIM_JOINT_FIXED) {
            auto *joint = mjs_addJoint(&body, nullptr);
            if (!joint)
                return NKSIM_ERROR_OUT_OF_MEMORY;
            if (mjs_setName(joint->element, incoming->name.c_str()) != 0)
                return NKSIM_ERROR_BACKEND;
            joint->type = incoming->desc.type == NKSIM_JOINT_PRISMATIC
                ? mjJNT_SLIDE : mjJNT_HINGE;
            // Place the joint at the joint frame in body-local (child)
            // coordinates: anchor_b/rotation_b, per F1. axis_a is the
            // joint-frame axis rotated into body_a's frame by rotation_a;
            // undoing rotation_a recovers the raw joint-frame axis, then
            // rotation_b re-expresses it in body_b's (this body's) frame —
            // this needs only per-joint local data, not the bodies' world
            // rest rotations.
            std::copy(incoming->desc.anchor_b.begin(), incoming->desc.anchor_b.end(), joint->pos);
            const auto axis_joint_frame = rotate(conjugate(normalize(incoming->desc.rotation_a)),
                                                 normalize(incoming->desc.axis_a));
            const auto axis_local = normalize(rotate(normalize(incoming->desc.rotation_b), axis_joint_frame));
            std::copy(axis_local.begin(), axis_local.end(), joint->axis);
            if (incoming->desc.lower_limit < incoming->desc.upper_limit) {
                joint->limited = mjLIMITED_TRUE;
                joint->range[0] = incoming->desc.lower_limit;
                joint->range[1] = incoming->desc.upper_limit;
            } else {
                joint->limited = mjLIMITED_FALSE;
            }
            joint->armature = incoming->desc.armature;
            joint->damping[0] = incoming->desc.damping;
            joint->frictionloss = incoming->desc.friction_loss;
            if (incoming->desc.limit_time_constant > 0.0)
                joint->solref_limit[0] = incoming->desc.limit_time_constant;
            if (incoming->desc.limit_damping_ratio > 0.0)
                joint->solref_limit[1] = incoming->desc.limit_damping_ratio;
            const auto &impedance = incoming->desc.limit_impedance;
            if (std::any_of(impedance.begin(), impedance.end(), [](double v) { return v != 0.0; }))
                std::copy(impedance.begin(), impedance.end(), joint->solimp_limit);
            if (incoming->desc.type == NKSIM_JOINT_HELICAL) {
                const auto result = add_helix(body, *incoming, parent_joint_id(incoming->desc.body_b), *joint);
                if (result != NKSIM_OK) return result;
            }
        }

        if (desc.shape_parts.empty())
            return NKSIM_OK;
        auto &body_geoms = rebuild_geoms[body_id];
        body_geoms.reserve(desc.shape_parts.size());
        for (std::size_t index = 0; index < desc.shape_parts.size(); ++index) {
            const auto &part = desc.shape_parts[index];
            auto *geom = mjs_addGeom(&body, nullptr);
            if (!geom) return NKSIM_ERROR_OUT_OF_MEMORY;
            body_geoms.push_back(geom);
            // Defer mjs_setName to geoms referenced by explicit contact pairs:
            // MuJoCo's mjs_setName runs an O(ngeom log ngeom) duplicate check per call.
            std::optional<ConvexBox> box;
            if (part.type == NKSIM_SHAPE_CONVEX) {
                box = exact_convex_box(part.vertices);
                if (!box && part.vertices.size() >= 12 && part.vertices.size() % 3 == 0) {
                    // A valid double-precision thin or skewed hull can collapse
                    // or lose positive inertia eigenvalues after float32 mesh
                    // quantization in MuJoCo/Qhull. Enclose such hulls as a box.
                    const std::size_t nvert = part.vertices.size() / 3;
                    std::array<double, 3> lo{part.vertices[0], part.vertices[1], part.vertices[2]};
                    std::array<double, 3> hi = lo;
                    bool finite = true;
                    for (std::size_t i = 0; i < part.vertices.size(); ++i) {
                        const double v = part.vertices[i];
                        if (!std::isfinite(v)) { finite = false; break; }
                        lo[i % 3] = std::min(lo[i % 3], v);
                        hi[i % 3] = std::max(hi[i % 3], v);
                    }
                    bool degenerate = false;
                    if (finite) {
                        if (hi[0] - lo[0] < 1e-5 || hi[1] - lo[1] < 1e-5 || hi[2] - lo[2] < 1e-5) {
                            degenerate = true;
                        } else {
                            auto fv = [&](std::size_t idx) -> Vec3 {
                                return Vec3{
                                    static_cast<double>(static_cast<float>(part.vertices[3 * idx])),
                                    static_cast<double>(static_cast<float>(part.vertices[3 * idx + 1])),
                                    static_cast<double>(static_cast<float>(part.vertices[3 * idx + 2]))
                                };
                            };
                            const Vec3 p0 = fv(0);
                            std::size_t i1 = 0;
                            double d1_sq = -1.0;
                            for (std::size_t i = 1; i < nvert; ++i) {
                                const Vec3 d = subtract(fv(i), p0);
                                const double s = dot(d, d);
                                if (s > d1_sq) { d1_sq = s; i1 = i; }
                            }
                            const double d1 = std::sqrt(std::max(0.0, d1_sq));
                            const Vec3 e1 = subtract(fv(i1), p0);
                            Vec3 best_cross{0.0, 0.0, 0.0};
                            double area2_sq = -1.0;
                            for (std::size_t i = 1; i < nvert; ++i) {
                                const Vec3 c = cross(e1, subtract(fv(i), p0));
                                const double s = dot(c, c);
                                if (s > area2_sq) { area2_sq = s; best_cross = c; }
                            }
                            const double area2 = std::sqrt(std::max(0.0, area2_sq));
                            double h3 = 0.0;
                            if (d1 > 1e-6 && area2 > 1e-12) {
                                const Vec3 n = {best_cross[0] / area2, best_cross[1] / area2, best_cross[2] / area2};
                                for (std::size_t i = 1; i < nvert; ++i) {
                                    h3 = std::max(h3, std::abs(dot(subtract(fv(i), p0), n)));
                                }
                            }
                            const double tet_vol = area2 * h3 / 6.0;
                            if (h3 < 5e-5 || tet_vol < 1e-12) degenerate = true;
                        }
                    }
                    if (finite && degenerate) {
                        ConvexBox fallback{};
                        for (int axis = 0; axis < 3; ++axis) {
                            fallback.center[axis] = (lo[axis] + hi[axis]) * 0.5;
                            fallback.half[axis] = std::max((hi[axis] - lo[axis]) * 0.5, 5e-6);
                        }
                        box = fallback;
                    }
                }
            }
            switch (part.type) {
            case NKSIM_SHAPE_BOX:
                geom->type = mjGEOM_BOX;
                break;
            case NKSIM_SHAPE_SPHERE:
                geom->type = mjGEOM_SPHERE;
                break;
            case NKSIM_SHAPE_CAPSULE:
                geom->type = mjGEOM_CAPSULE;
                break;
            case NKSIM_SHAPE_CYLINDER:
                geom->type = mjGEOM_CYLINDER;
                break;
            case NKSIM_SHAPE_PLANE:
                geom->type = mjGEOM_PLANE;
                break;
            case NKSIM_SHAPE_CONVEX: {
                if (part.vertices.size() < 12 || part.vertices.size() > 192 ||
                    part.vertices.size() % 3 != 0)
                    return NKSIM_ERROR_INVALID_ARGUMENT;
                if (box) {
                    geom->type = mjGEOM_BOX;
                    break;
                }
                auto *mesh = mjs_addMesh(spec, nullptr);
                if (!mesh) return NKSIM_ERROR_OUT_OF_MEMORY;
                const auto name = *mjs_getName(body.element) + "_collision_" + std::to_string(index);
                if (mjs_setName(mesh->element, name.c_str()) != 0)
                    return NKSIM_ERROR_BACKEND;
                mjs_setFloat(mesh->uservert, part.vertices.data(),
                             static_cast<int>(part.vertices.size()));
                mesh->maxhullvert = 64;
                geom->type = mjGEOM_MESH;
                mjs_setString(geom->meshname, name.c_str());
                break;
            }
            default:
                return NKSIM_ERROR_UNSUPPORTED;
            }
            if (part.type == NKSIM_SHAPE_PLANE) {
                const Vec3 normal = normalize(Vec3{part.parameters[0],
                                                   part.parameters[1],
                                                   part.parameters[2]});
                geom->pos[0] = normal[0] * part.parameters[3];
                geom->pos[1] = normal[1] * part.parameters[3];
                geom->pos[2] = normal[2] * part.parameters[3];
                const auto rotation = rotation_from_z(normal);
                geom->quat[0] = rotation[3];
                geom->quat[1] = rotation[0];
                geom->quat[2] = rotation[1];
                geom->quat[3] = rotation[2];
                // A zero x/y size is MuJoCo's infinite-plane convention.
                geom->size[0] = 0.0;
                geom->size[1] = 0.0;
                geom->size[2] = 1.0;
            } else {
                std::copy(part.position.begin(), part.position.end(), geom->pos);
                geom->quat[0] = part.rotation[3];
                geom->quat[1] = part.rotation[0];
                geom->quat[2] = part.rotation[1];
                geom->quat[3] = part.rotation[2];
                if (part.type != NKSIM_SHAPE_CONVEX) {
                    geom->size[0] = part.parameters[0];
                    // MuJoCo sizes capsules and cylinders by half-length.
                    geom->size[1] = part.type == NKSIM_SHAPE_CAPSULE ||
                            part.type == NKSIM_SHAPE_CYLINDER
                        ? part.parameters[1] * 0.5 : part.parameters[1];
                    geom->size[2] = part.parameters[2];
                }
            }
            if (box) {
                const auto center = rotate(normalize(part.rotation), box->center);
                for (int axis = 0; axis < 3; ++axis) {
                    geom->pos[axis] += center[axis];
                    geom->size[axis] = box->half[axis];
                }
            }
            // This pinned MuJoCo adds geom margin and gap for detection, then
            // creates a force constraint only below geom margin.
            geom->margin = part.margin;
            geom->gap = part.gap;
            // Zero surface fields keep MuJoCo's defaults.
            if (part.friction_dimensions != 0)
                geom->condim = static_cast<int>(part.friction_dimensions);
            for (int axis = 0; axis < 3; ++axis)
                if (part.friction[axis] > 0.0) geom->friction[axis] = part.friction[axis];
            if (part.contact_time_constant > 0.0) geom->solref[0] = part.contact_time_constant;
            if (part.contact_damping_ratio > 0.0) geom->solref[1] = part.contact_damping_ratio;
            // A part that collides through pairs stays out of layer collision.
            const bool layered = part.contact_filter == NKSIM_CONTACT_LAYERS;
            geom->contype = layered ? static_cast<int>(desc.collision_layer) : 0;
            geom->conaffinity = layered ? static_cast<int>(desc.collision_mask) : 0;
        }
        return NKSIM_OK;
    }

    void restore_model_state() {
        for (const auto body_id : body_order) {
            const auto found = bodies.find(body_id);
            const auto model_id = model_body_id(body_id);
            if (found == bodies.end() || model_id < 0)
                continue;
            const auto joint_id = model->body_jntadr[model_id];
            if (joint_id >= 0 && model->jnt_type[joint_id] == mjJNT_FREE)
                set_free_body_state(model_id, found->second.state);
        }
        for (const auto joint_id : joint_order) {
            const auto found = joints.find(joint_id);
            if (found == joints.end())
                continue;
            const auto model_id = model_joint_id(found->second);
            if (model_id < 0 || (model->jnt_type[model_id] != mjJNT_HINGE &&
                                 model->jnt_type[model_id] != mjJNT_SLIDE))
                continue;
            data->qpos[model->jnt_qposadr[model_id]] = found->second.state.position;
            data->qvel[model->jnt_dofadr[model_id]] = found->second.state.velocity;
            if (const auto advance = model_advance_id(found->second); advance >= 0) {
                data->qpos[model->jnt_qposadr[advance]] = found->second.advance;
                data->qvel[model->jnt_dofadr[advance]] = found->second.advance_velocity;
            }
        }
    }

    /** Records each helix's live advance before the model is rebuilt. */
    void capture_advances() {
        if (!model || !data) return;
        for (auto &[id, joint] : joints) {
            const auto advance = model_advance_id(joint);
            if (advance < 0) continue;
            joint.advance = data->qpos[model->jnt_qposadr[advance]];
            joint.advance_velocity = data->qvel[model->jnt_dofadr[advance]];
        }
    }

    /** Brings derived quantities (positions, contacts, bias forces) up to date with queued state writes. */
    void refresh_derived() {
        if (!derived_stale || !model || !data) return;
        forward_with_contact_bias();
        derived_stale = false;
    }

    void set_free_body_state(int body_id, const nksim::BackendBodyState &state) {
        const auto joint_id = model->body_jntadr[body_id];
        const auto qpos = model->jnt_qposadr[joint_id];
        const auto qvel = model->jnt_dofadr[joint_id];
        data->qpos[qpos + 0] = state.position[0];
        data->qpos[qpos + 1] = state.position[1];
        data->qpos[qpos + 2] = state.position[2];
        const auto rotation = normalize(state.rotation);
        data->qpos[qpos + 3] = rotation[3];
        data->qpos[qpos + 4] = rotation[0];
        data->qpos[qpos + 5] = rotation[1];
        data->qpos[qpos + 6] = rotation[2];
        std::copy(state.linear_velocity.begin(), state.linear_velocity.end(), data->qvel + qvel);
        const auto local_angular = rotate(conjugate(rotation), state.angular_velocity);
        std::copy(local_angular.begin(), local_angular.end(), data->qvel + qvel + 3);
    }

    // Full computed-torque control: tau = M * qacc_desired + qfrc_bias,
    // via mj_mulM (M applied as an operator over the WHOLE system, never
    // materialized densely) rather than a single diagonal entry. This
    // replaces two bugs at once: (1) data->M is a sparse, per-dof-ROW
    // format where dof_Madr[dof] addresses the *start* of that dof's row
    // (ancestor dofs first, own diagonal last — see mj_mulM's own row-length
    // computation via dof_Madr[j+1]-dof_Madr[j] in engine_derivative.c), not
    // the diagonal itself, so a naive M[dof_Madr[dof]] read is only
    // coincidentally correct for a dof with no ancestor dofs; (2) even with
    // the right diagonal, a single-DOF PD gain has no cross-joint
    // compensation, which showed up as steady-state coupling error on the
    // cross-backend acceptance test (M8.5). Building one desired-acceleration
    // vector over every actuated dof and multiplying by the full mass matrix
    // captures cross-joint coupling for free — mj_mulM(qacc_des) naturally
    // distributes each dof's desired acceleration through the whole
    // articulated system's inertia, not just its own row.
    bool ideal_source(const JointRecord &joint) const {
        const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
        return ideal && (joint.target_mode == NKSIM_JOINT_TARGET_POSITION ||
            joint.target_mode == NKSIM_JOINT_TARGET_SERVO) && limit >= 0.0;
    }

    void update_ideal_sources() {
        for (const auto &[id, equality] : ideal_sources) {
            const auto &joint = joints.at(id);
            data->eq_active[equality] = ideal_source(joint);
            model->eq_data[equality * mjNEQDATA] = servo_reference(joint).position;
            model->eq_solref[equality * mjNREF] = 2.0 * model->opt.timestep;
            model->eq_solref[equality * mjNREF + 1] = 1.0;
        }
    }

    void apply_joint_targets() {
        update_ideal_sources();
        // Only a driven joint reads the mass matrix and bias forces, so a world of kinematic bodies and no driven
        // joints never pays for a forward pass here.
        for (const auto joint_id : joint_order)
            if (joints.at(joint_id).target_mode != 0) {
                refresh_derived();
                break;
            }
        if (model->nu > 0)
            std::fill(data->ctrl, data->ctrl + model->nu, 0.0);
        const auto nv = static_cast<std::size_t>(model->nv);
        if (nv == 0)
            return;
        qacc_desired.assign(nv, 0.0);
        commanded.assign(nv, false);
        bias_forces.assign(nv, 0.0);
        m_qacc.assign(nv, 0.0);
        contact_load.assign(nv, 0.0);
        for (const auto joint_id : joint_order) {
            const auto &joint = joints.at(joint_id);
            if (joint.desc.bias_force == 0.0) continue;
            const auto model_id = model_joint_id(joint);
            if (model_id < 0) continue;
            const auto type = model->jnt_type[model_id];
            if (type == mjJNT_HINGE || type == mjJNT_SLIDE)
                bias_forces[static_cast<std::size_t>(model->jnt_dofadr[model_id])] = joint.desc.bias_force;
        }
        const bool has_speed_source = std::any_of(joint_order.begin(), joint_order.end(),
            [&](auto id) { return joints.at(id).target_mode == NKSIM_JOINT_TARGET_FLOW; });
        if (has_speed_source && data->nefc > 0) {
            // A flow source raises pressure to meet contact load, up to its force ceiling.
            // Joint limits, brakes and transmission equalities remain uncompensated.
            std::vector<mjtNum> contact_forces(data->nefc, 0.0);
            for (int row = 0; row < data->nefc; ++row) {
                const auto type = data->efc_type[row];
                if (type == mjCNSTR_CONTACT_FRICTIONLESS || type == mjCNSTR_CONTACT_PYRAMIDAL ||
                    type == mjCNSTR_CONTACT_ELLIPTIC)
                    contact_forces[row] = data->efc_force[row];
            }
            mj_mulJacTVec(model, data, contact_load.data(), contact_forces.data());
        }

        // Effort-mode joints need no mass matrix at all; apply directly.
        // Position/velocity-mode joints contribute a desired acceleration
        // that mj_mulM below turns into torque through the full inertia.
        for (const auto joint_id : joint_order) {
            auto &joint = joints.at(joint_id);
            if (ideal_source(joint)) continue;
            if (joint.target_mode != NKSIM_JOINT_TARGET_POSITION &&
                joint.target_mode != NKSIM_JOINT_TARGET_VELOCITY &&
                joint.target_mode != NKSIM_JOINT_TARGET_FLOW)
                continue;
            const auto model_id = model_joint_id(joint);
            if (model_id < 0)
                continue;
            const auto type = model->jnt_type[model_id];
            if (type != mjJNT_HINGE && type != mjJNT_SLIDE)
                continue;

            const auto dof = static_cast<std::size_t>(model->jnt_dofadr[model_id]);
            const auto q = data->qpos[model->jnt_qposadr[model_id]];
            const auto qdot = data->qvel[dof];
            commanded[dof] = true;

            switch (joint.target_mode) {
            case NKSIM_JOINT_TARGET_POSITION: {
                constexpr double omega_n = 2.0 * 3.14159265358979323846 * 10.0;
                constexpr double zeta = 1.0;
                // A streamed target is one analytic position/velocity/acceleration
                // sample, just as for a physical hold. Keep the ten-Hz error law;
                // do not create a second, delayed reference by discarding its derivatives.
                const auto reference = joint.reference_duration > 0.0 ? servo_reference(joint)
                    : ServoReference{joint.target, 0.0, 0.0};
                qacc_desired[dof] = reference.acceleration + omega_n * omega_n * (reference.position - q)
                    + 2.0 * zeta * omega_n * (reference.velocity - qdot);
                break;
            }
            case NKSIM_JOINT_TARGET_VELOCITY: {
                qacc_desired[dof] = velocity_response_rate * (joint.target - qdot);
                break;
            }
            case NKSIM_JOINT_TARGET_FLOW: {
                // Closing the fluid path requests no displacement this substep;
                // the common force ceiling still bounds the stopping effort.
                qacc_desired[dof] = joint.target == 0.0 ? -qdot / model->opt.timestep
                    : velocity_response_rate * (joint.target - qdot);
                break;
            }
            }
        }
        generic_coupled_accelerations(qacc_desired);
        servo_inertia_feedforward(bias_forces);
        // A sliding or turning joint no computed-torque target or physical servo drives (an effort-driven
        // or free joint) enters the inverse dynamics with the acceleration the last solve gave it, so a
        // held joint carries what its parent is doing: a drawbar held in a spindle on an accelerating Z.
        // Servo-mapped joints already contribute their planned reference via servo_inertia_feedforward.
        for (int jnt = 0; jnt < model->njnt; ++jnt) {
            if (model->jnt_type[jnt] != mjJNT_HINGE && model->jnt_type[jnt] != mjJNT_SLIDE) continue;
            const auto dof = static_cast<std::size_t>(model->jnt_dofadr[jnt]);
            if (!commanded[dof] && !generic_mapped[dof] && !servo_mapped[dof]) qacc_desired[dof] = data->qacc[dof];
        }
        mj_mulM(model, data, m_qacc.data(), qacc_desired.data());
        std::fill(generic_effort.begin(), generic_effort.end(), 0.0);
        if (generic_coordinates) {
            generic_coordinates->efforts(m_qacc, generic_limits, generic_effort);
        }

        for (const auto joint_id : joint_order) {
            auto &joint = joints.at(joint_id);
            // A plain joint-space PD with feedforward, the law a motor driver
            // runs: force = kp (target - q) + kd (velocity - qdot) + ff, as
            // gain kp on ctrl = target with an affine bias [kd v + ff, -kp, -kd].
            // Outside servo mode every term is zero, so it exerts nothing.
            const auto servo = joint.model_servo;
            if (servo >= 0) {
                const auto limit = joint.target_max_force != 0.0
                    ? joint.target_max_force : joint.desc.max_force;
                const bool servoing = !ideal && joint.target_mode == NKSIM_JOINT_TARGET_SERVO && limit >= 0.0;
                auto *servo_gain = model->actuator_gainprm + mjNGAIN * servo;
                auto *servo_bias = model->actuator_biasprm + mjNBIAS * servo;
                // The discrete integrator holds the joint to its reference at the end of the step; the one at the start
                // would leave a moving joint a step's travel behind.
                const auto reference = servo_reference(joint, discrete() ? model->opt.timestep : 0.0);
                const int native_joint = model_joint_id(joint);
                const double inertia_effort = native_joint >= 0
                    ? servo_effort[model->jnt_dofadr[native_joint]] : 0.0;
                servo_gain[0] = servoing ? joint.target_stiffness : 0.0;
                servo_bias[0] = servoing
                    ? joint.target_damping * reference.velocity + joint.target_feedforward
                        + inertia_effort : 0.0;
                servo_bias[1] = servoing ? -joint.target_stiffness : 0.0;
                servo_bias[2] = servoing ? -joint.target_damping : 0.0;
                data->ctrl[servo] = servoing ? reference.position : 0.0;
                // Every mode clamps to this same bound, so a joint-level clamp
                // changes nothing for the motor's already-clamped torque.
                const auto joint_model = model_joint_id(joint);
                // MuJoCo's implicit derivative recognises actuator force saturation. A
                // joint-only clamp leaves the full damping derivative active after saturation.
                model->actuator_forcelimited[servo] = limit > 0.0 ? 1 : 0;
                model->actuator_forcerange[2 * servo] = limit > 0.0 ? -limit : 0.0;
                model->actuator_forcerange[2 * servo + 1] = limit > 0.0 ? limit : 0.0;
                if (joint_model >= 0) {
                    // The clamp bounds the joint's summed actuator force; a bias force is on top of the motor's share.
                    const double offset = joint.desc.bias_force;
                    model->jnt_actfrclimited[joint_model] = limit > 0.0 ? 1 : 0;
                    model->jnt_actfrcrange[2 * joint_model] = limit > 0.0 ? offset - limit : 0.0;
                    model->jnt_actfrcrange[2 * joint_model + 1] = limit > 0.0 ? offset + limit : 0.0;
                }
            }
            if (joint.target_mode == 0)
                continue;
            const auto model_id = model_joint_id(joint);
            if (model_id < 0)
                continue;
            const auto type = model->jnt_type[model_id];
            if (type != mjJNT_HINGE && type != mjJNT_SLIDE)
                continue;
            const auto actuator = joint.model_motor;
            if (actuator < 0)
                continue;

            const auto dof = static_cast<std::size_t>(model->jnt_dofadr[model_id]);
            // The motor supplies what gravity and the velocity terms need less what the joint's bias force already gives.
            const auto bias = data->qfrc_bias[dof] - joint.desc.bias_force;

            double torque = 0.0;
            switch (joint.target_mode) {
            case NKSIM_JOINT_TARGET_POSITION:
            case NKSIM_JOINT_TARGET_VELOCITY:
                torque = ideal_source(joint) ? 0.0
                    : (generic_actuated[dof] ? generic_effort[dof] + bias_effort[dof] : m_qacc[dof] + bias) + servo_effort[dof];
                break;
            case NKSIM_JOINT_TARGET_FLOW:
                torque = m_qacc[dof] + bias - contact_load[dof];
                break;
            case NKSIM_JOINT_TARGET_SERVO:
                break; // The servo actuator below applies it.
            case NKSIM_JOINT_TARGET_EFFORT:
            default:
                torque = joint.target;
                break;
            }

            const auto max_force = joint.target_max_force != 0.0
                ? joint.target_max_force : joint.desc.max_force;
            if (max_force < 0.0) torque = 0.0;
            else if (max_force > 0.0) {
                if (torque > max_force) torque = max_force;
                if (torque < -max_force) torque = -max_force;
            }
            data->ctrl[actuator] = torque;
        }
    }

    int model_body_id(std::uint64_t id) const noexcept {
        const auto found = bodies.find(id);
        if (found == bodies.end() || !model)
            return -1;
        return found->second.model_id;
    }

    int model_joint_id(const JointRecord &joint) const noexcept {
        return model ? joint.model_id : -1;
    }

    /** A helical joint's advance: a slide on the same body, beside the hinge that is its coordinate. */
    int model_advance_id(const JointRecord &joint) const noexcept {
        return model ? joint.model_advance : -1;
    }

    /** Resolves every record's names in the model just compiled. Stepping reads these thousands of times a second. */
    void resolve_model_ids() {
        for (auto &[id, body] : bodies)
            body.model_id = mj_name2id(model, mjOBJ_BODY, body.name.c_str());
        for (auto &[id, joint] : joints) {
            joint.model_id = mj_name2id(model, mjOBJ_JOINT, joint.name.c_str());
            joint.model_advance = joint.desc.type == NKSIM_JOINT_HELICAL
                ? mj_name2id(model, mjOBJ_JOINT, (joint.name + "_advance").c_str()) : -1;
            joint.model_servo = mj_name2id(model, mjOBJ_ACTUATOR, (joint.name + "_servo").c_str());
            joint.model_motor = mj_name2id(model, mjOBJ_ACTUATOR, (joint.name + "_motor").c_str());
        }
    }

    mjSpec *spec = nullptr;
    mjModel *model = nullptr;
    mjData *data = nullptr;
    std::unordered_map<std::uint64_t, BodyRecord> bodies;
    std::map<int, std::uint64_t> body_ids;
    std::unordered_map<int, std::pair<std::uint64_t, std::int32_t>> geom_owner;
    struct ProximityCandidate { int first; int second; double detection; };
    std::vector<ProximityCandidate> proximity_candidates;
    std::set<std::pair<std::uint64_t, std::uint64_t>> real_excludes;
    std::set<std::pair<std::uint64_t, std::uint64_t>> manual_excludes;
    std::vector<std::uint64_t> body_order;
    std::unordered_map<std::uint64_t, JointRecord> joints;
    std::vector<std::uint64_t> joint_order;
    /** True when the couplings, read as terms of their followers, depend on themselves. */
    bool couplings_cyclic() const {
        std::vector<std::uint64_t> pending;
        for (const auto &coupling : couplings)
            if (std::find(pending.begin(), pending.end(), coupling.follower) == pending.end())
                pending.push_back(coupling.follower);
        while (!pending.empty()) {
            bool progress = false;
            for (auto at = pending.begin(); at != pending.end();) {
                bool ready = true;
                for (const auto &coupling : couplings)
                    if (coupling.follower == *at &&
                        std::find(pending.begin(), pending.end(), coupling.leader) != pending.end())
                        ready = false;
                if (!ready) { ++at; continue; }
                at = pending.erase(at);
                progress = true;
            }
            if (!progress) return true;
        }
        return false;
    }
    struct PositionCoordinate { int qpos; int dof; double gradient; };
    struct PositionCompliance { double compliance; std::vector<PositionCoordinate> coordinates; };
    struct PositionSpringTerm { double stiffness; double damping; std::vector<PositionCompliance> law; };
    struct PositionSpringResponse {
        int tendon = -1;
        int follower_qpos = -1;
        double offset = 0.0;
        double load_inverse = 0.0;
        bool variable = false;
        std::vector<std::pair<int, double>> leaders;
        std::vector<PositionSpringTerm> parts;
    };
    std::map<std::pair<std::uint64_t, std::uint64_t>, std::vector<nksim::BackendComplianceSpring>> coupling_laws;
    std::vector<PositionSpringResponse> position_springs;
    struct ConstantSpring { int tendon; double stiffness; double damping; double load_inverse; };
    std::vector<ConstantSpring> constant_springs;
    /** How far a belt's load may turn in its vibration in one implicit step: its frequency stays within a few percent. */
    static constexpr double kLoadRadiansPerStep = 0.3;
    std::vector<double> position_force, next_position_force;
    std::vector<nksim::BackendJointCoupling> couplings;
    // How the solver treats a rigid coupling's equality: MuJoCo's standard reference, a time constant and a damping
    // ratio, floored at two steps.
    struct CouplingResponse {
        int equality;
        double time_constant;
        double damping_ratio;
    };
    std::vector<CouplingResponse> coupling_responses;
    // The longest step the belts' springs are stable and resolved at, seconds; infinite without a belt.
    double coupling_interval = std::numeric_limits<double>::infinity();
    double hold_interval = std::numeric_limits<double>::infinity();
    std::unordered_set<std::uint64_t> hold_constraint_joints;
    struct BrakeSolverResponse {
        JointRecord *joint = nullptr;
        int dof = 0;
        std::array<mjtNum, mjNREF> reference{};
        std::array<mjtNum, mjNIMP> impedance{};
    };
    std::vector<BrakeSolverResponse> brake_responses;
    DriveCoordinateSpace drive_space;
    std::unique_ptr<DriveCoordinateMap> servo_coordinates;
    std::unique_ptr<DriveCoordinateMap> reference_coordinates;
    std::unique_ptr<DriveCoordinateMap> generic_coordinates, bias_coordinates;
    std::vector<mjtNum> bias_effort;
    std::vector<bool> generic_coupled, generic_actuated, generic_mapped, servo_mapped;
    std::vector<mjtNum> generic_lifted, generic_effort, generic_limits;
    bool drive_coordinates_dirty = true;
    std::vector<mjtNum> servo_accelerations, servo_qacc, servo_mass_effort, servo_effort, drive_limits;
    std::vector<mjtNum> generic_reference_accelerations, generic_reference_effort;
    ContactReach contact_reach;
    std::vector<mjtNum> stepped_from;
    /** The fewest steps that repay finding what is in reach. */
    static constexpr std::uint32_t least_reach_substeps = 8;
    // Reused by apply_joint_targets on every substep.
    std::vector<mjtNum> qacc_desired, bias_forces, m_qacc, contact_load;
    std::vector<bool> commanded;
    std::vector<mjtNum> stiction_position_jacobian, stiction_rotation_jacobian;
    std::vector<int> coupled_dofs;
    std::vector<mjtNum> coupled_metric, coupled_unit, coupled_response, full_rows, factor_rows;
    double base_noslip_tolerance = holding_cost_tolerance;
    std::vector<nksim::BackendClosure> closures;
    std::unordered_map<std::uint64_t, mjsBody *> rebuild_bodies;
    std::unordered_map<std::uint64_t, std::vector<mjsGeom *>> rebuild_geoms;
    std::unordered_map<std::uint64_t, BodyRecord> saved_bodies;
    std::vector<std::uint64_t> saved_body_order;
    std::unordered_map<std::uint64_t, JointRecord> saved_joints;
    std::vector<std::uint64_t> saved_joint_order;
    std::vector<nksim::BackendJointCoupling> saved_couplings;
    std::vector<nksim::BackendClosure> saved_closures;
    std::vector<nksim::BackendContactPair> contact_pairs;
    /** Declared exclusion sets: each body's set (its first body), and the excluded pairs. */
    std::map<std::uint64_t, std::uint64_t> explicit_bodies;
    std::set<std::pair<std::uint64_t, std::uint64_t>> explicit_excludes;
    std::vector<nksim::BackendContactPair> saved_contact_pairs;
    std::set<std::pair<std::uint64_t, std::uint64_t>> saved_manual_excludes;
    std::uint64_t next_body = 1;
    std::uint64_t next_joint = 1;
    std::uint64_t saved_next_body = 1;
    std::uint64_t saved_next_joint = 1;
    bool ideal = false;
    std::vector<std::pair<std::uint64_t, int>> ideal_sources;
    bool topology_update = false;
    bool derived_stale = false;
};

std::unique_ptr<nksim::PhysicsBackend> make_backend() {
    return std::make_unique<MujocoBackend>();
}

} // namespace
} // namespace nksim_mujoco

extern "C" {

uint64_t NKSIMMUJOCO_CALL nksim_mujoco_distance_call_count(void) {
    return nksim_mujoco::distance_call_count.load(std::memory_order_relaxed);
}

double NKSIMMUJOCO_CALL nksim_mujoco_velocity_response_rate(void) {
    return nksim_mujoco::velocity_response_rate;
}

nksim_result NKSIMMUJOCO_CALL nksim_mujoco_world_create(
    const nksim_world_desc *desc, nksim_world *out_world) {
    if (!desc || !out_world)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    return nksim::create_world_with_backend(
        *desc, nksim_mujoco::make_backend(), out_world);
}

} // extern "C"
