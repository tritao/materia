#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <limits>
#include <initializer_list>
#include <thread>

namespace {
nkscene_node_id node(nkscene_scene scene, double x) {
    nkscene_transaction tx = 0;
    assert(nkscene_transaction_begin(scene,&tx) == NKS_OK);
    nkscene_node_id result{};
    assert(nkscene_tx_create_node(tx,&result) == NKS_OK);
    nkscene_transform transform{};
    transform.matrix[0] = transform.matrix[5] = transform.matrix[10] = transform.matrix[15] = 1;
    transform.matrix[12] = static_cast<float>(x);
    assert(nkscene_tx_set_transform(tx,result,&transform) == NKS_OK);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(tx,&changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    return result;
}

double replay(nksim_world world, nksim_body part) {
    double start = 0;
    nksim_body_state state{}; state.struct_size = sizeof(state);
    for (int tick = 0; tick < 3000; ++tick) {
        nksim_step_result step{}; step.struct_size = sizeof(step);
        assert(nksim_world_step(world,&step) == NKSIM_OK);
        nkscene_change_set_destroy(step.scene_changes);
        if (tick == 999) {
            assert(nksim_body_get_state(world,part,&state) == NKSIM_OK);
            start = state.position[2];
        }
    }
    assert(nksim_body_get_state(world,part,&state) == NKSIM_OK);
    assert(std::abs(state.position[2]) < 0.02);
    return state.position[2]-start;
}

double fixture(double ratio, unsigned noslip = 0, double tolerance = 1e-6, bool enable_then_disable = false) {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 1; desc.gravity[2] = -9.81;
    desc.integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST;
    desc.friction_cone = NKSIM_FRICTION_CONE_ELLIPTIC; desc.solver_iterations = 100;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc,&world) == NKSIM_OK);
    assert(nksim_world_configure_friction_impedance(world,ratio) == NKSIM_OK);
    if (enable_then_disable) assert(nksim_world_configure_noslip(world,30,1e-12) == NKSIM_OK);
    assert(nksim_world_configure_noslip(world,noslip,tolerance) == NKSIM_OK);
    assert(nksim_world_configure_noslip(world,0xffffffffu,tolerance) == NKSIM_ERROR_INVALID_ARGUMENT);
    for (double invalid : {0.0,-1.0,std::numeric_limits<double>::infinity(),std::numeric_limits<double>::quiet_NaN()})
        assert(nksim_world_configure_noslip(world,3,invalid) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_world_configure_friction_impedance(world,0) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_world_configure_friction_impedance(world,-1) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_world_configure_friction_impedance(world,std::numeric_limits<double>::infinity()) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_world_configure_friction_impedance(world,std::numeric_limits<double>::quiet_NaN()) == NKSIM_ERROR_INVALID_ARGUMENT);
    std::thread foreign([&] {
        assert(nksim_world_configure_friction_impedance(world,ratio) == NKSIM_ERROR_WRONG_THREAD);
        assert(nksim_world_configure_noslip(world,noslip,tolerance) == NKSIM_ERROR_WRONG_THREAD);
    });
    foreign.join();
    nksim_body part = 0;
    for (int i = 0; i < 3; ++i) {
        const double half[3] = {i == 2 ? 0.025 : 0.005,i == 2 ? 0.035 : 0.02,i == 2 ? 0.0015 : 0.02};
        nksim_shape shape = 0;
        assert(nksim_shape_create_box(world,half,&shape) == NKSIM_OK);
        nksim_surface surface{}; surface.struct_size = sizeof(surface);
        surface.friction_dimensions = 3; surface.friction[0] = 1.5;
        surface.contact_time_constant = 0.005; surface.contact_damping_ratio = 1;
        assert(nksim_shape_set_surface(world,shape,&surface) == NKSIM_OK);
        nksim_body_desc body{}; body.struct_size = sizeof(body);
        body.node = node(scene,i == 0 ? -0.029975 : i == 1 ? 0.029975 : 0);
        body.shape = shape; body.collision_layer = body.collision_mask = 1;
        body.motion_type = i == 2 ? NKSIM_MOTION_DYNAMIC : NKSIM_MOTION_STATIC;
        if (i == 2) {
            body.mass = 0.1533; body.has_inertial_properties = 1;
            body.inertia_tensor[0] = body.mass*(half[1]*half[1]+half[2]*half[2])/3;
            body.inertia_tensor[4] = body.mass*(half[0]*half[0]+half[2]*half[2])/3;
            body.inertia_tensor[8] = body.mass*(half[0]*half[0]+half[1]*half[1])/3;
        }
        nksim_body created = 0;
        assert(nksim_body_create(world,&body,&created) == NKSIM_OK);
        if (i == 2) part = created;
    }
    // Body creation recompiles the backend after the profile was installed.
    const double drift = replay(world,part);
    assert(nksim_world_configure_friction_impedance(world,ratio) == NKSIM_ERROR_INVALID_STATE);
    assert(nksim_world_configure_noslip(world,noslip,tolerance) == NKSIM_ERROR_INVALID_STATE);
    assert(nksim_world_reset(world) == NKSIM_OK);
    const double repeated = replay(world,part);
    assert(std::abs(repeated-drift) < 1e-8);
    std::printf("Public friction profile %.0f NoSlip %u tolerance %g: drift %.9g m, reset drift %.9g m\n",ratio,noslip,tolerance,drift,repeated);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
    return drift;
}
}

