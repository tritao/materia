#include "robotkit_simkit.h"
#include "tool_mount_mass.hpp"
#include "tool_mount_observation.hpp"
#include "tool_mount_parent_pose.hpp"
#include "nativekit_sim_mujoco.h"
#include "../src/joint_feedback.hpp"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <chrono>
#include <thread>
#include <memory>
#include <limits>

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

static rk_robot_state state(rk_robot_runtime robot) {
    rk_robot_state value{};
    value.struct_size = sizeof(value);
    assert(rk_robot_runtime_snapshot(robot, &value) == RK_OK);
    return value;
}

// A session an owning test drives directly, with a Simulation joined to it
// (rk_simulation_create_in_session) on the MuJoCo backend, standing in for
// the deleted self-owned rk_simulation_create(..., backend=1) mode.
struct SessionFixture {
    nkscene_scene scene = 0;
    nksim_world world = 0;
    nksim_session session = 0;
    rk_simulation simulation = RK_INVALID_SIMULATION;

    explicit SessionFixture(double fixed_timestep, uint32_t physics_substeps = 1,
                            uint32_t integrator = NKSIM_INTEGRATOR_DEFAULT, bool default_backend = false,
                            uint32_t fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT) {
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc world_desc{};
        world_desc.struct_size = sizeof(world_desc);
        world_desc.scene = scene;
        world_desc.fixed_timestep = fixed_timestep;
        world_desc.physics_substeps = physics_substeps;
        world_desc.gravity[2] = -9.81;
        world_desc.integrator = integrator;
        world_desc.fidelity = fidelity;
        assert((default_backend ? nksim_world_create(&world_desc, &world)
                                : nksim_mujoco_world_create(&world_desc, &world)) == NKSIM_OK);
        nksim_session_desc session_desc{};
        session_desc.struct_size = sizeof(session_desc);
        session_desc.scene = scene;
        session_desc.world = world;
        assert(nksim_session_create(&session_desc, &session) == NKSIM_OK);
        assert(rk_simulation_create_in_session(session, &simulation) == RK_OK);
    }
    // Steps the session; a tick the robots refused reports RobotKit's reason.
    rk_result step(uint64_t timestamp_ns) const;
    SessionFixture(const SessionFixture &) = delete;
    SessionFixture &operator=(const SessionFixture &) = delete;
    ~SessionFixture() {
        if (simulation != RK_INVALID_SIMULATION) rk_simulation_destroy(simulation);
        if (session != 0) nksim_session_destroy(session);
        if (world != 0) nksim_world_destroy(world);
        if (scene != 0) nkscene_scene_destroy(scene);
    }
};

static rk_result from_sim(nksim_result result) {
    switch (result) {
    case NKSIM_OK: return RK_OK;
    case NKSIM_ERROR_INVALID_ARGUMENT: return RK_ERROR_INVALID_ARGUMENT;
    case NKSIM_ERROR_INVALID_HANDLE: return RK_ERROR_INVALID_HANDLE;
    case NKSIM_ERROR_INVALID_STATE: return RK_ERROR_INVALID_STATE;
    case NKSIM_ERROR_OUT_OF_MEMORY: return RK_ERROR_OUT_OF_MEMORY;
    default: return RK_ERROR_BACKEND;
    }
}

static rk_result step(nksim_session session, uint64_t timestamp_ns) {
    return from_sim(nksim_session_step(session, timestamp_ns, nullptr));
}
static rk_result start(nksim_session session) { return from_sim(nksim_session_start(session)); }
rk_result SessionFixture::step(uint64_t timestamp_ns) const {
    const auto result = ::step(session, timestamp_ns);
    rk_result rejected = RK_OK;
    assert(rk_simulation_get_rejection(simulation, &rejected) == RK_OK);
    if (result != RK_OK || rejected != RK_OK)
        std::fprintf(stderr, "session step failed: backend=%d robot rejection=%d at %llu ns\n",
            result, rejected, static_cast<unsigned long long>(timestamp_ns));
    return result != RK_OK && rejected != RK_OK ? rejected : result;
}
static rk_result stop(nksim_session session) { return from_sim(nksim_session_stop(session)); }
static rk_result reset(nksim_session session) { return from_sim(nksim_session_reset(session)); }

static nksim_object spawn_object(nksim_session session, uint32_t motion_type,
                                 const double position[3], const double rotation[4],
                                 const double half_extents[3], double mass = 0.0) {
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

static nksim_result spawn_plane(nksim_session session, uint32_t motion_type = NKSIM_MOTION_STATIC,
                                double mass = 0.0) {
    nksim_object_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.motion_type = motion_type;
    desc.shape.struct_size = sizeof(desc.shape);
    desc.shape.type = NKSIM_SHAPE_PLANE;
    desc.shape.parameters[2] = 1.0; // The ground: normal +Z through the origin.
    desc.pose.struct_size = sizeof(desc.pose);
    desc.pose.rotation[3] = 1.0;
    desc.mass = mass;
    nksim_object object = 0;
    return nksim_session_create_object(session, &desc, &object);
}

static void remove_object(nksim_session session, nksim_object object) {
    assert(nksim_session_destroy_object(session, object) == NKSIM_OK);
}

static void object_pose(nksim_session session, nksim_object object, double out_position[3],
                        double out_rotation[4]) {
    nksim_body body = 0;
    assert(nksim_session_get_object_body(session, object, &body) == NKSIM_OK);
    nksim_body_state value{};
    value.struct_size = sizeof(value);
    assert(nksim_session_get_body_state(session, body, &value) == NKSIM_OK);
    std::copy_n(value.position, 3, out_position);
    std::copy_n(value.rotation, 4, out_rotation);
}

static void ideal_rejects_step_counter_devices() {
    SessionFixture fixture(0.005, 1, NKSIM_INTEGRATOR_DEFAULT, false, NKSIM_FIDELITY_IDEAL);
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (auto &link : model.links) {
        link.mass = 1.0;
        link.inertia_tensor[0] = link.inertia_tensor[4] = link.inertia_tensor[8] = 1.0;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[2] = 1.0;
    auto desc = std::make_unique<rk_simulation_robot_desc>();
    desc->struct_size = sizeof(*desc);
    desc->virtual_device_enabled = 1;
    rk_robot_runtime robot = 0;
    assert(rk_robot_runtime_blueprint_validate(&model) == RK_OK);
    assert(rk_simulation_add_robot(fixture.simulation, &model, desc.get(), &robot) == RK_ERROR_UNSUPPORTED);
    assert(robot == 0);
    desc->virtual_device_enabled = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, desc.get(), &robot) == RK_OK);
}

