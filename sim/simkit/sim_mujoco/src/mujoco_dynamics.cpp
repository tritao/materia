#include "mujoco_backend.hpp"
#include "planar_contact_manifold.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

// The stages mj_step2 runs under the discrete integrator that MuJoCo does not declare publicly. Contact references are
// made between them, and correcting those needs the stages one at a time.
extern "C" {
void mjd_effBuild(const mjModel *m, mjData *d, int active, int flg_factor);
void mjd_effActuation(const mjModel *m, mjData *d);
void mjd_effSolve(const mjModel *m, mjData *d, mjtNum *x, const mjtNum *b);
void mjd_effPrec(const mjModel *m, mjData *d, mjtNum *x, const mjtNum *b);
void mj_regularizeConstraint(const mjModel *m, mjData *d, int flg_AR);
void mj_discrete(const mjModel *m, mjData *d);
}

namespace nksim_mujoco {

nksim_result MujocoBackend::set_joint_targets(const nksim::BackendJointTarget *targets,
                                              std::uint32_t count) {
    if (count != 0 && !targets)
        return NKSIM_ERROR_INVALID_ARGUMENT;

    for (std::uint32_t index = 0; index < count; ++index) {
        const auto found = joints.find(targets[index].backend_joint);
        if (found == joints.end())
            return NKSIM_ERROR_INVALID_HANDLE;
        if (targets[index].mode < NKSIM_JOINT_TARGET_POSITION ||
            targets[index].mode > NKSIM_JOINT_TARGET_FLOW ||
            !std::isfinite(targets[index].target) ||
            !std::isfinite(targets[index].max_force))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        if (found->second.desc.type == NKSIM_JOINT_FIXED)
            return NKSIM_ERROR_UNSUPPORTED;
    }

    bool hold_changed = false;
    for (std::uint32_t index = 0; index < count; ++index) {
        auto &record = joints.at(targets[index].backend_joint);
        hold_changed |= record.target_mode != targets[index].mode || record.target_stiffness != targets[index].stiffness ||
            record.target_damping != targets[index].damping || record.target_max_force != targets[index].max_force;
        if (record.target_mode != targets[index].mode ||
            record.target_max_force != targets[index].max_force ||
            (record.gravity_compensation > 0.0) != (targets[index].gravity_compensation > 0.0) ||
            (record.reference_duration > 0.0) != (targets[index].reference_duration > 0.0))
            drive_coordinates_dirty = true;
        record.target_mode = targets[index].mode;
        record.target = targets[index].target;
        record.target_max_force = targets[index].max_force;
        record.target_velocity = targets[index].velocity;
        record.target_stiffness = targets[index].stiffness;
        record.target_damping = targets[index].damping;
        record.target_feedforward = targets[index].feedforward;
        record.gravity_compensation = targets[index].gravity_compensation;
        record.end_position = targets[index].end_position;
        record.end_velocity = targets[index].end_velocity;
        record.reference_duration = targets[index].reference_duration;
        record.reference_epoch = data ? data->time : 0.0;
    }
    if (hold_changed) rebuild_hold_interval();
    return NKSIM_OK;
}

nksim::BackendBodyState MujocoBackend::actual_body_state(std::uint64_t id) const {
    nksim::BackendBodyState state;
    state.backend_body = id;
    const auto native = model_body_id(id);
    std::copy_n(data->xpos + 3 * native, 3, state.position.begin());
    state.rotation = {data->xquat[4*native+1], data->xquat[4*native+2],
        data->xquat[4*native+3], data->xquat[4*native]};
    mjtNum velocity[6];
    mj_objectVelocity(model, data, mjOBJ_XBODY, native, velocity, 0);
    std::copy_n(velocity, 3, state.angular_velocity.begin());
    std::copy_n(velocity + 3, 3, state.linear_velocity.begin());
    // A pinned robot base has no DOFs: include its externally prescribed
    // twist, which MuJoCo omits from the articulated body's velocity.
    const auto owner = body_ids.find(model->body_rootid[native]);
    if (owner != body_ids.end()) {
        const auto &root = bodies.at(owner->second);
        if (root.desc.motion_type == NKSIM_MOTION_KINEMATIC && !free_kinematic_root(owner->second)) {
            const Vec3 offset{state.position[0]-root.state.position[0], state.position[1]-root.state.position[1],
                state.position[2]-root.state.position[2]};
            const auto transport = cross(root.state.angular_velocity, offset);
            for (int axis = 0; axis < 3; ++axis) {
                state.linear_velocity[axis] += root.state.linear_velocity[axis] + transport[axis];
                state.angular_velocity[axis] += root.state.angular_velocity[axis];
            }
        }
    }
    return state;
}

nksim_result MujocoBackend::place_carriers(double phase, double dt) {
    if (std::none_of(body_order.begin(), body_order.end(), [&](auto id) { return bodies.at(id).carrier.target.carrier != 0; }))
        return NKSIM_OK;
    mj_kinematics(model, data);
    mj_comPos(model, data);
    mj_comVel(model, data);
    std::map<std::uint64_t, nksim::BackendBodyState> placed;
    std::set<std::uint64_t> visiting;
    nksim_result status = NKSIM_OK;
    std::function<nksim::BackendBodyState(std::uint64_t)> resolve;
    resolve = [&](std::uint64_t id) -> nksim::BackendBodyState {
        const auto found = placed.find(id);
        if (found != placed.end()) return found->second;
        if (bodies.find(id) == bodies.end() || model_body_id(id) < 0 || !visiting.insert(id).second) {
            status = NKSIM_ERROR_INVALID_STATE; return {};
        }
        const auto &body = bodies.at(id);
        auto value = actual_body_state(id);
        if (body.carrier.target.carrier != 0)
            value = body.carrier.at(resolve(body.carrier.target.carrier), phase, dt);
        else {
            const auto root = body_ids.find(model->body_rootid[model_body_id(id)]);
            if (root != body_ids.end() && bodies.at(root->second).carrier.target.carrier != 0) {
                const auto original = actual_body_state(root->second);
                const auto local = nksim::KinematicCarrier::relative(original, value);
                Vec3 linear{}, angular{};
                nksim::KinematicCarrier::relative_twist(original, value, linear, angular);
                value = nksim::KinematicCarrier::compose(resolve(root->second), local, linear, angular);
            }
        }
        value.backend_body = id;
        visiting.erase(id);
        placed.emplace(id, value);
        return value;
    };
    for (const auto id : body_order) if (bodies.at(id).carrier.target.carrier != 0) resolve(id);
    if (status != NKSIM_OK) return status;
    for (const auto id : body_order) if (bodies.at(id).carrier.target.carrier != 0)
        set_free_body_state(model_body_id(id), placed.at(id));
    derived_stale = true;
    return NKSIM_OK;
}

std::vector<MujocoBackend::KinematicDrive> MujocoBackend::kinematic_drives() const {
    std::vector<KinematicDrive> drives;
    for (const auto body_id : body_order) {
        const auto &record = bodies.at(body_id);
        if (!free_kinematic_root(body_id) || record.carrier.target.carrier != 0)
            continue;
        const auto model_id = model_body_id(body_id);
        if (model_id < 0)
            continue;
        const auto joint_id = model->body_jntadr[model_id];
        if (joint_id < 0 || model->jnt_type[joint_id] != mjJNT_FREE)
            continue;
        KinematicDrive drive;
        drive.qpos_adr = model->jnt_qposadr[joint_id];
        drive.qvel_adr = model->jnt_dofadr[joint_id];
        drive.position = {record.state.position[0], record.state.position[1],
                          record.state.position[2]};
        drive.rotation = normalize(Quat{record.state.rotation[0], record.state.rotation[1],
                                        record.state.rotation[2], record.state.rotation[3]});
        drive.linear_velocity = {record.state.linear_velocity[0],
                                 record.state.linear_velocity[1],
                                 record.state.linear_velocity[2]};
        const Vec3 world_angular{record.state.angular_velocity[0],
                                 record.state.angular_velocity[1],
                                 record.state.angular_velocity[2]};
        // set_free_body_state() stores the same world-to-local
        // conversion for a DYNAMIC free body's qvel; matching it here
        // keeps both paths consistent.
        drive.local_angular_velocity = rotate(conjugate(drive.rotation), world_angular);
        drives.push_back(drive);
    }
    return drives;
}

void MujocoBackend::place_kinematic_drives(const std::vector<KinematicDrive> &drives, double remaining) {
    for (const auto &drive : drives) {
        Vec3 position;
        for (int axis = 0; axis < 3; ++axis)
            position[axis] = drive.position[axis] - drive.linear_velocity[axis] * remaining;
        const auto undo = axis_angle(drive.local_angular_velocity, remaining);
        const auto rotation = normalize(multiply(drive.rotation, conjugate(undo)));
        std::copy(position.begin(), position.end(), data->qpos + drive.qpos_adr);
        data->qpos[drive.qpos_adr + 3] = rotation[3];
        data->qpos[drive.qpos_adr + 4] = rotation[0];
        data->qpos[drive.qpos_adr + 5] = rotation[1];
        data->qpos[drive.qpos_adr + 6] = rotation[2];
        std::copy(drive.linear_velocity.begin(), drive.linear_velocity.end(),
                  data->qvel + drive.qvel_adr);
        std::copy(drive.local_angular_velocity.begin(), drive.local_angular_velocity.end(),
                  data->qvel + drive.qvel_adr + 3);
    }
}

nksim_result MujocoBackend::configure_integration(std::uint32_t integrator) {
    const int selected = integrator == NKSIM_INTEGRATOR_IMPLICIT_FAST ? mjINT_IMPLICITFAST
        : integrator == NKSIM_INTEGRATOR_RK4 ? mjINT_RK4
        : integrator == NKSIM_INTEGRATOR_DISCRETE ? mjINT_DISCRETE : mjINT_EULER;
    spec->option.integrator = selected;
    if (model) model->opt.integrator = selected;
    rebuild_hold_interval();
    return NKSIM_OK;
}

void MujocoBackend::resolve_noslip_tolerance() {
    // No-slip scales improvement by 1/(meaninertia*nv), even for an
    // isolated contact island. Undo that scale in the stopping tolerance:
    // unrelated bodies must not make a holding contact stop converging.
    const double scale = model->stat.meaninertia * std::max(1.0, static_cast<double>(model->nv));
    model->opt.noslip_tolerance = base_noslip_tolerance / std::max(mjMINVAL, scale);
}

// J v for a v that moves few joints, as a unit force does: mj_mulJacVec without the columns of the others.
void MujocoBackend::multiply_jacobian(const std::vector<mjtNum> &velocity, mjtNum *rows) const {
    if (mj_isSparse(model)) { mj_mulJacVec(model, data, rows, velocity.data()); return; }
    const int nv = model->nv;
    int first = 0, last = nv;
    while (first < last && velocity[first] == 0.0) ++first;
    while (last > first && velocity[last - 1] == 0.0) --last;
    // MuJoCo sums a dot product in blocks of four and then what is left over. Whole blocks keep that order, and so the
    // result to the last bit.
    first &= ~3;
    last = std::min((last + 3) & ~3, nv);
    for (int row = 0; row < data->nefc; ++row)
        rows[row] = mju_dot(data->efc_J + static_cast<std::size_t>(row) * nv + first, velocity.data() + first, last - first);
}

void MujocoBackend::couple_noslip_response() {
    const int nv = model->nv, rows = data->nefc;
    if (!rows || !data->nefmT || !data->efc_AR) return;
    coupled_dofs.clear();
    for (int index = 0; index < data->nefmT; ++index) {
        const int tendon = data->efm_tid[index];
        for (int term = 0; term < model->ten_J_rownnz[tendon]; ++term)
            coupled_dofs.push_back(model->ten_J_colind[model->ten_J_rowadr[tendon] + term]);
    }
    std::sort(coupled_dofs.begin(), coupled_dofs.end());
    coupled_dofs.erase(std::unique(coupled_dofs.begin(), coupled_dofs.end()), coupled_dofs.end());
    const std::size_t size = coupled_dofs.size();
    const auto slot = [&](int dof) {
        return std::lower_bound(coupled_dofs.begin(), coupled_dofs.end(), dof) - coupled_dofs.begin();
    };
    coupled_metric.assign(size * size, 0.0);
    for (int index = 0; index < data->nefmT; ++index) {
        const int tendon = data->efm_tid[index], first = model->ten_J_rowadr[tendon];
        for (int a = first; a < first + model->ten_J_rownnz[tendon]; ++a)
            for (int b = first; b < first + model->ten_J_rownnz[tendon]; ++b)
                if (a != b) coupled_metric[slot(model->ten_J_colind[a]) * size + slot(model->ten_J_colind[b])] +=
                    data->efm_ts[index] * data->ten_J[a] * data->ten_J[b];
    }
    // Each coupled joint's unit force as the constraint rows feel it, through H and through B.
    coupled_unit.assign(nv, 0.0);
    coupled_response.resize(nv);
    full_rows.resize(size * rows);
    factor_rows.resize(size * rows);
    for (std::size_t index = 0; index < size; ++index) {
        coupled_unit[coupled_dofs[index]] = 1.0;
        mjd_effSolve(model, data, coupled_response.data(), coupled_unit.data());
        multiply_jacobian(coupled_response, full_rows.data() + index * rows);
        mjd_effPrec(model, data, coupled_response.data(), coupled_unit.data());
        multiply_jacobian(coupled_response, factor_rows.data() + index * rows);
        coupled_unit[coupled_dofs[index]] = 0.0;
    }
    // The factor covers one tree of bodies at a time, so few rows feel a joint's force, and those stand together.
    felt_rows.assign(size, {0, 0});
    for (std::size_t index = 0; index < size; ++index) {
        const auto *felt = factor_rows.data() + index * rows;
        int first = 0, last = rows;
        while (first < last && felt[first] == 0.0) ++first;
        while (last > first && felt[last - 1] == 0.0) --last;
        felt_rows[index] = {first, last};
    }
    for (std::size_t a = 0; a < size; ++a) for (std::size_t b = 0; b < size; ++b) {
        const double metric = coupled_metric[a * size + b];
        const auto [first, last] = felt_rows[b];
        if (metric == 0.0 || first == last) continue;
        for (int row = 0; row < rows; ++row) {
            const double scale = metric * full_rows[a * rows + row];
            if (scale != 0.0) mju_addToScl(data->efc_AR + static_cast<std::size_t>(row) * rows + first,
                factor_rows.data() + b * rows + first, -scale, last - first);
        }
    }
}

void MujocoBackend::solve_with_contact_bias() {
    if (!discrete()) {
        correct_stiction_acceleration_bias();
        mj_forwardSkip(model, data, mjSTAGE_VEL, 0);
        return;
    }
    mj_fwdActuation(model, data);
    mjd_effActuation(model, data);
    mj_regularizeConstraint(model, data, 1);
    couple_noslip_response();
    mj_referenceConstraint(model, data);
    correct_stiction_acceleration_bias();
    mj_fwdAcceleration(model, data);
    mj_fwdConstraint(model, data);
    data->flg_rnepost = 0;
    mj_sensorAcc(model, data);
}

void MujocoBackend::advance_with_contact_bias() {
    if (!discrete()) {
        correct_stiction_acceleration_bias();
        mj_step2(model, data);
        return;
    }
    solve_with_contact_bias();
    mj_checkAcc(model, data);
    mj_discrete(model, data);
}

void MujocoBackend::grow_contact_arena(std::size_t required) {
    // mj_copyData requires equal arena sizes. Transfer the public integration
    // state instead, including inputs and warm start; retry before advancing.
    // This backend does not enable MuJoCo sleeping or attach a thread pool.
    std::vector<mjtNum> state(mj_stateSize(model, mjSTATE_INTEGRATION));
    mj_getState(model, data, state.data(), mjSTATE_INTEGRATION);
    const auto previous_size = model->narena;
    std::size_t capacity = previous_size;
    while (capacity < required) {
        if (capacity > std::numeric_limits<std::size_t>::max() / 2)
            throw std::bad_alloc();
        capacity *= 2;
    }
    model->narena = capacity;
    auto *replacement = mj_makeData(model);
    if (!replacement) { model->narena = previous_size; throw std::bad_alloc(); }
    mj_setState(model, replacement, state.data(), mjSTATE_INTEGRATION);
    std::copy(std::begin(data->warning), std::end(data->warning), replacement->warning);
    mj_deleteData(data);
    data = replacement;
}

void MujocoBackend::prepare_contact_step() {
    // A belt couples constraint rows a sparse response has no entries for; see couple_noslip_response().
    if (discrete() && model->opt.noslip_iterations > 0) model->opt.jacobian = mjJAC_DENSE;
    for (;;) {
        const auto prev_contact_warn = data->warning[mjWARN_CONTACTFULL];
        const auto prev_cnstr_warn = data->warning[mjWARN_CNSTRFULL];
        // Step1 only prepares position/velocity. Defer its dual matrix until
        // redundant coplanar rows are removed; all solves retain no-slip.
        const auto iterations = model->opt.noslip_iterations;
        model->opt.noslip_iterations = 0;
        try { mj_step1(model, data); }
        catch (...) { model->opt.noslip_iterations = iterations; throw; }
        model->opt.noslip_iterations = iterations;
        if (data->warning[mjWARN_CONTACTFULL].number != prev_contact_warn.number ||
            data->warning[mjWARN_CNSTRFULL].number != prev_cnstr_warn.number) {
            grow_contact_arena(2 * data->narena);
            data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
            data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
            continue;
        }
        const bool reduced = nksim_mujoco::detail::reduce_coplanar_contacts(model, data);
        if (reduced) {
            mj_makeConstraint(model, data);
            mj_island(model, data);
        }
        if (data->warning[mjWARN_CNSTRFULL].number != prev_cnstr_warn.number) {
            grow_contact_arena(2 * data->narena);
            data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
            data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
            continue;
        }
        // Y and its transpose are at most rows*nv, AR at most rows*rows.
        // Include value/index arrays, solver scratch and both primal/dual
        // workspaces. This sizes storage, without changing contact physics.
        const std::size_t rows = data->nefc, nv = model->nv;
        const long double entries = static_cast<long double>(rows) * rows +
            3.L * rows * nv + static_cast<long double>(nv) * nv + 64.L * (rows + nv);
        const long double required = data->parena +
            2.L * entries * (sizeof(mjtNum) + sizeof(int)) + 1024 * 1024;
        if (required > std::numeric_limits<std::size_t>::max()) throw std::bad_alloc();
        if (required > data->narena) {
            grow_contact_arena(static_cast<std::size_t>(required));
            data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
            data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
            continue;
        }
        mj_projectConstraint(model, data);
        if (data->warning[mjWARN_CNSTRFULL].number != prev_cnstr_warn.number) {
            grow_contact_arena(2 * data->narena);
            data->warning[mjWARN_CONTACTFULL] = prev_contact_warn;
            data->warning[mjWARN_CNSTRFULL] = prev_cnstr_warn;
            continue;
        }
        if (reduced) {
            // The remade rows took the storage behind the contacts, where the metric was.
            if (discrete()) mjd_effBuild(model, data, 1, 1);
            mj_fwdVelocity(model, data);
        }
        return;
    }
}

void MujocoBackend::correct_stiction_acceleration_bias() {
    if (!model->nv) return;
    stiction_position_jacobian.resize(3 * model->nv);
    stiction_rotation_jacobian.resize(3 * model->nv);
    // The contact reference damps J*v but omits Jdot*v. A sticking
    // material point on a rotating link needs that acceleration even at
    // zero relative velocity; otherwise holding requires continuous creep.
    for (int index = 0; index < data->ncon; ++index) {
        const auto &contact = data->contact[index];
        if (contact.dim < 3 || contact.efc_address < 0 || contact.geom[0] < 0 || contact.geom[1] < 0)
            continue;
        mjtNum linear[3]{}, angular[3]{};
        for (int side = 0; side < 2; ++side) {
            const int body = model->geom_bodyid[contact.geom[side]];
            // A body fixed to the world has no Jacobian.
            if (model->body_weldid[body] == 0) continue;
            mj_jacDot(model, data, stiction_position_jacobian.data(), stiction_rotation_jacobian.data(),
                contact.pos, body);
            const double sign = side == 0 ? -1.0 : 1.0;
            for (int axis = 0; axis < 3; ++axis) {
                linear[axis] += sign * mju_dot(stiction_position_jacobian.data() + axis * model->nv,
                    data->qvel, model->nv);
                angular[axis] += sign * mju_dot(stiction_rotation_jacobian.data() + axis * model->nv,
                    data->qvel, model->nv);
            }
        }
        const mjtNum bias[5] = {mju_dot3(contact.frame + 3, linear), mju_dot3(contact.frame + 6, linear),
            mju_dot3(contact.frame, angular), mju_dot3(contact.frame + 3, angular),
            mju_dot3(contact.frame + 6, angular)};
        for (int axis = 0; axis < contact.dim - 1; ++axis) {
            const int row = contact.efc_address;
            if (model->opt.cone == mjCONE_ELLIPTIC) {
                data->efc_aref[row + 1 + axis] -= bias[axis];
            } else {
                // Each pyramid edge is normal +/- mu*tangent. Leave the
                // normal reference alone and correct the opposing pair.
                data->efc_aref[row + 2 * axis] -= contact.friction[axis] * bias[axis];
                data->efc_aref[row + 2 * axis + 1] += contact.friction[axis] * bias[axis];
            }
        }
    }
}

void MujocoBackend::forward_with_contact_bias() {
    if (model->opt.noslip_iterations > 0) resolve_noslip_tolerance();
    if (!uses_stiction_bias()) {
        mj_forward(model, data);
    } else {
        prepare_contact_step();
        // Refresh dynamics and sensors without advancing integration or
        // rebuilding the raw per-piece contact matrix.
        solve_with_contact_bias();
    }
    record_derivation();
}

template <typename Visit>
void MujocoBackend::each_derivation_input(Visit &&visit) const {
    const auto numbers = [&](const mjtNum *first, std::size_t count) { visit(first, count * sizeof(mjtNum)); };
    numbers(data->qpos, model->nq);
    numbers(data->qvel, model->nv);
    const auto bodies = static_cast<std::size_t>(model->nbody);
    numbers(model->body_pos, 3 * bodies);
    numbers(model->body_quat, 4 * bodies);
    numbers(model->body_ipos, 3 * bodies);
    numbers(model->body_iquat, 4 * bodies);
    numbers(model->body_mass, bodies);
    numbers(model->body_inertia, 3 * bodies);
    numbers(model->body_gravcomp, bodies);
    visit(&model->opt.integrator, sizeof model->opt.integrator);
    visit(&model->opt.jacobian, sizeof model->opt.jacobian);
    numbers(&model->opt.timestep, 1);
    visit(data->eq_active, model->neq * sizeof *data->eq_active);
    numbers(model->eq_data, static_cast<std::size_t>(model->neq) * mjNEQDATA);
    numbers(model->eq_solref, static_cast<std::size_t>(model->neq) * mjNREF);
    numbers(model->eq_solimp, static_cast<std::size_t>(model->neq) * mjNIMP);
    numbers(model->dof_frictionloss, model->nv);
    numbers(model->dof_solref, static_cast<std::size_t>(model->nv) * mjNREF);
    numbers(model->dof_solimp, static_cast<std::size_t>(model->nv) * mjNIMP);
    numbers(model->tendon_stiffness, model->ntendon);
    numbers(model->tendon_damping, model->ntendon);
    numbers(model->tendon_lengthspring, 2 * static_cast<std::size_t>(model->ntendon));
    // The discrete integrator makes room for an actuator's gains here when it has any, and reads them later.
    for (int actuator = 0; actuator < model->nu; ++actuator) {
        const auto *gain = model->actuator_gainprm + mjNGAIN * actuator;
        const auto *bias = model->actuator_biasprm + mjNBIAS * actuator;
        const std::uint8_t acts = (gain[0] != 0.0 ? 1 : 0) | (bias[1] != 0.0 ? 2 : 0) | (bias[2] != 0.0 ? 4 : 0);
        visit(&acts, sizeof acts);
    }
}

void MujocoBackend::record_derivation() {
    derived_from.clear();
    if (model->nplugin != 0 || mjcb_control || mjcb_passive || mjcb_sensor || !splits_step()) return;
    each_derivation_input([&](const void *address, std::size_t bytes) {
        const auto *first = static_cast<const std::uint8_t *>(address);
        derived_from.insert(derived_from.end(), first, first + bytes);
    });
}

bool MujocoBackend::derivation_current() const {
    if (derived_from.empty()) return false;
    std::size_t at = 0;
    bool same = true;
    each_derivation_input([&](const void *address, std::size_t bytes) {
        same = same && at + bytes <= derived_from.size() &&
            (bytes == 0 || std::memcmp(derived_from.data() + at, address, bytes) == 0);
        at += bytes;
    });
    return same && at == derived_from.size();
}

nksim_result MujocoBackend::step(double dt, std::uint32_t substeps) {
    if (!model || !data || !std::isfinite(dt) || dt <= 0.0 || substeps == 0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    // A belt's spring vibrates at a rate the caller's step may not resolve, so the step is divided until it does: the
    // rate of its light pulley where springs are explicit, or of its load where they are implicit. Its damper on a
    // pulley of grams is stiffer still, and explicit Euler can not take it.
    const double interval = std::min(belt_interval(), hold_interval);
    if (interval < dt) {
        const double required = std::ceil(dt / interval);
        if (!std::isfinite(required) || required > std::numeric_limits<std::uint32_t>::max())
            return NKSIM_ERROR_INVALID_ARGUMENT;
        substeps = std::max(substeps, static_cast<std::uint32_t>(required));
    }
    if (std::isfinite(interval) && model->opt.integrator == mjINT_EULER)
        model->opt.integrator = mjINT_IMPLICITFAST;
    model->opt.timestep = dt / static_cast<double>(substeps);
    if (model->opt.noslip_iterations > 0)
        resolve_noslip_tolerance();
    // Topology owns the physical response; only the integration floor changes here.
    for (const auto &response : coupling_responses) {
        model->eq_solref[2 * response.equality] =
            std::max(2.0 * model->opt.timestep, response.time_constant);
        model->eq_solref[2 * response.equality + 1] = response.damping_ratio;
    }
    const auto drives = kinematic_drives();
    // However the loop ends, what follows it sees the whole model.
    struct Release {
        ContactReach &reach;
        mjModel *model;
        ~Release() { reach.suspend(model); }
    } release{contact_reach, model};
    contact_reach.resume(model);
    // Before each detection: whether what was found in reach still is.
    const auto check_reach = [&] {
        if (!contact_reach.known() || contact_reach.holds(model, data->qpos)) return;
        contact_reach.forget(model);
        // Something is moving too fast to leave anything out for long.
        if (reach_age < least_reach_substeps) reach_wait = reach_horizon;
    };
    for (std::uint32_t index = 0; index < substeps; ++index) {
        for (auto &response : brake_responses) {
            auto &joint = *response.joint;
            if (!joint.brake->advance(model->opt.timestep)) return NKSIM_ERROR_INVALID_ARGUMENT;
            model->dof_frictionloss[response.dof] = joint.desc.friction_loss + joint.brake->friction_effort();
            std::copy(response.reference.begin(), response.reference.end(), model->dof_solref + response.dof * mjNREF);
            std::copy(response.impedance.begin(), response.impedance.end(), model->dof_solimp + response.dof * mjNIMP);
            if (!joint.brake->released()) {
                // Dry friction has a velocity residual, not an elastic position
                // residual. Use the solver's maximum impedance and timestep floor
                // for a sticking brake; its rated effort still bounds the reaction.
                model->dof_solref[response.dof * mjNREF] = 2.0 * model->opt.timestep;
                model->dof_solimp[response.dof * mjNIMP] = mjMAXIMP;
                model->dof_solimp[response.dof * mjNIMP + 1] = mjMAXIMP;
            }
        }
        if (!drives.empty())
            place_kinematic_drives(drives,
                static_cast<double>(substeps - index) * model->opt.timestep);
        const auto carried = place_carriers(index * 1.0 / substeps, dt);
        if (carried != NKSIM_OK) return carried;
        check_reach();
        const bool find_reach = reach_wait == 0 && !contact_reach.known() && substeps - index > least_reach_substeps;
        if (reach_wait > 0) --reach_wait;
        ++reach_age;
        if (find_reach) stepped_from.assign(data->qpos, data->qpos + model->nq);
        if (!update_position_stiffness()) return NKSIM_ERROR_BACKEND;
        update_ideal_sources();
        // A driven-joint update already needs fresh positions, velocities and
        // contact forces before choosing its input. Split the supported step
        // at that input boundary so mj_step does not rebuild those same
        // collision and inertia quantities a second time. Keep the first
        // force solve: flow-source load compensation reads its contact forces.
        const bool split_step = derived_stale && model->nplugin == 0 &&
            !mjcb_control && !mjcb_passive && !mjcb_sensor &&
            splits_step() &&
            std::any_of(joint_order.begin(), joint_order.end(),
                [&](auto id) { return joints.at(id).target_mode != 0; });
        // The last step ended by deriving everything a step from here derives before it solves. A write may have marked
        // it stale and yet left each body where it was.
        const bool derived = index == 0 && (split_step || !derived_stale) && derivation_current();
        if (split_step) {
            if (uses_stiction_bias()) {
                if (!derived) prepare_contact_step();
                // The references were corrected for the last solve.
                else if (!discrete()) mj_referenceConstraint(model, data);
                solve_with_contact_bias();
            } else {
                if (!derived) mj_step1(model, data);
                mj_forwardSkip(model, data, mjSTAGE_VEL, 0);
            }
            derived_stale = false;
        }
        apply_joint_targets();
        // Derived and solved for the inputs the last step had: that is the first part of a split step, already made.
        // The targets may have given an actuator its first gains, which the derivation makes room for.
        const bool prepared = split_step || (derived && derivation_current());
        if (!prepared && !uses_stiction_bias()) {
            mj_step(model, data);
        } else {
            if (!prepared) prepare_contact_step();
            // The first solve of a split step corrected the references, which last unless the solve remakes them.
            if (!prepared || (discrete() && uses_stiction_bias())) advance_with_contact_bias();
            else mj_step2(model, data);
        }
        // MuJoCo can auto-reset an unstable state and return finite values.
        // Treat that as a failed tick instead of presenting a fresh fling.
        if (failed_dynamics()) return NKSIM_ERROR_BACKEND;
        // The step left every pose as derived where it started, before it moved on from there.
        if (find_reach) {
            contact_reach.find(model, data, stepped_from.data(),
                std::max(substeps - index, reach_horizon) * model->opt.timestep);
            reach_age = 0;
        }
    }
    // Any reaction mj_step computed back onto a kinematic root's free
    // joint (it has real mass so the contact solve treats it like any
    // other body) is discarded here: it lands back exactly on its
    // authored trajectory regardless of what physics did to it.
    if (!drives.empty())
        place_kinematic_drives(drives, 0.0);
    const auto carried = place_carriers(1.0, dt);
    if (carried != NKSIM_OK) return carried;
    for (auto &[id, body] : bodies) body.carrier.finish();
    // mj_step integrates qpos/qvel after computing derived body quantities.
    // Refresh them so snapshots contain pose and velocity at the same time,
    // and so read_contacts() sees contacts recomputed from the final,
    // exact kinematic placement above rather than the last substep's.
    check_reach();
    forward_with_contact_bias();
    if (failed_dynamics()) return NKSIM_ERROR_BACKEND;
    derived_stale = false;
    if (reach_wait == 0 && !contact_reach.known()) {
        contact_reach.find(model, data, data->qpos, reach_horizon * model->opt.timestep);
        reach_age = 0;
    }
    std::fill(data->xfrc_applied, data->xfrc_applied + model->nbody * 6, 0.0);
    return NKSIM_OK;
}

bool MujocoBackend::failed_dynamics() const {
    return data && (data->warning[mjWARN_CNSTRFULL].number || data->warning[mjWARN_CONTACTFULL].number ||
        data->warning[mjWARN_BADQPOS].number || data->warning[mjWARN_BADQVEL].number ||
        data->warning[mjWARN_BADQACC].number || data->warning[mjWARN_BADCTRL].number);
}

MujocoBackend::ServoReference MujocoBackend::servo_reference(const JointRecord &joint, double ahead) const {
    ServoReference result{joint.target, joint.target_velocity, 0.0};
    if (joint.reference_duration <= 0.0) return result;
    const double duration = joint.reference_duration;
    const double elapsed = data->time + ahead - joint.reference_epoch;
    const double t = std::clamp(elapsed, 0.0, duration);
    const double delta = joint.end_position - joint.target;
    const double c2 = (3.0 * delta / duration - 2.0 * joint.target_velocity - joint.end_velocity) / duration;
    const double c3 = (-2.0 * delta / duration + joint.target_velocity + joint.end_velocity) / (duration * duration);
    result.position += t * (joint.target_velocity + t * (c2 + t * c3));
    result.velocity += t * (2.0 * c2 + 3.0 * t * c3);
    if (elapsed < duration) result.acceleration = 2.0 * c2 + 6.0 * t * c3;
    return result;
}

// All scalar coordinates share one cached nominal transmission space. The
// mass matrix couples independent axes too, so splitting by transmission
// would lose the articulated cross terms between an arm's joints.
void MujocoBackend::rebuild_drive_coordinates() {
    drive_space = {};
    std::unordered_map<std::uint64_t, std::size_t> columns;
    for (auto id : joint_order) {
        const int joint = model_joint_id(joints.at(id));
        if (joint < 0 || (model->jnt_type[joint] != mjJNT_HINGE && model->jnt_type[joint] != mjJNT_SLIDE)) continue;
        columns.emplace(id, drive_space.dofs.size());
        drive_space.dofs.push_back(model->jnt_dofadr[joint]);
    }
    std::map<std::uint64_t, std::vector<double>> rows;
    for (const auto &term : couplings) {
        if (!columns.count(term.follower) || !columns.count(term.leader)) continue;
        auto [row, fresh] = rows.try_emplace(term.follower, drive_space.dofs.size(), 0.0);
        if (fresh) row->second[columns.at(term.follower)] = 1.0;
        row->second[columns.at(term.leader)] -= term.ratio;
    }
    DenseRows equations;
    for (auto &[id, row] : rows) {
        double norm = 0.0;
        for (double value : row) norm += value * value;
        norm = std::sqrt(norm);
        if (norm > 0.0) for (double &value : row) value /= norm;
        equations.push_back(std::move(row));
    }
    drive_space.basis = coupling_nullspace(std::move(equations), drive_space.dofs.size());
    servo_accelerations.assign(model->nv, 0.0);
    generic_reference_accelerations.assign(model->nv, 0.0);
    generic_reference_effort.assign(model->nv, 0.0);
    servo_qacc.assign(model->nv, 0.0);
    servo_mass_effort.assign(model->nv, 0.0);
    servo_effort.assign(model->nv, 0.0);
    servo_mapped.assign(model->nv, false);
    reference_coordinates.reset();
    drive_limits.assign(model->nv, 0.0);
    drive_coordinates_dirty = true;
    bias_coordinates.reset();
    bias_effort.assign(model->nv, 0.0);
    generic_coordinates.reset();
    generic_coupled.assign(model->nv, false);
    generic_actuated.assign(model->nv, false);
    generic_mapped.assign(model->nv, false);
    for (const auto &term : couplings) for (auto id : {term.leader, term.follower}) {
        const int joint = model_joint_id(joints.at(id));
        if (joint >= 0) generic_coupled[model->jnt_dofadr[joint]] = true;
    }
    generic_lifted.assign(model->nv, 0.0);
    generic_effort.assign(model->nv, 0.0);
    generic_limits.assign(model->nv, 0.0);
}

void MujocoBackend::generic_coupled_accelerations(std::vector<mjtNum> &qacc_desired) {
    std::vector<int> active;
    if (drive_coordinates_dirty) {
        std::fill(generic_actuated.begin(), generic_actuated.end(), false);
        std::fill(generic_mapped.begin(), generic_mapped.end(), false);
    }
    for (auto id : joint_order) {
        const auto &joint = joints.at(id);
        if (ideal_source(joint)) continue;
        if (joint.target_mode != NKSIM_JOINT_TARGET_POSITION && joint.target_mode != NKSIM_JOINT_TARGET_VELOCITY) continue;
        const int native = model_joint_id(joint);
        if (native < 0 || (model->jnt_type[native] != mjJNT_HINGE && model->jnt_type[native] != mjJNT_SLIDE)) continue;
        const int dof = model->jnt_dofadr[native];
        const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
        if (!generic_coupled[dof] || limit < 0.0) continue;
        generic_limits[dof] = limit;
        if (drive_coordinates_dirty) { active.push_back(dof); generic_actuated[dof] = true; }
    }
    if (drive_coordinates_dirty) {
        generic_coordinates = active.empty() ? nullptr : std::make_unique<DriveCoordinateMap>(drive_space, active);
        if (generic_coordinates) for (std::size_t row = 0; row < generic_coordinates->dofs.size(); ++row)
            generic_mapped[generic_coordinates->dofs[row]] = std::any_of(
                generic_coordinates->body_map[row].begin(), generic_coordinates->body_map[row].end(),
                [](double value) { return value != 0.0; });
    }
    if (!generic_coordinates) return;
    std::fill(generic_lifted.begin(), generic_lifted.end(), 0.0);
    generic_coordinates->accelerations(qacc_desired, generic_lifted);
    for (int dof = 0; dof < model->nv; ++dof) if (generic_mapped[dof]) qacc_desired[dof] = generic_lifted[dof];
}

void MujocoBackend::servo_inertia_feedforward(const std::vector<mjtNum> &bias_forces) {
    std::fill(servo_accelerations.begin(), servo_accelerations.end(), 0.0);
    std::fill(generic_reference_accelerations.begin(), generic_reference_accelerations.end(), 0.0);
    std::fill(servo_qacc.begin(), servo_qacc.end(), 0.0);
    std::fill(servo_effort.begin(), servo_effort.end(), 0.0);
    std::vector<int> active;
    std::vector<int> reference_drives;
    bool needs_bias = false, needs_generic_reference = false;
    for (auto id : joint_order) {
        const auto &joint = joints.at(id);
        const bool physical = !ideal && joint.target_mode == NKSIM_JOINT_TARGET_SERVO;
        const bool generic = !ideal_source(joint) && (joint.target_mode == NKSIM_JOINT_TARGET_POSITION ||
            joint.target_mode == NKSIM_JOINT_TARGET_VELOCITY);
        if (!physical && !generic) continue;
        const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
        if (limit < 0.0) continue;
        const int native = model_joint_id(joint);
        if (native < 0 || (model->jnt_type[native] != mjJNT_HINGE && model->jnt_type[native] != mjJNT_SLIDE)) continue;
        const int dof = model->jnt_dofadr[native];
        if (drive_coordinates_dirty) reference_drives.push_back(dof);
        drive_limits[dof] = limit;
        if (!physical) {
            generic_reference_accelerations[dof] = servo_reference(joint).acceleration;
            needs_generic_reference |= generic_reference_accelerations[dof] != 0.0;
            continue;
        }
        if (drive_coordinates_dirty) active.push_back(dof);
        servo_accelerations[dof] = servo_reference(joint).acceleration;
        needs_bias |= joint.gravity_compensation > 0.0;
    }
    if (drive_coordinates_dirty) {
        servo_coordinates = std::make_unique<DriveCoordinateMap>(drive_space, active);
        std::fill(servo_mapped.begin(), servo_mapped.end(), false);
        for (std::size_t row = 0; row < servo_coordinates->dofs.size(); ++row)
            servo_mapped[servo_coordinates->dofs[row]] = std::any_of(
                servo_coordinates->body_map[row].begin(), servo_coordinates->body_map[row].end(),
                [](double value) { return value != 0.0; });
        reference_coordinates = std::make_unique<DriveCoordinateMap>(drive_space, reference_drives);
        auto bias_drives = active;
        for (int dof = 0; dof < model->nv; ++dof) if (generic_actuated[dof]) {
            bias_drives.push_back(dof);
            drive_limits[dof] = generic_limits[dof];
        }
        bias_coordinates = needs_bias || bias_drives.size() > active.size()
            ? std::make_unique<DriveCoordinateMap>(drive_space, bias_drives) : nullptr;
        drive_coordinates_dirty = false;
    }
    servo_coordinates->accelerations(servo_accelerations, servo_qacc);
    mj_mulM(model, data, servo_mass_effort.data(), servo_qacc.data());
    // A moving physical axis also accelerates a generic arm mounted on it.
    // Allocate that known reference load to all drives, while keeping the
    // generic position-error feedback out of the physical reference law.
    reference_coordinates->efforts(servo_mass_effort, drive_limits, servo_effort);
    // Converse cross term: a generic arm's planned acceleration reacts on
    // its physical carriage. Only the plan reference enters this term, never
    // the generic controller's position-error acceleration. Do not add a new
    // self-feedforward here: generic reference tracking stays in its own controller.
    if (needs_generic_reference && !servo_coordinates->motors.empty()) {
        std::fill(servo_qacc.begin(), servo_qacc.end(), 0.0);
        reference_coordinates->accelerations(generic_reference_accelerations, servo_qacc);
        mj_mulM(model, data, servo_mass_effort.data(), servo_qacc.data());
        std::fill(generic_reference_effort.begin(), generic_reference_effort.end(), 0.0);
        servo_coordinates->efforts(servo_mass_effort, drive_limits, generic_reference_effort);
        for (int dof = 0; dof < model->nv; ++dof) servo_effort[dof] += generic_reference_effort[dof];
    }
    // Allocate the steady load once, netting out passive counterbalance bias forces.
    // Reference feedforward and generic feedback retain their own drive laws;
    // feedback from one controller is not another's reference.
    std::fill(bias_effort.begin(), bias_effort.end(), 0.0);
    if (bias_coordinates) {
        for (int dof = 0; dof < model->nv; ++dof)
            servo_qacc[dof] = data->qfrc_bias[dof] - bias_forces[dof];
        bias_coordinates->efforts(servo_qacc, drive_limits, bias_effort);
    }
    for (auto id : joint_order) {
        const auto &joint = joints.at(id);
        if (ideal || joint.target_mode != NKSIM_JOINT_TARGET_SERVO || joint.gravity_compensation == 0.0) continue;
        const int native = model_joint_id(joint);
        if (native < 0) continue;
        const int dof = model->jnt_dofadr[native];
        servo_effort[dof] += joint.gravity_compensation * bias_effort[dof];
    }
}

// MuJoCo's mass-normalised equality response follows transmission compliance
// and follower inertia. Resolve names and combine terms once per model rebuild.
void MujocoBackend::rebuild_brake_responses() {
    brake_responses.clear();
    for (auto &[id, joint] : joints) if (joint.brake) {
        const auto native = model_joint_id(joint);
        if (native < 0) continue;
        BrakeSolverResponse response;
        response.joint = &joint;
        response.dof = model->jnt_dofadr[native];
        std::copy_n(model->dof_solref + response.dof * mjNREF, mjNREF, response.reference.begin());
        std::copy_n(model->dof_solimp + response.dof * mjNIMP, mjNIMP, response.impedance.begin());
        brake_responses.push_back(response);
    }
}

double MujocoBackend::belt_interval() {
    if (!discrete()) return coupling_interval;
    double interval = std::numeric_limits<double>::infinity();
    const auto resolve = [&](double stiffness, double load_inverse) {
        interval = std::min(interval, kLoadRadiansPerStep / std::sqrt(stiffness * load_inverse));
    };
    for (const auto &spring : constant_springs) resolve(spring.stiffness, spring.load_inverse);
    for (const auto &response : position_springs)
        resolve(model->tendon_stiffness[response.tendon], response.load_inverse);
    return interval;
}

bool MujocoBackend::update_position_stiffness() {
    for (const auto &spring : constant_springs)
        model->tendon_damping[spring.tendon] = spring_damper(spring.stiffness, spring.damping);
    if (position_springs.empty()) return true;
    std::fill(next_position_force.begin(), next_position_force.end(), 0.0);
    for (const auto &response : position_springs) {
        double stretch = data->qpos[response.follower_qpos] - response.offset;
        for (const auto &leader : response.leaders) stretch -= leader.second * data->qpos[leader.first];
        double stiffness = 0.0, damped = 0.0;
        for (const auto &part : response.parts) {
            double value = part.law.empty() ? part.stiffness : 0.0;
            for (const auto &spring : part.law) {
                double compliance = spring.compliance;
                for (const auto &coordinate : spring.coordinates)
                    compliance += coordinate.gradient * data->qpos[coordinate.qpos];
                if (!(compliance > 0.0) || !std::isfinite(compliance)) return false;
                value += 1.0 / compliance;
                // U = K(q) * stretch^2 / 2. The ordinary tendon supplies -K*stretch*J;
                // the geometry derivative supplies the remaining -stretch^2*grad(K)/2.
                for (const auto &coordinate : spring.coordinates)
                    next_position_force[coordinate.dof] += 0.5 * stretch * stretch * coordinate.gradient /
                        (compliance * compliance * response.parts.size());
            }
            stiffness += value; damped += part.damping * value;
        }
        const double ratio = damped / stiffness;
        stiffness /= response.parts.size();
        model->tendon_stiffness[response.tendon] = stiffness;
        model->tendon_damping[response.tendon] =
            spring_damper(stiffness, 2.0 * ratio * std::sqrt(stiffness / response.load_inverse));
    }
    for (int dof = 0; dof < model->nv; ++dof) data->qfrc_applied[dof] += next_position_force[dof] - position_force[dof];
    position_force.swap(next_position_force);
    return true;
}

/**
 * The inverse inertia of all that moves with a joint through rigid couplings and an ideal lead, in the joint's
 * coordinate. A follower of several leaders does not fix how they share its motion, so it is left out: the hold
 * then resolves a lighter load than it has.
 */
double MujocoBackend::carried_inverse(std::uint64_t held) const {
    std::unordered_map<std::uint64_t, double> travel{{held, 1.0}};
    std::vector<std::uint64_t> pending{held};
    double inertia = 0.0;
    const auto carry = [&](int native, double per_unit) {
        const double inverse = native >= 0 ? model->dof_invweight0[model->jnt_dofadr[native]] : 0.0;
        if (inverse > 0.0) inertia += per_unit * per_unit / inverse;
    };
    while (!pending.empty()) {
        const auto id = pending.back();
        pending.pop_back();
        const auto &joint = joints.at(id);
        const double moved = travel.at(id);
        carry(model_joint_id(joint), moved);
        if (joint.desc.type == NKSIM_JOINT_HELICAL && !(joint.desc.lead_stiffness > 0.0))
            carry(model_advance_id(joint), moved * joint.desc.lead / kTwoPi);
        for (const auto &term : couplings) {
            if ((term.leader != id && term.follower != id) || is_spring(term) || term.ratio == 0.0) continue;
            if (std::count_if(couplings.begin(), couplings.end(),
                    [&](const auto &other) { return other.follower == term.follower; }) != 1) continue;
            const auto next = term.leader == id ? term.follower : term.leader;
            if (travel.emplace(next, term.leader == id ? moved * term.ratio : moved / term.ratio).second)
                pending.push_back(next);
        }
    }
    return inertia > 0.0 ? 1.0 / inertia : 0.0;
}

// Equality impulses are solved separately from the actuator update. A hold
// tuned on the full reflected load must also resolve its shaft before that
// impulse transmits the load. Using only the rigid-load inertia can leave
// the fast shaft/constraint relaxation unresolved even under implicit damping.
// Without such an equality the implicit integrator handles damping in the
// same solve as the motion, so this extra limit does not apply.
// Resolve half a pole per step: sqrt(K/I) for a conjugate pair, or
// C/(2I) + sqrt((C/(2I))^2-K/I) for the fast overdamped pole.
// The discrete integrator puts the hold's stiffness and damping into the metric the equality is solved in, so the
// shaft and what it turns answer it as one body and the shaft's own relaxation limits nothing. The step then
// follows the hold's vibration on all it carries.
void MujocoBackend::rebuild_hold_interval() {
    hold_interval = std::numeric_limits<double>::infinity();
    if (!model || ideal) return;
    for (auto id : joint_order) {
        const auto &joint = joints.at(id);
        if (!hold_constraint_joints.count(id) || joint.target_mode != NKSIM_JOINT_TARGET_SERVO ||
            !(joint.target_stiffness > 0 || joint.target_damping > 0)) continue;
        const double limit = joint.target_max_force != 0.0 ? joint.target_max_force : joint.desc.max_force;
        if (limit < 0) continue;
        const int native = model_joint_id(joint);
        if (native < 0) continue;
        if (discrete()) {
            const double inverse = carried_inverse(id);
            if (joint.target_stiffness > 0 && inverse > 0)
                hold_interval = std::min(hold_interval, kLoadRadiansPerStep / std::sqrt(joint.target_stiffness * inverse));
            continue;
        }
        const double inverse = model->dof_invweight0[model->jnt_dofadr[native]];
        if (inverse > 0) {
            const double frequency = std::sqrt(joint.target_stiffness * inverse);
            const double decay = 0.5 * joint.target_damping * inverse;
            const double fastest = decay > frequency
                ? decay + std::sqrt((decay - frequency) * (decay + frequency)) : frequency;
            hold_interval = std::min(hold_interval, 0.5 / fastest);
        }
    }
}

// A coupling with stiffness and a damping ratio is a belt, and a belt is a spring: the fixed tendon of the stretch (the leaders'
// motion less the follower's) carries MuJoCo's own passive spring and damper, so the force is the belt's whatever
// the bodies weigh or drive it. (A soft equality constraint is not that. Its force is its reference acceleration
// scaled by the inverse inertia of the constraint, which a light pulley held by its drive dominates, and by an
// impedance that lets the drive's own force through; a belt built on it came out a hundred times too soft or
// not a spring at all.) A tendon wraps every term, so a follower with several leaders (a CoreXY pulley) is one
// belt: its stiffness is the terms' mean, each term's being the belt's seen from its leader, and its damping
// ratios are weighted by stiffness. The damping ratio is the load's: the leaders
// carry an inverse inertia L = sum(ratio^2 / m_leader) in the follower's coordinate, so C = 2 zeta sqrt(K / L),
// the damping the carriage rings with whatever the pulley weighs. A coupling without stiffness stays an equality
// with MuJoCo's standard reference and the follower's inertia.
void MujocoBackend::rebuild_coupling_responses() {
    coupling_responses.clear();
    hold_constraint_joints.clear();
    for (const auto &term : couplings) {
        const auto name = "nksim_drive_coupling_" + std::to_string(term.follower);
        if (mj_name2id(model, mjOBJ_EQUALITY, name.c_str()) >= 0) {
            hold_constraint_joints.insert(term.leader);
            hold_constraint_joints.insert(term.follower);
        }
    }
    position_springs.clear();
    constant_springs.clear();
    position_force.assign(model->nv, 0.0);
    next_position_force.assign(model->nv, 0.0);
    coupling_interval = std::numeric_limits<double>::infinity();
    std::map<std::uint64_t, double> stiffnesses, damped;
    std::map<std::uint64_t, int> softs;
    std::map<std::uint64_t, double> offsets;
    for (const auto &term : couplings) {
        stiffnesses[term.follower];
        offsets[term.follower] += term.offset;
        if (is_spring(term)) {
            stiffnesses[term.follower] += term.stiffness;
            damped[term.follower] += term.damping_ratio * term.stiffness;
            ++softs[term.follower];
        }
    }
    for (const auto &[follower_id, total] : stiffnesses) {
        const int jid = model_joint_id(joints.at(follower_id));
        if (jid < 0) continue;
        const double follower_inverse = model->dof_invweight0[model->jnt_dofadr[jid]];
        if (total > 0.0) {
            const int tendon = mj_name2id(model, mjOBJ_TENDON, ("nksim_coupling_" + std::to_string(follower_id)).c_str());
            if (tendon < 0) continue;
            double load = 0.0;
            for (const auto &term : couplings) {
                if (term.follower != follower_id) continue;
                const int leader = model_joint_id(joints.at(term.leader));
                if (leader >= 0) load += term.ratio * term.ratio * model->dof_invweight0[model->jnt_dofadr[leader]];
            }
            if (!(load > 0.0)) load = follower_inverse;
            if (!(load > 0.0)) continue;
            const double stiffness = total / softs.at(follower_id), ratio = damped.at(follower_id) / total;
            // At rest the follower stands where its leaders put it: the tendon is as long as it was at the reference
            // pose less the terms' offsets (follower = sum(ratio_i * leader_i + offset_i)).
            const double rest = model->tendon_length0[tendon] - offsets.at(follower_id);
            // The stretch turns at sqrt(K A) with A the inverse inertia of the follower and its load; half a radian a step
            // keeps the explicit spring stable and its period resolved.
            PositionSpringResponse response{};
            response.tendon = tendon;
            response.load_inverse = load;
            response.follower_qpos = model->jnt_qposadr[jid];
            response.offset = offsets.at(follower_id);
            double largest = 0.0;
            for (const auto &term : couplings) if (term.follower == follower_id) {
                const int leader = model_joint_id(joints.at(term.leader));
                response.leaders.push_back({model->jnt_qposadr[leader], term.ratio});
                if (!is_spring(term)) continue;
                PositionSpringTerm part{term.stiffness, term.damping_ratio, {}};
                const auto law = coupling_laws.find({term.leader, term.follower});
                double maximum = term.stiffness;
                if (law != coupling_laws.end()) {
                    maximum = 0.0;
                    for (const auto &spring : law->second) {
                        PositionCompliance cached{spring.compliance, {}};
                        double least = spring.compliance;
                        for (const auto &coordinate : spring.coordinates) {
                            const auto &joint = joints.at(coordinate.joint);
                            const int id = model_joint_id(joint);
                            cached.coordinates.push_back({model->jnt_qposadr[id], model->jnt_dofadr[id], coordinate.gradient});
                            least += coordinate.gradient * (coordinate.gradient > 0.0 ? joint.desc.lower_limit : joint.desc.upper_limit);
                        }
                        maximum += 1.0 / least;
                        part.law.push_back(std::move(cached));
                    }
                    response.variable = true;
                }
                largest += maximum;
                response.parts.push_back(std::move(part));
            }
            coupling_interval = std::min(coupling_interval, 0.5 / std::sqrt((largest / softs.at(follower_id)) * (follower_inverse + load)));
            model->tendon_stiffness[tendon] = stiffness;
            model->tendon_damping[tendon] = 2.0 * ratio * std::sqrt(stiffness / load);
            if (response.variable) position_springs.push_back(std::move(response));
            else constant_springs.push_back({tendon, stiffness, model->tendon_damping[tendon], load});
            model->tendon_lengthspring[2 * tendon] = model->tendon_lengthspring[2 * tendon + 1] = rest;
            continue;
        }
        const int equality = mj_name2id(model, mjOBJ_EQUALITY, ("nksim_drive_coupling_" + std::to_string(follower_id)).c_str());
        if (equality < 0) continue;
        // A zero-stiffness relation is an ideal mechanical constraint. Give
        // it the smallest stable MuJoCo time constant at step time; leaving
        // the default 20 ms response lets high-force drives stretch it.
        // Zero authored stiffness means an ideal transmission, independently of drive mode.
        // Topology fixes its impedance; only the integration time-constant floor changes at step time.
        model->eq_solimp[mjNIMP * equality] = mjMAXIMP;
        model->eq_solimp[mjNIMP * equality + 1] = mjMAXIMP;
        if (follower_inverse > 0.0) coupling_responses.push_back({equality, 0.0, 1.0});
    }
    for (const auto &[joint_id, joint] : joints) {
        if (joint.desc.type != NKSIM_JOINT_HELICAL) continue;
        const int hinge = model_joint_id(joint), advance = model_advance_id(joint);
        if (hinge < 0 || advance < 0) continue;
        const auto name = "nksim_helix_" + std::to_string(joint_id);
        const double advance_inverse = model->dof_invweight0[model->jnt_dofadr[advance]];
        const int tendon = mj_name2id(model, mjOBJ_TENDON, name.c_str());
        if (tendon < 0) {
            hold_constraint_joints.insert(joint_id);
            // An ideal helix takes the stiffest stable response, as an ideal coupling does.
            const int equality = mj_name2id(model, mjOBJ_EQUALITY, name.c_str());
            if (equality >= 0 && advance_inverse > 0.0) coupling_responses.push_back({equality, 0.0, 1.0});
            continue;
        }
        const double per_radian = joint.desc.lead / kTwoPi;
        const double load = per_radian * per_radian * model->dof_invweight0[model->jnt_dofadr[hinge]];
        const double inverse = advance_inverse + load;
        if (!(inverse > 0.0)) continue;
        const double stiffness = joint.desc.lead_stiffness;
        coupling_interval = std::min(coupling_interval, 0.5 / std::sqrt(stiffness * inverse));
        model->tendon_stiffness[tendon] = stiffness;
        model->tendon_damping[tendon] = 2.0 * joint.desc.lead_damping_ratio * std::sqrt(stiffness / inverse);
        constant_springs.push_back({tendon, stiffness, model->tendon_damping[tendon], inverse});
        model->tendon_lengthspring[2 * tendon] = model->tendon_lengthspring[2 * tendon + 1] = 0.0;
    }
}

void MujocoBackend::update_ideal_sources() {
    for (const auto &[id, equality] : ideal_sources) {
        const auto &joint = joints.at(id);
        data->eq_active[equality] = ideal_source(joint);
        model->eq_data[equality * mjNEQDATA] = servo_reference(joint).position;
        model->eq_solref[equality * mjNREF] = 2.0 * model->opt.timestep;
        model->eq_solref[equality * mjNREF + 1] = 1.0;
    }
}

// Full computed-torque control: tau = M * qacc_desired + qfrc_bias,
// via mj_mulM (M applied as an operator over the WHOLE system, never
// materialized densely) rather than a single diagonal entry. This
// replaces two bugs at once: (1) data->M is a sparse, per-dof-ROW
// format where dof_Madr[dof] addresses the *start* of that dof's row
// (ancestor dofs first, own diagonal last — see mj_mulM's own row-length
// computation via dof_Madr[j+1]-dof_Madr[j] in engine_derivative.c), not
// the diagonal itself, so a naive M[dof_Madr[dof]] read is only
// coincidentally correct for a dof with no ancestor dofs; (2) even with
// the right diagonal, a single-DOF PD gain has no cross-joint
// compensation, which showed up as steady-state coupling error on the
// cross-backend acceptance test (M8.5). Building one desired-acceleration
// vector over every actuated dof and multiplying by the full mass matrix
// captures cross-joint coupling for free — mj_mulM(qacc_des) naturally
// distributes each dof's desired acceleration through the whole
// articulated system's inertia, not just its own row.
void MujocoBackend::apply_joint_targets() {
    update_ideal_sources();
    // Only a driven joint reads the mass matrix and bias forces, so a world of kinematic bodies and no driven
    // joints never pays for a forward pass here.
    for (const auto joint_id : joint_order)
        if (joints.at(joint_id).target_mode != 0) {
            refresh_derived();
            break;
        }
    if (model->nu > 0)
        std::fill(data->ctrl, data->ctrl + model->nu, 0.0);
    const auto nv = static_cast<std::size_t>(model->nv);
    if (nv == 0)
        return;
    qacc_desired.assign(nv, 0.0);
    commanded.assign(nv, false);
    bias_forces.assign(nv, 0.0);
    m_qacc.assign(nv, 0.0);
    contact_load.assign(nv, 0.0);
    for (const auto joint_id : joint_order) {
        const auto &joint = joints.at(joint_id);
        if (joint.desc.bias_force == 0.0) continue;
        const auto model_id = model_joint_id(joint);
        if (model_id < 0) continue;
        const auto type = model->jnt_type[model_id];
        if (type == mjJNT_HINGE || type == mjJNT_SLIDE)
            bias_forces[static_cast<std::size_t>(model->jnt_dofadr[model_id])] = joint.desc.bias_force;
    }
    const bool has_speed_source = std::any_of(joint_order.begin(), joint_order.end(),
        [&](auto id) { return joints.at(id).target_mode == NKSIM_JOINT_TARGET_FLOW; });
    if (has_speed_source && data->nefc > 0) {
        // A flow source raises pressure to meet contact load, up to its force ceiling.
        // Joint limits, brakes and transmission equalities remain uncompensated.
        std::vector<mjtNum> contact_forces(data->nefc, 0.0);
        for (int row = 0; row < data->nefc; ++row) {
            const auto type = data->efc_type[row];
            if (type == mjCNSTR_CONTACT_FRICTIONLESS || type == mjCNSTR_CONTACT_PYRAMIDAL ||
                type == mjCNSTR_CONTACT_ELLIPTIC)
                contact_forces[row] = data->efc_force[row];
        }
        mj_mulJacTVec(model, data, contact_load.data(), contact_forces.data());
    }

    // Effort-mode joints need no mass matrix at all; apply directly.
    // Position/velocity-mode joints contribute a desired acceleration
    // that mj_mulM below turns into torque through the full inertia.
    for (const auto joint_id : joint_order) {
        auto &joint = joints.at(joint_id);
        if (ideal_source(joint)) continue;
        if (joint.target_mode != NKSIM_JOINT_TARGET_POSITION &&
            joint.target_mode != NKSIM_JOINT_TARGET_VELOCITY &&
            joint.target_mode != NKSIM_JOINT_TARGET_FLOW)
            continue;
        const auto model_id = model_joint_id(joint);
        if (model_id < 0)
            continue;
        const auto type = model->jnt_type[model_id];
        if (type != mjJNT_HINGE && type != mjJNT_SLIDE)
            continue;

        const auto dof = static_cast<std::size_t>(model->jnt_dofadr[model_id]);
        const auto q = data->qpos[model->jnt_qposadr[model_id]];
        const auto qdot = data->qvel[dof];
        commanded[dof] = true;

        switch (joint.target_mode) {
        case NKSIM_JOINT_TARGET_POSITION: {
            constexpr double omega_n = 2.0 * 3.14159265358979323846 * 10.0;
            constexpr double zeta = 1.0;
            // A streamed target is one analytic position/velocity/acceleration
            // sample, just as for a physical hold. Keep the ten-Hz error law;
            // do not create a second, delayed reference by discarding its derivatives.
            const auto reference = joint.reference_duration > 0.0 ? servo_reference(joint)
                : ServoReference{joint.target, 0.0, 0.0};
            qacc_desired[dof] = reference.acceleration + omega_n * omega_n * (reference.position - q)
                + 2.0 * zeta * omega_n * (reference.velocity - qdot);
            break;
        }
        case NKSIM_JOINT_TARGET_VELOCITY: {
            qacc_desired[dof] = velocity_response_rate * (joint.target - qdot);
            break;
        }
        case NKSIM_JOINT_TARGET_FLOW: {
            // Closing the fluid path requests no displacement this substep;
            // the common force ceiling still bounds the stopping effort.
            qacc_desired[dof] = joint.target == 0.0 ? -qdot / model->opt.timestep
                : velocity_response_rate * (joint.target - qdot);
            break;
        }
        }
    }
    generic_coupled_accelerations(qacc_desired);
    servo_inertia_feedforward(bias_forces);
    // A sliding or turning joint no computed-torque target or physical servo drives (an effort-driven
    // or free joint) enters the inverse dynamics with the acceleration the last solve gave it, so a
    // held joint carries what its parent is doing: a drawbar held in a spindle on an accelerating Z.
    // Servo-mapped joints already contribute their planned reference via servo_inertia_feedforward.
    for (int jnt = 0; jnt < model->njnt; ++jnt) {
        if (model->jnt_type[jnt] != mjJNT_HINGE && model->jnt_type[jnt] != mjJNT_SLIDE) continue;
        const auto dof = static_cast<std::size_t>(model->jnt_dofadr[jnt]);
        if (!commanded[dof] && !generic_mapped[dof] && !servo_mapped[dof]) qacc_desired[dof] = data->qacc[dof];
    }
    mj_mulM(model, data, m_qacc.data(), qacc_desired.data());
    std::fill(generic_effort.begin(), generic_effort.end(), 0.0);
    if (generic_coordinates) {
        generic_coordinates->efforts(m_qacc, generic_limits, generic_effort);
    }

    for (const auto joint_id : joint_order) {
        auto &joint = joints.at(joint_id);
        // A plain joint-space PD with feedforward, the law a motor driver
        // runs: force = kp (target - q) + kd (velocity - qdot) + ff, as
        // gain kp on ctrl = target with an affine bias [kd v + ff, -kp, -kd].
        // Outside servo mode every term is zero, so it exerts nothing.
        const auto servo = joint.model_servo;
        if (servo >= 0) {
            const auto limit = joint.target_max_force != 0.0
                ? joint.target_max_force : joint.desc.max_force;
            const bool servoing = !ideal && joint.target_mode == NKSIM_JOINT_TARGET_SERVO && limit >= 0.0;
            auto *servo_gain = model->actuator_gainprm + mjNGAIN * servo;
            auto *servo_bias = model->actuator_biasprm + mjNBIAS * servo;
            // The discrete integrator holds the joint to its reference at the end of the step; the one at the start
            // would leave a moving joint a step's travel behind.
            auto reference = servo_reference(joint, discrete() ? model->opt.timestep : 0.0);
            // Its step travels at one velocity, so what keeps the joint on a streamed reference is the reference's
            // mean velocity over the step. The one at the end would have the damper pull an accelerating joint off.
            if (discrete() && joint.reference_duration > 0.0)
                reference.velocity = (reference.position - servo_reference(joint).position) / model->opt.timestep;
            const int native_joint = model_joint_id(joint);
            const double inertia_effort = native_joint >= 0
                ? servo_effort[model->jnt_dofadr[native_joint]] : 0.0;
            servo_gain[0] = servoing ? joint.target_stiffness : 0.0;
            servo_bias[0] = servoing
                ? joint.target_damping * reference.velocity + joint.target_feedforward
                    + inertia_effort : 0.0;
            servo_bias[1] = servoing ? -joint.target_stiffness : 0.0;
            servo_bias[2] = servoing ? -joint.target_damping : 0.0;
            data->ctrl[servo] = servoing ? reference.position : 0.0;
            // Every mode clamps to this same bound, so a joint-level clamp
            // changes nothing for the motor's already-clamped torque.
            const auto joint_model = model_joint_id(joint);
            // MuJoCo's implicit derivative recognises actuator force saturation. A
            // joint-only clamp leaves the full damping derivative active after saturation.
            model->actuator_forcelimited[servo] = limit > 0.0 ? 1 : 0;
            model->actuator_forcerange[2 * servo] = limit > 0.0 ? -limit : 0.0;
            model->actuator_forcerange[2 * servo + 1] = limit > 0.0 ? limit : 0.0;
            if (joint_model >= 0) {
                // The clamp bounds the joint's summed actuator force; a bias force is on top of the motor's share.
                const double offset = joint.desc.bias_force;
                model->jnt_actfrclimited[joint_model] = limit > 0.0 ? 1 : 0;
                model->jnt_actfrcrange[2 * joint_model] = limit > 0.0 ? offset - limit : 0.0;
                model->jnt_actfrcrange[2 * joint_model + 1] = limit > 0.0 ? offset + limit : 0.0;
            }
        }
        if (joint.target_mode == 0)
            continue;
        const auto model_id = model_joint_id(joint);
        if (model_id < 0)
            continue;
        const auto type = model->jnt_type[model_id];
        if (type != mjJNT_HINGE && type != mjJNT_SLIDE)
            continue;
        const auto actuator = joint.model_motor;
        if (actuator < 0)
            continue;

        const auto dof = static_cast<std::size_t>(model->jnt_dofadr[model_id]);
        // The motor supplies what gravity and the velocity terms need less what the joint's bias force already gives.
        const auto bias = data->qfrc_bias[dof] - joint.desc.bias_force;

        double torque = 0.0;
        switch (joint.target_mode) {
        case NKSIM_JOINT_TARGET_POSITION:
        case NKSIM_JOINT_TARGET_VELOCITY:
            torque = ideal_source(joint) ? 0.0
                : (generic_actuated[dof] ? generic_effort[dof] + bias_effort[dof] : m_qacc[dof] + bias) + servo_effort[dof];
            break;
        case NKSIM_JOINT_TARGET_FLOW:
            torque = m_qacc[dof] + bias - contact_load[dof];
            break;
        case NKSIM_JOINT_TARGET_SERVO:
            break; // The servo actuator below applies it.
        case NKSIM_JOINT_TARGET_EFFORT:
        default:
            torque = joint.target;
            break;
        }

        const auto max_force = joint.target_max_force != 0.0
            ? joint.target_max_force : joint.desc.max_force;
        if (max_force < 0.0) torque = 0.0;
        else if (max_force > 0.0) {
            if (torque > max_force) torque = max_force;
            if (torque < -max_force) torque = -max_force;
        }
        data->ctrl[actuator] = torque;
    }
}

} // namespace nksim_mujoco
