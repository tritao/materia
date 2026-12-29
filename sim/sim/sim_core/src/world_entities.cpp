#include "internal.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <utility>
#include <vector>

namespace nksim {

namespace {

bool valid_motion_type(std::uint32_t motion_type) noexcept {
    return motion_type == NKSIM_MOTION_STATIC || motion_type == NKSIM_MOTION_KINEMATIC ||
        motion_type == NKSIM_MOTION_DYNAMIC;
}

bool valid_inertial_properties(const nksim_body_desc &desc) noexcept {
    if (desc.has_inertial_properties > 1) return false;
    if (!desc.has_inertial_properties) return true;
    for (double value : desc.center_of_mass) if (!std::isfinite(value)) return false;
    const double *m = desc.inertia_tensor;
    for (double value : desc.inertia_tensor) if (!std::isfinite(value)) return false;
    const double scale = std::max({std::abs(m[0]), std::abs(m[1]), std::abs(m[2]),
        std::abs(m[3]), std::abs(m[4]), std::abs(m[5]), std::abs(m[6]),
        std::abs(m[7]), std::abs(m[8])});
    if (scale == 0.0) return false;
    const double epsilon = scale * 1e-10;
    return std::abs(m[1]-m[3]) <= epsilon && std::abs(m[2]-m[6]) <= epsilon &&
        std::abs(m[5]-m[7]) <= epsilon && m[0] > epsilon &&
        m[0]*m[4]-m[1]*m[3] > epsilon*epsilon &&
        m[0]*(m[4]*m[8]-m[5]*m[7])-m[1]*(m[3]*m[8]-m[5]*m[6])+
            m[2]*(m[3]*m[7]-m[4]*m[6]) > epsilon*epsilon*epsilon;
}

bool valid_joint_type(std::uint32_t type) noexcept {
    return type == NKSIM_JOINT_FIXED || type == NKSIM_JOINT_REVOLUTE ||
        type == NKSIM_JOINT_PRISMATIC || type == NKSIM_JOINT_HELICAL;
}

bool valid_shape_desc(const nksim_shape_desc &desc) noexcept {
    switch (desc.type) {
    case NKSIM_SHAPE_BOX:
        return std::isfinite(desc.parameters[0]) && std::isfinite(desc.parameters[1]) &&
            std::isfinite(desc.parameters[2]) && desc.parameters[0] > 0.0 &&
            desc.parameters[1] > 0.0 && desc.parameters[2] > 0.0;
    case NKSIM_SHAPE_SPHERE:
        return std::isfinite(desc.parameters[0]) && desc.parameters[0] > 0.0;
    case NKSIM_SHAPE_CAPSULE:
    case NKSIM_SHAPE_CYLINDER:
        return std::isfinite(desc.parameters[0]) && std::isfinite(desc.parameters[1]) &&
            desc.parameters[0] > 0.0 && desc.parameters[1] > 0.0;
    case NKSIM_SHAPE_PLANE: {
        const double length = std::sqrt(desc.parameters[0] * desc.parameters[0] +
                                         desc.parameters[1] * desc.parameters[1] +
                                         desc.parameters[2] * desc.parameters[2]);
        return std::isfinite(length) && length > 0.0 && std::isfinite(desc.parameters[3]);
    }
    default:
        return false;
    }
}

BackendBodyDesc describe_body(const nksim_body_desc &desc, const Shape *shape,
                              const std::array<double, 3> &position,
                              const std::array<double, 4> &rotation) {
    BackendBodyDesc backend_desc{};
    backend_desc.motion_type = desc.motion_type;
    backend_desc.mass = desc.mass;
    backend_desc.position = position;
    backend_desc.rotation = rotation;
    backend_desc.collision_layer = desc.collision_layer;
    backend_desc.collision_mask = desc.collision_mask;
    backend_desc.rest_contact_group = desc.rest_contact_group;
    backend_desc.has_inertial_properties = desc.has_inertial_properties != 0;
    std::copy_n(desc.center_of_mass, 3, backend_desc.center_of_mass.begin());
    std::copy_n(desc.inertia_tensor, 9, backend_desc.inertia_tensor.begin());
    if (shape) {
        backend_desc.shape_type = shape->desc.type == NKSIM_SHAPE_COMPOUND
            ? static_cast<std::uint32_t>(NKSIM_SHAPE_BOX) : shape->desc.type;
        backend_desc.shape_vertices = shape->convex_vertices;
        std::copy(std::begin(shape->desc.parameters), std::end(shape->desc.parameters),
                  backend_desc.shape_parameters.begin());
        if (shape->desc.type == NKSIM_SHAPE_COMPOUND) backend_desc.shape_parts = shape->parts;
        else {
            BackendShapePart part{};
            part.type = shape->desc.type;
            part.parameters = backend_desc.shape_parameters;
            part.vertices = shape->convex_vertices;
            part.margin = shape->margin;
            part.gap = shape->gap;
            copy_surface(shape->surface, part);
            backend_desc.shape_parts.push_back(std::move(part));
        }
    }
    return backend_desc;
}

} // namespace

void World::initialize_body_state(Body &body, const std::array<double, 3> &position,
                                  const std::array<double, 4> &rotation) noexcept {
    body.state = {};
    body.state.struct_size = sizeof(body.state);
    body.state.body = body.handle;
    body.state.node = body.desc.node;
    std::copy(position.begin(), position.end(), std::begin(body.state.position));
    std::copy(rotation.begin(), rotation.end(), std::begin(body.state.rotation));
    body.state.rotation[3] = rotation[3];
}

nksim_result World::create_shape(const nksim_shape_desc &desc, nksim_shape *out_shape) {
    if (!owns_thread() || !out_shape)
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    if (!valid_struct_size(desc.struct_size, sizeof(desc)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!valid_shape_desc(desc))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    auto [handle, shape] = shapes.create();
    if (!shape)
        return NKSIM_ERROR_OUT_OF_MEMORY;
    shape->handle = handle;
    shape->desc = desc;
    *out_shape = handle;
    return NKSIM_OK;
}

nksim_result World::create_convex_shape(const double *vertices, std::uint32_t count,
                                        nksim_shape *out_shape) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!vertices || !out_shape || count < 4 || count > 64)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    std::array<double, 3> minimum{INFINITY, INFINITY, INFINITY};
    std::array<double, 3> maximum{-INFINITY, -INFINITY, -INFINITY};
    for (std::uint32_t i = 0; i < count * 3; ++i) {
        if (!std::isfinite(vertices[i])) return NKSIM_ERROR_INVALID_ARGUMENT;
        minimum[i % 3] = std::min(minimum[i % 3], vertices[i]);
        maximum[i % 3] = std::max(maximum[i % 3], vertices[i]);
    }
    nksim_shape_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.type = NKSIM_SHAPE_BOX;
    for (int axis = 0; axis < 3; ++axis)
        desc.parameters[axis] = (maximum[axis] - minimum[axis]) * 0.5;
    nksim_shape shape = 0;
    const auto result = create_shape(desc, &shape);
    if (result != NKSIM_OK) return result;
    auto *stored = shapes.get(shape);
    stored->desc.type = NKSIM_SHAPE_CONVEX;
    stored->convex_vertices.reserve(count * 3);
    for (std::uint32_t i = 0; i < count * 3; ++i)
        stored->convex_vertices.push_back(static_cast<float>(vertices[i]));
    *out_shape = shape;
    return NKSIM_OK;
}

