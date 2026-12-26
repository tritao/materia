#pragma once

#include <mujoco/mujoco.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <numeric>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nksim_mujoco {

// Marks a geom as one of ours in mjModel::geom_user, so the contact filter below treats any other model as MuJoCo
// would. Slot 0 is the marker; slot 1 is 1 for a geom whose body is, or can become, dynamic.
constexpr mjtNum kGeomMarker = 7019.3125;
constexpr int kGeomUser = 3;

// Neither a KINEMATIC nor a STATIC body can be moved by a contact, so a contact between two bodies that cannot be
// dynamic only costs solver work. Filtering them here is a table lookup per candidate pair; the by-name excludes this
// replaces were added one pair at a time, each making MuJoCo hash the whole model, so building a world of N
// kinematic bodies took time cubic in N. The rest is MuJoCo's own test (the layer and mask of either geom meeting
// the other's), which a contact filter replaces rather than adds to.
inline int contact_filter(const mjModel *m, mjData *, int geom1, int geom2) {
    // The masks come first: ContactReach empties those of most geoms.
    if (!(m->geom_contype[geom1] & m->geom_conaffinity[geom2]) &&
        !(m->geom_contype[geom2] & m->geom_conaffinity[geom1])) return 1;
    if (m->nuser_geom < kGeomUser) return 0;
    const mjtNum *first = m->geom_user + kGeomUser * geom1;
    const mjtNum *second = m->geom_user + kGeomUser * geom2;
    if (first[0] != kGeomMarker || second[0] != kGeomMarker) return 0;
    // A held body follows its carrier, so a contact between the two would push on the carrier with nothing pushing back.
    if (first[2] == m->geom_bodyid[geom2] + 1 || second[2] == m->geom_bodyid[geom1] + 1) return 1;
    return first[1] == 0.0 && second[1] == 0.0;
}

/**
 * The geom pairs that may touch while no body moves further than its allowance, found once and then used by many steps.
 *
 * MuJoCo walks the bounding boxes of two bodies, and measures every pair of geoms they do not separate, on each step.
 * Between steps, of one tick or of many, most of a machine moves by less than a millimetre, so this leaves out the
 * pairs proved apart: a direction separates the two geoms by more than their contact distance and both bodies'
 * allowances. No such pair can have a contact, so the contacts, and their order, are those of the full detection.
 *
 * A hinge that turns too fast for an allowance, such as a spindle, is given every angle instead: what it carries is
 * bounded by the solid it sweeps about the hinge's axis, so its turning never ends the reach.
 *
 * The model is only changed between `resume` and `suspend`; what was found is kept until the bodies leave it.
 */
class ContactReach {
public:
    ContactReach() = default;
    ContactReach(const ContactReach &) = delete;
    ContactReach &operator=(const ContactReach &) = delete;

    /** Call when the model is compiled, its bodies' masks change, or a body is placed other than by its joints. */
    void forget_model() { stale = true; found = false; }

    /**
     * Finds the pairs in reach, from the poses `data` derived at `qpos`, for bodies moving about as fast as now for
     * `duration`, and has collision detection leave the others out until `suspend`.
     */
    void find(mjModel *model, mjData *data, const mjtNum *qpos, double duration) {
        forget(model);
        if (stale) find_body_pairs(model);
        if (!supported || body_pairs.empty()) return;
        reference.assign(qpos, qpos + model->nq);
        find_allowances(model, data, duration);
        const auto bodies = static_cast<std::size_t>(model->nbody), geoms = static_cast<std::size_t>(model->ngeom);
        geom_boxes.resize(geoms);
        body_boxes.assign(bodies, Box{});
        for (int geom = 0; geom < model->ngeom; ++geom) {
            const int body = model->geom_bodyid[geom];
            geom_boxes[geom] = box_of(model, geom, allowance[body]);
            body_boxes[body].add(geom_boxes[geom]);
        }
        near_pairs.clear();
        body_near.assign(bodies, 0);
        geom_near.assign(geoms, 0);
        for (const auto &[first, second] : body_pairs) {
            if (!body_boxes[first].meets(body_boxes[second])) continue;
            const auto before = near_pairs.size();
            const int end_a = model->body_geomadr[first] + model->body_geomnum[first];
            const int end_b = model->body_geomadr[second] + model->body_geomnum[second];
            for (int a = model->body_geomadr[first]; a < end_a; ++a) {
                if (!geom_boxes[a].meets(body_boxes[second])) continue;
                for (int b = model->body_geomadr[second]; b < end_b; ++b)
                    if (geom_boxes[a].meets(geom_boxes[b]) && !contact_filter(model, data, a, b) &&
                        !(swept_by[first] == swept_by[second] &&
                          apart(model, data, a, b, allowance[first] + allowance[second]))) near_pairs.push_back({a, b});
            }
            if (near_pairs.size() != before) body_near[first] = body_near[second] = 1;
        }
        std::sort(near_pairs.begin(), near_pairs.end());
        near_begin.assign(geoms + 1, 0);
        for (const auto &[first, second] : near_pairs) {
            ++near_begin[first + 1];
            geom_near[first] = geom_near[second] = 1;
        }
        std::partial_sum(near_begin.begin(), near_begin.end(), near_begin.begin());
        find_branches(model);
        found = true;
        resume(model);
    }

