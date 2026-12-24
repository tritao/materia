#include "internal.hpp"

#include <chrono>
#include <condition_variable>
#include <deque>
#include <iterator>
#include <memory>

namespace nksim {

namespace {

constexpr std::uint32_t default_command_capacity = 256;

struct BodyEdit {
    enum class Kind { MotionType, Carrier, Mass };
    Kind kind;
    nksim_body body = 0;
    nksim_body carrier = 0;
    BackendBodyCarrier offset{};
    std::uint32_t motion_type = 0;
    double mass = 0.0;
};

struct Command {
    enum class Kind { Forces, JointTargets, BodyStates, BodyDrives, BodyEdits, BrakeOutputs };

    Kind kind = Kind::Forces;
    std::vector<nksim_body_force> forces;
    std::vector<nksim_joint_target> joint_targets;
    std::vector<nksim_brake_output> brake_outputs;
    std::vector<nksim_body_state> body_states;
    std::vector<BodyEdit> body_edits;
};

struct StepRequest {
    std::mutex mutex;
    std::condition_variable condition;
    bool complete = false;
    nksim_result result = NKSIM_ERROR_INVALID_STATE;
    nksim_step_result step{};

    StepRequest() { step.struct_size = sizeof(step); }
};

void complete_request(const std::shared_ptr<StepRequest> &request, nksim_result result,
                      nksim_step_result step) {
    {
        std::lock_guard lock(request->mutex);
        request->result = result;
        request->step = step;
        request->complete = true;
    }
    request->condition.notify_one();
}

// Realtime and unbounded hosts need a worker, so builds without threads (Emscripten without pthreads) only
// offer external ones, which step on the caller's thread everywhere.
#if defined(__EMSCRIPTEN__) && !defined(__EMSCRIPTEN_PTHREADS__)
constexpr bool host_threads = false;
#else
constexpr bool host_threads = true;
#endif

bool valid_host_mode(std::uint32_t mode) noexcept {
    return mode == NKSIM_HOST_MODE_REALTIME || mode == NKSIM_HOST_MODE_UNBOUNDED ||
        mode == NKSIM_HOST_MODE_EXTERNAL;
}

} // namespace

class Host {
public:
    Host(std::shared_ptr<World> world, const nksim_host_desc &desc)
        : world(std::move(world)), mode(desc.mode),
          time_scale(desc.time_scale > 0.0 ? desc.time_scale : 1.0),
          command_capacity(desc.command_capacity ? desc.command_capacity
                                                  : default_command_capacity) {}

    ~Host() { stop(); }

    nksim_result start() {
        std::lock_guard turn(step_turn);
        std::unique_lock lock(mutex);
        if (started)
            return NKSIM_ERROR_INVALID_STATE;
        if (mode != NKSIM_HOST_MODE_EXTERNAL && !host_threads)
            return NKSIM_ERROR_UNSUPPORTED;
        started = true;
        if (mode == NKSIM_HOST_MODE_EXTERNAL) {
            lock.unlock();
            world->claim_thread();
            const auto result = publish_snapshot();
            if (result == NKSIM_OK)
                world->release_thread();
            announce_start(result);
            return result;
        }
        worker = std::thread([this] { run(); });
        condition.wait(lock, [this] { return ready; });
        const auto result = last_error;
        if (result == NKSIM_OK)
            return NKSIM_OK;

        std::thread failed_worker = std::move(worker);
        lock.unlock();
        if (failed_worker.joinable())
            failed_worker.join();
        world->claim_thread();
        return result;
    }

    nksim_result stop() {
        std::thread worker_to_join;
        {
            std::lock_guard lock(mutex);
            if (!started)
                return NKSIM_ERROR_INVALID_STATE;
            stop_requested = true;
            worker_to_join = std::move(worker);
        }
        condition.notify_all();
        if (worker_to_join.joinable())
            worker_to_join.join();
        // A step on another caller's thread finishes before the world changes hands.
        std::lock_guard turn(step_turn);
        {
            std::lock_guard lock(mutex);
            running = false;
        }
        condition.notify_all();
        world->claim_thread();
        return NKSIM_OK;
    }

    nksim_result pause() {
        std::unique_lock lock(mutex);
        if (!started || !running)
            return NKSIM_ERROR_INVALID_STATE;
        paused = true;
        condition.notify_all();
        // A realtime step runs outside the mutex. Wait for its publication before
        // returning, so a caller observing the paused clock sees a stable snapshot.
        condition.wait(lock, [this] { return !stepping || !running; });
        return NKSIM_OK;
    }