nksim_result World::create_compound_shape(const nksim_shape *children,
        const nksim_shape_pose *poses, std::uint32_t count, nksim_shape *out_shape) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!children || !poses || !out_shape || count == 0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    std::vector<BackendShapePart> parts;
    parts.reserve(count);
    std::array<double, 3> half{};
    for (std::uint32_t index = 0; index < count; ++index) {
        const auto *child = shapes.get(children[index]);
        if (!child) return NKSIM_ERROR_INVALID_HANDLE;
        if (child->desc.type == NKSIM_SHAPE_COMPOUND || child->desc.type == NKSIM_SHAPE_PLANE)
            return NKSIM_ERROR_UNSUPPORTED;
        BackendShapePart part{};
        part.type = child->desc.type;
        std::copy(std::begin(child->desc.parameters), std::end(child->desc.parameters),
                  part.parameters.begin());
        part.vertices = child->convex_vertices;
        part.margin = child->margin;
        part.gap = child->gap;
        copy_surface(child->surface, part);
        double quaternion_length = 0.0;
        for (int axis = 0; axis < 3; ++axis) {
            if (!std::isfinite(poses[index].position[axis])) return NKSIM_ERROR_INVALID_ARGUMENT;
            part.position[axis] = poses[index].position[axis];
        }
        for (int axis = 0; axis < 4; ++axis) {
            if (!std::isfinite(poses[index].rotation[axis])) return NKSIM_ERROR_INVALID_ARGUMENT;
            part.rotation[axis] = poses[index].rotation[axis];
            quaternion_length += part.rotation[axis] * part.rotation[axis];
        }
        if (quaternion_length < 1e-20) return NKSIM_ERROR_INVALID_ARGUMENT;
        normalize_quaternion(part.rotation);
        double radius = 0.0;
        switch (part.type) {
        case NKSIM_SHAPE_BOX:
            radius = std::sqrt(part.parameters[0] * part.parameters[0] +
                               part.parameters[1] * part.parameters[1] +
                               part.parameters[2] * part.parameters[2]);
            break;
        case NKSIM_SHAPE_SPHERE: radius = part.parameters[0]; break;
        case NKSIM_SHAPE_CAPSULE: radius = part.parameters[0] + part.parameters[1] * 0.5; break;
        case NKSIM_SHAPE_CYLINDER:
            radius = std::sqrt(part.parameters[0] * part.parameters[0] +
                               0.25 * part.parameters[1] * part.parameters[1]);
            break;
        case NKSIM_SHAPE_CONVEX:
            for (std::size_t vertex = 0; vertex < part.vertices.size(); vertex += 3) {
                const double x = part.vertices[vertex], y = part.vertices[vertex + 1],
                             z = part.vertices[vertex + 2];
                radius = std::max(radius, std::sqrt(x*x + y*y + z*z));
            }
            break;
        default: return NKSIM_ERROR_UNSUPPORTED;
        }
        for (int axis = 0; axis < 3; ++axis)
            half[axis] = std::max(half[axis], std::abs(part.position[axis]) + radius);
        parts.push_back(std::move(part));
    }
    auto [handle, shape] = shapes.create();
    if (!shape) return NKSIM_ERROR_OUT_OF_MEMORY;
    shape->handle = handle;
    shape->desc.struct_size = sizeof(shape->desc);
    shape->desc.type = NKSIM_SHAPE_COMPOUND;
    for (int axis = 0; axis < 3; ++axis) shape->desc.parameters[axis] = half[axis];
    shape->parts = std::move(parts);
    *out_shape = handle;
    return NKSIM_OK;
}