static void convex_link_and_box_link_build() {
    SessionFixture fixture(0.005);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (auto &link : model.links) {
        link.mass = 1.0;
        link.inertia_tensor[0] = link.inertia_tensor[4] = link.inertia_tensor[8] = 1.0;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[2] = 1.0;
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

static void tool_hulls_collide_only_on_their_pieces() {
    SessionFixture fixture(0.01, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 1.0;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.rotation[3] = 1.0;
    robot_desc.tool_link_index = 0;
    robot_desc.tool_shape_count = 2;
    robot_desc.tool_shapes[0].type = RK_LINK_SHAPE_CONVEX;
    robot_desc.tool_shapes[0].rotation[3] = 1;
    robot_desc.tool_shapes[0].vertex_count = 8;
    robot_desc.tool_shapes[1].type = RK_LINK_SHAPE_CONVEX;
    robot_desc.tool_shapes[1].rotation[3] = 1;
    robot_desc.tool_shapes[1].vertex_count = 8;
    for (int piece = 0; piece < 2; ++piece) for (int vertex = 0; vertex < 8; ++vertex) {
        auto *point = robot_desc.tool_shapes[piece].vertices + vertex * 3;
        point[0] = piece == 0 ? ((vertex & 1) ? 1.0 : 0.0) :
            ((vertex & 1) ? 1.0 : 0.9);
        point[1] = (vertex & 2) ? 0.05 : -0.05;
        point[2] = piece == 0 ? ((vertex & 4) ? 0.1 : 0.0) :
            ((vertex & 4) ? 1.0 : 0.0);
    }
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    const double half_extents[3] = {0.05, 0.05, 0.05};
    const double rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double in_gap_position[3] = {0.5, 0.0, 1.2};
    const double on_tool_position[3] = {0.95, 0.0, 1.2};
    auto in_gap = spawn_object(session, NKSIM_MOTION_DYNAMIC, in_gap_position, rotation,
        half_extents, 1.0);
    auto on_tool = spawn_object(session, NKSIM_MOTION_DYNAMIC, on_tool_position, rotation,
        half_extents, 1.0);
    for (int tick = 0; tick < 20; ++tick)
        assert(fixture.step(tick) == RK_OK);
    double gap_position[3], gap_rotation[4], tool_position[3], tool_rotation[4];
    object_pose(session, in_gap, gap_position, gap_rotation);
    object_pose(session, on_tool, tool_position, tool_rotation);
    assert(gap_position[2] < 1.03);
    assert(tool_position[2] > gap_position[2] + 0.03);
}

static void physical_link_hulls_replace_the_generic_robot_box() {
    SessionFixture fixture(0.01, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 1.0;
    const auto desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &desc = *desc_storage;
    desc.struct_size = sizeof(desc);
    desc.initial_pose.struct_size = sizeof(desc.initial_pose);
    desc.initial_pose.rotation[3] = 1.0;
    desc.link_hull_count = 1;
    desc.link_hulls[0].link = 0;
    desc.link_hulls[0].vertex_count = 8;
    for (int vertex = 0; vertex < 8; ++vertex) {
        desc.link_hulls[0].vertices[vertex * 3] = (vertex & 1) ? 0.01 : -0.01;
        desc.link_hulls[0].vertices[vertex * 3 + 1] = (vertex & 2) ? 0.01 : -0.01;
        desc.link_hulls[0].vertices[vertex * 3 + 2] = (vertex & 4) ? 0.01 : -0.01;
    }
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &desc, &robot) == RK_OK);
    const double position[3] = {0.055, 0.0, 0.0};
    const double rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double half_extents[3] = {0.01, 0.01, 0.01};
    spawn_object(session, NKSIM_MOTION_DYNAMIC, position, rotation, half_extents, 1.0);
    assert(fixture.step(0) == RK_OK);
    rk_robot_contact_list list = RK_INVALID_ROBOT_CONTACT_LIST;
    assert(rk_simulation_capture_robot_contacts(simulation, robot, &list) == RK_OK);
    uint32_t count = 0;
    assert(rk_robot_contact_list_count(list, &count) == RK_OK);
    bool active = false;
    for (uint32_t index = 0; index < count; ++index) {
        rk_robot_contact contact{};
        contact.struct_size = sizeof(contact);
        assert(rk_robot_contact_list_get(list, index, &contact) == RK_OK);
        active |= contact.active != 0;
    }
    rk_robot_contact_list_destroy(list);
    assert(!active);
}

static void tool_piece_contact_is_reported(double obstacle_z, bool expected_active,
                                            bool fixed_obstacle = false,
                                            bool obstacle_created_first = false) {
    SessionFixture fixture(0.01, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 1.0;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.rotation[3] = 1.0;
    robot_desc.tool_link_index = 0;
    robot_desc.tool_shape_count = 1;
    robot_desc.tool_shape_gap[0] = 0.03;
    robot_desc.tool_shapes[0].type = RK_LINK_SHAPE_CONVEX;
    robot_desc.tool_shapes[0].rotation[3] = 1;
    robot_desc.tool_shapes[0].vertex_count = 8;
    for (int vertex = 0; vertex < 8; ++vertex) {
        auto *point = robot_desc.tool_shapes[0].vertices + vertex * 3;
        point[0] = (vertex & 1) ? 0.05 : -0.05;
        point[1] = (vertex & 2) ? 0.05 : -0.05;
        point[2] = (vertex & 4) ? 1.0 : 0.0;
    }
    const double half_extents[3] = {0.05, 0.05, 0.05};
    const double rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double position[3] = {0.0, 0.0, obstacle_z};
    nksim_object object = 0;
    if (obstacle_created_first)
        object = spawn_object(session, fixed_obstacle ? NKSIM_MOTION_STATIC : NKSIM_MOTION_DYNAMIC,
            position, rotation, half_extents, 1.0);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    if (!obstacle_created_first)
        object = spawn_object(session, fixed_obstacle ? NKSIM_MOTION_STATIC : NKSIM_MOTION_DYNAMIC,
            position, rotation, half_extents, 1.0);
    assert(step(session, 0) == RK_OK);
    rk_robot_contact_list list = RK_INVALID_ROBOT_CONTACT_LIST;
    assert(rk_simulation_capture_robot_contacts(simulation, robot, &list) == RK_OK);
    uint32_t captured_count = 0;
    uint64_t captured_step = 0;
    assert(rk_robot_contact_list_count(list, &captured_count) == RK_OK);
    assert(rk_robot_contact_list_step_index(list, &captured_step) == RK_OK);
    assert(captured_step == 1);
    uint32_t count = 0;
    assert(rk_simulation_get_robot_contacts(simulation, robot, nullptr, 0, &count) == RK_OK);
    assert(captured_count == count);
    alignas(rk_robot_contact) unsigned char legacy_storage[80]{};
    auto *legacy = reinterpret_cast<rk_robot_contact *>(legacy_storage);
    legacy->struct_size = sizeof(legacy_storage);
    uint32_t legacy_count = 0;
    assert(rk_simulation_get_robot_contacts(simulation, robot, legacy, 1, &legacy_count) == RK_ERROR_INVALID_ARGUMENT);
    assert(legacy->struct_size == sizeof(legacy_storage));
    rk_robot_contact zero_initialized{};
    assert(rk_simulation_get_robot_contacts(simulation, robot, &zero_initialized, 1,
        &legacy_count) == RK_OK);
    assert(legacy_count == count && zero_initialized.struct_size == sizeof(zero_initialized));
    bool found = false;
    for (uint32_t i = 0; i < count; ++i) {
        rk_robot_contact contact{};
        contact.struct_size = sizeof(contact);
        assert(rk_simulation_get_robot_contact(simulation, robot, i, &contact) == RK_OK);
        rk_robot_contact captured{};
        captured.struct_size = sizeof(captured);
        assert(rk_robot_contact_list_get(list, i, &captured) == RK_OK);
        assert(captured.link_index == contact.link_index);
        assert(captured.tool_piece_index == contact.tool_piece_index);
        assert(contact.other_piece_index == 0);
        if (contact.tool_piece_index == 0) {
            found = true;
            assert((contact.active != 0) == expected_active);
            assert(contact.link_index == 0);
            assert(contact.other_object == object);
            assert(contact.other_kind == RK_CONTACT_OTHER_OBJECT);
            // The link's own tool geometry touches; no payload carries this load.
            assert(contact.carried_object == 0);
            assert((contact.wrench_valid != 0) == expected_active);
            if (contact.wrench_valid) {
                double force_squared = 0.0;
                for (double value : contact.force_on_link) {
                    assert(std::isfinite(value));
                    force_squared += value * value;
                }
                for (double value : contact.torque_on_link) assert(std::isfinite(value));
                assert(force_squared > 0.0);
                // The obstacle is above the tool face, so its measured reaction
                // on the robot must point down regardless of geom ordering.
                assert(contact.force_on_link[2] < 0.0);
            }
        }
    }
    assert(found);
    rk_robot_contact_list_destroy(list);
}

static void captured_contacts_survive_realtime_steps() {
    SessionFixture fixture(0.001);
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 1.0;
    auto desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &desc = *desc_storage;
    desc.struct_size = sizeof(desc);
    desc.initial_pose.struct_size = sizeof(desc.initial_pose);
    desc.initial_pose.rotation[3] = 1.0;
    desc.collision_half_extents[0] = desc.collision_half_extents[1] =
        desc.collision_half_extents[2] = 0.1;
    desc.tool_link_index = 0;
    desc.tool_shape_count = 1;
    desc.tool_shape_gap[0] = 0.03;
    desc.tool_shapes[0].type = RK_LINK_SHAPE_CONVEX;
    desc.tool_shapes[0].rotation[3] = 1;
    desc.tool_shapes[0].vertex_count = 8;
    for (int vertex = 0; vertex < 8; ++vertex) {
        auto *point = desc.tool_shapes[0].vertices + vertex * 3;
        point[0] = (vertex & 1) ? 0.1 : -0.1;
        point[1] = (vertex & 2) ? 0.1 : -0.1;
        point[2] = (vertex & 4) ? 0.1 : -0.1;
    }
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, &desc, &robot) == RK_OK);
    const double position[3] = {0.0, 0.0, 0.15};
    const double rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double half[3] = {0.1, 0.1, 0.1};
    const auto object = spawn_object(fixture.session, NKSIM_MOTION_STATIC,
        position, rotation, half);
    assert(start(fixture.session) == RK_OK);
    uint64_t previous_step = 0;
    bool saw_contact = false;
    for (int attempt = 0; attempt < 200; ++attempt) {
        rk_robot_contact_list list = RK_INVALID_ROBOT_CONTACT_LIST;
        assert(rk_simulation_capture_robot_contacts(fixture.simulation, robot, &list) == RK_OK);
        uint64_t step_index = 0;
        uint32_t count = 0;
        assert(rk_robot_contact_list_step_index(list, &step_index) == RK_OK);
        assert(rk_robot_contact_list_count(list, &count) == RK_OK);
        assert(step_index >= previous_step);
        if (count != 0) saw_contact = true;
        previous_step = step_index;
        for (uint32_t index = 0; index < count; ++index) {
            rk_robot_contact contact{};
            contact.struct_size = sizeof(contact);
            assert(rk_robot_contact_list_get(list, index, &contact) == RK_OK);
            assert(contact.link_index == 0);
            assert(contact.other_kind == RK_CONTACT_OTHER_OBJECT);
            assert(contact.other_object == object);
        }
        // A capture remains readable after the worker has had time to advance.
        std::this_thread::sleep_for(std::chrono::microseconds(100));
        uint32_t stable_count = 0;
        uint64_t stable_step = 0;
        assert(rk_robot_contact_list_count(list, &stable_count) == RK_OK);
        assert(rk_robot_contact_list_step_index(list, &stable_step) == RK_OK);
        assert(stable_count == count && stable_step == step_index);
        rk_robot_contact_list_destroy(list);
    }
    assert(stop(fixture.session) == RK_OK);
    assert(previous_step > 0);
    assert(saw_contact);
}

static void unowned_ground_contact_reports_world() {
    SessionFixture fixture(0.01);
    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(fixture.scene, &transaction) == NKS_OK);
    nkscene_node_id node{};
    assert(nkscene_tx_create_node(transaction, &node) == NKS_OK);
    nkscene_transform transform{};
    transform.matrix[0] = transform.matrix[5] = transform.matrix[10] =
        transform.matrix[15] = 1.0f;
    assert(nkscene_tx_set_transform(transaction, node, &transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    if (changes != 0) nkscene_change_set_destroy(changes);
    const double normal[3] = {0.0, 0.0, 1.0};
    nksim_shape plane = 0;
    assert(nksim_shape_create_plane(fixture.world, normal, 0.0, &plane) == NKSIM_OK);
    nksim_body_desc ground_desc{};
    ground_desc.struct_size = sizeof(ground_desc);
    ground_desc.node = node;
    ground_desc.motion_type = NKSIM_MOTION_STATIC;
    ground_desc.shape = plane;
    ground_desc.collision_layer = ground_desc.collision_mask = 1;
    nksim_body ground = 0;
    assert(nksim_body_create(fixture.world, &ground_desc, &ground) == NKSIM_OK);

    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.floating_base = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 1.0;
    auto desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &desc = *desc_storage;
    desc.struct_size = sizeof(desc);
    desc.initial_pose.struct_size = sizeof(desc.initial_pose);
    desc.initial_pose.position[2] = 0.09;
    desc.initial_pose.rotation[3] = 1.0;
    desc.collision_half_extents[0] = desc.collision_half_extents[1] =
        desc.collision_half_extents[2] = 0.1;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, &desc, &robot) == RK_OK);
    for (int tick = 0; tick < 5; ++tick) assert(fixture.step(tick) == RK_OK);
    rk_robot_contact_list list = RK_INVALID_ROBOT_CONTACT_LIST;
    assert(rk_simulation_capture_robot_contacts(fixture.simulation, robot, &list) == RK_OK);
    uint32_t count = 0;
    assert(rk_robot_contact_list_count(list, &count) == RK_OK);
    bool found = false;
    for (uint32_t index = 0; index < count; ++index) {
        rk_robot_contact contact{};
        contact.struct_size = sizeof(contact);
        assert(rk_robot_contact_list_get(list, index, &contact) == RK_OK);
        if (contact.other_kind == RK_CONTACT_OTHER_WORLD && contact.other_object == 0)
            found = true;
    }
    assert(found);
    rk_robot_contact_list_destroy(list);
}