    /** Has collision detection leave out the pairs last found to be out of reach. */
    void resume(mjModel *model) {
        if (!found || applied) return;
        // A body or geom with nothing near it takes no further part; `leaves_out` answers for the pairs of the rest.
        body_masks.empty(model->body_contype, model->body_conaffinity, body_near);
        geom_masks.empty(model->geom_contype, model->geom_conaffinity, geom_near);
        for (const auto &branch : pruned) std::fill_n(model->bvh_aabb + 6 * branch.node, 3, out_of_reach);
        applied = true;
        current = this;
    }

    /** Gives the model back whole; the pairs found stay found. */
    void suspend(mjModel *model) {
        if (!applied) return;
        body_masks.restore(model->body_contype, model->body_conaffinity);
        geom_masks.restore(model->geom_contype, model->geom_conaffinity);
        for (const auto &branch : pruned)
            std::copy(branch.centre.begin(), branch.centre.end(), model->bvh_aabb + 6 * branch.node);
        applied = false;
        current = nullptr;
    }

    /** Gives the model back whole, and no longer knows what is in reach. */
    void forget(mjModel *model) {
        suspend(model);
        found = false;
    }

    /** Whether every body is still within its allowance at `qpos`. */
    bool holds(const mjModel *model, const mjtNum *qpos) {
        travel.assign(static_cast<std::size_t>(model->nbody), 0.0);
        for (int body = 1; body < model->nbody; ++body) {
            travel[body] = travel[model->body_parentid[body]];
            const int end = model->body_jntadr[body] + model->body_jntnum[body];
            for (int joint = model->body_jntadr[body]; joint >= 0 && joint < end; ++joint)
                if (!swept[joint]) travel[body] += displacement(model, joint, [&](int at) { return qpos[at] - reference[at]; });
            // Written so that a position that is not a number fails.
            if (!(travel[body] <= allowance[body])) return false;
        }
        return true;
    }

    /** Whether the pairs in reach are known. */
    bool known() const { return found; }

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
    /** Where the centre of a box nothing may meet is put, metres. */
    static constexpr mjtNum out_of_reach = 1e9;
    static inline thread_local const ContactReach *current = nullptr;

    /** The corners of a box around everywhere a geom may be, in the world. */
    using Corners = std::array<std::array<double, 3>, 8>;

    /** A node of a body's tree of boxes moved out of reach, and where its box belongs. */
    struct Branch {
        int node;
        std::array<mjtNum, 3> centre;
    };

