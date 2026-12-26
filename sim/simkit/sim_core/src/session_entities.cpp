#include "session_internal.hpp"
#include "hull_plane_cache.hpp"

#include <algorithm>
#include <cmath>
#include <limits>
#include <mutex>
#include <utility>
#include <vector>

namespace nksim::session_detail {
namespace {

// Separating-axis test for two oriented boxes. The query uses an actual
// volume, including objects offset from its centreline, without counting a
// box whose AABB only crosses it after rotation.
bool boxes_overlap(const nksim_pose &query, const double query_half[3],
                   const nksim_body_state &object, const double object_half[3]) {
    double a[3][3]{}, b[3][3]{}, r[3][3]{}, abs_r[3][3]{}, t[3]{};
    for (int axis = 0; axis < 3; ++axis) {
        double basis[3]{};
        basis[axis] = 1.0;
        rotate(query.rotation, basis, a[axis]);
        rotate(object.rotation, basis, b[axis]);
    }
    const double delta[3] = {object.position[0] - query.position[0],
                             object.position[1] - query.position[1],
                             object.position[2] - query.position[2]};
    for (int i = 0; i < 3; ++i) {
        for (int k = 0; k < 3; ++k) t[i] += delta[k] * a[i][k];
        for (int j = 0; j < 3; ++j) {
            for (int k = 0; k < 3; ++k) r[i][j] += a[i][k] * b[j][k];
            abs_r[i][j] = std::abs(r[i][j]) + 1e-12;
        }
    }
    for (int i = 0; i < 3; ++i) {
        double radius = query_half[i];
        for (int j = 0; j < 3; ++j) radius += object_half[j] * abs_r[i][j];
        if (std::abs(t[i]) > radius) return false;
    }
    for (int j = 0; j < 3; ++j) {
        double centre = 0.0, radius = object_half[j];
        for (int i = 0; i < 3; ++i) {
            centre += t[i] * r[i][j];
            radius += query_half[i] * abs_r[i][j];
        }
        if (std::abs(centre) > radius) return false;
    }
    for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) {
        const int i1 = (i + 1) % 3, i2 = (i + 2) % 3;
        const int j1 = (j + 1) % 3, j2 = (j + 2) % 3;
        const double centre = std::abs(t[i2] * r[i1][j] - t[i1] * r[i2][j]);
        const double radius = query_half[i1] * abs_r[i2][j] +
                              query_half[i2] * abs_r[i1][j] +
                              object_half[j1] * abs_r[i][j2] +
                              object_half[j2] * abs_r[i][j1];
        if (centre > radius) return false;
    }
    return true;
}

Vec3 shape_support(const nksim_shape_desc &shape, const Vec3 &direction,
                   const std::vector<double> &vertices = {}) {
    Vec3 point{};
    if (shape.type == NKSIM_SHAPE_BOX) {
        for (int axis = 0; axis < 3; ++axis)
            point[axis] = direction[axis] >= 0.0 ? shape.parameters[axis] : -shape.parameters[axis];
    } else if (shape.type == NKSIM_SHAPE_SPHERE || shape.type == NKSIM_SHAPE_CAPSULE) {
        const double length = std::sqrt(geometry::dot(direction, direction));
        if (length > 0.0) for (int axis = 0; axis < 3; ++axis)
            point[axis] = shape.parameters[0] * direction[axis] / length;
        if (shape.type == NKSIM_SHAPE_CAPSULE)
            point[2] += (direction[2] >= 0.0 ? 0.5 : -0.5) * shape.parameters[1];
    } else if (shape.type == NKSIM_SHAPE_CONVEX) {
        double best = -std::numeric_limits<double>::infinity();
        for (std::size_t i = 0; i < vertices.size(); i += 3) {
            const Vec3 candidate{vertices[i], vertices[i + 1], vertices[i + 2]};
            const double score = geometry::dot(candidate, direction);
            if (score > best) {best = score; point = candidate;}
        }
    } else if (shape.type == NKSIM_SHAPE_CYLINDER) {
        const double radial = std::hypot(direction[0], direction[1]);
        if (radial > 0.0) for (int axis = 0; axis < 2; ++axis)
            point[axis] = shape.parameters[0] * direction[axis] / radial;
        point[2] = (direction[2] >= 0.0 ? 0.5 : -0.5) * shape.parameters[1];
    }
    return point;
}

nksim_result volume_overlap(const nksim_pose &query, const double half_extents[3],
                            const nksim_body_state &object, const nksim_shape_desc &shape,
                            bool &present, const std::vector<double> &vertices) {
    if (shape.type == NKSIM_SHAPE_BOX) {
        present = boxes_overlap(query, half_extents, object, shape.parameters);
        return NKSIM_OK;
    }
    if (shape.type != NKSIM_SHAPE_SPHERE && shape.type != NKSIM_SHAPE_CAPSULE &&
        shape.type != NKSIM_SHAPE_CYLINDER && shape.type != NKSIM_SHAPE_CONVEX)
        return NKSIM_ERROR_UNSUPPORTED;
    nksim_shape_desc box{};
    box.type = NKSIM_SHAPE_BOX;
    std::copy_n(half_extents, 3, box.parameters);
    const auto overlap = geometry::overlap([&](const Vec3 &direction) {
        Vec3 query_direction{}, object_direction{}, query_point{}, object_point{};
        rotate(query.rotation, direction.data(), query_direction.data(), true);
        const Vec3 opposite{-direction[0], -direction[1], -direction[2]};
        rotate(object.rotation, opposite.data(), object_direction.data(), true);
        const auto local_query = shape_support(box, query_direction);
        const auto local_object = shape_support(shape, object_direction, vertices);
        rotate(query.rotation, local_query.data(), query_point.data());
        rotate(object.rotation, local_object.data(), object_point.data());
        for (int axis = 0; axis < 3; ++axis)
            query_point[axis] += query.position[axis] - object.position[axis] - object_point[axis];
        return query_point;
    });
    if (overlap == geometry::Overlap::unresolved) return NKSIM_ERROR_BACKEND;
    present = overlap == geometry::Overlap::intersecting;
    return NKSIM_OK;
}

// Nearest non-negative root of a t^2 + b t + c = 0 below `limit`.
double nearest_root(double a, double b, double c, double limit) {
    if (std::abs(a) < 1e-15) return limit;
    const double discriminant = b * b - 4.0 * a * c;
    if (discriminant < 0.0) return limit;
    const double root = std::sqrt(discriminant);
    const double t0 = (-b - root) / (2.0 * a), t1 = (-b + root) / (2.0 * a);
    if (t0 >= 0.0 && t0 < limit) return t0;
    if (t1 >= 0.0 && t1 < limit) return t1;
    return limit;
}

double ray_sphere(const double o[3], const double d[3], const double centre[3], double radius,
                  double limit) {
    const double m[3] = {o[0] - centre[0], o[1] - centre[1], o[2] - centre[2]};
    const double c = m[0] * m[0] + m[1] * m[1] + m[2] * m[2] - radius * radius;
    if (c <= 0.0) return 0.0;
    const double b = 2.0 * (m[0] * d[0] + m[1] * d[1] + m[2] * d[2]);
    const double a = d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
    return nearest_root(a, b, c, limit);
}

// Ray against a shape in its local frame (capsules and cylinders lie along
// local Z; a plane bounds the solid half-space behind its normal).
double ray_shape(const nksim_shape_desc &shape, const double o[3], const double d[3],
                 double limit) {
    if (shape.type == NKSIM_SHAPE_PLANE) {
        const double *n = shape.parameters;
        const double length = std::sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
        const double height = (n[0] * o[0] + n[1] * o[1] + n[2] * o[2]) / length - n[3];
        if (height <= 0.0) return 0.0;
        const double approach = (n[0] * d[0] + n[1] * d[1] + n[2] * d[2]) / length;
        if (approach >= 0.0) return limit;
        const double t = -height / approach;
        return t < limit ? t : limit;
    }
    if (shape.type == NKSIM_SHAPE_CYLINDER) {
        const double radius = shape.parameters[0], half = shape.parameters[1] * 0.5;
        if (o[0] * o[0] + o[1] * o[1] <= radius * radius && std::abs(o[2]) <= half)
            return 0.0;
        double nearest = limit;
        const double a = d[0] * d[0] + d[1] * d[1];
        const double t = nearest_root(a, 2.0 * (o[0] * d[0] + o[1] * d[1]),
                                      o[0] * o[0] + o[1] * o[1] - radius * radius, limit);
        if (t < limit && std::abs(o[2] + t * d[2]) <= half) nearest = t;
        for (const double end : {-half, half}) {
            if (std::abs(d[2]) < 1e-15) continue;
            const double cap = (end - o[2]) / d[2];
            const double x = o[0] + cap * d[0], y = o[1] + cap * d[1];
            if (cap >= 0.0 && cap < nearest && x * x + y * y <= radius * radius) nearest = cap;
        }
        return nearest;
    }
    if (shape.type == NKSIM_SHAPE_SPHERE) {
        const double centre[3]{};
        return ray_sphere(o, d, centre, shape.parameters[0], limit);
    }
    if (shape.type == NKSIM_SHAPE_CAPSULE) {
        const double radius = shape.parameters[0], half = shape.parameters[1] * 0.5;
        if (o[0] * o[0] + o[1] * o[1] <= radius * radius && std::abs(o[2]) <= half)
            return 0.0;
        double nearest = limit;
        const double a = d[0] * d[0] + d[1] * d[1];
        const double t = nearest_root(a, 2.0 * (o[0] * d[0] + o[1] * d[1]),
                                      o[0] * o[0] + o[1] * o[1] - radius * radius, limit);
        if (t < limit && std::abs(o[2] + t * d[2]) <= half) nearest = t;
        for (const double end : {-half, half}) {
            const double centre[3] = {0.0, 0.0, end};
            nearest = std::min(nearest, ray_sphere(o, d, centre, radius, nearest));
        }
        return nearest;
    }
    double near = 0.0, far = limit;
    for (int axis = 0; axis < 3; ++axis) {
        const double extent = shape.parameters[axis];
        if (std::abs(d[axis]) < 1e-12) {
            if (std::abs(o[axis]) > extent) return limit;
            continue;
        }
        double a = (-extent - o[axis]) / d[axis], b = (extent - o[axis]) / d[axis];
        if (a > b) std::swap(a, b);
        near = std::max(near, a);
        far = std::min(far, b);
        if (near > far) return limit;
    }
    return near;
}

nksim_result part_volume_overlap(const nksim_pose &pose, const double half_extents[3],
        const nksim_body_state &state, const Part &part, bool &present) {
    if (part.shape_desc.type != NKSIM_SHAPE_COMPOUND)
        return volume_overlap(pose, half_extents, state, part.shape_desc, present, part.vertices);
    nksim_shape_desc convex{};
    convex.type = NKSIM_SHAPE_CONVEX;
    present = false;
    for (const auto &piece : part.pieces) {
        const auto result = volume_overlap(pose, half_extents, state, convex, present, piece.vertices);
        if (result != NKSIM_OK || present) return result;
    }
    return NKSIM_OK;
}

} // namespace