static void carried_object_contact_wrench_is_attributed_to_tool_link(bool nested = false,
                                                                   bool default_backend = false) {
    std::fprintf(stderr, "carried contact regression: nested=%d default_backend=%d\n", nested, default_backend);
    SessionFixture fixture(0.001, 1, NKSIM_INTEGRATOR_DEFAULT, default_backend);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t index = 0; index < model.link_count; ++index) {
        model.links[index].mass = 1.0;
        model.links[index].inertia_tensor[0] = model.links[index].inertia_tensor[4] =
            model.links[index].inertia_tensor[8] = 0.01;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_FIXED, 0, 1, 0.0, 0.0, 0.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].parent_frame_position[2] = 0.05;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[2] = 1.0;
    auto desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &desc = *desc_storage;
    desc.struct_size = sizeof(desc);
    desc.initial_pose.struct_size = sizeof(desc.initial_pose);
    desc.initial_pose.position[2] = -0.05;
    desc.initial_pose.rotation[3] = 1.0;
    desc.collision_half_extents[0] = desc.collision_half_extents[1] =
        desc.collision_half_extents[2] = 0.005;
    desc.collision_half_extents[3] = desc.collision_half_extents[4] = 0.05;
    desc.collision_half_extents[5] = 0.01;
    rk_robot_runtime robot = 0;
    const auto add_status = rk_simulation_add_robot(simulation, &model, &desc, &robot);
    if (add_status != RK_OK) std::fprintf(stderr,
        "carried-link robot setup failed: %d blueprint=%d desc=%u/%zu pose=%u/%zu\n",
        add_status, rk_robot_runtime_blueprint_validate(&model), desc.struct_size, sizeof(desc),
        desc.initial_pose.struct_size, sizeof(desc.initial_pose));
    assert(add_status == RK_OK);

    const double screw_position[3] = {0.0, 0.0, 0.015};
    const double rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double screw_half[3] = {0.01, 0.01, 0.01};
    const auto screw = spawn_object(session, NKSIM_MOTION_DYNAMIC, screw_position,
        rotation, screw_half, 0.1);
    nksim_body carrier = 0;
    assert(rk_simulation_get_link_body(simulation, 0, 0, &carrier) == RK_OK);
    nksim_pose offset{};
    offset.struct_size = sizeof(offset);
    offset.position[2] = 0.065;
    offset.rotation[3] = 1.0;
    if (nested) {
        const double plate_position[3] = {-0.1, 0.0, 0.015};
        const double plate_half[3] = {0.002, 0.002, 0.002};
        const auto plate = spawn_object(session, NKSIM_MOTION_DYNAMIC, plate_position, rotation, plate_half, 0.1);
        offset.position[0] = -0.1;
        assert(nksim_session_hold_object(session, plate, carrier, &offset) == NKSIM_OK);
        assert(rk_simulation_bind_object_to_link(simulation, plate, 0, 0) == RK_OK);
        nksim_body plate_body = 0;
        assert(nksim_session_get_object_body(session, plate, &plate_body) == NKSIM_OK);
        offset.position[0] = 0.1; offset.position[2] = 0.0;
        assert(nksim_session_hold_object(session, screw, plate_body, &offset) == NKSIM_OK);
    } else {
        assert(nksim_session_hold_object(session, screw, carrier, &offset) == NKSIM_OK);
        assert(rk_simulation_bind_object_to_link(simulation, screw, 0, 0) == RK_OK);
    }

    // Drive this regression with explicit ticks so each captured contact belongs
    // to the same deterministic simulation step.
    bool found = false;
    for (int tick = 1; tick <= 5; ++tick) {
        const auto step_status = fixture.step(static_cast<uint64_t>(tick) * 1000000);
        if (step_status != RK_OK) std::fprintf(stderr, "carried-link physics tick %d failed: %d\n", tick, step_status);
        assert(step_status == RK_OK);
        rk_robot_contact_list list = RK_INVALID_ROBOT_CONTACT_LIST;
        assert(rk_simulation_capture_robot_contacts(simulation, robot, &list) == RK_OK);
        uint32_t count = 0;
        assert(rk_robot_contact_list_count(list, &count) == RK_OK);
        for (uint32_t index = 0; index < count; ++index) {
            rk_robot_contact contact{};
            contact.struct_size = sizeof(contact);
            assert(rk_robot_contact_list_get(list, index, &contact) == RK_OK);
            if (contact.link_index != 0 || contact.other_kind != RK_CONTACT_OTHER_ROBOT_LINK ||
                contact.other_robot != 0 || contact.other_link != 1) continue;
            found = true;
            // The carried screw transmits this load, and the contact names it.
            assert(contact.carried_object == screw);
            if (default_backend) {
                // The geometric test backend reports contact identity without inventing a physical wrench.
                assert(contact.wrench_valid == 0);
                continue;
            }
            assert(contact.wrench_valid != 0);
            double force_squared = 0.0;
            for (double value : contact.force_on_link) {
                assert(std::isfinite(value));
                force_squared += value * value;
            }
            assert(force_squared > 1e-6);
        }
        rk_robot_contact_list_destroy(list);
        if (found) break;
    }
    assert(found);
    assert(rk_simulation_unbind_object(simulation, screw) == RK_OK);
}

static void carried_object_contact_with_its_own_link_is_not_external_load() {
    SessionFixture fixture(0.001);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 0.01;
    const auto desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &desc = *desc_storage;
    desc.struct_size = sizeof(desc);
    desc.initial_pose.struct_size = sizeof(desc.initial_pose);
    desc.initial_pose.rotation[3] = 1.0;
    desc.collision_half_extents[0] = desc.collision_half_extents[1] =
        desc.collision_half_extents[2] = 0.05;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &desc, &robot) == RK_OK);

    const double screw_position[3] = {0.0, 0.0, 0.0};
    const double rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double screw_half[3] = {0.01, 0.01, 0.01};
    const auto screw = spawn_object(session, NKSIM_MOTION_DYNAMIC, screw_position,
        rotation, screw_half, 0.1);
    nksim_body carrier = 0;
    assert(rk_simulation_get_link_body(simulation, 0, 0, &carrier) == RK_OK);
    nksim_pose offset{};
    offset.struct_size = sizeof(offset);
    offset.rotation[3] = 1.0;
    assert(nksim_session_hold_object(session, screw, carrier, &offset) == NKSIM_OK);
    assert(rk_simulation_bind_object_to_link(simulation, screw, 0, 0) == RK_OK);
    assert(fixture.step(0) == RK_OK);

    rk_robot_contact_list list = RK_INVALID_ROBOT_CONTACT_LIST;
    assert(rk_simulation_capture_robot_contacts(simulation, robot, &list) == RK_OK);
    uint32_t count = 0;
    assert(rk_robot_contact_list_count(list, &count) == RK_OK);
    bool carriedSelfContact = false;
    for (uint32_t index = 0; index < count; ++index) {
        rk_robot_contact contact{};
        contact.struct_size = sizeof(contact);
        assert(rk_robot_contact_list_get(list, index, &contact) == RK_OK);
        carriedSelfContact |= contact.active && contact.other_kind == RK_CONTACT_OTHER_OBJECT &&
            contact.other_object == screw;
    }
    rk_robot_contact_list_destroy(list);
    assert(!carriedSelfContact);
}

