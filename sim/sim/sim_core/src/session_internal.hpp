#pragma once

#include "nativekit_sim_session.h"
#include "internal.hpp"

#include <array>
#include <chrono>
#include <cstdint>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

namespace nksim::session_detail {

using Vec3 = std::array<double, 3>;

void rotate(const double q[4], const double v[3], double out[3], bool inverse = false);
void multiply(const double a[4], const double b[4], double out[4]);
bool valid_pose(const nksim_pose &pose);
nksim_pose make_pose(const double position[3], const double rotation[4]);
void angular_velocity_between(const double from[4], const double to[4], double dt, double out[3]);
nksim_pose interpolate(const nksim_pose &a, const nksim_pose &b, double t);
nkscene_transform scene_transform(const nksim_pose &pose);
bool valid_shape(const nksim_shape_desc &shape);
std::uint64_t monotonic_now_ns();

struct HullPiece {
    std::vector<double> vertices;
    std::vector<std::array<double, 4>> planes;
};

struct Part {
    nkscene_node_id node{};
    nksim_shape shape = 0;
    nksim_body body = 0;
    nksim_shape_desc shape_desc{};
    std::vector<double> vertices;
    std::vector<std::array<double, 4>> planes;
    std::vector<HullPiece> pieces;
    /** Creation reference used by rigid joints; teleport changes reset, not joint rest geometry. */
    nksim_pose reference{};
    nksim_pose initial{};
    /** The pose most recently written to the node. */
    nksim_pose pose{};
    /** The pose the previous tick left the body at; drives are measured from it. */
    nksim_pose tick_pose{};
};

struct Object {
    uint32_t motion_type = 0;
    nksim_body carrier = 0;
    nksim_pose offset{};
    Part part;
};

struct Keyframe {
    double time = 0.0;
    std::vector<nksim_pose> poses;
};

struct Actor {
    std::vector<Part> parts;
    std::deque<Keyframe> keyframes;
};

struct Frame {
    nksim_snapshot snapshot = 0;
    nksim_clock clock{};
    std::unordered_map<nksim_body, nksim_body_state> bodies;
    std::unordered_map<nksim_object, nksim_body> objects;
    std::unordered_map<nksim_actor, std::vector<nksim_body>> actors;
    ~Frame() {
        if (snapshot != 0) nksim_snapshot_destroy(snapshot);
    }
};

class Session {
public:
    Session(nkscene_scene scene, nksim_world world, const nksim_world_desc &desc, std::uint32_t model_layers);
    ~Session();

    std::recursive_mutex mutex;

    nksim_result status(nksim_session_status &out);
    nksim_result step(std::uint64_t owner_time_ns, nksim_clock *out_clock);
    nksim_result step_paced(nksim_clock *out_clock);
    nksim_result due_ticks(std::uint64_t elapsed_ns, std::uint32_t max_ticks, std::uint32_t &out);
    nksim_result step_with(std::uint64_t owner_time_ns, bool realtime, nksim_clock *out_clock);
    nksim_result start();
    nksim_result stop();
    nksim_result reset();

    nksim_result create_object(const nksim_object_desc &desc, nksim_object &out,
                               const double *vertices = nullptr, uint32_t coordinates = 0,
                               const uint32_t *piece_counts = nullptr, uint32_t piece_count = 0);
    nksim_result reconfigure_object(nksim_object id, const nksim_object_desc &desc,
                                    const double *vertices, uint32_t coordinates,
                                    const uint32_t *piece_counts, uint32_t piece_count);
    nksim_result destroy_object(nksim_object id);
    nksim_result create_fixed_joint(nksim_object parent, nksim_object child, nksim_joint &out,
                                    bool measured = false);
    nksim_result destroy_fixed_joint(nksim_joint joint);
    nksim_result teleport_object(nksim_object id, const nksim_pose &pose);
    nksim_result drive_object(nksim_object id, const nksim_pose &pose);
    nksim_result hold_object(nksim_object id, nksim_body carrier, const nksim_pose &offset);
    nksim_result release_object(nksim_object id);
    nksim_result object_carrier(nksim_object id, nksim_body &out);
    nksim_result object_body(nksim_object id, nksim_body &out);
    nksim_result set_object_mass(nksim_object id, double mass);
    nksim_result exclude_body_pair(nksim_body first, nksim_body second);
    nksim_result find_object(nksim_body body, nksim_object &out);

    nksim_result create_actor(const nksim_actor_part *parts, uint32_t count, nksim_actor &out);
    nksim_result destroy_actor(nksim_actor id);
    nksim_result push_keyframe(nksim_actor id, double time, const nksim_pose *poses,
                               uint32_t count);
    nksim_result actor_body(nksim_actor id, uint32_t part, nksim_body &out);

    nksim_result raycast(const double origin[3], const double direction[3], double limit,
                         double &out);
    nksim_result overlap_free_objects(const nksim_pose &pose, const double half_extents[3],
                                      uint32_t &out);
    nksim_result object_overlaps_volume(nksim_object id, const nksim_pose &pose,
                                        const double half_extents[3], uint32_t &out,
                                        bool include_carried = false);

