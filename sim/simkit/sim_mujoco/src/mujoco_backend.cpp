#include "mujoco_backend.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nksim_mujoco {

MujocoBackend::~MujocoBackend() {
    if (data)
        mj_deleteData(data);
    if (model)
        mj_deleteModel(model);
    if (spec)
        mj_deleteSpec(spec);
}

nksim_result MujocoBackend::initialize(const nksim_world_desc &desc) {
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

nksim_result MujocoBackend::begin_topology_update() {
    if (topology_update)
        return NKSIM_ERROR_INVALID_STATE;
    capture_advances();
    try {
        saved_bodies = bodies;
        saved_body_order = body_order;
        saved_joints = joints;
        saved_joint_order = joint_order;
        saved_couplings = couplings;
        saved_coupling_laws = coupling_laws;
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

nksim_result MujocoBackend::end_topology_update() {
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
        coupling_laws.swap(saved_coupling_laws);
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

nksim_result MujocoBackend::body_create(const nksim::BackendBodyDesc &desc,
                                        std::uint64_t *out_body) {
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

nksim_result MujocoBackend::body_destroy(std::uint64_t id) {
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

nksim_result MujocoBackend::body_set_state(std::uint64_t id,
                                           const nksim::BackendBodyState &state) {
    return set_body_state_impl(id, state, false);
}

nksim_result MujocoBackend::body_reset_state(std::uint64_t id,
                                             const nksim::BackendBodyState &state) {
    return set_body_state_impl(id, state, true);
}

nksim_result MujocoBackend::set_body_state_impl(std::uint64_t id,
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
        const auto q = normalize(state.rotation);
        const std::array<mjtNum, 4> rotation{q[3], q[0], q[1], q[2]};
        auto *place = model->body_pos + 3*body_id, *turn = model->body_quat + 4*body_id;
        // A world that writes every fixed body each tick mostly writes the pose it has.
        if (!std::equal(state.position.begin(), state.position.end(), place) ||
            !std::equal(rotation.begin(), rotation.end(), turn)) contact_reach.forget_model();
        std::copy(state.position.begin(), state.position.end(), place);
        std::copy(rotation.begin(), rotation.end(), turn);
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

nksim_result MujocoBackend::body_reconfigure(std::uint64_t id, const nksim::BackendBodyDesc &desc) {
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

nksim_result MujocoBackend::body_set_mass(std::uint64_t id, double mass) {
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

nksim_result MujocoBackend::body_exclude_pair(std::uint64_t first, std::uint64_t second) {
    if (bodies.find(first) == bodies.end() || bodies.find(second) == bodies.end())
        return NKSIM_ERROR_INVALID_HANDLE;
    if (first == second) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto pair = std::make_pair(std::min(first, second), std::max(first, second));
    manual_excludes.insert(pair);
    if (topology_update) return NKSIM_OK;
    // One more exclude leaves the others as they are.
    const auto previous = real_excludes;
    real_excludes.insert(pair);
    return apply_excludes(previous);
}

nksim_result MujocoBackend::body_set_motion_type(std::uint64_t id, std::uint32_t motion_type,
                                                 double) {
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

nksim_result MujocoBackend::body_set_carrier(std::uint64_t id, const nksim::BackendBodyCarrier &relation) {
    auto child = bodies.find(id), parent = bodies.find(relation.carrier);
    if (child == bodies.end() || parent == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (!free_kinematic_root(id) || id == relation.carrier) return NKSIM_ERROR_INVALID_STATE;
    if (model_body_id(id) < 0 || model_body_id(relation.carrier) < 0) return NKSIM_ERROR_INVALID_STATE;
    refresh_derived();
    child->second.carrier.bind(relation, actual_body_state(id), actual_body_state(relation.carrier));
    mark_geoms(id);
    return NKSIM_OK;
}

// Coarse body masks implement the same non-dynamic-pair rejection as
// contact_filter before MuJoCo descends into each pair's geometry BVHs.
// Original caller masks stay on the geoms and are checked by that filter.
void MujocoBackend::update_body_collision_masks() {
    contact_reach.forget_model();
    derived_from.clear();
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

void MujocoBackend::mark_geoms(std::uint64_t body_id) {
    const auto found = bodies.find(body_id);
    if (found == bodies.end() || !model) return;
    const auto &record = found->second;
    const int mj_body = model_body_id(body_id);
    if (mj_body < 0) return;
    const int adr = model->body_geomadr[mj_body];
    const int num = model->body_geomnum[mj_body];
    const double dynamic_flag = can_be_dynamic(record) ? 1.0 : 0.0;
    // The model body that holds this one, plus one; zero while nothing does.
    contact_reach.forget_model();
    derived_from.clear();
    const double carrier = record.carrier.target.carrier == 0 ? 0.0 : model_body_id(record.carrier.target.carrier) + 1.0;
    for (int offset = 0; offset < num; ++offset) {
        const int geom_id = adr + offset;
        model->geom_user[kGeomUser * geom_id] = kGeomMarker;
        model->geom_user[kGeomUser * geom_id + 1] = dynamic_flag;
        model->geom_user[kGeomUser * geom_id + 2] = carrier;
    }
}

nksim_result MujocoBackend::apply_forces(const nksim::BackendBodyForce *forces,
                                         std::uint32_t count) {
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

nksim_result MujocoBackend::joint_create(const nksim::BackendJointDesc &desc,
                                         std::uint64_t *out_joint) {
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

nksim_result MujocoBackend::joint_destroy(std::uint64_t id) {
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

nksim_result MujocoBackend::joint_configure_brake(std::uint64_t id, nksim::BrakeParameters parameters) {
    const auto found = joints.find(id);
    if (found == joints.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (found->second.desc.type == NKSIM_JOINT_FIXED || found->second.brake)
        return NKSIM_ERROR_INVALID_STATE;
    const auto state = nksim::BrakeState::create(parameters);
    if (!state) return NKSIM_ERROR_INVALID_ARGUMENT;
    found->second.brake = state;
    if (topology_update) return NKSIM_OK;
    const auto result = rebuild();
    if (result != NKSIM_OK) {
        found->second.brake.reset();
        rebuild();
    }
    return result;
}

nksim_result MujocoBackend::joint_set_brake_release(std::uint64_t id, bool energized) {
    const auto found = joints.find(id);
    if (found == joints.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (!found->second.brake) return NKSIM_ERROR_INVALID_STATE;
    found->second.brake->set_release_coil(energized);
    return NKSIM_OK;
}

nksim_result MujocoBackend::joint_couple(const nksim::BackendJointCoupling &coupling) {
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

nksim_result MujocoBackend::set_coupling_law(std::uint64_t leader, std::uint64_t follower,
                                             std::vector<nksim::BackendComplianceSpring> springs) {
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

nksim_result MujocoBackend::closure_create(const nksim::BackendClosure &closure) {
    if (bodies.find(closure.body_a) == bodies.end() ||
        bodies.find(closure.body_b) == bodies.end())
        return NKSIM_ERROR_INVALID_HANDLE;
    if (closure.type < NKSIM_JOINT_FIXED || closure.type > NKSIM_JOINT_PLANAR)
        return NKSIM_ERROR_UNSUPPORTED;
    closures.push_back(closure);
    return topology_update ? NKSIM_OK : rebuild();
}

nksim_result MujocoBackend::contact_pair_create(const nksim::BackendContactPair &pair) {
    const auto a = bodies.find(pair.body_a), b = bodies.find(pair.body_b);
    if (a == bodies.end() || b == bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (pair.part_a >= a->second.desc.shape_parts.size() ||
        pair.part_b >= b->second.desc.shape_parts.size())
        return NKSIM_ERROR_INVALID_ARGUMENT;
    contact_pairs.push_back(pair);
    return topology_update ? NKSIM_OK : rebuild();
}

nksim_result MujocoBackend::exclusions_set(const std::vector<std::uint64_t> &set,
                                           const std::vector<std::pair<std::uint64_t, std::uint64_t>> &pairs) {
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
    return topology_update ? NKSIM_OK : update_excludes();
}

nksim_result MujocoBackend::read_body_states(nksim::BackendBodyState *states,
                                             std::uint32_t count) {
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

nksim_result MujocoBackend::joint_set_state(std::uint64_t id, double position, double velocity) {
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

nksim_result MujocoBackend::read_joint_states(nksim::BackendJointState *states,
                                              std::uint32_t count) {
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

nksim_result MujocoBackend::read_contacts(std::vector<nksim::BackendContact> &out) {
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

void MujocoBackend::clear_topology_backup() noexcept {
    saved_bodies.clear();
    saved_body_order.clear();
    saved_joints.clear();
    saved_joint_order.clear();
    saved_couplings.clear();
    saved_coupling_laws.clear();
    saved_closures.clear();
    saved_contact_pairs.clear();
    saved_manual_excludes.clear();
}

void MujocoBackend::refresh_derived() {
    if (!derived_stale || !model || !data) return;
    forward_with_contact_bias();
    derived_stale = false;
}

void MujocoBackend::set_free_body_state(int body_id, const nksim::BackendBodyState &state) {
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
        *desc, std::make_unique<nksim_mujoco::MujocoBackend>(), out_world);
}

} // extern "C"