// Drops a two-box robot onto a floor. A floating base falls and comes to rest
// on it; the same robot with a kinematic base stays where it was placed.
static void floating_base_falls_and_settles(bool floating) {
    SessionFixture fixture(0.005, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.floating_base = floating ? 1 : 0;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t i = 0; i < model.link_count; ++i) {
        model.links[i].mass = 1.0;
        model.links[i].inertia_tensor[0] = model.links[i].inertia_tensor[4] =
            model.links[i].inertia_tensor[8] = 0.02 / 3.0;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[0].parent_frame_position[0] = 0.25;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[0] = 1.0;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.position[2] = 0.5;
    robot_desc.initial_pose.rotation[3] = 1.0;
    for (int axis = 0; axis < 6; ++axis) robot_desc.collision_half_extents[axis] = 0.1;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    const double floor_position[3] = {0.0, 0.0, -0.5}, floor_rotation[4] = {0.0, 0.0, 0.0, 1.0},
                 floor_half_extents[3] = {5.0, 5.0, 0.5};
    spawn_object(session, NKSIM_MOTION_STATIC, floor_position, floor_rotation, floor_half_extents);

    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    pose.position[2] = 0.5;
    pose.rotation[3] = 1.0;
    const rk_result drive = floating ? RK_ERROR_INVALID_STATE : RK_OK;
    assert(rk_simulation_drive_robot_base(simulation, 0, &pose) == drive);
    rk_simulation_differential_drive_desc wheels{};
    wheels.struct_size = sizeof(wheels);
    wheels.left_wheel_joint = 0;
    wheels.right_wheel_joint = 1;
    wheels.wheel_radius = wheels.track_width = 0.1;
    // Joint 1 does not exist, but a floating base is refused before wheels are checked.
    assert(rk_simulation_set_differential_drive(simulation, 0, &wheels) ==
           (floating ? RK_ERROR_INVALID_STATE : RK_ERROR_INVALID_ARGUMENT));

    for (int tick = 0; tick < 400; ++tick)
        assert(fixture.step(tick) == RK_OK);
    rk_simulation_twist twist{};
    twist.struct_size = sizeof(twist);
    assert(rk_simulation_get_robot_pose(simulation, 0, &pose) == RK_OK);
    assert(rk_simulation_get_robot_base_velocity(simulation, 0, &twist) == RK_OK);
    double speed = 0.0;
    for (int axis = 0; axis < 3; ++axis)
        speed += twist.linear[axis] * twist.linear[axis] +
            twist.angular[axis] * twist.angular[axis];
    speed = std::sqrt(speed);
    if (floating) {
        // Both 0.2 m boxes rest flat on the floor, whose top is at z = 0.
        assert(std::abs(pose.position[2] - 0.1) < 0.01);
        assert(speed < 0.05);
    } else {
        assert(std::abs(pose.position[2] - 0.5) < 1e-9);
    }

    assert(stop(session) == RK_OK);
    assert(reset(session) == RK_OK);
    assert(rk_simulation_get_robot_pose(simulation, 0, &pose) == RK_OK);
    assert(rk_simulation_get_robot_base_velocity(simulation, 0, &twist) == RK_OK);
    assert(std::abs(pose.position[2] - 0.5) < 1e-9);
    for (int axis = 0; axis < 3; ++axis)
        assert(twist.linear[axis] == 0.0 && twist.angular[axis] == 0.0);
}

// A push is a force on the base for a tick. Falling free (no floor), a floating
// two-link robot of 2 kg given 20 N along x for 5 ticks of 5 ms gains
// 20 * 0.025 / 2 = 0.25 m/s, and a kinematic one ignores the force.
static void robot_base_can_be_pushed(bool floating) {
    SessionFixture fixture(0.005, 2);
    const auto simulation = fixture.simulation;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.floating_base = floating ? 1 : 0;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    for (uint32_t i = 0; i < model.link_count; ++i) {
        model.links[i].mass = 1.0;
        model.links[i].inertia_tensor[0] = model.links[i].inertia_tensor[4] =
            model.links[i].inertia_tensor[8] = 0.02 / 3.0;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[0].parent_frame_position[0] = 0.25;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[0] = 1.0;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.position[2] = 10.0;
    robot_desc.initial_pose.rotation[3] = 1.0;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);

    rk_simulation_wrench push{};
    push.struct_size = sizeof(push);
    push.force[0] = 20.0;
    assert(rk_simulation_apply_robot_force(simulation, 7, &push) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_apply_robot_force(simulation, 0, nullptr) == RK_ERROR_INVALID_ARGUMENT);
    rk_simulation_wrench bad = push;
    bad.force[1] = std::nan("");
    assert(rk_simulation_apply_robot_force(simulation, 0, &bad) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_apply_robot_force(999, 0, &push) == RK_ERROR_INVALID_HANDLE);
    for (int tick = 0; tick < 5; ++tick) {
        assert(rk_simulation_apply_robot_force(simulation, 0, &push) == RK_OK);
        assert(fixture.step(tick) == RK_OK);
    }
    assert(fixture.step(5) == RK_OK); // an unpushed tick adds nothing
    rk_simulation_twist twist{};
    twist.struct_size = sizeof(twist);
    assert(rk_simulation_get_robot_base_velocity(simulation, 0, &twist) == RK_OK);
    if (floating) {
        assert(std::abs(twist.linear[0] - 0.25) < 0.01);
        assert(std::abs(twist.linear[1]) < 1e-6);
    } else {
        assert(std::abs(twist.linear[0]) < 1e-9);
    }
}

// A floating one-link robot stands on a sphere and a sideways capsule placed
// under opposite ends; it rests level on them at their radius, not on the
// link's default bounds box.
static void link_primitives_collide_in_link_frame() {
    SessionFixture fixture(0.005, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.floating_base = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    model.links[0].mass = 2.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 0.05;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.position[2] = 0.3;
    robot_desc.initial_pose.rotation[3] = 1.0;
    robot_desc.link_shape_count = 2;
    auto &sphere = robot_desc.link_shapes[0];
    sphere.type = RK_LINK_SHAPE_SPHERE;
    sphere.size[0] = 0.05;
    sphere.position[0] = -0.2;
    sphere.position[2] = -0.1;
    sphere.rotation[3] = 1.0;
    auto &capsule = robot_desc.link_shapes[1];
    capsule.type = RK_LINK_SHAPE_CAPSULE;
    capsule.size[0] = 0.05;
    capsule.size[1] = 0.08;
    capsule.position[0] = 0.2;
    capsule.position[2] = -0.1;
    capsule.rotation[0] = std::sqrt(0.5); // Local Z turned onto world Y.
    capsule.rotation[3] = std::sqrt(0.5);

    rk_robot_runtime robot = 0;
    const auto invalid_storage = std::make_unique<rk_simulation_robot_desc>(robot_desc);
    auto &invalid = *invalid_storage;
    invalid.link_shapes[1].link = 1;
    assert(rk_simulation_add_robot(simulation, &model, &invalid, &robot) != RK_OK);
    invalid = robot_desc;
    invalid.link_shapes[0].size[0] = 0.0;
    assert(rk_simulation_add_robot(simulation, &model, &invalid, &robot) != RK_OK);
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    const double floor_position[3] = {0.0, 0.0, -0.5}, floor_rotation[4] = {0.0, 0.0, 0.0, 1.0},
                 floor_half_extents[3] = {5.0, 5.0, 0.5};
    spawn_object(session, NKSIM_MOTION_STATIC, floor_position, floor_rotation, floor_half_extents);
    for (int tick = 0; tick < 400; ++tick)
        assert(fixture.step(tick) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    assert(rk_simulation_get_robot_pose(simulation, 0, &pose) == RK_OK);
    // Primitive centres sit 0.1 m below the link origin and one radius above the floor.
    assert(std::abs(pose.position[2] - 0.15) < 0.005);
    assert(std::abs(pose.rotation[3]) > 0.9999);
}

// A 1 kg arm on a kinematic base, hinged about Y with its centre of mass
// 0.5 m out along X: at q = 0 gravity loads the hinge with 4.905 N m and
// pulls q positive.
static rk_robot_runtime_blueprint gravity_arm(double max_effort, double friction_loss = 0.0,
                                              double damping = 0.0) {
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    for (auto &link : model.links) {
        link.mass = 1.0;
        link.inertia_tensor[0] = link.inertia_tensor[4] = link.inertia_tensor[8] = 0.01;
    }
    model.links[1].center_of_mass[0] = 0.5;
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, max_effort, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[1] = 1.0;
    model.joint_dynamics[0].friction_loss = friction_loss;
    model.joint_dynamics[0].damping = damping;
    return model;
}

struct ArmRun {
    double position;
    double effort;
};

// Runs the arm for `seconds` under one command and reports the final joint state.
static ArmRun run_gravity_arm(const rk_robot_runtime_blueprint &model,
                              const rk_robot_command &command, double seconds) {
    SessionFixture fixture(0.01, 5);
    auto simulation = fixture.simulation;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    if (command.target_count > 0) assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    const int ticks = static_cast<int>(seconds / 0.01);
    for (int tick = 0; tick < ticks; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 10'000'000u) == RK_OK);
    const auto value = state(robot);
    return {value.position[0], value.effort[0]};
}

static rk_robot_command arm_command(uint32_t mode, double target) {
    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0] = {0, mode, target, 0.0, 0.0};
    return command;
}

// TODO.md physics regression: a position command stalls when the joint's
// torque limit is below its gravity load, and moves once the limit is above it.
static void actuator_limit_stalls_then_lifts() {
    const double load = 9.81 * 0.5;
    const auto lift = arm_command(RK_TARGET_POSITION, -0.3);
    // Joint damping settles the arm where the limited effort balances gravity:
    // load * cos(q) = 3 N m.
    const auto weak = run_gravity_arm(gravity_arm(3.0, 0.0, 2.0), lift, 3.0);
    assert(std::abs(weak.position - std::acos(3.0 / load)) < 0.02); // Sagged, not lifted.
    assert(std::abs(std::abs(weak.effort) - 3.0) < 1e-6); // Pushing at its limit.
    const auto strong = run_gravity_arm(gravity_arm(20.0, 0.0, 2.0), lift, 3.0);
    assert(std::abs(strong.position + 0.3) < 0.01);
    assert(std::abs(strong.effort) < 20.0);
    const auto unpowered = run_gravity_arm(gravity_arm(0.0), lift, 1.0);
    assert(unpowered.position > 0.2);
    assert(std::abs(unpowered.effort) < 1e-8);
}

// A servo target is a plain PD with feedforward: it sags by load / stiffness,
// feedforward cancels the load, and validation bounds its terms.
// Independent gantry drives have kinematic fan-out relations. A position-
// dependent spring must follow the same topology policy as a constant spring.
static void kinematic_fanout_accepts_a_coupling_law() {
    SessionFixture fixture(0.01);
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 4;
    model.joint_count = 3;
    for (auto &link : model.links) {
        link.mass = 1.0;
        link.inertia_tensor[0] = link.inertia_tensor[4] = link.inertia_tensor[8] = 0.1;
    }
    for (uint32_t i = 0; i < model.joint_count; ++i) {
        auto &joint = model.joints[i];
        joint.joint = i;
        joint.type = RK_RUNTIME_JOINT_PRISMATIC;
        joint.parent_link = 0;
        joint.child_link = i + 1;
        joint.lower_limit = -1.0;
        joint.upper_limit = 1.0;
        joint.max_effort = 100.0;
        joint.limit_flags = RK_LIMIT_EFFORT;
        joint.axis[0] = 1.0;
        joint.parent_frame_rotation[3] = joint.child_frame_rotation[3] = 1.0;
    }
    model.coupling_count = 2;
    model.couplings[0] = {0, 1, 1.0, 0.0};
    model.couplings[1] = {0, 2, 1.0, 0.0};
    model.coupling_stiffness[0] = model.coupling_stiffness[1] = 1000.0;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    rk_simulation_coupling_law_desc law{};
    law.struct_size = sizeof(law);
    law.leader = 0;
    law.follower = 1;
    law.spring_count = 1;
    law.compliance[0] = 0.001;
    law.coordinate_count[0] = 1;
    law.coordinate_joint[0] = 1;
    law.gradient[0] = 0.0001;
    assert(rk_simulation_set_coupling_law(fixture.simulation, 0, &law) == RK_OK);
    law.spring_count = 0;
    assert(rk_simulation_set_coupling_law(fixture.simulation, 0, &law) == RK_ERROR_INVALID_ARGUMENT);
    law.spring_count = 1;
    law.leader = 1;
    law.follower = 2;
    assert(rk_simulation_set_coupling_law(fixture.simulation, 0, &law) == RK_ERROR_INVALID_ARGUMENT);
}

// Robots added while the caller has a topology update open join it, and then move as robots added one by one.
static void robots_join_an_open_topology_update() {
    const auto model = gravity_arm(50.0);
    const auto fall = [&](bool batched) {
        SessionFixture fixture(0.01);
        if (batched) assert(nksim_world_begin_topology_update(fixture.world) == NKSIM_OK);
        rk_robot_runtime robots[2]{};
        for (auto &robot : robots)
            assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
        if (batched) {
            assert(nksim_world_begin_topology_update(fixture.world) == NKSIM_ERROR_INVALID_STATE);
            assert(nksim_world_end_topology_update(fixture.world) == NKSIM_OK);
        }
        assert(nksim_world_end_topology_update(fixture.world) == NKSIM_ERROR_INVALID_STATE);
        for (uint64_t tick = 0; tick < 20; ++tick) assert(fixture.step(tick * 10000000) == RK_OK);
        std::array<double, 2> positions{};
        for (int index = 0; index < 2; ++index) positions[index] = state(robots[index]).position[0];
        return positions;
    };
    const auto apart = fall(false);
    assert(apart[0] != 0.0);
    assert(fall(true) == apart);
}

static void servo_target_runs_through_the_runtime() {
    const double load = 9.81 * 0.5;
    auto command = arm_command(RK_TARGET_SERVO, 0.0);
    command.servos[0] = {0.0, 200.0, 10.0, 0.0};
    const auto sag = run_gravity_arm(gravity_arm(50.0), command, 2.0);
    assert(std::abs(sag.position - load / 200.0) < 0.002);
    command.servos[0].feedforward = -load; // Gravity pulls q positive; push back.
    const auto held = run_gravity_arm(gravity_arm(50.0), command, 2.0);
    assert(std::abs(held.position) < 1e-3);

    auto invalid = command;
    invalid.servos[0].stiffness = -1.0;
    assert(rk_robot_command_validate(&invalid) == RK_ERROR_INVALID_ARGUMENT);
    invalid = command;
    invalid.targets[0].joint = RK_MAX_SERVO_JOINTS;
    assert(rk_robot_command_validate(&invalid) == RK_ERROR_INVALID_ARGUMENT);

    // Feedforward beyond the joint's effort limit is refused like an effort target.
    SessionFixture fixture(0.01, 1);
    auto simulation = fixture.simulation;
    const auto model = gravity_arm(3.0);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    // The refused command faults its robot, not the shared tick.
    assert(fixture.step(0) == RK_OK);
    assert(state(robot).safety == RK_SAFETY_FAULT);
}

// Joint friction loss compiled into the blueprint holds an unpowered arm,
// apart from the slow creep of MuJoCo's soft dry friction.
static void blueprint_joint_friction_holds_an_arm() {
    rk_robot_command none{};
    none.struct_size = sizeof(none);
    assert(run_gravity_arm(gravity_arm(0.0, 10.0), none, 0.4).position < 0.02);
    assert(run_gravity_arm(gravity_arm(0.0, 0.0), none, 0.4).position > 0.5);
}

// Rest height of a 10 kg floating sphere robot on a floor, for a contact time
// constant and contact filter.
static double sphere_rest_height(double time_constant, uint32_t contact_filter = 0,
                                 bool ground_plane = false) {
    SessionFixture fixture(0.005, 2, NKSIM_INTEGRATOR_IMPLICIT_FAST);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.floating_base = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    model.links[0].mass = 10.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 0.01;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.position[2] = 0.06;
    robot_desc.initial_pose.rotation[3] = 1.0;
    robot_desc.link_shape_count = 1;
    auto &sphere = robot_desc.link_shapes[0];
    sphere.type = RK_LINK_SHAPE_SPHERE;
    sphere.size[0] = 0.05;
    sphere.rotation[3] = 1.0;
    sphere.contact_time_constant = time_constant;
    sphere.contact_damping_ratio = 1.0;
    sphere.contact_filter = contact_filter;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    if (ground_plane) {
        assert(spawn_plane(session, NKSIM_MOTION_DYNAMIC, 1.0) == NKSIM_ERROR_INVALID_ARGUMENT);
        assert(spawn_plane(session) == NKSIM_OK);
    } else {
        const double floor_position[3] = {0.0, 0.0, -0.5}, floor_rotation[4] = {0.0, 0.0, 0.0, 1.0},
                     floor_half_extents[3] = {5.0, 5.0, 0.5};
        spawn_object(session, NKSIM_MOTION_STATIC, floor_position, floor_rotation, floor_half_extents);
    }
    for (int tick = 0; tick < 400; ++tick)
        assert(fixture.step(tick) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    assert(rk_simulation_get_robot_pose(simulation, 0, &pose) == RK_OK);
    return pose.position[2];
}

// A link built from several rigid parts collides through every part's hull.
// Two stacked cubes with a gap between them: the lower cube, the second hull,
// is what rests on the floor.
static void link_hulls_all_collide() {
    SessionFixture fixture(0.005, 2, NKSIM_INTEGRATOR_IMPLICIT_FAST);
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.floating_base = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    model.links[0].mass = 10.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 0.05;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.position[2] = 0.3;
    robot_desc.initial_pose.rotation[3] = 1.0;
    robot_desc.link_hull_count = 2;
    for (uint32_t piece = 0; piece < 2; ++piece) {
        auto &hull = robot_desc.link_hulls[piece];
        hull.link = 0;
        hull.vertex_count = 8;
        const double low = piece == 0 ? 0.0 : -0.2, high = piece == 0 ? 0.1 : -0.1;
        for (int corner = 0; corner < 8; ++corner) {
            hull.vertices[corner * 3] = (corner & 1) ? 0.05 : -0.05;
            hull.vertices[corner * 3 + 1] = (corner & 2) ? 0.05 : -0.05;
            hull.vertices[corner * 3 + 2] = (corner & 4) ? high : low;
        }
    }
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, &robot_desc, &robot) == RK_OK);
    const double floor_position[3] = {0.0, 0.0, -0.5}, floor_rotation[4] = {0.0, 0.0, 0.0, 1.0},
                 floor_half_extents[3] = {5.0, 5.0, 0.5};
    spawn_object(fixture.session, NKSIM_MOTION_STATIC, floor_position, floor_rotation, floor_half_extents);
    for (int tick = 0; tick < 400; ++tick)
        assert(fixture.step(tick) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    assert(rk_simulation_get_robot_pose(fixture.simulation, 0, &pose) == RK_OK);
    assert(std::abs(pose.position[2] - 0.2) < 0.01);
    auto invalid = std::make_unique<rk_simulation_robot_desc>();
    *invalid = robot_desc;
    invalid->link_hulls[1].link = 3;
    rk_robot_runtime rejected = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, invalid.get(), &rejected) != RK_OK);
}