    nksim_result capture(std::shared_ptr<Frame> &out);
    nksim_result add_participant(const nksim_participant_desc &desc, nksim_participant &out);
    nksim_result remove_participant(nksim_participant id);
    nksim_result world(nksim_world &out);
    nkscene_scene scene() const { return scene_; }
    nksim_snapshot latest_snapshot();
    nksim_result body_state(nksim_body body, nksim_body_state &out);
    nksim_result submit_joint_targets(const nksim_joint_target *targets, uint32_t count);
    nksim_result submit_brake_outputs(const nksim_brake_output *outputs, uint32_t count);
    nksim_result submit_forces(const nksim_body_force *forces, uint32_t count);
    nksim_result drive_bodies(const nksim_body_state *states, uint32_t count);
    nksim_result set_body_states(const nksim_body_state *states, uint32_t count);

private:
    bool object_dependency_cycle(nksim_object ancestor, nksim_object child) const;
    nksim_result tick(std::uint64_t owner_time_ns, bool realtime);
    void run();
    nksim_result advance_actors(double time);
    static nksim_pose compose_pose(const nksim_pose &parent, const nksim_pose &local);
    nksim_result planned_carrier_pose(nksim_body carrier,
                                      std::map<nksim_object, nksim_pose> &targets, nksim_pose &out);
    nksim_result planned_object_pose(nksim_object id,
                                     std::map<nksim_object, nksim_pose> &targets, nksim_pose &out);
    nksim_result advance_held_objects();
    nksim_result drive_parts(Part *const *parts, const nksim_pose *poses, uint32_t count);
    static nksim_result prepare_object_geometry(const nksim_object_desc &desc,
                                                const double *vertices, uint32_t coordinates,
                                                const uint32_t *piece_counts, uint32_t piece_count,
                                                Part &part, bool require_pose);
    nksim_result create_part_shape(Part &part, const nksim_shape_desc &shape);
    nksim_result create_part(Part &part, const nksim_shape_desc &shape, const nksim_pose &pose,
                             uint32_t motion_type, double mass, uint32_t layer, uint32_t mask,
                             uint64_t rest_contact_group = 0,
                             const nksim_surface *surface = nullptr,
                             const nksim_object_desc *inertial = nullptr);

    // Removes several parts with one backend rebuild rather than one per body; an update already open is joined.
    template <typename Removal> void batch_topology(Removal removal) {
        const bool batched = nksim_world_begin_topology_update(world_) == NKSIM_OK;
        removal();
        if (batched) (void)nksim_world_end_topology_update(world_);
    }

    void destroy_part(Part &part);
    nksim_result place(Part &part, const nksim_pose &pose, uint32_t motion_type);
    static nksim_result read_snapshot(nksim_snapshot snapshot,
                                      std::unordered_map<nksim_body, nksim_body_state> &out);
    nksim_result refresh_snapshot();
    nksim_result ensure_host();
    nksim_result release_host();
    void destroy();

    nkscene_scene scene_;
    nksim_world world_;
    const std::uint32_t fidelity_;
    const std::uint32_t model_layers_;
    double fixed_timestep_;
    double gravity_[3]{};
    std::chrono::nanoseconds period_;
    // Owner wall time not yet spent on a tick; see nksim_session_due_ticks().
    std::uint64_t pace_ns_ = 0;
    nksim_host host_ = 0;
    nksim_snapshot snapshot_ = 0;
    std::unordered_map<nksim_body, nksim_body_state> latest_;
    std::uint64_t step_index_ = 0;
    double simulation_time_ = 0.0;
    bool sealed_ = false;
    std::mutex state_mutex_;
    bool running_ = false;
    bool stopping_ = false;
    std::thread worker_;
    std::map<nksim_object, Object> objects_;
    std::map<nksim_joint, std::pair<nksim_object, nksim_object>> fixed_joints_;
    std::map<nksim_joint, nksim_pose> measured_fixed_offsets_;
    std::map<nksim_actor, Actor> actors_;
    // Ordered by registration, so every tick visits participants alike.
    std::map<nksim_participant, nksim_participant_desc> participants_;
    nksim_object next_object_ = 1;
    nksim_actor next_actor_ = 1;
    nksim_participant next_participant_ = 1;
};

template<class T>
class HandleMap {
public:
    uint32_t store(std::shared_ptr<T> value) {
        std::lock_guard lock(mutex_);
        while (next_ == 0 || values_.count(next_) != 0) ++next_;
        const auto handle = next_++;
        values_.emplace(handle, std::move(value));
        return handle;
    }
    std::shared_ptr<T> get(uint32_t handle) {
        std::lock_guard lock(mutex_);
        const auto found = values_.find(handle);
        return found == values_.end() ? nullptr : found->second;
    }
    std::shared_ptr<T> take(uint32_t handle) {
        std::lock_guard lock(mutex_);
        const auto found = values_.find(handle);
        if (found == values_.end()) return nullptr;
        auto value = std::move(found->second);
        values_.erase(found);
        return value;
    }

private:
    std::mutex mutex_;
    std::unordered_map<uint32_t, std::shared_ptr<T>> values_;
    uint32_t next_ = 1;
};

HandleMap<Session> &sessions();
HandleMap<Frame> &frames();

} // namespace nksim::session_detail