    nksim_result resume() {
        std::lock_guard lock(mutex);
        if (!started || !running)
            return NKSIM_ERROR_INVALID_STATE;
        paused = false;
        condition.notify_all();
        return NKSIM_OK;
    }

    nksim_result step(nksim_step_result *out_result) {
        if (!out_result || !valid_struct_size(out_result->struct_size, sizeof(*out_result)))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        if (mode == NKSIM_HOST_MODE_EXTERNAL) {
            std::lock_guard turn(step_turn);
            {
                std::lock_guard lock(mutex);
                if (!started || !running || stop_requested)
                    return NKSIM_ERROR_INVALID_STATE;
                stepping = true;
            }
            // Between steps the world belongs to no thread, so direct calls are refused while it is hosted.
            world->claim_thread();
            const auto result = perform_step(*out_result);
            world->release_thread();
            return result;
        }
        auto request = std::make_shared<StepRequest>();
        {
            std::lock_guard lock(mutex);
            if (!started || !running || stop_requested)
                return NKSIM_ERROR_INVALID_STATE;
            step_requests.push_back(request);
        }
        condition.notify_all();

        std::unique_lock lock(request->mutex);
        request->condition.wait(lock, [&request] { return request->complete; });
        *out_result = request->step;
        return request->result;
    }

    nksim_result submit_forces(const nksim_body_force *forces, std::uint32_t count) {
        if (count != 0 && !forces)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        Command command;
        command.kind = Command::Kind::Forces;
        command.forces.reserve(count);
        for (std::uint32_t index = 0; index < count; ++index) {
            if (!valid_struct_size(forces[index].struct_size, sizeof(forces[index])))
                return NKSIM_ERROR_INVALID_ARGUMENT;
            command.forces.push_back(forces[index]);
        }
        return enqueue(std::move(command));
    }

    nksim_result submit_joint_targets(const nksim_joint_target *targets, std::uint32_t count) {
        if (count != 0 && !targets)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        Command command;
        command.kind = Command::Kind::JointTargets;
        command.joint_targets.reserve(count);
        for (std::uint32_t index = 0; index < count; ++index) {
            if (!valid_struct_size(targets[index].struct_size, sizeof(targets[index])))
                return NKSIM_ERROR_INVALID_ARGUMENT;
            command.joint_targets.push_back(targets[index]);
        }
        return enqueue(std::move(command));
    }

    nksim_result submit_brake_outputs(const nksim_brake_output *outputs, uint32_t count) {
        if (count && !outputs) return NKSIM_ERROR_INVALID_ARGUMENT;
        Command command;
        command.kind = Command::Kind::BrakeOutputs;
        for (uint32_t i = 0; i < count; ++i) {
            if (!outputs[i].joint || outputs[i].energized > 1 || outputs[i].reserved)
                return NKSIM_ERROR_INVALID_ARGUMENT;
            command.brake_outputs.push_back(outputs[i]);
        }
        return enqueue(std::move(command));
    }

    nksim_result submit_body_states(const nksim_body_state *states, std::uint32_t count,
                                    Command::Kind kind = Command::Kind::BodyStates) {
        if (count != 0 && !states)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        Command command;
        command.kind = kind;
        command.body_states.reserve(count);
        for (std::uint32_t index = 0; index < count; ++index) {
            if (!valid_struct_size(states[index].struct_size, sizeof(states[index])))
                return NKSIM_ERROR_INVALID_ARGUMENT;
            command.body_states.push_back(states[index]);
        }
        return enqueue(std::move(command));
    }

    nksim_result submit_body_motion_type(nksim_body body, std::uint32_t motion_type) {
        Command command;
        command.kind = Command::Kind::BodyEdits;
        BodyEdit edit{BodyEdit::Kind::MotionType};
        edit.body = body;
        edit.motion_type = motion_type;
        command.body_edits.push_back(edit);
        return enqueue(std::move(command));
    }

    nksim_result submit_body_carrier(nksim_body body, nksim_body carrier, const BackendBodyCarrier &offset) {
        Command command;
        command.kind = Command::Kind::BodyEdits;
        BodyEdit edit{BodyEdit::Kind::Carrier};
        edit.body = body;
        edit.carrier = carrier;
        edit.offset = offset;
        command.body_edits.push_back(edit);
        return enqueue(std::move(command));
    }

    nksim_result submit_body_mass(nksim_body body, double mass) {
        if (!std::isfinite(mass) || mass <= 0.0) return NKSIM_ERROR_INVALID_ARGUMENT;
        Command command;
        command.kind = Command::Kind::BodyEdits;
        BodyEdit edit{BodyEdit::Kind::Mass};
        edit.body = body;
        edit.mass = mass;
        command.body_edits.push_back(edit);
        return enqueue(std::move(command));
    }