// A softer contact (longer time constant) lets a robot's shape sink further.
static void link_shape_contact_softness_reaches_the_backend() {
    const double stiff = sphere_rest_height(0.02);
    const double soft = sphere_rest_height(0.2);
    assert(std::abs(stiff - 0.05) < 0.005);
    assert(soft < stiff - 0.005);
}

// An unpowered arm falls onto its 0.3 rad stop and, since MuJoCo's stops are
// compliant, rests slightly past it. With exact limits the runtime faults that
// robot (the tick itself succeeds); with an observed-limit tolerance it holds
// on the stop.
static rk_result arm_on_its_stop(double tolerance, double &position) {
    auto model = gravity_arm(0.0);
    model.joints[0].upper_limit = 0.3;
    model.observed_limit_tolerance = tolerance;
    SessionFixture fixture(0.01, 5);
    auto simulation = fixture.simulation;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    rk_result result = RK_OK;
    for (int tick = 0; tick < 200; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 10'000'000u) == RK_OK);
    position = state(robot).position[0];
    if (state(robot).safety == RK_SAFETY_FAULT) result = RK_ERROR_LIMIT;
    return result;
}

// Numerical precision is independent of constraint loading. At rated effort a soft stop can compress by a real
// distance; that must not be silently admitted as floating-point noise by the backend's precision report.
static void rated_stop_load_is_not_position_roundoff() {
    SessionFixture fixture(0.001, 5);
    double precision = -1.0;
    assert(nksim_world_get_position_precision(fixture.world, nullptr) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_world_get_position_precision(0, &precision) == NKSIM_ERROR_INVALID_HANDLE);
    assert(nksim_world_get_position_precision(fixture.world, &precision) == NKSIM_OK);
    assert(precision == 16.0 * std::numeric_limits<double>::epsilon());
    auto model = gravity_arm(20.0);
    model.joints[0].lower_limit = -0.3;
    model.joints[0].upper_limit = 0.3;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    auto command = arm_command(RK_TARGET_EFFORT, 20.0);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    bool limit_fault = false;
    for (int tick = 0; tick < 1000; ++tick) {
        assert(fixture.step(static_cast<uint64_t>(tick) * 1'000'000u) == RK_OK);
        const auto observed = state(robot);
        if (observed.safety == RK_SAFETY_FAULT) {
            limit_fault = true;
            break;
        }
    }
    assert(limit_fault);
    double after = 0.0;
    assert(nksim_world_get_position_precision(fixture.world, &after) == NKSIM_OK);
    assert(after == precision); // Neither applied force nor the optimizer's current residual changes coordinate roundoff.
}

static void observed_limit_tolerance_allows_compliant_stops() {
    double position = 0.0;
    assert(arm_on_its_stop(0.0, position) == RK_ERROR_LIMIT);
    assert(arm_on_its_stop(0.05, position) == RK_OK);
    assert(position > 0.3 && position < 0.35);
    auto invalid = gravity_arm(0.0);
    invalid.observed_limit_tolerance = -0.1;
    assert(rk_robot_runtime_blueprint_validate(&invalid) == RK_ERROR_INVALID_ARGUMENT);
}

// A joint held at its limit ends up a hair past it: a machine's Z axis parked
// at the top of travel reads noise-level positions on both sides, and here a
// torque limit just under the load lets the arm settle a few mrad past. With
// no overtravel the end stop is at the limit, the joint rests on it and the
// runtime faults; with overtravel the stop is beyond, and the joint holds.
static bool held_at_limit_faults(double overtravel, double &position) {
    // Gravity loads the arm 4.905 cos(q) N m; 4.68 N m balances it at 0.3045 rad.
    auto model = gravity_arm(4.68, 0.0, 2.0);
    model.joints[0].upper_limit = 0.3;
    model.joint_overtravel[0] = overtravel;
    SessionFixture fixture(0.01, 5);
    auto simulation = fixture.simulation;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    // Parked at the limit, as the axis is after homing.
    const double parked[] = {0.3};
    assert(rk_simulation_set_joint_positions(simulation, 0, parked, 1) == RK_OK);
    const auto hold = arm_command(RK_TARGET_POSITION, 0.3);
    assert(rk_robot_runtime_submit(robot, &hold) == RK_OK);
    for (int tick = 0; tick < 300; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 10'000'000u) == RK_OK);
    position = state(robot).position[0];
    return state(robot).safety == RK_SAFETY_FAULT;
}

// An unpowered arm falls onto its end stop, which overtravel moves out.
static double unpowered_arm_stop(double overtravel) {
    auto model = gravity_arm(0.0);
    model.joints[0].upper_limit = 0.3;
    model.joint_overtravel[0] = overtravel;
    model.observed_limit_tolerance = 0.05;
    SessionFixture fixture(0.01, 5);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    for (int tick = 0; tick < 200; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 10'000'000u) == RK_OK);
    return state(robot).position[0];
}

static void joint_overtravel_moves_stops_past_the_limits() {
    double position = 0.0;
    assert(held_at_limit_faults(0.0, position));
    assert(!held_at_limit_faults(0.02, position));
    assert(position > 0.301 && position < 0.31);
    assert(unpowered_arm_stop(0.0) < 0.31);
    const double moved = unpowered_arm_stop(0.03);
    assert(moved > 0.325 && moved < 0.35);
    auto invalid = gravity_arm(0.0);
    invalid.joint_overtravel[0] = -0.01;
    assert(rk_robot_runtime_blueprint_validate(&invalid) == RK_ERROR_INVALID_ARGUMENT);
}