nksim_result Session::create_object(const nksim_object_desc &desc, nksim_object &out,
                                    const double *vertices, uint32_t coordinates,
                                    const uint32_t *piece_counts, uint32_t piece_count) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    Object object;
    const auto prepared = prepare_object_geometry(
        desc, vertices, coordinates, piece_counts, piece_count, object.part, true);
    if (prepared != NKSIM_OK) return prepared;
    object.motion_type = desc.motion_type;
    const bool default_layers = desc.collision_layer == 0 && desc.collision_mask == 0;
    const auto result = create_part(object.part, desc.shape, desc.pose, desc.motion_type,
        desc.motion_type == NKSIM_MOTION_DYNAMIC ? desc.mass : 0.0,
        default_layers ? 1u : desc.collision_layer, default_layers ? 1u : desc.collision_mask,
        desc.rest_contact_group, desc.surface.struct_size == 0 ? nullptr : &desc.surface, &desc);
    if (result != NKSIM_OK) return result;
    out = next_object_++;
    objects_.emplace(out, std::move(object));
    return NKSIM_OK;
}

nksim_result Session::reconfigure_object(nksim_object id, const nksim_object_desc &desc,
                                         const double *vertices, uint32_t coordinates,
                                         const uint32_t *piece_counts, uint32_t piece_count) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (found->second.carrier != 0) return NKSIM_ERROR_INVALID_STATE;
    Part prepared;
    auto result = prepare_object_geometry(
        desc, vertices, coordinates, piece_counts, piece_count, prepared, false);
    if (result != NKSIM_OK) return result;
    auto shape = desc.shape;
    shape.struct_size = sizeof(shape);
    if ((result = create_part_shape(prepared, shape)) != NKSIM_OK) return result;
    if (desc.surface.struct_size != 0 &&
        (result = nksim_shape_set_surface(world_, prepared.shape, &desc.surface)) != NKSIM_OK) {
        nksim_shape_destroy(world_, prepared.shape);
        return result;
    }
    auto &part = found->second.part;
    nksim_body_desc body{};
    body.struct_size = sizeof(body);
    body.node = part.node;
    body.shape = prepared.shape;
    body.motion_type = desc.motion_type;
    body.mass = desc.mass;
    const bool default_layers = desc.collision_layer == 0 && desc.collision_mask == 0;
    body.collision_layer = default_layers ? 1u : desc.collision_layer;
    body.collision_mask = default_layers ? 1u : desc.collision_mask;
    body.rest_contact_group = desc.rest_contact_group;
    body.has_inertial_properties = desc.has_inertial_properties;
    std::copy_n(desc.center_of_mass, 3, body.center_of_mass);
    std::copy_n(desc.inertia_tensor, 9, body.inertia_tensor);
    if ((result = nksim_body_reconfigure(world_, part.body, &body)) != NKSIM_OK) {
        nksim_shape_destroy(world_, prepared.shape);
        return result;
    }
    const auto old_shape = part.shape;
    part.shape = prepared.shape;
    part.shape_desc = shape;
    part.vertices = std::move(prepared.vertices);
    part.planes = std::move(prepared.planes);
    part.pieces = std::move(prepared.pieces);
    found->second.motion_type = desc.motion_type;
    nksim_shape_destroy(world_, old_shape);
    return NKSIM_OK;
}

