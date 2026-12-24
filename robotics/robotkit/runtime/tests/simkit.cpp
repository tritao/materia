#include "robotkit_simkit.h"
#include "../src/sensor_math.hpp"
#include "tool_mount_mass.hpp"
#include "tool_mount_observation.hpp"
#include "tool_mount_parent_pose.hpp"

#include <cstdio>
#include <algorithm>
#include <cassert>
#include <cmath>
#include <chrono>
#include <thread>
#include <memory>

/** One sensor slot of a state or snapshot, its values copied out of the pool for reading. */
struct SensorView {
    uint64_t sequence;
    uint64_t source_timestamp_ns;
    uint32_t value_count;
    double values[RK_MAX_SENSOR_VALUES];
};
template <typename T> SensorView sensor_of(const T &value, uint32_t slot) {
    const auto &sample = value.sensors[slot];
    SensorView view{sample.sequence, sample.source_timestamp_ns, sample.value_count, {}};
    for (uint32_t i = 0; i < sample.value_count; ++i) view.values[i] = RK_SENSOR_VALUE(value, slot, i);
    return view;
}

// rk_simulation_robot_desc is 1.7 MB. Tests keep it on the heap: with every
// test inlined into main at -O3, stack copies overflow an 8 MB stack.

namespace {

rk_robot_runtime_blueprint blueprint(uint64_t revision) {
    rk_robot_runtime_blueprint value{};
    value.struct_size = sizeof(value);
    value.revision = revision;
    value.joint_count = 1;
    value.link_count = 2;
    value.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t i = 0; i < value.link_count; ++i) {
        value.links[i].mass = 1.0;
        value.links[i].inertia_tensor[0] = value.links[i].inertia_tensor[4] = value.links[i].inertia_tensor[8] = 1.0;
    }
    value.joints[0] = {
        0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0,
        {}, {}, {}, {}, {}, 0, 0, 0, 0,
    };
    value.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    value.joints[0].parent_frame_rotation[3] = 1.0;
    value.joints[0].child_frame_rotation[3] = 1.0;
    value.joints[0].axis[2] = 1.0;
    assert(rk_robot_runtime_blueprint_validate(&value) == RK_OK);
    return value;
}

rk_robot_command target(double position, uint64_t sequence) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = RK_COMMAND_JOINT_TARGETS;
    value.target_count = 1;
    value.targets[0] = {0, RK_TARGET_POSITION, position, 0.0, 0.0};
    return value;
}

rk_robot_command velocity_target(double velocity, uint64_t sequence) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = RK_COMMAND_JOINT_TARGETS;
    value.target_count = 1;
    value.targets[0] = {0, RK_TARGET_VELOCITY, velocity, 0.0, 0.0};
    return value;
}

rk_robot_state snapshot(rk_robot_runtime runtime) {
    rk_robot_state value{};
    value.struct_size = sizeof(value);
    assert(rk_robot_runtime_snapshot(runtime, &value) == RK_OK);
    return value;
}

rk_result from_sim(nksim_result result) {
    switch (result) {
    case NKSIM_OK: return RK_OK;
    case NKSIM_ERROR_INVALID_ARGUMENT: return RK_ERROR_INVALID_ARGUMENT;
    case NKSIM_ERROR_INVALID_HANDLE: return RK_ERROR_INVALID_HANDLE;
    case NKSIM_ERROR_INVALID_STATE: return RK_ERROR_INVALID_STATE;
    case NKSIM_ERROR_OUT_OF_MEMORY: return RK_ERROR_OUT_OF_MEMORY;
    default: return RK_ERROR_BACKEND;
    }
}

// A session an owning test drives directly, with a Simulation joined to it
// (rk_simulation_create_in_session), standing in for the deleted self-owned
// rk_simulation_create() mode.
struct SessionFixture {
    nkscene_scene scene = 0;
    nksim_world world = 0;
    nksim_session session = 0;
    rk_simulation simulation = RK_INVALID_SIMULATION;

    explicit SessionFixture(double fixed_timestep, uint32_t physics_substeps = 1) {
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc world_desc{};
        world_desc.struct_size = sizeof(world_desc);
        world_desc.scene = scene;
        world_desc.fixed_timestep = fixed_timestep;
        world_desc.physics_substeps = physics_substeps;
        world_desc.gravity[2] = -9.81;
        assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
        nksim_session_desc session_desc{};
        session_desc.struct_size = sizeof(session_desc);
        session_desc.scene = scene;
        session_desc.world = world;
        assert(nksim_session_create(&session_desc, &session) == NKSIM_OK);
        assert(rk_simulation_create_in_session(session, &simulation) == RK_OK);
    }
    SessionFixture(const SessionFixture &) = delete;
    SessionFixture &operator=(const SessionFixture &) = delete;
    ~SessionFixture() {
        if (simulation != RK_INVALID_SIMULATION) rk_simulation_destroy(simulation);
        if (session != 0) nksim_session_destroy(session);
        if (world != 0) nksim_world_destroy(world);
        if (scene != 0) nkscene_scene_destroy(scene);
    }
};

// Stand-ins for the deleted rk_simulation_step/start/stop/reset, driving the
// session directly. Losing robotkit's specific rejection codes (for instance
// RK_ERROR_SAFETY_STOPPED) is expected: the session only reports NKSIM_OK or
// a generic backend/invalid-state failure to a caller outside robotkit.
rk_result step(nksim_session session, uint64_t timestamp_ns) {
    return from_sim(nksim_session_step(session, timestamp_ns, nullptr));
}
rk_result start(nksim_session session) { return from_sim(nksim_session_start(session)); }
rk_result stop(nksim_session session) { return from_sim(nksim_session_stop(session)); }
rk_result reset(nksim_session session) { return from_sim(nksim_session_reset(session)); }

nksim_object spawn_object(nksim_session session, uint32_t motion_type, const double position[3],
                          const double rotation[4], const double half_extents[3],
                          double mass = 0.0) {
    nksim_object_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.motion_type = motion_type;
    desc.shape.struct_size = sizeof(desc.shape);
    desc.shape.type = NKSIM_SHAPE_BOX;
    std::copy_n(half_extents, 3, desc.shape.parameters);
    desc.pose.struct_size = sizeof(desc.pose);
    std::copy_n(position, 3, desc.pose.position);
    std::copy_n(rotation, 4, desc.pose.rotation);
    desc.mass = mass;
    nksim_object object = 0;
    assert(nksim_session_create_object(session, &desc, &object) == NKSIM_OK);
    return object;
}

void remove_object(nksim_session session, nksim_object object) {
    assert(nksim_session_destroy_object(session, object) == NKSIM_OK);
}

void object_pose(nksim_session session, nksim_object object, double out_position[3],
                 double out_rotation[4]) {
    nksim_body body = 0;
    assert(nksim_session_get_object_body(session, object, &body) == NKSIM_OK);
    nksim_body_state state{};
    state.struct_size = sizeof(state);
    assert(nksim_session_get_body_state(session, body, &state) == NKSIM_OK);
    std::copy_n(state.position, 3, out_position);
    std::copy_n(state.rotation, 4, out_rotation);
}

void convex_link_and_box_link_build() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    auto model = blueprint(101);
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.rotation[3] = 1.0;
    robot_desc.collision_hull_count[0] = 8;
    for (int index = 0; index < 8; ++index) {
        robot_desc.collision_hull_vertices[index * 3] = (index & 1) ? 0.5 : -0.5;
        robot_desc.collision_hull_vertices[index * 3 + 1] = (index & 2) ? 0.5 : -0.5;
        robot_desc.collision_hull_vertices[index * 3 + 2] = (index & 4) ? 0.5 : -0.5;
    }
    robot_desc.collision_half_extents[3] = 0.2;
    robot_desc.collision_half_extents[4] = 0.3;
    robot_desc.collision_half_extents[5] = 0.4;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    assert(start(session) == RK_OK);
    rk_simulation_presentation presentation = 0;
    assert(rk_simulation_capture_presentation(simulation, &presentation) == RK_OK);
    rk_simulation_presentation_destroy(presentation);
    assert(stop(session) == RK_OK);
    assert(step(session, 0) == RK_OK);
}

