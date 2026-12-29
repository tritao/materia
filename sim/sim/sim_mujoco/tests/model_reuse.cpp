// What the backend reuses between compiled models: excludes change without a compile, equal hulls share one mesh, and a
// world built again as it was copies its model.

#include "mujoco_backend.hpp"
#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include "nativekit_sim_session.h"

#include <mujoco/mjxmacro.h>

#include <bit>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <functional>
#include <thread>

namespace {

using nksim_mujoco::MujocoBackend;
using nksim_mujoco::compile_count;

nksim::BackendShapePart box(double x, double y, double z) {
    nksim::BackendShapePart part;
    part.type = NKSIM_SHAPE_BOX;
    part.parameters = {x, y, z, 0.0};
    return part;
}

// A square pyramid: a hull that is no box, so MuJoCo makes a mesh of it.
nksim::BackendShapePart pyramid(float height) {
    nksim::BackendShapePart part;
    part.type = NKSIM_SHAPE_CONVEX;
    part.vertices = {-0.1f, -0.1f, 0, 0.1f, -0.1f, 0, 0.1f, 0.1f, 0, -0.1f, 0.1f, 0, 0.02f, 0.01f, height};
    return part;
}

nksim::BackendBodyDesc body(std::uint32_t motion, nksim::BackendShapePart part, double x, double z) {
    nksim::BackendBodyDesc desc;
    desc.motion_type = motion;
    desc.mass = motion == NKSIM_MOTION_DYNAMIC ? 1.0 : 0.0;
    desc.shape_type = part.type;
    desc.shape_parameters = part.parameters;
    desc.shape_parts.push_back(std::move(part));
    desc.position = {x, 0.0, z};
    desc.collision_layer = desc.collision_mask = 1;
    return desc;
}

/** A floor, a box and two equal pyramids resting on it, two boxes in each other, and an arm of two links with a belt. */
struct Scene {
    nksim_world_desc world{};
    std::vector<nksim::BackendBodyDesc> bodies;
    std::vector<nksim::BackendJointDesc> joints;
    std::vector<nksim::BackendJointCoupling> couplings;
    std::vector<nksim::BackendClosure> closures;
    std::vector<nksim::BackendContactPair> pairs;

    Scene() {
        world.struct_size = sizeof(world);
        world.gravity[2] = -9.81;
        world.fidelity = NKSIM_FIDELITY_PHYSICAL;
        bodies.push_back(body(NKSIM_MOTION_STATIC, box(4.0, 4.0, 0.1), 0.0, -0.1));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, box(0.1, 0.1, 0.1), 0.0, 0.1));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, pyramid(0.2f), 1.0, 0.001));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, pyramid(0.2f), 2.0, 0.001));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, box(0.1, 0.1, 0.1), -1.0, 0.1));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, box(0.1, 0.1, 0.1), -1.05, 0.25));
        bodies.push_back(body(NKSIM_MOTION_STATIC, box(0.05, 0.05, 0.05), -2.0, 1.0));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, box(0.05, 0.05, 0.05), -2.0, 1.2));
        bodies.push_back(body(NKSIM_MOTION_DYNAMIC, box(0.05, 0.05, 0.05), -2.0, 1.4));
        for (std::uint64_t link = 7; link <= 8; ++link) {
            nksim::BackendJointDesc joint;
            joint.type = NKSIM_JOINT_REVOLUTE;
            joint.body_a = link;
            joint.body_b = link + 1;
            joint.anchor_a = {0.0, 0.0, 0.1};
            joint.anchor_b = {0.0, 0.0, -0.1};
            joint.axis_a = {0.0, 1.0, 0.0};
            joint.lower_limit = -2.0;
            joint.upper_limit = 2.0;
            joint.armature = 0.01;
            joint.damping = 0.1;
            joints.push_back(joint);
        }
        couplings.push_back({1, 2, 0.5, 0.0, 200.0, 0.2});
    }
};