nksim_result Session::destroy_object(nksim_object id) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    const auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    for (const auto &[joint, pair] : fixed_joints_)
        if (pair.first == id || pair.second == id) return NKSIM_ERROR_INVALID_STATE;
    for (auto &[other_id, object] : objects_)
        if (other_id != id && object.carrier == found->second.part.body) {
            const auto result = release_object(other_id);
            if (result != NKSIM_OK) return result;
        }
    destroy_part(found->second.part);
    objects_.erase(found);
    return NKSIM_OK;
}

nksim_result Session::create_fixed_joint(nksim_object parent, nksim_object child, nksim_joint &out,
                                         bool measured) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    const auto first = objects_.find(parent), second = objects_.find(child);
    if (first == objects_.end() || second == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (parent == child || second->second.carrier != 0)
        return NKSIM_ERROR_INVALID_STATE;
    for (const auto &[joint, pair] : fixed_joints_)
        if (pair.second == child) return NKSIM_ERROR_INVALID_STATE;
    if (object_dependency_cycle(parent, child)) return NKSIM_ERROR_INVALID_STATE;
    auto a = first->second.part.reference, b = second->second.part.reference;
    if (measured) {
        nksim_body_state first_state{}, second_state{};
        first_state.struct_size = second_state.struct_size = sizeof(nksim_body_state);
        auto result = body_state(first->second.part.body, first_state);
        if (result != NKSIM_OK) return result;
        result = body_state(second->second.part.body, second_state);
        if (result != NKSIM_OK) return result;
        a = make_pose(first_state.position, first_state.rotation);
        b = make_pose(second_state.position, second_state.rotation);
    }
    nksim_joint_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.type = NKSIM_JOINT_FIXED;
    desc.body_a = first->second.part.body;
    desc.body_b = second->second.part.body;
    desc.rotation_a[3] = 1.0;
    // Both joint frames coincide with the selected parent frame.
    double delta[3];
    for (int axis = 0; axis < 3; ++axis) delta[axis] = a.position[axis] - b.position[axis];
    rotate(b.rotation, delta, desc.anchor_b, true);
    const double inverse_b[4] = {-b.rotation[0], -b.rotation[1], -b.rotation[2], b.rotation[3]};
    multiply(inverse_b, a.rotation, desc.rotation_b);
    if (measured) {
        const auto result = nksim_world_begin_topology_update(world_);
        if (result != NKSIM_OK) return result;
    }
    const auto result = nksim_joint_create(world_, &desc, &out);
    if (measured) {
        const auto committed = nksim_world_end_topology_update(world_);
        if (committed != NKSIM_OK) {
            if (result == NKSIM_OK) nksim_joint_destroy(world_, out);
            out = 0;
            return committed;
        }
    }
    if (result == NKSIM_OK) {
        fixed_joints_.emplace(out, std::make_pair(parent, child));
        if (measured) {
            nksim_pose offset{};
            offset.struct_size = sizeof(offset);
            offset.rotation[3] = 1.0;
            for (int axis = 0; axis < 3; ++axis) delta[axis] = b.position[axis] - a.position[axis];
            rotate(a.rotation, delta, offset.position, true);
            const double inverse_a[4] = {-a.rotation[0], -a.rotation[1], -a.rotation[2], a.rotation[3]};
            multiply(inverse_a, b.rotation, offset.rotation);
            measured_fixed_offsets_.emplace(out, offset);
        }
    }
    return result;
}