void shared_world_steps_once() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;

    const auto first_model = blueprint(11);
    const auto second_model = blueprint(12);
    rk_robot_runtime first = RK_INVALID_ROBOT_RUNTIME;
    rk_robot_runtime second = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &first_model, nullptr, &first) == RK_OK);
    assert(rk_simulation_add_robot(simulation, &second_model, nullptr, &second) == RK_OK);

    const auto first_command = target(0.4, 1);
    const auto second_command = target(-0.3, 1);
    assert(rk_robot_runtime_submit(first, &first_command) == RK_OK);
    assert(rk_robot_runtime_submit(second, &second_command) == RK_OK);

    // Participating runtimes cannot own the shared simulation clock.
    assert(rk_robot_runtime_start(first) == RK_ERROR_INVALID_STATE);
    assert(step(session, 1000) == RK_OK);
    rk_simulation_clock clock{};
    clock.struct_size = sizeof(clock);
    assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
    assert(clock.step_index == 1);
    assert(std::abs(clock.simulation_time - 0.01) < 1e-12);

    const auto first_state = snapshot(first);
    const auto second_state = snapshot(second);
    assert(first_state.sequence == 1);
    assert(second_state.sequence == 1);
    assert(first_state.source_timestamp_ns == 10000000);
    assert(second_state.source_timestamp_ns == 10000000);
    assert(first_state.received_timestamp_ns > 1000);
    assert(second_state.received_timestamp_ns >= first_state.received_timestamp_ns);
    assert(first_state.sensors[1].sequence == 0); // IMU derivative needs two samples.
    // F4: joint-connected links now genuinely rotate with their commanded
    // joint position instead of staying at their identity rest orientation,
    // so each robot's small link box presents a slightly different face to
    // the other robot's LIDAR ray than the pre-F4 (always axis-aligned) box.
    assert(std::abs(sensor_of(first_state, 2).values[0] - 0.947662419923) < 1e-9);
    assert(std::abs(sensor_of(second_state, 2).values[4] - 0.945714778581) < 1e-9);
    assert(sensor_of(first_state, 2).values[4] == 10.0); // Own geometry excluded.
    assert(std::abs(first_state.position[0] - 0.4) < 1e-12);
    assert(std::abs(second_state.position[0] + 0.3) < 1e-12);

    rk_robot_runtime late = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &first_model, nullptr, &late) ==
           RK_ERROR_INVALID_STATE);

    assert(step(session, 2000) == RK_OK);
    assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
    assert(clock.step_index == 2);
    assert(snapshot(first).sequence == 2);
    assert(snapshot(second).sequence == 2);
    assert(snapshot(first).sensors[1].sequence == 1);
    assert(std::abs(sensor_of(snapshot(first), 1).values[5] - 9.81) < 1e-9);

    rk_simulation_presentation presentation = RK_INVALID_SIMULATION_PRESENTATION;
    assert(rk_simulation_capture_presentation(simulation, &presentation) == RK_OK);
    rk_simulation_presentation_info presentation_info{};
    presentation_info.struct_size = sizeof(presentation_info);
    assert(rk_simulation_presentation_get_info(presentation, &presentation_info) == RK_OK);
    assert(presentation_info.step_index == 2 && presentation_info.pose_count == 6);
    assert(std::abs(presentation_info.simulation_time - 0.02) < 1e-12);
    bool found_first_base = false;
    for (uint32_t index = 0; index < presentation_info.pose_count; ++index) {
        rk_simulation_presentation_pose item{};
        item.struct_size = sizeof(item);
        assert(rk_simulation_presentation_get_pose(presentation, index, &item) == RK_OK);
        if (item.kind == RK_SIMULATION_PRESENTATION_ROBOT_BASE && item.robot_index == 0) {
            found_first_base = true;
            assert(std::abs(item.position[0]) < 1e-6);
        }
    }
    assert(found_first_base);
    rk_simulation_presentation_destroy(presentation);

    assert(stop(session) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    pose.rotation[3] = 1.0;
    pose.position[0] = 4.0;
    assert(rk_simulation_teleport_robot(simulation, 0, &pose) == RK_OK);
    rk_simulation_pose observed_pose{};
    observed_pose.struct_size = sizeof(observed_pose);
    assert(rk_simulation_get_robot_pose(simulation, 0, &observed_pose) == RK_OK);
    assert(std::abs(observed_pose.position[0] - 4.0) < 1e-6);
    assert(rk_simulation_get_link_pose(simulation, 0, 0, &observed_pose) == RK_OK);
    assert(std::abs(observed_pose.position[0] - 4.0) < 1e-6);
    assert(rk_simulation_reset_robot(simulation, 0) == RK_OK);
    assert(snapshot(first).sequence == 0);
    // Environment bodies are session objects now, not simulation-owned ones.
    const double object_position[3] = {0.0, 0.0, 0.0};
    const double object_rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double object_half_extents[3] = {0.25, 0.25, 0.25};
    auto object = spawn_object(session, NKSIM_MOTION_STATIC, object_position, object_rotation,
        object_half_extents);
    assert(object != NKSIM_INVALID_OBJECT);
    pose.position[2] = 2.0;
    nksim_pose object_target{};
    object_target.struct_size = sizeof(object_target);
    std::copy_n(pose.position, 3, object_target.position);
    std::copy_n(pose.rotation, 4, object_target.rotation);
    assert(nksim_session_teleport_object(session, object, &object_target) == NKSIM_OK);
    double read_position[3], read_rotation[4];
    object_pose(session, object, read_position, read_rotation);
    assert(std::abs(read_position[2] - 2.0) < 1e-6);
    assert(rk_simulation_capture_presentation(simulation, &presentation) == RK_OK);
    presentation_info = {};
    presentation_info.struct_size = sizeof(presentation_info);
    assert(rk_simulation_presentation_get_info(presentation, &presentation_info) == RK_OK);
    assert(presentation_info.pose_count == 6); // Robot poses only; the object is read from the session.
    rk_simulation_presentation_destroy(presentation);
    remove_object(session, object);
    assert(reset(session) == RK_OK);
    assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
    assert(clock.step_index == 0);

    rk_simulation_destroy(simulation);
    rk_robot_state destroyed{};
    destroyed.struct_size = sizeof(destroyed);
    assert(rk_robot_runtime_snapshot(first, &destroyed) == RK_ERROR_INVALID_HANDLE);
}

// A command a robot rejects faults that robot alone: the shared tick still
// advances every other robot, and neither loses its own commands.
void rejected_command_faults_only_its_robot() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = blueprint(21);
    rk_robot_runtime first = RK_INVALID_ROBOT_RUNTIME;
    rk_robot_runtime second = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &first) == RK_OK);
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &second) == RK_OK);

    auto first_target = target(0.8, 1);
    first_target.targets[0].max_rate = 2.0;
    rk_robot_command emergency{};
    emergency.struct_size = sizeof(emergency);
    emergency.sequence = 1;
    emergency.kind = RK_COMMAND_EMERGENCY_STOP;
    const auto rejected_target = target(-0.8, 2);
    assert(rk_robot_runtime_submit(first, &first_target) == RK_OK);
    assert(rk_robot_runtime_submit(second, &emergency) == RK_OK);
    assert(rk_robot_runtime_submit(second, &rejected_target) == RK_OK);
    /* Emergency stop arbitrates over the later motion request in one cycle. */
    assert(step(session, 100) == RK_OK);
    assert(std::abs(snapshot(first).position[0] - 0.02) < 1e-12);

    rk_simulation_clock clock{};
    clock.struct_size = sizeof(clock);
    assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
    assert(clock.step_index == 1);

    const auto rejected_after_stop = target(-0.8, 3);
    assert(rk_robot_runtime_submit(second, &rejected_after_stop) == RK_OK);
    auto more_first = target(0.8, 2);
    more_first.targets[0].max_rate = 2.0;
    assert(rk_robot_runtime_submit(first, &more_first) == RK_OK);
    assert(step(session, 200) == RK_OK);
    assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
    assert(clock.step_index == 2);
    assert(std::abs(snapshot(first).position[0] - 0.04) < 1e-12); // Its command was not lost.
    assert(snapshot(second).safety == RK_SAFETY_EMERGENCY_STOP);
    assert(std::abs(snapshot(second).position[0]) < 1e-12);

    rk_robot_command clear_stop{};
    clear_stop.struct_size = sizeof(clear_stop);
    clear_stop.sequence = 4;
    clear_stop.kind = RK_COMMAND_RESET_SAFETY;
    assert(rk_robot_runtime_submit(second, &clear_stop) == RK_OK);
    assert(step(session, 300) == RK_OK);
    assert(snapshot(second).safety == RK_SAFETY_READY);
    assert(std::abs(snapshot(first).position[0] - 0.06) < 1e-12);
}

/** Waits until a running session has stepped past `step_index`. */
void wait_for_step_after(rk_simulation simulation, uint64_t step_index) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    for (;;) {
        rk_simulation_clock clock{};
        clock.struct_size = sizeof(clock);
        assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
        if (clock.step_index > step_index)
            return;
        assert(std::chrono::steady_clock::now() < deadline && "the realtime session did not step");
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
}

void realtime_presentation_keeps_one_revision() {
    SessionFixture fixture(0.005);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = blueprint(21);
    rk_robot_runtime runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &runtime) == RK_OK);
    assert(start(session) == RK_OK);
    wait_for_step_after(simulation, 0);

    rk_simulation_presentation presentation = RK_INVALID_SIMULATION_PRESENTATION;
    assert(rk_simulation_capture_presentation(simulation, &presentation) == RK_OK);
    rk_simulation_presentation_info captured{};
    captured.struct_size = sizeof(captured);
    assert(rk_simulation_presentation_get_info(presentation, &captured) == RK_OK);
    assert(captured.step_index > 0 && captured.pose_count == 3);
    wait_for_step_after(simulation, captured.step_index);
    rk_simulation_presentation_info reread{};
    reread.struct_size = sizeof(reread);
    assert(rk_simulation_presentation_get_info(presentation, &reread) == RK_OK);
    assert(reread.step_index == captured.step_index &&
           reread.simulation_time == captured.simulation_time &&
           reread.pose_count == captured.pose_count);
    rk_simulation_clock live{};
    live.struct_size = sizeof(live);
    assert(rk_simulation_get_clock(simulation, &live) == RK_OK);
    assert(live.step_index > captured.step_index);

    rk_simulation_presentation_destroy(presentation);
    assert(stop(session) == RK_OK);
    rk_simulation_destroy(simulation);
}

void velocity_targets_advance_joint_coordinates() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = blueprint(31);
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const auto command = velocity_target(2.0, 1);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, 100) == RK_OK);
    auto state = snapshot(robot);
    assert(std::abs(state.velocity[0] - 2.0) < 1e-12);
    assert(std::abs(state.position[0] - 0.02) < 1e-12);
    assert(step(session, 200) == RK_OK);
    state = snapshot(robot);
    assert(std::abs(state.position[0] - 0.04) < 1e-12);
    rk_simulation_destroy(simulation);
}

void sensor_geometry_and_reset() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    auto model = blueprint(1);
    // Root identity must follow topology, not link array order.
    model.joints[0].parent_link = 1;
    model.joints[0].child_link = 0;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const double box_position[3] = {2.0, 0.0, 0.0};
    const double box_rotation[4] = {0.0, 0.0, std::sqrt(0.5), std::sqrt(0.5)}; // quarter turn
    const double box_half_extents[3] = {0.5, 0.25, 0.25};
    auto object = spawn_object(session, NKSIM_MOTION_STATIC, box_position, box_rotation,
        box_half_extents);
    assert(step(session, 100) == RK_OK);
    const auto before = snapshot(robot);
    assert(std::abs(sensor_of(before, 2).values[0] - 1.75) < 1e-6);
    assert(sensor_of(before, 2).values[2] == 10.0);
    assert(step(session, 200) == RK_OK);
    assert(snapshot(robot).sensors[1].sequence == 1);
    assert(std::abs(sensor_of(snapshot(robot), 1).values[5] - 9.81) < 1e-9);
    assert(before.sensors[1].sequence == 0); // Old observation remains unchanged.
    assert(stop(session) == RK_OK);
    assert(reset(session) == RK_OK);
    assert(snapshot(robot).sensor_count == 0);
    assert(step(session, 300) == RK_OK);
    assert(snapshot(robot).sensors[1].sequence == 0);
    assert(std::abs(sensor_of(snapshot(robot), 2).values[0] - 1.75) < 1e-6);
    assert(stop(session) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    pose.rotation[1] = std::sqrt(0.5);
    pose.rotation[3] = std::sqrt(0.5);
    assert(rk_simulation_teleport_robot(simulation, 0, &pose) == RK_OK);
    assert(step(session, 400) == RK_OK);
    assert(snapshot(robot).sensors[1].sequence == 0); // Teleport primes derivative.
    assert(step(session, 500) == RK_OK);
    assert(std::abs(sensor_of(snapshot(robot), 1).values[3] + 9.81) < 1e-9);
    assert(std::abs(sensor_of(snapshot(robot), 1).values[5]) < 1e-9);
    assert(stop(session) == RK_OK);
    pose.rotation[1] = 0.0;
    pose.rotation[3] = 1.0;
    assert(rk_simulation_teleport_robot(simulation, 0, &pose) == RK_OK);
    remove_object(session, object);
    assert(step(session, 600) == RK_OK);
    assert(sensor_of(snapshot(robot), 2).values[0] == 10.0);
    rk_simulation_destroy(simulation);

    // Free fall: accelerometer measures specific force, not gravity itself.
    const double identity[4] = {0, 0, 0, 1};
    const double gravity[3] = {0, 0, -9.81};
    const double gyro[3] = {1, 2, 3};
    double imu[6];
    robotkit::sensors::imu(identity, gyro, gravity, gravity, imu);
    for (int i = 0; i < 3; ++i) {
        assert(imu[i] == gyro[i]);
        assert(imu[i + 3] == 0.0);
    }
}

