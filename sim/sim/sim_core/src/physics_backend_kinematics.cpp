#include "physics_backend_internal.hpp"

namespace nksim::test_backend {

nksim_result TestPhysicsBackend::place_carriers(double phase, double dt) {
    if (std::none_of(bodies.begin(), bodies.end(), [](const auto &body) { return body.carrier.target.carrier != 0; }))
        return NKSIM_OK;
    std::map<std::uint64_t, BackendBodyState> original, placed;
    for (const auto &body : bodies) original.emplace(body.id, body.state);
    std::set<std::uint64_t> visiting;
    nksim_result status = NKSIM_OK;
    std::function<BackendBodyState(std::uint64_t)> resolve;
    resolve = [&](std::uint64_t id) -> BackendBodyState {
        const auto found = placed.find(id);
        if (found != placed.end()) return found->second;
        auto *body = find_body(id);
        if (!body || !visiting.insert(id).second) { status = NKSIM_ERROR_INVALID_STATE; return {}; }
        auto value = original.at(id);
        if (body->carrier.target.carrier != 0)
            value = body->carrier.at(resolve(body->carrier.target.carrier), phase, dt);
        else {
            auto root = id;
            while (const auto *joint = parent_joint(root)) root = joint->desc.body_a;
            const auto *owner = find_body(root);
            if (owner && owner->carrier.target.carrier != 0) {
                const auto local = KinematicCarrier::relative(original.at(root), value);
                std::array<double, 3> linear{}, angular{};
                KinematicCarrier::relative_twist(original.at(root), value, linear, angular);
                value = KinematicCarrier::compose(resolve(root), local, linear, angular);
            }
        }
        value.backend_body = id;
        visiting.erase(id);
        placed.emplace(id, value);
        return value;
    };
    for (const auto &body : bodies) resolve(body.id);
    if (status != NKSIM_OK) return status;
    for (auto &body : bodies) body.state = placed.at(body.id);
    return NKSIM_OK;
}

/**
 * Fills `follower_order` with each coupled joint after the coupled joints among its leaders.
 * Returns false, leaving it partial, when the couplings form a cycle.
 */
bool TestPhysicsBackend::order_followers() {
    follower_order.clear();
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
            follower_order.push_back(*at);
            at = pending.erase(at);
            progress = true;
        }
        if (!progress) return false;
    }
    return true;
}

void TestPhysicsBackend::enforce_couplings() {
    if (follower_order.empty() && !couplings.empty()) order_followers();
    for (const auto id : follower_order) {
        auto *follower = find_joint(id);
        if (!follower) continue;
        double position = 0.0, velocity = 0.0;
        for (const auto &coupling : couplings) {
            if (coupling.follower != id) continue;
            const auto *leader = find_joint(coupling.leader);
            if (!leader) continue;
            position += coupling.ratio * leader->state.position + coupling.offset;
            velocity += coupling.ratio * leader->state.velocity;
        }
        follower->state.position = position;
        follower->state.velocity = velocity;
    }
}
const TestJoint *TestPhysicsBackend::parent_joint(std::uint64_t body_id) const noexcept {
    for(const auto &joint:joints)if(joint.desc.body_b==body_id)return &joint;
    return nullptr;
}
TestJoint *TestPhysicsBackend::parent_joint(std::uint64_t body_id) noexcept {
    for (auto &joint : joints)
        if (joint.desc.body_b == body_id) return &joint;
    return nullptr;
}

void TestPhysicsBackend::clamp_joint_position(TestJoint &joint) noexcept {
    if (joint.desc.lower_limit < joint.desc.upper_limit) {
        if (joint.state.position < joint.desc.lower_limit) joint.state.position = joint.desc.lower_limit;
        if (joint.state.position > joint.desc.upper_limit) joint.state.position = joint.desc.upper_limit;
    }
}

int TestPhysicsBackend::body_index(std::uint64_t id) const noexcept {
    for (std::size_t i = 0; i < bodies.size(); ++i)
        if (bodies[i].id == id) return static_cast<int>(i);
    return -1;
}

/**
 * Recomputes every joint-connected body's world pose from its parent
 * and current joint position, in topological order:
 * world_T_child = world_T_parent . T(anchor_a, rotation_a) . M(q) . T(anchor_b, rotation_b)^-1,
 * M(q) built from the joint-frame axis recovered from axis_a/rotation_a
 * (undoing rotation_a), matching KinematicChain's own FK composition.
 * A joint-connected body's velocity is set by finite difference here
 * (dt <= 0 skips this and zeroes it) so IMU-style consumers on arm
 * links read something physical; step() itself never force-integrates
 * these bodies. Returns NKSIM_ERROR_INVALID_ARGUMENT if the joint graph
 * contains a cycle.
 */
