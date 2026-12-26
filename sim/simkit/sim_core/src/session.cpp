#include "session_internal.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <map>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <vector>

namespace nksim::session_detail {

void rotate(const double q[4], const double v[3], double out[3], bool inverse) {
    const double x = inverse ? -q[0] : q[0], y = inverse ? -q[1] : q[1],
                 z = inverse ? -q[2] : q[2], w = q[3];
    const double t[3] = {2.0 * (y * v[2] - z * v[1]), 2.0 * (z * v[0] - x * v[2]),
                         2.0 * (x * v[1] - y * v[0])};
    out[0] = v[0] + w * t[0] + y * t[2] - z * t[1];
    out[1] = v[1] + w * t[1] + z * t[0] - x * t[2];
    out[2] = v[2] + w * t[2] + x * t[1] - y * t[0];
}

void multiply(const double a[4], const double b[4], double out[4]) {
    out[0] = a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1];
    out[1] = a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0];
    out[2] = a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3];
    out[3] = a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2];
}

bool valid_pose(const nksim_pose &pose) {
    double norm = 0.0;
    for (const double value : pose.position)
        if (!std::isfinite(value)) return false;
    for (const double value : pose.rotation) {
        if (!std::isfinite(value)) return false;
        norm += value * value;
    }
    return std::abs(norm - 1.0) < 1e-6;
}

nksim_pose make_pose(const double position[3], const double rotation[4]) {
    nksim_pose pose{};
    pose.struct_size = sizeof(pose);
    std::copy_n(position, 3, pose.position);
    std::copy_n(rotation, 4, pose.rotation);
    return pose;
}

// World-frame angular velocity that turns `from` onto `to` in `dt`, the
// shorter way around.
void angular_velocity_between(const double from[4], const double to[4], double dt,
                              double out[3]) {
    const double inverse[4] = {-from[0], -from[1], -from[2], from[3]};
    double relative[4];
    multiply(to, inverse, relative);
    if (relative[3] < 0.0)
        for (double &component : relative) component = -component;
    const double sine = std::sqrt(relative[0] * relative[0] + relative[1] * relative[1] +
                                  relative[2] * relative[2]);
    const double scale = sine > 1e-12 ? 2.0 * std::atan2(sine, relative[3]) / sine : 2.0;
    for (int axis = 0; axis < 3; ++axis) out[axis] = relative[axis] * scale / dt;
}

nksim_pose interpolate(const nksim_pose &a, const nksim_pose &b, double t) {
    nksim_pose result = a;
    for (int axis = 0; axis < 3; ++axis)
        result.position[axis] = a.position[axis] + (b.position[axis] - a.position[axis]) * t;
    double dot = 0.0;
    for (int index = 0; index < 4; ++index) dot += a.rotation[index] * b.rotation[index];
    const double sign = dot < 0.0 ? -1.0 : 1.0;
    dot *= sign;
    double wa = 1.0 - t, wb = t * sign;
    if (dot < 0.9995) {
        const double angle = std::acos(std::min(dot, 1.0));
        const double sine = std::sin(angle);
        wa = std::sin((1.0 - t) * angle) / sine;
        wb = std::sin(t * angle) / sine * sign;
    }
    double norm = 0.0;
    for (int index = 0; index < 4; ++index) {
        result.rotation[index] = a.rotation[index] * wa + b.rotation[index] * wb;
        norm += result.rotation[index] * result.rotation[index];
    }
    norm = std::sqrt(norm);
    for (double &component : result.rotation) component /= norm;
    return result;
}

nkscene_transform scene_transform(const nksim_pose &pose) {
    nkscene_transform transform{};
    for (int column = 0; column < 3; ++column) {
        double axis[3]{};
        axis[column] = 1.0;
        double rotated[3];
        rotate(pose.rotation, axis, rotated);
        for (int row = 0; row < 3; ++row)
            transform.matrix[column * 4 + row] = static_cast<float>(rotated[row]);
    }
    for (int axis = 0; axis < 3; ++axis)
        transform.matrix[12 + axis] = static_cast<float>(pose.position[axis]);
    transform.matrix[15] = 1.0f;
    return transform;
}