void driving_base_keeps_owner_sensors_and_reset_pose() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = blueprint(1);
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    pose.rotation[3] = 1.0;
    rk_simulation_pose observed{};
    observed.struct_size = sizeof(observed);

    assert(step(session, 100) == RK_OK);
    assert(step(session, 200) == RK_OK);
    assert(snapshot(robot).sensors[1].sequence == 1);
    // Driving between external steps keeps the derivative history: the IMU
    // publishes on every tick instead of re-priming after each pose update.
    // The base moves with the driven motion, 0.1 m per 0.01 s tick = 10 m/s:
    // the accelerometer sees the 0 -> 10 m/s step once, then only gravity.
    for (int tick = 1; tick <= 5; ++tick) {
        pose.position[0] = 0.1 * tick;
        assert(rk_simulation_drive_robot_base(simulation, 0, &pose) == RK_OK);
        assert(step(session, 200 + 100 * tick) == RK_OK);
        const auto imu = sensor_of(snapshot(robot), 1);
        assert(imu.sequence == static_cast<uint64_t>(1 + tick));
        assert(std::abs(imu.values[3] - (tick == 1 ? 1000.0 : 0.0)) < 1e-2);
        assert(std::abs(imu.values[4]) < 1e-9 && std::abs(imu.values[5] - 9.81) < 1e-9);
        for (int axis = 0; axis < 3; ++axis) assert(std::abs(imu.values[axis]) < 1e-9);
        assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
        assert(std::abs(observed.position[0] - 0.1 * tick) < 1e-6);
    }
    // Turning the driven base 0.01 rad per tick is a 1 rad/s yaw rate.
    for (int tick = 1; tick <= 3; ++tick) {
        pose.rotation[2] = std::sin(0.005 * tick);
        pose.rotation[3] = std::cos(0.005 * tick);
        assert(rk_simulation_drive_robot_base(simulation, 0, &pose) == RK_OK);
        assert(step(session, 700 + 100 * tick) == RK_OK);
        const auto imu = sensor_of(snapshot(robot), 1);
        assert(std::abs(imu.values[2] - 1.0) < 1e-3);
        assert(std::abs(imu.values[0]) < 1e-6 && std::abs(imu.values[1]) < 1e-6);
    }
    pose.rotation[2] = 0.0;
    pose.rotation[3] = 1.0;
    rk_simulation_clock clock{};
    clock.struct_size = sizeof(clock);
    assert(rk_simulation_get_clock(simulation, &clock) == RK_OK);
    assert(clock.step_index == 10);

    // Driving is also accepted by the realtime owner without stopping it.
    assert(start(session) == RK_OK);
    pose.position[0] = 1.5;
    assert(rk_simulation_drive_robot_base(simulation, 0, &pose) == RK_OK);
    for (int attempt = 0; attempt < 200; ++attempt) {
        assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
        if (std::abs(observed.position[0] - 1.5) < 1e-6) break;
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    assert(std::abs(observed.position[0] - 1.5) < 1e-6);
    assert(step(session, 1000) == RK_ERROR_INVALID_STATE); // Still running.
    assert(stop(session) == RK_OK);

    // Driving never replaces the reset pose, including the kinematic node.
    assert(rk_simulation_reset_robot(simulation, 0) == RK_OK);
    assert(step(session, 2000) == RK_OK);
    assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
    assert(std::abs(observed.position[0]) < 1e-6);

    pose.rotation[3] = 2.0;
    assert(rk_simulation_drive_robot_base(simulation, 0, &pose) == RK_ERROR_INVALID_ARGUMENT);
    pose.rotation[3] = 1.0;
    assert(rk_simulation_drive_robot_base(simulation, 1, &pose) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_drive_robot_base(simulation, 0, nullptr) == RK_ERROR_INVALID_ARGUMENT);
    rk_simulation_destroy(simulation);
}

rk_robot_runtime_blueprint wheeled_blueprint() {
    rk_robot_runtime_blueprint value{};
    value.struct_size = sizeof(value);
    value.revision = 7;
    value.joint_count = 2;
    value.link_count = 3;
    value.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t i = 0; i < value.link_count; ++i) {
        value.links[i].mass = 1.0;
        value.links[i].inertia_tensor[0] = value.links[i].inertia_tensor[4] =
            value.links[i].inertia_tensor[8] = 1.0;
    }
    for (uint32_t joint = 0; joint < value.joint_count; ++joint) {
        value.joints[joint] = {joint, RK_RUNTIME_JOINT_REVOLUTE, 0, joint + 1,
                               -1000.0, 1000.0, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    value.joints[joint].limit_flags |= RK_LIMIT_EFFORT;
        value.joints[joint].parent_frame_rotation[3] = 1.0;
        value.joints[joint].child_frame_rotation[3] = 1.0;
        value.joints[joint].axis[1] = 1.0;
    }
    assert(rk_robot_runtime_blueprint_validate(&value) == RK_OK);
    return value;
}

rk_robot_command wheel_targets(double left, double right, uint64_t sequence,
                               double max_rate = 0.0) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = RK_COMMAND_JOINT_TARGETS;
    value.target_count = 2;
    value.targets[0] = {0, RK_TARGET_VELOCITY, left, max_rate, 0.0};
    value.targets[1] = {1, RK_TARGET_VELOCITY, right, max_rate, 0.0};
    return value;
}

rk_robot_command lifecycle(rk_command_kind kind, uint64_t sequence) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = kind;
    return value;
}

SessionFixture make_fixture(double timestep) {
    return SessionFixture(timestep);
}

