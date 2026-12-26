// Regression test: exiting with live scene, snapshot, render spatial-index, and
// interaction handles across SceneKit's shared libraries must not crash during
// static-destruction teardown.
#include "nativekit_scene.h"
#include "nativekit_scene_interaction.h"
#include "nativekit_scene_render.h"

#include <cassert>

int main() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK && scene != 0);

    nkscene_snapshot snapshot = 0;
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK && snapshot != 0);

    nkscene_render_spatial_index index = 0;
    assert(nkscene_render_spatial_index_create(snapshot, &index) == NKS_OK && index != 0);

    nkscene_interaction interaction = 0;
    assert(nkscene_interaction_create(&interaction) == NKS_OK && interaction != 0);

    // Intentionally leave all handles alive at process exit.
    return 0;
}