    nksim_result get_snapshot(nksim_snapshot *out_snapshot) {
        if (!out_snapshot)
            return NKSIM_ERROR_INVALID_ARGUMENT;
        *out_snapshot = NKSIM_INVALID_SNAPSHOT;
        std::shared_ptr<Snapshot> snapshot;
        {
            std::unique_lock lock(mutex);
            if (!started)
                return NKSIM_ERROR_INVALID_STATE;
            condition.wait(lock, [this] { return ready || stop_requested; });
            snapshot = latest_snapshot;
            if (!snapshot)
                return last_error == NKSIM_OK ? NKSIM_ERROR_INVALID_STATE : last_error;
        }

        auto &state = registry();
        std::lock_guard lock(state.mutex);
        const auto handle = state.snapshots.create(std::move(snapshot));
        if (!handle)
            return NKSIM_ERROR_OUT_OF_MEMORY;
        *out_snapshot = handle;
        return NKSIM_OK;
    }

    nksim_result get_clock(nksim_clock *out_clock) const {
        if (!out_clock || !valid_struct_size(out_clock->struct_size, sizeof(*out_clock)))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        std::lock_guard lock(mutex);
        if (!started)
            return NKSIM_ERROR_INVALID_STATE;
        latest_clock.write(*out_clock);
        return NKSIM_OK;
    }

    nksim_result get_status(nksim_host_status *out_status) const {
        if (!out_status || !valid_struct_size(out_status->struct_size, sizeof(*out_status)))
            return NKSIM_ERROR_INVALID_ARGUMENT;
        std::lock_guard lock(mutex);
        out_status->struct_size = sizeof(*out_status);
        out_status->running = running ? 1u : 0u;
        out_status->paused = paused ? 1u : 0u;
        out_status->mode = mode;
        out_status->reserved0 = 0;
        out_status->step_index = latest_clock.step_index;
        out_status->simulation_time = latest_clock.time;
        out_status->last_error = last_error;
        out_status->queued_commands = static_cast<std::uint32_t>(commands.size());
        out_status->reserved[0] = 0;
        out_status->reserved[1] = 0;
        out_status->reserved[2] = 0;
        return NKSIM_OK;
    }

private:
    nksim_result enqueue(Command command) {
        if (command.forces.empty() && command.body_edits.empty() &&
            command.joint_targets.empty() && command.brake_outputs.empty() && command.body_states.empty())
            return NKSIM_OK;
        std::lock_guard lock(mutex);
        if (!started || !running || stop_requested)
            return NKSIM_ERROR_INVALID_STATE;
        // Carrier handoffs update every rigid patch of a part. Keep adjacent edits
        // ordered in one packet, just as a joint-target or force packet holds many items.
        if (command.kind == Command::Kind::BodyEdits && !commands.empty() &&
            commands.back().kind == Command::Kind::BodyEdits) {
            auto &edits = commands.back().body_edits;
            edits.insert(edits.end(), std::make_move_iterator(command.body_edits.begin()),
                         std::make_move_iterator(command.body_edits.end()));
            return NKSIM_OK;
        }
        if (commands.size() >= command_capacity)
            return NKSIM_ERROR_INVALID_STATE;
        commands.push_back(std::move(command));
        condition.notify_all();
        return NKSIM_OK;
    }

    nksim_result publish_snapshot() {
        std::shared_ptr<Snapshot> snapshot;
        const auto result = world->snapshot(snapshot);
        if (result != NKSIM_OK)
            return result;
        {
            std::lock_guard lock(mutex);
            latest_clock = snapshot->clock;
            latest_snapshot = std::move(snapshot);
        }
        condition.notify_all();
        return NKSIM_OK;
    }

