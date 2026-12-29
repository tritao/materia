#include "mujoco_backend.hpp"
#include "convex_box.hpp"
#include "model_cache.hpp"

#include <mujoco/mjxmacro.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <numeric>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nksim_mujoco {

namespace {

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

struct BoundedBox {
    RestBox box;
    double min_x, max_x, min_y, max_y, min_z, max_z;
};

// What the rest-pose overlap test needs of one body, computed once however many bodies it is tested against.
struct RestGeometry {
    const BodyRecord *body;
    // A convex hull has no bounding radius below; its vertices' bounds give
    // the rest box, as they do for a hull inside a compound shape.
    bool pieces;
    std::vector<BoundedBox> boxes; // by min_x
};

RestGeometry rest_geometry(const BodyRecord &body) {
    RestGeometry result{&body, body.desc.shape_parts.size() > 1 || has_convex_part(body), {}};
    const auto raw = rest_piece_boxes(body);
    result.boxes.reserve(raw.size());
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
        result.boxes.push_back({box,
            box.center[0] - ex, box.center[0] + ex,
            box.center[1] - ey, box.center[1] + ey,
            box.center[2] - ez, box.center[2] + ez});
    }
    std::sort(result.boxes.begin(), result.boxes.end(), [](const BoundedBox &u, const BoundedBox &v) {
        return u.min_x < v.min_x;
    });
    return result;
}