nksim_result World::set_shape_contact(nksim_shape shape_handle, double margin, double gap) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!std::isfinite(margin) || !std::isfinite(gap) || margin < 0.0 || gap < 0.0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    auto *shape = shapes.get(shape_handle);
    if (!shape) return NKSIM_ERROR_INVALID_HANDLE;
    bool in_use = false;
    bodies.for_each([&](nksim_body, const Body &body) { in_use |= body.desc.shape == shape_handle; });
    if (in_use) return NKSIM_ERROR_INVALID_STATE;
    shape->margin = margin;
    shape->gap = gap;
    for (auto &part : shape->parts) { part.margin = margin; part.gap = gap; }
    return NKSIM_OK;
}

nksim_result World::set_shape_surface(nksim_shape shape_handle, const nksim_surface &surface) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!valid_struct_size(surface.struct_size, sizeof(surface)) ||
        (surface.friction_dimensions != 0 && surface.friction_dimensions != 1 &&
         surface.friction_dimensions != 3 && surface.friction_dimensions != 4 &&
         surface.friction_dimensions != 6) ||
        !std::isfinite(surface.contact_time_constant) || surface.contact_time_constant < 0.0 ||
        !std::isfinite(surface.contact_damping_ratio) || surface.contact_damping_ratio < 0.0 ||
        surface.contact_filter > NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (const double value : surface.friction)
        if (!std::isfinite(value) || value < 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
    auto *shape = shapes.get(shape_handle);
    if (!shape) return NKSIM_ERROR_INVALID_HANDLE;
    bool in_use = false;
    bodies.for_each([&](nksim_body, const Body &body) { in_use |= body.desc.shape == shape_handle; });
    if (in_use) return NKSIM_ERROR_INVALID_STATE;
    shape->surface = surface;
    for (auto &part : shape->parts) copy_surface(surface, part);
    return NKSIM_OK;
}

nksim_result World::create_contact_pair(const nksim_contact_pair_desc &desc) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!valid_struct_size(desc.struct_size, sizeof(desc)) || desc.body_a == desc.body_b)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto *body_a = bodies.get(desc.body_a);
    const auto *body_b = bodies.get(desc.body_b);
    if (!body_a || !body_b) return NKSIM_ERROR_INVALID_HANDLE;
    const auto part_count = [&](const Body &body) -> std::size_t {
        const auto *shape = shapes.get(body.desc.shape);
        if (!shape) return 0;
        return shape->desc.type == NKSIM_SHAPE_COMPOUND ? shape->parts.size() : 1;
    };
    if (desc.part_a >= part_count(*body_a) || desc.part_b >= part_count(*body_b))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    BackendContactPair pair{};
    pair.body_a = body_a->backend_body;
    pair.part_a = desc.part_a;
    pair.body_b = body_b->backend_body;
    pair.part_b = desc.part_b;
    copy_surface(desc.surface, pair.surface);
    return ready_backend().contact_pair_create(pair);
}

nksim_result World::set_exclusions(const nksim_body *handles, uint32_t body_count, const uint32_t *pairs,
                                   uint32_t pair_count) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if ((body_count && !handles) || (pair_count && !pairs) || pair_count % 2 != 0) return NKSIM_ERROR_INVALID_ARGUMENT;
    std::vector<std::uint64_t> backend_bodies;
    for (uint32_t index = 0; index < body_count; ++index) {
        const auto *body = bodies.get(handles[index]);
        if (!body) return NKSIM_ERROR_INVALID_HANDLE;
        backend_bodies.push_back(body->backend_body);
    }
    std::vector<std::pair<std::uint64_t, std::uint64_t>> excluded;
    for (uint32_t index = 0; index < pair_count; index += 2) {
        if (pairs[index] >= body_count || pairs[index + 1] >= body_count || pairs[index] == pairs[index + 1])
            return NKSIM_ERROR_INVALID_ARGUMENT;
        const auto a = backend_bodies[pairs[index]], b = backend_bodies[pairs[index + 1]];
        excluded.emplace_back(std::min(a, b), std::max(a, b));
    }
    return ready_backend().exclusions_set(backend_bodies, excluded);
}