    nksim_result process_commands() {
        std::deque<Command> pending;
        {
            std::lock_guard lock(mutex);
            pending.swap(commands);
        }
        for (auto &command : pending) {
            nksim_result result = NKSIM_OK;
            if (command.kind == Command::Kind::Forces) {
                result = world->apply_forces(command.forces.data(),
                                             static_cast<std::uint32_t>(command.forces.size()));
            } else if (command.kind == Command::Kind::JointTargets) {
                result = world->set_joint_targets(
                    command.joint_targets.data(),
                    static_cast<std::uint32_t>(command.joint_targets.size()));
            } else if (command.kind == Command::Kind::BrakeOutputs) {
                result = world->set_brake_outputs(command.brake_outputs.data(),
                    static_cast<uint32_t>(command.brake_outputs.size()));
            } else if (command.kind == Command::Kind::BodyEdits) {
                for (const auto &edit : command.body_edits) {
                    switch (edit.kind) {
                    case BodyEdit::Kind::MotionType:
                        result = world->set_body_motion_type(edit.body, edit.motion_type);
                        break;
                    case BodyEdit::Kind::Carrier:
                        result = world->set_body_carrier(edit.body, edit.carrier, edit.offset);
                        break;
                    case BodyEdit::Kind::Mass:
                        result = world->set_body_mass(edit.body, edit.mass);
                        break;
                    }
                    if (result != NKSIM_OK) break;
                }
            } else {
                const bool drive = command.kind == Command::Kind::BodyDrives;
                for (const auto &state : command.body_states) {
                    result = drive ? world->drive_body(state.body, state)
                                   : world->set_body_state(state.body, state);
                    if (result != NKSIM_OK)
                        break;
                }
            }
            if (result != NKSIM_OK)
                return result;
        }
        return NKSIM_OK;
    }

    // Runs one tick on the thread that owns the world. A failed step leaves no change set to release.
    nksim_result perform_step(nksim_step_result &out_step) {
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        auto result = process_commands();
        if (result == NKSIM_OK)
            result = world->step(&step);
        if (result == NKSIM_OK)
            result = publish_snapshot();
        if (result != NKSIM_OK && step.scene_changes) {
            nkscene_change_set_destroy(step.scene_changes);
            step.scene_changes = 0;
        }
        out_step = step;

        {
            std::lock_guard lock(mutex);
            last_error = result;
            stepping = false;
        }
        condition.notify_all();
        return result;
    }

    void announce_start(nksim_result result) {
        {
            std::lock_guard lock(mutex);
            last_error = result;
            ready = true;
            running = result == NKSIM_OK;
        }
        condition.notify_all();
    }

    void finish() {
        std::deque<std::shared_ptr<StepRequest>> pending;
        {
            std::lock_guard lock(mutex);
            running = false;
            ready = true;
            pending.swap(step_requests);
        }
        nksim_step_result step{};
        step.struct_size = sizeof(step);
        for (const auto &request : pending)
            complete_request(request, NKSIM_ERROR_INVALID_STATE, step);
        condition.notify_all();
    }

    // The worker of a realtime or unbounded host.
    void run() {
        world->claim_thread();
        const auto initial_result = publish_snapshot();
        announce_start(initial_result);
        if (initial_result != NKSIM_OK) {
            finish();
            return;
        }

        const auto interval = std::chrono::duration_cast<std::chrono::steady_clock::duration>(
            std::chrono::duration<double>(world->desc().fixed_timestep / time_scale));
        auto next_deadline = std::chrono::steady_clock::now() + interval;
        for (;;) {
            std::shared_ptr<StepRequest> request;
            {
                std::unique_lock lock(mutex);
                if (paused) {
                    condition.wait(lock, [this] {
                        return stop_requested || !step_requests.empty() || !paused;
                    });
                } else if (mode == NKSIM_HOST_MODE_REALTIME && step_requests.empty()) {
                    if (condition.wait_until(lock, next_deadline, [this] {
                            return stop_requested || paused || !step_requests.empty();
                        }) && !stop_requested)
                        continue;
                }

                if (stop_requested)
                    break;
                if (!step_requests.empty()) {
                    request = step_requests.front();
                    step_requests.pop_front();
                } else if (paused) {
                    continue;
                }
                stepping = true;
            }

            nksim_step_result step{};
            const auto result = perform_step(step);
            if (request)
                complete_request(request, result, step);
            else if (step.scene_changes)
                nkscene_change_set_destroy(step.scene_changes);
            if (mode == NKSIM_HOST_MODE_REALTIME)
                next_deadline = std::chrono::steady_clock::now() + interval;
        }
        finish();
    }

    std::shared_ptr<World> world;
    std::uint32_t mode = NKSIM_HOST_MODE_EXTERNAL;
    double time_scale = 1.0;
    std::uint32_t command_capacity = default_command_capacity;