bool valid_shape(const nksim_shape_desc &shape) {
    switch (shape.type) {
    case NKSIM_SHAPE_BOX:
        return shape.parameters[0] > 0.0 && shape.parameters[1] > 0.0 &&
            shape.parameters[2] > 0.0 && std::isfinite(shape.parameters[0]) &&
            std::isfinite(shape.parameters[1]) && std::isfinite(shape.parameters[2]);
    case NKSIM_SHAPE_SPHERE:
        return std::isfinite(shape.parameters[0]) && shape.parameters[0] > 0.0;
    case NKSIM_SHAPE_CAPSULE:
    case NKSIM_SHAPE_CYLINDER:
        return std::isfinite(shape.parameters[0]) && std::isfinite(shape.parameters[1]) &&
            shape.parameters[0] > 0.0 && shape.parameters[1] > 0.0;
    case NKSIM_SHAPE_PLANE: {
        const double length = std::sqrt(shape.parameters[0] * shape.parameters[0] +
            shape.parameters[1] * shape.parameters[1] + shape.parameters[2] * shape.parameters[2]);
        return std::isfinite(length) && length > 0.0 && std::isfinite(shape.parameters[3]);
    }
    default:
        return false;
    }
}

std::uint64_t monotonic_now_ns() {
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

Session::Session(nkscene_scene scene, nksim_world world, const nksim_world_desc &desc,
                 std::uint32_t model_layers)
    : scene_(scene), world_(world), fidelity_(desc.fidelity),
      model_layers_(model_layers), fixed_timestep_(desc.fixed_timestep),
      period_(static_cast<std::int64_t>(desc.fixed_timestep * 1'000'000'000.0)) {
    std::copy_n(desc.gravity, 3, gravity_);
}

Session::~Session() { destroy(); }

nksim_result Session::status(nksim_session_status &out) {
    std::lock_guard lock(mutex);
    out.running = running_ ? 1u : 0u;
    out.hosted = host_ != 0 ? 1u : 0u;
    out.sealed = sealed_ ? 1u : 0u;
    out.step_index = step_index_;
    out.simulation_time = simulation_time_;
    out.fixed_timestep = fixed_timestep_;
    out.fidelity = fidelity_;
    out.model_layers = model_layers_;
    std::copy_n(gravity_, 3, out.gravity);
    return NKSIM_OK;
}

nksim_result Session::step(std::uint64_t owner_time_ns, nksim_clock *out_clock) {
    return step_with(owner_time_ns, false, out_clock);
}

nksim_result Session::step_paced(nksim_clock *out_clock) {
    return step_with(monotonic_now_ns(), true, out_clock);
}

nksim_result Session::due_ticks(std::uint64_t elapsed_ns, std::uint32_t max_ticks,
                                std::uint32_t &out) {
    std::lock_guard lock(mutex);
    out = 0;
    if (running_) return NKSIM_ERROR_INVALID_STATE;
    const auto period = static_cast<std::uint64_t>(period_.count());
    pace_ns_ += elapsed_ns;
    const auto due = pace_ns_ / period;
    if (due > max_ticks) {
        out = max_ticks;
        pace_ns_ = 0;
    } else {
        out = static_cast<std::uint32_t>(due);
        pace_ns_ -= due * period;
    }
    return NKSIM_OK;
}

nksim_result Session::step_with(std::uint64_t owner_time_ns, bool realtime,
                                nksim_clock *out_clock) {
    std::lock_guard lock(mutex);
    if (running_) return NKSIM_ERROR_INVALID_STATE;
    const auto result = tick(owner_time_ns, realtime);
    if (result == NKSIM_OK && out_clock) {
        out_clock->step_index = step_index_;
        out_clock->time = simulation_time_;
        out_clock->fixed_timestep = fixed_timestep_;
    }
    return result;
}

nksim_result Session::start() {
    std::lock_guard lock(mutex);
    if (running_) return NKSIM_ERROR_INVALID_STATE;
#if defined(__EMSCRIPTEN__) && !defined(__EMSCRIPTEN_PTHREADS__)
    // Running on its own needs a worker thread; without threads the owner steps the session.
    return NKSIM_ERROR_UNSUPPORTED;
#endif
    const auto hosted = ensure_host();
    if (hosted != NKSIM_OK) return hosted;
    sealed_ = true;
    pace_ns_ = 0;
    {
        std::lock_guard state(state_mutex_);
        running_ = true;
        stopping_ = false;
    }
    worker_ = std::thread([this] { run(); });
    return NKSIM_OK;
}

nksim_result Session::stop() {
    {
        std::lock_guard state(state_mutex_);
        if (running_) stopping_ = true;
    }
    if (worker_.joinable()) worker_.join();
    std::lock_guard lock(mutex);
    {
        std::lock_guard state(state_mutex_);
        running_ = false;
        stopping_ = false;
    }
    const auto result = release_host();
    if (result == NKSIM_OK)
        if (const auto world = nksim::resolve_world(world_)) world->claim_thread();
    return result;
}

nksim_result Session::reset() {
    std::lock_guard lock(mutex);
    if (running_) return NKSIM_ERROR_INVALID_STATE;
    auto result = release_host();
    if (result != NKSIM_OK) return result;
    // Runtime fastenings belong to the completed run, unlike authored rigid trees.
    for (auto it = measured_fixed_offsets_.begin(); it != measured_fixed_offsets_.end();) {
        nksim_joint_destroy(world_, it->first);
        fixed_joints_.erase(it->first);
        it = measured_fixed_offsets_.erase(it);
    }
    for (auto &[id, object] : objects_) {
        if (object.carrier == 0) continue;
        result = nksim::resolve_world(world_)->set_body_motion_type(
            object.part.body, NKSIM_MOTION_DYNAMIC);
        if (result != NKSIM_OK) return result;
        object.carrier = 0;
    }
    if ((result = nksim_world_reset(world_)) != NKSIM_OK) return result;
    step_index_ = 0;
    simulation_time_ = 0.0;
    pace_ns_ = 0;
    for (auto &[id, object] : objects_) {
        bool rigid_child = false;
        for (const auto &[joint, pair] : fixed_joints_)
            if (pair.second == id) { rigid_child = true; break; }
        if (!rigid_child && (result = place(object.part, object.part.initial, object.motion_type)) != NKSIM_OK)
            return result;
    }
    // A rigid child's pose is derived from its root, not independently reset.
    for (const auto &[joint, pair] : fixed_joints_) {
        auto &part = objects_.at(pair.second).part;
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        if ((result = nksim_body_get_state(world_, part.body, &state)) != NKSIM_OK) return result;
        part.pose = part.tick_pose = make_pose(state.position, state.rotation);
    }
    for (auto &[id, actor] : actors_) {
        actor.keyframes.clear();
        for (auto &part : actor.parts)
            if ((result = place(part, part.initial, NKSIM_MOTION_KINEMATIC)) != NKSIM_OK)
                return result;
    }
    for (auto &[id, participant] : participants_)
        if (participant.reset && (result = participant.reset(participant.user)) != NKSIM_OK)
            return result;
    return NKSIM_OK;
}

nksim_result Session::capture(std::shared_ptr<Frame> &out) {
    std::lock_guard lock(mutex);
    auto frame = std::make_shared<Frame>();
    const auto result = host_ != 0 ? nksim_host_get_snapshot(host_, &frame->snapshot)
                                   : nksim_world_snapshot(world_, &frame->snapshot);
    if (result != NKSIM_OK) return result;
    frame->clock.struct_size = sizeof(frame->clock);
    frame->clock.step_index = step_index_;
    frame->clock.time = simulation_time_;
    frame->clock.fixed_timestep = fixed_timestep_;
    const auto read = read_snapshot(frame->snapshot, frame->bodies);
    if (read != NKSIM_OK) return read;
    for (const auto &[id, object] : objects_) frame->objects.emplace(id, object.part.body);
    for (const auto &[id, actor] : actors_) {
        auto &bodies = frame->actors[id];
        for (const auto &part : actor.parts) bodies.push_back(part.body);
    }
    out = std::move(frame);
    return NKSIM_OK;
}

nksim_result Session::add_participant(const nksim_participant_desc &desc,
                                      nksim_participant &out) {
    std::lock_guard lock(mutex);
    out = next_participant_++;
    participants_.emplace(out, desc);
    return NKSIM_OK;
}

nksim_result Session::remove_participant(nksim_participant id) {
    std::lock_guard lock(mutex);
    return participants_.erase(id) != 0 ? NKSIM_OK : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result Session::world(nksim_world &out) {
    std::lock_guard lock(mutex);
    if (host_ != 0) return NKSIM_ERROR_INVALID_STATE;
    out = world_;
    return NKSIM_OK;
}

nksim_snapshot Session::latest_snapshot() {
    std::lock_guard lock(mutex);
    return snapshot_;
}

nksim_result Session::body_state(nksim_body body, nksim_body_state &out) {
    std::lock_guard lock(mutex);
    if (host_ == 0) return nksim_body_get_state(world_, body, &out);
    const auto found = latest_.find(body);
    if (found == latest_.end()) return NKSIM_ERROR_INVALID_HANDLE;
    out = found->second;
    return NKSIM_OK;
}

nksim_result Session::submit_joint_targets(const nksim_joint_target *targets, uint32_t count) {
    std::lock_guard lock(mutex);
    if (count == 0) return NKSIM_OK;
    return host_ != 0 ? nksim_host_submit_joint_targets(host_, targets, count)
                      : nksim_world_set_joint_targets(world_, targets, count);
}

nksim_result Session::submit_brake_outputs(const nksim_brake_output *outputs, uint32_t count) {
    std::lock_guard lock(mutex);
    if (count == 0) return NKSIM_OK;
    return host_ != 0 ? nksim_host_submit_brake_outputs(host_, outputs, count)
                      : nksim_world_set_brake_outputs(world_, outputs, count);
}

nksim_result Session::submit_forces(const nksim_body_force *forces, uint32_t count) {
    std::lock_guard lock(mutex);
    if (count == 0) return NKSIM_OK;
    return host_ != 0 ? nksim_host_submit_forces(host_, forces, count)
                      : nksim_world_apply_forces(world_, forces, count);
}

nksim_result Session::drive_bodies(const nksim_body_state *states, uint32_t count) {
    std::lock_guard lock(mutex);
    if (count == 0) return NKSIM_OK;
    if (host_ != 0) return nksim_host_submit_body_drives(host_, states, count);
    for (uint32_t index = 0; index < count; ++index)
        if (const auto result = nksim_body_drive(world_, states[index].body, &states[index]);
            result != NKSIM_OK)
            return result;
    return NKSIM_OK;
}

nksim_result Session::set_body_states(const nksim_body_state *states, uint32_t count) {
    std::lock_guard lock(mutex);
    if (count == 0) return NKSIM_OK;
    if (host_ != 0) return nksim_host_submit_body_states(host_, states, count);
    for (uint32_t index = 0; index < count; ++index)
        if (const auto result = nksim_body_set_state(world_, states[index].body, &states[index]);
            result != NKSIM_OK)
            return result;
    return NKSIM_OK;
}

nksim_result Session::tick(std::uint64_t owner_time_ns, bool realtime) {
    const auto hosted = ensure_host();
    if (hosted != NKSIM_OK) return hosted;
    sealed_ = true;
    nksim_tick info{};
    info.struct_size = sizeof(info);
    info.step_index = step_index_ + 1;
    info.simulation_time = static_cast<double>(step_index_ + 1) * fixed_timestep_;
    info.fixed_timestep = fixed_timestep_;
    // Manual callers may omit their clock. Resolve it once so prepare,
    // submit and publish observe the same owner time.
    info.owner_time_ns = owner_time_ns != 0 ? owner_time_ns
        : info.step_index * static_cast<uint64_t>(std::llround(fixed_timestep_ * 1e9));
    info.realtime = realtime ? 1u : 0u;
    // Iterate a copy so a callback may add or remove participants.
    const auto participants = participants_;
    for (const auto &[id, participant] : participants) {
        if (!participant.prepare) continue;
        const auto prepared = participant.prepare(participant.user, &info);
        if (prepared != NKSIM_OK) {
            for (const auto &[other, discarded] : participants)
                if (discarded.discard) discarded.discard(discarded.user);
            return realtime ? NKSIM_OK : prepared;
        }
    }
    for (const auto &[id, participant] : participants)
        if (participant.submit)
            if (const auto result = participant.submit(participant.user, &info);
                result != NKSIM_OK)
                return result;
    auto result = advance_actors(info.simulation_time);
    if (result != NKSIM_OK) return result;
    if ((result = advance_held_objects()) != NKSIM_OK) return result;
    nksim_step_result stepped{};
    stepped.struct_size = sizeof(stepped);
    if ((result = nksim_host_step(host_, &stepped)) != NKSIM_OK) return result;
    if (stepped.scene_changes != 0) nkscene_change_set_destroy(stepped.scene_changes);
    if ((result = refresh_snapshot()) != NKSIM_OK) return result;
    step_index_ = stepped.step_index;
    simulation_time_ = stepped.simulation_time;
    for (auto &[id, object] : objects_) object.part.tick_pose = object.part.pose;
    for (auto &[id, actor] : actors_)
        for (auto &part : actor.parts) part.tick_pose = part.pose;
    for (const auto &[id, participant] : participants)
        if (participant.publish)
            if ((result = participant.publish(participant.user, &info)) != NKSIM_OK)
                return result;
    return NKSIM_OK;
}

void Session::run() {
    auto next_tick = std::chrono::steady_clock::now();
    for (;;) {
        {
            std::lock_guard state(state_mutex_);
            if (stopping_) break;
        }
        next_tick += period_;
        {
            std::lock_guard lock(mutex);
            // A failed tick leaves the loop; participants record their
            // own faults and the owner stops the session.
            if (tick(monotonic_now_ns(), true) != NKSIM_OK) break;
        }
        std::this_thread::sleep_until(next_tick);
    }
}

// Moves every actor part to its trajectory pose at `time`.
nksim_result Session::advance_actors(double time) {
    for (auto &[id, actor] : actors_) {
        auto &keys = actor.keyframes;
        if (keys.empty()) continue;
        while (keys.size() >= 2 && keys[1].time <= time) keys.pop_front();
        std::vector<nksim_pose> poses = keys.front().poses;
        if (keys.size() >= 2 && time > keys[0].time) {
            const double t = (time - keys[0].time) / (keys[1].time - keys[0].time);
            for (std::size_t part = 0; part < poses.size(); ++part)
                poses[part] = interpolate(keys[0].poses[part], keys[1].poses[part], t);
        }
        std::vector<Part *> parts;
        for (auto &part : actor.parts) parts.push_back(&part);
        const auto result = drive_parts(parts.data(), poses.data(),
                                        static_cast<uint32_t>(parts.size()));
        if (result != NKSIM_OK) return result;
    }
    return NKSIM_OK;
}

nksim_pose Session::compose_pose(const nksim_pose &parent, const nksim_pose &local) {
    auto result = parent;
    double displacement[3]{};
    rotate(parent.rotation, local.position, displacement);
    for (int axis = 0; axis < 3; ++axis) result.position[axis] += displacement[axis];
    multiply(parent.rotation, local.rotation, result.rotation);
    return result;
}

nksim_result Session::planned_carrier_pose(nksim_body carrier,
        std::map<nksim_object, nksim_pose> &targets, nksim_pose &out) {
    for (const auto &[id, object] : objects_)
        if (object.part.body == carrier) return planned_object_pose(id, targets, out);
    for (const auto &[id, actor] : actors_)
        for (const auto &part : actor.parts)
            if (part.body == carrier) { out = part.pose; return NKSIM_OK; }
    nksim_body_state state{}; state.struct_size = sizeof(state);
    const auto result = body_state(carrier, state);
    if (result == NKSIM_OK) out = make_pose(state.position, state.rotation);
    return result;
}

// Resolve the acyclic motion-owner graph before submitting any drives. Own
// carriers use this tick's target; unrelated dynamic carriers use measured state.
nksim_result Session::planned_object_pose(nksim_object id,
        std::map<nksim_object, nksim_pose> &targets, nksim_pose &out) {
    const auto cached = targets.find(id);
    if (cached != targets.end()) { out = cached->second; return NKSIM_OK; }
    const auto &object = objects_.at(id);
    if (object.carrier != 0) {
        nksim_pose carrier{};
        const auto result = planned_carrier_pose(object.carrier, targets, carrier);
        if (result != NKSIM_OK) return result;
        out = compose_pose(carrier, object.offset);
    } else {
        nksim_object parent = 0;
        nksim_joint rigid_joint = 0;
        for (const auto &[joint, pair] : fixed_joints_)
            if (pair.second == id) { parent = pair.first; rigid_joint = joint; break; }
        if (parent != 0) {
            nksim_pose parent_pose{};
            const auto result = planned_object_pose(parent, targets, parent_pose);
            if (result != NKSIM_OK) return result;
            const auto measured = measured_fixed_offsets_.find(rigid_joint);
            if (measured != measured_fixed_offsets_.end()) {
                out = compose_pose(parent_pose, measured->second);
                targets.emplace(id, out);
                return NKSIM_OK;
            }
            const auto &a = objects_.at(parent).part.reference, &b = object.part.reference;
            nksim_pose local{}; local.struct_size = sizeof(local);
            double delta[3];
            for (int axis = 0; axis < 3; ++axis) delta[axis] = b.position[axis] - a.position[axis];
            rotate(a.rotation, delta, local.position, true);
            const double inverse[4] = {-a.rotation[0], -a.rotation[1], -a.rotation[2], a.rotation[3]};
            multiply(inverse, b.rotation, local.rotation);
            out = compose_pose(parent_pose, local);
        } else if (object.motion_type == NKSIM_MOTION_DYNAMIC) {
            nksim_body_state state{}; state.struct_size = sizeof(state);
            const auto result = body_state(object.part.body, state);
            if (result != NKSIM_OK) return result;
            out = make_pose(state.position, state.rotation);
        } else out = object.part.pose;
    }
    targets.emplace(id, out);
    return NKSIM_OK;
}

nksim_result Session::advance_held_objects() {
    std::map<nksim_object, nksim_pose> targets;
    std::vector<Part *> parts;
    std::vector<nksim_pose> poses;
    for (auto &[id, object] : objects_) {
        if (object.carrier == 0) continue;
        nksim_pose target{};
        const auto result = planned_object_pose(id, targets, target);
        if (result != NKSIM_OK) return result;
        parts.push_back(&object.part); poses.push_back(target);
    }
    return parts.empty() ? NKSIM_OK : drive_parts(parts.data(), poses.data(), parts.size());
}

// Writes each part's node and drives its kinematic body continuously from
// where the previous tick left it, in one scene transaction.
nksim_result Session::drive_parts(Part *const *parts, const nksim_pose *poses, uint32_t count) {
    nkscene_transaction transaction = 0;
    if (nkscene_transaction_begin(scene_, &transaction) != NKS_OK) return NKSIM_ERROR_SCENE;
    std::vector<nksim_body_state> states(count);
    for (uint32_t index = 0; index < count; ++index) {
        const auto &pose = poses[index];
        const auto transform = scene_transform(pose);
        if (nkscene_tx_set_transform(transaction, parts[index]->node, &transform) != NKS_OK) {
            nkscene_transaction_cancel(transaction);
            return NKSIM_ERROR_SCENE;
        }
        auto &state = states[index];
        state.struct_size = sizeof(state);
        state.body = parts[index]->body;
        std::copy_n(pose.position, 3, state.position);
        std::copy_n(pose.rotation, 4, state.rotation);
        const auto &from = parts[index]->tick_pose;
        for (int axis = 0; axis < 3; ++axis)
            state.linear_velocity[axis] =
                (pose.position[axis] - from.position[axis]) / fixed_timestep_;
        angular_velocity_between(from.rotation, pose.rotation, fixed_timestep_,
                                 state.angular_velocity);
    }
    nkscene_change_set changes = 0;
    if (nkscene_transaction_commit_with_changes(transaction, &changes) != NKS_OK)
        return NKSIM_ERROR_SCENE;
    if (changes != 0) nkscene_change_set_destroy(changes);
    const auto result = drive_bodies(states.data(), count);
    if (result == NKSIM_OK)
        for (uint32_t index = 0; index < count; ++index) parts[index]->pose = poses[index];
    return result;
}

nksim_result Session::read_snapshot(nksim_snapshot snapshot,
                                    std::unordered_map<nksim_body, nksim_body_state> &out) {
    out.clear();
    uint64_t count = 0;
    auto result = nksim_snapshot_get_body_count(snapshot, &count);
    if (result != NKSIM_OK) return result;
    out.reserve(static_cast<std::size_t>(count));
    for (uint64_t index = 0; index < count; ++index) {
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        if ((result = nksim_snapshot_get_body(snapshot, index, &state)) != NKSIM_OK)
            return result;
        out.emplace(state.body, state);
    }
    return NKSIM_OK;
}

nksim_result Session::refresh_snapshot() {
    if (snapshot_ != 0) nksim_snapshot_destroy(snapshot_);
    snapshot_ = 0;
    latest_.clear();
    const auto result = nksim_host_get_snapshot(host_, &snapshot_);
    return result != NKSIM_OK ? result : read_snapshot(snapshot_, latest_);
}

nksim_result Session::ensure_host() {
    if (host_ != 0) return NKSIM_OK;
    nksim_host_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.world = world_;
    desc.mode = NKSIM_HOST_MODE_EXTERNAL;
    auto result = nksim_host_create(&desc, &host_);
    if (result != NKSIM_OK) return result;
    if ((result = nksim_host_start(host_)) != NKSIM_OK) {
        nksim_host_destroy(host_);
        host_ = 0;
        return result;
    }
    // Readers use the host's snapshots from here on; direct world reads
    // would come from the wrong thread.
    if ((result = refresh_snapshot()) != NKSIM_OK) {
        release_host();
        return result;
    }
    return NKSIM_OK;
}

nksim_result Session::release_host() {
    if (snapshot_ != 0) nksim_snapshot_destroy(snapshot_);
    snapshot_ = 0;
    latest_.clear();
    if (host_ == 0) return NKSIM_OK;
    const auto result = nksim_host_stop(host_);
    nksim_host_destroy(host_);
    host_ = 0;
    if (result != NKSIM_OK) return result;
    // A stop may discard a motion switch queued after the last tick.
    // Reconcile the world's live type with session bookkeeping before
    // another hosted run or an unhosted reset begins.
    const auto world = nksim::resolve_world(world_);
    for (const auto &[id, object] : objects_) {
        if (object.motion_type != NKSIM_MOTION_DYNAMIC) continue;
        const auto motion = object.carrier == 0 ? NKSIM_MOTION_DYNAMIC
                                                : NKSIM_MOTION_KINEMATIC;
        const auto switched = world->set_body_motion_type(object.part.body, motion);
        if (switched != NKSIM_OK) return switched;
    }
    return NKSIM_OK;
}

void Session::destroy() {
    stop();
    std::lock_guard lock(mutex);
    participants_.clear();
    // The world mostly ends with its session, at process exit even without being destroyed, so its model is not rebuilt
    // for the removals unless something uses it again.
    if (const auto world = nksim::resolve_world(world_)) world->defer_topology_rebuild();
    for (const auto &[joint, pair] : fixed_joints_) nksim_joint_destroy(world_, joint);
    fixed_joints_.clear();
    measured_fixed_offsets_.clear();
    for (auto &[id, object] : objects_) destroy_part(object.part);
    for (auto &[id, actor] : actors_)
        for (auto &part : actor.parts) destroy_part(part);
    objects_.clear();
    actors_.clear();
}

HandleMap<Session> &sessions() {
    // Immortal handle table: matches frames() and registry() so exiting with a live
    // nksim_session never tears down sessions during C++ static destruction.
    static auto *const value = new HandleMap<Session>();
    return *value;
}

HandleMap<Frame> &frames() {
    static auto *const value = new HandleMap<Frame>();
    return *value;
}

} // namespace nksim::session_detail