nksim_result TestPhysicsBackend::recompute_articulated_poses(double dt) {
    std::vector<bool> resolved(bodies.size(), false);
    std::size_t remaining = 0;
    for (std::size_t i = 0; i < bodies.size(); ++i) {
        // Only a DYNAMIC child's pose is derived from its joint; a
        // kinematic or static body with an "incoming joint" (e.g. a
        // second externally-scripted link) keeps whatever pose it was
        // given, exactly as before this fix.
        resolved[i] = bodies[i].desc.motion_type != NKSIM_MOTION_DYNAMIC ||
            parent_joint(bodies[i].id) == nullptr;
        if (!resolved[i]) ++remaining;
    }
    for (std::size_t pass = 0; pass <= bodies.size() && remaining > 0; ++pass) {
        for (auto &joint : joints) {
            const auto child_index = body_index(joint.desc.body_b);
            const auto parent_index = body_index(joint.desc.body_a);
            if (child_index < 0 || parent_index < 0 || resolved[static_cast<std::size_t>(child_index)] ||
                !resolved[static_cast<std::size_t>(parent_index)])
                continue;
            clamp_joint_position(joint);
            auto &parent = bodies[static_cast<std::size_t>(parent_index)];
            auto &child = bodies[static_cast<std::size_t>(child_index)];
            const Xform parent_pose{parent.state.position, parent.state.rotation};
            const Xform anchor_a{joint.desc.anchor_a, normalize(joint.desc.rotation_a)};
            const Xform anchor_b{joint.desc.anchor_b, normalize(joint.desc.rotation_b)};
            const auto axis_joint_frame = rotate(conjugate(normalize(joint.desc.rotation_a)), joint.desc.axis_a);
            const Xform new_pose = compose(
                compose(compose(parent_pose, anchor_a), motion(joint.desc.type, axis_joint_frame, joint.state.position, joint.desc.lead)),
                inverse(anchor_b));
            const auto previous_position = child.state.position;
            const auto previous_rotation = child.state.rotation;
            child.state.position = new_pose.pos;
            child.state.rotation = normalize(new_pose.rot);
            if (dt > 0.0) {
                child.state.linear_velocity = scale(sub(child.state.position, previous_position), 1.0 / dt);
                child.state.angular_velocity = angular_velocity_from_delta(previous_rotation, child.state.rotation, dt);
            } else {
                child.state.linear_velocity = {0.0, 0.0, 0.0};
                child.state.angular_velocity = {0.0, 0.0, 0.0};
            }
            resolved[static_cast<std::size_t>(child_index)] = true;
            --remaining;
        }
    }
    return remaining > 0 ? NKSIM_ERROR_INVALID_ARGUMENT : NKSIM_OK;
}

TestBody *TestPhysicsBackend::find_body(std::uint64_t id) noexcept {
    for (auto &body : bodies) {
        if (body.id == id)
            return &body;
    }
    return nullptr;
}

const TestBody *TestPhysicsBackend::find_body(std::uint64_t id) const noexcept {
    for (const auto &body : bodies) {
        if (body.id == id)
            return &body;
    }
    return nullptr;
}

TestJoint *TestPhysicsBackend::find_joint(std::uint64_t id) noexcept {
    for (auto &joint : joints) {
        if (joint.id == id)
            return &joint;
    }
    return nullptr;
}

const TestJoint *TestPhysicsBackend::find_joint(std::uint64_t id) const noexcept {
    for (const auto &joint : joints) {
        if (joint.id == id)
            return &joint;
    }
    return nullptr;
}

void TestPhysicsBackend::record_velocity_history() {
    for (const auto &j : joints)
        previous_joint_velocity[j.id] = j.state.velocity;
    for (const auto &b : bodies)
        if (b.desc.motion_type != NKSIM_MOTION_DYNAMIC)
            previous_root_velocity[b.id] = {b.state.linear_velocity, b.state.angular_velocity};
}

bool TestPhysicsBackend::has_effort_axes() const {
    for (const auto &j : joints)
        if (j.target_mode == NKSIM_JOINT_TARGET_EFFORT)
            return true;
    return false;
}

bool TestPhysicsBackend::same_articulation(std::uint64_t a, std::uint64_t b) const {
    std::vector<std::uint64_t> pending{a};
    for (std::size_t i = 0; i < pending.size(); ++i) {
        if (pending[i] == b)
            return true;
        for (const auto &j : joints) {
            std::uint64_t next = 0;
            if (j.desc.body_a == pending[i])
                next = j.desc.body_b;
            else if (j.desc.body_b == pending[i])
                next = j.desc.body_a;
            if (next && std::find(pending.begin(), pending.end(), next) == pending.end())
                pending.push_back(next);
        }
    }
    return false;
}

} // namespace nksim::test_backend