    // Held while the host starts, and by an external host's caller for a whole step. Taken before the state mutex.
    std::mutex step_turn;
    mutable std::mutex mutex;
    std::condition_variable condition;
    std::deque<Command> commands;
    std::deque<std::shared_ptr<StepRequest>> step_requests;
    std::shared_ptr<Snapshot> latest_snapshot;
    Clock latest_clock;
    std::thread worker;
    nksim_result last_error = NKSIM_OK;
    bool started = false;
    bool ready = false;
    bool running = false;
    bool paused = false;
    bool stepping = false;
    bool stop_requested = false;
};

std::shared_ptr<Host> resolve_host(nksim_host host) noexcept {
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    return state.hosts.get(host);
}

nksim_result host_submit_body_motion_type(nksim_host host, nksim_body body,
                                          std::uint32_t motion_type) {
    const auto value = resolve_host(host);
    return value ? value->submit_body_motion_type(body, motion_type)
                 : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result host_submit_body_carrier(nksim_host host, nksim_body body,
                                      nksim_body carrier, const BackendBodyCarrier &offset) {
    const auto value = resolve_host(host);
    return value ? value->submit_body_carrier(body, carrier, offset) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result host_submit_body_mass(nksim_host host, nksim_body body, double mass) {
    const auto value = resolve_host(host);
    return value ? value->submit_body_mass(body, mass) : NKSIM_ERROR_INVALID_HANDLE;
}

} // namespace nksim

extern "C" {

nksim_result NKSIM_HOST_CALL nksim_host_create(const nksim_host_desc *desc,
                                               nksim_host *out_host) {
    if (!desc || !out_host || !nksim::valid_struct_size(desc->struct_size, sizeof(*desc)) ||
        !nksim::valid_host_mode(desc->mode) || !desc->world ||
        !std::isfinite(desc->time_scale) || desc->time_scale < 0.0)
        return NKSIM_ERROR_INVALID_ARGUMENT;
    *out_host = NKSIM_INVALID_HOST;
    const auto world = nksim::resolve_world(desc->world);
    if (!world)
        return NKSIM_ERROR_INVALID_HANDLE;
    auto host = std::make_shared<nksim::Host>(world, *desc);
    auto &state = nksim::registry();
    std::lock_guard lock(state.mutex);
    const auto handle = state.hosts.create(std::move(host));
    if (!handle)
        return NKSIM_ERROR_OUT_OF_MEMORY;
    *out_host = handle;
    return NKSIM_OK;
}

void NKSIM_HOST_CALL nksim_host_destroy(nksim_host host) {
    std::shared_ptr<nksim::Host> value;
    {
        auto &state = nksim::registry();
        std::lock_guard lock(state.mutex);
        value = state.hosts.remove(host);
    }
    if (value)
        value->stop();
}

nksim_result NKSIM_HOST_CALL nksim_host_start(nksim_host host) {
    const auto value = nksim::resolve_host(host);
    return value ? value->start() : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_stop(nksim_host host) {
    const auto value = nksim::resolve_host(host);
    return value ? value->stop() : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_pause(nksim_host host) {
    const auto value = nksim::resolve_host(host);
    return value ? value->pause() : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_resume(nksim_host host) {
    const auto value = nksim::resolve_host(host);
    return value ? value->resume() : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_step(nksim_host host, nksim_step_result *out_result) {
    const auto value = nksim::resolve_host(host);
    return value ? value->step(out_result) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_submit_forces(nksim_host host,
                                                      const nksim_body_force *forces,
                                                      uint32_t count) {
    const auto value = nksim::resolve_host(host);
    return value ? value->submit_forces(forces, count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_submit_joint_targets(
    nksim_host host, const nksim_joint_target *targets, uint32_t count) {
    const auto value = nksim::resolve_host(host);
    return value ? value->submit_joint_targets(targets, count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_submit_brake_outputs(
    nksim_host host, const nksim_brake_output *outputs, uint32_t count) {
    const auto value = nksim::resolve_host(host);
    return value ? value->submit_brake_outputs(outputs, count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_submit_body_states(
    nksim_host host, const nksim_body_state *states, uint32_t count) {
    const auto value = nksim::resolve_host(host);
    return value ? value->submit_body_states(states, count) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_submit_body_drives(
    nksim_host host, const nksim_body_state *states, uint32_t count) {
    const auto value = nksim::resolve_host(host);
    return value ? value->submit_body_states(states, count, nksim::Command::Kind::BodyDrives)
                 : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_get_snapshot(nksim_host host,
                                                     nksim_snapshot *out_snapshot) {
    const auto value = nksim::resolve_host(host);
    return value ? value->get_snapshot(out_snapshot) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_get_clock(nksim_host host, nksim_clock *out_clock) {
    const auto value = nksim::resolve_host(host);
    return value ? value->get_clock(out_clock) : NKSIM_ERROR_INVALID_HANDLE;
}

nksim_result NKSIM_HOST_CALL nksim_host_get_status(nksim_host host,
                                                   nksim_host_status *out_status) {
    const auto value = nksim::resolve_host(host);
    return value ? value->get_status(out_status) : NKSIM_ERROR_INVALID_HANDLE;
}

} // extern "C"
