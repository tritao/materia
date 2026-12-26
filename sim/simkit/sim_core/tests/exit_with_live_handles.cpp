#include "nativekit_scene.h"
#include "nativekit_sim.h"
#include "nativekit_sim_session.h"

#undef NDEBUG
#include <cassert>
#include <cstdlib>

namespace {

struct LiveBundle {
    nkscene_scene scene = 0;
    nksim_world world = 0;
    nksim_session session = 0;
    nksim_frame frame = 0;
};

LiveBundle g_teardown_bundle{};
LiveBundle g_live_bundle{};

LiveBundle create_bundle() {
    LiveBundle bundle{};
    assert(nkscene_scene_create(&bundle.scene) == NKS_OK);

    nksim_world_desc world_desc{};
    world_desc.struct_size = sizeof(world_desc);
    world_desc.scene = bundle.scene;
    world_desc.fixed_timestep = 0.01;
    world_desc.fidelity = NKSIM_FIDELITY_BACKEND_DEFAULT;
    world_desc.physics_substeps = 1;
    world_desc.gravity[2] = -9.81;
    assert(nksim_world_create(&world_desc, &bundle.world) == NKSIM_OK);

    nksim_session_desc session_desc{};
    session_desc.struct_size = sizeof(session_desc);
    session_desc.scene = bundle.scene;
    session_desc.world = bundle.world;
    assert(nksim_session_create(&session_desc, &bundle.session) == NKSIM_OK);
    assert(nksim_session_capture(bundle.session, &bundle.frame) == NKSIM_OK);
    assert(bundle.frame != 0);
    return bundle;
}

void atexit_destroy_first_bundle() {
    // Immortal handle tables must remain safe to query/destroy even during atexit teardown.
    nksim_frame_destroy(g_teardown_bundle.frame);
    nksim_session_destroy(g_teardown_bundle.session);
    nksim_world_destroy(g_teardown_bundle.world);
    nkscene_scene_destroy(g_teardown_bundle.scene);
}

} // namespace

int main() {
    g_teardown_bundle = create_bundle();
    g_live_bundle = create_bundle();
    assert(std::atexit(atexit_destroy_first_bundle) == 0);
    // Intentionally leave g_live_bundle alive across process exit.
    return 0;
}
