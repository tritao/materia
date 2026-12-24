#include "simulation_internal.hpp"
#include "virtual_device_endpoint.hpp"
#include "simulation_robot.hpp"
#include "runtime_registry.hpp"
#include "sensor_math.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace robotkit {
namespace sim_detail {

bool valid_contact_surface(const double friction[3], uint32_t friction_dimensions,
                           double contact_time_constant, double contact_damping_ratio,
                           uint32_t contact_filter) {
    if (friction_dimensions != 0 && friction_dimensions != 1 && friction_dimensions != 3 &&
        friction_dimensions != 4 && friction_dimensions != 6)
        return false;
    for (uint32_t axis = 0; axis < 3; ++axis)
        if (!std::isfinite(friction[axis]) || friction[axis] < 0.0) return false;
    return std::isfinite(contact_time_constant) && contact_time_constant >= 0.0 &&
        std::isfinite(contact_damping_ratio) && contact_damping_ratio >= 0.0 &&
        contact_filter <= NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT;
}

void require_sim(nksim_result result, const char *operation) {
    if (result != NKSIM_OK)
        throw std::runtime_error(operation);
}

void require_scene(nkscene_result result, const char *operation) {
    if (result != NKS_OK)
        throw std::runtime_error(operation);
}

/** A coupling the physics simulates as a spring: any stiffness. Only a stiffness of zero is an ideal constraint. */
bool spring_coupling(const rk_robot_runtime_blueprint &blueprint, uint32_t index) {
    return blueprint.coupling_stiffness[index] > 0.0;
}

nksim_shape create_collision_shape(nksim_world world, const rk_simulation_link_shape &source) {
    nksim_shape primitive = 0;
    switch (source.type) {
    case RK_LINK_SHAPE_BOX:
        require_sim(nksim_shape_create_box(world, source.size, &primitive),
                    "nksim_shape_create_box(link primitive)");
        break;
    case RK_LINK_SHAPE_SPHERE:
        require_sim(nksim_shape_create_sphere(world, source.size[0], &primitive),
                    "nksim_shape_create_sphere(link primitive)");
        break;
    case RK_LINK_SHAPE_CAPSULE:
        require_sim(nksim_shape_create_capsule(world, source.size[0],
            2.0 * source.size[1], &primitive), "nksim_shape_create_capsule(link primitive)");
        break;
    case RK_LINK_SHAPE_CONVEX:
        require_sim(nksim_shape_create_convex(world, source.vertices,
            source.vertex_count * 3, &primitive), "nksim_shape_create_convex(link shape)");
        break;
    default:
        require_sim(nksim_shape_create_cylinder(world, source.size[0],
            2.0 * source.size[1], &primitive), "nksim_shape_create_cylinder(link primitive)");
        break;
    }
    nksim_surface surface{};
    surface.struct_size = sizeof(surface);
    surface.friction_dimensions = source.friction_dimensions;
    std::copy_n(source.friction, 3, surface.friction);
    surface.contact_time_constant = source.contact_time_constant;
    surface.contact_damping_ratio = source.contact_damping_ratio;
    surface.contact_filter = source.contact_filter;
    require_sim(nksim_shape_set_surface(world, primitive, &surface),
                "nksim_shape_set_surface(link primitive)");
    return primitive;
}

bool valid_link_shape(const rk_simulation_link_shape &shape, uint32_t link_count) {
    if (shape.link >= link_count || shape.type < RK_LINK_SHAPE_BOX ||
        shape.type > RK_LINK_SHAPE_CONVEX || !valid_pose(shape.position, shape.rotation) ||
        !valid_contact_surface(shape.friction, shape.friction_dimensions,
            shape.contact_time_constant, shape.contact_damping_ratio, shape.contact_filter))
        return false;
    if (shape.type == RK_LINK_SHAPE_CONVEX) {
        if (shape.vertex_count < 4 || shape.vertex_count > 64) return false;
        for (uint32_t i = 0; i < shape.vertex_count * 3; ++i)
            if (!std::isfinite(shape.vertices[i])) return false;
        return true;
    }
    const uint32_t sized = shape.type == RK_LINK_SHAPE_BOX ? 3
        : shape.type == RK_LINK_SHAPE_SPHERE ? 1 : 2;
    for (uint32_t axis = 0; axis < sized; ++axis)
        if (!std::isfinite(shape.size[axis]) || shape.size[axis] <= 0.0) return false;
    return true;
}

// Minimal rigid-transform (translation + xyzw quaternion) helper for
// evaluating each link's rest pose. Mirrors robotkit.spatial.Transform3's
// compose/inverse exactly (ARCHITECTURE.md's a_T_b convention), so this is
// the C++ side of the same math, not a parallel convention.
void quat_rotate(const double q[4], const double v[3], double out[3]) {
    const double t[3] = {
        2.0 * (q[1] * v[2] - q[2] * v[1]),
        2.0 * (q[2] * v[0] - q[0] * v[2]),
        2.0 * (q[0] * v[1] - q[1] * v[0])
    };
    out[0] = v[0] + q[3] * t[0] + q[1] * t[2] - q[2] * t[1];
    out[1] = v[1] + q[3] * t[1] + q[2] * t[0] - q[0] * t[2];
    out[2] = v[2] + q[3] * t[2] + q[0] * t[1] - q[1] * t[0];
}

void quat_multiply(const double a[4], const double b[4], double out[4]) {
    out[0] = a[3]*b[0] + a[0]*b[3] + a[1]*b[2] - a[2]*b[1];
    out[1] = a[3]*b[1] - a[0]*b[2] + a[1]*b[3] + a[2]*b[0];
    out[2] = a[3]*b[2] + a[0]*b[1] - a[1]*b[0] + a[2]*b[3];
    out[3] = a[3]*b[3] - a[0]*b[0] - a[1]*b[1] - a[2]*b[2];
}

Xform xform_compose(const Xform &a, const Xform &b) {
    Xform result;
    double rotated[3];
    quat_rotate(a.rot, b.pos, rotated);
    for (int i = 0; i < 3; ++i) result.pos[i] = a.pos[i] + rotated[i];
    quat_multiply(a.rot, b.rot, result.rot);
    return result;
}

Xform xform_inverse(const Xform &a) {
    Xform result;
    result.rot[0] = -a.rot[0]; result.rot[1] = -a.rot[1];
    result.rot[2] = -a.rot[2]; result.rot[3] = a.rot[3];
    const double neg[3] = {-a.pos[0], -a.pos[1], -a.pos[2]};
    quat_rotate(result.rot, neg, result.pos);
    return result;
}

Xform xform_from(const double pos[3], const double rot[4]) {
    Xform x;
    std::copy_n(pos, 3, x.pos);
    std::copy_n(rot, 4, x.rot);
    return x;
}

nkscene_transform to_scene_transform(const Xform &x) {
    nkscene_transform transform{};
    for (int column = 0; column < 3; ++column) {
        double axis[3] = {0.0, 0.0, 0.0};
        axis[column] = 1.0;
        double rotated[3];
        quat_rotate(x.rot, axis, rotated);
        for (int row = 0; row < 3; ++row)
            transform.matrix[column * 4 + row] = static_cast<float>(rotated[row]);
    }
    transform.matrix[12] = static_cast<float>(x.pos[0]);
    transform.matrix[13] = static_cast<float>(x.pos[1]);
    transform.matrix[14] = static_cast<float>(x.pos[2]);
    transform.matrix[15] = 1.0f;
    return transform;
}

/**
 * Rest pose (world_T_link at q = 0) for every link, walking the joint tree
 * from the root. Per ARCHITECTURE.md's joint-frame convention:
 * world_T_child = world_T_parent . T(parent_frame_position, parent_frame_rotation)
 *               . T(child_frame_position, child_frame_rotation)^-1
 * (joint motion is identity at q = 0). robot_index offsets the whole robot
 * so multiple robots' links don't start stacked at one point either.
 */
std::vector<Xform> link_rest_poses(const rk_robot_runtime_blueprint &blueprint, uint32_t robot_index,
                                    uint32_t root) {
    std::vector<Xform> world(blueprint.link_count);
    std::vector<bool> resolved(blueprint.link_count, false);
    world[root].pos[0] = static_cast<double>(robot_index);
    resolved[root] = true;
    uint32_t remaining = blueprint.link_count > 0 ? blueprint.link_count - 1 : 0;
    for (uint32_t pass = 0; pass < blueprint.link_count && remaining > 0; ++pass) {
        for (uint32_t j = 0; j < blueprint.joint_count; ++j) {
            const auto &joint = blueprint.joints[j];
            if (resolved[joint.child_link] || !resolved[joint.parent_link])
                continue;
            const auto parent_T_jointFrame = xform_from(joint.parent_frame_position, joint.parent_frame_rotation);
            const auto child_T_jointFrame = xform_from(joint.child_frame_position, joint.child_frame_rotation);
            world[joint.child_link] = xform_compose(
                xform_compose(world[joint.parent_link], parent_T_jointFrame),
                xform_inverse(child_T_jointFrame));
            resolved[joint.child_link] = true;
            --remaining;
        }
    }
    if (remaining > 0)
        throw std::runtime_error("robot topology has unreachable links");
    return world;
}

rk_result from_sim(nksim_result result) {
    switch (result) {
    case NKSIM_OK: return RK_OK;
    case NKSIM_ERROR_INVALID_ARGUMENT: return RK_ERROR_INVALID_ARGUMENT;
    case NKSIM_ERROR_INVALID_HANDLE: return RK_ERROR_INVALID_HANDLE;
    case NKSIM_ERROR_INVALID_STATE: return RK_ERROR_INVALID_STATE;
    case NKSIM_ERROR_WRONG_THREAD: return RK_ERROR_INVALID_STATE;
    case NKSIM_ERROR_OUT_OF_MEMORY: return RK_ERROR_OUT_OF_MEMORY;
    default: return RK_ERROR_BACKEND;
    }
}


bool valid_pose(const double position[3], const double rotation[4]) {
    if (!position || !rotation)
        return false;
    for (int index = 0; index < 3; ++index)
        if (!std::isfinite(position[index])) return false;
    for (int index = 0; index < 4; ++index)
        if (!std::isfinite(rotation[index])) return false;
    double norm = 0.0;
    for (int index = 0; index < 4; ++index) norm += rotation[index] * rotation[index];
    return std::abs(norm - 1.0) < 1e-6;
}

rk_result set_body_pose(nksim_world world, nksim_body body, const double position[3],
                        const double rotation[4]) {
    if (!valid_pose(position, rotation))
        return RK_ERROR_INVALID_ARGUMENT;
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    if (nksim_body_get_state(world, body, &state) != NKSIM_OK)
        return RK_ERROR_INVALID_HANDLE;
    std::copy(position, position + 3, state.position);
    std::copy(rotation, rotation + 4, state.rotation);
    std::fill(std::begin(state.linear_velocity), std::end(state.linear_velocity), 0.0);
    std::fill(std::begin(state.angular_velocity), std::end(state.angular_velocity), 0.0);
    state.sleeping = 1;
    return nksim_body_set_state(world, body, &state) == NKSIM_OK
        ? RK_OK : RK_ERROR_BACKEND;
}

rk_result set_node_pose(nkscene_scene scene, nkscene_node_id node,
                              const double position[3], const double rotation[4]) {
    nkscene_transform transform{};
    for (int column = 0; column < 3; ++column) {
        double axis[3]{};
        axis[column] = 1.0;
        double rotated[3];
        sensors::rotate(rotation, axis, rotated);
        for (int row = 0; row < 3; ++row)
            transform.matrix[column * 4 + row] = static_cast<float>(rotated[row]);
    }
    transform.matrix[12] = static_cast<float>(position[0]);
    transform.matrix[13] = static_cast<float>(position[1]);
    transform.matrix[14] = static_cast<float>(position[2]);
    transform.matrix[15] = 1.0f;
    nkscene_transaction transaction = 0;
    if (nkscene_transaction_begin(scene, &transaction) != NKS_OK) return RK_ERROR_BACKEND;
    if (nkscene_tx_set_transform(transaction, node, &transform) != NKS_OK) {
        nkscene_transaction_cancel(transaction);
        return RK_ERROR_BACKEND;
    }
    nkscene_change_set changes = 0;
    if (nkscene_transaction_commit_with_changes(transaction, &changes) != NKS_OK)
        return RK_ERROR_BACKEND;
    if (changes != 0) nkscene_change_set_destroy(changes);
    return RK_OK;
}


// Heading of the body x axis projected on the floor.
double yaw_of(const double rotation[4]) {
    const double x = rotation[0], y = rotation[1], z = rotation[2], w = rotation[3];
    return std::atan2(2.0 * (w * z + x * y), 1.0 - 2.0 * (y * y + z * z));
}

void yaw_rotation(double yaw, double out[4]) {
    out[0] = out[1] = 0.0;
    out[2] = std::sin(yaw * 0.5);
    out[3] = std::cos(yaw * 0.5);
}

// World-frame angular velocity that rotates `from` onto `to` in `dt`, the
// shorter way around.
void angular_velocity_between(const double from[4], const double to[4], double dt,
                              double out[3]) {
    const double inverse[4] = {-from[0], -from[1], -from[2], from[3]};
    double relative[4];
    sensors::multiply(to, inverse, relative);
    if (relative[3] < 0.0)
        for (double &component : relative) component = -component;
    const double sine = std::sqrt(relative[0] * relative[0] + relative[1] * relative[1] +
                                  relative[2] * relative[2]);
    const double scale = sine > 1e-12 ? 2.0 * std::atan2(sine, relative[3]) / sine : 2.0;
    for (int axis = 0; axis < 3; ++axis) out[axis] = relative[axis] * scale / dt;
}

bool valid_drive_geometry(double value) {
    return std::isfinite(value) && value > 0.0;
}


} // namespace sim_detail