nksim_result World::destroy_shape(nksim_shape shape) {
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    if (!shapes.get(shape))
        return NKSIM_ERROR_INVALID_HANDLE;
    bool in_use = false;
    bodies.for_each([&](nksim_body, const Body &body) { in_use |= body.desc.shape == shape; });
    if (in_use)
        return NKSIM_ERROR_INVALID_STATE;
    shapes.remove(shape);
    return NKSIM_OK;
}

nksim_result World::create_body(const nksim_body_desc &desc, nksim_body *out_body) {
    if (!owns_thread() || !out_body)
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    if (!valid_struct_size(desc.struct_size, sizeof(desc)) || !valid_motion_type(desc.motion_type) ||
        !valid_inertial_properties(desc))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (desc.motion_type == NKSIM_MOTION_DYNAMIC && !finite_positive(desc.mass))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const Shape *shape = nullptr;
    if (desc.shape) {
        shape = shapes.get(desc.shape);
        if (!shape)
            return NKSIM_ERROR_INVALID_HANDLE;
    }
    std::array<double, 3> position{};
    std::array<double, 4> rotation{};
    auto result = node_pose(desc.node, position, rotation);
    if (result != NKSIM_OK)
        return result;

    auto [handle, body] = bodies.create();
    if (!body)
        return NKSIM_ERROR_OUT_OF_MEMORY;
    body->handle = handle;
    body->desc = desc;
    initialize_body_state(*body, position, rotation);
    const auto backend_desc = describe_body(desc, shape, position, rotation);
    std::uint64_t backend_body = 0;
    result = ready_backend().body_create(backend_desc, &backend_body);
    if (result != NKSIM_OK) {
        bodies.remove(handle);
        return result;
    }
    body->backend_body = backend_body;
    body->initial_state = body->state;
    *out_body = handle;
    return NKSIM_OK;
}

nksim_result World::destroy_body(nksim_body body) {
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    if (!bodies.get(body))
        return NKSIM_ERROR_INVALID_HANDLE;
    bool in_use = false;
    joints.for_each([&](nksim_joint, const Joint &joint) {
        in_use |= joint.desc.body_a == body || joint.desc.body_b == body;
    });
    if (in_use)
        return NKSIM_ERROR_INVALID_STATE;
    const auto *value = bodies.get(body);
    const auto result = backend->body_destroy(value->backend_body);
    if (result != NKSIM_OK)
        return result;
    bodies.remove(body);
    return NKSIM_OK;
}

nksim_result World::get_body_state(nksim_body body, nksim_body_state *out_state) const {
    if (!out_state || !valid_struct_size(out_state->struct_size, sizeof(*out_state)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    const auto *value = bodies.get(body);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    *out_state = value->state;
    return NKSIM_OK;
}

nksim_result World::set_body_state(nksim_body body, const nksim_body_state &state) {
    if (!owns_thread() || !valid_struct_size(state.struct_size, sizeof(state)))
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    auto *value = bodies.get(body);
    if (!value || state.body != body)
        return NKSIM_ERROR_INVALID_HANDLE;
    const auto previous = value->state;
    value->state = state;
    value->state.struct_size = sizeof(value->state);
    value->state.body = body;
    value->state.node = value->desc.node;
    const auto result = set_backend_body_state(*value);
    if (result != NKSIM_OK) { value->state = previous; return result; }
    value->kinematic_continuous = false;
    value->kinematic_drive_pending = false;
    // F4: a root's new pose (or a reset child's zeroed joint) can move other
    // bodies kinematically in the backend; pull every body/joint's resulting
    // state back so an immediate get_body_state/get_joint_state observes it,
    // not just the next step().
    return pull_backend_state();
}

nksim_result World::reconfigure_body(nksim_body body, const nksim_body_desc &desc) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (topology_update_open) return NKSIM_ERROR_INVALID_STATE;
    auto *value = bodies.get(body);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    if (!valid_struct_size(desc.struct_size, sizeof(desc)) || desc.node.value != value->desc.node.value ||
        !valid_motion_type(desc.motion_type) || !valid_inertial_properties(desc) ||
        (!std::isfinite(desc.mass) || desc.mass < 0.0 ||
         (desc.motion_type == NKSIM_MOTION_DYNAMIC && desc.mass <= 0.0)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const Shape *shape = desc.shape ? shapes.get(desc.shape) : nullptr;
    if (desc.shape && !shape) return NKSIM_ERROR_INVALID_HANDLE;
    if (shape && shape->desc.type == NKSIM_SHAPE_PLANE && desc.motion_type != NKSIM_MOTION_STATIC)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    std::array<double, 3> position{};
    std::array<double, 4> rotation{};
    std::copy_n(value->initial_state.position, 3, position.begin());
    std::copy_n(value->initial_state.rotation, 4, rotation.begin());
    const auto result = ready_backend().body_reconfigure(
        value->backend_body, describe_body(desc, shape, position, rotation));
    if (result != NKSIM_OK) return result;
    const bool changed_motion = value->desc.motion_type != desc.motion_type;
    value->desc = desc;
    if (changed_motion) {
        value->kinematic_continuous = false;
        value->kinematic_drive_pending = false;
        if (desc.motion_type != NKSIM_MOTION_KINEMATIC) value->kinematic_carrier = 0;
    }
    return NKSIM_OK;
}

nksim_result World::set_body_mass(nksim_body body, double mass) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!finite_positive(mass)) return NKSIM_ERROR_INVALID_ARGUMENT;
    auto *value = bodies.get(body);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    if (value->desc.motion_type == NKSIM_MOTION_STATIC)
        return NKSIM_ERROR_INVALID_STATE;
    const auto previous = value->desc.mass;
    value->desc.mass = mass;
    const auto result = ready_backend().body_set_mass(value->backend_body, mass);
    if (result != NKSIM_OK) value->desc.mass = previous;
    return result;
}

nksim_result World::exclude_body_pair(nksim_body first, nksim_body second) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (first == second) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto *a = bodies.get(first), *b = bodies.get(second);
    if (!a || !b) return NKSIM_ERROR_INVALID_HANDLE;
    return ready_backend().body_exclude_pair(a->backend_body, b->backend_body);
}

