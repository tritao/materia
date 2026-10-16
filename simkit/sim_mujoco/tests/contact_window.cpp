#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_mujoco.h"
#include "nativekit_sim_session.h"
#include <cassert>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <thread>

static_assert(sizeof(nksim_contact_window) == 96);
static_assert(offsetof(nksim_contact_window,impulse_on_b) == 40);
static_assert(offsetof(nksim_contact_window,peak_pair_load) == 88);

struct Fixture {
    nkscene_scene scene = 0;
    nksim_world world = 0;
    nksim_body sphere = 0, plane = 0;
    Fixture(bool record, unsigned integrator = NKSIM_INTEGRATOR_IMPLICIT_FAST, bool deterministic = false, bool torsion = false, bool noslip = false) {
        assert(nkscene_scene_create(&scene) == NKS_OK);
        nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = scene;
        desc.fixed_timestep = 0.01; desc.physics_substeps = 40; desc.integrator = integrator;
        assert((deterministic ? nksim_world_create(&desc,&world) : nksim_mujoco_world_create(&desc,&world)) == NKSIM_OK);
        if (record) assert(nksim_world_enable_contact_windows(world,1) == NKSIM_OK);
        if (noslip) assert(nksim_world_configure_noslip(world,30,1e-12) == NKSIM_OK);
        assert(nksim_world_begin_topology_update(world) == NKSIM_OK);
        nksim_shape shapes[2]{};
        const double normal[3] = {0,0,1};
        assert(nksim_shape_create_plane(world,normal,0,&shapes[0]) == NKSIM_OK);
        assert(nksim_shape_create_sphere(world,0.01,&shapes[1]) == NKSIM_OK);
        for (int i = 0; i < 2; ++i) {
            nksim_surface surface{}; surface.struct_size = sizeof(surface);
            surface.friction_dimensions = torsion ? 4 : 1;
            surface.friction[0] = 0.5; surface.friction[1] = 0.05;
            surface.contact_time_constant = 0.002; surface.contact_damping_ratio = 0.5;
            assert(nksim_shape_set_surface(world,shapes[i],&surface) == NKSIM_OK);
            nkscene_transaction tx = 0;
            assert(nkscene_transaction_begin(scene,&tx) == NKS_OK);
            nkscene_node_id node{}; assert(nkscene_tx_create_node(tx,&node) == NKS_OK);
            nkscene_transform pose{}; pose.matrix[0] = pose.matrix[5] = pose.matrix[10] = pose.matrix[15] = 1;
            pose.matrix[12] = 0.2f; pose.matrix[14] = i == 1 ? 0.012f : 0;
            assert(nkscene_tx_set_transform(tx,node,&pose) == NKS_OK);
            nkscene_change_set changes = 0; assert(nkscene_transaction_commit_with_changes(tx,&changes) == NKS_OK);
            nkscene_change_set_destroy(changes);
            nksim_body_desc body{}; body.struct_size = sizeof(body); body.node = node; body.shape = shapes[i];
            body.motion_type = i == 1 ? NKSIM_MOTION_DYNAMIC : NKSIM_MOTION_STATIC;
            body.collision_layer = body.collision_mask = 1;
            if (i == 1) {
                body.mass = 1; body.has_inertial_properties = 1;
                body.inertia_tensor[0] = body.inertia_tensor[4] = body.inertia_tensor[8] = 0.00004;
            }
            assert(nksim_body_create(world,&body,i == 1 ? &sphere : &plane) == NKSIM_OK);
        }
        assert(nksim_world_end_topology_update(world) == NKSIM_OK);
        auto state = sphere_state(); state.linear_velocity[2] = -1;
        if (torsion) state.angular_velocity[2] = 50;
        assert(nksim_body_set_state(world,sphere,&state) == NKSIM_OK);
    }
    ~Fixture() {nksim_world_destroy(world); nkscene_scene_destroy(scene);}
    nksim_body_state sphere_state() {
        nksim_body_state value{}; value.struct_size = sizeof(value);
        assert(nksim_body_get_state(world,sphere,&value) == NKSIM_OK); return value;
    }
    void step() {
        nksim_step_result result{}; result.struct_size = sizeof(result);
        assert(nksim_world_step(world,&result) == NKSIM_OK); nkscene_change_set_destroy(result.scene_changes);
    }
    nksim_snapshot capture() {
        nksim_snapshot value = 0; assert(nksim_world_snapshot(world,&value) == NKSIM_OK); return value;
    }
    nksim_contact_window window(nksim_snapshot snapshot, bool reverse = false) {
        nksim_contact_window value{}; value.struct_size = sizeof(value);
        assert(nksim_snapshot_get_contact_window(snapshot,reverse ? plane : sphere,reverse ? sphere : plane,&value) == NKSIM_OK);
        return value;
    }
};

