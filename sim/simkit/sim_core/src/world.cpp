#include "internal.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <limits>
#include <new>
#include <unordered_map>

namespace nksim {

namespace {

std::array<double, 4> rotation_from_matrix(const float *matrix) noexcept {
    std::array<double, 4> result{};
    const double trace = static_cast<double>(matrix[0]) + matrix[5] + matrix[10];
    if (trace > 0.0) {
        const double scale = std::sqrt(trace + 1.0) * 2.0;
        result[3] = 0.25 * scale;
        result[0] = (static_cast<double>(matrix[6]) - matrix[9]) / scale;
        result[1] = (static_cast<double>(matrix[8]) - matrix[2]) / scale;
        result[2] = (static_cast<double>(matrix[1]) - matrix[4]) / scale;
    } else if (matrix[0] > matrix[5] && matrix[0] > matrix[10]) {
        const double scale = std::sqrt(1.0 + matrix[0] - matrix[5] - matrix[10]) * 2.0;
        result[3] = (static_cast<double>(matrix[6]) - matrix[9]) / scale;
        result[0] = 0.25 * scale;
        result[1] = (static_cast<double>(matrix[4]) + matrix[1]) / scale;
        result[2] = (static_cast<double>(matrix[8]) + matrix[2]) / scale;
    } else if (matrix[5] > matrix[10]) {
        const double scale = std::sqrt(1.0 + matrix[5] - matrix[0] - matrix[10]) * 2.0;
        result[3] = (static_cast<double>(matrix[8]) - matrix[2]) / scale;
        result[0] = (static_cast<double>(matrix[4]) + matrix[1]) / scale;
        result[1] = 0.25 * scale;
        result[2] = (static_cast<double>(matrix[9]) + matrix[6]) / scale;
    } else {
        const double scale = std::sqrt(1.0 + matrix[10] - matrix[0] - matrix[5]) * 2.0;
        result[3] = (static_cast<double>(matrix[1]) - matrix[4]) / scale;
        result[0] = (static_cast<double>(matrix[8]) + matrix[2]) / scale;
        result[1] = (static_cast<double>(matrix[9]) + matrix[6]) / scale;
        result[2] = 0.25 * scale;
    }
    normalize_quaternion(result);
    return result;
}

// World-frame angular velocity that rotates `from` onto `to` in `dt`, taking
// the shorter way around. The relative rotation is to * conjugate(from).
std::array<double, 3> angular_velocity_between(const double *from, const double *to,
                                               double dt) noexcept {
    const double ax = -from[0], ay = -from[1], az = -from[2], aw = from[3];
    const double bx = to[0], by = to[1], bz = to[2], bw = to[3];
    double x = bw * ax + bx * aw + by * az - bz * ay;
    double y = bw * ay - bx * az + by * aw + bz * ax;
    double z = bw * az + bx * ay - by * ax + bz * aw;
    double w = bw * aw - bx * ax - by * ay - bz * az;
    if (w < 0.0) {
        x = -x;
        y = -y;
        z = -z;
        w = -w;
    }
    const double sine = std::sqrt(x * x + y * y + z * z);
    // angle = 2 atan2(|v|, w); the rotation vector is v * angle / |v|, which
    // tends to 2 v as the relative rotation vanishes.
    const double scale = sine > 1e-12 ? 2.0 * std::atan2(sine, w) / sine : 2.0;
    return {x * scale / dt, y * scale / dt, z * scale / dt};
}

} // namespace

void normalize_quaternion(std::array<double, 4> &quaternion) noexcept {
    double length = 0.0;
    for (const double component : quaternion)
        length += component * component;
    if (length <= std::numeric_limits<double>::epsilon()) {
        quaternion = {0.0, 0.0, 0.0, 1.0};
        return;
    }
    const double inverse_length = 1.0 / std::sqrt(length);
    for (double &component : quaternion)
        component *= inverse_length;
}

RuntimeRegistry &registry() noexcept {
    // Immortal handle registry: Sessions or external C-ABI callers tearing down at process exit
    // may still query or destroy world handles after other translation units' statics run.
    static auto *const instance = new RuntimeRegistry();
    return *instance;
}

std::shared_ptr<World> resolve_world(nksim_world world) noexcept {
    auto &reg = registry();
    std::lock_guard lock(reg.mutex);
    return reg.worlds.get(world);
}

std::shared_ptr<Snapshot> resolve_snapshot(nksim_snapshot snapshot) noexcept {
    auto &reg = registry();
    std::lock_guard lock(reg.mutex);
    return reg.snapshots.get(snapshot);
}

bool valid_struct_size(std::uint32_t provided, std::size_t required) noexcept {
    return provided == required;
}

void copy_surface(const nksim_surface &surface, BackendShapePart &part) noexcept {
    part.contact_filter = surface.contact_filter;
    part.friction_dimensions = surface.friction_dimensions;
    std::copy(std::begin(surface.friction), std::end(surface.friction), part.friction.begin());
    part.contact_time_constant = surface.contact_time_constant;
    part.contact_damping_ratio = surface.contact_damping_ratio;
}

bool finite_positive(double value) noexcept {
    return std::isfinite(value) && value > 0.0;
}

static std::uint32_t model_layers_for_fidelity(std::uint32_t fidelity) {
    switch (fidelity) {
    case NKSIM_FIDELITY_PHYSICAL:
        return NKSIM_LAYER_DYNAMICS | NKSIM_LAYER_CONTACTS | NKSIM_LAYER_DRIVE_EFFECTS;
    case NKSIM_FIDELITY_IDEAL:
        return NKSIM_LAYER_DYNAMICS | NKSIM_LAYER_CONTACTS;
    case NKSIM_FIDELITY_TEST:
        return NKSIM_LAYER_TEST_DYNAMICS;
    default:
        return 0; // Kinematic replay has no dynamics layers.
    }
}

World::World(const nksim_world_desc &desc, std::unique_ptr<PhysicsBackend> backend)
    : world_desc(desc), model_layers_(model_layers_for_fidelity(desc.fidelity)), owner_thread(std::this_thread::get_id()), backend(std::move(backend)) {
    clock.fixed_timestep = desc.fixed_timestep;
}

// Backend destruction releases the complete world. Calling per-joint and
// per-body destroy here would repeatedly rebuild whole-model backends such as
// MuJoCo while the world itself is already being discarded.
World::~World() = default;

nksim_result World::initialize() {
    nkscene_snapshot scene_snapshot = 0;
    const auto scene_result = nkscene_scene_snapshot(world_desc.scene, &scene_snapshot);
    if (scene_result != NKS_OK)
        return NKSIM_ERROR_INVALID_HANDLE;
    nkscene_snapshot_destroy(scene_snapshot);
    return backend ? backend->initialize(world_desc) : NKSIM_ERROR_BACKEND;
}

nksim_result World::get_clock(nksim_clock *out_clock) const noexcept {
    if (!out_clock || !valid_struct_size(out_clock->struct_size, sizeof(*out_clock)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    clock.write(*out_clock);
    return NKSIM_OK;
}

nksim_result World::begin_topology_update() {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (topology_update_open)
        return NKSIM_ERROR_INVALID_STATE;
    const auto result = ready_backend().begin_topology_update();
    if (result == NKSIM_OK)
        topology_update_open = true;
    return result;
}

nksim_result World::end_topology_update() {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!topology_update_open)
        return NKSIM_ERROR_INVALID_STATE;
    topology_update_open = false;
    return backend->end_topology_update();
}

void World::defer_topology_rebuild() {
    // An update already open rebuilds when it ends, and one already deferred covers these removals too.
    if (!owns_thread() || topology_update_open || topology_rebuild_deferred) return;
    topology_rebuild_deferred = backend->begin_topology_update() == NKSIM_OK;
}

PhysicsBackend &World::ready_backend() const {
    if (topology_rebuild_deferred) {
        topology_rebuild_deferred = false;
        (void)backend->end_topology_update();
    }
    return *backend;
}

nksim_result World::node_pose(nkscene_node_id node,
                                    std::array<double, 3> &position,
                                    std::array<double, 4> &rotation) const {
    if (!node.value)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    nkscene_snapshot snapshot = 0;
    if (nkscene_scene_snapshot(world_desc.scene, &snapshot) != NKS_OK)
        return NKSIM_ERROR_INVALID_HANDLE;

    uint64_t count = 0;
    if (nkscene_snapshot_get_node_count(snapshot, &count) != NKS_OK) {
        nkscene_snapshot_destroy(snapshot);
        return NKSIM_ERROR_SCENE;
    }
    nkscene_snapshot_node value{};
    value.struct_size = sizeof(value);
    nksim_result result = NKSIM_ERROR_STALE_ID;
    for (uint64_t index = 0; index < count; ++index) {
        if (nkscene_snapshot_get_node(snapshot, index, &value) != NKS_OK)
            continue;
        if (value.node.value != node.value)
            continue;
        position = {value.world_transform.matrix[12], value.world_transform.matrix[13],
                    value.world_transform.matrix[14]};
        rotation = rotation_from_matrix(value.world_transform.matrix);
        result = NKSIM_OK;
        break;
    }
    nkscene_snapshot_destroy(snapshot);
    return result;
}

nksim_result World::set_backend_body_state(const Body &body, bool resetting) {
    return set_backend_body_state(body.backend_body, body.state, resetting);
}

nksim_result World::set_backend_body_state(std::uint64_t backend_body,
                                           const nksim_body_state &source, bool resetting) {
    BackendBodyState state{};
    state.backend_body = backend_body;
    std::copy(std::begin(source.position), std::end(source.position), state.position.begin());
    std::copy(std::begin(source.rotation), std::end(source.rotation), state.rotation.begin());
    std::copy(std::begin(source.linear_velocity), std::end(source.linear_velocity),
              state.linear_velocity.begin());
    std::copy(std::begin(source.angular_velocity), std::end(source.angular_velocity),
              state.angular_velocity.begin());
    state.sleeping = source.sleeping;
    auto &target = ready_backend();
    return resetting ? target.body_reset_state(backend_body, state) : target.body_set_state(backend_body, state);
}

// Kinematic bodies follow their scene node, or an exact drive for one step.
//
// Backends pin a kinematic body where it is placed (it has no degrees of
// freedom), so it is placed at its new pose before the step and articulations
// it carries are posed from there. The committed state is the new pose with
// the reported twist:
//  - a pending nksim_body_drive() supplies both pose and twist exactly;
//  - otherwise a node that moved continuously since the previous step is
//    differenced against its previous pose;
//  - a node that did not move holds the body where it is with zero twist
//    (the held pose may be a double-precision drive pose the float node only
//    approximates).
// The first step after an explicit state write or reset is discontinuous: the
// body moves to the node pose and keeps the twist that write supplied, so a
// teleport never reads as a velocity.
nksim_result World::refresh_kinematic_bodies() {
    nksim_result result = NKSIM_OK;
    const double dt = clock.fixed_timestep;
    bodies.for_each([&](nksim_body, Body &body) {
        if (result != NKSIM_OK || body.desc.motion_type != NKSIM_MOTION_KINEMATIC)
            return;
        std::array<double, 3> position{};
        std::array<double, 4> rotation{};
        result = node_pose(body.desc.node, position, rotation);
        if (result != NKSIM_OK)
            return;
        auto target = body.state;
        target.struct_size = sizeof(target);
        target.body = body.handle;
        target.node = body.desc.node;
        target.sleeping = 0;
        const bool node_moved = position != body.kinematic_node_position ||
            rotation != body.kinematic_node_rotation;
        if (body.kinematic_drive_pending) {
            const auto &drive = body.kinematic_drive;
            std::copy(std::begin(drive.position), std::end(drive.position),
                      std::begin(target.position));
            std::copy(std::begin(drive.rotation), std::end(drive.rotation),
                      std::begin(target.rotation));
            std::copy(std::begin(drive.linear_velocity), std::end(drive.linear_velocity),
                      std::begin(target.linear_velocity));
            std::copy(std::begin(drive.angular_velocity), std::end(drive.angular_velocity),
                      std::begin(target.angular_velocity));
        } else if (!body.kinematic_continuous || node_moved) {
            std::copy(position.begin(), position.end(), std::begin(target.position));
            std::copy(rotation.begin(), rotation.end(), std::begin(target.rotation));
            if (body.kinematic_continuous) {
                for (int axis = 0; axis < 3; ++axis)
                    target.linear_velocity[axis] =
                        (position[axis] - body.kinematic_node_position[axis]) / dt;
                const auto angular = angular_velocity_between(
                    body.kinematic_node_rotation.data(), rotation.data(), dt);
                std::copy(angular.begin(), angular.end(), std::begin(target.angular_velocity));
            }
        } else {
            std::fill(std::begin(target.linear_velocity), std::end(target.linear_velocity), 0.0);
            std::fill(std::begin(target.angular_velocity), std::end(target.angular_velocity),
                      0.0);
        }
        body.kinematic_node_position = position;
        body.kinematic_node_rotation = rotation;
        body.kinematic_drive_pending = false;
        body.kinematic_target = target;
        result = set_backend_body_state(body.backend_body, target);
    });
    return result;
}

// Scene-driven kinematic bodies retain their prescribed pose and twist.
// Carrier-owned bodies instead retain the measured pose and point velocity
// reported by physics.
void World::commit_kinematic_targets() noexcept {
    bodies.for_each([&](nksim_body, Body &body) {
        if (body.desc.motion_type != NKSIM_MOTION_KINEMATIC || body.kinematic_carrier != 0)
            return;
        body.state = body.kinematic_target;
        body.kinematic_continuous = true;
    });
}

nksim_result World::read_backend_state() {
    std::vector<BackendBodyState> body_states;
    body_states.reserve(16);
    bodies.for_each([&](nksim_body, const Body &body) {
        BackendBodyState state{};
        state.backend_body = body.backend_body;
        body_states.push_back(state);
    });
    const auto body_result = ready_backend().read_body_states(
        body_states.empty() ? nullptr : body_states.data(),
        static_cast<std::uint32_t>(body_states.size()));
    if (body_result != NKSIM_OK)
        return body_result;
    // A backend answers in place, so the states are in the order the bodies were asked for.
    std::size_t next = 0;
    bodies.for_each([&](nksim_body, Body &body) {
        const auto &state = body_states[next++];
        body.state.struct_size = sizeof(body.state);
        body.state.body = body.handle;
        body.state.node = body.desc.node;
        std::copy(std::begin(state.position), std::end(state.position),
                  std::begin(body.state.position));
        std::copy(std::begin(state.rotation), std::end(state.rotation),
                  std::begin(body.state.rotation));
        body.state.sleeping = state.sleeping;
        // A scene-driven kinematic twist is prescribed. Carrier-owned
        // bodies report the current measured carrier twist instead.
        if (body.desc.motion_type == NKSIM_MOTION_KINEMATIC && body.kinematic_carrier == 0)
            return;
        std::copy(std::begin(state.linear_velocity), std::end(state.linear_velocity),
                  std::begin(body.state.linear_velocity));
        std::copy(std::begin(state.angular_velocity), std::end(state.angular_velocity),
                  std::begin(body.state.angular_velocity));
    });

    if (joints.empty())
        return NKSIM_OK;
    std::vector<BackendJointState> joint_states;
    joint_states.reserve(16);
    joints.for_each([&](nksim_joint, const Joint &joint) {
        BackendJointState state{};
        state.backend_joint = joint.backend_joint;
        joint_states.push_back(state);
    });
    const auto joint_result = ready_backend().read_joint_states(
        joint_states.data(), static_cast<std::uint32_t>(joint_states.size()));
    if (joint_result != NKSIM_OK)
        return joint_result;
    next = 0;
    joints.for_each([&](nksim_joint, Joint &joint) {
        const auto &state = joint_states[next++];
        joint.state.struct_size = sizeof(joint.state);
        joint.state.joint = joint.handle;
        joint.state.position = state.position;
        joint.state.velocity = state.velocity;
        joint.state.effort = state.effort;
        joint.state.flags = (joint.brake_configured ? NKSIM_JOINT_BRAKE_CONFIGURED : 0) |
            (state.brake_released ? NKSIM_JOINT_BRAKE_RELEASED : 0);
    });
    return NKSIM_OK;
}

nksim_result World::pull_backend_state() {
    const auto result = read_backend_state();
    if (result == NKSIM_OK)
        carry_kinematic_root_twists();
    return result;
}

// Backends pin a kinematic root that carries other bodies without degrees of
// freedom, so the bodies articulated beneath it report only their motion
// relative to it. Their world twist adds the root's: v = v_root + w_root x
// (p - p_root) + v_rel and w = w_root + w_rel.
void World::carry_kinematic_root_twists() {
    if (joints.empty())
        return;
    std::unordered_map<nksim_body, nksim_body> parents;
    joints.for_each([&](nksim_joint, const Joint &joint) { parents[joint.desc.body_b] = joint.desc.body_a; });
    const auto parent_of = [&](nksim_body child) {
        const auto found = parents.find(child);
        return found == parents.end() ? nksim_body{0} : found->second;
    };
    bodies.for_each([&](nksim_body handle, Body &body) {
        if (body.desc.motion_type == NKSIM_MOTION_KINEMATIC)
            return;
        nksim_body current = handle;
        const Body *root = nullptr;
        // Joint graphs are acyclic (backends reject cycles); the bound only
        // guards the walk.
        for (int depth = 0; depth < 1024; ++depth) {
            const auto parent = parent_of(current);
            if (!parent)
                break;
            const auto *parent_body = bodies.get(parent);
            if (!parent_body)
                return;
            if (parent_body->desc.motion_type == NKSIM_MOTION_KINEMATIC) {
                if (!parent_of(parent))
                    root = parent_body;
                break;
            }
            current = parent;
        }
        if (!root || root->kinematic_carrier != 0)
            return;
        const auto &w = root->state.angular_velocity;
        double r[3];
        for (int axis = 0; axis < 3; ++axis)
            r[axis] = body.state.position[axis] - root->state.position[axis];
        const double transport[3] = {w[1] * r[2] - w[2] * r[1], w[2] * r[0] - w[0] * r[2],
                                     w[0] * r[1] - w[1] * r[0]};
        for (int axis = 0; axis < 3; ++axis) {
            body.state.linear_velocity[axis] +=
                root->state.linear_velocity[axis] + transport[axis];
            body.state.angular_velocity[axis] += w[axis];
        }
    });
}

nksim_result World::step(nksim_step_result *out_result) {
    if (!out_result || !valid_struct_size(out_result->struct_size, sizeof(*out_result)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    out_result->scene_changes = 0;
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    if (topology_update_open)
        return NKSIM_ERROR_INVALID_STATE;
    auto result = refresh_kinematic_bodies();
    if (result != NKSIM_OK)
        return result;
    result = ready_backend().step(clock.fixed_timestep, world_desc.physics_substeps);
    if (result != NKSIM_OK)
        return result;
    result = read_backend_state();
    if (result != NKSIM_OK)
        return result;
    commit_kinematic_targets();
    carry_kinematic_root_twists();
    nkscene_change_set changes = 0;
    result = synchronize_scene(&changes);
    if (result != NKSIM_OK)
        return result;
    clock.advance();
    out_result->step_index = clock.step_index;
    out_result->simulation_time = clock.time;
    out_result->physics_substeps = world_desc.physics_substeps;
    out_result->scene_changes = changes;
    return NKSIM_OK;
}

nksim_result World::apply_forces(const nksim_body_force *forces, std::uint32_t count) {
    if (!owns_thread() || (count != 0 && !forces))
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    std::vector<BackendBodyForce> backend_forces;
    backend_forces.reserve(count);
    for (std::uint32_t index = 0; index < count; ++index) {
        if (!valid_struct_size(forces[index].struct_size, sizeof(forces[index])))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        const auto *body = bodies.get(forces[index].body);
        if (!body)
            return NKSIM_ERROR_INVALID_HANDLE;
        BackendBodyForce force{};
        force.backend_body = body->backend_body;
        std::copy(std::begin(forces[index].force), std::end(forces[index].force), force.force.begin());
        std::copy(std::begin(forces[index].torque), std::end(forces[index].torque), force.torque.begin());
        backend_forces.push_back(force);
    }
    return ready_backend().apply_forces(backend_forces.empty() ? nullptr : backend_forces.data(),
                                        static_cast<std::uint32_t>(backend_forces.size()));
}

nksim_result World::set_joint_targets(const nksim_joint_target *targets, std::uint32_t count) {
    if (!owns_thread() || (count != 0 && !targets))
        return !owns_thread() ? NKSIM_ERROR_WRONG_THREAD : NKSIM_ERROR_INVALID_ARGUMENT;
    std::vector<BackendJointTarget> backend_targets;
    backend_targets.reserve(count);
    for (std::uint32_t index = 0; index < count; ++index) {
        const auto &source = targets[index];
        if (!valid_struct_size(source.struct_size, sizeof(source)))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        if (source.mode < NKSIM_JOINT_TARGET_POSITION || source.mode > NKSIM_JOINT_TARGET_FLOW)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        if (source.mode == NKSIM_JOINT_TARGET_SERVO &&
            (!std::isfinite(source.velocity) || !std::isfinite(source.stiffness) ||
             !std::isfinite(source.damping) || !std::isfinite(source.feedforward) ||
             source.stiffness < 0.0 || source.damping < 0.0 ||
             !std::isfinite(source.gravity_compensation) || source.gravity_compensation < 0.0 || source.gravity_compensation > 1.0))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        const auto *joint = joints.get(targets[index].joint);
        if (!joint)
            return NKSIM_ERROR_INVALID_HANDLE;
        BackendJointTarget target{};
        target.backend_joint = joint->backend_joint;
        target.mode = targets[index].mode;
        target.target = targets[index].target;
        target.max_force = targets[index].max_force;
        if (source.mode == NKSIM_JOINT_TARGET_SERVO) {
            target.stiffness = source.stiffness;
            target.damping = source.damping;
            target.feedforward = source.feedforward;
            target.gravity_compensation = source.gravity_compensation;
        }
        if (source.mode == NKSIM_JOINT_TARGET_SERVO || source.mode == NKSIM_JOINT_TARGET_POSITION) {
            if (!std::isfinite(source.velocity) || !std::isfinite(source.end_position) || !std::isfinite(source.end_velocity) ||
                !std::isfinite(source.reference_duration) || source.reference_duration < 0.0)
                return NKSIM_ERROR_INVALID_ARGUMENT;
            target.velocity = source.velocity;
            target.end_position = source.end_position;
            target.end_velocity = source.end_velocity;
            target.reference_duration = source.reference_duration;
        }
        backend_targets.push_back(target);
    }
    const auto result = ready_backend().set_joint_targets(
        backend_targets.empty() ? nullptr : backend_targets.data(),
        static_cast<std::uint32_t>(backend_targets.size()));
    if (result != NKSIM_OK)
        return result;
    // F4: an instant position-mode target can move a body kinematically in
    // the backend right away; pull that back so an immediate
    // get_body_state/get_joint_state observes it, not just the next step().
    return pull_backend_state();
}

nksim_result World::snapshot(std::shared_ptr<Snapshot> &out_snapshot) const {
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    auto result = std::make_shared<Snapshot>();
    result->clock = clock;
    bodies.for_each([&](nksim_body, const Body &body) { result->bodies.push_back(body.state); });
    joints.for_each([&](nksim_joint, const Joint &joint) { result->joints.push_back(joint.state); });
    std::uint32_t count = 0;
    auto status = contacts(nullptr, 0, &count);
    if (status != NKSIM_OK) return status;
    result->contacts.resize(count);
    status = contacts(result->contacts.data(), count, &count);
    if (status != NKSIM_OK) return status;
    out_snapshot = std::move(result);
    return NKSIM_OK;
}

nksim_result World::contacts(nksim_contact *out, std::uint32_t capacity,
                             std::uint32_t *out_count) const {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (!out_count || (capacity != 0 && !out)) return NKSIM_ERROR_INVALID_ARGUMENT;
    std::vector<BackendContact> values;
    const auto result = ready_backend().read_contacts(values);
    if (result != NKSIM_OK) return result;
    *out_count = static_cast<std::uint32_t>(values.size());
    for (std::uint32_t i = 0; i < std::min(capacity, *out_count); ++i) {
        const auto &value = values[i];
        nksim_contact contact{};
        contact.struct_size = sizeof(contact);
        bodies.for_each([&](nksim_body handle, const Body &body) {
            if (body.backend_body == value.body_a) contact.body_a = handle;
            if (body.backend_body == value.body_b) contact.body_b = handle;
        });
        contact.part_a = value.part_a;
        contact.part_b = value.part_b;
        std::copy(value.position.begin(), value.position.end(), contact.position);
        std::copy(value.normal.begin(), value.normal.end(), contact.normal);
        contact.distance = value.distance;
        contact.active = value.active ? 1u : 0u;
        contact.wrench_valid = value.wrench_valid ? 1u : 0u;
        std::copy(value.force_on_body_a.begin(), value.force_on_body_a.end(), contact.force_on_body_a);
        std::copy(value.torque_on_body_a.begin(), value.torque_on_body_a.end(), contact.torque_on_body_a);
        out[i] = contact;
    }
    return NKSIM_OK;
}

nksim_result World::reset() {
    if (!owns_thread())
        return NKSIM_ERROR_WRONG_THREAD;
    nksim_result result = NKSIM_OK;
    bodies.for_each([&](nksim_body, Body &body) {
        if (result != NKSIM_OK)
            return;
        body.state = body.initial_state;
        body.kinematic_continuous = false;
        body.kinematic_drive_pending = false;
        result = set_backend_body_state(body, true);
    });
    if (result != NKSIM_OK)
        return result;
    joints.for_each([&](nksim_joint, Joint &joint) {
        joint.state = {};
        joint.state.struct_size = sizeof(joint.state);
        joint.state.joint = joint.handle;
    });
    clock.time = 0.0;
    clock.step_index = 0;
    // F4: re-derive every body's pose from the now-reset backend joint/body
    // state (a joint-connected body's rest pose may depend on another
    // body's, so this is not simply each body's own initial_state again).
    return pull_backend_state();
}

nksim_result create_world_with_backend(const nksim_world_desc &provided,
                                       std::unique_ptr<PhysicsBackend> backend,
                                       nksim_world *out_world) {
    if (!valid_struct_size(provided.struct_size, sizeof(provided)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    auto desc = provided;
    if (desc.fidelity > NKSIM_FIDELITY_TEST) return NKSIM_ERROR_INVALID_ARGUMENT;
    if (desc.integrator > NKSIM_INTEGRATOR_DISCRETE || desc.friction_cone > NKSIM_FRICTION_CONE_ELLIPTIC ||
        !std::isfinite(desc.friction_impedance_ratio) || desc.friction_impedance_ratio < 0.0 ||
        !std::isfinite(desc.solver_tolerance) || desc.solver_tolerance < 0.0 ||
        desc.noslip_iterations > static_cast<uint32_t>(std::numeric_limits<int>::max()))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!out_world ||
        !finite_positive(desc.fixed_timestep) || desc.physics_substeps == 0 ||
        !std::isfinite(desc.gravity[0]) || !std::isfinite(desc.gravity[1]) ||
        !std::isfinite(desc.gravity[2]))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!backend)
        return NKSIM_ERROR_BACKEND;
    *out_world = 0;
    if (desc.fidelity == NKSIM_FIDELITY_BACKEND_DEFAULT) desc.fidelity = backend->default_fidelity();
    if (desc.fidelity < NKSIM_FIDELITY_PHYSICAL || desc.fidelity > NKSIM_FIDELITY_TEST ||
        !backend->supports_fidelity(desc.fidelity))
        return NKSIM_ERROR_UNSUPPORTED;
    auto world = std::make_shared<World>(desc, std::move(backend));
    const auto init_result = world->initialize();
    if (init_result != NKSIM_OK)
        return init_result;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.worlds.create(std::move(world));
    if (!handle)
        return NKSIM_ERROR_OUT_OF_MEMORY;
    *out_world = handle;
    return NKSIM_OK;
}

nksim_result World::configure_integration(std::uint32_t substeps, std::uint32_t integrator) {
    if (!owns_thread()) return NKSIM_ERROR_WRONG_THREAD;
    if (clock.time != 0.0) return NKSIM_ERROR_INVALID_STATE;
    if (substeps == 0 || integrator > NKSIM_INTEGRATOR_DISCRETE) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto result = ready_backend().configure_integration(integrator);
    if (result != NKSIM_OK) return result;
    world_desc.physics_substeps = substeps;
    world_desc.integrator = integrator;
    return NKSIM_OK;
}

} // namespace nksim

extern "C" {

nksim_result NKSIM_CALL nksim_world_create(const nksim_world_desc *desc,
                                           nksim_world *out_world) {
    if (!desc || !out_world)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!nksim::valid_struct_size(desc->struct_size, sizeof(*desc)) ||
        !nksim::finite_positive(desc->fixed_timestep) || desc->physics_substeps == 0 ||
        !std::isfinite(desc->gravity[0]) || !std::isfinite(desc->gravity[1]) ||
        !std::isfinite(desc->gravity[2]))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    return nksim::create_world_with_backend(
        *desc, nksim::make_test_physics_backend(), out_world);
}

void NKSIM_CALL nksim_world_destroy(nksim_world world) {
    auto &state = nksim::registry();
    std::lock_guard lock(state.mutex);
    state.worlds.remove(world);
}

nksim_result NKSIM_CALL nksim_world_configure_integration(nksim_world world,
        uint32_t substeps, uint32_t integrator) {
    const auto value = nksim::resolve_world(world);
    return value ? value->configure_integration(substeps, integrator) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_world_step(nksim_world world, nksim_step_result *out_result) {
    const auto value = nksim::resolve_world(world);
    return value ? value->step(out_result) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_world_begin_topology_update(nksim_world world) {
    const auto value = nksim::resolve_world(world);
    return value ? value->begin_topology_update() : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_world_end_topology_update(nksim_world world) {
    const auto value = nksim::resolve_world(world);
    return value ? value->end_topology_update() : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_world_apply_forces(nksim_world world,
                                                 const nksim_body_force *forces,
                                                 uint32_t count) {
    const auto value = nksim::resolve_world(world);
    return value ? value->apply_forces(forces, count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_world_set_joint_targets(nksim_world world,
                                                      const nksim_joint_target *targets,
                                                      uint32_t count) {
    const auto value = nksim::resolve_world(world);
    return value ? value->set_joint_targets(targets, count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_world_snapshot(nksim_world world, nksim_snapshot *out_snapshot) {
    if (!out_snapshot)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::resolve_world(world);
    if (!value)
        return NKSIM_ERROR_INVALID_HANDLE;
    std::shared_ptr<nksim::Snapshot> snapshot;
    const auto result = value->snapshot(snapshot);
    if (result != NKSIM_OK)
        return result;
    auto &state = nksim::registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.snapshots.create(std::move(snapshot));
    if (!handle)
        return NKSIM_ERROR_OUT_OF_MEMORY;
    *out_snapshot = handle;
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_world_get_contacts(nksim_world world,
    nksim_contact *out, uint32_t capacity, uint32_t *out_count) {
    const auto value = nksim::resolve_world(world);
    return value ? value->contacts(out, capacity, out_count) : NKSIM_ERROR_INVALID_HANDLE;
}

} // extern "C"
