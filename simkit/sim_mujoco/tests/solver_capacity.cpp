#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include <cassert>
#include <cmath>
#include <vector>

nkscene_node_id node(nkscene_scene scene, float z) {
    nkscene_transaction tx = 0; assert(nkscene_transaction_begin(scene,&tx) == NKS_OK);
    nkscene_node_id id{}; assert(nkscene_tx_create_node(tx,&id) == NKS_OK);
    nkscene_transform pose{}; pose.matrix[0] = pose.matrix[5] = pose.matrix[10] = pose.matrix[15] = 1;
    pose.matrix[14] = z; assert(nkscene_tx_set_transform(tx,id,&pose) == NKS_OK);
    nkscene_change_set changes = 0; assert(nkscene_transaction_commit_with_changes(tx,&changes) == NKS_OK);
    nkscene_change_set_destroy(changes); return id;
}

int main() {
    nkscene_scene scene = 0; assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 1;
    desc.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST; desc.friction_cone = NKSIM_FRICTION_CONE_ELLIPTIC;
    nksim_world world = 0; assert(nksim_mujoco_world_create(&desc,&world) == NKSIM_OK);
    assert(nksim_world_configure_noslip(world,30,1e-12) == NKSIM_OK);
    assert(nksim_world_enable_contact_windows(world,1) == NKSIM_OK);
    nksim_shape sphere = 0, compound = 0, plate = 0;
    assert(nksim_shape_create_sphere(world,0.001,&sphere) == NKSIM_OK);
    nksim_surface surface{}; surface.struct_size = sizeof(surface); surface.friction_dimensions = 3;
    surface.friction[0] = 1; surface.contact_time_constant = 0.005; surface.contact_damping_ratio = 1;
    assert(nksim_shape_set_surface(world,sphere,&surface) == NKSIM_OK);
    std::vector<nksim_shape> children(576,sphere);
    std::vector<nksim_shape_pose> poses(576);
    for (int i = 0; i < 576; ++i) {
        poses[i].position[0] = ((i%24)-11.5)*0.003;
        poses[i].position[1] = ((i/24)-11.5)*0.003; poses[i].rotation[3] = 1;
    }
    assert(nksim_shape_create_compound(world,children.data(),poses.data(),576,&compound) == NKSIM_OK);
    const double half[3] = {0.04,0.04,0.001};
    assert(nksim_shape_create_box(world,half,&plate) == NKSIM_OK);
    nksim_body_desc body{}; body.struct_size = sizeof(body); body.node = node(scene,0); body.shape = compound;
    body.motion_type = NKSIM_MOTION_STATIC; body.collision_layer = body.collision_mask = 1;
    nksim_body ground = 0, moving = 0; assert(nksim_body_create(world,&body,&ground) == NKSIM_OK);
    body.node = node(scene,0.003f); body.shape = plate; body.motion_type = NKSIM_MOTION_DYNAMIC;
    body.mass = 1; body.has_inertial_properties = 1;
    body.inertia_tensor[0] = body.inertia_tensor[4] = (0.04*0.04+0.001*0.001)/3;
    body.inertia_tensor[8] = 2*0.04*0.04/3;
    assert(nksim_body_create(world,&body,&moving) == NKSIM_OK);
    nksim_body_state state{}; state.struct_size = sizeof(state);
    assert(nksim_body_get_state(world,moving,&state) == NKSIM_OK);
    state.linear_velocity[2] = -0.25; assert(nksim_body_set_state(world,moving,&state) == NKSIM_OK);
    nksim_snapshot retained = 0; assert(nksim_world_snapshot(world,&retained) == NKSIM_OK);
    bool refused = false; int completed = 0;
    for (int i = 0; i < 20; ++i) {
        nksim_step_result step{}; step.struct_size = sizeof(step);
        auto status = nksim_world_step(world,&step);
        if (status != NKSIM_OK) {assert(status == NKSIM_ERROR_BACKEND); refused = true; break;}
        ++completed; nkscene_change_set_destroy(step.scene_changes);
    }
    assert(refused);
    nksim_clock clock{}; clock.struct_size = sizeof(clock);
    assert(nksim_world_get_clock(world,&clock) == NKSIM_OK);
    assert(std::abs(clock.time-completed*0.001) < 1e-12);
    nksim_snapshot invalid = 0; assert(nksim_world_snapshot(world,&invalid) == NKSIM_ERROR_BACKEND && !invalid);
    assert(nksim_snapshot_get_clock(retained,&clock) == NKSIM_OK && clock.time == 0);
    nksim_step_result step{}; step.struct_size = sizeof(step);
    assert(nksim_world_step(world,&step) == NKSIM_ERROR_BACKEND);
    assert(nksim_world_reset(world) == NKSIM_ERROR_BACKEND);
    nksim_snapshot_destroy(retained); nksim_world_destroy(world); nkscene_scene_destroy(scene);
}