nksim_result World::set_body_motion_type(nksim_body body, std::uint32_t motion_type) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    auto *value = bodies.get(body);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    if (motion_type != NKSIM_MOTION_DYNAMIC && motion_type != NKSIM_MOTION_KINEMATIC)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (value->desc.motion_type == motion_type) return NKSIM_OK;
    if (value->desc.motion_type != NKSIM_MOTION_DYNAMIC &&
        value->desc.motion_type != NKSIM_MOTION_KINEMATIC)
        return NKSIM_ERROR_INVALID_STATE;
    const auto result = ready_backend().body_set_motion_type(value->backend_body, motion_type,
                                                             value->desc.mass);
    if (result != NKSIM_OK) return result;
    value->desc.motion_type = motion_type;
    if (motion_type != NKSIM_MOTION_KINEMATIC) value->kinematic_carrier = 0;
    value->kinematic_continuous = false;
    value->kinematic_drive_pending = false;
    return NKSIM_OK;
}

nksim_result World::set_body_carrier(nksim_body body, nksim_body carrier, const BackendBodyCarrier &offset) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    auto *value = bodies.get(body);
    const auto *parent = bodies.get(carrier);
    if (!value || !parent) return NKSIM_ERROR_INVALID_HANDLE;
    if (body == carrier || value->desc.motion_type != NKSIM_MOTION_KINEMATIC)
        return NKSIM_ERROR_INVALID_STATE;
    BackendBodyCarrier relation;
    relation.carrier = parent->backend_body;
    relation.position = offset.position;
    relation.rotation = offset.rotation;
    const auto result = ready_backend().body_set_carrier(value->backend_body, relation);
    if (result == NKSIM_OK) value->kinematic_carrier = carrier;
    return result;
}

nksim_result World::set_joint_state(nksim_joint joint, double position, double velocity) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!std::isfinite(position) || !std::isfinite(velocity)) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto *value = joints.get(joint);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    if (value->desc.type == NKSIM_JOINT_FIXED) return NKSIM_ERROR_UNSUPPORTED;
    const auto result = ready_backend().joint_set_state(value->backend_joint, position, velocity);
    if (result != NKSIM_OK) return result;
    // Pull every body the joint carries, as set_body_state does, so reads
    // before the next step observe the new pose.
    return pull_backend_state();
}

nksim_result World::drive_body(nksim_body body, const nksim_body_state &state) {
    if (!owns_thread() || !valid_struct_size(state.struct_size, sizeof(state)))
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    auto *value = bodies.get(body);
    if (!value || state.body != body)
        return NKSIM_ERROR_INVALID_HANDLE;
    if (value->desc.motion_type != NKSIM_MOTION_KINEMATIC)
        return NKSIM_ERROR_INVALID_STATE;
    std::array<double, 4> rotation{};
    std::copy(std::begin(state.rotation), std::end(state.rotation), rotation.begin());
    for (int axis = 0; axis < 3; ++axis)
        if (!std::isfinite(state.position[axis]) || !std::isfinite(state.linear_velocity[axis]) ||
            !std::isfinite(state.angular_velocity[axis]))
            return NKSIM_ERROR_INVALID_ARGUMENT;
    for (const double component : rotation)
        if (!std::isfinite(component))
            return NKSIM_ERROR_INVALID_ARGUMENT;
    normalize_quaternion(rotation);
    value->kinematic_drive = state;
    value->kinematic_drive.struct_size = sizeof(value->kinematic_drive);
    value->kinematic_drive.body = body;
    value->kinematic_drive.node = value->desc.node;
    std::copy(rotation.begin(), rotation.end(), std::begin(value->kinematic_drive.rotation));
    value->kinematic_drive_pending = true;
    return NKSIM_OK;
}

