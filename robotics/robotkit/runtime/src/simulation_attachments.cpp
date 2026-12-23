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
using namespace sim_detail;

rk_result Simulation::bind_object_to_link(nksim_object object, uint32_t robot_index,
        uint32_t link_index) {
    Lock lock(session_);
    if (object == 0 || robot_index >= bindings_.size()) return RK_ERROR_INVALID_ARGUMENT;
    const auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (link_index >= binding->bodies_.size()) return RK_ERROR_INVALID_ARGUMENT;
    nksim_body body = 0;
    if (nksim_session_get_object_body(session_, object, &body) != NKSIM_OK || body == 0)
        return RK_ERROR_INVALID_HANDLE;
    for (auto &owner : object_carriers_) if (owner.object == object) {
        owner.body = body;
        owner.robot_index = robot_index;
        owner.link_index = link_index;
        return RK_OK;
    }
    try {
        object_carriers_.push_back({object, body, robot_index, link_index});
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }
    return RK_OK;
}

rk_result Simulation::unbind_object(nksim_object object) {
    Lock lock(session_);
    if (object == 0) return RK_ERROR_INVALID_ARGUMENT;
    const auto found = std::find_if(object_carriers_.begin(), object_carriers_.end(),
        [object](const ObjectCarrierOwner &owner) { return owner.object == object; });
    if (found != object_carriers_.end()) object_carriers_.erase(found);
    return RK_OK;
}