// A plan commands every joint of a robot, fixed mounting joints included, as a
// CNC program on a generated machine does. A fixed joint is already where its
// target puts it, so the simulation ignores that target and drives the rest.
static void fixed_joint_targets_are_ignored() {
    auto model = gravity_arm(50.0);
    model.link_count = 3;
    model.joint_count = 2;
    model.links[2].mass = 0.5;
    model.links[2].inertia_tensor[0] = model.links[2].inertia_tensor[4] =
        model.links[2].inertia_tensor[8] = 0.01;
    model.joints[1] = {1, RK_RUNTIME_JOINT_FIXED, 1, 2, 0.0, 0.0, 0.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[1].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[1].parent_frame_rotation[3] = model.joints[1].child_frame_rotation[3] = 1.0;
    model.joints[1].parent_frame_position[0] = 1.0;
    model.joints[1].axis[1] = 1.0;
    SessionFixture fixture(0.01, 5);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 2;
    command.targets[0] = {0, RK_TARGET_POSITION, -0.2, 0.0, 0.0};
    command.targets[1] = {1, RK_TARGET_POSITION, 0.0, 0.0, 0.0};
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 200; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 10'000'000u) == RK_OK);
    assert(state(robot).safety != RK_SAFETY_FAULT);
    assert(std::abs(state(robot).position[0] + 0.2) < 0.01);
}

static void fixed_object_follower_tracks_and_releases_a_live_cad_body() {
    SessionFixture fixture(0.001, 4);
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.joint_count = 1;
    model.link_count = 2;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t i = 0; i < model.link_count; ++i) {
        model.links[i].mass = 1.0;
        model.links[i].inertia_tensor[0] = model.links[i].inertia_tensor[4] =
            model.links[i].inertia_tensor[8] = 1.0;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[2] = 1.0;
    rk_robot_runtime robot = 0;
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
    nksim_body_state seated_after{};
    seated_after.struct_size = sizeof(seated_after);
    assert(nksim_session_get_body_state(fixture.session, tool_body, &seated_after) == NKSIM_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(seated_after.position[axis] - seated_before.position[axis]) < 1e-10);
    for (uint32_t axis = 0; axis < 4; ++axis)
        assert(std::abs(seated_after.rotation[axis] - seated_before.rotation[axis]) < 1e-10);

    // The topology update is only legal after the host relinquishes the world.
    assert(start(fixture.session) == RK_OK);
    nksim_joint forbidden = 0;
    assert(rk_simulation_create_object_fixed_follower(fixture.simulation, 0, 1,
        tool_body, &forbidden) == RK_ERROR_INVALID_STATE);
    assert(stop(fixture.session) == RK_OK);

    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0] = {0, RK_TARGET_POSITION, 0.5, 0.0, 100.0};
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (uint64_t tick = 1; tick <= 500; ++tick)
        assert(fixture.step(tick * 1000000) == RK_OK);
    const auto moved = state(robot);
    assert(std::abs(moved.position[0]) > 0.1);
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

    assert(stop(fixture.session) == RK_OK);
    assert(rk_simulation_destroy_object_joint(fixture.simulation, attachment) == RK_OK);
    nksim_body_state released{};
    released.struct_size = sizeof(released);
    assert(nksim_session_get_body_state(fixture.session, tool_body, &released) == NKSIM_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(released.position[axis] - tool_after.position[axis]) < 1e-8);
    for (uint32_t axis = 0; axis < 4; ++axis)
        assert(std::abs(released.rotation[axis] - tool_after.rotation[axis]) < 1e-8);
    remove_object(fixture.session, tool);
}

static void articulated_robot_follower_tracks_and_releases_without_losing_tool_joints() {
    SessionFixture fixture(0.001, 4);
    auto make_model = [](bool floating) {
        rk_robot_runtime_blueprint model{};
        model.struct_size = sizeof(model);
        model.link_count = 2;
        model.joint_count = 1;
        model.floating_base = floating ? 1u : 0u;
        model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
        for (uint32_t link = 0; link < model.link_count; ++link) {
            model.links[link].mass = 1.0;
            model.links[link].inertia_tensor[0] = model.links[link].inertia_tensor[4] =
                model.links[link].inertia_tensor[8] = 1.0;
        }
        model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
        model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
        model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
        model.joints[0].axis[2] = 1.0;
        assert(rk_robot_runtime_blueprint_validate(&model) == RK_OK);
        return model;
    };
    auto arm = make_model(false);
    auto tool = make_model(true);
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
    rk_simulation_pose seated{};
    seated.struct_size = sizeof(seated);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &seated) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(seated.position[axis] - tool_before.position[axis]) < 1e-10);
    for (uint32_t axis = 0; axis < 4; ++axis)
        assert(std::abs(seated.rotation[axis] - tool_before.rotation[axis]) < 1e-10);

    assert(start(fixture.session) == RK_OK);
    nksim_joint forbidden = 0;
    assert(rk_simulation_create_robot_fixed_follower(fixture.simulation, 0, 1, 1, 0,
        &forbidden) == RK_ERROR_INVALID_STATE);
    assert(rk_simulation_destroy_robot_joint(fixture.simulation, mount) == RK_ERROR_INVALID_STATE);
    assert(stop(fixture.session) == RK_OK);

    rk_robot_command arm_command{};
    arm_command.struct_size = sizeof(arm_command);
    arm_command.sequence = 1;
    arm_command.kind = RK_COMMAND_JOINT_TARGETS;
    arm_command.target_count = 1;
    arm_command.targets[0] = {0, RK_TARGET_POSITION, 0.5, 0.0, 100.0};
    rk_robot_command tool_command = arm_command;
    tool_command.targets[0].target = 0.3;
    assert(rk_robot_runtime_submit(arm_runtime, &arm_command) == RK_OK);
    assert(rk_robot_runtime_submit(tool_runtime, &tool_command) == RK_OK);
    constexpr int settling_ticks = 2000;
    for (int tick = 1; tick <= settling_ticks; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 1000000) == RK_OK);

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
    const auto tool_coordinate = state(tool_runtime).position[0];
    if (std::abs(tool_coordinate - 0.3) >= 0.02)
        std::fprintf(stderr, "fixed follower: arm joint=%g, tool joint=%g, expected tool=0.3\n",
            state(arm_runtime).position[0], tool_coordinate);
    assert(std::abs(tool_coordinate - 0.3) < 0.02);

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
    for (int tick = settling_ticks + 1; tick <= settling_ticks + 50; ++tick)
        assert(fixture.step(static_cast<uint64_t>(tick) * 1000000) == RK_OK);
    assert(stop(fixture.session) == RK_OK);
    rk_simulation_pose parked{};
    parked.struct_size = sizeof(parked);
    assert(rk_simulation_get_link_pose(fixture.simulation, 1, 0, &parked) == RK_OK);
    for (uint32_t axis = 0; axis < 3; ++axis)
        assert(std::abs(parked.position[axis] - docked.position[axis]) < 1e-5);
    assert(rk_simulation_destroy_robot_joint(fixture.simulation, dock_mount) == RK_OK);
    remove_object(fixture.session, dock);
}

// A robot can start in a joint pose: set positions move the links it carries
// before the first step, out-of-limit poses are refused, and reset returns
// the joints to zero.
static void robots_start_in_a_joint_pose() {
    SessionFixture fixture(0.01, 1);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    auto model = gravity_arm(0.0);
    model.joints[0].lower_limit = -1.0;
    model.joints[0].upper_limit = 1.0;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);
    const double outside[] = {1.5};
    assert(rk_simulation_set_joint_positions(simulation, 0, outside, 1) == RK_ERROR_INVALID_ARGUMENT);
    const double pose[] = {-0.5};
    assert(rk_simulation_set_joint_positions(simulation, 0, pose, 2) == RK_ERROR_INVALID_ARGUMENT);
    assert(rk_simulation_set_joint_positions(simulation, 0, pose, 1) == RK_OK);
    // The arm link hangs from the hinge at its origin: -0.5 rad about Y
    // raises its +X axis, which the link frame's rotation shows.
    rk_simulation_pose link{};
    link.struct_size = sizeof(link);
    assert(rk_simulation_get_link_pose(simulation, 0, 1, &link) == RK_OK);
    assert(std::abs(link.rotation[1] - std::sin(-0.25)) < 1e-9);
    assert(fixture.step(0) == RK_OK);
    assert(std::abs(state(robot).position[0] + 0.5) < 0.01);
    assert(rk_simulation_set_joint_positions(simulation, 0, pose, 1) == RK_ERROR_INVALID_STATE);
    assert(stop(session) == RK_OK);
    assert(reset(session) == RK_OK);
    assert(fixture.step(0) == RK_OK);
    assert(std::abs(state(robot).position[0]) < 0.01);
}

// A shape that collides only through pairs passes through the floor; one that
// also meets the environment rests on it. Pairs must join two links' shapes.
static void link_shape_contact_filters_reach_the_backend() {
    assert(sphere_rest_height(0.02, 1) < -1.0);
    assert(std::abs(sphere_rest_height(0.02, 2) - 0.05) < 0.005);
    assert(std::abs(sphere_rest_height(0.02, 2, true) - 0.05) < 0.005); // On a ground plane.

    SessionFixture fixture(0.01, 1);
    auto simulation = fixture.simulation;
    const auto model = gravity_arm(0.0);
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.link_shape_count = 2;
    for (uint32_t index = 0; index < 2; ++index) {
        auto &shape = robot_desc.link_shapes[index];
        shape.link = index;
        shape.type = RK_LINK_SHAPE_SPHERE;
        shape.size[0] = 0.05;
        shape.rotation[3] = 1.0;
        shape.contact_filter = 1;
    }
    robot_desc.contact_pair_count = 1;
    robot_desc.contact_pairs[0].shape_a = 0;
    robot_desc.contact_pairs[0].shape_b = 0; // Both on link 0: refused.
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) != RK_OK);
    robot_desc.contact_pairs[0].shape_b = 1;
    robot_desc.contact_pairs[0].friction[0] = 0.5;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    assert(fixture.step(0) == RK_OK);
}