nksim_result World::reset_body(nksim_body body) {
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    auto *value = bodies.get(body);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    const auto previous = value->state;
    value->state = value->initial_state;
    const auto result = set_backend_body_state(*value, true);
    if (result != NKSIM_OK) { value->state = previous; return result; }
    value->kinematic_continuous = false;
    value->kinematic_drive_pending = false;
    return pull_backend_state();
}

nksim_result World::create_joint(const nksim_joint_desc &desc, nksim_joint *out_joint) {
    if (!owns_thread() || !out_joint)
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    if (!valid_struct_size(desc.struct_size, sizeof(desc)) || !valid_joint_type(desc.type))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto *body_a = bodies.get(desc.body_a);
    const auto *body_b = bodies.get(desc.body_b);
    if (!body_a || !body_b)
        return NKSIM_ERROR_INVALID_HANDLE;
    auto [handle, joint] = joints.create();
    if (!joint)
        return NKSIM_ERROR_OUT_OF_MEMORY;
    joint->handle = handle;
    joint->desc = {};
    joint->desc.struct_size = sizeof(joint->desc);
    joint->desc.type = desc.type;
    joint->desc.body_a = desc.body_a;
    joint->desc.body_b = desc.body_b;
    std::copy(std::begin(desc.anchor_a), std::end(desc.anchor_a), std::begin(joint->desc.anchor_a));
    std::copy(std::begin(desc.anchor_b), std::end(desc.anchor_b), std::begin(joint->desc.anchor_b));
    std::copy(std::begin(desc.axis_a), std::end(desc.axis_a), std::begin(joint->desc.axis_a));
    joint->desc.lower_limit = desc.lower_limit;
    joint->desc.upper_limit = desc.upper_limit;
    joint->desc.max_force = desc.max_force;
    std::copy(std::begin(desc.rotation_a), std::end(desc.rotation_a), std::begin(joint->desc.rotation_a));
    std::copy(std::begin(desc.rotation_b), std::end(desc.rotation_b), std::begin(joint->desc.rotation_b));
    std::array<double, 4> normalized_rotation_a{
        joint->desc.rotation_a[0], joint->desc.rotation_a[1],
        joint->desc.rotation_a[2], joint->desc.rotation_a[3]};
    std::array<double, 4> normalized_rotation_b{
        joint->desc.rotation_b[0], joint->desc.rotation_b[1],
        joint->desc.rotation_b[2], joint->desc.rotation_b[3]};
    normalize_quaternion(normalized_rotation_a);
    normalize_quaternion(normalized_rotation_b);
    std::copy(normalized_rotation_a.begin(), normalized_rotation_a.end(), std::begin(joint->desc.rotation_a));
    std::copy(normalized_rotation_b.begin(), normalized_rotation_b.end(), std::begin(joint->desc.rotation_b));
    joint->state = {};
    joint->state.struct_size = sizeof(joint->state);
    joint->state.joint = handle;
    BackendJointDesc backend_desc{};
    backend_desc.type = joint->desc.type;
    backend_desc.body_a = body_a->backend_body;
    backend_desc.body_b = body_b->backend_body;
    std::copy(std::begin(joint->desc.anchor_a), std::end(joint->desc.anchor_a), backend_desc.anchor_a.begin());
    std::copy(std::begin(joint->desc.anchor_b), std::end(joint->desc.anchor_b), backend_desc.anchor_b.begin());
    std::copy(std::begin(joint->desc.axis_a), std::end(joint->desc.axis_a), backend_desc.axis_a.begin());
    backend_desc.lower_limit = joint->desc.lower_limit;
    backend_desc.upper_limit = joint->desc.upper_limit;
    backend_desc.max_force = joint->desc.max_force;
    std::copy(std::begin(joint->desc.rotation_a), std::end(joint->desc.rotation_a), backend_desc.rotation_a.begin());
    std::copy(std::begin(joint->desc.rotation_b), std::end(joint->desc.rotation_b), backend_desc.rotation_b.begin());
    {
        if (!std::isfinite(desc.armature) || !std::isfinite(desc.damping) ||
            !std::isfinite(desc.friction_loss) || desc.armature < 0.0 || desc.damping < 0.0 ||
            desc.friction_loss < 0.0) {
            joints.remove(handle);
            return NKSIM_ERROR_INVALID_ARGUMENT;
        }
        joint->desc.armature = backend_desc.armature = desc.armature;
        joint->desc.damping = backend_desc.damping = desc.damping;
        joint->desc.friction_loss = backend_desc.friction_loss = desc.friction_loss;
    }
    {
        bool valid = std::isfinite(desc.limit_time_constant) && desc.limit_time_constant >= 0.0 &&
            std::isfinite(desc.limit_damping_ratio) && desc.limit_damping_ratio >= 0.0;
        for (const double value : desc.limit_impedance) valid = valid && std::isfinite(value);
        if (!valid) {
            joints.remove(handle);
            return NKSIM_ERROR_INVALID_ARGUMENT;
        }
        joint->desc.limit_time_constant = backend_desc.limit_time_constant = desc.limit_time_constant;
        joint->desc.limit_damping_ratio = backend_desc.limit_damping_ratio = desc.limit_damping_ratio;
        std::copy(std::begin(desc.limit_impedance), std::end(desc.limit_impedance),
                  std::begin(joint->desc.limit_impedance));
        std::copy(std::begin(desc.limit_impedance), std::end(desc.limit_impedance),
                  backend_desc.limit_impedance.begin());
    }
    {
        // A helix needs a finite nonzero lead; every other joint states none.
        const bool helical = desc.type == NKSIM_JOINT_HELICAL;
        const bool finite = std::isfinite(desc.lead) && std::isfinite(desc.lead_stiffness) &&
            std::isfinite(desc.lead_damping_ratio) && std::isfinite(desc.lead_armature);
        const bool valid = finite && (helical
            ? desc.lead != 0.0 && desc.lead_stiffness >= 0.0 && desc.lead_damping_ratio >= 0.0 &&
                desc.lead_armature >= 0.0
            : desc.lead == 0.0 && desc.lead_stiffness == 0.0 && desc.lead_damping_ratio == 0.0 &&
                desc.lead_armature == 0.0);
        if (!valid) {
            joints.remove(handle);
            return NKSIM_ERROR_INVALID_ARGUMENT;
        }
        joint->desc.lead = backend_desc.lead = desc.lead;
        joint->desc.lead_stiffness = backend_desc.lead_stiffness = desc.lead_stiffness;
        joint->desc.lead_damping_ratio = backend_desc.lead_damping_ratio = desc.lead_damping_ratio;
        joint->desc.lead_armature = backend_desc.lead_armature = desc.lead_armature;
    }
    if (!std::isfinite(desc.bias_force) || (desc.bias_force != 0.0 && desc.type != NKSIM_JOINT_PRISMATIC &&
            desc.type != NKSIM_JOINT_REVOLUTE)) {
        joints.remove(handle);
        return NKSIM_ERROR_INVALID_ARGUMENT;
    }
    joint->desc.bias_force = backend_desc.bias_force = desc.bias_force;
    std::uint64_t backend_joint = 0;
    const auto result = ready_backend().joint_create(backend_desc, &backend_joint);
    if (result != NKSIM_OK) {
        joints.remove(handle);
        return result;
    }
    joint->backend_joint = backend_joint;
    *out_joint = handle;
    return NKSIM_OK;
}

