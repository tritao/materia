#include "nativekit_sim.h"
#include "nativekit_sim_host.h"

#include <assert.h>

int main(void) {
    nkscene_scene scene = {0};
    assert(nkscene_scene_create(&scene) == NKS_OK);

    nksim_world_desc desc = {0};
    desc.struct_size = sizeof(desc);
    desc.scene = scene;
    desc.fixed_timestep = 1.0 / 1000.0;
    desc.physics_substeps = 1;
    desc.gravity[2] = -9.81;
    nksim_world world = 0;
    assert(nksim_world_create(&desc, &world) == NKSIM_OK);

    nksim_clock clock = {0};
    clock.struct_size = sizeof(clock);
    assert(nksim_world_get_clock(world, &clock) == NKSIM_OK);
    assert(clock.step_index == 0);
    uint32_t contact_count = 99;
    assert(nksim_world_get_contacts(world, 0, 0, &contact_count) == NKSIM_OK);
    assert(contact_count == 0);
    nksim_snapshot snapshot = 0;
    assert(nksim_world_snapshot(world, &snapshot) == NKSIM_OK);
    uint32_t features = 99;
    assert(nksim_snapshot_get_features(snapshot, &features) == NKSIM_OK);
    assert((features & NKSIM_WORLD_FEATURE_CONTACT_WRENCHES) == 0);
    nksim_contact_wrench wrench = {0};
    wrench.struct_size = sizeof(wrench);
    assert(sizeof(wrench) == 56);
    assert(nksim_snapshot_get_contact_wrench(snapshot, 0, &wrench) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_snapshot_get_contact_wrench(snapshot, 0, 0) == NKSIM_ERROR_INVALID_ARGUMENT);
    nksim_snapshot_destroy(snapshot);
    assert(nksim_snapshot_get_contact_wrench(snapshot, 0, &wrench) == NKSIM_ERROR_INVALID_HANDLE);

    nksim_step_result step = {0};
    step.struct_size = sizeof(step);
    assert(nksim_world_step(world, &step) == NKSIM_OK);
    assert(step.scene_changes != 0);
    nkscene_change_set_destroy(step.scene_changes);

    nksim_host_desc host_desc = {0};
    host_desc.struct_size = sizeof(host_desc);
    host_desc.world = world;
    host_desc.mode = NKSIM_HOST_MODE_EXTERNAL;
    nksim_host host = 0;
    assert(nksim_host_create(&host_desc, &host) == NKSIM_OK);
    assert(nksim_host_start(host) == NKSIM_OK);
    assert(nksim_world_get_clock(world, &clock) == NKSIM_ERROR_WRONG_THREAD);
    assert(nksim_world_get_contacts(world, 0, 0, &contact_count) == NKSIM_ERROR_WRONG_THREAD);
    assert(nksim_host_get_clock(host, &clock) == NKSIM_OK);
    assert(clock.step_index == 1);
    step = (nksim_step_result){0};
    step.struct_size = sizeof(step);
    assert(nksim_host_step(host, &step) == NKSIM_OK);
    nkscene_change_set_destroy(step.scene_changes);
    assert(nksim_host_stop(host) == NKSIM_OK);
    nksim_host_destroy(host);

    nksim_world_destroy(world);
    nkscene_scene_destroy(scene);
    return 0;
}