// A link with no shape under the "none" collision approximation touches
// nothing: a floating robot made of one passes through the floor.
static void shapeless_link_without_approximation_collides_with_nothing() {
    SessionFixture fixture(0.01, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 1;
    model.floating_base = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    model.links[0].mass = 1.0;
    model.links[0].inertia_tensor[0] = model.links[0].inertia_tensor[4] =
        model.links[0].inertia_tensor[8] = 0.01;
    auto robot_desc_storage = std::make_unique<rk_simulation_robot_desc>();
    auto &robot_desc = *robot_desc_storage;
    robot_desc.struct_size = sizeof(robot_desc);
    robot_desc.initial_pose.struct_size = sizeof(robot_desc.initial_pose);
    robot_desc.initial_pose.position[2] = 0.1;
    robot_desc.initial_pose.rotation[3] = 1.0;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, &robot_desc, &robot) == RK_OK);
    assert(spawn_plane(session) == NKSIM_OK);
    for (int tick = 0; tick < 100; ++tick)
        assert(fixture.step(tick) == RK_OK);
    rk_simulation_pose pose{};
    pose.struct_size = sizeof(pose);
    assert(rk_simulation_get_robot_pose(simulation, 0, &pose) == RK_OK);
    assert(pose.position[2] < -1.0);
}