int main() {
    assert(nksim_world_configure_friction_impedance(0,10) == NKSIM_ERROR_INVALID_HANDLE);
    assert(nksim_world_configure_noslip(0,3,1e-6) == NKSIM_ERROR_INVALID_HANDLE);
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.001; desc.physics_substeps = 1;
    desc.friction_cone = NKSIM_FRICTION_CONE_PYRAMIDAL;
    nksim_world world = 0;
    assert(nksim_mujoco_world_create(&desc,&world) == NKSIM_OK);
    assert(nksim_world_configure_friction_impedance(world,10) == NKSIM_ERROR_UNSUPPORTED);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
    const auto one = fixture(1), ten = fixture(10), hundred = fixture(100);
    assert(std::abs(one) > 0.0002);
    assert(std::abs(ten) < std::abs(one)/5);
    assert(std::abs(hundred) < std::abs(one)/50);
    const auto corrected = fixture(100,3), tighter = fixture(100,30,1e-12);
    // Separate the iteration cap from early termination before choosing an
    // expensive multi-contact profile: a tight tolerance need not require
    // thirty full sweeps on an already-converged grasp.
    const auto strict_one = fixture(100,1,1e-12);
    const auto strict_three = fixture(100,3,1e-12);
    const auto strict_five = fixture(100,5,1e-12);
    const auto strict_eight = fixture(100,8,1e-12);
    assert(std::abs(strict_one) < std::abs(hundred));
    assert(std::abs(strict_three) < std::abs(hundred));
    assert(std::abs(strict_five) < std::abs(hundred));
    assert(std::abs(strict_eight) < std::abs(hundred));
    assert(std::abs(corrected) < std::abs(hundred)/5);
    assert(std::abs(tighter) < std::abs(corrected)/100);
    // Explicitly disabling NoSlip restores the original soft-friction response.
    const auto disabled = fixture(100,0,1e-12,true);
    assert(std::abs(disabled-hundred) < 1e-12);
    assert(nkscene_scene_create(&scene) == NKS_OK);
    desc.scene = scene;
    assert(nksim_world_create(&desc,&world) == NKSIM_OK);
    assert(nksim_world_configure_noslip(world,3,1e-6) == NKSIM_ERROR_UNSUPPORTED);
    nksim_world_destroy(world); nkscene_scene_destroy(scene);
}