bool geometries_overlap_at_rest(const RestGeometry &geometry_a, const RestGeometry &geometry_b) {
    const auto &a = *geometry_a.body, &b = *geometry_b.body;
    if (geometry_a.pieces || geometry_b.pieces) {
        const auto &boxes_a = geometry_a.boxes;
        if (boxes_a.empty()) return false;
        const auto &boxes_b = geometry_b.boxes;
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

} // namespace

const JointRecord *MujocoBackend::parent_joint(std::uint64_t body_id) const {
    for (const auto joint_id : joint_order) {
        const auto &joint = joints.at(joint_id);
        if (joint.desc.body_b == body_id)
            return &joint;
    }
    return nullptr;
}

std::uint64_t MujocoBackend::parent_joint_id(std::uint64_t body_id) const {
    for (const auto joint_id : joint_order) {
        if (joints.at(joint_id).desc.body_b == body_id)
            return joint_id;
    }
    return 0;
}

bool MujocoBackend::has_children(std::uint64_t body_id) const {
    for (const auto joint_id : joint_order)
        if (joints.at(joint_id).desc.body_a == body_id)
            return true;
    return false;
}

bool MujocoBackend::has_articulated_descendants(std::uint64_t body_id) const {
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
bool MujocoBackend::free_kinematic_root(std::uint64_t body_id) const {
    const auto &record = bodies.at(body_id);
    return record.desc.motion_type == NKSIM_MOTION_KINEMATIC &&
           parent_joint_id(body_id) == 0 && (!has_children(body_id) ||
               (record.free_inertia_saved && !has_articulated_descendants(body_id)));
}

bool MujocoBackend::would_create_cycle(std::uint64_t parent, std::uint64_t child) const {
    auto current = parent;
    while (current != 0) {
        if (current == child)
            return true;
        const auto *joint = parent_joint(current);
        current = joint ? joint->desc.body_a : 0;
    }
    return false;
}

nksim_result MujocoBackend::validate_topology() const {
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

namespace {

void add_part(ModelKey &key, const nksim::BackendShapePart &part) {
    const auto &[type, parameters, vertices, position, rotation, margin, gap, friction_dimensions, friction,
                 contact_time_constant, contact_damping_ratio, contact_filter] = part;
    key.add(type).add(parameters).add(vertices).add(position).add(rotation).add(margin).add(gap)
        .add(friction_dimensions).add(friction).add(contact_time_constant).add(contact_damping_ratio)
        .add(contact_filter);
}

void add_body_desc(ModelKey &key, const nksim::BackendBodyDesc &body) {
    // What only the excludes read is left out; see model_key().
    const auto &[motion_type, mass, shape_type, shape_parameters, shape_vertices, shape_parts, position, rotation,
                 collision_layer, collision_mask, rest_contact_group, has_inertial_properties, center_of_mass,
                 inertia_tensor] = body;
    (void)shape_type; (void)shape_parameters; (void)shape_vertices; (void)rest_contact_group;
    key.add(motion_type).add(mass).add(position).add(rotation).add(collision_layer).add(collision_mask)
        .add(has_inertial_properties).add(center_of_mass).add(inertia_tensor).add(shape_parts.size());
    for (const auto &part : shape_parts) add_part(key, part);
}

void add_joint_desc(ModelKey &key, const nksim::BackendJointDesc &joint) {
    const auto &[type, body_a, body_b, anchor_a, anchor_b, axis_a, lower_limit, upper_limit, max_force, rotation_a,
                 rotation_b, armature, damping, friction_loss, limit_time_constant, limit_damping_ratio,
                 limit_impedance, lead, lead_stiffness, lead_damping_ratio, lead_armature, bias_force] = joint;
    key.add(type).add(body_a).add(body_b).add(anchor_a).add(anchor_b).add(axis_a).add(lower_limit).add(upper_limit)
        .add(max_force).add(rotation_a).add(rotation_b).add(armature).add(damping).add(friction_loss)
        .add(limit_time_constant).add(limit_damping_ratio).add(limit_impedance).add(lead).add(lead_stiffness)
        .add(lead_damping_ratio).add(lead_armature).add(bias_force);
}

} // namespace

// All that build_spec() reads. The structures are taken apart by name of every field, so a field added to one stops
// this from compiling until it is known whether the model depends on it.
ModelKey MujocoBackend::model_key() const {
    ModelKey key;
    // The solver options: padding could only tell equal ones apart.
    key.bytes.append(reinterpret_cast<const char *>(&spec->option), sizeof(spec->option));
    key.add(spec->memory).add(ideal).add(body_order.size());
    for (const auto id : body_order) {
        const auto &body = bodies.at(id);
        key.add(id);
        add_body_desc(key, body.desc);
        // A body no joint holds is compiled where it stands, not where it was authored.
        const bool root = parent_joint_id(id) == 0;
        key.add(root);
        if (root) key.add(body.state.position).add(body.state.rotation);
        key.add(body.free_inertia_saved);
        if (body.free_inertia_saved) key.add(body.free_center).add(body.free_rotation);
    }
    key.add(joint_order.size());
    for (const auto id : joint_order) {
        key.add(id);
        add_joint_desc(key, joints.at(id).desc);
    }
    key.add(couplings.size());
    for (const auto &[leader, follower, ratio, offset, stiffness, damping_ratio] : couplings)
        key.add(leader).add(follower).add(ratio).add(offset).add(stiffness).add(damping_ratio);
    key.add(closures.size());
    for (const auto &[type, body_a, body_b, anchor_a, axis_a] : closures)
        key.add(type).add(body_a).add(body_b).add(anchor_a).add(axis_a);
    key.add(contact_pairs.size());
    for (const auto &[body_a, part_a, body_b, part_b, surface] : contact_pairs) {
        key.add(body_a).add(part_a).add(body_b).add(part_b);
        add_part(key, surface);
    }
    // Excludes are installed on the compiled model. They are compiled in only as the environment pairs they leave out.
    if (meets_environment())
        for (const auto &[first, second] : real_excludes) key.add(first).add(second);
    return key;
}

/** Whether some part collides through pairs made with every body it is not excluded from. */
bool MujocoBackend::meets_environment() const {
    for (const auto &[id, body] : bodies)
        for (const auto &part : body.desc.shape_parts)
            if (part.contact_filter == NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT) return true;
    return false;
}

nksim_result MujocoBackend::build_spec() {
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
    rebuild_meshes.clear();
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
    return NKSIM_OK;
}

nksim_result MujocoBackend::rebuild(std::optional<double> preserved_clock) {
    const double clock = preserved_clock.value_or(data ? data->time : 0.0);
    if (!spec)
        return NKSIM_ERROR_INVALID_STATE;
    const auto topology_result = validate_topology();
    if (topology_result != NKSIM_OK)
        return topology_result;

    find_excludes();
    auto key = model_key();
    mjModel *next_model = ModelCache::shared().copy(key);
    if (!next_model) {
        const auto spec_result = build_spec();
        if (spec_result != NKSIM_OK)
            return spec_result;
        // spec is always freshly built from live records, so mj_recompile must
        // not be used here: SaveState reads data->ctrl against the new spec's
        // actuator count and uncompiled element addresses.
        compile_count.fetch_add(1, std::memory_order_relaxed);
        next_model = mj_compile(spec, nullptr);
        if (next_model) ModelCache::shared().store(std::move(key), next_model);
    }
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
    find_proximity_candidates();
    if (model->opt.noslip_iterations > 0) resolve_noslip_tolerance();
    ideal_sources.clear();
    if (ideal) for (const auto id : joint_order) {
        const auto name = "nksim_ideal_source_" + std::to_string(id);
        const int equality = mj_name2id(model, mjOBJ_EQUALITY, name.c_str());
        if (equality >= 0) ideal_sources.push_back({id, equality});
    }
    rebuild_drive_coordinates();
    derive_unsolved();
    rebuild_coupling_responses();
    rebuild_brake_responses();
    rebuild_hold_interval();
    body_ids.clear();
    for (const auto id : body_order) body_ids.emplace(model_body_id(id), id);
    install_excludes();
    return NKSIM_OK;
}

void MujocoBackend::find_proximity_candidates() {
    proximity_candidates.clear();
    // Every pair of geoms is tried below, so each is looked up once first.
    struct Fixture { int geom; std::uint64_t owner; int type, affinity; double margin, gap; };
    std::vector<Fixture> fixtures;
    bool detects = false;
    for (int geom = 0; geom < model->ngeom; ++geom) {
        const auto owner = geom_owner.find(geom);
        if (owner == geom_owner.end() ||
            bodies.at(owner->second.first).desc.motion_type == NKSIM_MOTION_DYNAMIC) continue;
        fixtures.push_back({geom, owner->second.first, model->geom_contype[geom], model->geom_conaffinity[geom],
            model->geom_margin[geom], model->geom_gap[geom]});
        detects = detects || fixtures.back().margin > 0.0 || fixtures.back().gap > 0.0;
    }
    if (!detects) return;
    for (std::size_t first = 0; first < fixtures.size(); ++first) for (std::size_t second = first + 1; second < fixtures.size(); ++second) {
        const auto &a = fixtures[first], &b = fixtures[second];
        if (a.owner == b.owner || ((a.type & b.affinity) == 0 && (b.type & a.affinity) == 0)) continue;
        const double detection = a.margin + b.margin + a.gap + b.gap;
        if (!(detection > 0.0) || real_excludes.count(std::minmax(a.owner, b.owner)) != 0) continue;
        proximity_candidates.push_back({a.geom, b.geom, detection});
    }
}

void MujocoBackend::derive_unsolved() {
    derived_stale = false;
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
}

// Excludes are no part of the compiled model, so changing them compiles nothing. MuJoCo reads only the signatures, body
// pairs in ascending order, before it looks at any geometry of the two. The model frees its own buffer, not this array.
// The numbers of excludes and pairs also place the names of other objects in the model's table, so mj_name2id must not be
// called, nor the model copied, once these are installed: resolve_model_ids() and what follows it in rebuild() come first.
void MujocoBackend::install_excludes() {
    exclude_signatures.clear();
    for (const auto &[first, second] : real_excludes) exclude_signatures.push_back(pair_signature(first, second));
    std::sort(exclude_signatures.begin(), exclude_signatures.end());
    model->exclude_signature = exclude_signatures.data();
    model->nexclude = static_cast<mjtSize>(exclude_signatures.size());
    contact_reach.forget_model();
    derived_from.clear();
}

/** How MuJoCo names a pair of bodies. */
int MujocoBackend::pair_signature(std::uint64_t first, std::uint64_t second) const {
    const auto [low, high] = std::minmax({model_body_id(first), model_body_id(second)});
    return (low << 16) + high;
}

// Takes the contact pairs of these body pairs, sorted, out of the compiled model. The rest keep their order.
void MujocoBackend::drop_contact_pairs(const std::vector<int> &signatures) {
    std::vector<mjtSize> kept;
    for (mjtSize pair = 0; pair < model->npair; ++pair)
        if (!std::binary_search(signatures.begin(), signatures.end(), model->pair_signature[pair])) kept.push_back(pair);
    if (static_cast<mjtSize>(kept.size()) == model->npair) return;
    const auto compact = [&](auto *values, std::size_t width) {
        for (std::size_t to = 0; to < kept.size(); ++to)
            std::copy_n(values + kept[to] * width, width, values + to * width);
    };
    // Every array with an entry per pair, however many MuJoCo comes to have.
    MJMODEL_POINTERS_PREAMBLE(model)
#define X(type, name, nr, nc) if constexpr (std::string_view(#nr) == "npair") compact(model->name, nc);
    MJMODEL_POINTERS
#undef X
    model->npair = static_cast<mjtSize>(kept.size());
}

/** Works out the excludes again after what declares them changed. */
nksim_result MujocoBackend::update_excludes() {
    const auto previous = std::move(real_excludes);
    find_excludes();
    return apply_excludes(previous);
}

// Brings the model from the excludes it has to `real_excludes`. The world is left as a rebuild would leave it.
nksim_result MujocoBackend::apply_excludes(const std::set<std::pair<std::uint64_t, std::uint64_t>> &previous) {
    if (!model || !data) return rebuild();
    if (meets_environment()) {
        // The environment's pairs are compiled in. An exclude takes pairs out; one that is lifted needs them compiled.
        // So does a body pair with contact pairs of its own, which an exclude leaves alone.
        if (!std::includes(real_excludes.begin(), real_excludes.end(), previous.begin(), previous.end())) return rebuild();
        std::vector<int> dropped;
        for (const auto &pair : real_excludes) {
            if (previous.count(pair) != 0) continue;
            for (const auto &own : contact_pairs)
                if ((own.body_a == pair.first && own.body_b == pair.second) ||
                    (own.body_a == pair.second && own.body_b == pair.first)) return rebuild();
            dropped.push_back(pair_signature(pair.first, pair.second));
        }
        std::sort(dropped.begin(), dropped.end());
        drop_contact_pairs(dropped);
    }
    install_excludes();
    find_proximity_candidates();
    const double clock = data->time;
    mj_resetData(model, data);
    std::fill(position_force.begin(), position_force.end(), 0.0);
    data->time = clock;
    restore_model_state();
    // A rebuild derives the pose before it gives the belts their springs.
    const auto springs = model->ntendon;
    const std::vector<mjtNum> stiffness(model->tendon_stiffness, model->tendon_stiffness + springs);
    const std::vector<mjtNum> damping(model->tendon_damping, model->tendon_damping + springs);
    std::fill_n(model->tendon_stiffness, springs, 0.0);
    std::fill_n(model->tendon_damping, springs, 0.0);
    derive_unsolved();
    std::copy(stiffness.begin(), stiffness.end(), model->tendon_stiffness);
    std::copy(damping.begin(), damping.end(), model->tendon_damping);
    return NKSIM_OK;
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
// Excludes, not contype/conaffinity, restore it: install_excludes() puts a
// body pair in model->exclude_signature, which mj_collision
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
void MujocoBackend::find_excludes() {
    real_excludes.clear();
    // Every pair of bodies is tested below, so what a pair needs is worked out per body first.
    std::vector<RestGeometry> geometry;
    geometry.reserve(body_order.size());
    std::unordered_map<std::uint64_t, std::size_t> index_of;
    for (const auto id : body_order) {
        index_of.emplace(id, geometry.size());
        geometry.push_back(rest_geometry(bodies.at(id)));
    }
    // Bodies that joints connect, directly or through others, share a root.
    std::vector<std::size_t> articulation(body_order.size());
    std::iota(articulation.begin(), articulation.end(), std::size_t{0});
    const auto articulation_root = [&](std::size_t index) {
        while (articulation[index] != index) index = articulation[index] = articulation[articulation[index]];
        return index;
    };
    std::set<std::pair<std::size_t, std::size_t>> parent_child;
    for (const auto joint_id : joint_order) {
        const auto &joint = joints.at(joint_id);
        const auto parent = index_of.at(joint.desc.body_a), child = index_of.at(joint.desc.body_b);
        parent_child.emplace(std::min(parent, child), std::max(parent, child));
        articulation[articulation_root(parent)] = articulation_root(child);
    }
    for (std::size_t i = 0; i < body_order.size(); ++i) {
        for (std::size_t j = i + 1; j < body_order.size(); ++j) {
            const auto first = body_order[i], second = body_order[j];
            const auto &body_a = bodies.at(first), &body_b = bodies.at(second);
            const bool same_articulation = articulation_root(i) == articulation_root(j);
            const bool same_mount = body_a.desc.rest_contact_group != 0 &&
                body_a.desc.rest_contact_group == body_b.desc.rest_contact_group;
            // A pair in one declared set is excluded exactly as declared (nksim_world_set_exclusions).
            const auto set_a = explicit_bodies.find(first), set_b = explicit_bodies.find(second);
            const bool declared = set_a != explicit_bodies.end() && set_b != explicit_bodies.end() &&
                set_a->second == set_b->second;
            const bool real_exclude = declared
                ? explicit_excludes.count({std::min(first, second), std::max(first, second)}) != 0
                : (same_articulation &&
                   (parent_child.count({i, j}) != 0 || geometries_overlap_at_rest(geometry[i], geometry[j]))) ||
                  (same_mount && !same_articulation && geometries_overlap_at_rest(geometry[i], geometry[j]));
            if (real_exclude) real_excludes.emplace(std::min(first, second), std::max(first, second));
        }
    }
    real_excludes.insert(manual_excludes.begin(), manual_excludes.end());
}

// Explicit pairs, and for each part that also meets the environment, one
// pair with every layered part of every body outside its articulation.
nksim_result MujocoBackend::add_contact_pairs() {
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

nksim_result MujocoBackend::add_joint_actuators() {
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
nksim_result MujocoBackend::add_helix(mjsBody &body, const JointRecord &record, std::uint64_t joint_id, const mjsJoint &hinge) {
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

nksim_result MujocoBackend::add_body(std::uint64_t id, mjsBody *parent,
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

nksim_result MujocoBackend::configure_body(mjsBody &body,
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
            // Parts of one shape share its mesh, and with it the hull MuJoCo finds.
            const auto [shared, fresh] = rebuild_meshes.try_emplace(part.vertices);
            if (fresh) {
                auto *mesh = mjs_addMesh(spec, nullptr);
                if (!mesh) return NKSIM_ERROR_OUT_OF_MEMORY;
                shared->second = *mjs_getName(body.element) + "_collision_" + std::to_string(index);
                if (mjs_setName(mesh->element, shared->second.c_str()) != 0)
                    return NKSIM_ERROR_BACKEND;
                mjs_setFloat(mesh->uservert, part.vertices.data(),
                             static_cast<int>(part.vertices.size()));
                mesh->maxhullvert = 64;
            }
            geom->type = mjGEOM_MESH;
            mjs_setString(geom->meshname, shared->second.c_str());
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

void MujocoBackend::restore_model_state() {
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

void MujocoBackend::capture_advances() {
    if (!model || !data) return;
    for (auto &[id, joint] : joints) {
        const auto advance = model_advance_id(joint);
        if (advance < 0) continue;
        joint.advance = data->qpos[model->jnt_qposadr[advance]];
        joint.advance_velocity = data->qvel[model->jnt_dofadr[advance]];
    }
}

void MujocoBackend::resolve_model_ids() {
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

bool MujocoBackend::couplings_cyclic() const {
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

} // namespace nksim_mujoco