    /**
     * Finds the boxes with nothing near inside them; moved out of reach, they stop a walk of two trees. The walk
     * itself stays MuJoCo's: it puts contacts in an order of its own, and their sum depends on it in the last digits.
     */
    void find_branches(const mjModel *model) {
        pruned.clear();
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
                const auto *centre = model->bvh_aabb + 6 * (root + node);
                pruned.push_back({root + node, {centre[0], centre[1], centre[2]}});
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
        const auto bodies = static_cast<std::size_t>(model->nbody);
        // Bodies are numbered depth first: a body's descendants are the ones up to `subtree_end`.
        subtree_end.assign(bodies, 0);
        for (int body = model->nbody - 1; body >= 0; --body) {
            subtree_end[body] = std::max(subtree_end[body], body + 1);
            if (body > 0) {
                auto &end = subtree_end[model->body_parentid[body]];
                end = std::max(end, subtree_end[body]);
            }
        }
        corners.resize(static_cast<std::size_t>(model->ngeom));
        for (int geom = 0; geom < model->ngeom; ++geom) corners[geom] = corners_of(model, data, geom);
        // Taking the joints from the leaves inwards, a joint's axis has not moved when it turns, and the points it
        // carries by no more than their allowance, or anywhere in the solid a swept hinge gives them.
        joint_reach.assign(static_cast<std::size_t>(model->njnt), most_allowance);
        swept.assign(static_cast<std::size_t>(model->njnt), 0);
        for (int joint = model->njnt - 1; joint >= 0; --joint) {
            if (model->jnt_type[joint] == mjJNT_SLIDE) continue;
            const int body = model->jnt_bodyid[joint];
            const bool hinge = model->jnt_type[joint] == mjJNT_HINGE;
            const auto *anchor = data->xanchor + 3 * joint, *axis = data->xaxis + 3 * joint;
            const auto carried = [&](auto &&visit) {
                for (int part = body; part < subtree_end[body]; ++part)
                    for (int geom = model->body_geomadr[part], end = geom + model->body_geomnum[part]; geom < end; ++geom)
                        visit(corners[geom]);
            };
            carried([&](const Corners &box) {
                joint_reach[joint] = std::max(joint_reach[joint], most_allowance + turn_of(box, anchor, axis, hinge).radius);
            });
            const double turned = 2.0 * joint_reach[joint] * std::abs(data->qvel[model->jnt_dofadr[joint]]) * duration;
            if (!hinge || turned <= most_allowance) continue;
            swept[joint] = 1;
            carried([&](Corners &box) { box = revolved(turn_of(box, anchor, axis, true), anchor, axis); });
        }
        allowance.assign(bodies, 0.0);
        swept_by.assign(bodies, -1);
        std::vector<double> &speed = travel;
        speed.assign(bodies, 0.0);
        for (int body = 1; body < model->nbody; ++body) {
            speed[body] = speed[model->body_parentid[body]];
            swept_by[body] = swept_by[model->body_parentid[body]];
            for (int joint = model->body_jntadr[body];
                 joint >= 0 && joint < model->body_jntadr[body] + model->body_jntnum[body]; ++joint) {
                const auto *velocity = data->qvel + model->jnt_dofadr[joint];
                if (swept[joint]) { swept_by[body] = joint; continue; }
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

    static Corners corners_of(const mjModel *model, const mjData *data, int geom) {
        const auto *local = model->geom_aabb + 6 * geom, *turn = data->geom_xmat + 9 * geom;
        Corners result;
        for (int corner = 0; corner < 8; ++corner) {
            mjtNum point[3], placed[3];
            for (int column = 0; column < 3; ++column)
                point[column] = local[column] + ((corner >> column) & 1 ? local[3 + column] : -local[3 + column]);
            mju_mulMatVec3(placed, turn, point);
            for (int row = 0; row < 3; ++row) result[corner][row] = placed[row] + data->geom_xpos[3 * geom + row];
        }
        return result;
    }

    /** How far a box reaches from a hinge's axis and along it, or from the centre a ball or free joint turns about. */
    struct Turn { double radius = 0.0, low = infinity, high = -infinity; };
    static Turn turn_of(const Corners &box, const mjtNum *anchor, const mjtNum *axis, bool hinge) {
        Turn turn;
        double furthest = 0.0;
        for (const auto &corner : box) {
            double arm[3], along = 0.0, squares = 0.0;
            for (int row = 0; row < 3; ++row) arm[row] = corner[row] - anchor[row];
            if (hinge) for (int row = 0; row < 3; ++row) along += arm[row] * axis[row];
            for (int row = 0; row < 3; ++row) squares += arm[row] * arm[row];
            furthest = std::max(furthest, squares - along * along);
            turn.low = std::min(turn.low, along);
            turn.high = std::max(turn.high, along);
        }
        turn.radius = std::sqrt(furthest);
        return turn;
    }

    /** A box around the solid that a whole turn about an axis sweeps. */
    static Corners revolved(const Turn &turn, const mjtNum *anchor, const mjtNum *axis) {
        Corners result;
        for (int row = 0; row < 3; ++row) {
            const double round = turn.radius * std::sqrt(std::max(0.0, 1.0 - axis[row] * axis[row]));
            const double one = anchor[row] + axis[row] * turn.low, other = anchor[row] + axis[row] * turn.high;
            const double low = std::min(one, other) - round, high = std::max(one, other) + round;
            for (int corner = 0; corner < 8; ++corner) result[corner][row] = (corner >> row) & 1 ? high : low;
        }
        return result;
    }

    /** A geom's box in the world, grown by half of what may separate it from a contact and by its body's allowance. */
    Box box_of(const mjModel *model, int geom, double room) const {
        Box box;
        // A plane has no bounding sphere: it reaches everywhere.
        if (!(model->geom_rbound[geom] > 0.0)) {
            box.low.fill(-infinity);
            box.high.fill(infinity);
            return box;
        }
        const double around = room + std::max(0.0, model->geom_margin[geom]) + std::max(0.0, model->geom_gap[geom]);
        for (const auto &corner : corners[geom]) for (int axis = 0; axis < 3; ++axis) {
            box.low[axis] = std::min(box.low[axis], corner[axis] - around);
            box.high[axis] = std::max(box.high[axis], corner[axis] + around);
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

    bool stale = true, supported = false, found = false, applied = false;
    std::vector<std::pair<int, int>> body_pairs, near_pairs;
    std::vector<int> near_begin;
    std::vector<std::uint8_t> body_near, geom_near, node_near, swept;
    std::vector<int> subtree_end, swept_by;
    std::vector<Corners> corners;
    Masks body_masks, geom_masks;
    std::vector<Branch> pruned;
    std::vector<Box> geom_boxes, body_boxes;
    std::vector<mjtNum> reference;
    std::vector<double> allowance, joint_reach, travel;
};

inline int collision_filter(const mjModel *m, mjData *d, int geom1, int geom2) {
    return contact_filter(m, d, geom1, geom2) != 0 || ContactReach::leaves_out(geom1, geom2);
}

} // namespace nksim_mujoco
