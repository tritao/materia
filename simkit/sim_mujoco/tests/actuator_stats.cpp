#include "nativekit_sim_mujoco.h"
#include <cassert>
#include <thread>

int main() {
    nkscene_scene scene=0;
    assert(nkscene_scene_create(&scene)==NKS_OK);
    nksim_world_desc desc{};desc.struct_size=sizeof(desc);desc.scene=scene;desc.fixed_timestep=.001;desc.physics_substeps=1;
    nksim_world world=0,other=0;
    assert(nksim_mujoco_world_create(&desc,&world)==NKSIM_OK);
    assert(nksim_world_create(&desc,&other)==NKSIM_OK);
    nksim_mujoco_actuator_stats stats{};
    assert(nksim_mujoco_world_get_actuator_stats(world,nullptr)==NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_mujoco_world_get_actuator_stats(world,&stats)==NKSIM_ERROR_INVALID_ARGUMENT);
    stats.struct_size=sizeof(stats);
    assert(nksim_mujoco_world_get_actuator_stats(0,&stats)==NKSIM_ERROR_INVALID_HANDLE);
    assert(nksim_mujoco_world_get_actuator_stats(other,&stats)==NKSIM_ERROR_UNSUPPORTED);
    std::thread foreign([&] {
        nksim_mujoco_actuator_stats local{};local.struct_size=sizeof(local);
        assert(nksim_mujoco_world_get_actuator_stats(world,&local)==NKSIM_ERROR_WRONG_THREAD);
    });
    foreign.join();
    nksim_clock before{},after{};before.struct_size=sizeof(before);after.struct_size=sizeof(after);
    assert(nksim_world_get_clock(world,&before)==NKSIM_OK);
    assert(nksim_mujoco_world_get_actuator_stats(world,&stats)==NKSIM_OK);
    assert(stats.actuator_count==0 && stats.bounded_servo_rows==0);
#ifdef NKSIM_MUJOCO_BOUNDED_SERVOS
    assert(stats.bounded_servo_compiled==1);
#else
    assert(stats.bounded_servo_compiled==0);
#endif
    assert(nksim_world_get_clock(world,&after)==NKSIM_OK);
    assert(before.step_index==after.step_index && before.time==after.time);
    nksim_world_destroy(other);nksim_world_destroy(world);nkscene_scene_destroy(scene);
}