rk_result Simulation::create_object_screw_joint(const rk_simulation_object_screw_desc &request,
        nksim_joint &out_joint) {
    Lock lock(session_);
    out_joint = 0;
    const auto finite_positive = [](double value) { return std::isfinite(value) && value > 0.0; };
    if (request.struct_size < sizeof(request) || request.reserved[0] || request.reserved[1] ||
        request.member_body == 0 || request.screw_body == 0 || request.member_body == request.screw_body ||
        !std::isfinite(request.lead) || request.lead == 0.0 ||
        !std::isfinite(request.lower_limit) || !std::isfinite(request.upper_limit) ||
        !(request.lower_limit < request.upper_limit) ||
        (request.socket_ratio != 1.0 && request.socket_ratio != -1.0) ||
        !finite_positive(request.thread_stiffness) || !finite_positive(request.thread_damping_ratio) ||
        !std::isfinite(request.advance_armature) || request.advance_armature < 0.0 ||
        request.robot_index >= bindings_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    double axis_norm = 0.0;
    for (int i = 0; i < 3; ++i) {
        if (!std::isfinite(request.axis_point[i]) || !std::isfinite(request.axis[i]))
            return RK_ERROR_INVALID_ARGUMENT;
        axis_norm += request.axis[i] * request.axis[i];
    }
    if (std::abs(axis_norm - 1.0) > 1e-8) return RK_ERROR_INVALID_ARGUMENT;
    const auto world = stopped_world();
    if (world == 0) return RK_ERROR_INVALID_STATE;
    const auto binding = bindings_[request.robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    const auto &blueprint = runtimes_[request.robot_index]->blueprint();
    if (request.spindle_joint_index >= binding->joints_.size() ||
        request.spindle_joint_index >= blueprint.joint_count ||
        blueprint.joints[request.spindle_joint_index].type != RK_RUNTIME_JOINT_REVOLUTE)
        return RK_ERROR_INVALID_ARGUMENT;
    try {
        object_joints_.reserve(object_joints_.size() + 1);
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }

    nksim_body_state member_state{}, screw_state{};
    member_state.struct_size = screw_state.struct_size = sizeof(nksim_body_state);
    nksim_joint_state spindle_state{};
    spindle_state.struct_size = sizeof(spindle_state);
    const auto spindle = binding->joints_[request.spindle_joint_index];
    if (nksim_body_get_state(world, request.member_body, &member_state) != NKSIM_OK ||
        nksim_body_get_state(world, request.screw_body, &screw_state) != NKSIM_OK ||
        nksim_joint_get_state(world, spindle, &spindle_state) != NKSIM_OK)
        return RK_ERROR_BACKEND;
    // The joint frame is the screw's own at this measured boundary, so creating the helix moves nothing.
    const auto member = xform_from(member_state.position, member_state.rotation);
    const auto screw = xform_from(screw_state.position, screw_state.rotation);
    const auto member_inverse = xform_inverse(member), screw_inverse = xform_inverse(screw);
    const auto relative = xform_compose(member_inverse, screw);

    const auto began = nksim_world_begin_topology_update(world);
    if (began != NKSIM_OK) return from_sim(began);
    nksim_joint_desc joint_desc{};
    joint_desc.struct_size = sizeof(joint_desc);
    joint_desc.type = NKSIM_JOINT_HELICAL;
    joint_desc.body_a = request.member_body;
    joint_desc.body_b = request.screw_body;
    std::copy_n(relative.rot, 4, joint_desc.rotation_a);
    joint_desc.rotation_b[3] = 1.0;
    double anchor_a[3], anchor_b[3], axis_a[3], rotated[3];
    quat_rotate(member_inverse.rot, request.axis_point, rotated);
    for (int i = 0; i < 3; ++i) anchor_a[i] = rotated[i] + member_inverse.pos[i];
    quat_rotate(screw_inverse.rot, request.axis_point, rotated);
    for (int i = 0; i < 3; ++i) anchor_b[i] = rotated[i] + screw_inverse.pos[i];
    quat_rotate(member_inverse.rot, request.axis, axis_a);
    std::copy_n(anchor_a, 3, joint_desc.anchor_a);
    std::copy_n(anchor_b, 3, joint_desc.anchor_b);
    std::copy_n(axis_a, 3, joint_desc.axis_a);
    joint_desc.lower_limit = request.lower_limit;
    joint_desc.upper_limit = request.upper_limit;
    joint_desc.max_force = -1.0;  // Unpowered: only the socket turns it.
    joint_desc.lead = request.lead;
    joint_desc.lead_stiffness = request.thread_stiffness;
    joint_desc.lead_damping_ratio = request.thread_damping_ratio;
    joint_desc.lead_armature = request.advance_armature;
    nksim_joint helix = 0;
    auto result = nksim_joint_create(world, &joint_desc, &helix);
    if (result == NKSIM_OK) {
        // The socket: turn = ratio * spindle + offset, zero turn at the spindle's position now.
        nksim_joint_coupling_desc socket{};
        socket.struct_size = sizeof(socket);
        socket.leader = spindle;
        socket.follower = helix;
        socket.ratio = request.socket_ratio;
        socket.offset = -request.socket_ratio * spindle_state.position;
        result = nksim_joint_couple(world, &socket);
    }
    if (result != NKSIM_OK && helix != 0) nksim_joint_destroy(world, helix);
    const auto committed = nksim_world_end_topology_update(world);
    if (result != NKSIM_OK) return from_sim(result);
    if (committed != NKSIM_OK) return from_sim(committed);
    object_joints_.push_back({helix, request.screw_body, request.robot_index, 0, false});
    out_joint = helix;
    return RK_OK;
}

rk_result Simulation::create_object_fixed_follower(uint32_t robot_index,
        uint32_t parent_link_index, nksim_body follower_body, nksim_joint &out_joint) {
    Lock lock(session_);
    out_joint = 0;
    if (follower_body == 0 || robot_index >= bindings_.size())
        return RK_ERROR_INVALID_ARGUMENT;
    const auto world = stopped_world();
    if (world == 0) return RK_ERROR_INVALID_STATE;
    const auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    if (parent_link_index >= binding->bodies_.size()) return RK_ERROR_INVALID_ARGUMENT;
    try {
        object_joints_.reserve(object_joints_.size() + 1);
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }

    nksim_body_state parent_state{}, follower_state{};
    parent_state.struct_size = follower_state.struct_size = sizeof(nksim_body_state);
    if (nksim_body_get_state(world, binding->bodies_[parent_link_index], &parent_state) != NKSIM_OK ||
        nksim_body_get_state(world, follower_body, &follower_state) != NKSIM_OK)
        return RK_ERROR_BACKEND;

    // Capture the measured transform at the interlocked mount. Creating this
    // fixed joint therefore preserves the seated CAD body instead of snapping
    // it to a nominal connector or the link origin.
    const auto parent = xform_from(parent_state.position, parent_state.rotation);
    const auto follower = xform_from(follower_state.position, follower_state.rotation);
    const auto relative = xform_compose(xform_inverse(parent), follower);

    const auto began = nksim_world_begin_topology_update(world);
    if (began != NKSIM_OK) return from_sim(began);
    nksim_joint_desc description{};
    description.struct_size = sizeof(description);
    description.type = NKSIM_JOINT_FIXED;
    description.body_a = binding->bodies_[parent_link_index];
    description.body_b = follower_body;
    std::copy_n(relative.pos, 3, description.anchor_a);
    std::copy_n(relative.rot, 4, description.rotation_a);
    description.rotation_b[3] = 1.0;
    nksim_joint joint = 0;
    const auto created = nksim_joint_create(world, &description, &joint);
    if (created != NKSIM_OK && joint != 0) nksim_joint_destroy(world, joint);
    const auto committed = nksim_world_end_topology_update(world);
    if (created != NKSIM_OK) return from_sim(created);
    if (committed != NKSIM_OK) return from_sim(committed);
    object_joints_.push_back({joint, follower_body, robot_index, parent_link_index});
    out_joint = joint;
    return RK_OK;
}

rk_result Simulation::create_robot_fixed_follower(uint32_t parent_robot_index,
        uint32_t parent_link_index, uint32_t child_robot_index,
        uint32_t child_root_link_index, nksim_joint &out_joint) {
    out_joint = 0;
    nksim_body parent_body = 0;
    {
        Lock lock(session_);
        if (parent_robot_index >= bindings_.size()) return RK_ERROR_INVALID_ARGUMENT;
        const auto parent = bindings_[parent_robot_index].lock();
        if (!parent) return RK_ERROR_INVALID_HANDLE;
        if (parent_link_index >= parent->bodies_.size()) return RK_ERROR_INVALID_ARGUMENT;
        parent_body = parent->bodies_[parent_link_index];
    }
    return create_robot_body_fixed_follower(parent_body, child_robot_index,
        child_root_link_index, out_joint);
}

rk_result Simulation::create_robot_body_fixed_follower(nksim_body parent_body,
        uint32_t child_robot_index, uint32_t child_root_link_index, nksim_joint &out_joint) {
    Lock lock(session_);
    out_joint = 0;
    if (parent_body == 0 || child_robot_index >= bindings_.size() ||
        child_robot_index >= robot_floating_.size() || !robot_floating_[child_robot_index])
        return RK_ERROR_INVALID_ARGUMENT;
    const auto world = stopped_world();
    if (world == 0) return RK_ERROR_INVALID_STATE;
    const auto child = bindings_[child_robot_index].lock();
    if (!child) return RK_ERROR_INVALID_HANDLE;
    if (child_root_link_index >= child->bodies_.size() ||
        child->bodies_[child_root_link_index] != robot_base_bodies_[child_robot_index])
        return RK_ERROR_INVALID_ARGUMENT;
    for (const auto &owner : robot_joints_)
        if (owner.child_robot_index == child_robot_index)
            return RK_ERROR_INVALID_STATE;

    // Environment bodies can hold a tool at a dock. Robot-body parents also
    // keep their mount graph acyclic, including a robot already mounted to a dock.
    const auto no_parent_robot = std::numeric_limits<uint32_t>::max();
    uint32_t parent_robot_index = no_parent_robot;
    for (uint32_t robot = 0; robot < bindings_.size(); ++robot) {
        const auto binding = bindings_[robot].lock();
        if (!binding) continue;
        for (uint32_t link = 0; link < binding->bodies_.size(); ++link)
            if (binding->bodies_[link] == parent_body) {
                parent_robot_index = robot;
                break;
            }
        if (parent_robot_index != no_parent_robot) break;
    }
    if (parent_robot_index == child_robot_index) return RK_ERROR_INVALID_ARGUMENT;
    if (parent_robot_index != no_parent_robot) {
        auto ancestor = parent_robot_index;
        while (ancestor != no_parent_robot) {
            if (ancestor == child_robot_index) return RK_ERROR_INVALID_ARGUMENT;
            const auto mounted = std::find_if(robot_joints_.begin(), robot_joints_.end(),
                [ancestor](const RobotJointOwner &owner) {
                    return owner.child_robot_index == ancestor;
                });
            if (mounted == robot_joints_.end()) break;
            ancestor = mounted->parent_robot_index;
        }
    }
    try {
        robot_joints_.reserve(robot_joints_.size() + 1);
    } catch (const std::bad_alloc &) {
        return RK_ERROR_OUT_OF_MEMORY;
    }

    const auto child_body = child->bodies_[child_root_link_index];
    nksim_body_state parent_state{}, child_state{};
    parent_state.struct_size = child_state.struct_size = sizeof(nksim_body_state);
    if (nksim_body_get_state(world, parent_body, &parent_state) != NKSIM_OK ||
        nksim_body_get_state(world, child_body, &child_state) != NKSIM_OK)
        return RK_ERROR_BACKEND;

    // Capture the measured connector pose so docking never moves either
    // articulated runtime when its fixed mount is created.
    const auto parent_pose = xform_from(parent_state.position, parent_state.rotation);
    const auto child_pose = xform_from(child_state.position, child_state.rotation);
    const auto relative = xform_compose(xform_inverse(parent_pose), child_pose);
    const auto began = nksim_world_begin_topology_update(world);
    if (began != NKSIM_OK) return from_sim(began);
    nksim_joint_desc description{};
    description.struct_size = sizeof(description);
    description.type = NKSIM_JOINT_FIXED;
    description.body_a = parent_body;
    description.body_b = child_body;
    std::copy_n(relative.pos, 3, description.anchor_a);
    std::copy_n(relative.rot, 4, description.rotation_a);
    description.rotation_b[3] = 1.0;
    nksim_joint joint = 0;
    const auto created = nksim_joint_create(world, &description, &joint);
    if (created != NKSIM_OK && joint != 0) nksim_joint_destroy(world, joint);
    const auto committed = nksim_world_end_topology_update(world);
    if (created != NKSIM_OK) return from_sim(created);
    if (committed != NKSIM_OK) return from_sim(committed);
    robot_joints_.push_back({joint, parent_body, parent_robot_index, child_robot_index,
        child_root_link_index});
    out_joint = joint;
    return RK_OK;
}

rk_result Simulation::destroy_robot_joint(nksim_joint joint) {
    Lock lock(session_);
    const auto found = std::find_if(robot_joints_.begin(), robot_joints_.end(),
        [joint](const RobotJointOwner &owner) { return owner.joint == joint; });
    if (found == robot_joints_.end()) return RK_ERROR_INVALID_HANDLE;
    const auto world = stopped_world();
    if (world == 0) return RK_ERROR_INVALID_STATE;
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    if (nksim_joint_get_state(world, joint, &state) != NKSIM_OK) return RK_ERROR_INVALID_HANDLE;
    if (nksim_world_begin_topology_update(world) != NKSIM_OK) return RK_ERROR_INVALID_STATE;
    nksim_joint_destroy(world, joint);
    if (nksim_world_end_topology_update(world) != NKSIM_OK) return RK_ERROR_BACKEND;
    robot_joints_.erase(found);
    return RK_OK;
}

rk_result Simulation::observe_robot_mount(uint32_t child_robot_index,
        rk_simulation_robot_mount_observation &observation) const {
    Lock lock(session_);
    if (observation.struct_size < sizeof(observation) || child_robot_index >= bindings_.size() ||
        child_robot_index >= robot_floating_.size() || !robot_floating_[child_robot_index])
        return RK_ERROR_INVALID_ARGUMENT;
    const auto child = bindings_[child_robot_index].lock();
    if (!child) return RK_ERROR_INVALID_HANDLE;
    const auto owner = std::find_if(robot_joints_.begin(), robot_joints_.end(),
        [child_robot_index](const RobotJointOwner &entry) { return entry.child_robot_index == child_robot_index; });
    nksim_snapshot snapshot = nksim_session_latest_snapshot(session_), owned = 0;
    if (snapshot == 0) {
        const auto world = stopped_world();
        if (world == 0 || nksim_world_snapshot(world, &owned) != NKSIM_OK)
            return RK_ERROR_INVALID_STATE;
        snapshot = owned;
    }
    observation = {};
    observation.struct_size = sizeof(observation);
    observation.parent_robot_index = std::numeric_limits<uint32_t>::max();
    observation.parent_pose.struct_size = observation.root_pose.struct_size = sizeof(rk_simulation_pose);
    observation.parent_pose.rotation[3] = observation.root_pose.rotation[3] = 1.0;
    const auto result = [&]() -> rk_result {
        nksim_clock clock{};
        clock.struct_size = sizeof(clock);
        if (nksim_snapshot_get_clock(snapshot, &clock) != NKSIM_OK) return RK_ERROR_BACKEND;
        observation.simulation_time = clock.time;
        observation.step_index = clock.step_index;
        bool present = false;
        if (owner != robot_joints_.end()) {
            uint64_t count = 0;
            if (nksim_snapshot_get_joint_count(snapshot, &count) != NKSIM_OK) return RK_ERROR_BACKEND;
            for (uint64_t index = 0; index < count; ++index) {
                nksim_joint_state state{};
                state.struct_size = sizeof(state);
                if (nksim_snapshot_get_joint(snapshot, index, &state) != NKSIM_OK) return RK_ERROR_BACKEND;
                if (state.joint == owner->joint) { present = true; break; }
            }
        }
        uint64_t count = 0;
        if (nksim_snapshot_get_body_count(snapshot, &count) != NKSIM_OK) return RK_ERROR_BACKEND;
        bool have_root = false, have_parent = !present;
        for (uint64_t index = 0; index < count; ++index) {
            nksim_body_state state{};
            state.struct_size = sizeof(state);
            if (nksim_snapshot_get_body(snapshot, index, &state) != NKSIM_OK) return RK_ERROR_BACKEND;
            auto copy_pose = [&](rk_simulation_pose &pose) {
                std::copy_n(state.position, 3, pose.position);
                std::copy_n(state.rotation, 4, pose.rotation);
            };
            if (state.body == robot_base_bodies_[child_robot_index]) {
                copy_pose(observation.root_pose); have_root = true;
            }
            if (present && state.body == owner->parent_body) {
                copy_pose(observation.parent_pose); have_parent = true;
            }
            if (have_root && have_parent) break;
        }
        if (!have_root || !have_parent) return RK_ERROR_BACKEND;
        if (present) {
            observation.mounted = 1;
            observation.parent_robot_index = owner->parent_robot_index;
            observation.child_root_link_index = owner->child_root_link_index;
            observation.joint = owner->joint;
            observation.parent_body = owner->parent_body;
        }
        return RK_OK;
    }();
    if (owned) nksim_snapshot_destroy(owned);
    return result;
}

rk_result Simulation::destroy_object_joint(nksim_joint joint) {
    Lock lock(session_);
    const auto found = std::find_if(object_joints_.begin(), object_joints_.end(),
        [joint](const ObjectJointOwner &owner) { return owner.joint == joint; });
    if (found == object_joints_.end()) return RK_ERROR_INVALID_HANDLE;
    const auto world = stopped_world();
    if (world == 0) return RK_ERROR_INVALID_STATE;
    nksim_joint_state state{};
    state.struct_size = sizeof(state);
    if (nksim_joint_get_state(world, joint, &state) != NKSIM_OK) return RK_ERROR_INVALID_HANDLE;
    if (nksim_world_begin_topology_update(world) != NKSIM_OK) return RK_ERROR_INVALID_STATE;
    nksim_joint_destroy(world, joint);
    if (nksim_world_end_topology_update(world) != NKSIM_OK) return RK_ERROR_BACKEND;
    object_joints_.erase(found);
    return RK_OK;
}

rk_result Simulation::get_robot_contacts(rk_robot_runtime runtime,
                                         std::vector<rk_robot_contact> &out,
                                         uint64_t *step_index) const {
    Lock lock(session_);
    out.clear();
    const auto handle = std::find(handles_.begin(), handles_.end(), runtime);
    if (handle == handles_.end()) return RK_ERROR_INVALID_HANDLE;
    const auto robot_index = static_cast<std::size_t>(handle - handles_.begin());
    if (robot_index >= bindings_.size()) return RK_ERROR_INVALID_STATE;
    const auto binding = bindings_[robot_index].lock();
    if (!binding) return RK_ERROR_INVALID_HANDLE;
    // The latest tick's contacts while hosted; a stopped session's world holds them otherwise.
    nksim_snapshot snapshot = nksim_session_latest_snapshot(session_), owned = 0;
    if (snapshot == 0) {
        const auto world = stopped_world();
        if (world == 0 || nksim_world_snapshot(world, &owned) != NKSIM_OK)
            return RK_ERROR_INVALID_STATE;
        snapshot = owned;
    }
    if (step_index) {
        nksim_clock clock{};
        clock.struct_size = sizeof(clock);
        if (nksim_snapshot_get_clock(snapshot, &clock) != NKSIM_OK) {
            if (owned) nksim_snapshot_destroy(owned);
            return RK_ERROR_BACKEND;
        }
        *step_index = clock.step_index;
    }
    rk_result result_code = RK_OK;
    uint64_t count = 0;
    if (nksim_snapshot_get_contact_count(snapshot, &count) != NKSIM_OK)
        result_code = RK_ERROR_BACKEND;
    auto append_contact = [&](const nksim_contact &source, nksim_body body,
                              uint32_t link_index, int32_t tool_piece_index, nksim_body carried_body = 0) {
        if (source.body_a != body && source.body_b != body) return;
        const bool body_is_a = source.body_a == body;
        const auto other_body = body_is_a ? source.body_b : source.body_a;
        rk_robot_contact result{};
        result.struct_size = sizeof(result);
        result.other_robot = UINT32_MAX;
        result.other_link = UINT32_MAX;
        result.link_index = link_index;
        result.tool_piece_index = tool_piece_index;
        result.other_piece_index = body_is_a ? source.part_b : source.part_a;
        nksim_object other_object = 0;
        if (nksim_session_find_object(session_, other_body, &other_object) == NKSIM_OK) {
            result.other_object = other_object;
            result.other_kind = RK_CONTACT_OTHER_OBJECT;
        } else {
            result.other_kind = RK_CONTACT_OTHER_WORLD;
            for (uint32_t other_robot = 0; other_robot < bindings_.size(); ++other_robot) {
                const auto other_binding = bindings_[other_robot].lock();
                if (!other_binding) continue;
                const auto &other_bodies = other_binding->bodies_;
                const auto found = std::find(other_bodies.begin(), other_bodies.end(), other_body);
                if (found == other_bodies.end()) continue;
                result.other_kind = RK_CONTACT_OTHER_ROBOT_LINK;
                result.other_robot = other_robot;
                result.other_link = static_cast<uint32_t>(found - other_bodies.begin());
                break;
            }
        }
        result.distance = source.distance;
        std::copy_n(source.position, 3, result.position);
        std::copy_n(source.normal, 3, result.normal);
        if (source.wrench_valid) {
            result.wrench_valid = 1;
            std::copy_n(source.force_on_body_a, 3, result.force_on_link);
            std::copy_n(source.torque_on_body_a, 3, result.torque_on_link);
        }
        if (!body_is_a) {
            for (double &axis : result.normal) axis = -axis;
            for (double &axis : result.force_on_link) axis = -axis;
            for (double &axis : result.torque_on_link) axis = -axis;
        }
        result.active = source.active;
        // A held payload's contact loads the link through it; name the payload so callers can tell it apart.
        if (carried_body != 0 && nksim_session_find_object(session_, carried_body, &result.carried_object) != NKSIM_OK)
            result.carried_object = 0;
        out.push_back(result);
    };
    // Resolve the current carrier graph, not just the directly bound payloads. A gripped plate can
    // carry a fastened housing and screws, and their external contacts load the same robot link.
    std::unordered_map<nksim_body, int32_t> owner_links;
    auto owning_link = [&](nksim_body body) -> int32_t {
        std::vector<nksim_body> path;
        int32_t result = -1;
        while (body != 0) {
            const auto cached = owner_links.find(body);
            if (cached != owner_links.end()) { result = cached->second; break; }
            if (std::find(path.begin(), path.end(), body) != path.end()) break;
            path.push_back(body);
            const auto link = std::find(binding->bodies_.begin(), binding->bodies_.end(), body);
            if (link != binding->bodies_.end()) {
                result = static_cast<int32_t>(link - binding->bodies_.begin()); break;
            }
            for (const auto &owner : object_joints_)
                if (owner.tool_load && owner.robot_index == robot_index && owner.follower == body) {
                    result = static_cast<int32_t>(owner.parent_link_index); break;
                }
            if (result >= 0) break;
            // A press or fixture may take ownership through the shared session. A
            // previous robot binding is only a hint: it must not hide direct contacts
            // or keep attributing fixture-owned payload loads to this robot link.
            for (const auto &owner : object_carriers_) {
                if (owner.robot_index != robot_index || owner.body != body ||
                    owner.link_index >= binding->bodies_.size()) continue;
                nksim_body carrier = 0;
                if (nksim_session_get_object_carrier(session_, owner.object, &carrier) == NKSIM_OK &&
                    carrier == binding->bodies_[owner.link_index]) {
                    result = static_cast<int32_t>(owner.link_index); break;
                }
            }
            if (result >= 0) break;
            nksim_object object = 0;
            nksim_body parent = 0;
            if (nksim_session_find_object(session_, body, &object) != NKSIM_OK ||
                nksim_session_get_object_carrier(session_, object, &parent) != NKSIM_OK) break;
            body = parent;
        }
        for (const auto part : path) owner_links.emplace(part, result);
        return result;
    };
    auto internal_to_tool = [&](nksim_body body, uint32_t link_index) {
        return owning_link(body) == static_cast<int32_t>(link_index);
    };
    for (uint64_t i = 0; result_code == RK_OK && i < count; ++i) {
        nksim_contact source{};
        source.struct_size = sizeof(source);
        if (nksim_snapshot_get_contact(snapshot, i, &source) != NKSIM_OK) {
            result_code = RK_ERROR_BACKEND;
            break;
        }
        for (uint32_t link = 0; link < binding->bodies_.size(); ++link) {
            const auto body = binding->bodies_[link];
            if (source.body_a == body && !internal_to_tool(source.body_b, link)) {
                const auto part = source.part_a;
                const auto tool_piece = link == binding->tool_link_ && part >= binding->tool_part_start_ &&
                    part < binding->tool_part_start_ + binding->tool_part_count_
                    ? static_cast<int32_t>(part - binding->tool_part_start_) : -1;
                append_contact(source, body, link, tool_piece);
            } else if (source.body_b == body && !internal_to_tool(source.body_a, link)) {
                const auto part = source.part_b;
                const auto tool_piece = link == binding->tool_link_ && part >= binding->tool_part_start_ &&
                    part < binding->tool_part_start_ + binding->tool_part_count_
                    ? static_cast<int32_t>(part - binding->tool_part_start_) : -1;
                append_contact(source, body, link, tool_piece);
            }
        }
        for (const auto body : {source.body_a, source.body_b}) {
            // Direct robot-link contacts were already appended above. For retained objects and
            // removable tool subtrees, report the exact contacting leaf as the carried object.
            if (std::find(binding->bodies_.begin(), binding->bodies_.end(), body) != binding->bodies_.end())
                continue;
            const auto link = owning_link(body);
            if (link < 0) continue;
            const auto other_body = source.body_a == body ? source.body_b : source.body_a;
            if (!internal_to_tool(other_body, static_cast<uint32_t>(link)))
                append_contact(source, body, static_cast<uint32_t>(link), -1, body);
        }
    }
    if (owned != 0) nksim_snapshot_destroy(owned);
    return result_code;
}

rk_result Simulation::read_body_pose(nksim_body body,rk_simulation_pose &out_pose) const {
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    const auto result = read_body_state(body, state);
    if (result != RK_OK) return result;
    std::copy_n(state.position,3,out_pose.position);
    std::copy_n(state.rotation,4,out_pose.rotation);
    return RK_OK;
}

rk_result Simulation::read_body_state(nksim_body body, nksim_body_state &state) const {
    state.struct_size = sizeof(state);
    return nksim_session_get_body_state(session_, body, &state) == NKSIM_OK ? RK_OK : RK_ERROR_BACKEND;
}

rk_result Simulation::capture_presentation(rk_simulation_presentation_info &out_info,
        std::vector<rk_simulation_presentation_pose> &out_poses) const {
    if (out_info.struct_size < sizeof(out_info)) return RK_ERROR_INVALID_ARGUMENT;
    Lock lock(session_);
    nksim_frame frame = 0;
    if (nksim_session_capture(session_, &frame) != NKSIM_OK) return RK_ERROR_BACKEND;
    const auto result = present_frame(frame, out_info, out_poses);
    nksim_frame_destroy(frame);
    return result;
}

rk_result Simulation::present_frame(nksim_frame frame, rk_simulation_presentation_info &out_info,
        std::vector<rk_simulation_presentation_pose> &out_poses) const {
    if (out_info.struct_size < sizeof(out_info)) return RK_ERROR_INVALID_ARGUMENT;
    Lock lock(session_);
    nksim_clock clock{};
    clock.struct_size = sizeof(clock);
    if (nksim_frame_get_clock(frame, &clock) != NKSIM_OK) return RK_ERROR_INVALID_HANDLE;
    auto add = [&](uint32_t kind, uint32_t robot_index, uint32_t link_index,
                   const double position[3], const double rotation[4]) {
        rk_simulation_presentation_pose item{};
        item.struct_size = sizeof(item);
        item.kind = kind;
        item.robot_index = robot_index;
        item.link_index = link_index;
        std::copy_n(position, 3, item.position);
        std::copy_n(rotation, 4, item.rotation);
        out_poses.push_back(item);
    };
    auto body = [&](nksim_body handle, nksim_body_state &state) {
        state = {};
        state.struct_size = sizeof(state);
        return nksim_frame_get_body_state(frame, handle, &state) == NKSIM_OK;
    };
    out_poses.clear();
    for (uint32_t robot_index = 0; robot_index < robot_base_bodies_.size(); ++robot_index) {
        nksim_body_state state{};
        if (!body(robot_base_bodies_[robot_index], state)) return RK_ERROR_BACKEND;
        add(RK_SIMULATION_PRESENTATION_ROBOT_BASE, robot_index, 0, state.position,
            state.rotation);
        const auto binding = bindings_[robot_index].lock();
        if (!binding) return RK_ERROR_INVALID_HANDLE;
        for (uint32_t link_index = 0; link_index < binding->bodies_.size(); ++link_index) {
            if (!body(binding->bodies_[link_index], state)) return RK_ERROR_BACKEND;
            add(RK_SIMULATION_PRESENTATION_ROBOT_LINK, robot_index, link_index,
                state.position, state.rotation);
        }
    }
    if (out_poses.size() > std::numeric_limits<uint32_t>::max()) return RK_ERROR_OUT_OF_MEMORY;
    out_info.step_index = clock.step_index;
    out_info.simulation_time = clock.time;
    out_info.pose_count = static_cast<uint32_t>(out_poses.size());
    return RK_OK;
}


} // namespace robotkit