void impulse_tracks_actual_step(unsigned integrator, bool torsion = false, bool noslip = false) {
    Fixture measured(true,integrator,false,torsion,noslip), control(false,integrator,false,torsion,noslip);
    auto before = measured.capture(); assert(!measured.window(before).available); nksim_snapshot_destroy(before);
    std::thread foreign([&] {assert(nksim_world_enable_contact_windows(measured.world,1) == NKSIM_ERROR_WRONG_THREAD);}); foreign.join();
    measured.step(); control.step();
    const auto state = measured.sphere_state(), unobserved = control.sphere_state();
    // Opt-in observation cannot change the plant.
    for (int i = 0; i < 3; ++i) {assert(state.position[i] == unobserved.position[i]); assert(state.linear_velocity[i] == unobserved.linear_velocity[i]);}
    auto captured = measured.capture(); const auto load = measured.window(captured), reverse = measured.window(captured,true);
    std::printf("Contact interval integrator=%u impulse=%g delta-v=%g peak=%g final-z=%g final-v=%g\n",
        integrator,load.impulse_on_b[2],state.linear_velocity[2]+1,load.peak_pair_load,state.position[2],state.linear_velocity[2]);
    assert(load.available && load.substep_count == 40 && load.start_time == 0 && load.end_time == 0.01);
    assert(load.body_b == measured.sphere && load.body_a == measured.plane);
    assert(load.impulse_on_b[2] > 1);
    assert(state.linear_velocity[2] > 0 && state.linear_velocity[2] < 1); // Dissipative bounce, no numerical energy gain.
    assert(std::abs(load.impulse_on_b[2]-(state.linear_velocity[2]+1)) < 1e-8);
    assert(load.peak_pair_load > load.impulse_on_b[2]/0.01);
    assert(std::abs(load.angular_impulse_world_on_b[1]+state.position[0]*load.impulse_on_b[2]) < 1e-8);
    if (torsion) {
        assert(std::abs(load.angular_impulse_world_on_b[2]) > 1e-5);
        assert(std::abs(load.angular_impulse_world_on_b[2]-0.00004*(state.angular_velocity[2]-50)) < 1e-8);
    }
    nksim_session_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = measured.scene; desc.world = measured.world;
    nksim_session session = 0; assert(nksim_session_create(&desc,&session) == NKSIM_OK);
    nksim_frame frame = 0; assert(nksim_session_capture(session,&frame) == NKSIM_OK);
    nksim_clock frame_clock{}; frame_clock.struct_size = sizeof(frame_clock);
    assert(nksim_frame_get_clock(frame,&frame_clock) == NKSIM_OK && frame_clock.time == load.end_time);
    nksim_contact_window from_frame{}; from_frame.struct_size = sizeof(from_frame);
    assert(nksim_frame_get_contact_window(frame,measured.sphere,measured.plane,&from_frame) == NKSIM_OK);
    assert(from_frame.impulse_on_b[2] == load.impulse_on_b[2]);
    for (int i = 0; i < 3; ++i) {
        assert(reverse.impulse_on_b[i] == -load.impulse_on_b[i]);
        assert(reverse.angular_impulse_world_on_b[i] == -load.angular_impulse_world_on_b[i]);
    }
    // The collision and its load are gone at capture, but its impulse is retained.
    double instantaneous = 0; uint64_t count = 0;
    assert(nksim_snapshot_get_contact_count(captured,&count) == NKSIM_OK);
    for (uint64_t i = 0; i < count; ++i) {
        nksim_contact_wrench wrench{}; wrench.struct_size = sizeof(wrench);
        assert(nksim_snapshot_get_contact_wrench(captured,i,&wrench) == NKSIM_OK);
        instantaneous += std::abs(wrench.force_on_b[2]);
    }
    assert(instantaneous < 1e-8);
    assert(nksim_world_enable_contact_windows(measured.world,0) == NKSIM_ERROR_INVALID_STATE);
    measured.step(); auto next = measured.capture(); auto empty = measured.window(next);
    assert(empty.available && empty.impulse_on_b[2] == 0 && empty.peak_pair_load == 0);
    assert(measured.window(captured).impulse_on_b[2] == load.impulse_on_b[2]);
    assert(nksim_frame_get_contact_window(frame,measured.sphere,measured.plane,&from_frame) == NKSIM_OK);
    assert(from_frame.impulse_on_b[2] == load.impulse_on_b[2]);
    auto edited = measured.sphere_state(); edited.position[2] += 1;
    assert(nksim_body_set_state(measured.world,measured.sphere,&edited) == NKSIM_OK);
    auto discontinuous = measured.capture(); assert(!measured.window(discontinuous).available);
    assert(measured.window(captured).available);
    assert(nksim_world_reset(measured.world) == NKSIM_OK);
    auto reset = measured.capture(); assert(!measured.window(reset).available);
    assert(nksim_world_enable_contact_windows(measured.world,2) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_snapshot_get_contact_window(captured,measured.sphere,measured.sphere,&empty) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_snapshot_get_contact_window(captured,0,measured.plane,&empty) == NKSIM_ERROR_INVALID_ARGUMENT);
    assert(nksim_snapshot_get_contact_window(captured,measured.sphere,measured.plane,nullptr) == NKSIM_ERROR_INVALID_ARGUMENT);
    nksim_snapshot_destroy(discontinuous); nksim_snapshot_destroy(reset); nksim_snapshot_destroy(next);
    nksim_session_destroy(session);
    // Captured values survive the world and its body handles being destroyed.
    nksim_world_destroy(measured.world); measured.world = 0;
    assert(measured.window(captured).impulse_on_b[2] == load.impulse_on_b[2]); nksim_snapshot_destroy(captured);
    assert(nksim_frame_get_contact_window(frame,measured.sphere,measured.plane,&from_frame) == NKSIM_OK);
    assert(from_frame.impulse_on_b[2] == load.impulse_on_b[2]); nksim_frame_destroy(frame);
}
// Two opposing contact patches belong to one compound fixture body. Their net
// impulse cancels, but the pair's compression must remain visible in its peak.
void opposing_contacts_preserve_pair_peak() {
    Fixture fixture(true);
    auto state = fixture.sphere_state();
    state.position[0] = 0; state.position[2] = 0.05;
    state.linear_velocity[2] = 0;
    assert(nksim_body_set_state(fixture.world,fixture.sphere,&state) == NKSIM_OK);
    nksim_shape pad = 0, compound = 0;
    const double half[3] = {0.005,0.02,0.02};
    assert(nksim_shape_create_box(fixture.world,half,&pad) == NKSIM_OK);
    nksim_surface surface{}; surface.struct_size = sizeof(surface);
    surface.friction_dimensions = 1; surface.contact_time_constant = 0.002; surface.contact_damping_ratio = 1;
    assert(nksim_shape_set_surface(fixture.world,pad,&surface) == NKSIM_OK);
    const nksim_shape children[2] = {pad,pad};
    nksim_shape_pose poses[2]{};
    for (int i = 0; i < 2; ++i) {
        poses[i].position[0] = i == 0 ? -0.01495 : 0.01495;
        poses[i].position[2] = 0.05; poses[i].rotation[3] = 1;
    }
    assert(nksim_shape_create_compound(fixture.world,children,poses,2,&compound) == NKSIM_OK);
    nkscene_transaction tx = 0; assert(nkscene_transaction_begin(fixture.scene,&tx) == NKS_OK);
    nkscene_node_id node{}; assert(nkscene_tx_create_node(tx,&node) == NKS_OK);
    nkscene_transform origin{}; origin.matrix[0] = origin.matrix[5] = origin.matrix[10] = origin.matrix[15] = 1;
    assert(nkscene_tx_set_transform(tx,node,&origin) == NKS_OK);
    nkscene_change_set changes = 0; assert(nkscene_transaction_commit_with_changes(tx,&changes) == NKS_OK);
    nkscene_change_set_destroy(changes);
    nksim_body_desc body{}; body.struct_size = sizeof(body); body.motion_type = NKSIM_MOTION_STATIC;
    body.node = node; body.shape = compound; body.collision_layer = body.collision_mask = 1;
    nksim_body jaws_body = 0; assert(nksim_body_create(fixture.world,&body,&jaws_body) == NKSIM_OK);
    fixture.step(); auto snapshot = fixture.capture();
    nksim_contact_window load{}; load.struct_size = sizeof(load);
    assert(nksim_snapshot_get_contact_window(snapshot,fixture.sphere,jaws_body,&load) == NKSIM_OK);
    std::printf("Opposing contact interval: net impulse %g, peak pair %g N\n",load.impulse_on_b[0],load.peak_pair_load);
    assert(load.available && load.peak_pair_load > 1);
    assert(std::abs(load.impulse_on_b[0]) < 1e-8);
    // Both public views describe the same instantaneous wrench with opposite
    // participant conventions. In particular, opposing loads must not disappear
    // merely because their net force cancels.
    uint64_t count = 0;
    assert(nksim_snapshot_get_contact_count(snapshot,&count) == NKSIM_OK);
    double measured_pair_load = 0;
    for (uint64_t i = 0; i < count; ++i) {
        nksim_contact contact{}; contact.struct_size = sizeof(contact);
        nksim_contact_wrench wrench{}; wrench.struct_size = sizeof(wrench);
        assert(nksim_snapshot_get_contact(snapshot,i,&contact) == NKSIM_OK);
        assert(nksim_snapshot_get_contact_wrench(snapshot,i,&wrench) == NKSIM_OK);
        assert(contact.wrench_valid == wrench.available);
        if (!contact.wrench_valid) continue;
        for (int axis = 0; axis < 3; ++axis) {
            assert(contact.force_on_body_a[axis] == -wrench.force_on_b[axis]);
            assert(contact.torque_on_body_a[axis] == -wrench.torque_on_b[axis]);
        }
        if (contact.body_a == jaws_body || contact.body_b == jaws_body)
            measured_pair_load += std::abs(wrench.force_on_b[0]);
    }
    assert(measured_pair_load > 1);
    nksim_snapshot_destroy(snapshot);
}
int main() {
    opposing_contacts_preserve_pair_peak();
    impulse_tracks_actual_step(NKSIM_INTEGRATOR_EULER);
    impulse_tracks_actual_step(NKSIM_INTEGRATOR_IMPLICIT_FAST);
    impulse_tracks_actual_step(NKSIM_INTEGRATOR_IMPLICIT_FAST,true);
    impulse_tracks_actual_step(NKSIM_INTEGRATOR_IMPLICIT_FAST,true,true);
    Fixture unsupported(false,NKSIM_INTEGRATOR_RK4);
    assert(nksim_world_enable_contact_windows(unsupported.world,1) == NKSIM_ERROR_UNSUPPORTED);
    Fixture deterministic(false,NKSIM_INTEGRATOR_EULER,true);
    assert(nksim_world_enable_contact_windows(deterministic.world,1) == NKSIM_ERROR_UNSUPPORTED);
    deterministic.step(); auto snapshot = deterministic.capture(); assert(!deterministic.window(snapshot).available); nksim_snapshot_destroy(snapshot);
    assert(nksim_world_enable_contact_windows(0,1) == NKSIM_ERROR_INVALID_HANDLE);
    nkscene_scene scene = 0; assert(nkscene_scene_create(&scene) == NKS_OK);
    nksim_world_desc desc{}; desc.struct_size = sizeof(desc); desc.scene = scene;
    desc.fixed_timestep = 0.01; desc.physics_substeps = 1;
    nksim_world world = 0; assert(nksim_mujoco_world_create(&desc,&world) == NKSIM_OK);
    assert(nksim_world_enable_contact_windows(world,1) == NKSIM_OK);
    nksim_step_result step{}; step.struct_size = sizeof(step);
    assert(nksim_world_step(world,&step) == NKSIM_OK); nkscene_change_set_destroy(step.scene_changes);
    assert(nksim_world_reset(world) == NKSIM_OK);
    nksim_snapshot empty_world = 0; assert(nksim_world_snapshot(world,&empty_world) == NKSIM_OK);
    nksim_snapshot_destroy(empty_world); nksim_world_destroy(world); nkscene_scene_destroy(scene);
}
