#include "physics_backend_internal.hpp"

namespace nksim::test_backend {

nksim_result TestPhysicsBackend::initialize(const nksim_world_desc &desc) {
    gravity = {desc.gravity[0], desc.gravity[1], desc.gravity[2]};
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_create(const BackendBodyDesc &desc,
                         std::uint64_t *out_body) {
    if (!out_body)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    TestBody body;
    body.id = next_body++;
    body.describe(desc);
    if(!desc.has_inertial_properties&&desc.mass>0&&(desc.shape_type==NKSIM_SHAPE_CONVEX||!desc.shape_parts.empty()))derive_hull_inertia(body.desc);
    body.state.backend_body = body.id;
    body.state.position = desc.position;
    body.state.rotation = desc.rotation;
    bodies.push_back(body);
    *out_body = body.id;
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_destroy(std::uint64_t id) {
    previous_root_velocity.erase(id);
    for(auto it=contact_geometry.begin();it!=contact_geometry.end();)if(it->first[0]==id||it->first[2]==id)it=contact_geometry.erase(it);else ++it;
    for(auto it=local_hulls.begin();it!=local_hulls.end();)if(it->first.first==id)it=local_hulls.erase(it);else ++it;
    const auto before = bodies.size();
    bodies.erase(std::remove_if(bodies.begin(), bodies.end(),
                                [id](const TestBody &body) { return body.id == id; }),
                 bodies.end());
    return bodies.size() == before ? NKSIM_ERROR_INVALID_HANDLE : NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_set_state(std::uint64_t id,
                            const BackendBodyState &state) {
    auto *body = find_body(id);
    if (!body)
        return NKSIM_ERROR_INVALID_HANDLE;
    if (auto *incoming = body->desc.motion_type == NKSIM_MOTION_DYNAMIC ? parent_joint(id) : nullptr) {
        // F4: a joint-connected DYNAMIC body's pose is derived, not
        // independent; it can be reset to its declared rest pose (which
        // zeroes the joint), but not teleported away from its
        // articulation — mirrors the MuJoCo backend's own
        // constrained-link convention. A kinematic/static body with an
        // incoming joint (e.g. an externally-scripted second link) is
        // unaffected, exactly as before this fix.
        for (int i = 0; i < 3; ++i)
            if (std::abs(state.position[i] - body->desc.position[i]) > 1e-9)
                return NKSIM_ERROR_UNSUPPORTED;
        for (int i = 0; i < 4; ++i)
            if (std::abs(state.rotation[i] - body->desc.rotation[i]) > 1e-9)
                return NKSIM_ERROR_UNSUPPORTED;
        incoming->state.position = incoming->state.velocity = incoming->state.effort = 0.0;
        previous_joint_velocity[incoming->id]=0;
        previous_joint_position[incoming->id]=0;
    }
    body->state = state;
    body->state.backend_body = id;
    // F4: a root's new pose (or a reset child's zeroed joint) must
    // propagate to every descendant immediately, not just at the next step.
    return recompute_articulated_poses(0.0);
}

nksim_result TestPhysicsBackend::body_reconfigure(std::uint64_t id, const BackendBodyDesc &desc) {
    auto *body = find_body(id);
    if (!body) return NKSIM_ERROR_INVALID_HANDLE;
    for (auto it = contact_geometry.begin(); it != contact_geometry.end();)
        if (it->first[0] == id || it->first[2] == id) it = contact_geometry.erase(it);
        else ++it;
    for (auto it = local_hulls.begin(); it != local_hulls.end();)
        if (it->first.first == id) it = local_hulls.erase(it);
        else ++it;
    auto next = desc;
    next.position = body->desc.position;
    next.rotation = body->desc.rotation;
    if (!next.has_inertial_properties && next.mass > 0 &&
        (next.shape_type == NKSIM_SHAPE_CONVEX || !next.shape_parts.empty()))
        derive_hull_inertia(next);
    body->describe(std::move(next));
    if (body->desc.motion_type != NKSIM_MOTION_KINEMATIC) body->carrier.clear();
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_set_mass(std::uint64_t id, double mass) {
    auto *body = find_body(id);
    if (!body) return NKSIM_ERROR_INVALID_HANDLE;
    if (!std::isfinite(mass) || mass <= 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
    if (body->desc.motion_type == NKSIM_MOTION_STATIC) return NKSIM_ERROR_INVALID_STATE;
    if(body->desc.has_inertial_properties&&body->desc.mass>0)
        for(auto &value:body->desc.inertia_tensor)value*=mass/body->desc.mass;
    body->desc.mass = mass;
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_exclude_pair(std::uint64_t first, std::uint64_t second) {
    if (!find_body(first) || !find_body(second)) return NKSIM_ERROR_INVALID_HANDLE;
    if (first == second) return NKSIM_ERROR_INVALID_ARGUMENT;
    excluded_pairs.emplace(std::min(first, second), std::max(first, second));
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_set_motion_type(std::uint64_t id, std::uint32_t motion_type,
                                  double) {
    auto *body = find_body(id);
    if (!body) return NKSIM_ERROR_INVALID_HANDLE;
    if (motion_type != NKSIM_MOTION_DYNAMIC && motion_type != NKSIM_MOTION_KINEMATIC)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    body->desc.motion_type = motion_type;
    if (motion_type != NKSIM_MOTION_KINEMATIC) body->carrier.clear();
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::body_set_carrier(std::uint64_t id, const BackendBodyCarrier &relation) {
    auto *body = find_body(id), *parent = find_body(relation.carrier);
    if (!body || !parent) return NKSIM_ERROR_INVALID_HANDLE;
    if (body->desc.motion_type != NKSIM_MOTION_KINEMATIC || id == relation.carrier)
        return NKSIM_ERROR_INVALID_STATE;
    body->carrier.bind(relation, body->state, parent->state);
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::apply_forces(const BackendBodyForce *forces,
                          std::uint32_t count) {
    if (count != 0 && !forces)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (std::uint32_t index = 0; index < count; ++index) {
        auto *body = find_body(forces[index].backend_body);
        if (!body)
            return NKSIM_ERROR_INVALID_HANDLE;
        for (int axis = 0; axis < 3; ++axis) {
            body->force[axis] += forces[index].force[axis];
            body->torque[axis] += forces[index].torque[axis];
        }
    }
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::joint_create(const BackendJointDesc &desc,
                          std::uint64_t *out_joint) {
    if (!out_joint)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    if (!find_body(desc.body_a) || !find_body(desc.body_b))
        return NKSIM_ERROR_INVALID_HANDLE;
    TestJoint joint;
    joint.id = next_joint++;
    joint.desc = desc;
    joint.state.backend_joint = joint.id;
    joints.push_back(joint);
    *out_joint = joint.id;
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::joint_destroy(std::uint64_t id) {
    previous_joint_velocity.erase(id);
    previous_joint_position.erase(id);
    const auto before = joints.size();
    joints.erase(std::remove_if(joints.begin(), joints.end(),
                                [id](const TestJoint &joint) { return joint.id == id; }),
                 joints.end());
    couplings.erase(std::remove_if(couplings.begin(), couplings.end(),
        [id](const auto &value) { return value.leader == id || value.follower == id; }),
        couplings.end());
    order_followers();
    return joints.size() == before ? NKSIM_ERROR_INVALID_HANDLE : NKSIM_OK;
}

// This kinematic test backend cannot represent passive friction or brake holding.
nksim_result TestPhysicsBackend::joint_configure_brake(std::uint64_t, BrakeParameters) {
    return NKSIM_ERROR_UNSUPPORTED;
}
nksim_result TestPhysicsBackend::joint_set_brake_release(std::uint64_t, bool) {
    return NKSIM_ERROR_UNSUPPORTED;
}
nksim_result TestPhysicsBackend::joint_couple(const BackendJointCoupling &coupling) {
    if (!find_joint(coupling.leader) || !find_joint(coupling.follower))
        return NKSIM_ERROR_INVALID_HANDLE;
    // A follower with several couplings is the sum of their terms: each leader once, no cycles.
    for (const auto &existing : couplings)
        if (existing.follower == coupling.follower && existing.leader == coupling.leader)
            return NKSIM_ERROR_INVALID_ARGUMENT;
    couplings.push_back(coupling);
    if (!order_followers()) {
        couplings.pop_back();
        order_followers();
        return NKSIM_ERROR_INVALID_ARGUMENT;
    }
    enforce_couplings();
    return recompute_articulated_poses(0.0);
}

nksim_result TestPhysicsBackend::closure_create(const BackendClosure &) {
    return NKSIM_ERROR_UNSUPPORTED;
}

nksim_result TestPhysicsBackend::set_joint_targets(const BackendJointTarget *targets,
                               std::uint32_t count) {
    if (count != 0 && !targets)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (std::uint32_t index = 0; index < count; ++index) {
        auto *joint = find_joint(targets[index].backend_joint);
        if (!joint)
            return NKSIM_ERROR_INVALID_HANDLE;
        joint->target_mode = targets[index].mode;
        joint->effort_limit = targets[index].max_force;
        switch (targets[index].mode) {
        case NKSIM_JOINT_TARGET_POSITION:
        case NKSIM_JOINT_TARGET_SERVO:
            // Joints here follow their targets exactly, so a servo's
            // position target is reached at once, as a position target is.
            joint->state.position = targets[index].target;
            joint->state.velocity = targets[index].mode == NKSIM_JOINT_TARGET_SERVO ? targets[index].velocity : 0.0;
            break;
        case NKSIM_JOINT_TARGET_VELOCITY:
        case NKSIM_JOINT_TARGET_FLOW:
            joint->state.velocity = targets[index].target;
            break;
        case NKSIM_JOINT_TARGET_EFFORT:
            joint->state.effort = targets[index].target;
            break;
        default:
            return NKSIM_ERROR_INVALID_ARGUMENT;
        }
        clamp_joint_position(*joint);
    }
    // F4: an instant position-mode target must move the body right away
    // (this backend applies it exactly, with no gradual interpolation),
    // not only at the next step.
    enforce_couplings();
    return recompute_articulated_poses(0.0);
}

nksim_result TestPhysicsBackend::contact_pair_create(const BackendContactPair &pair) {
    const auto *a=find_body(pair.body_a),*b=find_body(pair.body_b);
    if(!a||!b)return NKSIM_ERROR_INVALID_HANDLE;
    if (pair.part_a >= std::max(std::size_t(1), a->desc.shape_parts.size()) ||
        pair.part_b >= std::max(std::size_t(1), b->desc.shape_parts.size()) ||
        !std::isfinite(pair.surface.friction[0]) || pair.surface.friction[0] < 0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    force_pairs.push_back(pair);
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::read_body_states(BackendBodyState *states,
                              std::uint32_t count) {
    if (count != 0 && !states)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (std::uint32_t index = 0; index < count; ++index) {
        const auto *body = find_body(states[index].backend_body);
        if (!body)
            return NKSIM_ERROR_INVALID_HANDLE;
        states[index] = body->state;
    }
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::read_joint_states(BackendJointState *states,
                               std::uint32_t count) {
    if (count != 0 && !states)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (std::uint32_t index = 0; index < count; ++index) {
        const auto *joint = find_joint(states[index].backend_joint);
        if (!joint)
            return NKSIM_ERROR_INVALID_HANDLE;
        states[index] = joint->state;
    }
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::read_contacts(std::vector<BackendContact> &out) {
    out = contacts;
    return NKSIM_OK;
}

nksim_result TestPhysicsBackend::joint_set_state(std::uint64_t id, double position, double velocity) {
    auto *joint = find_joint(id);
    if (!joint) return NKSIM_ERROR_INVALID_HANDLE;
    joint->state.position = position;
    joint->state.velocity = velocity;
    clamp_joint_position(*joint);
    enforce_couplings();
    return recompute_articulated_poses(0.0);
}

} // namespace nksim::test_backend

namespace nksim {

std::unique_ptr<PhysicsBackend> make_test_physics_backend() {
    return std::make_unique<test_backend::TestPhysicsBackend>();
}

} // namespace nksim
