// A process may end with a live SimKit session and RobotKit simulation attached to it. Static
// destruction of SimKit's session table stops the session thread while RobotKit's simulation and
// runtime tables stay alive, avoiding cross-TU static destruction order UB.

#include "robotkit_simkit.h"

#include <cassert>
#include <memory>

int main() {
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

    rk_simulation simulation = RK_INVALID_SIMULATION;
    assert(rk_simulation_create_in_session(session, &simulation) == RK_OK);
    assert(simulation != RK_INVALID_SIMULATION);

    auto blueprint = std::make_unique<rk_robot_runtime_blueprint>();
    blueprint->struct_size = sizeof(*blueprint);
    blueprint->revision = 1;
    blueprint->joint_count = 1;
    blueprint->link_count = 2;
    blueprint->collision_approximation = RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
    for (uint32_t link = 0; link < blueprint->link_count; ++link) {
        blueprint->links[link].mass = 1.0;
        blueprint->links[link].inertia_tensor[0] = 1.0;
        blueprint->links[link].inertia_tensor[4] = 1.0;
        blueprint->links[link].inertia_tensor[8] = 1.0;
    }
    blueprint->joints[0].joint = 0;
    blueprint->joints[0].type = RK_RUNTIME_JOINT_REVOLUTE;
    blueprint->joints[0].parent_link = 0;
    blueprint->joints[0].child_link = 1;
    blueprint->joints[0].lower_limit = -1.0;
    blueprint->joints[0].upper_limit = 1.0;
    blueprint->joints[0].max_effort =
        (blueprint->joints[0].limit_flags |= RK_LIMIT_EFFORT, 10.0);
    blueprint->joints[0].parent_frame_rotation[3] = 1.0;
    blueprint->joints[0].child_frame_rotation[3] = 1.0;
    blueprint->joints[0].axis[2] = 1.0;

    rk_robot_runtime runtime = RK_INVALID_ROBOT_RUNTIME;
    assert(rk_simulation_add_robot(simulation, blueprint.get(), nullptr, &runtime) == RK_OK);
    assert(runtime != RK_INVALID_ROBOT_RUNTIME);
    assert(nksim_session_step(session, 10000000, nullptr) == NKSIM_OK);
    assert(nksim_session_start(session) == NKSIM_OK);

    // Intentionally leave the running session, simulation, runtime, world, and scene alive at exit.
    return 0;
}