nksim_result World::configure_joint_brake(nksim_joint handle, BrakeParameters parameters) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!parameters.valid())
        return NKSIM_ERROR_INVALID_ARGUMENT;
    auto *joint = joints.get(handle);
    if (!joint) return NKSIM_ERROR_INVALID_HANDLE;
    if (joint->desc.type == NKSIM_JOINT_FIXED) return NKSIM_ERROR_INVALID_STATE;
    const auto result = ready_backend().joint_configure_brake(joint->backend_joint, parameters);
    if (result == NKSIM_OK) {
        joint->brake_configured = true;
        joint->state.flags |= NKSIM_JOINT_BRAKE_CONFIGURED;
    }
    return result;
}

nksim_result World::set_brake_outputs(const nksim_brake_output *outputs, uint32_t count) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (count && !outputs) return NKSIM_ERROR_INVALID_ARGUMENT;
    for (uint32_t i = 0; i < count; ++i) {
        if (outputs[i].energized > 1 || outputs[i].reserved) return NKSIM_ERROR_INVALID_ARGUMENT;
        const auto *joint = joints.get(outputs[i].joint);
        if (!joint) return NKSIM_ERROR_INVALID_HANDLE;
        if (!joint->brake_configured) return NKSIM_ERROR_INVALID_STATE;
    }
    for (uint32_t i = 0; i < count; ++i) {
        const auto result = set_joint_brake_release(outputs[i].joint, outputs[i].energized != 0);
        if (result != NKSIM_OK) return result;
    }
    return NKSIM_OK;
}