std::unique_ptr<MujocoBackend> build(const Scene &scene, bool batched_exclude = false) {
    auto backend = std::make_unique<MujocoBackend>();
    assert(backend->initialize(scene.world) == NKSIM_OK);
    assert(backend->begin_topology_update() == NKSIM_OK);
    std::uint64_t id = 0;
    for (const auto &desc : scene.bodies) assert(backend->body_create(desc, &id) == NKSIM_OK);
    for (const auto &desc : scene.joints) assert(backend->joint_create(desc, &id) == NKSIM_OK);
    for (const auto &desc : scene.couplings) assert(backend->joint_couple(desc) == NKSIM_OK);
    for (const auto &desc : scene.closures) assert(backend->closure_create(desc) == NKSIM_OK);
    for (const auto &desc : scene.pairs) assert(backend->contact_pair_create(desc) == NKSIM_OK);
    if (batched_exclude) assert(backend->body_exclude_pair(5, 6) == NKSIM_OK);
    assert(backend->end_topology_update() == NKSIM_OK);
    return backend;
}

std::uint64_t compiles(const std::function<void()> &work) {
    const auto before = compile_count.load();
    work();
    return compile_count.load() - before;
}

std::vector<std::uint64_t> run(MujocoBackend &backend, std::size_t bodies, int ticks) {
    std::vector<std::uint64_t> bits;
    std::vector<nksim::BackendBodyState> states(bodies);
    for (int tick = 0; tick < ticks; ++tick) {
        assert(backend.step(0.01, 10) == NKSIM_OK);
        for (std::size_t index = 0; index < bodies; ++index) states[index].backend_body = index + 1;
        assert(backend.read_body_states(states.data(), static_cast<std::uint32_t>(bodies)) == NKSIM_OK);
        for (const auto &state : states) {
            for (const double value : state.position) bits.push_back(std::bit_cast<std::uint64_t>(value));
            for (const double value : state.rotation) bits.push_back(std::bit_cast<std::uint64_t>(value));
            for (const double value : state.linear_velocity) bits.push_back(std::bit_cast<std::uint64_t>(value));
        }
    }
    return bits;
}

bool touching(MujocoBackend &backend, std::uint64_t first, std::uint64_t second) {
    std::vector<nksim::BackendContact> contacts;
    assert(backend.read_contacts(contacts) == NKSIM_OK);
    for (const auto &contact : contacts)
        if ((contact.body_a == first && contact.body_b == second) ||
            (contact.body_a == second && contact.body_b == first)) return true;
    return false;
}