nksim_result Session::destroy_fixed_joint(nksim_joint joint) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    const auto found = fixed_joints_.find(joint);
    if (found == fixed_joints_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    nksim_joint_destroy(world_, joint);
    fixed_joints_.erase(found);
    measured_fixed_offsets_.erase(joint);
    return NKSIM_OK;
}

nksim_result Session::teleport_object(nksim_object id, const nksim_pose &pose) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    const auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (pose.struct_size < sizeof(pose) || !valid_pose(pose))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (found->second.carrier != 0) {
        const auto released = release_object(id);
        if (released != NKSIM_OK) return released;
    }
    const auto result = place(found->second.part, pose, found->second.motion_type);
    if (result == NKSIM_OK) found->second.part.initial = pose;
    return result;
}

nksim_result Session::drive_object(nksim_object id, const nksim_pose &pose) {
    std::lock_guard lock(mutex);
    const auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (found->second.motion_type != NKSIM_MOTION_KINEMATIC)
        return NKSIM_ERROR_INVALID_STATE;
    if (pose.struct_size < sizeof(pose) || !valid_pose(pose))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    Part *parts[] = {&found->second.part};
    return drive_parts(parts, &pose, 1);
}

nksim_result Session::hold_object(nksim_object id, nksim_body carrier, const nksim_pose &offset) {
    std::lock_guard lock(mutex);
    auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (found->second.motion_type != NKSIM_MOTION_DYNAMIC)
        return NKSIM_ERROR_INVALID_STATE;
    if (offset.struct_size < sizeof(offset) || !valid_pose(offset) || carrier == 0 ||
        carrier == found->second.part.body)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (const auto &[joint, pair] : fixed_joints_)
        if (pair.second == id) return NKSIM_ERROR_INVALID_STATE;
    for (const auto &[other_id, other] : objects_)
        if (other.part.body == carrier && object_dependency_cycle(other_id, id))
            return NKSIM_ERROR_INVALID_STATE;
    nksim_body_state carrier_state{};
    carrier_state.struct_size = sizeof(carrier_state);
    if (const auto result = body_state(carrier, carrier_state); result != NKSIM_OK)
        return result;
    auto &object = found->second;
    if (object.carrier == 0) {
        nksim_body_state object_state{};
        object_state.struct_size = sizeof(object_state);
        if (const auto result = body_state(object.part.body, object_state); result != NKSIM_OK)
            return result;
        object.part.pose = object.part.tick_pose =
            make_pose(object_state.position, object_state.rotation);
        const auto result = host_ != 0
            ? host_submit_body_motion_type(host_, object.part.body, NKSIM_MOTION_KINEMATIC)
            : nksim::resolve_world(world_)->set_body_motion_type(
                  object.part.body, NKSIM_MOTION_KINEMATIC);
        if (result != NKSIM_OK) return result;
    }
    BackendBodyCarrier relation;
    std::copy_n(offset.position, 3, relation.position.begin());
    std::copy_n(offset.rotation, 4, relation.rotation.begin());
    const auto attached = host_ != 0
        ? host_submit_body_carrier(host_, object.part.body, carrier, relation)
        : nksim::resolve_world(world_)->set_body_carrier(object.part.body, carrier, relation);
    if (attached != NKSIM_OK) return attached;
    object.carrier = carrier;
    object.offset = offset;
    return NKSIM_OK;
}

