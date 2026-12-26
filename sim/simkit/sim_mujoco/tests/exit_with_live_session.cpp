// A process may end with a session nobody destroyed, as after an uncaught exception. Static destruction then tears the
// session down, whatever was made before it, and the process still exits cleanly.

#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include "nativekit_sim_session.h"

#include <cassert>

namespace {

using CreateWorld = nksim_result(NKSIM_CALL *)(const nksim_world_desc *, nksim_world *);

void leave_a_session(CreateWorld create_world) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(create_world(&world_desc, &world) == NKSIM_OK);
    nksim_session_desc session_desc{};
    session_desc.struct_size = sizeof(session_desc);
    session_desc.scene = scene;
    session_desc.world = world;
    nksim_session session = 0;
    assert(nksim_session_create(&session_desc, &session) == NKSIM_OK);
    nksim_object_desc desc{};
    desc.struct_size = sizeof(desc);
    desc.motion_type = NKSIM_MOTION_DYNAMIC;
    desc.mass = 1.0;
    desc.shape.type = NKSIM_SHAPE_BOX;
    for (double &extent : desc.shape.parameters) extent = 0.1;
    desc.pose.struct_size = sizeof(desc.pose);
    desc.pose.rotation[3] = 1.0;
    for (int count = 0; count < 2; ++count) {
        desc.pose.position[2] = 1.0 + count;
        nksim_object object = 0;
        assert(nksim_session_create_object(session, &desc, &object) == NKSIM_OK);
    }
    assert(nksim_session_step(session, 0, nullptr) == NKSIM_OK);
}

} // namespace

int main() {
    // The sessions' table is made before anything of MuJoCo's, so it outlives that at exit.
    leave_a_session(nksim_world_create);
    leave_a_session(nksim_mujoco_world_create);
    return 0;
}