using namespace sim_detail;

Simulation::Simulation(nksim_session session) : session_(session) {
    nksim_session_status status{};
    status.struct_size = sizeof(status);
    require_sim(nksim_session_get_status(session, &status), "nksim_session_get_status");
    fixed_timestep_ = status.fixed_timestep;
    std::copy_n(status.gravity, 3, gravity_);
    period_ = std::chrono::nanoseconds(static_cast<int64_t>(fixed_timestep_ * 1'000'000'000.0));
    try {
        attach();
    } catch (...) {
        cleanup();
        throw;
    }
}

void Simulation::attach() {
    require_sim(nksim_session_get_scene(session_, &scene_), "nksim_session_get_scene");
    Lock lock(session_);
    const auto world = stopped_world();
    if (world == 0) throw std::runtime_error("robots attach to a stopped session");
    require_sim(nksim_world_get_position_precision(world, &position_precision_), "nksim_world_get_position_precision");
    const double half_extents[] = {0.05, 0.05, 0.05};
    require_sim(nksim_shape_create_box(world, half_extents, &shape_), "nksim_shape_create_box");
    nksim_participant_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.user = this;
    // A failed callback records its RobotKit error for the caller of step().
    desc.prepare = [](void *user, const nksim_tick *tick) -> nksim_result {
        auto &self = *static_cast<Simulation *>(user);
        return (self.rejected_ = self.prepare(*tick)) == RK_OK ? NKSIM_OK : NKSIM_ERROR_BACKEND;
    };
    desc.discard = [](void *user) { static_cast<Simulation *>(user)->discard(); };
    desc.submit = [](void *user, const nksim_tick *tick) -> nksim_result {
        auto &self = *static_cast<Simulation *>(user);
        return (self.rejected_ = self.submit(*tick)) == RK_OK ? NKSIM_OK : NKSIM_ERROR_BACKEND;
    };
    desc.publish = [](void *user, const nksim_tick *tick) -> nksim_result {
        auto &self = *static_cast<Simulation *>(user);
        return (self.rejected_ = self.publish(*tick)) == RK_OK ? NKSIM_OK : NKSIM_ERROR_BACKEND;
    };
    desc.reset = [](void *user) -> nksim_result {
        auto &self = *static_cast<Simulation *>(user);
        return (self.rejected_ = self.reset_robots()) == RK_OK ? NKSIM_OK : NKSIM_ERROR_BACKEND;
    };
    require_sim(nksim_session_add_participant(session_, &desc, &participant_),
                "nksim_session_add_participant");
}

nksim_world Simulation::stopped_world() const {
    nksim_world world = 0;
    return nksim_session_get_world(session_, &world) == NKSIM_OK ? world : 0;
}

Simulation::~Simulation() {
    // No tick may call back into this object once teardown starts.
    if (participant_ != 0) nksim_session_remove_participant(session_, participant_);
    participant_ = 0;
    runtimes_.clear();
    for (const auto handle : handles_)
        internal::destroy_runtime(handle);
    handles_.clear();
    cleanup();
}

rk_result Simulation::reset_robot_base_pose(uint32_t robot_index, nksim_world world) {
    auto pose = robot_initial_poses_[robot_index];
    const bool mounted = std::any_of(robot_joints_.begin(), robot_joints_.end(),
        [robot_index](const RobotJointOwner &owner) { return owner.child_robot_index == robot_index; });
    if (mounted) {
        // Its physical joint owns the root pose, including when only this tool resets.
        const auto observed = read_body_pose(robot_base_bodies_[robot_index], pose);
        if (observed != RK_OK) return observed;
    } else if (set_body_pose(world, robot_base_bodies_[robot_index], pose.position, pose.rotation) != RK_OK)
        return RK_ERROR_BACKEND;
    return set_robot_base_node_pose(robot_index, pose);
}

rk_result Simulation::reset_robots() {
    const auto world = stopped_world();
    if (world == 0) return RK_ERROR_INVALID_STATE;
    for (std::size_t index = 0; index < runtimes_.size(); ++index) {
        const auto restored = reset_robot_base_pose(static_cast<uint32_t>(index), world);
        if (restored != RK_OK) return restored;
        // Kinematic bases follow their scene node on every tick, so a pose
        // driven by drive_robot_base() or a drive plant is restored there too.
        drives_[index].yaw = 0.0;
        std::fill(std::begin(drives_[index].rates), std::end(drives_[index].rates), 0.0);
        if (virtual_devices_[index] && !virtual_devices_[index]->reset()) return RK_ERROR_BACKEND;
        if (auto binding = bindings_[index].lock()) binding->reset();
        runtimes_[index]->reset_state();
    }
    return RK_OK;
}

rk_result Simulation::set_power_up_offsets(uint32_t robot_index, const double *offsets, uint32_t count,
                                         const uint32_t *side_drives, uint32_t side_count) {
    Lock lock(session_);
    const auto world = stopped_world();
    if (!world || !offsets || robot_index >= bindings_.size()) return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (std::find(virtual_bindings_.begin(), virtual_bindings_.end(), binding) != virtual_bindings_.end())
        return RK_ERROR_UNSUPPORTED;
    const auto &blueprint = runtimes_[robot_index]->blueprint();
    if (count != blueprint.joint_count) return RK_ERROR_INVALID_ARGUMENT;
    if (side_count > count || (side_count != 0 && !side_drives)) return RK_ERROR_INVALID_ARGUMENT;
    std::array<bool, RK_MAX_JOINTS> independent_sides{};
    for (uint32_t i = 0; i < side_count; ++i) {
        const auto joint = side_drives[i];
        if (joint >= count || independent_sides[joint] || !binding->actuated_joints_[joint] ||
            binding->passive_[joint]) return RK_ERROR_INVALID_ARGUMENT;
        uint32_t terms = 0;
        for (uint32_t k = 0; k < blueprint.coupling_count; ++k)
            if (blueprint.couplings[k].follower == joint) ++terms;
        if (terms != 1) return RK_ERROR_INVALID_ARGUMENT;
        independent_sides[joint] = true;
    }
    const auto observed = std::make_unique<rk_robot_state>();
    runtimes_[robot_index]->snapshot(*observed);
    if (observed->sequence != 0) return RK_ERROR_INVALID_STATE;
    std::array<nksim_joint_state, RK_MAX_JOINTS> before{};
    for (uint32_t joint = 0; joint < count; ++joint) {
        if (!std::isfinite(offsets[joint]) || binding->counter_origin_[joint] != 0.0 ||
            binding->slip_[joint] != 0.0 || binding->squaring_offset_[joint] != 0.0)
            return RK_ERROR_INVALID_ARGUMENT;
        if (blueprint.joints[joint].type == RK_RUNTIME_JOINT_FIXED) {
            if (offsets[joint] != 0.0) return RK_ERROR_INVALID_ARGUMENT;
            continue;
        }
        before[joint].struct_size = sizeof(before[joint]);
        if (nksim_joint_get_state(world, binding->joints_[joint], &before[joint]) != NKSIM_OK)
            return RK_ERROR_BACKEND;
        const double position = before[joint].position + offsets[joint];
        const auto &limits = blueprint.joints[joint];
        if (!std::isfinite(position) || position < limits.lower_limit || position > limits.upper_limit)
            return RK_ERROR_LIMIT;
    }
    for (uint32_t joint = 0; joint < count; ++joint) {
        bool coupled = false; double expected = 0.0;
        for (uint32_t k = 0; k < blueprint.coupling_count; ++k)
            if (blueprint.couplings[k].follower == joint) {
                coupled = true;
                expected += blueprint.couplings[k].ratio * offsets[blueprint.couplings[k].leader];
            }
        if (coupled && !independent_sides[joint] &&
            (!std::isfinite(expected) || std::abs(expected - offsets[joint]) > 1e-6))
            return RK_ERROR_INVALID_ARGUMENT;
    }
    for (uint32_t joint = 0; joint < count; ++joint) {
        if (blueprint.joints[joint].type == RK_RUNTIME_JOINT_FIXED) continue;
        if (nksim_joint_set_state(world, binding->joints_[joint],
                before[joint].position + offsets[joint], 0.0) != NKSIM_OK) {
            for (uint32_t restore = 0; restore <= joint; ++restore)
                if (blueprint.joints[restore].type != RK_RUNTIME_JOINT_FIXED)
                    nksim_joint_set_state(world, binding->joints_[restore],
                        before[restore].position, before[restore].velocity);
            return RK_ERROR_BACKEND;
        }
    }
    std::copy_n(offsets, count, binding->counter_origin_.begin());
    {
        std::lock_guard physical_lock(binding->physical_mutex_);
        for (uint32_t joint = 0; joint < count; ++joint)
            binding->physical_positions_[joint] = before[joint].position + offsets[joint];
    }
    // Replace initial holds with physical holds at the offset pose.
    binding->pending_targets_.clear();
    binding->queue_rest_holds();
    return RK_OK;
}

rk_result Simulation::set_coupling_law(uint32_t robot_index, const rk_simulation_coupling_law_desc &desc) {
    Lock lock(session_);
    if (robot_index >= bindings_.size() || desc.struct_size != sizeof(desc) ||
        desc.spring_count == 0 || desc.spring_count > NKSIM_MAX_COMPLIANCE_SPRINGS) return RK_ERROR_INVALID_ARGUMENT;
    const auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (desc.leader >= binding->joints_.size() || desc.follower >= binding->joints_.size()) return RK_ERROR_INVALID_ARGUMENT;
    const auto world = stopped_world();
    if (!world) return RK_ERROR_INVALID_STATE;
    nksim_coupling_law_desc law{};
    law.struct_size = sizeof(law);
    law.leader = binding->joints_[desc.leader]; law.follower = binding->joints_[desc.follower];
    law.spring_count = desc.spring_count;
    for (uint32_t spring = 0; spring < law.spring_count; ++spring) {
        if (desc.coordinate_count[spring] > NKSIM_MAX_COMPLIANCE_COORDINATES) return RK_ERROR_INVALID_ARGUMENT;
        law.compliance[spring] = desc.compliance[spring]; law.coordinate_count[spring] = desc.coordinate_count[spring];
        for (uint32_t c = 0; c < law.coordinate_count[spring]; ++c) {
            const auto index = spring * NKSIM_MAX_COMPLIANCE_COORDINATES + c;
            if (desc.coordinate_joint[index] >= binding->joints_.size()) return RK_ERROR_INVALID_ARGUMENT;
            law.coordinate_joint[index] = binding->joints_[desc.coordinate_joint[index]];
            law.gradient[index] = desc.gradient[index];
        }
    }
    // Independent fan-out drives are represented by kinematic targets, not a
    // backend transmission. Like their constant stiffness, a constitutive law
    // has no physical response until the coupling is simulated physically.
    for (const auto &coupling : binding->kinematic_couplings_)
        if (coupling.leader == desc.leader && coupling.follower == desc.follower)
            return RK_OK;
    uint32_t features = 0;
    if (nksim_world_get_features(world, &features) != NKSIM_OK) return RK_ERROR_BACKEND;
    // The reference backend is deliberately kinematic: it ignores physical spring responses, including variable ones.
    if (!(features & NKSIM_WORLD_FEATURE_COMPLIANT_COUPLINGS)) return RK_OK;
    return from_sim(nksim_joint_set_coupling_law(world, &law));
}

rk_result Simulation::set_joint_slip(uint32_t robot_index, uint32_t joint, double offset) {
    // The tick lock orders this between completed host steps, like a base drive.
    Lock lock(session_);
    if (robot_index >= bindings_.size() || !std::isfinite(offset))
        return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding)
        return RK_ERROR_INVALID_HANDLE;
    if (joint >= binding->slip_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    binding->slip_[joint] = offset;
    return RK_OK;
}

rk_result Simulation::set_cylinder_pressure_ratio(uint32_t robot_index, uint32_t drive, double ratio) {
    Lock lock(session_);
    if (robot_index >= bindings_.size() || !std::isfinite(ratio) || ratio < 0.0)
        return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding)
        return RK_ERROR_INVALID_HANDLE;
    if (drive >= binding->cylinder_drives_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    binding->cylinder_drives_[drive].pressure_ratio = ratio;
    return RK_OK;
}

rk_result Simulation::set_squaring_hold(uint32_t robot_index, uint32_t joint, bool active,
                                       double position) {
    Lock lock(session_);
    if (robot_index >= bindings_.size() || !std::isfinite(position))
        return RK_ERROR_INVALID_ARGUMENT;
    auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (std::find(virtual_bindings_.begin(), virtual_bindings_.end(), binding) != virtual_bindings_.end())
        return RK_ERROR_UNSUPPORTED;
    if (joint >= binding->squaring_hold_.size() || !binding->actuated_joints_[joint] ||
        binding->passive_[joint]) return RK_ERROR_INVALID_ARGUMENT;
    // A stepper hold freezes emitted pulses, not the rotor's elastic deflection under load.
    binding->squaring_position_[joint] = active && binding->stepper_[joint].steps_per_unit != 0.0
        ? binding->quantized_motor_position(joint, binding->motor_position_[joint]) + binding->slip_[joint] : position;
    binding->squaring_hold_[joint] = active ? 1 : 0;
    // Releasing preserves alignment separately from subsequent lost-step slip.
    return RK_OK;
}

rk_result Simulation::reset_robot(uint32_t robot_index) {
    Lock lock(session_);
    const auto world = stopped_world();
    if (world == 0 || robot_index >= bindings_.size())
        return RK_ERROR_INVALID_STATE;
    auto binding = bindings_[robot_index].lock();
    if (!binding)
        return RK_ERROR_INVALID_HANDLE;
    for (auto body : binding->bodies_)
        if (nksim_body_reset(world, body) != NKSIM_OK)
            return RK_ERROR_BACKEND;
    const auto restored = reset_robot_base_pose(robot_index, world);
    if (restored != RK_OK) return restored;
    auto &drive = drives_[robot_index];
    drive.yaw = 0.0;
    std::fill(std::begin(drive.rates), std::end(drive.rates), 0.0);
    if (virtual_devices_[robot_index] && !virtual_devices_[robot_index]->reset()) return RK_ERROR_BACKEND;
    binding->reset();
    runtimes_[robot_index]->reset_state();
    return RK_OK;
}

rk_result Simulation::virtual_device_ready(uint32_t robot_index, uint32_t &ready) {
    Lock lock(session_);
    if (robot_index >= virtual_devices_.size() || !virtual_devices_[robot_index]) return RK_ERROR_INVALID_ARGUMENT;
    ready = virtual_devices_[robot_index]->ready_for_plans() ? 1 : 0;
    return RK_OK;
}

rk_result Simulation::stop_virtual_device(uint32_t robot_index) {
    Lock lock(session_);
    if (robot_index >= virtual_devices_.size() || !virtual_devices_[robot_index]) return RK_ERROR_INVALID_ARGUMENT;
    return virtual_devices_[robot_index]->stop_device() ? RK_OK : RK_ERROR_BACKEND;
}
rk_result Simulation::set_virtual_device_input(uint32_t robot_index, uint32_t kind, uint32_t input, double value) {
    Lock lock(session_);
    if (robot_index >= virtual_devices_.size() || !virtual_devices_[robot_index]) return RK_ERROR_INVALID_ARGUMENT;
    return virtual_devices_[robot_index]->set_peripheral_input(kind, input, value) ? RK_OK : RK_ERROR_INVALID_ARGUMENT;
}
rk_result Simulation::get_virtual_device_sensor(uint32_t robot_index, uint32_t slot, rk_simulation_device_sensor &sensor) {
    Lock lock(session_);
    if (robot_index >= virtual_devices_.size() || !virtual_devices_[robot_index]) return RK_ERROR_INVALID_ARGUMENT;
    return virtual_devices_[robot_index]->sensor_sample(slot, sensor.sample, sensor.values) ? RK_OK : RK_ERROR_INVALID_ARGUMENT;
}

rk_result Simulation::get_joint_sample(uint32_t robot_index, uint32_t joint, rk_simulation_joint_sample &sample) {
    Lock lock(session_);
    if (robot_index >= bindings_.size()) return RK_ERROR_INVALID_ARGUMENT;
    const auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (joint >= binding->joints_.size()) return RK_ERROR_INVALID_ARGUMENT;
    const auto snapshot = nksim_session_latest_snapshot(session_);
    nksim_clock clock{};
    clock.struct_size = sizeof(clock);
    uint64_t count = 0;
    if (!snapshot || nksim_snapshot_get_clock(snapshot, &clock) != NKSIM_OK ||
        nksim_snapshot_get_joint_count(snapshot, &count) != NKSIM_OK) return RK_ERROR_INVALID_STATE;
    for (uint64_t index = 0; index < count; ++index) {
        nksim_joint_state state{};
        state.struct_size = sizeof(state);
        if (nksim_snapshot_get_joint(snapshot, index, &state) != NKSIM_OK) return RK_ERROR_BACKEND;
        if (state.joint != binding->joints_[joint]) continue;
        if (!std::isfinite(state.position) || !std::isfinite(state.velocity) || !std::isfinite(state.effort))
            return RK_ERROR_BACKEND;
        sample = {clock.step_index, clock.time, state.position, state.velocity, state.effort};
        return RK_OK;
    }
    return RK_ERROR_BACKEND;
}

rk_result Simulation::get_virtual_device_channel(uint32_t robot_index, uint32_t channel, double &value) {
    Lock lock(session_);
    if (robot_index >= virtual_devices_.size() || !virtual_devices_[robot_index] ||
        channel >= runtimes_[robot_index]->blueprint().channel_count) return RK_ERROR_INVALID_ARGUMENT;
    const auto channels = virtual_devices_[robot_index]->channel_values();
    if (channel >= channels.size() || !std::isfinite(channels[channel])) return RK_ERROR_BACKEND;
    value = channels[channel];
    return RK_OK;
}

rk_result Simulation::cut_virtual_device_link(uint32_t robot_index, bool cut) {
    Lock lock(session_);
    if (robot_index >= virtual_devices_.size() || !virtual_devices_[robot_index])
        return RK_ERROR_INVALID_ARGUMENT;
    virtual_devices_[robot_index]->cut_link(cut);
    return RK_OK;
}

rk_result Simulation::prepare(const nksim_tick &tick) {
    // Simulated endpoints apply commands and publish feedback on the fixed
    // simulation clock, including when the owner paces ticks using wall time.
    // Brake deadlines and feedback freshness must advance with physics.
    // A robot whose commands cannot be applied faults alone: the others still
    // apply theirs and the tick goes ahead. Rejecting the whole tick would let
    // one robot, for instance a fallen humanoid whose policy keeps commanding
    // it, stop every machine that shares the session.
    // The session labels the step by its end epoch. Commands and their
    // interpolated references start before that physics step; publishing below
    // uses its end epoch. Predicting to the end here advances geared masters twice.
    const auto simulation_ns = (tick.step_index - 1) * static_cast<std::uint64_t>(period_.count());
    for (std::size_t index = 0; index < runtimes_.size(); ++index) {
        if (runtimes_[index]->apply_pending_commands(simulation_ns) != RK_OK)
            runtimes_[index]->fail_tick();
    }
    return RK_OK;
}

void Simulation::discard() noexcept {
    for (const auto &runtime : runtimes_)
        runtime->discard_pending_commands();
}

rk_result Simulation::submit(const nksim_tick &tick) {
    const auto simulation_ns = tick.step_index * static_cast<std::uint64_t>(period_.count());
    std::size_t binding_index = 0;
    if (virtual_samples_.size() != runtimes_.size())
        virtual_samples_.resize(runtimes_.size());
    virtual_sample_results_.assign(runtimes_.size(), RK_OK);
    for (auto it = bindings_.begin(); it != bindings_.end();) {
        const auto binding = it->lock();
        if (!binding) {
            it = bindings_.erase(it);
            virtual_bindings_.erase(virtual_bindings_.begin() + binding_index);
            virtual_devices_.erase(virtual_devices_.begin() + binding_index);
            continue;
        }
        auto targets = binding->take_pending_targets();
        if (binding_index >= runtimes_.size()) return RK_ERROR_BACKEND;
        auto &runtime = *runtimes_[binding_index];
        const bool needs_process = !binding->cylinder_drives_.empty() ||
            !binding->velocity_drives_.empty() || !binding->brakes_.empty();
        const RobotRuntime::ProcessSnapshot *process_snapshot = nullptr;
        if (needs_process) {
            runtime.read_process_snapshot(binding->process_scratch_);
            process_snapshot = &binding->process_scratch_;
        }
        auto process_fault = binding->apply_cylinder_valves(runtime, targets, false, process_snapshot);
        if (!process_fault) process_fault = binding->apply_velocity_drives(runtime, targets, false, process_snapshot);
        rk_result brake_result = RK_OK;
        if (!process_fault) brake_result = binding->apply_brake_coils(runtime, process_fault, false, process_snapshot);
        if (process_fault || brake_result != RK_OK) {
            // Reject this robot's staged motion, keep the shared world advancing, and
            // apply physical de-energized behavior (latched valves retain supply air).
            runtime.fail_tick(process_fault ? process_fault->code() : RK_FAULT_ENDPOINT);
            targets = binding->take_pending_targets();
            const auto safe_valves = binding->apply_cylinder_valves(runtime, targets, true);
            const auto safe_velocity = binding->apply_velocity_drives(runtime, targets, true);
            std::optional<ProcessChannelFault> safe_brake_fault;
            if (binding->apply_brake_coils(runtime, safe_brake_fault, true) != RK_OK) return RK_ERROR_BACKEND;
        }
        if (virtual_devices_[binding_index]) {
            rk_robot_state &state = virtual_samples_[binding_index];
            state = {};
            const auto result = virtual_devices_[binding_index]->sample(simulation_ns, state);
            if (result != RK_OK && result != RK_ERROR_STALE_STATE) return result;
            virtual_sample_results_[binding_index] = result;
            const auto positions = virtual_devices_[binding_index]->joint_positions();
            if (positions.size() != binding->joints_.size()) return RK_ERROR_BACKEND;
            for (std::size_t joint = 0; joint < positions.size(); ++joint) {
                if (!binding->actuated_joints_[joint] || binding->device_free_[joint]) continue;
                nksim_joint_target target{};
                target.struct_size = sizeof(target);
                target.joint = binding->joints_[joint];
                target.mode = NKSIM_JOINT_TARGET_POSITION;
                target.target = positions[joint];
                target.max_force = 1e9;
                // A motor holds its shaft as a spring of its own stiffness to where the device says the shaft is
                // (`MotorHold`), not by the generic position law, which only a motor with no model keeps.
                if (binding->device_hold_stiffness_[joint] > 0.0) {
                    target.mode = NKSIM_JOINT_TARGET_SERVO;
                    target.stiffness = binding->device_hold_stiffness_[joint];
                    target.damping = binding->device_hold_damping_[joint];
                    // The device emits its steps over the tick, not all at its start: the shaft follows them at their rate.
                    // Taken as one jump a tick, they would shake the machine at the tick's rate.
                    target.target = binding->device_previous_[joint].value_or(positions[joint]);
                    target.end_position = positions[joint];
                    target.velocity = target.end_velocity = (target.end_position - target.target) / binding->step_;
                    target.reference_duration = binding->step_;
                    binding->device_previous_[joint] = positions[joint];
                }
                targets.push_back(target);
            }
        }
        binding->advance_motor_counters(targets);
        if (nksim_session_submit_joint_targets(session_, targets.data(),
                                               static_cast<uint32_t>(targets.size())) != NKSIM_OK)
            return RK_ERROR_BACKEND;
        ++it;
        ++binding_index;
    }
    // Targets taken above are the ones every robot applied for this tick.
    return advance_drives();
}

rk_result Simulation::publish(const nksim_tick &tick) {
    robot_tick_poses_ = robot_base_poses_;
    const auto simulation_ns = tick.step_index * static_cast<std::uint64_t>(period_.count());
    // Every robot publishes from the one snapshot. One that cannot, for
    // instance because a joint is beyond its limit, faults on its own; the
    // robots after it in the list are neither skipped nor failed.
    for (std::size_t index = 0; index < runtimes_.size(); ++index) {
        if (virtual_devices_[index] &&
            virtual_sample_results_[index] == RK_ERROR_STALE_STATE &&
            !virtual_devices_[index]->ready_for_plans()) {
            rk_robot_state previous{};
            previous.struct_size = sizeof(previous);
            runtimes_[index]->snapshot(previous);
            // A virtual UART attaches asynchronously. Until its first packet,
            // there is no observation to publish, nor an epoch from which to
            // admit motion. Do not fabricate feedback or fault a cold link.
            // Once any packet was accepted, stale feedback follows the normal
            // runtime fault policy, including during later clock resync.
            if (previous.sequence == 0 && previous.safety == RK_SAFETY_READY &&
                !previous.trajectory_active && previous.trajectory_queue_depth == 0)
                continue;
        }
        const auto sample_result = virtual_devices_[index]
            ? runtimes_[index]->publish_presampled(simulation_ns, virtual_samples_[index],
                                                  virtual_sample_results_[index])
            : runtimes_[index]->publish_sample(simulation_ns);
        if (sample_result != RK_OK)
            runtimes_[index]->fail_tick();
    }
    return RK_OK;
}

uint64_t Simulation::step_index() const {
    nksim_session_status status{};
    status.struct_size = sizeof(status);
    return nksim_session_get_status(session_, &status) == NKSIM_OK ? status.step_index : 0;
}

double Simulation::simulation_time() const {
    nksim_session_status status{};
    status.struct_size = sizeof(status);
    return nksim_session_get_status(session_, &status) == NKSIM_OK ? status.simulation_time : 0.0;
}

void Simulation::cleanup() noexcept {
    if (participant_ != 0) nksim_session_remove_participant(session_, participant_);
    participant_ = 0;
    if (session_ == 0) return;
    // A borrowed session keeps its world: remove this simulation's robots from
    // it when it is stopped, or leave them to the world's owner otherwise.
    Lock lock(session_);
    const auto world = stopped_world();
    if (world != 0) {
        // One model recompile for the whole robot, not one per joint and body.
        const bool batched = nksim_world_begin_topology_update(world) == NKSIM_OK;
        for (const auto &owner : object_joints_) nksim_joint_destroy(world, owner.joint);
        for (const auto &owner : robot_joints_) nksim_joint_destroy(world, owner.joint);
        for (const auto joint : joints_) nksim_joint_destroy(world, joint);
        for (const auto body : bodies_) nksim_body_destroy(world, body);
        if (batched) nksim_world_end_topology_update(world);
        for (const auto shape : link_shapes_) nksim_shape_destroy(world, shape);
        if (shape_ != 0) nksim_shape_destroy(world, shape_);
        nkscene_transaction transaction = 0;
        if (!nodes_.empty() && nkscene_transaction_begin(scene_, &transaction) == NKS_OK) {
            for (const auto node : nodes_) nkscene_tx_destroy_node(transaction, node);
            nkscene_change_set changes = 0;
            if (nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK &&
                changes != 0)
                nkscene_change_set_destroy(changes);
        }
    }
    joints_.clear();
    object_joints_.clear();
    robot_joints_.clear();
    object_carriers_.clear();
    bodies_.clear();
    link_shapes_.clear();
    nodes_.clear();
    shape_ = 0;
}

} // namespace robotkit