nksim_result Session::release_object(nksim_object id) {
    std::lock_guard lock(mutex);
    auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    auto &object = found->second;
    if (object.carrier == 0) return NKSIM_ERROR_INVALID_STATE;
    const auto result = host_ != 0
        ? host_submit_body_motion_type(host_, object.part.body, NKSIM_MOTION_DYNAMIC)
        : nksim::resolve_world(world_)->set_body_motion_type(
              object.part.body, NKSIM_MOTION_DYNAMIC);
    if (result != NKSIM_OK) return result;
    object.carrier = 0;
    return NKSIM_OK;
}

nksim_result Session::object_carrier(nksim_object id, nksim_body &out) {
    std::lock_guard lock(mutex);
    const auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    out = found->second.carrier;
    if (out == 0) for (const auto &[joint, pair] : fixed_joints_)
        if (pair.second == id) { out = objects_.at(pair.first).part.body; break; }
    return NKSIM_OK;
}

nksim_result Session::object_body(nksim_object id, nksim_body &out) {
    std::lock_guard lock(mutex);
    const auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    out = found->second.part.body;
    return NKSIM_OK;
}

nksim_result Session::set_object_mass(nksim_object id, double mass) {
    if (!std::isfinite(mass) || mass <= 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (found->second.motion_type != NKSIM_MOTION_DYNAMIC) return NKSIM_ERROR_INVALID_STATE;
    return host_ != 0 ? host_submit_body_mass(host_, found->second.part.body, mass)
                      : nksim::resolve_world(world_)->set_body_mass(found->second.part.body, mass);
}

nksim_result Session::exclude_body_pair(nksim_body first, nksim_body second) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    auto world = nksim::resolve_world(world_);
    // Rebuilt material/assembly bodies may acquire new adjacency after a
    // tick. Keep post-seal changes inside an explicit owner-thread edit.
    if (sealed_ && !world->updating_topology()) return NKSIM_ERROR_INVALID_STATE;
    return world->exclude_body_pair(first, second);
}

nksim_result Session::find_object(nksim_body body, nksim_object &out) {
    std::lock_guard lock(mutex);
    for (const auto &[id, object] : objects_)
        if (object.part.body == body) {
            out = id;
            return NKSIM_OK;
        }
    return NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result Session::create_actor(const nksim_actor_part *parts, uint32_t count,
                                   nksim_actor &out) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    if (!parts || count == 0 || count > 256) return NKSIM_ERROR_INVALID_ARGUMENT;
    for (uint32_t index = 0; index < count; ++index)
        // Actor parts move, and an infinite plane cannot.
        if (parts[index].struct_size < sizeof(nksim_actor_part) ||
            !valid_shape(parts[index].shape) || parts[index].shape.type == NKSIM_SHAPE_PLANE ||
            !valid_pose(parts[index].pose))
            return NKSIM_ERROR_INVALID_ARGUMENT;
    Actor actor;
    actor.parts.resize(count);
    auto result = nksim_world_begin_topology_update(world_);
    if (result != NKSIM_OK) return result;
    for (uint32_t index = 0; index < count && result == NKSIM_OK; ++index)
        result = create_part(actor.parts[index], parts[index].shape, parts[index].pose,
                             NKSIM_MOTION_KINEMATIC, 0.0, 1u, 1u);
    const auto committed = nksim_world_end_topology_update(world_);
    if (result == NKSIM_OK) result = committed;
    if (result != NKSIM_OK) {
        for (auto &part : actor.parts) destroy_part(part);
        return result;
    }
    out = next_actor_++;
    actors_.emplace(out, std::move(actor));
    return NKSIM_OK;
}