void normal_stop_zeroes_wheel_velocities() {
    auto fixture = make_fixture(0.01);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = wheeled_blueprint();
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    uint64_t sequence = 0;
    uint64_t time = 0;
    auto command = wheel_targets(2.0, 3.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    auto state = snapshot(robot);
    assert(state.velocity[0] == 2.0 && state.velocity[1] == 3.0);
    assert(std::abs(state.position[0] - 0.04) < 1e-12);

    // A normal stop halts the wheels in the physics backend at once; wheel
    // odometry (encoder positions) stops changing although nothing latches.
    command = lifecycle(RK_COMMAND_STOP, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    const auto stopped = snapshot(robot);
    assert(stopped.mode == RK_ROBOT_MODE_STOPPING && stopped.safety == RK_SAFETY_STOPPING);
    assert(stopped.velocity[0] == 0.0 && stopped.velocity[1] == 0.0);
    for (int tick = 0; tick < 5; ++tick) {
        assert(step(session, time += 100) == RK_OK);
        state = snapshot(robot);
        assert(state.velocity[0] == 0.0 && state.velocity[1] == 0.0);
        assert(state.position[0] == stopped.position[0]);
        assert(state.position[1] == stopped.position[1]);
        assert(sensor_of(state, 0).values[0] == stopped.position[0]); // Encoder sample.
    }

    // A new command resumes motion without a safety reset.
    command = wheel_targets(1.0, 1.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    state = snapshot(robot);
    assert(state.mode == RK_ROBOT_MODE_TRACKING && state.velocity[0] == 1.0);
    assert(state.position[0] > stopped.position[0]);
    rk_simulation_destroy(simulation);
}

rk_simulation_differential_drive_state drive_state(rk_simulation simulation) {
    rk_simulation_differential_drive_state value{};
    value.struct_size = sizeof(value);
    assert(rk_simulation_get_differential_drive_state(simulation, 0, &value) == RK_OK);
    return value;
}

void differential_drive_follows_applied_wheel_targets() {
    constexpr double dt = 0.02;
    auto fixture = make_fixture(dt);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = wheeled_blueprint();
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const double start_yaw = 0.5;
    rk_simulation_pose start{};
    start.struct_size = sizeof(start);
    start.position[0] = 1.0;
    start.position[1] = 2.0;
    start.position[2] = 0.3;
    start.rotation[2] = std::sin(start_yaw * 0.5);
    start.rotation[3] = std::cos(start_yaw * 0.5);
    assert(rk_simulation_teleport_robot(simulation, 0, &start) == RK_OK);

    rk_simulation_differential_drive_desc drive{};
    drive.struct_size = sizeof(drive);
    drive.left_wheel_joint = 0;
    drive.right_wheel_joint = 1;
    drive.wheel_radius = 0.1;
    drive.track_width = 0.5;
    auto invalid = drive;
    invalid.right_wheel_joint = 0;
    assert(rk_simulation_set_differential_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.right_wheel_joint = 2;
    assert(rk_simulation_set_differential_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.wheel_radius = 0.0;
    assert(rk_simulation_set_differential_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.struct_size = 0;
    assert(rk_simulation_set_differential_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_differential_drive(simulation, 1, &drive) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_differential_drive(simulation, 0, nullptr) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_differential_drive(simulation, 0, &drive) == RK_OK);
    auto plant = drive_state(simulation);
    assert(plant.enabled == 1 && plant.x == 1.0 && plant.y == 2.0 && plant.height == 0.3);
    assert(std::abs(plant.yaw - start_yaw) < 1e-12);

    // Targets submitted straight to the robot drive the base on the same tick
    // they are applied. 5 rad/s on 0.1 m wheels is 0.5 m/s: 0.01 m per tick.
    uint64_t sequence = 0;
    uint64_t time = 0;
    auto command = wheel_targets(5.0, 5.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    plant = drive_state(simulation);
    assert(plant.left_wheel_rate == 5.0 && plant.right_wheel_rate == 5.0);
    assert(std::abs(plant.x - (1.0 + 0.01 * std::cos(start_yaw))) < 1e-12);
    assert(std::abs(plant.y - (2.0 + 0.01 * std::sin(start_yaw))) < 1e-12);
    for (int tick = 1; tick < 10; ++tick)
        assert(step(session, time += 100) == RK_OK);
    plant = drive_state(simulation);
    assert(std::abs(plant.x - (1.0 + 0.1 * std::cos(start_yaw))) < 1e-12);
    assert(std::abs(plant.y - (2.0 + 0.1 * std::sin(start_yaw))) < 1e-12);
    assert(std::abs(plant.yaw - start_yaw) < 1e-12 && plant.height == 0.3);
    rk_simulation_pose observed{};
    observed.struct_size = sizeof(observed);
    assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
    assert(std::abs(observed.position[0] - plant.x) < 1e-6);
    assert(std::abs(observed.position[1] - plant.y) < 1e-6);
    assert(std::abs(observed.position[2] - 0.3) < 1e-6);
    // Straight at constant speed: no rotation, no acceleration beyond gravity.
    auto imu = sensor_of(snapshot(robot), 1);
    assert(imu.sequence > 0);
    for (int axis = 0; axis < 3; ++axis) assert(std::abs(imu.values[axis]) < 1e-4);
    assert(std::abs(imu.values[3]) < 1e-2 && std::abs(imu.values[4]) < 1e-2);
    assert(std::abs(imu.values[5] - 9.81) < 1e-6);

    // Arc at 0.5 m/s and 1 rad/s: wheels 2.5 and 7.5 rad/s. The gyro reads
    // the yaw rate and the accelerometer the 0.5 m/s^2 centripetal pull to
    // the left in the body frame.
    command = wheel_targets(2.5, 7.5, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    const double arc_start_yaw = plant.yaw;
    for (int tick = 0; tick < 5; ++tick)
        assert(step(session, time += 100) == RK_OK);
    plant = drive_state(simulation);
    assert(std::abs(plant.yaw - (arc_start_yaw + 5 * dt)) < 1e-12);
    imu = sensor_of(snapshot(robot), 1);
    assert(std::abs(imu.values[2] - 1.0) < 1e-3);
    assert(std::abs(imu.values[0]) < 1e-4 && std::abs(imu.values[1]) < 1e-4);
    assert(std::abs(imu.values[3]) < 2e-2);
    assert(std::abs(imu.values[4] - 0.5) < 2e-2);

    // The runtime clamps each wheel at its max rate; the plant uses the
    // clamped, applied rate rather than the requested one.
    command = wheel_targets(4.25, 11.75, ++sequence, 10.0);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    plant = drive_state(simulation);
    assert(plant.left_wheel_rate == 4.25 && plant.right_wheel_rate == 10.0);

    // A normal stop halts the base on the tick it is applied.
    command = lifecycle(RK_COMMAND_STOP, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    const auto before_stop = drive_state(simulation);
    assert(step(session, time += 100) == RK_OK);
    plant = drive_state(simulation);
    assert(plant.left_wheel_rate == 0.0 && plant.right_wheel_rate == 0.0);
    assert(plant.x == before_stop.x && plant.y == before_stop.y && plant.yaw == before_stop.yaw);
    for (int tick = 0; tick < 3; ++tick)
        assert(step(session, time += 100) == RK_OK);
    assert(drive_state(simulation).x == before_stop.x);
    imu = sensor_of(snapshot(robot), 1);
    for (int axis = 0; axis < 3; ++axis) assert(std::abs(imu.values[axis]) < 1e-4);

    // An emergency stop halts it too, and a safety reset does not resume the
    // cleared targets.
    command = wheel_targets(5.0, 5.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    command = lifecycle(RK_COMMAND_EMERGENCY_STOP, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    const auto before_estop = drive_state(simulation);
    assert(step(session, time += 100) == RK_OK);
    assert(drive_state(simulation).x == before_estop.x);
    command = lifecycle(RK_COMMAND_RESET_SAFETY, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 3; ++tick)
        assert(step(session, time += 100) == RK_OK);
    assert(drive_state(simulation).x == before_estop.x);

    // Placing the base mid-motion is a jump, not a velocity: the plant carries
    // on from the new pose and the accelerometer sees no spike.
    command = wheel_targets(5.0, 5.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 3; ++tick)
        assert(step(session, time += 100) == RK_OK);
    const auto moving = drive_state(simulation);
    rk_simulation_pose placed{};
    placed.struct_size = sizeof(placed);
    placed.position[0] = moving.x;
    placed.position[1] = moving.y + 0.6;
    placed.position[2] = 0.3;
    placed.rotation[2] = std::sin(moving.yaw * 0.5);
    placed.rotation[3] = std::cos(moving.yaw * 0.5);
    const auto imu_sequence = snapshot(robot).sensors[1].sequence;
    assert(rk_simulation_place_robot_base(simulation, 0, &placed) == RK_OK);
    plant = drive_state(simulation);
    assert(plant.x == moving.x && plant.y == moving.y + 0.6 &&
           std::abs(plant.yaw - moving.yaw) < 1e-12);
    for (int tick = 0; tick < 2; ++tick) {
        assert(step(session, time += 100) == RK_OK);
        imu = sensor_of(snapshot(robot), 1);
        assert(imu.sequence == imu_sequence + 1 + tick); // Sensors keep running.
        assert(std::abs(imu.values[3]) < 1e-2 && std::abs(imu.values[4]) < 1e-2);
    }
    plant = drive_state(simulation);
    assert(std::abs(plant.x - (moving.x + 0.02 * std::cos(moving.yaw))) < 1e-12);
    assert(std::abs(plant.y - (moving.y + 0.6 + 0.02 * std::sin(moving.yaw))) < 1e-12);

    // Teleport does not change the authored reset pose. Reset returns the
    // plant to the original zero pose, at rest.
    assert(stop(session) == RK_OK);
    assert(rk_simulation_reset_robot(simulation, 0) == RK_OK);
    plant = drive_state(simulation);
    assert(plant.x == 0.0 && plant.y == 0.0 && std::abs(plant.yaw) < 1e-12);
    assert(step(session, time += 100) == RK_OK);
    assert(drive_state(simulation).x == 0.0);
    assert(rk_simulation_clear_differential_drive(simulation, 0) == RK_OK);
    assert(drive_state(simulation).enabled == 0);
    assert(rk_simulation_clear_differential_drive(simulation, 1) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_place_robot_base(simulation, 0, nullptr) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_place_robot_base(simulation, 1, &placed) == RK_ERROR_INVALID_ARGUMENT);
    rk_simulation_destroy(simulation);
}

// Scene nodes are single precision: 1000 m out a float step is ~6e-5 m, so a
// velocity differenced from node poses at 50 Hz is off by ~3e-3 m/s and an
// IMU differencing that reads ~0.15 m/s^2 of noise. The plant and base drives
// hand SimKit their exact double-precision twist instead.
void driven_base_far_from_origin_reads_exact_imu() {
    constexpr double dt = 0.02;
    auto fixture = make_fixture(dt);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = wheeled_blueprint();
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const double yaw = 0.7;
    rk_simulation_pose start{};
    start.struct_size = sizeof(start);
    start.position[0] = 1000.0;
    start.position[1] = -1000.0;
    start.position[2] = 0.3;
    start.rotation[2] = std::sin(yaw * 0.5);
    start.rotation[3] = std::cos(yaw * 0.5);
    assert(rk_simulation_teleport_robot(simulation, 0, &start) == RK_OK);
    rk_simulation_differential_drive_desc drive{};
    drive.struct_size = sizeof(drive);
    drive.left_wheel_joint = 0;
    drive.right_wheel_joint = 1;
    drive.wheel_radius = 0.1;
    drive.track_width = 0.5;
    assert(rk_simulation_set_differential_drive(simulation, 0, &drive) == RK_OK);

    // 7 rad/s on 0.1 m wheels: 0.7 m/s straight ahead.
    uint64_t sequence = 0, time = 0;
    auto command = wheel_targets(7.0, 7.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 3; ++tick)
        assert(step(session, time += 100) == RK_OK);
    for (int tick = 0; tick < 100; ++tick) {
        assert(step(session, time += 100) == RK_OK);
        const auto imu = sensor_of(snapshot(robot), 1);
        for (int axis = 0; axis < 3; ++axis) assert(std::abs(imu.values[axis]) < 1e-9);
        assert(std::abs(imu.values[3]) < 1e-6 && std::abs(imu.values[4]) < 1e-6);
        assert(std::abs(imu.values[5] - 9.81) < 1e-6);
    }
    const auto plant = drive_state(simulation);
    rk_simulation_pose observed{};
    observed.struct_size = sizeof(observed);
    assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
    // The body holds the plant's double-precision pose, not the float node.
    assert(std::abs(observed.position[0] - plant.x) < 1e-9);
    assert(std::abs(observed.position[1] - plant.y) < 1e-9);
    assert(std::abs(plant.x - (1000.0 + 0.014 * 103 * std::cos(yaw))) < 1e-9);

    // After a stop the base rests where the plant left it, reading gravity.
    command = lifecycle(RK_COMMAND_STOP, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 3; ++tick)
        assert(step(session, time += 100) == RK_OK);
    auto imu = sensor_of(snapshot(robot), 1);
    assert(std::abs(imu.values[3]) < 1e-6 && std::abs(imu.values[4]) < 1e-6);
    assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
    assert(observed.position[0] == drive_state(simulation).x);

    // Poses driven from outside are differenced in double precision too.
    assert(rk_simulation_clear_differential_drive(simulation, 0) == RK_OK);
    rk_simulation_pose pose = observed;
    const double from_x = observed.position[0];
    for (int tick = 1; tick <= 50; ++tick) {
        pose.position[0] = from_x + 0.013 * tick;
        assert(rk_simulation_drive_robot_base(simulation, 0, &pose) == RK_OK);
        assert(step(session, time += 100) == RK_OK);
        if (tick < 3) continue; // Start-up step, then the IMU's first difference.
        imu = sensor_of(snapshot(robot), 1);
        assert(std::abs(imu.values[3]) < 1e-6 && std::abs(imu.values[4]) < 1e-6);
        assert(std::abs(imu.values[5] - 9.81) < 1e-6);
    }
    rk_simulation_destroy(simulation);
}

// A ground robot rolls on the level floor: the plant keeps the base's authored
// roll and pitch (turning them with the heading) instead of snapping upright.
// A right wheel whose joint turns about -Y (its motor shaft points outward)
// rolls backward on a positive rate: flagged reversed, opposite joint rates
// drive the base straight ahead, and the state reports the joint rates.
void differential_drive_reads_reversed_wheels() {
    auto fixture = make_fixture(0.02);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = wheeled_blueprint();
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    rk_simulation_differential_drive_desc drive{};
    drive.struct_size = sizeof(drive);
    drive.left_wheel_joint = 0;
    drive.right_wheel_joint = 1;
    drive.wheel_radius = 0.1;
    drive.track_width = 0.5;
    drive.reversed_wheels = 4;
    assert(rk_simulation_set_differential_drive(simulation, 0, &drive) == RK_ERROR_INVALID_ARGUMENT);
    drive.reversed_wheels = RK_DRIVE_REVERSED_RIGHT;
    assert(rk_simulation_set_differential_drive(simulation, 0, &drive) == RK_OK);
    const auto start = drive_state(simulation);
    uint64_t time = 0;
    auto command = wheel_targets(5.0, -5.0, 1);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 10; ++tick)
        assert(step(session, time += 100) == RK_OK);
    auto plant = drive_state(simulation);
    assert(plant.left_wheel_rate == 5.0 && plant.right_wheel_rate == -5.0);
    assert(std::abs(plant.x - (start.x + 0.1)) < 1e-12 && std::abs(plant.y - start.y) < 1e-12);
    assert(std::abs(plant.yaw - start.yaw) < 1e-12);
    // Equal rates now spin the base in place, counter-clockwise for positive.
    command = wheel_targets(-5.0, -5.0, 2);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    assert(step(session, time += 100) == RK_OK);
    const auto turned = drive_state(simulation);
    assert(std::abs(turned.x - plant.x) < 1e-12 && turned.yaw > plant.yaw);
    rk_simulation_destroy(simulation);
}

void differential_drive_keeps_authored_tilt() {
    constexpr double dt = 0.02;
    auto fixture = make_fixture(dt);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = wheeled_blueprint();
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const double roll = 0.1, pitch = -0.05, yaw = 0.3;
    const double qx[4] = {std::sin(roll * 0.5), 0.0, 0.0, std::cos(roll * 0.5)};
    const double qy[4] = {0.0, std::sin(pitch * 0.5), 0.0, std::cos(pitch * 0.5)};
    const double qz[4] = {0.0, 0.0, std::sin(yaw * 0.5), std::cos(yaw * 0.5)};
    double tilt[4], start_rotation[4];
    robotkit::sensors::multiply(qy, qx, tilt); // Roll and pitch, heading removed.
    robotkit::sensors::multiply(qz, tilt, start_rotation);
    rk_simulation_pose start{};
    start.struct_size = sizeof(start);
    start.position[0] = 1.0;
    start.position[1] = 2.0;
    start.position[2] = 0.3;
    std::copy_n(start_rotation, 4, start.rotation);
    assert(rk_simulation_teleport_robot(simulation, 0, &start) == RK_OK);
    rk_simulation_differential_drive_desc drive{};
    drive.struct_size = sizeof(drive);
    drive.left_wheel_joint = 0;
    drive.right_wheel_joint = 1;
    drive.wheel_radius = 0.1;
    drive.track_width = 0.5;
    assert(rk_simulation_set_differential_drive(simulation, 0, &drive) == RK_OK);
    auto plant = drive_state(simulation);
    assert(std::abs(plant.yaw - yaw) < 1e-12 && plant.height == 0.3);

    // Arc at 0.5 m/s and 1 rad/s.
    uint64_t sequence = 0, time = 0;
    auto command = wheel_targets(2.5, 7.5, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    rk_simulation_pose observed{};
    observed.struct_size = sizeof(observed);
    for (int tick = 1; tick <= 20; ++tick) {
        assert(step(session, time += 100) == RK_OK);
        plant = drive_state(simulation);
        assert(std::abs(plant.yaw - (yaw + tick * dt)) < 1e-12);
        assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
        // Planar motion at the seeded height; the plant reports the same pose.
        assert(std::abs(observed.position[0] - plant.x) < 1e-12);
        assert(std::abs(observed.position[1] - plant.y) < 1e-12);
        assert(observed.position[2] == 0.3 && plant.height == 0.3);
        // Rotation is the heading about world Z composed with the authored tilt.
        const double heading[4] = {0.0, 0.0, std::sin(plant.yaw * 0.5),
                                   std::cos(plant.yaw * 0.5)};
        double expected[4];
        robotkit::sensors::multiply(heading, tilt, expected);
        const double sign = expected[3] * observed.rotation[3] < 0.0 ? -1.0 : 1.0;
        for (int axis = 0; axis < 4; ++axis)
            assert(std::abs(observed.rotation[axis] - sign * expected[axis]) < 1e-12);
        if (tick < 3) continue;
        // The gyro reads the world-Z turn rate in the tilted body frame.
        const double world_rate[3] = {0.0, 0.0, 1.0};
        double body_rate[3];
        robotkit::sensors::rotate(observed.rotation, world_rate, body_rate, true);
        const auto imu = sensor_of(snapshot(robot), 1);
        for (int axis = 0; axis < 3; ++axis)
            assert(std::abs(imu.values[axis] - body_rate[axis]) < 1e-9);
    }
    // Plant x/y still follow the planar arc: 20 ticks at 0.01 m, 0.02 rad each.
    const double radius = 0.5;
    const double end_yaw = yaw + 20 * dt;
    assert(std::abs(plant.x - (1.0 + radius * (std::sin(end_yaw) - std::sin(yaw)))) < 1e-12);
    assert(std::abs(plant.y - (2.0 - radius * (std::cos(end_yaw) - std::cos(yaw)))) < 1e-12);
    rk_simulation_destroy(simulation);
}

rk_robot_runtime_blueprint omni_blueprint() {
    auto value = wheeled_blueprint();
    value.joint_count = 3;
    value.link_count = 4;
    value.links[3] = value.links[1];
    value.joints[2] = value.joints[1];
    value.joints[2].joint = 2;
    value.joints[2].child_link = 3;
    assert(rk_robot_runtime_blueprint_validate(&value) == RK_OK);
    return value;
}

constexpr double omni_wheel_radius = 0.1;
constexpr double omni_base_radius = 0.2;

double omni_angle(int wheel) { return 1.5707963267948966 + wheel * 2.0943951023931957; }

// Joint targets that move the base at body twist (vx, vy, omega).
rk_robot_command omni_targets(double vx, double vy, double omega, uint64_t sequence) {
    rk_robot_command value{};
    value.struct_size = sizeof(value);
    value.sequence = sequence;
    value.kind = RK_COMMAND_JOINT_TARGETS;
    value.target_count = 3;
    for (uint32_t wheel = 0; wheel < 3; ++wheel) {
        const double angle = omni_angle(static_cast<int>(wheel));
        const double speed =
            -std::sin(angle) * vx + std::cos(angle) * vy + omni_base_radius * omega;
        value.targets[wheel] = {wheel, RK_TARGET_VELOCITY, speed / omni_wheel_radius, 0.0, 0.0};
    }
    return value;
}

rk_simulation_omni_drive_state omni_state(rk_simulation simulation) {
    rk_simulation_omni_drive_state value{};
    value.struct_size = sizeof(value);
    assert(rk_simulation_get_omni_drive_state(simulation, 0, &value) == RK_OK);
    return value;
}

void omni_drive_follows_applied_wheel_targets() {
    constexpr double dt = 0.02;
    auto fixture = make_fixture(dt);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    const auto model = omni_blueprint();
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const double start_yaw = 0.5;
    rk_simulation_pose start{};
    start.struct_size = sizeof(start);
    start.position[0] = 1.0;
    start.position[1] = 2.0;
    start.position[2] = 0.3;
    start.rotation[2] = std::sin(start_yaw * 0.5);
    start.rotation[3] = std::cos(start_yaw * 0.5);
    assert(rk_simulation_teleport_robot(simulation, 0, &start) == RK_OK);

    rk_simulation_omni_drive_desc drive{};
    drive.struct_size = sizeof(drive);
    for (uint32_t wheel = 0; wheel < 3; ++wheel) {
        drive.wheel_joints[wheel] = wheel;
        drive.wheel_angles[wheel] = omni_angle(static_cast<int>(wheel));
    }
    drive.wheel_radius = omni_wheel_radius;
    drive.base_radius = omni_base_radius;
    auto invalid = drive;
    invalid.wheel_joints[2] = 0;
    assert(rk_simulation_set_omni_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.wheel_joints[2] = 3;
    assert(rk_simulation_set_omni_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.wheel_angles[1] = invalid.wheel_angles[2] = invalid.wheel_angles[0];
    assert(rk_simulation_set_omni_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.base_radius = 0.0;
    assert(rk_simulation_set_omni_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = drive;
    invalid.struct_size = 0;
    assert(rk_simulation_set_omni_drive(simulation, 0, &invalid) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_omni_drive(simulation, 0, nullptr) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_omni_drive(simulation, 0, &drive) == RK_OK);
    auto plant = omni_state(simulation);
    assert(plant.enabled == 1 && plant.x == 1.0 && plant.y == 2.0 && plant.height == 0.3);
    assert(std::abs(plant.yaw - start_yaw) < 1e-12);
    // One coupling per robot: the differential view reports it disabled.
    assert(drive_state(simulation).enabled == 0);

    // Strafe: 0.5 m/s along the body's +Y for 10 ticks is 0.1 m to the left
    // of the heading, with no turn.
    uint64_t sequence = 0;
    uint64_t time = 0;
    auto command = omni_targets(0.0, 0.5, 0.0, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 10; ++tick)
        assert(step(session, time += 100) == RK_OK);
    plant = omni_state(simulation);
    for (uint32_t wheel = 0; wheel < 3; ++wheel)
        assert(plant.wheel_rates[wheel] == command.targets[wheel].target);
    assert(std::abs(plant.x - (1.0 - 0.1 * std::sin(start_yaw))) < 1e-9);
    assert(std::abs(plant.y - (2.0 + 0.1 * std::cos(start_yaw))) < 1e-9);
    assert(std::abs(plant.yaw - start_yaw) < 1e-12 && plant.height == 0.3);
    rk_simulation_pose observed{};
    observed.struct_size = sizeof(observed);
    assert(rk_simulation_get_robot_pose(simulation, 0, &observed) == RK_OK);
    assert(std::abs(observed.position[0] - plant.x) < 1e-6);
    assert(std::abs(observed.position[1] - plant.y) < 1e-6);

    // A constant body twist with a turn traces a circle about a fixed centre:
    // the centre sits at R(yaw) * (-vy, vx) / omega from the base.
    const double vx = 0.3, vy = 0.2, omega = 1.0;
    const double center_x = plant.x + (-std::cos(plant.yaw) * vy - std::sin(plant.yaw) * vx) / omega;
    const double center_y = plant.y + (-std::sin(plant.yaw) * vy + std::cos(plant.yaw) * vx) / omega;
    const double arc_start_yaw = plant.yaw;
    command = omni_targets(vx, vy, omega, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 25; ++tick)
        assert(step(session, time += 100) == RK_OK);
    plant = omni_state(simulation);
    const double end_yaw = arc_start_yaw + 25 * dt * omega;
    assert(std::abs(plant.yaw - end_yaw) < 1e-9);
    assert(std::abs(plant.x - (center_x + (std::cos(end_yaw) * vy + std::sin(end_yaw) * vx) / omega)) < 1e-9);
    assert(std::abs(plant.y - (center_y + (std::sin(end_yaw) * vy - std::cos(end_yaw) * vx) / omega)) < 1e-9);
    // The IMU reads the yaw rate while turning.
    const auto imu = sensor_of(snapshot(robot), 1);
    assert(std::abs(imu.values[2] - omega) < 1e-3);

    // A normal stop halts the base on the tick it is applied.
    command = lifecycle(RK_COMMAND_STOP, ++sequence);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    const auto before_stop = omni_state(simulation);
    for (int tick = 0; tick < 3; ++tick)
        assert(step(session, time += 100) == RK_OK);
    plant = omni_state(simulation);
    for (uint32_t wheel = 0; wheel < 3; ++wheel) assert(plant.wheel_rates[wheel] == 0.0);
    assert(plant.x == before_stop.x && plant.y == before_stop.y && plant.yaw == before_stop.yaw);

    // Clearing the coupling (only the matching kind clears it) disables it.
    assert(rk_simulation_clear_differential_drive(simulation, 0) == RK_OK);
    assert(omni_state(simulation).enabled == 1);
    assert(rk_simulation_clear_omni_drive(simulation, 0) == RK_OK);
    assert(omni_state(simulation).enabled == 0);
    rk_simulation_destroy(simulation);
}

// Robots join a session another owner steps; its actors are part of the
// robots' world, and one frame presents both.
void robots_attach_to_a_shared_session() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_session_desc session_desc{};
    session_desc.struct_size = sizeof(session_desc);
    session_desc.scene = scene;
    session_desc.world = world;
    nksim_session session = 0;
    assert(nksim_session_create(&session_desc, &session) == NKSIM_OK);

    rk_simulation simulation = 0;
    assert(rk_simulation_create_in_session(session, &simulation) == RK_OK);
    auto model = blueprint(301);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    // A person standing 2 m ahead of the robot's LiDAR.
    nksim_actor_part part{};
    part.struct_size = sizeof(part);
    part.shape.type = NKSIM_SHAPE_CAPSULE;
    part.shape.parameters[0] = 0.25;
    part.shape.parameters[1] = 1.0;
    part.pose.struct_size = sizeof(part.pose);
    part.pose.position[0] = 2.0;
    part.pose.rotation[3] = 1.0;
    nksim_actor person = 0;
    assert(nksim_session_create_actor(session, &part, 1, &person) == NKSIM_OK);

    // The session's owner, not the robots, controls the clock.
    assert(nksim_session_step(session, 0, nullptr) == NKSIM_OK);
    const auto sample = snapshot(robot);
    assert(std::abs(sensor_of(sample, 2).values[0] - 1.75) < 1e-6);
    assert(sensor_of(sample, 2).values[4] == 10.0);

    nksim_frame frame = 0;
    assert(nksim_session_capture(session, &frame) == NKSIM_OK);
    rk_simulation_presentation presentation = 0;
    assert(rk_simulation_present_frame(simulation, frame, &presentation) == RK_OK);
    rk_simulation_presentation_info info{};
    info.struct_size = sizeof(info);
    assert(rk_simulation_presentation_get_info(presentation, &info) == RK_OK);
    assert(info.step_index == 1 && info.pose_count == 3);
    rk_simulation_presentation_destroy(presentation);
    nksim_frame_destroy(frame);

    // Removing the robots from a stopped session leaves the session running on.
    assert(nksim_session_stop(session) == NKSIM_OK);
    rk_simulation_destroy(simulation);
    assert(nksim_session_step(session, 0, nullptr) == NKSIM_OK);
    nksim_session_destroy(session);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

} // namespace

// A descriptor that only adds collision shapes keeps the default placement:
// the second robot sits one metre along x, as it would without a descriptor.
void shape_descriptor_without_pose_keeps_default_placement() {
    SessionFixture fixture(0.01);
    auto simulation = fixture.simulation;
    const auto model = blueprint(7);
    rk_robot_runtime first = 0, second = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &first) == RK_OK);
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.link_shape_count = 2;
    robot_desc.link_shapes[0] = {1, RK_LINK_SHAPE_CYLINDER, {0.05, 0.2, 0.0}, {0.0, 0.0, 0.1},
                                 {0.0, 0.0, 0.0, 1.0}, {}, 0.0, 0.0, 0, 0, 0, {}};
    robot_desc.link_shapes[1] = {1, RK_LINK_SHAPE_BOX, {0.1, 0.1, 0.1}, {0.0, 0.3, 0.0},
                                 {0.0, 0.0, 0.0, 1.0}, {}, 0.0, 0.0, 0, 0, 0, {}};
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &second) == RK_OK);
    robot_desc.initial_pose.struct_size = 4; // Neither absent nor a full pose.
    rk_robot_runtime invalid = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &invalid) ==
           RK_ERROR_INVALID_ARGUMENT);
    // Joint poses move links on this backend too, before the first step.
    const double joint_pose[] = {0.4};
    assert(rk_simulation_set_joint_positions(simulation, 0, joint_pose, 1) == RK_OK);
    rk_simulation_pose link{};
    link.struct_size = sizeof(link);
    assert(rk_simulation_get_link_pose(simulation, 0, 1, &link) == RK_OK);
    assert(std::abs(link.rotation[2] - std::sin(0.2)) < 1e-9); // 0.4 rad about the Z axis.
    assert(step(fixture.session, 0) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    assert(rk_simulation_get_robot_pose(simulation, 1, &pose) == RK_OK);
    assert(std::abs(pose.position[0] - 1.0) < 1e-9);
}

// Stopped poses include externally owned coupling followers. Seeding only the
// leader can leave the second jaw embedded in stock before the first tick.
void stopped_pose_seeds_coupled_follower() {
    SessionFixture fixture(0.01);
    auto model = blueprint(913);
    model.joint_count = 2;
    model.link_count = 3;
    model.links[2] = model.links[1];
    model.joints[0].type = RK_RUNTIME_JOINT_PRISMATIC;
    model.joints[1] = model.joints[0];
    model.joints[1].joint = 1;
    model.joints[1].child_link = 2;
    model.external_joint[0] = model.external_joint[1] = 1;
    model.process_joint[0] = model.process_joint[1] = 1;
    model.coupling_count = 1;
    model.couplings[0] = {0, 1, 1.0, 0.0};
    assert(rk_robot_runtime_blueprint_validate(&model) == RK_OK);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    const double opened[] = {-0.025, -0.025};
    assert(rk_simulation_set_joint_positions(fixture.simulation, 0, opened, 2) == RK_OK);
    for (uint32_t link_index : {1u, 2u}) {
        rk_simulation_pose link{};
        link.struct_size = sizeof(link);
        assert(rk_simulation_get_link_pose(fixture.simulation, 0, link_index, &link) == RK_OK);
        assert(std::abs(link.position[2] + 0.025) < 1e-9);
    }
}

// Exercise the physical endpoint path, including displacement accumulated after
// the first motor holds. The Haxe homing-cycle test must cover sensor sequencing separately.
void dual_home_removes_one_millimetre_startup_racking(bool full_targets) {
    SessionFixture fixture(0.01);
    auto model = blueprint(912);
    model.joint_count = 3;
    model.link_count = 4;
    model.links[2] = model.links[1];
    model.links[3] = model.links[1];
    model.joints[0].type = RK_RUNTIME_JOINT_PRISMATIC;
    model.joints[0].lower_limit = -0.1;
    model.joints[0].upper_limit = 0.1;
    for (uint32_t i = 1; i < 3; ++i) {
        model.joints[i] = model.joints[0];
        model.joints[i].joint = i;
        model.joints[i].type = RK_RUNTIME_JOINT_REVOLUTE;
        model.joints[i].child_link = i + 1;
        model.joints[i].lower_limit = -100.0;
        model.joints[i].upper_limit = 100.0;
    }
    model.coupling_count = 2;
    model.couplings[0] = {0, 1, 1000.0, 0.0};
    model.couplings[1] = {0, 2, 1000.0, 0.0};
    assert(rk_robot_runtime_blueprint_validate(&model) == RK_OK);
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    const double startup[] = {0.0, 0.0, 1.0}; // Right shaft: 1 rad / 1000 rad/m = 1 mm.
    const uint32_t right[] = {2};
    assert(rk_simulation_set_power_up_offsets(fixture.simulation, 0, startup, 3) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_power_up_sides(fixture.simulation, 0, startup, 3, right, 1) == RK_OK);
    uint64_t time = 0;
    auto advance = [&]() {
        for (int i = 0; i < 3; ++i) assert(step(fixture.session, time += 10'000'000) == RK_OK);
    };
    auto move = [&](double position, uint64_t sequence) {
        auto command = target(position, sequence);
        if (full_targets) {
            command.target_count = 3;
            command.targets[1] = {1, RK_TARGET_POSITION, position * 1000.0, 0.0, 0.0};
            command.targets[2] = {2, RK_TARGET_POSITION, position * 1000.0, 0.0, 0.0};
        }
        assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
        advance();
    };
    auto physical = [&]() {
        rk_robot_snapshot value{};
        value.struct_size = sizeof(value);
        assert(rk_robot_runtime_snapshot_endpoint(robot, &value) == RK_OK);
        return value;
    };
    move(-0.005, 1);
    auto seen = physical();
    assert(std::abs(seen.position[1] + 5.0) < 1e-8);
    assert(std::abs(seen.position[2] + 4.0) < 1e-8);
    assert(rk_simulation_set_squaring_hold(fixture.simulation, 0, 1, 1, seen.position[1]) == RK_OK);
    move(-0.006, 2);
    seen = physical();
    assert(std::abs(seen.position[1] + 5.0) < 1e-8);
    assert(std::abs(seen.position[2] + 5.0) < 1e-8);
    assert(rk_simulation_set_squaring_hold(fixture.simulation, 0, 1, 0, 0.0) == RK_OK);
    assert(rk_robot_runtime_require_reference(robot, 0, 1) == RK_OK);
    // First edge was at -5 mm; the leader continued to -6 mm while that side held.
    const double zeros[] = {0.001, 1.0, 1.0};
    const uint32_t leader[] = {0};
    assert(rk_robot_runtime_calibrate_home(robot, zeros, 3, leader, 1) == RK_OK);
    const uint32_t motors[] = {1, 2};
    const double side_zeros[] = {0.0, 1.0};
    const uint32_t duplicate[] = {1, 1};
    assert(rk_robot_runtime_calibrate_home_drives(robot, duplicate, side_zeros, 2) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_robot_runtime_calibrate_home_drives(robot, motors, side_zeros, 2) == RK_OK);
    auto after = physical();
    for (uint32_t i = 0; i < 3; ++i) assert(std::abs(after.position[i] - seen.position[i]) < 1e-8);
    move(0.0, 3);
    after = physical();
    assert(std::abs(after.position[1] / 1000.0) < 0.00002);
    assert(std::abs(after.position[2] / 1000.0) < 0.00002);
    assert(std::abs((after.position[1] - after.position[2]) / 1000.0) < 0.00002);
}

void screw_threads_into_its_member_and_is_owned_by_the_shared_robot_simulation() {
    SessionFixture fixture(0.001, 4);
    auto model = blueprint(302);
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    const double rotation[] = {0.0, 0.0, 0.0, 1.0};
    const double member_position[] = {0.3, 0.0, -0.01};
    const double member_half_extents[] = {0.02, 0.02, 0.005};
    const auto member = spawn_object(fixture.session, NKSIM_MOTION_STATIC, member_position,
        rotation, member_half_extents, 0.0);
    const double screw_position[] = {0.3, 0.0, 0.02};
    const double screw_half_extents[] = {0.003, 0.003, 0.01};
    const auto screw = spawn_object(fixture.session, NKSIM_MOTION_DYNAMIC, screw_position,
        rotation, screw_half_extents, 0.01);
    nksim_body member_body = 0, screw_body = 0;
    assert(nksim_session_get_object_body(fixture.session, member, &member_body) == NKSIM_OK);
    assert(nksim_session_get_object_body(fixture.session, screw, &screw_body) == NKSIM_OK);

    rk_simulation_object_screw_desc description{};
    description.struct_size = sizeof(description);
    description.spindle_joint_index = 0;
    description.member_body = member_body;
    description.screw_body = screw_body;
    description.axis_point[0] = 0.3;
    description.axis_point[2] = 0.0;
    description.axis[2] = -1.0;
    description.lead = 0.001;
    description.lower_limit = -1.0;
    description.upper_limit = 60.0;
    description.socket_ratio = 1.0;
    description.thread_damping_ratio = 1.0;
    description.advance_armature = 1.0;
    // A thread needs a stated stiffness: without one it would hold only by solver softness.
    nksim_joint thread = 0;
    assert(rk_simulation_create_object_screw_joint(fixture.simulation, &description, &thread) ==
           RK_ERROR_INVALID_ARGUMENT);
    description.thread_stiffness = 1.0e7;
    // A socket passes the spindle's turn whole, one way or the other.
    description.socket_ratio = 0.5;
    assert(rk_simulation_create_object_screw_joint(fixture.simulation, &description, &thread) ==
           RK_ERROR_INVALID_ARGUMENT);
    description.socket_ratio = 1.0;
    nksim_body_state before{};
    before.struct_size = sizeof(before);
    assert(nksim_session_get_body_state(fixture.session, screw_body, &before) == NKSIM_OK);
    assert(rk_simulation_create_object_screw_joint(fixture.simulation, &description, &thread) == RK_OK);
    assert(thread != 0);
    // Threading measures the screw where it stands: nothing snaps.
    nksim_body_state threaded{};
    threaded.struct_size = sizeof(threaded);
    assert(nksim_session_get_body_state(fixture.session, screw_body, &threaded) == NKSIM_OK);
    for (int axis = 0; axis < 3; ++axis) assert(std::abs(threaded.position[axis] - before.position[axis]) < 1e-9);

    // Topology may change between manual ticks, but never while the host owns the world.
    assert(start(fixture.session) == RK_OK);
    nksim_joint forbidden = 0;
    assert(rk_simulation_create_object_screw_joint(fixture.simulation, &description, &forbidden) == RK_ERROR_INVALID_STATE);
    assert(rk_simulation_destroy_object_joint(fixture.simulation, thread) == RK_ERROR_INVALID_STATE);
    assert(stop(fixture.session) == RK_OK);
    assert(rk_simulation_destroy_object_joint(fixture.simulation, thread) == RK_OK);
    remove_object(fixture.session, screw);
    remove_object(fixture.session, member);
}

void fixed_object_follower_tracks_and_releases_a_live_cad_body() {
    SessionFixture fixture(0.001, 4);
    auto model = blueprint(305);
    rk_robot_runtime robot = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    nksim_body parent_body = 0;
    assert(rk_simulation_get_link_body(fixture.simulation, 0, 1, &parent_body) == RK_OK);
    nksim_body_state parent_before{};
    parent_before.struct_size = sizeof(parent_before);
    assert(nksim_session_get_body_state(fixture.session, parent_body, &parent_before) == NKSIM_OK);
    const double position[] = {parent_before.position[0] + 0.04, parent_before.position[1],
        parent_before.position[2]};
    const double rotation[] = {parent_before.rotation[0], parent_before.rotation[1],
        parent_before.rotation[2], parent_before.rotation[3]};
    const double half_extents[] = {0.005, 0.005, 0.005};
    const auto tool = spawn_object(fixture.session, NKSIM_MOTION_DYNAMIC, position,
        rotation, half_extents, 0.2);
    nksim_body tool_body = 0;
    assert(nksim_session_get_object_body(fixture.session, tool, &tool_body) == NKSIM_OK);
    nksim_body_state seated_before{};
    seated_before.struct_size = sizeof(seated_before);
    assert(nksim_session_get_body_state(fixture.session, tool_body, &seated_before) == NKSIM_OK);

    nksim_joint attachment = 0;
    assert(rk_simulation_create_object_fixed_follower(fixture.simulation, 0, 1,
        tool_body, &attachment) == RK_OK);
    assert(attachment != 0);
    nksim_body_state seated_after{};
    seated_after.struct_size = sizeof(seated_after);
    assert(nksim_session_get_body_state(fixture.session, tool_body, &seated_after) == NKSIM_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(seated_after.position[axis] - seated_before.position[axis]) < 1e-10);

    assert(start(fixture.session) == RK_OK);
    nksim_joint forbidden = 0;
    assert(rk_simulation_create_object_fixed_follower(fixture.simulation, 0, 1,
        tool_body, &forbidden) == RK_ERROR_INVALID_STATE);
    assert(stop(fixture.session) == RK_OK);

    const auto command = target(0.5, 1);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (uint64_t tick = 1; tick <= 500; ++tick)
        assert(step(fixture.session, tick * 1000000) == RK_OK);
    nksim_body_state parent_after{}, tool_after{};
    parent_after.struct_size = tool_after.struct_size = sizeof(nksim_body_state);
    assert(nksim_session_get_body_state(fixture.session, parent_body, &parent_after) == NKSIM_OK);
    assert(nksim_session_get_body_state(fixture.session, tool_body, &tool_after) == NKSIM_OK);
    double distance_squared = 0.0;
    for (uint32_t axis = 0; axis < 3; ++axis) {
        const auto delta = tool_after.position[axis] - parent_after.position[axis];
        distance_squared += delta * delta;
    }
    assert(std::abs(std::sqrt(distance_squared) - 0.04) < 1e-4);
    double relative_orientation_dot = 0.0;
    for (uint32_t axis = 0; axis < 4; ++axis)
        relative_orientation_dot += parent_after.rotation[axis] * tool_after.rotation[axis];
    assert(std::abs(std::abs(relative_orientation_dot) - 1.0) < 1e-4);

    // Release is a topology change: it waits for the host to stop between ticks.
    assert(rk_simulation_destroy_object_joint(fixture.simulation, attachment) == RK_ERROR_INVALID_STATE);
    assert(stop(fixture.session) == RK_OK);
    assert(rk_simulation_destroy_object_joint(fixture.simulation, attachment) == RK_OK);
    nksim_body_state released{};
    released.struct_size = sizeof(released);
    assert(nksim_session_get_body_state(fixture.session, tool_body, &released) == NKSIM_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(released.position[axis] - tool_after.position[axis]) < 1e-8);
    remove_object(fixture.session, tool);
}

void articulated_robot_follower_tracks_and_releases_without_losing_tool_joints() {
    SessionFixture fixture(0.001, 4);
    auto arm = blueprint(306);
    auto tool = blueprint(307);
    tool.floating_base = 1;
    assert(rk_robot_runtime_blueprint_validate(&tool) == RK_OK);
    rk_robot_runtime arm_runtime = RK_INVALID_ROBOT_RUNTIME;
    rk_robot_runtime tool_runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, &arm, nullptr, &arm_runtime) == RK_OK);
    assert(rk_simulation_add_robot(fixture.simulation, &tool, nullptr, &tool_runtime) == RK_OK);

    rk_simulation_pose tool_before{};
    tool_before.struct_size = sizeof(rk_simulation_pose);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &tool_before) == RK_OK);
    nksim_joint mount = 0;
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 1, 1, 0,
        &mount) == RK_OK);
    assert(mount != 0);
    nksim_joint duplicate = 0;
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 1, 1, 0,
        &duplicate) == RK_ERROR_INVALID_STATE);
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 1, 1, 0, 0,
        &duplicate) == RK_ERROR_INVALID_ARGUMENT);
    rk_simulation_pose tool_seated{};
    tool_seated.struct_size = sizeof(tool_seated);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &tool_seated) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(tool_seated.position[axis] - tool_before.position[axis]) < 1e-10);
    for (uint32_t axis = 0; axis < 4; ++axis)
        assert(std::abs(tool_seated.rotation[axis] - tool_before.rotation[axis]) < 1e-10);

    assert(start(fixture.session) == RK_OK);
    nksim_joint forbidden = 0;
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 1, 1, 0,
        &forbidden) == RK_ERROR_INVALID_STATE);
    assert(rk_simulation_destroy_robot_joint(fixture.simulation, mount) == RK_ERROR_INVALID_STATE);
    assert(stop(fixture.session) == RK_OK);

    const auto arm_command = target(0.5, 1);
    const auto tool_command = target(0.3, 1);
    assert(rk_robot_runtime_submit(arm_runtime, &arm_command) == RK_OK);
    assert(rk_robot_runtime_submit(tool_runtime, &tool_command) == RK_OK);
    for (uint64_t tick = 1; tick <= 500; ++tick)
        assert(step(fixture.session, tick * 1000000) == RK_OK);
    rk_simulation_pose parent_after{}, tool_after{};
    parent_after.struct_size = tool_after.struct_size = sizeof(rk_simulation_pose);
    assert(rk_simulation_get_link_pose(fixture.simulation, 0, 1, &parent_after) == RK_OK);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &tool_after) == RK_OK);
    double distance_squared = 0.0, orientation_dot = 0.0;
    for (uint32_t axis = 0; axis < 3; ++axis) {
        const auto delta = tool_after.position[axis] - parent_after.position[axis];
        distance_squared += delta * delta;
    }
    for (uint32_t axis = 0; axis < 4; ++axis)
        orientation_dot += parent_after.rotation[axis] * tool_after.rotation[axis];
    assert(std::abs(std::sqrt(distance_squared) - 1.0) < 1e-4);
    assert(std::abs(std::abs(orientation_dot) - 1.0) < 1e-4);
    assert(std::abs(snapshot(tool_runtime).position[0] - 0.3) < 0.02);

    // Release is a topology change: stepping leaves the host running until it is stopped.
    assert(stop(fixture.session) == RK_OK);
    assert(rk_simulation_destroy_robot_joint(fixture.simulation, mount) == RK_OK);
    rk_simulation_pose released{};
    released.struct_size = sizeof(released);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &released) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(released.position[axis] - tool_after.position[axis]) < 1e-8);
    for (uint32_t axis = 0; axis < 4; ++axis)
        assert(std::abs(released.rotation[axis] - tool_after.rotation[axis]) < 1e-8);

    const double dock_position[3] = {0.0, 0.0, 0.0};
    const double identity[4] = {0.0, 0.0, 0.0, 1.0};
    const double dock_size[3] = {0.1, 0.1, 0.1};
    const auto dock = spawn_object(fixture.session, NKSIM_MOTION_STATIC,
        dock_position, identity, dock_size);
    nksim_body dock_body = 0;
    assert(nksim_session_get_object_body(fixture.session, dock, &dock_body) == NKSIM_OK);
    nksim_joint dock_mount = 0;
    assert(rk_simulation_create_robot_body_fixed_follower(fixture.simulation, dock_body, 1, 0,
        &dock_mount) == RK_OK);
    rk_simulation_pose docked{};
    docked.struct_size = sizeof(docked);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &docked) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(docked.position[axis] - released.position[axis]) < 1e-10);
    for (uint64_t tick = 501; tick <= 550; ++tick)
        assert(step(fixture.session, tick * 1000000) == RK_OK);
    assert(stop(fixture.session) == RK_OK);
    rk_simulation_pose parked{};
    parked.struct_size = sizeof(parked);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &parked) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(parked.position[axis] - docked.position[axis]) < 1e-5);
    assert(rk_simulation_destroy_robot_joint(fixture.simulation, dock_mount) == RK_OK);
    remove_object(fixture.session, dock);
}