nksim_result World::set_joint_brake_release(nksim_joint handle, bool energized) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    const auto *joint = joints.get(handle);
    return joint ? ready_backend().joint_set_brake_release(joint->backend_joint, energized)
        : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result World::couple_joint(const nksim_joint_coupling_desc &desc) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!std::isfinite(desc.ratio) || desc.ratio == 0.0 ||
        !std::isfinite(desc.offset) || desc.leader == desc.follower)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto *leader = joints.get(desc.leader);
    const auto *follower = joints.get(desc.follower);
    if (!leader || !follower) return NKSIM_ERROR_INVALID_HANDLE;
    if (leader->desc.type == NKSIM_JOINT_FIXED || follower->desc.type == NKSIM_JOINT_FIXED)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!valid_struct_size(desc.struct_size, sizeof(desc))) return NKSIM_ERROR_INVALID_ARGUMENT;
    const double stiffness = desc.stiffness;
    if (!std::isfinite(stiffness) || stiffness < 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!std::isfinite(desc.damping_ratio) || desc.damping_ratio < 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
    return ready_backend().joint_couple({leader->backend_joint, follower->backend_joint,
                                         desc.ratio, desc.offset, stiffness, desc.damping_ratio});
}

nksim_result World::set_coupling_law(const nksim_coupling_law_desc &desc) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (desc.struct_size != sizeof(desc) || desc.spring_count == 0 || desc.spring_count > NKSIM_MAX_COMPLIANCE_SPRINGS)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto *leader = joints.get(desc.leader), *follower = joints.get(desc.follower);
    if (!leader || !follower) return NKSIM_ERROR_INVALID_HANDLE;
    std::vector<BackendComplianceSpring> springs;
    for (std::uint32_t s = 0; s < desc.spring_count; ++s) {
        if (!std::isfinite(desc.compliance[s]) || desc.coordinate_count[s] > NKSIM_MAX_COMPLIANCE_COORDINATES)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        BackendComplianceSpring spring{desc.compliance[s], {}};
        double least = spring.compliance;
        for (std::uint32_t c = 0; c < desc.coordinate_count[s]; ++c) {
            const auto index = s * NKSIM_MAX_COMPLIANCE_COORDINATES + c;
            const auto *joint = joints.get(desc.coordinate_joint[index]);
            const double gradient = desc.gradient[index];
            if (!joint) return NKSIM_ERROR_INVALID_HANDLE;
            if ((joint->desc.type != NKSIM_JOINT_REVOLUTE && joint->desc.type != NKSIM_JOINT_PRISMATIC) ||
                !std::isfinite(joint->desc.lower_limit) || !std::isfinite(joint->desc.upper_limit) ||
                joint->desc.lower_limit > joint->desc.upper_limit || !std::isfinite(gradient) || gradient == 0.0)
                return NKSIM_ERROR_INVALID_ARGUMENT;
            for (const auto &existing : spring.coordinates) if (existing.joint == joint->backend_joint)
                return NKSIM_ERROR_INVALID_ARGUMENT;
            least += gradient * (gradient > 0.0 ? joint->desc.lower_limit : joint->desc.upper_limit);
            spring.coordinates.push_back({joint->backend_joint, gradient});
        }
        if (!(least > 0.0) || !std::isfinite(least)) return NKSIM_ERROR_INVALID_ARGUMENT;
        springs.push_back(std::move(spring));
    }
    return ready_backend().set_coupling_law(leader->backend_joint, follower->backend_joint, std::move(springs));
}

nksim_result World::create_closure(const nksim_closure_desc &desc) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (desc.type < NKSIM_JOINT_FIXED || desc.type > NKSIM_JOINT_PLANAR)
        return NKSIM_ERROR_UNSUPPORTED;
    const auto *body_a = bodies.get(desc.body_a);
    const auto *body_b = bodies.get(desc.body_b);
    if (!body_a || !body_b || desc.body_a == desc.body_b)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    double norm = 0.0;
    for (int i = 0; i < 3; ++i) {
        if (!std::isfinite(desc.anchor_a[i]) || !std::isfinite(desc.axis_a[i]))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        norm += desc.axis_a[i] * desc.axis_a[i];
    }
    if (std::abs(norm - 1.0) > 1e-6) return NKSIM_ERROR_INVALID_ARGUMENT;
    BackendClosure closure{};
    closure.type = desc.type;
    closure.body_a = body_a->backend_body;
    closure.body_b = body_b->backend_body;
    std::copy_n(desc.anchor_a, 3, closure.anchor_a.begin());
    std::copy_n(desc.axis_a, 3, closure.axis_a.begin());
    return ready_backend().closure_create(closure);
}

nksim_result World::destroy_joint(nksim_joint joint) {
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    const auto *value = joints.get(joint);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    const auto result = backend->joint_destroy(value->backend_joint);
    if (result != NKSIM_OK)
        return result;
    joints.remove(joint);
    return NKSIM_OK;
}

nksim_result World::get_joint_state(nksim_joint joint, nksim_joint_state *out_state) const {
    if (!out_state || !valid_struct_size(out_state->struct_size, sizeof(*out_state)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    const auto *value = joints.get(joint);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    *out_state = value->state;
    return NKSIM_OK;
}

} // namespace nksim