nksim_result Session::destroy_actor(nksim_actor id) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    const auto found = actors_.find(id);
    if (found == actors_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    for (const auto &part : found->second.parts)
        for (auto &[object_id, object] : objects_)
            if (object.carrier == part.body) {
                const auto result = release_object(object_id);
                if (result != NKSIM_OK) return result;
            }
    batch_topology([&] { for (auto &part : found->second.parts) destroy_part(part); });
    actors_.erase(found);
    return NKSIM_OK;
}

nksim_result Session::push_keyframe(nksim_actor id, double time, const nksim_pose *poses,
                                    uint32_t count) {
    std::lock_guard lock(mutex);
    const auto found = actors_.find(id);
    if (found == actors_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    auto &actor = found->second;
    if (!std::isfinite(time) || !poses || count != actor.parts.size())
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (uint32_t index = 0; index < count; ++index)
        if (poses[index].struct_size < sizeof(nksim_pose) || !valid_pose(poses[index]))
            return NKSIM_ERROR_INVALID_ARGUMENT;
    while (!actor.keyframes.empty() && actor.keyframes.back().time >= time)
        actor.keyframes.pop_back();
    actor.keyframes.push_back({time, std::vector<nksim_pose>(poses, poses + count)});
    return NKSIM_OK;
}

nksim_result Session::actor_body(nksim_actor id, uint32_t part, nksim_body &out) {
    std::lock_guard lock(mutex);
    const auto found = actors_.find(id);
    if (found == actors_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (part >= found->second.parts.size()) return NKSIM_ERROR_INVALID_ARGUMENT;
    out = found->second.parts[part].body;
    return NKSIM_OK;
}

nksim_result Session::raycast(const double origin[3], const double direction[3], double limit,
                              double &out) {
    std::lock_guard lock(mutex);
    double nearest = limit;
    auto test = [&](const Part &part) -> nksim_result {
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        const auto result = body_state(part.body, state);
        if (result != NKSIM_OK) return result;
        double delta[3], local_origin[3], local_direction[3];
        for (int axis = 0; axis < 3; ++axis) delta[axis] = origin[axis] - state.position[axis];
        rotate(state.rotation, delta, local_origin, true);
        rotate(state.rotation, direction, local_direction, true);
        if (part.shape_desc.type == NKSIM_SHAPE_COMPOUND) {
            for (const auto &piece : part.pieces)
                nearest = std::min(nearest, geometry::ray_hull(piece.planes,
                    {local_origin[0], local_origin[1], local_origin[2]},
                    {local_direction[0], local_direction[1], local_direction[2]}, nearest));
            return NKSIM_OK;
        }
        const double hit = part.shape_desc.type == NKSIM_SHAPE_CONVEX ?
            geometry::ray_hull(part.planes, {local_origin[0], local_origin[1], local_origin[2]},
                {local_direction[0], local_direction[1], local_direction[2]}, nearest) :
            ray_shape(part.shape_desc, local_origin, local_direction, nearest);
        nearest = std::min(nearest, hit);
        return NKSIM_OK;
    };
    for (const auto &[id, object] : objects_)
        if (const auto result = test(object.part); result != NKSIM_OK) return result;
    for (const auto &[id, actor] : actors_)
        for (const auto &part : actor.parts)
            if (const auto result = test(part); result != NKSIM_OK) return result;
    out = nearest;
    return NKSIM_OK;
}

nksim_result Session::overlap_free_objects(const nksim_pose &pose, const double half_extents[3],
                                           uint32_t &out) {
    std::lock_guard lock(mutex);
    out = 0;
    for (const auto &[id, object] : objects_) {
        if (object.motion_type != NKSIM_MOTION_DYNAMIC || object.carrier != 0) continue;
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        if (const auto result = body_state(object.part.body, state); result != NKSIM_OK)
            return result;
        bool present = false;
        if (const auto result = part_volume_overlap(pose, half_extents, state, object.part, present);
            result != NKSIM_OK) return result;
        if (present) {
            out = 1;
            break;
        }
    }
    return NKSIM_OK;
}

nksim_result Session::object_overlaps_volume(nksim_object id, const nksim_pose &pose,
                                             const double half_extents[3], uint32_t &out,
                                             bool include_carried) {
    if (pose.struct_size < sizeof(pose) || !valid_pose(pose))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (int axis = 0; axis < 3; ++axis)
        if (!std::isfinite(half_extents[axis]) || half_extents[axis] <= 0.0)
            return NKSIM_ERROR_INVALID_ARGUMENT;
    std::lock_guard lock(mutex);
    out = 0;
    const auto found = objects_.find(id);
    if (found == objects_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    const auto &object = found->second;
    if (object.motion_type != NKSIM_MOTION_DYNAMIC || (!include_carried && object.carrier != 0))
        return NKSIM_OK;
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    if (const auto result = body_state(object.part.body, state); result != NKSIM_OK) return result;
    bool overlaps = false;
    if (const auto result = part_volume_overlap(pose, half_extents, state, object.part,
            overlaps); result != NKSIM_OK) return result;
    out = overlaps ? 1u : 0u;
    return NKSIM_OK;
}

// Every object has at most one motion owner: a rigid parent or a carrier.
bool Session::object_dependency_cycle(nksim_object ancestor, nksim_object child) const {
    for (std::size_t visited = 0; visited <= objects_.size(); ++visited) {
        if (ancestor == child) return true;
        nksim_object parent = 0;
        for (const auto &[joint, pair] : fixed_joints_)
            if (pair.second == ancestor) { parent = pair.first; break; }
        if (parent == 0) {
            const auto found = objects_.find(ancestor);
            if (found != objects_.end())
                for (const auto &[id, object] : objects_)
                    if (object.part.body == found->second.carrier) { parent = id; break; }
        }
        if (parent == 0) return false;
        ancestor = parent;
    }
    return true;
}

nksim_result Session::prepare_object_geometry(const nksim_object_desc &desc,
                                              const double *vertices, uint32_t coordinates,
                                              const uint32_t *piece_counts, uint32_t piece_count,
                                              Part &part, bool require_pose) {
    if (require_pose && (desc.pose.struct_size < sizeof(desc.pose) || !valid_pose(desc.pose)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const bool convex = desc.shape.type == NKSIM_SHAPE_CONVEX;
    const bool compound = desc.shape.type == NKSIM_SHAPE_COMPOUND;
    if (compound) {
        if (!vertices || !piece_counts || piece_count == 0) return NKSIM_ERROR_INVALID_ARGUMENT;
        uint64_t total = 0;
        for (uint32_t i = 0; i < piece_count; ++i) {
            if (piece_counts[i] < 12 || piece_counts[i] > 192 || piece_counts[i] % 3 != 0)
                return NKSIM_ERROR_INVALID_ARGUMENT;
            total += piece_counts[i];
        }
        if (total != coordinates) return NKSIM_ERROR_INVALID_ARGUMENT;
        for (uint32_t i = 0; i < coordinates; ++i)
            if (!std::isfinite(vertices[i])) return NKSIM_ERROR_INVALID_ARGUMENT;
    } else if (piece_count) return NKSIM_ERROR_INVALID_ARGUMENT;
    if (convex) {
        if (!vertices || coordinates < 12 || coordinates > 192 || coordinates % 3 != 0)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        for (uint32_t i = 0; i < coordinates; ++i)
            if (!std::isfinite(vertices[i])) return NKSIM_ERROR_INVALID_ARGUMENT;
    } else if (!compound && coordinates) return NKSIM_ERROR_INVALID_ARGUMENT;
    if (desc.motion_type > NKSIM_MOTION_DYNAMIC || (!convex && !compound && !valid_shape(desc.shape)) ||
        (desc.shape.type == NKSIM_SHAPE_PLANE && desc.motion_type != NKSIM_MOTION_STATIC) ||
        (desc.motion_type == NKSIM_MOTION_DYNAMIC &&
         !(std::isfinite(desc.mass) && desc.mass > 0.0)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (convex) {
        part.vertices.assign(vertices, vertices + coordinates);
        part.planes = geometry::HullPlaneCache::shared().planes(part.vertices);
        if (part.planes.size() < 4) return NKSIM_ERROR_INVALID_ARGUMENT;
    }
    if (compound) {
        uint32_t offset = 0;
        for (uint32_t i = 0; i < piece_count; ++i) {
            HullPiece piece;
            piece.vertices.assign(vertices + offset, vertices + offset + piece_counts[i]);
            piece.planes = geometry::HullPlaneCache::shared().planes(piece.vertices);
            if (piece.planes.size() < 4) return NKSIM_ERROR_INVALID_ARGUMENT;
            part.pieces.push_back(std::move(piece));
            offset += piece_counts[i];
        }
    }
    return NKSIM_OK;
}

nksim_result Session::create_part_shape(Part &part, const nksim_shape_desc &shape) {
    if (shape.type == NKSIM_SHAPE_CONVEX)
        return nksim_shape_create_convex(world_, part.vertices.data(), part.vertices.size(), &part.shape);
    if (shape.type != NKSIM_SHAPE_COMPOUND)
        return nksim_shape_create(world_, &shape, &part.shape);
    std::vector<nksim_shape> children;
    std::vector<nksim_shape_pose> poses(part.pieces.size());
    nksim_result result = NKSIM_OK;
    for (uint32_t i = 0; i < part.pieces.size(); ++i) {
        nksim_shape child = 0;
        const auto &vertices = part.pieces[i].vertices;
        result = nksim_shape_create_convex(world_, vertices.data(), vertices.size(), &child);
        if (result != NKSIM_OK) break;
        children.push_back(child);
        poses[i].rotation[3] = 1.0;
    }
    if (result == NKSIM_OK)
        result = nksim_shape_create_compound(world_, children.data(), poses.data(), children.size(), &part.shape);
    // The compound copies each child geometry, so temporary handles are never retained.
    for (const auto child : children) nksim_shape_destroy(world_, child);
    return result;
}

nksim_result Session::create_part(Part &part, const nksim_shape_desc &shape, const nksim_pose &pose,
                                  uint32_t motion_type, double mass, uint32_t layer, uint32_t mask,
                                  uint64_t rest_contact_group,
                                  const nksim_surface *surface,
                                  const nksim_object_desc *inertial) {
    part.shape_desc = shape;
    part.initial = part.pose = part.tick_pose = pose;
    nkscene_transaction transaction = 0;
    if (nkscene_transaction_begin(scene_, &transaction) != NKS_OK) return NKSIM_ERROR_SCENE;
    const auto transform = scene_transform(pose);
    if (nkscene_tx_create_node(transaction, &part.node) != NKS_OK ||
        nkscene_tx_set_transform(transaction, part.node, &transform) != NKS_OK) {
        nkscene_transaction_cancel(transaction);
        return NKSIM_ERROR_SCENE;
    }
    nkscene_change_set changes = 0;
    if (nkscene_transaction_commit_with_changes(transaction, &changes) != NKS_OK)
        return NKSIM_ERROR_SCENE;
    if (changes != 0) nkscene_change_set_destroy(changes);
    auto shape_desc = shape;
    shape_desc.struct_size = sizeof(shape_desc);
    auto result = create_part_shape(part, shape_desc);
    if (result != NKSIM_OK) {
        destroy_part(part);
        return result;
    }
    if (surface && (result = nksim_shape_set_surface(world_, part.shape, surface)) != NKSIM_OK) {
        destroy_part(part);
        return result;
    }
    nksim_body_desc body{};
    body.struct_size = sizeof(body);
    body.node = part.node;
    body.motion_type = motion_type;
    body.mass = mass;
    body.shape = part.shape;
    body.collision_layer = layer;
    body.collision_mask = mask;
    body.rest_contact_group = rest_contact_group;
    if (inertial && inertial->has_inertial_properties) {
        body.has_inertial_properties = inertial->has_inertial_properties;
        std::copy_n(inertial->center_of_mass, 3, body.center_of_mass);
        std::copy_n(inertial->inertia_tensor, 9, body.inertia_tensor);
    }
    if ((result = nksim_body_create(world_, &body, &part.body)) != NKSIM_OK) {
        destroy_part(part);
        return result;
    }
    // The scene transform stores floats. Capture the actual native rest frame,
    // rather than assuming the input doubles survived that boundary unchanged.
    nksim_body_state reference{};
    reference.struct_size = sizeof(reference);
    if ((result = nksim_body_get_state(world_, part.body, &reference)) != NKSIM_OK) {
        destroy_part(part);
        return result;
    }
    part.reference = make_pose(reference.position, reference.rotation);
    return NKSIM_OK;
}

void Session::destroy_part(Part &part) {
    if (part.body != 0) nksim_body_destroy(world_, part.body);
    if (part.shape != 0) nksim_shape_destroy(world_, part.shape);
    part.body = 0;
    part.shape = 0;
    if (part.node.value == 0) return;
    nkscene_transaction transaction = 0;
    if (nkscene_transaction_begin(scene_, &transaction) != NKS_OK) return;
    if (nkscene_tx_destroy_node(transaction, part.node) != NKS_OK) {
        nkscene_transaction_cancel(transaction);
        return;
    }
    nkscene_change_set changes = 0;
    if (nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK &&
        changes != 0)
        nkscene_change_set_destroy(changes);
    part.node = {};
}

// Moves a part at rest while not hosted: its body, and a kinematic part's node.
nksim_result Session::place(Part &part, const nksim_pose &pose, uint32_t motion_type) {
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    auto result = nksim_body_get_state(world_, part.body, &state);
    if (result != NKSIM_OK) return result;
    std::copy_n(pose.position, 3, state.position);
    std::copy_n(pose.rotation, 4, state.rotation);
    std::fill(std::begin(state.linear_velocity), std::end(state.linear_velocity), 0.0);
    std::fill(std::begin(state.angular_velocity), std::end(state.angular_velocity), 0.0);
    state.sleeping = 1;
    if ((result = nksim_body_set_state(world_, part.body, &state)) != NKSIM_OK) return result;
    if (motion_type == NKSIM_MOTION_KINEMATIC) {
        nkscene_transaction transaction = 0;
        if (nkscene_transaction_begin(scene_, &transaction) != NKS_OK) return NKSIM_ERROR_SCENE;
        const auto transform = scene_transform(pose);
        if (nkscene_tx_set_transform(transaction, part.node, &transform) != NKS_OK) {
            nkscene_transaction_cancel(transaction);
            return NKSIM_ERROR_SCENE;
        }
        nkscene_change_set changes = 0;
        if (nkscene_transaction_commit_with_changes(transaction, &changes) != NKS_OK)
            return NKSIM_ERROR_SCENE;
        if (changes != 0) nkscene_change_set_destroy(changes);
    }
    part.pose = part.tick_pose = pose;
    return NKSIM_OK;
}

} // namespace nksim::session_detail