void process_joint_drive_requires_process_ownership() {
    SessionFixture fixture(0.001, 1);
    auto process = blueprint(303);
    process.joints[0].type = RK_RUNTIME_JOINT_PRISMATIC;
    process.joints[0].lower_limit = -0.1;
    process.joints[0].upper_limit = 0.1;
    process.external_joint[0] = 1;
    process.process_joint[0] = 1;
    assert(rk_robot_runtime_blueprint_validate(&process) == RK_OK);
    rk_robot_runtime process_runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, &process, nullptr, &process_runtime) == RK_OK);

    auto ordinary = blueprint(304);
    rk_robot_runtime ordinary_runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation, &ordinary, nullptr, &ordinary_runtime) == RK_OK);
    assert(start(fixture.session) == RK_OK);
    assert(rk_simulation_drive_process_joint(fixture.simulation, 0, 0, 0.05, 0.0, 0.0) == RK_OK);
    assert(rk_simulation_drive_process_joint(fixture.simulation, 0, 0, 0.2, 0.0, 0.0) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_drive_process_joint(fixture.simulation, 1, 0, 0.05, 0.0, 0.0) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_drive_process_joint(fixture.simulation, 0, 0, 0.05, 0.0, -1.0) == RK_ERROR_INVALID_ARGUMENT);
    // A compliant slide: a passive spring on the same process ownership rules.
    assert(rk_simulation_spring_process_joint(fixture.simulation, 0, 0, 0.0, 2000.0, 20.0) == RK_OK);
    assert(rk_simulation_spring_process_joint(fixture.simulation, 0, 0, 0.0, 0.0, 20.0) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_spring_process_joint(fixture.simulation, 0, 0, 0.2, 2000.0, 20.0) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_spring_process_joint(fixture.simulation, 1, 0, 0.0, 2000.0, 20.0) == RK_ERROR_INVALID_ARGUMENT);
    assert(stop(fixture.session) == RK_OK);
}