// A stepper controller sees pulse counters; gravity and missed steps remain physical, including at the limit switch.
static void stepper_feedback_is_not_physical_deflection() {
    for (double scale : {1000.0, -1000.0}) {
        auto model = gravity_arm(50.0);
        model.joint_servo[0] = {100.0, 10.0, 0.0};
        model.joint_stepper[0] = {scale, 0.0};
        model.sensor_count = 2;
        model.sensors[0].kind = RK_SENSOR_ENCODER;
        model.sensors[0].rotation[3] = 1.0;
        model.sensors[1].kind = RK_SENSOR_JOINT_SWITCH;
        model.sensors[1].link = 1;
        model.sensors[1].rotation[3] = 1.0;
        model.sensor_joint[1] = 0;
        model.sensor_window_lower[1] = 0.42;
        model.sensor_window_upper[1] = 0.48;
        SessionFixture fixture(0.001, 2);
        rk_robot_runtime robot = 0;
        assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
        auto command = arm_command(RK_TARGET_POSITION, 0.4);
        assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
        for (int tick = 0; tick < 2000; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
        auto observed = state(robot);
        assert(std::abs(observed.position[0] - 0.4) < 1e-12);
        assert(std::abs(sensor_of(observed, 0).values[0] - 0.4) < 1e-12);
        assert(sensor_of(observed, 1).values[0] == 1.0);
        rk_simulation_pose physical{};
        physical.struct_size = sizeof(physical);
        assert(rk_simulation_get_link_pose(fixture.simulation, 0, 1, &physical) == RK_OK);
        auto angle = 2.0 * std::atan2(physical.rotation[1], physical.rotation[3]);
        assert(std::abs(100.0 * (angle - 0.4) - 4.905 * std::cos(angle)) < 1e-3);
        rk_robot_snapshot physical_observation{};
        physical_observation.struct_size = sizeof(physical_observation);
        assert(rk_robot_runtime_snapshot_endpoint(robot, &physical_observation) == RK_OK);
        assert(std::abs(physical_observation.position[0] - angle) < 1e-12);
        assert(std::abs(physical_observation.setpoint_position[0] - 0.4) < 1e-12);
        assert(rk_simulation_set_joint_slip(fixture.simulation, 0, 0, -0.1) == RK_OK);
        for (int tick = 2000; tick < 4000; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
        observed = state(robot);
        assert(std::abs(observed.position[0] - 0.4) < 1e-12);
        assert(sensor_of(observed, 1).values[0] == 0.0);
        assert(rk_simulation_get_link_pose(fixture.simulation, 0, 1, &physical) == RK_OK);
        angle = 2.0 * std::atan2(physical.rotation[1], physical.rotation[3]);
        assert(std::abs(100.0 * (angle - 0.3) - 4.905 * std::cos(angle)) < 1e-3);
        command = arm_command(RK_TARGET_VELOCITY, 0.05);
        command.sequence = 2;
        assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
        for (int tick = 4000; tick < 5000; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
        assert(std::abs(state(robot).position[0] - 0.45) <= 0.001001);
        command.kind = RK_COMMAND_STOP;
        command.target_count = 0;
        command.sequence = 3;
        assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
        assert(fixture.step(5'000'000'000ull) == RK_OK);
        const double held_counter = state(robot).position[0];
        for (int tick = 5001; tick < 5200; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
        assert(state(robot).position[0] == held_counter);
        assert(stop(fixture.session) == RK_OK);
        assert(reset(fixture.session) == RK_OK);
        assert(fixture.step(0) == RK_OK);
        assert(std::abs(state(robot).position[0]) < 1e-12);
    }
    std::puts("Open-loop stepper counters, physical switches and reset passed");
}

// Counter quantization must not replace the polynomial driving a physical hold.
// Otherwise unrounded velocities and rounded positions create acceleration spikes.
static void stepper_counter_rounding_preserves_analytic_hold_reference() {
    auto model = gravity_arm(50.0);
    model.joint_servo[0] = {1000.0, 100.0, 1.0};
    model.joint_stepper[0] = {1000.0, 0.0};
    SessionFixture fixture(0.001, 20);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    rk_plan_header header{};
    header.struct_size = sizeof(header);
    header.sequence = 1;
    header.plan_id = 43;
    header.tag = 43;
    header.model_revision = model.revision;
    header.required_capabilities = RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
    header.ends_at_rest = 1;
    const int64_t starts[] = {0}, durations[] = {1'000'000'000};
    const int32_t degrees[] = {5};
    const int32_t joint_map[] = {0};
    // .05*(10*t^3 - 15*t^4 + 6*t^5), at rest at both ends.
    const double coefficients[] = {0.0, 0.0, 0.0, 0.5, -0.75, 0.3};
    assert(rk_robot_runtime_submit_plan(robot, &header, starts, durations,
        degrees, 1, coefficients, 6, joint_map, 1, nullptr, 0) == RK_OK);
    double peak = 0.0, peak_counter_error = 0.0;
    for (int tick = 0; tick < 1200; ++tick) {
        assert(fixture.step(tick * 1'000'000ull) == RK_OK);
        const auto observed = state(robot);
        rk_robot_snapshot physical{};
        physical.struct_size = sizeof(physical);
        assert(rk_robot_runtime_snapshot_endpoint(robot, &physical) == RK_OK);
        const double reference = physical.setpoint_position[0];
        peak = std::max(peak, std::abs(physical.position[0] - reference));
        peak_counter_error = std::max(peak_counter_error, std::abs(observed.position[0] - reference));
        assert(std::abs(observed.position[0] * 1000.0 - std::round(observed.position[0] * 1000.0)) < 1e-10);
    }
    std::printf("analytic stepper hold: peak=%g rad, counter error=%g rad\n", peak, peak_counter_error);
    std::fflush(stdout);
    // Two maximum-velocity physics substeps (2*.09375*.001/20), plus roundoff.
    assert(peak < 2.0 * 0.09375 * 0.001 / 20.0 + 1e-9);
    assert(peak_counter_error <= 0.0005 + 1e-12);
}

// Calibration must translate both ends of an interpolated reference into endpoint coordinates.
static void calibrated_stepper_interpolation_keeps_counter_origin() {
    auto model = gravity_arm(50.0);
    model.joint_servo[0] = {100.0, 10.0, 0.0};
    model.joint_stepper[0] = {1000.0, 0.0};
    SessionFixture fixture(0.001, 2);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    auto command = arm_command(RK_TARGET_POSITION, 0.4);
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 100; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
    const double offsets[] = {0.1};
    assert(rk_robot_runtime_calibrate_coordinates(robot, offsets, 1) == RK_OK);
    rk_robot_snapshot calibrated{};
    calibrated.struct_size = sizeof(calibrated);
    assert(rk_robot_runtime_snapshot_full(robot, &calibrated) == RK_OK);
    rk_plan_header header{};
    header.struct_size = sizeof(header);
    header.sequence = 2;
    header.plan_id = 42;
    header.tag = 42;
    header.model_revision = model.revision;
    header.calibration_revision = calibrated.calibration_revision;
    header.required_capabilities = RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE;
    header.start_position[0] = calibrated.position[0];
    header.ends_at_rest = 1;
    const int64_t starts[] = {0}, durations[] = {100'000'000};
    const int32_t degrees[] = {0};
    const int32_t joint_map[] = {0};
    const double coefficients[] = {0.5, 0.0, 0.0, 0.0, 0.0, 0.0};
    assert(rk_robot_runtime_submit_plan(robot, &header, starts, durations, degrees, 1, coefficients, 6, joint_map, 1, nullptr, 0) == RK_OK);
    for (int tick = 100; tick < 250; ++tick) {
        assert(fixture.step(tick * 1'000'000ull) == RK_OK);
        assert(std::abs(state(robot).position[0] - 0.5) < 1e-12);
    }
}

// Two motor holds act through a rigid squared transmission. The axis has no third position loop.
static void squared_stepper_holds_share_the_load() {
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.joint_count = 4;
    model.link_count = 5;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_NONE;
    for (auto &link : model.links) {
        link.mass = 0.1;
        link.inertia_tensor[0] = link.inertia_tensor[4] = link.inertia_tensor[8] = 1e-4;
    }
    model.links[1].mass = 1.0;
    for (uint32_t joint = 0; joint < 4; ++joint) {
        model.joints[joint] = {joint, joint == 0 ? RK_RUNTIME_JOINT_PRISMATIC : RK_RUNTIME_JOINT_REVOLUTE,
            0, joint + 1, -1.0, 1.0, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
        model.joints[joint].limit_flags = RK_LIMIT_EFFORT;
        model.joints[joint].axis[2] = 1.0;
        model.joints[joint].parent_frame_rotation[3] = model.joints[joint].child_frame_rotation[3] = 1.0;
    }
    model.coupling_count = 2;
    model.couplings[0] = {0, 1, 1000.0, 0.0};
    model.couplings[1] = {0, 2, 1000.0, 0.0};
    model.joint_servo[1] = {2.0, 0.02, 0.0};
    model.joint_servo[2] = {6.0, 0.02, 0.0};
    model.joint_stepper[1] = model.joint_stepper[2] = {1000.0, 0.0};
    model.joint_servo[3] = {10.0, 0.1, 0.0};
    model.joint_stepper[3] = {1000.0, 0.0};
    SessionFixture fixture(0.001, 10);
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(fixture.simulation, &model, nullptr, &robot) == RK_OK);
    auto command = arm_command(RK_TARGET_POSITION, 0.0001);
    command.target_count = 4;
    command.targets[1] = {1, RK_TARGET_POSITION, 0.1, 0.0, 0.0};
    command.targets[2] = {2, RK_TARGET_POSITION, 0.1, 0.0, 0.0};
    command.targets[3] = {3, RK_TARGET_POSITION, 0.0005, 0.0, 0.0};
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 0; tick < 2000; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
    const auto observed = state(robot);
    assert(std::abs(observed.position[0] - 0.0001) < 1e-12);
    assert(std::abs(observed.position[1] - 0.1) < 1e-12 && std::abs(observed.position[2] - 0.1) < 1e-12);
    rk_simulation_pose physical{};
    physical.struct_size = sizeof(physical);
    assert(rk_simulation_get_link_pose(fixture.simulation, 0, 1, &physical) == RK_OK);
    const double sag = 0.0001 - physical.position[2];
    std::printf("Squared holds: sag %.9g, derived %.9g\n", sag, 9.81 / 8e6);
    assert(std::abs(sag - 9.81 / 8e6) < 2e-7);
    rk_simulation_pose motor{};
    motor.struct_size = sizeof(motor);
    assert(rk_simulation_get_link_pose(fixture.simulation, 0, 2, &motor) == RK_OK);
    const double physical_angle = 2.0 * std::atan2(motor.rotation[2], motor.rotation[3]);
    assert(rk_simulation_set_squaring_hold(fixture.simulation, 0, 1, 1, physical_angle) == RK_OK);
    command.sequence = 2;
    command.targets[0].target = 0.0002;
    command.targets[1].target = command.targets[2].target = 0.2;
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 2000; tick < 2500; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
    const auto squared = state(robot);
    assert(std::abs(squared.position[1] - 0.1) < 1e-12 && std::abs(squared.position[2] - 0.2) < 1e-12);
    assert(std::abs(squared.position[0] - 0.00015) < 1e-12);
    assert(rk_simulation_set_squaring_hold(fixture.simulation, 0, 1, 0, physical_angle) == RK_OK);
    const uint32_t shafts[] = {1, 2};
    const double zeros[] = {0.05, 0.05};
    assert(rk_robot_runtime_calibrate_home_drives(robot, shafts, zeros, 2) == RK_OK);
    assert(std::abs(state(robot).position[0] - 0.0002) < 1e-12);
    rk_robot_snapshot anchors{};
    anchors.struct_size = sizeof(anchors);
    assert(rk_robot_runtime_snapshot_full(robot, &anchors) == RK_OK);
    // An unrelated half-step rounds away from zero, independently of calibration.
    assert(anchors.position[3] == 0.001 && anchors.setpoint_position[3] == 0.0005);
    command.sequence = 3;
    command.targets[0].target = 0.0003;
    command.targets[1].target = command.targets[2].target = 0.3;
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    for (int tick = 2500; tick < 3000; ++tick) assert(fixture.step(tick * 1'000'000ull) == RK_OK);
    const auto calibrated = state(robot);
    assert(std::abs(calibrated.position[0] - 0.0003) < 1e-12);
    assert(std::abs(calibrated.position[1] - 0.25) < 1e-12 && std::abs(calibrated.position[2] - 0.35) < 1e-12);
    std::puts("Both reflected stepper holds carry the squared axis passed");
}

// Reconstruct only the axes observed by these counters. Another mechanism's compliant physical feedback stays intact.
static void counter_reconstruction_preserves_other_mechanisms() {
    rk_robot_runtime_blueprint model{};
    model.joint_count = 5;
    model.coupling_count = 2;
    model.couplings[0] = {0, 1, 1000.0, 1.0};
    model.couplings[1] = {2, 3, 10.0, 0.0};
    robotkit::JointFeedback feedback;
    const uint32_t motors[] = {1, 4};
    assert(feedback.configure(model, motors, true));
    rk_robot_state observation{};
    observation.position[1] = 201.0;
    observation.position[2] = 0.123;
    observation.position[3] = 9.0;
    observation.position[4] = 0.7;
    feedback.reconstruct(observation);
    assert(std::abs(observation.position[0] - 0.2) < 1e-12);
    assert(observation.position[1] == 201.0 && observation.position[4] == 0.7);
    assert(observation.position[2] == 0.123 && observation.position[3] == 9.0);
}

int main() {
    for (void (*volatile run)() : {
             ideal_rejects_step_counter_devices,
             stepper_counter_rounding_preserves_analytic_hold_reference,
             counter_reconstruction_preserves_other_mechanisms,
             stepper_feedback_is_not_physical_deflection,
             calibrated_stepper_interpolation_keeps_counter_origin,
             squared_stepper_holds_share_the_load,
         }) {
        run();
    }
    shapeless_link_without_approximation_collides_with_nothing();
    link_shape_contact_filters_reach_the_backend();
    fixed_object_follower_tracks_and_releases_a_live_cad_body();
    articulated_robot_follower_tracks_and_releases_without_losing_tool_joints();
    mounted_tool_mass_loads_arm<SessionFixture>();
    robot_mount_observations_come_from_physics<SessionFixture>();
    robot_mount_with_only_parent_displaced<SessionFixture>();
    robots_start_in_a_joint_pose();
    rated_stop_load_is_not_position_roundoff();
    observed_limit_tolerance_allows_compliant_stops();
    joint_overtravel_moves_stops_past_the_limits();
    fixed_joint_targets_are_ignored();
    link_hulls_all_collide();
    actuator_limit_stalls_then_lifts();
    servo_target_runs_through_the_runtime();
    kinematic_fanout_accepts_a_coupling_law();
    robots_join_an_open_topology_update();
    blueprint_joint_friction_holds_an_arm();
    link_shape_contact_softness_reaches_the_backend();
    link_primitives_collide_in_link_frame();
    floating_base_falls_and_settles(false);
    floating_base_falls_and_settles(true);
    robot_base_can_be_pushed(false);
    robot_base_can_be_pushed(true);
    convex_link_and_box_link_build();
    tool_hulls_collide_only_on_their_pieces();
    physical_link_hulls_replace_the_generic_robot_box();
    tool_piece_contact_is_reported(1.07, false);
    tool_piece_contact_is_reported(1.04, true);
    tool_piece_contact_is_reported(1.04, true, false, true);
    tool_piece_contact_is_reported(1.07, false, true);
    captured_contacts_survive_realtime_steps();
    unowned_ground_contact_reports_world();
    carried_object_contact_wrench_is_attributed_to_tool_link();
    carried_object_contact_wrench_is_attributed_to_tool_link(true);
    carried_object_contact_wrench_is_attributed_to_tool_link(true, true);
    carried_object_contact_with_its_own_link_is_not_external_load();

    SessionFixture fixture(0.005, 2);
    auto simulation = fixture.simulation;
    auto session = fixture.session;
    rk_robot_runtime_blueprint model{};
    model.struct_size = sizeof(model);
    model.link_count = 2;
    model.joint_count = 1;
    model.collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t i = 0; i < model.link_count; ++i) {
        model.links[i].mass = 1.0;
        model.links[i].inertia_tensor[0] = model.links[i].inertia_tensor[4] = model.links[i].inertia_tensor[8] = 1.0;
    }
    model.joints[0] = {0, RK_RUNTIME_JOINT_REVOLUTE, 0, 1, -3.14, 3.14, 100.0, {}, {}, {}, {}, {}, 0, 0, 0, 0};
    model.joints[0].limit_flags |= RK_LIMIT_EFFORT;
    model.joints[0].parent_frame_rotation[3] = model.joints[0].child_frame_rotation[3] = 1.0;
    model.joints[0].axis[2] = 1.0;
    model.sensor_count = 2;
    model.sensors[0].kind = RK_SENSOR_IMU;
    model.sensors[0].link = 1; // Articulated link, not the static base.
    model.sensors[0].position[0] = 0.5; // Nonzero mount produces centripetal acceleration.
    model.sensors[0].rotation[3] = 1.0;
    model.sensors[1].kind = RK_SENSOR_LIDAR;
    model.sensors[1].rotation[3] = 1.0;
    model.sensors[1].ray_count = 16;
    model.sensors[1].max_range = 20.0;
    rk_robot_runtime robot = 0;
    assert(rk_simulation_add_robot(simulation, &model, nullptr, &robot) == RK_OK);

    // Falling box crosses and leaves the LiDAR plane. Contact response is
    // checked independently by the sim_mujoco backend's plane-drop fixture.
    const double box_position[3] = {2.0, 0.0, 1.0};
    const double box_rotation[4] = {0.0, 0.0, 0.0, 1.0};
    const double box_half_extents[3] = {0.25, 0.25, 0.25};
    auto falling = spawn_object(session, NKSIM_MOTION_DYNAMIC, box_position, box_rotation,
        box_half_extents, 1.0);

    rk_robot_command command{};
    command.struct_size = sizeof(command);
    command.sequence = 1;
    command.kind = RK_COMMAND_JOINT_TARGETS;
    command.target_count = 1;
    command.targets[0] = {0, RK_TARGET_POSITION, 0.5, 0.0, 100.0};
    assert(rk_robot_runtime_submit(robot, &command) == RK_OK);
    bool saw_motion = false, saw_specific_force = false, saw_occlusion = false;
    for (int tick = 0; tick < 400; ++tick) {
        assert(fixture.step(tick) == RK_OK);
        const auto sample = state(robot);
        if (tick == 0) {
            assert(sample.sensors[0].sequence == 0);
            assert(sensor_of(sample, 1).values[0] == 20.0);
        }
        if (tick > 0) {
            const auto imu = sensor_of(sample, 0);
            assert(imu.value_count == 6);
            // MuJoCo's hinge velocity and the mounted gyroscope agree.
            assert(std::abs(imu.values[2] - sample.velocity[0]) < 1e-8);
            if (std::abs(imu.values[2]) > 0.1) saw_motion = true;
            if (imu.values[3] < -0.01) saw_specific_force = true;
            assert(std::abs(imu.values[5] - 9.81) < 1e-6);
        }
        if (sensor_of(sample, 1).values[0] < 2.0) saw_occlusion = true;
    }
    const auto final = state(robot);
    assert(saw_motion && saw_specific_force && saw_occlusion);
    assert(std::abs(final.position[0] - 0.5) < 0.05);
    assert(sensor_of(final, 1).values[0] == 20.0);
    assert(stop(session) == RK_OK);
    remove_object(session, falling);
    assert(step(session, 500) == RK_OK);
    assert(sensor_of(state(robot), 1).values[0] == 20.0);
    assert(stop(session) == RK_OK);
    assert(reset(session) == RK_OK);
    assert(step(session, 0) == RK_OK);
    assert(std::abs(state(robot).position[0]) < 1e-9);
    assert(state(robot).sensors[0].sequence == 0);
    std::puts("MuJoCo articulated IMU and moving-occluder LiDAR tests passed");
}
