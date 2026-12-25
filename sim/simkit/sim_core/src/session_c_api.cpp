#include "session_internal.hpp"

#include <algorithm>
#include <cmath>
#include <memory>
#include <utility>

extern "C" {

nksim_result NKSIM_CALL nksim_session_create(const nksim_session_desc *desc,
                                             nksim_session *out_session) {
    if (!desc || !out_session || !nksim::valid_struct_size(desc->struct_size, sizeof(*desc)) ||
        desc->scene == 0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_session = 0;
    const auto world = nksim::resolve_world(desc->world);
    if (!world) return NKSIM_ERROR_INVALID_HANDLE;
    const auto handle = nksim::session_detail::sessions().store(
        std::make_shared<nksim::session_detail::Session>(
            desc->scene, desc->world, world->desc(), world->model_layers()));
    if (handle == 0) return NKSIM_ERROR_OUT_OF_MEMORY;
    *out_session = handle;
    return NKSIM_OK;
}

void NKSIM_CALL nksim_session_destroy(nksim_session session) {
    // Stopping first joins the owner loop, so the last reference is never
    // released on it; the session is freed when the last in-flight call returns.
    if (const auto value = nksim::session_detail::sessions().take(session)) value->stop();
}

#define NKSIM_SESSION_OR_FAIL(name)                                    \
    const auto name = nksim::session_detail::sessions().get(session); \
    if (!name) return NKSIM_ERROR_INVALID_HANDLE

nksim_result NKSIM_CALL nksim_session_get_status(nksim_session session,
                                                 nksim_session_status *out_status) {
    if (!out_status || !nksim::valid_struct_size(out_status->struct_size, sizeof(*out_status)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->status(*out_status);
}

nksim_result NKSIM_CALL nksim_session_step(nksim_session session, uint64_t owner_time_ns,
                                           nksim_clock *out_clock) {
    if (out_clock && !nksim::valid_struct_size(out_clock->struct_size, sizeof(*out_clock)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->step(owner_time_ns, out_clock);
}

nksim_result NKSIM_CALL nksim_session_step_paced(nksim_session session, nksim_clock *out_clock) {
    if (out_clock && !nksim::valid_struct_size(out_clock->struct_size, sizeof(*out_clock)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->step_paced(out_clock);
}

nksim_result NKSIM_CALL nksim_session_due_ticks(nksim_session session, uint64_t elapsed_ns,
                                                uint32_t max_ticks, uint32_t *out_ticks) {
    if (!out_ticks) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_ticks = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->due_ticks(elapsed_ns, max_ticks, *out_ticks);
}

nksim_result NKSIM_CALL nksim_session_start(nksim_session session) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->start();
}

nksim_result NKSIM_CALL nksim_session_stop(nksim_session session) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->stop();
}

nksim_result NKSIM_CALL nksim_session_reset(nksim_session session) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->reset();
}

nksim_result NKSIM_CALL nksim_session_create_object(nksim_session session,
                                                    const nksim_object_desc *desc,
                                                    nksim_object *out_object) {
    if (!desc || !out_object || !nksim::valid_struct_size(desc->struct_size, sizeof(*desc)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_object = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->create_object(*desc, *out_object);
}

nksim_result NKSIM_CALL nksim_session_create_convex_object(nksim_session session,
    const nksim_object_desc *desc, const double *vertices, uint32_t coordinate_count,
    nksim_object *out_object) {
    if (!desc || !out_object || !nksim::valid_struct_size(desc->struct_size, sizeof(*desc)) ||
        desc->shape.type != NKSIM_SHAPE_CONVEX) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_object = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->create_object(*desc, *out_object, vertices, coordinate_count);
}

nksim_result NKSIM_CALL nksim_session_create_compound_convex_object(nksim_session session,
    const nksim_object_desc *desc, const double *vertices, uint32_t coordinate_count,
    const uint32_t *piece_counts, uint32_t piece_count, nksim_object *out_object) {
    if (!desc || !out_object || !nksim::valid_struct_size(desc->struct_size, sizeof(*desc)) ||
        desc->shape.type != NKSIM_SHAPE_COMPOUND) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_object = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->create_object(*desc, *out_object, vertices, coordinate_count, piece_counts, piece_count);
}

nksim_result NKSIM_CALL nksim_session_reconfigure_object(
    nksim_session session, nksim_object object, const nksim_object_desc *desc,
    const double *vertices, uint32_t coordinate_count,
    const uint32_t *piece_counts, uint32_t piece_count) {
    if (!desc || !nksim::valid_struct_size(desc->struct_size, sizeof(*desc)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->reconfigure_object(object, *desc, vertices, coordinate_count,
                                     piece_counts, piece_count);
}

nksim_result NKSIM_CALL nksim_session_destroy_object(nksim_session session, nksim_object object) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->destroy_object(object);
}

nksim_result NKSIM_CALL nksim_session_create_fixed_joint(nksim_session session,
    nksim_object parent, nksim_object child, nksim_joint *out_joint) {
    if (!out_joint) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_joint = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->create_fixed_joint(parent, child, *out_joint);
}

nksim_result NKSIM_CALL nksim_session_destroy_fixed_joint(nksim_session session, nksim_joint joint) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->destroy_fixed_joint(joint);
}

nksim_result NKSIM_CALL nksim_session_create_measured_fixed_joint(nksim_session session,
    nksim_object parent, nksim_object child, nksim_joint *out_joint) {
    if (!out_joint) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_joint = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->create_fixed_joint(parent, child, *out_joint, true);
}

nksim_result NKSIM_CALL nksim_session_teleport_object(nksim_session session, nksim_object object,
                                                      const nksim_pose *pose) {
    if (!pose) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->teleport_object(object, *pose);
}

nksim_result NKSIM_CALL nksim_session_drive_object(nksim_session session, nksim_object object,
                                                   const nksim_pose *pose) {
    if (!pose) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->drive_object(object, *pose);
}

nksim_result NKSIM_CALL nksim_session_hold_object(nksim_session session, nksim_object object,
                                                  nksim_body carrier, const nksim_pose *offset) {
    if (!offset) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->hold_object(object, carrier, *offset);
}

nksim_result NKSIM_CALL nksim_session_release_object(nksim_session session,
                                                     nksim_object object) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->release_object(object);
}

nksim_result NKSIM_CALL nksim_session_get_object_carrier(nksim_session session,
                                                         nksim_object object,
                                                         nksim_body *out_carrier) {
    if (!out_carrier) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->object_carrier(object, *out_carrier);
}

nksim_result NKSIM_CALL nksim_session_get_object_body(nksim_session session, nksim_object object,
                                                      nksim_body *out_body) {
    if (!out_body) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->object_body(object, *out_body);
}

nksim_result NKSIM_CALL nksim_session_set_object_mass(nksim_session session, nksim_object object,
                                                      double mass) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->set_object_mass(object, mass);
}

nksim_result NKSIM_CALL nksim_session_get_body_pose(nksim_session session, nksim_body body,
                                                    nksim_pose *out_pose) {
    if (!out_pose || out_pose->struct_size < sizeof(*out_pose)) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    nksim_body_state state{}; state.struct_size = sizeof(state);
    const auto result = value->body_state(body, state);
    if (result != NKSIM_OK) return result;
    std::copy_n(state.position, 3, out_pose->position);
    std::copy_n(state.rotation, 4, out_pose->rotation);
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_session_exclude_body_pair(nksim_session session,
                                                        nksim_body first, nksim_body second) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->exclude_body_pair(first, second);
}

nksim_result NKSIM_CALL nksim_session_find_object(nksim_session session, nksim_body body,
                                                  nksim_object *out_object) {
    if (!out_object) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->find_object(body, *out_object);
}

nksim_result NKSIM_CALL nksim_session_create_actor(nksim_session session,
                                                   const nksim_actor_part *parts,
                                                   uint32_t part_count, nksim_actor *out_actor) {
    if (!out_actor) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_actor = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->create_actor(parts, part_count, *out_actor);
}

nksim_result NKSIM_CALL nksim_session_destroy_actor(nksim_session session, nksim_actor actor) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->destroy_actor(actor);
}

nksim_result NKSIM_CALL nksim_session_push_actor_keyframe(nksim_session session, nksim_actor actor,
                                                          double time, const nksim_pose *poses,
                                                          uint32_t pose_count) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->push_keyframe(actor, time, poses, pose_count);
}

nksim_result NKSIM_CALL nksim_session_get_actor_body(nksim_session session, nksim_actor actor,
                                                     uint32_t part, nksim_body *out_body) {
    if (!out_body) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->actor_body(actor, part, *out_body);
}

nksim_result NKSIM_CALL nksim_session_raycast(nksim_session session, const nksim_ray *ray,
                                              double *out_distance) {
    if (!ray || !out_distance || !nksim::valid_struct_size(ray->struct_size, sizeof(*ray)) ||
        !(ray->max_distance >= 0.0))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->raycast(ray->origin, ray->direction, ray->max_distance, *out_distance);
}

nksim_result NKSIM_CALL nksim_session_overlap_free_objects(nksim_session session,
                                                          const nksim_pose *pose,
                                                          const double half_extents[3],
                                                          uint32_t *out_present) {
    if (!pose || !half_extents || !out_present ||
        !nksim::valid_struct_size(pose->struct_size, sizeof(*pose)) ||
        !nksim::session_detail::valid_pose(*pose))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    for (int axis = 0; axis < 3; ++axis)
        if (!std::isfinite(half_extents[axis]) || half_extents[axis] <= 0.0)
            return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->overlap_free_objects(*pose, half_extents, *out_present);
}

nksim_result NKSIM_CALL nksim_session_object_overlaps_volume(nksim_session session,
    nksim_object object, const nksim_pose *pose, double half_extent_x, double half_extent_y,
    double half_extent_z, uint32_t *out_overlaps) {
    if (!pose || !out_overlaps) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    const double half_extents[3] = {half_extent_x, half_extent_y, half_extent_z};
    return value->object_overlaps_volume(object, *pose, half_extents, *out_overlaps, false);
}

nksim_result NKSIM_CALL nksim_session_object_overlaps_volume_any(nksim_session session,
    nksim_object object, const nksim_pose *pose, double half_extent_x, double half_extent_y,
    double half_extent_z, uint32_t *out_overlaps) {
    if (!pose || !out_overlaps) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    const double half_extents[3] = {half_extent_x, half_extent_y, half_extent_z};
    return value->object_overlaps_volume(object, *pose, half_extents, *out_overlaps, true);
}

nksim_result NKSIM_CALL nksim_session_capture(nksim_session session, nksim_frame *out_frame) {
    if (!out_frame) return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_frame = 0;
    NKSIM_SESSION_OR_FAIL(value);
    std::shared_ptr<nksim::session_detail::Frame> frame;
    const auto result = value->capture(frame);
    if (result != NKSIM_OK) return result;
    const auto handle = nksim::session_detail::frames().store(std::move(frame));
    if (handle == 0) return NKSIM_ERROR_OUT_OF_MEMORY;
    *out_frame = handle;
    return NKSIM_OK;
}

void NKSIM_CALL nksim_frame_destroy(nksim_frame frame) {
    (void)nksim::session_detail::frames().take(frame);
}

nksim_result NKSIM_CALL nksim_frame_get_clock(nksim_frame frame, nksim_clock *out_clock) {
    if (!out_clock || !nksim::valid_struct_size(out_clock->struct_size, sizeof(*out_clock)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::session_detail::frames().get(frame);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    out_clock->step_index = value->clock.step_index;
    out_clock->time = value->clock.time;
    out_clock->fixed_timestep = value->clock.fixed_timestep;
    return NKSIM_OK;
}

nksim_result NKSIM_CALL nksim_frame_get_contact_count(nksim_frame frame, uint64_t *out_count) {
    if (!out_count) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::session_detail::frames().get(frame);
    return value ? nksim_snapshot_get_contact_count(value->snapshot, out_count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_frame_get_contact(nksim_frame frame, uint64_t index, nksim_contact *out_contact) {
    const auto value = nksim::session_detail::frames().get(frame);
    return value ? nksim_snapshot_get_contact(value->snapshot, index, out_contact) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_CALL nksim_frame_get_body_state(nksim_frame frame, nksim_body body,
                                                   nksim_body_state *out_state) {
    if (!out_state || !nksim::valid_struct_size(out_state->struct_size, sizeof(*out_state)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::session_detail::frames().get(frame);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    const auto found = value->bodies.find(body);
    if (found == value->bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
    *out_state = found->second;
    return NKSIM_OK;
}

namespace {
nksim_result frame_body_pose(const nksim::session_detail::Frame &frame, nksim_body body,
                             nksim_pose &out) {
    if (!nksim::valid_struct_size(out.struct_size, sizeof(out)))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto found = frame.bodies.find(body);
    if (found == frame.bodies.end()) return NKSIM_ERROR_INVALID_HANDLE;
    std::copy_n(found->second.position, 3, out.position);
    std::copy_n(found->second.rotation, 4, out.rotation);
    return NKSIM_OK;
}
} // namespace

nksim_result NKSIM_CALL nksim_frame_get_object_pose(nksim_frame frame, nksim_object object,
                                                    nksim_pose *out_pose) {
    if (!out_pose) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::session_detail::frames().get(frame);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    const auto found = value->objects.find(object);
    if (found == value->objects.end()) return NKSIM_ERROR_INVALID_HANDLE;
    return frame_body_pose(*value, found->second, *out_pose);
}

nksim_result NKSIM_CALL nksim_frame_get_actor_pose(nksim_frame frame, nksim_actor actor,
                                                   uint32_t part, nksim_pose *out_pose) {
    if (!out_pose) return NKSIM_ERROR_INVALID_ARGUMENT;
    const auto value = nksim::session_detail::frames().get(frame);
    if (!value) return NKSIM_ERROR_INVALID_HANDLE;
    const auto found = value->actors.find(actor);
    if (found == value->actors.end()) return NKSIM_ERROR_INVALID_HANDLE;
    if (part >= found->second.size()) return NKSIM_ERROR_INVALID_ARGUMENT;
    return frame_body_pose(*value, found->second[part], *out_pose);
}

nksim_snapshot NKSIM_CALL nksim_frame_snapshot(nksim_frame frame) {
    const auto value = nksim::session_detail::frames().get(frame);
    return value ? value->snapshot : 0;
}

nksim_result NKSIM_CALL nksim_session_add_participant(nksim_session session,
                                                      const nksim_participant_desc *desc,
                                                      nksim_participant *out_participant) {
    if (!desc || !out_participant || desc->struct_size < sizeof(*desc))
        return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_participant = 0;
    NKSIM_SESSION_OR_FAIL(value);
    return value->add_participant(*desc, *out_participant);
}

nksim_result NKSIM_CALL nksim_session_remove_participant(nksim_session session,
                                                         nksim_participant participant) {
    NKSIM_SESSION_OR_FAIL(value);
    return value->remove_participant(participant);
}

void NKSIM_CALL nksim_session_lock(nksim_session session) {
    if (const auto value = nksim::session_detail::sessions().get(session)) value->mutex.lock();
}

void NKSIM_CALL nksim_session_unlock(nksim_session session) {
    if (const auto value = nksim::session_detail::sessions().get(session)) value->mutex.unlock();
}

nksim_result NKSIM_CALL nksim_session_get_world(nksim_session session, nksim_world *out_world) {
    if (!out_world) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->world(*out_world);
}

nksim_result NKSIM_CALL nksim_session_get_scene(nksim_session session, nkscene_scene *out_scene) {
    if (!out_scene) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    *out_scene = value->scene();
    return NKSIM_OK;
}

nksim_snapshot NKSIM_CALL nksim_session_latest_snapshot(nksim_session session) {
    const auto value = nksim::session_detail::sessions().get(session);
    return value ? value->latest_snapshot() : 0;
}

nksim_result NKSIM_CALL nksim_session_get_body_state(nksim_session session, nksim_body body,
                                                     nksim_body_state *out_state) {
    if (!out_state) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->body_state(body, *out_state);
}

nksim_result NKSIM_CALL nksim_session_submit_joint_targets(nksim_session session,
                                                           const nksim_joint_target *targets,
                                                           uint32_t count) {
    if (count != 0 && !targets) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->submit_joint_targets(targets, count);
}

nksim_result NKSIM_CALL nksim_session_submit_brake_outputs(nksim_session session,
    const nksim_brake_output *outputs, uint32_t count) {
    if (count && !outputs) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->submit_brake_outputs(outputs, count);
}

nksim_result NKSIM_CALL nksim_session_submit_forces(nksim_session session,
                                                    const nksim_body_force *forces, uint32_t count) {
    if (count != 0 && !forces) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->submit_forces(forces, count);
}

nksim_result NKSIM_CALL nksim_session_drive_bodies(nksim_session session,
                                                   const nksim_body_state *states, uint32_t count) {
    if (count != 0 && !states) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->drive_bodies(states, count);
}

nksim_result NKSIM_CALL nksim_session_set_body_states(nksim_session session,
                                                      const nksim_body_state *states,
                                                      uint32_t count) {
    if (count != 0 && !states) return NKSIM_ERROR_INVALID_ARGUMENT;
    NKSIM_SESSION_OR_FAIL(value);
    return value->set_body_states(states, count);
}

#undef NKSIM_SESSION_OR_FAIL

} // extern "C"