void delayed_virtual_uart_initializes_without_fabricated_feedback() {
    SessionFixture fixture(0.001);
    auto delayed=std::make_unique<rk_robot_runtime_blueprint>(blueprint(890));
    auto direct=std::make_unique<rk_robot_runtime_blueprint>(blueprint(891));
    delayed->joints[0].limit_flags |= RK_LIMIT_VELOCITY | RK_LIMIT_ACCELERATION;
    delayed->joints[0].max_velocity = 1.0;
    delayed->joints[0].max_acceleration = 10.0;
    auto desc=std::make_unique<rk_simulation_robot_desc>();desc->struct_size=sizeof(*desc);
    desc->virtual_device_enabled=1;desc->virtual_device_tick_hz=1'000'000;
    desc->virtual_device_step_tick_hz=40'000;desc->virtual_device_offset_ticks=50'000;
    desc->virtual_device_baud=2'000'000;desc->virtual_device_latency_ns=2'000'000;
    desc->virtual_device_clock_bound_ns=5'000'000;desc->virtual_device_link_loss_timeout_ns=500'000'000;
    desc->virtual_device_target_error=1e-6;desc->virtual_device_steps_per_unit[0]=1000;
    rk_robot_runtime serial=RK_INVALID_ROBOT_RUNTIME,other=RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(fixture.simulation,delayed.get(),desc.get(),&serial)==RK_OK);
    assert(rk_simulation_add_robot(fixture.simulation,direct.get(),nullptr,&other)==RK_OK);
    bool waiting=false,observed=false;
    for(unsigned tick=1;tick<=150;++tick) {
        assert(step(fixture.session,tick*1'000'000ULL)==RK_OK);
        const auto value=snapshot(serial),peer=snapshot(other);
        assert(value.safety==RK_SAFETY_READY);
        assert(peer.sequence==tick && peer.safety==RK_SAFETY_READY);
        if(!value.sequence) {
            waiting=true;
            // No invented packet or accepted source epoch during handshake.
            assert(value.source_timestamp_ns==0 && !value.trajectory_active);
        } else observed=true;
    }
    uint32_t ready=0;
    assert(rk_simulation_virtual_device_ready(fixture.simulation,0,&ready)==RK_OK);
    assert(waiting && observed && ready);
}