// Every size, option and array. Excludes are compared by value: they are the world's own.
bool same_model(const mjModel *a, const mjModel *b) {
    bool same = true;
#define X(name) same = same && a->name == b->name;
    MJMODEL_SIZES
#undef X
    if (!same) return false;
#define X(type, name, nr, nc)                                                                      \
    if (std::strcmp(#name, "name_excludeadr") != 0 && static_cast<std::size_t>(a->nr) * (nc) != 0) \
        same = same && std::memcmp(a->name, b->name, sizeof(type) * static_cast<std::size_t>(a->nr) * (nc)) == 0;
    {
        MJMODEL_POINTERS_PREAMBLE(a)
        MJMODEL_POINTERS
    }
#undef X
    return same && std::memcmp(&a->opt, &b->opt, sizeof(a->opt)) == 0 &&
        std::memcmp(&a->stat, &b->stat, sizeof(a->stat)) == 0;
}

void excludes_change_without_a_compile() {
    const Scene scene;
    const auto count = scene.bodies.size();
    auto plain = build(scene);
    run(*plain, count, 1);
    assert(touching(*plain, 5, 6));

    // Excluded after the build or inside it, the world is the same to the last bit.
    const auto inside = build(scene, true);
    auto after = build(scene);
    assert(compiles([&] { assert(after->body_exclude_pair(6, 5) == NKSIM_OK); }) == 0);
    assert(after->compiled_model()->nexclude == inside->compiled_model()->nexclude);
    assert(same_model(after->compiled_model(), inside->compiled_model()));
    assert(run(*after, count, 100) == run(*inside, count, 100));
    assert(!touching(*after, 5, 6));
    // The world it shares a cached model with keeps its own excludes.
    assert(plain->compiled_model()->nexclude + 1 == after->compiled_model()->nexclude);
    assert(plain->body_exclude_pair(1, 1) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(plain->body_exclude_pair(1, 99) == NKSIM_ERROR_INVALID_HANDLE);

    // A declared set can also take an exclude back: the arm's links, joined, collide only if told to.
    const auto excluded = plain->compiled_model()->nexclude;
    assert(compiles([&] {
        assert(plain->exclusions_set({7, 8, 9}, {{7, 8}}) == NKSIM_OK);
        assert(plain->compiled_model()->nexclude == excluded - 1);
        assert(plain->exclusions_set({7, 8, 9}, {{7, 8}, {8, 9}, {7, 9}}) == NKSIM_OK);
        assert(plain->compiled_model()->nexclude == excluded + 1);
    }) == 0);
}

// An exclude derives the pose with no contact solved, so the next step may not start from that as from a tick's own.
void a_resting_box_stays_held_after_an_exclude() {
    Scene scene;
    // A box that never turns is put back to the last bit where the tick left it, which is when a step may reuse one.
    scene.joints.clear();
    scene.couplings.clear();
    scene.bodies = {body(NKSIM_MOTION_STATIC, box(4.0, 4.0, 0.1), 0.0, -0.1),
        body(NKSIM_MOTION_DYNAMIC, box(0.1, 0.1, 0.1), 0.0, 0.1), body(NKSIM_MOTION_STATIC, box(0.1, 0.1, 0.1), 2.0, 0.1)};
    const auto backend = build(scene);
    run(*backend, scene.bodies.size(), 50);
    const auto rising = [&] {
        nksim::BackendBodyState state;
        state.backend_body = 2;
        assert(backend->read_body_states(&state, 1) == NKSIM_OK);
        return state.linear_velocity[2];
    };
    assert(std::abs(rising()) < 1e-4);
    assert(backend->body_exclude_pair(2, 3) == NKSIM_OK);
    // Unheld, it would fall at 0.00981 m/s after this one step.
    assert(backend->step(0.001, 1) == NKSIM_OK);
    assert(std::abs(rising()) < 1e-4);
}

// MuJoCo walks its excludes in step with the body pairs, which come in ascending order.
void excludes_are_sorted_by_body_pair() {
    const Scene scene;
    const auto backend = build(scene);
    for (const auto &[first, second] : {std::pair{6u, 5u}, {4u, 2u}, {9u, 2u}, {3u, 2u}, {3u, 2u}})
        assert(backend->body_exclude_pair(first, second) == NKSIM_OK);
    const auto *model = backend->compiled_model();
    for (mjtSize index = 1; index < model->nexclude; ++index)
        assert(model->exclude_signature[index - 1] < model->exclude_signature[index]);
    for (mjtSize index = 0; index < model->nexclude; ++index)
        assert((model->exclude_signature[index] >> 16) < (model->exclude_signature[index] & 0xffff));
}

// A part that meets the environment is compiled into one pair per part it meets, less the excluded ones.
void excludes_drop_environment_pairs() {
    Scene scene;
    scene.bodies[4].shape_parts[0].contact_filter = NKSIM_CONTACT_PAIRS_AND_ENVIRONMENT;
    scene.bodies[4].shape_parts[0].friction[0] = 0.4;
    scene.bodies[5].shape_parts[0].friction[0] = 0.7;
    const auto count = scene.bodies.size();
    const auto inside = build(scene, true), after = build(scene);
    const auto pairs = after->compiled_model()->npair;
    assert(pairs > 2);
    assert(compiles([&] { assert(after->body_exclude_pair(5, 6) == NKSIM_OK); }) == 0);
    const auto *a = after->compiled_model(), *b = inside->compiled_model();
    assert(a->npair == pairs - 1 && b->npair == pairs - 1);
    MJMODEL_POINTERS_PREAMBLE(a)
#define X(type, name, nr, nc) \
    if (std::strcmp(#nr, "npair") == 0 && std::strcmp(#name, "name_pairadr") != 0) \
        assert(std::memcmp(a->name, b->name, sizeof(type) * static_cast<std::size_t>(a->nr) * (nc)) == 0);
    MJMODEL_POINTERS
#undef X
    assert(run(*after, count, 100) == run(*inside, count, 100));
    assert(!touching(*after, 5, 6) && touching(*after, 1, 5));

    // What an exclude does not simply take out is compiled: a lifted exclude, and a pair the caller made itself.
    assert(compiles([&] { assert(after->exclusions_set({7, 8, 9}, {}) == NKSIM_OK); }) == 1);
    scene.pairs.push_back({5, 0, 6, 0, {}});
    const auto own = build(scene);
    assert(compiles([&] { assert(own->body_exclude_pair(5, 6) == NKSIM_OK); }) == 1);
    run(*own, count, 1);
    assert(touching(*own, 5, 6));
}

void equal_hulls_share_a_mesh() {
    Scene scene;
    const auto shared = build(scene);
    assert(shared->compiled_model()->nmesh == 1);
    scene.bodies[3] = body(NKSIM_MOTION_DYNAMIC, pyramid(0.25f), 2.0, 0.001);
    assert(build(scene)->compiled_model()->nmesh == 2);

    // A hull compiles to the same geom whether or not another body has it too. Bodies 1 to 9 are compiled in order, a
    // geom each, so the last pyramid is geom 3 here and geom 2 without the first.
    scene = Scene();
    scene.bodies[2] = body(NKSIM_MOTION_DYNAMIC, box(0.1, 0.1, 0.1), 1.0, 0.1);
    const auto alone = build(scene);
    const auto *a = shared->compiled_model(), *b = alone->compiled_model();
    assert(b->nmesh == 1 && a->geom_type[3] == mjGEOM_MESH && b->geom_type[3] == mjGEOM_MESH);
    assert(a->geom_dataid[2] == a->geom_dataid[3]);
    assert(std::memcmp(a->geom_pos + 9, b->geom_pos + 9, 3 * sizeof(mjtNum)) == 0);
    assert(std::memcmp(a->geom_quat + 12, b->geom_quat + 12, 4 * sizeof(mjtNum)) == 0);
    assert(std::memcmp(a->geom_size + 9, b->geom_size + 9, 3 * sizeof(mjtNum)) == 0);
    assert(std::memcmp(a->geom_aabb + 18, b->geom_aabb + 18, 6 * sizeof(mjtNum)) == 0);
    assert(a->geom_rbound[3] == b->geom_rbound[3]);
    assert(a->nmeshvert == b->nmeshvert && a->nmeshgraph == b->nmeshgraph);
    assert(std::memcmp(a->mesh_vert, b->mesh_vert, 3 * sizeof(float) * a->nmeshvert) == 0);
    assert(std::memcmp(a->mesh_graph, b->mesh_graph, sizeof(int) * a->nmeshgraph) == 0);
}

void an_unchanged_world_copies_its_model() {
    Scene scene;
    scene.world.gravity[2] = -9.7; // a world no other test has built
    std::unique_ptr<MujocoBackend> first, second;
    // The empty world and the scene are compiled once.
    assert(compiles([&] { first = build(scene); }) == 2);
    assert(compiles([&] { second = build(scene); }) == 0);
    assert(first->compiled_model() != second->compiled_model());
    assert(same_model(first->compiled_model(), second->compiled_model()));
    const auto bits = run(*first, scene.bodies.size(), 100);
    // The first world has edited its own model by now, and is gone before the second runs.
    first.reset();
    assert(run(*second, scene.bodies.size(), 100) == bits);
    assert(run(*build(scene), scene.bodies.size(), 100) == bits);
}

void any_change_compiles_again() {
    const std::vector<std::pair<const char *, std::function<void(Scene &)>>> changes{
        {"mass", [](Scene &s) { s.bodies[1].mass = 1.5; }},
        {"position", [](Scene &s) { s.bodies[1].position[0] += 1e-12; }},
        {"rotation", [](Scene &s) { s.bodies[1].rotation = {0.0, 0.0, 0.6, 0.8}; }},
        {"motion type", [](Scene &s) { s.bodies[1].motion_type = NKSIM_MOTION_KINEMATIC; }},
        {"collision layer", [](Scene &s) { s.bodies[1].collision_layer = 2; }},
        {"collision mask", [](Scene &s) { s.bodies[1].collision_mask = 3; }},
        {"inertia", [](Scene &s) {
            s.bodies[1].has_inertial_properties = true;
            s.bodies[1].inertia_tensor = {2, 0, 0, 0, 1.5, 0, 0, 0, 1};
        }},
        {"centre of mass", [](Scene &s) {
            s.bodies[1].has_inertial_properties = true;
            s.bodies[1].inertia_tensor = {1, 0, 0, 0, 1, 0, 0, 0, 1};
            s.bodies[1].center_of_mass[2] = 0.01;
        }},
        {"size", [](Scene &s) { s.bodies[1].shape_parts[0].parameters[0] = 0.11; }},
        {"part position", [](Scene &s) { s.bodies[1].shape_parts[0].position[1] = 0.01; }},
        {"part rotation", [](Scene &s) { s.bodies[1].shape_parts[0].rotation = {0.0, 0.0, 0.6, 0.8}; }},
        {"margin", [](Scene &s) { s.bodies[1].shape_parts[0].margin = 0.001; }},
        {"gap", [](Scene &s) { s.bodies[1].shape_parts[0].gap = 0.001; }},
        {"friction", [](Scene &s) { s.bodies[1].shape_parts[0].friction[0] = 0.3; }},
        {"friction dimensions", [](Scene &s) { s.bodies[1].shape_parts[0].friction_dimensions = 4; }},
        {"contact time constant", [](Scene &s) { s.bodies[1].shape_parts[0].contact_time_constant = 0.03; }},
        {"contact damping ratio", [](Scene &s) { s.bodies[1].shape_parts[0].contact_damping_ratio = 0.9; }},
        {"contact filter", [](Scene &s) { s.bodies[1].shape_parts[0].contact_filter = NKSIM_CONTACT_PAIRS_ONLY; }},
        {"hull vertex", [](Scene &s) { s.bodies[2].shape_parts[0].vertices[14] = 0.21f; }},
        {"another part", [](Scene &s) { s.bodies[1].shape_parts.push_back(box(0.01, 0.01, 0.01)); }},
        {"another body", [](Scene &s) { s.bodies.push_back(s.bodies[1]); s.bodies.back().position[2] = 3.0; }},
        {"joint limit", [](Scene &s) { s.joints[0].upper_limit = 1.9; }},
        {"joint type", [](Scene &s) { s.joints[1].type = NKSIM_JOINT_PRISMATIC; }},
        {"joint axis", [](Scene &s) { s.joints[0].axis_a = {1.0, 0.0, 0.0}; }},
        {"joint armature", [](Scene &s) { s.joints[0].armature = 0.02; }},
        {"joint damping", [](Scene &s) { s.joints[0].damping = 0.2; }},
        {"joint friction", [](Scene &s) { s.joints[0].friction_loss = 0.2; }},
        {"limit time constant", [](Scene &s) { s.joints[0].limit_time_constant = 0.03; }},
        {"limit damping ratio", [](Scene &s) { s.joints[0].limit_damping_ratio = 0.8; }},
        {"limit impedance", [](Scene &s) { s.joints[0].limit_impedance = {0.8, 0.9, 0.001, 0.5, 2.0}; }},
        {"actuator bias", [](Scene &s) { s.joints[0].bias_force = 2.0; }},
        {"coupling ratio", [](Scene &s) { s.couplings[0].ratio = 0.6; }},
        {"coupling stiffness", [](Scene &s) { s.couplings[0].stiffness = 0.0; }},
        {"no coupling", [](Scene &s) { s.couplings.clear(); }},
        {"closure", [](Scene &s) { s.closures.push_back({NKSIM_JOINT_SPHERICAL, 2, 3, {}, {}}); }},
        {"contact pair", [](Scene &s) { s.pairs.push_back({2, 0, 3, 0, {}}); }},
        {"gravity", [](Scene &s) { s.world.gravity[0] = 0.1; }},
        {"integrator", [](Scene &s) { s.world.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST; }},
        {"friction cone", [](Scene &s) { s.world.friction_cone = NKSIM_FRICTION_CONE_ELLIPTIC; }},
        {"solver iterations", [](Scene &s) { s.world.solver_iterations = 17; }},
        {"solver tolerance", [](Scene &s) { s.world.solver_tolerance = 1e-9; }},
        {"no-slip iterations", [](Scene &s) { s.world.noslip_iterations = 3; }},
        {"arena", [](Scene &s) { s.world.arena_memory_bytes = 64 << 20; }},
        {"fidelity", [](Scene &s) { s.world.fidelity = NKSIM_FIDELITY_IDEAL; }},
    };
    for (const auto &[name, change] : changes) {
        Scene scene;
        const auto original = build(scene);
        assert(compiles([&] { build(scene); }) == 0);
        change(scene);
        std::unique_ptr<MujocoBackend> changed;
        const auto count = compiles([&] { changed = build(scene); });
        const bool different = !same_model(original->compiled_model(), changed->compiled_model());
        if (count == 0 || !different) {
            std::fprintf(stderr, "a change of %s compiled %d models, different: %d\n", name, int(count), different);
            std::abort();
        }
    }
    // The first of them was compiled more than a cache ago.
    Scene scene;
    changes.front().second(scene);
    assert(compiles([&] { build(scene); }) == 1);
}

void worlds_on_several_threads_share_the_cache() {
    Scene scene;
    scene.world.gravity[2] = -9.6;
    const auto expected = run(*build(scene, true), scene.bodies.size(), 50);
    const auto contacting = run(*build(scene), scene.bodies.size(), 50);
    assert(expected != contacting);
    std::vector<std::uint8_t> agreed(8, 0);
    std::vector<std::thread> threads;
    for (std::size_t index = 0; index < agreed.size(); ++index)
        threads.emplace_back([&, index] {
            bool all = true;
            for (int round = 0; round < 4; ++round) {
                const bool excluded = (index + round) % 2 == 0;
                const auto backend = build(scene);
                if (excluded) all = all && backend->body_exclude_pair(5, 6) == NKSIM_OK;
                all = all && run(*backend, scene.bodies.size(), 50) == (excluded ? expected : contacting);
            }
            agreed[index] = all;
        });
    for (auto &thread : threads) thread.join();
    for (const auto agree : agreed) assert(agree);
}

// A world mostly ends with its session, so taking the session's bodies out compiles nothing until the world is used
// again; then they are gone from the model, and the world's own bodies are as they were.
void an_ended_session_leaves_its_removals_to_the_next_use() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&world_desc, &world) == NKSIM_OK);
    nksim_session_desc session_desc{};
    session_desc.struct_size = sizeof(session_desc);
    session_desc.scene = scene;
    session_desc.world = world;
    nksim_session session = 0;
    assert(nksim_session_create(&session_desc, &session) == NKSIM_OK);

    nksim_object_desc floor{};
    floor.struct_size = sizeof(floor);
    floor.motion_type = NKSIM_MOTION_STATIC;
    floor.shape.type = NKSIM_SHAPE_BOX;
    floor.shape.parameters[0] = floor.shape.parameters[1] = 1.0;
    floor.shape.parameters[2] = 0.1;
    floor.pose.struct_size = sizeof(floor.pose);
    floor.pose.position[2] = -0.1;
    floor.pose.rotation[3] = 1.0;
    nksim_object object = 0;
    assert(nksim_session_create_object(session, &floor, &object) == NKSIM_OK);

    nkscene_transaction transaction = 0;
    assert(nkscene_transaction_begin(scene, &transaction) == NKS_OK);
    nksim_body_desc body_desc{};
    body_desc.struct_size = sizeof(body_desc);
    assert(nkscene_tx_create_node(transaction, &body_desc.node) == NKS_OK);
    nkscene_transform transform{};
    for (int axis = 0; axis < 4; ++axis) transform.matrix[axis * 5] = 1.0f;
    transform.matrix[14] = 0.15f;
    assert(nkscene_tx_set_transform(transaction, body_desc.node, &transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(transaction, &changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    nksim_shape_desc shape{};
    shape.struct_size = sizeof(shape);
    shape.type = NKSIM_SHAPE_BOX;
    for (double &extent : shape.parameters) extent = 0.15;
    assert(nksim_shape_create(world, &shape, &body_desc.shape) == NKSIM_OK);
    body_desc.motion_type = NKSIM_MOTION_DYNAMIC;
    body_desc.mass = 1.0;
    body_desc.collision_layer = body_desc.collision_mask = 1;
    nksim_body box = 0;
    assert(nksim_body_create(world, &body_desc, &box) == NKSIM_OK);

    const auto height = [&] {
        nksim_body_state state{};
        state.struct_size = sizeof(state);
        assert(nksim_body_get_state(world, box, &state) == NKSIM_OK);
        return state.position[2];
    };
    const auto step = [&](int ticks) {
        for (int tick = 0; tick < ticks; ++tick) {
            nksim_step_result result{};
            result.struct_size = sizeof(result);
            assert(nksim_world_step(world, &result) == NKSIM_OK);
            if (result.scene_changes) nkscene_change_set_destroy(result.scene_changes);
        }
    };
    step(50);
    assert(std::abs(height() - 0.15) < 0.01);
    assert(compiles([&] { nksim_session_destroy(session); }) == 0);
    assert(std::abs(height() - 0.15) < 0.01);
    assert(compiles([&] { step(1); }) == 1);
    step(49);
    // Half a second of free fall through where the session's floor was.
    assert(height() < -0.8);
    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
}

/** The arm's motion once leaned over, which its brake and the spring between its joints both act on. */
std::vector<std::uint64_t> run_leaning(MujocoBackend &backend, std::size_t bodies) {
    assert(backend.joint_set_state(1, 0.4, 0.0) == NKSIM_OK);
    return run(backend, bodies, 50);
}

// A batch compiles once whatever it holds, and the arm it makes moves as one put together step by step.
void brakes_and_coupling_laws_wait_for_their_batch() {
    const Scene scene;
    const auto count = scene.bodies.size();
    const std::vector<nksim::BackendComplianceSpring> law{{0.02, {{1, 0.001}}}};
    const nksim::BrakeParameters brake{0.5, 0.05, 0.03};
    const auto stepwise = build(scene);
    assert(stepwise->joint_configure_brake(1, brake) == NKSIM_OK);
    assert(stepwise->set_coupling_law(1, 2, law) == NKSIM_OK);

    auto batched = build(scene);
    assert(batched->begin_topology_update() == NKSIM_OK);
    const auto *before = batched->compiled_model();
    assert(batched->joint_configure_brake(1, brake) == NKSIM_OK);
    assert(batched->joint_configure_brake(1, brake) == NKSIM_ERROR_INVALID_STATE);
    assert(batched->set_coupling_law(1, 2, law) == NKSIM_OK);
    assert(batched->compiled_model() == before);
    assert(batched->end_topology_update() == NKSIM_OK);
    assert(same_model(batched->compiled_model(), stepwise->compiled_model()));
    const auto expected = run_leaning(*stepwise, count);
    assert(run_leaning(*batched, count) == expected);
    // Each of the two shows in the motion.
    const auto unbraked = build(scene), unruled = build(scene);
    assert(unbraked->set_coupling_law(1, 2, law) == NKSIM_OK);
    assert(unruled->joint_configure_brake(1, brake) == NKSIM_OK);
    assert(run_leaning(*unbraked, count) != expected && run_leaning(*unruled, count) != expected);
}

// A batch that cannot compile takes back the brake and the coupling law it brought.
void a_failed_batch_restores_brakes_and_coupling_laws() {
    const Scene scene;
    const auto count = scene.bodies.size();
    const auto backend = build(scene);
    assert(backend->begin_topology_update() == NKSIM_OK);
    assert(backend->joint_configure_brake(1, {0.5, 0.05, 0.03}) == NKSIM_OK);
    assert(backend->set_coupling_law(1, 2, {{0.02, {{1, 0.001}}}}) == NKSIM_OK);
    // No body has an inertia of which one axis is more than the other two together.
    auto impossible = body(NKSIM_MOTION_DYNAMIC, box(0.1, 0.1, 0.1), 5.0, 1.0);
    impossible.has_inertial_properties = true;
    impossible.inertia_tensor = {1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 10.0};
    std::uint64_t id = 0;
    assert(backend->body_create(impossible, &id) == NKSIM_OK);
    assert(backend->end_topology_update() == NKSIM_ERROR_BACKEND);
    assert(run_leaning(*backend, count) == run_leaning(*build(scene), count));
}

} // namespace

int main() {
    excludes_change_without_a_compile();
    a_resting_box_stays_held_after_an_exclude();
    excludes_are_sorted_by_body_pair();
    excludes_drop_environment_pairs();
    equal_hulls_share_a_mesh();
    an_unchanged_world_copies_its_model();
    any_change_compiles_again();
    brakes_and_coupling_laws_wait_for_their_batch();
    a_failed_batch_restores_brakes_and_coupling_laws();
    worlds_on_several_threads_share_the_cache();
    an_ended_session_leaves_its_removals_to_the_next_use();
    return 0;
}