int main() {
    delayed_virtual_uart_initializes_without_fabricated_feedback();
    dual_home_removes_one_millimetre_startup_racking(true);
    dual_home_removes_one_millimetre_startup_racking(false);
    shape_descriptor_without_pose_keeps_default_placement();
    stopped_pose_seeds_coupled_follower();
    convex_link_and_box_link_build();
    shared_world_steps_once();
    realtime_presentation_keeps_one_revision();
    rejected_command_faults_only_its_robot();
    velocity_targets_advance_joint_coordinates();
    sensor_geometry_and_reset();
    driving_base_keeps_owner_sensors_and_reset_pose();
    normal_stop_zeroes_wheel_velocities();
    differential_drive_follows_applied_wheel_targets();
    driven_base_far_from_origin_reads_exact_imu();
    differential_drive_reads_reversed_wheels();
    differential_drive_keeps_authored_tilt();
    omni_drive_follows_applied_wheel_targets();
    robots_attach_to_a_shared_session();
    screw_threads_into_its_member_and_is_owned_by_the_shared_robot_simulation();
    fixed_object_follower_tracks_and_releases_a_live_cad_body();
    articulated_robot_follower_tracks_and_releases_without_losing_tool_joints();
    mounted_tool_mass_loads_arm<SessionFixture>();
    robot_mount_observations_come_from_physics<SessionFixture>();
    robot_mount_with_only_parent_displaced<SessionFixture>();
    process_joint_drive_requires_process_ownership();
    return 0;
}
